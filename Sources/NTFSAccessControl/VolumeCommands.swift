import Foundation
import NTFSAccessCore
import NTFSAccessShared

package enum VolumeSelector {
    case device(String), identity(String)

    package init(_ arguments: [String]) throws {
        guard arguments.count == 2, !arguments[1].isEmpty, !arguments[1].hasPrefix("--") else {
            throw AppError(message: "Select one volume with --device diskXsY or --stable-identity ID.")
        }
        switch arguments[0] {
        case "--device":
            let name = arguments[1]
            guard !name.contains("\n"), name.range(of: #"^disk[0-9]+(s[0-9]+)*$"#, options: .regularExpression) != nil else {
                throw AppError(message: "Expected a BSD device name such as disk4s2.")
            }
            self = .device(name)
        case "--stable-identity": self = .identity(arguments[1])
        default: throw AppError(message: "Expected --device or --stable-identity.")
        }
    }

    package func resolve(_ rows: [VolumeStateDTO]) throws -> VolumeStateDTO {
        let matches = rows.filter { row in
            switch self {
            case .device(let name): return row.deviceIdentifier == name
            case .identity(let id): return row.stableIdentity == id
            }
        }
        guard matches.count == 1, let volume = matches.first, volume.isExternal, !volume.stableIdentity.isEmpty,
              rows.filter({ $0.stableIdentity == volume.stableIdentity }).count == 1 else {
            throw AppError(message: "No unique managed external volume matches. Refresh the dashboard before retrying.")
        }
        return volume
    }
}

package extension VolumeStateDTO {
    var dashboardActions: [String] {
        guard isExternal else { return [] }
        var commands = ["details", "drive-info"]
        if !mountPoint.isEmpty { commands += ["open", "eject"] }
        if isActionable {
            commands.append(mountPoint.isEmpty && primaryAction == .retryMount ? "mount" : "fix")
        }
        return commands
    }

    var readyToMountTogether: Bool {
        presentationState == .ejected && dashboardActions.contains("mount")
    }
}

/// One physical attachment, including the partition map. Never interpret a
/// retry of all managed volumes as a request for one drive.
package struct DriveCommands {
    package let disk: String
    package let token: String
    package let members: [VolumeStateDTO]
    package var mountable: [VolumeStateDTO] { members.filter(\.readyToMountTogether) }

    package init(disk: String, rows: [VolumeStateDTO], expected: String? = nil) throws {
        let group = rows.filter { $0.parentWholeDisk == disk }
        guard !disk.isEmpty, let first = group.first, !first.driveEjectToken.isEmpty,
              expected == nil || expected == first.driveEjectToken,
              Set(group.map(\.stableIdentity)).count == group.count,
              Set(group.map(\.deviceIdentifier)).count == group.count,
              group.allSatisfy({ row in
                  row.isExternal && !row.stableIdentity.isEmpty && row.driveEjectToken == first.driveEjectToken &&
                  PhysicalDriveIdentity.wholeDiskBSDName(from: row.deviceIdentifier) == disk
              }) else {
            throw AppError(message: "Drive changed or is ineligible for a whole-drive action. Check dashboard again.")
        }
        self.disk = disk
        token = first.driveEjectToken
        members = group
    }

    package func layout() -> DriveLayout? {
        DriveLayout.read(disk: disk, token: token, managed: Dictionary(uniqueKeysWithValues:
            members.map { ($0.deviceIdentifier, $0.volumeName) }))
    }

    package func mountAll(client: XPCClient, progress: (Int, Int) -> Void = { _, _ in }) throws -> DriveMountResult {
        try mountAll(snapshot: { try client.getVolumeStatesSync() }, inventory: { $0.layout() },
                     native: { try DriveLayout.mountNative($0, on: disk, token: token, anchor: members[0].deviceIdentifier) },
                     progress: progress) { id in
            let reply = try client.repairVolumeSync(stableIdentity: id, action: .retryMount)
            guard reply.success else { throw AppError(message: reply.message) }
        }
    }

    // Recheck both the attachment and the individual media between operations.
    // Only NTFS goes through the service's write-safety checks and retry path.
    func mountAll(snapshot: () throws -> [VolumeStateDTO], inventory: (DriveCommands) -> DriveLayout?,
                  native: (DriveLayout.Volume) throws -> Bool, progress: (Int, Int) -> Void = { _, _ in },
                  pause: () -> Void = { Thread.sleep(forTimeInterval: 1.1) },
                  mount: (String) throws -> Void) throws -> DriveMountResult {
        let changed = AppError(message: "The drive or its volumes changed. Rescan before retrying.")
        guard let start = inventory(self) else { throw changed }
        let expected = Dictionary(uniqueKeysWithValues: members.map { ($0.deviceIdentifier, $0.stableIdentity) })
        func current() throws -> (DriveCommands, DriveLayout) {
            let live = try DriveCommands(disk: disk, rows: snapshot(), expected: token)
            guard live.members.count == expected.count,
                  live.members.allSatisfy({ expected[$0.deviceIdentifier] == $0.stableIdentity }),
                  let layout = inventory(live), layout.sameMedia(as: start) else { throw changed }
            return (live, layout)
        }
        let total = mountable.count + start.nativeCandidates.count
        var completed = [String]()
        for (index, target) in mountable.enumerated() {
            if index > 0 { pause() }
            progress(index + 1, total)
            let (live, fresh) = try current()
            guard let row = live.members.first(where: { $0.stableIdentity == target.stableIdentity }) else { throw changed }
            guard let device = fresh.partitions.first(where: { $0.device == row.deviceIdentifier && $0.managed }),
                  let actual = device.volumes.first, actual.mounted == !row.mountPoint.isEmpty else { throw changed }
            if actual.mounted { continue }
            guard row.readyToMountTogether else { throw changed }
            try mount(target.stableIdentity)
            let (after, confirmed) = try current()
            guard let result = after.members.first(where: { $0.stableIdentity == target.stableIdentity }),
                  confirmed.partitions.contains(where: { $0.device == target.deviceIdentifier && $0.mountedCount == 1 }),
                  result.mode == .readWrite, !result.mountPoint.isEmpty else {
                throw AppError(message: "NTFS mount could not be confirmed. Check the dashboard.")
            }
            completed.append(target.deviceIdentifier)
        }
        for (index, target) in start.nativeCandidates.enumerated() {
            progress(mountable.count + index + 1, total)
            let (_, fresh) = try current()
            guard let volume = fresh.nativeCandidates.first(where: { $0.device == target.device }) else { continue }
            if try native(volume) { completed.append(volume.device) }
        }
        let (_, end) = try current()
        let all = end.partitions.flatMap(\.volumes)
        let offline = all.filter { !$0.mounted }.map(\.device) + end.partitions.filter { $0.volumes.isEmpty }.map(\.device)
        return DriveMountResult(mounted: completed.filter { !offline.contains($0) },
                                offline: offline, locked: all.filter(\.locked).map(\.device))
    }
}

package struct DriveMountResult: Encodable, Sendable {
    package let mounted: [String]
    package let offline: [String]
    package let locked: [String]
}
