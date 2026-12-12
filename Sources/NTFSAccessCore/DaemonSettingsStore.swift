import Foundation

public final class DaemonSettingsStore {
    private struct PersistedSettings: Codable {
        var notificationsEnabled: Bool?
        var durabilityMode: MountDurabilityMode?
    }

    private let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(
        fileURL: URL = URL(fileURLWithPath: NTFSAccessPaths.daemonSettingsPath),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public func load() -> DaemonSettings {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked()
    }

    public func save(_ settings: DaemonSettings) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveUnlocked(settings)
    }

    @discardableResult
    public func update(_ body: (inout DaemonSettings) -> Void) throws -> DaemonSettings {
        lock.lock()
        defer { lock.unlock() }

        var settings = loadUnlocked()
        body(&settings)
        try saveUnlocked(settings)
        return settings
    }

    private func loadUnlocked() -> DaemonSettings {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return DaemonSettings()
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let persisted = try PropertyListDecoder().decode(PersistedSettings.self, from: data)
            return DaemonSettings(
                notificationsEnabled: persisted.notificationsEnabled ?? true,
                durabilityMode: persisted.durabilityMode ?? MountDurabilityMode.defaultMode
            )
        } catch {
            Log.warning("Unable to load daemon settings from \(fileURL.path): \(error.localizedDescription)")
            return DaemonSettings()
        }
    }

    private func saveUnlocked(_ settings: DaemonSettings) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )

        let data = try PropertyListEncoder().encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }
}
