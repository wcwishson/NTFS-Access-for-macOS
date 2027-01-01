import Darwin
import Dispatch
import Foundation
import IOKit
import NTFSAccessCore

public enum MountHelperProcess {
    static let rawDiskPermissionDeniedStatus: Int32 = 75
    static let activeWorkerVerificationFailedStatus: Int32 = 76
    static let workerExitPendingStatus: Int32 = 77
    static let mountAttemptTimeoutStatus: Int32 = 124
    static let defaultMountAttemptTimeout: TimeInterval = 90
    static let retainedOutputLimit = 64 * 1024
    private static let forwardedOutputLimit = 256
    private static let diagnosticMessageLimit = 1024
    private static let activeWorkerVerificationTimeout: TimeInterval = 3
    private static let activeWorkerVerificationInitialPollInterval: TimeInterval = 0.01
    private static let activeWorkerVerificationMaxPollInterval: TimeInterval = 0.2

    public static func run(arguments: [String]) -> Int32 {
        guard arguments.count >= 2 else {
            writeDiagnostic("usage: NTFSMenuApp --mount-helper <device> <mountpoint> [fixed|removable] [readonly|writable] [suid|nosuid] [dev|nodev]")
            return 64
        }

        let device = normalizeDevice(arguments[0])
        guard isDiskDevice(device) else {
            writeDiagnostic("NTFS Access mount helper: invalid disk device \(arguments[0])")
            return 64
        }
        let mountPoint = arguments[1]
        let flags = Array(arguments.dropFirst(2))
        let suppliedInternalOption = containsInternalAttachmentOption(flags)
        if suppliedInternalOption && expectedAttachmentIdentity(from: flags) == nil {
            writeDiagnostic("NTFS Access mount helper: missing or invalid expected attachment identity")
            return 74
        }

        guard let ntfs3gPath = resolveToolPath(named: "ntfs-3g") else {
            writeDiagnostic("NTFS Access mount helper: ntfs-3g not found in the app bundle or managed /Library toolchain")
            return 72
        }

        do {
            try prepareMountPoint(mountPoint)
        } catch {
            writeDiagnostic("NTFS Access mount helper: cannot prepare mount point \(mountPoint): \(error.localizedDescription)")
            return 73
        }

        let expectedVolume: DiskVolume
        do {
            expectedVolume = try DiskScanner().info(
                for: URL(fileURLWithPath: device).lastPathComponent
            )
            guard expectedVolume.deviceNode == device,
                  expectedVolume.isNTFS,
                  !expectedVolume.isMounted else {
                writeDiagnostic("NTFS Access mount helper: device identity or mount state changed before binding \(device)")
                return 74
            }
        } catch {
            writeDiagnostic("NTFS Access mount helper: cannot verify current NTFS device \(device): \(error.localizedDescription)")
            return 74
        }

        let lifecycleMounter: NTFSMounter
        do {
            lifecycleMounter = try NTFSMounter(ntfs3gPath: ntfs3gPath)
            try requireNoExistingWorker(volume: expectedVolume, mounter: lifecycleMounter)
        } catch {
            return reportPendingWorker(error)
        }

        guard let liveAttachmentIdentity = attachmentIdentity(
            forBSDName: expectedVolume.deviceIdentifier
        ) else {
            writeDiagnostic("NTFS Access mount helper: cannot establish current device attachment identity")
            return 74
        }
        let expectedAttachmentIdentity = expectedAttachmentIdentity(from: flags)
            ?? liveAttachmentIdentity
        guard liveAttachmentIdentity == expectedAttachmentIdentity else {
            writeDiagnostic("NTFS Access mount helper: registered mount request targets a different device attachment")
            return 74
        }

        let requestedVolumeName = volumeName(from: flags)
            ?? expectedVolume.volumeName
        let boundDevice: BoundDiskDevice
        var forcedReadOnlyReason: String?
        if readOnlyRequested(in: flags) {
            do {
                boundDevice = try DevicePathResolver.openStableMountTarget(
                    for: expectedVolume,
                    access: .readOnly
                )
            } catch {
                writeDiagnostic("NTFS Access mount helper: cannot bind read-only target \(device): \(error.localizedDescription)")
                return isRawDiskPermissionDenied(error.localizedDescription)
                    ? rawDiskPermissionDeniedStatus
                    : 74
            }
        } else {
            do {
                boundDevice = try DevicePathResolver.openStableMountTarget(
                    for: expectedVolume,
                    access: .readWrite
                )
            } catch {
                guard shouldRetryReadOnlyBinding(after: error) else {
                    writeDiagnostic("NTFS Access mount helper: cannot bind writable target \(device): \(error.localizedDescription)")
                    return 74
                }
                do {
                    boundDevice = try DevicePathResolver.openStableMountTarget(
                        for: expectedVolume,
                        access: .readOnly
                    )
                    forcedReadOnlyReason = error.localizedDescription
                } catch {
                    writeDiagnostic("NTFS Access mount helper: cannot bind fallback read-only target \(device): \(error.localizedDescription)")
                    return isRawDiskPermissionDenied(error.localizedDescription)
                        ? rawDiskPermissionDeniedStatus
                        : 74
                }
            }
        }

        guard openedTargetMatchesExpectedAttachment(
            boundDevice,
            expectedAttachmentIdentity: expectedAttachmentIdentity
        ) else {
            writeDiagnostic("NTFS Access mount helper: opened target attachment differs from the registered mount request")
            return 74
        }

        let status = runResolved(
            ntfs3gPath: ntfs3gPath,
            device: device,
            mountPoint: mountPoint,
            flags: userVisibleFlags(flags),
            requestedVolumeName: requestedVolumeName,
            user: ConsoleUser.current(),
            durabilityMode: DaemonSettingsStore().load().durabilityMode,
            writeSafetyProbe: NTFSProbe(),
            boundDevice: boundDevice,
            forcedReadOnlyReason: forcedReadOnlyReason,
            verifyActiveWorkerOptions: true,
            beforeRetry: {
                try requireNoExistingWorker(volume: expectedVolume, mounter: lifecycleMounter)
            }
        )
        if status == activeWorkerVerificationFailedStatus {
            return cleanupMismatchedMount(
                volume: expectedVolume,
                mountPoint: mountPoint,
                mounter: lifecycleMounter
            )
        }
        return status
    }

    static func runResolved(
        ntfs3gPath: String,
        device: String,
        mountPoint: String,
        flags: [String],
        requestedVolumeName: String?,
        user: ConsoleUser,
        durabilityMode: MountDurabilityMode = MountDurabilityMode.defaultMode,
        mountAttemptTimeout: TimeInterval = defaultMountAttemptTimeout,
        writeSafetyProbe: WriteSafetyProbing = NTFSProbe(),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        boundDevice: BoundDiskDevice? = nil,
        forcedReadOnlyReason: String? = nil,
        verifyActiveWorkerOptions: Bool = false,
        activeWorkerOptionVerifier: ((String, String, [String]) -> Bool)? = nil,
        beforeRetry: () throws -> Void = {},
        monotonicNow: () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        attemptRunner: ((String, String, String, [String], UInt64, [ShellInheritedFileDescriptor]) -> NTFS3GAttemptResult)? = nil
    ) -> Int32 {
        // Carry one absolute deadline and retry state across RW -> RO fallback.
        // Probe time, failed-attempt output draining and retry inspection count.
        let deadline = monotonicDeadline(after: mountAttemptTimeout, now: monotonicNow())
        var hasAttempted = false
        let runner = attemptRunner ?? runNTFS3G
        let candidates = boundDevice.map { [$0.inheritedPath] }
            ?? deviceCandidates(for: device, fileExists: fileExists)
        let workerVerifier = verifyActiveWorkerOptions
            ? activeWorkerOptionVerifier
                ?? makeActiveWorkerOptionVerifier(ntfs3gPath: ntfs3gPath)
            : nil
        let deviceIdentifier = normalizedDeviceIdentifier(device)

        if readOnlyRequested(in: flags) || forcedReadOnlyReason != nil {
            let readOnlyOptionSets = mountOptionSets(
                user: user,
                readOnly: true,
                volumeName: requestedVolumeName
            )
            if let forcedReadOnlyReason {
                writeDiagnostic("NTFS Access mount helper: writable device binding was unavailable; mounting read-only: \(forcedReadOnlyReason)")
            }
            return runAttempts(
                ntfs3gPath: ntfs3gPath,
                devices: candidates,
                mountPoint: mountPoint,
                optionSets: readOnlyOptionSets,
                failureMessage: "NTFS Access mount helper: read-only ntfs-3g mount failed for \(device)",
                deadline: deadline,
                hasAttempted: &hasAttempted,
                beforeRetry: beforeRetry,
                monotonicNow: monotonicNow,
                attemptRunner: runner,
                boundDevice: boundDevice,
                expectedDeviceIdentifier: deviceIdentifier,
                activeWorkerOptionVerifier: workerVerifier
            )
        }

        let writeOptionSets = mountOptionSets(
            user: user,
            readOnly: false,
            volumeName: requestedVolumeName,
            durabilityMode: durabilityMode
        )
        let probeResult = boundDevice.map(writeSafetyProbe.checkWriteSafety(boundDevice:))
            ?? writeSafetyProbe.checkWriteSafety(deviceNode: device)
        guard probeResult.safeForWrite else {
            let readOnlyOptionSets = mountOptionSets(
                user: user,
                readOnly: true,
                volumeName: requestedVolumeName
            )
            writeDiagnostic("NTFS Access mount helper: writable safety probe rejected \(device); mounting read-only: \(probeResult.reason)")
            return runAttempts(
                ntfs3gPath: ntfs3gPath,
                devices: candidates,
                mountPoint: mountPoint,
                optionSets: readOnlyOptionSets,
                failureMessage: "NTFS Access mount helper: read-only ntfs-3g mount failed for \(device)",
                deadline: deadline,
                hasAttempted: &hasAttempted,
                beforeRetry: beforeRetry,
                monotonicNow: monotonicNow,
                attemptRunner: runner,
                boundDevice: boundDevice,
                expectedDeviceIdentifier: deviceIdentifier,
                activeWorkerOptionVerifier: workerVerifier
            )
        }

        let writeStatus = runAttempts(
            ntfs3gPath: ntfs3gPath,
            devices: candidates,
            mountPoint: mountPoint,
            optionSets: writeOptionSets,
            failureMessage: "NTFS Access mount helper: writable ntfs-3g mount failed for \(device)",
            printFinalFailure: false,
            deadline: deadline,
            hasAttempted: &hasAttempted,
            beforeRetry: beforeRetry,
            monotonicNow: monotonicNow,
            attemptRunner: runner,
            boundDevice: boundDevice,
            expectedDeviceIdentifier: deviceIdentifier,
            activeWorkerOptionVerifier: workerVerifier
        )
        if writeStatus == 0 {
            return 0
        }
        if writeStatus == mountAttemptTimeoutStatus {
            return writeStatus
        }
        if writeStatus == activeWorkerVerificationFailedStatus {
            return writeStatus
        }
        if writeStatus == workerExitPendingStatus {
            return writeStatus
        }
        if writeStatus == rawDiskPermissionDeniedStatus {
            return writeStatus
        }

        writeDiagnostic("NTFS Access mount helper: writable mount failed for \(device), retrying read-only")
        let readOnlyOptionSets = mountOptionSets(
            user: user,
            readOnly: true,
            volumeName: requestedVolumeName
        )
        return runAttempts(
            ntfs3gPath: ntfs3gPath,
            devices: candidates,
            mountPoint: mountPoint,
            optionSets: readOnlyOptionSets,
            failureMessage: "NTFS Access mount helper: read-only ntfs-3g mount failed for \(device)",
            deadline: deadline,
            hasAttempted: &hasAttempted,
            beforeRetry: beforeRetry,
            monotonicNow: monotonicNow,
            attemptRunner: runner,
            boundDevice: boundDevice,
            expectedDeviceIdentifier: deviceIdentifier,
            activeWorkerOptionVerifier: workerVerifier
        )
    }

    static func normalizeDevice(_ raw: String) -> String {
        raw.hasPrefix("/dev/") ? raw : "/dev/\(raw)"
    }

    private static func normalizedDeviceIdentifier(_ device: String) -> String {
        let normalized = normalizeDevice(device)
        return String(normalized.dropFirst("/dev/".count))
    }

    static func isDiskDevice(_ path: String) -> Bool {
        path.range(of: #"^/dev/r?disk[0-9]+(?:s[0-9]+)?$"#, options: .regularExpression) != nil
    }

    static func readOnlyRequested(in flags: [String]) -> Bool {
        flags.contains { flag in
            let normalized = flag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "readonly"
                || normalized == "rdonly"
                || normalized == "read-only"
                || normalized == "ro"
        }
    }

    static func prepareMountPoint(_ mountPoint: String, mountRoot: String = "/Volumes") throws {
        try MountPointSecurity.prepareDirectory(at: mountPoint, under: mountRoot)
    }

    static func mountOptions(user: ConsoleUser, readOnly: Bool, volumeName: String? = nil) -> [String] {
        mountOptionSets(user: user, readOnly: readOnly, volumeName: volumeName).first ?? []
    }

    static func mountOptionSets(user: ConsoleUser, readOnly: Bool, volumeName: String? = nil) -> [[String]] {
        mountOptionSets(
            user: user,
            readOnly: readOnly,
            volumeName: volumeName,
            durabilityMode: MountDurabilityMode.defaultMode
        )
    }

    static func mountOptionSets(
        user: ConsoleUser,
        readOnly: Bool,
        volumeName: String? = nil,
        durabilityMode: MountDurabilityMode
    ) -> [[String]] {
        if readOnly {
            return readOnlyOptionSets(user: user, volumeName: volumeName)
        }
        return readWriteOptionSets(user: user, volumeName: volumeName, durabilityMode: durabilityMode)
    }

    private static func readWriteOptionSets(
        user: ConsoleUser,
        volumeName: String?,
        durabilityMode: MountDurabilityMode
    ) -> [[String]] {
        MountConfiguration(durabilityMode: durabilityMode)
            .readWriteOptionSets(user: user, volumeName: volumeName)
    }

    private static func readOnlyOptionSets(user: ConsoleUser, volumeName: String?) -> [[String]] {
        MountConfiguration()
            .readOnlyOptionSets(user: user, volumeName: volumeName)
    }

    static func volumeName(from flags: [String]) -> String? {
        for flag in flags {
            let trimmed = flag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separator = trimmed.firstIndex(of: "=") else {
                continue
            }
            let key = trimmed[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard key == "volname" || key == "volume-name" || key == "name" else {
                continue
            }
            let value = trimmed[trimmed.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static func expectedAttachmentIdentity(from flags: [String]) -> String? {
        let prefix = "ntfsaccess_attachment="
        let values = flagComponents(flags).compactMap { component -> String? in
            guard component.lowercased().hasPrefix(prefix) else {
                return nil
            }
            return String(component.dropFirst(prefix.count))
        }
        guard values.count == 1,
              values[0].range(
                of: #"^ioregistry-[0-9a-fA-F]{16}$"#,
                options: .regularExpression
              ) != nil else {
            return nil
        }
        return values[0]
    }

    static func containsInternalAttachmentOption(_ flags: [String]) -> Bool {
        flagComponents(flags).contains {
            $0.lowercased().hasPrefix("ntfsaccess_attachment=")
        }
    }

    static func userVisibleFlags(_ flags: [String]) -> [String] {
        flagComponents(flags).filter { !$0.lowercased().hasPrefix("ntfsaccess_") }
    }

    private static func flagComponents(_ flags: [String]) -> [String] {
        flags.flatMap { flag in
            flag.split(separator: ",", omittingEmptySubsequences: true).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        .filter { !$0.isEmpty && $0 != "-o" }
    }

    static func openedTargetMatchesExpectedAttachment(
        _ boundDevice: BoundDiskDevice,
        expectedAttachmentIdentity: String,
        attachmentResolver: (BoundDiskDevice) -> String? = openedAttachmentIdentity
    ) -> Bool {
        attachmentResolver(boundDevice) == expectedAttachmentIdentity
    }

    static func openedAttachmentIdentity(for boundDevice: BoundDiskDevice) -> String? {
        var metadata = stat()
        guard fstat(boundDevice.fileDescriptor, &metadata) == 0 else {
            return nil
        }
        var name = [CChar](repeating: 0, count: 128)
        guard let resolved = devname_r(
            metadata.st_rdev,
            metadata.st_mode & mode_t(S_IFMT),
            &name,
            Int32(name.count)
        ) else {
            return nil
        }
        return attachmentIdentity(forBSDName: String(cString: resolved))
    }

    static func attachmentIdentity(forBSDName rawBSDName: String) -> String? {
        guard let bsdName = normalizedAttachmentBSDName(rawBSDName) else {
            return nil
        }
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        var registryEntryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &registryEntryID) == KERN_SUCCESS,
              registryEntryID != 0 else {
            return nil
        }
        return String(format: "ioregistry-%016llx", registryEntryID)
    }

    static func normalizedAttachmentBSDName(_ rawBSDName: String) -> String? {
        var bsdName = rawBSDName.hasPrefix("/dev/")
            ? String(rawBSDName.dropFirst("/dev/".count))
            : rawBSDName
        if bsdName.hasPrefix("rdisk") {
            bsdName = "disk" + bsdName.dropFirst("rdisk".count)
        }
        guard bsdName.range(
            of: #"^disk[0-9]+(?:s[0-9]+)?$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        return bsdName
    }

    static func derivedVolumeName(
        for device: String,
        commandRunner: ShellCommandRunner = Shell.run
    ) -> String? {
        guard let result = try? commandRunner("/usr/sbin/diskutil", ["info", "-plist", device], [:], 8),
              result.status == 0,
              let plist = plistDictionary(from: result.stdout) else {
            return nil
        }

        return stringValue(plist, key: "VolumeName") ?? stringValue(plist, key: "MediaName")
    }

    static func deviceCandidates(
        for normalizedDevice: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [String] {
        guard normalizedDevice.hasPrefix("/dev/disk") else {
            return [normalizedDevice]
        }

        let suffix = String(normalizedDevice.dropFirst("/dev/disk".count))
        let rawDevice = "/dev/rdisk\(suffix)"
        if fileExists(rawDevice), rawDevice != normalizedDevice {
            return [normalizedDevice, rawDevice]
        }
        return [normalizedDevice]
    }

    static func bundledToolPath(
        named binaryName: String,
        appExecutablePath: String = CommandLine.arguments[0],
        fileManager: FileManager = .default
    ) -> String? {
        let executableURL = URL(fileURLWithPath: appExecutablePath).resolvingSymlinksInPath()
        let contentsURL = executableURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidate = contentsURL
            .appendingPathComponent("Library/NTFSAccess/toolchain/bin")
            .appendingPathComponent(binaryName)
            .path

        if fileManager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }

    static func managedToolPath(
        named binaryName: String,
        fileManager: FileManager = .default
    ) -> String? {
        for directory in [
            NTFSAccessPaths.managedToolchainBinPath,
            NTFSAccessPaths.managedToolchainSbinPath
        ] {
            let candidate = "\(directory)/\(binaryName)"
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    static func resolveToolPath(
        named binaryName: String,
        appExecutablePath: String = CommandLine.arguments[0],
        fileManager: FileManager = .default,
        trustedPath: (String, String) -> Bool = { path, name in
            DependencyChecker.isTrustedToolPath(path, binaryName: name)
        }
    ) -> String? {
        let candidates = [
            bundledToolPath(named: binaryName, appExecutablePath: appExecutablePath, fileManager: fileManager),
            managedToolPath(named: binaryName, fileManager: fileManager)
        ].compactMap { $0 }

        return candidates.first(where: { trustedPath($0, binaryName) })
    }

    private static func plistDictionary(from output: String) -> [String: Any]? {
        let body = plistBody(from: output)
        guard let data = body.data(using: .utf8),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return nil
        }
        return object as? [String: Any]
    }

    private static func plistBody(from output: String) -> String {
        guard let start = output.range(of: "<?xml") ?? output.range(of: "<plist"),
              let end = output.range(of: "</plist>", options: .backwards) else {
            return output
        }
        return String(output[start.lowerBound..<end.upperBound])
    }

    private static func stringValue(_ dictionary: [String: Any], key: String) -> String? {
        guard let raw = dictionary[key] as? String else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func runAttempts(
        ntfs3gPath: String,
        devices: [String],
        mountPoint: String,
        optionSets: [[String]],
        failureMessage: String,
        printFinalFailure: Bool = true,
        deadline: UInt64,
        hasAttempted: inout Bool,
        beforeRetry: () throws -> Void,
        monotonicNow: () -> UInt64,
        attemptRunner: (String, String, String, [String], UInt64, [ShellInheritedFileDescriptor]) -> NTFS3GAttemptResult,
        boundDevice: BoundDiskDevice? = nil,
        expectedDeviceIdentifier: String,
        activeWorkerOptionVerifier: ((String, String, [String]) -> Bool)?
    ) -> Int32 {
        for device in devices {
            for options in optionSets {
                guard monotonicNow() < deadline else {
                    writeDiagnostic("\(failureMessage): shared mount-attempt deadline expired")
                    return mountAttemptTimeoutStatus
                }
                if hasAttempted {
                    do {
                        try beforeRetry()
                    } catch {
                        return reportPendingWorker(error)
                    }
                    guard monotonicNow() < deadline else {
                        writeDiagnostic("\(failureMessage): shared mount-attempt deadline expired during retry inspection")
                        return mountAttemptTimeoutStatus
                    }
                }
                let resolvedOptions = boundDevice.map {
                    options + ["fsname=\($0.originalDevicePath)"]
                } ?? options
                hasAttempted = true
                let result = attemptRunner(
                    ntfs3gPath, device, mountPoint, resolvedOptions, deadline,
                    boundDevice.map { [$0.inheritedFileDescriptor] } ?? []
                )
                if result.succeeded {
                    if let activeWorkerOptionVerifier,
                       !activeWorkerOptionVerifier(
                           expectedDeviceIdentifier,
                           mountPoint,
                           resolvedOptions
                       ) {
                        writeDiagnostic(
                            "NTFS Access mount helper: ntfs-3g reported success, but the active worker did not match the requested device, mount point, and option set"
                        )
                        return activeWorkerVerificationFailedStatus
                    }
                    return 0
                }
                if result.timedOut {
                    writeDiagnostic("\(failureMessage): ntfs-3g timed out")
                    return mountAttemptTimeoutStatus
                }
                if isRawDiskPermissionDenied(result.output) {
                    writeDiagnostic("\(failureMessage): macOS denied raw disk access to \(device)")
                    return rawDiskPermissionDeniedStatus
                }
            }
        }

        if printFinalFailure {
            writeDiagnostic(failureMessage)
        }
        return 74
    }

    // ntfs-3g can daemonize before macFUSE attaches to the directory. If
    // we return success then, Disk Arbitration tells Finder to bookmark a
    // directory on the parent filesystem. Check the kernel directly here.
    // Calling Disk Arbitration again would wait on this very mount request.
    static func mountIsVisible(deviceIdentifier: String, mountPoint: String) -> Bool {
        var info = statfs()
        guard statfs(mountPoint, &info) == 0,
              let mount = try? MountedFilesystemFingerprint(stat: info),
              mount.target == mountPoint,
              mount.source == "/dev/" + deviceIdentifier,
              mount.filesystemType == "macfuse" else { return false }
        var root = stat()
        return lstat(mountPoint, &root) == 0
            && (root.st_mode & S_IFMT) == S_IFDIR
            && root.st_dev == mount.fsid0
    }

    static func makeActiveWorkerOptionVerifier(
        ntfs3gPath: String,
        commandRunner: @escaping ShellCommandRunner = Shell.run,
        processExecutableResolver: @escaping (Int32) -> String? = defaultProcessExecutable,
        processArgumentsResolver: @escaping (Int32) -> [String]? = defaultProcessArguments,
        mountReady: @escaping (String, String) -> Bool = mountIsVisible
    ) -> (String, String, [String]) -> Bool {
        { deviceIdentifier, mountPoint, expectedOptions in
            let deadline = DispatchTime.now().uptimeNanoseconds
                + UInt64(activeWorkerVerificationTimeout * 1_000_000_000)
            var pollInterval = activeWorkerVerificationInitialPollInterval
            repeat {
                if let result = try? commandRunner("/usr/bin/pgrep", ["-f", "ntfs-3g"], [:], 2) {
                    let matchingArguments = result.stdout
                        .split(whereSeparator: { $0.isWhitespace })
                        .compactMap { Int32($0) }
                        .compactMap { pid -> [String]? in
                            guard let executable = processExecutableResolver(pid),
                                  normalizedProcessPath(executable) == normalizedProcessPath(ntfs3gPath),
                                  let arguments = processArgumentsResolver(pid),
                                  workerArgumentsBindToVolume(
                                      arguments,
                                      deviceIdentifier: deviceIdentifier,
                                      mountPoint: mountPoint
                                  ) else {
                                return nil
                            }
                            return arguments
                        }

                    if matchingArguments.count == 1 {
                        guard activeWorkerOptionsMatch(
                            processArguments: matchingArguments[0],
                            expectedDeviceIdentifier: deviceIdentifier,
                            mountPoint: mountPoint,
                            expectedOptions: expectedOptions
                        ) else { return false }
                        if mountReady(deviceIdentifier, mountPoint) { return true }
                    }
                    if matchingArguments.count > 1 {
                        return false
                    }
                }

                let now = DispatchTime.now().uptimeNanoseconds
                guard now < deadline else {
                    return false
                }
                let remaining = TimeInterval(deadline - now) / 1_000_000_000
                Thread.sleep(forTimeInterval: min(pollInterval, max(0, remaining)))
                pollInterval = min(
                    pollInterval * 2,
                    activeWorkerVerificationMaxPollInterval
                )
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
              let actualOptions = processOptionValues(processArguments) else {
            return false
        }
        return actualOptions.sorted() == expectedOptions.sorted()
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

    static func requireNoExistingWorker(volume: DiskVolume, mounter: NTFSMounter) throws {
        guard try mounter.captureWorkerExitIdentities(volume: volume).isEmpty else {
            throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: volume.deviceIdentifier)
        }
    }

    static func cleanupMismatchedMount(
        volume: DiskVolume,
        mountPoint: String,
        mounter: NTFSMounter,
        volumeResolver: (String) throws -> DiskVolume = { try DiskScanner().info(for: $0) }
    ) -> Int32 {
        do {
            let target = volume.copyForMountState(
                mountPoint: mountPoint, isMounted: true, isWritable: false,
                hasAuthoritativeMountState: true
            )
            // The prelaunch scan was empty. Capture the single new daemon,
            // not the short-lived launcher PID, before detach removes its path.
            let workers = try mounter.captureWorkerExitIdentities(volume: target)
            guard workers.count <= 1 else {
                throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: volume.deviceIdentifier)
            }
            let current = try volumeResolver(volume.deviceIdentifier)
            guard volume.matchesDurableIdentity(of: current), current.isNTFS,
                  !current.isMounted || current.mountPoint == mountPoint else {
                throw NTFSWorkerExitError.inspectionFailed(deviceIdentifier: volume.deviceIdentifier)
            }
            try mounter.unmount(
                volume: current, force: true, workerIdentities: workers
            )
            return activeWorkerVerificationFailedStatus
        } catch {
            return reportPendingWorker(error)
        }
    }

    private static func reportPendingWorker(_ error: Error) -> Int32 {
        writeDiagnostic("\(NTFSMounter.workerExitPendingMarker) \(error.localizedDescription)")
        return workerExitPendingStatus
    }

    private static func runNTFS3G(
        ntfs3gPath: String,
        device: String,
        mountPoint: String,
        options: [String],
        deadline: UInt64,
        inheritedFileDescriptors: [ShellInheritedFileDescriptor]
    ) -> NTFS3GAttemptResult {
        let optionsValue = options.joined(separator: ",")
        writeDiagnostic("NTFS Access mount helper: trying ntfs-3g device=\(device) mountpoint=\(mountPoint) options=\(optionsValue)")

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        guard let stdoutCollector = MountHelperOutputCollector(
            fileHandle: stdoutPipe.fileHandleForReading,
            maxBytes: retainedOutputLimit
        ), let stderrCollector = MountHelperOutputCollector(
            fileHandle: stderrPipe.fileHandleForReading,
            maxBytes: retainedOutputLimit
        ) else {
            writeDiagnostic("NTFS Access mount helper: failed to configure bounded ntfs-3g output capture")
            return NTFS3GAttemptResult(succeeded: false, output: "failed to configure bounded ntfs-3g output capture")
        }
        stdoutCollector.start()
        stderrCollector.start()

        guard DispatchTime.now().uptimeNanoseconds < deadline else {
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            stopOutputCollectors(stdoutCollector, stderrCollector)
            return NTFS3GAttemptResult(succeeded: false, output: "shared mount-attempt deadline expired before launch", timedOut: true)
        }
        let process: IsolatedProcess
        do {
            process = try IsolatedProcess.launch(
                executable: ntfs3gPath,
                arguments: [device, mountPoint, "-o", optionsValue],
                environment: ProcessInfo.processInfo.environment,
                standardOutput: stdoutPipe.fileHandleForWriting,
                standardError: stderrPipe.fileHandleForWriting,
                inheritedFileDescriptors: inheritedFileDescriptors
            )
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
        } catch {
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            stopOutputCollectors(stdoutCollector, stderrCollector)
            writeDiagnostic("NTFS Access mount helper: failed to launch ntfs-3g: \(error.localizedDescription)")
            return NTFS3GAttemptResult(succeeded: false, output: error.localizedDescription)
        }
        let timedOut = !waitForExit(process, deadline: deadline)
        let timeoutMessage: String
        let terminationStatus: Int32
        if timedOut {
            process.terminateAndReapProcessGroup()
            terminationStatus = process.terminationStatus
            timeoutMessage = "NTFS Access mount helper: shared mount-attempt deadline expired while waiting for ntfs-3g"
            writeDiagnostic(timeoutMessage)
        } else {
            process.waitUntilExit()
            terminationStatus = process.terminationStatus
            if terminationStatus != 0 {
                process.terminateSurvivingProcessGroup()
            }
            timeoutMessage = ""
        }

        finishOutputDrain(stdoutCollector, stderrCollector)
        let stdoutOutput = stdoutCollector.snapshot()
        let stderrOutput = stderrCollector.snapshot()
        forward(stdoutOutput, to: .standardOutput, streamName: "stdout")
        forward(stderrOutput, to: .standardError, streamName: "stderr")

        let output = [
            String(decoding: stdoutOutput.data, as: UTF8.self),
            String(decoding: stderrOutput.data, as: UTF8.self),
            timeoutMessage.isEmpty ? nil : timeoutMessage
        ]
            .compactMap { $0 }
            .joined(separator: "\n")

        return NTFS3GAttemptResult(
            succeeded: !timedOut && terminationStatus == 0,
            output: output,
            timedOut: timedOut
        )
    }

    @discardableResult
    private static func waitForExit(_ process: IsolatedProcess, deadline: UInt64) -> Bool {
        while process.isRunning && DispatchTime.now().uptimeNanoseconds < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        return !process.isRunning
    }

    private static func monotonicDeadline(
        after timeout: TimeInterval, now: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) -> UInt64 {
        guard timeout > 0 else {
            return now
        }
        guard timeout.isFinite else {
            return UInt64.max
        }
        let maxSeconds = TimeInterval(UInt64.max - now) / 1_000_000_000
        guard timeout < maxSeconds else {
            return UInt64.max
        }
        return now + UInt64(timeout * 1_000_000_000)
    }

    private static func finishOutputDrain(_ collectors: MountHelperOutputCollector...) {
        let deadline = monotonicDeadline(after: 1)
        var allFinished = true
        for collector in collectors {
            let now = DispatchTime.now().uptimeNanoseconds
            let remaining = now < deadline ? TimeInterval(deadline - now) / 1_000_000_000 : 0
            if remaining <= 0 || !collector.wait(timeout: remaining) {
                allFinished = false
            }
        }
        if !allFinished {
            stopOutputCollectors(collectors)
        }
    }

    private static func stopOutputCollectors(_ collectors: MountHelperOutputCollector...) {
        stopOutputCollectors(collectors)
    }

    private static func stopOutputCollectors(_ collectors: [MountHelperOutputCollector]) {
        collectors.forEach { $0.stop() }
        collectors.forEach { _ = $0.wait(timeout: 1) }
    }

    private static func forward(_ output: MountHelperOutput, to handle: FileHandle, streamName: String) {
        guard !output.data.isEmpty || output.omittedByteCount > 0 else {
            return
        }

        let forwarded = output.data.prefix(forwardedOutputLimit)
        handle.write(Data(forwarded))
        let retainedButNotForwarded = max(0, output.data.count - forwardedOutputLimit)
        let (totalOmitted, overflow) = output.omittedByteCount.addingReportingOverflow(retainedButNotForwarded)
        if totalOmitted > 0 || overflow {
            writeDiagnostic("\nNTFS Access mount helper: omitted \(overflow ? Int.max : totalOmitted) bytes of verbose ntfs-3g \(streamName)")
        }
    }

    private static func writeDiagnostic(_ message: String) {
        let data = Data((message + "\n").utf8)
        guard data.count > diagnosticMessageLimit else {
            FileHandle.standardError.write(data)
            return
        }

        let notice = Data("\n[helper diagnostic truncated]\n".utf8)
        let prefixCount = max(0, diagnosticMessageLimit - notice.count)
        FileHandle.standardError.write(Data(data.prefix(prefixCount)) + notice)
    }

    private static func isRawDiskPermissionDenied(_ output: String) -> Bool {
        let lowercased = output.lowercased()
        let mentionsDeviceNode = lowercased.contains("/dev/disk")
            || lowercased.contains("/dev/rdisk")
            || lowercased.contains("/dev/fd/")
        let denied = lowercased.contains("operation not permitted") || lowercased.contains("permission denied")
        return mentionsDeviceNode && denied
    }

    private static func shouldRetryReadOnlyBinding(after error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("operation not permitted")
            || message.contains("permission denied")
            || message.contains("read-only")
            || message.contains("writable state is unknown")
    }
}

struct MountHelperOutput {
    let prefixData: Data
    let suffixData: Data
    let omittedByteCount: Int

    var data: Data {
        guard omittedByteCount > 0 else {
            return prefixData
        }
        return prefixData
            + Data("\n[output truncated: \(omittedByteCount) bytes omitted]\n".utf8)
            + suffixData
    }
}

struct MountHelperOutputBuffer {
    private let maxBytes: Int
    private let prefixCapacity: Int
    private let suffixCapacity: Int
    private var prefixData = Data()
    private var suffixData = Data()
    private var totalBytes = 0
    private var isTruncated = false

    init(maxBytes: Int) {
        self.maxBytes = max(0, maxBytes)
        self.prefixCapacity = (self.maxBytes + 1) / 2
        self.suffixCapacity = self.maxBytes / 2
    }

    mutating func append(_ data: Data) {
        let (newTotal, overflow) = totalBytes.addingReportingOverflow(data.count)
        totalBytes = overflow ? Int.max : newTotal

        if !isTruncated {
            let combined = prefixData + data
            if combined.count <= maxBytes {
                prefixData = combined
                return
            }
            isTruncated = true
            prefixData = Data(combined.prefix(prefixCapacity))
            suffixData = Data(combined.suffix(suffixCapacity))
            return
        }

        suffixData.append(data)
        if suffixData.count > suffixCapacity {
            suffixData.removeFirst(suffixData.count - suffixCapacity)
        }
    }

    var snapshot: MountHelperOutput {
        let retainedBytes = prefixData.count + suffixData.count
        return MountHelperOutput(
            prefixData: prefixData,
            suffixData: suffixData,
            omittedByteCount: max(0, totalBytes - retainedBytes)
        )
    }
}

private final class MountHelperOutputCollector: @unchecked Sendable {
    private static let readChunkSize = 8 * 1024
    private static let pollTimeoutMilliseconds: Int32 = 100

    private let fileHandle: FileHandle
    private let fileDescriptor: Int32
    private let queue = DispatchQueue(label: "com.ntfsaccess.mount-helper-output", qos: .utility)
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var buffer: MountHelperOutputBuffer
    private var stopRequested = false

    init?(fileHandle: FileHandle, maxBytes: Int) {
        self.fileHandle = fileHandle
        self.fileDescriptor = fileHandle.fileDescriptor
        self.buffer = MountHelperOutputBuffer(maxBytes: maxBytes)

        let flags = fcntl(fileDescriptor, F_GETFL)
        guard fileDescriptor >= 0,
              flags >= 0,
              fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return nil
        }
    }

    func start() {
        group.enter()
        queue.async { [self] in
            defer { group.leave() }
            drain()
        }
    }

    func stop() {
        lock.lock()
        stopRequested = true
        lock.unlock()
    }

    func wait(timeout: TimeInterval) -> Bool {
        group.wait(timeout: .now() + max(0, timeout)) == .success
    }

    func snapshot() -> MountHelperOutput {
        lock.lock()
        defer { lock.unlock() }
        return buffer.snapshot
    }

    private func drain() {
        var bytes = [UInt8](repeating: 0, count: Self.readChunkSize)
        while !shouldStop {
            var descriptor = pollfd(
                fd: fileDescriptor,
                events: Int16(POLLIN | POLLHUP | POLLERR),
                revents: 0
            )
            let pollResult = Darwin.poll(&descriptor, 1, Self.pollTimeoutMilliseconds)
            if pollResult < 0 {
                if errno == EINTR { continue }
                return
            }
            if pollResult == 0 { continue }
            if descriptor.revents & Int16(POLLNVAL) != 0 { return }
            if descriptor.revents & Int16(POLLIN | POLLHUP | POLLERR) == 0 { continue }

            while !shouldStop {
                let count = bytes.withUnsafeMutableBytes { rawBuffer -> Int in
                    guard let address = rawBuffer.baseAddress else { return 0 }
                    return Darwin.read(fileDescriptor, address, rawBuffer.count)
                }
                if count > 0 {
                    append(Data(bytes[0..<count]))
                    continue
                }
                if count == 0 { return }
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                return
            }
        }
    }

    private var shouldStop: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    private func append(_ data: Data) {
        lock.lock()
        buffer.append(data)
        lock.unlock()
    }
}

struct NTFS3GAttemptResult {
    let succeeded: Bool
    let output: String
    var timedOut: Bool = false
}
