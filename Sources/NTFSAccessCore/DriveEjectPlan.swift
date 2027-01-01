import Foundation
import IOKit
import IOKit.storage

/// APFS volumes belong to synthesized whole disks. Disk Arbitration's
/// "whole" unmount on the physical disk does not cover those disks.
struct DriveEjectPlan {
    let drive: DriveEjectTarget
    let containers: [String: UInt64]

    static let changed = AppError(message: "The drive layout changed or could not be verified. Rescan before trying again.")
    static let busy = AppError(message: "Drive in use. Wait for transfers to finish, close open files and try Eject All again.")

    struct Activity: Equatable {
        let read: UInt64
        let written: UInt64
    }

    // These counters cover the physical medium, including non-NTFS partitions.
    // Never open a file or scan other disks to look for activity.
    func activity(on media: io_registry_entry_t) throws -> Activity? {
        guard try Self.registryID(media) == drive.wholeID else { throw Self.changed }
        var driver: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(media, kIOServicePlane, &driver) == KERN_SUCCESS else { throw Self.changed }
        defer { IOObjectRelease(driver) }
        guard IOObjectConformsTo(driver, "IOBlockStorageDriver") != 0 else { throw Self.changed }
        guard let stats = Self.property(driver, kIOBlockStorageDriverStatisticsKey) as? [String: Any],
              let read = stats[kIOBlockStorageDriverStatisticsBytesReadKey] as? UInt64,
              let written = stats[kIOBlockStorageDriverStatisticsBytesWrittenKey] as? UInt64 else { return nil }
        return Activity(read: read, written: written)
    }

    /// Follow only the selected physical medium's descendants. Never guess a
    /// container from a partition number, volume name or mount path.
    static func containers(on media: io_registry_entry_t, for drive: DriveEjectTarget) throws -> [String: UInt64] {
        guard try registryID(media) == drive.wholeID else { throw changed }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(media, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else { throw changed }
        defer { IOObjectRelease(iterator) }
        var result = [String: UInt64]()
        while case let entry = IOIteratorNext(iterator), entry != IO_OBJECT_NULL {
            defer { IOObjectRelease(entry) }
            guard IOObjectConformsTo(entry, "IOMedia") != 0 else { continue }
            guard let whole = property(entry, "Whole") as? Bool else { throw changed }
            guard whole else { continue }
            // Refuse unknown stacked media or a container that could involve
            // another physical drive (for example, a multi-store container).
            guard IOObjectConformsTo(entry, "AppleAPFSMedia") != 0,
                  let name = property(entry, "BSD Name") as? String,
                  name != drive.disk, PhysicalDriveIdentity.wholeDiskBSDName(from: name) == name,
                  result[name] == nil else { throw changed }
            let scheme = try singleParent(of: entry)
            defer { IOObjectRelease(scheme) }
            let store = try singleParent(of: scheme)
            defer { IOObjectRelease(store) }
            guard let partition = property(store, "BSD Name") as? String,
                  try registryID(store) == drive.partitions[partition] else { throw changed }
            result[name] = try registryID(entry)
        }
        guard IOIteratorIsValid(iterator) != 0 else { throw changed }
        return result
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func registryID(_ entry: io_registry_entry_t) throws -> UInt64 {
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS, id != 0 else { throw changed }
        return id
    }

    private static func singleParent(of entry: io_registry_entry_t) throws -> io_registry_entry_t {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { throw changed }
        defer { IOObjectRelease(iterator) }
        let parent = IOIteratorNext(iterator)
        guard parent != IO_OBJECT_NULL else { throw changed }
        let other = IOIteratorNext(iterator)
        guard other == IO_OBJECT_NULL, IOIteratorIsValid(iterator) != 0 else {
            if other != IO_OBJECT_NULL { IOObjectRelease(other) }
            IOObjectRelease(parent)
            throw changed
        }
        return parent
    }

    /// Also match mounted snapshots (name@/dev/diskNsXsY), never disk10 for disk1.
    func mountedDisks(in sources: Set<String>) -> Set<String> {
        let candidates = Set(containers.keys).union([drive.disk])
        return Set(sources.compactMap { source in
            guard let path = source.components(separatedBy: "@").last, path.hasPrefix("/dev/") else { return nil }
            let device = String(path.dropFirst(5))
            guard let match = device.range(of: #"^r?disk[0-9]+(?=(s[0-9]+)*$)"#, options: .regularExpression),
                  let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: String(device[match])),
                  candidates.contains(disk) else { return nil }
            return disk
        })
    }

    func perform(validate: () throws -> Void, sources: () throws -> Set<String>,
                 activity: () throws -> Activity?,
                 waitForSample: () -> Void = { Thread.sleep(forTimeInterval: 0.35) },
                 unmount: (String, UInt64) throws -> Void, waitForFlush: () throws -> Void,
                 eject: () throws -> Void) throws {
        func verifyUnmounted() throws {
            guard try mountedDisks(in: sources()).isEmpty else {
                throw AppError(message: "Volumes are still mounted. Keep the drive connected and retry Eject All.")
            }
        }
        // Catch transfers before detaching any idle siblings. Quiet counters
        // cannot rule out open files, buffered writes or a new transfer.
        // Normal, non-forced unmounts and the worker flush remain mandatory.
        try validate()
        if let initial = try activity() {
            waitForSample()
            guard let current = try activity() else { throw Self.changed }
            guard current == initial else { throw Self.busy }
        }
        for (name, id) in containers.sorted(by: { $0.key < $1.key }) {
            guard try mountedDisks(in: sources()).contains(name) else { continue }
            try validate()
            try unmount(name, id)
            guard try !mountedDisks(in: sources()).contains(name) else {
                throw AppError(message: "An APFS volume is still mounted. Keep the drive connected.")
            }
        }
        try validate()
        try unmount(drive.disk, drive.wholeID)
        try waitForFlush()
        try validate()
        try verifyUnmounted()
        try eject()
        try verifyUnmounted()
    }
}
