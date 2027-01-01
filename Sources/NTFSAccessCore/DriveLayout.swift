import DiskArbitration
import Foundation
import IOKit
import IOKit.storage

/// Data partitions grouped by physical store. Only daemon-supplied NTFS
/// rows are managed. All other volumes use normal macOS mount semantics.
package struct DriveLayout: Equatable, Sendable, Encodable {
    package struct Volume: Equatable, Sendable, Encodable, Identifiable {
        package let device: String
        package let name: String
        package let mounted: Bool
        package let locked: Bool
        package let nativeMountable: Bool
        package let registryID: UInt64
        package var nativeReadOnly = false
        enum CodingKeys: String, CodingKey { case device, name, mounted, locked, nativeMountable, nativeReadOnly }
        package var id: String { device }
    }

    package struct Partition: Equatable, Sendable, Encodable, Identifiable {
        package let device: String
        package let offset: UInt64
        package let bytes: UInt64
        package let format: String?
        package let managed: Bool
        package let volumes: [Volume]
        package var id: String { device }
        package var mountedCount: Int { volumes.filter(\.mounted).count }
    }

    package let partitions: [Partition]
    package var nativeCandidates: [Volume] {
        partitions.filter { !$0.managed }.flatMap(\.volumes).filter { $0.nativeMountable && !$0.mounted && !$0.locked }
    }
    package var volumeCount: Int { partitions.reduce(0) { $0 + $1.volumes.count } }
    package var mountedCount: Int { partitions.reduce(0) { $0 + $1.mountedCount } }

    package func sameMedia(as other: DriveLayout) -> Bool {
        guard partitions.count == other.partitions.count else { return false }
        return zip(partitions, other.partitions).allSatisfy { a, b in
            a.device == b.device && a.offset == b.offset && a.bytes == b.bytes && a.format == b.format &&
            a.managed == b.managed && a.volumes.count == b.volumes.count &&
            zip(a.volumes, b.volumes).allSatisfy { $0.device == $1.device && $0.registryID == $1.registryID }
        }
    }

    init?(_ items: [Partition], expected: Set<String>, managed: Set<String>) {
        // A newly created partition can receive a BSD suffix unrelated to
        // its position. Sort by physical offset, and count APFS space once.
        let ordered = items.sorted { $0.offset < $1.offset }
        let devices = Set(ordered.map(\.device))
        let volumes = ordered.flatMap(\.volumes).map(\.device)
        guard !managed.isEmpty, Set(items.filter(\.managed).map(\.device)) == managed,
              items.filter(\.managed).allSatisfy({ $0.format == "NTFS" && $0.volumes.map(\.device) == [$0.device] }),
              devices == expected, devices.count == items.count, Set(volumes).count == volumes.count,
              items.allSatisfy({ $0.bytes > 0 && $0.offset <= UInt64.max - $0.bytes }),
              zip(ordered, ordered.dropFirst()).allSatisfy({ $0.offset + $0.bytes <= $1.offset })
        else { return nil }
        partitions = ordered
    }

    package static func read(disk: String, token: String, managed: [String: String]) -> Self? {
        guard !token.isEmpty, let anchor = managed.keys.first,
              let target = DriveEjectTarget.resolve(anchor, disk), target.token == token,
              let session = DASessionCreate(kCFAllocatorDefault),
              let sources = try? FormatTargetRegistry.mountSources() else { return nil }
        var items = [Partition]()
        for (device, registryID) in target.partitions {
            guard let match = IOBSDNameMatching(kIOMainPortDefault, 0, device) else { return nil }
            let media = IOServiceGetMatchingService(kIOMainPortDefault, match)
            guard media != IO_OBJECT_NULL else { return nil }
            defer { IOObjectRelease(media) }
            guard (try? DriveEjectPlan.registryID(media)) == registryID,
                  let offset = property(media, "Base") as? UInt64,
                  let bytes = property(media, "Size") as? UInt64 else { return nil }

            let hint = (property(media, "Content Hint") ?? property(media, "Content")) as? String
            let format: String?
            let volumes: [Volume]
            if let name = managed[device] {
                format = "NTFS"
                volumes = [volume(device, name: name, sources: sources)]
            } else if hint == "7C3457EF-0000-11AA-AA11-00306543ECAC" || hint == "Apple_APFS" {
                format = "APFS"
                guard let children = apfsVolumes(media, session: session, sources: sources) else { return nil }
                volumes = children
            } else {
                let description = describe(media, session)
                let kind = description?[kDADiskDescriptionVolumeKindKey] as? String
                format = displayFormat(kind, hint: hint)
                let name = description?[kDADiskDescriptionVolumeNameKey] as? String
                let access = kind?.lowercased() == "apfs" ? nil : mountAccess(description)
                volumes = [volume(device, name: name, sources: sources,
                                  locked: property(media, "Locked") as? Bool == true,
                                  registryID: registryID, access: access)]
            }
            items.append(Partition(device: device, offset: offset, bytes: bytes, format: format,
                                   managed: managed[device] != nil, volumes: volumes))
        }
        guard DriveEjectTarget.resolve(anchor, disk) == target else { return nil }
        return Self(items, expected: Set(target.partitions.keys), managed: Set(managed.keys))
    }

    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func describe(_ media: io_registry_entry_t, _ session: DASession) -> NSDictionary? {
        guard let disk = DADiskCreateFromIOMedia(kCFAllocatorDefault, session, media) else { return nil }
        return DADiskCopyDescription(disk) as NSDictionary?
    }

    static func displayFormat(_ kind: String?, hint: String?) -> String? {
        if kind?.isEmpty != false {
            switch hint?.uppercased() {
            case "0FC63DAF-8483-4772-8E79-3D69D8477DE4", "LINUX_FILESYSTEM", "LINUX FILESYSTEM", "LINUX": return "Linux"
            case "0657FD6D-A4AB-43C4-84E5-0933C84B4F4F": return "Linux swap"
            default: return nil
            }
        }
        return switch kind?.lowercased() {
        case "exfat": "exFAT"
        case "msdos": "FAT"
        case "hfs": "HFS+"
        case "ext2", "ext3", "ext4": kind?.lowercased()
        case "btrfs": "Btrfs"
        case "ntfsaccess", "ntfs": "NTFS"
        default: kind?.uppercased()
        }
    }

    enum MountAccess { case standard, readOnly }

    static func mountAccess(_ description: NSDictionary?) -> MountAccess? {
        guard let kind = description?[kDADiskDescriptionVolumeKindKey] as? String,
              description?[kDADiskDescriptionVolumeMountableKey] as? Bool == true,
              description?[kDADiskDescriptionDeviceInternalKey] as? Bool == false,
              description?[kDADiskDescriptionMediaWholeKey] as? Bool == false else { return nil }
        switch kind.lowercased() {
        case "apfs", "exfat", "msdos", "hfs": return .standard
        case "ext2", "ext3", "ext4", "btrfs":
            // A Linux partition type alone is insufficient. Only an installed
            // driver advertising a mountable data volume can service this request.
            return description?[kDADiskDescriptionMediaLeafKey] as? Bool == true ? .readOnly : nil
        default: return nil
        }
    }

    private static func volume(_ device: String, name: String?, sources: Set<String>, locked: Bool = false,
                               registryID: UInt64 = 0, access: MountAccess? = nil) -> Volume {
        let mounted = sources.contains("/dev/" + device) || sources.contains("/dev/r" + device)
        return Volume(device: device, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? device,
                      mounted: mounted, locked: !mounted && locked, nativeMountable: access != nil && !locked,
                      registryID: registryID, nativeReadOnly: access == .readOnly)
    }

    private static func apfsVolumes(_ partition: io_registry_entry_t, session: DASession,
                                    sources: Set<String>) -> [Volume]? {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(partition, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var result = [Volume]()
        while case let media = IOIteratorNext(iterator), media != IO_OBJECT_NULL {
            defer { IOObjectRelease(media) }
            guard IOObjectConformsTo(media, "AppleAPFSVolume") != 0 else { continue }
            guard let bsd = property(media, "BSD Name") as? String else { return nil }
            let description = describe(media, session)
            let name = description?[kDADiskDescriptionVolumeNameKey] as? String
                ?? property(media, "FullName") as? String
            guard let id = try? DriveEjectPlan.registryID(media) else { return nil }
            // Leave special APFS system, recovery and auxiliary volumes to macOS.
            let ordinary = property(media, "RoleValue") as? Int == 0
            result.append(volume(bsd, name: name, sources: sources, locked: property(media, "Locked") as? Bool == true,
                                 registryID: id, access: ordinary ? mountAccess(description) : nil))
        }
        guard IOIteratorIsValid(iterator) != 0 else { return nil }
        return result.sorted { $0.device.localizedStandardCompare($1.device) == .orderedAscending }
    }
}
