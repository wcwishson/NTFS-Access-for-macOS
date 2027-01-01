import Darwin
import Foundation

/// Read-only dashboard metadata. Free bytes belong to a filesystem, never
/// to the partition map. Never infer free space from missing NTFS rows.
public struct DriveStorage: Equatable, Sendable, Encodable {
    public let diskBytes: UInt64?
    public let partitionBytes: UInt64?
    public let connection: String?
    public let partitionMap: String?
    public let volumeBytes: UInt64?
    public let availableBytes: UInt64?
    public let allocationUnitBytes: UInt64?

    // A BSD disk number can be reused after unplugging. Keep the registry
    // identity local to this attachment, out of dashboard JSON and reports.
    package struct Attachment: Equatable, Sendable {
        let diskID: UInt64
        package let partitionID: UInt64
    }
    package let attachment: Attachment

    private enum CodingKeys: CodingKey {
        case diskBytes, partitionBytes, connection, partitionMap, volumeBytes, availableBytes, allocationUnitBytes
    }

    public var usedBytes: UInt64? {
        guard let volumeBytes, let availableBytes, availableBytes <= volumeBytes else { return nil }
        return volumeBytes - availableBytes
    }

    public static func read(device: String, parent: String, mountPoint: String) -> Self? {
        guard PhysicalDriveIdentity.wholeDiskBSDName(from: device) == parent,
              let registry = try? FormatTargetRegistry.read(name: device),
              registry.partition["BSD Name"] as? String == device,
              registry.whole["BSD Name"] as? String == parent,
              registry.transport["Physical Interconnect Location"] as? String == "External" else { return nil }
        var info = statfs()
        var space: (total: UInt64, available: UInt64, unit: UInt64)?
        if mountPoint.hasPrefix("/Volumes/"), statfs(mountPoint, &info) == 0,
           let fingerprint = try? MountedFilesystemFingerprint(stat: info),
           fingerprint.target == mountPoint,
           ["/dev/\(device)", "/dev/r\(device)"].contains(fingerprint.source) {
            space = bytes(blocks: info.f_blocks, available: info.f_bavail, blockSize: UInt64(info.f_bsize))
        }
        guard PhysicalDriveIdentity.attachmentIdentity(for: parent) ==
                String(format: "ioregistry-%016llx", registry.wholeID) else { return nil }
        return Self(diskBytes: registry.whole["Size"] as? UInt64,
                    partitionBytes: registry.partition["Size"] as? UInt64,
                    connection: registry.transport["Physical Interconnect"] as? String,
                    partitionMap: registry.whole["Content"] as? String,
                    volumeBytes: space?.total, availableBytes: space?.available, allocationUnitBytes: space?.unit,
                    attachment: Attachment(diskID: registry.wholeID, partitionID: registry.partitionID))
    }

    static func bytes(blocks: UInt64, available: UInt64, blockSize: UInt64) -> (total: UInt64, available: UInt64, unit: UInt64)? {
        guard blocks > 0, available <= blocks, blockSize > 0,
              blocks <= UInt64(Int64.max) / blockSize else { return nil }
        return (blocks * blockSize, available * blockSize, blockSize)
    }
}
