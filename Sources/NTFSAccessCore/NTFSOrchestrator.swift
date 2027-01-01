import Darwin
import Foundation
import NTFSAccessShared

public final class NTFSOrchestrator {
    private enum WritableMountAttempt {
        case mounted(userWriteProbePassed: Bool)
        case safetyFailure(ProbeResult)
        case mountFailure(Error)
    }

    private enum RegisteredWritableMountVerification {
        case passed
        case mountedButUserWriteProbeFailed
        case unusable
    }

    private enum NativeReadOnlyTakeoverDecision {
        case attempt(
            preflightProbeResult: ProbeResult?,
            rawDeviceReadable: Bool?
        )
        case wait
    }

    private struct NativeReadOnlyProbeCacheEntry {
        let identity: String
        let result: ProbeResult
        let checkedAt: Date
    }

    private let scanner: DiskScanning
    private let probe: WriteSafetyProbing
    private let mounter: VolumeMounting?
    private let configuration: DaemonConfiguration
    private let mountConfiguration: MountConfiguration
    private let dependencyCheck: () -> DependencyReport
    private let mountPathExists: (String) -> Bool
    private let usesDefaultMountPathExistsProbe: Bool
    private let managedMountPointIsActive: (String) -> Bool
    private let usesDefaultManagedMountPointIsActiveProbe: Bool
    private let mountPointWriteProbe: (String, ConsoleUser) -> Result<Void, Error>
    private let now: () -> Date
    private let nativeReadOnlyTakeoverRetryInterval: TimeInterval
    private let rawAccessReadinessCheckInterval: TimeInterval
    private let writeProbeRevalidationInterval: TimeInterval
    private let nativeReadOnlyProbeCacheTTL: TimeInterval
    private let dependencyReportCacheTTL: TimeInterval
    private let registeredMountFailureCooldown: TimeInterval
    private let ejectConfirmationAttempts: Int
    private let ejectConfirmationPollInterval: TimeInterval
    private let sleep: (TimeInterval) -> Void

    private var knownStates: [String: ManagedVolumeState] = [:]
    private var knownVolumesByStableIdentity: [String: DiskVolume] = [:]
    private var verifiedMountFingerprints: [String: MountedFilesystemFingerprint] = [:]
    private var failureCount: [String: Int] = [:]
    private var nextRetryAt: [String: Date] = [:]
    private var nativeReadOnlyFallback: Set<String> = []
    private var nextNativeReadOnlyTakeoverAttemptAt: [String: Date] = [:]
    private var nextRawAccessReadinessCheckAt: [String: Date] = [:]
    private var nextRegisteredMountAttemptAt: [String: Date] = [:]
    private var confirmedWritableNTFSAccessDevices: Set<String> = []
    private var transientManagedMountProbeFailures: Set<String> = []
    private var userEjectedStableIdentities: Set<String> = []
    private static let partitionEjectedReason = "User ejected this partition. Click Mount to use it again."
    private static let driveHoldReason = "User unmounted this volume. Automatic mounting is paused."
    var resolveEjectTarget: (String, String) -> DriveEjectTarget? = DriveEjectTarget.resolve
    var ejectPhysicalDrive: (DriveEjectTarget, () throws -> Void) throws -> Void = MountedFilesystemUnmounter.ejectPhysicalDrive
    let driveEjections: DriveEjectionTracker
    private var lastSuccessfulWriteProbeAt: [String: Date] = [:]
    private var nativeReadOnlyProbeCache: [String: NativeReadOnlyProbeCacheEntry] = [:]
    private var cachedDependencyReport: DependencyReport?
    private var cachedDependencyReportAt: Date?
    private var mutationDependencyReport: DependencyReport?
    private var mountObservationCache: [MountObservationKey: MountObservation] = [:]

    public init(
        scanner: DiskScanning = DiskScanner(),
        probe: WriteSafetyProbing = NTFSProbe(),
        mounter: VolumeMounting?,
        mountPointWriteProbe: ((String, ConsoleUser) -> Result<Void, Error>)? = nil,
        configuration: DaemonConfiguration = DaemonConfiguration(),
        mountConfiguration: MountConfiguration = MountConfiguration(),
        dependencyCheck: @escaping () -> DependencyReport = { DependencyChecker.run(requireRoot: true) },
        mountPathExists: ((String) -> Bool)? = nil,
        managedMountPointIsActive: ((String) -> Bool)? = nil,
        now: @escaping () -> Date = Date.init,
        nativeReadOnlyTakeoverRetryInterval: TimeInterval = 300,
        rawAccessReadinessCheckInterval: TimeInterval = 15,
        writeProbeRevalidationInterval: TimeInterval = 60,
        nativeReadOnlyProbeCacheTTL: TimeInterval = 60,
        dependencyReportCacheTTL: TimeInterval = 60,
        registeredMountFailureCooldown: TimeInterval = 600,
        ejectConfirmationTimeout: TimeInterval = 3,
        ejectConfirmationPollInterval: TimeInterval = 0.25,
        attachmentIdentity: ((String) -> String?)? = nil,
        sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) {
        self.driveEjections = DriveEjectionTracker(
            attachmentIdentity: attachmentIdentity ?? PhysicalDriveIdentity.attachmentIdentity(for:)
        )
        self.scanner = scanner
        self.probe = probe
        self.mounter = mounter
        self.configuration = configuration
        self.mountConfiguration = mountConfiguration
        self.dependencyCheck = dependencyCheck
        self.usesDefaultMountPathExistsProbe = mountPathExists == nil
        self.mountPathExists = mountPathExists ?? { FileManager.default.fileExists(atPath: $0) }
        self.usesDefaultManagedMountPointIsActiveProbe = managedMountPointIsActive == nil
        self.managedMountPointIsActive = managedMountPointIsActive ?? NTFSOrchestrator.defaultManagedMountPointIsActive
        self.mountPointWriteProbe = mountPointWriteProbe ?? NTFSOrchestrator.defaultMountPointWriteProbe
        self.now = now
        self.nativeReadOnlyTakeoverRetryInterval = max(0, nativeReadOnlyTakeoverRetryInterval)
        self.rawAccessReadinessCheckInterval = max(0, rawAccessReadinessCheckInterval)
        self.writeProbeRevalidationInterval = max(0, writeProbeRevalidationInterval)
        self.nativeReadOnlyProbeCacheTTL = max(0, nativeReadOnlyProbeCacheTTL)
        self.dependencyReportCacheTTL = max(0, dependencyReportCacheTTL)
        self.registeredMountFailureCooldown = max(0, registeredMountFailureCooldown)
        self.ejectConfirmationPollInterval = max(0, ejectConfirmationPollInterval)
        self.ejectConfirmationAttempts = self.ejectConfirmationPollInterval > 0
            ? max(1, Int(ceil(max(0, ejectConfirmationTimeout) / self.ejectConfirmationPollInterval)) + 1)
            : 1
        self.sleep = sleep
    }

    private func knownResult(_ health: ServiceHealth, _ message: String) -> ReconcileResult {
        ReconcileResult(
            volumes: knownStates.values.sorted { $0.deviceIdentifier < $1.deviceIdentifier },
            health: health, lastError: message, managedVolumeCount: knownStates.count,
            degradedVolumeCount: knownStates.values.lazy.filter { $0.mode == .readOnly }.count
        )
    }

    private func beginReconciliation() -> ReconcileResult? {
        invalidateMountObservationCache()
        let report = Shell.runtimeMetrics.measureStage(identifier: "dependency_report") {
            currentDependencyReport()
        }
        guard report.ntfs3gPath != nil, report.macFUSEHelperPath != nil, report.mountReady, mounter != nil else {
            return knownResult(.unavailable, report.mountIssues.joined(separator: "; "))
        }
        return nil
    }

    private func knownState(for identity: String) -> ManagedVolumeState? {
        knownStates[identity] ?? knownStates.values.first { $0.deviceIdentifier == identity }
    }

    public func reconcile() -> ReconcileResult {
        if let unavailable = beginReconciliation() { return unavailable }

        do {
            let volumes = try Shell.runtimeMetrics.measureStage(identifier: "disk_scanner.list_ntfs_volumes") {
                try scanner.listNTFSVolumes(externalOnly: configuration.manageExternalOnly)
            }
            // Only a full inventory can assign distinct identities to clones.
            // Direct refreshes keep the identity verified against the known volume.
            return reconcile(volumes: volumesWithDisambiguatedDuplicateIdentities(volumes))
        } catch {
            invalidateDependencyReportCache()
            if let recoveredResult = recoverKnownVolumesAfterScanFailure(error) {
                return recoveredResult
            }
            if let recoveredResult = recoverCollapsedKnownManagedMountsAfterScanFailure(error) {
                return recoveredResult
            }
            if let retainedResult = retainHealthyKnownVolumesAfterTransientScanFailure(error) {
                return retainedResult
            }
            let message = "Scan failed: \(error.localizedDescription)"
            Log.error(message)
            return knownResult(.error, message)
        }
    }

    public func reconcileKnownVolume(stableIdentity: String) -> ReconcileResult {
        if let unavailable = beginReconciliation() { return unavailable }

        guard let current = knownState(for: stableIdentity) else {
            return reconcile()
        }
        do {
            let authoritativeRefreshed = try Shell.runtimeMetrics.measureStage(identifier: "disk_scanner.info") {
                try scanner.info(for: current.deviceIdentifier)
            }
            guard let expectedVolume = knownVolumesByStableIdentity[current.stableIdentity] else {
                return reconcile()
            }
            var siblings = knownStates
            siblings.removeValue(forKey: current.stableIdentity)
            guard expectedVolume.matchesDurableIdentity(of: authoritativeRefreshed), authoritativeRefreshed.isNTFS else {
                return reconcile(volumes: [], retaining: siblings)
            }
            let refreshed = authoritativeRefreshed
                .mergingVerifiedDisplayMetadata(from: expectedVolume)
            return reconcile(
                volumes: [refreshed.copyWithStableIdentity(current.stableIdentity)],
                retaining: siblings
            )
        } catch {
            return knownResult(.error, "Targeted scan failed for \(current.deviceIdentifier): \(error.localizedDescription)")
        }
    }

    public func resetRetryState() {
        mounter?.resetMountFailureCircuit()
        scanner.invalidateInventoryCache()
        invalidateDependencyReportCache()
        invalidateMountObservationCache()
        failureCount.removeAll()
        nextRetryAt.removeAll()
        nativeReadOnlyFallback.removeAll()
        nextNativeReadOnlyTakeoverAttemptAt.removeAll()
        nextRawAccessReadinessCheckAt.removeAll()
        nextRegisteredMountAttemptAt.removeAll()
        transientManagedMountProbeFailures.removeAll()
        userEjectedStableIdentities.removeAll()
        lastSuccessfulWriteProbeAt.removeAll()
        nativeReadOnlyProbeCache.removeAll()
        verifiedMountFingerprints.removeAll()
    }

    public func resetRetryState(for stableIdentity: String) {
        mounter?.resetMountFailureCircuit()
        scanner.invalidateInventoryCache()
        invalidateDependencyReportCache()
        invalidateMountObservationCache()
        let state = knownState(for: stableIdentity)
        if let state { driveEjections.resume(state.deviceIdentifier) }
        clearTracking(for: state?.stableIdentity ?? stableIdentity)
    }

    private func clearTracking(for id: String) {
        clearBackoff(id)
        clearNativeReadOnlyFallback(id)
        clearRegisteredMountRetry(for: id)
        confirmedWritableNTFSAccessDevices.remove(id)
        transientManagedMountProbeFailures.remove(id)
        userEjectedStableIdentities.remove(id)
        clearDurabilityEvidence(id)
        verifiedMountFingerprints.removeValue(forKey: id)
    }

    public func invalidateWriteProbeCache() {
        scanner.invalidateInventoryCache()
        lastSuccessfulWriteProbeAt.removeAll()
        nativeReadOnlyProbeCache.removeAll()
        nextRegisteredMountAttemptAt.removeAll()
        invalidateDependencyReportCache()
        invalidateMountObservationCache()
    }

    enum DriveEjectOutcome { case rejected, failed, ejected }

    func ejectDrive(stableIdentity: String, token: String) -> (state: ReconcileResult, outcome: DriveEjectOutcome) {
        guard let mounter, let anchor = knownStates[stableIdentity], anchor.isExternal,
              let drive = resolveEjectTarget(anchor.deviceIdentifier, anchor.parentWholeDisk),
              !token.isEmpty, drive.token == token else {
            return (knownResult(.error, "This drive changed or is no longer available. Rescan before ejecting it."), .rejected)
        }
        let members = knownStates.values.filter { $0.parentWholeDisk == drive.disk }
        var attempted = false
        do {
            scanner.invalidateInventoryCache()
            let volumes = try members.map { state -> DiskVolume in
                let current = try scanner.info(for: state.deviceIdentifier)
                guard let expected = knownVolumesByStableIdentity[state.stableIdentity],
                      state.isExternal, current.isExternal, current.isNTFS,
                      drive.partitions[state.deviceIdentifier] != nil,
                      current.deviceIdentifier == state.deviceIdentifier,
                      current.parentWholeDisk == drive.disk,
                      expected.matchesDurableIdentity(of: current) else {
                    throw AppError(message: "The partitions changed. Rescan before ejecting this drive.")
                }
                return current
            }
            // Stay on the scan queue through both phases, so a disk-change scan
            // cannot mount a sibling between the whole-disk unmount and eject.
            // An approval callback only observes intent, and may never run if a
            // sibling refuses to unmount. Pause automatic remounts in either case.
            driveEjections.record(drive.disk, matching: String(format: "ioregistry-%016llx", drive.wholeID))
            attempted = true
            try ejectPhysicalDrive(drive) {
                for volume in volumes {
                    try mounter.waitForWorkerExit(volume: volume)
                }
            }
        } catch {
            scanner.invalidateInventoryCache()
            invalidateMountObservationCache()
            return (knownResult(.error, "Drive not ejected. Keep it connected. \(error.localizedDescription)"),
                    attempted ? .failed : .rejected)
        }

        scanner.invalidateInventoryCache()
        invalidateMountObservationCache()
        for state in members {
            clearTracking(for: state.stableIdentity)
            knownStates[state.stableIdentity] = state.transition(
                mountPoint: "", mode: .unmounted, reason: Self.driveHoldReason
            )
        }
        return (reconcileResult(from: knownStates, lastError: ""), .ejected)
    }

    public func ejectVolume(stableIdentity: String) -> ReconcileResult {
        guard let mounter else {
            return knownResult(.unavailable, "mounter unavailable")
        }
        guard let current = knownState(for: stableIdentity) else {
            return knownResult(.error, "Volume \(stableIdentity) is not known. Rescan first.")
        }

        do {
            let authoritativeRefreshed = try scanner.info(for: current.deviceIdentifier)
            guard let expected = knownVolumesByStableIdentity[current.stableIdentity],
                  expected.matchesDurableIdentity(of: authoritativeRefreshed),
                  authoritativeRefreshed.isNTFS,
                  volume(authoritativeRefreshed, matchesStableIdentity: current.stableIdentity) else {
                throw AppError(message: "Volume identity changed at \(current.deviceIdentifier); refusing to eject a different device")
            }
            let refreshed = authoritativeRefreshed
                .mergingVerifiedDisplayMetadata(from: expected)

            if refreshed.isMounted {
                invalidateMountObservationCache()
                try mounter.unmount(volume: refreshed, force: false)
                invalidateMountObservationCache()
            } else {
                try mounter.waitForWorkerExit(volume: expected)
            }

            try confirmUnmounted(
                expected: expected,
                stableIdentity: current.stableIdentity,
                volumeName: current.volumeName
            )
        } catch {
            let message = "Eject failed for \(current.volumeName): \(error.localizedDescription)"
            knownStates[current.stableIdentity] = current.transition(mode: current.mode, reason: message)
            return reconcileResult(from: knownStates, lastError: message)
        }

        clearTracking(for: current.stableIdentity)
        userEjectedStableIdentities.insert(current.stableIdentity)
        knownStates[current.stableIdentity] = current.transition(
            mountPoint: "", mode: .unmounted,
            reason: Self.partitionEjectedReason
        )
        return reconcileResult(from: knownStates, lastError: "")
    }

    private func retainHealthyKnownVolumesAfterTransientScanFailure(_ scanError: Error) -> ReconcileResult? {
        guard !knownStates.isEmpty else {
            return nil
        }

        let consoleUser = ConsoleUser.current()
        let collapsedStates = knownStatesWithCollapsedManagedMountsMarked(consoleUser: consoleUser)
        if collapsedStates.values.contains(where: { $0.mode == .unmounted && !$0.reason.isEmpty }) {
            knownStates = collapsedStates
            let volumes = collapsedStates.values.sorted { $0.deviceIdentifier < $1.deviceIdentifier }
            let collapsedState = volumes.first { $0.mode == .unmounted && !$0.reason.isEmpty }
            return ReconcileResult(
                volumes: volumes,
                health: .error,
                lastError: collapsedState?.reason ?? "Managed NTFS mount needs remount",
                managedVolumeCount: collapsedStates.count,
                degradedVolumeCount: collapsedStates.values.filter { $0.mode == .readOnly }.count
            )
        }
        if collapsedStates.values.contains(where: {
            ($0.mode == .readWrite && !$0.reason.isEmpty)
                || ($0.mode == .readOnly && $0.reason.localizedCaseInsensitiveContains("fingerprint"))
        }) {
            knownStates = collapsedStates
            return reconcileResult(from: collapsedStates, lastError: "")
        }

        let hasUnhealthyKnownState = knownStates.values.contains { state in
            state.mode != .readWrite || !state.reason.isEmpty
        }
        guard !hasUnhealthyKnownState else {
            return nil
        }

        Log.warning("Global NTFS scan failed; retaining last verified healthy state for \(knownStates.count) known volume(s): \(scanError.localizedDescription)")
        return ReconcileResult(
            volumes: knownStates.values.sorted { $0.deviceIdentifier < $1.deviceIdentifier },
            health: .healthy,
            lastError: "",
            managedVolumeCount: knownStates.count,
            degradedVolumeCount: 0
        )
    }

    private func knownStatesWithCollapsedManagedMountsMarked(consoleUser: ConsoleUser) -> [String: ManagedVolumeState] {
        var updatedStates = knownStates

        for state in knownStates.values where state.mode == .readWrite && isKnownNTFSAccessWritableState(state) {
            if let reason = collapsedManagedMountReason(for: state) {
                if let retainedState = retainedKnownReadWriteStateAfterTransientManagedMountProbeFailure(
                    previous: state,
                    currentVolume: nil,
                    reason: reason,
                    consoleUser: consoleUser
                ) {
                    updatedStates[state.stableIdentity] = retainedState
                    continue
                }
                updatedStates[state.stableIdentity] = state.transition(mode: .unmounted, reason: reason)
            }
        }

        return updatedStates
    }

    private func recoverCollapsedKnownManagedMountsAfterScanFailure(
        _ scanError: Error
    ) -> ReconcileResult? {
        guard let mounter, !knownStates.isEmpty else {
            return nil
        }

        let consoleUser = ConsoleUser.current()
        var updatedStates = knownStates
        var attemptedRecovery = false
        var lastError = ""

        for state in knownStates.values where state.mode == .readWrite && isKnownNTFSAccessWritableState(state) {
            guard let collapsedReason = collapsedManagedMountReason(for: state) else {
                transientManagedMountProbeFailures.remove(state.stableIdentity)
                continue
            }

            attemptedRecovery = true
            if let retainedState = retainedKnownReadWriteStateAfterTransientManagedMountProbeFailure(
                previous: state,
                currentVolume: nil,
                reason: collapsedReason,
                consoleUser: consoleUser
            ) {
                updatedStates[state.stableIdentity] = retainedState
                continue
            }

            let collapsedState = state.transition(mode: .unmounted, reason: collapsedReason)
            if !shouldAttempt(for: state.stableIdentity) {
                updatedStates[state.stableIdentity] = collapsedState
                lastError = collapsedState.reason
                continue
            }

            do {
                Log.warning("Global NTFS scan failed and managed mount for \(state.stableIdentity) collapsed; attempting recovery from last known state: \(scanError.localizedDescription)")
                let recoveredState = try recoverCollapsedKnownManagedVolume(
                    state: state,
                    consoleUser: consoleUser,
                    using: mounter
                )
                updatedStates[state.stableIdentity] = recoveredState
                clearBackoff(state.stableIdentity)
            } catch {
                let delay = registerFailure(state.stableIdentity)
                let reason = "\(collapsedState.reason). Recovery failed: \(error.localizedDescription). retry in \(Int(delay))s"
                updatedStates[state.stableIdentity] = state.transition(mode: .unmounted, reason: reason)
                lastError = reason
                Log.warning("Collapsed managed mount recovery failed for \(state.stableIdentity): \(reason)")
            }
        }

        guard attemptedRecovery else {
            return nil
        }

        knownStates = updatedStates
        return reconcileResult(from: updatedStates, lastError: lastError)
    }

    private func collapsedManagedMountReason(for state: ManagedVolumeState) -> String? {
        let observation = observeMountPoint(
            state.mountPoint,
            deviceIdentifier: state.deviceIdentifier
        )
        guard !observation.exists || !observation.isActiveForDevice else {
            return verifiedMountFingerprintMatches(state)
                ? nil
                : "NTFS Access could not verify the mounted filesystem fingerprint while refreshing disk state; refusing to retain green read-write state"
        }

        return observation.exists
            ? "NTFS Access managed mount point is no longer an active filesystem mount while refreshing disk state; remount required"
            : "NTFS Access managed mount point disappeared while refreshing disk state; remount required"
    }

    private func recoverKnownVolumesAfterScanFailure(_ scanError: Error) -> ReconcileResult? {
        guard !knownStates.isEmpty else {
            return nil
        }

        var recoveredVolumes: [DiskVolume] = []
        var retained: [String: ManagedVolumeState] = [:]
        var removedCount = 0
        for (stableIdentity, state) in knownStates.sorted(by: { $0.key < $1.key }) {
            let identifier = state.deviceIdentifier
            do {
                let authoritativeRecovered = try scanner.info(for: identifier)
                if knownVolumesByStableIdentity[stableIdentity]?.matchesDurableIdentity(of: authoritativeRecovered) != true {
                    removedCount += 1
                    Log.warning("Known NTFS volume \(stableIdentity) at \(identifier) is now \(authoritativeRecovered.stableIdentity); removing stale managed state")
                } else if authoritativeRecovered.isNTFS,
                          let expected = knownVolumesByStableIdentity[stableIdentity] {
                    let recoveredVolume = authoritativeRecovered
                        .mergingVerifiedDisplayMetadata(from: expected)
                    recoveredVolumes.append(recoveredVolume.copyWithStableIdentity(stableIdentity))
                } else {
                    removedCount += 1
                    let filesystem = authoritativeRecovered.filesystemName ?? authoritativeRecovered.filesystemType ?? "non-NTFS"
                    Log.warning("Known NTFS volume \(stableIdentity) at \(identifier) is now \(filesystem); removing stale managed state")
                }
            } catch {
                if scanner.deviceNoLongerPresent(error) {
                    removedCount += 1
                    Log.warning("Known NTFS volume \(stableIdentity) at \(identifier) is no longer present; removing stale managed state")
                } else {
                    retained[stableIdentity] = state
                }
            }
        }
        guard !recoveredVolumes.isEmpty || removedCount > 0 else {
            return nil
        }

        Log.warning("Global NTFS scan failed; refreshing \(recoveredVolumes.count) known NTFS volume(s) directly, removing \(removedCount) absent or reformatted volume(s), and retaining \(retained.count) previous state(s): \(scanError.localizedDescription)")
        return reconcile(volumes: recoveredVolumes, retaining: retained)
    }

    private func reconcile(
        volumes: [DiskVolume],
        retaining siblings: [String: ManagedVolumeState]? = nil
    ) -> ReconcileResult {
        let previousMutationDependencyReport = mutationDependencyReport
        mutationDependencyReport = nil
        defer {
            mutationDependencyReport = previousMutationDependencyReport
        }

        invalidateMountObservationCache()
        let consoleUser = ConsoleUser.current()
        var newStates: [String: ManagedVolumeState] = [:]
        var lastError = ""

        for volume in volumes {
            let id = volume.stableIdentity
            if !volume.isMounted, driveEjections.holds(volume) {
                newStates[id] = externallyEjectedState(for: volume)
                continue
            }
            if !userEjectedStableIdentities.contains(id) {
                knownVolumesByStableIdentity[id] = volume
            }

            if userEjectedStableIdentities.contains(id) {
                newStates[id] = userEjectedState(for: volume)
                continue
            }

            if !shouldAttempt(for: id) {
                if let previous = knownStates[id] {
                    newStates[id] = previous
                }
                continue
            }

            do {
                let resultState = try Shell.runtimeMetrics.measureStage(identifier: "volume_convergence") {
                    try convergeVolume(volume: volume, consoleUser: consoleUser)
                }
                if resultState.mode == .unmounted, driveEjections.holds(volume) {
                    newStates[id] = externallyEjectedState(for: volume)
                    continue
                }
                newStates[id] = resultState
                if resultState.mode == .readWrite, resultState.reason.isEmpty {
                    recordVerifiedMountFingerprint(for: resultState)
                } else {
                    verifiedMountFingerprints.removeValue(forKey: id)
                }
                if resultState.mode == .unmounted && !resultState.reason.isEmpty {
                    lastError = resultState.reason
                    Log.warning("Reconcile reported \(id) unmounted: \(resultState.reason)")
                }
                if resultState.mode != .readWrite {
                    clearDurabilityEvidence(id)
                }
                clearBackoff(id)
            } catch {
                if driveEjections.holds(volume), !volume.isMounted {
                    newStates[id] = externallyEjectedState(for: volume)
                    continue
                }
                invalidateDependencyReportCache()
                let delay = registerFailure(id)
                let reason = "\(error.localizedDescription). retry in \(Int(delay))s"
                lastError = reason
                Log.warning("Reconcile failed for \(id): \(reason)")

                newStates[id] = ManagedVolumeState(
                    volume: volume,
                    mode: .unmounted,
                    reason: reason,
                    lastTransitionAt: Date()
                )
            }
        }

        // A partial inventory names the siblings it could not refresh. A full
        // inventory may retain omitted volumes only with a live managed mount.
        for (id, state) in siblings ?? knownStates where newStates[id] == nil {
            guard !newStates.values.contains(where: { $0.deviceIdentifier == state.deviceIdentifier }) else {
                continue
            }
            if let retained = retainedAfterRefresh(state, partial: siblings != nil) {
                newStates[id] = retained
            }
        }
        for id in knownStates.keys where newStates[id] == nil {
            clearTracking(for: id)
            knownVolumesByStableIdentity.removeValue(forKey: id)
        }
        knownStates = newStates
        return reconcileResult(from: newStates, lastError: lastError)
    }

    private func retainedAfterRefresh(_ state: ManagedVolumeState, partial: Bool) -> ManagedVolumeState? {
        guard state.mode == .readWrite else { return partial ? state : nil }
        if isKnownNTFSAccessWritableState(state) {
            guard !state.mountPoint.isEmpty else {
                return partial ? state.transition(mode: .unmounted, reason: "Managed mount point is missing") : nil
            }
            let observation = observeMountPoint(state.mountPoint, deviceIdentifier: state.deviceIdentifier)
            if !observation.exists || !observation.isActiveForDevice {
                if !partial, observation.unavailable,
                   let verified = verifiedMountFingerprints[state.stableIdentity],
                   scanner.stillListsMount(verified) {
                    return degradedStateAfterUnverifiedMount(
                        state, reason: "The drive is still mounted, but its current write status could not be verified."
                    )
                }
                guard partial, let reason = collapsedManagedMountReason(for: state) else { return nil }
                return state.transition(mode: .unmounted, reason: reason)
            }
        } else if !partial {
            return nil
        }
        guard verifiedMountFingerprintMatches(state) else {
            return degradedStateAfterUnverifiedMount(
                state,
                reason: "Unable to verify the mounted filesystem fingerprint during refresh; refusing to retain green read-write state"
            )
        }
        if !partial {
            Log.warning("Retaining active NTFS Access mount \(state.stableIdentity) at \(state.mountPoint) after scan omitted it")
        }
        return state
    }

    private func reconcileResult(from states: [String: ManagedVolumeState], lastError initialLastError: String) -> ReconcileResult {
        let orderedStates = states.values.sorted { $0.deviceIdentifier < $1.deviceIdentifier }
        let degradedCount = orderedStates.reduce(into: 0) { count, state in
            if state.mode == .readOnly {
                count += 1
            }
        }
        let warnings = orderedStates
            .filter { $0.mode == .readWrite && !$0.reason.isEmpty }
        let unmountedIssue = orderedStates.first {
            $0.mode == .unmounted
                && !$0.reason.isEmpty
                && !isUserEjectedReason($0.reason)
        }
        var lastError = initialLastError
        if lastError.isEmpty, let unmountedIssue {
            lastError = unmountedIssue.reason
        }
        let health: ServiceHealth
        if !lastError.isEmpty {
            health = .error
        } else if degradedCount > 0 {
            health = .degradedReadOnly
        } else if !warnings.isEmpty {
            health = .warning
        } else {
            health = .healthy
        }

        return ReconcileResult(
            volumes: orderedStates,
            health: health,
            lastError: lastError,
            managedVolumeCount: states.count,
            degradedVolumeCount: degradedCount,
            warningCount: warnings.count,
            lastWarning: warnings.first?.reason ?? ""
        )
    }

    private func convergeVolume(
        volume: DiskVolume,
        consoleUser: ConsoleUser
    ) throws -> ManagedVolumeState {
        guard let mounter else {
            throw AppError(message: "mounter unavailable")
        }

        if volume.isMounted && volume.isWritable {
            if let staleManagedState = staleManagedMountState(for: volume, consoleUser: consoleUser) {
                if let previous = knownStates[volume.stableIdentity],
                   let retainedState = retainedKnownReadWriteStateAfterTransientManagedMountProbeFailure(
                    previous: previous,
                    currentVolume: volume,
                    reason: staleManagedState.reason,
                    consoleUser: consoleUser
                   ) {
                    return retainedState
                }
                Log.warning("Managed mount for \(volume.stableIdentity) appears collapsed; forcing remount")
                return try remountCollapsedManagedVolume(
                    volume: volume,
                    fallbackState: staleManagedState,
                    consoleUser: consoleUser,
                    using: mounter
                )
            }

            transientManagedMountProbeFailures.remove(volume.stableIdentity)
            if let verificationFailure = unverifiedWritableState(
                for: volume,
                consoleUser: consoleUser,
                fallbackReason: "Volume reported writable, but NTFS Access could not verify signed-in user write access"
            ) {
                Log.warning("Writable verification failed for \(volume.stableIdentity): \(verificationFailure.reason)")
                if let retainedState = readWriteStateRetainedAfterTransientProbeTimeout(
                    volume: volume,
                    verificationFailure: verificationFailure
                ) {
                    clearNativeReadOnlyFallback(volume.stableIdentity)
                    confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
                    return retainedState
                }

                if shouldAttemptManagedRecoveryAfterWriteFailure(
                    volume: volume,
                    verificationFailure: verificationFailure
                ) {
                    Log.warning("Managed write probe failed hard for \(volume.stableIdentity); attempting one controlled remount")
                    return try remountCollapsedManagedVolume(
                        volume: volume,
                        fallbackState: verificationFailure,
                        consoleUser: consoleUser,
                        using: mounter
                    )
                }

                if verificationFailure.mode == .readWrite {
                    clearNativeReadOnlyFallback(volume.stableIdentity)
                    if mountConfiguration.isManagedMountPoint(volume.mountPoint) || volume.isManagedByNTFSAccessBundle {
                        confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
                    }
                } else {
                    nativeReadOnlyFallback.insert(volume.stableIdentity)
                    confirmedWritableNTFSAccessDevices.remove(volume.stableIdentity)
                }
                return verificationFailure
            }

            clearNativeReadOnlyFallback(volume.stableIdentity)
            if mountConfiguration.isManagedMountPoint(volume.mountPoint) || volume.isManagedByNTFSAccessBundle {
                confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
            }
            return ManagedVolumeState(
                volume: volume,
                mode: .readWrite,
                reason: "",
                lastTransitionAt: Date()
            )
        }

        if volume.isMounted && !volume.isWritable {
            let isManagedReadOnlyMount = mountConfiguration.isManagedMountPoint(volume.mountPoint)
                || volume.isManagedByNTFSAccessBundle
            if isManagedReadOnlyMount {
                if let previous = knownStates[volume.stableIdentity],
                   previous.mode == .readWrite,
                   isKnownNTFSAccessWritableState(previous),
                   let verifiedState = verifiedMountedUserWritableState(
                    for: volume,
                    consoleUser: consoleUser,
                    unverifiedReason: "Managed NTFS Access mount reported read-only, but signed-in user write verification failed"
                   ) {
                    clearNativeReadOnlyFallback(volume.stableIdentity)
                    confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
                    transientManagedMountProbeFailures.remove(volume.stableIdentity)
                    return verifiedState
                }

                Log.warning("Managed NTFS Access mount for \(volume.stableIdentity) is read-only; forcing writable remount")
                return try takeOverNativeReadOnlyVolume(
                    volume: volume,
                    consoleUser: consoleUser,
                    using: mounter
                )
            }

            switch nativeReadOnlyTakeoverDecision(for: volume, using: mounter) {
            case .attempt(let preflightProbeResult, let rawDeviceReadable):
                return try takeOverNativeReadOnlyVolume(
                    volume: volume,
                    consoleUser: consoleUser,
                    using: mounter,
                    preflightProbeResult: preflightProbeResult,
                    preflightRawDeviceReadable: rawDeviceReadable
                )
            case .wait:
                break
            }

            let hadFallback = nativeReadOnlyFallback.contains(volume.stableIdentity)
            nativeReadOnlyFallback.insert(volume.stableIdentity)
            clearBackoff(volume.stableIdentity)
            return ManagedVolumeState(
                volume: volume,
                mode: .readOnly,
                reason: readOnlyMountReason(
                    for: volume,
                    hadFallback: hadFallback,
                    previousReason: knownStates[volume.stableIdentity]?.reason
                ),
                lastTransitionAt: Date()
            )
        }

        invalidateNativeReadOnlyProbe(for: volume.stableIdentity)
        let workingVolume = try revalidatedVolumeForMutation(
            volume,
            operation: "mounting"
        )

        let writableMountAttempt = attemptWritablePreferredPath(
            volume: workingVolume,
            user: consoleUser,
            using: mounter
        )
        var probeResult = ProbeResult(safeForWrite: true, reason: "writable mount completed")
        var fallbackReason = ""
        var userWriteProbePassed = false

        switch writableMountAttempt {
        case .mounted(let verified):
            userWriteProbePassed = verified
        case .safetyFailure(let result):
            probeResult = result
            if isRawDiskAccessDeniedMessage(probeResult.reason) {
                do {
                    try mountNativeReadOnlyRevalidated(workingVolume, using: mounter)
                } catch {
                    throw AppError(
                        message: "macOS denied raw disk access to \(volume.deviceNode). Native macOS read-only restore also failed: \(error.localizedDescription)"
                    )
                }
                let refreshed = try verifiedRefreshedVolume(
                    afterMounting: volume,
                    operation: "verifying native read-only restoration"
                )
                nativeReadOnlyFallback.insert(volume.stableIdentity)
                deferNativeReadOnlyTakeover(volume.stableIdentity)
                clearBackoff(volume.stableIdentity)
                return ManagedVolumeState(
                    volume: refreshed,
                    mode: refreshed.isMounted ? .readOnly : .unmounted,
                    reason: "Native macOS read-only mount retained because raw disk access is not authorized. Grant Full Disk Access to NTFS Access.app, then reconnect the drive.",
                    lastTransitionAt: Date()
                )
            }

            do {
                _ = try mountReadOnlyRevalidated(workingVolume, user: consoleUser, using: mounter)
            } catch {
                throw error
            }
        case .mountFailure(let error):
            if error is NTFSWorkerExitError { throw error }
            Log.warning("Writable mount failed for \(volume.stableIdentity); falling back to read-only: \(error.localizedDescription)")
            fallbackReason = "Writable mount failed; fell back to read-only: \(error.localizedDescription)"
            do {
                _ = try mountReadOnlyRevalidated(workingVolume, user: consoleUser, using: mounter)
            } catch {
                if error is NTFSWorkerExitError { throw error }
                let ntfsAccessReadOnlyError = error
                Log.warning("NTFS Access read-only mount failed for \(volume.stableIdentity); restoring native read-only: \(ntfsAccessReadOnlyError.localizedDescription)")
                do {
                    try mountNativeReadOnlyRevalidated(workingVolume, using: mounter)
                } catch {
                    throw AppError(
                        message: "NTFS Access mount failed: \(fallbackReason). Native macOS read-only restore also failed: \(error.localizedDescription)"
                    )
                }
                let refreshed = try verifiedRefreshedVolume(
                    afterMounting: workingVolume,
                    operation: "verifying native read-only restoration"
                )
                return restoredNativeReadOnlyState(
                    refreshed: refreshed,
                    fallbackReason: fallbackReason,
                    nativeRestoreError: ntfsAccessReadOnlyError
                )
            }
        }

        let refreshed = refreshedStateAfterMount(
            deviceIdentifier: workingVolume.deviceIdentifier,
            fallbackVolume: workingVolume,
            fallbackMountPoint: mountConfiguration.mountPoint(for: workingVolume),
            expectedWritable: probeResult.safeForWrite && fallbackReason.isEmpty
        )
        let mode: VolumeMode
        var reason = fallbackReason.isEmpty ? (probeResult.safeForWrite ? "" : probeResult.reason) : fallbackReason

        if !refreshed.isMounted {
            mode = .unmounted
            if reason.isEmpty {
                reason = "mount command returned success but volume not mounted"
            }
        } else if userWriteProbePassed, refreshed.isMounted, refreshed.isWritable {
            clearNativeReadOnlyFallback(volume.stableIdentity)
            confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
            return ManagedVolumeState(
                volume: refreshed.mergingVerifiedDisplayMetadata(from: volume),
                mode: .readWrite,
                reason: "",
                lastTransitionAt: Date()
            )
        } else if let verifiedState = verifiedWritableState(
            for: refreshed,
            consoleUser: consoleUser,
            unverifiedReason: "mount command returned success but writable access could not be verified"
        ) {
            clearNativeReadOnlyFallback(volume.stableIdentity)
            mode = .readWrite
            reason = ""
            return verifiedState
        } else {
            let verificationFailure = unverifiedWritableState(
                for: refreshed,
                consoleUser: consoleUser,
                fallbackReason: "mount command returned success but writable access could not be verified"
            )
            if let verificationFailure, verificationFailure.mode == .readWrite {
                clearNativeReadOnlyFallback(volume.stableIdentity)
                confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
                return verificationFailure
            }
            nativeReadOnlyFallback.insert(volume.stableIdentity)
            mode = .readOnly
            if reason.isEmpty {
                reason = verificationFailure?.reason ?? "volume mounted read-only"
            }
        }

        return ManagedVolumeState(
            volume: refreshed.mergingVerifiedDisplayMetadata(from: volume),
            mode: mode,
            reason: reason,
            lastTransitionAt: Date()
        )
    }

    private func takeOverNativeReadOnlyVolume(
        volume: DiskVolume,
        consoleUser: ConsoleUser,
        using mounter: VolumeMounting,
        preflightProbeResult: ProbeResult? = nil,
        preflightRawDeviceReadable: Bool? = nil
    ) throws -> ManagedVolumeState {
        let probeResult = preflightProbeResult
            ?? cachedNativeReadOnlyProbeResult(for: volume, at: now())
        guard probeResult.safeForWrite
            || isRawDiskAccessDeniedMessage(probeResult.reason)
            || isTransientRawDeviceBusyMessage(probeResult.reason) else {
            nativeReadOnlyFallback.insert(volume.stableIdentity)
            clearBackoff(volume.stableIdentity)
            return ManagedVolumeState(
                volume: volume,
                mode: .readOnly,
                reason: probeResult.reason,
                lastTransitionAt: Date()
            )
        }

        let canUseRegisteredPersonality = formatterPersonalityIsReady()
        let rawDeviceReadable = preflightRawDeviceReadable
            ?? mounter.canReadRawDevice(volume.deviceNode)
        guard canUseRegisteredPersonality || rawDeviceReadable else {
            return rawAccessDeniedNativeReadOnlyState(for: volume)
        }

        do {
            try ensureUnmounted(volume: volume, using: mounter)
        } catch {
            if error is NTFSWorkerExitError { throw error }
            nativeReadOnlyFallback.insert(volume.stableIdentity)
            clearBackoff(volume.stableIdentity)
            return ManagedVolumeState(
                volume: volume,
                mode: .readOnly,
                reason: "Native macOS read-only mount retained because NTFS Access could not unmount it for takeover: \(error.localizedDescription)",
                lastTransitionAt: Date()
            )
        }

        let unmounted = try unmountedStateAfterTakeoverUnmount(for: volume)

        guard probeResult.safeForWrite else {
            let bypassableProbeFailure = isRawDiskAccessDeniedMessage(probeResult.reason)
                || isTransientRawDeviceBusyMessage(probeResult.reason)
            if bypassableProbeFailure, formatterPersonalityIsReady() {
                do {
                    try mountWritablePreferredPath(volume: unmounted, user: consoleUser, using: mounter)
                    let refreshed = refreshedStateAfterMount(
                        deviceIdentifier: volume.deviceIdentifier,
                        fallbackVolume: unmounted,
                        fallbackMountPoint: mountConfiguration.mountPoint(for: unmounted),
                        expectedWritable: true
                    )
                    if let verifiedState = verifiedWritableState(
                        for: refreshed,
                        consoleUser: consoleUser,
                        unverifiedReason: "Registered writable takeover after raw probe denial could not be verified"
                    ) {
                        clearNativeReadOnlyFallback(volume.stableIdentity)
                        clearBackoff(volume.stableIdentity)
                        return verifiedState
                    }
                } catch {
                    if error is NTFSWorkerExitError { throw error }
                    Log.warning("Registered writable takeover after raw probe denial failed for \(volume.stableIdentity): \(error.localizedDescription)")
                    nativeReadOnlyFallback.insert(volume.stableIdentity)
                    deferNativeReadOnlyTakeover(volume.stableIdentity)
                    clearBackoff(volume.stableIdentity)
                }
            }

            try mountNativeReadOnlyRevalidated(unmounted, using: mounter)
            let refreshed = refreshedStateAfterMount(
                deviceIdentifier: volume.deviceIdentifier,
                fallbackVolume: unmounted,
                fallbackMountPoint: "/Volumes/\(volume.volumeName)",
                expectedWritable: false
            )
            nativeReadOnlyFallback.insert(volume.stableIdentity)
            if isRawDiskAccessDeniedMessage(probeResult.reason) {
                deferNativeReadOnlyTakeover(volume.stableIdentity)
            }
            clearBackoff(volume.stableIdentity)
            return ManagedVolumeState(
                volume: refreshed,
                mode: .readOnly,
                reason: "Native macOS read-only mount retained because writable NTFS takeover was blocked by macOS raw disk access policy: \(probeResult.reason)",
                lastTransitionAt: Date()
            )
        }

        var fallbackReason = ""
        do {
            try mountWritablePreferredPath(volume: unmounted, user: consoleUser, using: mounter)
        } catch {
            if error is NTFSWorkerExitError { throw error }
            Log.warning("Writable takeover failed for \(volume.stableIdentity); falling back to NTFS Access read-only: \(error.localizedDescription)")
            fallbackReason = "Writable takeover failed; fell back to NTFS Access read-only: \(error.localizedDescription)"
            if isRawDiskAccessDeniedMessage(error.localizedDescription) {
                nativeReadOnlyFallback.insert(volume.stableIdentity)
                deferNativeReadOnlyTakeover(volume.stableIdentity)
                clearBackoff(volume.stableIdentity)
                do {
                    try mountNativeReadOnlyRevalidated(unmounted, using: mounter)
                } catch {
                    throw AppError(
                        message: "\(fallbackReason). Native macOS read-only restore also failed: \(error.localizedDescription)"
                    )
                }
                let refreshed = refreshedStateAfterMount(
                    deviceIdentifier: volume.deviceIdentifier,
                    fallbackVolume: unmounted,
                    fallbackMountPoint: "/Volumes/\(volume.volumeName)",
                    expectedWritable: false
                )
                return ManagedVolumeState(
                    volume: refreshed,
                    mode: refreshed.isMounted ? .readOnly : .unmounted,
                    reason: "Native macOS read-only mount retained because writable NTFS takeover was blocked by macOS raw disk access policy: \(error.localizedDescription)",
                    lastTransitionAt: Date()
                )
            }
            do {
                _ = try mountReadOnlyRevalidated(unmounted, user: consoleUser, using: mounter)
            } catch {
                if error is NTFSWorkerExitError { throw error }
                Log.warning("NTFS Access read-only takeover failed for \(volume.stableIdentity); restoring native read-only: \(error.localizedDescription)")
                try mountNativeReadOnlyRevalidated(unmounted, using: mounter)
                let refreshed = refreshedStateAfterMount(
                    deviceIdentifier: volume.deviceIdentifier,
                    fallbackVolume: unmounted,
                    fallbackMountPoint: "/Volumes/\(volume.volumeName)",
                    expectedWritable: false
                )
                nativeReadOnlyFallback.insert(volume.stableIdentity)
                clearBackoff(volume.stableIdentity)
                return ManagedVolumeState(
                    volume: refreshed,
                    mode: .readOnly,
                    reason: "NTFS Access takeover failed; restored native macOS read-only mount: \(error.localizedDescription)",
                    lastTransitionAt: Date()
                )
            }
        }

        let refreshed = refreshedStateAfterMount(
            deviceIdentifier: volume.deviceIdentifier,
            fallbackVolume: unmounted,
            fallbackMountPoint: mountConfiguration.mountPoint(for: unmounted),
            expectedWritable: true
        )
        if let verifiedState = verifiedWritableState(
            for: refreshed,
            consoleUser: consoleUser,
            unverifiedReason: "NTFS Access takeover did not produce a verified writable mount"
        ) {
            clearNativeReadOnlyFallback(volume.stableIdentity)
            clearBackoff(volume.stableIdentity)
            confirmedWritableNTFSAccessDevices.insert(refreshed.stableIdentity)
            return verifiedState
        }

        return readOnlyOrUnmountedStateAfterTakeover(
            refreshed: refreshed,
            fallbackReason: fallbackReason.isEmpty ? "NTFS Access takeover did not produce a writable mount" : fallbackReason
        )
    }

    private func rawAccessDeniedNativeReadOnlyState(for volume: DiskVolume) -> ManagedVolumeState {
        nativeReadOnlyFallback.insert(volume.stableIdentity)
        deferNativeReadOnlyTakeover(volume.stableIdentity)
        clearBackoff(volume.stableIdentity)
        return ManagedVolumeState(
            volume: volume,
            mode: .readOnly,
            reason: "Native macOS read-only mount retained because raw disk access is not authorized. If NTFS Access.app is already enabled in Full Disk Access, remove it, add /Applications/NTFS Access.app again, then retry.",
            lastTransitionAt: Date()
        )
    }

    private func restoredNativeReadOnlyState(
        refreshed: DiskVolume,
        fallbackReason: String,
        nativeRestoreError: Error
    ) -> ManagedVolumeState {
        let reason: String
        if !fallbackReason.isEmpty {
            reason = "\(fallbackReason). Restored native macOS read-only mount after NTFS Access read-only fallback failed: \(nativeRestoreError.localizedDescription)"
        } else {
            reason = "NTFS Access mount failed; restored native macOS read-only mount: \(nativeRestoreError.localizedDescription)"
        }
        return readOnlyOrUnmountedStateAfterTakeover(refreshed: refreshed, fallbackReason: reason)
    }

    private func readOnlyOrUnmountedStateAfterTakeover(
        refreshed: DiskVolume,
        fallbackReason: String
    ) -> ManagedVolumeState {
        nativeReadOnlyFallback.insert(refreshed.stableIdentity)
        confirmedWritableNTFSAccessDevices.remove(refreshed.stableIdentity)
        clearBackoff(refreshed.stableIdentity)
        return ManagedVolumeState(
            volume: refreshed,
            mode: refreshed.isMounted ? .readOnly : .unmounted,
            reason: fallbackReason,
            lastTransitionAt: Date()
        )
    }

    private func readOnlyMountReason(
        for volume: DiskVolume,
        hadFallback: Bool,
        previousReason: String? = nil
    ) -> String {
        if hadFallback {
            if let previousReason, !previousReason.isEmpty {
                return previousReason
            }
            return "Native macOS read-only mount retained after writable takeover failed"
        }

        if mountConfiguration.isManagedMountPoint(volume.mountPoint) {
            return "NTFS volume mounted read-only by NTFS Access"
        }

        return "NTFS volume is mounted read-only outside the NTFS Access managed mountpoint"
    }

    // Finder may have ejected the disk while a scan was verifying identity or
    // trying another mount method. Check again at each mutation boundary.
    private func checkForEject(_ volume: DiskVolume) throws {
        if driveEjections.holds(volume) {
            throw AppError(message: "Drive eject requested. Automatic mounting paused.")
        }
    }

    @discardableResult
    private func mountWritablePreferredPath(
        volume: DiskVolume,
        user: ConsoleUser,
        using mounter: VolumeMounting
    ) throws -> Bool {
        try requireReadyDependenciesForMutation()
        // Callers have already performed a durable-identity refresh. The
        // block-device binder repeats the attachment/geometry check immediately
        // before opening the device, so another diskutil info here only adds
        // latency to the same mutation transaction.
        var currentVolume = volume
        var needsFreshVolumeAfterRegisteredAttempt = false
        if shouldUseRegisteredFilesystemPersonality(for: currentVolume) {
            try checkForEject(currentVolume)
            do {
                invalidateMountObservationCache()
                do {
                    try mounter.mountUsingRegisteredPersonality(
                        volume: currentVolume,
                        readOnly: false
                    )
                } catch {
                    deferRegisteredMountRetry(for: volume.stableIdentity)
                    throw error
                }
                invalidateMountObservationCache()
                let refreshed = try revalidatedVolumeForMutation(
                    volume,
                    operation: "verifying registered read-write mount"
                )
                switch registeredWritableMountVerification(refreshed, by: user) {
                case .passed:
                    clearRegisteredMountRetry(for: volume.stableIdentity)
                    confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
                    return true
                case .mountedButUserWriteProbeFailed:
                    return false
                case .unusable:
                    deferRegisteredMountRetry(for: volume.stableIdentity)
                    break
                }

                let mountPoint = refreshed.mountPoint ?? "(none)"
                Log.warning("Registered filesystem mount for \(volume.stableIdentity) completed but is not writable and user-accessible at \(mountPoint); retrying direct NTFS Access path")
                if refreshed.isMounted {
                    invalidateMountObservationCache()
                    try ensureUnmounted(volume: refreshed, using: mounter)
                    invalidateMountObservationCache()
                    needsFreshVolumeAfterRegisteredAttempt = true
                } else {
                    currentVolume = refreshed
                }
            } catch {
                if error is NTFSWorkerExitError { throw error }
                invalidateMountObservationCache()
                let refreshed = try revalidatedVolumeForMutation(
                    volume,
                    operation: "recovering from registered mount failure"
                )
                // Disk Arbitration can finish its own mount while the daemon
                // is binding the device. A stale request must not disconnect
                // a verified mount that Finder has already started using.
                if refreshed.isManagedByNTFSAccessBundle, refreshed.isMounted, refreshed.isWritable {
                    switch registeredWritableMountVerification(refreshed, by: user) {
                    case .passed:
                        clearRegisteredMountRetry(for: volume.stableIdentity)
                        confirmedWritableNTFSAccessDevices.insert(volume.stableIdentity)
                        return true
                    case .mountedButUserWriteProbeFailed:
                        return false
                    case .unusable:
                        break
                    }
                }
                Log.warning("Registered filesystem mount failed for \(volume.stableIdentity); retrying direct NTFS Access path: \(error.localizedDescription)")
                if refreshed.isMounted {
                    invalidateMountObservationCache()
                    try ensureUnmounted(volume: refreshed, using: mounter)
                    invalidateMountObservationCache()
                    needsFreshVolumeAfterRegisteredAttempt = true
                } else {
                    currentVolume = refreshed
                }
            }
        }

        if needsFreshVolumeAfterRegisteredAttempt {
            currentVolume = try revalidatedVolumeForMutation(
                volume,
                operation: "starting direct read-write mount"
            )
        }
        guard !currentVolume.isMounted else {
            throw AppError(message: "Volume \(volume.deviceIdentifier) became mounted before the direct read-write mount could start")
        }
        invalidateMountObservationCache()
        if let boundSafetyMounter = mounter as? BoundWriteSafetyMounting {
            try checkForEject(currentVolume)
            _ = try boundSafetyMounter.mountReadWriteWithBoundSafety(volume: currentVolume, user: user)
        } else {
            let probeResult = probe.checkWriteSafety(deviceNode: currentVolume.deviceNode)
            guard probeResult.safeForWrite else {
                throw WritableMountSafetyError(
                    deviceIdentifier: currentVolume.deviceIdentifier,
                    probeResult: probeResult
                )
            }
            try checkForEject(currentVolume)
            _ = try mounter.mountReadWrite(volume: currentVolume, user: user)
        }
        invalidateMountObservationCache()
        return false
    }

    private func attemptWritablePreferredPath(
        volume: DiskVolume,
        user: ConsoleUser,
        using mounter: VolumeMounting
    ) -> WritableMountAttempt {
        do {
            let userWriteProbePassed = try mountWritablePreferredPath(
                volume: volume,
                user: user,
                using: mounter
            )
            return .mounted(userWriteProbePassed: userWriteProbePassed)
        } catch let error as WritableMountSafetyError {
            return .safetyFailure(error.probeResult)
        } catch {
            return .mountFailure(error)
        }
    }

    private func registeredWritableMountVerification(
        _ volume: DiskVolume,
        by consoleUser: ConsoleUser
    ) -> RegisteredWritableMountVerification {
        if let mountPoint = volume.mountPoint,
           mountConfiguration.isManagedMountPoint(mountPoint),
           !isManagedMountPointAccessible(mountPoint, to: consoleUser) {
            return .unusable
        }
        guard volume.isMounted, volume.isWritable else {
            return .unusable
        }
        if let state = unverifiedWritableState(
            for: volume,
            consoleUser: consoleUser,
            fallbackReason: "registered filesystem mount is not verified writable"
        ) {
            return state.mode == .readWrite
                ? .mountedButUserWriteProbeFailed
                : .unusable
        }
        return .passed
    }

    private func recoverCollapsedKnownManagedVolume(
        state: ManagedVolumeState,
        consoleUser: ConsoleUser,
        using mounter: VolumeMounting
    ) throws -> ManagedVolumeState {
        guard let expectedVolume = knownVolumesByStableIdentity[state.stableIdentity] else {
            throw AppError(message: "could not recover the previously verified device identity for \(state.stableIdentity)")
        }
        let authoritativeCurrent = try scanner.info(for: state.deviceIdentifier)
        guard authoritativeCurrent.isNTFS,
              volume(authoritativeCurrent, matchesStableIdentity: state.stableIdentity),
              expectedVolume.matchesDurableIdentity(of: authoritativeCurrent) else {
            throw AppError(message: "could not verify current identity for \(state.stableIdentity) at \(state.deviceIdentifier)")
        }
        let currentVolume = authoritativeCurrent
            .mergingVerifiedDisplayMetadata(from: expectedVolume)

        if !currentVolume.isMounted, driveEjections.holds(currentVolume) {
            return externallyEjectedState(for: currentVolume.copyWithStableIdentity(state.stableIdentity))
        }
        let probeResult = probe.checkWriteSafety(deviceNode: currentVolume.deviceNode)
        guard probeResult.safeForWrite else {
            throw AppError(message: "writable recovery safety probe failed for \(state.stableIdentity): \(probeResult.reason)")
        }

        try ensureUnmounted(volume: currentVolume, using: mounter)

        let volume = DiskVolume(
            deviceIdentifier: currentVolume.deviceIdentifier,
            deviceNode: currentVolume.deviceNode,
            stableIdentity: state.stableIdentity,
            volumeUUID: currentVolume.volumeUUID,
            diskUUID: currentVolume.diskUUID,
            mediaUUID: currentVolume.mediaUUID,
            physicalDriveIdentity: currentVolume.physicalDriveIdentity,
            parentWholeDisk: currentVolume.parentWholeDisk,
            parentWholeDiskName: currentVolume.parentWholeDiskName,
            partitionMapPartitionOffset: currentVolume.partitionMapPartitionOffset,
            size: currentVolume.size,
            volumeName: currentVolume.volumeName,
            mediaName: currentVolume.mediaName,
            filesystemType: currentVolume.filesystemType,
            filesystemName: currentVolume.filesystemName,
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: currentVolume.isInternal
        )
        let staleMountPoint = state.mountPoint.isEmpty
            ? mountConfiguration.mountPoint(for: volume)
            : state.mountPoint
        guard !staleMountPoint.isEmpty else {
            throw AppError(message: "could not determine a managed mount point for \(state.stableIdentity)")
        }
        let mountVolume = try revalidatedVolumeForMutation(
            volume,
            operation: "recovering managed read-write mount"
        )
        guard !mountVolume.isMounted else {
            throw AppError(message: "Volume \(volume.deviceIdentifier) became mounted before managed recovery could start")
        }
        try checkForEject(mountVolume)
        _ = try mounter.mountReadWrite(volume: mountVolume, user: consoleUser)

        let refreshed = refreshedStateAfterMount(
            deviceIdentifier: currentVolume.deviceIdentifier,
            fallbackVolume: volume,
            fallbackMountPoint: mountConfiguration.mountPoint(for: volume),
            expectedWritable: true
        )
        if let verifiedState = verifiedWritableState(
            for: refreshed,
            consoleUser: consoleUser,
            unverifiedReason: "Managed mount recovery did not produce a verified writable mount"
        ) {
            confirmedWritableNTFSAccessDevices.insert(state.stableIdentity)
            nativeReadOnlyFallback.remove(state.stableIdentity)
            return verifiedState
        }

        return ManagedVolumeState(
            deviceIdentifier: currentVolume.deviceIdentifier,
            stableIdentity: state.stableIdentity,
            parentWholeDisk: state.parentWholeDisk,
            parentWholeDiskName: state.parentWholeDiskName,
            volumeName: state.volumeName,
            mountPoint: refreshed.mountPoint ?? state.mountPoint,
            isExternal: state.isExternal,
            mode: refreshed.isMounted ? .readOnly : .unmounted,
            reason: "Managed mount recovery did not produce a writable mount",
            lastTransitionAt: Date()
        )
    }

    private func unmountedStateAfterTakeoverUnmount(for volume: DiskVolume) throws -> DiskVolume {
        let refreshed = try scanner.info(for: volume.deviceIdentifier)
        guard refreshed.isNTFS,
              self.volume(refreshed, matchesStableIdentity: volume.stableIdentity),
              volume.matchesDurableIdentity(of: refreshed) else {
            throw AppError(message: "Volume identity changed after unmounting \(volume.deviceIdentifier); refusing writable takeover")
        }
        guard !refreshed.isMounted else {
            throw AppError(message: "Volume \(volume.deviceIdentifier) is still mounted after the takeover unmount")
        }
        return refreshed
            .mergingVerifiedDisplayMetadata(from: volume)
            .copyWithStableIdentity(volume.stableIdentity)
            .copyForMountState(mountPoint: nil, isMounted: false, isWritable: false)
    }

    private func refreshedStateAfterMount(
        deviceIdentifier: String,
        fallbackVolume: DiskVolume,
        fallbackMountPoint: String,
        expectedWritable: Bool
    ) -> DiskVolume {
        if let refreshed = try? scanner.info(for: deviceIdentifier),
           volume(refreshed, matchesStableIdentity: fallbackVolume.stableIdentity),
           fallbackVolume.matchesDurableIdentity(of: refreshed) {
            // Disk Arbitration can lag a successful mount. Reuse fresh identity,
            // but require the kernel's exact filesystem and flags for mount state.
            if !refreshed.isMounted, refreshed.isNTFS, refreshed.hasDurableIdentity {
                let observation = scanner.mountedObservation(at: fallbackMountPoint)
                if let fingerprint = observation.fingerprint,
                   fingerprint.filesystemType.lowercased().contains("fuse"),
                   fingerprintMatchesVolume(
                       fingerprint, deviceIdentifier: deviceIdentifier,
                       mountPoint: fallbackMountPoint
                   ),
                   let writable = observation.isWritable {
                    return refreshed
                        .mergingVerifiedDisplayMetadata(from: fallbackVolume)
                        .copyWithStableIdentity(fallbackVolume.stableIdentity)
                        .copyForMountState(
                            mountPoint: fallbackMountPoint, isMounted: true,
                            isWritable: writable, hasAuthoritativeMountState: true
                        )
                }
            }
            return refreshed
                .mergingVerifiedDisplayMetadata(from: fallbackVolume)
                .copyWithStableIdentity(fallbackVolume.stableIdentity)
        }

        let expectedMode = expectedWritable ? "writable" : "read-only"
        Log.warning("Disk state for \(fallbackVolume.stableIdentity) could not be refreshed after \(expectedMode) mount; reporting provisional state as unverified")
        return fallbackVolume.copyForMountState(
            mountPoint: fallbackMountPoint,
            isMounted: false,
            isWritable: false
        )
    }

    private func shouldUseRegisteredFilesystemPersonality(for volume: DiskVolume) -> Bool {
        guard volume.isManagedByNTFSAccessBundle || formatterPersonalityIsReady() else {
            return false
        }

        guard registeredMountFailureCooldown > 0,
              let nextAttempt = nextRegisteredMountAttemptAt[volume.stableIdentity] else {
            return true
        }

        guard now() >= nextAttempt else {
            return false
        }
        nextRegisteredMountAttemptAt.removeValue(forKey: volume.stableIdentity)
        return true
    }

    private func deferRegisteredMountRetry(for stableIdentity: String) {
        guard registeredMountFailureCooldown > 0 else {
            return
        }
        nextRegisteredMountAttemptAt[stableIdentity] = now().addingTimeInterval(registeredMountFailureCooldown)
    }

    private func clearRegisteredMountRetry(for stableIdentity: String) {
        nextRegisteredMountAttemptAt.removeValue(forKey: stableIdentity)
    }

    private func formatterPersonalityIsReady() -> Bool {
        let report = currentDependencyReport()
        return report.formatterBundleInstalled
            && report.formatterPersonalityRegistered
            && report.formatterProbeOrders.contains { _, order in order <= 1_000 }
    }

    private func currentDependencyReport(forceRefresh: Bool = false) -> DependencyReport {
        let currentDate = now()
        if !forceRefresh,
           dependencyReportCacheTTL > 0,
           let cachedDependencyReport,
           let cachedDependencyReportAt,
           currentDate.timeIntervalSince(cachedDependencyReportAt) < dependencyReportCacheTTL {
            return cachedDependencyReport
        }

        let report = dependencyCheck()
        cachedDependencyReport = report
        cachedDependencyReportAt = currentDate
        return report
    }

    private func invalidateDependencyReportCache() {
        cachedDependencyReport = nil
        cachedDependencyReportAt = nil
        mutationDependencyReport = nil
    }

    private func requireReadyDependenciesForMutation() throws {
        let report: DependencyReport
        if let mutationDependencyReport {
            report = mutationDependencyReport
        } else {
            report = currentDependencyReport(forceRefresh: true)
            mutationDependencyReport = report
        }
        guard report.ntfs3gPath != nil,
              report.macFUSEHelperPath != nil,
              report.mountReady else {
            let detail = report.mountIssues.joined(separator: "; ")
            throw AppError(
                message: detail.isEmpty
                    ? "NTFS Access dependencies are not ready for a mount mutation"
                    : detail
            )
        }
    }

    private func isKnownNTFSAccessWritableState(_ state: ManagedVolumeState) -> Bool {
        mountConfiguration.isManagedMountPoint(state.mountPoint)
            || confirmedWritableNTFSAccessDevices.contains(state.stableIdentity)
    }

    private func readWriteStateRetainedAfterTransientProbeTimeout(
        volume: DiskVolume,
        verificationFailure: ManagedVolumeState
    ) -> ManagedVolumeState? {
        guard isTransientWriteProbeTimeout(verificationFailure.reason),
              let previous = knownStates[volume.stableIdentity],
              previous.mode == .readWrite,
              isKnownNTFSAccessWritableState(previous),
              volume.isMounted,
              volume.isWritable,
              let mountPoint = volume.mountPoint,
              !mountPoint.isEmpty else {
            return nil
        }

        let observation = observeMountPoint(
            mountPoint,
            deviceIdentifier: volume.deviceIdentifier
        )
        guard observation.exists,
              observation.isActiveForDevice,
              verifiedMountFingerprintMatches(
                  previous,
                  currentVolume: volume,
                  observedFingerprint: observation.fingerprint
              ) else {
            return nil
        }

        transientManagedMountProbeFailures.remove(volume.stableIdentity)
        let warning = "Writable verification timed out while the volume was busy; retaining the last verified NTFS Access read-write state"
        Log.warning("\(warning) for \(volume.stableIdentity)")
        return ManagedVolumeState(
            volume: volume,
            mountPoint: mountPoint,
            mode: .readWrite,
            reason: warning,
            lastTransitionAt: previous.lastTransitionAt
        )
    }

    private func isTransientWriteProbeTimeout(_ reason: String) -> Bool {
        let lowercased = reason.lowercased()
        let isWriteProbeFailure = lowercased.contains("signed-in user write probe failed")
            || lowercased.contains("actual writes are failing")
        let isTimeout = lowercased.contains("timed out")
            || lowercased.contains("timeout")
            || lowercased.contains("command timed out")
            || lowercased.contains("not responding")
        return isWriteProbeFailure && isTimeout
    }

    private func retainedKnownReadWriteStateAfterTransientManagedMountProbeFailure(
        previous: ManagedVolumeState,
        currentVolume: DiskVolume?,
        reason: String,
        consoleUser: ConsoleUser
    ) -> ManagedVolumeState? {
        guard previous.mode == .readWrite,
              isKnownNTFSAccessWritableState(previous),
              !previous.mountPoint.isEmpty else {
            return nil
        }

        let currentDeviceIdentifier = currentVolume?.deviceIdentifier ?? previous.deviceIdentifier
        let observation = observeMountPoint(
            previous.mountPoint,
            deviceIdentifier: currentDeviceIdentifier
        )
        guard observation.exists, observation.isActiveForDevice else {
            return nil
        }

        if let currentVolume,
           let currentMountPoint = currentVolume.mountPoint,
           currentVolume.isMounted,
           currentVolume.isWritable,
           !currentMountPoint.isEmpty,
           currentMountPoint != previous.mountPoint {
            return nil
        }

        if !verifiedMountFingerprintMatches(
            previous,
            currentVolume: currentVolume,
            observedFingerprint: observation.fingerprint
        ) {
            return degradedStateAfterUnverifiedMount(
                previous,
                currentVolume: currentVolume,
                reason: "Unable to verify the mounted filesystem fingerprint after a transient probe failure; refusing to retain green read-write state"
            )
        }

        guard transientManagedMountProbeFailures.insert(previous.stableIdentity).inserted else {
            return nil
        }

        let warning = "Managed mount state probe was temporarily inconclusive; retaining the last verified NTFS Access read-write state"
        Log.warning("\(warning) for \(previous.stableIdentity): \(reason)")
        return ManagedVolumeState(
            deviceIdentifier: currentVolume?.deviceIdentifier ?? previous.deviceIdentifier,
            stableIdentity: previous.stableIdentity,
            parentWholeDisk: currentVolume?.parentWholeDisk ?? previous.parentWholeDisk,
            parentWholeDiskName: currentVolume?.parentWholeDiskName ?? previous.parentWholeDiskName,
            volumeName: currentVolume?.volumeName ?? previous.volumeName,
            mountPoint: currentVolume?.mountPoint ?? previous.mountPoint,
            isExternal: currentVolume?.isExternal ?? previous.isExternal,
            mode: .readWrite,
            reason: warning,
            lastTransitionAt: previous.lastTransitionAt
        )
    }

    private func nativeReadOnlyTakeoverDecision(
        for volume: DiskVolume,
        using mounter: VolumeMounting
    ) -> NativeReadOnlyTakeoverDecision {
        guard nativeReadOnlyFallback.contains(volume.stableIdentity) else {
            return .attempt(preflightProbeResult: nil, rawDeviceReadable: nil)
        }

        let currentDate = now()
        let probeResult = cachedNativeReadOnlyProbeResult(for: volume, at: currentDate)
        guard probeResult.safeForWrite else {
            guard isRawDiskAccessDeniedMessage(probeResult.reason) else {
                return .wait
            }

            guard let nextAttempt = nextNativeReadOnlyTakeoverAttemptAt[volume.stableIdentity] else {
                return .attempt(preflightProbeResult: probeResult, rawDeviceReadable: nil)
            }

            return currentDate >= nextAttempt
                ? .attempt(preflightProbeResult: probeResult, rawDeviceReadable: nil)
                : .wait
        }

        if formatterPersonalityIsReady() {
            if let nextAttempt = nextNativeReadOnlyTakeoverAttemptAt[volume.stableIdentity],
               currentDate < nextAttempt {
                return .wait
            }
            return .attempt(preflightProbeResult: probeResult, rawDeviceReadable: nil)
        }

        if shouldCheckRawAccessReadiness(for: volume.stableIdentity) {
            let rawDeviceReadable = mounter.canReadRawDevice(volume.deviceNode)
            if rawDeviceReadable {
                clearNativeReadOnlyRetryDelay(volume.stableIdentity)
                return .attempt(
                    preflightProbeResult: probeResult,
                    rawDeviceReadable: true
                )
            }
            deferRawAccessReadinessCheck(volume.stableIdentity)
            if let nextAttempt = nextNativeReadOnlyTakeoverAttemptAt[volume.stableIdentity],
               currentDate < nextAttempt {
                return .wait
            }
            return .attempt(
                preflightProbeResult: probeResult,
                rawDeviceReadable: false
            )
        }

        return .attempt(preflightProbeResult: probeResult, rawDeviceReadable: nil)
    }

    private func cachedNativeReadOnlyProbeResult(
        for volume: DiskVolume,
        at currentDate: Date
    ) -> ProbeResult {
        let identity = nativeReadOnlyProbeIdentity(for: volume)
        if nativeReadOnlyProbeCacheTTL > 0,
           let cached = nativeReadOnlyProbeCache[volume.stableIdentity],
           cached.identity == identity,
           currentDate >= cached.checkedAt,
           currentDate.timeIntervalSince(cached.checkedAt) < nativeReadOnlyProbeCacheTTL {
            return cached.result
        }

        let result = probe.checkWriteSafety(deviceNode: volume.deviceNode)
        if nativeReadOnlyProbeCacheTTL > 0 {
            nativeReadOnlyProbeCache[volume.stableIdentity] = NativeReadOnlyProbeCacheEntry(
                identity: identity,
                result: result,
                checkedAt: currentDate
            )
        } else {
            nativeReadOnlyProbeCache.removeValue(forKey: volume.stableIdentity)
        }
        return result
    }

    private func nativeReadOnlyProbeIdentity(for volume: DiskVolume) -> String {
        [
            volume.intrinsicStableIdentity,
            volume.deviceNode,
            volume.volumeUUID ?? "",
            volume.diskUUID ?? "",
            volume.mediaUUID ?? "",
            volume.physicalDriveIdentity ?? "",
            volume.partitionMapPartitionOffset.map(String.init) ?? "",
            volume.size.map(String.init) ?? "",
            volume.filesystemType ?? "",
            volume.mountPoint ?? ""
        ].joined(separator: "\u{1f}")
    }

    private func deferNativeReadOnlyTakeover(_ deviceIdentifier: String) {
        let currentDate = now()
        nextNativeReadOnlyTakeoverAttemptAt[deviceIdentifier] = currentDate.addingTimeInterval(nativeReadOnlyTakeoverRetryInterval)
        nextRawAccessReadinessCheckAt[deviceIdentifier] = currentDate.addingTimeInterval(rawAccessReadinessCheckInterval)
    }

    private func shouldCheckRawAccessReadiness(for deviceIdentifier: String) -> Bool {
        guard rawAccessReadinessCheckInterval > 0 else {
            return true
        }

        guard let nextCheck = nextRawAccessReadinessCheckAt[deviceIdentifier] else {
            return true
        }

        return now() >= nextCheck
    }

    private func deferRawAccessReadinessCheck(_ deviceIdentifier: String) {
        nextRawAccessReadinessCheckAt[deviceIdentifier] = now().addingTimeInterval(rawAccessReadinessCheckInterval)
    }

    private func clearNativeReadOnlyRetryDelay(_ deviceIdentifier: String) {
        nextNativeReadOnlyTakeoverAttemptAt.removeValue(forKey: deviceIdentifier)
        nextRawAccessReadinessCheckAt.removeValue(forKey: deviceIdentifier)
    }

    private func clearNativeReadOnlyFallback(_ deviceIdentifier: String) {
        nativeReadOnlyFallback.remove(deviceIdentifier)
        clearNativeReadOnlyRetryDelay(deviceIdentifier)
        invalidateNativeReadOnlyProbe(for: deviceIdentifier)
    }

    private func invalidateNativeReadOnlyProbe(for stableIdentity: String) {
        nativeReadOnlyProbeCache.removeValue(forKey: stableIdentity)
    }

    private func clearDurabilityEvidence(_ stableIdentity: String) {
        lastSuccessfulWriteProbeAt.removeValue(forKey: stableIdentity)
    }

    private func remountCollapsedManagedVolume(
        volume: DiskVolume,
        fallbackState: ManagedVolumeState,
        consoleUser: ConsoleUser,
        using mounter: VolumeMounting
    ) throws -> ManagedVolumeState {
        do {
            try ensureUnmounted(volume: volume, using: mounter)
            let unmountedRaw = try scanner.info(for: volume.deviceIdentifier)
            guard volume.matchesDurableIdentity(of: unmountedRaw),
                  unmountedRaw.isNTFS,
                  self.volume(unmountedRaw, matchesStableIdentity: volume.stableIdentity),
                  !unmountedRaw.isMounted else {
                throw AppError(message: "Volume identity or mount state changed after unmounting \(volume.deviceIdentifier)")
            }
            let unmounted = unmountedRaw
                .mergingVerifiedDisplayMetadata(from: volume)
                .copyWithStableIdentity(volume.stableIdentity)
            try mountWritablePreferredPath(volume: unmounted, user: consoleUser, using: mounter)
            let refreshedRaw = try scanner.info(for: volume.deviceIdentifier)
            guard volume.matchesDurableIdentity(of: refreshedRaw),
                  refreshedRaw.isNTFS,
                  self.volume(refreshedRaw, matchesStableIdentity: volume.stableIdentity) else {
                throw AppError(message: "Volume identity changed after remounting \(volume.deviceIdentifier)")
            }
            let refreshed = refreshedRaw
                .mergingVerifiedDisplayMetadata(from: volume)
                .copyWithStableIdentity(volume.stableIdentity)
            if !refreshed.isMounted || !refreshed.isWritable {
                return ManagedVolumeState(
                    volume: refreshed,
                    mode: refreshed.isMounted ? .readOnly : .unmounted,
                    reason: "Managed mount recovery did not produce a writable mount",
                    lastTransitionAt: Date()
                )
            }

            if let verificationFailure = unverifiedWritableState(
                for: refreshed,
                consoleUser: consoleUser,
                fallbackReason: "Managed mount recovery did not produce a verified writable mount"
            ) {
                return verificationFailure
            }

            let verifiedState = ManagedVolumeState(
                volume: refreshed,
                mode: .readWrite,
                reason: "",
                lastTransitionAt: Date()
            )
            nativeReadOnlyFallback.remove(volume.stableIdentity)
            clearBackoff(volume.stableIdentity)
            return verifiedState
        } catch {
            throw AppError(message: "\(fallbackState.reason). Remount recovery failed: \(error.localizedDescription)")
        }
    }

    private func isRawDiskAccessDeniedMessage(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        let mentionsDisk = lowercased.contains("/dev/disk") || lowercased.contains("/dev/rdisk")
        let denied = lowercased.contains("operation not permitted")
            || lowercased.contains("permission denied")
            || lowercased.contains("denied raw disk access")
            || lowercased.contains("raw disk access")
        return mentionsDisk && denied
    }

    private func isTransientRawDeviceBusyMessage(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        let mentionsDisk = lowercased.contains("/dev/disk") || lowercased.contains("/dev/rdisk")
        let busy = lowercased.contains("resource busy") || lowercased.contains("device busy")
        return mentionsDisk && busy
    }

    private func isDiskArbitrationTimeout(_ error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("diskutil")
            && (
                message.contains("timed out")
                    || message.contains("timeout")
                    || message.contains("not responding")
            )
    }

    private func staleManagedMountState(for volume: DiskVolume, consoleUser: ConsoleUser) -> ManagedVolumeState? {
        let isManagedMountPoint = mountConfiguration.isManagedMountPoint(volume.mountPoint)
        let isNTFSAccessMount = isManagedMountPoint
            || volume.isManagedByNTFSAccessBundle
            || confirmedWritableNTFSAccessDevices.contains(volume.stableIdentity)
        guard isNTFSAccessMount else {
            return nil
        }

        guard let mountPoint = volume.mountPoint, !mountPoint.isEmpty else {
            return nil
        }

        let observation = observeMountPoint(
            mountPoint,
            deviceIdentifier: volume.deviceIdentifier
        )
        let exists = observation.exists
        let activeMount = observation.exists && observation.isActiveForDevice
        if activeMount && (!isManagedMountPoint || isManagedMountPointAccessible(mountPoint, to: consoleUser)) {
            return nil
        }

        clearBackoff(volume.stableIdentity)
        let reason: String
        if !exists {
            reason = "NTFS Access managed mount point is missing; the filesystem mount likely collapsed and needs remount"
        } else if !activeMount {
            reason = "NTFS Access managed mount point is not an active filesystem mount; the filesystem mount likely collapsed and needs remount"
        } else {
            reason = "NTFS Access managed mount point is not accessible to the signed-in user; the filesystem mount likely needs remount"
        }
        return ManagedVolumeState(
            volume: volume,
            mountPoint: mountPoint,
            mode: .unmounted,
            reason: reason,
            lastTransitionAt: Date()
        )
    }

    private func isManagedMountPointAccessible(_ mountPoint: String, to consoleUser: ConsoleUser) -> Bool {
        var statBuffer = stat()
        guard stat(mountPoint, &statBuffer) == 0 else {
            Log.warning("Managed mount point stat failed for \(mountPoint)")
            return false
        }

        let mode = statBuffer.st_mode
        let ownerCanAccess = statBuffer.st_uid == consoleUser.uid && (mode & S_IRWXU) == S_IRWXU
        let groupCanAccess = statBuffer.st_gid == consoleUser.gid && (mode & S_IRWXG) == S_IRWXG
        let everyoneCanAccess = (mode & S_IRWXO) == S_IRWXO
        let accessible = ownerCanAccess || groupCanAccess || everyoneCanAccess
        if !accessible {
            Log.warning("Managed mount point \(mountPoint) permissions do not allow uid \(consoleUser.uid) gid \(consoleUser.gid): owner=\(statBuffer.st_uid) group=\(statBuffer.st_gid) mode=\(String(mode & 0o777, radix: 8))")
        }
        return accessible
    }

    private func verifiedWritableState(
        for volume: DiskVolume,
        consoleUser: ConsoleUser,
        unverifiedReason: String
    ) -> ManagedVolumeState? {
        guard volume.isMounted, volume.isWritable else {
            return nil
        }

        return verifiedMountedUserWritableState(
            for: volume,
            consoleUser: consoleUser,
            unverifiedReason: unverifiedReason
        )
    }

    private func verifiedMountedUserWritableState(
        for volume: DiskVolume,
        consoleUser: ConsoleUser,
        unverifiedReason: String
    ) -> ManagedVolumeState? {
        guard volume.isMounted else {
            return nil
        }

        if let failure = unverifiedWritableState(
            for: volume,
            consoleUser: consoleUser,
            fallbackReason: unverifiedReason
        ) {
            Log.warning("Writable verification failed for \(volume.stableIdentity): \(failure.reason)")
            return failure.mode == .readWrite ? failure : nil
        }

        return ManagedVolumeState(
            volume: volume,
            mode: .readWrite,
            reason: "",
            lastTransitionAt: Date()
        )
    }

    private func unverifiedWritableState(
        for volume: DiskVolume,
        consoleUser: ConsoleUser,
        fallbackReason: String
    ) -> ManagedVolumeState? {
        guard let mountPoint = volume.mountPoint, !mountPoint.isEmpty else {
            return ManagedVolumeState(
                volume: volume,
                mountPoint: "",
                mode: .unmounted,
                reason: "\(fallbackReason): missing mount point",
                lastTransitionAt: Date()
            )
        }

        let observation = observeMountPoint(
            mountPoint,
            deviceIdentifier: volume.deviceIdentifier
        )
        guard observation.isActiveForDevice else {
            return ManagedVolumeState(
                volume: volume,
                mountPoint: mountPoint,
                mode: .unmounted,
                reason: "\(fallbackReason): mount point is not backed by \(volume.deviceNode)",
                lastTransitionAt: Date()
            )
        }

        if canReuseSuccessfulWriteProbe(
            for: volume,
            mountPoint: mountPoint,
            observation: observation
        ) {
            return nil
        }

        if case let .failure(error) = mountPointWriteProbe(mountPoint, consoleUser) {
            lastSuccessfulWriteProbeAt.removeValue(forKey: volume.stableIdentity)
            let detail = error.localizedDescription
            let lowercased = detail.lowercased()
            let explicitlyReadOnly = lowercased.contains("read-only file system")
                || lowercased.contains("read only file system")
                || lowercased.contains("erofs")
            let reportsWritable = volume.isMounted && volume.isWritable && !explicitlyReadOnly
            let reason: String
            let mode: VolumeMode
            if reportsWritable && (lowercased.contains("no space left") || lowercased.contains("enospc")) {
                reason = "Volume remains mounted read-write, but it has no free space: \(detail)"
                mode = .readWrite
            } else if reportsWritable && (lowercased.contains("quota") || lowercased.contains("edquot")) {
                reason = "Volume remains mounted read-write, but its write quota is exhausted: \(detail)"
                mode = .readWrite
            } else if reportsWritable && (
                lowercased.contains("permission denied")
                    || lowercased.contains("operation not permitted")
                    || lowercased.contains("eacces")
                    || lowercased.contains("eperm")
            ) {
                reason = "Volume remains mounted read-write, but filesystem permissions or ACLs denied the signed-in user write probe: \(detail)"
                mode = .readWrite
            } else if explicitlyReadOnly {
                reason = "\(fallbackReason): signed-in user write probe failed at \(mountPoint): \(detail)"
                mode = .readOnly
            } else {
                reason = "\(fallbackReason): signed-in user write probe failed at \(mountPoint): \(detail)"
                mode = .unmounted
            }
            return ManagedVolumeState(
                volume: volume,
                mountPoint: mountPoint,
                mode: mode,
                reason: reason,
                lastTransitionAt: Date()
            )
        }

        lastSuccessfulWriteProbeAt[volume.stableIdentity] = now()
        return nil
    }

    private func canReuseSuccessfulWriteProbe(
        for volume: DiskVolume,
        mountPoint: String,
        observation: MountObservation
    ) -> Bool {
        guard writeProbeRevalidationInterval > 0,
              volume.isMounted,
              volume.isWritable,
              let previous = knownStates[volume.stableIdentity],
              previous.mode == .readWrite,
              previous.mountPoint == mountPoint,
              observation.isActiveForDevice,
              verifiedMountFingerprintMatches(
                previous,
                currentVolume: volume,
                observedFingerprint: observation.fingerprint
              ),
              let lastProbeAt = lastSuccessfulWriteProbeAt[volume.stableIdentity] else {
            return false
        }
        return now().timeIntervalSince(lastProbeAt) < writeProbeRevalidationInterval
    }

    private func shouldAttemptManagedRecoveryAfterWriteFailure(
        volume: DiskVolume,
        verificationFailure: ManagedVolumeState
    ) -> Bool {
        guard verificationFailure.mode == .unmounted,
              volume.isMounted,
              volume.isWritable,
              mountConfiguration.isManagedMountPoint(volume.mountPoint) || volume.isManagedByNTFSAccessBundle,
              !isTransientWriteProbeTimeout(verificationFailure.reason) else {
            return false
        }
        return true
    }

    private func shouldAttempt(for identifier: String) -> Bool {
        guard let nextRetryAt = nextRetryAt[identifier] else {
            return true
        }
        return now() >= nextRetryAt
    }

    private func registerFailure(_ identifier: String) -> TimeInterval {
        let count = (failureCount[identifier] ?? 0) + 1
        failureCount[identifier] = count

        let delay = min(300, pow(2.0, Double(min(count, 8))))
        nextRetryAt[identifier] = now().addingTimeInterval(delay)
        return delay
    }

    private func clearBackoff(_ identifier: String) {
        failureCount.removeValue(forKey: identifier)
        nextRetryAt.removeValue(forKey: identifier)
    }

    private func externallyEjectedState(for volume: DiskVolume) -> ManagedVolumeState {
        let id = volume.stableIdentity
        let displayVolume = knownVolumesByStableIdentity[id].map {
            volume.mergingVerifiedDisplayMetadata(from: $0)
        } ?? volume
        knownVolumesByStableIdentity[id] = displayVolume
        clearTracking(for: id)
        return ManagedVolumeState(
            volume: displayVolume, mountPoint: "", mode: .unmounted,
            reason: Self.driveHoldReason,
            lastTransitionAt: now()
        )
    }

    private func userEjectedState(for volume: DiskVolume) -> ManagedVolumeState {
        ManagedVolumeState(
            volume: volume,
            mountPoint: "",
            mode: .unmounted,
            reason: Self.partitionEjectedReason,
            lastTransitionAt: Date()
        )
    }

    private func isUserEjectedReason(_ reason: String) -> Bool {
        reason.localizedCaseInsensitiveContains("user unmounted")
            || reason.localizedCaseInsensitiveContains("user ejected")
    }

    private func volumesWithDisambiguatedDuplicateIdentities(_ volumes: [DiskVolume]) -> [DiskVolume] {
        let physicallyBound = volumes.map { volume in
            let preferredIdentity = preferredStableIdentity(for: volume)
            return preferredIdentity == volume.stableIdentity
                ? volume
                : volume.copyWithStableIdentity(preferredIdentity)
        }
        let duplicates = duplicateStableIdentities(in: physicallyBound)
        guard !duplicates.isEmpty else {
            return physicallyBound
        }

        return physicallyBound.map { volume in
            guard duplicates.contains(volume.stableIdentity) else {
                return volume
            }
            return volume.copyWithStableIdentity(disambiguatedStableIdentity(for: volume))
        }
    }

    private func duplicateStableIdentities(in volumes: [DiskVolume]) -> Set<String> {
        var counts: [String: Int] = [:]
        for volume in volumes {
            counts[volume.stableIdentity, default: 0] += 1
        }
        return Set(counts.compactMap { identity, count in
            count > 1 ? identity : nil
        })
    }

    private func disambiguatedStableIdentity(for volume: DiskVolume) -> String {
        if volume.physicalDriveIdentity != nil {
            let parent = volume.parentWholeDisk ?? "unknown-parent"
            return "\(preferredStableIdentity(for: volume))-parent-\(parent)-device-\(volume.deviceIdentifier)"
        }
        let parent = volume.parentWholeDisk ?? "device-\(volume.deviceIdentifier)"
        let offset = volume.partitionMapPartitionOffset.map(String.init) ?? "unknown-offset"
        let size = volume.size.map(String.init) ?? "unknown-size"
        return "\(volume.intrinsicStableIdentity)-layout-\(parent)-\(offset)-\(size)"
    }

    private func preferredStableIdentity(for volume: DiskVolume) -> String {
        guard let physicalDriveIdentity = volume.physicalDriveIdentity,
              let offset = volume.partitionMapPartitionOffset,
              let size = volume.size else {
            return volume.stableIdentity
        }
        let intrinsicIdentity = volume.intrinsicStableIdentity == volume.deviceIdentifier
            ? "physicalvolume"
            : volume.intrinsicStableIdentity
        return "\(intrinsicIdentity)-physical-\(physicalDriveIdentity)-layout-\(offset)-\(size)"
    }

    private func revalidatedVolumeForMutation(
        _ expected: DiskVolume,
        operation: String
    ) throws -> DiskVolume {
        let current = try scanner.info(for: expected.deviceIdentifier)
        guard current.isNTFS,
              current.deviceIdentifier == expected.deviceIdentifier,
              volume(current, matchesStableIdentity: expected.stableIdentity),
              mutationIdentityMatches(expected: expected, current: current),
              !configuration.manageExternalOnly || current.isExternal else {
            throw AppError(
                message: "Current device identity for \(expected.deviceIdentifier) could not be verified before \(operation); refusing to target a possibly replaced disk"
            )
        }
        return current
            .mergingVerifiedDisplayMetadata(from: expected)
            .copyWithStableIdentity(expected.stableIdentity)
    }

    private func mutationIdentityMatches(expected: DiskVolume, current: DiskVolume) -> Bool {
        expected.matchesDurableIdentity(of: current)
    }

    private func verifiedRefreshedVolume(
        afterMounting expected: DiskVolume,
        operation: String
    ) throws -> DiskVolume {
        let current = try scanner.info(for: expected.deviceIdentifier)
        guard current.isNTFS,
              volume(current, matchesStableIdentity: expected.stableIdentity),
              expected.matchesDurableIdentity(of: current) else {
            throw AppError(
                message: "Current device identity for \(expected.deviceIdentifier) could not be verified while \(operation); refusing to report a possibly replaced disk"
            )
        }
        return current
            .mergingVerifiedDisplayMetadata(from: expected)
            .copyWithStableIdentity(expected.stableIdentity)
    }

    private func mountReadOnlyRevalidated(
        _ expected: DiskVolume,
        user: ConsoleUser,
        using mounter: VolumeMounting
    ) throws -> String {
        try requireReadyDependenciesForMutation()
        let current = try revalidatedVolumeForMutation(expected, operation: "mounting read-only")
        guard !current.isMounted else {
            throw AppError(message: "Volume \(expected.deviceIdentifier) became mounted before the read-only mount could start")
        }
        invalidateMountObservationCache()
        try checkForEject(current)
        let mountPoint = try mounter.mountReadOnly(volume: current, user: user)
        invalidateMountObservationCache()
        return mountPoint
    }

    private func mountNativeReadOnlyRevalidated(
        _ expected: DiskVolume,
        using mounter: VolumeMounting
    ) throws {
        let current = try revalidatedVolumeForMutation(expected, operation: "restoring native read-only access")
        guard !current.isMounted else {
            throw AppError(message: "Volume \(expected.deviceIdentifier) became mounted before native read-only recovery could start")
        }
        invalidateMountObservationCache()
        try checkForEject(current)
        try mounter.mountNativeReadOnly(volume: current)
        invalidateMountObservationCache()
    }

    private func volume(_ volume: DiskVolume, matchesStableIdentity expectedIdentity: String) -> Bool {
        volume.stableIdentity == expectedIdentity
            || volume.intrinsicStableIdentity == expectedIdentity
            || preferredStableIdentity(for: volume) == expectedIdentity
            || disambiguatedStableIdentity(for: volume) == expectedIdentity
    }

    private func mountPointIsActiveForDevice(_ mountPoint: String, deviceIdentifier: String) -> Bool {
        observeMountPoint(
            mountPoint,
            deviceIdentifier: deviceIdentifier
        ).isActiveForDevice
    }

    private func recordVerifiedMountFingerprint(for state: ManagedVolumeState) {
        guard !state.mountPoint.isEmpty,
              let fingerprint = observeMountPoint(
                state.mountPoint,
                deviceIdentifier: state.deviceIdentifier
              ).fingerprint,
              fingerprintMatchesVolume(fingerprint, deviceIdentifier: state.deviceIdentifier, mountPoint: state.mountPoint) else {
            verifiedMountFingerprints.removeValue(forKey: state.stableIdentity)
            return
        }
        verifiedMountFingerprints[state.stableIdentity] = fingerprint
    }

    private func verifiedMountFingerprintMatches(
        _ state: ManagedVolumeState,
        currentVolume: DiskVolume? = nil,
        observedFingerprint: MountedFilesystemFingerprint? = nil
    ) -> Bool {
        let mountPoint = currentVolume?.mountPoint ?? state.mountPoint
        let deviceIdentifier = currentVolume?.deviceIdentifier ?? state.deviceIdentifier
        let currentFingerprint = observedFingerprint
            ?? observeMountPoint(mountPoint, deviceIdentifier: deviceIdentifier).fingerprint
        guard state.mode == .readWrite,
              !state.mountPoint.isEmpty,
              let expectedFingerprint = verifiedMountFingerprints[state.stableIdentity],
              let currentFingerprint,
              currentFingerprint == expectedFingerprint,
              fingerprintMatchesVolume(
                currentFingerprint,
                deviceIdentifier: deviceIdentifier,
                mountPoint: mountPoint
              ) else {
            return false
        }

        if let currentVolume,
           let expectedVolume = knownVolumesByStableIdentity[state.stableIdentity] {
            return expectedVolume.matchesDurableIdentity(of: currentVolume)
        }
        return true
    }

    private func fingerprintMatchesVolume(
        _ fingerprint: MountedFilesystemFingerprint,
        deviceIdentifier: String,
        mountPoint: String
    ) -> Bool {
        let normalizedDevice = deviceIdentifier.hasPrefix("/dev/")
            ? String(deviceIdentifier.dropFirst("/dev/".count))
            : deviceIdentifier
        let expectedSources = ["/dev/\(normalizedDevice)", "/dev/r\(normalizedDevice)"]
        let filesystem = fingerprint.filesystemType.lowercased()
        return expectedSources.contains(fingerprint.source)
            && fingerprint.target == (mountPoint as NSString).standardizingPath
            && (filesystem.contains("fuse") || filesystem.contains("ntfs"))
            && (fingerprint.fsid0 != 0 || fingerprint.fsid1 != 0)
    }

    private static func defaultManagedMountPointIsActive(_ mountPoint: String) -> Bool {
        var statBuffer = statfs()
        guard statfs(mountPoint, &statBuffer) == 0 else {
            return false
        }

        let mountedOn = mountPointName(from: statBuffer)
        return normalizedPath(mountedOn) == normalizedPath(mountPoint)
    }

    private static func mountPointName(from statBuffer: statfs) -> String {
        var mountPointName = statBuffer.f_mntonname
        let capacity = MemoryLayout.size(ofValue: mountPointName)
        return withUnsafePointer(to: &mountPointName) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }

    private static func normalizedPath(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        if standardized.count > 1 && standardized.hasSuffix("/") {
            return String(standardized.dropLast())
        }
        return standardized
    }

    private func degradedStateAfterUnverifiedMount(
        _ state: ManagedVolumeState,
        currentVolume: DiskVolume? = nil,
        reason: String
    ) -> ManagedVolumeState {
        ManagedVolumeState(
            deviceIdentifier: currentVolume?.deviceIdentifier ?? state.deviceIdentifier,
            stableIdentity: state.stableIdentity,
            parentWholeDisk: currentVolume?.parentWholeDisk ?? state.parentWholeDisk,
            parentWholeDiskName: currentVolume?.parentWholeDiskName ?? state.parentWholeDiskName,
            volumeName: currentVolume?.volumeName ?? state.volumeName,
            mountPoint: currentVolume?.mountPoint ?? state.mountPoint,
            isExternal: currentVolume?.isExternal ?? state.isExternal,
            mode: .readWrite,
            reason: reason,
            lastTransitionAt: state.lastTransitionAt
        )
    }

    private static func defaultMountPointWriteProbe(
        mountPoint: String,
        consoleUser: ConsoleUser
    ) -> Result<Void, Error> {
        let probeName = ".ntfsaccess-write-probe-\(UUID().uuidString)"
        let probeURL = URL(fileURLWithPath: mountPoint, isDirectory: true)
            .appendingPathComponent(probeName)
        let probePath = probeURL.path
        let command = """
        set -e
        umask 077
        printf 'ntfsaccess-write-probe' > "$1"
        /bin/cat "$1" > /dev/null
        /bin/rm -f "$1"
        """

        do {
            _ = try Shell.runChecked(
                "/bin/launchctl",
                [
                    "asuser",
                    "\(consoleUser.uid)",
                    "/usr/bin/sudo",
                    "-n",
                    "-u",
                    "#\(consoleUser.uid)",
                    "-g",
                    "#\(consoleUser.gid)",
                    "/bin/sh",
                    "-c",
                    command,
                    "ntfsaccess-write-probe",
                    probePath
                ],
                timeout: 8
            )
            return .success(())
        } catch {
            try? FileManager.default.removeItem(at: probeURL)
            return .failure(error)
        }
    }

    private func confirmUnmounted(
        expected: DiskVolume,
        stableIdentity: String,
        volumeName: String
    ) throws {
        var lastMountedState: DiskVolume?

        for attempt in 0..<ejectConfirmationAttempts {
            if let mountPoint = expected.mountPoint,
               !mountPoint.isEmpty,
               try expectedMountIsStillPresent(
                deviceIdentifier: expected.deviceIdentifier,
                mountPoint: mountPoint
               ) {
                lastMountedState = lastMountedState ?? expected
            } else {
                let state = try scanner.info(for: expected.deviceIdentifier)
                guard expected.matchesDurableIdentity(of: state),
                      state.isNTFS,
                      volume(state, matchesStableIdentity: stableIdentity) else {
                    throw AppError(message: "Volume identity changed while confirming the eject of \(expected.deviceIdentifier)")
                }
                lastMountedState = state
                if !state.isMounted {
                    return
                }
            }
            if attempt + 1 < ejectConfirmationAttempts {
                sleep(ejectConfirmationPollInterval)
            }
        }

        // A timeout is an exceptional path. Re-read the durable identity once
        // before reporting failure so a replacement mount cannot be mistaken
        // for a slow detach.
        let finalState = try scanner.info(for: expected.deviceIdentifier)
        guard expected.matchesDurableIdentity(of: finalState),
              finalState.isNTFS,
              volume(finalState, matchesStableIdentity: stableIdentity) else {
            throw AppError(message: "Volume identity changed while confirming the eject of \(expected.deviceIdentifier)")
        }
        lastMountedState = finalState
        let finalMountStillPresent: Bool
        if let mountPoint = expected.mountPoint, !mountPoint.isEmpty {
            finalMountStillPresent = try expectedMountIsStillPresent(
                deviceIdentifier: expected.deviceIdentifier,
                mountPoint: mountPoint
            )
        } else {
            finalMountStillPresent = false
        }
        if !finalState.isMounted && !finalMountStillPresent {
            return
        }

        let mountPoint = lastMountedState?.mountPoint ?? "(unknown)"
        throw AppError(message: "\(volumeName) is still mounted at \(mountPoint) after the eject request.")
    }

    private func ensureUnmounted(volume: DiskVolume, using mounter: VolumeMounting) throws {
        // A successful or partial unmount changes the evidence that the cached
        // native read-only probe was based on; the next takeover decision must
        // inspect the current attachment again.
        invalidateNativeReadOnlyProbe(for: volume.stableIdentity)
        let maxAttempts = 6
        var lastMountedState: DiskVolume?

        for attempt in 0..<maxAttempts {
            let state = try scanner.info(for: volume.deviceIdentifier)
            guard volume.matchesDurableIdentity(of: state),
                  state.isNTFS,
                  self.volume(state, matchesStableIdentity: volume.stableIdentity) else {
                throw AppError(message: "Volume identity changed while unmounting \(volume.deviceIdentifier); refusing to unmount \(state.deviceIdentifier)")
            }
            lastMountedState = state
            if !state.isMounted {
                try mounter.waitForWorkerExit(volume: volume)
                return
            }

            invalidateMountObservationCache()
            try checkForEject(state)
            try mounter.unmount(volume: state, force: true)
            invalidateMountObservationCache()

            guard let mountPoint = state.mountPoint, !mountPoint.isEmpty else {
                throw AppError(message: "Unable to confirm \(volume.stableIdentity) unmounted because its mount point is unavailable")
            }

            let detached = try waitForExpectedMountToDetach(
                deviceIdentifier: volume.deviceIdentifier,
                mountPoint: mountPoint,
                timeout: 3,
                pollInterval: 0.25
            )
            let refreshed: DiskVolume
            do {
                refreshed = try scanner.info(for: volume.deviceIdentifier)
            } catch {
                throw AppError(message: "Unable to confirm \(volume.stableIdentity) unmounted after the unmount command: \(error.localizedDescription)")
            }
            guard volume.matchesDurableIdentity(of: refreshed),
                  refreshed.isNTFS,
                  self.volume(refreshed, matchesStableIdentity: volume.stableIdentity) else {
                throw AppError(message: "Volume identity changed while waiting for \(volume.deviceIdentifier) to unmount; refusing to continue")
            }
            lastMountedState = refreshed
            if !detached && !refreshed.isMounted {
                throw AppError(message: "The mount table still reports \(volume.deviceIdentifier) mounted after disk state reported it unmounted")
            }
            if detached && !refreshed.isMounted {
                return
            }

            if attempt < maxAttempts - 1 {
                sleep(0.5)
            }
        }

        let mountPoint = lastMountedState?.mountPoint ?? "(unknown)"
        throw AppError(message: "Volume \(volume.deviceIdentifier) stayed mounted at \(mountPoint) after force-unmount attempts")
    }

    private func waitForExpectedMountToDetach(
        deviceIdentifier: String,
        mountPoint: String,
        timeout: TimeInterval,
        pollInterval: TimeInterval
    ) throws -> Bool {
        let interval = max(0, pollInterval)
        let attempts = interval > 0
            ? max(1, Int(ceil(max(0, timeout) / interval)) + 1)
            : 1

        for attempt in 0..<attempts {
            let stillPresent = try expectedMountIsStillPresent(
                deviceIdentifier: deviceIdentifier,
                mountPoint: mountPoint
            )
            if !stillPresent {
                return true
            }
            if attempt + 1 < attempts {
                sleep(interval)
            }
        }
        return false
    }

    private func expectedMountIsStillPresent(
        deviceIdentifier: String,
        mountPoint: String
    ) throws -> Bool {
        guard let fingerprint = scanner.mountedFingerprint(at: mountPoint) else {
            return false
        }
        guard fingerprintMatchesVolume(
            fingerprint,
            deviceIdentifier: deviceIdentifier,
            mountPoint: mountPoint
        ) else {
            throw AppError(message: "A different filesystem is mounted at \(mountPoint) while confirming \(deviceIdentifier) unmounted")
        }
        return true
    }

    private func invalidateMountObservationCache() {
        mountObservationCache.removeAll(keepingCapacity: true)
    }

    private func observeMountPoint(
        _ mountPoint: String,
        deviceIdentifier: String
    ) -> MountObservation {
        let key = MountObservationKey(
            mountPoint: mountPoint,
            deviceIdentifier: deviceIdentifier
        )
        if let cached = mountObservationCache[key] {
            return cached
        }

        let mountedObservation = scanner.mountedObservation(at: mountPoint)
        let fingerprint = mountedObservation.fingerprint
        let fingerprintIsAtMountPoint = fingerprint?.target == (mountPoint as NSString).standardizingPath
        let exists = usesDefaultMountPathExistsProbe
            ? (fingerprintIsAtMountPoint || mountPathExists(mountPoint))
            : mountPathExists(mountPoint)
        let managedMountIsActive: Bool
        if usesDefaultManagedMountPointIsActiveProbe, fingerprintIsAtMountPoint {
            // DiskScanner's combined observation already came from statfs and
            // verified that this path is a mounted filesystem. Avoid a second
            // statfs call on the healthy reconciliation path.
            managedMountIsActive = true
        } else {
            managedMountIsActive = managedMountPointIsActive(mountPoint)
        }
        let mountedSource = mountedObservation.source
        let normalizedDevice = deviceIdentifier.hasPrefix("/dev/")
            ? String(deviceIdentifier.dropFirst("/dev/".count))
            : deviceIdentifier
        let isActiveForDevice = managedMountIsActive
            && (mountedSource == "/dev/\(normalizedDevice)"
                || mountedSource == "/dev/r\(normalizedDevice)")
        let observation = MountObservation(
            exists: exists,
            isActiveForDevice: isActiveForDevice,
            unavailable: fingerprint == nil && mountedSource == nil && mountedObservation.isWritable == nil,
            fingerprint: fingerprint
        )
        mountObservationCache[key] = observation
        return observation
    }

    private struct MountObservationKey: Hashable {
        let mountPoint: String
        let deviceIdentifier: String
    }

    private struct MountObservation {
        let exists: Bool
        let isActiveForDevice: Bool
        let unavailable: Bool
        let fingerprint: MountedFilesystemFingerprint?
    }
}

private extension ManagedVolumeState {
    func transition(mountPoint: String? = nil, mode: VolumeMode, reason: String) -> ManagedVolumeState {
        ManagedVolumeState(
            deviceIdentifier: deviceIdentifier, stableIdentity: stableIdentity,
            parentWholeDisk: parentWholeDisk, parentWholeDiskName: parentWholeDiskName,
            volumeName: volumeName, mountPoint: mountPoint ?? self.mountPoint, isExternal: isExternal,
            mode: mode, reason: reason, lastTransitionAt: Date()
        )
    }
}
