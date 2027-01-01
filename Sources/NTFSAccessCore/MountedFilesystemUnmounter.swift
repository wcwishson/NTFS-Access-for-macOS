import Darwin
import DiskArbitration
import Foundation
import IOKit

public struct MountedFilesystemFingerprint: Equatable, Sendable {
    public let source: String
    public let target: String
    public let filesystemType: String
    public let fsid0: Int32
    public let fsid1: Int32

    public init(source: String, target: String, filesystemType: String, fsid0: Int32, fsid1: Int32) {
        self.source = source
        self.target = (target as NSString).standardizingPath
        self.filesystemType = filesystemType
        self.fsid0 = fsid0
        self.fsid1 = fsid1
    }

    public init(stat: statfs) throws {
        source = Self.string(from: stat.f_mntfromname)
        target = Self.string(from: stat.f_mntonname)
        filesystemType = Self.string(from: stat.f_fstypename).lowercased()
        fsid0 = stat.f_fsid.val.0
        fsid1 = stat.f_fsid.val.1
        guard fsid0 != 0 || fsid1 != 0 else {
            throw AppError(message: "Refusing to act on a mounted filesystem with an empty filesystem ID.")
        }
    }

    private static func string<T>(from value: T) -> String {
        var copy = value
        return withUnsafePointer(to: &copy) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) {
                String(cString: $0)
            }
        }
    }
}

final class MountedFilesystemLease {
    let fileDescriptor: Int32
    let mountPoint: String
    let fingerprint: MountedFilesystemFingerprint

    private let verifyAction: () throws -> Void
    private let closeAction: (Int32) -> Void
    private var didClose = false

    init(
        fileDescriptor: Int32,
        mountPoint: String,
        fingerprint: MountedFilesystemFingerprint,
        verifyAction: @escaping () throws -> Void,
        closeAction: @escaping (Int32) -> Void = { Darwin.close($0) }
    ) {
        self.fileDescriptor = fileDescriptor
        self.mountPoint = mountPoint
        self.fingerprint = fingerprint
        self.verifyAction = verifyAction
        self.closeAction = closeAction
    }

    deinit {
        close()
    }

    func close() {
        guard !didClose else {
            return
        }
        didClose = true
        closeAction(fileDescriptor)
    }

    func verifyCurrent() throws {
        try verifyAction()
    }
}

struct UnmountSystemCallResult {
    let status: Int32
    let errorNumber: Int32
}

struct DiskArbitrationDiskIdentity: Equatable {
    let deviceIdentifier: String
    let volumeUUID: String?
    let mountPoint: String?
}

struct DiskArbitrationUnmountOutcome: Equatable, Sendable {
    let status: Int32?
    let message: String?

    static let success = DiskArbitrationUnmountOutcome(status: nil, message: nil)

    var isBusy: Bool {
        // A filesystem refusal can arrive as Mach unix_err(EBUSY) instead
        // of Disk Arbitration's own busy status (mach/error.h, err_sub(3)).
        let unixBusy = (Int32(3) << 14) | EBUSY
        return status == Int32(truncatingIfNeeded: kDAReturnBusy) || status == unixBusy || status == EBUSY
    }
}

struct DiskArbitrationUnmountError: LocalizedError {
    let deviceIdentifier: String
    let detail: String

    var errorDescription: String? {
        "Disk Arbitration unmount failed for \(deviceIdentifier): \(detail)"
    }
}

private final class DiskArbitrationUnmountTarget {
    let session: DASession
    let disk: DADisk
    let queue: DispatchQueue

    init(session: DASession, disk: DADisk, queue: DispatchQueue) {
        self.session = session
        self.disk = disk
        self.queue = queue
    }

    deinit {
        DASessionSetDispatchQueue(session, nil)
    }
}

private final class DiskArbitrationCallbackContext {
    let target: DiskArbitrationUnmountTarget
    let completion: @Sendable (DiskArbitrationUnmountOutcome) -> Void

    init(
        target: DiskArbitrationUnmountTarget,
        completion: @escaping @Sendable (DiskArbitrationUnmountOutcome) -> Void
    ) {
        self.target = target
        self.completion = completion
    }
}

final class DiskArbitrationCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var outcome: DiskArbitrationUnmountOutcome?

    func complete(with outcome: DiskArbitrationUnmountOutcome) {
        lock.lock()
        guard self.outcome == nil else {
            lock.unlock()
            return
        }
        self.outcome = outcome
        lock.unlock()
        semaphore.signal()
    }

    func wait(timeout: TimeInterval) -> DiskArbitrationUnmountOutcome? {
        guard timeout > 0,
              semaphore.wait(timeout: .now() + timeout) == .success else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return self.outcome
    }
}

struct MountedFilesystemUnmountError: LocalizedError {
    let deviceIdentifier: String
    let errorNumber: Int32

    var errorDescription: String? {
        if errorNumber == EBUSY { return "This partition is in use. Close open files and try again." }
        return "Eject failed for \(deviceIdentifier): \(String(cString: strerror(errorNumber)))"
    }
}

public protocol MountedFilesystemUnmounting {
    func unmount(volume: DiskVolume, force: Bool) throws
}

final class MountedFilesystemUnmounter: MountedFilesystemUnmounting {
    typealias LeaseOpener = (DiskVolume) throws -> MountedFilesystemLease
    typealias DescriptorUnmount = (Int32, Int32) -> UnmountSystemCallResult
    typealias DiskArbitrationTarget = AnyObject
    typealias DiskArbitrationTargetCreator = (String) -> DiskArbitrationTarget?
    typealias DiskArbitrationIdentityReader = (DiskArbitrationTarget) -> DiskArbitrationDiskIdentity?
    typealias DiskArbitrationUnmountSubmitter = (
        DiskArbitrationTarget,
        UInt32,
        @escaping @Sendable (DiskArbitrationUnmountOutcome) -> Void
    ) -> Void

    private let leaseOpener: LeaseOpener
    private let supportsDescriptorUnmount: () -> Bool
    private let descriptorUnmount: DescriptorUnmount
    private let diskArbitrationTargetCreator: DiskArbitrationTargetCreator
    private let diskArbitrationIdentityReader: DiskArbitrationIdentityReader
    private let diskArbitrationUnmountSubmitter: DiskArbitrationUnmountSubmitter
    private let currentVolume: (String) throws -> DiskVolume
    private let mountTableContains: (MountedFilesystemFingerprint) -> Bool
    private let diskArbitrationTimeout: TimeInterval

    init(
        leaseOpener: LeaseOpener? = nil,
        supportsDescriptorUnmount: (() -> Bool)? = nil,
        descriptorUnmount: DescriptorUnmount? = nil,
        diskArbitrationTargetCreator: DiskArbitrationTargetCreator? = nil,
        diskArbitrationIdentityReader: DiskArbitrationIdentityReader? = nil,
        diskArbitrationUnmountSubmitter: DiskArbitrationUnmountSubmitter? = nil,
        currentVolume: ((String) throws -> DiskVolume)? = nil,
        mountTableContains: ((MountedFilesystemFingerprint) -> Bool)? = nil,
        diskArbitrationTimeout: TimeInterval = 30
    ) {
        self.leaseOpener = leaseOpener ?? Self.openLease
        self.supportsDescriptorUnmount = supportsDescriptorUnmount ?? {
            if #available(macOS 26.0, *) {
                return true
            }
            return false
        }
        self.descriptorUnmount = descriptorUnmount ?? { descriptor, flags in
            if #available(macOS 26.0, *) {
                let status = Darwin.funmount(descriptor, flags)
                return UnmountSystemCallResult(
                    status: status,
                    errorNumber: status == 0 ? 0 : errno
                )
            }
            return UnmountSystemCallResult(status: -1, errorNumber: ENOTSUP)
        }
        self.diskArbitrationTargetCreator = diskArbitrationTargetCreator ?? Self.makeDiskArbitrationTarget
        self.diskArbitrationIdentityReader = diskArbitrationIdentityReader ?? Self.diskArbitrationIdentity
        self.diskArbitrationUnmountSubmitter = diskArbitrationUnmountSubmitter ?? Self.submitDiskArbitrationUnmount
        self.currentVolume = currentVolume ?? { try DiskScanner().info(for: $0) }
        self.mountTableContains = mountTableContains ?? Self.currentMountTableContains
        self.diskArbitrationTimeout = diskArbitrationTimeout
    }

    func unmount(volume: DiskVolume, force: Bool) throws {
        let lease = try Shell.runtimeMetrics.measureStage(identifier: "unmount.lease_open") {
            try leaseOpener(volume)
        }
        defer { lease.close() }
        try Shell.runtimeMetrics.measureStage(identifier: "unmount.lease_verify") {
            try lease.verifyCurrent()
        }
        let flags = force ? Int32(MNT_FORCE) : 0

        let result: UnmountSystemCallResult
        if supportsDescriptorUnmount() {
            result = Shell.runtimeMetrics.measureStage(identifier: "unmount.descriptor_syscall") {
                descriptorUnmount(lease.fileDescriptor, flags)
            }
            // Keep the descriptor alive through funmount, then release it before
            // surfacing the syscall result so close cannot overwrite errno.
            lease.close()
        } else {
            guard let target = diskArbitrationTargetCreator(volume.deviceIdentifier) else {
                throw AppError(message: "Unable to bind Disk Arbitration to \(volume.deviceIdentifier).")
            }
            let refreshedVolume = try Shell.runtimeMetrics.measureStage(identifier: "unmount.disk_arbitration_refresh") {
                try currentVolume(volume.deviceIdentifier)
            }
            try Self.validate(currentVolume: refreshedVolume, matches: volume, mountPoint: lease.mountPoint)
            try lease.verifyCurrent()
            guard mountTableContains(lease.fingerprint) else {
                throw AppError(message: "The mounted filesystem changed before the compatibility unmount could start.")
            }
            guard let identity = diskArbitrationIdentityReader(target) else {
                throw AppError(message: "Unable to verify the Disk Arbitration target for \(volume.deviceIdentifier).")
            }
            try Self.validate(
                diskArbitrationIdentity: identity,
                matches: volume,
                refreshedVolume: refreshedVolume,
                mountPoint: lease.mountPoint
            )

            let completion = DiskArbitrationCompletion()
            let options = force ? UInt32(kDADiskUnmountOptionForce) : UInt32(kDADiskUnmountOptionDefault)
            diskArbitrationUnmountSubmitter(target, options) { outcome in
                completion.complete(with: outcome)
            }
            let outcome = Shell.runtimeMetrics.measureStage(identifier: "unmount.disk_arbitration_wait") {
                completion.wait(timeout: diskArbitrationTimeout)
            }
            guard let outcome else {
                throw DiskArbitrationUnmountError(
                    deviceIdentifier: volume.deviceIdentifier,
                    detail: "timed out after \(diskArbitrationTimeout) seconds"
                )
            }
            guard outcome == .success else {
                if outcome.isBusy {
                    throw MountedFilesystemUnmountError(deviceIdentifier: volume.deviceIdentifier, errorNumber: EBUSY)
                }
                let detail = outcome.message ?? outcome.status.map { "dissenter status \($0)" } ?? "unmount was rejected"
                throw DiskArbitrationUnmountError(deviceIdentifier: volume.deviceIdentifier, detail: detail)
            }
            return
        }

        guard result.status == 0 else {
            throw MountedFilesystemUnmountError(
                deviceIdentifier: volume.deviceIdentifier,
                errorNumber: result.errorNumber
            )
        }
    }

    private static func validate(
        diskArbitrationIdentity identity: DiskArbitrationDiskIdentity,
        matches expectedVolume: DiskVolume,
        refreshedVolume: DiskVolume,
        mountPoint: String
    ) throws {
        guard identity.deviceIdentifier == expectedVolume.deviceIdentifier,
              identity.deviceIdentifier == refreshedVolume.deviceIdentifier,
              identity.mountPoint == mountPoint else {
            throw AppError(message: "The Disk Arbitration target does not match the verified mounted partition.")
        }
        if let expectedUUID = expectedVolume.volumeUUID {
            guard let actualUUID = identity.volumeUUID,
                  expectedUUID.caseInsensitiveCompare(actualUUID) == .orderedSame else {
                throw AppError(message: "The Disk Arbitration target volume identity changed before unmounting.")
            }
        }
    }

    private static func makeDiskArbitrationTarget(deviceIdentifier: String) -> DiskArbitrationTarget? {
        guard let session = DASessionCreate(kCFAllocatorDefault) else {
            return nil
        }
        let queue = DispatchQueue(label: "com.ntfsaccess.disk-arbitration-unmount")
        DASessionSetDispatchQueue(session, queue)
        guard let disk = deviceIdentifier.withCString({
            DADiskCreateFromBSDName(kCFAllocatorDefault, session, $0)
        }) else {
            DASessionSetDispatchQueue(session, nil)
            return nil
        }
        return DiskArbitrationUnmountTarget(session: session, disk: disk, queue: queue)
    }

    private static func diskArbitrationIdentity(target: DiskArbitrationTarget) -> DiskArbitrationDiskIdentity? {
        guard let target = target as? DiskArbitrationUnmountTarget,
              let description = DADiskCopyDescription(target.disk) as NSDictionary? else {
            return nil
        }
        let deviceIdentifier = description[kDADiskDescriptionMediaBSDNameKey] as? String
        let volumeUUID = (description[kDADiskDescriptionVolumeUUIDKey] as? UUID)?.uuidString
            ?? (description[kDADiskDescriptionVolumeUUIDKey] as? NSUUID)?.uuidString
        let mountPoint = (description[kDADiskDescriptionVolumePathKey] as? URL)?.standardizedFileURL.path
        guard let deviceIdentifier else {
            return nil
        }
        return DiskArbitrationDiskIdentity(
            deviceIdentifier: deviceIdentifier,
            volumeUUID: volumeUUID,
            mountPoint: mountPoint
        )
    }

    private static func submitDiskArbitrationUnmount(
        target: DiskArbitrationTarget,
        options: UInt32,
        completion: @escaping @Sendable (DiskArbitrationUnmountOutcome) -> Void
    ) {
        guard let target = target as? DiskArbitrationUnmountTarget else {
            completion(DiskArbitrationUnmountOutcome(status: Int32(kDAReturnBadArgument), message: "invalid Disk Arbitration target"))
            return
        }
        let context = Unmanaged.passRetained(
            DiskArbitrationCallbackContext(target: target, completion: completion)
        )
        DADiskUnmount(target.disk, options, diskOperationCompleted, context.toOpaque())
    }

    private static let diskOperationCompleted: DADiskUnmountCallback = { _, dissenter, rawContext in
        guard let rawContext else { return }
        let context = Unmanaged<DiskArbitrationCallbackContext>.fromOpaque(rawContext).takeRetainedValue()
        guard let dissenter else {
            context.completion(.success)
            return
        }
        context.completion(DiskArbitrationUnmountOutcome(
            status: DADissenterGetStatus(dissenter),
            message: DADissenterGetStatusString(dissenter) as String?
        ))
    }

    static func ejectPhysicalDrive(_ expected: DriveEjectTarget, waitForFlush: () throws -> Void) throws {
        let changed = DriveEjectPlan.changed
        func bind(_ name: String, _ id: UInt64) throws -> DiskArbitrationUnmountTarget {
            guard let target = makeDiskArbitrationTarget(deviceIdentifier: name) as? DiskArbitrationUnmountTarget,
                  let description = DADiskCopyDescription(target.disk) as NSDictionary?,
                  description[kDADiskDescriptionMediaWholeKey] as? Bool == true,
                  description[kDADiskDescriptionDeviceInternalKey] as? Bool == false,
                  description[kDADiskDescriptionMediaBSDNameKey] as? String == name else { throw changed }
            let media = DADiskCopyIOMedia(target.disk)
            guard media != IO_OBJECT_NULL else { throw changed }
            defer { IOObjectRelease(media) }
            guard try DriveEjectPlan.registryID(media) == id else { throw changed }
            return target
        }

        let target = try bind(expected.disk, expected.wholeID)
        func readContainers() throws -> [String: UInt64] {
            guard let partition = expected.partitions.keys.first,
                  DriveEjectTarget.resolve(partition, expected.disk) == expected else { throw changed }
            let media = DADiskCopyIOMedia(target.disk)
            guard media != IO_OBJECT_NULL else { throw changed }
            defer { IOObjectRelease(media) }
            return try DriveEjectPlan.containers(on: media, for: expected)
        }
        let plan = try DriveEjectPlan(drive: expected, containers: readContainers())

        func wait(_ completion: DiskArbitrationCompletion, allowAlreadyUnmounted: Bool = false) throws {
            guard let result = completion.wait(timeout: 90) else {
                throw AppError(message: "Eject timed out. Leave the drive connected and check Finder.")
            }
            if allowAlreadyUnmounted, result.status == Int32(truncatingIfNeeded: kDAReturnNotMounted) { return }
            guard result == .success else {
                if result.isBusy { throw DriveEjectPlan.busy }
                throw AppError(message: result.message ?? "macOS could not eject this drive. Leave it connected.")
            }
        }

        try plan.perform(validate: {
            guard try readContainers() == plan.containers else { throw changed }
        }, sources: FormatTargetRegistry.mountSources, activity: {
            let media = DADiskCopyIOMedia(target.disk)
            guard media != IO_OBJECT_NULL else { throw changed }
            defer { IOObjectRelease(media) }
            return try plan.activity(on: media)
        }, unmount: { name, id in
            let current = try bind(name, id)
            let unmount = DiskArbitrationCompletion()
            submitDiskArbitrationUnmount(target: current, options: UInt32(kDADiskUnmountOptionWhole)) {
                unmount.complete(with: $0)
            }
            try wait(unmount, allowAlreadyUnmounted: true)
        }, waitForFlush: waitForFlush, eject: {
            let eject = DiskArbitrationCompletion()
            let context = DiskArbitrationCallbackContext(target: target) { eject.complete(with: $0) }
            DADiskEject(target.disk, UInt32(kDADiskEjectOptionDefault), diskOperationCompleted,
                        Unmanaged.passRetained(context).toOpaque())
            try wait(eject)
        })
    }

    private static func openLease(for volume: DiskVolume) throws -> MountedFilesystemLease {
        guard let requestedMountPoint = volume.mountPoint, !requestedMountPoint.isEmpty else {
            throw AppError(message: "Refusing to unmount \(volume.deviceIdentifier) without its verified current mount point.")
        }
        let mountURL = URL(fileURLWithPath: requestedMountPoint, isDirectory: true).standardizedFileURL
        let mountRoot = mountURL.deletingLastPathComponent()
        let component = mountURL.lastPathComponent
        guard mountRoot.path == "/Volumes",
              !component.isEmpty,
              component != ".",
              component != ".." else {
            throw AppError(message: "Refusing unmount outside the trusted /Volumes mount root: \(requestedMountPoint)")
        }

        let rootDescriptor = Darwin.open(
            mountRoot.path,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        )
        guard rootDescriptor >= 0 else {
            throw posixError("Unable to open the trusted mount root")
        }
        defer { Darwin.close(rootDescriptor) }

        let mountDescriptor = component.withCString { pointer in
            // A normal read descriptor can itself keep the volume busy.
            // This lease only observes identity and binds funmount.
            openat(
                rootDescriptor,
                pointer,
                O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard mountDescriptor >= 0 else {
            throw posixError("Unable to open mounted filesystem \(mountURL.path)")
        }

        do {
            let fingerprint = try fingerprint(for: mountDescriptor)
            try validate(
                fingerprint: fingerprint,
                mountPoint: mountURL.path,
                expectedVolume: volume
            )
            let currentVolume = try DiskScanner().info(for: volume.deviceIdentifier)
            try validate(currentVolume: currentVolume, matches: volume, mountPoint: mountURL.path)

            return MountedFilesystemLease(
                fileDescriptor: mountDescriptor,
                mountPoint: mountURL.path,
                fingerprint: fingerprint,
                verifyAction: {
                    let current = try Self.fingerprint(for: mountDescriptor)
                    guard current == fingerprint else {
                        throw AppError(message: "The mounted filesystem changed after its root was opened.")
                    }
                }
            )
        } catch {
            Darwin.close(mountDescriptor)
            throw error
        }
    }

    private static func validate(
        fingerprint: MountedFilesystemFingerprint,
        mountPoint: String,
        expectedVolume: DiskVolume
    ) throws {
        let expectedSources = [
            "/dev/\(expectedVolume.deviceIdentifier)",
            "/dev/r\(expectedVolume.deviceIdentifier)"
        ]
        guard fingerprint.target == mountPoint,
              expectedSources.contains(fingerprint.source) else {
            throw AppError(message: "The opened mount point is backed by a different device or mount.")
        }
        guard fingerprint.filesystemType.contains("fuse")
                || fingerprint.filesystemType.contains("ntfs") else {
            throw AppError(message: "The opened mount point is not an NTFS or macFUSE filesystem.")
        }
    }

    private static func validate(
        currentVolume: DiskVolume,
        matches expectedVolume: DiskVolume,
        mountPoint: String
    ) throws {
        guard expectedVolume.matchesDurableIdentity(of: currentVolume),
              currentVolume.isMounted,
              currentVolume.mountPoint == mountPoint else {
            throw AppError(message: "The mounted NTFS volume identity changed before unmounting.")
        }
    }

    private static func fingerprint(for descriptor: Int32) throws -> MountedFilesystemFingerprint {
        var status = statfs()
        guard Darwin.fstatfs(descriptor, &status) == 0 else {
            throw posixError("Unable to inspect the opened mounted filesystem")
        }
        return try MountedFilesystemFingerprint(stat: status)
    }

    private static func currentMountTableContains(_ fingerprint: MountedFilesystemFingerprint) -> Bool {
        let count = getfsstat(nil, 0, MNT_WAIT)
        guard count > 0 else {
            return false
        }
        var entries = Array(repeating: statfs(), count: Int(count))
        let byteCount = entries.count * MemoryLayout<statfs>.stride
        guard byteCount <= Int(Int32.max) else {
            return false
        }
        let actualCount = entries.withUnsafeMutableBufferPointer { buffer in
            getfsstat(buffer.baseAddress, Int32(byteCount), MNT_WAIT)
        }
        guard actualCount >= 0 else {
            return false
        }
        return entries.prefix(Int(actualCount)).contains { entry in
            (try? MountedFilesystemFingerprint(stat: entry)) == fingerprint
        }
    }

    private static func posixError(_ message: String) -> AppError {
        let code = errno
        return AppError(message: "\(message): \(String(cString: strerror(code)))")
    }
}
