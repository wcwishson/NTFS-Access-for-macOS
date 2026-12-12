@testable import NTFSAccessCore
import Darwin
import XCTest

final class DevicePathResolverTests: XCTestCase {
    func testRejectsNonDiskDevice() {
        XCTAssertThrowsError(try DevicePathResolver.normalizedBlockDevicePath("/dev/null"))
    }

    func testRejectsDiskPrefixPathTraversalAndExtraSlices() {
        XCTAssertThrowsError(
            try DevicePathResolver.normalizedBlockDevicePath("/dev/disk/../../etc/passwd")
        )
        XCTAssertThrowsError(
            try DevicePathResolver.normalizedBlockDevicePath("/dev/disk1s2s3")
        )
    }

    func testAttachmentIdentityRejectsMalformedBSDNamesBeforeIOKitLookup() {
        for name in [
            "disk13s2s3",
            "disk13/../disk0",
            "/dev/disk13suffix",
            "/dev/rdisk",
            "disk-1"
        ] {
            XCTAssertNil(PhysicalDriveIdentity.attachmentIdentity(for: name), name)
        }
    }

    func testNormalizesDiskIdentifierWhenPresent() throws {
        guard FileManager.default.fileExists(atPath: "/dev/disk0") else {
            throw XCTSkip("disk0 not present on this host")
        }

        let path = try DevicePathResolver.normalizedBlockDevicePath("disk0")
        XCTAssertEqual(path, "/dev/disk0")
    }

    func testFormatSafetyRejectsWholeDiskByDefault() {
        let geometry = DiskDeviceGeometry(
            blockDevicePath: "/dev/disk13",
            sectorSize: 512,
            totalSectors: 1000,
            partitionStartSector: nil,
            isWholeDisk: true,
            isInternal: false,
            mediaReadOnly: false,
            attachmentIdentity: "ioregistry-test-a",
            mediaIdentity: "test-target"
        )

        XCTAssertThrowsError(try DevicePathResolver.validateSafeFormatTarget(geometry)) { error in
            XCTAssertTrue(error.localizedDescription.contains("partition"))
        }
    }

    func testFormatSafetyRejectsInternalPartitionByDefault() {
        let geometry = DiskDeviceGeometry(
            blockDevicePath: "/dev/disk0s2",
            sectorSize: 512,
            totalSectors: 1000,
            partitionStartSector: 40,
            isWholeDisk: false,
            isInternal: true,
            mediaReadOnly: false,
            attachmentIdentity: "ioregistry-test-a",
            mediaIdentity: "test-target"
        )

        XCTAssertThrowsError(try DevicePathResolver.validateSafeFormatTarget(geometry)) { error in
            XCTAssertTrue(error.localizedDescription.contains("internal"))
        }
    }

    func testFormatSafetyRequiresPartitionShapedTargetByDefault() {
        let geometry = DiskDeviceGeometry(
            blockDevicePath: "/dev/disk13",
            sectorSize: 512,
            totalSectors: 1000,
            partitionStartSector: 40,
            isWholeDisk: false,
            isInternal: false,
            mediaReadOnly: false,
            attachmentIdentity: "ioregistry-test-a",
            mediaIdentity: "test-target"
        )

        XCTAssertThrowsError(try DevicePathResolver.validateSafeFormatTarget(geometry)) { error in
            XCTAssertTrue(error.localizedDescription.contains("/dev/disk13s2"))
        }
    }

    func testFormatSafetyAllowsExternalWritablePartition() throws {
        let geometry = DiskDeviceGeometry(
            blockDevicePath: "/dev/disk13s2",
            sectorSize: 512,
            totalSectors: 1000,
            partitionStartSector: 40,
            isWholeDisk: false,
            isInternal: false,
            mediaReadOnly: false,
            attachmentIdentity: "ioregistry-test-a",
            mediaIdentity: "test-target"
        )

        XCTAssertNoThrow(try DevicePathResolver.validateSafeFormatTarget(geometry))
    }

    func testFormatSafetyRejectsUnknownWritableState() {
        let geometry = DiskDeviceGeometry(
            blockDevicePath: "/dev/disk13s2",
            sectorSize: 512,
            totalSectors: 1000,
            partitionStartSector: 40,
            isWholeDisk: false,
            isInternal: false,
            mediaReadOnly: nil,
            attachmentIdentity: "ioregistry-test-a",
            mediaIdentity: "test-target"
        )

        XCTAssertThrowsError(try DevicePathResolver.validateSafeFormatTarget(geometry)) { error in
            XCTAssertTrue(error.localizedDescription.contains("writable media state"))
        }
    }

    func testGeometryRejectsMissingSectorSize() {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "Size": 4_096_000,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(from: plist, blockDevicePath: "/dev/disk13s2")
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("sector size"))
        }
    }

    func testGeometryRejectsNegativeSizeOffsetAndSectorSize() {
        let base: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        for (key, value) in [
            ("DeviceBlockSize", -512),
            ("Size", -4_096_000),
            ("PartitionMapPartitionOffset", -1_048_576)
        ] {
            var plist = base
            plist[key] = value
            XCTAssertThrowsError(
                try DevicePathResolver.diskGeometry(
                    from: plist,
                    blockDevicePath: "/dev/disk13s2",
                    attachmentIdentity: "ioregistry-test-a"
                )
            )
        }
    }

    func testGeometrySupportsFourKilobyteNativeSectors() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 4096,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.sectorSize, 4096)
        XCTAssertEqual(geometry.totalSectors, 1000)
        XCTAssertEqual(geometry.partitionStartSector, 256)
        XCTAssertEqual(geometry.mediaReadOnly, false)
        XCTAssertEqual(geometry.diskUUID, "DISK-UUID-A")
        XCTAssertNotNil(geometry.mediaIdentity)
        XCTAssertNoThrow(try DevicePathResolver.validateSafeFormatTarget(geometry))
    }

    func testGeometryCarriesDiskScannerIdentityAliases() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "APFSVolumeUUID": "VOLUME-UUID-A",
            "UUID": "MEDIA-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "FilesystemType": "ntfs",
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.volumeUUID, "VOLUME-UUID-A")
        XCTAssertEqual(geometry.mediaUUID, "MEDIA-UUID-A")
        XCTAssertTrue(geometry.isNTFS)
    }

    func testGeometryDerivesUnmountedStateWhenMountedKeyIsAbsentButMountPointIsEmpty() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "MountPoint": "",
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.isMounted, false)
        XCTAssertNoThrow(try DevicePathResolver.validateSafeFormatTarget(geometry))
    }

    func testGeometryDerivesMountedStateFromMountPointWhenMountedKeyIsAbsent() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "MountPoint": "/Volumes/Test",
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.isMounted, true)
        XCTAssertThrowsError(try DevicePathResolver.validateSafeFormatTarget(geometry)) { error in
            XCTAssertTrue(error.localizedDescription.contains("mounted or mount-state-unknown"))
        }
    }

    func testGeometryRejectsConflictingMountedKeyAndMountPointMetadata() {
        for (declared, mountPoint) in [(true, ""), (false, "/Volumes/Test")] {
            let plist: [String: Any] = [
                "DeviceIdentifier": "disk13s2",
                "DeviceNode": "/dev/disk13s2",
                "DiskUUID": "DISK-UUID-A",
                "DeviceBlockSize": 512,
                "Size": 4_096_000,
                "PartitionMapPartitionOffset": 1_048_576,
                "WholeDisk": false,
                "Internal": false,
                "Mounted": declared,
                "MountPoint": mountPoint,
                "WritableMedia": true
            ]
            XCTAssertThrowsError(
                try DevicePathResolver.diskGeometry(
                    from: plist,
                    blockDevicePath: "/dev/disk13s2",
                    attachmentIdentity: "ioregistry-test-a"
                )
            ) { error in
                XCTAssertTrue(error.localizedDescription.contains("Conflicting mounted-state metadata"))
            }
        }
    }

    func testGeometryAcceptsOffsetAliasAndRejectsConflictingGeometryAliases() throws {
        let base: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 4096,
            "Size": 4_096_000,
            "Offset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]
        let geometry = try DevicePathResolver.diskGeometry(
            from: base,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )
        XCTAssertEqual(geometry.partitionStartSector, 256)

        for (key, value) in [
            ("BlockSize", 512),
            ("IOKitSize", 8_192_000),
            ("PartitionMapPartitionOffset", 2_097_152)
        ] {
            var conflicting = base
            conflicting[key] = value
            XCTAssertThrowsError(
                try DevicePathResolver.diskGeometry(
                    from: conflicting,
                    blockDevicePath: "/dev/disk13s2",
                    attachmentIdentity: "ioregistry-test-a"
                )
            ) { error in
                XCTAssertTrue(error.localizedDescription.contains("Conflicting disk geometry"))
            }
        }
    }

    func testGeometryAcceptsFilesystemCapacitySmallerThanPhysicalPartition() throws {
        var plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 3_836_739_584,
            "IOKitSize": 3_836_739_584,
            "TotalSize": 3_836_735_488,
            "VolumeSize": 3_836_735_488,
            "PartitionMapPartitionOffset": 210_763_776,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": true,
            "MountPoint": "/Volumes/Test",
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.totalSectors, 3_836_739_584 / 512)
        plist["IOKitSize"] = 3_836_739_072
        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(
                from: plist,
                blockDevicePath: "/dev/disk13s2",
                attachmentIdentity: "ioregistry-test-a"
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Conflicting disk geometry"))
        }
    }

    func testGeometryUsesPhysicalPartitionWhenFilesystemCapacityIsUnavailable() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 3_836_739_584,
            "IOKitSize": 3_836_739_584,
            "TotalSize": 0,
            "VolumeSize": 0,
            "PartitionMapPartitionOffset": 210_763_776,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.totalSectors, 3_836_739_584 / 512)
    }

    func testGeometryRejectsFilesystemCapacityLargerThanPhysicalPartition() {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "IOKitSize": 4_096_000,
            "TotalSize": 4_096_512,
            "WholeDisk": false,
            "Internal": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(
                from: plist,
                blockDevicePath: "/dev/disk13s2",
                attachmentIdentity: "ioregistry-test-a"
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("filesystem capacity"))
        }
    }

    func testGeometryAcceptsOSInternalMediaAlias() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "OSInternalMedia": false,
            "Mounted": false,
            "WritableMedia": true
        ]

        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertEqual(geometry.isInternal, false)
        XCTAssertNoThrow(try DevicePathResolver.validateSafeFormatTarget(geometry))
    }

    func testGeometryRejectsConflictingClassificationAliases() {
        let base: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "OSInternalMedia": true,
            "WritableMedia": true
        ]

        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(from: base, blockDevicePath: "/dev/disk13s2")
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Conflicting disk metadata"))
        }

        var conflictingWholeDisk = base
        conflictingWholeDisk["OSInternalMedia"] = false
        conflictingWholeDisk["Whole"] = true
        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(
                from: conflictingWholeDisk,
                blockDevicePath: "/dev/disk13s2"
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Conflicting disk metadata"))
        }
    }

    func testGeometryRejectsConflictingWritableState() {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 4096,
            "Size": 4_096_000,
            "WholeDisk": false,
            "Internal": false,
            "MediaReadOnly": false,
            "WritableMedia": false
        ]

        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(from: plist, blockDevicePath: "/dev/disk13s2")
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Conflicting writable media state"))
        }
    }

    func testGeometryRejectsMismatchedDiskutilIdentity() {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk99s2",
            "DeviceNode": "/dev/disk99s2",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "WritableMedia": true
        ]

        XCTAssertThrowsError(
            try DevicePathResolver.diskGeometry(from: plist, blockDevicePath: "/dev/disk13s2")
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("mismatched device identity"))
        }
    }

    func testFormatSafetyRejectsMissingImmutableIdentity() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DeviceBlockSize": 512,
            "Size": 4_096_000,
            "PartitionMapPartitionOffset": 1_048_576,
            "WholeDisk": false,
            "Internal": false,
            "WritableMedia": true
        ]
        let geometry = try DevicePathResolver.diskGeometry(
            from: plist,
            blockDevicePath: "/dev/disk13s2"
        )

        XCTAssertNil(geometry.mediaIdentity)
        XCTAssertThrowsError(try DevicePathResolver.validateSafeFormatTarget(geometry)) { error in
            XCTAssertTrue(error.localizedDescription.contains("immutable media identity"))
        }
    }

    func testFormatTargetComparisonDetectsMediaOrGeometryChange() throws {
        func geometry(
            uuid: String,
            size: UInt64,
            offset: UInt64 = 1_048_576,
            attachment: String = "ioregistry-test-a"
        ) throws -> DiskDeviceGeometry {
            try DevicePathResolver.diskGeometry(
                from: [
                    "DeviceIdentifier": "disk13s2",
                    "DeviceNode": "/dev/disk13s2",
                    "DiskUUID": uuid,
                    "DeviceBlockSize": 512,
                    "Size": size,
                    "PartitionMapPartitionOffset": offset,
                    "WholeDisk": false,
                    "Internal": false,
                    "Mounted": false,
                    "WritableMedia": true
                ],
                blockDevicePath: "/dev/disk13s2",
                attachmentIdentity: attachment
            )
        }

        let original = try geometry(uuid: "DISK-UUID-A", size: 4_096_000)
        XCTAssertTrue(original.hasSameFormatTarget(as: try geometry(uuid: "DISK-UUID-A", size: 4_096_000)))
        XCTAssertFalse(original.hasSameFormatTarget(as: try geometry(uuid: "DISK-UUID-B", size: 4_096_000)))
        XCTAssertFalse(original.hasSameFormatTarget(as: try geometry(uuid: "DISK-UUID-A", size: 8_192_000)))
        XCTAssertFalse(original.hasSameFormatTarget(as: try geometry(
            uuid: "DISK-UUID-A",
            size: 4_096_000,
            offset: 2_097_152
        )))
        XCTAssertFalse(original.hasSameFormatTarget(as: try geometry(
            uuid: "DISK-UUID-A",
            size: 4_096_000,
            attachment: "ioregistry-test-b"
        )))
    }

    func testParentWholeDiskValidationAcceptsVerifiedPhysicalMapMembership() throws {
        let fixture = try Self.parentValidationFixture()

        XCTAssertNoThrow(
            try DevicePathResolver.validateParentWholeDisk(
                partitionPlist: fixture.partitionPlist,
                partitionGeometry: fixture.geometry,
                parentIdentifier: "disk13",
                parentPlist: fixture.parentPlist,
                partitionMapPlist: fixture.partitionMapPlist
            )
        )
    }

    func testParentWholeDiskValidationRejectsMissingOrWrongPartitionMapMembership() throws {
        for mapPartitionIdentifier in ["disk13s3", nil] as [String?] {
            let fixture = try Self.parentValidationFixture(
                mapPartitionIdentifier: mapPartitionIdentifier
            )

            XCTAssertThrowsError(
                try DevicePathResolver.validateParentWholeDisk(
                    partitionPlist: fixture.partitionPlist,
                    partitionGeometry: fixture.geometry,
                    parentIdentifier: "disk13",
                    parentPlist: fixture.parentPlist,
                    partitionMapPlist: fixture.partitionMapPlist
                )
            ) { error in
                XCTAssertTrue(error.localizedDescription.contains("verified parent partition map"))
            }
        }
    }

    func testParentWholeDiskValidationRejectsPartitionUUIDMismatch() throws {
        let fixture = try Self.parentValidationFixture(mapPartitionUUID: "DISK-UUID-B")

        XCTAssertThrowsError(
            try DevicePathResolver.validateParentWholeDisk(
                partitionPlist: fixture.partitionPlist,
                partitionGeometry: fixture.geometry,
                parentIdentifier: "disk13",
                parentPlist: fixture.parentPlist,
                partitionMapPlist: fixture.partitionMapPlist
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("DiskUUID"))
        }
    }

    func testParentWholeDiskValidationRejectsPartitionOffsetMismatch() throws {
        var fixture = try Self.parentValidationFixture()
        var entries = fixture.partitionMapPlist["AllDisksAndPartitions"] as! [[String: Any]]
        var parent = entries[0]
        var partitions = parent["Partitions"] as! [[String: Any]]
        partitions[0]["PartitionMapPartitionOffset"] = 2_097_152
        parent["Partitions"] = partitions
        entries[0] = parent
        fixture.partitionMapPlist["AllDisksAndPartitions"] = entries

        XCTAssertThrowsError(
            try DevicePathResolver.validateParentWholeDisk(
                partitionPlist: fixture.partitionPlist,
                partitionGeometry: fixture.geometry,
                parentIdentifier: "disk13",
                parentPlist: fixture.parentPlist,
                partitionMapPlist: fixture.partitionMapPlist
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("offset"))
        }
    }

    func testParentWholeDiskValidationRejectsInternalOrMismatchedWritableState() throws {
        for key in ["Internal", "WritableMedia"] {
            var fixture = try Self.parentValidationFixture()
            fixture.parentPlist[key] = key == "Internal"

            XCTAssertThrowsError(
                try DevicePathResolver.validateParentWholeDisk(
                    partitionPlist: fixture.partitionPlist,
                    partitionGeometry: fixture.geometry,
                    parentIdentifier: "disk13",
                    parentPlist: fixture.parentPlist,
                    partitionMapPlist: fixture.partitionMapPlist
                )
            )
        }
    }

    func testParentWholeDiskValidationAcceptsConsistentlyReadOnlyMedia() throws {
        var fixture = try Self.parentValidationFixture()
        fixture.partitionPlist["WritableMedia"] = false
        fixture.parentPlist["WritableMedia"] = false
        let geometry = try DevicePathResolver.diskGeometry(
            from: fixture.partitionPlist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )

        XCTAssertNoThrow(
            try DevicePathResolver.validateParentWholeDisk(
                partitionPlist: fixture.partitionPlist,
                partitionGeometry: geometry,
                parentIdentifier: "disk13",
                parentPlist: fixture.parentPlist,
                partitionMapPlist: fixture.partitionMapPlist
            )
        )
    }

    func testParentWholeDiskValidationRejectsPartitionOutsideParentBounds() throws {
        let fixture = try Self.parentValidationFixture(
            partitionSize: 512_000,
            partitionOffset: 512_000,
            parentSize: 900_000
        )

        XCTAssertThrowsError(
            try DevicePathResolver.validateParentWholeDisk(
                partitionPlist: fixture.partitionPlist,
                partitionGeometry: fixture.geometry,
                parentIdentifier: "disk13",
                parentPlist: fixture.parentPlist,
                partitionMapPlist: fixture.partitionMapPlist
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("exceeds its parent"))
        }
    }

    func testOpenStableMountTargetRequestsReadOnlyDescriptorForReadOnlyMedia() {
        var openedFlags: Int32?
        let identity = MountTargetNodeIdentity(
            deviceNumber: dev_t(1234),
            deviceType: mode_t(S_IFBLK)
        )
        let operations = MountTargetOpenOperations(
            normalizeBlockDevicePath: { _ in "/dev/disk13s2" },
            openDevice: { _, flags in
                openedFlags = flags
                errno = EACCES
                return -1
            },
            descriptorIdentity: { _ in identity },
            pathIdentity: { _ in identity },
            attachmentIdentity: { _, _ in "attachment-a" }
        )

        XCTAssertThrowsError(
            try DevicePathResolver.openStableMountTarget(
                for: Self.mountTargetVolume(),
                access: .readOnly,
                inheritedDescriptor: 3,
                geometryResolver: { _ in Self.mountTargetGeometry(mediaReadOnly: true) },
                operations: operations
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Unable to open mount target"))
        }
        XCTAssertEqual(openedFlags.map { $0 & O_ACCMODE }, O_RDONLY)
        XCTAssertEqual(openedFlags.map { $0 & O_CLOEXEC }, O_CLOEXEC)
        XCTAssertEqual(openedFlags.map { $0 & O_NOFOLLOW }, O_NOFOLLOW)
    }

    func testOpenStableMountTargetRawModeUsesCharacterNodeAndBlockGeometry() throws {
        let descriptor = try makeTestDescriptor()
        defer { closeIfOpen(descriptor) }
        var openedPath: String?
        var geometryPath: String?
        var identityPaths: [String] = []
        let rawIdentity = MountTargetNodeIdentity(
            deviceNumber: dev_t(4321),
            deviceType: mode_t(S_IFCHR)
        )
        let blockIdentity = MountTargetNodeIdentity(
            deviceNumber: dev_t(1234),
            deviceType: mode_t(S_IFBLK)
        )
        let operations = MountTargetOpenOperations(
            normalizeBlockDevicePath: { _ in "/dev/disk13s2" },
            mountDevicePath: { blockPath, kind in
                XCTAssertEqual(blockPath, "/dev/disk13s2")
                XCTAssertEqual(kind, .raw)
                return "/dev/rdisk13s2"
            },
            openDevice: { path, _ in
                openedPath = path
                return descriptor
            },
            descriptorIdentity: { _ in rawIdentity },
            pathIdentity: { path in
                identityPaths.append(path)
                return path == "/dev/rdisk13s2" ? rawIdentity : blockIdentity
            },
            attachmentIdentity: { _, _ in "attachment-a" }
        )

        XCTAssertNoThrow(
            try DevicePathResolver.openStableMountTarget(
                for: Self.mountTargetVolume(),
                access: .readWrite,
                nodeKind: .raw,
                inheritedDescriptor: 3,
                geometryResolver: { path in
                    geometryPath = path
                    return Self.mountTargetGeometry()
                },
                operations: operations
            )
        )
        XCTAssertEqual(openedPath, "/dev/rdisk13s2")
        XCTAssertEqual(geometryPath, "/dev/disk13s2")
        XCTAssertEqual(identityPaths, ["/dev/rdisk13s2", "/dev/disk13s2"])
    }

    func testCheckedByteCountRejectsOverflowInsteadOfTrapping() {
        XCTAssertThrowsError(
            try DevicePathResolver.checkedByteCount(UInt64.max, 2)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("overflow"), error.localizedDescription)
        }
    }

    func testOpenStableMountTargetRejectsFreshGeometryIdentityMismatchAndClosesDescriptor() throws {
        let descriptor = try makeTestDescriptor()
        defer { closeIfOpen(descriptor) }
        var geometryCalls = 0

        XCTAssertThrowsError(
            try DevicePathResolver.openStableMountTarget(
                for: Self.mountTargetVolume(),
                access: .readWrite,
                inheritedDescriptor: 3,
                geometryResolver: { _ in
                    geometryCalls += 1
                    return Self.mountTargetGeometry(volumeUUID: "VOLUME-B")
                },
                operations: Self.mountTargetOperations(descriptor: descriptor)
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("volume identity does not match"))
        }
        XCTAssertEqual(geometryCalls, 1)
        XCTAssertTrue(isClosed(descriptor))
    }

    func testOpenStableMountTargetRejectsDetachAfterOpenAndClosesDescriptor() throws {
        let descriptor = try makeTestDescriptor()
        defer { closeIfOpen(descriptor) }
        var geometryCalls = 0

        XCTAssertThrowsError(
            try DevicePathResolver.openStableMountTarget(
                for: Self.mountTargetVolume(),
                access: .readWrite,
                inheritedDescriptor: 3,
                geometryResolver: { _ in
                    geometryCalls += 1
                    if geometryCalls == 1 {
                        throw AppError(message: "device detached during open")
                    }
                    return Self.mountTargetGeometry()
                },
                operations: Self.mountTargetOperations(descriptor: descriptor)
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("detached"))
        }
        XCTAssertEqual(geometryCalls, 1)
        XCTAssertTrue(isClosed(descriptor))
    }

    func testOpenStableMountTargetRejectsReusedBSDNodeAndClosesDescriptor() throws {
        let descriptor = try makeTestDescriptor()
        defer { closeIfOpen(descriptor) }
        var volumeCalls = 0

        XCTAssertThrowsError(
            try DevicePathResolver.openStableMountTarget(
                for: Self.mountTargetVolume(),
                access: .readWrite,
                inheritedDescriptor: 3,
                geometryResolver: { _ in
                    volumeCalls += 1
                    return Self.mountTargetGeometry(
                        mediaIdentity: "media-b",
                        volumeUUID: "VOLUME-B"
                    )
                },
                operations: Self.mountTargetOperations(descriptor: descriptor)
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("volume identity does not match"))
        }
        XCTAssertEqual(volumeCalls, 1)
        XCTAssertTrue(isClosed(descriptor))
    }

    private func makeTestDescriptor() throws -> Int32 {
        let descriptor = Darwin.open("/dev/null", O_RDONLY)
        guard descriptor >= 0 else {
            throw AppError(message: "could not open test descriptor")
        }
        return descriptor
    }

    private func isClosed(_ descriptor: Int32) -> Bool {
        errno = 0
        return fcntl(descriptor, F_GETFD) == -1 && errno == EBADF
    }

    private func closeIfOpen(_ descriptor: Int32) {
        if !isClosed(descriptor) {
            Darwin.close(descriptor)
        }
    }

    private static func mountTargetVolume(volumeUUID: String = "VOLUME-A") -> DiskVolume {
        DiskVolume(
            deviceIdentifier: "disk13s2",
            deviceNode: "/dev/disk13s2",
            volumeUUID: volumeUUID,
            physicalDriveIdentity: "physical-a",
            parentWholeDisk: "disk13",
            partitionMapPartitionOffset: 1_048_576,
            size: 4_096_000,
            volumeName: "Test",
            mediaName: "Test",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )
    }

    private static func mountTargetGeometry(
        mediaIdentity: String = "media-a",
        mediaReadOnly: Bool = false,
        volumeUUID: String = "VOLUME-A"
    ) -> DiskDeviceGeometry {
        DiskDeviceGeometry(
            blockDevicePath: "/dev/disk13s2",
            sectorSize: 512,
            totalSectors: 8_000,
            partitionStartSector: 2_048,
            isWholeDisk: false,
            isInternal: false,
            mediaReadOnly: mediaReadOnly,
            isMounted: false,
            parentWholeDisk: "disk13",
            attachmentIdentity: "attachment-a",
            mediaIdentity: mediaIdentity,
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            volumeUUID: volumeUUID,
            physicalDriveIdentity: "physical-a"
        )
    }

    private static func mountTargetOperations(descriptor: Int32) -> MountTargetOpenOperations {
        let identity = MountTargetNodeIdentity(
            deviceNumber: dev_t(1234),
            deviceType: mode_t(S_IFBLK)
        )
        return MountTargetOpenOperations(
            normalizeBlockDevicePath: { _ in "/dev/disk13s2" },
            openDevice: { _, _ in descriptor },
            descriptorIdentity: { _ in identity },
            pathIdentity: { _ in identity },
            attachmentIdentity: { _, _ in "attachment-a" }
        )
    }

    private static func parentValidationFixture(
        partitionSize: UInt64 = 4_096_000,
        partitionOffset: UInt64 = 1_048_576,
        parentSize: UInt64 = 8_192_000,
        mapPartitionIdentifier: String? = "disk13s2",
        mapPartitionUUID: String? = "DISK-UUID-A"
    ) throws -> (
        partitionPlist: [String: Any],
        geometry: DiskDeviceGeometry,
        parentPlist: [String: Any],
        partitionMapPlist: [String: Any]
    ) {
        let partitionPlist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "ParentWholeDisk": "disk13",
            "DiskUUID": "DISK-UUID-A",
            "DeviceBlockSize": 512,
            "Size": partitionSize,
            "PartitionMapPartitionOffset": partitionOffset,
            "WholeDisk": false,
            "Internal": false,
            "WritableMedia": true
        ]
        let geometry = try DevicePathResolver.diskGeometry(
            from: partitionPlist,
            blockDevicePath: "/dev/disk13s2",
            attachmentIdentity: "ioregistry-test-a"
        )
        let parentPlist: [String: Any] = [
            "DeviceIdentifier": "disk13",
            "DeviceNode": "/dev/disk13",
            "DeviceBlockSize": 512,
            "Size": parentSize,
            "WholeDisk": true,
            "Internal": false,
            "WritableMedia": true,
            "VirtualOrPhysical": "Physical"
        ]
        var partitions: [[String: Any]] = []
        if let mapPartitionIdentifier {
            var partition: [String: Any] = [
                "DeviceIdentifier": mapPartitionIdentifier,
                "Size": partitionSize,
                "PartitionMapPartitionOffset": partitionOffset
            ]
            if let mapPartitionUUID {
                partition["DiskUUID"] = mapPartitionUUID
            }
            partitions.append(partition)
        }
        let partitionMapPlist: [String: Any] = [
            "AllDisks": ["disk13"] + partitions.compactMap { $0["DeviceIdentifier"] as? String },
            "WholeDisks": ["disk13"],
            "AllDisksAndPartitions": [[
                "DeviceIdentifier": "disk13",
                "Size": parentSize,
                "Partitions": partitions
            ]]
        ]
        return (partitionPlist, geometry, parentPlist, partitionMapPlist)
    }
}
