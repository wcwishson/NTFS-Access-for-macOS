import XCTest

final class FilesystemBundleScriptTests: XCTestCase {
    func testFilesystemBundleProbeOrderPreemptsAppleNativeNTFSMountingForNTFSLeaves() throws {
        let infoPlist = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Packaging/Filesystems/ntfsaccess.fs/Contents/Info.plist")
        let data = try Data(contentsOf: infoPlist)
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let mediaTypes = plist["FSMediaTypes"] as? [String: Any] else {
            return XCTFail("Unable to read filesystem bundle media types")
        }

        for mediaType in ["Windows_NTFS", "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"] {
            guard let entry = mediaTypes[mediaType] as? [String: Any],
                  let probeOrder = entry["FSProbeOrder"] as? Int else {
                return XCTFail("Missing FSProbeOrder for \(mediaType)")
            }
            XCTAssertGreaterThan(
                1_000,
                probeOrder,
                "NTFS Access must probe before Apple's built-in read-only NTFS personality so Finder automounts can become writable."
            )
        }

        guard let partitionless = mediaTypes["Partitionless"] as? [String: Any],
              let partitionlessProbeOrder = partitionless["FSProbeOrder"] as? Int else {
            return XCTFail("Missing FSProbeOrder for Partitionless")
        }
        XCTAssertGreaterThan(
            partitionlessProbeOrder,
            3_000,
            "Partitionless probing should remain behind Apple's broad fallback to avoid claiming whole devices too aggressively."
        )
    }

    func testMountWrapperHandlesBothArgumentOrdersAndPreservesReadOnly() throws {
        let wrapper = filesystemUtilURL().deletingLastPathComponent().appendingPathComponent("mount_ntfsaccess")
        let source = try String(contentsOf: wrapper, encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "exec \"$APP_HELPER\" --mount-helper \"$@\""))
        let adapter = String(source[..<start.lowerBound])
            .replacingOccurrences(of: "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp", with: "/usr/bin/printf")
            + #"printf '%s\n' "$@""#
        let pair = ["/dev/disk999999s2", "/Volumes/Sample Disk"]
        let identity = "ntfsaccess_attachment=ioregistry-0000000000000032"
        for (arguments, expected) in [
            (["-o", "nosuid,nodev,ro", "-o", identity] + pair, pair + ["nosuid", "nodev", "ro", identity]),
            (["-o", "rdonly"] + pair, pair + ["rdonly"]),
            (pair + ["removable", "readonly"], pair + ["removable", "readonly"])
        ] {
            let result = try run("/bin/bash", ["-c", adapter, "mount_ntfsaccess"] + arguments)
            XCTAssertEqual(result.status, 0, result.stderr)
            XCTAssertEqual(result.stdout.split(separator: "\n").map(String.init), expected)
        }
        for invalid in [["-o", "ro"], ["-o", ""] + pair, ["-o", "ro\nrw"] + pair,
                        ["-o", "rw,"] + pair, ["-o", "ro,,nosuid"] + pair,
                        ["-o", "unknown"] + pair, ["-o", "ro"] + pair + ["extra"]] {
            let result = try run("/bin/bash", ["-c", adapter, "mount_ntfsaccess"] + invalid)
            XCTAssertEqual(result.status, 64)
            XCTAssertTrue(result.stdout.isEmpty)
        }
    }

    func testUtilMountActionForwardsDeviceMountpointAndFlagsThroughThinWrapper() throws {
        let harness = try makeUtilHarness(deviceInfo: diskInfo())
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-m", "disk4s1", harness.mountPoint.path, "removable", "writable", "nosuid", "nodev"],
            environment: harness.environment
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        let forwardedArguments = try String(contentsOf: harness.mountArguments, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(
            forwardedArguments,
            ["/dev/disk4s1", harness.mountPoint.path, "removable", "writable", "nosuid", "nodev"]
        )
    }

    func testFilesystemUtilProbeDeclinesInternalAndUnclassifiedMedia() throws {
        for internalState in [Optional(true), nil] {
            let harness = try makeUtilHarness(deviceInfo: diskInfo(internal: internalState))
            defer { try? FileManager.default.removeItem(at: harness.root) }

            let result = try run(
                harness.util.path,
                ["-p", "disk4s1"],
                environment: harness.environment
            )

            XCTAssertEqual(result.status, 254, result.stderr)
            XCTAssertTrue(result.stderr.contains("NTFS Access declined probe"), result.stderr)
            XCTAssertFalse(FileManager.default.fileExists(atPath: harness.mountArguments.path))
        }
    }

    func testFilesystemUtilMountAcceptsExternalPartitionlessNTFSDevice() throws {
        let harness = try makeUtilHarness(
            requestedIdentifier: "disk4",
            deviceInfo: diskInfo(identifier: "disk4", whole: true)
        )
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-m", "disk4", harness.mountPoint.path, "removable", "writable"],
            environment: harness.environment
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        let forwardedArguments = try String(contentsOf: harness.mountArguments, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(
            forwardedArguments,
            ["/dev/disk4", harness.mountPoint.path, "removable", "writable"]
        )
    }

    func testFilesystemUtilRejectsMismatchedDeviceMetadataAndNonNTFSMounts() throws {
        let mismatchedHarness = try makeUtilHarness(deviceInfo: diskInfo(identifier: "disk5s1"))
        defer { try? FileManager.default.removeItem(at: mismatchedHarness.root) }
        let mismatched = try run(
            mismatchedHarness.util.path,
            ["-m", "disk4s1", mismatchedHarness.mountPoint.path],
            environment: mismatchedHarness.environment
        )
        XCTAssertNotEqual(mismatched.status, 0)
        XCTAssertTrue(mismatched.stderr.contains("does not match /dev/disk4s1"), mismatched.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mismatchedHarness.mountArguments.path))

        let nonNTFSHarness = try makeUtilHarness(deviceInfo: diskInfo(filesystemType: "exfat"))
        defer { try? FileManager.default.removeItem(at: nonNTFSHarness.root) }
        let nonNTFS = try run(
            nonNTFSHarness.util.path,
            ["-m", "disk4s1", nonNTFSHarness.mountPoint.path],
            environment: nonNTFSHarness.environment
        )
        XCTAssertNotEqual(nonNTFS.status, 0)
        XCTAssertTrue(nonNTFS.stderr.contains("non-NTFS"), nonNTFS.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: nonNTFSHarness.mountArguments.path))
    }

    func testFilesystemUtilRejectsMountedRepairTargetBeforeNTFSFix() throws {
        let harness = try makeUtilHarness(
            deviceInfo: diskInfo(mounted: true, mountPoint: "/Volumes/AlreadyMounted")
        )
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-y", "disk4s1"],
            environment: harness.environment
        )

        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("Refusing to repair mounted target"), result.stderr)
    }

    func testFilesystemUtilRepairPinsDescriptorAndNeverForwardsMutableDevicePath() throws {
        let source = try String(contentsOf: filesystemUtilURL(), encoding: .utf8)
        let pin = try XCTUnwrap(source.range(of: "pin_repair_device \"$device\""))
        let revalidation = try XCTUnwrap(source.range(of: "load_disk_metadata \"$device\" \"$identifier\"", range: pin.upperBound..<source.endIndex))
        let resolve = try XCTUnwrap(source.range(of: "ntfsfix=\"$(resolve_tool ntfsfix || true)\"", range: revalidation.upperBound..<source.endIndex))
        let finalVerification = try XCTUnwrap(source.range(of: "verify_pinned_repair_device \"$device\"", range: resolve.upperBound..<source.endIndex))
        let execution = try XCTUnwrap(source.range(of: "exec \"$ntfsfix\" \"/dev/fd/3\"", range: resolve.upperBound..<source.endIndex))

        XCTAssertLessThan(pin.lowerBound, revalidation.lowerBound)
        XCTAssertLessThan(revalidation.lowerBound, resolve.lowerBound)
        XCTAssertLessThan(resolve.lowerBound, finalVerification.lowerBound)
        XCTAssertLessThan(finalVerification.lowerBound, execution.lowerBound)
        XCTAssertTrue(source.contains("descriptor_identity=\"$(/usr/bin/stat -f '%d:%r:%HT' /dev/fd/3"))
        XCTAssertTrue(source.contains("descriptor_identity\" != \"$path_identity\""))
        XCTAssertTrue(source.contains("path_identity\" != \"$repair_descriptor_identity\""))
        XCTAssertTrue(source.contains("Block Device"))
        XCTAssertFalse(source.contains("exec \"$ntfsfix\" \"$device\""))
    }

    func testFilesystemUtilRepairRefusesBeforeBackendWhenTargetCannotBePinned() throws {
        let harness = try makeUtilHarness(
            requestedIdentifier: "disk999s1",
            deviceInfo: diskInfo(identifier: "disk999s1")
        )
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-y", "disk999s1"],
            environment: harness.environment
        )

        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("non-block target"), result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.mountArguments.path))
    }

    func testFilesystemUtilDerivesMountStateWhenMountedKeyIsAbsent() throws {
        let unmountedHarness = try makeUtilHarness(deviceInfo: diskInfo(mounted: nil))
        defer { try? FileManager.default.removeItem(at: unmountedHarness.root) }

        let mountResult = try run(
            unmountedHarness.util.path,
            ["-m", "disk4s1", unmountedHarness.mountPoint.path],
            environment: unmountedHarness.environment
        )
        XCTAssertEqual(mountResult.status, 0, mountResult.stderr)

        let mountedHarness = try makeUtilHarness(
            deviceInfo: diskInfo(mounted: nil, mountPoint: "/Volumes/AlreadyMounted")
        )
        defer { try? FileManager.default.removeItem(at: mountedHarness.root) }

        let repairResult = try run(
            mountedHarness.util.path,
            ["-y", "disk4s1"],
            environment: mountedHarness.environment
        )
        XCTAssertNotEqual(repairResult.status, 0)
        XCTAssertTrue(repairResult.stderr.contains("Refusing to repair mounted target"), repairResult.stderr)
    }

    func testFilesystemUtilRejectsConflictingMountedAndMountPointMetadata() throws {
        let harness = try makeUtilHarness(
            deviceInfo: diskInfo(mounted: false, mountPoint: "/Volumes/AlreadyMounted")
        )
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-m", "disk4s1", harness.mountPoint.path],
            environment: harness.environment
        )

        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("mounted-state metadata"), result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.mountArguments.path))
    }

    func testFilesystemUtilAcceptsOSInternalMediaAndRejectsConflictingInternalAliases() throws {
        var compatibleInfo = diskInfo(internal: nil, mounted: nil)
        compatibleInfo["OSInternalMedia"] = false
        let compatibleHarness = try makeUtilHarness(deviceInfo: compatibleInfo)
        defer { try? FileManager.default.removeItem(at: compatibleHarness.root) }

        let compatible = try run(
            compatibleHarness.util.path,
            ["-m", "disk4s1", compatibleHarness.mountPoint.path],
            environment: compatibleHarness.environment
        )
        XCTAssertEqual(compatible.status, 0, compatible.stderr)

        var conflictingInfo = diskInfo(internal: false)
        conflictingInfo["OSInternalMedia"] = true
        let conflictingHarness = try makeUtilHarness(deviceInfo: conflictingInfo)
        defer { try? FileManager.default.removeItem(at: conflictingHarness.root) }

        let conflicting = try run(
            conflictingHarness.util.path,
            ["-m", "disk4s1", conflictingHarness.mountPoint.path],
            environment: conflictingHarness.environment
        )
        XCTAssertNotEqual(conflicting.status, 0)
        XCTAssertTrue(conflicting.stderr.contains("internal-media metadata"), conflicting.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: conflictingHarness.mountArguments.path))
    }

    func testFilesystemUtilMutationsFailClosedForReadOnlyAndUnknownWritableMedia() throws {
        let cases: [(info: [String: Any], action: String, expected: String)] = [
            (diskInfo(writable: false), "-f", "read-only media"),
            (diskInfo(writable: nil), "-y", "writable-media state")
        ]

        for testCase in cases {
            let harness = try makeUtilHarness(deviceInfo: testCase.info)
            defer { try? FileManager.default.removeItem(at: harness.root) }
            var arguments = [testCase.action, "disk4s1"]
            if testCase.action == "-m" {
                arguments.append(harness.mountPoint.path)
            }

            let result = try run(
                harness.util.path,
                arguments,
                environment: harness.environment
            )

            XCTAssertNotEqual(result.status, 0)
            XCTAssertTrue(result.stderr.contains(testCase.expected), result.stderr)
            XCTAssertFalse(FileManager.default.fileExists(atPath: harness.mountArguments.path))
        }
    }

    func testFilesystemUtilRejectsMalformedIdentifiersAndWholeDeviceFormatting() throws {
        let harness = try makeUtilHarness(deviceInfo: diskInfo())
        defer { try? FileManager.default.removeItem(at: harness.root) }

        for identifier in ["disk4s1;touch_bad", "/dev/disk4s1;touch_bad", "disk-4s1"] {
            let result = try run(
                harness.util.path,
                ["-y", identifier],
                environment: harness.environment
            )
            XCTAssertEqual(result.status, 64, result.stderr)
            XCTAssertTrue(result.stderr.contains("Invalid disk device identifier"), result.stderr)
        }

        let wholeDeviceFormat = try run(
            harness.util.path,
            ["-f", "disk4"],
            environment: harness.environment
        )
        XCTAssertEqual(wholeDeviceFormat.status, 64, wholeDeviceFormat.stderr)
        XCTAssertTrue(wholeDeviceFormat.stderr.contains("Invalid disk device identifier"), wholeDeviceFormat.stderr)
    }

    func testFilesystemUtilAcceptsRawDevicePathsAsDiskArbitrationPassesThem() throws {
        let harness = try makeUtilHarness(deviceInfo: diskInfo())
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let probeResult = try run(
            harness.util.path,
            ["-p", "/dev/rdisk4s1", "removable", "writable"],
            environment: harness.environment
        )
        XCTAssertEqual(probeResult.status, 254, probeResult.stderr)
        XCTAssertTrue(probeResult.stderr.contains("no NTFS filesystem evidence"), probeResult.stderr)

        let repairResult = try run(
            harness.util.path,
            ["-y", "/dev/rdisk4s1"],
            environment: harness.environment
        )
        XCTAssertNotEqual(repairResult.status, 64, repairResult.stderr)
        XCTAssertFalse(repairResult.stderr.contains("Invalid disk device identifier"), repairResult.stderr)
    }

    func testFilesystemUtilUnmountRejectsWrongMountSource() throws {
        let preliminary = try makeTemporaryDirectory()
        try? FileManager.default.removeItem(at: preliminary)
        let expectedMountPoint = preliminary.appendingPathComponent("Volumes/Passport").path
        let deviceInfo = diskInfo(mounted: true, mountPoint: expectedMountPoint)
        let wrongSource = diskInfo(
            identifier: "disk5s1",
            mounted: true,
            mountPoint: expectedMountPoint
        )
        let harness = try makeUtilHarness(
            root: preliminary,
            deviceInfo: deviceInfo,
            mountInfo: wrongSource
        )
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-u", "disk4s1", harness.mountPoint.path],
            environment: harness.environment
        )

        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("does not match /dev/disk4s1"), result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.unmountArguments.path))
    }

    func testFilesystemUtilUnmountDelegatesReplacementRaceToDescriptorBoundHelper() throws {
        let preliminary = try makeTemporaryDirectory()
        try? FileManager.default.removeItem(at: preliminary)
        let expectedMountPoint = preliminary.appendingPathComponent("Volumes/Passport").path
        let deviceInfo = diskInfo(mounted: true, mountPoint: expectedMountPoint)
        let replacementInfo = diskInfo(
            identifier: "disk5s1",
            mounted: true,
            mountPoint: expectedMountPoint
        )
        let harness = try makeUtilHarness(
            root: preliminary,
            deviceInfo: deviceInfo,
            mountInfo: deviceInfo
        )
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let replacementPlist = harness.root.appendingPathComponent("replacement-mount.plist")
        try writePlist(replacementInfo, to: replacementPlist)

        let deviceTarget = try XCTUnwrap(harness.environment["NTFSACCESS_TEST_DEVICE_TARGET"])
        let mountTarget = try XCTUnwrap(harness.environment["NTFSACCESS_TEST_MOUNT_TARGET"])
        let mountPlist = try XCTUnwrap(harness.environment["NTFSACCESS_TEST_MOUNT_PLIST"])
        try """
        #!/bin/bash
        [[ "$1" == "info" && "$2" == "-plist" && "$#" -eq 3 ]] || exit 64
        if [[ "$3" == "\(deviceTarget)" ]]; then
          exec /bin/cat "\(harness.environment["NTFSACCESS_TEST_DEVICE_PLIST"]!)"
        fi
        if [[ "$3" == "\(mountTarget)" ]]; then
          /bin/cat "\(mountPlist)"
          /bin/cp "\(replacementPlist.path)" "\(mountPlist)"
          exit 0
        fi
        exit 1
        """.write(to: harness.diskutil, atomically: true, encoding: .utf8)

        try """
        #!/bin/bash
        printf '%s\n' "$@" > "\(harness.controlArguments.path)"
        current_identifier=$(/usr/bin/plutil -extract DeviceIdentifier raw -o - "\(mountPlist)")
        [[ "$current_identifier" == "disk4s1" ]] || {
          echo "descriptor-bound helper rejected replacement: $current_identifier" >&2
          exit 74
        }
        """.write(to: harness.controlTool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: harness.diskutil.path
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: harness.controlTool.path
        )

        let result = try run(
            harness.util.path,
            ["-u", "disk4s1", harness.mountPoint.path],
            environment: harness.environment
        )

        XCTAssertEqual(result.status, 74, result.stderr)
        XCTAssertTrue(result.stderr.contains("replacement"), result.stderr)
        XCTAssertEqual(
            try String(contentsOf: harness.controlArguments, encoding: .utf8)
                .split(separator: "\n")
                .map(String.init),
            ["eject-volume", "--device", "disk4s1"]
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.unmountArguments.path))
    }

    func testFilesystemUtilRejectsNestedAndSymlinkMountPaths() throws {
        let harness = try makeUtilHarness(deviceInfo: diskInfo())
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let nested = try run(
            harness.util.path,
            ["-m", "disk4s1", harness.mountPoint.appendingPathComponent("nested").path],
            environment: harness.environment
        )
        XCTAssertNotEqual(nested.status, 0)
        XCTAssertTrue(nested.stderr.contains("single safe path component"), nested.stderr)

        let symlink = harness.volumesRoot.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: harness.mountPoint)
        let linked = try run(
            harness.util.path,
            ["-m", "disk4s1", symlink.path],
            environment: harness.environment
        )
        XCTAssertNotEqual(linked.status, 0)
        XCTAssertTrue(linked.stderr.contains("Refusing symlink mount point"), linked.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.mountArguments.path))
    }

    func testFilesystemUtilShellSyntaxIsValid() throws {
        let result = try run("/bin/bash", ["-n", filesystemUtilURL().path])
        XCTAssertEqual(result.status, 0, result.stderr)
    }

    func testMountWrapperDelegatesThroughInstalledAppHelperIdentity() throws {
        let wrapper = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Packaging/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess")
        let source = try String(contentsOf: wrapper, encoding: .utf8)

        XCTAssertTrue(source.contains("/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp"))
        XCTAssertTrue(source.contains("--mount-helper"))
        XCTAssertTrue(source.contains("exec \"$APP_HELPER\" --mount-helper \"$@\""))
    }

    func testFilesystemUtilDoesNotTrustEnvironmentOrPathByDefaultForPrivilegedTools() throws {
        let util = filesystemUtilURL()
        let source = try String(contentsOf: util, encoding: .utf8)

        XCTAssertTrue(source.contains("PATH=\"/usr/bin:/bin:/usr/sbin:/sbin\""))
        XCTAssertTrue(source.contains("readonly PATH"))
        XCTAssertTrue(source.contains("NTFSACCESS_ALLOW_UNSAFE_TOOLCHAIN_LOOKUP"))
        XCTAssertTrue(source.contains("NTFSACCESS_ENABLE_UNSAFE_TEST_SYSTEM_TOOLS"))
        XCTAssertTrue(source.contains("\"$EUID\" -ne 0"))
        XCTAssertTrue(source.contains("trusted_executable"))
        XCTAssertTrue(source.contains("stat -f '%u'"))
        XCTAssertTrue(source.contains("stat -f '%Lp'"))
        XCTAssertFalse(source.contains("command -v \"$binary\" 2>/dev/null)\"; then"))
        XCTAssertFalse(source.contains("/opt/homebrew/bin/$binary"))
        XCTAssertFalse(source.contains("/usr/local/bin/$binary"))
        XCTAssertLessThan(
            try XCTUnwrap(source.range(of: "\"/Applications/NTFS Access.app/Contents/Library/NTFSAccess/toolchain/bin/$binary\"")?.lowerBound),
            try XCTUnwrap(source.range(of: "NTFSACCESS_TOOLCHAIN_BIN")?.lowerBound)
        )
    }

    func testFilesystemUtilProbePrefersTrustedToolchainProbeWithAppleFallback() throws {
        let util = filesystemUtilURL()
        let source = try String(contentsOf: util, encoding: .utf8)

        XCTAssertTrue(source.contains("/System/Library/Filesystems/ntfs.fs/Contents/Resources/$binary"))
        XCTAssertTrue(source.contains("probe_tool=\"$(resolve_tool ntfs-3g.probe || true)\""))
        XCTAssertTrue(source.contains("\"$probe_tool\" --readonly \"$device\""))
        XCTAssertTrue(source.contains("apple_probe=\"$(resolve_tool ntfs.util || true)\""))
        XCTAssertTrue(source.contains("apple_probe_args=(\"-p\" \"$identifier\")"))
        XCTAssertTrue(source.contains("\"$apple_probe\" \"${apple_probe_args[@]}\""))
        XCTAssertFalse(source.contains("\"$apple_probe\" -p \"$identifier\" \"$@\""))
        XCTAssertTrue(source.contains("NTFS Access declined probe"))
    }

    func testDiskArbitrationProbeReturnsRecognizedWithOnDiskLabel() throws {
        let source = try String(contentsOf: filesystemUtilURL(), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "volume_name=\"$(plist_optional_value \"$loaded_plist\" VolumeName)\""))
        let end = try XCTUnwrap(source.range(of: "exit \"$recognized\"", range: start.upperBound..<source.endIndex))
        let adapter = """
        set -eu
        recognized=255
        loaded_plist=unused
        info_mounted="$1"
        info_mountpoint=""
        device=/dev/null
        plist_optional_value() { printf '%s' "$NAME"; }
        resolve_tool() { [ "$1" = ntfslabel ] && printf 'read_label'; }
        read_label() { [ "$1" = --no-action ] && [ "$2" = /dev/fd/3 ] && printf 'Photo 图集'; }
        cleanup_metadata() { :; }
        """ + "\n" + String(source[start.lowerBound..<end.upperBound])
        for (mounted, name, expected) in [
            ("false", "", "Photo 图集"), ("true", "", ""), ("false", "Stale", "Photo 图集"), ("true", "My Drive", "My Drive"),
            ("true", "../test", ""), ("true", "one\ntwo", ""), ("true", "..", "")
        ] {
            let result = try run("/bin/bash", ["-c", adapter, "probe", mounted], environment: ["NAME": name])
            XCTAssertEqual(result.status, 255, result.stderr)
            XCTAssertEqual(result.stdout, expected)
        }
    }

    func testFilesystemUtilProbeDeclinesWhenProbeBackendsReportNoNTFSEvidence() throws {
        let harness = try makeUtilHarness(deviceInfo: diskInfo())
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let result = try run(
            harness.util.path,
            ["-p", "disk4s1", "removable", "writable"],
            environment: harness.environment
        )

        XCTAssertEqual(result.status, 254, result.stderr)
        XCTAssertTrue(result.stderr.contains("no NTFS filesystem evidence"), result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.mountArguments.path))
    }

    func testPreinstallChecksTrustedMacFUSEInsteadOfEnvironmentOrPath() throws {
        let preinstall = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Packaging/Scripts/preinstall")
        let source = try String(contentsOf: preinstall, encoding: .utf8)

        XCTAssertTrue(source.contains("trusted_executable"))
        XCTAssertTrue(source.contains("/Library/Filesystems/macfuse.fs/Contents/Resources/mount_macfuse"))
        XCTAssertFalse(source.contains("NTFSACCESS_TOOLCHAIN_BIN"))
        XCTAssertFalse(source.contains("NTFSACCESS_TOOLCHAIN_ROOT"))
        XCTAssertFalse(source.contains("command -v \"$binary\""))
        XCTAssertFalse(source.contains("command -v mount_macfuse"))
        XCTAssertFalse(source.contains("/opt/homebrew/bin/$binary"))
        XCTAssertFalse(source.contains("/usr/local/bin/$binary"))
    }

    func testPreinstallDoesNotBlockPackageSuppliedToolchainBeforePayloadInstall() throws {
        let preinstall = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Packaging/Scripts/preinstall")
        let source = try String(contentsOf: preinstall, encoding: .utf8)

        XCTAssertFalse(source.contains("have_ntfs3g"))
        XCTAssertFalse(source.contains("have_mkntfs"))
        XCTAssertFalse(source.contains("have_ntfsfix"))
        XCTAssertFalse(source.contains("Install macFUSE and the managed NTFS toolchain, then rerun installer."))
        XCTAssertTrue(source.contains("This package installs the managed NTFS toolchain"))
        XCTAssertTrue(source.contains("trusted_executable /Library/Filesystems/macfuse.fs/Contents/Resources/mount_macfuse"))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private struct UtilHarness {
        let root: URL
        let util: URL
        let volumesRoot: URL
        let diskutil: URL
        let controlTool: URL
        let controlArguments: URL
        let mountPoint: URL
        let mountArguments: URL
        let unmountArguments: URL
        let environment: [String: String]
    }

    private func filesystemUtilURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Packaging/Filesystems/ntfsaccess.fs/Contents/Resources/ntfsaccess.util")
    }

    private func diskInfo(
        identifier: String = "disk4s1",
        internal internalState: Bool? = false,
        whole: Bool? = false,
        writable: Bool? = true,
        mounted: Bool? = false,
        mountPoint: String? = nil,
        filesystemType: String? = "ntfs"
    ) -> [String: Any] {
        var info: [String: Any] = [
            "DeviceIdentifier": identifier,
            "DeviceNode": "/dev/\(identifier)"
        ]
        if let mounted {
            info["Mounted"] = mounted
        }
        if let internalState {
            info["Internal"] = internalState
        }
        if let whole {
            info["Whole"] = whole
        }
        if let writable {
            info["WritableMedia"] = writable
            info["MediaReadOnly"] = !writable
        }
        if let mountPoint {
            info["MountPoint"] = mountPoint
        }
        if let filesystemType {
            info["FilesystemType"] = filesystemType
            info["TypeBundleName"] = filesystemType
        }
        return info
    }

    private func makeUtilHarness(
        root requestedRoot: URL? = nil,
        requestedIdentifier: String = "disk4s1",
        deviceInfo: [String: Any],
        mountInfo: [String: Any]? = nil
    ) throws -> UtilHarness {
        let root: URL
        if let requestedRoot {
            root = requestedRoot
        } else {
            root = try makeTemporaryDirectory()
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let util = root.appendingPathComponent("ntfsaccess.util")
        try FileManager.default.copyItem(at: filesystemUtilURL(), to: util)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: util.path)

        let volumesRoot = root.appendingPathComponent("Volumes", isDirectory: true)
        let mountPoint = volumesRoot.appendingPathComponent("Passport", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        let devicePlist = root.appendingPathComponent("device.plist")
        let mountPlist = root.appendingPathComponent("mount.plist")
        try writePlist(deviceInfo, to: devicePlist)
        try writePlist(mountInfo ?? deviceInfo, to: mountPlist)

        let systemRoot = root.appendingPathComponent("system", isDirectory: true)
        let diskutil = systemRoot.appendingPathComponent("usr/sbin/diskutil")
        let umount = systemRoot.appendingPathComponent("sbin/umount")
        let controlTool = systemRoot.appendingPathComponent("usr/local/bin/ntfsaccessctl")
        try FileManager.default.createDirectory(
            at: diskutil.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: umount.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: controlTool.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        try """
        #!/bin/bash
        [[ "$1" == "info" && "$2" == "-plist" && "$#" -eq 3 ]] || exit 64
        if [[ "$3" == "$NTFSACCESS_TEST_DEVICE_TARGET" ]]; then
          exec /bin/cat "$NTFSACCESS_TEST_DEVICE_PLIST"
        fi
        if [[ "$3" == "$NTFSACCESS_TEST_MOUNT_TARGET" ]]; then
          exec /bin/cat "$NTFSACCESS_TEST_MOUNT_PLIST"
        fi
        exit 1
        """.write(to: diskutil, atomically: true, encoding: .utf8)

        let unmountArguments = root.appendingPathComponent("unmount-args.txt")
        try """
        #!/bin/bash
        printf '%s\n' "$@" > "\(unmountArguments.path)"
        """.write(to: umount, atomically: true, encoding: .utf8)

        let controlArguments = root.appendingPathComponent("control-args.txt")
        try """
        #!/bin/bash
        printf '%s\n' "$@" > "\(controlArguments.path)"
        """.write(to: controlTool, atomically: true, encoding: .utf8)

        let mountArguments = root.appendingPathComponent("mount-args.txt")
        for helperName in ["mount_ntfsaccess", "newfs_ntfsaccess"] {
            let helper = root.appendingPathComponent(helperName)
            try """
            #!/bin/bash
            printf '%s\n' "$@" > "\(mountArguments.path)"
            """.write(to: helper, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        }
        for executable in [diskutil, umount, controlTool] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }

        return UtilHarness(
            root: root,
            util: util,
            volumesRoot: volumesRoot,
            diskutil: diskutil,
            controlTool: controlTool,
            controlArguments: controlArguments,
            mountPoint: mountPoint,
            mountArguments: mountArguments,
            unmountArguments: unmountArguments,
            environment: [
                "NTFSACCESS_ENABLE_UNSAFE_TEST_SYSTEM_TOOLS": "1",
                "NTFSACCESS_TEST_SYSTEM_TOOL_ROOT": systemRoot.path,
                "NTFSACCESS_TEST_VOLUMES_ROOT": volumesRoot.path,
                "NTFSACCESS_TEST_DEVICE_TARGET": "/dev/\(requestedIdentifier)",
                "NTFSACCESS_TEST_DEVICE_PLIST": devicePlist.path,
                "NTFSACCESS_TEST_MOUNT_TARGET": mountPoint.path,
                "NTFSACCESS_TEST_MOUNT_PLIST": mountPlist.path
            ]
        )
    }

    private func writePlist(_ value: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: value,
            format: .xml,
            options: 0
        )
        try data.write(to: url, options: .atomic)
    }

    private func run(
        _ executable: String,
        _ arguments: [String],
        environment: [String: String] = [:]
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        return (
            process.terminationStatus,
            String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
            String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        )
    }
}
