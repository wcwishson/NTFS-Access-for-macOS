import Darwin
import DiskArbitration
import Foundation
import NTFSAccessShared

public final class DaemonRunner: @unchecked Sendable {
    private let orchestrator: NTFSOrchestrator
    private let stateStore: DaemonStateStore
    private let configuration: DaemonConfiguration
    private let diskWatcherInstaller: (() -> Bool)?
    private let scanQueue = DispatchQueue(label: "com.ntfsaccess.mountd.scan")
    private let scanQueueKey = DispatchSpecificKey<Void>()
    private let requestLock = NSLock()

    private var signalIntSource: DispatchSourceSignal?
    private var signalTermSource: DispatchSourceSignal?
    private var diskSession: DASession?
    // Accessed only by Disk Arbitration and timers on the main run loop.
    private var arrivals = MountArrivalBatch()
    private var scanWorkScheduled = false
    private var scanQueued = false
    private var scanQueuedAtNanoseconds: UInt64?
    private var diskEventRequiresInvalidation = false
    private var initialScanPending = false
    private var periodicScanningEnabled = false
    private var periodicScanGeneration: UInt64 = 0
    private var diskWatcherNeedsRetry = false
    private var targetedScansScheduled: Set<String> = []
    private var scanIdleWaiters: [DispatchSemaphore] = []

    private static let targetedScanCoalescingDelay: TimeInterval = 0.1
    static let coalescedScanDebounceDelay: TimeInterval = 0.1
    static let unavailableDiskWatcherScanInterval: TimeInterval = 3

    public init(
        orchestrator: NTFSOrchestrator,
        stateStore: DaemonStateStore,
        configuration: DaemonConfiguration = DaemonConfiguration(),
        diskWatcherInstaller: (() -> Bool)? = nil
    ) {
        self.orchestrator = orchestrator
        self.stateStore = stateStore
        self.configuration = configuration
        self.diskWatcherInstaller = diskWatcherInstaller
        self.scanQueue.setSpecific(key: scanQueueKey, value: ())
    }

    public func start() {
        installSignalHandlers()
        installDiskWatcher()
        startScanLoop()
        Log.info("mountd started")
    }

    func startScanLoop() {
        enablePeriodicScanning()
        requestLock.lock()
        initialScanPending = true
        requestLock.unlock()

        scanQueue.asyncAfter(deadline: .now() + Self.coalescedScanDebounceDelay) { [weak self] in
            self?.runPendingInitialScan()
        }
    }

    public func triggerScan(reason: String) {
        guard scheduleScan(reason: reason) else {
            return
        }

        scanQueue.async { [weak self] in
            self?.runCoalescedScans(initialReason: reason)
        }
    }

    public func scanNow(reason: String) {
        triggerScan(reason: reason)
    }

    public func scanNowBlocking(reason: String) {
        if DispatchQueue.getSpecific(key: scanQueueKey) != nil {
            if scheduleScan(reason: reason) {
                runCoalescedScans(initialReason: reason)
            }
            return
        }

        let waiter = DispatchSemaphore(value: 0)
        requestLock.lock()
        scanIdleWaiters.append(waiter)
        let shouldStartScan = scheduleScanLocked(reason: reason)
        requestLock.unlock()

        if shouldStartScan {
            scanQueue.async { [weak self] in
                self?.runCoalescedScans(initialReason: reason)
            }
        }
        waiter.wait()
    }

    public func scanVolume(stableIdentity: String, reason: String) {
        requestLock.lock()
        guard targetedScansScheduled.insert(stableIdentity).inserted else {
            requestLock.unlock()
            return
        }
        requestLock.unlock()

        scanQueue.asyncAfter(deadline: .now() + Self.targetedScanCoalescingDelay) { [weak self] in
            guard let self else {
                return
            }
            defer {
                self.requestLock.lock()
                self.targetedScansScheduled.remove(stableIdentity)
                self.requestLock.unlock()
            }
            self.runTargetedScan(stableIdentity: stableIdentity, reason: reason)
        }
    }

    public func scanVolumeBlocking(stableIdentity: String, reason: String) {
        if DispatchQueue.getSpecific(key: scanQueueKey) != nil {
            runTargetedScan(stableIdentity: stableIdentity, reason: reason)
            return
        }

        scanQueue.sync { [weak self] in
            self?.runTargetedScan(stableIdentity: stableIdentity, reason: reason)
        }
    }

    @discardableResult
    public func repairVolumeBlocking(stableIdentity: String, reason: String) -> ReconcileResult {
        if DispatchQueue.getSpecific(key: scanQueueKey) != nil {
            return runTargetedRepair(stableIdentity: stableIdentity, reason: reason)
        }

        return scanQueue.sync {
            runTargetedRepair(stableIdentity: stableIdentity, reason: reason)
        }
    }

    @discardableResult
    public func ejectVolumeBlocking(stableIdentity: String) -> ReconcileResult {
        if DispatchQueue.getSpecific(key: scanQueueKey) != nil {
            return runEjectVolume(stableIdentity: stableIdentity)
        }

        return scanQueue.sync {
            runEjectVolume(stableIdentity: stableIdentity)
        }
    }

    public func ejectDriveBlocking(stableIdentity: String, token: String) -> OperationResultDTO {
        let action = { [self] in
            var outcome = NTFSOrchestrator.DriveEjectOutcome.rejected
            let state = runOperation("eject_drive", reason: "eject drive", stage: "orchestrator.eject_drive",
                         progress: .repairing, target: stableIdentity, prepare: {}) {
                let result = orchestrator.ejectDrive(stableIdentity: stableIdentity, token: token)
                outcome = result.outcome
                if outcome != .rejected {
                    stateStore.recordDriveEjectResult(token: token, failure: outcome == .failed ? result.state.lastError : nil)
                }
                return result.state
            }
            // macOS may detach idle siblings before a busy partition refuses.
            if outcome != .rejected { scanNow(reason: "disk changed") }
            let succeeded = outcome == .ejected
            return OperationResultDTO(success: succeeded, message: succeeded ? "Drive ejected." : state.lastError)
        }
        if DispatchQueue.getSpecific(key: scanQueueKey) != nil { return action() }
        return scanQueue.sync(execute: action)
    }

    private func scheduleScan(reason: String) -> Bool {
        requestLock.lock()
        defer { requestLock.unlock() }
        return scheduleScanLocked(reason: reason)
    }

    private func scheduleScanLocked(reason: String) -> Bool {
        initialScanPending = false
        periodicScanGeneration &+= 1
        if reason == "disk appeared" || reason == "disk disappeared" || reason == "disk changed" {
            diskEventRequiresInvalidation = true
        }
        if scanWorkScheduled {
            scanQueued = true
            if scanQueuedAtNanoseconds == nil {
                scanQueuedAtNanoseconds = DispatchTime.now().uptimeNanoseconds
            }
            Log.info("Coalescing scan request while busy: \(reason)")
            return false
        }

        scanWorkScheduled = true
        scanQueuedAtNanoseconds = DispatchTime.now().uptimeNanoseconds
        return true
    }

    private func runPendingInitialScan() {
        requestLock.lock()
        guard initialScanPending else {
            requestLock.unlock()
            return
        }
        let shouldStartScan = scheduleScanLocked(reason: "startup")
        requestLock.unlock()

        if shouldStartScan {
            runCoalescedScans(initialReason: "startup")
        }
    }

    private func runCoalescedScans(initialReason: String) {
        runScan(reason: initialReason, queueWaitNanoseconds: takeScanQueueWait())

        requestLock.lock()
        if scanQueued {
            scanQueued = false
            requestLock.unlock()
            // Let a Disk Arbitration burst settle before repeating the full
            // inventory scan. The first event is still handled immediately.
            scanQueue.asyncAfter(deadline: .now() + Self.coalescedScanDebounceDelay) { [weak self] in
                self?.runCoalescedScans(initialReason: "coalesced")
            }
            return
        }
        scanWorkScheduled = false
        let waiters = scanIdleWaiters
        scanIdleWaiters.removeAll(keepingCapacity: true)
        requestLock.unlock()
        waiters.forEach { $0.signal() }
        schedulePeriodicScanAfterIdleInterval()
    }

    private func takeScanQueueWait() -> UInt64? {
        requestLock.lock()
        defer { requestLock.unlock() }
        guard let queuedAt = scanQueuedAtNanoseconds else {
            return nil
        }
        scanQueuedAtNanoseconds = nil
        return DispatchTime.now().uptimeNanoseconds &- queuedAt
    }

    private func takeDiskEventInvalidation() -> Bool {
        requestLock.lock()
        defer { requestLock.unlock() }
        let required = diskEventRequiresInvalidation
        diskEventRequiresInvalidation = false
        return required
    }

    private func runScan(reason: String, queueWaitNanoseconds: UInt64?) {
        runOperation("scan", reason: reason, stage: "orchestrator.reconcile",
                     progress: reason == "interval" ? nil : .scanning, queueWait: queueWaitNanoseconds,
                     prepare: {
            Log.info("Running scan: \(reason)")
            if takeDiskEventInvalidation() {
                orchestrator.invalidateWriteProbeCache()
            }
        }) {
            orchestrator.reconcile()
        }
    }

    private func runTargetedScan(stableIdentity: String, reason: String) {
        runOperation("targeted_scan", reason: reason, stage: "orchestrator.reconcile_known_volume",
                     progress: .scanning, target: stableIdentity, prepare: {
            Log.info("Running targeted scan for \(stableIdentity): \(reason)")
        }) {
            orchestrator.reconcileKnownVolume(stableIdentity: stableIdentity)
        }
    }

    private func runTargetedRepair(stableIdentity: String, reason: String) -> ReconcileResult {
        runOperation("repair", reason: reason, stage: "orchestrator.repair_reconcile",
                     progress: .repairing, target: stableIdentity, prepare: {
            Log.info("Repairing volume \(stableIdentity): \(reason)")
            orchestrator.resetRetryState(for: stableIdentity)
        }) {
            orchestrator.reconcileKnownVolume(stableIdentity: stableIdentity)
        }
    }

    private func runEjectVolume(stableIdentity: String) -> ReconcileResult {
        runOperation("eject", reason: "eject", stage: "orchestrator.eject",
                     progress: .repairing, target: stableIdentity, prepare: {
            Log.info("Ejecting volume \(stableIdentity)")
        }) {
            orchestrator.ejectVolume(stableIdentity: stableIdentity)
        }
    }

    @discardableResult
    private func runOperation(
        _ operation: String, reason: String, stage: String, progress: ServiceOperationRaw?,
        target: String? = nil, queueWait: UInt64? = nil,
        prepare: () -> Void, reconcile: () -> ReconcileResult
    ) -> ReconcileResult {
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let commandMetricsBefore = Shell.runtimeMetrics.snapshot()
        if let progress {
            stateStore.beginOperation(progress, message: target.map { "\(reason): \($0)" } ?? reason)
        }
        defer {
            if progress != nil { stateStore.finishOperation() }
            // Global scans rearm the timer only after the entire coalesced batch.
            if target != nil { schedulePeriodicScanAfterIdleInterval() }
        }

        prepare()
        let reconcileStartedAt = DispatchTime.now().uptimeNanoseconds
        let result = reconcile()
        let reconcileDuration = DispatchTime.now().uptimeNanoseconds &- reconcileStartedAt
        Shell.runtimeMetrics.recordStage(identifier: stage, durationNanoseconds: reconcileDuration)
        let stateUpdateStartedAt = DispatchTime.now().uptimeNanoseconds
        stateStore.update(from: result)
        let stateUpdateDuration = DispatchTime.now().uptimeNanoseconds &- stateUpdateStartedAt
        Shell.runtimeMetrics.recordStage(identifier: "state_store.update", durationNanoseconds: stateUpdateDuration)
        logOperationMetrics(
            operation: operation,
            reason: reason,
            elapsedNanoseconds: DispatchTime.now().uptimeNanoseconds &- startedAt,
            queueWaitNanoseconds: queueWait,
            reconcileDurationNanoseconds: reconcileDuration,
            stateUpdateDurationNanoseconds: stateUpdateDuration,
            commandMetrics: Shell.runtimeMetrics.snapshot().delta(from: commandMetricsBefore),
            volumeCount: result.volumes.count,
            health: result.health
        )
        return result
    }

    private func logOperationMetrics(
        operation: String,
        reason: String,
        elapsedNanoseconds: UInt64,
        queueWaitNanoseconds: UInt64?,
        reconcileDurationNanoseconds: UInt64,
        stateUpdateDurationNanoseconds: UInt64,
        commandMetrics: RuntimeMetricsSnapshot,
        volumeCount: Int,
        health: ServiceHealth
    ) {
        let queueWaitMetric = queueWaitNanoseconds.map { " queue_wait_ms=\($0 / 1_000_000)" } ?? ""
        let timing = "duration_ms=\(elapsedNanoseconds / 1_000_000)\(queueWaitMetric) "
            + "reconcile_ms=\(reconcileDurationNanoseconds / 1_000_000) state_update_ms=\(stateUpdateDurationNanoseconds / 1_000_000)"
        let commands = "commands=\(commandMetrics.commandCount) command_ms=\(commandMetrics.commandDurationNanoseconds / 1_000_000) "
            + "command_samples=\(commandMetrics.commandSampleCount) command_p50_ms=\(commandMetrics.commandPercentileNanoseconds(0.50) / 1_000_000) "
            + "command_p95_ms=\(commandMetrics.commandPercentileNanoseconds(0.95) / 1_000_000) command_p99_ms=\(commandMetrics.commandPercentileNanoseconds(0.99) / 1_000_000)"
        let stages = commandMetrics.stageCountsByIdentifier.keys.sorted().map { identifier in
            let count = commandMetrics.stageCountsByIdentifier[identifier, default: 0]
            let duration = commandMetrics.stageDurationNanosecondsByIdentifier[identifier, default: 0] / 1_000_000
            let maximum = commandMetrics.maximumStageDurationNanosecondsByIdentifier[identifier, default: 0] / 1_000_000
            return "\(identifier):\(count)/\(duration)/\(maximum)"
        }.joined(separator: ",")
        let stageMetric = stages.isEmpty ? "" : " stages=count/duration_ms/max_ms:\(stages)"
        let message = "scan_metrics operation=\(operation) reason=\(reason) \(timing) \(commands)\(stageMetric) volumes=\(volumeCount) health=\(health.rawValue)"
        Log.info(message)
    }

    private func enablePeriodicScanning() {
        requestLock.lock()
        periodicScanningEnabled = true
        periodicScanGeneration &+= 1
        requestLock.unlock()
    }

    private func schedulePeriodicScanAfterIdleInterval() {
        let generation: UInt64
        let interval: TimeInterval

        requestLock.lock()
        guard periodicScanningEnabled, !scanWorkScheduled else {
            requestLock.unlock()
            return
        }
        periodicScanGeneration &+= 1
        generation = periodicScanGeneration
        interval = diskWatcherNeedsRetry
            ? min(configuration.scanIntervalSeconds, Self.unavailableDiskWatcherScanInterval)
            : configuration.scanIntervalSeconds
        requestLock.unlock()

        scanQueue.asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.runPeriodicScanIfCurrent(generation: generation)
        }
    }

    private func runPeriodicScanIfCurrent(generation: UInt64) {
        requestLock.lock()
        guard periodicScanningEnabled,
              periodicScanGeneration == generation,
              !scanWorkScheduled else {
            requestLock.unlock()
            return
        }
        periodicScanGeneration &+= 1
        scanWorkScheduled = true
        requestLock.unlock()

        retryDiskWatcherIfNeeded()
        runCoalescedScans(initialReason: "interval")
    }

    var periodicScanIntervalSeconds: TimeInterval {
        requestLock.lock()
        defer { requestLock.unlock() }
        return diskWatcherNeedsRetry
            ? min(configuration.scanIntervalSeconds, Self.unavailableDiskWatcherScanInterval)
            : configuration.scanIntervalSeconds
    }

    func retryDiskWatcherIfNeeded() {
        requestLock.lock()
        let retry = diskWatcherNeedsRetry
        requestLock.unlock()
        if retry {
            installDiskWatcher()
        }
    }

    private func recordDiskWatcherInstallation(_ installed: Bool) {
        requestLock.lock()
        diskWatcherNeedsRetry = !installed
        requestLock.unlock()
    }

    func installDiskWatcher() {
        if let diskWatcherInstaller {
            recordDiskWatcherInstallation(diskWatcherInstaller())
            return
        }
        guard let session = DASessionCreate(kCFAllocatorDefault) else {
            recordDiskWatcherInstallation(false)
            Log.warning("Disk Arbitration session not available; retrying with short periodic scans")
            return
        }

        diskSession = session
        recordDiskWatcherInstallation(true)

        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, daemonDiskAppearedCallback, context)
        DARegisterDiskDisappearedCallback(session, nil, daemonDiskDisappearedCallback, context)
        DARegisterDiskDescriptionChangedCallback(session, nil, nil, daemonDiskDescriptionChangedCallback, context)
        DARegisterDiskEjectApprovalCallback(session, nil, daemonDiskEjectApprovalCallback, context)
        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    fileprivate func appeared(_ disk: DADisk) {
        guard let bsd = DADiskGetBSDName(disk) else { handleDiskAppeared(); return }
        let name = String(cString: bsd)
        let automatic = (DADiskCopyDescription(disk) as NSDictionary?).map(
            MountArrivalBatch.expectsAutomaticMount
        ) ?? false
        guard let ticket = arrivals.add(name, automatic: automatic) else { return }
        // This batch will run a full scan. Supersede the startup/periodic
        // timer so it cannot start a competing scan during auto-mount.
        requestLock.lock()
        initialScanPending = false
        periodicScanGeneration &+= 1
        diskEventRequiresInvalidation = true
        requestLock.unlock()
        // The whole disk often arrives just before its NTFS partitions.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coalescedScanDebounceDelay) { [weak self] in
            self?.finishArrivals(ticket, expired: false)
        }
        // Auto-mount can be disabled or fail without a path notification.
        // Never block manual operations, the eject callback, or the scan queue.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.finishArrivals(ticket, expired: true)
        }
    }

    fileprivate func changed(_ disk: DADisk) {
        if let ticket = arrivals.ticket, let bsd = DADiskGetBSDName(disk) {
            let mounted = (DADiskCopyDescription(disk) as NSDictionary?)?[kDADiskDescriptionVolumePathKey] != nil
            let wasWaiting = !arrivals.awaitingMount.isEmpty
            if arrivals.absorbsChange(String(cString: bsd), mounted: mounted) {
                if wasWaiting && mounted { finishArrivals(ticket, expired: false) }
                return
            }
        }
        handleDiskDescriptionChanged()
    }

    fileprivate func disappeared() {
        // A full disappearance scan replaces any outstanding arrival scan.
        arrivals = MountArrivalBatch()
        handleDiskDisappeared()
    }

    private func finishArrivals(_ ticket: UUID, expired: Bool) {
        if arrivals.finish(ticket, expired: expired) { handleDiskAppeared() }
    }

    func handleDiskAppeared() {
        handleDiskEvent(reason: "disk appeared")
    }

    func handleDiskDisappeared() {
        handleDiskEvent(reason: "disk disappeared")
    }

    func handleDiskDescriptionChanged() {
        handleDiskEvent(reason: "disk changed")
    }

    func handleDiskEjectRequest(_ device: String) {
        orchestrator.driveEjections.record(device)
        handleDiskDescriptionChanged()
    }

    private func handleDiskEvent(reason: String) {
        requestLock.lock()
        if initialScanPending {
            diskEventRequiresInvalidation = true
            requestLock.unlock()
            return
        }
        requestLock.unlock()

        triggerScan(reason: reason)
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler {
            Log.info("Received SIGINT")
            CFRunLoopStop(CFRunLoopGetMain())
        }
        intSource.resume()
        signalIntSource = intSource

        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            Log.info("Received SIGTERM")
            CFRunLoopStop(CFRunLoopGetMain())
        }
        termSource.resume()
        signalTermSource = termSource
    }
}

private func daemonRunnerFromContext(_ context: UnsafeMutableRawPointer?) -> DaemonRunner? {
    guard let context else {
        return nil
    }
    return Unmanaged<DaemonRunner>.fromOpaque(context).takeUnretainedValue()
}

private let daemonDiskAppearedCallback: DADiskAppearedCallback = { disk, context in
    guard let runner = daemonRunnerFromContext(context) else {
        return
    }
    runner.appeared(disk)
}

private let daemonDiskDisappearedCallback: DADiskDisappearedCallback = { _, context in
    guard let runner = daemonRunnerFromContext(context) else {
        return
    }
    runner.disappeared()
}

private let daemonDiskDescriptionChangedCallback: DADiskDescriptionChangedCallback = { disk, _, context in
    guard let runner = daemonRunnerFromContext(context) else {
        return
    }
    runner.changed(disk)
}

private let daemonDiskEjectApprovalCallback: DADiskEjectApprovalCallback = { disk, context in
    if let name = DADiskGetBSDName(disk) {
        daemonRunnerFromContext(context)?.handleDiskEjectRequest(String(cString: name))
    }
    return nil // Observe the user's intent without ever vetoing an eject.
}
