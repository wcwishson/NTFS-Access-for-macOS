import CNVMeInfo
import Foundation
import IOKit
import IOKit.storage
import NTFSAccessShared

/// Snapshot for the selected physical drive or an explicit CLI request.
/// Never collect controller data in the mount service or problem report.
package struct DriveInfo: Encodable, Sendable {
    package let disk: String
    package let device: String
    package let checkedAt: Date
    package let hardware: Hardware
    package let health: Health
    package let sectorBytes: UInt64?
    package let allocationUnitBytes: UInt64?
    package let capacityBytes: UInt64?
    package let solidState: Bool?

    package struct Hardware: Encodable, Sendable {
        package var connection: String?
        package var enclosure: String?
        package var model: String?
        package var firmware: String?
        package var usbVersion: String?
        package var linkSpeedBitsPerSecond: UInt64?
        package var transferProtocol: String?
        package var nvme: Bool?
    }

    package struct Health: Encodable, Sendable {
        package let status: String?
        package let temperatureCelsius: Double?
        package let enduranceUsedPercent: UInt64?
        package let enduranceRemainingPercent: UInt64?
        package let availableSparePercent: UInt64?
        package let powerOnHours: UInt64?
        package let powerCycles: UInt64?
        package let unsafeShutdowns: UInt64?
        package let mediaErrors: UInt64?
        package let bytesRead: UInt64?
        package let bytesWritten: UInt64?
        package let warnings: [String]

        init(_ info: [String: Any]) {
            let reported = info["SMARTStatus"] as? String
            status = ["Verified", "Failing"].contains(reported) ? reported : nil
            // macOS marks these device-specific keys as optional. Only decode
            // recognizable NVMe fields. Missing values must not look like zero.
            let log = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:]
            func counter(_ key: String) -> UInt64? {
                // NVMe counters have two 64-bit words. Don't silently truncate.
                guard number(log[key + "_1"]) == 0 else { return nil }
                return number(log[key + "_0"])
            }
            func bytes(_ key: String) -> UInt64? {
                guard let units = counter(key) else { return nil }
                let (value, overflow) = units.multipliedReportingOverflow(by: 512_000)
                return overflow ? nil : value
            }
            let hasNVMeFields = log["PERCENTAGE_USED"] != nil || log["DATA_UNITS_READ_0"] != nil
            if hasNVMeFields, let kelvin = number(log["TEMPERATURE"]), (173...473).contains(kelvin) {
                temperatureCelsius = (Double(kelvin * 100) - 27315) / 100
            } else { temperatureCelsius = nil }
            let used = number(log["PERCENTAGE_USED"]).flatMap { $0 <= 255 ? $0 : nil }
            enduranceUsedPercent = used
            enduranceRemainingPercent = used.map { 100 - min(100, $0) }
            availableSparePercent = number(log["AVAILABLE_SPARE"]).flatMap { $0 <= 100 ? $0 : nil }
            powerOnHours = counter("POWER_ON_HOURS")
            powerCycles = counter("POWER_CYCLES")
            unsafeShutdowns = counter("UNSAFE_SHUTDOWNS")
            mediaErrors = counter("MEDIA_ERRORS")
            bytesRead = bytes("DATA_UNITS_READ")
            bytesWritten = bytes("DATA_UNITS_WRITTEN")
            var issues = [String]()
            if status == "Failing" { issues.append("smart_failing") }
            if let mediaErrors, mediaErrors > 0 { issues.append("media_errors") }
            if enduranceRemainingPercent == 0 { issues.append("endurance_exhausted") }
            if let spare = availableSparePercent {
                let threshold = number(log["AVAILABLE_SPARE_THRESHOLD"]).flatMap { $0 <= 100 ? $0 : nil }
                if spare == 0 || spare < (threshold ?? 0) { issues.append("low_spare") }
            }
            warnings = issues
        }
    }

    private static func number(_ value: Any?) -> UInt64? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return UInt64(n.stringValue)
    }

    // bcdUSB is the device's advertised USB specification. Only UsbLinkSpeed
    // describes this particular connection. Do not derive either from the other.
    static func usbVersion(_ raw: UInt64?) -> String? {
        guard let raw, (0x0100...0x9999).contains(raw),
              let digits = Int(String(raw, radix: 16)) else { return nil }
        let suffix = digits % 10 == 0 ? "" : String(digits % 10)
        return "\(digits / 100).\((digits / 10) % 10)\(suffix)"
    }

    package static func read(device: String, parent: String, expected: DriveStorage.Attachment? = nil) throws -> Self {
        let unavailable = AppError(message: "Drive changed or unavailable. Refresh the dashboard and try again.")
        guard device.range(of: #"^disk[0-9]+s[0-9]+\z"#, options: .regularExpression) != nil,
              PhysicalDriveIdentity.wholeDiskBSDName(from: device) == parent,
              let registry = try? FormatTargetRegistry.read(name: device),
              expected == nil || expected == DriveStorage.Attachment(diskID: registry.wholeID, partitionID: registry.partitionID),
              registry.whole["BSD Name"] as? String == parent,
              registry.whole["Whole"] as? Bool == true,
              registry.partition["BSD Name"] as? String == device,
              registry.transport["Physical Interconnect Location"] as? String == "External",
              let bus = registry.transport["Physical Interconnect"] as? String, !bus.isEmpty,
              bus != "Virtual Interface", registry.transport["Virtual Interface Location Path"] == nil,
              let hardware = hardware(parent: parent, expectedID: registry.wholeID, bus: bus)
        else { throw unavailable }

        // Read the partition's allocation size and the drive's SMART summary
        // together. The model and USB information survive an unsupported query.
        let partition = diskInfo(device, parent: parent)
        let info = partition["SMARTStatus"] == nil ? diskInfo(parent, parent: parent) : partition
        guard let current = try? FormatTargetRegistry.read(name: device),
              current.wholeID == registry.wholeID, current.partitionID == registry.partitionID else {
            throw unavailable
        }
        return Self(disk: parent, device: device, checkedAt: Date(), hardware: hardware, health: Health(info),
                    sectorBytes: number(info["DeviceBlockSize"]) ?? number(registry.whole["Preferred Block Size"]),
                    allocationUnitBytes: number(partition["VolumeAllocationBlockSize"]),
                    capacityBytes: number(registry.whole["Size"]), solidState: info["SolidState"] as? Bool)
    }

    private static func diskInfo(_ name: String, parent: String) -> [String: Any] {
        guard let result = try? Shell.run("/usr/sbin/diskutil", ["info", "-plist", "/dev/" + name], timeout: 5),
              result.status == 0,
              let info = try? PropertyListSerialization.propertyList(from: Data(result.stdout.utf8),
                                                                      format: nil) as? [String: Any],
              info["DeviceIdentifier"] as? String == name, info["Internal"] as? Bool == false,
              name == parent || info["ParentWholeDisk"] as? String == parent else { return [:] }
        return info
    }

    private static func hardware(parent: String, expectedID: UInt64, bus: String) -> Hardware? {
        guard let match = IOBSDNameMatching(kIOMainPortDefault, 0, parent) else { return nil }
        var node = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard node != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(node) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(node, &id) == KERN_SUCCESS, id == expectedID else { return nil }
        var result = Hardware(connection: bus)
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        // Stay on the selected device's ancestor chain and stop before any
        // upstream hub, whose capabilities may differ from the enclosure's.
        for _ in 0..<24 {
            var next: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &next) == KERN_SUCCESS else { break }
            IOObjectRelease(node)
            node = next
            if IOObjectConformsTo(node, "IOBlockStorageDevice") != 0 {
                if property("NVMe SMART Capable") as? Bool == true {
                    result.nvme = true
                    var identity = NTFSReadNVMeIdentity(node)
                    result.model = withUnsafeBytes(of: &identity.model) { text(String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)) }
                    result.firmware = withUnsafeBytes(of: &identity.firmware) { text(String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)) }
                }
                if bus != "USB" {
                    let device = property("Device Characteristics") as? [String: Any]
                    result.model = result.model ?? text(device?["Product Name"] as? String)
                    result.firmware = result.firmware ?? text(device?["Product Revision Level"] as? String)
                    break
                }
            }
            if IOObjectConformsTo(node, "IOUSBMassStorageUASDriver") != 0 { result.transferProtocol = "UASP" }
            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                result.enclosure = text(property("USB Product Name") as? String)
                result.usbVersion = usbVersion(number(property("bcdUSB")))
                result.linkSpeedBitsPerSecond = number(property("UsbLinkSpeed")).flatMap { $0 > 0 ? $0 : nil }
                break
            }
        }
        return result
    }

    private static func text(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return String(value.prefix(128))
    }
}
