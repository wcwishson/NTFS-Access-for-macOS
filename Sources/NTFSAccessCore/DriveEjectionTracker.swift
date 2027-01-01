import Foundation

/// Disk Arbitration can eject a USB drive without removing its BSD nodes.
/// The IOMedia registry ID changes on replug, even for the same disk and UUID.
final class DriveEjectionTracker: @unchecked Sendable {
    private struct Request {
        let attachment: String
        var resumedPartitions: Set<String> = []
    }

    // The approval callback runs on the main run loop while a scan may already
    // be in progress. Never wait for a scan or run diskutil from that callback.
    private let lock = NSLock()
    private var requests: [String: Request] = [:]
    private let attachmentIdentity: (String) -> String?

    init(attachmentIdentity: @escaping (String) -> String? = PhysicalDriveIdentity.attachmentIdentity(for:)) {
        self.attachmentIdentity = attachmentIdentity
    }

    func record(_ device: String, matching expected: String? = nil) {
        guard let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: device),
              let attachment = attachmentIdentity(disk),
              expected == nil || expected == attachment else { return }
        lock.withLock { requests[disk] = Request(attachment: attachment) }
    }

    func resume(_ device: String) {
        guard let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: device) else { return }
        lock.withLock { _ = requests[disk]?.resumedPartitions.insert(device) }
    }

    func holds(_ volume: DiskVolume) -> Bool {
        guard volume.isExternal,
              let disk = PhysicalDriveIdentity.wholeDiskBSDName(from: volume.deviceIdentifier),
              let request = lock.withLock({ requests[disk] }),
              !request.resumedPartitions.contains(volume.deviceIdentifier) else { return false }
        // A transient lookup failure during removal is not evidence of a new drive.
        guard let current = attachmentIdentity(disk) else { return true }
        return current == request.attachment
    }
}
