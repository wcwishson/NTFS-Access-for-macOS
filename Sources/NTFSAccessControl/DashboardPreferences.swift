import Foundation
import NTFSAccessShared
import NTFSAccessCore

package struct DashboardPreferences: Encodable {
    package static let domain = "com.ntfsaccess.menu"
    package static let changed = Notification.Name("com.ntfsaccess.menu.preferencesChanged")
    package static let languages = ["system", "en", "zh", "ar", "fr", "ru", "es"]
    package static let themes = ["system", "light", "dark"]
    package let startWithMac: Bool
    package let startMinimized: Bool
    package let language: String
    package let appearance: String
    package let showTips: Bool
    package let automaticUpdates: Bool

    package init(defaults: UserDefaults, launch: AppLaunchConfiguration) {
        startWithMac = launch.startWithMacEnabled
        startMinimized = launch.startMinimized
        language = defaults.string(forKey: "DashboardLanguage") ?? "system"
        appearance = defaults.string(forKey: "Appearance") ?? "system"
        showTips = defaults.object(forKey: "ShowTips") as? Bool ?? true
        automaticUpdates = defaults.object(forKey: "AutomaticUpdateChecks") as? Bool ?? true
    }

    @MainActor
    package static func set(_ key: String, _ value: String, defaults: UserDefaults,
                            launch: AppLaunchPreferences) throws {
        func flag() throws -> Bool {
            guard value == "on" || value == "off" else { throw AppError(message: "Expected on or off.") }
            return value == "on"
        }
        switch key {
        case "start-with-mac": try launch.setStartWithMacEnabled(flag())
        case "start-minimized": try launch.setStartMinimized(flag())
        case "language" where languages.contains(value): defaults.set(value, forKey: "DashboardLanguage")
        case "appearance" where themes.contains(value): defaults.set(value, forKey: "Appearance")
        case "tips": defaults.set(try flag(), forKey: "ShowTips")
        case "auto-updates": defaults.set(try flag(), forKey: "AutomaticUpdateChecks")
        default: throw AppError(message: "Unknown setting or unsupported value. See ntfsaccessctl help.")
        }
    }
}

/// Deliberately allow only aggregate counters and enum values. No paths,
/// error strings, volume labels, identifiers, file names or user information.
package struct ProblemReport: Encodable {
    package let version: String
    package let macOS: String
    package let health: String
    package let operation: String
    package let mounted: Int
    package let total: Int
    package let states: [String: Int]

    package init(health: ServiceHealth, operation: ServiceOperationRaw,
                 volumes: [VolumePresentationStateRaw], mounted: Int) {
        version = ReleaseCheck.current
        let os = ProcessInfo.processInfo.operatingSystemVersion
        macOS = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        self.health = health.rawValue
        self.operation = operation.rawValue
        self.mounted = mounted
        total = volumes.count
        states = Dictionary(grouping: volumes, by: \.rawValue).mapValues(\.count)
    }

    package var text: String {
        (["NTFS Access \(version)", "macOS \(macOS)", "Service \(health) (\(operation))", "Mounted \(mounted)/\(total)"]
            + states.keys.sorted().map { "\($0) \(states[$0, default: 0])" }).joined(separator: "\n")
    }
}
