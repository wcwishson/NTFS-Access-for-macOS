import NTFSAccessControl
import SwiftUI
import AppKit
import NTFSAccessShared
import NTFSAccessCore

struct DashboardView: View {
    @ObservedObject var model: DriveDashboard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var t: DashboardStrings { model.words }

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 176, ideal: 218, max: 290)
                .environment(\.layoutDirection, t.isRTL ? .rightToLeft : .leftToRight)
        } detail: {
            ZStack {
                if let group = model.selection {
                    DriveGroupView(model: model, group: group, selectedVolume: model.selectedVolume)
                        .id(model.sidebarSelection)
                        .transition(.opacity)
                } else if let incoming = model.arrivals.first {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(verbatim: incoming.title).font(.title2.bold())
                        Text(t(incoming.status)).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                } else {
                    emptyView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.layoutDirection, t.isRTL ? .rightToLeft : .leftToRight)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: model.sidebarSelection)
            .navigationTitle("NTFS Access")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.rescan() } label: {
                        Label {
                            Text(t("Rescan"))
                        } icon: {
                            if model.snapshot.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                    .disabled(model.snapshot.isLoading)
                    .help(model.tips ? t("Rescan") : "")
                }
                if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
                ToolbarItem(placement: .primaryAction) {
                    Button { model.openDiskUtility() } label: {
                        Label(t("Disk Utility"), systemImage: "internaldrive")
                    }
                    .help(model.tips ? t("Open Disk Utility to format or partition a drive.") : "")
                }
                if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
                ToolbarItem(placement: .primaryAction) {
                    Button { model.settingsOpen.toggle() } label: {
                        Label(t("Settings"), systemImage: "gearshape")
                    }
                    .help(model.tips ? t("Settings") : "")
                    .popover(isPresented: $model.settingsOpen) { DashboardSettings(model: model) }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        // Keep the split divider aligned with the system toolbar even when
        // the app language and the Mac use opposite reading directions.
        .environment(\.locale, t.locale)
        .alert(t(model.notice ?? ""), isPresented: Binding(get: { model.notice != nil },
                                                           set: { if !$0 { model.notice = nil } })) {
            Button(t("Done")) { model.notice = nil }
        }
    }

    @ViewBuilder private var sidebarContent: some View {
        if #available(macOS 14, *) {
            sidebar.toolbar(removing: .sidebarToggle)
        } else {
            sidebar
        }
    }

    private var subtitle: String {
        var text: String
        switch model.snapshot.serviceHealth {
        case .healthy: text = t("Service active")
        case .unavailable: return t("Service unavailable")
        default: text = t("Needs attention")
        }
        if let incoming = model.arrivals.first { return t(incoming.status) }
        let rows = model.snapshot.rows
        if let activity = rows.first(where: { $0.activity != nil })?.activity { return t(activity.rawValue) }
        if model.snapshot.isLoading { return t("Scanning") }
        if !rows.isEmpty { text += "  ·  \(t("Mounted")) \(rows.filter { !$0.mountPoint.isEmpty }.count)/\(rows.count)" }
        return text
    }

    private var selection: Binding<DashboardSelection?> {
        Binding(get: { model.sidebarSelection }, set: { value in
            guard value != model.sidebarSelection, value != nil else { return }
            model.select(value)
        })
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section(t("External")) {
                ForEach(model.arrivals) { incoming in
                    HStack {
                        Image(systemName: "externaldrive.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: incoming.title).lineLimit(1).truncationMode(.middle)
                            Text(t(incoming.status)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        ProgressView().controlSize(.small)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("connecting-" + incoming.device)
                    .disabled(true)
                }
                ForEach(model.groups) { group in
                    let drive = DashboardSelection(disk: group.id, volume: nil)
                    Label {
                        Text(verbatim: group.first.driveDisplayName)
                            .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    } icon: {
                        sidebarIcon("externaldrive.fill", tint: .orange, selection: drive)
                    }
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
                    .tag(drive)
                    .accessibilityIdentifier("drive-\(group.id)")
                    .help(model.tips ? group.first.driveGroupTitle : "")

                    ForEach(group.rows) { row in
                        let volume = DashboardSelection(disk: group.id, volume: row.id)
                        volumeSource(row, selection: volume).tag(volume)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                if let version = model.availableVersion {
                    Button { model.openProject(releases: true) } label: {
                        Label(t("View update") + " " + version, systemImage: "arrow.down.circle")
                    }.buttonStyle(.link)
                }
                HStack(spacing: 7) {
                    Circle().fill(healthColor).frame(width: 7, height: 7)
                    Text(verbatim: "NTFS Access " + ReleaseCheck.current)
                        .font(.caption).foregroundStyle(.secondary)
                }.help(model.snapshot.serviceMessage.isEmpty ? subtitle : model.snapshot.serviceMessage)
            }.padding(.horizontal, 18).padding(.vertical, 15)
        }
    }

    private var healthColor: Color {
        switch model.snapshot.serviceHealth {
        case .healthy: .green
        case .warning, .degradedReadOnly: .orange
        case .error, .unavailable: .red
        }
    }

    @ViewBuilder
    private func sidebarIcon(_ name: String, tint: Color, selection: DashboardSelection) -> some View {
        let icon = Image(systemName: name).symbolRenderingMode(.monochrome)
        // The system accent can match the selection background exactly.
        if model.sidebarSelection == selection {
            icon.foregroundStyle(.primary)
        } else {
            icon.foregroundStyle(tint)
        }
    }

    private func volumeSource(_ row: VolumeStatusRow, selection: DashboardSelection) -> some View {
        HStack(spacing: 5) {
            Label {
                Text(verbatim: row.displayName).lineLimit(1).truncationMode(.middle)
            } icon: {
                sidebarIcon(row.mountPoint.isEmpty ? "internaldrive" : "internaldrive.fill",
                            tint: row.mountPoint.isEmpty ? .secondary : .accentColor, selection: selection)
            }
            Spacer(minLength: 0)
            if row.activity != nil {
                ProgressView().controlSize(.small).accessibilityLabel(t(row.modeLabel))
            } else if !row.mountPoint.isEmpty {
                Button { model.actions.toggleMount(row: row) } label: {
                    Image(systemName: "eject.fill").font(.system(size: 11, weight: .medium))
                        .frame(width: 23, height: 23).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(t("Eject") + " " + row.displayName)
                .disabled(!row.canToggleMount || model.mountingGroup == selection.disk)
                .help(model.tips ? t("Eject only this partition.") : "")
            }
        }
        .padding(.leading, 17).frame(minHeight: 28)
        .contentShape(Rectangle())
        .accessibilityIdentifier("volume-\(row.deviceIdentifier)")
        .accessibilityValue(t(row.modeLabel))
        .help(model.tips ? row.displayName + " · " + t(row.modeLabel) : "")
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.plus").font(.system(size: 44)).foregroundStyle(.secondary)
            Text(t(model.snapshot.isLoading ? "Scanning" : model.snapshot.serviceHealth == .unavailable
                   ? "Service unavailable" : "No external NTFS drives connected.")).font(.title3.weight(.semibold))
            Text(model.snapshot.serviceHealth == .unavailable ? model.snapshot.serviceMessage :
                    t("Connect a drive to see its volumes here.")).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DashboardSettings: View {
    @ObservedObject var model: DriveDashboard
    private var t: DashboardStrings { model.words }
    @State private var preview: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let preview {
                Label(t("Problem report"), systemImage: "doc.text").font(.headline)
                Text(t("Nothing is sent. Review before copying.")).foregroundStyle(.secondary)
                Text(verbatim: preview).font(.system(.body, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button(t("Done")) { self.preview = nil }
                    Spacer()
                    Button(t(copied ? "Copied" : "Copy")) {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(preview, forType: .string)
                    }
                }
            } else {
                preferences
            }
        }
        .toggleStyle(.switch)
        .padding(18).frame(width: 364)
        .environment(\.layoutDirection, t.isRTL ? .rightToLeft : .leftToRight)
        .environment(\.locale, t.locale)
    }

    @ViewBuilder private var preferences: some View {
        HStack {
            Text(t("Settings")).font(.headline)
            Spacer()
            Text(verbatim: "NTFS Access " + ReleaseCheck.current).foregroundStyle(.secondary)
        }
        setting("Start with this Mac", isOn: Binding(get: { model.launch.startWithMacEnabled },
            set: { model.setLaunch(minimized: false, enabled: $0) }))
        setting("Start minimized", isOn: Binding(get: { model.launch.startMinimized },
            set: { model.setLaunch(minimized: true, enabled: $0) }))
        setting("Show tips", isOn: $model.tips)
        Divider()
        Picker(selection: $model.theme) {
            Text(t("Follow macOS")).tag("system")
            Text(t("Light")).tag("light")
            Text(t("Dark")).tag("dark")
        } label: {
            Text(t("Appearance")).frame(width: 118, alignment: .leading)
        }
        Picker(selection: $model.language) {
            Text(t("Follow macOS")).tag("system")
            ForEach(DashboardStrings.languages, id: \.0) { item in Text(item.1).tag(item.0) }
        } label: {
            Text(t("Language")).frame(width: 118, alignment: .leading)
        }
        Divider()
        setting("Check GitHub weekly", isOn: $model.automaticUpdates)
        ViewThatFits(in: .horizontal) {
            HStack { updateButtons }.fixedSize()
            VStack(alignment: .leading) { updateButtons }
        }
        if let status = model.checkStatus, !model.checking {
            Text(t(status)).font(.caption).foregroundStyle(.secondary)
        }
        Divider()
        Button { preview = model.problemReport.text; copied = false } label: {
            Label(t("Problem report"), systemImage: "doc.text")
        }.buttonStyle(.link)
        Button { model.openProject(releases: false) } label: {
            Label(t("Like the app? Star on GitHub"), systemImage: "star")
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }.buttonStyle(.link)
    }

    private func setting(_ key: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(t(key)).font(.body).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.controlSize(.small)
    }

    @ViewBuilder private var updateButtons: some View {
        Button(t(model.checking ? "Checking…" : "Check for updates")) { model.checkForUpdates(manual: true) }
            .disabled(model.checking)
        if let version = model.availableVersion {
            Button(t("View update") + " " + version) { model.openProject(releases: true) }
                .buttonStyle(.link)
        }
    }
}
