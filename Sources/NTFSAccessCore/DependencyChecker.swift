import Foundation
import Darwin
import Security

public enum DependencyChecker {
    static let unsafeToolchainLookupFlag = "NTFSACCESS_ALLOW_UNSAFE_TOOLCHAIN_LOOKUP"
    private static let ntfsToolNamesRequiringLibrary: Set<String> = [
        "ntfs-3g",
        "ntfs-3g.probe",
        "mkntfs",
        "ntfsfix",
        "ntfslabel"
    ]

    struct BinaryResolution {
        let path: String?
        let rejectionMessages: [String]
    }

    struct BinaryResolutionCache {
        private struct Key: Hashable {
            let binary: String
            let includePATHLookup: Bool
            let fallbackDirectories: [String]
        }

        private var values: [Key: BinaryResolution] = [:]

        mutating func resolve(
            named binary: String,
            includePATHLookup: Bool,
            fallbackDirectories: [String],
            resolver: () -> BinaryResolution
        ) -> BinaryResolution {
            let key = Key(
                binary: binary,
                includePATHLookup: includePATHLookup,
                fallbackDirectories: fallbackDirectories
            )
            if let cached = values[key] {
                return cached
            }

            let resolution = resolver()
            values[key] = resolution
            return resolution
        }
    }

    struct MacFUSERuntimeProbe: Equatable {
        let isLoaded: Bool?
        let version: String?
        let versionIsAuthoritative: Bool

        init(isLoaded: Bool?, version: String?, versionIsAuthoritative: Bool = true) {
            self.isLoaded = isLoaded
            self.version = version
            self.versionIsAuthoritative = versionIsAuthoritative
        }
    }

    public static func run(requireRoot: Bool = false) -> DependencyReport {
        run(requireRoot: requireRoot, macFUSEKernelLoaded: nil)
    }

    public static func run(requireRoot: Bool, macFUSEKernelLoaded: (() -> Bool?)?) -> DependencyReport {
        return run(
            requireRoot: requireRoot,
            macFUSEKernelLoaded: macFUSEKernelLoaded,
            architectureProvider: currentMachineArchitecture
        )
    }

    public static func run(
        requireRoot: Bool,
        macFUSEKernelLoaded: (() -> Bool?)?,
        architectureProvider: () -> String
    ) -> DependencyReport {
        let privilegedRuntime = requireRoot || geteuid() == 0
        var resolutionCache = BinaryResolutionCache()

        func resolveTool(
            named binary: String,
            includePATHLookup: Bool,
            fallbackDirectories: [String]
        ) -> BinaryResolution {
            resolutionCache.resolve(
                named: binary,
                includePATHLookup: includePATHLookup,
                fallbackDirectories: fallbackDirectories
            ) {
                resolveBinaryDetailed(
                    named: binary,
                    includePATHLookup: includePATHLookup,
                    fallbackDirectories: fallbackDirectories,
                    environment: ProcessInfo.processInfo.environment,
                    privilegedRuntime: privilegedRuntime
                )
            }
        }

        return run(
            requireRoot: requireRoot,
            macFUSEKernelLoaded: macFUSEKernelLoaded,
            architectureProvider: architectureProvider,
            toolResolver: { binary, includePATHLookup, fallbackDirectories in
                resolveTool(
                    named: binary,
                    includePATHLookup: includePATHLookup,
                    fallbackDirectories: fallbackDirectories
                ).path
            },
            toolDiagnosticsResolver: { binary, includePATHLookup, fallbackDirectories in
                resolveTool(
                    named: binary,
                    includePATHLookup: includePATHLookup,
                    fallbackDirectories: fallbackDirectories
                ).rejectionMessages
            }
        )
    }

    static func run(
        requireRoot: Bool,
        macFUSEKernelLoaded: (() -> Bool?)?,
        architectureProvider: () -> String,
        toolResolver: (String, Bool, [String]) -> String?,
        toolDiagnosticsResolver: (String, Bool, [String]) -> [String] = { _, _, _ in [] },
        formatterBundleInstalledProvider: () -> Bool = {
            FileManager.default.fileExists(atPath: NTFSAccessPaths.formatterInfoPlistPath)
        },
        formatterListingProvider: () throws -> String = FileSystemPersonalityInspector.listFormattableFileSystems,
        formatterProbeOrdersProvider: () -> [String: Int] = {
            FileSystemPersonalityInspector.formatterProbeOrders()
        },
        installedAppSignatureProvider: () -> String = installedAppSignatureDescription,
        runningMountDaemonProgramProvider: () -> String? = runningMountDaemonProgramPath,
        installedMountWrapperUsesAppHelperProvider: () -> Bool = installedMountWrapperUsesAppHelper,
        macFUSERuntimeProvider: (() -> MacFUSERuntimeProbe)? = nil,
        macFUSEInstalledVersionProvider: (String?) -> String? = { helperPath in
            installedMacFUSEVersion(forHelperPath: helperPath)
        },
        macFUSEActiveAuxKCVersionProvider: () -> String? = detectMacFUSEActiveAuxKCVersion
    ) -> DependencyReport {
        var mountIssues: [String] = []
        var formatIssues: [String] = []
        var advisoryNotes: [String] = []
        var toolRejectionDiagnostics = Set<String>()

        func resolveTool(_ binary: String, includePATHLookup: Bool, fallbackDirectories: [String]) -> String? {
            for diagnostic in toolDiagnosticsResolver(binary, includePATHLookup, fallbackDirectories) {
                toolRejectionDiagnostics.insert(diagnostic)
            }
            return toolResolver(binary, includePATHLookup, fallbackDirectories)
        }

        let architecture = resolvedArchitecture(architectureProvider())
        let operatingSystem = ProcessInfo.processInfo.operatingSystemVersionString

        let ntfs3g = resolveTool("ntfs-3g", includePATHLookup: true, fallbackDirectories: [])
        let ntfs3gProbe = resolveTool("ntfs-3g.probe", includePATHLookup: true, fallbackDirectories: [])
        let mkntfs = resolveTool("mkntfs", includePATHLookup: true, fallbackDirectories: [])
        let ntfsfix = resolveTool("ntfsfix", includePATHLookup: true, fallbackDirectories: [])
        let ntfslabel = resolveTool("ntfslabel", includePATHLookup: true, fallbackDirectories: [])
        let macfuse = resolveTool(
            "mount_macfuse",
            includePATHLookup: false,
            fallbackDirectories: [
                "/Library/Filesystems/macfuse.fs/Contents/Resources",
                "/opt/homebrew/bin",
                "/usr/local/bin"
            ]
        )
        let formatterBundleInstalled = formatterBundleInstalledProvider()
        let formatterSnapshot = FileSystemPersonalityInspector.snapshot(listProvider: formatterListingProvider)
        let formatterRegistered = formatterSnapshot.formatterRegistered
        let formatterProbeOrders = formatterProbeOrdersProvider()
        let ntfsPersonalities = formatterSnapshot.ntfsPersonalities
        let appSignature = installedAppSignatureProvider()
        let runningMountDaemonProgram = runningMountDaemonProgramProvider()
        let runningMountDaemonSignature = signatureDescription(forPath: runningMountDaemonProgram)
        let mountWrapperUsesAppHelper = installedMountWrapperUsesAppHelperProvider()
        let macFUSEInstalledVersion = macFUSEInstalledVersionProvider(macfuse)
        let macFUSERuntime: MacFUSERuntimeProbe = {
            if let macFUSERuntimeProvider {
                return macFUSERuntimeProvider()
            }
            if let macFUSEKernelLoaded {
                return MacFUSERuntimeProbe(
                    isLoaded: macFUSEKernelLoaded(),
                    version: nil,
                    versionIsAuthoritative: false
                )
            }
            return detectMacFUSERuntime()
        }()
        let macFUSEActiveAuxKCVersion = macFUSERuntime.isLoaded == false
            ? macFUSEActiveAuxKCVersionProvider()
            : nil
        let macFUSEReadiness = macFUSEReadiness(
            helperPath: macfuse,
            installedVersion: macFUSEInstalledVersion,
            activeAuxKCVersion: macFUSEActiveAuxKCVersion,
            runtime: macFUSERuntime
        )

        if ntfs3g == nil {
            mountIssues.append("Missing ntfs-3g (install the managed toolchain with: ./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps, then sudo ./scripts/bootstrap_ntfs_toolchain.sh)")
            advisoryNotes.append("Current Homebrew ntfs-3g packaging is Linux-only on this macOS host; use the repo bootstrap script to install the managed NTFS toolchain.")
        }

        if runningMountDaemonProgram == nil {
            mountIssues.append("NTFS Access mount daemon is not running; restart or reinstall NTFS Access before mounting.")
        }

        if ntfs3g != nil && ntfs3gProbe == nil {
            advisoryNotes.append("ntfs-3g.probe not found; NTFS Access will refuse writable mounts that cannot be safety-checked and will use read-only fallback instead.")
        }

        if macfuse == nil {
            mountIssues.append("Missing macFUSE mount helper (install: brew install --cask macfuse or use https://macfuse.github.io)")
        } else {
            switch macFUSEReadiness {
            case .ready:
                if macFUSERuntime.isLoaded == false,
                   let activeVersion = macFUSEActiveAuxKCVersion {
                    advisoryNotes.append("macFUSE version \(activeVersion) is present in the active boot image and will activate on the first mount")
                } else if macFUSERuntime.isLoaded == true,
                   macFUSERuntime.versionIsAuthoritative,
                   (macFUSEInstalledVersion == nil || macFUSERuntime.version == nil) {
                    advisoryNotes.append("macFUSE is loaded, but installed and loaded version metadata could not both be read; compatibility will be verified by the mount attempt")
                }
                break
            case .installedNotLoaded:
                mountIssues.append("macFUSE installed files\(versionDescription(macFUSEInstalledVersion)) but its runtime is not loaded; approve macFUSE in System Settings -> Privacy & Security, then reboot macOS and retry")
            case .restartRequired:
                mountIssues.append("macFUSE installed files\(versionDescription(macFUSEInstalledVersion)) but the active boot image contains\(versionDescription(macFUSEActiveAuxKCVersion)); restart macOS to activate the approved update, then retry")
            case .runtimeUnknown:
                advisoryNotes.append("macFUSE installed files\(versionDescription(macFUSEInstalledVersion)), but the loaded runtime could not be inspected; compatibility will be verified by the mount attempt")
            case .versionMismatch:
                mountIssues.append("macFUSE version mismatch: installed files\(versionDescription(macFUSEInstalledVersion)) but loaded runtime\(versionDescription(macFUSERuntime.version)); reboot macOS after the macFUSE update, then rerun the readiness check")
            case .notInstalled:
                break
            }
        }

        if mkntfs == nil {
            formatIssues.append("Missing mkntfs formatter backend")
        }

        if ntfsfix == nil {
            formatIssues.append("Missing ntfsfix verification/repair backend")
        }

        if ntfslabel == nil {
            advisoryNotes.append("ntfslabel not found; formatter will create unlabeled volumes if Disk Utility does not provide a label through mkntfs")
        }

        for diagnostic in toolRejectionDiagnostics.sorted() {
            advisoryNotes.append(diagnostic)
        }

        if !formatterBundleInstalled {
            formatIssues.append("NTFS Access filesystem bundle is not installed at \(NTFSAccessPaths.formatterBundlePath)")
        }

        if formatterBundleInstalled && !formatterRegistered {
            formatIssues.append("NTFS Access formatter personality is not visible in diskutil/Disk Utility")
        }

        if let windowsNTFSProbeOrder = formatterProbeOrders["Windows_NTFS"], windowsNTFSProbeOrder > 1_000 {
            mountIssues.append("NTFS Access filesystem bundle probes after Apple's native NTFS handler; Finder automounts will stay read-only until the app bundle is reinstalled")
        }

        if requireRoot && geteuid() != 0 {
            mountIssues.append("Root privileges required for mount operations")
        }

        if architecture != "arm64" {
            mountIssues.append("Apple Silicon is the supported target for this build; detected architecture: \(architecture)")
        }

        let thirdPartyPersonalities = ntfsPersonalities.filter { !$0.localizedCaseInsensitiveContains(NTFSAccessPaths.formatterPersonalityName) }
        if !thirdPartyPersonalities.isEmpty {
            advisoryNotes.append("Detected other NTFS formatter personalities: \(thirdPartyPersonalities.joined(separator: ", ")). Disk Utility may surface only one NTFS formatter in the GUI when multiple personalities are installed.")
        }

        if appSignature.localizedCaseInsensitiveContains("adhoc") {
            advisoryNotes.append("Installed NTFS Access.app is ad-hoc signed. macOS may treat each rebuilt installer as a new privacy identity, so Full Disk Access can require removing and re-adding /Applications/NTFS Access.app after reinstalling.")
        } else if appSignature.localizedCaseInsensitiveContains("NTFS Access Local Signing") {
            advisoryNotes.append("Installed NTFS Access.app uses the stable local signing identity. This can preserve Full Disk Access across some rebuilds, but macOS may still require fresh approval after a helper replacement, system change, or privacy-state reset.")
        }

        if formatterBundleInstalled && !mountWrapperUsesAppHelper {
            mountIssues.append("Filesystem mount wrapper is not delegating through the protected NTFS Access runtime; reinstall NTFS Access so its raw-disk helper keeps the same privacy identity as the app in System Settings")
        }

        return DependencyReport(
            operatingSystem: operatingSystem,
            architecture: architecture,
            ntfs3gPath: ntfs3g,
            ntfs3gProbePath: ntfs3gProbe,
            mkntfsPath: mkntfs,
            ntfsfixPath: ntfsfix,
            ntfslabelPath: ntfslabel,
            macFUSEHelperPath: macfuse,
            macFUSEInstalledVersion: macFUSEInstalledVersion,
            macFUSELoadedVersion: macFUSERuntime.version,
            macFUSEActiveAuxKCVersion: macFUSEActiveAuxKCVersion,
            macFUSEReadiness: macFUSEReadiness,
            formatterBundlePath: NTFSAccessPaths.formatterBundlePath,
            formatterBundleInstalled: formatterBundleInstalled,
            formatterPersonalityRegistered: formatterRegistered,
            formatterProbeOrders: formatterProbeOrders,
            ntfsFormatterPersonalityName: NTFSAccessPaths.formatterPersonalityName,
            detectedNTFSPersonalities: ntfsPersonalities,
            installedAppSignatureDescription: appSignature,
            runningMountDaemonProgram: runningMountDaemonProgram,
            runningMountDaemonSignatureDescription: runningMountDaemonSignature,
            installedMountWrapperUsesAppHelper: mountWrapperUsesAppHelper,
            mountIssues: mountIssues,
            formatIssues: formatIssues,
            advisoryNotes: advisoryNotes
        )
    }

    static func currentMachineArchitecture() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)

        let machine = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }

        return normalizedArchitecture(machine)
    }

    public static func resolveNTFS3GPath() -> String? {
        resolveBinary(
            named: "ntfs-3g",
            fallbackDirectories: []
        )
    }

    public static func resolveNTFS3GProbePath() -> String? {
        resolveBinary(
            named: "ntfs-3g.probe",
            fallbackDirectories: []
        )
    }

    public static func resolveMKNTFSPath() -> String? {
        resolveBinary(
            named: "mkntfs",
            fallbackDirectories: []
        )
    }

    public static func resolveNTFSFixPath() -> String? {
        resolveBinary(
            named: "ntfsfix",
            fallbackDirectories: []
        )
    }

    public static func resolveNTFSLabelPath() -> String? {
        resolveBinary(
            named: "ntfslabel",
            fallbackDirectories: []
        )
    }

    public static func resolveMacFUSEHelperPath() -> String? {
        resolveBinary(
            named: "mount_macfuse",
            includePATHLookup: false,
            fallbackDirectories: [
                "/Library/Filesystems/macfuse.fs/Contents/Resources",
                "/opt/homebrew/bin",
                "/usr/local/bin"
            ]
        )
    }

    private static func resolveBinary(
        named binary: String,
        includePATHLookup: Bool = true,
        fallbackDirectories: [String],
        privilegedRuntime: Bool = geteuid() == 0
    ) -> String? {
        resolveBinaryDetailed(
            named: binary,
            includePATHLookup: includePATHLookup,
            fallbackDirectories: fallbackDirectories,
            environment: ProcessInfo.processInfo.environment,
            privilegedRuntime: privilegedRuntime
        ).path
    }

    static func resolveBinaryDetailed(
        named binary: String,
        includePATHLookup: Bool = true,
        fallbackDirectories: [String],
        environment: [String: String],
        privilegedRuntime: Bool
    ) -> BinaryResolution {
        let fileManager = FileManager.default
        let allowUnsafeLookup = unsafeToolchainLookupAllowed(environment: environment)
        var rejectionMessages: [String] = []
        let directories = toolSearchDirectories(
            environment: environment,
            allowUnsafeOverrides: !privilegedRuntime || allowUnsafeLookup
        ) + fallbackDirectories

        for directory in directories {
            let candidate = "\(directory)/\(binary)"
            if fileManager.isExecutableFile(atPath: candidate) {
                if privilegedRuntime && !allowUnsafeLookup,
                   let rejectionReason = trustedToolPathRejectionReason(
                       candidate,
                       binaryName: binary,
                       validateCompanionLibrary: ntfsToolNamesRequiringLibrary.contains(binary)
                   ) {
                    rejectionMessages.append("Rejected \(binary) at \(candidate): \(rejectionReason)")
                    continue
                }
                return BinaryResolution(path: candidate, rejectionMessages: rejectionMessages)
            }
        }

        if includePATHLookup,
           (!privilegedRuntime || allowUnsafeLookup),
           let path = Shell.which(binary) {
            if privilegedRuntime && !allowUnsafeLookup,
               let rejectionReason = trustedToolPathRejectionReason(
                   path,
                   binaryName: binary,
                   validateCompanionLibrary: ntfsToolNamesRequiringLibrary.contains(binary)
               ) {
                rejectionMessages.append("Rejected \(binary) at \(path): \(rejectionReason)")
            } else {
                return BinaryResolution(path: path, rejectionMessages: rejectionMessages)
            }
        }

        return BinaryResolution(path: nil, rejectionMessages: rejectionMessages)
    }

    public static func toolSearchDirectories(
        environment: [String: String],
        allowUnsafeOverrides: Bool? = nil
    ) -> [String] {
        var directories: [String] = []
        let includeUnsafeOverrides = allowUnsafeOverrides ?? unsafeToolchainLookupAllowed(environment: environment)

        if includeUnsafeOverrides {
            if let customBin = environment["NTFSACCESS_TOOLCHAIN_BIN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !customBin.isEmpty {
                directories.append(customBin)
            }

            if let customRoot = environment["NTFSACCESS_TOOLCHAIN_ROOT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !customRoot.isEmpty {
                directories.append("\(customRoot)/bin")
                directories.append("\(customRoot)/sbin")
            }
        }

        directories.append(contentsOf: [
            NTFSAccessPaths.appBundledToolchainBinPath,
            NTFSAccessPaths.appBundledToolchainSbinPath,
            NTFSAccessPaths.managedToolchainBinPath,
            NTFSAccessPaths.managedToolchainSbinPath,
            "/opt/homebrew/bin",
            "/usr/local/bin"
        ])

        var seen = Set<String>()
        return directories.filter { seen.insert($0).inserted }
    }

    public static func unsafeToolchainLookupAllowed(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[unsafeToolchainLookupFlag] == "1"
    }

    static func trustedToolPathRejectionReason(
        _ path: String,
        binaryName: String? = nil,
        validateCompanionLibrary: Bool = false
    ) -> String? {
        if let binaryName,
           URL(fileURLWithPath: path).lastPathComponent != binaryName {
            return "expected binary named \(binaryName)"
        }
        if let reason = trustedPathComponentRejectionReason(path, expectedType: .regularFile, requiresExecutable: true) {
            return reason
        }
        if let reason = trustedAncestorDirectoriesRejectionReason(for: path) {
            return reason
        }
        if validateCompanionLibrary,
           let libraryPath = companionLibraryPath(forToolPath: path),
           let reason = trustedPathComponentRejectionReason(libraryPath, expectedType: .regularFile, requiresExecutable: false)
            ?? trustedAncestorDirectoriesRejectionReason(for: libraryPath) {
            return "companion library \(libraryPath) is not trusted: \(reason)"
        }
        return nil
    }

    public static func isTrustedToolPath(
        _ path: String,
        binaryName: String? = nil
    ) -> Bool {
        trustedToolPathRejectionReason(
            path,
            binaryName: binaryName,
            validateCompanionLibrary: binaryName.map(ntfsToolNamesRequiringLibrary.contains) ?? false
        ) == nil
    }

    private enum TrustedPathType {
        case regularFile
        case directory
    }

    private static func trustedPathComponentRejectionReason(
        _ path: String,
        expectedType: TrustedPathType,
        requiresExecutable: Bool
    ) -> String? {
        var metadata = stat()
        guard lstat(path, &metadata) == 0 else {
            return "path does not exist"
        }

        let type = metadata.st_mode & S_IFMT
        if type == S_IFLNK {
            return "path is a symlink"
        }

        switch expectedType {
        case .regularFile:
            guard type == S_IFREG else {
                return "path is not a regular file"
            }
        case .directory:
            guard type == S_IFDIR else {
                return "path is not a directory"
            }
        }

        guard metadata.st_uid == 0 else {
            return "owner uid \(metadata.st_uid) is not root"
        }
        guard (metadata.st_mode & 0o022) == 0 else {
            return String(format: "mode %o is group/world-writable", metadata.st_mode & 0o777)
        }
        if requiresExecutable {
            guard (metadata.st_mode & 0o111) != 0 else {
                return String(format: "mode %o is not executable", metadata.st_mode & 0o777)
            }
        }
        return nil
    }

    private static func trustedAncestorDirectoriesRejectionReason(for path: String) -> String? {
        var current = URL(fileURLWithPath: path).deletingLastPathComponent().standardized.path
        while !current.isEmpty && current != "/" {
            if let reason = trustedPathComponentRejectionReason(current, expectedType: .directory, requiresExecutable: false) {
                return "directory \(current) is not trusted: \(reason)"
            }
            let parent = URL(fileURLWithPath: current).deletingLastPathComponent().standardized.path
            if parent == current {
                break
            }
            current = parent
        }
        return nil
    }

    private static func companionLibraryPath(forToolPath path: String) -> String? {
        let toolURL = URL(fileURLWithPath: path)
        let toolDirectory = toolURL.deletingLastPathComponent()
        let directoryName = toolDirectory.lastPathComponent
        guard directoryName == "bin" || directoryName == "sbin" else {
            return nil
        }
        return toolDirectory
            .deletingLastPathComponent()
            .appendingPathComponent("lib/libntfs-3g.89.dylib")
            .path
    }

    static func installedMacFUSEVersion(forHelperPath helperPath: String?) -> String? {
        guard let helperPath else {
            return nil
        }

        var candidates: [URL] = []
        var seen = Set<String>()
        for helperURL in [
            URL(fileURLWithPath: helperPath).standardized,
            URL(fileURLWithPath: helperPath).resolvingSymlinksInPath().standardized
        ] {
            var directory = helperURL.deletingLastPathComponent()
            for _ in 0..<8 where directory.path != "/" {
                let candidate = directory.appendingPathComponent("Info.plist")
                if seen.insert(candidate.path).inserted {
                    candidates.append(candidate)
                }
                let parent = directory.deletingLastPathComponent()
                if parent.path == directory.path {
                    break
                }
                directory = parent
            }
        }

        for infoPlistPath in candidates {
            guard let data = FileManager.default.contents(atPath: infoPlistPath.path),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let identifier = plist["CFBundleIdentifier"] as? String,
                  identifier.localizedCaseInsensitiveContains("macfuse") else {
                continue
            }

            for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
                if let version = plist[key] as? String,
                   let normalized = normalizedVersion(version) {
                    return normalized
                }
            }
        }
        return nil
    }

    static func parseMacFUSERuntime(output: String, status: Int32) -> MacFUSERuntimeProbe {
        guard status == 0 else {
            return MacFUSERuntimeProbe(isLoaded: nil, version: nil, versionIsAuthoritative: false)
        }

        guard let line = output
            .split(separator: "\n")
            .map(String.init)
            .first(where: { line in
                let lowercased = line.lowercased()
                return lowercased.contains("io.macfuse.filesystems.macfuse")
                    || lowercased.contains("org.filesystems.macfuse")
            }) else {
            return MacFUSERuntimeProbe(isLoaded: false, version: nil)
        }

        let version: String? = {
            guard let open = line.firstIndex(of: "("),
                  let close = line[open...].firstIndex(of: ")"),
                  open < close else {
                return nil
            }
            return normalizedVersion(String(line[line.index(after: open)..<close]))
        }()
        return MacFUSERuntimeProbe(isLoaded: true, version: version)
    }

    static func parseMacFUSEActiveAuxKCVersion(output: String, status: Int32) -> String? {
        guard status == 0,
              let line = output
                .split(separator: "\n")
                .map(String.init)
                .first(where: { line in
                    let lowercased = line.lowercased()
                    return lowercased.contains("io.macfuse.filesystems.macfuse")
                        || lowercased.contains("org.filesystems.macfuse")
                }) else {
            return nil
        }

        let fields = line.split(whereSeparator: { $0.isWhitespace })
        guard fields.count >= 2 else {
            return nil
        }
        return normalizedVersion(String(fields[1]).trimmingCharacters(in: CharacterSet(charactersIn: "()")))
    }

    static func parseActiveAuxKCPath(output: String, status: Int32) -> String? {
        guard status == 0 else {
            return nil
        }
        let prefix = "auxiliary kext collection at "
        guard let line = output
            .split(separator: "\n")
            .map(String.init)
            .first(where: { $0.hasPrefix(prefix) }),
              let metadataStart = line.range(of: " (", options: .backwards) else {
            return nil
        }
        let path = String(line[line.index(line.startIndex, offsetBy: prefix.count)..<metadataStart.lowerBound])
        return path.hasPrefix("/") ? path : nil
    }

    private static func detectMacFUSERuntime() -> MacFUSERuntimeProbe {
        guard let result = try? Shell.run("/usr/sbin/kextstat", []) else {
            return MacFUSERuntimeProbe(isLoaded: nil, version: nil, versionIsAuthoritative: false)
        }
        return parseMacFUSERuntime(output: result.stdout, status: result.status)
    }

    static func macFUSERuntimeIsLoaded() -> Bool? {
        detectMacFUSERuntime().isLoaded
    }

    private static func detectMacFUSEActiveAuxKCVersion() -> String? {
        inspectMacFUSEActiveAuxKCVersion()
    }

    private static func inspectMacFUSEActiveAuxKCVersion() -> String? {
        if let metadata = try? Shell.run(
            "/usr/bin/kmutil",
            ["inspect", "--show-collection-metadata"],
            timeout: 8
        ), let activeAuxKC = parseActiveAuxKCPath(
            output: metadata.stdout + "\n" + metadata.stderr,
            status: metadata.status
        ), FileManager.default.fileExists(atPath: activeAuxKC),
           let result = try? Shell.run(
            "/usr/bin/kmutil",
            ["inspect", "-A", activeAuxKC, "--show-extension-info", "--no-header"],
            timeout: 8
           ), result.status == 0 {
            return parseMacFUSEActiveAuxKCVersion(
                output: result.stdout + "\n" + result.stderr,
                status: result.status
            )
        }

        let fallbackCandidates = [
            "/private/var/db/KernelExtensionManagement/KernelCollections/AuxiliaryKernelCollection.kc",
            "/Library/KernelCollections/AuxiliaryKernelExtensions.kc",
            "/System/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
        ]
        guard let activeAuxKC = fallbackCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let result = try? Shell.run(
                "/usr/bin/kmutil",
                ["inspect", "-A", activeAuxKC, "--show-extension-info", "--no-header"],
                timeout: 8
              ) else {
            return nil
        }
        return parseMacFUSEActiveAuxKCVersion(
            output: result.stdout + "\n" + result.stderr,
            status: result.status
        )
    }

    private static func macFUSEReadiness(
        helperPath: String?,
        installedVersion: String?,
        activeAuxKCVersion: String?,
        runtime: MacFUSERuntimeProbe
    ) -> MacFUSEReadiness {
        guard helperPath != nil else {
            return .notInstalled
        }
        guard let isLoaded = runtime.isLoaded else {
            return .runtimeUnknown
        }
        guard isLoaded else {
            guard let installedVersion, let activeAuxKCVersion else {
                return .installedNotLoaded
            }
            return installedVersion == activeAuxKCVersion ? .ready : .restartRequired
        }
        guard runtime.versionIsAuthoritative else {
            return .ready
        }
        guard let installedVersion,
              let loadedVersion = runtime.version else {
            return .ready
        }
        return installedVersion == loadedVersion ? .ready : .versionMismatch
    }

    private static func normalizedVersion(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func versionDescription(_ version: String?) -> String {
        version.map { " version \($0)" } ?? " version unknown"
    }

    private static func installedAppSignatureDescription() -> String {
        signatureDescription(forPath: NTFSAccessPaths.appBundlePath, missingDescription: "not installed")
    }

    static func signatureDescription(forPath path: String?, missingDescription: String = "not running") -> String {
        guard let path, FileManager.default.fileExists(atPath: path) else {
            return missingDescription
        }

        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, SecCSFlags(), &code) == errSecSuccess,
              let code else {
            return "unknown"
        }

        // Display metadata only. Privileged client validation remains in XPCClientTrust.
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let information else {
            return "unknown"
        }
        let metadata = information as NSDictionary
        guard metadata[kSecCodeInfoIdentifier] is String else {
            return "unknown"
        }
        if let flags = metadata[kSecCodeInfoFlags] as? NSNumber,
           SecCodeSignatureFlags(rawValue: flags.uint32Value).contains(.adhoc) {
            return "adhoc"
        }
        if let certificates = metadata[kSecCodeInfoCertificates] as? [SecCertificate],
           let signer = certificates.first {
            var name: CFString?
            if SecCertificateCopyCommonName(signer, &name) == errSecSuccess, let name {
                return "Authority=\(name)"
            }
        }
        if let team = metadata[kSecCodeInfoTeamIdentifier] as? String {
            return "TeamIdentifier=\(team)"
        }
        return "TeamIdentifier=not set"
    }

    private static func runningMountDaemonProgramPath() -> String? {
        if isCurrentMountDaemonInvocation() {
            return NTFSAccessPaths.privilegedRuntimeExecutablePath
        }

        if let result = try? Shell.run("/bin/launchctl", ["print", "system/com.ntfsaccess.mountd"], timeout: 8),
           let program = parseRunningMountDaemonProgram(
               output: result.stdout + "\n" + result.stderr,
               status: result.status
           ) {
            return program
        }

        guard let result = try? Shell.run("/bin/ps", ["-axo", "pid=,command="], timeout: 8) else {
            return nil
        }
        return parseMountDaemonProcessList(output: result.stdout + "\n" + result.stderr, status: result.status)
    }

    static func parseRunningMountDaemonProgram(output: String, status: Int32) -> String? {
        guard status == 0 else {
            return nil
        }

        var state: String?
        var pid: String?
        var program: String?
        for line in output.split(separator: "\n").map(String.init) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("state = ") {
                state = String(trimmed.dropFirst("state = ".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if trimmed.hasPrefix("pid = ") {
                pid = String(trimmed.dropFirst("pid = ".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if trimmed.hasPrefix("program = ") {
                program = String(trimmed.dropFirst("program = ".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        guard state == "running",
              let pid,
              Int(pid) != nil,
              let program,
              !program.isEmpty else {
            return nil
        }
        return program
    }

    static func parseMountDaemonProcessList(output: String, status: Int32) -> String? {
        guard status == 0 else {
            return nil
        }

        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard fields.count >= 3,
                  Int(fields[0]) != nil,
                  fields[1] == NTFSAccessPaths.privilegedRuntimeExecutablePath,
                  fields.dropFirst(2).contains("--mountd") else {
                continue
            }
            return NTFSAccessPaths.privilegedRuntimeExecutablePath
        }
        return nil
    }

    static func isCurrentMountDaemonInvocation(
        executablePath: String? = ProcessInfo.processInfo.arguments.first,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        executablePath == NTFSAccessPaths.privilegedRuntimeExecutablePath
            && arguments.dropFirst().contains("--mountd")
    }

    private static func installedMountWrapperUsesAppHelper() -> Bool {
        let wrapperPath = "\(NTFSAccessPaths.formatterResourcesPath)/mount_ntfsaccess"
        guard let data = FileManager.default.contents(atPath: wrapperPath),
              let source = String(data: data, encoding: .utf8) else {
            return false
        }

        return source.contains(NTFSAccessPaths.privilegedRuntimeExecutablePath)
            && source.contains("--mount-helper")
    }

    private static func normalizedArchitecture(_ architecture: String) -> String {
        let trimmed = architecture.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "unknown" : trimmed
    }

    private static func resolvedArchitecture(_ architecture: String) -> String {
        let trimmed = architecture.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }

        return currentMachineArchitecture()
    }
}
