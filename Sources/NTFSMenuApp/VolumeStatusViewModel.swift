import AppKit
import Foundation
import NTFSAccessCore
import NTFSAccessShared

protocol DashboardClient: AnyObject {
    func getDashboardState(completion: @escaping (Result<DashboardStateDTO, Error>) -> Void)
    func scanNow(completion: @escaping (Result<OperationResultDTO, Error>) -> Void)
    func repairVolume(stableIdentity: String, action: VolumeRecoveryActionRaw,
                      completion: @escaping (Result<OperationResultDTO, Error>) -> Void)
    func ejectVolume(stableIdentity: String, completion: @escaping (Result<OperationResultDTO, Error>) -> Void)
    func ejectDrive(stableIdentity: String, token: String, completion: @escaping (Result<OperationResultDTO, Error>) -> Void)
}

extension XPCClient: DashboardClient {}

enum VolumeActivity: String, Sendable {
    case mounting = "Mounting…"
    case ejecting = "Ejecting…"
    case ejectingDrive = "Ejecting drive…"
    case repairing = "Checking access…"

    var actionTitle: String {
        switch self {
        case .mounting: "Mount"
        case .ejecting: "Eject"
        case .ejectingDrive: "Eject All"
        case .repairing: "Fix"
        }
    }
}

enum VolumeStatusColor: String, Sendable {
    case green
    case yellow
    case red
    case gray
}

struct VolumeStatusRow: Identifiable, Equatable, Sendable {
    let id: String
    let stableIdentity: String
    let deviceIdentifier: String
    let parentWholeDisk: String
    let parentWholeDiskName: String
    let driveEjectToken: String
    let driveEjectFailure: String
    var driveIssue: String? {
        guard activity != .ejectingDrive else { return nil }
        if !driveEjectFailure.isEmpty { return driveEjectFailure }
        return failedActivity == .ejectingDrive ? actionFailure : nil
    }
    let volumeName: String
    let mountPoint: String
    let modeRawValue: String
    let reason: String
    let lastCheckedAt: Date
    let statusColor: VolumeStatusColor
    let presentationState: VolumePresentationStateRaw
    let primaryAction: VolumeRecoveryActionRaw
    let isActionable: Bool
    var activity: VolumeActivity?
    var actionFailure: String?
    var failedActivity: VolumeActivity?

    var displayName: String {
        if !volumeName.isEmpty {
            return volumeName
        }

        return deviceIdentifier.isEmpty ? "Unknown NTFS volume" : deviceIdentifier
    }

    var driveDisplayName: String {
        if !parentWholeDiskName.isEmpty {
            return parentWholeDiskName
        }
        if !parentWholeDisk.isEmpty {
            return parentWholeDisk
        }
        return "External NTFS Drive"
    }

    var driveGroupTitle: String {
        let name = driveDisplayName
        if name == parentWholeDisk || parentWholeDisk.isEmpty {
            return name
        }
        return "\(name) (\(parentWholeDisk))"
    }

    var driveSortKey: String {
        if !parentWholeDisk.isEmpty {
            return parentWholeDisk
        }
        return driveDisplayName
    }

    var modeLabel: String {
        if let activity { return activity.rawValue }
        switch presentationState {
        case .readWriteVerified:
            return "Read/write"
        case .readWriteWarning:
            return "Read/write warning"
        case .readOnlyFallback:
            return "Read-only fallback"
        case .nativeReadOnly:
            return "macOS read-only"
        case .failedToMount:
            return "Failed to mount"
        case .rawAccessDenied:
            return "Full Disk Access refresh needed"
        case .macFUSEUnavailable:
            return "macFUSE unavailable"
        case .unsafeNTFS:
            return "Windows cleanup needed"
        case .ejected:
            return "Unmounted"
        case .scanning:
            return "Scanning"
        case .disconnected:
            return "Disconnected"
        case .ignored:
            return "Ignored"
        }
    }

    var isFixEnabled: Bool {
        isActionable && activity == nil
    }

    var mountButtonTitle: String {
        if activity == .mounting { return "Mount" }
        if activity == .ejecting { return "Eject" }
        return mountPoint.isEmpty ? "Mount" : "Eject"
    }

    var scopedButtonTitle: String {
        guard !driveEjectToken.isEmpty else { return mountButtonTitle }
        return mountButtonTitle == "Mount" ? "Mount Volume" : "Eject Volume"
    }

    var canToggleMount: Bool {
        activity == nil && (!mountPoint.isEmpty || (primaryAction == .retryMount && isActionable))
    }

    var needsSeparateFix: Bool {
        isActionable && !(mountPoint.isEmpty && primaryAction == .retryMount)
    }

    static func canEjectAll(_ rows: [VolumeStatusRow]) -> Bool {
        // A drive can have mounted APFS volumes even when all NTFS rows are unmounted.
        guard let first = rows.first, !first.driveEjectToken.isEmpty else { return false }
        return rows.allSatisfy { $0.driveEjectToken == first.driveEjectToken && $0.activity == nil }
    }

    var mountPointLabel: String {
        mountPoint.isEmpty ? "No mount point" : mountPoint
    }

    var reasonLabel: String {
        if activity != nil { return "" }
        if let actionFailure { return actionFailure }
        if presentationState == .ejected { return "Click Mount to use this partition again." }
        return reason
    }

    init(dto: VolumeStateDTO) {
        self.id = dto.stableIdentity.isEmpty ? dto.deviceIdentifier : dto.stableIdentity
        self.stableIdentity = dto.stableIdentity
        self.deviceIdentifier = dto.deviceIdentifier
        self.parentWholeDisk = dto.parentWholeDisk
        self.parentWholeDiskName = dto.parentWholeDiskName
        self.driveEjectToken = dto.driveEjectToken
        self.driveEjectFailure = dto.driveEjectFailure
        self.volumeName = dto.volumeName
        self.mountPoint = dto.mountPoint
        self.modeRawValue = dto.modeRawValue
        self.reason = dto.reason
        self.lastCheckedAt = dto.lastCheckedAt
        self.statusColor = VolumeStatusColor(rawValue: dto.statusColor.rawValue) ?? .red
        self.presentationState = dto.presentationState
        self.primaryAction = dto.primaryAction
        self.isActionable = dto.isActionable
    }
}

struct DashboardSnapshot: Equatable, Sendable {
    let rows: [VolumeStatusRow]
    let serviceHealth: ServiceHealth
    let serviceMessage: String
    let isLoading: Bool
    let operationMessage: String
    let operation: ServiceOperationRaw
    let updatedAt: Date?

    static let initial = DashboardSnapshot(
        rows: [],
        serviceHealth: .unavailable,
        serviceMessage: "Checking NTFS Access...",
        isLoading: false,
        operationMessage: "",
        operation: .idle,
        updatedAt: nil
    )
}

@MainActor
final class VolumeStatusViewModel {
    var onChange: ((DashboardSnapshot) -> Void)?
    var onServiceChange: ((ServiceStateDTO?, String) -> Void)?

    private struct Request {
        let token = UUID()
        let activity: VolumeActivity
        let attachment: String
        var finished = false
        var failure: String?
    }

    private var requests: [String: Request] = [:]
    private let xpcClient: any DashboardClient
    private var snapshot = DashboardSnapshot.initial
    private var refreshSequencer = DashboardRefreshSequencer()
    private var lastAppliedDaemonInstanceIdentifier: String?
    private var lastAppliedGeneration: Int64?

    init(xpcClient: any DashboardClient = XPCClient()) {
        self.xpcClient = xpcClient
    }

    func refresh() {
        guard let refreshID = refreshSequencer.request() else {
            return
        }

        startRefresh(refreshID)
    }

    private func startRefresh(_ refreshID: Int) {
        // A poll already in flight when Mount completes may still say Unmounted.
        // Only a snapshot requested after the reply can end the animation.
        let finished = requests.filter { $0.value.finished }
        xpcClient.getDashboardState { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }

                let completion = self.refreshSequencer.complete(refreshID)
                guard completion != .ignore else {
                    return
                }
                defer {
                    if case .applyAndStartNext(let nextRefreshID) = completion {
                        self.startRefresh(nextRefreshID)
                    }
                }

                switch result {
                case .success(let dashboardState):
                    guard self.shouldApply(dashboardState, completingRequest: !finished.isEmpty) else {
                        return
                    }
                    for (id, request) in finished where self.requests[id]?.token == request.token {
                        self.requests.removeValue(forKey: id)
                    }
                    self.onServiceChange?(dashboardState.serviceState, "")
                    let serviceSnapshot = ServiceDashboardSnapshot(dto: dashboardState.serviceState)
                    let previous = Dictionary(snapshot.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let rows = dashboardState.volumeStates
                        .filter(\.isExternal)
                        .map { dto in
                            var row = VolumeStatusRow(dto: dto)
                            if let request = finished[row.id] {
                                if request.activity == .ejectingDrive {
                                    // The daemon keeps actual eject failures across rescans.
                                    // Only cache client-side refusals for the same attachment.
                                    guard request.attachment == row.driveEjectToken,
                                          row.driveEjectFailure.isEmpty else { return row }
                                }
                                row.actionFailure = request.failure
                                if request.failure != nil { row.failedActivity = request.activity }
                            } else if let last = previous[row.id], last.deviceIdentifier == row.deviceIdentifier,
                                      last.driveEjectToken == row.driveEjectToken, last.mountPoint == row.mountPoint,
                                      last.driveEjectFailure == row.driveEjectFailure {
                                // A disk-change scan can arrive immediately after a busy
                                // refusal. Keep the explanation until a retry or state change.
                                row.actionFailure = last.actionFailure
                                row.failedActivity = last.failedActivity
                            }
                            return row
                        }
                        .sorted { lhs, rhs in
                            if lhs.driveSortKey != rhs.driveSortKey {
                                return lhs.driveSortKey.localizedStandardCompare(rhs.driveSortKey) == .orderedAscending
                            }
                            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
                        }
                    self.update(
                        rows: rows,
                        serviceHealth: serviceSnapshot.health,
                        serviceMessage: serviceSnapshot.message,
                        isLoading: serviceSnapshot.operation != .idle,
                        operationMessage: serviceSnapshot.userFacingOperationMessage.isEmpty
                            ? (rows.isEmpty ? "No external NTFS drives connected." : "")
                            : serviceSnapshot.userFacingOperationMessage,
                        operation: serviceSnapshot.operation,
                        updatedAt: serviceSnapshot.updatedAt
                    )
                case .failure(let error):
                    self.onServiceChange?(nil, error.localizedDescription)
                    self.requests.removeAll()
                    self.lastAppliedDaemonInstanceIdentifier = nil
                    self.lastAppliedGeneration = nil
                    self.update(
                        rows: [],
                        serviceHealth: .unavailable,
                        serviceMessage: error.localizedDescription,
                        isLoading: false,
                        operationMessage: "",
                        operation: .idle,
                        updatedAt: Date()
                    )
                }

            }
        }
    }

    func rescan() {
        update(isLoading: true, operationMessage: "Requesting rescan...")
        xpcClient.scanNow { [weak self] result in
            let message = Self.operationMessage(prefix: "Rescan", result: result)
            Task { @MainActor [weak self] in
                self?.update(isLoading: false, operationMessage: message)
                self?.refresh()
            }
        }
    }

    func fix(row: VolumeStatusRow) {
        guard row.isFixEnabled, requests[row.id] == nil else {
            return
        }

        if row.primaryAction == .retryMount || row.primaryAction == .retryWritableTakeover {
            perform(row.primaryAction == .retryMount ? .mounting : .repairing, on: row)
            return
        }

        if row.primaryAction == .openFullDiskAccess {
            openFullDiskAccessSettings()
        }

        let actionTitle = "Fix"
        update(isLoading: true, operationMessage: "Running \(actionTitle.lowercased()) for \(row.displayName)...")
        xpcClient.repairVolume(stableIdentity: row.stableIdentity, action: row.primaryAction) { [weak self] result in
            let message = Self.operationMessage(prefix: actionTitle, result: result)
            Task { @MainActor [weak self] in
                self?.update(isLoading: false, operationMessage: message)
                self?.refresh()
            }
        }
    }

    func openInFinder(row: VolumeStatusRow) {
        guard requests[row.id] == nil else { return }
        guard !row.mountPoint.isEmpty else {
            update(operationMessage: "No mount point is available for \(row.displayName).")
            return
        }

        NSWorkspace.shared.open(URL(fileURLWithPath: row.mountPoint))
    }

    func toggleMount(row: VolumeStatusRow) {
        guard row.canToggleMount, let current = snapshot.rows.first(where: { $0.id == row.id }),
              current.deviceIdentifier == row.deviceIdentifier, current.mountPoint == row.mountPoint,
              current.canToggleMount else { return }
        perform(current.mountPoint.isEmpty ? .mounting : .ejecting, on: current)
    }

    func ejectDrive(containing row: VolumeStatusRow) {
        let members = snapshot.rows.filter { $0.parentWholeDisk == row.parentWholeDisk }
        guard members.contains(where: { $0.id == row.id && $0.driveEjectToken == row.driveEjectToken }),
              VolumeStatusRow.canEjectAll(members) else { return }
        perform(.ejectingDrive, on: row, members: members)
    }

    private func perform(_ activity: VolumeActivity, on row: VolumeStatusRow, members: [VolumeStatusRow]? = nil) {
        let ids = (members ?? [row]).map(\.id)
        guard ids.allSatisfy({ requests[$0] == nil }) else { return }
        let request = Request(activity: activity, attachment: row.driveEjectToken)
        for id in ids { requests[id] = request }
        update(isLoading: true, operationMessage: activity.rawValue)

        let completion: (Result<OperationResultDTO, Error>) -> Void = { [weak self] result in
            let failure = (try? result.get().success) == true
                ? nil : Self.operationMessage(prefix: activity.actionTitle, result: result)
            Task { @MainActor [weak self] in
                guard let self, self.requests[row.id]?.token == request.token else { return }
                for id in ids where self.requests[id]?.token == request.token {
                    self.requests[id]?.finished = true
                }
                self.requests[row.id]?.failure = failure
                self.refresh()
            }
        }
        if activity == .ejectingDrive {
            xpcClient.ejectDrive(stableIdentity: row.stableIdentity, token: row.driveEjectToken, completion: completion)
        } else if activity == .ejecting {
            xpcClient.ejectVolume(stableIdentity: row.stableIdentity, completion: completion)
        } else {
            xpcClient.repairVolume(stableIdentity: row.stableIdentity, action: row.primaryAction, completion: completion)
        }
    }

    func detailsMessage(for row: VolumeStatusRow) -> String {
        """
        Volume: \(row.displayName)
        Physical drive: \(row.driveGroupTitle)
        Device: \(row.deviceIdentifier)
        Mount point: \(row.mountPointLabel)
        Status: \(row.modeLabel)
        Last checked: \(Self.dateFormatter.string(from: row.lastCheckedAt))

        \(row.reasonLabel)

        \(Self.guidanceMessage(for: row.primaryAction))
        """
    }

    func guidanceMessage(for row: VolumeStatusRow) -> String {
        Self.guidanceMessage(for: row.primaryAction)
    }

    private func shouldApply(_ dashboardState: DashboardStateDTO, completingRequest: Bool) -> Bool {
        guard dashboardState.daemonInstanceIdentifier == lastAppliedDaemonInstanceIdentifier else {
            lastAppliedDaemonInstanceIdentifier = dashboardState.daemonInstanceIdentifier
            lastAppliedGeneration = dashboardState.generation
            return true
        }

        // A rejected request can finish without changing the service's generation.
        if completingRequest, dashboardState.generation == lastAppliedGeneration { return true }
        guard let lastAppliedGeneration, dashboardState.generation > lastAppliedGeneration else {
            return false
        }

        self.lastAppliedGeneration = dashboardState.generation
        return true
    }

    private func update(
        rows: [VolumeStatusRow]? = nil,
        serviceHealth: ServiceHealth? = nil,
        serviceMessage: String? = nil,
        isLoading: Bool? = nil,
        operationMessage: String? = nil,
        operation: ServiceOperationRaw? = nil,
        updatedAt: Date? = nil
    ) {
        snapshot = DashboardSnapshot(
            rows: (rows ?? snapshot.rows).map { row in
                var current = row
                current.activity = requests[row.id]?.activity
                if current.activity != nil {
                    current.actionFailure = nil
                    current.failedActivity = nil
                }
                return current
            },
            serviceHealth: serviceHealth ?? snapshot.serviceHealth,
            serviceMessage: serviceMessage ?? snapshot.serviceMessage,
            isLoading: !requests.isEmpty || (isLoading ?? snapshot.isLoading),
            operationMessage: operationMessage ?? snapshot.operationMessage,
            operation: operation ?? snapshot.operation,
            updatedAt: updatedAt ?? snapshot.updatedAt
        )
        onChange?(snapshot)
    }

    private static func operationMessage(prefix: String, result: Result<OperationResultDTO, Error>) -> String {
        switch result {
        case .success(let dto):
            if dto.success {
                return dto.message.isEmpty ? "\(prefix) requested." : dto.message
            }
            if dto.message.isEmpty {
                return "\(prefix) failed."
            }
            if dto.message.localizedCaseInsensitiveContains("fail") {
                return dto.message
            }
            return "\(prefix) failed: \(dto.message)"
        case .failure(let error):
            return "\(prefix) failed: \(error.localizedDescription)"
        }
    }

    private static func guidanceMessage(for action: VolumeRecoveryActionRaw) -> String {
        switch action {
        case .openFullDiskAccess:
            return "Full Disk Access is macOS' privacy gate for raw disks. If NTFS Access is already enabled, remove it from the list, add /Applications/NTFS Access.app again, then retry. Development rebuilds can make macOS treat the app like a new privacy identity."
        case .showMacFUSEGuidance:
            return "macFUSE is the compatibility layer NTFS Access uses to present a writable NTFS volume to Finder. Approve or reinstall macFUSE, then retry."
        case .showWindowsCleanupGuidance:
            return "Windows cleanup is required before writing. Fully shut Windows down, disable hibernation or Fast Startup, or run chkdsk."
        case .rescan:
            return "The daemon will rescan the drive and refresh this status."
        case .retryMount:
            return "The daemon will mount this NTFS partition again if it is safe and available."
        case .retryWritableTakeover:
            return "The daemon will retry taking over the read-only mount with NTFS Access. It will not write to unsafe NTFS."
        case .openInFinder:
            return "This volume is mounted and can be opened in Finder."
        case .none:
            return "No recovery action is available for this state."
        }
    }

    private func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()
}

private struct ServiceDashboardSnapshot: Sendable {
    let health: ServiceHealth
    let message: String
    let operation: ServiceOperationRaw
    let operationMessage: String
    let updatedAt: Date

    var userFacingOperationMessage: String {
        switch operationMessage {
        case "interval", "startup", "coalesced", "disk appeared", "disk disappeared", "disk changed":
            return ""
        default:
            return operationMessage
        }
    }

    init(dto: ServiceStateDTO) {
        self.health = dto.health
        self.message = dto.lastError.isEmpty ? dto.lastWarning : dto.lastError
        self.operation = dto.operation
        self.operationMessage = dto.operationMessage
        self.updatedAt = dto.updatedAt
    }
}

extension VolumeStatusRow {
    var readyForBulkMount: Bool { canToggleMount && mountPoint.isEmpty && presentationState == .ejected }

    func guidance(_ words: DashboardStrings) -> String {
        if activity != nil { return "" }
        if let actionFailure {
            let issue = actionFailure.lowercased()
            if issue.contains("in use") || issue.contains("busy") {
                return words("Drive in use. Close open files and try again.")
            }
            return actionFailure
        }
        switch presentationState {
        case .rawAccessDenied: return words("Check Full Disk Access in System Settings.")
        case .macFUSEUnavailable: return words("Approve or reinstall macFUSE to enable writing.")
        case .unsafeNTFS: return words("Check the drive in Windows and shut Windows down fully.")
        case .ejected: return words("Mount the volume to see available space.")
        case .readWriteVerified: return ""
        default: return reason
        }
    }
}
