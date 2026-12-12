@testable import NTFSAccessCore
import Darwin
import XCTest

final class DiskScannerTests: XCTestCase {
    func testKernelTableRequiresExactWritableMountAndPresentSource() throws {
        var entry = statfs()
        XCTAssertEqual(statfs("/private/tmp", &entry), 0)
        let fp = try MountedFilesystemFingerprint(stat: entry)
        try XCTSkipUnless(fp.source.hasPrefix("/dev/") && entry.f_flags & UInt32(MNT_RDONLY) == 0)
        var present = true
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in XCTFail("no diskutil required"); return [:] },
            deviceNodePresenceResolver: { present && $0 == fp.source }
        )
        XCTAssertTrue(scanner.stillListsMount(fp))
        XCTAssertFalse(scanner.stillListsMount(MountedFilesystemFingerprint(
            source: fp.source, target: fp.target, filesystemType: fp.filesystemType,
            fsid0: fp.fsid0, fsid1: fp.fsid1 &+ 1
        )))
        present = false
        XCTAssertFalse(scanner.stillListsMount(fp))
    }

    func testPhysicalDriveIdentityIsResolvedOnceForMultiplePartitions() {
        var resolvedWholeDisks: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in [:] },
            physicalDriveIdentityResolver: { wholeDisk, _ in
                resolvedWholeDisks.append(wholeDisk)
                return "physical-\(wholeDisk)"
            }
        )
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [[
                "DeviceIdentifier": "disk4",
                "Content": "GUID_partition_scheme",
                "Partitions": [
                    [
                        "DeviceIdentifier": "disk4s1",
                        "Content": "Windows_NTFS",
                        "VolumeName": "One"
                    ],
                    [
                        "DeviceIdentifier": "disk4s2",
                        "Content": "Windows_NTFS",
                        "VolumeName": "Two"
                    ]
                ]
            ]]
        ]

        let volumes = scanner.parseDiskListVolumes(plist)

        XCTAssertEqual(volumes.map(\.physicalDriveIdentity), ["physical-disk4", "physical-disk4"])
        XCTAssertEqual(resolvedWholeDisks, ["disk4"])
    }

    func testInventoryInfoEnrichmentReusesPhysicalDriveIdentityAcrossPartitions() throws {
        var identityCalls: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "MediaName": "Test Drive",
                            "Partitions": [
                                [
                                    "DeviceIdentifier": "disk4s1",
                                    "Content": "Microsoft_Basic_Data",
                                    "DiskUUID": "PARTITION-ONE",
                                    "Size": 1_000_000_000,
                                    "PartitionMapPartitionOffset": 1_048_576
                                ],
                                [
                                    "DeviceIdentifier": "disk4s2",
                                    "Content": "Microsoft_Basic_Data",
                                    "DiskUUID": "PARTITION-TWO",
                                    "Size": 1_000_000_000,
                                    "PartitionMapPartitionOffset": 1_001_048_576
                                ]
                            ]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4s1"], ["info", "-plist", "/dev/disk4s2"]:
                    let identifier = String(arguments[2].dropFirst("/dev/".count))
                    return [
                        "DeviceIdentifier": identifier,
                        "DeviceNode": "/dev/\(identifier)",
                        "DiskUUID": identifier == "disk4s1" ? "PARTITION-ONE" : "PARTITION-TWO",
                        "ParentWholeDisk": "disk4",
                        "ParentWholeDiskName": "Test Drive",
                        "FilesystemType": "ntfsaccess",
                        "VolumeName": identifier,
                        "Mounted": false,
                        "Internal": false,
                        "Size": 1_000_000_000,
                        "PartitionMapPartitionOffset": identifier == "disk4s1" ? 1_048_576 : 1_001_048_576
                    ]
                case ["info", "-plist", "/dev/disk4"]:
                    return [
                        "DeviceIdentifier": "disk4",
                        "DeviceNode": "/dev/disk4",
                        "MediaName": "Test Drive",
                        "WholeDisk": true,
                        "Internal": false
                    ]
                default:
                    XCTFail("unexpected diskutil request: \(arguments)")
                    return [:]
                }
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in
                identityCalls.append(wholeDisk)
                return "physical-\(wholeDisk)"
            }
        )

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk4s1", "disk4s2"])
        XCTAssertEqual(volumes.map(\.physicalDriveIdentity), ["physical-disk4", "physical-disk4"])
        XCTAssertEqual(identityCalls, ["disk4"])
    }

    func testInventoryCacheReusesExternalListWithinTTL() throws {
        var listCallCount = 0
        var now = Date(timeIntervalSince1970: 100)
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                guard arguments == ["list", "-plist", "external", "physical"] else {
                    return [:]
                }
                listCallCount += 1
                return [
                    "AllDisksAndPartitions": [[
                        "DeviceIdentifier": "disk4",
                        "MediaName": "Test Drive",
                        "Partitions": [[
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk4s2",
                            "DiskUUID": "TEST-DISK-UUID",
                            "VolumeName": "Test",
                            "Size": 3_000_000_000,
                            "PartitionMapPartitionOffset": 1_048_576
                        ]]
                    ]]
                ]
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(wholeDisk)" },
            now: { now },
            mountedStateResolver: { _, _ in
                XCTFail("unmounted inventory should not require a mount-state probe")
                return nil
            }
        )

        _ = try scanner.listNTFSVolumes(externalOnly: true)
        _ = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(listCallCount, 1)
        now = now.addingTimeInterval(29)
        _ = try scanner.listNTFSVolumes(externalOnly: true)
        XCTAssertEqual(listCallCount, 1)

        now = now.addingTimeInterval(1)
        _ = try scanner.listNTFSVolumes(externalOnly: true)
        XCTAssertEqual(listCallCount, 2)
    }

    func testCachedInventoryDropsUnmountedVolumeWhenDeviceNodeDisappears() throws {
        var deviceNodePresent = true
        var listCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                guard arguments == ["list", "-plist", "external", "physical"] else {
                    XCTFail("Missing device must not be re-queried: \(arguments)")
                    return [:]
                }
                listCallCount += 1
                return [
                    "AllDisksAndPartitions": [[
                        "DeviceIdentifier": "disk4",
                        "MediaName": "Test Drive",
                        "Partitions": [[
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk4s2",
                            "DiskUUID": "TEST-DISK-UUID",
                            "VolumeName": "Test",
                            "Size": 3_000_000_000,
                            "PartitionMapPartitionOffset": 1_048_576
                        ]]
                    ]]
                ]
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(wholeDisk)" },
            deviceNodePresenceResolver: { _ in deviceNodePresent }
        )

        XCTAssertEqual(try scanner.listNTFSVolumes(externalOnly: true).count, 1)
        deviceNodePresent = false

        XCTAssertTrue(try scanner.listNTFSVolumes(externalOnly: true).isEmpty)
        XCTAssertEqual(listCallCount, 1)
    }

    func testDuplicateNTFSIdentifiersRefuseScanAndInvalidateCache() throws {
        var calls = 0
        let scanner = DiskScanner(diskutilPlistRunner: { args, _, _ in
            XCTAssertEqual(args, ["list", "-plist", "external", "physical"])
            calls += 1
            let part = ["Content": "Windows_NTFS", "DeviceIdentifier": "disk4s2"]
            return ["AllDisksAndPartitions": [[
                "DeviceIdentifier": "disk4", "MediaName": "Test Drive", "Partitions": [part, part]
            ]]]
        }, physicalDriveIdentityResolver: { _, _ in "drive" })
        for _ in 0..<2 {
            XCTAssertThrowsError(try scanner.listNTFSVolumes(externalOnly: true)) { error in
                XCTAssertTrue(error.localizedDescription.contains("Ambiguous disk inventory"))
            }
        }
        XCTAssertEqual(calls, 2)
    }

    func testInvalidationDuringListCannotRepublishStaleInventory() throws {
        var calls = 0
        weak var current: DiskScanner?
        let scanner = DiskScanner(diskutilPlistRunner: { _, _, _ in
            calls += 1
            if calls == 1 { current?.invalidateInventoryCache() }
            return ["AllDisksAndPartitions": []]
        })
        current = scanner
        XCTAssertThrowsError(try scanner.listNTFSVolumes(externalOnly: true))
        XCTAssertTrue(try scanner.listNTFSVolumes(externalOnly: true).isEmpty)
        XCTAssertEqual(calls, 2)
    }

    func testInventoryCacheInvalidationForcesFreshExternalList() throws {
        var listCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                XCTAssertEqual(arguments, ["list", "-plist", "external", "physical"])
                listCallCount += 1
                return [
                    "AllDisksAndPartitions": [[
                        "DeviceIdentifier": "disk4",
                        "MediaName": "Test Drive",
                        "Partitions": [[
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk4s2",
                            "DiskUUID": "TEST-DISK-UUID",
                            "VolumeName": "Test",
                            "Size": 3_000_000_000,
                            "PartitionMapPartitionOffset": 1_048_576
                        ]]
                    ]]
                ]
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(wholeDisk)" }
        )

        _ = try scanner.listNTFSVolumes(externalOnly: true)
        scanner.invalidateInventoryCache()
        _ = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(listCallCount, 2)
    }

    func testParentWholeDiskNameCacheAvoidsRepeatedInfoLookupsWithinTTL() throws {
        var listCallCount = 0
        var parentInfoCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    listCallCount += 1
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "Partitions": [[
                                "Content": "Windows_NTFS",
                                "DeviceIdentifier": "disk4s2",
                                "DiskUUID": "TEST-DISK-UUID",
                                "VolumeName": "Test",
                                "Size": 3_000_000_000,
                                "PartitionMapPartitionOffset": 1_048_576
                            ]]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4"]:
                    parentInfoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4",
                        "DeviceNode": "/dev/disk4",
                        "MediaName": "Test Drive",
                        "WholeDisk": true,
                        "Internal": false
                    ]
                default:
                    XCTFail("unexpected diskutil request: \(arguments)")
                    return [:]
                }
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(\(wholeDisk))" },
            inventoryCacheTTL: 15,
            deviceNodePresenceResolver: { $0 == "/dev/disk4s2" }
        )

        let first = try scanner.listNTFSVolumes(externalOnly: true)
        let second = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(first.first?.parentWholeDiskName, "Test Drive")
        XCTAssertEqual(second.first?.parentWholeDiskName, "Test Drive")
        XCTAssertEqual(listCallCount, 1)
        XCTAssertEqual(parentInfoCallCount, 1)
    }

    func testParentWholeDiskNameCacheExpiresWithInventoryTTL() throws {
        var now = Date(timeIntervalSince1970: 100)
        var parentInfoCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "Partitions": [[
                                "Content": "Windows_NTFS",
                                "DeviceIdentifier": "disk4s2",
                                "DiskUUID": "TEST-DISK-UUID",
                                "VolumeName": "Test",
                                "Size": 3_000_000_000,
                                "PartitionMapPartitionOffset": 1_048_576
                            ]]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4"]:
                    parentInfoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4",
                        "DeviceNode": "/dev/disk4",
                        "MediaName": "Test Drive",
                        "WholeDisk": true,
                        "Internal": false
                    ]
                default:
                    XCTFail("unexpected diskutil request: \(arguments)")
                    return [:]
                }
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(\(wholeDisk))" },
            inventoryCacheTTL: 15,
            now: { now }
        )

        _ = try scanner.listNTFSVolumes(externalOnly: true)
        now = now.addingTimeInterval(15)
        _ = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(parentInfoCallCount, 2)
    }

    func testInventoryInvalidationClearsParentWholeDiskNameCache() throws {
        var parentInfoCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "Partitions": [[
                                "Content": "Windows_NTFS",
                                "DeviceIdentifier": "disk4s2",
                                "DiskUUID": "TEST-DISK-UUID",
                                "VolumeName": "Test",
                                "Size": 3_000_000_000,
                                "PartitionMapPartitionOffset": 1_048_576
                            ]]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4"]:
                    parentInfoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4",
                        "DeviceNode": "/dev/disk4",
                        "MediaName": "Test Drive",
                        "WholeDisk": true,
                        "Internal": false
                    ]
                default:
                    XCTFail("unexpected diskutil request: \(arguments)")
                    return [:]
                }
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(\(wholeDisk))" },
            inventoryCacheTTL: 15
        )

        _ = try scanner.listNTFSVolumes(externalOnly: true)
        scanner.invalidateInventoryCache()
        _ = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(parentInfoCallCount, 2)
    }

    func testCachedInventoryRefreshesMountedStateWithoutDiskutilList() throws {
        var listCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                XCTAssertEqual(arguments, ["list", "-plist", "external", "physical"])
                listCallCount += 1
                return [
                    "AllDisksAndPartitions": [[
                        "DeviceIdentifier": "disk4",
                        "MediaName": "Test Drive",
                        "Partitions": [[
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk4s2",
                            "DiskUUID": "TEST-DISK-UUID",
                            "VolumeName": "Test",
                            "MountPoint": "/Volumes/Test",
                            "Mounted": true,
                            "Writable": true,
                            "Size": 3_000_000_000,
                            "PartitionMapPartitionOffset": 1_048_576
                        ]]
                    ]]
                ]
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-(wholeDisk)" },
            mountedStateResolver: { _, _ in
                (isMounted: false, isWritable: false)
            }
        )

        let first = try scanner.listNTFSVolumes(externalOnly: true)
        let second = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertTrue(first.first?.isMounted == true)
        XCTAssertFalse(second.first?.isMounted == true)
        XCTAssertNil(second.first?.mountPoint)
        XCTAssertEqual(listCallCount, 1)
    }

    func testCachedIndexRechecksMountedStateAndReplacesIdentifiersOnRefresh() throws {
        let list = ["list", "-plist", "external", "physical"]
        let info = ["info", "-plist", "/dev/disk5s2"]
        var requests: [[String]] = []
        var probes: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                requests.append(arguments)
                if arguments == info {
                    return [
                        "DeviceIdentifier": "disk5s2", "DeviceNode": "/dev/disk5s2",
                        "FilesystemType": "ntfs", "VolumeName": "New", "Mounted": false
                    ]
                }
                XCTAssertEqual(arguments, list)
                if requests.count == 1 {
                    return ["AllDisksAndPartitions": [[
                        "DeviceIdentifier": "disk4", "MediaName": "Old",
                        "Partitions": [[
                            "DeviceIdentifier": "disk4s1", "Content": "Windows_NTFS",
                            "DiskUUID": "OLD", "Size": 1_000_000, "Writable": true,
                            "MountPoint": "/Volumes/Old"
                        ]]
                    ]]]
                }
                return ["AllDisksAndPartitions": [[
                    "DeviceIdentifier": "disk5", "MediaName": "New",
                    "Partitions": [["DeviceIdentifier": "disk5s2", "Content": "Microsoft_Basic_Data"]]
                ]]]
            },
            physicalDriveIdentityResolver: { disk, _ in "physical-" + disk },
            now: { Date(timeIntervalSince1970: 100) },
            mountedStateResolver: { _, identifier in
                probes.append(identifier)
                return probes.count == 1 ? (isMounted: true, isWritable: false) : nil
            }
        )

        XCTAssertEqual(try scanner.listNTFSVolumes(externalOnly: true).map(\.isWritable), [true])
        XCTAssertEqual(try scanner.listNTFSVolumes(externalOnly: true).map(\.isWritable), [false])
        XCTAssertEqual(try scanner.listNTFSVolumes(externalOnly: true).map(\.deviceIdentifier), ["disk5s2"])
        XCTAssertEqual(probes, ["disk4s1", "disk4s1"])
        XCTAssertEqual(requests, [list, list, info])
    }

    func testRichDiskListInventoryAvoidsRepeatedPartitionInfoLookup() throws {
        var infoRequests: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                if arguments == ["list", "-plist", "external", "physical"] {
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk13",
                            "MediaName": "ESD-S1C",
                            "Content": "GUID_partition_scheme",
                            "OSInternal": false,
                            "Partitions": [[
                                "Content": "Windows_NTFS",
                                "DeviceIdentifier": "disk13s2",
                                "DiskUUID": "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
                                "MountPoint": "/Volumes/NVME A",
                                "Mounted": true,
                                "Writable": true,
                                "VolumeName": "NVME A",
                                "Size": 337_988_550_656,
                                "PartitionMapPartitionOffset": 4_194_304
                            ]]
                        ]]
                    ]
                }
                infoRequests.append(arguments.last ?? "")
                throw AppError(message: "unexpected info request")
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-\(wholeDisk)" }
        )

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk13s2"])
        XCTAssertEqual(volumes.first?.parentWholeDisk, "disk13")
        XCTAssertEqual(volumes.first?.parentWholeDiskName, "ESD-S1C")
        XCTAssertTrue(volumes.first?.hasAuthoritativeMountState == true)
        XCTAssertTrue(volumes.first?.isWritable == true)
        XCTAssertTrue(infoRequests.isEmpty, "rich inventory should avoid per-partition diskutil info: \(infoRequests)")
    }

    func testMountedPartitionInfoCacheAvoidsRepeatedInfoWhenInventoryIdentityMatches() throws {
        var listCallCount = 0
        var partitionInfoCallCount = 0
        var mountStateProbeCount = 0
        let mountPoint = "/Volumes/NTFSAccess-diskuuid-mounted"
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    listCallCount += 1
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "OSInternal": false,
                            "Partitions": [[
                                "Content": "Microsoft Basic Data",
                                "DeviceIdentifier": "disk4s2",
                                "DiskUUID": "MOUNTED-DISK-UUID",
                                "MountPoint": mountPoint,
                                "Size": 3_000_000_000
                            ]]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4s1"]:
                    return [
                        "DeviceIdentifier": "disk4s1",
                        "DeviceNode": "/dev/disk4s1",
                        "FilesystemType": "EFI",
                        "Mounted": false,
                        "Internal": false
                    ]
                case ["info", "-plist", "/dev/disk4s2"]:
                    partitionInfoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4s2",
                        "DeviceNode": "/dev/disk4s2",
                        "DiskUUID": "MOUNTED-DISK-UUID",
                        "ParentWholeDisk": "disk4",
                        "PartitionMapPartition": true,
                        "PartitionMapPartitionOffset": 1_048_576,
                        "FilesystemType": "ntfsaccess",
                        "FilesystemName": "NTFS Access",
                        "VolumeName": "Mounted",
                        "MountPoint": mountPoint,
                        "Mounted": true,
                        "Writable": true,
                        "Internal": false,
                        "Size": 3_000_000_000
                    ]
                default:
                    throw AppError(message: "unexpected diskutil request: \(arguments)")
                }
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-\(wholeDisk)" },
            mountedStateResolver: { point, identifier in
                XCTAssertEqual(point, mountPoint)
                XCTAssertEqual(identifier, "disk4s2")
                mountStateProbeCount += 1
                return (isMounted: true, isWritable: true)
            }
        )

        let first = try scanner.listNTFSVolumes(externalOnly: true)
        let second = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(listCallCount, 1)
        XCTAssertEqual(partitionInfoCallCount, 1)
        XCTAssertEqual(mountStateProbeCount, 1)
        XCTAssertEqual(first.first?.stableIdentity, second.first?.stableIdentity)
        XCTAssertTrue(second.first?.isMounted == true)
        XCTAssertTrue(second.first?.isWritable == true)
    }

    func testCachedInventorySharesMountedStateProbeAcrossMetadataRefreshStages() throws {
        var mountStateProbeCount = 0
        let mountPoints = [
            "disk4s2": "/Volumes/First",
            "disk4s3": "/Volumes/Second"
        ]
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "OSInternal": false,
                            "Partitions": mountPoints.map { identifier, mountPoint in
                                [
                                    "Content": "Microsoft Basic Data",
                                    "DeviceIdentifier": identifier,
                                    "DiskUUID": identifier + "-UUID",
                                    "MountPoint": mountPoint,
                                    "Mounted": true,
                                    "Writable": true,
                                    "Size": 3_000_000_000,
                                    "PartitionMapPartitionOffset": identifier == "disk4s2" ? 1_048_576 : 3_001_048_576
                                ]
                            }
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4s2"], ["info", "-plist", "/dev/disk4s3"]:
                    let identifier = arguments.last!.split(separator: "/").last!
                    let mountPoint = mountPoints[String(identifier)]!
                    return [
                        "DeviceIdentifier": String(identifier),
                        "DeviceNode": "/dev/" + String(identifier),
                        "DiskUUID": String(identifier) + "-UUID",
                        "ParentWholeDisk": "disk4",
                        "PartitionMapPartition": true,
                        "FilesystemType": "ntfsaccess",
                        "FilesystemName": "NTFS Access",
                        "VolumeName": String(identifier),
                        "MountPoint": mountPoint,
                        "Mounted": true,
                        "Writable": true,
                        "Internal": false,
                        "Size": 3_000_000_000,
                        "PartitionMapPartitionOffset": identifier == "disk4s2" ? 1_048_576 : 3_001_048_576
                    ]
                default:
                    throw AppError(message: "unexpected diskutil request: " + String(describing: arguments))
                }
            },
            physicalDriveIdentityResolver: { wholeDisk, _ in "physical-" + wholeDisk },
            mountedStateResolver: { point, identifier in
                XCTAssertEqual(point, mountPoints[identifier])
                mountStateProbeCount += 1
                return (isMounted: true, isWritable: true)
            }
        )

        _ = try scanner.listNTFSVolumes(externalOnly: true)
        let second = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(second.map(\.deviceIdentifier), ["disk4s2", "disk4s3"])
        XCTAssertEqual(mountStateProbeCount, 2)
    }

    func testMountedPartitionInfoCacheRejectsChangedInventoryUUID() throws {
        var now = Date(timeIntervalSince1970: 100)
        var listCallCount = 0
        var partitionInfoCallCount = 0
        let mountPoint = "/Volumes/NTFSAccess-diskuuid-mounted"
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    listCallCount += 1
                    let uuid = listCallCount == 1 ? "FIRST-DISK-UUID" : "SECOND-DISK-UUID"
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "OSInternal": false,
                            "Partitions": [[
                                "Content": "Microsoft Basic Data",
                                "DeviceIdentifier": "disk4s2",
                                "DiskUUID": uuid,
                                "MountPoint": mountPoint,
                                "Size": 3_000_000_000
                            ]]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4s1"]:
                    return [
                        "DeviceIdentifier": "disk4s1",
                        "DeviceNode": "/dev/disk4s1",
                        "FilesystemType": "EFI",
                        "Mounted": false,
                        "Internal": false
                    ]
                case ["info", "-plist", "/dev/disk4s2"]:
                    partitionInfoCallCount += 1
                    let uuid = partitionInfoCallCount == 1 ? "FIRST-DISK-UUID" : "SECOND-DISK-UUID"
                    return [
                        "DeviceIdentifier": "disk4s2",
                        "DeviceNode": "/dev/disk4s2",
                        "DiskUUID": uuid,
                        "ParentWholeDisk": "disk4",
                        "PartitionMapPartition": true,
                        "FilesystemType": "ntfsaccess",
                        "FilesystemName": "NTFS Access",
                        "VolumeName": "Mounted",
                        "MountPoint": mountPoint,
                        "Mounted": true,
                        "Writable": true,
                        "Internal": false,
                        "Size": 3_000_000_000
                    ]
                default:
                    throw AppError(message: "unexpected diskutil request: \(arguments)")
                }
            },
            ntfsLabelReader: { _ in nil },
            inventoryCacheTTL: 30,
            now: { now },
            mountedStateResolver: { _, _ in (isMounted: true, isWritable: true) }
        )

        let first = try scanner.listNTFSVolumes(externalOnly: true)
        now = now.addingTimeInterval(31)
        let second = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(listCallCount, 2)
        XCTAssertEqual(partitionInfoCallCount, 2)
        XCTAssertNotEqual(first.first?.diskUUID, second.first?.diskUUID)
        XCTAssertEqual(second.first?.diskUUID, "SECOND-DISK-UUID")
    }

    func testMountedPartitionInfoCacheIsDroppedWhenLiveMountDisappears() throws {
        var mountIsPresent = true
        var partitionInfoCallCount = 0
        let mountPoint = "/Volumes/NTFSAccess-diskuuid-mounted"
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                switch arguments {
                case ["list", "-plist", "external", "physical"]:
                    return [
                        "AllDisksAndPartitions": [[
                            "DeviceIdentifier": "disk4",
                            "OSInternal": false,
                            "Partitions": [[
                                "Content": "Microsoft Basic Data",
                                "DeviceIdentifier": "disk4s2",
                                "DiskUUID": "MOUNTED-DISK-UUID",
                                "MountPoint": mountPoint,
                                "Size": 3_000_000_000
                            ]]
                        ]]
                    ]
                case ["info", "-plist", "/dev/disk4s1"]:
                    return [
                        "DeviceIdentifier": "disk4s1",
                        "DeviceNode": "/dev/disk4s1",
                        "FilesystemType": "EFI",
                        "Mounted": false,
                        "Internal": false
                    ]
                case ["info", "-plist", "/dev/disk4s2"]:
                    partitionInfoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4s2",
                        "DeviceNode": "/dev/disk4s2",
                        "DiskUUID": "MOUNTED-DISK-UUID",
                        "ParentWholeDisk": "disk4",
                        "PartitionMapPartition": true,
                        "FilesystemType": "ntfsaccess",
                        "FilesystemName": "NTFS Access",
                        "VolumeName": "Mounted",
                        "MountPoint": mountIsPresent ? mountPoint : "",
                        "Mounted": mountIsPresent,
                        "Writable": mountIsPresent,
                        "Internal": false,
                        "Size": 3_000_000_000
                    ]
                default:
                    throw AppError(message: "unexpected diskutil request: \(arguments)")
                }
            },
            ntfsLabelReader: { _ in nil },
            mountedStateResolver: { _, _ in
                (isMounted: mountIsPresent, isWritable: mountIsPresent)
            }
        )

        _ = try scanner.listNTFSVolumes(externalOnly: true)
        mountIsPresent = false
        let second = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(partitionInfoCallCount, 2)
        XCTAssertFalse(second.first?.isMounted == true)
    }

    func testInfoReadsOnDiskLabelThroughPinnedReadOnlyDescriptorWithRecoveryTolerance() throws {
        let descriptor = Darwin.open("/dev/null", O_RDONLY)
        guard descriptor >= 0 else {
            throw AppError(message: "could not open test descriptor")
        }
        var descriptorMetadata = stat()
        guard Darwin.fstat(descriptor, &descriptorMetadata) == 0 else {
            Darwin.close(descriptor)
            throw AppError(message: "could not inspect test descriptor")
        }
        var descriptorTransferred = false
        defer {
            if !descriptorTransferred {
                Darwin.close(descriptor)
            }
        }

        var binderCalls = 0
        var commandCalls = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MediaName": "",
                    "MountPoint": "",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelPath: "/tmp/ntfslabel",
            ntfsLabelDeviceBinder: { volume, access in
                binderCalls += 1
                XCTAssertEqual(volume.deviceNode, "/dev/disk4s2")
                if case .readWrite = access {
                    XCTFail("label discovery must not request write access")
                }
                descriptorTransferred = true
                return BoundDiskDevice(
                    blockDevicePath: volume.deviceNode,
                    fileDescriptor: descriptor,
                    inheritedDescriptor: 3,
                    deviceNumber: descriptorMetadata.st_rdev,
                    attachmentIdentity: "test-attachment"
                )
            },
            ntfsLabelCommandRunner: { executable, arguments, environment, timeout, descriptors, policy in
                commandCalls += 1
                XCTAssertEqual(executable, "/tmp/ntfslabel")
                XCTAssertEqual(arguments, ["--no-action", "--force", "/dev/fd/3"])
                XCTAssertEqual(environment, [:])
                XCTAssertEqual(timeout, 8)
                XCTAssertEqual(
                    descriptors,
                    [ShellInheritedFileDescriptor(source: descriptor, destination: 3)]
                )
                XCTAssertEqual(policy, .terminateSurvivingProcessGroup)
                return ShellResult(status: 0, stdout: "gg\n", stderr: "")
            }
        )

        let volume = try scanner.info(for: "disk4s2")

        XCTAssertEqual(volume.volumeName, "gg")
        XCTAssertEqual(volume.mediaName, "gg")
        XCTAssertEqual(binderCalls, 1)
        XCTAssertEqual(commandCalls, 1)
    }

    func testInfoTreatsNTFSLabelCommandFailuresAsNoLabelAfterRevalidation() throws {
        for commandThrows in [false, true] {
            var infoCallCount = 0
            let scanner = DiskScanner(
                diskutilPlistRunner: { _, _, _ in
                    infoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4s2",
                        "DeviceNode": "/dev/disk4s2",
                        "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                        "FilesystemType": "ntfsaccess",
                        "VolumeName": "",
                        "MediaName": "",
                        "MountPoint": "",
                        "Mounted": false,
                        "Internal": false
                    ]
                },
                ntfsLabelPath: "/tmp/ntfslabel",
                ntfsLabelDeviceBinder: { volume, access in
                    let descriptor = Darwin.open("/dev/null", O_RDONLY)
                    guard descriptor >= 0 else {
                        throw AppError(message: "could not open test descriptor")
                    }
                    var metadata = stat()
                    guard Darwin.fstat(descriptor, &metadata) == 0 else {
                        Darwin.close(descriptor)
                        throw AppError(message: "could not inspect test descriptor")
                    }
                    if case .readWrite = access {
                        XCTFail("label discovery must not request write access")
                    }
                    return BoundDiskDevice(
                        blockDevicePath: volume.deviceNode,
                        fileDescriptor: descriptor,
                        inheritedDescriptor: 3,
                        deviceNumber: metadata.st_rdev,
                        attachmentIdentity: "test-attachment"
                    )
                },
                ntfsLabelCommandRunner: { _, _, _, _, _, _ in
                    if commandThrows {
                        throw AppError(message: "simulated ntfslabel launch failure")
                    }
                    return ShellResult(status: 1, stdout: "", stderr: "simulated ntfslabel failure")
                }
            )

            let volume = try scanner.info(for: "disk4s2")

            XCTAssertEqual(volume.volumeName, "disk4s2")
            XCTAssertEqual(infoCallCount, 2, "commandThrows=\(commandThrows)")
        }
    }

    func testInfoUsesOnDiskLabelWhenDiskutilOmitsUnmountedNTFSName() throws {
        var requestedDevices: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MediaName": "",
                    "MountPoint": "",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { volume in
                requestedDevices.append(volume.deviceNode)
                return "gg"
            }
        )

        let volume = try scanner.info(for: "disk4s2")

        XCTAssertEqual(volume.volumeName, "gg")
        XCTAssertEqual(volume.mediaName, "gg")
        XCTAssertEqual(requestedDevices, ["/dev/disk4s2"])
    }

    func testInfoUsesOnDiskLabelWhenDiskutilOnlyProvidesGenericMediaName() throws {
        var requestedDevices: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MediaName": "Microsoft Basic Data",
                    "MountPoint": "",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { volume in
                requestedDevices.append(volume.deviceNode)
                return "gg"
            }
        )

        let volume = try scanner.info(for: "disk4s2")

        XCTAssertEqual(volume.volumeName, "gg")
        XCTAssertEqual(requestedDevices, ["/dev/disk4s2"])
    }

    func testOnDiskNTFSLabelLookupIsBoundedCachedAndInvalidated() throws {
        var labelLookupCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MediaName": "Microsoft Basic Data",
                    "MountPoint": "",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { _ in
                labelLookupCount += 1
                return "gg"
            },
            inventoryCacheTTL: 30
        )

        XCTAssertEqual(try scanner.info(for: "disk4s2").volumeName, "gg")
        XCTAssertEqual(try scanner.info(for: "disk4s2").volumeName, "gg")
        XCTAssertEqual(labelLookupCount, 1)

        scanner.invalidateInventoryCache()
        XCTAssertEqual(try scanner.info(for: "disk4s2").volumeName, "gg")
        XCTAssertEqual(labelLookupCount, 2)
    }

    func testInfoPreservesStableIdentityWhenOnDiskLabelReplacesFallbackName() throws {
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk4s2",
            "DeviceNode": "/dev/disk4s2",
            "FilesystemType": "ntfsaccess",
            "VolumeName": "",
            "MediaName": "",
            "PartitionMapPartitionOffset": 1_048_576,
            "Size": 3_836_739_584,
            "MountPoint": "",
            "Mounted": false,
            "Internal": false
        ]
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in plist },
            ntfsLabelReader: { _ in "gg" }
        )
        let fallbackIdentity = scanner.parseDiskVolume(
            plist,
            fallbackIdentifier: "disk4s2"
        ).stableIdentity

        let volume = try scanner.info(for: "disk4s2")

        XCTAssertEqual(volume.volumeName, "gg")
        XCTAssertEqual(volume.stableIdentity, fallbackIdentity)
    }

    func testInfoDoesNotReadOnDiskLabelWhenDiskutilProvidesNameOrVolumeIsMounted() throws {
        var requestCount = 0
        let namedScanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "Named",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { _ in requestCount += 1; return "wrong" }
        )
        let mountedScanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk4s3",
                    "DeviceNode": "/dev/disk4s3",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MountPoint": "/Volumes/Managed",
                    "Mounted": true,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { _ in requestCount += 1; return "wrong" }
        )

        XCTAssertEqual(try namedScanner.info(for: "disk4s2").volumeName, "Named")
        XCTAssertEqual(try mountedScanner.info(for: "disk4s3").volumeName, "disk4s3")
        XCTAssertEqual(requestCount, 0)
    }

    func testSerialPhysicalIdentityIncludesRegistryLocation() {
        let first = PhysicalDriveIdentity.serialDerivedIdentity(
            serial: "SHARED-ENCLOSURE-SERIAL",
            vendor: "Vendor",
            product: "Bridge",
            registryLocation: "IOService:/USB@001/SCSI@0"
        )
        let second = PhysicalDriveIdentity.serialDerivedIdentity(
            serial: "SHARED-ENCLOSURE-SERIAL",
            vendor: "Vendor",
            product: "Bridge",
            registryLocation: "IOService:/USB@001/SCSI@1"
        )

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(
            first,
            PhysicalDriveIdentity.serialDerivedIdentity(
                serial: "SHARED-ENCLOSURE-SERIAL",
                vendor: "Vendor",
                product: "Bridge",
                registryLocation: "IOService:/USB@001/SCSI@0"
            )
        )
    }

    func testInfoRejectsInvalidOrMismatchedDeviceIdentity() {
        let invalidScanner = DiskScanner { _, _, _ in
            XCTFail("diskutil must not run for an invalid identifier")
            return [:]
        }
        XCTAssertThrowsError(try invalidScanner.info(for: "/dev/disk1s2/../disk0"))

        let mismatchedScanner = DiskScanner { _, _, _ in
            [
                "DeviceIdentifier": "disk99s1",
                "DeviceNode": "/dev/disk99s1",
                "FilesystemType": "ntfs",
                "Internal": false
            ]
        }
        XCTAssertThrowsError(try mismatchedScanner.info(for: "disk4s1")) { error in
            XCTAssertTrue(error.localizedDescription.contains("mismatched device identity"))
        }
    }

    func testInfoRejectsMismatchedDeviceIdentityBeforeReadingOnDiskLabel() {
        var labelReadCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                [
                    "DeviceIdentifier": "disk99s1",
                    "DeviceNode": "/dev/disk99s1",
                    "FilesystemType": "ntfs",
                    "MountPoint": "",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { _ in
                labelReadCount += 1
                return "wrong-target"
            }
        )

        XCTAssertThrowsError(try scanner.info(for: "disk4s1"))
        XCTAssertEqual(labelReadCount, 0)
    }

    func testInfoRejectsMissingDeviceIdentityBeforeReadingOnDiskLabel() {
        let invalidIdentities: [[String: Any]] = [
            [:],
            ["DeviceIdentifier": "disk4s1"],
            ["DeviceNode": "/dev/disk4s1"],
            ["DeviceIdentifier": "", "DeviceNode": "/dev/disk4s1"],
            ["DeviceIdentifier": "disk4s1", "DeviceNode": "   "]
        ]

        for identity in invalidIdentities {
            var labelReadCount = 0
            let scanner = DiskScanner(
                diskutilPlistRunner: { _, _, _ in
                    identity.merging([
                        "FilesystemType": "ntfs",
                        "MountPoint": "",
                        "Mounted": false,
                        "Internal": false
                    ]) { current, _ in current }
                },
                ntfsLabelReader: { _ in
                    labelReadCount += 1
                    return "unverified-target"
                }
            )

            XCTAssertThrowsError(try scanner.info(for: "disk4s1"), "\(identity)")
            XCTAssertEqual(labelReadCount, 0, "\(identity)")
        }
    }

    func testInfoDiscardsOnDiskLabelIfVolumeMountsDuringRead() throws {
        var infoCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                infoCallCount += 1
                let mounted = infoCallCount > 1
                return [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MediaName": "",
                    "MountPoint": mounted ? "/Volumes/CompetingMount" : "",
                    "Mounted": mounted,
                    "Writable": mounted,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { _ in "gg" }
        )

        let volume = try scanner.info(for: "disk4s2")

        XCTAssertEqual(volume.volumeName, "disk4s2")
        XCTAssertTrue(volume.isMounted)
        XCTAssertEqual(volume.mountPoint, "/Volumes/CompetingMount")
        XCTAssertEqual(infoCallCount, 2)
    }

    func testInfoRevalidatesAfterSameMissingOrMalformedOnDiskLabel() throws {
        let labels: [String?] = [
            "disk4s2",
            nil,
            "",
            "bad\u{0007}label",
            String(repeating: "x", count: 256)
        ]

        for rawLabel in labels {
            var infoCallCount = 0
            let scanner = DiskScanner(
                diskutilPlistRunner: { _, _, _ in
                    infoCallCount += 1
                    return [
                        "DeviceIdentifier": "disk4s2",
                        "DeviceNode": "/dev/disk4s2",
                        "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                        "FilesystemType": "ntfsaccess",
                        "VolumeName": "",
                        "MediaName": "",
                        "MountPoint": "",
                        "Mounted": false,
                        "Internal": false
                    ]
                },
                ntfsLabelReader: { _ in rawLabel }
            )

            let volume = try scanner.info(for: "disk4s2")

            XCTAssertEqual(volume.volumeName, "disk4s2", "rawLabel=\(String(describing: rawLabel))")
            XCTAssertEqual(infoCallCount, 2, "rawLabel=\(String(describing: rawLabel))")
        }
    }

    func testInfoFailsClosedWhenPostLabelRevalidationFails() {
        var infoCallCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in
                infoCallCount += 1
                guard infoCallCount == 1 else {
                    throw AppError(message: "simulated post-label diskutil failure")
                }
                return [
                    "DeviceIdentifier": "disk4s2",
                    "DeviceNode": "/dev/disk4s2",
                    "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
                    "FilesystemType": "ntfsaccess",
                    "VolumeName": "",
                    "MediaName": "",
                    "MountPoint": "",
                    "Mounted": false,
                    "Internal": false
                ]
            },
            ntfsLabelReader: { _ in nil }
        )

        XCTAssertThrowsError(try scanner.info(for: "disk4s2")) { error in
            XCTAssertTrue(error.localizedDescription.contains("post-label diskutil failure"))
        }
        XCTAssertEqual(infoCallCount, 2)
    }

    func testUUIDLessUnicodeFallbackIdentitiesDoNotCollapseDifferentNames() {
        let first = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "資料",
            mediaName: "資料",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )
        let second = DiskVolume(
            deviceIdentifier: "disk13s2",
            deviceNode: "/dev/disk13s2",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "照片",
            mediaName: "照片",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )

        XCTAssertNotEqual(first.stableIdentity, second.stableIdentity)
    }

    func testUUIDLessUnicodeFallbackIdentityCanonicalizesEquivalentNames() {
        let composed = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Caf\u{00e9}",
            mediaName: "Caf\u{00e9}",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )
        let decomposed = DiskVolume(
            deviceIdentifier: "disk13s2",
            deviceNode: "/dev/disk13s2",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Cafe\u{0301}",
            mediaName: "Cafe\u{0301}",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )

        XCTAssertEqual(composed.stableIdentity, decomposed.stableIdentity)
    }

    func testDurableIdentityRejectsReplacementThatReusesBSDNode() {
        let original = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            diskUUID: "ORIGINAL-DISK-UUID",
            physicalDriveIdentity: "original-drive",
            volumeName: "NTFS",
            mediaName: "NTFS",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFS",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )
        let replacement = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            diskUUID: "REPLACEMENT-DISK-UUID",
            physicalDriveIdentity: "replacement-drive",
            volumeName: "NTFS",
            mediaName: "NTFS",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFS",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )

        XCTAssertFalse(original.matchesDurableIdentity(of: replacement))
    }

    func testDurableIdentityAllowsBSDRenumberingWhenStablePartitionIdentityMatches() {
        let original = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            diskUUID: "PARTITION-UUID",
            physicalDriveIdentity: "external-drive",
            parentWholeDisk: "disk12",
            volumeName: "NTFS",
            mediaName: "NTFS",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFS",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )
        let renumbered = DiskVolume(
            deviceIdentifier: "disk4s2",
            deviceNode: "/dev/disk4s2",
            diskUUID: "partition-uuid",
            physicalDriveIdentity: "external-drive",
            parentWholeDisk: "disk4",
            volumeName: "NTFS",
            mediaName: "NTFS",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFS",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )

        XCTAssertTrue(original.matchesDurableIdentity(of: renumbered))
    }

    func testDurableIdentityRejectsBSDOnlyIdentity() {
        let original = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            volumeName: "NTFS",
            mediaName: "NTFS",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFS",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )

        XCTAssertFalse(original.matchesDurableIdentity(of: original))
    }

    func testDurableIdentityRejectsLayoutOnlyEvidence() {
        let original = DiskVolume(
            deviceIdentifier: "disk12s2",
            deviceNode: "/dev/disk12s2",
            parentWholeDisk: "disk12",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "NTFS",
            mediaName: "NTFS",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFS",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )

        XCTAssertFalse(original.hasDurableIdentity)
        XCTAssertFalse(original.matchesDurableIdentity(of: original))
    }

    func testInfoThrowsDiskutilErrorMessageInsteadOfParsingMissingDiskAsVolume() {
        let scanner = DiskScanner { arguments, _, _ in
            XCTAssertEqual(arguments, ["info", "-plist", "/dev/disk12s2"])
            return [
                "Error": true,
                "ErrorMessage": "Could not find disk: /dev/disk12s2",
                "ExitCode": 1
            ]
        }

        XCTAssertThrowsError(try scanner.info(for: "disk12s2")) { error in
            XCTAssertEqual(error.localizedDescription, "Could not find disk: /dev/disk12s2")
            XCTAssertTrue(scanner.deviceNoLongerPresent(error))
        }
    }

    func testParseDiskVolumeRecognizesNTFS() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk2s1",
            "DeviceNode": "/dev/disk2s1",
            "DiskUUID": "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            "ParentWholeDisk": "disk2",
            "PartitionMapPartitionOffset": 210_763_776,
            "VolumeSize": 128_109_768_704,
            "VolumeName": "Data",
            "MediaName": "Data",
            "FilesystemType": "ntfs",
            "FilesystemName": "Windows NT Filesystem",
            "Mounted": true,
            "Writable": true,
            "Internal": false,
            "MountPoint": "/Volumes/Data"
        ]

        let volume = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk2s1")
        XCTAssertEqual(volume.deviceIdentifier, "disk2s1")
        XCTAssertEqual(volume.stableIdentity, "diskuuid-2D253235-C29F-4EDA-B308-13F6DB9DA6DD")
        XCTAssertEqual(volume.diskUUID, "2D253235-C29F-4EDA-B308-13F6DB9DA6DD")
        XCTAssertEqual(volume.parentWholeDisk, "disk2")
        XCTAssertEqual(volume.partitionMapPartitionOffset, 210_763_776)
        XCTAssertEqual(volume.size, 128_109_768_704)
        XCTAssertTrue(volume.isNTFS)
        XCTAssertTrue(volume.isExternal)
        XCTAssertTrue(volume.isMounted)
        XCTAssertTrue(volume.isWritable)
        XCTAssertEqual(volume.mountPoint, "/Volumes/Data")
    }

    func testParseDiskVolumePinsDeviceSizeOverMountStateVariantVolumeSize() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk6s2",
            "DeviceNode": "/dev/disk6s2",
            "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            "ParentWholeDisk": "disk6",
            "PartitionMapPartitionOffset": 210_763_776,
            "Size": 3_836_739_584,
            "IOKitSize": 3_836_739_584,
            "TotalSize": 3_836_735_488,
            "VolumeSize": 3_836_735_488,
            "VolumeName": "gg",
            "MediaName": "hp v115w",
            "FilesystemType": "ntfs",
            "FilesystemName": "Windows NT Filesystem",
            "Mounted": true,
            "Writable": true,
            "Internal": false,
            "MountPoint": "/Volumes/gg"
        ]

        let volume = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk6s2")
        XCTAssertEqual(volume.deviceIdentifier, "disk6s2")
        XCTAssertEqual(volume.size, 3_836_739_584)
        XCTAssertTrue(volume.isMounted)
    }

    func testParseDiskVolumeLeavesMissingInternalMetadataUnknown() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk12s1",
            "DeviceNode": "/dev/disk12s1",
            "VolumeName": "Data",
            "FilesystemType": "ntfs",
            "FilesystemName": "Windows NT Filesystem",
            "Mounted": false
        ]

        let volume = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk12s1")

        XCTAssertNil(volume.isInternal)
        XCTAssertFalse(volume.isExternal)
    }

    func testParseDiskVolumeSupportsOSInternalMediaAndRejectsConflictingAliases() {
        let scanner = DiskScanner()
        var plist: [String: Any] = [
            "DeviceIdentifier": "disk12s1",
            "DeviceNode": "/dev/disk12s1",
            "VolumeName": "Data",
            "FilesystemType": "ntfs",
            "OSInternalMedia": false,
            "Mounted": false
        ]

        let compatible = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk12s1")
        XCTAssertEqual(compatible.isInternal, false)
        XCTAssertTrue(compatible.isExternal)

        plist["Internal"] = true
        let conflicting = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk12s1")
        XCTAssertNil(conflicting.isInternal)
        XCTAssertFalse(conflicting.isExternal)
    }

    func testAuthoritativeExternalListDoesNotOverrideConflictingClassification() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [
                [
                    "DeviceIdentifier": "disk12",
                    "Content": "GUID_partition_scheme",
                    "Internal": true,
                    "OSInternalMedia": false,
                    "Partitions": [
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk12s1",
                            "VolumeName": "Conflicting NTFS"
                        ]
                    ]
                ]
            ]
        ]

        let volumes = scanner.parseDiskListVolumes(plist, authoritativeExternalScope: true)

        XCTAssertEqual(volumes.count, 1)
        XCTAssertNil(volumes.first?.isInternal)
        XCTAssertFalse(volumes.first?.isExternal == true)
    }

    func testParseDiskVolumeDoesNotTrustWritableFlagWithoutMountPoint() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk12s1",
            "DeviceNode": "/dev/disk12s1",
            "VolumeName": "NTFS_STRESS",
            "MediaName": "NTFS_STRESS",
            "FilesystemType": "ntfs",
            "FilesystemName": "Windows NT Filesystem",
            "Mounted": true,
            "Writable": true,
            "Internal": false,
            "MountPoint": ""
        ]

        let volume = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk12s1")

        XCTAssertFalse(volume.isMounted)
        XCTAssertFalse(volume.isWritable)
        XCTAssertNil(volume.mountPoint)
    }

    func testParseDiskVolumeUsesAuthoritativeMountedFilesystemName() {
        var requestedMountPoints: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in [:] },
            mountedVolumeNameResolver: { mountPoint in
                requestedMountPoints.append(mountPoint)
                return "gg"
            },
            ntfsLabelReader: { _ in nil }
        )
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk4s2",
            "DeviceNode": "/dev/disk4s2",
            "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            "FilesystemType": "ntfsaccess",
            "VolumeName": "stale-diskutil-name",
            "MediaName": "",
            "MountPoint": "/Volumes/Managed",
            "Mounted": true,
            "Writable": true,
            "Internal": false
        ]

        let volume = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk4s2")

        XCTAssertEqual(volume.volumeName, "gg")
        XCTAssertEqual(requestedMountPoints, ["/Volumes/Managed"])
    }

    func testMountedVolumeNameLookupIsBoundedCachedAndInvalidated() {
        var lookupCount = 0
        let scanner = DiskScanner(
            diskutilPlistRunner: { _, _, _ in [:] },
            mountedVolumeNameResolver: { _ in
                lookupCount += 1
                return "gg"
            },
            ntfsLabelReader: { _ in nil },
            inventoryCacheTTL: 30
        )
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk4s2",
            "DeviceNode": "/dev/disk4s2",
            "DiskUUID": "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            "FilesystemType": "ntfsaccess",
            "VolumeName": "stale-diskutil-name",
            "MountPoint": "/Volumes/Managed",
            "Mounted": true,
            "Writable": true,
            "Internal": false
        ]

        XCTAssertEqual(scanner.parseDiskVolume(plist, fallbackIdentifier: "disk4s2").volumeName, "gg")
        XCTAssertEqual(scanner.parseDiskVolume(plist, fallbackIdentifier: "disk4s2").volumeName, "gg")
        XCTAssertEqual(lookupCount, 1)

        scanner.invalidateInventoryCache()
        XCTAssertEqual(scanner.parseDiskVolume(plist, fallbackIdentifier: "disk4s2").volumeName, "gg")
        XCTAssertEqual(lookupCount, 2)
    }

    func testParseDiskListVolumesKeepsMountedFallbackWritableUnknown() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [
                [
                    "DeviceIdentifier": "disk12",
                    "Content": "FDisk_partition_scheme",
                    "OSInternal": false,
                    "Partitions": [
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk12s1",
                            "MountPoint": "/Volumes/NTFSAccess-disk12s1",
                            "VolumeName": "NTFS_STRESS",
                            "Size": 128_319_488_000
                        ]
                    ]
                ]
            ]
        ]

        let volumes = scanner.parseDiskListVolumes(plist)

        XCTAssertEqual(volumes.count, 1)
        XCTAssertEqual(volumes.first?.deviceIdentifier, "disk12s1")
        XCTAssertEqual(volumes.first?.volumeName, "NTFS_STRESS")
        XCTAssertEqual(volumes.first?.mountPoint, "/Volumes/NTFSAccess-disk12s1")
        XCTAssertTrue(volumes.first?.isNTFS == true)
        XCTAssertTrue(volumes.first?.isMounted == true)
        XCTAssertFalse(volumes.first?.isWritable == true)
        XCTAssertTrue(volumes.first?.isExternal == true)
    }

    func testParseDiskListVolumesLeavesMissingClassificationUnknown() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [
                [
                    "DeviceIdentifier": "disk12",
                    "Content": "GUID_partition_scheme",
                    "Partitions": [
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk12s1",
                            "VolumeName": "Unknown NTFS"
                        ]
                    ]
                ]
            ]
        ]

        let volumes = scanner.parseDiskListVolumes(plist)

        XCTAssertEqual(volumes.count, 1)
        XCTAssertNil(volumes.first?.isInternal)
        XCTAssertFalse(volumes.first?.isExternal == true)
    }

    func testExternalOnlyScanTrustsExternalPhysicalScopeWhenClassificationIsOmitted() throws {
        let scanner = DiskScanner { arguments, _, _ in
            switch arguments {
            case ["list", "-plist", "external", "physical"]:
                return [
                    "AllDisksAndPartitions": [
                        [
                            "DeviceIdentifier": "disk12",
                            "Content": "GUID_partition_scheme",
                            "Partitions": [
                                [
                                    "Content": "Windows_NTFS",
                                    "DeviceIdentifier": "disk12s1",
                                    "VolumeName": "Unknown NTFS"
                                ]
                            ]
                        ]
                    ]
                ]
            case ["info", "-plist", "/dev/disk12"]:
                return [
                    "DeviceIdentifier": "disk12",
                    "DeviceNode": "/dev/disk12",
                    "WholeDisk": true,
                    "MediaName": "Unknown Media"
                ]
            default:
                throw AppError(message: "unexpected diskutil arguments: \(arguments)")
            }
        }

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk12s1"])
        XCTAssertEqual(volumes.first?.isInternal, false)
        XCTAssertTrue(volumes.first?.isExternal == true)
    }

    func testGlobalFallbackStillRejectsUnknownExternalClassification() throws {
        let scanner = DiskScanner { arguments, _, _ in
            switch arguments {
            case ["list", "-plist", "external", "physical"]:
                throw AppError(message: "external inventory unavailable")
            case ["list", "-plist"]:
                return [
                    "AllDisksAndPartitions": [
                        [
                            "DeviceIdentifier": "disk12",
                            "Content": "GUID_partition_scheme",
                            "Partitions": [
                                [
                                    "Content": "Windows_NTFS",
                                    "DeviceIdentifier": "disk12s1",
                                    "VolumeName": "Unknown NTFS"
                                ]
                            ]
                        ]
                    ]
                ]
            case ["info", "-plist", "/dev/disk12"]:
                return [
                    "DeviceIdentifier": "disk12",
                    "DeviceNode": "/dev/disk12",
                    "WholeDisk": true,
                    "MediaName": "Unknown Media"
                ]
            default:
                throw AppError(message: "unexpected diskutil arguments: \(arguments)")
            }
        }

        XCTAssertTrue(try scanner.listNTFSVolumes(externalOnly: true).isEmpty)
    }

    func testExternalOnlyScanRetainsExplicitExternalClassificationFromDiskList() throws {
        let scanner = DiskScanner { arguments, _, _ in
            switch arguments {
            case ["list", "-plist", "external", "physical"]:
                return [
                    "AllDisksAndPartitions": [
                        [
                            "DeviceIdentifier": "disk12",
                            "Content": "GUID_partition_scheme",
                            "OSInternal": false,
                            "Partitions": [
                                [
                                    "Content": "Windows_NTFS",
                                    "DeviceIdentifier": "disk12s1",
                                    "VolumeName": "External NTFS"
                                ]
                            ]
                        ]
                    ]
                ]
            case ["info", "-plist", "/dev/disk12"]:
                return [
                    "DeviceIdentifier": "disk12",
                    "DeviceNode": "/dev/disk12",
                    "WholeDisk": true,
                    "MediaName": "External Media"
                ]
            case ["info", "-plist", "/dev/disk12s1"]:
                return [
                    "DeviceIdentifier": "disk12s1",
                    "DeviceNode": "/dev/disk12s1",
                    "ParentWholeDisk": "disk12",
                    "PartitionMapPartition": true,
                    "VolumeName": "External NTFS",
                    "FilesystemType": "ntfs",
                    "FilesystemName": "Windows NT Filesystem"
                ]
            default:
                throw AppError(message: "unexpected diskutil arguments: \(arguments)")
            }
        }

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk12s1"])
        XCTAssertEqual(volumes.first?.isInternal, false)
        XCTAssertTrue(volumes.first?.isExternal == true)
    }

    func testExternalOnlyScanFallsBackToGlobalInventoryWhenExternalInventoryFails() throws {
        var listInvocations: [[String]] = []
        let scanner = DiskScanner { arguments, _, _ in
            if arguments.first == "list" {
                listInvocations.append(arguments)
            }
            switch arguments {
            case ["list", "-plist", "external", "physical"]:
                throw AppError(message: "external inventory unavailable")
            case ["list", "-plist"]:
                return [
                    "AllDisksAndPartitions": [
                        [
                            "DeviceIdentifier": "disk12",
                            "MediaName": "External Media",
                            "OSInternal": false,
                            "Partitions": [
                                [
                                    "Content": "Windows_NTFS",
                                    "DeviceIdentifier": "disk12s1",
                                    "VolumeName": "External NTFS"
                                ]
                            ]
                        ]
                    ]
                ]
            case ["info", "-plist", "/dev/disk12"]:
                return [
                    "DeviceIdentifier": "disk12",
                    "DeviceNode": "/dev/disk12",
                    "WholeDisk": true,
                    "MediaName": "External Media",
                    "Internal": false
                ]
            case ["info", "-plist", "/dev/disk12s1"]:
                return [
                    "DeviceIdentifier": "disk12s1",
                    "DeviceNode": "/dev/disk12s1",
                    "ParentWholeDisk": "disk12",
                    "VolumeName": "External NTFS",
                    "FilesystemType": "ntfs",
                    "FilesystemName": "Windows NT Filesystem",
                    "Internal": false
                ]
            default:
                throw AppError(message: "unexpected diskutil arguments: \(arguments)")
            }
        }

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(
            listInvocations,
            [["list", "-plist", "external", "physical"], ["list", "-plist"]]
        )
        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk12s1"])
        XCTAssertTrue(volumes.first?.isExternal == true)
    }

    func testParseDiskListVolumesCarriesPhysicalDriveNameToPartitions() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [
                [
                    "DeviceIdentifier": "disk13",
                    "MediaName": "ESD-S1C",
                    "IORegistryEntryName": "ROG ESD-S1C Media",
                    "Content": "GUID_partition_scheme",
                    "OSInternal": false,
                    "Partitions": [
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk13s2",
                            "MountPoint": "/Volumes/NVME A",
                            "VolumeName": "NVME A",
                            "Size": 337_988_550_656
                        ],
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk13s3",
                            "MountPoint": "/Volumes/NVME B",
                            "VolumeName": "NVME B",
                            "Size": 337_988_550_656
                        ]
                    ]
                ]
            ]
        ]

        let volumes = scanner.parseDiskListVolumes(plist)

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk13s2", "disk13s3"])
        XCTAssertEqual(volumes.map(\.parentWholeDisk), ["disk13", "disk13"])
        XCTAssertEqual(volumes.map(\.parentWholeDiskName), ["ESD-S1C", "ESD-S1C"])
    }

    func testPartitionInfoDoesNotTreatUntitledIORegistryNameAsPhysicalDriveName() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk13s2",
            "DeviceNode": "/dev/disk13s2",
            "DiskUUID": "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            "ParentWholeDisk": "disk13",
            "PartitionMapPartition": true,
            "VolumeName": "NVME A",
            "MediaName": "",
            "IORegistryEntryName": "Untitled 2",
            "FilesystemType": "ntfs",
            "FilesystemName": "Windows NT Filesystem",
            "Mounted": true,
            "Writable": true,
            "Internal": false,
            "MountPoint": "/Volumes/NTFSAccess-diskuuid-4C0C0133-D379-45D1-ADDA-7BA72266BB22"
        ]

        let fallback = DiskVolume(
            deviceIdentifier: "disk13s2",
            deviceNode: "/dev/disk13s2",
            parentWholeDisk: "disk13",
            parentWholeDiskName: "ESD-S1C",
            volumeName: "NVME A",
            mediaName: "NVME A",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NVME A",
            isMounted: true,
            isWritable: false,
            isInternal: false
        )

        let volume = scanner.parseDiskVolume(plist, fallbackIdentifier: "disk13s2")
            .mergingPhysicalDriveMetadata(from: fallback)

        XCTAssertEqual(volume.parentWholeDisk, "disk13")
        XCTAssertEqual(volume.parentWholeDiskName, "ESD-S1C")
    }

    func testDiskListFallsBackToParentIdentifierWhenWholeDiskNameIsMissing() {
        let scanner = DiskScanner()
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [
                [
                    "DeviceIdentifier": "disk13",
                    "Content": "GUID_partition_scheme",
                    "OSInternal": false,
                    "Partitions": [
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk13s2",
                            "MountPoint": "/Volumes/NVME A",
                            "VolumeName": "NVME A",
                            "Size": 337_988_550_656
                        ],
                        [
                            "Content": "Windows_NTFS",
                            "DeviceIdentifier": "disk13s3",
                            "MountPoint": "/Volumes/NVME B",
                            "VolumeName": "NVME B",
                            "Size": 337_988_550_656
                        ]
                    ]
                ]
            ]
        ]

        let volumes = scanner.parseDiskListVolumes(plist)

        XCTAssertEqual(volumes.map(\.parentWholeDiskName), ["disk13", "disk13"])
    }

    func testRealScanEnrichesDiskListFallbackNameFromWholeDiskInfo() throws {
        var infoRequests: [String] = []
        let scanner = DiskScanner { arguments, _, _ in
            if arguments == ["list", "-plist", "external", "physical"] {
                return [
                    "AllDisksAndPartitions": [
                        [
                            "DeviceIdentifier": "disk13",
                            "Content": "GUID_partition_scheme",
                            "OSInternal": false,
                            "Partitions": [
                                [
                                    "Content": "Windows_NTFS",
                                    "DeviceIdentifier": "disk13s2",
                                    "MountPoint": "/Volumes/NVME A",
                                    "VolumeName": "NVME A",
                                    "Size": 337_988_550_656
                                ],
                                [
                                    "Content": "Windows_NTFS",
                                    "DeviceIdentifier": "disk13s3",
                                    "MountPoint": "/Volumes/NVME B",
                                    "VolumeName": "NVME B",
                                    "Size": 337_988_550_656
                                ]
                            ]
                        ]
                    ]
                ]
            }

            if arguments == ["info", "-plist", "/dev/disk13"] {
                infoRequests.append("disk13")
                return [
                    "DeviceIdentifier": "disk13",
                    "DeviceNode": "/dev/disk13",
                    "ParentWholeDisk": "disk13",
                    "MediaName": "ESD-S1C",
                    "IORegistryEntryName": "ROG ESD-S1C Media",
                    "WholeDisk": true,
                    "Internal": false
                ]
            }

            if arguments == ["info", "-plist", "/dev/disk13s2"] || arguments == ["info", "-plist", "/dev/disk13s3"] {
                let identifier = String(arguments[2].dropFirst("/dev/".count))
                infoRequests.append(identifier)
                return [
                    "DeviceIdentifier": identifier,
                    "DeviceNode": arguments[2],
                    "DiskUUID": "\(identifier)-uuid",
                    "ParentWholeDisk": "disk13",
                    "PartitionMapPartition": true,
                    "VolumeName": identifier == "disk13s2" ? "NVME A" : "NVME B",
                    "MediaName": "",
                    "IORegistryEntryName": identifier == "disk13s2" ? "Untitled 2" : "Untitled 3",
                    "FilesystemType": "ntfs",
                    "FilesystemName": "Windows NT Filesystem",
                    "Mounted": true,
                    "Writable": true,
                    "Internal": false,
                    "MountPoint": "/Volumes/\(identifier)"
                ]
            }

            throw AppError(message: "unexpected diskutil arguments: \(arguments)")
        }

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(volumes.map(\.parentWholeDiskName), ["ESD-S1C", "ESD-S1C"])
        XCTAssertEqual(infoRequests, ["disk13", "disk13s2", "disk13s3"])
    }

    func testRealScanEnrichesPartitionInfoWhenDiskListOnlyShowsMicrosoftBasicData() throws {
        var infoRequests: [String] = []
        let scanner = DiskScanner { arguments, _, _ in
            if arguments == ["list", "-plist", "external", "physical"] {
                return [
                    "AllDisksAndPartitions": [
                        [
                            "DeviceIdentifier": "disk13",
                            "Content": "GUID_partition_scheme",
                            "OSInternal": false,
                            "Partitions": [
                                [
                                    "Content": "Microsoft Basic Data",
                                    "DeviceIdentifier": "disk13s2",
                                    "MountPoint": "/Volumes/NTFSAccess-diskuuid-4C0C0133",
                                    "VolumeName": "NVME A",
                                    "Size": 337_988_550_656
                                ]
                            ]
                        ]
                    ]
                ]
            }

            if arguments == ["info", "-plist", "/dev/disk13"] {
                infoRequests.append("disk13")
                return [
                    "DeviceIdentifier": "disk13",
                    "DeviceNode": "/dev/disk13",
                    "ParentWholeDisk": "disk13",
                    "MediaName": "ESD-S1C",
                    "IORegistryEntryName": "ROG ESD-S1C Media",
                    "WholeDisk": true,
                    "Internal": false
                ]
            }

            if arguments == ["info", "-plist", "/dev/disk13s2"] {
                infoRequests.append("disk13s2")
                return [
                    "DeviceIdentifier": "disk13s2",
                    "DeviceNode": "/dev/disk13s2",
                    "DiskUUID": "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
                    "ParentWholeDisk": "disk13",
                    "PartitionMapPartition": true,
                    "VolumeName": "NVME A",
                    "MediaName": "",
                    "IORegistryEntryName": "Untitled 2",
                    "FilesystemType": "ntfsaccess",
                    "FilesystemName": "NTFS Access",
                    "Mounted": true,
                    "Writable": true,
                    "Internal": false,
                    "MountPoint": "/Volumes/NTFSAccess-diskuuid-4C0C0133"
                ]
            }

            throw AppError(message: "unexpected diskutil arguments: \(arguments)")
        }

        let volumes = try scanner.listNTFSVolumes(externalOnly: true)

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk13s2"])
        XCTAssertEqual(volumes.map(\.parentWholeDiskName), ["ESD-S1C"])
        XCTAssertEqual(infoRequests, ["disk13s2", "disk13"])
    }

    func testParsePlistDictionaryIgnoresLeadingNoise() throws {
        let scanner = DiskScanner()
        let noisyOutput = """
        2026-05-16 noisy storage log
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>DeviceIdentifier</key>
            <string>disk12s1</string>
        </dict>
        </plist>
        trailing noise
        """

        let plist = try scanner.parsePlistDictionary(from: noisyOutput)

        XCTAssertEqual(plist?["DeviceIdentifier"] as? String, "disk12s1")
    }

    func testDevDirectoryFallbackKeepsOnlyRealPartitionIdentifiers() {
        let scanner = DiskScanner()

        let identifiers = scanner.partitionIdentifiers(fromDevDirectoryEntries: [
            "disk0",
            "disk0s1",
            "disk3s1s1",
            "rdisk0s1",
            "disk0s1\n", "disk0s", "disks1", "disk42ss2", "disk1s\u{0661}",
            "disk1s2\0", "disk-1s3", "disk0S1", "DISK2s3", "disk", "",
            "disk13s2",
            "disk13s3",
            "console",
            "random"
        ])

        XCTAssertEqual(identifiers, ["disk0s1", "disk13s2", "disk13s3"])
    }

    func testDiskListIdentifiersKeepOnlyRealPartitionIdentifiers() {
        let scanner = DiskScanner()

        let identifiers = scanner.partitionIdentifiers(fromDiskListIdentifiers: [
            "disk12",
            "disk12s1",
            "disk13",
            "disk13s1",
            "disk13s2",
            "disk13s3",
            "disk3s1s1"
        ])

        XCTAssertEqual(identifiers, ["disk12s1", "disk13s1", "disk13s2", "disk13s3"])
        XCTAssertFalse(identifiers.contains("disk12"))
        XCTAssertFalse(identifiers.contains("disk13"))
        XCTAssertFalse(identifiers.contains("disk3s1s1"))
    }

    func testAllPartitionIdentifiersPreferGlobalPartitionTreeOverWholeDiskLookup() {
        let scanner = DiskScanner(diskutilPlistRunner: { _, _, _ in [:] })
        let plist: [String: Any] = [
            "AllDisksAndPartitions": [
                [
                    "DeviceIdentifier": "disk12",
                    "Partitions": [
                        ["DeviceIdentifier": "disk12s1"]
                    ]
                ],
                [
                    "DeviceIdentifier": "disk13",
                    "Partitions": [
                        ["DeviceIdentifier": "disk13s1"],
                        ["DeviceIdentifier": "disk13s2"],
                        ["DeviceIdentifier": "disk13s3"]
                    ]
                ]
            ],
            "WholeDisks": ["disk12", "disk13"]
        ]

        let inventory = scanner.indexedInventory(from: plist, authoritativeExternalScope: false)
        let identifiers = scanner.allPartitionIdentifiers(in: inventory) { disk in
            XCTFail("Unexpected whole-disk query for \(disk)")
            return []
        }

        XCTAssertEqual(identifiers, ["disk12s1", "disk13s1", "disk13s2", "disk13s3"])
    }

    func testInventoryIndexesRawIdentifiersButOnlySnapshotsTrimmedLeaves() {
        let scanner = DiskScanner(diskutilPlistRunner: { _, _, _ in [:] })
        let nodes: [[String: Any]] = [
            ["DeviceIdentifier": "disk4s3", "Partitions": [
                ["DeviceIdentifier": "disk4s1", "DiskUUID": "first"],
                ["DeviceIdentifier": " disk4s2 ", "APFSVolumeUUID": "volume", "UUID": "media"]
            ]],
            ["Partitions": [
                ["DeviceIdentifier": "disk4s1", "DiskUUID": "last"],
                ["DeviceIdentifier": "disk4s1s1"]
            ]],
            ["DeviceIdentifier": "disk4s4", "Partitions": [] as [[String: Any]]]
        ]
        let inventory = scanner.indexedInventory(
            from: ["AllDisksAndPartitions": nodes],
            authoritativeExternalScope: false
        )

        XCTAssertEqual(inventory.partitionIdentifiers, ["disk4s1", "disk4s1", "disk4s3", "disk4s4"])
        XCTAssertEqual(inventory.snapshots.keys.sorted(), ["disk4s1", "disk4s2"])
        XCTAssertEqual(inventory.snapshots["disk4s1"]?.diskUUID, "last")
        XCTAssertEqual(inventory.snapshots["disk4s2"]?.volumeUUID, "volume")
        XCTAssertEqual(inventory.snapshots["disk4s2"]?.mediaUUID, "media")
    }

    func testDiskScannerHasDevDirectoryFallbackWhenGlobalDiskutilListGlitches() throws {
        let source = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Sources/NTFSAccessCore/DiskScanner.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("direct /dev partition scan"))
        XCTAssertTrue(source.contains("contentsOfDirectory(atPath: \"/dev\")"))
        XCTAssertTrue(source.contains("fallbackVolumesOnListFailure"))
        XCTAssertTrue(source.contains("catch let fallbackError"))
        XCTAssertTrue(source.contains("Returning"))
    }

    func testEmptyPartitionIndexRetriesWholeDisksAndKeepsPartialResults() {
        let scanner = DiskScanner(diskutilPlistRunner: { _, _, _ in [:] })
        let disks = ["disk1", "disk2", "disk3"]
        let inventory = scanner.indexedInventory(
            from: [
                "AllDisksAndPartitions": disks.map { ["DeviceIdentifier": $0] },
                "WholeDisks": disks
            ],
            authoritativeExternalScope: false
        )
        var requests: [String] = []
        for suffix in ["s1", "s2"] {
            let identifiers = scanner.allPartitionIdentifiers(in: inventory) { disk in
                requests.append(disk)
                if disk == "disk2" {
                    throw AppError(message: "Unavailable")
                }
                return [disk, disk + suffix, disk + suffix]
            }
            XCTAssertEqual(identifiers, ["disk1" + suffix, "disk3" + suffix])
        }
        XCTAssertEqual(requests, disks + disks)
    }

    func testDiskScannerBoundsDirectDeviceFallbackWithoutDiskNumberHeuristics() throws {
        let source = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Sources/NTFSAccessCore/DiskScanner.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("isDiskutilTimeout(error)"))
        XCTAssertTrue(source.contains("aggregate \\(scanTimeout)s deadline"))
        XCTAssertFalse(source.contains("isLikelyInternalDeviceIdentifier"))
        XCTAssertFalse(source.contains("sawDiskutilTimeout"))
        XCTAssertTrue(source.contains("scanDeadline"))
        XCTAssertTrue(source.contains("break"))
    }

    func testDirectDeviceFallbackDoesNotDiscardLowNumberedExternalDisk() throws {
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                guard arguments == ["info", "-plist", "/dev/disk1s2"] else {
                    XCTFail("unexpected diskutil request: \(arguments)")
                    return [:]
                }
                return [
                    "DeviceIdentifier": "disk1s2",
                    "DeviceNode": "/dev/disk1s2",
                    "FilesystemType": "ntfs",
                    "FilesystemName": "Windows NT Filesystem",
                    "VolumeName": "External",
                    "Mounted": false,
                    "Internal": false,
                    "WritableMedia": true,
                    "Size": 4_000_000,
                    "DiskUUID": "EXTERNAL-PARTITION"
                ]
            },
            physicalDriveIdentityResolver: { _, _ in "external-drive" }
        )

        let volumes = try scanner.listNTFSVolumesFromDeviceNodes(
            externalOnly: true,
            deviceDirectoryEntries: ["disk1s2"],
            scanTimeout: 1
        )

        XCTAssertEqual(volumes.map(\.deviceIdentifier), ["disk1s2"])
    }

    func testDirectDeviceFallbackStopsAtAggregateDeadline() throws {
        var inspectedIdentifiers: [String] = []
        let scanner = DiskScanner(
            diskutilPlistRunner: { arguments, _, _ in
                inspectedIdentifiers.append(String(arguments[2].dropFirst("/dev/".count)))
                Thread.sleep(forTimeInterval: 0.02)
                return [:]
            },
            physicalDriveIdentityResolver: { _, _ in nil }
        )

        _ = try scanner.listNTFSVolumesFromDeviceNodes(
            externalOnly: true,
            deviceDirectoryEntries: ["disk1s1", "disk2s1", "disk3s1"],
            scanTimeout: 0.01
        )

        XCTAssertEqual(inspectedIdentifiers.count, 1)
    }

    func testDiskScannerUsesDiskListExternalHintsBeforeInfoProbeInExternalOnlyMode() throws {
        var requests: [[String]] = []
        let scanner = DiskScanner(diskutilPlistRunner: { args, _, _ in
            requests.append(args)
            return ["AllDisksAndPartitions": [[
                "DeviceIdentifier": "disk4", "MediaName": "Internal", "Internal": true,
                "Partitions": [["DeviceIdentifier": "disk4s1", "Content": "Windows_NTFS"]]
            ]]]
        }, physicalDriveIdentityResolver: { _, _ in "physical" })
        XCTAssertTrue(try scanner.listNTFSVolumes(externalOnly: true).isEmpty)
        XCTAssertEqual(requests, [["list", "-plist", "external", "physical"]])
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
