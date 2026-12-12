@testable import NTFSAccessCore
import XCTest

final class DependencyCheckerTests: XCTestCase {
    func testSignatureDescriptionDistinguishesMissingUnsignedAndAdHocWithoutSubprocesses() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("signature-fixture")
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: executable.path)
        _ = try Shell.runChecked("/usr/bin/codesign", ["--remove-signature", executable.path], timeout: 8)
        let beforeUnsigned = Shell.runtimeMetrics.snapshot()
        XCTAssertEqual(DependencyChecker.signatureDescription(forPath: executable.path), "unknown")
        XCTAssertEqual(DependencyChecker.signatureDescription(forPath: nil), "not running")
        XCTAssertEqual(
            DependencyChecker.signatureDescription(forPath: directory.appendingPathComponent("missing").path, missingDescription: "not installed"),
            "not installed"
        )
        XCTAssertEqual(Shell.runtimeMetrics.snapshot().delta(from: beforeUnsigned).commandCount, 0)

        _ = try Shell.runChecked("/usr/bin/codesign", ["--force", "--timestamp=none", "--sign", "-", executable.path], timeout: 8)
        let beforeAdHoc = Shell.runtimeMetrics.snapshot()
        XCTAssertEqual(DependencyChecker.signatureDescription(forPath: executable.path), "adhoc")
        XCTAssertEqual(Shell.runtimeMetrics.snapshot().delta(from: beforeAdHoc).commandCount, 0)
    }

    func testSignatureDescriptionMatchesSystemCertificateAuthority() throws {
        let metadata = try Shell.runChecked("/usr/bin/codesign", ["-dv", "--verbose=2", "/usr/bin/true"], timeout: 8)
        let authority = try XCTUnwrap(metadata.stderr.split(separator: "\n").first { $0.hasPrefix("Authority=") })
        let before = Shell.runtimeMetrics.snapshot()
        XCTAssertEqual(DependencyChecker.signatureDescription(forPath: "/usr/bin/true"), String(authority))
        XCTAssertEqual(Shell.runtimeMetrics.snapshot().delta(from: before).commandCount, 0)
    }

    func testFormatterInventoryIsSharedWithinReportAndRefreshedForNextReport() {
        var calls = 0
        let listing = {
            calls += 1
            return calls == 1 ? """
                PERSONALITY                 USER VISIBLE NAME
                --------------------------------------------------
                NTFS Access                 Windows NT File System (NTFS Access)
                ThirdParty NTFS             Third-party NTFS
                ThirdParty NTFS             Third-party NTFS
                APFS                        Apple File System
                """ : "APFS                        Apple File System"
        }

        let first = dependencyReport(formatterListingProvider: listing)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(first.formatterPersonalityRegistered)
        XCTAssertEqual(first.detectedNTFSPersonalities, ["NTFS Access", "ThirdParty NTFS"])
        XCTAssertTrue(first.advisoryNotes.contains { $0.contains("ThirdParty NTFS") })

        let second = dependencyReport(formatterListingProvider: listing)
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(second.formatterPersonalityRegistered)
        XCTAssertTrue(second.detectedNTFSPersonalities.isEmpty)
        XCTAssertTrue(second.formatIssues.contains { $0.contains("not visible") })
    }

    func testFailedFormatterInventoryIsNotRetriedInsideReportOrRetainedAcrossReports() {
        var calls = 0
        let listing = { () throws -> String in
            calls += 1
            if calls == 1 { throw AppError(message: "diskutil timed out") }
            return "NTFS Access                 Windows NT File System (NTFS Access)"
        }

        let failed = dependencyReport(formatterListingProvider: listing)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(failed.formatterPersonalityRegistered)
        XCTAssertTrue(failed.detectedNTFSPersonalities.isEmpty)
        XCTAssertTrue(failed.formatIssues.contains { $0.contains("not visible") })

        let recovered = dependencyReport(formatterListingProvider: listing)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(recovered.formatterPersonalityRegistered)
        XCTAssertEqual(recovered.detectedNTFSPersonalities, ["NTFS Access"])
    }

    func testDefaultToolSearchPrefersAppBundledToolchainBeforeLibraryToolchain() {
        let directories = DependencyChecker.toolSearchDirectories(environment: [:])

        XCTAssertLessThan(
            try XCTUnwrap(directories.firstIndex(of: NTFSAccessPaths.appBundledToolchainBinPath)),
            try XCTUnwrap(directories.firstIndex(of: NTFSAccessPaths.managedToolchainBinPath))
        )
        XCTAssertLessThan(
            try XCTUnwrap(directories.firstIndex(of: NTFSAccessPaths.appBundledToolchainSbinPath)),
            try XCTUnwrap(directories.firstIndex(of: NTFSAccessPaths.managedToolchainSbinPath))
        )
    }

    func testPrivilegedToolSearchIgnoresEnvironmentOverridesByDefault() {
        let directories = DependencyChecker.toolSearchDirectories(
            environment: [
                "NTFSACCESS_TOOLCHAIN_BIN": "/tmp/evil-bin",
                "NTFSACCESS_TOOLCHAIN_ROOT": "/tmp/evil-root"
            ],
            allowUnsafeOverrides: false
        )

        XCTAssertFalse(directories.contains("/tmp/evil-bin"))
        XCTAssertFalse(directories.contains("/tmp/evil-root/bin"))
        XCTAssertFalse(directories.contains("/tmp/evil-root/sbin"))
        XCTAssertEqual(directories.first, NTFSAccessPaths.appBundledToolchainBinPath)
    }

    func testToolSearchUsesEnvironmentOverridesOnlyWithExplicitUnsafeFlag() {
        let directories = DependencyChecker.toolSearchDirectories(
            environment: [
                "NTFSACCESS_ALLOW_UNSAFE_TOOLCHAIN_LOOKUP": "1",
                "NTFSACCESS_TOOLCHAIN_BIN": "/tmp/dev-bin",
                "NTFSACCESS_TOOLCHAIN_ROOT": "/tmp/dev-root"
            ]
        )

        XCTAssertEqual(directories.prefix(3), ["/tmp/dev-bin", "/tmp/dev-root/bin", "/tmp/dev-root/sbin"])
    }

    func testPrivilegedResolverRejectsUserWritableToolPathWithDiagnostic() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let tool = temporaryDirectory.appendingPathComponent("ntfs-3g")
        FileManager.default.createFile(atPath: tool.path, contents: Data())
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        let resolution = DependencyChecker.resolveBinaryDetailed(
            named: "ntfs-3g",
            includePATHLookup: false,
            fallbackDirectories: [temporaryDirectory.path],
            environment: [:],
            privilegedRuntime: true
        )

        XCTAssertNotEqual(resolution.path, tool.path)
        XCTAssertTrue(resolution.rejectionMessages.contains { message in
            message.contains("Rejected ntfs-3g")
                && (message.contains("owner uid") || message.contains("directory"))
        }, resolution.rejectionMessages.joined(separator: "\n"))
    }

    func testPrivilegedResolverRejectsNTFSToolWithoutTrustedCompanionLibrary() {
        if FileManager.default.fileExists(atPath: "/usr/bin/true") {
            let rejection = DependencyChecker.trustedToolPathRejectionReason(
                "/usr/bin/true",
                validateCompanionLibrary: true
            )

            XCTAssertNotNil(rejection)
            XCTAssertTrue(rejection?.contains("companion library") == true, rejection ?? "")
            XCTAssertTrue(rejection?.contains("libntfs-3g.89.dylib") == true, rejection ?? "")
        }
    }

    func testBinaryResolutionCacheReusesOneTrustResolutionForSameLookup() {
        var cache = DependencyChecker.BinaryResolutionCache()
        var calls = 0
        let resolver = {
            calls += 1
            return DependencyChecker.BinaryResolution(
                path: "/Library/NTFSAccess/toolchain/bin/ntfs-3g",
                rejectionMessages: []
            )
        }

        let first = cache.resolve(
            named: "ntfs-3g",
            includePATHLookup: true,
            fallbackDirectories: [],
            resolver: resolver
        )
        let second = cache.resolve(
            named: "ntfs-3g",
            includePATHLookup: true,
            fallbackDirectories: [],
            resolver: resolver
        )

        XCTAssertEqual(calls, 1)
        XCTAssertEqual(first.path, second.path)
        XCTAssertEqual(first.rejectionMessages, second.rejectionMessages)
    }

    func testMacFUSEActiveAuxiliaryKernelCollectionIsNotCachedForProcessLifetime() throws {
        let source = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Sources/NTFSAccessCore/DependencyChecker.swift"),
            encoding: .utf8
        )

        XCTAssertFalse(source.contains("activeAuxKCVersionForCurrentBoot"))
        XCTAssertTrue(source.contains("inspectMacFUSEActiveAuxKCVersion()"))
    }

    func testConfirmedUnloadedMacFUSERuntimeBlocksMountReadiness() {
        let report = dependencyReport(
            macFUSEKernelLoaded: { false },
            macFUSEInstalledVersionProvider: { _ in "5.2.0" }
        )

        XCTAssertEqual(report.macFUSEReadiness, .installedNotLoaded)
        XCTAssertTrue(
            report.mountIssues.contains {
                $0.localizedCaseInsensitiveContains("macFUSE installed files")
                    && $0.localizedCaseInsensitiveContains("not loaded")
                    && $0.localizedCaseInsensitiveContains("reboot")
            }
        )
        XCTAssertFalse(report.mountReady)
    }

    func testMissingMountDaemonBlocksMountReadiness() {
        let report = dependencyReport(runningMountDaemonProgramProvider: { nil })

        XCTAssertFalse(report.mountReady)
        XCTAssertTrue(report.mountIssues.contains { issue in
            issue.localizedCaseInsensitiveContains("mount daemon")
                && issue.localizedCaseInsensitiveContains("not running")
        })
    }

    func testInstalledMountDaemonInvocationIsRecognizedWithoutSelfQueryingLaunchd() {
        XCTAssertTrue(
            DependencyChecker.isCurrentMountDaemonInvocation(
                executablePath: NTFSAccessPaths.privilegedRuntimeExecutablePath,
                arguments: [NTFSAccessPaths.privilegedRuntimeExecutablePath, "--mountd"]
            )
        )
        XCTAssertFalse(
            DependencyChecker.isCurrentMountDaemonInvocation(
                executablePath: NTFSAccessPaths.privilegedRuntimeExecutablePath,
                arguments: [NTFSAccessPaths.privilegedRuntimeExecutablePath]
            )
        )
        XCTAssertFalse(
            DependencyChecker.isCurrentMountDaemonInvocation(
                executablePath: NTFSAccessPaths.appBundlePath + "/Contents/MacOS/NTFSMenuApp",
                arguments: [NTFSAccessPaths.appBundlePath + "/Contents/MacOS/NTFSMenuApp", "--mountd"]
            )
        )
    }

    func testRunningMountDaemonParserRequiresRunningJobAndValidPid() {
        let output = """
        system/com.ntfsaccess.mountd = {
            state = running
            pid = 20880
            program = /Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp
        }
        """

        XCTAssertEqual(
            DependencyChecker.parseRunningMountDaemonProgram(output: output, status: 0),
            NTFSAccessPaths.privilegedRuntimeExecutablePath
        )
        XCTAssertNil(
            DependencyChecker.parseRunningMountDaemonProgram(
                output: output.replacingOccurrences(of: "state = running", with: "state = waiting"),
                status: 0
            )
        )
        XCTAssertNil(DependencyChecker.parseRunningMountDaemonProgram(output: output, status: 1))
    }

    func testMountDaemonProcessListParserAcceptsOnlyExactRuntimeInvocation() {
        let output = """
          20880 /Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp --mountd
          21294 /Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp
          21900 /Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp --mount-helper /dev/disk4s2
        """

        XCTAssertEqual(
            DependencyChecker.parseMountDaemonProcessList(output: output, status: 0),
            NTFSAccessPaths.privilegedRuntimeExecutablePath
        )
        XCTAssertNil(DependencyChecker.parseMountDaemonProcessList(output: output, status: 1))
        XCTAssertNil(
            DependencyChecker.parseMountDaemonProcessList(
                output: "20880 /Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp",
                status: 0
            )
        )
    }

    func testUnloadedMacFUSERuntimeWithMatchingActiveAuxKCAllowsFirstUseActivation() {
        let report = dependencyReport(
            macFUSEKernelLoaded: { false },
            macFUSEInstalledVersionProvider: { _ in "5.3.3" },
            macFUSEActiveAuxKCVersionProvider: { "5.3.3" }
        )

        XCTAssertEqual(report.macFUSEActiveAuxKCVersion, "5.3.3")
        XCTAssertEqual(report.macFUSEReadiness, .ready)
        XCTAssertTrue(report.mountReady)
        XCTAssertTrue(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("boot image")
                && note.localizedCaseInsensitiveContains("first mount")
        })
    }

    func testUnloadedMacFUSERuntimeWithOlderActiveAuxKCRequiresRestart() {
        let report = dependencyReport(
            macFUSEKernelLoaded: { false },
            macFUSEInstalledVersionProvider: { _ in "5.3.3" },
            macFUSEActiveAuxKCVersionProvider: { "5.1.3" }
        )

        XCTAssertEqual(report.macFUSEActiveAuxKCVersion, "5.1.3")
        XCTAssertEqual(report.macFUSEReadiness, .restartRequired)
        XCTAssertFalse(report.mountReady)
        XCTAssertTrue(report.mountIssues.contains { issue in
            issue.localizedCaseInsensitiveContains("active boot image")
                && issue.localizedCaseInsensitiveContains("5.1.3")
                && issue.localizedCaseInsensitiveContains("5.3.3")
                && issue.localizedCaseInsensitiveContains("restart")
        })
    }

    func testUnavailableMacFUSERuntimeProbeIsAdvisory() {
        let report = dependencyReport(
            macFUSERuntimeProvider: {
                DependencyChecker.MacFUSERuntimeProbe(
                    isLoaded: nil,
                    version: nil,
                    versionIsAuthoritative: false
                )
            }
        )

        XCTAssertEqual(report.macFUSEReadiness, .runtimeUnknown)
        XCTAssertTrue(report.mountReady)
        XCTAssertTrue(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("could not be inspected")
                && note.localizedCaseInsensitiveContains("mount attempt")
        })
    }

    func testLoadedMacFUSEWithoutInstalledVersionMetadataDoesNotFalseBlock() {
        let report = dependencyReport(
            macFUSERuntimeProvider: {
                DependencyChecker.MacFUSERuntimeProbe(isLoaded: true, version: "5.3.3")
            },
            macFUSEInstalledVersionProvider: { _ in nil }
        )

        XCTAssertEqual(report.macFUSEReadiness, .ready)
        XCTAssertTrue(report.mountReady)
        XCTAssertTrue(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("version metadata")
                && note.localizedCaseInsensitiveContains("mount attempt")
        })
    }

    func testMacFUSEVersionSkewBlocksMountReadinessWithRecoveryGuidance() {
        let report = dependencyReport(
            macFUSERuntimeProvider: {
                DependencyChecker.MacFUSERuntimeProbe(isLoaded: true, version: "5.1.3")
            },
            macFUSEInstalledVersionProvider: { _ in "5.2.0" }
        )

        XCTAssertEqual(report.macFUSEInstalledVersion, "5.2.0")
        XCTAssertEqual(report.macFUSELoadedVersion, "5.1.3")
        XCTAssertEqual(report.macFUSEReadiness, MacFUSEReadiness.versionMismatch)
        XCTAssertFalse(report.mountReady)
        XCTAssertTrue(report.mountIssues.contains { issue in
            issue.localizedCaseInsensitiveContains("version mismatch")
                && issue.localizedCaseInsensitiveContains("reboot")
                && issue.localizedCaseInsensitiveContains("5.2.0")
                && issue.localizedCaseInsensitiveContains("5.1.3")
        })
    }

    func testMacFUSERuntimeParserSeparatesLoadedRuntimeFromInstalledFiles() {
        let loaded = DependencyChecker.parseMacFUSERuntime(
            output: "  265    0 0 0x1830 0x1830 io.macfuse.filesystems.macfuse.25 (5.1.3) UUID",
            status: 0
        )
        XCTAssertEqual(loaded.isLoaded, true)
        XCTAssertEqual(loaded.version, "5.1.3")
        XCTAssertTrue(loaded.versionIsAuthoritative)

        let absent = DependencyChecker.parseMacFUSERuntime(
            output: "Index Refs Address Size Wired Name (Version) UUID",
            status: 0
        )
        XCTAssertEqual(absent.isLoaded, false)
        XCTAssertNil(absent.version)

        let unavailable = DependencyChecker.parseMacFUSERuntime(output: "not permitted", status: 1)
        XCTAssertNil(unavailable.isLoaded)
        XCTAssertFalse(unavailable.versionIsAuthoritative)
    }

    func testMacFUSEActiveAuxKCParserReadsVersionWithoutTreatingMissingEntryAsFailure() {
        let present = DependencyChecker.parseMacFUSEActiveAuxKCVersion(
            output: "io.macfuse.filesystems.macfuse.25\t5.3.3\t/Library/StagedExtensions/macfuse.kext",
            status: 0
        )
        XCTAssertEqual(present, "5.3.3")

        let absent = DependencyChecker.parseMacFUSEActiveAuxKCVersion(
            output: "com.apple.driver.AppleMobileDevice\t4.0\t/Library/Apple/AppleMobileDevice.kext",
            status: 0
        )
        XCTAssertNil(absent)

        let unavailable = DependencyChecker.parseMacFUSEActiveAuxKCVersion(
            output: "permission denied",
            status: 1
        )
        XCTAssertNil(unavailable)
    }

    func testActiveAuxKCPathParserUsesTheBootSelectedPrebootCollection() {
        let output = """
        boot kernel collection at /System/Volumes/Preboot/boot/kernelcache (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE):
        auxiliary kext collection at /System/Volumes/Preboot/boot/kernelcache.auxkc.1234 (11111111-2222-3333-4444-555555555555):
        """

        XCTAssertEqual(
            DependencyChecker.parseActiveAuxKCPath(output: output, status: 0),
            "/System/Volumes/Preboot/boot/kernelcache.auxkc.1234"
        )
        XCTAssertNil(DependencyChecker.parseActiveAuxKCPath(output: output, status: 1))
        XCTAssertNil(DependencyChecker.parseActiveAuxKCPath(
            output: "auxiliary kext collection at relative/path (UUID):",
            status: 0
        ))
    }

    func testInstalledMacFUSEVersionResolvesSymlinkedHelperBundle() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let contents = temporaryDirectory.appendingPathComponent("macfuse.fs/Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let bin = temporaryDirectory.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)

        let helper = resources.appendingPathComponent("mount_macfuse")
        FileManager.default.createFile(atPath: helper.path, contents: Data())
        let plist = try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleIdentifier": "io.macfuse.filesystems.fs.macfuse",
                "CFBundleShortVersionString": "5.3.3"
            ],
            format: .xml,
            options: 0
        )
        try plist.write(to: contents.appendingPathComponent("Info.plist"))

        let symlink = bin.appendingPathComponent("mount_macfuse")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: helper)

        XCTAssertEqual(
            DependencyChecker.installedMacFUSEVersion(forHelperPath: symlink.path),
            "5.3.3"
        )
    }

    func testEmptyArchitectureProbeFallsBackWithoutBlockingMountReadiness() {
        let report = dependencyReport(architectureProvider: { "" })

        XCTAssertFalse(report.architecture.isEmpty)
        XCTAssertFalse(
            report.mountIssues.contains { $0.localizedCaseInsensitiveContains("detected architecture:") }
        )
    }

    func testMissingWriteSafetyProbeIsStrongAdvisoryWhenMountBackendExists() {
        let report = dependencyReport(
            toolResolver: { binary, _, _ in
                switch binary {
                case "ntfs-3g":
                    return "/tmp/ntfs-3g"
                case "mount_macfuse":
                    return "/tmp/mount_macfuse"
                case "mkntfs":
                    return "/tmp/mkntfs"
                case "ntfsfix":
                    return "/tmp/ntfsfix"
                default:
                    return nil
                }
            }
        )

        XCTAssertNil(report.ntfs3gProbePath)
        XCTAssertFalse(report.mountIssues.contains { $0.localizedCaseInsensitiveContains("ntfs-3g.probe") })
        XCTAssertTrue(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("ntfs-3g.probe not found")
                && note.localizedCaseInsensitiveContains("refuse writable mounts")
        })
    }

    func testAdHocInstalledAppWarnsThatFullDiskAccessMayNeedFreshApproval() {
        let report = dependencyReport(installedAppSignatureProvider: { "adhoc" })

        XCTAssertTrue(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("ad-hoc signed")
                && note.localizedCaseInsensitiveContains("removing and re-adding")
                && note.localizedCaseInsensitiveContains("/Applications/NTFS Access.app")
        })
    }

    func testStableLocalSigningIdentityDoesNotPromisePermanentFullDiskAccess() {
        let report = dependencyReport(installedAppSignatureProvider: { "Authority=NTFS Access Local Signing" })

        XCTAssertTrue(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("stable local signing identity")
                && note.localizedCaseInsensitiveContains("may still require fresh approval")
        })
        XCTAssertFalse(report.advisoryNotes.contains { note in
            note.localizedCaseInsensitiveContains("ad-hoc signed")
        })
    }

    func testFormatterProbeOrdersExposeInstalledFilesystemBundlePriority() throws {
        let probeOrders = FileSystemPersonalityInspector.formatterProbeOrders(
            infoPlistPath: repositoryRoot()
                .appendingPathComponent("Packaging/Filesystems/ntfsaccess.fs/Contents/Info.plist")
                .path
        )

        XCTAssertEqual(probeOrders["Windows_NTFS"], 500)
        XCTAssertEqual(probeOrders["EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"], 500)
        XCTAssertEqual(probeOrders["Partitionless"], 3500)
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-dependency-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func dependencyReport(
        requireRoot: Bool = false,
        macFUSEKernelLoaded: @escaping () -> Bool? = { true },
        architectureProvider: @escaping () -> String = { "arm64" },
        toolResolver: @escaping (String, Bool, [String]) -> String? = { binary, _, _ in
            switch binary {
            case "ntfs-3g":
                return "/Library/NTFSAccess/toolchain/bin/ntfs-3g"
            case "ntfs-3g.probe":
                return "/Library/NTFSAccess/toolchain/bin/ntfs-3g.probe"
            case "mkntfs":
                return "/Library/NTFSAccess/toolchain/sbin/mkntfs"
            case "ntfsfix":
                return "/Library/NTFSAccess/toolchain/bin/ntfsfix"
            case "ntfslabel":
                return "/Library/NTFSAccess/toolchain/bin/ntfslabel"
            case "mount_macfuse":
                return "/Library/Filesystems/macfuse.fs/Contents/Resources/mount_macfuse"
            default:
                return nil
            }
        },
        toolDiagnosticsResolver: @escaping (String, Bool, [String]) -> [String] = { _, _, _ in [] },
        formatterListingProvider: @escaping () throws -> String = {
            "NTFS Access                 Windows NT File System (NTFS Access)"
        },
        installedAppSignatureProvider: @escaping () -> String = { "signed" },
        runningMountDaemonProgramProvider: @escaping () -> String? = {
            "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp"
        },
        macFUSERuntimeProvider: (() -> DependencyChecker.MacFUSERuntimeProbe)? = nil,
        macFUSEInstalledVersionProvider: ((String?) -> String?)? = nil,
        macFUSEActiveAuxKCVersionProvider: @escaping () -> String? = { nil }
    ) -> DependencyReport {
        DependencyChecker.run(
            requireRoot: requireRoot,
            macFUSEKernelLoaded: macFUSEKernelLoaded,
            architectureProvider: architectureProvider,
            toolResolver: toolResolver,
            toolDiagnosticsResolver: toolDiagnosticsResolver,
            formatterBundleInstalledProvider: { true },
            formatterListingProvider: formatterListingProvider,
            formatterProbeOrdersProvider: { ["Windows_NTFS": 500] },
            installedAppSignatureProvider: installedAppSignatureProvider,
            runningMountDaemonProgramProvider: runningMountDaemonProgramProvider,
            installedMountWrapperUsesAppHelperProvider: { true },
            macFUSERuntimeProvider: macFUSERuntimeProvider,
            macFUSEInstalledVersionProvider: macFUSEInstalledVersionProvider ?? { _ in "5.2.0" },
            macFUSEActiveAuxKCVersionProvider: macFUSEActiveAuxKCVersionProvider
        )
    }

}
