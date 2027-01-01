import AppKit
import Darwin
import Foundation
import NTFSAccessCore
import NTFSAccessShared

package enum UpdateInstallation {
    static func checkIdle(operation: ServiceOperationRaw, mounted: Bool, filesystems: [String]) throws {
        guard !mounted, !filesystems.contains(where: { ["ntfs", "ntfsaccess", "macfuse", "osxfuse"].contains($0) })
        else { throw UpdateError.mounted }
        guard operation == .idle else { throw UpdateError.busy }
    }

    static func preflight() throws {
        // Refuse even if the dashboard has not received a recent mount yet.
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { throw UpdateError.busy }
        var mounts = Array(repeating: statfs(), count: Int(count) + 16)
        let bytes = Int32(mounts.count * MemoryLayout<statfs>.stride)
        let n = mounts.withUnsafeMutableBufferPointer { getfsstat($0.baseAddress, bytes, MNT_NOWAIT) }
        guard n > 0, n < mounts.count else { throw UpdateError.busy }
        let filesystems = mounts.prefix(Int(n)).map { entry in
            var type = entry.f_fstypename
            return withUnsafeBytes(of: &type) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        guard let state = try? XPCClient().getDashboardStateSync(timeout: 4) else { throw UpdateError.busy }
        try checkIdle(operation: state.serviceState.operation,
                      mounted: state.volumeStates.contains { $0.mode != .unmounted }, filesystems: filesystems)
    }

    private static func handoff(_ id: UUID) -> URL {
        URL(fileURLWithPath: "/private/tmp/com.ntfsaccess.update." + id.uuidString)
    }

    package static func install(version: String) async throws {
        guard getuid() != 0, let update = await SignedUpdate.cached(), update.version == version
        else { throw UpdateError.signature }
        guard DashboardInstallation.edition == "Full" else { throw UpdateError.installation }
        if let dashboard = update.dashboard {
            let manifest = try UpdateManifest.decode(update.metadata, installed: ReleaseCheck.current)
            guard let ticket = manifest.dashboard else { throw UpdateError.signature }
            try await DashboardInstallation.install(ticket: ticket, archive: update.packageBytes,
                                                    expected: dashboard.version)
            return
        }
        try preflight()
        let id = UUID()
        let file = handoff(id)
        let fd = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw UpdateError.installation }
        defer { try? FileManager.default.removeItem(at: file) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try output.write(contentsOf: update.envelope)
        try output.close()
        try Task.checkCancellation()
        let response: OperationResultDTO
        do {
            response = try UpdateAuthorization.withApproval { approval in
                try XPCClient().installSignedUpdate(id, version: update.version, approval: approval)
            }
        } catch UpdateAuthorization.Failure.cancelled {
            throw UpdateError.cancelled
        } catch is UpdateAuthorization.Failure {
            throw UpdateError.installation
        } catch {
            // Installer replaces both the service and the UI. A disconnected
            // service alone is not proof of a successful update.
            for _ in 0..<90 {
                try await Task.sleep(for: .seconds(1))
                if try installedVersion() == version,
                   (try? XPCClient().getServiceStateSync(timeout: 1)) != nil { return }
            }
            throw UpdateError.installation
        }
        if response.success { return }
        switch response.message {
        case "20": throw UpdateError.mounted
        case "21": throw UpdateError.busy
        case "22": throw UpdateError.signature
        case "23":
            // Some macOS configurations reserve filesystem bundle changes
            // for Apple's Installer. Never loosen protections or open GitHub.
            try preflight()
            try await openInstaller(update)
            throw UpdateError.systemInstaller
        default: throw UpdateError.installation
        }
    }

    @MainActor private static func openInstaller(_ update: SignedUpdate) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let package = folder.appendingPathComponent("NTFSAccess-installer.pkg")
        try update.packageBytes.write(to: package, options: .withoutOverwriting)
        let app = URL(fileURLWithPath: "/System/Library/CoreServices/Installer.app")
        let configuration = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.open([package], withApplicationAt: app, configuration: configuration)
    }

    private static func installedVersion() throws -> String {
        let path = NTFSAccessPaths.privilegedRuntimePath + "/Contents/Info.plist"
        let contents = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let info = try PropertyListSerialization.propertyList(from: contents, format: nil) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String else { throw UpdateError.installation }
        return version
    }

    // This entry point holds no privilege by itself. Only the installed CLI,
    // launched with macOS authorization, can apply a release.
    package static func apply(_ arguments: [String]) throws {
        guard getuid() == 0, geteuid() == 0, arguments.count == 3,
              let owner = uid_t(arguments[0]), owner != 0, let id = UUID(uuidString: arguments[1]),
              Bundle.main.executablePath == NTFSAccessPaths.privilegedRuntimeCLIExecutablePath
        else { throw UpdateError.installation }
        let lock = Darwin.open("/Library/NTFSAccess", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard lock >= 0 else { throw UpdateError.installation }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw UpdateError.busy }
        let installed = try installedVersion()
        guard DashboardInstallation.edition == "Full", installed == ReleaseCheck.current else { throw UpdateError.installation }
        let input = handoff(id)
        let update = try SignedUpdate(envelope: SignedUpdate.read(input, owner: owner),
                                      installed: installed, expected: arguments[2])
        try preflight()
        // Mirror the package's permission check, before changing installed files.
        let base = "/Library/Filesystems"
        for suffix in ["", "/ntfsaccess.fs", "/ntfsaccess.fs/Contents", "/ntfsaccess.fs/Contents/Resources"] {
            let path = base + suffix
            var entry = stat()
            guard lstat(path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR,
                  entry.st_uid == 0, entry.st_mode & 0o022 == 0 else { throw UpdateError.installation }
            var probe = Array((path + "/.ntfsaccess-check.XXXXXXXX").utf8CString)
            guard let created = mkdtemp(&probe) else { throw UpdateError.systemInstaller }
            guard rmdir(created) == 0 else { throw UpdateError.installation }
        }
        // Installer shuts down the original menu process, which may not
        // survive long enough to clean up the one-use handoff.
        try FileManager.default.removeItem(at: input)
        // Use only verified bytes in a fresh root-owned directory. Never pass
        // the user's path, a URL or a mutable cached package to Installer.
        var template = Array("/private/var/tmp/ntfsaccess.XXXXXXXX".utf8CString)
        guard let path = mkdtemp(&template) else { throw UpdateError.installation }
        let folder = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appendingPathComponent("NTFSAccess-installer.pkg")
        try update.packageBytes.write(to: package, options: .withoutOverwriting)
        let installer = Process()
        installer.executableURL = URL(fileURLWithPath: "/usr/sbin/installer")
        installer.arguments = ["-pkg", package.path, "-target", "/"]
        installer.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/root", "LANG": "C"]
        installer.currentDirectoryURL = folder
        installer.standardOutput = FileHandle.nullDevice
        installer.standardError = FileHandle.nullDevice
        try preflight()
        try installer.run()
        installer.waitUntilExit()
        guard installer.terminationStatus == 0, try installedVersion() == update.version else {
            throw UpdateError.installation
        }
    }
}
