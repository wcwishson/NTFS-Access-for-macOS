import DiskArbitration
import Foundation
import IOKit
import IOKit.storage

extension DriveLayout {
    /// Mount one ordinary native volume with Disk Arbitration. No raw device
    /// opens, force flags, password handling, or NTFS fallback.
    package static func mountNative(_ volume: Volume, on disk: String, token: String,
                                    anchor: String) throws -> Bool {
        guard volume.nativeMountable, !volume.mounted, !volume.locked, volume.registryID != 0,
              let drive = DriveEjectTarget.resolve(anchor, disk), drive.token == token,
              let match = IOBSDNameMatching(kIOMainPortDefault, 0, disk),
              let session = DASessionCreate(nil) else { throw DriveEjectPlan.changed }
        let whole = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard whole != IO_OBJECT_NULL else { throw DriveEjectPlan.changed }
        defer { IOObjectRelease(whole) }
        let containers = try DriveEjectPlan.containers(on: whole, for: drive)
        let queue = DispatchQueue(label: "com.ntfsaccess.mount-native")
        DASessionSetDispatchQueue(session, queue)
        defer { DASessionSetDispatchQueue(session, nil) }
        guard let target = DADiskCreateFromBSDName(nil, session, volume.device),
              let description = DADiskCopyDescription(target) as NSDictionary?,
              let access = mountAccess(description), volume.nativeReadOnly == (access == .readOnly),
              description[kDADiskDescriptionMediaBSDNameKey] as? String == volume.device,
              description[kDADiskDescriptionVolumePathKey] == nil,
              let parent = PhysicalDriveIdentity.wholeDiskBSDName(from: volume.device) else {
            throw DriveEjectPlan.changed
        }
        let media = DADiskCopyIOMedia(target)
        guard media != IO_OBJECT_NULL else { throw DriveEjectPlan.changed }
        defer { IOObjectRelease(media) }
        guard try DriveEjectPlan.registryID(media) == volume.registryID,
              property(media, "Locked") as? Bool != true else { throw DriveEjectPlan.changed }
        if (description[kDADiskDescriptionVolumeKindKey] as? String)?.lowercased() == "apfs" {
            guard containers[parent] != nil, IOObjectConformsTo(media, "AppleAPFSVolume") != 0,
                  property(media, "RoleValue") as? Int == 0 else { throw DriveEjectPlan.changed }
        } else {
            guard drive.partitions[volume.device] == volume.registryID else { throw DriveEjectPlan.changed }
        }
        guard DriveEjectTarget.resolve(anchor, disk) == drive else { throw DriveEjectPlan.changed }
        let completion = DiskArbitrationCompletion()
        let callback: DADiskMountCallback = { _, dissenter, context in
            guard let context else { return }
            let result = Unmanaged<DiskArbitrationCompletion>.fromOpaque(context).takeRetainedValue()
            result.complete(with: DiskArbitrationUnmountOutcome(status: dissenter.map(DADissenterGetStatus), message: nil))
        }
        let options = DADiskMountOptions(kDADiskMountOptionNoFollow)
        let context = Unmanaged.passRetained(completion).toOpaque()
        if access == .readOnly {
            let readOnly = "rdonly" as CFString
            var arguments: [Unmanaged<CFString>?] = [.passUnretained(readOnly), nil]
            withExtendedLifetime(readOnly) {
                arguments.withUnsafeMutableBufferPointer { buffer in
                    DADiskMountWithArguments(target, nil, options, callback, context, buffer.baseAddress!)
                }
            }
        } else {
            DADiskMount(target, nil, options, callback, context)
        }
        guard let outcome = completion.wait(timeout: 30) else {
            throw AppError(message: "macOS did not finish mounting the volume. Rescan before retrying.")
        }
        return outcome == .success
    }
}
