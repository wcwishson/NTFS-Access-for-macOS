import CryptoKit
import Darwin
import Foundation

/// This ticket authorizes a specific dashboard to talk to one build of the
/// engine. It cannot authorize a package installation or a command-line tool.
package struct DashboardRelease: Decodable, Sendable, Equatable {
    package static let verificationKey = "WTFVtumsrXaLhZ/UJ3s6DSutAzH4Vx8/s/AdpsyDSRs="
    package let engine: String
    package let version: String
    package let cdhash: Data
    package let size: Int
    package let sha256: String
    let signature: Data

    package static func versionNumbers(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({
            (1...9).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber }
        }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    package static func validDigest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
    }

    package static func verified(_ data: Data, key: String = verificationKey) -> Self? {
        guard data.count <= 4096, let release = try? JSONDecoder().decode(Self.self, from: data),
              versionNumbers(release.version) != nil, validDigest(release.engine),
              validDigest(release.sha256), release.cdhash.count == 20,
              (4..<32 * 1024 * 1024).contains(release.size),
              let bytes = Data(base64Encoded: key),
              let signer = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes)
        else { return nil }
        let message = "com.ntfsaccess.dashboard/macOS/1\n\(release.engine)\n\(release.version)\n\(release.cdhash.base64EncodedString())\n\(release.size)\n\(release.sha256)\n"
        return signer.isValidSignature(release.signature, for: Data(message.utf8)) ? release : nil
    }

    package func supports(engine id: String, minimum: String) -> Bool {
        guard id == engine, let base = Self.versionNumbers(minimum),
              let build = Self.versionNumbers(version) else { return false }
        return !build.lexicographicallyPrecedes(base)
    }

    package func matches(_ bytes: Data) -> Bool {
        bytes.count == size && bytes.starts(with: [80, 75, 3, 4]) &&
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == sha256
    }

    // Resolve the account from the peer UID, never HOME, PID arguments or a
    // path supplied in an XPC message. No privileged code loads the user's app.
    package static func directory(for uid: uid_t) -> URL? {
        guard uid != 0 else { return nil }
        var entry = passwd()
        var found: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16384)
        return buffer.withUnsafeMutableBufferPointer { storage in
            guard getpwuid_r(uid, &entry, storage.baseAddress!, storage.count, &found) == 0,
                  found != nil, let value = entry.pw_dir, let home = String(validatingCString: value),
                  home.hasPrefix("/"), home != "/" else { return nil }
            return URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent("Library/Application Support/com.ntfsaccess.menu/Dashboard", isDirectory: true)
        }
    }

    package static let app = "NTFS Access.app"
    package static let binary = "NTFS Access.app/Contents/MacOS/NTFSMenuApp"
    package static let ticket = "dashboard.json"

    package static func active(for uid: uid_t) -> Self? {
        guard let directory = directory(for: uid) else { return nil }
        let path = directory.appendingPathComponent(ticket).path
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == uid, info.st_nlink == 1, (1...4096).contains(info.st_size) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        guard read(fd, &bytes, Int(info.st_size)) == info.st_size else { return nil }
        return verified(Data(bytes))
    }
}
