import Foundation
import NTFSAccessControl
import NTFSAccessCore
import NTFSAccessShared

struct DashboardResult: Encodable {
    let generation: Int64
    let service: ServiceStateDTO
    let drives: [DriveResult]
}

struct DriveResult: Encodable {
    let disk: String
    let token: String?
    let actions: [String]
    let volumes: [VolumeResult]
    let partitions: [DriveLayout.Partition]?

    init(disk: String, rows: [VolumeStateDTO]) {
        self.disk = disk
        let group = try? DriveCommands(disk: disk, rows: rows)
        token = group?.token
        var available = [String]()
        let layout = group?.layout()
        partitions = layout?.partitions
        if let layout, let group, !group.mountable.isEmpty || !layout.nativeCandidates.isEmpty {
            available.append("mount-all")
        }
        if group != nil { available.append("eject-all") }
        actions = available
        volumes = rows.map(VolumeResult.init)
    }
}

struct VolumeResult: Encodable {
    let volume: VolumeStateDTO
    let actions: [String]
    let storage: DriveStorage?
    let usedBytes: UInt64?

    init(_ row: VolumeStateDTO) {
        volume = row
        actions = row.dashboardActions
        storage = DriveStorage.read(device: row.deviceIdentifier, parent: row.parentWholeDisk, mountPoint: row.mountPoint)
        usedBytes = storage?.usedBytes
    }
}

struct Failure: LocalizedError, Encodable {
    let code: String
    let message: String
    let mountResult: DriveMountResult?
    var errorDescription: String? { message }

    init(code: String, message: String, mountResult: DriveMountResult? = nil) {
        self.mountResult = mountResult
        self.code = code
        self.message = message
    }

    init(_ error: Error) {
        if let failure = error as? Self {
            self = failure
        } else if case XPCClientError.timeout = error {
            self.init(code: "timeout", message: "The service may still be working. Check dashboard before retrying.")
        } else if let update = error as? UpdateError {
            self.init(code: "update_" + String(describing: update), message: update.rawValue)
        } else if error is URLError {
            self.init(code: "update_check_failed", message: "Could not check for a stable release. Try again later.")
        } else {
            self.init(code: error is AppError ? "invalid_request" : "operation_failed", message: error.localizedDescription)
        }
    }
}

struct Failed: Encodable {
    let schemaVersion = 1
    let ok = false
    let command: String
    let error: Failure
}

private struct Success<T: Encodable>: Encodable {
    let schemaVersion = 1
    let ok = true
    let command: String
    let data: T
}

extension NTFSAccessCtlMain {
    func write<T: Encodable>(_ object: T) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if !json { encoder.outputFormatting.insert(.prettyPrinted) }
        do {
            let data = try encoder.encode(object)
            print(String(decoding: data, as: UTF8.self))
        } catch {
            print(#"{"schemaVersion":1,"ok":false,"error":{"code":"encoding_failed","message":"Cannot encode response."}}"#)
            exit(1)
        }
    }

    func emit<T: Encodable>(_ data: T, _ human: String? = nil) {
        if json { write(Success(command: command, data: data)) }
        else if let human { print(human) }
        else { write(data) }
    }
}

struct DoctorResult: Encodable {
    let report: DependencyReport
    var mountReady: Bool
    var formatReady: Bool
}

struct FileSystemResult: Codable {
    let Personality: String
    let UserVisibleName: String?
    let SupportsResize: Bool?
    let MinimumSize: UInt64?
    let MaximumSize: UInt64?
}

struct PartitionPreview: Encodable {
    let disk: String
    let sizeBytes: UInt64
    let partitionMap: String
    let plannedVolumeNames: [String]
    let executionEnabled = false
    let wouldEraseDisk = true
}

struct CommandHelp: Encodable {
    let usage: String
    let version = ReleaseCheck.current
    let readOnly = ["version", "help", "status", "dashboard", "details", "drive-info", "report", "list-volumes",
                    "doctor", "tail-log", "list-filesystems", "notifications status", "durability status"]
    let administrator = ["mount", "eject", "eject-volume", "fix", "repair-volume", "mount-all", "eject-all",
                         "scan-now", "retry-mounts", "notifications on|off", "durability MODE"]
    let signedInUser = ["settings", "settings set", "report --copy", "quit", "check-update", "download-update", "update-status", "install-update --version X.Y.Z"]
    let opensWindow = ["open", "show", "disk-utility", "privacy-settings", "github", "like", "star", "releases"]
    let previewOnly = ["partition-ntfs --dry-run"]
    let languages = DashboardPreferences.languages
    let appearances = DashboardPreferences.themes
}
