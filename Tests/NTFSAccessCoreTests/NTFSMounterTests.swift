@testable import NTFSAccessCore
import Darwin
import DiskArbitration
import XCTest

final class NTFSMounterTests: XCTestCase {
    func testBusyRefusalsFromDiskArbitrationAndFilesystem() {
        for status in [Int32(truncatingIfNeeded: kDAReturnBusy), 0xc010] {
            XCTAssertTrue(DiskArbitrationUnmountOutcome(status: status, message: nil).isBusy)
        }
        XCTAssertFalse(DiskArbitrationUnmountOutcome.success.isBusy)
        XCTAssertFalse(DiskArbitrationUnmountOutcome(status: 0xc005, message: nil).isBusy)
    }

    func testActiveWorkerOptionsRequireAnExactSetForTheRequestedMount() {
        let expected = [
            "allow_other",
            "defer_permissions",
            "local",
            "nosyncwrites",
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
            NTFSMounter.activeWorkerOptionsMatch(
                processArguments: matching,
                expectedDeviceIdentifier: "disk4s1",
                mountPoint: "/Volumes/NTFSAccess-disk4s1",
                expectedOptions: expected
            )
        )

        for changedOptions in [
            ["allow_other", "defer_permissions", "local", "fsname=/dev/disk4s1"],
            expected + ["nosynconclose"],
            expected + ["nosyncwrites"],
            ["allow_other", "defer_permissions", "local", "nosyncwrites", "fsname=/dev/disk5s1"]
        ] {
            let arguments = matching.dropLast() + [changedOptions.joined(separator: ",")]
            XCTAssertFalse(
                NTFSMounter.activeWorkerOptionsMatch(
                    processArguments: Array(arguments),
                    expectedDeviceIdentifier: "disk4s1",
                    mountPoint: "/Volumes/NTFSAccess-disk4s1",
                    expectedOptions: expected
                ),
                "unexpectedly accepted (changedOptions)"
            )
        }
    }

    func testSuccessfulMountCleansUpWhenActiveWorkerOptionsDoNotMatch() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let filesystemUnmounter = StubMountedFilesystemUnmounter()
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { _, _, _, _ in
                ShellResult(status: 1, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            filesystemUnmounter: filesystemUnmounter,
            activeWorkerOptionVerifier: { _, _, _ in false }
        )

        XCTAssertThrowsError(
            try mounter.mountReadWrite(
                volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"),
                user: ConsoleUser(uid: 501, gid: 20)
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("active ntfs-3g worker options"), error.localizedDescription)
        }
        XCTAssertEqual(filesystemUnmounter.calls, ["disk4s1:true"])
    }

    func testRawDeviceReadabilityCheckDoesNotSpawnExternalDiskReader() throws {
        let source = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Sources/NTFSAccessCore/NTFSMounter.swift"),
            encoding: .utf8
        )

        XCTAssertFalse(source.contains("\"/bin/dd\""))
        XCTAssertTrue(source.contains("FileHandle(forReadingAtPath: candidate)"))
    }

    func testOperationNotPermittedOnDeviceNodeIsReportedAsMacOSRawDiskDenial() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        try """
        #!/bin/bash
        echo "Error opening '$1': Operation not permitted" >&2
        echo "Failed to mount '$1': Operation not permitted" >&2
        exit 1
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let mounter = try NTFSMounter(
            ntfs3gPath: fakeNTFS3G.path,
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let volume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )

        XCTAssertThrowsError(try mounter.mountReadOnly(volume: volume, user: ConsoleUser(uid: 501, gid: 20))) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("macOS denied raw disk access"), message)
            XCTAssertFalse(message.contains("unsafe state"), message)
        }
    }

    func testRawDiskPermissionDeniedStopsAfterFirstMountAttempt() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let ntfs3gPath = "/tmp/ntfs-3g"
        var ntfs3gCalls: [[String]] = []
        let mounter = try NTFSMounter(
            ntfs3gPath: ntfs3gPath,
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 1, stdout: "", stderr: "")
                }
                if executable == ntfs3gPath {
                    ntfs3gCalls.append(arguments)
                    return ShellResult(
                        status: 1,
                        stdout: "",
                        stderr: "Error opening '\(arguments[0])': Operation not permitted"
                    )
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let volume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )

        XCTAssertThrowsError(try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))) { error in
            XCTAssertTrue(error.localizedDescription.contains("macOS denied raw disk access"), error.localizedDescription)
        }
        XCTAssertEqual(ntfs3gCalls.count, 1)
        XCTAssertEqual(ntfs3gCalls.first?.first, "/dev/fd/3")
    }

    func testMacFUSEActivationFailureSuppressesLaterMountLaunchesUntilExplicitReset() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var mountLaunches = 0
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { executable, _, _, _ in
                ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                mountLaunches += 1
                return ShellResult(
                    status: 1,
                    stdout: "",
                    stderr: "mount_macfuse: the file system is not available"
                )
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let firstVolume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        let secondVolume = Self.unmountedVolume(deviceIdentifier: "disk5s1")

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: firstVolume, user: ConsoleUser(uid: 501, gid: 20))
        )
        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: secondVolume, user: ConsoleUser(uid: 501, gid: 20))
        ) { error in
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("automatic retries paused"))
            XCTAssertTrue(error.localizedDescription.contains("disk5s1"), error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("disk4s1"), error.localizedDescription)
        }
        XCTAssertEqual(mountLaunches, 1)

        mounter.resetMountFailureCircuit()

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: secondVolume, user: ConsoleUser(uid: 501, gid: 20))
        )
        XCTAssertEqual(mountLaunches, 2)
    }

    func testOpenMacFUSECircuitSuppressesRegisteredPersonalityLaunch() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var diskutilMountLaunches = 0
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/sbin/diskutil", arguments.first == "mount" {
                    diskutilMountLaunches += 1
                }
                return ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                ShellResult(
                    status: 1,
                    stdout: "",
                    stderr: "mount_macfuse: the file system is not available"
                )
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in volume }
        )

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )
        XCTAssertThrowsError(
            try mounter.mountUsingRegisteredPersonality(volume: volume, readOnly: false)
        )

        XCTAssertEqual(diskutilMountLaunches, 0)
    }

    func testBlankMountFailureWithUnloadedRuntimeOpensCircuitAfterOneLaunch() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var mountLaunches = 0
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { executable, _, _, _ in
                ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                mountLaunches += 1
                return ShellResult(status: 1, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            macFUSERuntimeLoadedProvider: { false }
        )
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )
        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )

        XCTAssertEqual(mountLaunches, 1)
    }

    func testUnrelatedMountDiagnosticsDoNotOpenMacFUSECircuitWhenRuntimeIsUnloaded() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var mountLaunches = 0
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { executable, _, _, _ in
                ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                mountLaunches += 1
                return ShellResult(status: 1, stdout: "", stderr: "NTFS metadata is inconsistent")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            macFUSERuntimeLoadedProvider: { false }
        )
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )
        let launchesAfterFirstFailure = mountLaunches
        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )

        XCTAssertGreaterThan(launchesAfterFirstFailure, 0)
        XCTAssertEqual(mountLaunches, launchesAfterFirstFailure * 2)
    }

    func testDefaultNTFS3GMountLaunchAllowsSuccessfulDaemonizedWorkerToSurvive() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let fakeNTFS3G = temporaryDirectory.appendingPathComponent("ntfs-3g")
        try """
        #!/bin/sh
        pid_file="$2/daemon-child-pid"
        /usr/bin/perl -e '$SIG{TERM} = "IGNORE"; open(my $fh, ">", $ARGV[0]) or die $!; print $fh "$$\\n"; close($fh); while (1) { select(undef, undef, undef, 1); }' "$pid_file" </dev/null >/dev/null 2>&1 &
        while [ ! -s "$pid_file" ]; do
          /bin/sleep 0.01
        done
        exit 0
        """.write(to: fakeNTFS3G, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNTFS3G.path)

        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let volume = Self.unmountedVolume(deviceIdentifier: "disk999s1")
            let mounter = try NTFSMounter(
            ntfs3gPath: fakeNTFS3G.path,
            configuration: configuration,
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            activeWorkerOptionVerifier: { _, _, _ in true }
        )

        let mountPoint = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        let childPIDFile = URL(fileURLWithPath: mountPoint).appendingPathComponent("daemon-child-pid")
        let childPIDText = try String(contentsOf: childPIDFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try XCTUnwrap(pid_t(childPIDText))
        defer { kill(childPID, SIGKILL) }

        XCTAssertTrue(kill(childPID, 0) == 0 || errno == EPERM)
    }

    func testSuccessfulFallbackOptionIsRetriedFirstForSameVolumeAndPolicy() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var mountArguments: [[String]] = []
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, _, _, _ in
                ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, arguments, _, _, _, _ in
                mountArguments.append(arguments)
                return ShellResult(
                    status: mountArguments.count == 1 ? 1 : 0,
                    stdout: "",
                    stderr: mountArguments.count == 1 ? "unsupported option" : ""
                )
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")

        _ = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        _ = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))

        XCTAssertEqual(mountArguments.count, 3)
        XCTAssertEqual(mountArguments[1], mountArguments[2])
    }

    func testWritableMountRejectsPreexistingSymlinkMountPoint() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        let targetDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
            try? FileManager.default.removeItem(at: targetDirectory)
        }

        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mountPoint = URL(fileURLWithPath: configuration.mountPoint(for: volume))
        try FileManager.default.createSymbolicLink(at: mountPoint, withDestinationURL: targetDirectory)
        var ntfs3gWasCalled = false
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, _, _, _ in
                if executable == "/tmp/ntfs-3g" {
                    ntfs3gWasCalled = true
                }
                return ShellResult(status: 1, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        ) { error in
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("unsafe mount point"))
        }
        XCTAssertFalse(ntfs3gWasCalled)
    }

    func testEachNewWritableMountUsesCurrentDurabilityMode() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var durabilityMode = MountDurabilityMode.conservative
        var writableMountOptions: [String] = []
        let ntfs3gPath = "/tmp/ntfs-3g"
        let mounter = try NTFSMounter(
            ntfs3gPath: ntfs3gPath,
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            durabilityModeProvider: { durabilityMode },
            commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 1, stdout: "", stderr: "")
                }
                if executable == ntfs3gPath {
                    writableMountOptions.append(arguments[3])
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let firstVolume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        let secondVolume = Self.unmountedVolume(deviceIdentifier: "disk5s1")

        _ = try mounter.mountReadWrite(volume: firstVolume, user: ConsoleUser(uid: 501, gid: 20))
        durabilityMode = .performance
        _ = try mounter.mountReadWrite(volume: secondVolume, user: ConsoleUser(uid: 501, gid: 20))

        XCTAssertEqual(writableMountOptions.count, 2)
        XCTAssertFalse(writableMountOptions[0].contains("nosyncwrites"))
        XCTAssertFalse(writableMountOptions[0].contains("nosynconclose"))
        XCTAssertTrue(writableMountOptions[1].contains("nosyncwrites"))
        XCTAssertTrue(writableMountOptions[1].contains("nosynconclose"))
    }

    func testDirectMountInheritsPinnedDescriptorAndPreservesOriginalSourceName() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var capturedArguments: [String] = []
        var capturedDescriptors: [ShellInheritedFileDescriptor] = []
        var capturedPolicy: ShellLaunchPolicy?
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: MountConfiguration(mountRoot: temporaryDirectory.path),
            commandRunner: { executable, _, _, _ in
                ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, arguments, _, _, descriptors, policy in
                capturedArguments = arguments
                capturedDescriptors = descriptors
                capturedPolicy = policy
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )

        _ = try mounter.mountReadWrite(
            volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"),
            user: ConsoleUser(uid: 501, gid: 20)
        )

        XCTAssertEqual(capturedArguments.first, "/dev/fd/3")
        XCTAssertTrue(capturedArguments[3].contains("fsname=/dev/disk4s1"))
        XCTAssertEqual(capturedDescriptors.map(\.destination), [3])
        XCTAssertEqual(capturedPolicy, .allowSurvivingProcessGroupOnSuccess)
    }

    func testRegisteredMountCarriesCurrentAttachmentIdentityThroughMountOptions() throws {
        var capturedArguments: [String] = []
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/sbin/diskutil", arguments.first == "mount" {
                    capturedArguments = arguments
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in volume }
        )

        try mounter.mountUsingRegisteredPersonality(volume: volume, readOnly: false)

        XCTAssertEqual(
            capturedArguments,
            [
                "mount",
                "-mountOptions",
                "ntfsaccess_attachment=ioregistry-0123456789abcdef",
                "/dev/disk4s1"
            ]
        )
    }

    func testRegisteredAndNativeMountsFailClosedWithoutAttachmentIdentity() throws {
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        var commands: [String] = []
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, _, _, _ in
                commands.append(executable)
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in nil },
            nativeReadOnlyMountPerformer: { _, _ in
                XCTFail("native performer must not run without attachment identity")
            }
        )

        XCTAssertThrowsError(try mounter.mountUsingRegisteredPersonality(volume: volume, readOnly: false))
        XCTAssertThrowsError(try mounter.mountNativeReadOnly(volume: volume))
        XCTAssertEqual(commands, ["/usr/bin/pgrep", "/usr/bin/pgrep"])
    }

    func testRegisteredMountRejectsAttachmentSubstitutionBeforeDiskutil() throws {
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        var attachmentChecks = 0
        var diskutilWasRun = false
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, _, _, _ in
                if executable == "/usr/sbin/diskutil" {
                    diskutilWasRun = true
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in
                attachmentChecks += 1
                return attachmentChecks == 1
                    ? "ioregistry-0123456789abcdef"
                    : "ioregistry-fedcba9876543210"
            },
            mountVolumeResolver: { _ in volume }
        )

        XCTAssertThrowsError(
            try mounter.mountUsingRegisteredPersonality(volume: volume, readOnly: false)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("mount target changed"))
        }
        XCTAssertFalse(diskutilWasRun)
    }

    func testNativeMountReceivesCurrentAttachmentIdentity() throws {
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")
        var receivedVolume: DiskVolume?
        var receivedAttachmentIdentity: String?
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in volume },
            nativeReadOnlyMountPerformer: { mountedVolume, attachmentIdentity in
                receivedVolume = mountedVolume
                receivedAttachmentIdentity = attachmentIdentity
            }
        )

        try mounter.mountNativeReadOnly(volume: volume)

        XCTAssertEqual(receivedVolume, volume)
        XCTAssertEqual(receivedAttachmentIdentity, "ioregistry-0123456789abcdef")
    }

    func testNativeMountWaitFailsClosedWhenDiskArbitrationNeverCallsBack() {
        var monotonicNanoseconds: UInt64 = 100
        var runLoopDurations: [TimeInterval] = []

        XCTAssertThrowsError(
            try NTFSMounter.waitForNativeMountCompletion(
                timeout: 2,
                isCompleted: { false },
                runLoop: { duration in
                    runLoopDurations.append(duration)
                    monotonicNanoseconds += UInt64(duration * 1_000_000_000)
                },
                now: { monotonicNanoseconds }
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("timed out"), error.localizedDescription)
        }
        XCTAssertFalse(runLoopDurations.isEmpty)
        XCTAssertLessThanOrEqual(runLoopDurations.max() ?? .infinity, 1)
    }

    func testNativeReadOnlyMountTemporarilyDisablesNTFSAccessBundleWhenRegisteredPersonalityBlocksFallback() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let formatterBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs")
        try FileManager.default.createDirectory(at: formatterBundle, withIntermediateDirectories: true)

        var calls: [String] = []
        var bundleExistedDuringRecoveredMount: Bool?
        var nativeAttempts = 0
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in Self.unmountedVolume(deviceIdentifier: "disk4s1") },
            nativeReadOnlyMountPerformer: { _, _ in
                nativeAttempts += 1
                if nativeAttempts == 1 {
                    throw AppError(message: "Volume failed to mount")
                }
                bundleExistedDuringRecoveredMount = FileManager.default.fileExists(atPath: formatterBundle.path)
            },
            formatterBundlePath: formatterBundle.path
        )

        try mounter.mountNativeReadOnly(volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"))

        XCTAssertEqual(bundleExistedDuringRecoveredMount, false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: formatterBundle.path))
        XCTAssertEqual(
            calls,
            [
                "/usr/bin/pgrep -f ntfs-3g",
                "/usr/sbin/diskutil listFilesystems",
                "/usr/sbin/diskutil listFilesystems"
            ]
        )
    }

    func testNativeReadOnlyRecoveryKeepsGoingWhenFilesystemRefreshTimesOut() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let formatterBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs")
        try FileManager.default.createDirectory(at: formatterBundle, withIntermediateDirectories: true)

        var calls: [String] = []
        var nativeAttempts = 0
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                if executable == "/usr/sbin/diskutil",
                   arguments == ["listFilesystems"] {
                    throw AppError(message: "Command timed out: /usr/sbin/diskutil listFilesystems")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in Self.unmountedVolume(deviceIdentifier: "disk4s1") },
            nativeReadOnlyMountPerformer: { _, _ in
                nativeAttempts += 1
                if nativeAttempts == 1 {
                    throw AppError(message: "Volume failed to mount")
                }
            },
            formatterBundlePath: formatterBundle.path
        )

        try mounter.mountNativeReadOnly(volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"))

        XCTAssertTrue(FileManager.default.fileExists(atPath: formatterBundle.path))
        XCTAssertEqual(
            calls,
            [
                "/usr/bin/pgrep -f ntfs-3g",
                "/usr/sbin/diskutil listFilesystems",
                "/usr/sbin/diskutil listFilesystems"
            ]
        )
    }

    func testNativeReadOnlyRecoveryRestoresNTFSAccessBundleWhenAppleMountStillFails() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let formatterBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs")
        try FileManager.default.createDirectory(at: formatterBundle, withIntermediateDirectories: true)

        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in Self.unmountedVolume(deviceIdentifier: "disk4s1") },
            nativeReadOnlyMountPerformer: { _, _ in
                throw AppError(message: "Volume failed to mount")
            },
            formatterBundlePath: formatterBundle.path
        )

        XCTAssertThrowsError(try mounter.mountNativeReadOnly(volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("Native read-only recovery failed"), error.localizedDescription)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: formatterBundle.path))
    }

    func testNativeReadOnlyRecoveryRefusesToDeletePreexistingDisabledBundlePath() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let formatterBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs")
        let disabledBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs.disabled-for-native-recovery")
        try FileManager.default.createDirectory(at: formatterBundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: disabledBundle, withIntermediateDirectories: true)
        try "sentinel".write(to: disabledBundle.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)

        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in "ioregistry-0123456789abcdef" },
            mountVolumeResolver: { _ in Self.unmountedVolume(deviceIdentifier: "disk4s1") },
            nativeReadOnlyMountPerformer: { _, _ in
                throw AppError(message: "Volume failed to mount")
            },
            formatterBundlePath: formatterBundle.path
        )

        XCTAssertThrowsError(try mounter.mountNativeReadOnly(volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("Refusing to delete it"), error.localizedDescription)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: formatterBundle.path))
        XCTAssertEqual(
            try String(contentsOf: disabledBundle.appendingPathComponent("keep.txt"), encoding: .utf8),
            "sentinel"
        )
    }

    func testRestoreDisabledFormatterBundleIfNeededRepairsCrashLeftoverOnStartup() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let formatterBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs")
        let disabledBundle = temporaryDirectory.appendingPathComponent("ntfsaccess.fs.disabled-for-native-recovery")
        try FileManager.default.createDirectory(at: disabledBundle, withIntermediateDirectories: true)
        var calls: [String] = []

        NTFSMounter.restoreDisabledFormatterBundleIfNeeded(
            formatterBundlePath: formatterBundle.path,
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                return ShellResult(status: 0, stdout: "", stderr: "")
            }
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: formatterBundle.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: disabledBundle.path))
        XCTAssertEqual(calls, ["/usr/sbin/diskutil listFilesystems"])
    }

    func testUnmountUsesBoundFilesystemPerformerAndWaitsOnlyForExactWorker() throws {
        var calls: [String] = []
        var waits: [TimeInterval] = []
        var identityReads = 0
        let filesystemUnmounter = StubMountedFilesystemUnmounter()
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 0, stdout: "111\n222\n", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            filesystemUnmounter: filesystemUnmounter,
            processExecutableResolver: { _ in "/tmp/ntfs-3g" },
            processStartTimeResolver: { pid in
                guard pid == 111 else { return 1 }
                identityReads += 1
                return identityReads == 1 ? 1 : nil
            },
            processArgumentsResolver: { pid in
                pid == 111
                    ? ["/tmp/ntfs-3g", "/dev/fd/3", "/Volumes/NTFSAccess-disk4s1", "-o", "allow_other,fsname=/dev/disk4s1"]
                    : ["/tmp/ntfs-3g", "/dev/disk9s1", "/Volumes/Other", "-o", "allow_other"]
            },
            sleep: { waits.append($0) },
            processExists: { _ in false }
        )

        try mounter.unmount(volume: Self.mountedVolume(), force: true)

        XCTAssertEqual(filesystemUnmounter.calls, ["disk4s1:true"])
        XCTAssertEqual(
            calls,
            [
                "/usr/bin/pgrep -f ntfs-3g",
            ]
        )
        XCTAssertTrue(waits.isEmpty)
    }

    func testWorkerCleanupStopsPollingWhenTheExactWorkerExits() throws {
        var calls: [String] = []
        var livenessChecks = 0
        var waits: [TimeInterval] = []
        let filesystemUnmounter = StubMountedFilesystemUnmounter()
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 0, stdout: "111\n", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            filesystemUnmounter: filesystemUnmounter,
            processExecutableResolver: { _ in "/tmp/ntfs-3g" },
            processStartTimeResolver: { _ in
                livenessChecks += 1
                return livenessChecks < 4 ? 1 : nil
            },
            processArgumentsResolver: { _ in
                [
                    "/tmp/ntfs-3g",
                    "/dev/fd/3",
                    "/Volumes/NTFSAccess-disk4s1",
                    "-o",
                    "allow_other,fsname=/dev/disk4s1"
                ]
            },
            sleep: { waits.append($0) },
            processExists: { _ in false }
        )

        try mounter.unmount(volume: Self.mountedVolume(), force: true)

        XCTAssertEqual(filesystemUnmounter.calls, ["disk4s1:true"])
        XCTAssertEqual(livenessChecks, 4)
        XCTAssertEqual(waits, [0.05, 0.05])
        XCTAssertFalse(calls.contains { $0.hasPrefix("/bin/kill") })
    }

    func testUnmountRetriesSameBoundPerformerAfterBusyFailure() throws {
        var calls: [String] = []
        let filesystemUnmounter = StubMountedFilesystemUnmounter(
            errors: [
                MountedFilesystemUnmountError(deviceIdentifier: "disk4s1", errorNumber: EBUSY),
                nil
            ]
        )
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                return ShellResult(status: executable == "/usr/bin/pgrep" ? 1 : 0, stdout: "", stderr: "")
            },
            filesystemUnmounter: filesystemUnmounter
        )

        try mounter.unmount(volume: Self.mountedVolume(), force: true)

        XCTAssertEqual(filesystemUnmounter.calls, ["disk4s1:true", "disk4s1:true"])
        XCTAssertEqual(calls, ["/usr/bin/pgrep -f ntfs-3g"])
    }

    func testUnmountPreservesBoundWorkerWhenRetryStillFails() throws {
        var calls: [String] = []
        let filesystemUnmounter = StubMountedFilesystemUnmounter(
            errors: [
                MountedFilesystemUnmountError(deviceIdentifier: "disk4s1", errorNumber: EBUSY),
                MountedFilesystemUnmountError(deviceIdentifier: "disk4s1", errorNumber: EBUSY)
            ]
        )
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                return ShellResult(status: 0, stdout: "111\n", stderr: "")
            },
            filesystemUnmounter: filesystemUnmounter,
            processExecutableResolver: { _ in "/tmp/ntfs-3g" },
            processStartTimeResolver: { _ in 1 },
            processArgumentsResolver: { _ in
                ["/tmp/ntfs-3g", "/dev/fd/3", "/Volumes/NTFSAccess-disk4s1", "-o", "allow_other,fsname=/dev/disk4s1"]
            }
        )

        XCTAssertThrowsError(try mounter.unmount(volume: Self.mountedVolume(), force: false))
        XCTAssertEqual(filesystemUnmounter.calls, ["disk4s1:false", "disk4s1:false"])
        XCTAssertEqual(calls, [])
    }

    func testUnmountDoesNotRetryNonTransientBoundFailure() throws {
        var calls: [String] = []
        let filesystemUnmounter = StubMountedFilesystemUnmounter(
            errors: [MountedFilesystemUnmountError(deviceIdentifier: "disk4s1", errorNumber: EPERM)]
        )
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            filesystemUnmounter: filesystemUnmounter
        )

        XCTAssertThrowsError(
            try mounter.unmount(volume: Self.mountedVolume(), force: true)
        )
        XCTAssertEqual(filesystemUnmounter.calls, ["disk4s1:true"])
        XCTAssertEqual(calls, [])
    }

    func testMountReadWriteWaitsForOldNTFS3GWorkerBeforeStartingNewMount() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var calls: [String] = []
        var identityReads = 0
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 0, stdout: "333\n", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            processExecutableResolver: { _ in "/tmp/ntfs-3g" },
            processStartTimeResolver: { _ in
                identityReads += 1
                return identityReads == 1 ? 1 : nil
            },
            processArgumentsResolver: { _ in
                [
                    "/tmp/ntfs-3g",
                    "/dev/fd/3",
                    configuration.mountPoint(for: Self.unmountedVolume(deviceIdentifier: "disk4s1")),
                    "-o",
                    "allow_other,fsname=/dev/disk4s1"
                ]
            },
            processExists: { _ in false }
        )

        let volume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )

        _ = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))

        XCTAssertGreaterThanOrEqual(calls.count, 2)
        XCTAssertEqual(calls[0], "/usr/bin/pgrep -f ntfs-3g")
        XCTAssertFalse(calls.contains { $0.hasPrefix("/bin/kill") })
        XCTAssertTrue(calls.contains { $0.contains("/tmp/ntfs-3g /dev/fd/3") })
    }

    func testNewMountRescansWorkersEvenImmediatelyAfterSuccessfulLaunch() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var pgrepCalls = 0
        var mountCalls = 0
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, _, _, _ in
                if executable == "/usr/bin/pgrep" {
                    pgrepCalls += 1
                    return ShellResult(status: 1, stdout: "", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                mountCalls += 1
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")

        _ = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        _ = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))

        XCTAssertEqual(pgrepCalls, 2)
        XCTAssertEqual(mountCalls, 2)
    }

    func testMountFailureRequiresFreshWorkerScanOnRetry() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var pgrepCalls = 0
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, _, _, _ in
                if executable == "/usr/bin/pgrep" {
                    pgrepCalls += 1
                    return ShellResult(status: 1, stdout: "", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountCommandRunner: { _, _, _, _, _, _ in
                ShellResult(status: 1, stdout: "", stderr: "synthetic mount failure")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe()
        )
        let volume = Self.unmountedVolume(deviceIdentifier: "disk4s1")

        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )
        XCTAssertThrowsError(
            try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))
        )

        XCTAssertEqual(pgrepCalls, 2)
    }

    func testStaleWorkerCleanupDoesNotSignalForeignExecutable() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var calls: [String] = []
        var identityReads = 0
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 0, stdout: "333\n444\n", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            processExecutableResolver: { pid in
                pid == 333 ? "/tmp/ntfs-3g" : "/usr/local/bin/foreign-ntfs-3g"
            },
            processStartTimeResolver: { pid in
                guard pid == 333 else { return 1 }
                identityReads += 1
                return identityReads == 1 ? 1 : nil
            },
            processArgumentsResolver: { _ in
                [
                    "/tmp/ntfs-3g",
                    "/dev/fd/3",
                    configuration.mountPoint(for: Self.unmountedVolume(deviceIdentifier: "disk4s1")),
                    "-o",
                    "allow_other,fsname=/dev/disk4s1"
                ]
            },
            processExists: { _ in false }
        )
        let volume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )

        _ = try mounter.mountReadWrite(volume: volume, user: ConsoleUser(uid: 501, gid: 20))

        XCTAssertFalse(calls.contains { $0.hasPrefix("/bin/kill") })
    }

    func testStaleWorkerCleanupDoesNotSignalReusedPID() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var calls: [String] = []
        var startTimeChecks = 0
        let configuration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let mounter = try NTFSMounter(
            ntfs3gPath: "/tmp/ntfs-3g",
            configuration: configuration,
            commandRunner: { executable, arguments, _, _ in
                calls.append(([executable] + arguments).joined(separator: " "))
                if executable == "/usr/bin/pgrep" {
                    return ShellResult(status: 0, stdout: "333\n", stderr: "")
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            mountDeviceBinder: Self.testMountDeviceBinder,
            writeSafetyProbe: SafeWriteSafetyProbe(),
            processExecutableResolver: { _ in "/tmp/ntfs-3g" },
            processStartTimeResolver: { _ in
                startTimeChecks += 1
                return startTimeChecks == 1 ? 10 : 11
            },
            processArgumentsResolver: { _ in
                [
                    "/tmp/ntfs-3g",
                    "/dev/fd/3",
                    configuration.mountPoint(for: Self.unmountedVolume(deviceIdentifier: "disk4s1")),
                    "-o",
                    "allow_other,fsname=/dev/disk4s1"
                ]
            }
        )

        _ = try mounter.mountReadWrite(
            volume: Self.unmountedVolume(deviceIdentifier: "disk4s1"),
            user: ConsoleUser(uid: 501, gid: 20)
        )

        XCTAssertFalse(calls.contains { $0.hasPrefix("/bin/kill") })
        XCTAssertTrue(calls.contains { $0.hasPrefix("/tmp/ntfs-3g /dev/fd/3") })
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func unmountedVolume(deviceIdentifier: String) -> DiskVolume {
        DiskVolume(
            deviceIdentifier: deviceIdentifier,
            deviceNode: "/dev/\(deviceIdentifier)",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )
    }

    private static func mountedVolume() -> DiskVolume {
        DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeUUID: "11111111-2222-3333-4444-555555555555",
            physicalDriveIdentity: "physical-test-drive",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )
    }

    private static func testMountDeviceBinder(
        volume: DiskVolume,
        access: MountDeviceAccess
    ) throws -> BoundDiskDevice {
        let descriptor = Darwin.open("/dev/null", access == .readWrite ? O_RDWR : O_RDONLY)
        guard descriptor >= 0 else {
            throw AppError(message: "could not open test descriptor")
        }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else {
            Darwin.close(descriptor)
            throw AppError(message: "could not inspect test descriptor")
        }
        return BoundDiskDevice(
            blockDevicePath: volume.deviceNode,
            fileDescriptor: descriptor,
            inheritedDescriptor: 3,
            deviceNumber: metadata.st_rdev,
            attachmentIdentity: "test-attachment"
        )
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

private final class SafeWriteSafetyProbe: WriteSafetyProbing {
    func checkWriteSafety(deviceNode: String) -> ProbeResult {
        ProbeResult(safeForWrite: true, reason: "safe")
    }
}

private final class StubMountedFilesystemUnmounter: MountedFilesystemUnmounting {
    private var errors: [Error?]
    private(set) var calls: [String] = []

    init(errors: [Error?] = []) {
        self.errors = errors
    }

    func unmount(volume: DiskVolume, force: Bool) throws {
        calls.append("\(volume.deviceIdentifier):\(force)")
        if !errors.isEmpty, let error = errors.removeFirst() {
            throw error
        }
    }
}
