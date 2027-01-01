import AppKit

/// The app menu belongs to the foreground dashboard. The menu bar status
/// item has its own menu that is also usable when the dashboard is closed.
@MainActor
final class DashboardMenu: NSObject, NSMenuItemValidation {
    private let model: DriveDashboard

    init(model: DriveDashboard) {
        self.model = model
        super.init()
        model.onLanguageChange = { [weak self] in self?.install() }
    }

    func install() {
        let t = model.words
        let bar = NSMenu()
        let app = bar.addSubmenu("NTFS Access")
        app.command(t("About NTFS Access"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp)
        app.addItem(.separator())
        app.command(t("Settings") + "…", #selector(settings), key: ",", target: self)
        app.command(t("Check for updates"), #selector(updates), target: self)
        app.addItem(.separator())
        app.command(t("Rescan"), #selector(rescan), key: "r", target: self)
        app.command(t("Disk Utility"), #selector(diskUtility), target: self)
        app.addItem(.separator())
        let services = app.addSubmenu(t("Services"))
        app.addItem(.separator())
        app.command(t("Hide NTFS Access"), #selector(NSApplication.hide(_:)), key: "h", target: NSApp)
        app.command(t("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), key: "h",
                    target: NSApp).keyEquivalentModifierMask = [.command, .option]
        app.command(t("Show All"), #selector(NSApplication.unhideAllApplications(_:)), target: NSApp)
        app.addItem(.separator())
        app.command(t("Quit NTFS Access"), #selector(NSApplication.terminate(_:)), key: "q", target: NSApp)

        let edit = bar.addSubmenu(t("Edit"))
        edit.command(t("Copy"), #selector(NSText.copy(_:)), key: "c")
        edit.command(t("Select All"), #selector(NSResponder.selectAll(_:)), key: "a")

        let window = bar.addSubmenu(t("Window"))
        window.command(t("Close"), #selector(NSWindow.performClose(_:)), key: "w")
        window.command(t("Minimize"), #selector(NSWindow.performMiniaturize(_:)), key: "m")
        window.command(t("Zoom"), #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        window.command(model.sidebarAction, #selector(toggleSidebar), key: "s", target: self)
            .keyEquivalentModifierMask = [.control, .command]

        NSApp.mainMenu = bar
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleSidebar) { item.title = model.sidebarAction }
        if item.action == #selector(rescan) { return !model.snapshot.isLoading }
        if item.action == #selector(updates) {
            let t = model.words
            item.title = model.availableVersion.map { t("View update") + " " + $0 }
                ?? t(model.checking ? "Checking…" : "Check for updates")
            return !model.checking
        }
        return true
    }

    @objc private func settings() { model.settingsOpen = true }
    @objc private func toggleSidebar() { model.toggleSidebar() }
    @objc private func rescan() { model.rescan() }
    @objc private func diskUtility() { model.openDiskUtility() }

    @objc private func updates() {
        if model.availableVersion != nil {
            model.openProject(releases: true)
        } else {
            settings()
            model.checkForUpdates(manual: true)
        }
    }
}

private extension NSMenu {
    func addSubmenu(_ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    @discardableResult
    func command(_ title: String, _ action: Selector, key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}
