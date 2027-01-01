import DiskArbitration
import Foundation

/// Disk Arbitration announces the whole drive and its slices before its
/// automatic mount completes. Let the system helper finish before scanning
/// that batch. This tracks events only, never authority to mount.
struct MountArrivalBatch {
    private(set) var disks = Set<String>()
    private(set) var awaitingMount = Set<String>()
    private(set) var ticket: UUID?

    mutating func add(_ name: String, automatic: Bool) -> UUID? {
        guard let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: name) else { return nil }
        disks.insert(disk)
        if automatic { awaitingMount.insert(name) }
        guard ticket == nil else { return nil }
        let id = UUID()
        ticket = id
        return id
    }

    mutating func absorbsChange(_ name: String, mounted: Bool) -> Bool {
        guard let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: name),
              disks.contains(disk) else { return false }
        if mounted { awaitingMount.remove(name) }
        return true
    }

    mutating func finish(_ id: UUID, expired: Bool) -> Bool {
        guard ticket == id, expired || awaitingMount.isEmpty else { return false }
        self = Self()
        return true
    }

    static func expectsAutomaticMount(_ record: NSDictionary) -> Bool {
        record[kDADiskDescriptionDeviceInternalKey] as? Bool == false &&
        record[kDADiskDescriptionMediaWholeKey] as? Bool == false &&
        record[kDADiskDescriptionVolumeMountableKey] as? Bool == true &&
        record[kDADiskDescriptionVolumeKindKey] as? String == "ntfsaccess" &&
        record[kDADiskDescriptionVolumePathKey] == nil
    }
}
