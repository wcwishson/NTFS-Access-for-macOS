@testable import NTFSAccessCore
import XCTest

final class NTFSPartitionerTests: XCTestCase {
    func testNormalizesWholeDiskAndVolumeNames() throws {
        let request = try NTFSPartitionRequest(
            wholeDisk: "/dev/disk13",
            volumeNames: ["HP_NTFS_A", "HP_NTFS_B"]
        )

        XCTAssertEqual(request.normalizedWholeDisk, "disk13")
        XCTAssertEqual(request.volumeNames, ["HP_NTFS_A", "HP_NTFS_B"])
    }

    func testRejectsPartitionDeviceInsteadOfWholeDisk() {
        XCTAssertThrowsError(
            try NTFSPartitionRequest(wholeDisk: "/dev/disk13s2", volumeNames: ["A", "B"])
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("whole disk"))
        }
    }

    func testRejectsSingleVolumeRequest() {
        XCTAssertThrowsError(
            try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["Only"])
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("at least two"))
        }
    }

    func testRejectsUnsafeVolumeNames() {
        XCTAssertThrowsError(
            try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["Good", "../Bad"])
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("letters, numbers"))
        }
    }

    func testDryRunSummaryReportsWrongDiskEvidenceAndTypedConfirmation() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner())

        let summary = try partitioner.dryRunSummary(request: request)

        XCTAssertEqual(summary.deviceIdentifier, "disk13")
        XCTAssertEqual(summary.deviceNode, "/dev/disk13")
        XCTAssertEqual(summary.mediaName, "HP v115w")
        XCTAssertEqual(summary.sizeBytes, 4_000_000_000)
        XCTAssertEqual(summary.deviceBlockSize, 512)
        XCTAssertEqual(summary.protocolName, "USB")
        XCTAssertFalse(summary.isInternal)
        XCTAssertEqual(summary.isRemovable, true)
        XCTAssertEqual(summary.isEjectable, true)
        XCTAssertFalse(summary.isReadOnly)
        XCTAssertNotNil(
            summary.confirmationPhrase.range(
                of: #"^ERASE disk13 [0-9A-F]{64}$"#,
                options: .regularExpression
            )
        )
        XCTAssertTrue(summary.humanReadableLines.joined(separator: "\n").contains("Current partition map"))
        XCTAssertTrue(summary.humanReadableLines.joined(separator: "\n").contains("/dev/disk13"))
        XCTAssertTrue(summary.humanReadableLines.joined(separator: "\n").contains("Planned NTFS volumes: A, B"))
    }

    func testConfirmationTokenBindsExactVolumeNamesAndPartitionMap() throws {
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner())
        let first = try partitioner.dryRunSummary(
            request: NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        )
        let renamed = try partitioner.dryRunSummary(
            request: NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "C"])
        )

        XCTAssertNotEqual(first.executionToken, renamed.executionToken)
        XCTAssertFalse(first.isBound(to: try NTFSPartitionRequest(
            wholeDisk: "/dev/disk13",
            volumeNames: ["A", "C"]
        )))
    }

    func testDryRunAcceptsModernDiskutilWholeDiskAndWritableMediaKeys() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner(useWholeDiskKey: true, useWritableMediaKey: true))

        let summary = try partitioner.dryRunSummary(request: request)

        XCTAssertEqual(summary.deviceIdentifier, "disk13")
        XCTAssertFalse(summary.isInternal)
        XCTAssertFalse(summary.isReadOnly)
    }

    func testDryRunAcceptsOSInternalMediaAliasAndRejectsConflicts() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let compatible = Self.partitioner(
            commandRunner: Self.fakeDiskutilRunner(useOSInternalMediaKey: true)
        )

        XCTAssertFalse(try compatible.dryRunSummary(request: request).isInternal)

        let conflicting = Self.partitioner(
            commandRunner: Self.fakeDiskutilRunner(conflictingInternalAliases: true)
        )
        XCTAssertThrowsError(try conflicting.dryRunSummary(request: request)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Conflicting disk metadata"))
        }
    }

    func testPartitionRequiresTypedConfirmation() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner())
        let expectedSummary = try partitioner.dryRunSummary(request: request)

        XCTAssertThrowsError(
            try partitioner.partition(
                request: request,
                expectedSummary: expectedSummary,
                confirmation: "YES"
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("ERASE disk13"))
        }
    }

    func testPartitionRejectsDriveReplacementAfterDisplayedDryRun() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        var infoCalls = 0
        var partitionDiskWasCalled = false
        let partitioner = Self.partitioner(commandRunner: { executable, arguments, _, _ in
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                infoCalls += 1
                let mediaUUID = infoCalls == 1 ? "MEDIA-UUID-A" : "MEDIA-UUID-B"
                return ShellResult(status: 0, stdout: Self.diskInfoPlist(mediaUUID: mediaUUID), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                return ShellResult(status: 0, stdout: Self.diskListPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                partitionDiskWasCalled = true
                return ShellResult(status: 0, stdout: "erased", stderr: "")
            }
            XCTFail("Unexpected command: \(executable) \(arguments)")
            return ShellResult(status: 127, stdout: "", stderr: "unexpected")
        })
        let expectedSummary = try partitioner.dryRunSummary(request: request)

        XCTAssertThrowsError(
            try partitioner.partition(
                request: request,
                expectedSummary: expectedSummary,
                confirmation: expectedSummary.confirmationPhrase
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("identity changed"))
        }
        XCTAssertFalse(partitionDiskWasCalled)
    }

    func testPartitionRequiresParseableDiskListOnBothInspections() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let expectedSummary = try Self.partitioner(commandRunner: Self.fakeDiskutilRunner())
            .dryRunSummary(request: request)

        for failingListCall in 1...2 {
            var listCalls = 0
            var partitionDiskWasCalled = false
            let partitioner = Self.partitioner(commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                    return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                    return ShellResult(status: 0, stdout: Self.diskInfoPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                    listCalls += 1
                    let stdout = listCalls == failingListCall ? "not a plist" : Self.diskListPlist()
                    return ShellResult(status: 0, stdout: stdout, stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                    partitionDiskWasCalled = true
                    return ShellResult(status: 0, stdout: "erased", stderr: "")
                }
                XCTFail("Unexpected command: \(executable) \(arguments)")
                return ShellResult(status: 127, stdout: "", stderr: "unexpected")
            })

            XCTAssertThrowsError(
                try partitioner.partition(
                    request: request,
                    expectedSummary: expectedSummary,
                    confirmation: expectedSummary.confirmationPhrase
                )
            )
            XCTAssertFalse(partitionDiskWasCalled)
        }
    }

    func testDryRunRejectsFailedDiskList() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: { executable, arguments, _, _ in
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                return ShellResult(status: 0, stdout: Self.diskInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                return ShellResult(status: 1, stdout: "", stderr: "list failed")
            }
            XCTFail("Unexpected command: \(executable) \(arguments)")
            return ShellResult(status: 127, stdout: "", stderr: "unexpected")
        })

        XCTAssertThrowsError(try partitioner.dryRunSummary(request: request)) { error in
            XCTAssertTrue(error.localizedDescription.contains("list failed"))
        }
    }

    func testDryRunRejectsUnknownWritableMediaState() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner(isReadOnly: nil))

        XCTAssertThrowsError(try partitioner.dryRunSummary(request: request)) { error in
            XCTAssertTrue(error.localizedDescription.contains("writable media state"))
        }
    }

    func testDryRunRejectsNegativeGeometry() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])

        for (totalSize, blockSize) in [(-4_000_000_000, 512), (4_000_000_000, -512)] {
            let partitioner = Self.partitioner(
                commandRunner: Self.fakeDiskutilRunner(
                    totalSize: Int64(totalSize),
                    deviceBlockSize: Int64(blockSize)
                )
            )

            XCTAssertThrowsError(try partitioner.dryRunSummary(request: request)) { error in
                XCTAssertTrue(error.localizedDescription.contains("negative or non-numeric disk geometry"))
            }
        }
    }

    func testDryRunUsesHardwareFingerprintWhenWholeDiskHasNoUUID() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner(mediaUUID: nil))

        let summary = try partitioner.dryRunSummary(request: request)

        XCTAssertTrue(summary.mediaIdentity.hasPrefix("media-identity-"))
    }

    func testDryRunUsesLiveAttachmentWhenPersistentIdentityMetadataIsMissing() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(
            commandRunner: Self.fakeDiskutilRunner(mediaUUID: nil, includeHardwareIdentity: false)
        )

        XCTAssertTrue(try partitioner.dryRunSummary(request: request).mediaIdentity.hasPrefix("media-identity-"))
    }

    func testDryRunRejectsMissingLiveAttachmentIdentity() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        let partitioner = NTFSPartitioner(
            commandRunner: Self.fakeDiskutilRunner(),
            attachmentIdentityProvider: { _ in nil }
        )

        XCTAssertThrowsError(try partitioner.dryRunSummary(request: request)) { error in
            XCTAssertTrue(error.localizedDescription.contains("live media attachment identity"))
        }
    }

    func testPartitionRejectsAttachmentReplacementAfterConfirmation() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        var attachmentChecks = 0
        var partitionDiskWasCalled = false
        let partitioner = NTFSPartitioner(
            commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                    return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                    return ShellResult(status: 0, stdout: Self.diskInfoPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                    return ShellResult(status: 0, stdout: Self.diskListPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                    partitionDiskWasCalled = true
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            },
            attachmentIdentityProvider: { _ in
                attachmentChecks += 1
                return attachmentChecks == 1 ? "ioregistry-test-a" : "ioregistry-test-b"
            }
        )
        let expectedSummary = try partitioner.dryRunSummary(request: request)

        XCTAssertThrowsError(
            try partitioner.partition(
                request: request,
                expectedSummary: expectedSummary,
                confirmation: expectedSummary.confirmationPhrase
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("identity changed"))
        }
        XCTAssertFalse(partitionDiskWasCalled)
    }

    func testPartitionFailsClosedAfterCorrectConfirmationAndStableIdentity() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        var partitionDiskWasCalled = false
        let partitioner = Self.partitioner(commandRunner: { executable, arguments, _, _ in
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                return ShellResult(status: 0, stdout: Self.diskInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                return ShellResult(status: 0, stdout: Self.diskListPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                partitionDiskWasCalled = true
                return ShellResult(status: 0, stdout: "erased", stderr: "")
            }
            XCTFail("Unexpected command: \(executable) \(arguments)")
            return ShellResult(status: 127, stdout: "", stderr: "unexpected")
        })
        let expectedSummary = try partitioner.dryRunSummary(request: request)

        XCTAssertThrowsError(
            try partitioner.partition(
                request: request,
                expectedSummary: expectedSummary,
                confirmation: expectedSummary.confirmationPhrase
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("execution is disabled"))
        }
        XCTAssertFalse(partitionDiskWasCalled)
    }

    func testPartitionRejectsPartitionMapChangeAfterConfirmation() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])
        var listCalls = 0
        var partitionDiskWasCalled = false
        let partitioner = Self.partitioner(commandRunner: { executable, arguments, _, _ in
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                return ShellResult(status: 0, stdout: Self.diskInfoPlist(), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                listCalls += 1
                return ShellResult(
                    status: 0,
                    stdout: Self.diskListPlist(partitionContent: listCalls == 1 ? "EFI" : "Apple_APFS"),
                    stderr: ""
                )
            }
            if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                partitionDiskWasCalled = true
            }
            return ShellResult(status: 0, stdout: "", stderr: "")
        })
        let expectedSummary = try partitioner.dryRunSummary(request: request)

        XCTAssertThrowsError(
            try partitioner.partition(
                request: request,
                expectedSummary: expectedSummary,
                confirmation: expectedSummary.confirmationPhrase
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("identity changed"))
        }
        XCTAssertFalse(partitionDiskWasCalled)
    }

    func testPartitionRejectsPartitionOffsetOrUUIDChangeAfterDisplayedDryRun() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk13", volumeNames: ["A", "B"])

        for (changedOffset, changedUUID) in [
            (409_640, "PARTITION-UUID-A"),
            (204_800, "PARTITION-UUID-B")
        ] {
            var listCalls = 0
            var partitionDiskWasCalled = false
            let partitioner = Self.partitioner(commandRunner: { executable, arguments, _, _ in
                if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13s1"] {
                    return ShellResult(status: 0, stdout: Self.diskPartitionInfoPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/disk13"] {
                    return ShellResult(status: 0, stdout: Self.diskInfoPlist(), stderr: "")
                }
                if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/disk13"] {
                    listCalls += 1
                    return ShellResult(
                        status: 0,
                        stdout: Self.diskListPlist(
                            partitionOffset: listCalls == 1 ? 204_800 : changedOffset,
                            partitionUUID: listCalls == 1 ? "PARTITION-UUID-A" : changedUUID
                        ),
                        stderr: ""
                    )
                }
                if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                    partitionDiskWasCalled = true
                }
                return ShellResult(status: 0, stdout: "", stderr: "")
            })
            let expectedSummary = try partitioner.dryRunSummary(request: request)

            XCTAssertThrowsError(
                try partitioner.partition(
                    request: request,
                    expectedSummary: expectedSummary,
                    confirmation: expectedSummary.confirmationPhrase
                )
            ) { error in
                XCTAssertTrue(
                    error.localizedDescription.contains("identity changed")
                        || error.localizedDescription.localizedCaseInsensitiveContains("mismatch")
                )
            }
            XCTAssertFalse(partitionDiskWasCalled)
        }
    }

    func testPartitionRejectsInternalDiskFromDiskutilInfo() throws {
        let request = try NTFSPartitionRequest(wholeDisk: "/dev/disk0", volumeNames: ["A", "B"])
        let partitioner = Self.partitioner(commandRunner: Self.fakeDiskutilRunner(diskIdentifier: "disk0", isInternal: true))

        XCTAssertThrowsError(try partitioner.dryRunSummary(request: request)) { error in
            XCTAssertTrue(error.localizedDescription.contains("internal"))
        }
    }

    private static func partitioner(commandRunner: @escaping NTFSPartitioner.CommandRunner) -> NTFSPartitioner {
        NTFSPartitioner(
            commandRunner: commandRunner,
            attachmentIdentityProvider: { _ in "ioregistry-test-a" }
        )
    }

    private static func fakeDiskutilRunner(
        diskIdentifier: String = "disk13",
        mediaName: String = "HP v115w",
        isInternal: Bool = false,
        isReadOnly: Bool? = false,
        mediaUUID: String? = "MEDIA-UUID-A",
        includeHardwareIdentity: Bool = true,
        totalSize: Int64 = 4_000_000_000,
        deviceBlockSize: Int64 = 512,
        useWholeDiskKey: Bool = false,
        useWritableMediaKey: Bool = false,
        useOSInternalMediaKey: Bool = false,
        conflictingInternalAliases: Bool = false
    ) -> NTFSPartitioner.CommandRunner {
        { executable, arguments, _, _ in
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/\(diskIdentifier)"] {
                return ShellResult(
                    status: 0,
                    stdout: diskInfoPlist(
                        diskIdentifier: diskIdentifier,
                        mediaName: mediaName,
                        isInternal: isInternal,
                        isReadOnly: isReadOnly,
                        mediaUUID: mediaUUID,
                        includeHardwareIdentity: includeHardwareIdentity,
                        totalSize: totalSize,
                        deviceBlockSize: deviceBlockSize,
                        useWholeDiskKey: useWholeDiskKey,
                        useWritableMediaKey: useWritableMediaKey,
                        useOSInternalMediaKey: useOSInternalMediaKey,
                        conflictingInternalAliases: conflictingInternalAliases
                    ),
                    stderr: ""
                )
            }
            if executable == "/usr/sbin/diskutil", arguments == ["info", "-plist", "/dev/\(diskIdentifier)s1"] {
                return ShellResult(
                    status: 0,
                    stdout: diskPartitionInfoPlist(diskIdentifier: diskIdentifier),
                    stderr: ""
                )
            }
            if executable == "/usr/sbin/diskutil", arguments == ["list", "-plist", "/dev/\(diskIdentifier)"] {
                return ShellResult(status: 0, stdout: diskListPlist(diskIdentifier: diskIdentifier), stderr: "")
            }
            if executable == "/usr/sbin/diskutil", arguments.first == "partitionDisk" {
                return ShellResult(status: 0, stdout: "partitioned", stderr: "")
            }
            XCTFail("Unexpected command: \(executable) \(arguments)")
            return ShellResult(status: 127, stdout: "", stderr: "unexpected")
        }
    }

    private static func diskInfoPlist(
        diskIdentifier: String = "disk13",
        mediaName: String = "HP v115w",
        isInternal: Bool = false,
        isReadOnly: Bool? = false,
        mediaUUID: String? = "MEDIA-UUID-A",
        includeHardwareIdentity: Bool = true,
        totalSize: Int64 = 4_000_000_000,
        deviceBlockSize: Int64 = 512,
        useWholeDiskKey: Bool = false,
        useWritableMediaKey: Bool = false,
        useOSInternalMediaKey: Bool = false,
        conflictingInternalAliases: Bool = false
    ) -> String {
        let wholeDiskKey = useWholeDiskKey ? "WholeDisk" : "Whole"
        let readOnlyKey = useWritableMediaKey ? "WritableMedia" : "MediaReadOnly"
        let writableEntry: String
        if let isReadOnly {
            let value = useWritableMediaKey ? !isReadOnly : isReadOnly
            writableEntry = "<key>\(readOnlyKey)</key><\(value ? "true" : "false")/>"
        } else {
            writableEntry = ""
        }
        let identityEntry = mediaUUID.map { "<key>MediaUUID</key><string>\($0)</string>" } ?? ""
        let internalEntry: String
        if conflictingInternalAliases {
            internalEntry = "<key>Internal</key><false/><key>OSInternalMedia</key><true/>"
        } else {
            let internalKey = useOSInternalMediaKey ? "OSInternalMedia" : "Internal"
            internalEntry = "<key>\(internalKey)</key><\(isInternal ? "true" : "false")/>"
        }
        let hardwareIdentityEntry = includeHardwareIdentity
            ? """
              <key>DeviceTreePath</key><string>IODeviceTree:/arm-io/usb-port-1</string>
              <key>IORegistryEntryName</key><string>HP v115w Media</string>
              """
            : ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>DeviceIdentifier</key><string>\(diskIdentifier)</string>
          <key>DeviceNode</key><string>/dev/\(diskIdentifier)</string>
          <key>MediaName</key><string>\(mediaName)</string>
          \(identityEntry)
          \(hardwareIdentityEntry)
          <key>TotalSize</key><integer>\(totalSize)</integer>
          <key>DeviceBlockSize</key><integer>\(deviceBlockSize)</integer>
          <key>BusProtocol</key><string>USB</string>
          <key>\(wholeDiskKey)</key><true/>
          \(internalEntry)
          <key>Removable</key><true/>
          <key>Ejectable</key><true/>
          \(writableEntry)
        </dict>
        </plist>
        """
    }

    private static func diskListPlist(
        diskIdentifier: String = "disk13",
        partitionContent: String = "EFI",
        partitionOffset: Int = 204_800,
        partitionUUID: String = "PARTITION-UUID-A"
    ) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>AllDisks</key>
          <array><string>\(diskIdentifier)</string><string>\(diskIdentifier)s1</string></array>
          <key>WholeDisks</key>
          <array><string>\(diskIdentifier)</string></array>
          <key>AllDisksAndPartitions</key>
          <array>
            <dict>
              <key>DeviceIdentifier</key><string>\(diskIdentifier)</string>
              <key>Content</key><string>GUID_partition_scheme</string>
              <key>Size</key><integer>4000000000</integer>
              <key>Partitions</key>
              <array>
                <dict>
                  <key>DeviceIdentifier</key><string>\(diskIdentifier)s1</string>
                  <key>Content</key><string>\(partitionContent)</string>
                  <key>Size</key><integer>209715200</integer>
                  <key>PartitionMapPartitionOffset</key><integer>\(partitionOffset)</integer>
                  <key>DiskUUID</key><string>\(partitionUUID)</string>
                </dict>
              </array>
            </dict>
          </array>
        </dict>
        </plist>
        """
    }

    private static func diskPartitionInfoPlist(
        diskIdentifier: String = "disk13",
        partitionContent: String = "EFI",
        partitionOffset: Int = 204_800,
        partitionUUID: String = "PARTITION-UUID-A",
        partitionSize: Int = 209_715_200
    ) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>DeviceIdentifier</key><string>\(diskIdentifier)s1</string>
          <key>DeviceNode</key><string>/dev/\(diskIdentifier)s1</string>
          <key>ParentWholeDisk</key><string>\(diskIdentifier)</string>
          <key>Content</key><string>\(partitionContent)</string>
          <key>Size</key><integer>\(partitionSize)</integer>
          <key>DeviceBlockSize</key><integer>512</integer>
          <key>PartitionMapPartitionOffset</key><integer>\(partitionOffset)</integer>
          <key>DiskUUID</key><string>\(partitionUUID)</string>
          <key>WholeDisk</key><false/>
          <key>Internal</key><false/>
          <key>WritableMedia</key><true/>
        </dict>
        </plist>
        """
    }
}
