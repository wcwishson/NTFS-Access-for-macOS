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
}

struct DriveGroup: Identifiable {
    let id: String
    let rows: [VolumeStatusRow]
    var first: VolumeStatusRow { rows[0] }

    var attachmentToken: String? {
        guard let token = rows.first?.driveEjectToken, !token.isEmpty,
              Set(rows.map(\.stableIdentity)).count == rows.count,
              rows.allSatisfy({
                  !$0.stableIdentity.isEmpty && $0.driveEjectToken == token && $0.parentWholeDisk == id &&
                      PhysicalDriveIdentity.wholeDiskBSDName(from: $0.deviceIdentifier) == id
              })
        else { return nil }
        return token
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
    private var bulkTask: Task<Void, Never>?
    private var driveTask: Task<Void, Never>?
    private var readingAttachment: DriveStorage.Attachment?
    @Published private(set) var driveInfo: DriveInfo?
    @Published private(set) var readingDrive = false
    @Published private(set) var snapshot = DashboardSnapshot.initial
    @Published private(set) var storage: [String: DriveStorage] = [:]
    @Published private(set) var launch = AppLaunchConfiguration(startWithMacEnabled: false, startMinimized: false)
    @Published private(set) var mountProgress: (disk: String, index: Int, count: Int)?
    var mountingGroup: String? { mountProgress?.disk }
    @Published private(set) var sidebarSelection: DashboardSelection?
    @Published var columnVisibility: NavigationSplitViewVisibility = .all
    var sidebarAction: String { words(columnVisibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar") }

    var selectedDisk: String? { sidebarSelection?.disk }
    var selectedVolume: String? { sidebarSelection?.volume }
    @Published var notice: String?
    @Published var settingsOpen = false
    @Published var automaticUpdates: Bool {
        didSet { defaults.set(automaticUpdates, forKey: "AutomaticUpdateChecks") }
    }
    @Published private(set) var checking = false
    @Published private(set) var checkStatus: String?
    @Published private(set) var availableVersion: String?
    @Published var theme: String {
        didSet { defaults.set(theme, forKey: "Appearance"); updateAppearance() }
    }
    @Published var language: String {
        didSet {
            defaults.set(language, forKey: "DashboardLanguage")
            if language != oldValue { onLanguageChange?() }
        }
    }
    var onLanguageChange: (() -> Void)?
    @Published var tips: Bool {
        didSet { defaults.set(tips, forKey: "ShowTips") }
    }
    var applyAppearance: ((NSAppearance?) -> Void)?
    private let defaults: UserDefaults
    var words: DashboardStrings { DashboardStrings(language) }
    @Published private(set) var arrivals: [DriveArrival] = []
    private var arrivalRefresh: Task<Void, Never>?
    var groups: [DriveGroup] {
        DriveGroup.group(snapshot.rows.filter { row in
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
        if let data = defaults.data(forKey: "LastRelease"),
           let release = try? JSONDecoder().decode(ReleaseCheck.self, from: data),
           release.installed == ReleaseCheck.current, release.available {
            availableVersion = release.latest
        }
        theme = defaults.string(forKey: "Appearance") ?? "system"
        language = defaults.string(forKey: "DashboardLanguage") ?? "system"
        tips = defaults.object(forKey: "ShowTips") as? Bool ?? true
        actions.onChange = { [weak self] in self?.update($0) }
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
        let last = defaults.object(forKey: "LastReleaseCheck") as? Date
        guard !checking, manual || ReleaseCheck.due(enabled: automaticUpdates, lastAttempt: last) else { return }
        checking = true
        defaults.set(Date(), forKey: "LastReleaseCheck")
        Task {
            defer { checking = false }
            do {
                let result = try await ReleaseCheck.latestRelease()
                defaults.set(try JSONEncoder().encode(result), forKey: "LastRelease")
                availableVersion = result.available ? result.latest : nil
                checkStatus = result.available ? nil : "Up to date"
            } catch {
                checkStatus = "Could not check for updates."
            }
        }
    }

    func openProject(releases: Bool) {
        if !NSWorkspace.shared.open(releases ? ReleaseCheck.releases : ReleaseCheck.repository) {
            checkStatus = "Could not open GitHub."
        }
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
        settingsOpen = false
        spaceGeneration &+= 1
        storage = [:]
        updateDriveReading()
    }

    func poll() {
        // The menu and the dashboard share a single refresh, including when
        // the window is closed. Storage collection still requires a visible window.
        actions.refresh()
        refreshSpace()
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
    }

    func rescan() {
        actions.rescan()
        refreshSpace()
        updateDriveReading(force: true)
    }

    // One reading per visit to a drive. A routine refresh of free space,
    // including changes on sibling volumes, must not poll the SSD.
    private func updateDriveReading(force: Bool = false) {
        let row = active && selectedVolume == nil ? selection?.first : nil
        let attachment = row.flatMap { storage[$0.id]?.attachment }
        guard attachment != readingAttachment || (force && attachment != nil && !readingDrive) else { return }
        driveTask?.cancel()
        driveTask = nil
        if attachment != readingAttachment { driveInfo = nil }
        readingAttachment = attachment
        guard let row, let attachment else {
            readingDrive = false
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
            driveInfo = result
            readingDrive = false
            driveTask = nil
        }
    }

    private static func identities(_ rows: [VolumeStatusRow]) -> [[String]] {
        rows.map { [$0.id, $0.deviceIdentifier, $0.mountPoint, $0.driveEjectToken] }
    }

    private func update(_ next: DashboardSnapshot) {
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
        guard changed || pending != arrivals.count else { return }
        if !next.rows.contains(where: { $0.driveSortKey == selectedDisk }) {
            sidebarSelection = groups.first.map { DashboardSelection(disk: $0.id, volume: nil) }
        } else if let selectedVolume, !next.rows.contains(where: { $0.id == selectedVolume && $0.driveSortKey == selectedDisk }) {
            sidebarSelection = selectedDisk.map { DashboardSelection(disk: $0, volume: nil) }
        }
        spaceGeneration &+= 1
        let unchanged = Set(Self.identities(next.rows).filter(previous.contains).compactMap(\.first))
        storage = storage.filter { unchanged.contains($0.key) }
        updateDriveReading()
        refreshSpace()
    }

    private func refreshSpace() {
        guard active, !readingSpace, !snapshot.rows.isEmpty else { return }
        readingSpace = true
        let rows = snapshot.rows
        let generation = spaceGeneration
        Task {
            let result = await Task.detached(priority: .utility) {
                var metrics: [String: DriveStorage] = [:]
                for row in rows {
                    metrics[row.id] = DriveStorage.read(device: row.deviceIdentifier, parent: row.parentWholeDisk,
                                                        mountPoint: row.mountPoint)
                }
                return metrics
            }.value
            readingSpace = false
            guard generation == spaceGeneration else { refreshSpace(); return }
            if active, storage != result {
                storage = result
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
        let targets = group.mountCandidates
        guard mountingGroup == nil, let token = group.attachmentToken, targets.count > 1 else { return }
        mountProgress = (group.id, 1, targets.count)
        bulkTask = Task { [weak self] in
            defer { self?.mountProgress = nil; self?.bulkTask = nil }
            for (index, target) in targets.enumerated() {
                guard let self, !Task.isCancelled,
                      let live = groups.first(where: { $0.id == group.id }), live.attachmentToken == token,
                      !live.rows.contains(where: { $0.activity != nil }),
                      let current = live.rows.first(where: { $0.id == target.id }),
                      current.deviceIdentifier == target.deviceIdentifier, current.readyForBulkMount else { return }
                mountProgress = (group.id, index + 1, targets.count)
                actions.toggleMount(row: current)
                // Wait for the post-action snapshot before issuing another mount.
                repeat {
                    try? await Task.sleep(for: .milliseconds(1100))
                    guard !Task.isCancelled, let row = snapshot.rows.first(where: { $0.id == target.id }),
                          row.deviceIdentifier == target.deviceIdentifier, row.parentWholeDisk == group.id,
                          row.driveEjectToken == token, row.actionFailure == nil else { return }
                    if row.activity == nil {
                        guard row.modeRawValue == VolumeMode.readWrite.rawValue, !row.mountPoint.isEmpty else { return }
                        break
                    }
                } while true
            }
        }
    }
}
