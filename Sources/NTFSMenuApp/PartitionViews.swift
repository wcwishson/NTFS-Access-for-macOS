import NTFSAccessCore
import SwiftUI

extension DriveLayout.Volume {
    var statusTitle: String {
        if mounted { return "Mounted" }
        if locked { return "Locked" }
        return nativeMountable ? "Unmounted" : "Unavailable"
    }
    var symbol: String {
        if mounted { return "internaldrive.fill" }
        return locked ? "lock.fill" : "internaldrive"
    }
}

extension DriveLayout.Partition {
    func title(_ t: DashboardStrings) -> String {
        (format ?? t("Unknown format")) + " · " + capacity(t)
    }

    func capacity(_ t: DashboardStrings) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .decimal).locale(t.locale))
    }

    func tint(in layout: DriveLayout) -> Color {
        if managed { return .blue }
        let other = layout.partitions.filter { !$0.managed }
        let colors: [Color] = [.teal, .purple, .orange, .pink, .indigo]
        return colors[(other.firstIndex(where: { $0.id == id }) ?? 0) % colors.count]
    }
}

struct PartitionBar: View {
    let layout: DriveLayout
    var body: some View {
        GeometryReader { proxy in
            let total = layout.partitions.reduce(0.0) { $0 + Double($1.bytes) }
            let gap = min(2, proxy.size.width / CGFloat(layout.partitions.count * 4))
            let available = max(0, proxy.size.width - gap * CGFloat(layout.partitions.count - 1))
            HStack(spacing: gap) {
                ForEach(layout.partitions) { partition in
                    Rectangle().fill(partition.tint(in: layout).gradient)
                        .frame(width: available * CGFloat(Double(partition.bytes) / total))
                }
            }
        }
        .frame(height: 10).clipShape(Capsule()).accessibilityHidden(true)
    }
}

/// Only visibility and navigation here. No per-volume NTFS actions are
/// ever attached to an APFS volume or an unrecognized partition.
struct SiblingPartitionRow: View {
    @ObservedObject var model: DriveDashboard
    let disk: String
    let partition: DriveLayout.Partition
    let tint: Color
    private var t: DashboardStrings { model.words }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(tint).frame(width: 9, height: 9)
                Text(partition.title(t)).font(.headline)
                Spacer(minLength: 4)
                Text(t("Not managed")).font(.callout).foregroundStyle(.secondary)
            }
            if partition.volumes.isEmpty {
                Text(t("Unavailable")).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14, alignment: .leading)],
                          alignment: .leading, spacing: 10) {
                    ForEach(partition.volumes) { volume in
                        Button {
                            model.select(DashboardSelection(disk: disk, volume: nil, sibling: volume.device))
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: volume.symbol)
                                    .foregroundStyle(volume.mounted ? Color.green : Color.secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: volume.name).lineLimit(1).truncationMode(.middle)
                                    Text(t(volume.statusTitle)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(volume.name + ", " + t(volume.statusTitle))
                        .help(volume.name + " · " + volume.device)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct SiblingVolumeDetail: View {
    @ObservedObject var model: DriveDashboard
    let partition: DriveLayout.Partition
    let volume: DriveLayout.Volume
    private var t: DashboardStrings { model.words }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(systemName: volume.symbol).font(.system(size: 36)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: volume.name).font(.title.weight(.semibold)).textSelection(.enabled)
                    Text((partition.format ?? t("Unknown format")) + " · " + t(volume.statusTitle))
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(t("Not managed by NTFS Access")).font(.headline)
                if volume.locked {
                    Text(t("Unlock this volume in Disk Utility.")).foregroundStyle(.secondary)
                } else if volume.nativeReadOnly && !volume.mounted {
                    Text(t("Mount All requests read-only access.")).foregroundStyle(.secondary)
                } else if !volume.nativeMountable && !volume.mounted {
                    Text(t("Mount All skips this volume.")).foregroundStyle(.secondary)
                }
                Button(t("Disk Utility")) { model.openDiskUtility() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(.quinary, in: RoundedRectangle(cornerRadius: 16))
            LabeledContent(t("Partition"), value: partition.device)
            LabeledContent(t("Partition capacity"), value: partition.capacity(t))
            LabeledContent(t("Device"), value: volume.device)
        }
    }
}
