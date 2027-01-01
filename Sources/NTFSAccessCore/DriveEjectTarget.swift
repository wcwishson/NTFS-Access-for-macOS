import Foundation

/// The button represents a physical attachment and its current partition map.
/// A recycled BSD number, a replug or a changed partition map invalidates it.
struct DriveEjectTarget: Equatable {
    let disk: String
    let wholeID: UInt64
    let partitions: [String: UInt64]

    var token: String {
        ([String(wholeID)] + partitions.map { "\($0.key)=\($0.value)" }.sorted()).joined(separator: "|")
    }

    static func resolve(_ device: String, _ disk: String) -> Self? {
        guard let registry = try? FormatTargetRegistry.read(name: device, includeSiblings: true) else { return nil }
        return Self(device: device, disk: disk, registry: registry)
    }

    init?(device: String, disk: String, registry: FormatTargetRegistry) {
        let transport = registry.transport
        guard transport["Physical Interconnect Location"] as? String == "External",
              let bus = transport["Physical Interconnect"] as? String, !bus.isEmpty,
              bus != "Virtual Interface", transport["Virtual Interface Location Path"] == nil,
              registry.whole["Whole"] as? Bool == true, registry.wholeID != 0,
              registry.whole["BSD Name"] as? String == disk,
              registry.partition["BSD Name"] as? String == device,
              registry.partition["Whole"] as? Bool == false,
              registry.dataPartitions.count > 1,
              registry.dataPartitions[device] == registry.partitionID,
              registry.dataPartitions.allSatisfy({ name, id in
                  id != 0 && name != disk && PhysicalDriveIdentity.wholeDiskBSDName(from: name) == disk
              }) else { return nil }
        self.disk = disk
        self.wholeID = registry.wholeID
        self.partitions = registry.dataPartitions
    }

    static func isDataPartition(_ properties: [String: Any]) -> Bool {
        guard properties["Whole"] as? Bool == false,
              let kind = (properties["Content Hint"] ?? properties["Content"]) as? String else { return false }
        // Ordinary GPT drives often have just one data partition plus an EFI partition.
        switch kind.uppercased() {
        case "", "EFI", "APPLE_BOOT", "APPLE_FREE", "MICROSOFT RESERVED", "WINDOWS RECOVERY",
             "C12A7328-F81F-11D2-BA4B-00A0C93EC93B", "E3C9E316-0B5C-4DB8-817D-F92DF00215AE",
             "DE94BBA4-06D1-4D40-A16A-BFD50179D6AC", "426F6F74-0000-11AA-AA11-00306543ECAC":
            return false
        default:
            return true
        }
    }
}
