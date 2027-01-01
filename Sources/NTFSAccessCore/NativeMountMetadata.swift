import DiskArbitration
import Foundation
import IOKit

/// Disk Management can serialize diskutil requests behind the very mount
/// helper that sent them. Use a fresh, independently cross-checked snapshot
/// for direct NTFS Access GPT partitions. Never cache a mount authorization.
struct NativeMountMetadata {
    let attributes: [String: Any]
    let attachment: String
    let fingerprint: String

    static func read(_ name: String) throws -> Self? {
        guard name.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil,
              let registry = try? FormatTargetRegistry.read(name: name),
              registry.transport["Physical Interconnect Location"] as? String == "External",
              registry.whole["Content"] as? String == "GUID_partition_scheme",
              registry.partition["Leaf"] as? Bool == true,
              registry.partition["Writable"] as? Bool == true,
              registry.whole["Writable"] as? Bool == true,
              let uuid = registry.partition["UUID"] as? String, UUID(uuidString: uuid) != nil,
              let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, name),
              let description = DADiskCopyDescription(disk) as NSDictionary?,
              description[kDADiskDescriptionVolumeKindKey] as? String == "ntfsaccess",
              description[kDADiskDescriptionVolumeUUIDKey] == nil,
              let whole = DADiskCopyWholeDisk(disk),
              let parent = DADiskCopyDescription(whole) as NSDictionary?,
              let mediaUUID = description[kDADiskDescriptionMediaUUIDKey] as CFTypeRef?,
              CFGetTypeID(mediaUUID) == CFUUIDGetTypeID() else { return nil }

        let path = "/dev/" + name
        let geometry = try registry.geometry(for: path, mountedSources: FormatTargetRegistry.mountSources())
        guard let parentName = geometry.parentWholeDisk, let attachment = geometry.attachmentIdentity,
              let fingerprint = geometry.mediaIdentity, let offset = geometry.partitionStartSector,
              let bus = registry.transport["Physical Interconnect"] as? String,
              let size = registry.whole["Size"] as? NSNumber else { return nil }
        // A mount in transition must not be confused with an available raw
        // device. A path requires agreement from the live filesystem too.
        let location = description[kDADiskDescriptionVolumePathKey]
        let point = (location as? URL)?.path
        let writable: Bool
        if let point {
            guard geometry.isMounted == true, point.hasPrefix("/Volumes/"),
                  let state = DiskScanner.defaultMountedState(point, deviceIdentifier: name),
                  state.isMounted else { return nil }
            writable = state.isWritable
        } else {
            guard location == nil else { return nil }
            writable = false
        }
        let diskID = CFUUIDCreateString(nil, (mediaUUID as! CFUUID)) as String
        guard uuid.caseInsensitiveCompare(diskID) == .orderedSame,
              geometry.isMounted == (point != nil),
              matches(description, name: name, whole: false, bus: bus,
                      size: geometry.totalSectors * geometry.sectorSize, sector: geometry.sectorSize),
              matches(parent, name: parentName, whole: true, bus: bus,
                      size: size.uint64Value, sector: geometry.sectorSize),
              entryID(disk) == registry.partitionID, entryID(whole) == registry.wholeID,
              PhysicalDriveIdentity.attachmentIdentity(for: name) == attachment else {
            throw AppError(message: "The disk or mount state changed while inspecting \(path).")
        }
        // Path-derived drive IDs need diskutil's exact DeviceTreePath.
        guard PhysicalDriveIdentity.resolve(bsdName: parentName, metadata: [:]) != nil else { return nil }

        var attributes: [String: Any] = [
            "DeviceIdentifier": name, "DeviceNode": path, "DiskUUID": uuid,
            "ParentWholeDisk": parentName, "WholeDisk": false, "Internal": false,
            "DeviceBlockSize": geometry.sectorSize, "Size": geometry.totalSectors * geometry.sectorSize,
            "PartitionMapPartitionOffset": offset * geometry.sectorSize, "BusProtocol": bus,
            "Mounted": point != nil, "Writable": writable, "WritableMedia": true, "FilesystemType": "ntfsaccess",
            "FilesystemName": "NTFS Access"
        ]
        attributes["MountPoint"] = point
        attributes["ParentWholeDiskName"] = parent[kDADiskDescriptionDeviceModelKey] as? String
        attributes["VolumeName"] = description[kDADiskDescriptionVolumeNameKey] as? String
        return Self(attributes: attributes, attachment: attachment, fingerprint: fingerprint)
    }

    static func matches(_ record: NSDictionary, name: String, whole: Bool, bus: String,
                        size: UInt64, sector: UInt64) -> Bool {
        record[kDADiskDescriptionMediaBSDNameKey] as? String == name &&
        record[kDADiskDescriptionDeviceInternalKey] as? Bool == false &&
        record[kDADiskDescriptionDeviceProtocolKey] as? String == bus &&
        record[kDADiskDescriptionMediaWholeKey] as? Bool == whole &&
        record[kDADiskDescriptionMediaWritableKey] as? Bool == true &&
        record[kDADiskDescriptionMediaSizeKey] as? NSNumber == NSNumber(value: size) &&
        record[kDADiskDescriptionMediaBlockSizeKey] as? NSNumber == NSNumber(value: sector)
    }

    private static func entryID(_ disk: DADisk) -> UInt64? {
        let media = DADiskCopyIOMedia(disk)
        guard media != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(media) }
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS ? id : nil
    }
}
