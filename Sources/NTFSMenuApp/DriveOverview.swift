import Foundation
import NTFSAccessCore
import SwiftUI

struct DriveOverview<Volumes: View>: View {
    let t: DashboardStrings
    let info: DriveInfo?
    let reading: Bool
    let storage: DriveStorage?
    @ViewBuilder let volumes: () -> Volumes

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(t("Drive Health")).font(.headline)
                    Spacer()
                    if reading {
                        ProgressView().controlSize(.small).accessibilityLabel(t("Reading drive information…"))
                    } else if let info {
                        Text(t("Last checked") + "  " + info.checkedAt.formatted(date: .omitted, time: .standard))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let info {
                    health(info.health)
                } else {
                    Text(t(reading ? "Reading drive information…" : "SMART status is unavailable for this connection."))
                        .foregroundStyle(.secondary).frame(minHeight: 66)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 32) {
                    hardware.frame(minWidth: 274, maxWidth: .infinity, alignment: .leading)
                    connection.frame(minWidth: 252, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 20) {
                    hardware
                    connection
                }
            }
            volumes()
            if let health = info?.health { counters(health) }
        }
        .accessibilityIdentifier("drive-overview")
    }

    @ViewBuilder private func health(_ data: DriveInfo.Health) -> some View {
        let attention = !data.warnings.isEmpty
        HStack(alignment: .top, spacing: 8) {
            metric("SMART", data.status.map { t($0) },
                   color: attention ? .orange : data.status == "Verified" ? .green : .secondary)
            metric("Temperature", data.temperatureCelsius.map { "\(Int($0.rounded())) °C" })
            metric("Est. life left", data.enduranceRemainingPercent.map { "\($0)%" })
        }
        if attention {
            Label(t("Check the drive and back up important files."), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else if data.status == nil {
            Text(t("SMART status is unavailable for this connection."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func counters(_ data: DriveInfo.Health) -> some View {
        if data.powerOnHours != nil || data.powerCycles != nil || data.unsafeShutdowns != nil ||
            data.mediaErrors != nil || data.bytesRead != nil || data.bytesWritten != nil || data.availableSparePercent != nil {
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                heading("Lifetime statistics", "clock")
                item("Available spare", data.availableSparePercent.map { "\($0)%" })
                item("Power-on hours", number(data.powerOnHours))
                item("Power cycles", number(data.powerCycles))
                item("Unsafe shutdowns", number(data.unsafeShutdowns))
                item("Media errors", number(data.mediaErrors))
                item("Lifetime reads", capacity(data.bytesRead))
                item("Lifetime writes", capacity(data.bytesWritten))
            }
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Connection", "cable.connector")
            let data = info?.hardware
            item("Interface", data.flatMap(interface) ?? storage?.connection ?? t("Unavailable"))
            if (data?.connection ?? storage?.connection) == "USB" {
                item("Link speed", data.flatMap(linkSpeed) ?? t("Unavailable"))
            }
            item("Transfer protocol", data?.transferProtocol)
            item("Enclosure", data?.enclosure)
        }
    }

    private func interface(_ data: DriveInfo.Hardware) -> String? {
        data.usbVersion.map { "USB " + $0 } ?? data.connection
    }

    private func linkSpeed(_ data: DriveInfo.Hardware) -> String? {
        guard let speed = data.linkSpeedBitsPerSecond else { return nil }
        let gigabits = speed >= 1_000_000_000
        let value = Double(speed) / (gigabits ? 1_000_000_000 : 1_000_000)
        return value.formatted(.number.precision(.fractionLength(0...3)).locale(t.locale)) +
            (gigabits ? " Gb/s" : " Mb/s")
    }

    private var hardware: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Hardware", "internaldrive")
            item("Model", info?.hardware.model ?? t("Unavailable"))
            item("Drive type", info?.hardware.nvme == true ? "NVMe SSD" : info?.solidState.map { $0 ? "SSD" : "HDD" })
            item("Firmware", info?.hardware.firmware ?? t("Unavailable"))
            item("Sector size", info?.sectorBytes.map { "\($0) B" })
            if let map = storage?.partitionMap {
                item("Partition map", ["GUID_partition_scheme": "GUID (GPT)", "FDisk_partition_scheme": "MBR",
                                       "Apple_partition_scheme": "APM"][map] ?? map)
            }
        }
    }

    private func heading(_ key: String, _ icon: String) -> some View {
        Label(t(key), systemImage: icon).font(.headline).labelStyle(.titleAndIcon)
    }

    private func metric(_ key: String, _ value: String?, color: Color = .primary) -> some View {
        VStack(spacing: 5) {
            Text(value ?? t("Unavailable")).font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(value == nil ? Color.secondary : color)
                .lineLimit(1).minimumScaleFactor(0.72)
            Text(t(key)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .padding(.horizontal, 5).padding(.vertical, 7)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder private func item(_ key: String, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(t(key)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                Text(verbatim: value).monospacedDigit().multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    private func number(_ value: UInt64?) -> String? {
        value?.formatted(.number.locale(t.locale))
    }

    private func capacity(_ value: UInt64?) -> String? {
        value.map { Int64(clamping: $0).formatted(.byteCount(style: .decimal).locale(t.locale)) }
    }
}
