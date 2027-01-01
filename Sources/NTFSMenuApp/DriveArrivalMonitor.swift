import DiskArbitration
import Foundation
import IOKit
import NTFSAccessCore

/// A hint for the UI only. Never turn an early IOMedia event into an
/// actionable volume, or assume that a Microsoft data partition is NTFS.
struct DriveArrival: Identifiable, Equatable {
    let id: UInt64
    let device: String
    let title: String
    let began: Date
    var confirmedNTFS: Bool

    var status: String { confirmedNTFS ? "Mounting…" : "Scanning" }

    static func candidate(_ media: io_service_t) -> Self? {
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(media, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard property("Whole") as? Bool == false,
              let kind = property("Content Hint") as? String ?? property("Content") as? String,
              ["EBD0A0A2-B9E5-4433-87C0-68B6B72699C7", "MICROSOFT BASIC DATA", "WINDOWS_NTFS", "NTFS"]
                .contains(kind.uppercased()),
              let device = property("BSD Name") as? String,
              let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: device),
              let storage = DriveStorage.read(device: device, parent: disk, mountPoint: "") else { return nil }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS,
              storage.attachment.partitionID == id else { return nil }
        let properties = IORegistryEntrySearchCFProperty(
            media, kIOServicePlane, "Device Characteristics" as CFString, kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
        ) as? [String: Any]
        let model = (properties?["Product Name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(id: id, device: device, title: model.isEmpty ? disk : model,
                    began: Date(), confirmedNTFS: false)
    }
}

@MainActor
final class DriveArrivalMonitor {
    weak var dashboard: DriveDashboard?
    private var port: IONotificationPortRef?
    private var matched: io_iterator_t = 0
    private var terminated: io_iterator_t = 0
    private var session: DASession?

    func start(_ dashboard: DriveDashboard) {
        self.dashboard = dashboard
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let session = DASessionCreate(nil) {
            self.session = session
            DARegisterDiskAppearedCallback(session, nil, { disk, context in
                MainActor.assumeIsolated { monitor(context)?.describe(disk, changed: false) }
            }, context)
            DARegisterDiskDisappearedCallback(session, nil, { disk, context in
                MainActor.assumeIsolated { monitor(context)?.mountChanged(disk) }
            }, context)
            DARegisterDiskDescriptionChangedCallback(session, nil, [kDADiskDescriptionVolumePathKey] as CFArray,
                { disk, _, context in
                    MainActor.assumeIsolated { monitor(context)?.describe(disk, changed: true) }
                }, context)
            DASessionSetDispatchQueue(session, .main)
        }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let callback: IOServiceMatchingCallback = { context, iterator in
            MainActor.assumeIsolated { monitor(context)?.drain(iterator, initial: false) }
        }
        if IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOMedia"),
                                             callback, context, &terminated) == KERN_SUCCESS {
            drain(terminated, initial: true)
        }
        if IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOMedia"),
                                             callback, context, &matched) == KERN_SUCCESS {
            drain(matched, initial: true)
        }
    }

    func stop() {
        if let session { DASessionSetDispatchQueue(session, nil) }
        session = nil
        if matched != 0 { IOObjectRelease(matched); matched = 0 }
        if terminated != 0 { IOObjectRelease(terminated); terminated = 0 }
        if let port { IONotificationPortDestroy(port) }
        port = nil
        dashboard = nil
    }

    private func drain(_ iterator: io_iterator_t, initial: Bool) {
        while true {
            let media = IOIteratorNext(iterator)
            guard media != IO_OBJECT_NULL else { return }
            defer { IOObjectRelease(media) }
            guard !initial else { continue }
            if iterator == terminated {
                var id: UInt64 = 0
                if IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS { dashboard?.removeArrival(id) }
            } else if let arrival = DriveArrival.candidate(media) {
                dashboard?.receiveArrival(arrival)
            }
        }
    }

    private func mountChanged(_ disk: DADisk) {
        guard let name = DADiskGetBSDName(disk) else { return }
        dashboard?.mountChanged(device: String(cString: name))
    }

    private func describe(_ disk: DADisk, changed: Bool) {
        guard let dashboard, let name = DADiskGetBSDName(disk) else { return }
        let device = String(cString: name)
        dashboard.mountChanged(device: device)
        guard dashboard.arrivals.contains(where: { $0.device == device }) ||
                (changed && dashboard.snapshot.rows.contains(where: {
                    $0.deviceIdentifier == device && $0.activity == nil && !$0.mountPoint.isEmpty
                })) else { return }
        let media = DADiskCopyIOMedia(disk)
        guard media != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(media) }
        guard var arrival = DriveArrival.candidate(media),
              let info = DADiskCopyDescription(disk) as NSDictionary? else { return }
        let kind = info[kDADiskDescriptionVolumeKindKey] as? String
        guard kind == "ntfsaccess" || kind == "ntfs" else {
            dashboard.removeArrival(arrival.id)
            return
        }
        guard info[kDADiskDescriptionVolumePathKey] == nil ||
              dashboard.arrivals.contains(where: { $0.id == arrival.id }) else { return }
        arrival.confirmedNTFS = true
        dashboard.receiveArrival(arrival)
    }
}

private func monitor(_ context: UnsafeMutableRawPointer?) -> DriveArrivalMonitor? {
    context.map { Unmanaged<DriveArrivalMonitor>.fromOpaque($0).takeUnretainedValue() }
}
