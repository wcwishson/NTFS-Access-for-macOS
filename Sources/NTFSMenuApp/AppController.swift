import NTFSAccessControl
import AppKit
import Foundation
import NTFSAccessShared
@preconcurrency import UserNotifications

private struct ServiceStateSnapshot: Sendable {
    let health: ServiceHealth
    let managedVolumeCount: Int
    let degradedVolumeCount: Int
    let lastError: String
    let notificationsEnabled: Bool
    let warningCount: Int
    let lastWarning: String

    init(dto: ServiceStateDTO) {
        self.health = dto.health
        self.managedVolumeCount = dto.managedVolumeCount
        self.degradedVolumeCount = dto.degradedVolumeCount
        self.lastError = dto.lastError
        self.notificationsEnabled = dto.notificationsEnabled
        self.warningCount = dto.warningCount
        self.lastWarning = dto.lastWarning
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private lazy var applicationMenu = DashboardMenu(model: dashboard)
    private var updateTimer: Timer?
    private var pollTimer: Timer?
    private let arrivalMonitor = DriveArrivalMonitor()
    private var dashboard: DriveDashboard { dashboardWindowController.dashboard }
    private var lastHealth: ServiceHealth?
    private var lastKnownNotificationsEnabled = true
    private var shouldShowDashboardOnNextActivation = false
    private lazy var dashboardWindowController = VolumeDashboardWindowController()

    private lazy var icons: [ServiceHealth: NSImage] = {
        var map: [ServiceHealth: NSImage] = [:]
        map[.healthy] = loadTemplateImage(named: "MenuBarIdle")
        map[.warning] = loadTemplateImage(named: "MenuBarDegraded")
        map[.degradedReadOnly] = loadTemplateImage(named: "MenuBarDegraded")
        map[.unavailable] = loadTemplateImage(named: "MenuBarError")
        map[.error] = loadTemplateImage(named: "MenuBarError")
        return map
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        applicationMenu.install()
        configureMenu()
        configureStatusItem()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(reloadPreferences),
            name: DashboardPreferences.changed, object: nil)
        arrivalMonitor.start(dashboard)
        startPolling()
        checkIfDue()
        updateTimer = Timer.scheduledTimer(timeInterval: 6 * 3600, target: self,
                                           selector: #selector(checkIfDue), userInfo: nil, repeats: true)

        if shouldShowDashboardAfterLaunch() {
            showDashboardWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        arrivalMonitor.stop()
        pollTimer?.invalidate()
        updateTimer?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard shouldShowDashboardOnNextActivation,
              dashboardWindowController.window?.isVisible != true else {
            return
        }

        shouldShowDashboardOnNextActivation = false
        showDashboardWindow()
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = nil
        statusItem = item

        guard let button = item.button else {
            return
        }

        button.image = icons[.unavailable]
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        _ = button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "NTFS Access"
        dashboardWindowController.onClose = { [weak self] in
            self?.dashboardDidClose()
        }
    }

    private func configureMenu() {
        statusMenu.removeAllItems()
        let t = dashboardWindowController.words
        let show = NSMenuItem(title: "NTFS Access", action: #selector(showDashboardWindow), keyEquivalent: "")
        show.target = self
        statusMenu.addItem(show)
        statusMenu.autoenablesItems = false
        if !dashboard.snapshot.rows.isEmpty { statusMenu.addItem(.separator()) }
        for group in dashboard.groups where group.rows.contains(where: { $0.driveIssue != nil }) {
            let warning = NSMenuItem(title: group.first.driveDisplayName + " · " + t("Drive not ejected. Keep it connected."),
                                     action: nil, keyEquivalent: "")
            warning.isEnabled = false
            statusMenu.addItem(warning)
        }
        for row in dashboard.snapshot.rows {
            let label = row.activity?.rawValue ?? row.scopedButtonTitle
            let button = NSMenuItem(title: t(label) + " " + row.displayName + " (" + row.deviceIdentifier + ")",
                                    action: #selector(toggleVolume(_:)), keyEquivalent: "")
            button.target = self
            button.representedObject = row
            button.isEnabled = row.canToggleMount && dashboard.mountingGroup != row.driveSortKey
            button.toolTip = row.guidance(t)
            statusMenu.addItem(button)
        }
        statusMenu.addItem(.separator())
        let theme = NSMenuItem(title: t("Appearance"), action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for (value, title) in [("system", "Follow macOS"), ("light", "Light"), ("dark", "Dark")] {
            let choice = NSMenuItem(title: t(title), action: #selector(changeTheme(_:)), keyEquivalent: "")
            choice.representedObject = value
            choice.target = self
            choice.state = dashboard.theme == value ? .on : .off
            choices.addItem(choice)
        }
        theme.submenu = choices
        statusMenu.addItem(theme)
        let updates = NSMenuItem(title: dashboard.updateTitle, action: #selector(manualUpdate), keyEquivalent: "")
        updates.isEnabled = !dashboard.updates.phase.busy
        updates.toolTip = dashboard.updates.status.map { t($0) }
        updates.target = self
        statusMenu.addItem(updates)
        let disks = NSMenuItem(title: t("Disk Utility"), action: #selector(openDiskUtility), keyEquivalent: "")
        disks.target = self
        statusMenu.addItem(disks)
        statusMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: t("Quit"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        statusMenu.addItem(quitItem)
    }

    @objc private func reloadPreferences() { dashboard.reloadPreferences() }
    @objc private func checkIfDue() { dashboard.checkForUpdates() }
    @objc private func manualUpdate() {
        dashboard.updateAction()
    }

    @objc private func changeTheme(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? String { dashboard.theme = value }
    }

    @objc private func toggleVolume(_ sender: NSMenuItem) {
        guard let row = sender.representedObject as? VolumeStatusRow, dashboard.mountingGroup != row.driveSortKey else { return }
        dashboard.actions.toggleMount(row: row)
    }

    private func startPolling() {
        dashboard.actions.onServiceChange = { [weak self] dto, error in
            if let dto { self?.applySnapshot(ServiceStateSnapshot(dto: dto)) }
            else { self?.applyUnavailable(errorMessage: error) }
        }
        dashboard.poll()
        schedulePolling(visible: false)
    }

    private func schedulePolling(visible: Bool) {
        let interval: TimeInterval = visible ? 1 : 2
        guard pollTimer?.timeInterval != interval else { return }
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(timeInterval: interval, target: self, selector: #selector(handleTimerTick),
                                         userInfo: nil, repeats: true)
    }

    @objc private func handleTimerTick() {
        dashboard.poll(refreshDetails: dashboardWindowController.window?.isMiniaturized == false && !NSApp.isHidden)
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            showDashboardWindow()
            return
        }

        if event.type == .leftMouseUp {
            showDashboardWindow()
            return
        }

        guard event.type == .rightMouseUp else {
            showDashboardWindow()
            return
        }

        guard let statusItem, let button = statusItem.button else {
            return
        }

        configureMenu()
        statusItem.menu = statusMenu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openDiskUtility() {
        dashboardWindowController.openDiskUtility()
    }

    @objc private func showDashboardWindow() {
        shouldShowDashboardOnNextActivation = false
        NSApp.setActivationPolicy(.regular)
        dashboardWindowController.showWindow(nil)
        schedulePolling(visible: true)
        dashboardWindowController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func dashboardDidClose() {
        schedulePolling(visible: false)
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        shouldShowDashboardOnNextActivation = true
        showDashboardWindow()
        return true
    }

    private func shouldShowDashboardAfterLaunch() -> Bool {
        if CommandLine.arguments.contains("--dashboard-restart") {
            return !AppLaunchPreferences.shared.startMinimized
        }
        let serviceName = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] ?? ""
        guard serviceName.hasSuffix("com.ntfsaccess.menu") else {
            return true
        }

        return !AppLaunchPreferences.shared.startMinimized
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func applyUnavailable(errorMessage: String) {
        let snapshot = ServiceStateSnapshot(
            health: .unavailable,
            managedVolumeCount: 0,
            degradedVolumeCount: 0,
            lastError: errorMessage,
            notificationsEnabled: lastKnownNotificationsEnabled,
            warningCount: 0,
            lastWarning: ""
        )
        applySnapshot(snapshot)
    }

    private func applySnapshot(_ snapshot: ServiceStateSnapshot) {
        let health = snapshot.health
        lastKnownNotificationsEnabled = snapshot.notificationsEnabled
        let t = dashboard.words
        let count = snapshot.managedVolumeCount
        let title = health == .healthy ? t("Service active") : t("Needs attention")
        statusItem?.button?.toolTip = "NTFS Access · \(title) · \(t("Volumes")) \(count)"
        statusItem?.button?.image = icons[health] ?? icons[.error]

        if health != lastHealth, snapshot.notificationsEnabled {
            notifyIfNeeded(health: health, snapshot: snapshot)
        }

        lastHealth = health
    }

    private func notifyIfNeeded(health: ServiceHealth, snapshot: ServiceStateSnapshot) {
        guard health != .healthy else {
            return
        }

        let body = notificationBody(for: health, snapshot: snapshot)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "NTFS Access"
            content.body = body
            content.sound = nil

            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }

    private func notificationBody(for health: ServiceHealth, snapshot: ServiceStateSnapshot) -> String {
        let t = dashboardWindowController.words
        if snapshot.lastWarning.hasPrefix("Drive not ejected.") || snapshot.lastError.hasPrefix("Drive not ejected.") {
            return t("Drive not ejected. Keep it connected.")
        }
        if t.code != "en" {
            switch health {
            case .healthy: return t("Service active")
            case .warning: return t("Keep the drive connected until ejection finishes.")
            case .degradedReadOnly: return t("Read-only fallback")
            case .unavailable: return t("Service unavailable")
            case .error: return t("Needs attention")
            }
        }
        switch health {
        case .warning:
            return snapshot.lastWarning.isEmpty
                ? "One or more NTFS volumes need normal eject or sync confirmation before unplugging."
                : snapshot.lastWarning
        case .degradedReadOnly:
            return "One or more NTFS volumes are mounted read-only for safety."
        case .unavailable:
            return "NTFS service is unavailable. \(snapshot.lastError)"
        case .error:
            return "NTFS service encountered an error. \(snapshot.lastError)"
        case .healthy:
            return "NTFS Access is healthy."
        }
    }

    private func loadTemplateImage(named name: String) -> NSImage {
        if let url = Bundle.main.url(forResource: name, withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            return image
        }

        let fallback = NSImage(systemSymbolName: "externaldrive.fill", accessibilityDescription: "NTFS") ?? NSImage()
        fallback.isTemplate = true
        fallback.size = NSSize(width: 18, height: 18)
        return fallback
    }
}

private extension ServiceStateSnapshot {
    init(
        health: ServiceHealth,
        managedVolumeCount: Int,
        degradedVolumeCount: Int,
        lastError: String,
        notificationsEnabled: Bool,
        warningCount: Int,
        lastWarning: String
    ) {
        self.health = health
        self.managedVolumeCount = managedVolumeCount
        self.degradedVolumeCount = degradedVolumeCount
        self.lastError = lastError
        self.notificationsEnabled = notificationsEnabled
        self.warningCount = warningCount
        self.lastWarning = lastWarning
    }
}
