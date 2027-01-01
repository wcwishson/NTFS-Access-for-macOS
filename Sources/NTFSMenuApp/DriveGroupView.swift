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
    private var visibleRows: [VolumeStatusRow] { chosen.map { [$0] } ?? group.rows }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                summary
                if let chosen {
                    volumeList
                    if let metrics, !chosen.mountPoint.isEmpty, let used = metrics.usedBytes,
                       let free = metrics.availableBytes, let total = metrics.volumeBytes, total > 0 {
                        storageBar(used: used, free: free, total: total)
                    }
                    volumeDetails(chosen)
                } else {
                    DriveOverview(t: t, info: driveInfo, reading: model.readingDrive, storage: metrics) {
                        volumeList
                    }
                }
            }.padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: 940, alignment: .topLeading)
             .frame(maxWidth: .infinity)
        }
    }

    private var driveInfo: DriveInfo? {
        guard chosen == nil, let info = model.driveInfo, info.disk == group.id else { return nil }
        return info
    }

    private var volumeList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(t(chosen == nil ? (visibleRows.count == 1 ? "Volume" : "Volumes") : "Status")).font(.headline)
                Spacer()
                if chosen == nil, group.attachmentToken != nil {
                    if busy, let progress = model.mountProgress {
                        ProgressView().controlSize(.small)
                        Text("\(t("Mounting…")) \(progress.index)/\(progress.count)")
                            .font(.callout.weight(.medium)).monospacedDigit()
                    } else if group.mountCandidates.count > 1 {
                        Button(t("Mount All")) { model.mountAll(group) }
                            .accessibilityIdentifier("mount-all-\(group.id)")
                            .disabled(model.mountingGroup != nil || group.rows.contains { $0.activity != nil })
                    }
                    Button(t("Eject All")) { model.actions.ejectDrive(containing: focused) }
                        .accessibilityIdentifier("eject-all-\(group.id)")
                        .disabled(busy || !VolumeStatusRow.canEjectAll(group.rows))
                        .help(model.tips ? t("Eject the entire drive, including non-NTFS partitions.") : "")
                }
            }
            if let failed = group.rows.first(where: { $0.failedActivity == .ejectingDrive }) {
                // The volume used to request a drive eject may not be the one in use.
                Label(failed.guidance(t), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(visibleRows) { row in
                    if row.id != visibleRows.first?.id { Divider().padding(.horizontal, 16) }
                    volume(row)
                }
            }
            .background(.quinary, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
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
                     : "\(t("Volume")) · \(group.first.driveDisplayName)")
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
        let guidance = compactEjected || row.failedActivity == .ejectingDrive ? "" : row.guidance(t)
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
            }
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
                    Text(capacity(bytes)).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func controls(_ row: VolumeStatusRow) -> some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 6) {
                buttons(row).buttonStyle(.glass)
            }
        } else {
            buttons(row).buttonStyle(.bordered)
        }
    }

    private func buttons(_ row: VolumeStatusRow) -> some View {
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
                .prominentAction(true)
                .disabled(row.activity != nil)
                .accessibilityLabel(t("Open in Finder"))
                .help(model.tips ? t("Open in Finder") : "")
            }
            Button { model.actions.toggleMount(row: row) } label: {
                Label(t(row.mountButtonTitle), systemImage: row.mountPoint.isEmpty ? "arrow.up.circle" : "eject")
                    .labelStyle(.titleAndIcon)
            }
            .prominentAction(row.mountPoint.isEmpty && row.canToggleMount)
            .accessibilityLabel(t(row.mountButtonTitle))
            .disabled(!row.canToggleMount || busy)
            .help(model.tips ? t(row.mountPoint.isEmpty ? "Mount" : "Eject only this partition.") : "")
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
    @ViewBuilder func prominentAction(_ enabled: Bool) -> some View {
        if !enabled {
            self
        } else if #available(macOS 26, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}
