import CryptoKit
import Foundation

public struct NTFSPartitionRequest: Equatable {
    public let normalizedWholeDisk: String
    public let volumeNames: [String]

    public init(wholeDisk: String, volumeNames: [String]) throws {
        let normalized = wholeDisk.hasPrefix("/dev/")
            ? String(wholeDisk.dropFirst("/dev/".count))
            : wholeDisk

        guard normalized.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) == nil else {
            throw AppError(message: "Use a whole disk such as /dev/disk13, not a partition such as /dev/disk13s2.")
        }
        guard normalized.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil else {
            throw AppError(message: "Expected a whole disk identifier such as /dev/disk13.")
        }
        guard volumeNames.count >= 2 else {
            throw AppError(message: "Partitioning needs at least two NTFS volume names.")
        }

        let cleanedNames = try volumeNames.map(Self.cleanVolumeName(_:))
        self.normalizedWholeDisk = normalized
        self.volumeNames = cleanedNames
    }

    private static func cleanVolumeName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw AppError(message: "Volume names cannot be empty.")
        }
        guard name.count <= 32 else {
            throw AppError(message: "Volume name is too long: \(name)")
        }
        guard name.range(of: #"^[A-Za-z0-9][A-Za-z0-9 _.-]*$"#, options: .regularExpression) != nil else {
            throw AppError(message: "Volume names may contain only letters, numbers, spaces, dots, dashes, and underscores: \(name)")
        }
        return name
    }
}

public struct NTFSPartitionDiskSummary: Equatable {
    public let deviceIdentifier: String
    public let deviceNode: String
    public let mediaName: String?
    public let sizeBytes: UInt64
    public let deviceBlockSize: UInt64
    public let protocolName: String?
    public let isInternal: Bool
    public let isRemovable: Bool?
    public let isEjectable: Bool?
    public let isReadOnly: Bool
    let mediaIdentity: String
    public let partitionMap: String
    public let plannedVolumeNames: [String]
    public let executionToken: String
    public let rawPlist: [String: Any]

    public var confirmationPhrase: String {
        "ERASE \(deviceIdentifier) \(executionToken.uppercased())"
    }

    init(
        deviceIdentifier: String,
        deviceNode: String,
        mediaName: String?,
        sizeBytes: UInt64,
        deviceBlockSize: UInt64,
        protocolName: String?,
        isInternal: Bool,
        isRemovable: Bool?,
        isEjectable: Bool?,
        isReadOnly: Bool,
        mediaIdentity: String,
        partitionMap: String,
        plannedVolumeNames: [String],
        rawPlist: [String: Any]
    ) {
        self.deviceIdentifier = deviceIdentifier
        self.deviceNode = deviceNode
        self.mediaName = mediaName
        self.sizeBytes = sizeBytes
        self.deviceBlockSize = deviceBlockSize
        self.protocolName = protocolName
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isReadOnly = isReadOnly
        self.mediaIdentity = mediaIdentity
        self.partitionMap = partitionMap
        self.plannedVolumeNames = plannedVolumeNames
        self.rawPlist = rawPlist
        self.executionToken = Self.makeExecutionToken(
            deviceIdentifier: deviceIdentifier,
            mediaIdentity: mediaIdentity,
            partitionMap: partitionMap,
            volumeNames: plannedVolumeNames
        )
    }

    public var humanReadableLines: [String] {
        var lines = [
            "Destructive NTFS partition dry-run:",
            "- Disk: \(deviceNode)",
            "- Media name: \(mediaName ?? "unknown")",
            "- Size: \(Self.formatBytes(sizeBytes))",
            "- Device block size: \(deviceBlockSize) bytes",
            "- Transport: \(protocolName ?? "unknown")",
            "- Internal: \(isInternal ? "yes" : "no")",
            "- Removable: \(isRemovable.map { $0 ? "yes" : "no" } ?? "unknown")",
            "- Ejectable: \(isEjectable.map { $0 ? "yes" : "no" } ?? "unknown")",
            "- Read-only: \(isReadOnly ? "yes" : "no")",
            "- Media identity: \(mediaIdentity)",
            "- Planned NTFS volumes: \(plannedVolumeNames.joined(separator: ", "))",
            "- Required confirmation: \(confirmationPhrase)"
        ]
        lines.append("- Current partition map:")
        if partitionMap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("  unavailable")
        } else {
            lines += partitionMap.split(separator: "\n").map { "  \(String($0))" }
        }
        return lines
    }

    public static func == (lhs: NTFSPartitionDiskSummary, rhs: NTFSPartitionDiskSummary) -> Bool {
        lhs.deviceIdentifier == rhs.deviceIdentifier
            && lhs.deviceNode == rhs.deviceNode
            && lhs.mediaName == rhs.mediaName
            && lhs.sizeBytes == rhs.sizeBytes
            && lhs.deviceBlockSize == rhs.deviceBlockSize
            && lhs.protocolName == rhs.protocolName
            && lhs.isInternal == rhs.isInternal
            && lhs.isRemovable == rhs.isRemovable
            && lhs.isEjectable == rhs.isEjectable
            && lhs.isReadOnly == rhs.isReadOnly
            && lhs.mediaIdentity == rhs.mediaIdentity
            && lhs.partitionMap == rhs.partitionMap
            && lhs.plannedVolumeNames == rhs.plannedVolumeNames
            && lhs.executionToken == rhs.executionToken
    }

    public func hasSameIdentity(as other: NTFSPartitionDiskSummary) -> Bool {
        deviceIdentifier == other.deviceIdentifier
            && deviceNode == other.deviceNode
            && mediaName == other.mediaName
            && sizeBytes == other.sizeBytes
            && deviceBlockSize == other.deviceBlockSize
            && isInternal == other.isInternal
            && isReadOnly == other.isReadOnly
            && mediaIdentity == other.mediaIdentity
            && partitionMap == other.partitionMap
            && plannedVolumeNames == other.plannedVolumeNames
            && executionToken == other.executionToken
    }

    public func isBound(to request: NTFSPartitionRequest) -> Bool {
        deviceIdentifier == request.normalizedWholeDisk
            && deviceNode == "/dev/\(request.normalizedWholeDisk)"
            && plannedVolumeNames == request.volumeNames
            && executionToken == Self.makeExecutionToken(
                deviceIdentifier: deviceIdentifier,
                mediaIdentity: mediaIdentity,
                partitionMap: partitionMap,
                volumeNames: request.volumeNames
            )
    }

    private static func makeExecutionToken(
        deviceIdentifier: String,
        mediaIdentity: String,
        partitionMap: String,
        volumeNames: [String]
    ) -> String {
        let names = volumeNames.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
        let canonical = [
            "operation=partitionDisk-GPT-NTFSAccess-v1",
            "device=\(deviceIdentifier)",
            "media=\(mediaIdentity)",
            "map=\(partitionMap)",
            "names=\(names)"
        ].joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        let gib = Double(bytes) / 1_073_741_824
        if gib >= 1 {
            return String(format: "%.2f GiB (%llu bytes)", gib, bytes)
        }
        let mib = Double(bytes) / 1_048_576
        return String(format: "%.2f MiB (%llu bytes)", mib, bytes)
    }
}

public final class NTFSPartitioner {
    public typealias CommandRunner = (String, [String], [String: String], TimeInterval) throws -> ShellResult

    private let commandRunner: CommandRunner
    private let attachmentIdentityProvider: (String) -> String?

    public init(commandRunner: @escaping CommandRunner = Shell.run) {
        self.commandRunner = commandRunner
        self.attachmentIdentityProvider = { PhysicalDriveIdentity.attachmentIdentity(for: $0) }
    }

    init(
        commandRunner: @escaping CommandRunner,
        attachmentIdentityProvider: @escaping (String) -> String?
    ) {
        self.commandRunner = commandRunner
        self.attachmentIdentityProvider = attachmentIdentityProvider
    }

    @discardableResult
    public func partition(
        request: NTFSPartitionRequest,
        expectedSummary: NTFSPartitionDiskSummary,
        confirmation: String
    ) throws -> ShellResult {
        guard expectedSummary.isBound(to: request) else {
            throw AppError(message: "Refusing to partition because the confirmation token is not bound to this exact disk and partition request.")
        }
        guard confirmation == expectedSummary.confirmationPhrase else {
            throw AppError(message: "Refusing to partition without typed confirmation: \(expectedSummary.confirmationPhrase)")
        }
        let summary = try inspectWholeExternalWritableDisk(request)
        guard expectedSummary.hasSameIdentity(as: summary) else {
            throw AppError(message: "Refusing to partition because disk identity changed after the displayed dry-run.")
        }
        let finalSummary = try inspectWholeExternalWritableDisk(request)
        guard summary.hasSameIdentity(as: finalSummary) else {
            throw AppError(message: "Refusing to partition because disk identity changed between confirmation and execution.")
        }
        throw AppError(
            message: "Whole-disk NTFS partition execution is disabled: public diskutil partitioning accepts only a mutable /dev/disk path, not the open device descriptor verified by this dry-run. Use Disk Utility or another trusted partitioning tool, then format the resulting partitions with NTFS Access."
        )
    }

    public func dryRunSummary(request: NTFSPartitionRequest) throws -> NTFSPartitionDiskSummary {
        try inspectWholeExternalWritableDisk(request)
    }

    private func inspectWholeExternalWritableDisk(_ request: NTFSPartitionRequest) throws -> NTFSPartitionDiskSummary {
        let normalizedWholeDisk = request.normalizedWholeDisk
        let result = try commandRunner("/usr/sbin/diskutil", ["info", "-plist", "/dev/\(normalizedWholeDisk)"], [:], 15)
        guard result.status == 0 else {
            let detail = result.stderrTrimmed.isEmpty ? result.stdoutTrimmed : result.stderrTrimmed
            throw AppError(message: "Unable to inspect /dev/\(normalizedWholeDisk): \(detail)")
        }

        guard let data = result.stdout.data(using: .utf8),
              let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw AppError(message: "Unable to parse diskutil info for /dev/\(normalizedWholeDisk)")
        }

        try rejectInvalidNumericMetadata(
            plist,
            keys: ["TotalSize", "VolumeSize", "Size", "IOKitSize", "DeviceBlockSize", "BlockSize"]
        )
        guard let deviceIdentifier = stringValue(plist, key: "DeviceIdentifier"),
              deviceIdentifier == normalizedWholeDisk,
              let deviceNode = stringValue(plist, key: "DeviceNode"),
              deviceNode == "/dev/\(normalizedWholeDisk)" else {
            throw AppError(message: "diskutil info returned a mismatched device identity for /dev/\(normalizedWholeDisk).")
        }
        let isInternal = try consistentBoolValue(
            plist,
            keys: ["Internal", "OSInternal", "OSInternalMedia"]
        ) ?? true
        let readOnlyState = boolValue(plist, key: "MediaReadOnly")
        let writableState = boolValue(plist, key: "WritableMedia")
        if let readOnlyState, let writableState, readOnlyState == writableState {
            throw AppError(message: "diskutil reported conflicting writable media state for /dev/\(normalizedWholeDisk).")
        }
        guard let isWritable = writableState ?? readOnlyState.map({ !$0 }) else {
            throw AppError(message: "Unable to determine writable media state for /dev/\(normalizedWholeDisk).")
        }
        let isReadOnly = !isWritable
        guard let deviceBlockSize = try consistentNumericValue(
                plist,
                keys: ["DeviceBlockSize", "BlockSize"]
              ),
              deviceBlockSize > 0,
              let sizeBytes = try DevicePathResolver.physicalDeviceSize(
                from: plist,
                sectorSize: deviceBlockSize
              ),
              sizeBytes >= deviceBlockSize,
              sizeBytes.isMultiple(of: deviceBlockSize) else {
            throw AppError(message: "Unable to determine aligned disk geometry for /dev/\(normalizedWholeDisk).")
        }
        guard let attachmentIdentity = attachmentIdentityProvider(deviceIdentifier) else {
            throw AppError(message: "Unable to determine live media attachment identity for /dev/\(normalizedWholeDisk).")
        }
        guard let mediaIdentity = immutableMediaIdentity(
            from: plist,
            sizeBytes: sizeBytes,
            deviceBlockSize: deviceBlockSize,
            attachmentIdentity: attachmentIdentity
        ) else {
            throw AppError(message: "Unable to determine immutable media identity for /dev/\(normalizedWholeDisk).")
        }

        guard try consistentBoolValue(plist, keys: ["WholeDisk", "Whole"]) == true else {
            throw AppError(message: "/dev/\(normalizedWholeDisk) is not a whole disk.")
        }
        guard isInternal == false else {
            throw AppError(message: "Refusing to partition internal disk /dev/\(normalizedWholeDisk).")
        }
        guard isWritable else {
            throw AppError(message: "Refusing to partition read-only disk /dev/\(normalizedWholeDisk).")
        }

        let partitionMapResult = try commandRunner("/usr/sbin/diskutil", ["list", "-plist", "/dev/\(normalizedWholeDisk)"], [:], 15)
        guard partitionMapResult.status == 0 else {
            let detail = partitionMapResult.stderrTrimmed.isEmpty
                ? partitionMapResult.stdoutTrimmed
                : partitionMapResult.stderrTrimmed
            throw AppError(message: "Unable to list /dev/\(normalizedWholeDisk): \(detail)")
        }
        guard let listData = partitionMapResult.stdout.data(using: .utf8),
              let listPlist = try PropertyListSerialization.propertyList(from: listData, options: [], format: nil) as? [String: Any],
              let wholeDisks = listPlist["WholeDisks"] as? [String],
              wholeDisks == [normalizedWholeDisk],
              let diskEntries = listPlist["AllDisksAndPartitions"] as? [[String: Any]],
              diskEntries.count == 1,
              let diskEntry = diskEntries.first,
              stringValue(diskEntry, key: "DeviceIdentifier") == normalizedWholeDisk else {
            throw AppError(message: "Unable to parse diskutil list for /dev/\(normalizedWholeDisk).")
        }
        try rejectInvalidNumericMetadata(diskEntry, keys: ["Size"])
        guard try consistentNumericValue(diskEntry, keys: ["Size"]) == sizeBytes else {
            throw AppError(message: "The partition map size does not match /dev/\(normalizedWholeDisk).")
        }
        let partitionMap = try verifiedPartitionMapDescription(
            disk: diskEntry,
            wholeDisk: normalizedWholeDisk,
            parentSize: sizeBytes,
            parentBlockSize: deviceBlockSize,
            allDiskIdentifiers: listPlist["AllDisks"] as? [String]
        )

        return NTFSPartitionDiskSummary(
            deviceIdentifier: deviceIdentifier,
            deviceNode: deviceNode,
            mediaName: stringValue(plist, key: "MediaName"),
            sizeBytes: sizeBytes,
            deviceBlockSize: deviceBlockSize,
            protocolName: stringValue(plist, key: "BusProtocol") ?? stringValue(plist, key: "Protocol"),
            isInternal: isInternal,
            isRemovable: boolValue(plist, key: "Removable"),
            isEjectable: boolValue(plist, key: "Ejectable"),
            isReadOnly: isReadOnly,
            mediaIdentity: mediaIdentity,
            partitionMap: partitionMap,
            plannedVolumeNames: request.volumeNames,
            rawPlist: plist
        )
    }

    private func boolValue(_ dictionary: [String: Any], key: String) -> Bool? {
        if let value = dictionary[key] as? Bool {
            return value
        }
        if let value = dictionary[key] as? NSNumber {
            return value.boolValue
        }
        return nil
    }

    private func consistentBoolValue(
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

    private func stringValue(_ dictionary: [String: Any], key: String) -> String? {
        guard let value = dictionary[key] as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func immutableMediaIdentity(
        from plist: [String: Any],
        sizeBytes: UInt64,
        deviceBlockSize: UInt64,
        attachmentIdentity: String
    ) -> String? {
        guard let deviceIdentifier = stringValue(plist, key: "DeviceIdentifier") else {
            return nil
        }
        let physicalIdentity = PhysicalDriveIdentity.resolve(
            bsdName: deviceIdentifier,
            metadata: plist
        )
        let uuidComponents = ["MediaUUID", "DiskUUID"].compactMap { key in
            stringValue(plist, key: key).map { "\(key)=\($0.uppercased())" }
        }
        let components = uuidComponents + [
            "attachment=\(attachmentIdentity)",
            physicalIdentity.map { "physical=\($0)" },
            "sizeBytes=\(sizeBytes)",
            "deviceBlockSize=\(deviceBlockSize)"
        ].compactMap { $0 }
        let canonical = components.sorted().joined(separator: "\u{1f}")
        let digest = SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "media-identity-\(digest)"
    }

    private func verifiedPartitionMapDescription(
        disk: [String: Any],
        wholeDisk: String,
        parentSize: UInt64,
        parentBlockSize: UInt64,
        allDiskIdentifiers: [String]?
    ) throws -> String {
        let partitions = disk["Partitions"] as? [[String: Any]] ?? []
        let partitionPattern = "^\(NSRegularExpression.escapedPattern(for: wholeDisk))s[0-9]+$"
        let listedIdentifiers = partitions.compactMap { stringValue($0, key: "DeviceIdentifier") }
        guard listedIdentifiers.count == partitions.count,
              Set(listedIdentifiers).count == listedIdentifiers.count,
              listedIdentifiers.allSatisfy({
                  $0.range(of: partitionPattern, options: .regularExpression) != nil
              }),
              let allDiskIdentifiers,
              Set(allDiskIdentifiers) == Set([wholeDisk] + listedIdentifiers) else {
            throw AppError(message: "The scoped partition map contains ambiguous or invalid disk membership.")
        }

        var verifiedPartitions: [(offset: UInt64, end: UInt64, line: String)] = []
        for (entry, identifier) in zip(partitions, listedIdentifiers) {
            try rejectInvalidNumericMetadata(
                entry,
                keys: ["Size", "PartitionMapPartitionOffset", "Offset"]
            )
            guard let listedSize = try consistentNumericValue(entry, keys: ["Size"]),
                  listedSize > 0,
                  listedSize.isMultiple(of: parentBlockSize) else {
                throw AppError(message: "Invalid partition size in the map for /dev/\(identifier).")
            }

            let infoResult = try commandRunner(
                "/usr/sbin/diskutil",
                ["info", "-plist", "/dev/\(identifier)"],
                [:],
                15
            )
            guard infoResult.status == 0 else {
                let detail = infoResult.stderrTrimmed.isEmpty
                    ? infoResult.stdoutTrimmed
                    : infoResult.stderrTrimmed
                throw AppError(message: "Unable to inspect /dev/\(identifier): \(detail)")
            }
            guard let data = infoResult.stdout.data(using: .utf8),
                  let info = try PropertyListSerialization.propertyList(
                    from: data,
                    options: [],
                    format: nil
                  ) as? [String: Any],
                  stringValue(info, key: "DeviceIdentifier") == identifier,
                  stringValue(info, key: "DeviceNode") == "/dev/\(identifier)",
                  stringValue(info, key: "ParentWholeDisk") == wholeDisk else {
                throw AppError(message: "Unable to verify partition ancestry for /dev/\(identifier).")
            }
            try rejectInvalidNumericMetadata(
                info,
                keys: [
                    "Size", "TotalSize", "IOKitSize", "DeviceBlockSize", "BlockSize",
                    "VolumeSize",
                    "PartitionMapPartitionOffset", "Offset"
                ]
            )
            guard try consistentBoolValue(info, keys: ["WholeDisk", "Whole"]) == false,
                  try consistentBoolValue(info, keys: ["Internal", "OSInternal", "OSInternalMedia"]) == false,
                  let partitionWritable = try writableMediaState(info),
                  partitionWritable,
                  try DevicePathResolver.physicalDeviceSize(
                    from: info,
                    sectorSize: parentBlockSize
                  ) == listedSize,
                  try consistentNumericValue(info, keys: ["DeviceBlockSize", "BlockSize"]) == parentBlockSize,
                  let offset = try consistentNumericValue(
                    info,
                    keys: ["PartitionMapPartitionOffset", "Offset"]
                  ),
                  offset > 0,
                  offset.isMultiple(of: parentBlockSize) else {
                throw AppError(message: "Unable to verify partition ancestry and geometry for /dev/\(identifier).")
            }

            if let listedOffset = try consistentNumericValue(
                entry,
                keys: ["PartitionMapPartitionOffset", "Offset"]
            ), listedOffset != offset {
                throw AppError(message: "Partition offset mismatch for /dev/\(identifier).")
            }

            let (end, overflow) = offset.addingReportingOverflow(listedSize)
            guard !overflow, end <= parentSize else {
                throw AppError(message: "Partition /dev/\(identifier) exceeds the parent disk bounds.")
            }

            var details = [
                stringValue(entry, key: "Content") ?? "unknown",
                "\(listedSize) bytes",
                "offset=\(offset)"
            ]
            for key in ["DiskUUID", "VolumeUUID", "MediaUUID"] {
                let listedUUID = stringValue(entry, key: key)?.uppercased()
                let infoUUID = stringValue(info, key: key)?.uppercased()
                if let listedUUID, let infoUUID, listedUUID != infoUUID {
                    throw AppError(message: "Partition \(key) mismatch for /dev/\(identifier).")
                }
                details.append("\(key)=\(infoUUID ?? listedUUID ?? "missing")")
            }
            verifiedPartitions.append((
                offset: offset,
                end: end,
                line: "/dev/\(identifier): \(details.joined(separator: ", "))"
            ))
        }

        let sorted = verifiedPartitions.sorted { $0.offset < $1.offset }
        for pair in zip(sorted, sorted.dropFirst()) where pair.0.end > pair.1.offset {
            throw AppError(message: "The current partition map contains overlapping partitions.")
        }

        let wholeContent = stringValue(disk, key: "Content") ?? "unknown"
        let wholeLine = "/dev/\(wholeDisk): \(wholeContent), \(parentSize) bytes, blockSize=\(parentBlockSize)"
        return ([wholeLine] + sorted.map(\.line)).joined(separator: "\n")
    }

    private func writableMediaState(_ dictionary: [String: Any]) throws -> Bool? {
        let readOnly = boolValue(dictionary, key: "MediaReadOnly")
        let writable = boolValue(dictionary, key: "WritableMedia")
        if let readOnly, let writable, readOnly == writable {
            throw AppError(message: "diskutil reported conflicting writable media state.")
        }
        return writable ?? readOnly.map { !$0 }
    }

    private func consistentNumericValue(
        _ dictionary: [String: Any],
        keys: [String]
    ) throws -> UInt64? {
        let values = try keys.compactMap { key -> (String, UInt64)? in
            guard let rawValue = dictionary[key] else {
                return nil
            }
            guard let number = rawValue as? NSNumber,
                  let value = UInt64(number.stringValue) else {
                throw AppError(message: "Invalid negative or non-numeric disk geometry: \(key)")
            }
            return (key, value)
        }
        guard let first = values.first else {
            return nil
        }
        guard values.dropFirst().allSatisfy({ $0.1 == first.1 }) else {
            throw AppError(message: "Conflicting disk geometry: \(keys.joined(separator: ", "))")
        }
        return first.1
    }

    private func rejectInvalidNumericMetadata(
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
}
