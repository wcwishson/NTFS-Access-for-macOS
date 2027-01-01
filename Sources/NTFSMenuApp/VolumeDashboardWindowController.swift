import NTFSAccessControl
import AppKit
import SwiftUI
import NTFSAccessCore
import NTFSAccessShared

@MainActor
final class VolumeDashboardWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    let dashboard: DriveDashboard

    init(viewModel: VolumeStatusViewModel = VolumeStatusViewModel(),
         launchPreferences: AppLaunchPreferences = .shared) {
        let dashboard = DriveDashboard(viewModel: viewModel, launchPreferences: launchPreferences)
        self.dashboard = dashboard
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 924, height: 570),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "NTFS Access"
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let content = NSHostingController(rootView: DashboardView(model: dashboard))
        content.sizingOptions = []
        window.contentViewController = content
        window.contentMinSize = NSSize(width: 760, height: 440)
        window.setContentSize(NSSize(width: 924, height: 570))
        window.center()
        window.setFrameAutosaveName("NTFSAccessDashboard")
        // SwiftUI installs its toolbar during the first layout of the split view.
        window.contentView?.layoutSubtreeIfNeeded()
        window.toolbar?.displayMode = .iconAndLabel
        if #available(macOS 14, *) {
            window.addTitlebarAccessoryViewController(SidebarToggle.accessory(for: dashboard))
        }
        dashboard.applyAppearance = { [weak window] appearance in window?.appearance = appearance }
        dashboard.updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    var words: DashboardStrings { dashboard.words }
    func openDiskUtility() { dashboard.openDiskUtility() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.toolbar?.displayMode = .iconAndLabel
        window?.makeKeyAndOrderFront(nil)
        dashboard.start()
    }

    func windowWillClose(_ notification: Notification) {
        dashboard.stop()
        onClose?()
    }
}

// Keep the toggle beside the window controls, independent of toolbar overflow.
struct SidebarToggle: View {
    @ObservedObject var model: DriveDashboard

    static func accessory(for model: DriveDashboard) -> NSTitlebarAccessoryViewController {
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .leading
        accessory.view = NSHostingView(rootView: SidebarToggle(model: model))
        accessory.view.setFrameSize(accessory.view.fittingSize)
        return accessory
    }

    var body: some View {
        Button(action: model.toggleSidebar) {
            VStack(spacing: 3) {
                if #available(macOS 26, *) {
                    icon.glassEffect(.regular.interactive(), in: .circle)
                } else {
                    icon
                }
                Text(model.words("Sidebar"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 78)
            .padding(.top, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.sidebarAction)
        .help(model.tips ? model.sidebarAction : "")
    }

    private var icon: some View {
        Image(systemName: "sidebar.left")
            .renderingMode(.template)
            .foregroundStyle(Color(nsColor: .labelColor))
            .font(.system(size: 16))
            .frame(width: 36, height: 36)
    }
}

struct DashboardSelection: Hashable {
    let disk: String
    let volume: String?
    var sibling: String? = nil
}

struct DriveGroup: Identifiable {
    let id: String
    let rows: [VolumeStatusRow]
    var first: VolumeStatusRow { rows[0] }

    let attachmentToken: String?

    init(id: String, rows: [VolumeStatusRow]) {
        self.id = id
        self.rows = rows
        // Validate this immutable set of device names once for all its controls.
        guard let token = rows.first?.driveEjectToken, !token.isEmpty,
              Set(rows.map(\.stableIdentity)).count == rows.count,
              rows.allSatisfy({
                  !$0.stableIdentity.isEmpty && $0.driveEjectToken == token && $0.parentWholeDisk == id &&
                      PhysicalDriveIdentity.wholeDiskBSDName(from: $0.deviceIdentifier) == id
              })
        else { attachmentToken = nil; return }
        attachmentToken = token
    }

    var mountCandidates: [VolumeStatusRow] { rows.filter(\.readyForBulkMount) }

    static func group(_ rows: [VolumeStatusRow]) -> [DriveGroup] {
        let groups = Dictionary(grouping: rows, by: \.driveSortKey)
        return groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map {
            DriveGroup(id: $0, rows: groups[$0]!)
        }
    }
}

@MainActor
final class DriveDashboard: ObservableObject {
    let actions: VolumeStatusViewModel
    private let launchPreferences: AppLaunchPreferences
    private var active = false
    private var readingSpace = false
    private var spaceGeneration = 0
    private var mountRefresh: Task<Void, Never>?
    private var nextInventory = ContinuousClock.now
    private var nextFreeSpace = ContinuousClock.now
    @Published private(set) var layouts: [String: DriveLayout] = [:]
    @Published private(set) var mountIssue: (token: String, message: String)?
    private var mountSession: UUID?
    private var driveTask: Task<Void, Never>?
    private var readingAttachment: DriveStorage.Attachment?
    private struct DriveReading {
        let attachment: DriveStorage.Attachment
        let info: DriveInfo?
        let expires: ContinuousClock.Instant
    }
    private var readings: [String: DriveReading] = [:]
    @Published private(set) var driveInfo: DriveInfo?
    @Published private(set) var readingDrive = false
    @Published private(set) var snapshot = DashboardSnapshot.initial {
        didSet { if snapshot.rows != oldValue.rows { rebuildGroups() } }
    }
    @Published private(set) var storage: [String: DriveStorage] = [:]
    @Published private(set) var launch = AppLaunchConfiguration(startWithMacEnabled: false, startMinimized: false)
    @Published private(set) var mountProgress: (disk: String, index: Int, count: Int)?
    var mountingGroup: String? { mountProgress?.disk }
    @Published private(set) var sidebarSelection: DashboardSelection?
    @Published var columnVisibility: NavigationSplitViewVisibility = .all
    var sidebarAction: String { words(columnVisibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar") }

    func layout(_ group: DriveGroup) -> DriveLayout? {
        group.attachmentToken.flatMap { layouts[$0] }
    }

    var selectedDisk: String? { sidebarSelection?.disk }
    var selectedVolume: String? { sidebarSelection?.volume }
    @Published var notice: String?
    @Published var settingsOpen = false
    @Published var automaticUpdates: Bool {
        didSet {
            defaults.set(automaticUpdates, forKey: "AutomaticUpdateChecks")
            updates.automaticChanged(enabled: automaticUpdates)
        }
    }
    let updates: UpdateController
    var updateTitle: String {
        switch updates.phase {
        case .idle: words("Check for updates")
        case .checking: words("Checking…")
        case let .downloading(progress): words("Downloading…") + " " + String(progress) + "%"
        case let .ready(version): words("Update & Restart") + " (" + version + ")"
        case .installing: words("Installing…")
        case .retry: words("Retry download")
        }
    }

    func updateAction() {
        if case .ready = updates.phase {
            guard !snapshot.isLoading, mountingGroup == nil, arrivals.isEmpty,
                  !snapshot.rows.contains(where: { $0.activity != nil }) else {
                updates.status = UpdateError.busy.rawValue
                return
            }
            updates.restart()
        } else { checkForUpdates(manual: true) }
    }

    @Published var theme: String {
        didSet { defaults.set(theme, forKey: "Appearance"); updateAppearance() }
    }
    @Published var language: String {
        didSet {
            defaults.set(language, forKey: "DashboardLanguage")
            if language != oldValue {
                words = DashboardStrings(language)
                onLanguageChange?()
            }
        }
    }
    var onLanguageChange: (() -> Void)?
    @Published var tips: Bool {
        didSet { defaults.set(tips, forKey: "ShowTips") }
    }
    var applyAppearance: ((NSAppearance?) -> Void)?
    private let defaults: UserDefaults
    private(set) var words: DashboardStrings
    @Published private(set) var arrivals: [DriveArrival] = [] {
        didSet { if arrivals != oldValue { rebuildGroups() } }
    }
    private var arrivalRefresh: Task<Void, Never>?
    private(set) var groups: [DriveGroup] = []

    private func rebuildGroups() {
        groups = DriveGroup.group(snapshot.rows.filter { row in
            !arrivals.contains(where: { $0.device == row.deviceIdentifier })
        })
    }

    func receiveArrival(_ arrival: DriveArrival) {
        if let index = arrivals.firstIndex(where: { $0.id == arrival.id }) {
            if arrival.confirmedNTFS { arrivals[index].confirmedNTFS = true }
        } else {
            arrivals.removeAll { $0.device == arrival.device }
            arrivals.append(arrival)
            Log.info("Dashboard detected a new external partition")
        }
        guard arrivalRefresh == nil else { return }
        // Query only the in-memory dashboard while connecting. Do not run
        // inventory scans, storage reads, or drive health queries here.
        arrivalRefresh = Task { [weak self] in
            defer { self?.arrivalRefresh = nil }
            while let self, !self.arrivals.isEmpty {
                self.arrivals.removeAll { Date().timeIntervalSince($0.began) >= 45 }
                self.actions.refresh()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func removeArrival(_ id: UInt64) {
        guard arrivals.contains(where: { $0.id == id }) else { return }
        arrivals.removeAll { $0.id == id }
        actions.refresh()
    }
    var selection: DriveGroup? { groups.first { $0.id == selectedDisk } ?? groups.first }

    init(viewModel: VolumeStatusViewModel, launchPreferences: AppLaunchPreferences, defaults: UserDefaults = .standard) {
        actions = viewModel
        self.launchPreferences = launchPreferences
        self.defaults = defaults
        automaticUpdates = defaults.object(forKey: "AutomaticUpdateChecks") as? Bool ?? true
        updates = UpdateController(defaults: defaults)
        theme = defaults.string(forKey: "Appearance") ?? "system"
        let initialLanguage = defaults.string(forKey: "DashboardLanguage") ?? "system"
        language = initialLanguage
        words = DashboardStrings(initialLanguage)
        tips = defaults.object(forKey: "ShowTips") as? Bool ?? true
        actions.onChange = { [weak self] in self?.update($0) }
        updates.changed = { [weak self] in self?.objectWillChange.send() }
        updates.restore()
        NotificationCenter.default.addObserver(self, selector: #selector(localeChanged),
            name: NSLocale.currentLocaleDidChangeNotification, object: nil)
    }

    @objc private nonisolated func localeChanged() {
        Task { @MainActor [weak self] in
            guard let self, language == "system" else { return }
            let current = DashboardStrings(language)
            guard words.code != current.code else { return }
            objectWillChange.send()
            words = current
            onLanguageChange?()
        }
    }

    func toggleSidebar() {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .default) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }

    func reloadPreferences() {
        defaults.synchronize()
        launch = launchPreferences.configuration
        let prefs = DashboardPreferences(defaults: defaults, launch: launch)
        if theme != prefs.appearance { theme = prefs.appearance }
        if tips != prefs.showTips { tips = prefs.showTips }
        if language != prefs.language { language = prefs.language }
        if automaticUpdates != prefs.automaticUpdates { automaticUpdates = prefs.automaticUpdates }
    }

    func checkForUpdates(manual: Bool = false) {
        updates.check(manual: manual, automatic: automaticUpdates)
    }

    func openProject() {
        if !NSWorkspace.shared.open(ReleaseCheck.repository) { updates.status = "Could not open GitHub." }
    }

    var problemReport: ProblemReport {
        ProblemReport(health: snapshot.serviceHealth, operation: snapshot.operation,
                      volumes: snapshot.rows.map(\.presentationState),
                      mounted: snapshot.rows.filter { !$0.mountPoint.isEmpty }.count)
    }

    func updateAppearance() {
        switch theme {
        case "light": applyAppearance?(NSAppearance(named: .aqua))
        case "dark": applyAppearance?(NSAppearance(named: .darkAqua))
        default: applyAppearance?(nil)
        }
    }

    func start() {
        active = true
        launch = launchPreferences.configuration
        actions.refresh()
        refreshSpace()
    }

    func stop() {
        active = false
        mountRefresh?.cancel()
        mountRefresh = nil
        settingsOpen = false
        spaceGeneration &+= 1
        storage = [:]
        layouts = [:]
        updateDriveReading()
    }

    func poll(refreshDetails: Bool = true) {
        // The fast path only asks for the service's in-memory snapshot.
        if arrivals.isEmpty { actions.refresh() }
        guard active, refreshDetails, !snapshot.rows.isEmpty else { return }
        let now = ContinuousClock.now
        if !readingSpace {
            if now >= nextInventory {
                refreshSpace()
            } else if now >= nextFreeSpace {
                refreshSelectedSpace()
            }
        }
        updateDriveReading()
    }

    // Disk Arbitration covers Finder actions and unmanaged volumes, including
    // APFS volumes whose BSD names differ from their physical store's name.
    func mountChanged(device: String) {
        guard active, mountRefresh == nil,
              snapshot.rows.contains(where: { $0.deviceIdentifier == device || $0.parentWholeDisk == device }) ||
              layouts.values.contains(where: { layout in
                  layout.partitions.contains { $0.device == device || $0.volumes.contains { $0.device == device } }
              }) else { return }
        mountRefresh = Task { [weak self] in
            // Several volumes can change together. Collect them in one pass.
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, active else { return }
            mountRefresh = nil
            actions.refresh()
            refreshSpace()
        }
    }

    private func refreshSelectedSpace() {
        guard let id = selectedVolume, let row = selection?.rows.first(where: { $0.id == id }),
              !row.mountPoint.isEmpty, row.activity == nil else { return }
        refreshSpace(only: row)
    }

    func select(_ group: DriveGroup, volume: String? = nil) {
        select(DashboardSelection(disk: group.id, volume: volume))
    }

    func select(_ next: DashboardSelection?) {
        // A transient empty selection from List during a refresh must not
        // discard a still-connected volume or jump to another drive.
        guard let next, next != sidebarSelection,
              snapshot.rows.contains(where: {
                  $0.driveSortKey == next.disk && (next.volume == nil || next.volume == $0.id)
              }) else { return }
        sidebarSelection = next
        updateDriveReading()
        refreshSelectedSpace()
    }

    func rescan() {
        readings.removeAll()
        actions.rescan()
        refreshSpace()
        updateDriveReading()
    }

    // Reuse health and hardware information across visits, never across
    // attachments. macOS can reuse the same disk number after a reconnect.
    private func updateDriveReading() {
        let row = active && selectedVolume == nil && sidebarSelection?.sibling == nil ? selection?.first : nil
        let attachment = row.flatMap { storage[$0.id]?.attachment }
        let changed = attachment != readingAttachment
        if changed {
            driveTask?.cancel()
            driveTask = nil
            readingAttachment = attachment
            driveInfo = nil
            readingDrive = false
        }
        guard driveTask == nil, let row, let attachment else { return }
        if let cached = readings[row.parentWholeDisk], cached.attachment == attachment,
           ContinuousClock.now < cached.expires {
            if changed { driveInfo = cached.info }
            return
        }
        readingDrive = true
        driveTask = Task { [weak self] in
            // Skip intermediate selections when navigating quickly with arrow keys.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let result = await Task.detached(priority: .userInitiated) {
                try? DriveInfo.read(device: row.deviceIdentifier, parent: row.parentWholeDisk, expected: attachment)
            }.value
            guard let self, !Task.isCancelled, readingAttachment == attachment else { return }
            readings[row.parentWholeDisk] = DriveReading(
                attachment: attachment, info: result,
                expires: ContinuousClock.now.advanced(by: .seconds(result == nil ? 30 : 300))
            )
            driveInfo = result
            readingDrive = false
            driveTask = nil
        }
    }

    private static func identities(_ rows: [VolumeStatusRow]) -> [[String]] {
        rows.map { [$0.id, $0.deviceIdentifier, $0.mountPoint, $0.driveEjectToken] }
    }

    private func update(_ next: DashboardSnapshot) {
        // A repeated reply may still resolve a pending arrival.
        guard next != snapshot || !arrivals.isEmpty else { return }
        let previous = Set(Self.identities(snapshot.rows))
        let changed = previous != Set(Self.identities(next.rows))
        let pending = arrivals.count
        if !next.isLoading, let checked = next.updatedAt, !arrivals.isEmpty {
            arrivals.removeAll { arrival in
                checked > arrival.began && next.rows.contains { $0.deviceIdentifier == arrival.device }
            }
            if arrivals.count != pending { Log.info("Dashboard received verified partition status") }
        }
        snapshot = next
        if let issue = mountIssue, !next.rows.contains(where: {
            $0.driveEjectToken == issue.token && $0.activity != .ejectingDrive
        }) { mountIssue = nil }
        guard changed || pending != arrivals.count else { return }
        let attached = Set(next.rows.map(\.parentWholeDisk))
        readings = readings.filter { attached.contains($0.key) }
        if !next.rows.contains(where: { $0.driveSortKey == selectedDisk }) {
            sidebarSelection = groups.first.map { DashboardSelection(disk: $0.id, volume: nil) }
        } else if let selectedVolume, !next.rows.contains(where: { $0.id == selectedVolume && $0.driveSortKey == selectedDisk }) {
            sidebarSelection = selectedDisk.map { DashboardSelection(disk: $0, volume: nil) }
        }
        if let sibling = sidebarSelection?.sibling, let group = selection,
           layout(group)?.partitions.contains(where: { $0.id == sibling || $0.volumes.contains { $0.id == sibling } }) != true {
            select(group)
        }
        spaceGeneration &+= 1
        let unchanged = Set(Self.identities(next.rows).filter(previous.contains).compactMap(\.first))
        storage = storage.filter { unchanged.contains($0.key) }
        updateDriveReading()
        refreshSpace()
    }

    private func refreshSpace(only selected: VolumeStatusRow? = nil) {
        guard active, !snapshot.rows.isEmpty else { return }
        guard !readingSpace else {
            // A device event during a read must trigger another full pass.
            if selected == nil { spaceGeneration &+= 1 }
            else { nextFreeSpace = .now }
            return
        }
        readingSpace = true
        let now = ContinuousClock.now
        if selected == nil { nextInventory = now.advanced(by: .seconds(30)) }
        nextFreeSpace = now.advanced(by: .seconds(5))
        let rows = selected.map { [$0] } ?? snapshot.rows
        let generation = spaceGeneration
        let drives = selected == nil ? DriveGroup.group(rows) : []
        Task {
            let result = await Task.detached(priority: .utility) {
                var metrics: [String: DriveStorage] = [:]
                for row in rows {
                    metrics[row.id] = DriveStorage.read(device: row.deviceIdentifier, parent: row.parentWholeDisk,
                                                        mountPoint: row.mountPoint)
                }
                var layouts = [String: DriveLayout]()
                for drive in drives {
                    guard let token = drive.attachmentToken else { continue }
                    let managed = Dictionary(drive.rows.map { ($0.deviceIdentifier, $0.displayName) },
                                             uniquingKeysWith: { first, _ in first })
                    layouts[token] = DriveLayout.read(disk: drive.id, token: token, managed: managed)
                }
                return (metrics, layouts)
            }.value
            readingSpace = false
            guard generation == spaceGeneration else { refreshSpace(); return }
            guard active else { return }
            if let selected {
                if storage[selected.id] != result.0[selected.id] {
                    storage[selected.id] = result.0[selected.id]
                }
                return
            }
            // Disk Arbitration may still be publishing a newly attached drive.
            // Retry incomplete inventories promptly, even if no new event arrives.
            if result.0.count < rows.count || drives.contains(where: { drive in
                drive.attachmentToken.map { result.1[$0] == nil } ?? false
            }) {
                nextInventory = ContinuousClock.now.advanced(by: .seconds(2))
            }
            if layouts != result.1 {
                layouts = result.1
                if let id = sidebarSelection?.sibling, let group = selection,
                   layout(group)?.partitions.contains(where: { $0.id == id || $0.volumes.contains { $0.id == id } }) != true {
                    select(group)
                }
                if let issue = mountIssue, let fresh = layouts[issue.token],
                   fresh.partitions.allSatisfy({ !$0.volumes.isEmpty && $0.volumes.allSatisfy(\.mounted) }) {
                    mountIssue = nil
                }
            }
            if storage != result.0 {
                storage = result.0
                updateDriveReading()
            }
        }
    }

    func setLaunch(minimized: Bool, enabled: Bool) {
        do {
            if minimized { try launchPreferences.setStartMinimized(enabled) }
            else { try launchPreferences.setStartWithMacEnabled(enabled) }
        } catch { notice = "Could not update startup settings." }
        launch = launchPreferences.configuration
    }

    func openDiskUtility() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.DiskUtility") else {
            notice = "Could not open Disk Utility."
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
            if error != nil { Task { @MainActor in self?.notice = "Could not open Disk Utility." } }
        }
    }

    func mountAll(_ group: DriveGroup) {
        guard mountingGroup == nil, let token = group.attachmentToken, let expected = layout(group),
              !group.rows.contains(where: { $0.activity != nil }) else { return }
        let count = group.mountCandidates.count + expected.nativeCandidates.count
        guard count > 0 else { return }
        let disk = group.id
        let session = UUID()
        mountSession = session
        mountIssue = nil
        mountProgress = (disk, 1, count)
        Task { [weak self] in
            let progress: @Sendable (Int, Int) -> Void = { [weak self] index, total in
                Task { @MainActor in
                    guard self?.mountSession == session else { return }
                    self?.mountProgress = (disk, index, total)
                }
            }
            let issue = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    let client = XPCClient()
                    let commands = try DriveCommands(disk: disk, rows: client.getVolumeStatesSync(), expected: token)
                    guard commands.layout()?.sameMedia(as: expected) == true else {
                        return "Drive changed. Rescan and try again."
                    }
                    let result = try commands.mountAll(client: client, progress: progress)
                    guard !result.offline.isEmpty else { return nil }
                    return result.locked.count == result.offline.count
                        ? "Unlock the remaining volumes in Disk Utility."
                        : "Some volumes are still offline. Check their status below."
                } catch {
                    return "Mount All stopped. Check the drive and rescan."
                }
            }.value
            guard let self, mountSession == session else { return }
            mountSession = nil
            mountProgress = nil
            if let issue, groups.contains(where: { $0.attachmentToken == token }) {
                mountIssue = (token, issue)
            }
            actions.refresh()
            refreshSpace()
        }
    }
}
