import Darwin
import Foundation
import NTFSAccessCore
import NTFSAccessShared

@MainActor
package final class AppLaunchPreferences {
    package static let shared = AppLaunchPreferences()

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let launchAgentLabel = "com.ntfsaccess.menu"
    private let launchAgentPlistPath = "/Library/LaunchAgents/com.ntfsaccess.menu.plist"
    private let startMinimizedKey = "StartMinimizedAtLogin"

    package init(defaults: UserDefaults = .standard, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.fileManager = fileManager
    }

    package var configuration: AppLaunchConfiguration {
        AppLaunchConfiguration(
            startWithMacEnabled: isStartWithMacEnabled(),
            startMinimized: storedStartMinimized
        )
    }

    package var startMinimized: Bool {
        configuration.startMinimized
    }

    func isStartWithMacEnabled() -> Bool {
        guard fileManager.fileExists(atPath: launchAgentPlistPath) else {
            return false
        }

        guard let output = try? runLaunchctl(["print-disabled", launchAgentDomain]) else {
            return true
        }

        return disabledState(from: output).map { !$0 } ?? true
    }

    package func setStartWithMacEnabled(_ enabled: Bool) throws {
        try apply(configuration.settingStartWithMacEnabled(enabled))
    }

    package func setStartMinimized(_ enabled: Bool) throws {
        try apply(configuration.settingStartMinimized(enabled))
    }

    private var storedStartMinimized: Bool {
        guard defaults.object(forKey: startMinimizedKey) != nil else {
            return true
        }
        return defaults.bool(forKey: startMinimizedKey)
    }

    private func apply(_ desired: AppLaunchConfiguration) throws {
        let current = configuration
        if current.startWithMacEnabled != desired.startWithMacEnabled {
            try setLaunchAgentEnabled(desired.startWithMacEnabled)
        }
        defaults.set(desired.startMinimized, forKey: startMinimizedKey)
    }

    private func setLaunchAgentEnabled(_ enabled: Bool) throws {
        guard fileManager.fileExists(atPath: launchAgentPlistPath) else {
            throw LaunchPreferenceError.launchAgentMissing
        }

        let command = enabled ? "enable" : "disable"
        _ = try runLaunchctl([command, "\(launchAgentDomain)/\(launchAgentLabel)"])
    }

    private var launchAgentDomain: String {
        "gui/\(getuid())"
    }

    private func disabledState(from output: String) -> Bool? {
        let escapedLabel = NSRegularExpression.escapedPattern(for: launchAgentLabel)
        let pattern = "\"\(escapedLabel)\"\\s*=>\\s*(true|false|enabled|disabled)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        guard let match = regex.firstMatch(in: output, range: range),
              match.numberOfRanges == 2,
              let valueRange = Range(match.range(at: 1), in: output) else {
            return nil
        }

        switch output[valueRange] {
        case "true", "disabled":
            return true
        case "false", "enabled":
            return false
        default:
            return nil
        }
    }

    private func runLaunchctl(_ arguments: [String]) throws -> String {
        let result = try Shell.run("/bin/launchctl", arguments, timeout: 8)
        guard result.status == 0 else {
            throw LaunchPreferenceError.launchctlFailed(
                arguments: arguments,
                stderr: result.stderr,
                stdout: result.stdout
            )
        }
        return result.stdout
    }
}

private enum LaunchPreferenceError: LocalizedError {
    case launchAgentMissing
    case launchctlFailed(arguments: [String], stderr: String, stdout: String)

    var errorDescription: String? {
        switch self {
        case .launchAgentMissing:
            return "The NTFS Access login item is not installed. Reinstall NTFS Access, then try again."
        case .launchctlFailed(let arguments, let stderr, let stdout):
            let detail = stderr.isEmpty ? stdout : stderr
            let trimmedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedDetail.isEmpty else {
                return "launchctl \(arguments.joined(separator: " ")) failed."
            }
            return "launchctl \(arguments.joined(separator: " ")) failed: \(trimmedDetail)"
        }
    }
}
