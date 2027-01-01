import CryptoKit
import Darwin
import Foundation

public struct DiskDeviceGeometry: Equatable {
    public let blockDevicePath: String
    public let sectorSize: UInt64
    public let totalSectors: UInt64
    public let partitionStartSector: UInt64?
    public let isWholeDisk: Bool
    public let isInternal: Bool?
    public let mediaReadOnly: Bool?
    public let isMounted: Bool?
    public let parentWholeDisk: String?
    public let attachmentIdentity: String?
    public let mediaIdentity: String?
    public let filesystemType: String?
    public let filesystemName: String?
    public let volumeUUID: String?
    public let diskUUID: String?
    public let mediaUUID: String?
    public let physicalDriveIdentity: String?

    public init(
        blockDevicePath: String,
        sectorSize: UInt64,
        totalSectors: UInt64,
        partitionStartSector: UInt64?,
        isWholeDisk: Bool,
        isInternal: Bool?,
        mediaReadOnly: Bool?,
        isMounted: Bool? = false,
        parentWholeDisk: String? = nil,
        attachmentIdentity: String? = nil,
        mediaIdentity: String? = nil,
        filesystemType: String? = nil,
        filesystemName: String? = nil,
        volumeUUID: String? = nil,
        diskUUID: String? = nil,
        mediaUUID: String? = nil,
        physicalDriveIdentity: String? = nil
    ) {
        self.blockDevicePath = blockDevicePath
        self.sectorSize = sectorSize
        self.totalSectors = totalSectors
        self.partitionStartSector = partitionStartSector
        self.isWholeDisk = isWholeDisk
        self.isInternal = isInternal
        self.mediaReadOnly = mediaReadOnly
        self.isMounted = isMounted
        self.parentWholeDisk = parentWholeDisk
        self.attachmentIdentity = attachmentIdentity
        self.mediaIdentity = mediaIdentity
        self.filesystemType = filesystemType
        self.filesystemName = filesystemName
        self.volumeUUID = volumeUUID
        self.diskUUID = diskUUID
        self.mediaUUID = mediaUUID
        self.physicalDriveIdentity = physicalDriveIdentity
    }

    public var isNTFS: Bool {
        let loweredType = filesystemType?.lowercased()
        let loweredName = filesystemName?.lowercased()
        return loweredType == "ntfs"
            || loweredType == "ntfsaccess"
            || loweredName?.contains("ntfs") == true
    }

    func matchesMountVolume(_ volume: DiskVolume) -> Bool {
        guard isNTFS,
              volume.isNTFS,
              blockDevicePath == volume.deviceNode else {
            return false
        }

        for (expected, current) in [
            (volume.volumeUUID, volumeUUID),
            (volume.diskUUID, diskUUID),
            (volume.mediaUUID, mediaUUID)
        ] {
            guard let expected, !expected.isEmpty else {
                continue
            }
            guard let current,
                  expected.caseInsensitiveCompare(current) == .orderedSame else {
                return false
            }
        }

        if let expectedPhysicalIdentity = volume.physicalDriveIdentity {
            guard physicalDriveIdentity == expectedPhysicalIdentity else {
                return false
            }
        } else if volume.volumeUUID == nil,
                  volume.diskUUID == nil,
                  volume.mediaUUID == nil {
            return false
        }

        return true
    }

    public func hasSameFormatTarget(as other: DiskDeviceGeometry) -> Bool {
        blockDevicePath == other.blockDevicePath
            && sectorSize == other.sectorSize
            && totalSectors == other.totalSectors
            && partitionStartSector == other.partitionStartSector
            && isWholeDisk == other.isWholeDisk
            && isInternal == other.isInternal
            && mediaReadOnly == other.mediaReadOnly
            && isMounted == other.isMounted
            && parentWholeDisk == other.parentWholeDisk
            && attachmentIdentity != nil
            && attachmentIdentity == other.attachmentIdentity
            && mediaIdentity != nil
            && mediaIdentity == other.mediaIdentity
    }
}

public final class BoundDiskDevice {
    public let fileDescriptor: Int32
    public let inheritedDescriptor: Int32
    public var inheritedPath: String { "/dev/fd/\(inheritedDescriptor)" }
    public var inheritedFileDescriptor: ShellInheritedFileDescriptor {
        ShellInheritedFileDescriptor(source: fileDescriptor, destination: inheritedDescriptor)
    }
    public var originalDevicePath: String { blockDevicePath }

    private let blockDevicePath: String
    private let openedDevicePath: String
    private let deviceNumber: dev_t
    private let deviceType: mode_t
    private let attachmentIdentity: String

    init(
        blockDevicePath: String,
        openedDevicePath: String? = nil,
        fileDescriptor: Int32,
        inheritedDescriptor: Int32,
        deviceNumber: dev_t,
        deviceType: mode_t = mode_t(S_IFBLK),
        attachmentIdentity: String
    ) {
        self.blockDevicePath = blockDevicePath
        self.openedDevicePath = openedDevicePath ?? blockDevicePath
        self.fileDescriptor = fileDescriptor
        self.inheritedDescriptor = inheritedDescriptor
        self.deviceNumber = deviceNumber
        self.deviceType = deviceType
        self.attachmentIdentity = attachmentIdentity
    }

    deinit {
        Darwin.close(fileDescriptor)
    }

    public func verifyMatches(_ geometry: DiskDeviceGeometry) throws {
        guard geometry.blockDevicePath == blockDevicePath,
              geometry.attachmentIdentity == attachmentIdentity else {
            throw AppError(message: "The open format target no longer matches the verified media attachment.")
        }

        var descriptorStatus = stat()
        guard Darwin.fstat(fileDescriptor, &descriptorStatus) == 0,
              descriptorStatus.st_rdev == deviceNumber,
              descriptorStatus.st_mode & mode_t(S_IFMT) == deviceType else {
            throw AppError(message: "The open disk target is no longer a valid device.")
        }

        var openedPathStatus = stat()
        guard stat(openedDevicePath, &openedPathStatus) == 0,
              openedPathStatus.st_rdev == deviceNumber,
              openedPathStatus.st_mode & mode_t(S_IFMT) == deviceType else {
            throw AppError(message: "The disk target path changed after its device was opened.")
        }

        if deviceType == mode_t(S_IFCHR) {
            guard openedDevicePath == DevicePathResolver.rawDevicePath(for: blockDevicePath) else {
                throw AppError(message: "The raw mount target no longer matches its block-device identity.")
            }
            var blockPathStatus = stat()
            guard stat(blockDevicePath, &blockPathStatus) == 0,
                  blockPathStatus.st_mode & mode_t(S_IFMT) == mode_t(S_IFBLK),
                  PhysicalDriveIdentity.attachmentIdentity(
                      forDeviceNumber: blockPathStatus.st_rdev,
                      deviceType: mode_t(S_IFBLK)
                  ) == attachmentIdentity else {
                throw AppError(message: "The raw mount target no longer matches its block-device identity.")
            }
        }
    }
}

public enum MountDeviceAccess: Hashable {
    case readOnly
    case readWrite
}

public enum MountTargetNodeKind: Hashable {
    case block
    case raw

    fileprivate var expectedDeviceType: mode_t {
        switch self {
        case .block: mode_t(S_IFBLK)
        case .raw: mode_t(S_IFCHR)
        }
    }
}

struct MountTargetNodeIdentity {
    let deviceNumber: dev_t
    let deviceType: mode_t
}

struct MountTargetOpenOperations {
    let normalizeBlockDevicePath: (String) throws -> String
    let mountDevicePath: (String, MountTargetNodeKind) -> String
    let openDevice: (String, Int32) -> Int32
    let descriptorIdentity: (Int32) -> MountTargetNodeIdentity?
    let pathIdentity: (String) -> MountTargetNodeIdentity?
    let attachmentIdentity: (dev_t, mode_t) -> String?

    init(
        normalizeBlockDevicePath: @escaping (String) throws -> String,
        mountDevicePath: @escaping (String, MountTargetNodeKind) -> String = { blockPath, kind in
            switch kind {
            case .block: blockPath
            case .raw: DevicePathResolver.rawDevicePath(for: blockPath)
            }
        },
        openDevice: @escaping (String, Int32) -> Int32,
        descriptorIdentity: @escaping (Int32) -> MountTargetNodeIdentity?,
        pathIdentity: @escaping (String) -> MountTargetNodeIdentity?,
        attachmentIdentity: @escaping (dev_t, mode_t) -> String?
    ) {
        self.normalizeBlockDevicePath = normalizeBlockDevicePath
        self.mountDevicePath = mountDevicePath
        self.openDevice = openDevice
        self.descriptorIdentity = descriptorIdentity
        self.pathIdentity = pathIdentity
        self.attachmentIdentity = attachmentIdentity
    }

    static var live: MountTargetOpenOperations {
        MountTargetOpenOperations(
            normalizeBlockDevicePath: DevicePathResolver.normalizedBlockDevicePath,
            openDevice: { path, flags in Darwin.open(path, flags) },
            descriptorIdentity: { descriptor in
                var status = stat()
                guard Darwin.fstat(descriptor, &status) == 0 else {
                    return nil
                }
                return MountTargetNodeIdentity(
                    deviceNumber: status.st_rdev,
                    deviceType: status.st_mode & mode_t(S_IFMT)
                )
            },
            pathIdentity: { path in
                var status = stat()
                guard stat(path, &status) == 0 else {
                    return nil
                }
                return MountTargetNodeIdentity(
                    deviceNumber: status.st_rdev,
                    deviceType: status.st_mode & mode_t(S_IFMT)
                )
            },
            attachmentIdentity: PhysicalDriveIdentity.attachmentIdentity
        )
    }
}

public enum DevicePathResolver {
    public static func normalizedBlockDevicePath(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppError(message: "Missing device argument")
        }

        let candidate: String
        if trimmed.hasPrefix("/dev/") {
            candidate = trimmed
        } else {
            candidate = "/dev/\(trimmed)"
        }

        guard candidate.range(
            of: #"^/dev/r?disk[0-9]+(?:s[0-9]+)?$"#,
            options: .regularExpression
        ) != nil else {
            throw AppError(message: "Refusing to operate on non-disk device: \(trimmed)")
        }

        let blockCandidate: String
        if candidate.hasPrefix("/dev/rdisk") {
            blockCandidate = "/dev/disk" + candidate.dropFirst("/dev/rdisk".count)
        } else {
            blockCandidate = candidate
        }

        guard FileManager.default.fileExists(atPath: blockCandidate) else {
            throw AppError(message: "Device does not exist: \(blockCandidate)")
        }

        return blockCandidate
    }

    public static func preferredRawDevicePath(for blockDevicePath: String) -> String {
        guard blockDevicePath.hasPrefix("/dev/disk") else {
            return blockDevicePath
        }

        let suffix = String(blockDevicePath.dropFirst("/dev/disk".count))
        let rawPath = "/dev/rdisk\(suffix)"
        if FileManager.default.fileExists(atPath: rawPath) {
            return rawPath
        }

        return blockDevicePath
    }

    static func rawDevicePath(for blockDevicePath: String) -> String {
        guard blockDevicePath.hasPrefix("/dev/disk") else {
            return blockDevicePath
        }
        return "/dev/rdisk" + blockDevicePath.dropFirst("/dev/disk".count)
    }

    public static func diskGeometry(for raw: String) throws -> DiskDeviceGeometry {
        let blockDevicePath = try normalizedBlockDevicePath(raw)
        let result = try Shell.runChecked("/usr/sbin/diskutil", ["info", "-plist", blockDevicePath], timeout: 20)
        guard let plist = try parsePlistDictionary(from: result.stdout) else {
            throw AppError(message: "Unable to parse disk geometry for \(blockDevicePath)")
        }

        let provisionalGeometry = try diskGeometry(
            from: plist,
            blockDevicePath: blockDevicePath
        )
        let deviceIdentifier = URL(fileURLWithPath: blockDevicePath).lastPathComponent
        let wholeDiskIdentifier: String
        if provisionalGeometry.isWholeDisk {
            let reportedParent = stringValue(plist, key: "ParentWholeDisk")
            guard reportedParent == nil || reportedParent == deviceIdentifier else {
                throw AppError(message: "Whole disk metadata reported a conflicting parent for \(blockDevicePath)")
            }
            wholeDiskIdentifier = deviceIdentifier
        } else {
            guard let reportedParent = stringValue(plist, key: "ParentWholeDisk"),
                  reportedParent.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil,
                  reportedParent != deviceIdentifier else {
                throw AppError(message: "Unable to verify the parent whole disk for \(blockDevicePath)")
            }
            wholeDiskIdentifier = reportedParent

            let parentPath = "/dev/\(wholeDiskIdentifier)"
            let parentResult = try Shell.runChecked(
                "/usr/sbin/diskutil",
                ["info", "-plist", parentPath],
                timeout: 20
            )
            guard let parentPlist = try parsePlistDictionary(from: parentResult.stdout) else {
                throw AppError(message: "Unable to parse parent disk geometry for \(blockDevicePath)")
            }
            let listResult = try Shell.runChecked(
                "/usr/sbin/diskutil",
                ["list", "-plist", parentPath],
                timeout: 20
            )
            guard let listPlist = try parsePlistDictionary(from: listResult.stdout) else {
                throw AppError(message: "Unable to parse parent partition map for \(blockDevicePath)")
            }
            let parentFingerprint = try validateParentWholeDisk(
                partitionPlist: plist,
                partitionGeometry: provisionalGeometry,
                parentIdentifier: wholeDiskIdentifier,
                parentPlist: parentPlist,
                partitionMapPlist: listPlist
            )
            let attachmentIdentity = PhysicalDriveIdentity.attachmentIdentity(for: wholeDiskIdentifier)
            return try diskGeometry(
                from: plist,
                blockDevicePath: blockDevicePath,
                attachmentIdentity: attachmentIdentity,
                parentFingerprint: parentFingerprint
            )
        }
        let attachmentIdentity = PhysicalDriveIdentity.attachmentIdentity(for: wholeDiskIdentifier)

        return try diskGeometry(
            from: plist,
            blockDevicePath: blockDevicePath,
            attachmentIdentity: attachmentIdentity
        )
    }

    static func validateParentWholeDisk(
        partitionPlist: [String: Any],
        partitionGeometry: DiskDeviceGeometry,
        parentIdentifier: String,
        parentPlist: [String: Any],
        partitionMapPlist: [String: Any]
    ) throws -> String {
        try rejectInvalidNumericMetadata(
            parentPlist,
            keys: ["DeviceBlockSize", "BlockSize", "Size", "IOKitSize", "TotalSize", "VolumeSize"]
        )
        let partitionIdentifier = URL(fileURLWithPath: partitionGeometry.blockDevicePath).lastPathComponent
        guard parentIdentifier.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil,
              partitionIdentifier.range(
                of: #"^\#(NSRegularExpression.escapedPattern(for: parentIdentifier))s[0-9]+$"#,
                options: .regularExpression
              ) != nil,
              stringValue(partitionPlist, key: "ParentWholeDisk") == parentIdentifier,
              stringValue(parentPlist, key: "DeviceIdentifier") == parentIdentifier,
              stringValue(parentPlist, key: "DeviceNode") == "/dev/\(parentIdentifier)",
              try consistentBoolValue(parentPlist, keys: ["WholeDisk", "Whole"]) == true else {
            throw AppError(message: "Parent whole-disk identity does not match \(partitionGeometry.blockDevicePath)")
        }

        if let mediumKind = stringValue(parentPlist, key: "VirtualOrPhysical"),
           mediumKind.caseInsensitiveCompare("Physical") != .orderedSame {
            throw AppError(message: "Refusing a non-physical parent disk for \(partitionGeometry.blockDevicePath)")
        }

        let parentInternal = try consistentBoolValue(
            parentPlist,
            keys: ["Internal", "OSInternal", "OSInternalMedia"]
        )
        guard parentInternal == false, partitionGeometry.isInternal == false else {
            throw AppError(message: "Parent and partition internal-media classifications do not match")
        }
        guard let parentReadOnly = try mediaReadOnlyState(parentPlist),
              let partitionReadOnly = partitionGeometry.mediaReadOnly,
              parentReadOnly == partitionReadOnly else {
            throw AppError(message: "Parent and partition writable-media states do not match")
        }

        guard let parentSectorSize = try consistentNumericValue(
                parentPlist,
                keys: ["DeviceBlockSize", "BlockSize"]
              ),
              parentSectorSize == partitionGeometry.sectorSize,
              let parentSize = try physicalDeviceSize(
                from: parentPlist,
                sectorSize: parentSectorSize
              ) else {
            throw AppError(message: "Unable to verify parent disk geometry")
        }

        guard let partitionStartSector = partitionGeometry.partitionStartSector else {
            throw AppError(message: "Unable to verify partition bounds")
        }
        let partitionSize = try checkedByteCount(
            partitionGeometry.totalSectors,
            partitionGeometry.sectorSize
        )
        let partitionOffset = try checkedByteCount(
            partitionStartSector,
            partitionGeometry.sectorSize
        )
        let (partitionEnd, partitionEndOverflow) = partitionOffset.addingReportingOverflow(partitionSize)
        guard !partitionEndOverflow, partitionEnd <= parentSize else {
            throw AppError(message: "Partition geometry exceeds its parent whole disk")
        }

        guard let wholeDisks = partitionMapPlist["WholeDisks"] as? [String],
              wholeDisks == [parentIdentifier],
              let allDisks = partitionMapPlist["AllDisks"] as? [String],
              let diskEntries = partitionMapPlist["AllDisksAndPartitions"] as? [[String: Any]],
              diskEntries.count == 1,
              let parentEntry = diskEntries.first,
              stringValue(parentEntry, key: "DeviceIdentifier") == parentIdentifier,
              numericValue(parentEntry, key: "Size") == parentSize,
              let partitions = parentEntry["Partitions"] as? [[String: Any]],
              partitions.compactMap({ stringValue($0, key: "DeviceIdentifier") }).count == partitions.count,
              Set(partitions.compactMap({ stringValue($0, key: "DeviceIdentifier") })).count == partitions.count,
              partitions.allSatisfy({ entry in
                  guard let identifier = stringValue(entry, key: "DeviceIdentifier") else {
                      return false
                  }
                  return identifier.range(
                      of: #"^\#(NSRegularExpression.escapedPattern(for: parentIdentifier))s[0-9]+$"#,
                      options: .regularExpression
                  ) != nil
              }),
              Set(allDisks) == Set([parentIdentifier] + partitions.compactMap({
                  stringValue($0, key: "DeviceIdentifier")
              })),
              partitions.filter({
                  stringValue($0, key: "DeviceIdentifier") == partitionIdentifier
              }).count == 1,
              let partitionEntry = partitions.first(where: {
                  stringValue($0, key: "DeviceIdentifier") == partitionIdentifier
              }),
              numericValue(partitionEntry, key: "Size") == partitionSize else {
            throw AppError(message: "Partition is not present in the verified parent partition map")
        }
        try rejectInvalidNumericMetadata(
            partitionEntry,
            keys: ["Size", "PartitionMapPartitionOffset", "Offset"]
        )

        if let mapOffset = try consistentNumericValue(
            partitionEntry,
            keys: ["PartitionMapPartitionOffset", "Offset"]
        ), mapOffset != partitionOffset {
            throw AppError(message: "Partition offset does not match its parent partition map")
        }

        var fingerprintComponents = [
            "parent=\(parentIdentifier)",
            "parentSize=\(parentSize)",
            "sectorSize=\(parentSectorSize)",
            "partition=\(partitionIdentifier)",
            "partitionOffset=\(partitionOffset)",
            "partitionSize=\(partitionSize)"
        ]
        for key in ["DiskUUID", "VolumeUUID", "MediaUUID"] {
            let infoUUID = stringValue(partitionPlist, key: key)?.uppercased()
            let mapUUID = stringValue(partitionEntry, key: key)?.uppercased()
            if let infoUUID, let mapUUID, infoUUID != mapUUID {
                throw AppError(message: "Partition \(key) does not match its parent partition map")
            }
            fingerprintComponents.append("\(key)=\(infoUUID ?? mapUUID ?? "missing")")
        }

        return sha256Identity(prefix: "parent-map", components: fingerprintComponents)
    }

    static func diskGeometry(
        from plist: [String: Any],
        blockDevicePath: String,
        attachmentIdentity: String? = nil,
        parentFingerprint: String? = nil
    ) throws -> DiskDeviceGeometry {
        let expectedIdentifier = URL(fileURLWithPath: blockDevicePath).lastPathComponent
        guard stringValue(plist, key: "DeviceIdentifier") == expectedIdentifier,
              stringValue(plist, key: "DeviceNode") == blockDevicePath else {
            throw AppError(message: "diskutil returned a mismatched device identity for \(blockDevicePath)")
        }

        try rejectInvalidNumericMetadata(
            plist,
            keys: [
                "DeviceBlockSize",
                "BlockSize",
                "Size",
                "IOKitSize",
                "TotalSize",
                "VolumeSize",
                "PartitionMapPartitionOffset",
                "Offset"
            ]
        )

        guard let sectorSize = try consistentNumericValue(
            plist,
            keys: ["DeviceBlockSize", "BlockSize"]
        ), sectorSize > 0 else {
            throw AppError(message: "Unable to determine sector size for \(blockDevicePath)")
        }

        let totalBytes = try physicalDeviceSize(from: plist, sectorSize: sectorSize)
        guard let totalBytes, totalBytes >= sectorSize else {
            throw AppError(message: "Unable to determine device size for \(blockDevicePath)")
        }
        guard totalBytes.isMultiple(of: sectorSize) else {
            throw AppError(message: "Device size is not aligned to sector size for \(blockDevicePath)")
        }

        let totalSectors = totalBytes / sectorSize
        guard let isWholeDisk = try consistentBoolValue(plist, keys: ["WholeDisk", "Whole"]) else {
            throw AppError(message: "Unable to determine whether \(blockDevicePath) is a whole disk")
        }
        let isInternal = try consistentBoolValue(
            plist,
            keys: ["Internal", "OSInternal", "OSInternalMedia"]
        )
        let mediaReadOnly = try mediaReadOnlyState(plist)
        let declaredMounted = boolValue(plist, key: "Mounted")
        let mountPointValue: String? = (plist["MountPoint"] as? String)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let derivedMounted: Bool? = mountPointValue.map { !$0.isEmpty }
        let isMounted: Bool?
        if let declaredMounted, let derivedMounted {
            guard declaredMounted == derivedMounted else {
                throw AppError(message: "Conflicting mounted-state metadata for \(blockDevicePath)")
            }
            isMounted = declaredMounted
        } else {
            isMounted = declaredMounted ?? derivedMounted
        }
        let parentWholeDisk = stringValue(plist, key: "ParentWholeDisk")
        let partitionOffsetBytes = try consistentNumericValue(
            plist,
            keys: ["PartitionMapPartitionOffset", "Offset"]
        )
        let partitionStartSector: UInt64?
        if isWholeDisk {
            partitionStartSector = nil
        } else if let partitionOffsetBytes {
            guard partitionOffsetBytes.isMultiple(of: sectorSize) else {
                throw AppError(message: "Partition offset is not aligned to sector size for \(blockDevicePath)")
            }
            partitionStartSector = partitionOffsetBytes / sectorSize
        } else {
            partitionStartSector = nil
        }
        let mediaIdentity = immutableFormatTargetIdentity(
            from: plist,
            deviceIdentifier: expectedIdentifier,
            sectorSize: sectorSize,
            totalBytes: totalBytes,
            partitionOffsetBytes: partitionOffsetBytes,
            attachmentIdentity: attachmentIdentity,
            parentFingerprint: parentFingerprint
        )
        let parentWholeDiskIdentifier = parentWholeDisk ?? expectedIdentifier

        return DiskDeviceGeometry(
            blockDevicePath: blockDevicePath,
            sectorSize: sectorSize,
            totalSectors: totalSectors,
            partitionStartSector: partitionStartSector,
            isWholeDisk: isWholeDisk,
            isInternal: isInternal,
            mediaReadOnly: mediaReadOnly,
            isMounted: isMounted,
            parentWholeDisk: parentWholeDisk,
            attachmentIdentity: attachmentIdentity,
            mediaIdentity: mediaIdentity,
            filesystemType: stringValue(plist, key: "FilesystemType"),
            filesystemName: stringValue(plist, key: "FilesystemName"),
            volumeUUID: firstNonEmpty([
                stringValue(plist, key: "VolumeUUID"),
                stringValue(plist, key: "APFSVolumeUUID")
            ]),
            diskUUID: stringValue(plist, key: "DiskUUID"),
            mediaUUID: firstNonEmpty([
                stringValue(plist, key: "MediaUUID"),
                stringValue(plist, key: "UUID")
            ]),
            physicalDriveIdentity: PhysicalDriveIdentity.resolve(
                bsdName: parentWholeDiskIdentifier,
                metadata: plist
            )
        )
    }

    public static func openStableFormatTarget(
        for geometry: DiskDeviceGeometry,
        inheritedDescriptor: Int32 = 3
    ) throws -> BoundDiskDevice {
        guard inheritedDescriptor > STDERR_FILENO else {
            throw AppError(message: "Invalid inherited format-target descriptor.")
        }
        let descriptor = Darwin.open(
            geometry.blockDevicePath,
            O_RDWR | O_CLOEXEC | O_NOFOLLOW
        )
        guard descriptor >= 0 else {
            throw AppError(message: "Unable to open format target \(geometry.blockDevicePath): \(String(cString: strerror(errno)))")
        }

        do {
            var descriptorStatus = stat()
            guard Darwin.fstat(descriptor, &descriptorStatus) == 0,
                  descriptorStatus.st_mode & mode_t(S_IFMT) == mode_t(S_IFBLK) else {
                throw AppError(message: "Refusing to format a target that is not an open block device.")
            }
            guard let attachmentIdentity = PhysicalDriveIdentity.attachmentIdentity(
                forDeviceNumber: descriptorStatus.st_rdev
            ), attachmentIdentity == geometry.attachmentIdentity else {
                throw AppError(message: "The opened format target does not match the verified media attachment.")
            }

            var pathStatus = stat()
            guard stat(geometry.blockDevicePath, &pathStatus) == 0,
                  pathStatus.st_rdev == descriptorStatus.st_rdev,
                  pathStatus.st_mode & mode_t(S_IFMT) == mode_t(S_IFBLK) else {
                throw AppError(message: "The format target path changed while its device was being opened.")
            }

            return BoundDiskDevice(
                blockDevicePath: geometry.blockDevicePath,
                fileDescriptor: descriptor,
                inheritedDescriptor: inheritedDescriptor,
                deviceNumber: descriptorStatus.st_rdev,
                attachmentIdentity: attachmentIdentity
            )
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    public static func openStableMountTarget(
        for expectedVolume: DiskVolume,
        access: MountDeviceAccess,
        nodeKind: MountTargetNodeKind = .block,
        inheritedDescriptor: Int32 = 3,
        geometryResolver: ((String) throws -> DiskDeviceGeometry)? = nil
    ) throws -> BoundDiskDevice {
        try openStableMountTarget(
            for: expectedVolume,
            access: access,
            nodeKind: nodeKind,
            inheritedDescriptor: inheritedDescriptor,
            geometryResolver: geometryResolver ?? { path in
                if expectedVolume.volumeUUID == nil, expectedVolume.mediaUUID == nil,
                   let snapshot = try NativeMountMetadata.read(expectedVolume.deviceIdentifier) {
                    return try diskGeometry(from: snapshot.attributes, blockDevicePath: path,
                                            attachmentIdentity: snapshot.attachment,
                                            parentFingerprint: snapshot.fingerprint)
                }
                return try diskGeometry(for: path)
            },
            operations: .live
        )
    }

    static func openStableMountTarget(
        for expectedVolume: DiskVolume,
        access: MountDeviceAccess,
        nodeKind: MountTargetNodeKind = .block,
        inheritedDescriptor: Int32,
        geometryResolver: (String) throws -> DiskDeviceGeometry,
        operations: MountTargetOpenOperations
    ) throws -> BoundDiskDevice {
        guard inheritedDescriptor > STDERR_FILENO else {
            throw AppError(message: "Invalid inherited mount-target descriptor.")
        }

        let blockDevicePath = try operations.normalizeBlockDevicePath(expectedVolume.deviceNode)
        let expectedIdentifier = URL(fileURLWithPath: blockDevicePath).lastPathComponent
        guard expectedIdentifier == expectedVolume.deviceIdentifier else {
            throw AppError(message: "Mount target device identifier changed before it could be opened.")
        }

        let openedDevicePath = operations.mountDevicePath(blockDevicePath, nodeKind)

        let flags = (access == .readWrite ? O_RDWR : O_RDONLY) | O_CLOEXEC | O_NOFOLLOW
        let descriptor = Shell.runtimeMetrics.measureStage(identifier: "mount_target.open_descriptor") {
            operations.openDevice(openedDevicePath, flags)
        }
        guard descriptor >= 0 else {
            throw AppError(message: "Unable to open mount target \(openedDevicePath): \(String(cString: strerror(errno)))")
        }

        do {
            let descriptorIdentity = Shell.runtimeMetrics.measureStage(identifier: "mount_target.descriptor_identity") {
                operations.descriptorIdentity(descriptor)
            }
            guard let descriptorIdentity,
                  descriptorIdentity.deviceType == nodeKind.expectedDeviceType else {
                throw AppError(message: "Refusing to mount a target with the wrong device-node type.")
            }
            let attachmentIdentity = Shell.runtimeMetrics.measureStage(identifier: "mount_target.attachment_identity") {
                operations.attachmentIdentity(
                    descriptorIdentity.deviceNumber,
                    descriptorIdentity.deviceType
                )
            }
            guard let attachmentIdentity else {
                throw AppError(message: "The opened mount target has no verified media attachment.")
            }

            let pathIdentity = Shell.runtimeMetrics.measureStage(identifier: "mount_target.path_identity") {
                operations.pathIdentity(openedDevicePath)
            }
            guard let pathIdentity,
                  pathIdentity.deviceNumber == descriptorIdentity.deviceNumber,
                  pathIdentity.deviceType == nodeKind.expectedDeviceType else {
                throw AppError(message: "The mount target path changed while its device was being opened.")
            }

            let geometryAfterOpen = try Shell.runtimeMetrics.measureStage(identifier: "mount_target.geometry_refresh") {
                try geometryResolver(blockDevicePath)
            }
            try validateMountGeometry(geometryAfterOpen, matches: expectedVolume, access: access)
            guard attachmentIdentity == geometryAfterOpen.attachmentIdentity else {
                throw AppError(message: "The opened mount target does not match the current media attachment.")
            }

            if nodeKind == .raw {
                let blockPathIdentity = Shell.runtimeMetrics.measureStage(identifier: "mount_target.block_path_identity") {
                    operations.pathIdentity(blockDevicePath)
                }
                guard let blockPathIdentity,
                      blockPathIdentity.deviceType == mode_t(S_IFBLK),
                      operations.attachmentIdentity(
                          blockPathIdentity.deviceNumber,
                          blockPathIdentity.deviceType
                      ) == attachmentIdentity else {
                    throw AppError(message: "The raw mount target no longer matches its block-device identity.")
                }
            }

            let bound = BoundDiskDevice(
                blockDevicePath: blockDevicePath,
                openedDevicePath: openedDevicePath,
                fileDescriptor: descriptor,
                inheritedDescriptor: inheritedDescriptor,
                deviceNumber: descriptorIdentity.deviceNumber,
                deviceType: descriptorIdentity.deviceType,
                attachmentIdentity: attachmentIdentity
            )
            return bound
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    public static func validateSafeFormatTarget(_ geometry: DiskDeviceGeometry) throws {
        guard let mediaReadOnly = geometry.mediaReadOnly else {
            throw AppError(message: "Refusing to format device with unknown writable media state \(geometry.blockDevicePath).")
        }
        guard mediaReadOnly == false else {
            throw AppError(message: "Refusing to format read-only device \(geometry.blockDevicePath).")
        }
        guard geometry.mediaIdentity != nil else {
            throw AppError(message: "Refusing to format device with unknown immutable media identity \(geometry.blockDevicePath).")
        }
        guard geometry.attachmentIdentity != nil else {
            throw AppError(message: "Refusing to format device with unknown live attachment identity \(geometry.blockDevicePath).")
        }
        guard geometry.isMounted == false else {
            throw AppError(message: "Refusing to format mounted or mount-state-unknown device \(geometry.blockDevicePath).")
        }

        guard geometry.blockDevicePath.range(of: #"^/dev/disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil else {
            throw AppError(message: "Refusing to format non-partition target \(geometry.blockDevicePath). Expected a partition such as /dev/disk13s2.")
        }
        guard geometry.isWholeDisk == false else {
            throw AppError(message: "Refusing to format whole disk \(geometry.blockDevicePath). Use a partition target such as /dev/disk13s2.")
        }
        guard geometry.isInternal == false else {
            throw AppError(message: "Refusing to format internal or unclassified device \(geometry.blockDevicePath).")
        }
        guard let partitionStartSector = geometry.partitionStartSector,
              partitionStartSector > 0 else {
            throw AppError(message: "Refusing to format partition with unknown start sector \(geometry.blockDevicePath).")
        }
    }

    static func checkedByteCount(_ count: UInt64, _ unit: UInt64) throws -> UInt64 {
        let (result, overflow) = count.multipliedReportingOverflow(by: unit)
        guard !overflow else {
            throw AppError(message: "Disk geometry byte-count overflow")
        }
        return result
    }

    private static func validateMountGeometry(
        _ geometry: DiskDeviceGeometry,
        matches volume: DiskVolume,
        access: MountDeviceAccess
    ) throws {
        guard geometry.blockDevicePath == volume.deviceNode else {
            throw AppError(message: "The current disk geometry targets a different device.")
        }
        guard geometry.matchesMountVolume(volume) else {
            throw AppError(message: "The current NTFS volume identity does not match the expected mount target.")
        }
        guard
              geometry.isWholeDisk == false,
              geometry.isInternal == false,
              geometry.isMounted == false,
              geometry.attachmentIdentity != nil,
              geometry.mediaIdentity != nil else {
            throw AppError(message: "The current disk geometry is not a verified unmounted external partition.")
        }
        if access == .readWrite {
            guard geometry.mediaReadOnly == false else {
                throw AppError(message: "The current NTFS media is read-only or its writable state is unknown.")
            }
        }
        if let size = volume.size {
            let expectedSize = try checkedByteCount(geometry.totalSectors, geometry.sectorSize)
            guard size > 0,
                  UInt64(size) == expectedSize else {
                throw AppError(message: "The mount target size changed before mounting.")
            }
        }
        if let offset = volume.partitionMapPartitionOffset {
            let expectedOffset = try checkedByteCount(
                geometry.partitionStartSector ?? 0,
                geometry.sectorSize
            )
            guard offset >= 0,
                  geometry.partitionStartSector != nil,
                  UInt64(offset) == expectedOffset else {
                throw AppError(message: "The mount target partition offset changed before mounting.")
            }
        }
        if let parent = volume.parentWholeDisk {
            guard geometry.parentWholeDisk == parent else {
                throw AppError(message: "The mount target parent disk changed before mounting.")
            }
        }
    }

    private static func parsePlistDictionary(from string: String) throws -> [String: Any]? {
        guard let data = string.data(using: .utf8) else {
            return nil
        }
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return object as? [String: Any]
    }

    private static func numericValue(_ dictionary: [String: Any], key: String) -> UInt64? {
        if let number = dictionary[key] as? NSNumber {
            return UInt64(number.stringValue)
        }
        return nil
    }

    static func physicalDeviceSize(
        from dictionary: [String: Any],
        sectorSize: UInt64? = nil
    ) throws -> UInt64? {
        let physicalKeys = ["Size", "IOKitSize"]
        let capacityKeys = ["TotalSize", "VolumeSize"]
        try rejectInvalidNumericMetadata(dictionary, keys: physicalKeys + capacityKeys)

        let physicalValues = physicalKeys.compactMap { key in
            numericValue(dictionary, key: key).map { (key, $0) }
        }
        let capacityValues = capacityKeys.compactMap { key in
            numericValue(dictionary, key: key).map { (key, $0) }
        }

        // Size/IOKitSize describe the block device; TotalSize/VolumeSize can
        // describe the smaller usable filesystem capacity on the same device.
        if let physical = physicalValues.first?.1 {
            guard physicalValues.dropFirst().allSatisfy({ $0.1 == physical }) else {
                throw AppError(message: "Conflicting disk geometry: Size, IOKitSize")
            }
            // diskutil reports zero for filesystem capacity while an NTFS
            // partition is detached. It is an unavailable hint, not a
            // geometry violation; the physical block-device size remains
            // authoritative for attachment and partition-bound checks.
            for (_, capacity) in capacityValues where capacity > 0 {
                guard capacity > 0, capacity <= physical,
                      sectorSize.map({ capacity.isMultiple(of: $0) }) ?? true else {
                    throw AppError(message: "Invalid filesystem capacity metadata")
                }
            }
            return physical
        }

        let availableCapacityValues = capacityValues.filter { $0.1 > 0 }
        guard let capacity = availableCapacityValues.first?.1 else {
            return nil
        }
        guard availableCapacityValues.dropFirst().allSatisfy({ $0.1 == capacity }) else {
            throw AppError(message: "Conflicting disk geometry: TotalSize, VolumeSize")
        }
        return capacity
    }

    private static func consistentNumericValue(
        _ dictionary: [String: Any],
        keys: [String]
    ) throws -> UInt64? {
        let values = keys.compactMap { key in
            numericValue(dictionary, key: key).map { (key, $0) }
        }
        guard let first = values.first else {
            return nil
        }
        guard values.dropFirst().allSatisfy({ $0.1 == first.1 }) else {
            throw AppError(message: "Conflicting disk geometry: \(keys.joined(separator: ", "))")
        }
        return first.1
    }

    private static func rejectInvalidNumericMetadata(
        _ dictionary: [String: Any],
        keys: [String]
    ) throws {
        for key in keys where dictionary[key] != nil {
            guard let number = dictionary[key] as? NSNumber,
                  UInt64(number.stringValue) != nil else {
                throw AppError(message: "Invalid negative or non-numeric disk geometry: \(key)")
            }
        }
    }

    private static func boolValue(_ dictionary: [String: Any], key: String) -> Bool? {
        if let value = dictionary[key] as? Bool {
            return value
        }
        if let number = dictionary[key] as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private static func consistentBoolValue(
        _ dictionary: [String: Any],
        keys: [String]
    ) throws -> Bool? {
        let values = keys.compactMap { key in
            boolValue(dictionary, key: key).map { (key, $0) }
        }
        guard let first = values.first else {
            return nil
        }
        guard values.dropFirst().allSatisfy({ $0.1 == first.1 }) else {
            throw AppError(message: "Conflicting disk metadata: \(keys.joined(separator: ", "))")
        }
        return first.1
    }

    private static func mediaReadOnlyState(_ dictionary: [String: Any]) throws -> Bool? {
        let readOnlyState = boolValue(dictionary, key: "MediaReadOnly")
        let writableState = boolValue(dictionary, key: "WritableMedia")
        if let readOnlyState, let writableState, readOnlyState == writableState {
            throw AppError(message: "Conflicting writable media state")
        }
        return readOnlyState ?? writableState.map { !$0 }
    }

    private static func stringValue(_ dictionary: [String: Any], key: String) -> String? {
        guard let value = dictionary[key] as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func firstNonEmpty(_ values: [String?]) -> String? {
        values.first { value in
            guard let value else {
                return false
            }
            return !value.isEmpty
        } ?? nil
    }

    private static func immutableFormatTargetIdentity(
        from plist: [String: Any],
        deviceIdentifier: String,
        sectorSize: UInt64,
        totalBytes: UInt64,
        partitionOffsetBytes: UInt64?,
        attachmentIdentity: String?,
        parentFingerprint: String?
    ) -> String? {
        let parentWholeDisk = stringValue(plist, key: "ParentWholeDisk") ?? deviceIdentifier
        let physicalIdentity = PhysicalDriveIdentity.resolve(
            bsdName: parentWholeDisk,
            metadata: plist
        )
        let uuidComponents = ["VolumeUUID", "DiskUUID", "MediaUUID"].compactMap { key in
            stringValue(plist, key: key).map { "\(key)=\($0.uppercased())" }
        }
        guard let attachmentIdentity else {
            return nil
        }

        let components = uuidComponents + [
            "attachment=\(attachmentIdentity)",
            physicalIdentity.map { "physical=\($0)" },
            "sectorSize=\(sectorSize)",
            "totalBytes=\(totalBytes)",
            partitionOffsetBytes.map { "partitionOffsetBytes=\($0)" },
            parentFingerprint.map { "parentFingerprint=\($0)" }
        ].compactMap { $0 }
        return sha256Identity(prefix: "format-target", components: components)
    }

    private static func sha256Identity(prefix: String, components: [String]) -> String {
        let canonical = components.sorted().joined(separator: "\u{1f}")
        let digest = SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(prefix)-\(digest)"
    }
}
