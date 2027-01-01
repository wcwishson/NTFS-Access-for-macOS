import Foundation

/// Release discovery only. Never run GitHub-provided commands, links or installers.
package struct ReleaseCheck: Equatable, Sendable, Codable {
    package static let repository = URL(string: "https://github.com/wcwishson/NTFS-Access-for-macOS")!
    package static let releases = repository.appendingPathComponent("releases/latest")
    static let endpoint = URL(string: "https://api.github.com/repos/wcwishson/NTFS-Access-for-macOS/releases/latest")!
    package static var current: String {
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            return version
        }
        return DashboardInstallation.installedVersion ?? "1.0.6"
    }

    package let installed: String
    package let latest: String
    package let available: Bool
    package let checkedAt: Date

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
    }

    static func version(_ text: String) throws -> [Int] {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ part in
            (1...9).contains(part.count) && part.allSatisfy { $0.isASCII && $0.isNumber }
        }) else { throw URLError(.cannotParseResponse) }
        return parts.compactMap { Int($0) }
    }

    package init(data: Data, installed: String = Self.current, date: Date = Date()) throws {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease else { throw URLError(.cannotParseResponse) }
        let tag = release.tag_name
        latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        self.installed = installed
        checkedAt = date
        available = try Self.version(installed).lexicographicallyPrecedes(Self.version(latest))
    }

    package static func due(enabled: Bool, lastAttempt: Date?, now: Date = Date()) -> Bool {
        guard enabled else { return false }
        guard let lastAttempt else { return true }
        return lastAttempt > now || now.timeIntervalSince(lastAttempt) >= 7 * 24 * 3600
    }

    private final class DirectRequests: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    package static func latestRelease() async throws -> Self {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: DirectRequests(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint)
        request.setValue("NTFS-Access", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try Self(data: data)
    }
}
