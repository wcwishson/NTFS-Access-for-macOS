import Darwin
import DiskArbitration
import Foundation
import IOKit

public protocol VolumeMounting {
    func mountReadWrite(volume: DiskVolume, user: ConsoleUser) throws -> String
    func mountReadOnly(volume: DiskVolume, user: ConsoleUser) throws -> String
    func canReadRawDevice(_ deviceNode: String) -> Bool
    func unmount(volume: DiskVolume, force: Bool) throws
    func waitForWorkerExit(volume: DiskVolume) throws
    func mountNativeReadOnly(deviceIdentifier: String) throws
    func mountUsingRegisteredPersonality(deviceIdentifier: String, readOnly: Bool) throws
    func mountNativeReadOnly(volume: DiskVolume) throws
    func mountUsingRegisteredPersonality(
        volume: DiskVolume,
        readOnly: Bool
    ) throws
    func resetMountFailureCircuit()
}

public protocol BoundWriteSafetyMounting {
    func mountReadWriteWithBoundSafety(volume: DiskVolume, user: ConsoleUser) throws -> String
}

public extension VolumeMounting {
    func resetMountFailureCircuit() {}

    func mountNativeReadOnly(volume: DiskVolume) throws {
        try mountNativeReadOnly(deviceIdentifier: volume.deviceIdentifier)
    }

    func mountUsingRegisteredPersonality(
        volume: DiskVolume,
        readOnly: Bool
    ) throws {
        try mountUsingRegisteredPersonality(
            deviceIdentifier: volume.deviceIdentifier,
            readOnly: readOnly
        )
    }
}

public typealias ShellCommandRunner = (String, [String], [String: String], TimeInterval) throws -> ShellResult
public typealias BoundShellCommandRunner = (
    String,
    [String],
    [String: String],
    TimeInterval,
    [ShellInheritedFileDescriptor],
    ShellLaunchPolicy
) throws -> ShellResult
public typealias MountDeviceBinder = (DiskVolume, MountDeviceAccess) throws -> BoundDiskDevice
public typealias NativeReadOnlyMountPerformer = (DiskVolume, String) throws -> Void
public typealias MountAttachmentIdentityProvider = (DiskVolume) -> String?
public typealias MountVolumeResolver = (String) throws -> DiskVolume

private struct StaleWorkerIdentity {
    let pid: Int32
    let startTime: UInt64
}

public struct NTFSWorkerExitIdentity {
    fileprivate let pid: Int32
    fileprivate let startTime: UInt64
    fileprivate let deviceIdentifier: String
    fileprivate let mountPoint: String
    fileprivate let executablePath: String
}

public enum NTFSWorkerExitError: LocalizedError {
    case timedOut(deviceIdentifier: String, pids: [Int32])
    case inspectionFailed(deviceIdentifier: String)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let deviceIdentifier, let pids):
            return "NTFS worker exit timed out after 300 seconds for \(deviceIdentifier) (PIDs: \(pids.map(String.init).joined(separator: ", "))). A final flush may still be running. No termination signal was sent. Keep the drive connected and retry after the worker exits."
        case .inspectionFailed(let deviceIdentifier):
            return "Could not confirm NTFS worker exit for \(deviceIdentifier). No termination signal was sent; unmount completion and a new mount are blocked. Keep the drive connected and retry."
        }
    }
}

private struct MountOptionCacheKey: Hashable {
    let stableIdentity: String
    let access: MountDeviceAccess
}

private struct MountOptionCacheEntry {
    let signature: String
    let options: [String]
}

private final class NativeMountContext {
    private let lock = NSLock()
    private var completedValue = false
    private var failureValue: String?

    var completed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return completedValue
    }

    var failure: String? {
        lock.lock()
        defer { lock.unlock() }
        return failureValue
    }

    func complete(failure: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard !completedValue else {
            return
        }
        failureValue = failure
        completedValue = true
    }
}

private let nativeMountCallback: DADiskMountCallback = { _, dissenter, rawContext in
    guard let rawContext else {
        return
    }
    let context = Unmanaged<NativeMountContext>.fromOpaque(rawContext).takeRetainedValue()
    var failure: String?
    if let dissenter {
        let status = DADissenterGetStatus(dissenter)
        let reason = DADissenterGetStatusString(dissenter) as String?
        failure = reason.map { "Disk Arbitration rejected the native read-only mount (\(status)): \($0)" }
            ?? "Disk Arbitration rejected the native read-only mount (\(status))"
    }
    context.complete(failure: failure)
    CFRunLoopStop(CFRunLoopGetCurrent())
}

public final class NTFSMounter: VolumeMounting, BoundWriteSafetyMounting {
    private let ntfs3gPath: String
    private let configuration: MountConfiguration
    private let durabilityModeProvider: () -> MountDurabilityMode
    private let commandRunner: ShellCommandRunner
    private let mountCommandRunner: BoundShellCommandRunner
    private let mountDeviceBinder: MountDeviceBinder
    private let writeSafetyProbe: WriteSafetyProbing
    private let attachmentIdentityProvider: MountAttachmentIdentityProvider
    private let mountVolumeResolver: MountVolumeResolver
    private let nativeReadOnlyMountPerformer: NativeReadOnlyMountPerformer
    private let formatterBundlePath: String
    private let fileManager: FileManager
    private let filesystemUnmounter: MountedFilesystemUnmounting
    private let processExecutableResolver: (Int32) -> String?
    private let processStartTimeResolver: (Int32) -> UInt64?
    private let processArgumentsResolver: (Int32) -> [String]?
    private let activeWorkerOptionVerifier: (String, String, [String]) -> Bool
    private let macFUSERuntimeLoadedProvider: () -> Bool?
    private let sleep: (TimeInterval) -> Void
    private let monotonicNow: () -> UInt64
    private let processExists: (Int32) -> Bool
    private let workerLifecycleLock = NSRecursiveLock()
    private var pendingWorkerMountPoints: [String: Set<String>] = [:]
    private let nativeFallbackLock = NSLock()
    private let mountFailureCircuitLock = NSLock()
    private let mountOptionCacheLock = NSLock()
    private var mountFailureCircuitReason: String?
    private var successfulMountOptions: [MountOptionCacheKey: MountOptionCacheEntry] = [:]
    private static let workerExitTimeoutNanoseconds: UInt64 = 300_000_000_000
    // One shared 90-second probe/attempt budget, 300 seconds of natural drain,
    // and 90 seconds for preflight, verification, detach and output overhead.
    static let registeredMountTimeout: TimeInterval = 480
    public static let workerExitPendingMarker = "NTFSACCESS_WORKER_EXIT_PENDING:"
    private static let nativeReadOnlyMountTimeout: TimeInterval = 30

    public init(
        ntfs3gPath: String? = DependencyChecker.resolveNTFS3GPath(),
        configuration: MountConfiguration = MountConfiguration(),
        durabilityModeProvider: (() -> MountDurabilityMode)? = nil,
        commandRunner: ShellCommandRunner? = nil,
        mountCommandRunner: BoundShellCommandRunner? = nil,
        mountDeviceBinder: MountDeviceBinder? = nil,
        writeSafetyProbe: WriteSafetyProbing = NTFSProbe(),
        attachmentIdentityProvider: MountAttachmentIdentityProvider? = nil,
        mountVolumeResolver: MountVolumeResolver? = nil,
        nativeReadOnlyMountPerformer: NativeReadOnlyMountPerformer? = nil,
        filesystemUnmounter: MountedFilesystemUnmounting? = nil,
        formatterBundlePath: String = NTFSAccessPaths.formatterBundlePath,
        fileManager: FileManager = .default,
        processExecutableResolver: ((Int32) -> String?)? = nil,
        processStartTimeResolver: ((Int32) -> UInt64?)? = nil,
        processArgumentsResolver: ((Int32) -> [String]?)? = nil,
        activeWorkerOptionVerifier: ((String, String, [String]) -> Bool)? = nil,
        macFUSERuntimeLoadedProvider: (() -> Bool?)? = nil,
        sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        monotonicNow: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        processExists: @escaping (Int32) -> Bool = { kill($0, 0) == 0 || errno != ESRCH }
    ) throws {
        guard let ntfs3gPath else {
            throw AppError(message: "ntfs-3g executable not found")
        }

        self.ntfs3gPath = ntfs3gPath
        self.configuration = configuration
        self.durabilityModeProvider = durabilityModeProvider ?? { configuration.durabilityMode }
        self.commandRunner = commandRunner ?? Shell.run
        if let mountCommandRunner {
            self.mountCommandRunner = mountCommandRunner
        } else if let commandRunner {
            self.mountCommandRunner = { executable, arguments, environment, timeout, _, _ in
                try commandRunner(executable, arguments, environment, timeout)
            }
        } else {
            self.mountCommandRunner = { executable, arguments, environment, timeout, descriptors, policy in
                try Shell.run(
                    executable,
                    arguments,
                    environment: environment,
                    timeout: timeout,
                    inheritedFileDescriptors: descriptors,
                    launchPolicy: policy
                )
            }
        }
        self.mountDeviceBinder = mountDeviceBinder ?? { volume, access in
            try DevicePathResolver.openStableMountTarget(for: volume, access: access)
        }
        self.writeSafetyProbe = writeSafetyProbe
        self.attachmentIdentityProvider = attachmentIdentityProvider ?? { volume in
            Self.mountAttachmentIdentity(forBSDName: volume.deviceIdentifier)
        }
        self.mountVolumeResolver = mountVolumeResolver ?? { deviceIdentifier in
            try DiskScanner().attachmentInfo(for: deviceIdentifier)
        }
        self.nativeReadOnlyMountPerformer = nativeReadOnlyMountPerformer
            ?? Self.performObjectBoundNativeReadOnlyMount
        self.filesystemUnmounter = filesystemUnmounter ?? MountedFilesystemUnmounter()
        self.formatterBundlePath = formatterBundlePath
        self.fileManager = fileManager
        self.processExecutableResolver = processExecutableResolver ?? Self.defaultProcessExecutable
        self.processStartTimeResolver = processStartTimeResolver ?? Self.defaultProcessStartTime
        self.processArgumentsResolver = processArgumentsResolver ?? Self.defaultProcessArguments
        self.sleep = sleep
        self.monotonicNow = monotonicNow
        self.processExists = processExists
        self.activeWorkerOptionVerifier = activeWorkerOptionVerifier ?? Self.makeActiveWorkerOptionVerifier(
            enabled: commandRunner == nil && mountCommandRunner == nil,
            ntfs3gPath: ntfs3gPath,
            commandRunner: self.commandRunner,
            processExecutableResolver: self.processExecutableResolver,
            processArgumentsResolver: self.processArgumentsResolver
        )
        self.macFUSERuntimeLoadedProvider = macFUSERuntimeLoadedProvider
            ?? DependencyChecker.macFUSERuntimeIsLoaded
    }

    public static func restoreDisabledFormatterBundleIfNeeded(
        formatterBundlePath: String = NTFSAccessPaths.formatterBundlePath,
        fileManager: FileManager = .default,
        commandRunner: ShellCommandRunner = Shell.run
    ) {
        let disabledPath = disabledFormatterBundlePath(for: formatterBundlePath)
        guard fileManager.fileExists(atPath: disabledPath),
              !fileManager.fileExists(atPath: formatterBundlePath) else {
            return
        }

        do {
            try fileManager.moveItem(atPath: disabledPath, toPath: formatterBundlePath)
            _ = try? commandRunner("/usr/sbin/diskutil", ["listFilesystems"], [:], 3)
        } catch {
            Log.warning("Unable to restore disabled NTFS Access filesystem bundle at startup: \(error.localizedDescription)")
        }
    }

    public func mountReadWrite(volume: DiskVolume, user: ConsoleUser) throws -> String {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        try throwIfMountFailureCircuitIsOpen(for: volume)
        try waitForWorkerExit(volume: volume)
        let currentConfiguration = configuration.withDurabilityMode(durabilityModeProvider())
        return try mount(
            volume: volume,
            optionSets: currentConfiguration.readWriteOptionSets(for: volume, user: user),
            access: .readWrite
        )
    }

    public func mountReadWriteWithBoundSafety(volume: DiskVolume, user: ConsoleUser) throws -> String {
        try mountReadWrite(volume: volume, user: user)
    }

    public func mountReadOnly(volume: DiskVolume, user: ConsoleUser) throws -> String {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        try throwIfMountFailureCircuitIsOpen(for: volume)
        try waitForWorkerExit(volume: volume)
        return try mount(
            volume: volume,
            optionSets: configuration.readOnlyOptionSets(for: volume, user: user),
            access: .readOnly
        )
    }

    public func canReadRawDevice(_ deviceNode: String) -> Bool {
        let blockPath: String
        do {
            blockPath = try DevicePathResolver.normalizedBlockDevicePath(deviceNode)
        } catch {
            Log.warning("Raw device readability check skipped for \(deviceNode): \(error.localizedDescription)")
            return false
        }

        for candidate in rawReadCandidates(for: blockPath) {
            guard let fileHandle = FileHandle(forReadingAtPath: candidate) else {
                Log.warning("Raw device readability check denied for \(candidate): open failed")
                continue
            }
            defer {
                try? fileHandle.close()
            }

            do {
                _ = try fileHandle.read(upToCount: 4096)
                return true
            } catch {
                Log.warning("Raw device readability check denied for \(candidate): \(error.localizedDescription)")
            }
        }

        return false
    }

    public func unmount(volume: DiskVolume, force: Bool = false) throws {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        guard volume.isMounted else {
            try waitForWorkerExit(volume: volume)
            return
        }
        rememberWorkerMountPoint(volume)
        do {
            try filesystemUnmounter.unmount(volume: volume, force: force)
        } catch let error as MountedFilesystemUnmountError
            where isRetryableUnmountError(error.errorNumber) {
            try filesystemUnmounter.unmount(volume: volume, force: force)
        }
        // Successful detach can precede the worker's final device flush.
        try waitForWorkerExit(volume: volume)
    }

    public func unmount(
        volume: DiskVolume, force: Bool, workerIdentities: [NTFSWorkerExitIdentity]
    ) throws {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        // Retain the pre-detach identity even if the mount path disappears.
        try validateWorkerExitIdentities(workerIdentities, volume: volume)
        rememberWorkerMountPoint(volume)
        if volume.isMounted {
            try filesystemUnmounter.unmount(volume: volume, force: force)
        }
        try waitForWorkerExit(volume: volume, identities: workerIdentities)
    }

    public func mountNativeReadOnly(deviceIdentifier: String) throws {
        throw AppError(message: "Refusing native pathname-only mount without a bound attachment identity")
    }

    public func mountUsingRegisteredPersonality(deviceIdentifier: String, readOnly: Bool) throws {
        throw AppError(message: "Refusing registered pathname-only mount without a bound attachment identity")
    }

    public func mountNativeReadOnly(
        volume: DiskVolume
    ) throws {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        try waitForWorkerExit(volume: volume)
        let expectedAttachmentIdentity = try requiredAttachmentIdentity(for: volume)
        do {
            try nativeReadOnlyMountPerformer(volume, expectedAttachmentIdentity)
        } catch {
            try mountNativeReadOnlyByTemporarilyDisablingNTFSAccessBundle(
                volume: volume,
                expectedAttachmentIdentity: expectedAttachmentIdentity,
                initialFailure: error.localizedDescription
            )
        }
    }

    public func mountUsingRegisteredPersonality(
        volume: DiskVolume,
        readOnly: Bool
    ) throws {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        try throwIfMountFailureCircuitIsOpen(for: volume)
        try waitForWorkerExit(volume: volume)
        let expectedAttachmentIdentity = try requiredAttachmentIdentity(for: volume)
        let normalized = normalizeDeviceIdentifier(volume.deviceIdentifier)
        let internalOption = "ntfsaccess_attachment=\(expectedAttachmentIdentity)"
        let arguments = readOnly
            ? ["mount", "readOnly", "-mountOptions", internalOption, "/dev/\(normalized)"]
            : ["mount", "-mountOptions", internalOption, "/dev/\(normalized)"]
        let result: ShellResult
        do {
            result = try commandRunner("/usr/sbin/diskutil", arguments, [:], Self.registeredMountTimeout)
        } catch {
            // An interrupted client command does not establish that its helper exited.
            throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: normalized)
        }

        if result.status == 124 || result.stdout.contains(Self.workerExitPendingMarker)
            || result.stderr.contains(Self.workerExitPendingMarker) {
            throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: normalized)
        }

        guard result.status == 0 else {
            let detail = result.stderrTrimmed.isEmpty ? result.stdoutTrimmed : result.stderrTrimmed
            throw AppError(message: "diskutil mount failed for \(normalized): \(detail)")
        }
    }

    public func normalizeDeviceIdentifier(_ raw: String) -> String {
        if raw.hasPrefix("/dev/") {
            return String(raw.dropFirst("/dev/".count))
        }
        return raw
    }

    private func mount(
        volume: DiskVolume,
        optionSets: [[String]],
        access: MountDeviceAccess
    ) throws -> String {
        let mountPoint = configuration.mountPoint(for: volume)
        try ensureDirectory(path: mountPoint)

        let boundDevice: BoundDiskDevice
        do {
            boundDevice = try Shell.runtimeMetrics.measureStage(identifier: "mount.target_bind") {
                try mountDeviceBinder(volume, access)
            }
        } catch {
            if isRawDiskPermissionDenied(error.localizedDescription) {
                throw rawDiskPermissionDeniedError(for: volume)
            }
            throw error
        }
        if access == .readWrite {
            let probeResult = Shell.runtimeMetrics.measureStage(identifier: "mount.bound_write_probe") {
                writeSafetyProbe.checkWriteSafety(boundDevice: boundDevice)
            }
            guard probeResult.safeForWrite else {
                throw WritableMountSafetyError(
                    deviceIdentifier: volume.deviceIdentifier,
                    probeResult: probeResult
                )
            }
        }

        let optionSignature = optionSets.map { $0.joined(separator: "\u{1f}") }.joined(separator: "\u{1e}")
        let orderedOptionSets = preferredOptionSets(
            for: volume,
            access: access,
            options: optionSets,
            signature: optionSignature
        )

        var failures: [String] = []
        for options in orderedOptionSets {
            let optionsValue = (options + ["fsname=\(boundDevice.originalDevicePath)"])
                .joined(separator: ",")
            Log.info("Mount attempt for \(volume.deviceIdentifier) using pinned descriptor with options: \(optionsValue)")
            let result: ShellResult
            do {
                result = try Shell.runtimeMetrics.measureStage(identifier: "mount.worker_launch") {
                    try mountCommandRunner(
                        ntfs3gPath,
                        [boundDevice.inheritedPath, mountPoint, "-o", optionsValue],
                        [:],
                        90,
                        [boundDevice.inheritedFileDescriptor],
                        .allowSurvivingProcessGroupOnSuccess
                    )
                }
            } catch {
                forgetSuccessfulMountOptions(for: volume, access: access, signature: optionSignature)
                throw error
            }

            if result.status == 0 {
                let expectedOptions = options + ["fsname=\(boundDevice.originalDevicePath)"]
                let workerOptionsMatch = Shell.runtimeMetrics.measureStage(identifier: "mount.worker_attestation") {
                    activeWorkerOptionVerifier(
                        volume.deviceIdentifier,
                        mountPoint,
                        expectedOptions
                    )
                }
                guard workerOptionsMatch else {
                    forgetSuccessfulMountOptions(
                        for: volume,
                        access: access,
                        signature: optionSignature
                    )
                    try cleanupMismatchedMount(
                        volume: volume,
                        mountPoint: mountPoint,
                        access: access
                    )
                    throw AppError(
                        message: "Mount failed for \(volume.deviceIdentifier): active ntfs-3g worker options did not match the requested mount policy; fallback mount was torn down"
                    )
                }
                rememberSuccessfulMountOptions(
                    options,
                    for: volume,
                    access: access,
                    signature: optionSignature
                )
                return mountPoint
            }

            let detail = result.stderrTrimmed.isEmpty ? result.stdoutTrimmed : result.stderrTrimmed
            let combinedOutput = [result.stdoutTrimmed, result.stderrTrimmed]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if isMacFUSEUnavailable(combinedOutput)
                || (combinedOutput.isEmpty && macFUSERuntimeLoadedProvider() == false) {
                forgetSuccessfulMountOptions(for: volume, access: access, signature: optionSignature)
                throw openMountFailureCircuit(for: volume)
            }
            if isRawDiskPermissionDenied(combinedOutput) {
                forgetSuccessfulMountOptions(for: volume, access: access, signature: optionSignature)
                throw rawDiskPermissionDeniedError(for: volume)
            }
            failures.append("pinned \(boundDevice.originalDevicePath) [\(optionsValue)] => \(detail)")
            Log.warning("Mount attempt failed for \(volume.deviceIdentifier) using pinned descriptor: \(detail)")
        }

        forgetSuccessfulMountOptions(for: volume, access: access, signature: optionSignature)
        let detail = failures.joined(separator: " | ")
        if isRawDiskPermissionDenied(detail) {
            throw rawDiskPermissionDeniedError(for: volume)
        }
        throw AppError(message: "Mount failed for \(volume.deviceIdentifier): \(detail)")
    }

    private func cleanupMismatchedMount(
        volume: DiskVolume,
        mountPoint: String,
        access: MountDeviceAccess
    ) throws {
        let mountedVolume = volume.copyForMountState(
            mountPoint: mountPoint,
            isMounted: true,
            isWritable: access == .readWrite,
            hasAuthoritativeMountState: true
        )
        try unmount(volume: mountedVolume, force: true)
    }

    public func resetMountFailureCircuit() {
        mountFailureCircuitLock.lock()
        mountFailureCircuitReason = nil
        mountFailureCircuitLock.unlock()
        mountOptionCacheLock.lock()
        successfulMountOptions.removeAll(keepingCapacity: true)
        mountOptionCacheLock.unlock()
    }

    private func preferredOptionSets(
        for volume: DiskVolume,
        access: MountDeviceAccess,
        options: [[String]],
        signature: String
    ) -> [[String]] {
        let key = MountOptionCacheKey(stableIdentity: volume.stableIdentity, access: access)
        mountOptionCacheLock.lock()
        let cached = successfulMountOptions[key]
        mountOptionCacheLock.unlock()

        guard let cached,
              cached.signature == signature,
              let index = options.firstIndex(of: cached.options) else {
            return options
        }
        return [cached.options] + options.enumerated()
            .filter { $0.offset != index }
            .map(\.element)
    }

    private func rememberSuccessfulMountOptions(
        _ options: [String],
        for volume: DiskVolume,
        access: MountDeviceAccess,
        signature: String
    ) {
        let key = MountOptionCacheKey(stableIdentity: volume.stableIdentity, access: access)
        mountOptionCacheLock.lock()
        successfulMountOptions[key] = MountOptionCacheEntry(signature: signature, options: options)
        mountOptionCacheLock.unlock()
    }

    private func forgetSuccessfulMountOptions(
        for volume: DiskVolume,
        access: MountDeviceAccess,
        signature: String
    ) {
        let key = MountOptionCacheKey(stableIdentity: volume.stableIdentity, access: access)
        mountOptionCacheLock.lock()
        if successfulMountOptions[key]?.signature == signature {
            successfulMountOptions.removeValue(forKey: key)
        }
        mountOptionCacheLock.unlock()
    }

    private func throwIfMountFailureCircuitIsOpen(for volume: DiskVolume) throws {
        mountFailureCircuitLock.lock()
        let reason = mountFailureCircuitReason
        mountFailureCircuitLock.unlock()
        if let reason {
            throw AppError(message: "Mount failed for \(volume.deviceIdentifier): \(reason)")
        }
    }

    private func openMountFailureCircuit(for volume: DiskVolume) -> AppError {
        let reason = "macFUSE could not activate. Automatic retries paused to prevent repeated macOS approval dialogs. Restart macOS if an update is pending, then click Fix to retry."
        mountFailureCircuitLock.lock()
        mountFailureCircuitReason = reason
        mountFailureCircuitLock.unlock()
        return AppError(message: "Mount failed for \(volume.deviceIdentifier): \(reason)")
    }

    private func rawDiskPermissionDeniedError(for volume: DiskVolume) -> AppError {
        AppError(
            message: """
            Mount failed for \(volume.deviceIdentifier): macOS denied raw disk access to \(volume.deviceNode). This is a system privacy/policy denial below NTFS Access, not evidence that the NTFS volume itself is dirty. Admin/root is not enough here. If /Applications/NTFS Access.app is already enabled in Full Disk Access, remove it, add the currently installed app again, then restart NTFS Access or run ntfsaccessctl retry-mounts --wait. Rebuilt or ad-hoc signed apps can look like a new privacy identity to macOS even when the old checkbox is still visible.
            """
        )
    }

    private func ensureDirectory(path: String) throws {
        try MountPointSecurity.prepareDirectory(
            at: path,
            under: configuration.mountRoot
        )
    }

    private func mountNativeReadOnlyByTemporarilyDisablingNTFSAccessBundle(
        volume: DiskVolume,
        expectedAttachmentIdentity: String,
        initialFailure: String
    ) throws {
        nativeFallbackLock.lock()
        defer { nativeFallbackLock.unlock() }

        guard fileManager.fileExists(atPath: formatterBundlePath) else {
            throw AppError(message: "Native read-only mount failed for \(volume.deviceIdentifier): \(initialFailure)")
        }

        let disabledPath = Self.disabledFormatterBundlePath(for: formatterBundlePath)
        if fileManager.fileExists(atPath: disabledPath) {
            throw AppError(
                message: "Native read-only recovery is already in progress or a previous recovery left \(disabledPath). Refusing to delete it; restore that path or restart NTFS Access before retrying."
            )
        }

        var bundleWasMoved = false
        do {
            try fileManager.moveItem(atPath: formatterBundlePath, toPath: disabledPath)
            bundleWasMoved = true
            refreshFilesystemPersonalitiesBestEffort()

            do {
                try nativeReadOnlyMountPerformer(volume, expectedAttachmentIdentity)
            } catch {
                throw AppError(message: "Native read-only recovery failed for \(volume.deviceIdentifier): \(error.localizedDescription). Initial mount failure: \(initialFailure)")
            }
        } catch {
            if bundleWasMoved {
                try? restoreFormatterBundle(from: disabledPath)
            }
            throw error
        }

        try restoreFormatterBundle(from: disabledPath)
    }

    private func restoreFormatterBundle(from disabledPath: String) throws {
        if fileManager.fileExists(atPath: disabledPath) && !fileManager.fileExists(atPath: formatterBundlePath) {
            try fileManager.moveItem(atPath: disabledPath, toPath: formatterBundlePath)
        }
        refreshFilesystemPersonalitiesBestEffort()
    }

    private static func disabledFormatterBundlePath(for formatterBundlePath: String) -> String {
        "\(formatterBundlePath).disabled-for-native-recovery"
    }

    private func refreshFilesystemPersonalitiesBestEffort() {
        _ = try? commandRunner("/usr/sbin/diskutil", ["listFilesystems"], [:], 3)
    }

    static func waitForNativeMountCompletion(
        timeout: TimeInterval,
        isCompleted: () -> Bool,
        runLoop: (TimeInterval) -> Void,
        now: () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
    ) throws {
        guard timeout.isFinite,
              timeout >= 0,
              timeout <= Double(UInt64.max) / 1_000_000_000 else {
            throw AppError(message: "Invalid native read-only mount timeout")
        }

        let timeoutNanoseconds = UInt64(timeout * 1_000_000_000)
        let startedAt = now()
        while !isCompleted() {
            let current = now()
            let elapsed = current >= startedAt ? current - startedAt : 0
            guard elapsed < timeoutNanoseconds else {
                throw AppError(message: "Native read-only mount timed out waiting for Disk Arbitration callback")
            }
            let remaining = timeoutNanoseconds - elapsed
            runLoop(min(1, Double(remaining) / 1_000_000_000))
        }
    }

    private static func performObjectBoundNativeReadOnlyMount(
        volume: DiskVolume,
        expectedAttachmentIdentity: String
    ) throws {
        guard isValidAttachmentIdentity(expectedAttachmentIdentity),
              let session = DASessionCreate(kCFAllocatorDefault) else {
            throw AppError(message: "Unable to create a trusted native mount request")
        }

        let bsdName = volume.deviceIdentifier.hasPrefix("/dev/")
            ? String(volume.deviceIdentifier.dropFirst("/dev/".count))
            : volume.deviceIdentifier
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else {
            throw AppError(message: "Native read-only mount target \(bsdName) is invalid")
        }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != IO_OBJECT_NULL else {
            throw AppError(message: "Native read-only mount target \(bsdName) is no longer attached")
        }
        defer { IOObjectRelease(media) }

        guard attachmentIdentity(forIOMedia: media) == expectedAttachmentIdentity,
              let disk = DADiskCreateFromIOMedia(kCFAllocatorDefault, session, media),
              let resolvedBSDName = DADiskGetBSDName(disk),
              String(cString: resolvedBSDName) == bsdName else {
            throw AppError(message: "Native read-only mount target changed before Disk Arbitration bound it")
        }

        let context = NativeMountContext()
        let retainedContext = Unmanaged.passRetained(context)
        guard let runLoop = CFRunLoopGetCurrent() else {
            throw AppError(message: "Unable to create a run loop for native read-only recovery")
        }
        DASessionScheduleWithRunLoop(session, runLoop, CFRunLoopMode.defaultMode.rawValue)
        defer {
            DASessionUnscheduleFromRunLoop(session, runLoop, CFRunLoopMode.defaultMode.rawValue)
        }

        let readOnly = "rdonly" as CFString
        var arguments: [Unmanaged<CFString>?] = [Unmanaged.passUnretained(readOnly), nil]
        arguments.withUnsafeMutableBufferPointer { buffer in
            DADiskMountWithArguments(
                disk,
                nil,
                DADiskMountOptions(kDADiskMountOptionNoFollow),
                nativeMountCallback,
                retainedContext.toOpaque(),
                buffer.baseAddress!
            )
        }
        // Keep the callback-owned reference alive if Disk Arbitration never
        // delivers its callback before the bounded wait expires.
        try waitForNativeMountCompletion(
            timeout: nativeReadOnlyMountTimeout,
            isCompleted: { context.completed },
            runLoop: { duration in
                CFRunLoopRunInMode(.defaultMode, duration, true)
            }
        )
        if let failure = context.failure {
            throw AppError(message: failure)
        }
    }

    private static func mountAttachmentIdentity(forBSDName rawBSDName: String) -> String? {
        let bsdName = rawBSDName.hasPrefix("/dev/")
            ? String(rawBSDName.dropFirst("/dev/".count))
            : rawBSDName
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else {
            return nil
        }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(media) }
        return attachmentIdentity(forIOMedia: media)
    }

    private static func attachmentIdentity(forIOMedia media: io_service_t) -> String? {
        var registryEntryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &registryEntryID) == KERN_SUCCESS,
              registryEntryID != 0 else {
            return nil
        }
        return String(format: "ioregistry-%016llx", registryEntryID)
    }

    private static func isValidAttachmentIdentity(_ value: String) -> Bool {
        value.range(of: #"^ioregistry-[0-9a-fA-F]{16}$"#, options: .regularExpression) != nil
    }

    private func requiredAttachmentIdentity(for volume: DiskVolume) throws -> String {
        guard let before = attachmentIdentityProvider(volume),
              Self.isValidAttachmentIdentity(before) else {
            throw AppError(
                message: "Unable to bind \(volume.deviceIdentifier) to its current physical attachment; refusing pathname-only mount"
            )
        }
        let refreshed = try mountVolumeResolver(volume.deviceIdentifier)
        let volumeIdentityMatches = volume.hasDurableIdentity
            ? volume.matchesDurableIdentity(of: refreshed)
            : volume.deviceIdentifier == refreshed.deviceIdentifier
                && volume.deviceNode == refreshed.deviceNode
                && volume.intrinsicStableIdentity == refreshed.intrinsicStableIdentity
        guard volumeIdentityMatches,
              refreshed.isNTFS,
              !refreshed.isMounted,
              let after = attachmentIdentityProvider(refreshed),
              after == before else {
            throw AppError(
                message: "The mount target changed while binding \(volume.deviceIdentifier) to its current physical attachment"
            )
        }
        return after
    }

    private func rawReadCandidates(for blockPath: String) -> [String] {
        let rawPath = DevicePathResolver.preferredRawDevicePath(for: blockPath)
        if rawPath == blockPath {
            return [blockPath]
        }
        return [blockPath, rawPath]
    }

    private func isMacFUSEUnavailable(_ detail: String) -> Bool {
        detail.localizedCaseInsensitiveContains("mount_macfuse: the file system is not available")
    }

    private func isRawDiskPermissionDenied(_ detail: String) -> Bool {
        let lowercased = detail.lowercased()
        let mentionsDeviceNode = lowercased.contains("/dev/disk")
            || lowercased.contains("/dev/rdisk")
            || lowercased.contains("/dev/fd/")
        let denied = lowercased.contains("operation not permitted") || lowercased.contains("permission denied")
        return mentionsDeviceNode && denied
    }

    private func isRetryableUnmountError(_ errorNumber: Int32) -> Bool {
        errorNumber == EBUSY || errorNumber == EAGAIN || errorNumber == ETIMEDOUT
    }

    private func rememberWorkerMountPoint(_ volume: DiskVolume) {
        let device = normalizeDeviceIdentifier(volume.deviceIdentifier)
        pendingWorkerMountPoints[device, default: []].insert(configuration.mountPoint(for: volume))
        if let mountPoint = volume.mountPoint, !mountPoint.isEmpty {
            pendingWorkerMountPoints[device, default: []].insert(mountPoint)
        }
    }

    public func waitForWorkerExit(volume: DiskVolume) throws {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        let startedAt = monotonicNow()
        let workers = try captureWorkerExitIdentities(volume: volume)
        try waitForWorkerExit(volume: volume, identities: workers, startedAt: startedAt)
    }

    public func captureWorkerExitIdentities(volume: DiskVolume) throws -> [NTFSWorkerExitIdentity] {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        let device = normalizeDeviceIdentifier(volume.deviceIdentifier)
        rememberWorkerMountPoint(volume)
        let mountPoints = pendingWorkerMountPoints[device, default: []]
        let result: ShellResult
        do {
            result = try commandRunner("/usr/bin/pgrep", ["-f", "ntfs-3g"], [:], 10)
        } catch {
            throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: device)
        }
        guard result.status == 0 || result.status == 1 else {
            throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: device)
        }
        var workers: [NTFSWorkerExitIdentity] = []
        for rawPID in result.stdout.split(whereSeparator: { $0.isWhitespace }) {
            guard let pid = Int32(rawPID), pid > 0 else {
                throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: device)
            }
            // pgrep also finds tools and callers mentioning ntfs-3g. Reject
            // identifiable non-targets before demanding all target metadata.
            let executable = processExecutableResolver(pid)
            if let executable,
               Self.normalizedProcessPath(executable) != Self.normalizedProcessPath(ntfs3gPath) {
                continue
            }
            let resolvedArguments = processArgumentsResolver(pid)
            if let arguments = resolvedArguments {
                if arguments.count >= 2,
                   ["--version", "-V", "--help", "-h"].contains(arguments[1]) { continue }
                if arguments.count >= 2,
                   arguments[1].range(of: #"^/dev/r?disk[0-9]+(?:s[0-9]+)*$"#, options: .regularExpression) != nil,
                   arguments[1] != "/dev/\(device)", arguments[1] != "/dev/r\(device)" { continue }
            }
            guard let arguments = resolvedArguments, arguments.count >= 3 else {
                if processExists(pid) {
                    throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: device)
                }
                continue
            }
            let mountPoint = arguments[2]
            // After restart, an unmounted volume may have lost its registered
            // mount path. Capture that path from the device-bound worker and
            // retain the exact path check throughout the wait.
            guard mountPoints.contains(mountPoint)
                    || (!volume.isMounted && volume.mountPoint?.isEmpty != false) else { continue }
            if arguments[1].hasPrefix("/dev/fd/") {
                let names = Self.processOptionValues(arguments)?.filter { $0.hasPrefix("fsname=") } ?? []
                if names.count == 1, names[0] != "fsname=/dev/\(device)" { continue }
                guard names == ["fsname=/dev/\(device)"] else {
                    throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: device)
                }
            }
            if let identity = try captureStaleWorkerIdentity(
                pid: pid, deviceIdentifier: device, mountPoint: mountPoint
            ) {
                workers.append(NTFSWorkerExitIdentity(
                    pid: identity.pid, startTime: identity.startTime,
                    deviceIdentifier: device, mountPoint: mountPoint,
                    executablePath: Self.normalizedProcessPath(ntfs3gPath)
                ))
            }
        }
        return workers
    }

    public func waitForWorkerExit(volume: DiskVolume, identities: [NTFSWorkerExitIdentity]) throws {
        workerLifecycleLock.lock()
        defer { workerLifecycleLock.unlock() }
        try waitForWorkerExit(volume: volume, identities: identities, startedAt: monotonicNow())
    }

    private func waitForWorkerExit(
        volume: DiskVolume, identities: [NTFSWorkerExitIdentity], startedAt: UInt64
    ) throws {
        let device = normalizeDeviceIdentifier(volume.deviceIdentifier)
        try validateWorkerExitIdentities(identities, volume: volume)
        var workers = identities
        while !workers.isEmpty {
            workers = try workers.filter {
                try processIdentityMatchesNTFS3G(
                    StaleWorkerIdentity(pid: $0.pid, startTime: $0.startTime),
                    deviceIdentifier: device, mountPoint: $0.mountPoint
                )
            }
            guard !workers.isEmpty else { break }
            let elapsed = monotonicNow() &- startedAt
            guard elapsed < Self.workerExitTimeoutNanoseconds else {
                throw NTFSWorkerExitError.timedOut(deviceIdentifier: device, pids: workers.map { $0.pid })
            }
            sleep(min(0.05, Double(Self.workerExitTimeoutNanoseconds - elapsed) / 1_000_000_000))
        }
        pendingWorkerMountPoints.removeValue(forKey: device)
    }

    private func validateWorkerExitIdentities(
        _ identities: [NTFSWorkerExitIdentity], volume: DiskVolume
    ) throws {
        let device = normalizeDeviceIdentifier(volume.deviceIdentifier)
        guard identities.allSatisfy({
            $0.deviceIdentifier == device && $0.executablePath == Self.normalizedProcessPath(ntfs3gPath)
        }) else {
            throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: device)
        }
    }

    private func captureStaleWorkerIdentity(
        pid: Int32,
        deviceIdentifier: String,
        mountPoint: String
    ) throws -> StaleWorkerIdentity? {
        let executable = processExecutableResolver(pid)
        if let executable,
           Self.normalizedProcessPath(executable) != Self.normalizedProcessPath(ntfs3gPath) { return nil }
        let arguments = processArgumentsResolver(pid)
        if let arguments,
           !processArgumentsMatchNTFS3G(arguments, deviceIdentifier: deviceIdentifier, mountPoint: mountPoint) {
            return nil
        }
        guard executable != nil, arguments != nil,
              let startTime = processStartTimeResolver(pid) else {
            if processExists(pid) {
                throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: deviceIdentifier)
            }
            return nil
        }
        return StaleWorkerIdentity(pid: pid, startTime: startTime)
    }

    private func processIdentityMatchesNTFS3G(
        _ identity: StaleWorkerIdentity,
        deviceIdentifier: String,
        mountPoint: String
    ) throws -> Bool {
        guard let currentStartTime = processStartTimeResolver(identity.pid) else {
            if processExists(identity.pid) {
                throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: deviceIdentifier)
            }
            return false
        }
        guard currentStartTime == identity.startTime else { return false }
        guard let executable = processExecutableResolver(identity.pid),
              let arguments = processArgumentsResolver(identity.pid) else {
            if processExists(identity.pid) {
                throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: deviceIdentifier)
            }
            return false
        }
        return Self.normalizedProcessPath(executable) == Self.normalizedProcessPath(ntfs3gPath)
            && processArgumentsMatchNTFS3G(
                arguments,
                deviceIdentifier: deviceIdentifier,
                mountPoint: mountPoint
            )
    }

    private func processArgumentsMatchNTFS3G(
        _ arguments: [String],
        deviceIdentifier: String,
        mountPoint: String
    ) -> Bool {
        guard arguments.count >= 3,
              arguments[2] == mountPoint else {
            return false
        }
        let expectedBlock = "/dev/\(deviceIdentifier)"
        let expectedRaw = "/dev/r\(deviceIdentifier)"
        if arguments[1] == expectedBlock || arguments[1] == expectedRaw {
            return true
        }
        guard arguments[1].range(
            of: #"^/dev/fd/[3-9][0-9]*$"#,
            options: .regularExpression
        ) != nil else {
            return false
        }
        let optionIndices = arguments.indices.filter { arguments[$0] == "-o" }
        guard optionIndices.count == 1,
              optionIndices[0] + 1 < arguments.count else {
            return false
        }
        let options = arguments[optionIndices[0] + 1].split(separator: ",").map(String.init)
        return options.filter { $0 == "fsname=\(expectedBlock)" }.count == 1
    }

    private static func makeActiveWorkerOptionVerifier(
        enabled: Bool,
        ntfs3gPath: String,
        commandRunner: @escaping ShellCommandRunner,
        processExecutableResolver: @escaping (Int32) -> String?,
        processArgumentsResolver: @escaping (Int32) -> [String]?
    ) -> (String, String, [String]) -> Bool {
        guard enabled else {
            return { _, _, _ in true }
        }

        return { deviceIdentifier, mountPoint, expectedOptions in
            let deadline = DispatchTime.now().uptimeNanoseconds + 3_000_000_000
            repeat {
                if let result = try? commandRunner("/usr/bin/pgrep", ["-f", "ntfs-3g"], [:], 2) {
                    let matchingArguments = result.stdout
                        .split(whereSeparator: { $0.isWhitespace })
                        .compactMap { Int32($0) }
                        .compactMap { pid -> [String]? in
                            guard let executable = processExecutableResolver(pid),
                                  Self.normalizedProcessPath(executable) == Self.normalizedProcessPath(ntfs3gPath),
                                  let arguments = processArgumentsResolver(pid),
                                  Self.workerArgumentsBindToVolume(
                                      arguments,
                                      deviceIdentifier: deviceIdentifier,
                                      mountPoint: mountPoint
                                  ) else {
                                return nil
                            }
                            return arguments
                        }

                    if matchingArguments.count == 1 {
                        return Self.activeWorkerOptionsMatch(
                            processArguments: matchingArguments[0],
                            expectedDeviceIdentifier: deviceIdentifier,
                            mountPoint: mountPoint,
                            expectedOptions: expectedOptions
                        )
                    }
                    if matchingArguments.count > 1 {
                        return false
                    }
                }

                guard DispatchTime.now().uptimeNanoseconds < deadline else {
                    return false
                }
                Thread.sleep(forTimeInterval: 0.05)
            } while true
        }
    }

    static func activeWorkerOptionsMatch(
        processArguments: [String],
        expectedDeviceIdentifier: String,
        mountPoint: String,
        expectedOptions: [String]
    ) -> Bool {
        guard workerArgumentsBindToVolume(
            processArguments,
            deviceIdentifier: expectedDeviceIdentifier,
            mountPoint: mountPoint
        ),
              let actualOptions = processOptionValues(processArguments),
              normalizedOptionSet(actualOptions) == normalizedOptionSet(expectedOptions) else {
            return false
        }
        return true
    }

    private static func workerArgumentsBindToVolume(
        _ arguments: [String],
        deviceIdentifier: String,
        mountPoint: String
    ) -> Bool {
        guard arguments.count >= 3,
              arguments[2] == mountPoint else {
            return false
        }

        let expectedBlock = "/dev/\(deviceIdentifier)"
        let expectedRaw = "/dev/r\(deviceIdentifier)"
        if arguments[1] == expectedBlock || arguments[1] == expectedRaw {
            return true
        }
        return arguments[1].range(
            of: #"^/dev/fd/[3-9][0-9]*$"#,
            options: .regularExpression
        ) != nil
            && processOptionValues(arguments)?.contains("fsname=\(expectedBlock)") == true
    }

    private static func processOptionValues(_ arguments: [String]) -> [String]? {
        let optionIndices = arguments.indices.filter { arguments[$0] == "-o" }
        guard optionIndices.count == 1,
              let optionIndex = optionIndices.first,
              optionIndex + 1 < arguments.count else {
            return nil
        }
        return arguments[optionIndex + 1]
            .split(separator: ",", omittingEmptySubsequences: false)
            .map(String.init)
    }

    private static func normalizedOptionSet(_ options: [String]) -> [String] {
        options.sorted()
    }

    private static func normalizedProcessPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func defaultProcessExecutable(pid: Int32) -> String? {
        guard pid > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: 4096)
        let count = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard count > 0 else {
            return nil
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func defaultProcessStartTime(pid: Int32) -> UInt64? {
        guard pid > 0 else {
            return nil
        }
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.stride
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(size)) == size else {
            return nil
        }
        let (microseconds, overflow) = info.pbi_start_tvsec.multipliedReportingOverflow(by: 1_000_000)
        guard !overflow else {
            return nil
        }
        return microseconds.addingReportingOverflow(info.pbi_start_tvusec).overflow
            ? nil
            : microseconds + info.pbi_start_tvusec
    }

    private static func defaultProcessArguments(pid: Int32) -> [String]? {
        guard pid > 0 else {
            return nil
        }
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0,
              size >= MemoryLayout<Int32>.size else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &bytes, &size, nil, 0) == 0 else {
            return nil
        }
        let argumentCount = bytes.withUnsafeBytes {
            $0.loadUnaligned(as: Int32.self)
        }
        guard argumentCount > 0 else {
            return nil
        }

        var index = MemoryLayout<Int32>.size
        while index < size && bytes[index] != 0 {
            index += 1
        }
        while index < size && bytes[index] == 0 {
            index += 1
        }

        var arguments: [String] = []
        while index < size && arguments.count < Int(argumentCount) {
            let start = index
            while index < size && bytes[index] != 0 {
                index += 1
            }
            guard index > start else {
                break
            }
            arguments.append(String(decoding: bytes[start..<index], as: UTF8.self))
            while index < size && bytes[index] == 0 {
                index += 1
            }
        }
        return arguments.count == Int(argumentCount) ? arguments : nil
    }

}
