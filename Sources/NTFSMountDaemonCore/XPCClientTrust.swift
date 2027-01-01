import Darwin
import Foundation
import NTFSAccessCore
import NTFSAccessShared
import Security

enum XPCClientKind: String, Equatable {
    case menuApp
    case commandLine
    case unknown

    init(executablePath: String?, uid: uid_t = 0) {
        switch executablePath {
        case "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp":
            self = .menuApp
        case NTFSAccessPaths.privilegedRuntimeCLIExecutablePath,
             "/usr/local/bin/ntfsaccessctl":
            self = .commandLine
        default:
            if let path = executablePath, let directory = DashboardRelease.directory(for: uid),
               path == directory.appendingPathComponent(DashboardRelease.binary).path {
                self = .menuApp
            } else {
                self = .unknown
            }
        }
    }

    var isInstalledClient: Bool {
        self != .unknown
    }
}

enum XPCClientTrustError: LocalizedError {
    case unsafePath(String)
    case codeObjectUnavailable(String, OSStatus)
    case invalidSignature(String, OSStatus)
    case signingInformationUnavailable(String, OSStatus)
    case missingCDHash(String)
    case invalidCDHash
    case aclInspectionFailed(String, Int32)

    var errorDescription: String? {
        switch self {
        case .unsafePath(let path):
            return "XPC client trust path is missing or unsafe: \(path)"
        case .codeObjectUnavailable(let path, let status):
            return "Cannot inspect XPC client code at \(path) (Security status \(status))"
        case .invalidSignature(let path, let status):
            return "XPC client signature is invalid at \(path) (Security status \(status))"
        case .signingInformationUnavailable(let path, let status):
            return "Cannot read XPC client signing information at \(path) (Security status \(status))"
        case .missingCDHash(let path):
            return "XPC client signature has no CDHash at \(path)"
        case .invalidCDHash:
            return "XPC client CDHash is not a 20-byte code-directory hash"
        case .aclInspectionFailed(let path, let errorNumber):
            return "Cannot inspect ACLs on XPC client trust path \(path): \(String(cString: strerror(errorNumber)))"
        }
    }
}

enum XPCClientCodeSigningRequirement {
    private static let protectedRuntimeRoot = NTFSAccessPaths.privilegedRuntimePath
    private static let protectedCLIExecutable = NTFSAccessPaths.privilegedRuntimeCLIExecutablePath

    struct Policy {
        let cli: String
        let dashboard: Data?
        let engine: String
        let minimum: String

        func requirement(for client: XPCClientIdentity,
                         ticket: (uid_t) -> DashboardRelease? = DashboardRelease.active) throws -> String {
            switch client.kind {
            case .commandLine:
                return cli
            case .menuApp:
                guard let dashboard, client.uid != 0 else { throw XPCClientTrustError.invalidCDHash }
                if client.executablePath == NTFSAccessPaths.appBundlePath + "/Contents/MacOS/NTFSMenuApp" {
                    return try XPCClientCodeSigningRequirement.requirement(cdHashes: [dashboard])
                }
                guard let path = DashboardRelease.directory(for: client.uid),
                      client.executablePath == path.appendingPathComponent(DashboardRelease.binary).path,
                      let release = ticket(client.uid), release.supports(engine: engine, minimum: minimum)
                else { throw XPCClientTrustError.invalidCDHash }
                return try XPCClientCodeSigningRequirement.requirement(cdHashes: [release.cdhash])
            case .unknown:
                throw XPCClientTrustError.invalidCDHash
            }
        }
    }

    static func installedRequirement() throws -> Policy {
        // The root-owned engine seal includes the factory dashboard hash.
        // Light has no dashboard pin, so even a genuine UI cannot connect.
        let path = protectedRuntimeRoot + "/Contents/Info.plist"
        try validateProtectedPath(path)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["NTFSAccessEngineID"] as? String, DashboardRelease.validDigest(id),
              let version = info["CFBundleShortVersionString"] as? String,
              DashboardRelease.versionNumbers(version) != nil,
              let edition = info["NTFSAccessEdition"] as? String, ["Full", "Light"].contains(edition)
        else { throw XPCClientTrustError.invalidCDHash }
        let hash = info["NTFSAccessDashboardHash"] as? Data
        guard edition == "Full" ? hash?.count == 20 : hash == nil else {
            throw XPCClientTrustError.invalidCDHash
        }
        return try Policy(cli: requirement(cdHashes: [authenticatedCDHash(at: protectedCLIExecutable)]),
                          dashboard: hash, engine: id, minimum: version)
    }

    static func requirement(cdHashes: [Data]) throws -> String {
        let values = try cdHashes.map { hash -> String in
            guard hash.count == 20 else {
                throw XPCClientTrustError.invalidCDHash
            }
            return hash.map { String(format: "%02x", $0) }.joined()
        }
        let uniqueValues = Array(Set(values)).sorted()
        guard !uniqueValues.isEmpty else {
            throw XPCClientTrustError.invalidCDHash
        }
        return uniqueValues.map { "cdhash H\"\($0)\"" }.joined(separator: " or ")
    }

    private static func authenticatedCDHash(at path: String) throws -> Data {
        try validateProtectedPath(path)

        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(
            URL(fileURLWithPath: path) as CFURL,
            SecCSFlags(),
            &staticCode
        )
        guard createStatus == errSecSuccess, let staticCode else {
            throw XPCClientTrustError.codeObjectUnavailable(path, createStatus)
        }

        let validationFlags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        let validationStatus = SecStaticCodeCheckValidity(staticCode, validationFlags, nil)
        guard validationStatus == errSecSuccess else {
            throw XPCClientTrustError.invalidSignature(path, validationStatus)
        }

        var information: CFDictionary?
        let informationStatus = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &information
        )
        guard informationStatus == errSecSuccess, let information else {
            throw XPCClientTrustError.signingInformationUnavailable(path, informationStatus)
        }
        guard let hash = (information as NSDictionary)[kSecCodeInfoUnique] as? Data else {
            throw XPCClientTrustError.missingCDHash(path)
        }
        return hash
    }

    private static func validateProtectedPath(_ path: String) throws {
        let standardizedPath = (path as NSString).standardizingPath
        guard path == standardizedPath,
              path.hasPrefix("\(protectedRuntimeRoot)/") else {
            throw XPCClientTrustError.unsafePath(path)
        }

        let components = path.split(separator: "/").map(String.init)
        var current = ""
        for (index, component) in components.enumerated() {
            current += "/\(component)"
            var metadata = stat()
            guard lstat(current, &metadata) == 0,
                  metadata.st_uid == 0,
                  metadata.st_mode & 0o022 == 0 else {
                throw XPCClientTrustError.unsafePath(current)
            }
            guard try !hasExtendedACL(at: current) else {
                throw XPCClientTrustError.unsafePath(current)
            }
            let expectedType = index == components.count - 1 ? S_IFREG : S_IFDIR
            guard metadata.st_mode & S_IFMT == expectedType else {
                throw XPCClientTrustError.unsafePath(current)
            }
        }
    }

    static func hasExtendedACL(at path: String) throws -> Bool {
        errno = 0
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else {
            let errorNumber = errno
            if errorNumber == ENOENT {
                var metadata = stat()
                guard lstat(path, &metadata) == 0 else {
                    throw XPCClientTrustError.aclInspectionFailed(path, errno)
                }
                return false
            }
            throw XPCClientTrustError.aclInspectionFailed(path, errorNumber)
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }

        var entry: acl_entry_t?
        let result = acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry)
        switch result {
        case 0:
            return true
        case 1:
            return false
        default:
            throw XPCClientTrustError.aclInspectionFailed(path, errno)
        }
    }
}
