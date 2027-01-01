import Foundation
import Darwin
import NTFSAccessCore
import NTFSAccessShared

public final class MountdXPCService: NSObject, NSXPCListenerDelegate, NTFSAccessXPCProtocol {
    private let stateStore: DaemonStateStore
    private let runner: DaemonRunner
    private let settingsStore: DaemonSettingsStore
    private let orchestrator: NTFSOrchestrator
    private let authorizer: XPCMutatingAuthorizing
    private let connectionAuthorizer: XPCConnectionAuthorizing
    private let rateLimiter: XPCMutationRateLimiting
    private let directClientIdentityProvider: () -> XPCClientIdentity

    public convenience init(
        stateStore: DaemonStateStore,
        runner: DaemonRunner,
        settingsStore: DaemonSettingsStore,
        orchestrator: NTFSOrchestrator
    ) {
        self.init(
            stateStore: stateStore,
            runner: runner,
            settingsStore: settingsStore,
            orchestrator: orchestrator,
            authorizer: MutatingXPCAuthorizer(),
            connectionAuthorizer: XPCConnectionAuthorizer(),
            rateLimiter: XPCMutationRateLimiter(),
            directClientIdentityProvider: XPCClientIdentity.currentProcess
        )
    }

    init(
        stateStore: DaemonStateStore,
        runner: DaemonRunner,
        settingsStore: DaemonSettingsStore,
        orchestrator: NTFSOrchestrator,
        authorizer: XPCMutatingAuthorizing,
        connectionAuthorizer: XPCConnectionAuthorizing = XPCConnectionAuthorizer(),
        rateLimiter: XPCMutationRateLimiting,
        directClientIdentityProvider: @escaping () -> XPCClientIdentity = XPCClientIdentity.currentProcess
    ) {
        self.stateStore = stateStore
        self.runner = runner
        self.settingsStore = settingsStore
        self.orchestrator = orchestrator
        self.authorizer = authorizer
        self.connectionAuthorizer = connectionAuthorizer
        self.rateLimiter = rateLimiter
        self.directClientIdentityProvider = directClientIdentityProvider
    }

    // Configured before the listener starts. A missing policy rejects every connection.
    fileprivate var clientPolicy: XPCClientCodeSigningRequirement.Policy?

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let identity = XPCClientIdentity(connection: connection)
        let authorization = connectionAuthorizer.authorization(for: identity)
        guard authorization.allowed else {
            Log.warning("Rejected XPC connection from \(identity.logDescription): \(authorization.reason)")
            return false
        }
        guard let requirement = try? clientPolicy?.requirement(for: identity) else { return false }
        // Bind the XPC peer itself to its exact role-specific hash on every message.
        // A process path or a self-asserted bundle ID never establishes trust.
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = XPCInterfaceFactory.make()
        connection.exportedObject = MountdXPCSession(
            service: self,
            identity: identity
        )
        connection.resume()
        return true
    }

    public func getServiceState(_ reply: @escaping (ServiceStateDTO) -> Void) {
        reply(stateStore.currentServiceState())
    }

    public func getDashboardState(_ reply: @escaping (DashboardStateDTO) -> Void) {
        reply(stateStore.currentDashboardState())
    }

    public func installSignedUpdate(_ identifier: String, version: String, approval: Data,
                                    reply: @escaping (OperationResultDTO) -> Void) {
        installSignedUpdate(identifier, version: version, approval: approval,
                            client: directClientIdentityProvider(), reply: reply)
    }

    func installSignedUpdate(_ identifier: String, version: String, approval: Data,
                             client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        // This operation always requires fresh macOS approval, even for the
        // installed GUI. The caller supplies neither a path nor a user identity.
        guard client.uid != 0, client.uid == ConsoleUser.current().uid,
              connectionAuthorizer.authorization(for: client).allowed,
              let id = UUID(uuidString: identifier),
              version.utf8.count <= 29,
              version.range(of: #"^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$"#, options: .regularExpression) != nil,
              UpdateAuthorization.authorized(approval) else {
            reply(OperationResultDTO(success: false, message: "denied"))
            return
        }
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: NTFSAccessPaths.privilegedRuntimeCLIExecutablePath)
        worker.arguments = ["apply-signed-update", String(client.uid), id.uuidString, version]
        worker.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/root"]
        worker.standardOutput = FileHandle.nullDevice
        worker.standardError = FileHandle.nullDevice
        do {
            try worker.run()
            // Keep the daemon available for the worker's fresh disk-state query.
            let callback = UpdateReply(reply: reply)
            DispatchQueue.global(qos: .userInitiated).async {
                worker.waitUntilExit()
                callback.reply(OperationResultDTO(success: worker.terminationStatus == 0,
                                                  message: String(worker.terminationStatus)))
            }
        } catch { reply(OperationResultDTO(success: false, message: "failed")) }
    }

    private struct UpdateReply: @unchecked Sendable {
        let reply: (OperationResultDTO) -> Void
    }

    public func scanNow(_ reply: @escaping (OperationResultDTO) -> Void) {
        scanNow(client: directClientIdentityProvider(), reply: reply)
    }

    func scanNow(client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.scanNow, client: client, reply: reply) else {
            return
        }
        runner.scanNow(reason: "manual xpc")
        reply(OperationResultDTO(success: true, message: "scan queued"))
    }

    public func scanNowBlocking(_ reply: @escaping (OperationResultDTO) -> Void) {
        scanNowBlocking(client: directClientIdentityProvider(), reply: reply)
    }

    func scanNowBlocking(client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.scanNowBlocking, client: client, reply: reply) else {
            return
        }
        runner.scanNowBlocking(reason: "manual xpc blocking")
        reply(OperationResultDTO(success: true, message: "scan completed"))
    }

    public func retryMounts(_ reply: @escaping (OperationResultDTO) -> Void) {
        retryMounts(client: directClientIdentityProvider(), reply: reply)
    }

    func retryMounts(client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.retryMounts, client: client, reply: reply) else {
            return
        }
        orchestrator.resetRetryState()
        runner.scanNow(reason: "retry mounts after privacy or device state change")
        reply(OperationResultDTO(success: true, message: "retry queued"))
    }

    public func retryMountsBlocking(_ reply: @escaping (OperationResultDTO) -> Void) {
        retryMountsBlocking(client: directClientIdentityProvider(), reply: reply)
    }

    func retryMountsBlocking(client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.retryMountsBlocking, client: client, reply: reply) else {
            return
        }
        orchestrator.resetRetryState()
        runner.scanNowBlocking(reason: "retry mounts after privacy or device state change")
        reply(OperationResultDTO(success: true, message: "retry completed"))
    }

    public func ejectVolume(stableIdentity: String, reply: @escaping (OperationResultDTO) -> Void) {
        ejectVolume(stableIdentity: stableIdentity, client: directClientIdentityProvider(), reply: reply)
    }

    func ejectVolume(
        stableIdentity: String,
        client: XPCClientIdentity,
        reply: @escaping (OperationResultDTO) -> Void
    ) {
        guard authorize(.ejectVolume, client: client, reply: reply) else {
            return
        }
        let result = runner.ejectVolumeBlocking(stableIdentity: stableIdentity)
        let target = result.volumes.first {
            $0.stableIdentity == stableIdentity || $0.deviceIdentifier == stableIdentity
        }
        let succeeded = result.lastError.isEmpty && target?.mode == .unmounted
        let message = succeeded
            ? "Partition ejected."
            : operationFailureMessage(
                result: result,
                targetReason: target?.reason,
                fallback: "Could not confirm that the partition was ejected."
            )
        reply(OperationResultDTO(success: succeeded, message: message))
    }

    public func ejectDrive(stableIdentity: String, token: String, reply: @escaping (OperationResultDTO) -> Void) {
        ejectDrive(stableIdentity: stableIdentity, token: token, client: directClientIdentityProvider(), reply: reply)
    }

    func ejectDrive(stableIdentity: String, token: String, client: XPCClientIdentity,
                    reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.ejectDrive, client: client, reply: reply) else { return }
        reply(runner.ejectDriveBlocking(stableIdentity: stableIdentity, token: token))
    }

    public func repairVolume(
        stableIdentity: String,
        actionRawValue: String,
        reply: @escaping (OperationResultDTO) -> Void
    ) {
        repairVolume(
            stableIdentity: stableIdentity,
            actionRawValue: actionRawValue,
            client: directClientIdentityProvider(),
            reply: reply
        )
    }

    func repairVolume(
        stableIdentity: String,
        actionRawValue: String,
        client: XPCClientIdentity,
        reply: @escaping (OperationResultDTO) -> Void
    ) {
        guard authorize(.repairVolume, client: client, reply: reply) else {
            return
        }
        guard let action = VolumeRecoveryActionRaw(rawValue: actionRawValue) else {
            reply(OperationResultDTO(success: false, message: "Unknown recovery action: \(actionRawValue)"))
            return
        }

        switch action {
        case .none, .openInFinder:
            reply(OperationResultDTO(success: false, message: "Recovery action is not actionable: \(action.rawValue)"))
        case .openFullDiskAccess:
            reply(OperationResultDTO(
                success: true,
                message: "Open System Settings > Privacy & Security > Full Disk Access, enable NTFS Access, then retry."
            ))
        case .showMacFUSEGuidance:
            reply(OperationResultDTO(
                success: true,
                message: "macFUSE needs approval or reinstall before NTFS Access can mount read-write."
            ))
        case .showWindowsCleanupGuidance:
            reply(OperationResultDTO(
                success: true,
                message: "Windows cleanup is required. Shut Windows down fully, disable hibernation/Fast Startup, or run chkdsk, then retry."
            ))
        case .rescan:
            runner.scanVolume(stableIdentity: stableIdentity, reason: "repair rescan")
            reply(OperationResultDTO(success: true, message: "repair queued"))
        case .retryMount, .retryWritableTakeover:
            guard repairTargetIsActionable(stableIdentity: stableIdentity) else {
                reply(OperationResultDTO(success: false, message: "Volume \(stableIdentity) is not actionable. Rescan first if the state changed."))
                return
            }
            let result = runner.repairVolumeBlocking(
                stableIdentity: stableIdentity,
                reason: "repair \(action.rawValue)"
            )
            let target = result.volumes.first {
                $0.stableIdentity == stableIdentity || $0.deviceIdentifier == stableIdentity
            }
            let succeeded = result.lastError.isEmpty && target?.mode == .readWrite
            let message = succeeded
                ? "repair completed"
                : operationFailureMessage(
                    result: result,
                    targetReason: target?.reason,
                    fallback: "Repair did not restore read-write access."
                )
            reply(OperationResultDTO(success: succeeded, message: message))
        }
    }

    private func operationFailureMessage(
        result: ReconcileResult,
        targetReason: String?,
        fallback: String
    ) -> String {
        if !result.lastError.isEmpty {
            return result.lastError
        }
        if let targetReason, !targetReason.isEmpty {
            return targetReason
        }
        return fallback
    }

    public func setNotificationsEnabled(_ enabled: Bool, reply: @escaping (OperationResultDTO) -> Void) {
        setNotificationsEnabled(enabled, client: directClientIdentityProvider(), reply: reply)
    }

    func setNotificationsEnabled(_ enabled: Bool, client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.setNotificationsEnabled, client: client, reply: reply) else {
            return
        }
        do {
            try settingsStore.update { settings in
                settings.notificationsEnabled = enabled
            }
            stateStore.setNotificationsEnabled(enabled)
            reply(OperationResultDTO(success: true, message: "notificationsEnabled=\(enabled)"))
        } catch {
            reply(OperationResultDTO(success: false, message: "Failed to persist notificationsEnabled=\(enabled): \(error.localizedDescription)"))
        }
    }

    public func setDurabilityMode(_ modeRawValue: String, reply: @escaping (OperationResultDTO) -> Void) {
        setDurabilityMode(modeRawValue, client: directClientIdentityProvider(), reply: reply)
    }

    func setDurabilityMode(_ modeRawValue: String, client: XPCClientIdentity, reply: @escaping (OperationResultDTO) -> Void) {
        guard authorize(.setDurabilityMode, client: client, reply: reply) else {
            return
        }
        guard let mode = MountDurabilityMode(rawValue: modeRawValue) else {
            reply(OperationResultDTO(success: false, message: "Unknown durability mode: \(modeRawValue)"))
            return
        }

        do {
            try settingsStore.update { settings in
                settings.durabilityMode = mode
            }
            stateStore.setDurabilityMode(mode)
            reply(OperationResultDTO(
                success: true,
                message: "durabilityMode=\(mode.rawValue). New mounts and recoveries now use this mode; active mounts keep their current options until remounted."
            ))
        } catch {
            reply(OperationResultDTO(success: false, message: "Failed to persist durabilityMode=\(mode.rawValue): \(error.localizedDescription)"))
        }
    }

    public func getVolumeStates(_ reply: @escaping ([VolumeStateDTO]) -> Void) {
        reply(stateStore.currentVolumeStates())
    }

    func sessionForTesting(identity: XPCClientIdentity) -> MountdXPCSession {
        MountdXPCSession(service: self, identity: identity)
    }

    func connectionAuthorizationForTesting(identity: XPCClientIdentity) -> XPCConnectionAuthorization {
        connectionAuthorizer.authorization(for: identity)
    }

    private func authorize(
        _ mutation: XPCMutation,
        client: XPCClientIdentity,
        reply: @escaping (OperationResultDTO) -> Void
    ) -> Bool {
        let authorization = authorizer.authorization(for: mutation, client: client)
        guard authorization.allowed else {
            Log.warning("Denied XPC \(mutation.rawValue) from \(client.logDescription): \(authorization.reason)")
            reply(OperationResultDTO(success: false, message: "Not authorized: \(authorization.reason)"))
            return false
        }

        if mutation.isRateLimited && !rateLimiter.allow(mutation: mutation, client: client, at: Date()) {
            Log.warning("Rate limited XPC \(mutation.rawValue) from \(client.logDescription)")
            reply(OperationResultDTO(success: false, message: "Rate limited: \(mutation.rawValue)"))
            return false
        }

        return true
    }

    private func repairTargetIsActionable(stableIdentity: String) -> Bool {
        stateStore.currentVolumeStates()
            .first { $0.stableIdentity == stableIdentity || $0.deviceIdentifier == stableIdentity }?
            .isActionable == true
    }
}

final class MountdXPCSession: NSObject, NTFSAccessXPCProtocol {
    private let service: MountdXPCService
    private let identity: XPCClientIdentity

    init(service: MountdXPCService, identity: XPCClientIdentity) {
        self.service = service
        self.identity = identity
    }

    func installSignedUpdate(_ identifier: String, version: String, approval: Data,
                             reply: @escaping (OperationResultDTO) -> Void) {
        service.installSignedUpdate(identifier, version: version, approval: approval, client: identity, reply: reply)
    }

    func getDashboardState(_ reply: @escaping (DashboardStateDTO) -> Void) {
        service.getDashboardState(reply)
    }

    func getServiceState(_ reply: @escaping (ServiceStateDTO) -> Void) {
        service.getServiceState(reply)
    }

    func scanNow(_ reply: @escaping (OperationResultDTO) -> Void) {
        service.scanNow(client: identity, reply: reply)
    }

    func scanNowBlocking(_ reply: @escaping (OperationResultDTO) -> Void) {
        service.scanNowBlocking(client: identity, reply: reply)
    }

    func retryMounts(_ reply: @escaping (OperationResultDTO) -> Void) {
        service.retryMounts(client: identity, reply: reply)
    }

    func retryMountsBlocking(_ reply: @escaping (OperationResultDTO) -> Void) {
        service.retryMountsBlocking(client: identity, reply: reply)
    }

    func ejectVolume(stableIdentity: String, reply: @escaping (OperationResultDTO) -> Void) {
        service.ejectVolume(stableIdentity: stableIdentity, client: identity, reply: reply)
    }

    func ejectDrive(stableIdentity: String, token: String, reply: @escaping (OperationResultDTO) -> Void) {
        service.ejectDrive(stableIdentity: stableIdentity, token: token, client: identity, reply: reply)
    }

    func repairVolume(
        stableIdentity: String,
        actionRawValue: String,
        reply: @escaping (OperationResultDTO) -> Void
    ) {
        service.repairVolume(
            stableIdentity: stableIdentity,
            actionRawValue: actionRawValue,
            client: identity,
            reply: reply
        )
    }

    func setNotificationsEnabled(_ enabled: Bool, reply: @escaping (OperationResultDTO) -> Void) {
        service.setNotificationsEnabled(enabled, client: identity, reply: reply)
    }

    func setDurabilityMode(_ modeRawValue: String, reply: @escaping (OperationResultDTO) -> Void) {
        service.setDurabilityMode(modeRawValue, client: identity, reply: reply)
    }

    func getVolumeStates(_ reply: @escaping ([VolumeStateDTO]) -> Void) {
        service.getVolumeStates(reply)
    }
}

enum XPCMutation: String, CaseIterable {
    case scanNow
    case scanNowBlocking
    case retryMounts
    case retryMountsBlocking
    case repairVolume
    case ejectVolume
    case ejectDrive
    case setNotificationsEnabled
    case setDurabilityMode

    var isRateLimited: Bool {
        rateLimitBucket != nil
    }

    var rateLimitBucket: String? {
        switch self {
        case .scanNow, .scanNowBlocking:
            return "scan"
        case .retryMounts, .retryMountsBlocking, .repairVolume, .ejectVolume, .ejectDrive:
            return "retry"
        case .setNotificationsEnabled, .setDurabilityMode:
            return nil
        }
    }
}

struct XPCClientIdentity: Equatable {
    let uid: uid_t
    let gid: gid_t
    let pid: pid_t
    let executablePath: String?
    let kind: XPCClientKind

    init(
        uid: uid_t,
        gid: gid_t,
        pid: pid_t = 0,
        executablePath: String? = nil,
        kind: XPCClientKind? = nil
    ) {
        self.uid = uid
        self.gid = gid
        self.pid = pid
        self.executablePath = executablePath
        self.kind = kind ?? XPCClientKind(executablePath: executablePath, uid: uid)
    }

    init(connection: NSXPCConnection) {
        let pid = connection.processIdentifier
        self.init(
            uid: connection.effectiveUserIdentifier,
            gid: connection.effectiveGroupIdentifier,
            pid: pid,
            executablePath: Self.executablePath(for: pid)
        )
    }

    static func currentProcess() -> XPCClientIdentity {
        XPCClientIdentity(
            uid: getuid(),
            gid: getgid(),
            pid: getpid(),
            executablePath: Self.executablePath(for: getpid())
        )
    }

    var logDescription: String {
        "uid=\(uid) gid=\(gid) pid=\(pid) kind=\(kind.rawValue) path=\(executablePath ?? "unknown")"
    }

    private static func executablePath(for pid: pid_t) -> String? {
        guard pid > 0 else {
            return nil
        }

        var buffer = [CChar](repeating: 0, count: 4096)
        let count = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard count > 0 else {
            return nil
        }
        let pathBytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: pathBytes, as: UTF8.self)
    }
}

struct XPCConnectionAuthorization {
    let allowed: Bool
    let reason: String

    static let allowed = XPCConnectionAuthorization(allowed: true, reason: "allowed")
}

protocol XPCConnectionAuthorizing {
    func authorization(for client: XPCClientIdentity) -> XPCConnectionAuthorization
}

struct XPCConnectionAuthorizer: XPCConnectionAuthorizing {
    var consoleUserProvider: () -> ConsoleUser = ConsoleUser.current

    func authorization(for client: XPCClientIdentity) -> XPCConnectionAuthorization {
        guard client.kind.isInstalledClient else {
            return XPCConnectionAuthorization(allowed: false, reason: "client is not running from an installed NTFS Access path")
        }
        if client.uid == 0 {
            return .allowed
        }
        let consoleUser = consoleUserProvider()
        guard consoleUser.uid != 0, client.uid == consoleUser.uid else {
            return XPCConnectionAuthorization(allowed: false, reason: "detailed state is restricted to root or the signed-in console user")
        }
        return .allowed
    }
}

struct XPCMutationAuthorization {
    let allowed: Bool
    let reason: String

    static let allowed = XPCMutationAuthorization(allowed: true, reason: "allowed")
}

protocol XPCMutatingAuthorizing {
    func authorization(for mutation: XPCMutation, client: XPCClientIdentity) -> XPCMutationAuthorization
}

struct MutatingXPCAuthorizer: XPCMutatingAuthorizing {
    var consoleUserProvider: () -> ConsoleUser = ConsoleUser.current

    func authorization(for mutation: XPCMutation, client: XPCClientIdentity) -> XPCMutationAuthorization {
        if client.uid == 0, client.kind == .commandLine {
            return .allowed
        }

        guard client.kind == .menuApp else {
            return XPCMutationAuthorization(
                allowed: false,
                reason: "\(mutation.rawValue) requires the NTFS Access GUI; command-line mutations require root"
            )
        }

        let consoleUser = consoleUserProvider()
        if client.uid == consoleUser.uid {
            return .allowed
        }

        return XPCMutationAuthorization(
            allowed: false,
            reason: "\(mutation.rawValue) requires the signed-in console user's NTFS Access GUI"
        )
    }
}

protocol XPCMutationRateLimiting {
    func allow(mutation: XPCMutation, client: XPCClientIdentity, at date: Date) -> Bool
}

final class XPCMutationRateLimiter: XPCMutationRateLimiting {
    private let minimumInterval: TimeInterval
    private let lock = NSLock()
    private var lastAllowedByKey: [String: Date] = [:]

    init(minimumInterval: TimeInterval = 1.0) {
        self.minimumInterval = minimumInterval
    }

    func allow(mutation: XPCMutation, client: XPCClientIdentity, at date: Date) -> Bool {
        guard let bucket = mutation.rateLimitBucket else {
            return true
        }

        let key = "\(client.uid):\(bucket)"
        lock.lock()
        defer { lock.unlock() }

        if let lastAllowed = lastAllowedByKey[key],
           date.timeIntervalSince(lastAllowed) < minimumInterval {
            return false
        }

        lastAllowedByKey[key] = date
        return true
    }
}

public enum MountDaemonProcess {
    public static func run() {
        Log.info("Starting mountd")
        NTFSMounter.restoreDisabledFormatterBundleIfNeeded()

        let settingsStore = DaemonSettingsStore()
        let settings = settingsStore.load()
        let stateStore = DaemonStateStore(
            notificationsEnabled: settings.notificationsEnabled,
            durabilityMode: settings.durabilityMode
        )
        let mountConfiguration = MountConfiguration(durabilityMode: settings.durabilityMode)
        let mounter = try? NTFSMounter(
            configuration: mountConfiguration,
            durabilityModeProvider: { settingsStore.load().durabilityMode }
        )
        let orchestrator = NTFSOrchestrator(
            scanner: DiskScanner(),
            probe: NTFSProbe(),
            mounter: mounter,
            configuration: DaemonConfiguration(),
            mountConfiguration: mountConfiguration
        )

        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore, configuration: DaemonConfiguration())
        runner.start()

        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: settingsStore,
            orchestrator: orchestrator
        )
        let listener = NSXPCListener(machServiceName: XPCConstants.machServiceName)
        do {
            service.clientPolicy = try XPCClientCodeSigningRequirement.installedRequirement()
        } catch {
            Log.error("Cannot establish XPC client trust: \(error.localizedDescription)")
            Darwin.exit(78)
        }
        listener.delegate = service
        listener.resume()

        RunLoop.main.run()
    }
}
