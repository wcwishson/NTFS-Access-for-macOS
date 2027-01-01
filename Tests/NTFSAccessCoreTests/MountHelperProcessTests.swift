@testable import NTFSMountDaemonCore
@testable import NTFSAccessCore
import XCTest

extension LockedStatus: @unchecked Sendable {}

final class MountHelperProcessTests: XCTestCase {
    func testWorkerLaunchWaitsUntilTheVolumeReplacesTheMountDirectory() {
        let worker = "/Library/NTFSAccess/toolchain/bin/ntfs-3g"
        let target = "/Volumes/Work Drive"
        let options = ["local", "fsname=/dev/disk42s2"]
        var attempts = 0
        let verify = MountHelperProcess.makeActiveWorkerOptionVerifier(
            ntfs3gPath: worker,
            commandRunner: { _, _, _, _ in ShellResult(status: 0, stdout: "42", stderr: "") },
            processExecutableResolver: { _ in worker },
            processArgumentsResolver: { _ in
                [worker, "/dev/fd/3", target, "-o", options.joined(separator: ",")]
            },
            mountReady: { device, point in
                XCTAssertEqual(device, "disk42s2")
                XCTAssertEqual(point, target)
                attempts += 1
                return attempts == 3
            }
        )
        XCTAssertTrue(verify("disk42s2", target, options))
        XCTAssertEqual(attempts, 3)
        XCTAssertFalse(verify("disk42s2", target, options + ["ro"]))
        XCTAssertEqual(attempts, 3)
    }

    func testOrdinaryMountDirectoryIsNotAReadyVolume() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertFalse(MountHelperProcess.mountIsVisible(deviceIdentifier: "disk42s2", mountPoint: directory.path))
    }

    func testActiveWorkerOptionsRequireAnExactSetForTheRequestedMount() {
        let expected = [
            "allow_other",
            "defer_permissions",
            "local",
            "fsname=/dev/disk4s1"
        ]
        let matching = [
            "/Library/NTFSAccess/toolchain/bin/ntfs-3g",
            "/dev/fd/3",
            "/Volumes/NTFSAccess-disk4s1",
            "-o",
            expected.reversed().joined(separator: ",")
        ]

        XCTAssertTrue(
            MountHelperProcess.activeWorkerOptionsMatch(
                processArguments: matching,
                expectedDeviceIdentifier: "disk4s1",
                mountPoint: "/Volumes/NTFSAccess-disk4s1",
                expectedOptions: expected
            )
        )

        for changedOptions in [
            ["allow_other", "defer_permissions", "local"],
            expected + ["nosynconclose"],
            expected + ["fsname=/dev/disk5s1"]
        ] {
            let arguments = matching.dropLast() + [changedOptions.joined(separator: ",")]
            XCTAssertFalse(
                MountHelperProcess.activeWorkerOptionsMatch(
                    processArguments: Array(arguments),
                    expectedDeviceIdentifier: "disk4s1",
                    mountPoint: "/Volumes/NTFSAccess-disk4s1",
                    expectedOptions: expected
                ),
                "unexpectedly accepted changed worker options"
            )
        }
    }

    func testVerifiedAutomountRejectsSuccessfulLaunchWithMismatchedWorkerOptions() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        try "#!/bin/bash\nprintf '%s\\n' \"$4\" >> \"\(attemptsLog.path)\"\nexit 0\n".write(
            to: fakeNTFS3G,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)
        let boundDevice = try makeBoundDevice(originalPath: "/dev/disk4s1", writable: true)
        var observedDevice = ""
        var observedMountPoint = ""
        var observedOptions: [String] = []

        let mountPoint = temporaryDirectory.appendingPathComponent("Mount").path
        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: mountPoint,
            flags: ["writable"],
            requestedVolumeName: "Pinned",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: StubWriteSafetyProbe(
                result: ProbeResult(safeForWrite: true, reason: "safe")
            ),
            fileExists: { _ in false },
            boundDevice: boundDevice,
            verifyActiveWorkerOptions: true,
            activeWorkerOptionVerifier: { device, mount, options in
                observedDevice = device
                observedMountPoint = mount
                observedOptions = options
                return false
            }
        )

        XCTAssertEqual(status, MountHelperProcess.activeWorkerVerificationFailedStatus)
        XCTAssertEqual(observedDevice, "disk4s1")
        XCTAssertEqual(observedMountPoint, mountPoint)
        XCTAssertTrue(observedOptions.contains("fsname=/dev/disk4s1"), observedOptions.joined(separator: ","))
        XCTAssertEqual(
            try String(contentsOf: attemptsLog, encoding: .utf8).split(separator: "\\n").count,
            1
        )
    }

    func testNormalizesDiskIdentifier() {
        XCTAssertEqual(MountHelperProcess.normalizeDevice("disk4s1"), "/dev/disk4s1")
        XCTAssertEqual(MountHelperProcess.normalizeDevice("/dev/disk4s1"), "/dev/disk4s1")
    }

    func testMountHelperAcceptsOnlyDiskDeviceNodes() {
        XCTAssertTrue(MountHelperProcess.isDiskDevice("/dev/disk4s1"))
        XCTAssertTrue(MountHelperProcess.isDiskDevice("/dev/rdisk12"))
        XCTAssertFalse(MountHelperProcess.isDiskDevice("/dev/disk4s1/../disk0"))
        XCTAssertFalse(MountHelperProcess.isDiskDevice("/etc/passwd"))
    }

    func testRecognizesReadOnlyFlagsFromDiskArbitration() {
        XCTAssertTrue(MountHelperProcess.readOnlyRequested(in: ["removable", "readonly", "nosuid"]))
        XCTAssertTrue(MountHelperProcess.readOnlyRequested(in: ["rdonly"]))
        XCTAssertTrue(MountHelperProcess.readOnlyRequested(in: ["ro"]))
        XCTAssertFalse(MountHelperProcess.readOnlyRequested(in: ["removable", "writable", "nosuid"]))
    }

    func testMountOptionsDefaultToBalancedDurabilityAndConsoleOwnedReadOnlyFallback() {
        let user = ConsoleUser(uid: 501, gid: 20)

        XCTAssertEqual(
            MountHelperProcess.mountOptions(user: user, readOnly: false, volumeName: "My Drive"),
            [
                "allow_other",
                "defer_permissions",
                "volname=My Drive",
                "local",
                "auto_xattr",
                "auto_cache",
                "big_writes",
                "noatime",
                "nosyncwrites",
                "iosize=1048576",
                "daemon_timeout=180"
            ]
        )
        XCTAssertEqual(
            MountHelperProcess.mountOptions(user: user, readOnly: true, volumeName: "My Drive"),
            ["uid=501", "gid=20", "umask=022", "allow_other", "ro", "volname=My Drive", "local"]
        )
    }

    func testMountHelperUsesBalancedOptionGradientForWritableAndReadOnlyMounts() {
        let user = ConsoleUser(uid: 501, gid: 20)

        XCTAssertEqual(
            MountHelperProcess.mountOptionSets(user: user, readOnly: false, volumeName: "My Drive"),
            [
                [
                    "allow_other",
                    "defer_permissions",
                    "volname=My Drive",
                    "local",
                    "auto_xattr",
                    "auto_cache",
                    "big_writes",
                    "noatime",
                    "nosyncwrites",
                    "iosize=1048576",
                    "daemon_timeout=180"
                ],
                ["allow_other", "defer_permissions", "volname=My Drive", "local", "daemon_timeout=180"],
                ["allow_other", "defer_permissions", "volname=My Drive", "daemon_timeout=180"],
                ["allow_other", "defer_permissions", "daemon_timeout=180"]
            ]
        )
        XCTAssertEqual(
            MountHelperProcess.mountOptionSets(user: user, readOnly: true, volumeName: "My Drive"),
            [
                ["uid=501", "gid=20", "umask=022", "allow_other", "ro", "volname=My Drive", "local"],
                ["uid=501", "gid=20", "umask=022", "allow_other", "ro", "volname=My Drive", "local", "noatime"],
                ["uid=501", "gid=20", "umask=022", "allow_other", "ro", "volname=My Drive"],
                ["uid=501", "gid=20", "umask=022", "allow_other", "ro"],
                ["uid=501", "gid=20", "umask=022", "ro"]
            ]
        )
    }

    func testPerformanceMountOptionsAllowFinderMetadataWrites() {
        let flattened = MountHelperProcess.mountOptionSets(
            user: ConsoleUser(uid: 501, gid: 20),
            readOnly: false,
            volumeName: "My Drive",
            durabilityMode: .performance
        )
        .flatMap { $0 }

        XCTAssertTrue(flattened.contains("auto_xattr"))
        XCTAssertTrue(flattened.contains("nosyncwrites"))
        XCTAssertTrue(flattened.contains("nosynconclose"))
        XCTAssertFalse(flattened.contains("noapplexattr"))
        XCTAssertFalse(flattened.contains("noappledouble"))
    }

    func testMountHelperOptionSetsStayInParityWithTheCoreBuilderForEveryDurabilityMode() {
        let user = ConsoleUser(uid: 501, gid: 20)
        for mode in MountDurabilityMode.allCases {
            XCTAssertEqual(
                MountHelperProcess.mountOptionSets(
                    user: user,
                    readOnly: false,
                    volumeName: "My Drive",
                    durabilityMode: mode
                ),
                MountConfiguration(durabilityMode: mode)
                    .readWriteOptionSets(user: user, volumeName: "My Drive"),
                "writable option mismatch for \(mode)"
            )
        }
    }

    func testConservativeDurabilityMountHelperOptionsRemoveNoSyncWrites() {
        let firstOptions = MountHelperProcess.mountOptionSets(
            user: ConsoleUser(uid: 501, gid: 20),
            readOnly: false,
            volumeName: "My Drive",
            durabilityMode: .conservative
        )[0]

        XCTAssertTrue(firstOptions.contains("allow_other"))
        XCTAssertTrue(firstOptions.contains("defer_permissions"))
        XCTAssertTrue(firstOptions.contains("volname=My Drive"))
        XCTAssertTrue(firstOptions.contains("local"))
        XCTAssertTrue(firstOptions.contains("auto_xattr"))
        XCTAssertTrue(firstOptions.contains("auto_cache"))
        XCTAssertTrue(firstOptions.contains("big_writes"))
        XCTAssertTrue(firstOptions.contains("noatime"))
        XCTAssertTrue(firstOptions.contains("iosize=1048576"))
        XCTAssertTrue(firstOptions.contains("daemon_timeout=180"))
        XCTAssertFalse(firstOptions.contains("nosyncwrites"))
        XCTAssertFalse(firstOptions.contains("nosynconclose"))
    }

    func testWritableMountOptionsDeferMacFUSEPermissionChecks() {
        let optionSets = MountHelperProcess.mountOptionSets(
            user: ConsoleUser(uid: 501, gid: 20),
            readOnly: false,
            volumeName: "My Drive"
        )

        XCTAssertFalse(optionSets.isEmpty)
        for options in optionSets {
            XCTAssertTrue(options.contains("allow_other"), options.joined(separator: ","))
            XCTAssertTrue(options.contains("defer_permissions"), options.joined(separator: ","))
            XCTAssertFalse(options.contains("default_permissions"), options.joined(separator: ","))
            XCTAssertFalse(options.contains("uid=501"), options.joined(separator: ","))
            XCTAssertFalse(options.contains("gid=20"), options.joined(separator: ","))
            XCTAssertFalse(options.contains("umask=022"), options.joined(separator: ","))
        }
    }

    func testWritableMountOptionsAvoidNTFS3GDefaultPermissionsTriggersWhenDeferringMacFUSEPermissions() {
        let optionSets = MountHelperProcess.mountOptionSets(
            user: ConsoleUser(uid: 501, gid: 20),
            readOnly: false,
            volumeName: "My Drive"
        )

        for options in optionSets {
            XCTAssertTrue(options.contains("defer_permissions"), options.joined(separator: ","))
            XCTAssertFalse(options.contains { $0.hasPrefix("uid=") }, options.joined(separator: ","))
            XCTAssertFalse(options.contains { $0.hasPrefix("gid=") }, options.joined(separator: ","))
            XCTAssertFalse(options.contains { $0.hasPrefix("umask=") }, options.joined(separator: ","))
            XCTAssertFalse(options.contains { $0.hasPrefix("fmask=") }, options.joined(separator: ","))
            XCTAssertFalse(options.contains { $0.hasPrefix("dmask=") }, options.joined(separator: ","))
            XCTAssertFalse(options.contains("permissions"), options.joined(separator: ","))
            XCTAssertFalse(options.contains("acl"), options.joined(separator: ","))
        }
    }

    func testMountHelperRepairsExistingRootOnlyMountPointBeforeMounting() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let mountPoint = temporaryDirectory.appendingPathComponent("Mount")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mountPoint.path)

        try MountHelperProcess.prepareMountPoint(mountPoint.path, mountRoot: temporaryDirectory.path)

        let attributes = try FileManager.default.attributesOfItem(atPath: mountPoint.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue & 0o777
        XCTAssertEqual(permissions, 0o755)
    }

    func testMountHelperRejectsSymlinkMountPoint() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        let targetDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
            try? FileManager.default.removeItem(at: targetDirectory)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: targetDirectory.path)
        let mountPoint = temporaryDirectory.appendingPathComponent("Mount")
        try FileManager.default.createSymbolicLink(at: mountPoint, withDestinationURL: targetDirectory)

        XCTAssertThrowsError(
            try MountHelperProcess.prepareMountPoint(
                mountPoint.path,
                mountRoot: temporaryDirectory.path
            )
        )

        let attributes = try FileManager.default.attributesOfItem(atPath: targetDirectory.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue & 0o777
        XCTAssertEqual(permissions, 0o700)
    }

    func testExtractsVolumeNameFromDiskArbitrationFlags() {
        XCTAssertEqual(
            MountHelperProcess.volumeName(from: ["removable", "volname=HP NTFS A", "nosuid"]),
            "HP NTFS A"
        )
        XCTAssertNil(MountHelperProcess.volumeName(from: ["removable", "writable"]))
    }

    func testExtractsExactlyOneValidatedInternalAttachmentOption() {
        XCTAssertEqual(
            MountHelperProcess.expectedAttachmentIdentity(
                from: ["-o", "writable,ntfsaccess_attachment=ioregistry-0123456789abcdef"]
            ),
            "ioregistry-0123456789abcdef"
        )
        XCTAssertNil(MountHelperProcess.expectedAttachmentIdentity(from: ["writable"]))
        XCTAssertFalse(MountHelperProcess.containsInternalAttachmentOption(["writable", "readonly"]))
        XCTAssertTrue(
            MountHelperProcess.containsInternalAttachmentOption(
                ["writable,ntfsaccess_attachment=ioregistry-0123456789abcdef"]
            )
        )
        XCTAssertNil(
            MountHelperProcess.expectedAttachmentIdentity(
                from: [
                    "ntfsaccess_attachment=ioregistry-0123456789abcdef",
                    "ntfsaccess_attachment=ioregistry-fedcba9876543210"
                ]
            )
        )
        XCTAssertNil(
            MountHelperProcess.expectedAttachmentIdentity(
                from: ["ntfsaccess_attachment=../../replacement"]
            )
        )
    }

    func testHelperRejectsFinalOpenedTargetAttachmentSubstitution() throws {
        let boundDevice = try makeBoundDevice(originalPath: "/dev/disk4s1", writable: true)

        XCTAssertFalse(
            MountHelperProcess.openedTargetMatchesExpectedAttachment(
                boundDevice,
                expectedAttachmentIdentity: "ioregistry-0123456789abcdef",
                attachmentResolver: { _ in "ioregistry-fedcba9876543210" }
            )
        )
        XCTAssertTrue(
            MountHelperProcess.openedTargetMatchesExpectedAttachment(
                boundDevice,
                expectedAttachmentIdentity: "ioregistry-0123456789abcdef",
                attachmentResolver: { _ in "ioregistry-0123456789abcdef" }
            )
        )
    }

    func testAttachmentLookupPreservesExactPartitionBSDName() {
        XCTAssertEqual(
            MountHelperProcess.normalizedAttachmentBSDName("/dev/rdisk13s3"),
            "disk13s3"
        )
        XCTAssertEqual(
            MountHelperProcess.normalizedAttachmentBSDName("disk13"),
            "disk13"
        )
        XCTAssertNil(MountHelperProcess.normalizedAttachmentBSDName("../../disk13s3"))
    }

    func testInternalMountOptionsAreNeverForwardedToNTFS3G() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        try """
        #!/bin/bash
        printf '%s\n' "$4" > "\(attemptsLog.path)"
        exit 0
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: MountHelperProcess.userVisibleFlags([
                "-o",
                "writable,volname=Safe,ntfsaccess_attachment=ioregistry-0123456789abcdef"
            ]),
            requestedVolumeName: "Safe",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: StubWriteSafetyProbe(
                result: ProbeResult(safeForWrite: true, reason: "safe")
            ),
            fileExists: { _ in false }
        )

        XCTAssertEqual(status, 0)
        let options = try String(contentsOf: attemptsLog, encoding: .utf8)
        XCTAssertFalse(options.contains("ntfsaccess_"), options)
    }

    func testDerivesVolumeNameFromDiskutilInfoWhenDiskArbitrationDoesNotPassIt() {
        let plist = """
        noise before plist
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>VolumeName</key>
            <string>HP NTFS A</string>
        </dict>
        </plist>
        """

        let name = MountHelperProcess.derivedVolumeName(for: "/dev/disk13s2") { executable, arguments, _, timeout in
            XCTAssertEqual(executable, "/usr/sbin/diskutil")
            XCTAssertEqual(arguments, ["info", "-plist", "/dev/disk13s2"])
            XCTAssertEqual(timeout, 8)
            return ShellResult(status: 0, stdout: plist, stderr: "")
        }

        XCTAssertEqual(name, "HP NTFS A")
    }

    func testDeviceCandidatesPreferBlockDiskWhenRawDiskIsPresent() {
        let candidates = MountHelperProcess.deviceCandidates(for: "/dev/disk4s1") { path in
            path == "/dev/rdisk4s1"
        }

        XCTAssertEqual(candidates, ["/dev/disk4s1", "/dev/rdisk4s1"])
    }

    func testWritableRawDiskPermissionDeniedDoesNotFallbackToReadOnly() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        try """
        #!/bin/bash
        echo "$1|$4" >> "\(attemptsLog.path)"
        echo "Error opening '$1': Permission denied" >&2
        exit 1
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["writable"],
            requestedVolumeName: "Passport",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            fileExists: { $0 == "/dev/rdisk4s1" }
        )

        XCTAssertEqual(status, MountHelperProcess.rawDiskPermissionDeniedStatus)
        let attempts = try String(contentsOf: attemptsLog, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(attempts.count, 1)
        XCTAssertTrue(attempts[0].hasPrefix("/dev/disk4s1|"), attempts[0])
        XCTAssertFalse(attempts[0].contains(",ro"), attempts[0])
    }

    func testRawDiskPermissionDeniedAtEndOfVerboseOutputDoesNotFallback() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        try """
        #!/bin/bash
        echo "$1|$4" >> "\(attemptsLog.path)"
        /usr/bin/perl -e 'print STDERR "X" x (96 * 1024); print STDERR "\nError opening /dev/disk4s1: Operation not permitted\n";'
        exit 1
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["writable"],
            requestedVolumeName: "Verbose denial",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            fileExists: { $0 == "/dev/rdisk4s1" }
        )

        XCTAssertEqual(status, MountHelperProcess.rawDiskPermissionDeniedStatus)
        let attempts = try String(contentsOf: attemptsLog, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(attempts.count, 1)
    }

    func testMountHelperDrainsVerboseNTFS3GOutputWhileProcessRuns() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let pidFile = temporaryDirectory.appendingPathComponent("ntfs-3g.pid")
        try """
        #!/bin/bash
        echo "$$" > "\(pidFile.path)"
        /usr/bin/perl -e 'print "O" x (128 * 1024); print STDERR "E" x (128 * 1024);'
        exit 0
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let group = DispatchGroup()
        let statusBox = LockedStatus()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = MountHelperProcess.runResolved(
                ntfs3gPath: fakeNTFS3G.path,
                device: "/dev/disk4s1",
                mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
                flags: ["writable"],
                requestedVolumeName: "Verbose",
                user: ConsoleUser(uid: 501, gid: 20),
                writeSafetyProbe: StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
                fileExists: { _ in false }
            )
            statusBox.set(result)
            group.leave()
        }

        if group.wait(timeout: .now() + 3) == .timedOut {
            killRecordedProcess(pidFile: pidFile)
            _ = group.wait(timeout: .now() + 1)
            XCTFail("mount helper hung while ntfs-3g produced verbose stdout/stderr")
            return
        }

        XCTAssertEqual(statusBox.value, 0)
    }

    func testMountHelperTimesOutHungNTFS3GAndDoesNotFallbackToReadOnly() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        let leaderPIDFile = temporaryDirectory.appendingPathComponent("ntfs-3g.pid")
        let childPIDFile = temporaryDirectory.appendingPathComponent("ntfs-3g-child.pid")
        try """
        #!/bin/bash
        echo "$$" > "\(leaderPIDFile.path)"
        echo "$1|$4" >> "\(attemptsLog.path)"
        trap '' TERM
        /bin/sh -c 'trap "" TERM; echo $$ > "\(childPIDFile.path)"; while :; do sleep 1; done' &
        wait
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let start = Date()
        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["writable"],
            requestedVolumeName: "Hung",
            user: ConsoleUser(uid: 501, gid: 20),
            // Leave enough scheduler headroom for the shell fixture to publish its marker under the full suite.
            mountAttemptTimeout: 2.0,
            writeSafetyProbe: StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            fileExists: { _ in false }
        )
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(status, MountHelperProcess.mountAttemptTimeoutStatus)
        XCTAssertLessThan(elapsed, 4)
        let attempts = try String(contentsOf: attemptsLog, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(attempts.count, 1)
        XCTAssertFalse(attempts[0].contains(",ro"), attempts[0])

        let leaderPID = try readPID(from: leaderPIDFile)
        let childPID = try readPID(from: childPIDFile)
        defer {
            kill(leaderPID, SIGKILL)
            kill(childPID, SIGKILL)
        }
        eventually(timeout: 2) {
            !Self.processExists(leaderPID) && !Self.processExists(childPID)
        }
    }

    func testFailedMountAttemptTerminatesSurvivingDescendantsBeforeRetry() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptFile = temporaryDirectory.appendingPathComponent("attempt-count")
        let childPIDFile = temporaryDirectory.appendingPathComponent("failed-child.pid")
        try """
        #!/bin/bash
        count=0
        if [[ -f "\(attemptFile.path)" ]]; then
          count="$(/bin/cat "\(attemptFile.path)")"
        fi
        count=$((count + 1))
        printf '%s' "$count" > "\(attemptFile.path)"
        if [[ "$count" -eq 1 ]]; then
          /bin/sh -c 'echo $$ > "\(childPIDFile.path)"; while :; do /bin/sleep 1; done' &
          while [[ ! -s "\(childPIDFile.path)" ]]; do /bin/sleep 0.01; done
          exit 74
        fi
        exit 0
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["writable"],
            requestedVolumeName: "Retry",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            fileExists: { _ in false }
        )

        XCTAssertEqual(status, 0)
        XCTAssertEqual(try String(contentsOf: attemptFile, encoding: .utf8), "2")
        let childPID = try readPID(from: childPIDFile)
        defer { kill(childPID, SIGKILL) }
        eventually(timeout: 2) {
            !Self.processExists(childPID)
        }
    }

    func testWritableAutomountRunsSafetyProbeBeforeMountingReadWrite() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        try """
        #!/bin/bash
        echo "$1|$4" >> "\(attemptsLog.path)"
        exit 0
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)
        let probe = StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "write probe passed"))

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["writable"],
            requestedVolumeName: "Safe",
            user: ConsoleUser(uid: 501, gid: 20),
            durabilityMode: .conservative,
            writeSafetyProbe: probe,
            fileExists: { _ in false }
        )

        XCTAssertEqual(status, 0)
        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1"])
        let attempts = try String(contentsOf: attemptsLog, encoding: .utf8)
        XCTAssertFalse(attempts.contains(",ro"), attempts)
        XCTAssertFalse(attempts.contains("nosyncwrites"), attempts)
        XCTAssertFalse(attempts.contains("nosynconclose"), attempts)
    }

    func testBoundAutomountUsesSameInheritedDescriptorForProbeAndMount() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
        try """
        #!/bin/bash
        [[ "$1" == "/dev/fd/3" && -r "$1" ]] || exit 70
        printf '%s|%s\n' "$1" "$4" >> "\(attemptsLog.path)"
        exit 0
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)
        let probe = StubWriteSafetyProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let boundDevice = try makeBoundDevice(originalPath: "/dev/disk4s1", writable: true)

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["writable"],
            requestedVolumeName: "Pinned",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: probe,
            fileExists: { _ in false },
            boundDevice: boundDevice
        )

        XCTAssertEqual(status, 0)
        XCTAssertEqual(probe.deviceNodes, ["/dev/fd/3"])
        let attempt = try String(contentsOf: attemptsLog, encoding: .utf8)
        XCTAssertTrue(attempt.hasPrefix("/dev/fd/3|"), attempt)
        XCTAssertTrue(attempt.contains("fsname=/dev/disk4s1"), attempt)
    }

    func testUnsafeOrUnverifiableWritableAutomountFailsClosedToReadOnly() throws {
        for reason in [
            "dirty NTFS journal",
            "Windows is hibernated",
            "ntfs-3g.probe not available; refusing writable mount without safety check"
        ] {
            let temporaryDirectory = try makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

            let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
            let attemptsLog = temporaryDirectory.appendingPathComponent("attempts.log")
            try """
            #!/bin/bash
            echo "$1|$4" >> "\(attemptsLog.path)"
            exit 0
            """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)
            let probe = StubWriteSafetyProbe(result: ProbeResult(safeForWrite: false, reason: reason))

            let status = MountHelperProcess.runResolved(
                ntfs3gPath: fakeNTFS3G.path,
                device: "/dev/disk4s1",
                mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
                flags: ["writable"],
                requestedVolumeName: "Unsafe",
                user: ConsoleUser(uid: 501, gid: 20),
                writeSafetyProbe: probe,
                fileExists: { _ in false }
            )

            XCTAssertEqual(status, 0, reason)
            XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1"], reason)
            let attempts = try String(contentsOf: attemptsLog, encoding: .utf8)
            XCTAssertTrue(attempts.contains(",ro"), "\(reason): \(attempts)")
            XCTAssertFalse(attempts.contains("defer_permissions"), "\(reason): \(attempts)")
        }
    }

    func testExplicitReadOnlyAutomountDoesNotRunWriteSafetyProbe() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        try "#!/bin/bash\nexit 0\n".write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)
        let probe = StubWriteSafetyProbe(result: ProbeResult(safeForWrite: false, reason: "must not run"))

        let status = MountHelperProcess.runResolved(
            ntfs3gPath: fakeNTFS3G.path,
            device: "/dev/disk4s1",
            mountPoint: temporaryDirectory.appendingPathComponent("Mount").path,
            flags: ["readonly"],
            requestedVolumeName: "Read Only",
            user: ConsoleUser(uid: 501, gid: 20),
            writeSafetyProbe: probe,
            fileExists: { _ in false }
        )

        XCTAssertEqual(status, 0)
        XCTAssertTrue(probe.deviceNodes.isEmpty)
    }

    func testHelperOutputBufferRetainsOnlyFixedCap() {
        var buffer = MountHelperOutputBuffer(maxBytes: 16)

        buffer.append(Data(repeating: 0x41, count: 10))
        buffer.append(Data(repeating: 0x42, count: 20))

        XCTAssertEqual(buffer.snapshot.prefixData, Data(repeating: 0x41, count: 8))
        XCTAssertEqual(buffer.snapshot.suffixData, Data(repeating: 0x42, count: 8))
        XCTAssertEqual(buffer.snapshot.omittedByteCount, 14)
        XCTAssertTrue(String(decoding: buffer.snapshot.data, as: UTF8.self).contains("14 bytes omitted"))
    }

    func testBundledToolPathResolvesInsideAppBundle() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let executable = temporaryDirectory
            .appendingPathComponent("NTFS Access.app/Contents/MacOS/NTFSMenuApp")
        let tool = temporaryDirectory
            .appendingPathComponent("NTFS Access.app/Contents/Library/NTFSAccess/toolchain/bin/ntfs-3g")

        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tool.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: executable.path, contents: Data())
        FileManager.default.createFile(atPath: tool.path, contents: Data())
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        XCTAssertEqual(
            MountHelperProcess.bundledToolPath(named: "ntfs-3g", appExecutablePath: executable.path),
            tool.path
        )
    }

    func testResolveToolPathFallsBackToManagedLibraryToolchainForFilesystemHelper() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let executable = temporaryDirectory
            .appendingPathComponent("mount_ntfsaccess")
        let managedTool = URL(fileURLWithPath: NTFSAccessPaths.managedToolchainBinPath)
            .appendingPathComponent("ntfs-3g")

        let fileManager = StubExecutableFileManager(executablePaths: [managedTool.path])

        XCTAssertEqual(
            MountHelperProcess.resolveToolPath(
                named: "ntfs-3g",
                appExecutablePath: executable.path,
                fileManager: fileManager,
                trustedPath: { _, _ in true }
            ),
            managedTool.path
        )
    }

    func testResolveToolPathSkipsAnUntrustedEarlierCandidate() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let executable = temporaryDirectory
            .appendingPathComponent("NTFS Access.app/Contents/MacOS/NTFSMenuApp")
        let bundledTool = temporaryDirectory
            .appendingPathComponent("NTFS Access.app/Contents/Library/NTFSAccess/toolchain/bin/ntfs-3g")
        let managedTool = URL(fileURLWithPath: NTFSAccessPaths.managedToolchainBinPath)
            .appendingPathComponent("ntfs-3g")
        let fileManager = StubExecutableFileManager(executablePaths: [bundledTool.path, managedTool.path])
        var checkedPaths: [String] = []

        let resolved = MountHelperProcess.resolveToolPath(
            named: "ntfs-3g",
            appExecutablePath: executable.path,
            fileManager: fileManager,
            trustedPath: { path, _ in
                checkedPaths.append(path)
                return path == managedTool.path
            }
        )

        XCTAssertEqual(resolved, managedTool.path)
        XCTAssertEqual(checkedPaths, [bundledTool.path, managedTool.path])
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-helper-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeBoundDevice(originalPath: String, writable: Bool) throws -> BoundDiskDevice {
        let descriptor = Darwin.open("/dev/null", writable ? O_RDWR : O_RDONLY)
        guard descriptor >= 0 else {
            throw AppError(message: "could not open test descriptor")
        }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else {
            Darwin.close(descriptor)
            throw AppError(message: "could not inspect test descriptor")
        }
        return BoundDiskDevice(
            blockDevicePath: originalPath,
            fileDescriptor: descriptor,
            inheritedDescriptor: 3,
            deviceNumber: metadata.st_rdev,
            attachmentIdentity: "test-attachment"
        )
    }

    private func killRecordedProcess(pidFile: URL) {
        guard let rawPID = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(rawPID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return
        }
        kill(pid, SIGKILL)
    }

    private func readPID(from url: URL) throws -> pid_t {
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return pid
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw AppError(message: "Timed out waiting for process pid file")
    }

    private static func processExists(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private func eventually(timeout: TimeInterval, predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() {
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertTrue(predicate())
    }
}

private final class StubWriteSafetyProbe: WriteSafetyProbing {
    private let result: ProbeResult
    private(set) var deviceNodes: [String] = []

    init(result: ProbeResult) {
        self.result = result
    }

    func checkWriteSafety(deviceNode: String) -> ProbeResult {
        deviceNodes.append(deviceNode)
        return result
    }
}

private final class StubExecutableFileManager: FileManager {
    private let executablePaths: Set<String>

    init(executablePaths: Set<String>) {
        self.executablePaths = executablePaths
        super.init()
    }

    override func isExecutableFile(atPath path: String) -> Bool {
        executablePaths.contains(path)
    }
}

private final class LockedStatus {
    private let lock = NSLock()
    private var storedValue: Int32?

    var value: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    func set(_ value: Int32) {
        lock.lock()
        storedValue = value
        lock.unlock()
    }
}
