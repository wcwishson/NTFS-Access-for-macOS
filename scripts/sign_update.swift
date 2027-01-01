// Release tool. Run on the publisher's Mac only. The private key never enters the project.
import CryptoKit
import Foundation
import Security

enum SignError: Error {
    case keychain(OSStatus), missingKey, invalidPackage, wrongKey, wrongArguments
}

let usage = "swift scripts/sign_update.swift --create-key | VERSION path/to/NTFSAccess-installer.pkg"
let args = Array(CommandLine.arguments.dropFirst())
let setup = args == ["--create-key"]
guard setup || (args.count == 2 && args[0].range(of: #"^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$"#, options: .regularExpression) != nil) else {
    print(usage)
    throw SignError.wrongArguments
}

func signingKey() throws -> Curve25519.Signing.PrivateKey {
    let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.ntfsaccess.release.signing",
        kSecAttrAccount as String: "NTFS Access macOS updates v1"
    ]
    var found: CFTypeRef?
    let result = SecItemCopyMatching(item.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &found)
    if result == errSecSuccess, let bytes = found as? Data {
        return try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    }
    guard result == errSecItemNotFound else { throw SignError.keychain(result) }
    guard setup else { throw SignError.missingKey }
    let key = Curve25519.Signing.PrivateKey()
    let attributes = item.merging([kSecValueData as String: key.rawRepresentation,
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
    let status = SecItemAdd(attributes as CFDictionary, nil)
    guard status == errSecSuccess else { throw SignError.keychain(status) }
    return key
}

func run() throws {
    let key = try signingKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    if setup { print("Update verification key", publicKey); return }
    let source = try String(contentsOfFile: "Sources/NTFSAccessShared/DashboardRelease.swift", encoding: .utf8)
    guard source.contains("let verificationKey = \"\(publicKey)\"") else { throw SignError.wrongKey }
    let package = URL(fileURLWithPath: args[1])
    let bytes = try Data(contentsOf: package)
    guard package.lastPathComponent == "NTFSAccess-installer.pkg", bytes.starts(with: Data("xar!".utf8)),
          bytes.count < 64 * 1024 * 1024 else { throw SignError.invalidPackage }
    // Bind signing to the packaged version, even when multiple builds are on disk.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: folder) }
    let snapshot = folder.appendingPathComponent("installer.pkg")
    try bytes.write(to: snapshot)
    let expanded = folder.appendingPathComponent("expanded")
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
    tool.arguments = ["--expand-full", snapshot.path, expanded.path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { throw SignError.invalidPackage }
    let component = expanded.appendingPathComponent("ntfsaccess-component.pkg/Payload")
    for (path, identifier) in [("Applications/NTFS Access.app", "com.ntfsaccess.menu"),
                               ("Library/NTFSAccess/PrivilegedRuntime", "com.ntfsaccess.mountd")] {
        let data = try Data(contentsOf: component.appendingPathComponent(path + "/Contents/Info.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == identifier,
              plist["CFBundleShortVersionString"] as? String == args[0],
              plist["CFBundleVersion"] as? String == args[0] else { throw SignError.invalidPackage }
    }
    let app = component.appendingPathComponent("Applications/NTFS Access.app")
    let runtime = component.appendingPathComponent("Library/NTFSAccess/PrivilegedRuntime")
    func bundleInfo(_ root: URL) throws -> [String: Any] {
        let info = try Data(contentsOf: root.appendingPathComponent("Contents/Info.plist"))
        guard let values = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any]
        else { throw SignError.invalidPackage }
        return values
    }
    let attributes = try bundleInfo(runtime)
    var code: SecStaticCode?
    var details: CFDictionary?
    guard attributes["NTFSAccessEdition"] as? String == "Full",
          let engine = attributes["NTFSAccessEngineID"] as? String, engine.utf8.count == 64,
          try bundleInfo(app)["NTFSAccessEngineID"] as? String == engine,
          let hash = attributes["NTFSAccessDashboardHash"] as? Data, hash.count == 20,
          SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
          SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
          let details, (details as NSDictionary)[kSecCodeInfoUnique] as? Data == hash
    else { throw SignError.invalidPackage }

    let zip = folder.appendingPathComponent("dashboard.zip")
    let zipTool = Process()
    zipTool.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    zipTool.arguments = ["-ck", "--keepParent", "--noextattr", "--norsrc", app.path, zip.path]
    try zipTool.run()
    zipTool.waitUntilExit()
    let archive = try Data(contentsOf: zip)
    guard zipTool.terminationStatus == 0, archive.count < 32 * 1024 * 1024 else { throw SignError.invalidPackage }
    let dashboardDigest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
    let cdhash = hash.base64EncodedString()
    let ticketMessage = "com.ntfsaccess.dashboard/macOS/1\n\(engine)\n\(args[0])\n\(cdhash)\n\(archive.count)\n\(dashboardDigest)\n"
    let ticket = try JSONSerialization.data(withJSONObject: [
        "version": args[0], "engine": engine, "cdhash": cdhash, "size": archive.count,
        "sha256": dashboardDigest, "signature": try key.signature(for: Data(ticketMessage.utf8)).base64EncodedString()
    ], options: [.sortedKeys, .withoutEscapingSlashes])
    let parent = package.deletingLastPathComponent()
    try archive.write(to: parent.appendingPathComponent("NTFSAccess-dashboard.zip"), options: .atomic)
    try ticket.write(to: parent.appendingPathComponent("NTFSAccess-dashboard.json"), options: .atomic)

    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    let message = "com.ntfsaccess.menu/macOS/1\n\(args[0])\n\(bytes.count)\n\(digest)\n"
    let signature = try key.signature(for: Data(message.utf8))
    let manifest = try JSONSerialization.data(withJSONObject: [
        "version": args[0], "size": bytes.count, "sha256": digest,
        "signature": signature.base64EncodedString(), "dashboard": ticket.base64EncodedString()
    ], options: [.sortedKeys, .withoutEscapingSlashes])
    try manifest.write(to: package.deletingLastPathComponent().appendingPathComponent("NTFSAccess-update.json"), options: .atomic)
    print("Signed NTFS Access", args[0], digest)
}
do { try run() } catch { print("Signing failed", error); exit(1) }
