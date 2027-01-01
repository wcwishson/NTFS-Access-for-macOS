import AppKit
import Darwin
import Foundation
import NTFSAccessCore
import NTFSAccessShared
import Security

/// Only runs in the interactive user's process. The system app is the fallback
/// on every launch. A dashboard update never writes into /Library or /Applications.
package enum DashboardInstallation {
    private static let base = URL(fileURLWithPath: NTFSAccessPaths.appBundlePath)
    private static let runtime = URL(fileURLWithPath: NTFSAccessPaths.privilegedRuntimePath)

    private static func info(_ bundle: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    package static var edition: String? { info(runtime)?["NTFSAccessEdition"] as? String }
    package static var engineVersion: String? { info(runtime)?["CFBundleShortVersionString"] as? String }
    package static var engineID: String? {
        guard let values = info(runtime), values["NTFSAccessEdition"] as? String == "Full",
              let id = values["NTFSAccessEngineID"] as? String, DashboardRelease.validDigest(id),
              info(base)?["NTFSAccessEngineID"] as? String == id else { return nil }
        return id
    }

    package static var dashboardHash: String? {
        guard edition == "Full", getuid() != 0 else { return nil }
        return (activeCopy()?.release.cdhash ?? (info(runtime)?["NTFSAccessDashboardHash"] as? Data))?.base64EncodedString()
    }

    package static var installedVersion: String? {
        if getuid() != 0, let updated = activeCopy() { return updated.release.version }
        return engineVersion
    }

    static func validate(_ app: URL, against release: DashboardRelease) throws {
        guard let plist = info(app),
              plist["CFBundleIdentifier"] as? String == "com.ntfsaccess.menu",
              plist["CFBundleExecutable"] as? String == "NTFSMenuApp",
              plist["CFBundleShortVersionString"] as? String == release.version,
              plist["CFBundleVersion"] as? String == release.version,
              plist["NTFSAccessEngineID"] as? String == release.engine
        else { throw UpdateError.signature }
        var code: SecStaticCode?
        var details: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &details) == errSecSuccess, let details,
              (details as NSDictionary)[kSecCodeInfoUnique] as? Data == release.cdhash
        else { throw UpdateError.signature }
    }

    static func activeCopy() -> (app: URL, release: DashboardRelease)? {
        guard getuid() == geteuid(), let dir = DashboardRelease.directory(for: getuid()),
              let release = DashboardRelease.active(for: getuid()), let id = engineID, let baseVersion = engineVersion,
              release.supports(engine: id, minimum: baseVersion) else { return nil }
        let app = dir.appendingPathComponent(DashboardRelease.app)
        guard (try? validate(app, against: release)) != nil else { return nil }
        return (app, release)
    }

    package static var activeCopyIsUnavailable: Bool { activeCopy() == nil }

    package static var appPaths: Set<String> {
        var paths = Set([base.path])
        if let dir = DashboardRelease.directory(for: getuid()) {
            paths.insert(dir.appendingPathComponent(DashboardRelease.app).path)
        }
        return paths
    }

    package static func startUpdatedCopyIfPresent() {
        guard Bundle.main.bundlePath == base.path, let update = activeCopy() else { return }
        let path = update.app.appendingPathComponent("Contents/MacOS/NTFSMenuApp").path
        // Retain launchd's job, arguments, preferences and Start Minimized state.
        path.withCString { name in
            var arguments = [UnsafeMutablePointer(mutating: name), nil]
            _ = execv(name, &arguments)
        }
        // If the OS refuses launch, continue with the factory dashboard.
    }

    static func stage(_ bytes: Data, ticket: Data, release: DashboardRelease, in directory: URL) throws {
        guard getuid() != 0, getuid() == geteuid(), release.matches(bytes) else { throw UpdateError.signature }
        let archive = directory.appendingPathComponent("download.zip")
        try bytes.write(to: archive, options: .withoutOverwriting)
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        tool.arguments = ["-x", "-k", "--noextattr", archive.path, directory.path]
        try tool.run()
        tool.waitUntilExit()
        guard tool.terminationStatus == 0 else { throw UpdateError.installation }
        try FileManager.default.removeItem(at: archive)
        guard try FileManager.default.contentsOfDirectory(atPath: directory.path) == [DashboardRelease.app]
        else { throw UpdateError.signature }
        try validate(directory.appendingPathComponent(DashboardRelease.app), against: release)
        try ticket.write(to: directory.appendingPathComponent(DashboardRelease.ticket), options: .withoutOverwriting)
    }

    static func swap(_ staged: URL, _ destination: URL, replacing: Bool) throws {
        let flags = UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(staged.path, destination.path, flags) == 0 else { throw UpdateError.installation }
    }

    package static func install(ticket: Data, archive: Data, expected: String) async throws {
        guard getuid() != 0, getuid() == geteuid(), let id = engineID,
              let release = DashboardRelease.verified(ticket), release.version == expected,
              let current = installedVersion, release.supports(engine: id, minimum: current),
              let dir = DashboardRelease.directory(for: getuid()) else { throw UpdateError.signature }
        guard try XPCClient().getServiceStateSync(timeout: 4).operation == .idle else { throw UpdateError.busy }
        let manager = FileManager.default
        let parent = dir.deletingLastPathComponent()
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try manager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: attributes)
        let fd = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw UpdateError.installation }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw UpdateError.busy }
        let stageURL = parent.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: stageURL, withIntermediateDirectories: false, attributes: attributes)
        var preserveBackup = false
        defer { if !preserveBackup { try? manager.removeItem(at: stageURL) } }
        try stage(archive, ticket: ticket, release: release, in: stageURL)
        try Task.checkCancellation()
        guard engineID == id, let latest = installedVersion, release.supports(engine: id, minimum: latest)
        else { throw UpdateError.signature }
        let replace = manager.fileExists(atPath: dir.path)
        if replace {
            // Never discard an unrelated directory at the destination.
            let contents = try manager.contentsOfDirectory(atPath: dir.path)
            guard Set(contents).subtracting([".DS_Store"]) == [DashboardRelease.app, DashboardRelease.ticket],
                  DashboardRelease.active(for: getuid()) != nil else { throw UpdateError.installation }
        }
        let oldPIDs = await runningDashboardPIDs()
        try swap(stageURL, dir, replacing: replace)
        do {
            guard activeCopy()?.release == release else { throw UpdateError.signature }
            try await restart(app: dir.appendingPathComponent(DashboardRelease.app), oldPIDs: oldPIDs)
        } catch {
            // If the filesystem itself refuses rollback, retain the backup.
            preserveBackup = replace
            if replace { try swap(stageURL, dir, replacing: true) }
            else { try swap(dir, stageURL, replacing: false) }
            preserveBackup = false
            throw error
        }
        if replace { try? manager.removeItem(at: stageURL) }
        if Bundle.main.bundleIdentifier == DashboardPreferences.domain {
            await MainActor.run { NSApplication.shared.terminate(nil) }
        }
    }

    @MainActor private static func runningDashboardPIDs() -> [pid_t] {
        NSRunningApplication.runningApplications(withBundleIdentifier: DashboardPreferences.domain)
            .filter { $0.bundleURL.map { appPaths.contains($0.path) } == true }
            .map(\.processIdentifier)
    }

    @MainActor private static func restart(app: URL, oldPIDs: [pid_t]) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.arguments = ["--dashboard-restart"]
        let new = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        guard !oldPIDs.contains(new.processIdentifier) else { throw UpdateError.installation }
        // The new dashboard checks the engine connection before starting AppKit.
        // Leave the old UI running until that check and launch have succeeded.
        for _ in 0..<120 where !new.isFinishedLaunching && !new.isTerminated {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard new.isFinishedLaunching, !new.isTerminated, new.bundleURL?.path == app.path else {
            new.terminate()
            throw UpdateError.installation
        }
        for old in NSRunningApplication.runningApplications(withBundleIdentifier: DashboardPreferences.domain)
            where old.processIdentifier != getpid() && oldPIDs.contains(old.processIdentifier) {
            old.terminate()
        }
    }
}
