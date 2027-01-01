import Darwin
import Foundation
import IOKit
import IOKit.storage

// Disk Utility invokes newfs while the partition map is changing. Calling back
// into Disk Management here can wait on the erase that is waiting for us.
extension DevicePathResolver {
    public static func formatGeometry(for argument: String) throws -> DiskDeviceGeometry {
        let path = try normalizedBlockDevicePath(argument)
        let name = String(path.dropFirst("/dev/".count))
        guard name.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil else {
            throw AppError(message: "Refusing to format a whole disk. Select an external partition.")
        }
        let snapshot = try FormatTargetRegistry.read(name: name)
        let geometry = try snapshot.geometry(for: path, mountedSources: FormatTargetRegistry.mountSources())
        guard PhysicalDriveIdentity.attachmentIdentity(for: name) == geometry.attachmentIdentity else {
            throw AppError(message: "The parent drive changed while inspecting \(path).")
        }
        return geometry
    }
}

struct FormatTargetRegistry {
    var partition: [String: Any]
    var whole: [String: Any]
    var transport: [String: Any]
    var partitionID: UInt64
    var wholeID: UInt64
    var dataPartitions: [String: UInt64] = [:]
    var blockDeviceNumber: UInt32?

    func geometry(for path: String, mountedSources: Set<String>) throws -> DiskDeviceGeometry {
        guard let name = partition["BSD Name"] as? String, path == "/dev/" + name,
              let parent = whole["BSD Name"] as? String,
              parent.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil,
              name.range(of: #"^disk[0-9]+s[1-9][0-9]*$"#, options: .regularExpression) != nil,
              PhysicalDriveIdentity.wholeDiskBSDName(from: name) == parent,
              let entry = number(partition["Partition ID"]), entry > 0,
              partitionID != 0, wholeID != 0, partitionID != wholeID,
              flag(partition["Whole"]) == false, flag(whole["Whole"]) == true,
              flag(partition["Leaf"]) == true else {
            throw AppError(message: "Unable to verify a direct, unused partition of a whole disk at \(path).")
        }
        // After inserting or removing a partition, the GPT slot and BSD suffix
        // can differ. Bind the actual block node to the same IOMedia instead.
        guard let device = blockDeviceNumber,
              number(partition["BSD Major"]) == UInt64(device >> 24),
              number(partition["BSD Minor"]) == UInt64(device & 0x00ff_ffff) else {
            throw AppError(message: "The block device does not match the live partition at \(path).")
        }
        guard transport["Physical Interconnect Location"] as? String == "External",
              let bus = transport["Physical Interconnect"] as? String, !bus.isEmpty,
              bus != "Virtual Interface", transport["Virtual Interface Location Path"] == nil else {
            throw AppError(message: "Refusing to format a disk without a verified external physical connection.")
        }
        guard flag(partition["Writable"]) == true, flag(whole["Writable"]) == true else {
            throw AppError(message: "The partition and its parent must both be writable.")
        }
        guard let sector = number(partition["Preferred Block Size"]),
              [512, 1024, 2048, 4096].contains(sector), number(whole["Preferred Block Size"]) == sector,
              let offset = number(partition["Base"]), offset > 0, offset.isMultiple(of: sector),
              let size = number(partition["Size"]), size > 0, size.isMultiple(of: sector),
              let capacity = number(whole["Size"]), capacity.isMultiple(of: sector),
              offset < capacity, size <= capacity - offset else {
            throw AppError(message: "Invalid or out-of-bounds partition geometry for \(path).")
        }

        let deviceNames = [name, parent].flatMap { ["/dev/" + $0, "/dev/r" + $0] }
        let uuid = partition["UUID"] as? String
        // The partition entry changes if a device name is recycled, even on
        // the same USB attachment with exactly the same partition geometry.
        let fingerprint = [
            "registry-\(partitionID)", parent, String(capacity), uuid ?? "", String(entry), String(device),
            partition["Content Hint"] as? String ?? "", bus
        ].joined(separator: "|")
        return DiskDeviceGeometry(
            blockDevicePath: path, sectorSize: sector, totalSectors: size / sector,
            partitionStartSector: offset / sector, isWholeDisk: false, isInternal: false,
            mediaReadOnly: false, isMounted: !mountedSources.isDisjoint(with: deviceNames),
            parentWholeDisk: parent, attachmentIdentity: String(format: "ioregistry-%016llx", wholeID),
            mediaIdentity: fingerprint, diskUUID: uuid
        )
    }

    private func flag(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    private func number(_ value: Any?) -> UInt64? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return UInt64(n.stringValue)
    }

    static func read(name: String, includeSiblings: Bool = false) throws -> Self {
        let unavailable = AppError(message: "Unable to verify the live partition map for /dev/\(name).")
        func parentOf(_ entry: io_registry_entry_t, type: String) throws -> io_registry_entry_t {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else {
                throw unavailable
            }
            guard IOObjectConformsTo(parent, type) != 0 else {
                IOObjectRelease(parent)
                throw unavailable
            }
            return parent
        }
        func entryID(_ entry: io_registry_entry_t) throws -> UInt64 {
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { throw unavailable }
            return id
        }
        func properties(_ entry: io_registry_entry_t) throws -> [String: Any] {
            var result: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &result, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dictionary = result?.takeRetainedValue() as? [String: Any] else { throw unavailable }
            return dictionary
        }
        guard let match = IOBSDNameMatching(kIOMainPortDefault, 0, name) else { throw unavailable }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard media != IO_OBJECT_NULL else { throw unavailable }
        defer { IOObjectRelease(media) }
        guard IOObjectConformsTo(media, "IOMedia") != 0 else { throw unavailable }
        let scheme = try parentOf(media, type: "IOPartitionScheme")
        defer { IOObjectRelease(scheme) }
        let disk = try parentOf(scheme, type: "IOMedia")
        defer { IOObjectRelease(disk) }
        let driver = try parentOf(disk, type: "IOBlockStorageDriver")
        defer { IOObjectRelease(driver) }
        let device = try parentOf(driver, type: "IOBlockStorageDevice")
        defer { IOObjectRelease(device) }
        guard let transport = try properties(device)["Protocol Characteristics"] as? [String: Any] else {
            throw unavailable
        }
        var result = try Self(partition: properties(media), whole: properties(disk), transport: transport,
                              partitionID: entryID(media), wholeID: entryID(disk))
        var node = stat()
        if result.partition["BSD Name"] as? String == name,
           Darwin.lstat("/dev/" + name, &node) == 0,
           node.st_mode & mode_t(S_IFMT) == mode_t(S_IFBLK) {
            result.blockDeviceNumber = UInt32(bitPattern: node.st_rdev)
        }
        if includeSiblings {
            var iterator: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(scheme, kIOServicePlane, &iterator) == KERN_SUCCESS else {
                throw unavailable
            }
            defer { IOObjectRelease(iterator) }
            while true {
                let child = IOIteratorNext(iterator)
                guard child != IO_OBJECT_NULL else { break }
                defer { IOObjectRelease(child) }
                guard IOObjectConformsTo(child, "IOMedia") != 0 else { continue }
                let metadata = try properties(child)
                if let bsdName = metadata["BSD Name"] as? String, DriveEjectTarget.isDataPartition(metadata) {
                    result.dataPartitions[bsdName] = try entryID(child)
                }
            }
            guard IOIteratorIsValid(iterator) != 0 else { throw unavailable }
        }
        return result
    }

    // Use cached kernel mount records. Refreshing unrelated network volumes
    // can block an erase even when the target is entirely local.
    static func mountSources() throws -> Set<String> {
        let unavailable = AppError(message: "Cannot verify the current mount table.")
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0, count < 100_000 else { throw unavailable }
        var entries = Array(repeating: statfs(), count: Int(count) + 16)
        let bytes = Int32(entries.count * MemoryLayout<statfs>.stride)
        let actual = entries.withUnsafeMutableBufferPointer { getfsstat($0.baseAddress, bytes, MNT_NOWAIT) }
        guard actual > 0, actual < entries.count else { throw unavailable }
        return Set(entries.prefix(Int(actual)).map { entry in
            var source = entry.f_mntfromname
            return withUnsafeBytes(of: &source) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        })
    }
}
