import CryptoKit
import Foundation
import Darwin
import NTFSAccessShared

package enum UpdateError: String, LocalizedError, Sendable {
    case signature = "Update verification failed. Try again later."
    case download = "Could not download the update."
    case mounted = "Finish transfers and eject NTFS volumes before updating."
    case busy = "Wait for drive operations to finish, then try again."
    case cancelled = "Update cancelled."
    case systemInstaller = "Finish the update in macOS Installer."
    case installation = "Update failed. Try again."
    package var errorDescription: String? { rawValue }
}

/// Only a signed, newer installer for this product can leave the staging area.
/// GitHub provides discovery and transport, never the authority to run code.
struct UpdateManifest: Decodable, Sendable {
    static let verificationKey = DashboardRelease.verificationKey
    static let limit = 64 * 1024 * 1024
    let version: String
    let size: Int
    let sha256: String
    let signature: Data
    let dashboard: Data?

    static func decode(_ data: Data, installed: String, expected: String? = nil,
                       key: String = verificationKey) throws -> Self {
        guard data.count <= 4096, let item = try? JSONDecoder().decode(Self.self, from: data),
              expected == nil || expected == item.version,
              let current = try? ReleaseCheck.version(installed), let next = try? ReleaseCheck.version(item.version),
              current.lexicographicallyPrecedes(next), (4..<limit).contains(item.size),
              item.sha256.count == 64, item.sha256.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let bytes = Data(base64Encoded: key),
              let signer = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else { throw UpdateError.signature }
        let message = "com.ntfsaccess.menu/macOS/1\n\(item.version)\n\(item.size)\n\(item.sha256)\n"
        guard signer.isValidSignature(item.signature, for: Data(message.utf8)) else { throw UpdateError.signature }
        return item
    }

    func verify(_ bytes: Data) throws {
        guard size == bytes.count, bytes.starts(with: Data("xar!".utf8)),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == sha256
        else { throw UpdateError.signature }
    }
}

package struct SignedUpdate: Sendable {
    package let version: String
    let packageBytes: Data
    let metadata: Data
    let dashboard: DashboardRelease?
    package var component: String { dashboard == nil ? "engine" : "dashboard" }

    // Atomic cache and handoff use one file. Reverify the exact bytes each time.
    var envelope: Data { metadata + Data([0]) + packageBytes }
    init(envelope: Data, installed: String, expected: String? = nil,
         key: String = UpdateManifest.verificationKey, engine: String? = nil) throws {
        guard let end = envelope.prefix(4097).firstIndex(of: 0) else { throw UpdateError.signature }
        metadata = Data(envelope[..<end])
        let manifest = try UpdateManifest.decode(metadata, installed: installed, expected: expected, key: key)
        packageBytes = Data(envelope[(end + 1)...])
        if let engine, let raw = manifest.dashboard,
           let release = DashboardRelease.verified(raw, key: key),
           release.engine == engine, release.version == manifest.version {
            guard release.matches(packageBytes) else { throw UpdateError.signature }
            dashboard = release
        } else {
            try manifest.verify(packageBytes)
            dashboard = nil
        }
        version = manifest.version
    }

    static var cache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.ntfsaccess.menu/verified-update")
    }

    static func read(_ url: URL, owner: uid_t) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw UpdateError.signature }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == owner, info.st_nlink == 1, info.st_size > 0,
              info.st_size <= UpdateManifest.limit + 4097,
              let bytes = try file.read(upToCount: Int(info.st_size)), bytes.count == info.st_size
        else { throw UpdateError.signature }
        return bytes
    }

    package static func cached() async -> Self? {
        guard getuid() != 0, let data = try? read(cache, owner: getuid()) else { return nil }
        return try? Self(envelope: data, installed: ReleaseCheck.current, engine: DashboardInstallation.engineID)
    }

    package static func prepare(_ release: ReleaseCheck,
                                progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws -> Self {
        guard getuid() != 0, release.available, release.installed == ReleaseCheck.current,
              (try? ReleaseCheck.version(release.latest)) != nil else { throw UpdateError.signature }
        if let existing = await cached(), existing.version == release.latest { return existing }
        let update = try await download(version: release.latest, installed: ReleaseCheck.current, engine: DashboardInstallation.engineID, progress: progress)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(),
                                                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try update.envelope.write(to: cache, options: .atomic)
        return update
    }

    static func download(version: String, installed: String, key: String = UpdateManifest.verificationKey,
                         engine: String? = nil,
                         fetch: @Sendable (URL, Int, @escaping @Sendable (Int) -> Void) async throws -> Data = UpdateTransport.fetch,
                         progress: @escaping @Sendable (Int) -> Void) async throws -> Self {
        _ = try ReleaseCheck.version(version)
        let root = ReleaseCheck.repository.appendingPathComponent("releases/download/v" + version)
        let data = try await fetch(root.appendingPathComponent("NTFSAccess-update.json"), 4096, { _ in })
        let manifest = try UpdateManifest.decode(data, installed: installed, expected: version, key: key)
        try Task.checkCancellation()
        var asset = "NTFSAccess-installer.pkg"
        var size = manifest.size
        if let engine, let raw = manifest.dashboard {
            guard let ticket = DashboardRelease.verified(raw, key: key), ticket.version == version
            else { throw UpdateError.signature }
            if ticket.engine == engine {
                asset = "NTFSAccess-dashboard.zip"
                size = ticket.size
            }
        }
        let package = try await fetch(root.appendingPathComponent(asset), size, progress)
        return try Self(envelope: data + Data([0]) + package, installed: installed, expected: version,
                        key: key, engine: engine)
    }
}

final class UpdateTransport: NSObject, URLSessionTaskDelegate {
    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        return ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(Self.allowed(request.url) ? request : nil)
    }

    static func fetch(_ url: URL, limit: Int, progress: @escaping @Sendable (Int) -> Void) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: UpdateTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("NTFS-Access", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit
        else { throw UpdateError.download }
        var result = Data()
        result.reserveCapacity(limit)
        var threshold = max(1, limit / 50)
        for try await byte in bytes {
            guard result.count < limit else { throw UpdateError.signature }
            result.append(byte)
            if result.count >= threshold {
                try Task.checkCancellation()
                progress(min(99, result.count * 100 / limit))
                threshold += max(1, limit / 50)
            }
        }
        return result
    }
}
