import SwiftUI
import NTFSAccessCore
import NTFSAccessShared

struct DriveGroupView: View {
    @ObservedObject var model: DriveDashboard
    let group: DriveGroup
    let selectedVolume: String?
    private var t: DashboardStrings { model.words }
    private var chosen: VolumeStatusRow? { group.rows.first { $0.id == selectedVolume } }
    private var focused: VolumeStatusRow { chosen ?? group.first }
    private var metrics: DriveStorage? { model.storage[focused.id] }
    private var busy: Bool { model.mountingGroup == group.id }
    private var layout: DriveLayout? { model.layout(group) }
    private var visibleRows: [VolumeStatusRow] { chosen.map { [$0] } ?? group.rows }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let sibling = model.sidebarSelection?.sibling,
                   let partition = layout?.partitions.first(where: { $0.volumes.contains { $0.id == sibling } }),
                   let volume = partition.volumes.first(where: { $0.id == sibling }) {
                    driveWarning
                    SiblingVolumeDetail(model: model, partition: partition, volume: volume)
                } else if let chosen {
                    summary.allowsHitTesting(false)
                    volumeList
                    if let metrics, !chosen.mountPoint.isEmpty, let used = metrics.usedBytes,
                       let free = metrics.availableBytes, let total = metrics.volumeBytes, total > 0 {
                        storageBar(used: used, free: free, total: total)
                    }
                    volumeDetails(chosen)
                } else {
                    summary.allowsHitTesting(false)
                    volumeList
                    DriveOverview(t: t, info: driveInfo, reading: model.readingDrive, storage: metrics)
                }
            }.padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: 940, alignment: .topLeading)
             .frame(maxWidth: .infinity)
        }
    }

    private var driveInfo: DriveInfo? {
        guard chosen == nil, let info = model.driveInfo, info.disk == group.id else { return nil }
        return info
    }

    @ViewBuilder private var driveWarning: some View {
        if group.rows.contains(where: { $0.activity == .ejectingDrive }) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(t("Keep the drive connected until ejection finishes."))
                    .fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.quinary, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("eject-progress-\(group.id)")
        } else if let issue = group.rows.compactMap(\.driveIssue).first {
            let busy = issue.localizedCaseInsensitiveContains("in use") || issue.localizedCaseInsensitiveContains("busy")
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Drive not ejected. Keep it connected.")).fontWeight(.semibold)
                    Text(t(busy ? "Wait for transfers to finish, close open files and try Eject All again." : "Check Finder and try Eject All again."))
                        .font(.callout)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("eject-failed-\(group.id)")
        }
    }

    private var volumeList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if chosen == nil, group.attachmentToken != nil {
                ViewThatFits(in: .horizontal) {
                    HStack { driveScope; Spacer(); driveActions.fixedSize() }
                    VStack(alignment: .leading, spacing: 8) { driveScope; driveActions }
                }
                if let layout {
                    PartitionBar(layout: layout).allowsHitTesting(false)
                } else {
                    Text(t("Partition details unavailable. Showing NTFS only."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text(t(chosen == nil ? (visibleRows.count == 1 ? "Volume" : "Volumes") : "Status")).font(.headline)
            }
            driveWarning
            if chosen == nil, let issue = model.mountIssue, issue.token == group.attachmentToken {
                Label(t(issue.message), systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                if chosen == nil, let layout {
                    ForEach(layout.partitions) { partition in
                        if partition.id != layout.partitions.first?.id { Divider().padding(.horizontal, 16) }
                        if let row = group.rows.first(where: { $0.deviceIdentifier == partition.device }) {
                            volume(row)
                        } else {
                            SiblingPartitionRow(model: model, disk: group.id, partition: partition,
                                                tint: partition.tint(in: layout))
                        }
                    }
                } else {
                    ForEach(visibleRows) { row in
                        if row.id != visibleRows.first?.id { Divider().padding(.horizontal, 16) }
                        volume(row)
                    }
                }
            }
            .background(.quinary, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
    }

    private var driveScope: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t("Entire drive")).font(.headline)
            if let layout {
                Text(t("Partitions") + " " + String(layout.partitions.count) + "  ·  " +
                     t("Volumes") + " " + String(layout.volumeCount))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: true, vertical: false).allowsHitTesting(false)
    }

    private var driveActions: some View {
        HStack(spacing: 10) {
            if busy, let progress = model.mountProgress {
                ProgressView().controlSize(.small)
                Text("\(t("Mounting…")) \(progress.index)/\(progress.count)")
                    .font(.callout.weight(.medium)).monospacedDigit()
            } else {
                Button { model.mountAll(group) } label: {
                    Label(t("Mount All"), systemImage: "arrow.up.circle")
                }
                .accessibilityIdentifier("mount-all-\(group.id)")
                .disabled(model.mountingGroup != nil || group.rows.contains { $0.activity != nil } ||
                          layout == nil || (group.mountCandidates.isEmpty && layout?.nativeCandidates.isEmpty == true))
                .help(t("Mount all available volumes on this drive."))
            }
            Button { model.actions.ejectDrive(containing: focused) } label: {
                Label(t("Eject All"), systemImage: "eject")
            }
            .accessibilityIdentifier("eject-all-\(group.id)")
            .disabled(busy || !VolumeStatusRow.canEjectAll(group.rows))
            .help(t("Eject the entire drive, including non-NTFS partitions."))
        }.labelStyle(.titleAndIcon).controlSize(.large)
    }

    private var summary: some View {
        HStack(spacing: 15) {
            Image(systemName: chosen == nil ? "externaldrive.fill" : "internaldrive.fill")
                .symbolRenderingMode(.monochrome)
                .foregroundStyle((chosen == nil ? Color.orange : Color.accentColor).gradient)
                .font(.system(size: 50, weight: .medium)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: chosen?.displayName ?? group.first.driveDisplayName)
                    .font(.system(size: 25, weight: .semibold)).lineLimit(2).truncationMode(.middle)
                Text(chosen == nil ? "\(t("External drive")) · \(group.id)"
                     : "NTFS · \(t("Volume")) · \(group.first.driveDisplayName)")
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if let bytes = chosen == nil ? metrics?.diskBytes : metrics?.partitionBytes {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(capacity(bytes)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    Text(t("Capacity")).foregroundStyle(.secondary).font(.caption)
                }.fixedSize()
            }
        }
    }

    private func volume(_ row: VolumeStatusRow) -> some View {
        let compactEjected = row.presentationState == .ejected && row.actionFailure == nil && visibleRows.count > 1
        let showingDriveIssue = row.driveIssue != nil && (row.failedActivity == .ejectingDrive || row.presentationState == .ejected)
        let guidance = compactEjected || showingDriveIssue ? "" : row.guidance(t)
        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    identity(row).frame(minWidth: 144, alignment: .leading)
                    Spacer(minLength: 0)
                    controls(row).fixedSize()
                }
                VStack(alignment: .leading, spacing: 12) {
                    identity(row)
                    controls(row)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !guidance.isEmpty {
                Text(guidance).foregroundStyle(row.actionFailure == nil ? Color.secondary : .red)
                    .lineLimit(chosen == nil ? 2 : nil).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 15)
    }

    private func identity(_ row: VolumeStatusRow) -> some View {
        HStack(spacing: 12) {
            if row.activity != nil {
                ProgressView().controlSize(.small).accessibilityLabel(t(row.modeLabel))
            } else if chosen == nil {
                Image(systemName: row.mountPoint.isEmpty ? "internaldrive" : "internaldrive.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(row.mountPoint.isEmpty ? Color.secondary : Color.accentColor)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                if chosen == nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { title(row); badge(row) }.fixedSize()
                        VStack(alignment: .leading, spacing: 5) { title(row); badge(row) }
                    }
                } else {
                    badge(row)
                }
                if chosen == nil, let bytes = model.storage[row.id]?.partitionBytes {
                    Text("NTFS · " + capacity(bytes)).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func controls(_ row: VolumeStatusRow) -> some View {
        // Keep live glass on the single-volume page. Repeating it in every
        // drive row makes the compositor update several effects per scroll.
        if #available(macOS 26, *), selectedVolume != nil {
            GlassEffectContainer(spacing: 6) {
                buttons(row, glass: true).buttonStyle(.glass)
            }
        } else {
            buttons(row, glass: false).buttonStyle(.bordered)
        }
    }

    private func buttons(_ row: VolumeStatusRow, glass: Bool) -> some View {
        HStack(spacing: 10) {
            if row.needsSeparateFix {
                Button(t("Fix")) {
                    if chosen == nil { model.select(group, volume: row.id) }
                    model.actions.fix(row: row)
                }
                .disabled(!row.isFixEnabled || busy)
            }
            if !row.mountPoint.isEmpty {
                Button { model.actions.openInFinder(row: row) } label: {
                    Label(t("Open"), systemImage: "folder").labelStyle(.titleAndIcon)
                }
                .prominentAction(true, glass: glass)
                .disabled(row.activity != nil)
                .accessibilityLabel(t("Open in Finder"))
                .help(model.tips ? t("Open in Finder") : "")
            }
            Button { model.actions.toggleMount(row: row) } label: {
                Label(t(row.scopedButtonTitle), systemImage: row.mountPoint.isEmpty ? "arrow.up.circle" : "eject")
                    .labelStyle(.titleAndIcon)
            }
            .prominentAction(row.mountPoint.isEmpty && row.canToggleMount, glass: glass)
            .accessibilityLabel(t(row.scopedButtonTitle) + " " + row.displayName)
            .disabled(!row.canToggleMount || busy)
            .help(model.tips ? t(row.mountPoint.isEmpty ? "Mount only this volume." : "Eject only this partition.") : "")
        }
        .controlSize(.large)
    }

    private func title(_ row: VolumeStatusRow) -> some View {
        Button { model.select(group, volume: row.id) } label: {
            HStack(spacing: 5) {
                Text(verbatim: row.displayName).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }.buttonStyle(.plain)
    }

    private func badge(_ row: VolumeStatusRow) -> some View {
        HStack(spacing: 5) {
            Circle().fill(row.tone).frame(width: 7, height: 7)
            Text(t(row.modeLabel)).font(chosen == nil ? .callout.weight(.medium) : .headline)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(row.tone.opacity(0.13), in: Capsule())
    }

    private func storageBar(used: UInt64, free: UInt64, total: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Storage")).font(.headline)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Color.secondary.opacity(0.16)
                    Rectangle().fill(Color.accentColor.gradient).frame(width: used == 0 ? 0 : max(2, geo.size.width * CGFloat(used) / CGFloat(total)))
                }.clipShape(Capsule())
            }.frame(height: 13)
            HStack(spacing: 15) {
                legend("Used", used, .accentColor)
                Spacer(minLength: 0)
                legend("Available", free, .secondary.opacity(0.5))
            }.font(.callout)
        }
    }

    private func legend(_ label: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(t(label)).foregroundStyle(.secondary)
            Text(capacity(bytes)).monospacedDigit()
        }
    }

    private func volumeDetails(_ row: VolumeStatusRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Details")).font(.headline)
            property("Format", "NTFS")
            property("Device", row.deviceIdentifier)
            if let unit = metrics?.allocationUnitBytes {
                property("Allocation unit", "\(unit) B")
            }
            if !row.mountPoint.isEmpty { property("Mount point", row.mountPoint) }
            property("Last checked", row.lastCheckedAt.formatted(date: .omitted, time: .standard))
            if row.activity == nil, row.presentationState != .ejected, !row.reasonLabel.isEmpty,
               row.reasonLabel != row.guidance(t), row.failedActivity != .ejectingDrive {
                Text(row.reasonLabel).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .accessibilityIdentifier("volume-details-\(row.deviceIdentifier)")
    }

    private func property(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(t(label), systemImage: propertyIcon(label))
                .labelStyle(.titleAndIcon).foregroundStyle(.secondary)
            Spacer(minLength: 14)
            Text(verbatim: value).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    private func propertyIcon(_ label: String) -> String {
        switch label {
        case "Format": "doc"
        case "Allocation unit": "square.grid.3x3"
        case "Mount point": "folder"
        case "Last checked": "clock"
        default: "internaldrive"
        }
    }

    private func capacity(_ value: UInt64) -> String {
        Int64(clamping: value).formatted(.byteCount(style: .decimal, allowedUnits: .all).locale(t.locale))
    }
}

private extension VolumeStatusRow {
    var tone: Color {
        if activity != nil { return .blue }
        if presentationState == .readWriteWarning { return .orange }
        switch statusColor {
        case .green: return .green
        case .yellow: return .yellow
        case .red: return .red
        case .gray: return .gray
        }
    }
}

private extension View {
    @ViewBuilder func prominentAction(_ enabled: Bool, glass: Bool) -> some View {
        if !enabled {
            self
        } else if #available(macOS 26, *), glass {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}
