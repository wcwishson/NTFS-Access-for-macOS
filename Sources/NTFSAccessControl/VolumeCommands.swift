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
    package var canEject: Bool {
        members.contains { !$0.mountPoint.isEmpty || !$0.reason.hasPrefix("User ejected this drive") }
    }

    package init(disk: String, rows: [VolumeStateDTO], expected: String? = nil) throws {
        let group = rows.filter { $0.parentWholeDisk == disk }
        guard !disk.isEmpty, let first = group.first, !first.driveEjectToken.isEmpty,
              expected == nil || expected == first.driveEjectToken,
              Set(group.map(\.stableIdentity)).count == group.count,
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

    package func mountAll(snapshot: () throws -> [VolumeStateDTO],
                          pause: () -> Void = { Thread.sleep(forTimeInterval: 1.1) },
                          mount: (String) throws -> Void) throws -> [String] {
        let targets = mountable
        guard targets.count >= 2 else { throw AppError(message: "Mount All needs at least two ejected NTFS volumes.") }
        func current(_ target: VolumeStateDTO) throws -> VolumeStateDTO {
            let group = try DriveCommands(disk: disk, rows: snapshot(), expected: token)
            guard let row = group.members.first(where: { $0.stableIdentity == target.stableIdentity }),
                  row.deviceIdentifier == target.deviceIdentifier else {
                throw AppError(message: "A selected volume changed. Check dashboard before retrying.")
            }
            return row
        }
        var completed: [String] = []
        for target in targets {
            if !completed.isEmpty { pause() }
            guard try current(target).readyToMountTogether else {
                throw AppError(message: "Volume no longer ready. Check dashboard before retrying.")
            }
            try mount(target.stableIdentity)
            let result = try current(target)
            guard result.mode == .readWrite, !result.mountPoint.isEmpty else {
                throw AppError(message: "Mount could not be confirmed. Check dashboard before retrying.")
            }
            completed.append(result.deviceIdentifier)
        }
        return completed
    }
}
