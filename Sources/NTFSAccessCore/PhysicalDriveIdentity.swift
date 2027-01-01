import CryptoKit
import Darwin
import Foundation
import IOKit
import IOKit.storage

package enum PhysicalDriveIdentity {
    static func attachmentIdentity(for bsdName: String) -> String? {
        guard let normalizedBSDName = wholeDiskBSDName(from: bsdName) else {
            return nil
        }
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, normalizedBSDName) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        var registryEntryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &registryEntryID) == KERN_SUCCESS,
              registryEntryID != 0 else {
            return nil
        }
        return String(format: "ioregistry-%016llx", registryEntryID)
    }

    static func attachmentIdentity(forDeviceNumber deviceNumber: dev_t) -> String? {
        attachmentIdentity(forDeviceNumber: deviceNumber, deviceType: mode_t(S_IFBLK))
    }

    static func attachmentIdentity(forDeviceNumber deviceNumber: dev_t, deviceType: mode_t) -> String? {
        guard deviceType == mode_t(S_IFBLK) || deviceType == mode_t(S_IFCHR) else {
            return nil
        }
        var name = [CChar](repeating: 0, count: 128)
        guard let resolved = devname_r(
            deviceNumber,
            deviceType,
            &name,
            Int32(name.count)
        ) else {
            return nil
        }
        return attachmentIdentity(for: String(cString: resolved))
    }

    static func resolve(bsdName: String, metadata: [String: Any]) -> String? {
        let normalizedBSDName = bsdName.hasPrefix("/dev/")
            ? String(bsdName.dropFirst("/dev/".count))
            : bsdName

        if let serial = registrySerialNumber(for: normalizedBSDName) {
            let characteristics = registryDictionary(
                for: normalizedBSDName,
                key: "Device Characteristics"
            )
            let vendor = normalizedString(characteristics?["Vendor Name"])
            let product = normalizedString(characteristics?["Product Name"])
            let registryLocation = registryLocationPath(for: normalizedBSDName)
                ?? normalizedString(metadata["DeviceTreePath"])
            return serialDerivedIdentity(
                serial: serial,
                vendor: vendor,
                product: product,
                registryLocation: registryLocation
            )
        }

        guard let deviceTreePath = normalizedString(metadata["DeviceTreePath"]) else {
            return nil
        }
        let busProtocol = normalizedString(metadata["BusProtocol"] ?? metadata["Protocol"])

        let characteristics = registryDictionary(
            for: normalizedBSDName,
            key: "Device Characteristics"
        )
        let vendor = normalizedString(characteristics?["Vendor Name"])
        let product = normalizedString(characteristics?["Product Name"])
        let registrySize = registryNumber(for: normalizedBSDName, key: "Size")
        let components = [
            deviceTreePath,
            busProtocol,
            vendor,
            product,
            registrySize.map(String.init)
        ].compactMap { $0 }
        return "path-\(digest(components))"
    }

    static func serialDerivedIdentity(
        serial: String,
        vendor: String?,
        product: String?,
        registryLocation: String?
    ) -> String {
        let components = [
            "serial=\(serial)",
            vendor.map { "vendor=\($0)" },
            product.map { "product=\($0)" },
            registryLocation.map { "location=\($0)" }
        ].compactMap { $0 }
        return "serial-\(digest(components))"
    }

    private static func registrySerialNumber(for bsdName: String) -> String? {
        let directKeys = [
            "USB Serial Number",
            "kUSBSerialNumberString",
            "Serial Number",
            "SerialNumber"
        ]
        for key in directKeys {
            if let value = registryValue(for: bsdName, key: key),
               let serial = normalizedString(value),
               serial.range(of: #"[^0]"#, options: .regularExpression) != nil {
                return serial
            }
        }

        if let characteristics = registryDictionary(for: bsdName, key: "Device Characteristics") {
            for key in ["Serial Number", "SerialNumber"] {
                if let serial = normalizedString(characteristics[key]),
                   serial.range(of: #"[^0]"#, options: .regularExpression) != nil {
                    return serial
                }
            }
        }
        return nil
    }

    package static func wholeDiskBSDName(from raw: String) -> String? {
        var normalized = raw.hasPrefix("/dev/")
            ? String(raw.dropFirst("/dev/".count))
            : raw
        if normalized.hasPrefix("rdisk") {
            normalized = "disk" + normalized.dropFirst("rdisk".count)
        }
        guard normalized.range(
            of: #"^disk[0-9]+(?:s[0-9]+)?$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        if let slice = normalized.range(of: #"s[0-9]+$"#, options: .regularExpression) {
            normalized.removeSubrange(slice)
        }
        return normalized
    }

    private static func registryDictionary(for bsdName: String, key: String) -> [String: Any]? {
        registryValue(for: bsdName, key: key) as? [String: Any]
    }

    private static func registryNumber(for bsdName: String, key: String) -> Int64? {
        (registryValue(for: bsdName, key: key) as? NSNumber)?.int64Value
    }

    private static func registryLocationPath(for bsdName: String) -> String? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        var parent = io_registry_entry_t(IO_OBJECT_NULL)
        let locationEntry: io_registry_entry_t
        if IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS {
            locationEntry = parent
        } else {
            locationEntry = service
        }
        defer {
            if parent != IO_OBJECT_NULL {
                IOObjectRelease(parent)
            }
        }

        var path = [CChar](repeating: 0, count: 4_096)
        let pathStatus = path.withUnsafeMutableBufferPointer { buffer in
            IORegistryEntryGetPath(locationEntry, kIOServicePlane, buffer.baseAddress!)
        }
        guard pathStatus == KERN_SUCCESS else {
            return nil
        }
        let bytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return normalizedString(String(decoding: bytes, as: UTF8.self))
    }

    private static func registryValue(for bsdName: String, key: String) -> Any? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        return IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            key as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
        )
    }

    private static func normalizedString(_ value: Any?) -> String? {
        let raw: String?
        switch value {
        case let string as String:
            raw = string
        case let data as Data:
            raw = String(data: data, encoding: .utf8)
        default:
            raw = nil
        }
        guard let raw else {
            return nil
        }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    private static func digest(_ components: [String]) -> String {
        let canonical = components
            .map { $0.precomposedStringWithCanonicalMapping }
            .joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(canonical.utf8))
            .prefix(20)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
