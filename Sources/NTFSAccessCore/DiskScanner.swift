import Darwin
import Foundation

public struct MountedFilesystemObservation: Equatable, Sendable {
    public let fingerprint: MountedFilesystemFingerprint?
    public let source: String?
    public let isWritable: Bool?

    public init(
        fingerprint: MountedFilesystemFingerprint?,
        source: String?,
        isWritable: Bool? = nil
    ) {
        self.fingerprint = fingerprint
        self.source = source
        self.isWritable = isWritable
    }
}

public protocol DiskScanning {
    func listNTFSVolumes(externalOnly: Bool) throws -> [DiskVolume]
    func info(for deviceIdentifier: String) throws -> DiskVolume
    func deviceNoLongerPresent(_ error: Error) -> Bool
    func invalidateInventoryCache()
    func mountedObservation(at mountPoint: String) -> MountedFilesystemObservation
    func mountedSource(at mountPoint: String) -> String?
    func mountedFingerprint(at mountPoint: String) -> MountedFilesystemFingerprint?
    func stillListsMount(_ fingerprint: MountedFilesystemFingerprint) -> Bool
}

public extension DiskScanning {
    func stillListsMount(_ fingerprint: MountedFilesystemFingerprint) -> Bool { false }

    func invalidateInventoryCache() {}

    func deviceNoLongerPresent(_ error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("could not find disk")
            || message.contains("no such disk")
            || message.contains("no such device")
            || message.contains("does not exist")
    }

    func mountedObservation(at mountPoint: String) -> MountedFilesystemObservation {
        let fingerprint = mountedFingerprint(at: mountPoint)
        return MountedFilesystemObservation(
            fingerprint: fingerprint,
            source: fingerprint?.source ?? mountedSource(at: mountPoint)
        )
    }

    func mountedSource(at mountPoint: String) -> String? {
        mountedFingerprint(at: mountPoint)?.source
    }

    func mountedFingerprint(at mountPoint: String) -> MountedFilesystemFingerprint? {
        var statBuffer = statfs()
        guard statfs(mountPoint, &statBuffer) == 0,
              let fingerprint = try? MountedFilesystemFingerprint(stat: statBuffer),
              fingerprint.target == (mountPoint as NSString).standardizingPath else {
            return nil
        }
        return fingerprint
    }
}

private final class PhysicalDriveIdentityCache {
    private let resolver: (String, [String: Any]) -> String?
    private var successfulIdentities: [String: String] = [:]

    init(resolver: @escaping (String, [String: Any]) -> String?) {
        self.resolver = resolver
    }

    func resolve(_ rawWholeDisk: String, metadata: [String: Any]) -> String? {
        let wholeDisk = rawWholeDisk.hasPrefix("/dev/")
            ? String(rawWholeDisk.dropFirst("/dev/".count))
            : rawWholeDisk
        if let cached = successfulIdentities[wholeDisk] {
            return cached
        }

        guard let identity = resolver(wholeDisk, metadata) else {
            return nil
        }
        successfulIdentities[wholeDisk] = identity
        return identity
    }

    func reset() {
        successfulIdentities.removeAll(keepingCapacity: true)
    }
}

public final class DiskScanner: DiskScanning {
    static let defaultInventoryCacheTTL: TimeInterval = 30
    static let defaultDeviceNodeScanTimeout: TimeInterval = 30

    typealias MountedState = (isMounted: Bool, isWritable: Bool)

    private let diskutilPlistRunner: ([String], String, TimeInterval) throws -> [String: Any]
    private let physicalDriveIdentityResolver: (String, [String: Any]) -> String?
    private let mountedVolumeNameResolver: (String) -> String?
    private let ntfsLabelReader: (DiskVolume) -> String?
    private let mountedStateResolver: (String, String) -> MountedState?
    private let deviceNodePresenceResolver: (String) -> Bool
    private let inventoryCacheTTL: TimeInterval
    private let now: () -> Date
    private let inventoryCacheLock = NSLock()
    private var inventoryCache: [Bool: CachedInventory] = [:]
    private var inventoryGeneration: UInt64 = 0
    private struct SupersededInventory: LocalizedError {
        var errorDescription: String? { "Disk inventory changed during scan" }
    }
    private var parentWholeDiskNameCache: [String: CachedParentWholeDiskName] = [:]
    private var mountedInfoCache: [String: CachedMountedInfo] = [:]
    private var mountedVolumeNameCache: [String: CachedMountedVolumeName] = [:]
    private var ntfsLabelCache: [String: CachedNTFSLabel] = [:]

    public convenience init() {
        self.init(
            diskutilPlistRunner: Self.defaultDiskutilPlist,
            ntfsLabelPath: DependencyChecker.resolveNTFSLabelPath(),
            ntfsLabelDeviceBinder: { volume, access in
                try DevicePathResolver.openStableMountTarget(
                    for: volume,
                    access: access
                )
            },
            ntfsLabelCommandRunner: { executable, arguments, environment, timeout, descriptors, policy in
                try Shell.run(
                    executable,
                    arguments,
                    environment: environment,
                    timeout: timeout,
                    inheritedFileDescriptors: descriptors,
                    launchPolicy: policy
                )
            }
        )
    }

    init(
        diskutilPlistRunner: @escaping ([String], String, TimeInterval) throws -> [String: Any],
        physicalDriveIdentityResolver: @escaping (String, [String: Any]) -> String? = PhysicalDriveIdentity.resolve,
        mountedVolumeNameResolver: @escaping (String) -> String? = DiskScanner.defaultMountedVolumeName,
        ntfsLabelReader: @escaping (DiskVolume) -> String? = { _ in nil },
        inventoryCacheTTL: TimeInterval = DiskScanner.defaultInventoryCacheTTL,
        now: @escaping () -> Date = Date.init,
        mountedStateResolver: @escaping (String, String) -> MountedState? = DiskScanner.defaultMountedState,
        deviceNodePresenceResolver: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.diskutilPlistRunner = diskutilPlistRunner
        self.physicalDriveIdentityResolver = physicalDriveIdentityResolver
        self.mountedVolumeNameResolver = mountedVolumeNameResolver
        self.ntfsLabelReader = ntfsLabelReader
        self.mountedStateResolver = mountedStateResolver
        self.deviceNodePresenceResolver = deviceNodePresenceResolver
        self.inventoryCacheTTL = max(0, inventoryCacheTTL)
        self.now = now
    }

    convenience init(
        diskutilPlistRunner: @escaping ([String], String, TimeInterval) throws -> [String: Any],
        ntfsLabelPath: String?,
        ntfsLabelDeviceBinder: @escaping MountDeviceBinder,
        ntfsLabelCommandRunner: @escaping BoundShellCommandRunner,
        inventoryCacheTTL: TimeInterval = DiskScanner.defaultInventoryCacheTTL,
        now: @escaping () -> Date = Date.init,
        mountedStateResolver: @escaping (String, String) -> MountedState? = DiskScanner.defaultMountedState,
        deviceNodePresenceResolver: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.init(diskutilPlistRunner: diskutilPlistRunner, ntfsLabelReader: { volume in
            guard let ntfsLabelPath else {
                Log.warning("On-disk NTFS label lookup is unavailable for \(volume.deviceIdentifier): ntfslabel was not found")
                return nil
            }

            do {
                let boundDevice = try ntfsLabelDeviceBinder(volume, .readOnly)
                let result = try ntfsLabelCommandRunner(
                    ntfsLabelPath,
                    ["--no-action", "--force", boundDevice.inheritedPath],
                    [:],
                    8,
                    [boundDevice.inheritedFileDescriptor],
                    .terminateSurvivingProcessGroup
                )
                guard result.status == 0 else {
                    let detail = result.stderrTrimmed.isEmpty ? "no diagnostic" : result.stderrTrimmed
                    Log.warning("On-disk NTFS label lookup failed for \(volume.deviceIdentifier) with status \(result.status): \(detail)")
                    return nil
                }
                return result.stdoutTrimmed
            } catch {
                Log.warning("On-disk NTFS label lookup failed for \(volume.deviceIdentifier): \(error.localizedDescription)")
                return nil
            }
        }, inventoryCacheTTL: inventoryCacheTTL, now: now, mountedStateResolver: mountedStateResolver,
        deviceNodePresenceResolver: deviceNodePresenceResolver)
    }

    private static func defaultMountedVolumeName(_ mountPoint: String) -> String? {
        try? URL(fileURLWithPath: mountPoint)
            .resourceValues(forKeys: [.volumeNameKey])
            .volumeName
    }

    // Display fallback only. Never wait for a busy filesystem to refresh its
    // statistics or use the cached table to authorize a filesystem mutation.
    public func stillListsMount(_ fingerprint: MountedFilesystemFingerprint) -> Bool {
        guard fingerprint.source.hasPrefix("/dev/"), deviceNodePresenceResolver(fingerprint.source) else {
            return false
        }
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0, count <= 4096 else { return false }
        var entries = Array(repeating: statfs(), count: Int(count) + 1)
        let bytes = Int32(entries.count * MemoryLayout<statfs>.stride)
        let actual = entries.withUnsafeMutableBufferPointer {
            getfsstat($0.baseAddress, bytes, MNT_NOWAIT)
        }
        guard actual > 0, actual < entries.count else { return false }
        var found = false
        for entry in entries.prefix(Int(actual)) {
            guard let row = try? MountedFilesystemFingerprint(stat: entry),
                  row.target == fingerprint.target else { continue }
            guard !found, row == fingerprint, entry.f_flags & UInt32(MNT_RDONLY) == 0 else { return false }
            found = true
        }
        return found
    }

    public func mountedObservation(at mountPoint: String) -> MountedFilesystemObservation {
        var statBuffer = statfs()
        guard statfs(mountPoint, &statBuffer) == 0,
              let fingerprint = try? MountedFilesystemFingerprint(stat: statBuffer),
              fingerprint.target == (mountPoint as NSString).standardizingPath else {
            return MountedFilesystemObservation(fingerprint: nil, source: nil)
        }

        return MountedFilesystemObservation(
            fingerprint: fingerprint,
            source: fingerprint.source,
            isWritable: (statBuffer.f_flags & UInt32(MNT_RDONLY)) == 0
        )
    }

    public func mountedFingerprint(at mountPoint: String) -> MountedFilesystemFingerprint? {
        mountedObservation(at: mountPoint).fingerprint
    }

    public func mountedSource(at mountPoint: String) -> String? {
        mountedObservation(at: mountPoint).source
    }

    static func defaultMountedState(_ mountPoint: String, deviceIdentifier: String) -> MountedState? {
        var statBuffer = statfs()
        guard statfs(mountPoint, &statBuffer) == 0,
              let fingerprint = try? MountedFilesystemFingerprint(stat: statBuffer),
              fingerprint.target == (mountPoint as NSString).standardizingPath else {
            return nil
        }

        let normalizedIdentifier = deviceIdentifier.hasPrefix("/dev/")
            ? String(deviceIdentifier.dropFirst("/dev/".count))
            : deviceIdentifier
        guard fingerprint.source == "/dev/\(normalizedIdentifier)"
                || fingerprint.source == "/dev/r\(normalizedIdentifier)" else {
            return nil
        }

        let filesystem = fingerprint.filesystemType.lowercased()
        guard filesystem.contains("fuse") || filesystem.contains("ntfs") else {
            return nil
        }

        return (
            isMounted: true,
            isWritable: (statBuffer.f_flags & UInt32(MNT_RDONLY)) == 0
        )
    }

    public func invalidateInventoryCache() {
        inventoryCacheLock.lock()
        inventoryGeneration &+= 1
        inventoryCache.removeAll(keepingCapacity: true)
        parentWholeDiskNameCache.removeAll(keepingCapacity: true)
        mountedInfoCache.removeAll(keepingCapacity: true)
        mountedVolumeNameCache.removeAll(keepingCapacity: true)
        ntfsLabelCache.removeAll(keepingCapacity: true)
        inventoryCacheLock.unlock()
    }

    public func listNTFSVolumes(externalOnly: Bool) throws -> [DiskVolume] {
        let scanPhysicalDriveIdentityCache = PhysicalDriveIdentityCache(
            resolver: physicalDriveIdentityResolver
        )
        let scanPhysicalDriveIdentityResolver: (String, [String: Any]) -> String? = { wholeDisk, metadata in
            scanPhysicalDriveIdentityCache.resolve(wholeDisk, metadata: metadata)
        }
        var inventory: DiskInventory
        let fromCache: Bool
        do {
            (inventory, fromCache) = try diskutilListPlist(externalOnly: externalOnly)
        } catch let superseded as SupersededInventory {
            // The disk event already requested a fresh scan. Do not probe every /dev node.
            throw superseded
        } catch {
            Log.warning("Global diskutil list failed; falling back to direct /dev partition scan: \(error.localizedDescription)")
            return try fallbackVolumesOnListFailure(externalOnly: externalOnly, originalError: error)
        }
        var mountedStateCache: [MountedStateCacheKey: MountedStateSnapshot] = [:]
        var unavailableMountedStateKeys: Set<MountedStateCacheKey> = []
        func mountedState(for mountPoint: String, deviceIdentifier: String) -> MountedState? {
            let key = MountedStateCacheKey(
                mountPoint: mountPoint,
                deviceIdentifier: deviceIdentifier
            )
            if let cached = mountedStateCache[key] {
                return cached.value
            }
            guard !unavailableMountedStateKeys.contains(key) else {
                return nil
            }
            guard let state = mountedStateResolver(mountPoint, deviceIdentifier) else {
                unavailableMountedStateKeys.insert(key)
                return nil
            }
            mountedStateCache[key] = MountedStateSnapshot(state)
            return state
        }

        var namesByWholeDisk: [String: String] = [:]
        var queriedWholeDisks = Set<String>()
        func cachedWholeDiskName(_ wholeDisk: String?) -> String? {
            guard let wholeDisk, !wholeDisk.isEmpty else {
                return nil
            }
            guard !queriedWholeDisks.contains(wholeDisk) else {
                return namesByWholeDisk[wholeDisk]
            }
            queriedWholeDisks.insert(wholeDisk)

            if inventoryCacheTTL > 0 {
                inventoryCacheLock.lock()
                let cached = parentWholeDiskNameCache[wholeDisk]
                inventoryCacheLock.unlock()
                if let cached,
                   now().timeIntervalSince(cached.createdAt) < inventoryCacheTTL {
                    if let name = cached.name {
                        namesByWholeDisk[wholeDisk] = name
                    }
                    return cached.name
                }
            }

            let name = (try? info(
                for: wholeDisk,
                physicalDriveIdentityResolver: scanPhysicalDriveIdentityResolver
            ).parentWholeDiskName)
                .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let normalizedName = name?.isEmpty == false ? name : nil
            if inventoryCacheTTL > 0 {
                inventoryCacheLock.lock()
                parentWholeDiskNameCache[wholeDisk] = CachedParentWholeDiskName(
                    name: normalizedName,
                    createdAt: now()
                )
                inventoryCacheLock.unlock()
            }
            guard let normalizedName else {
                return nil
            }
            namesByWholeDisk[wholeDisk] = normalizedName
            return normalizedName
        }

        func inventoryVolumes(_ inventory: DiskInventory) -> [DiskVolume] {
            parseDiskListVolumes(
                inventory.plist,
                authoritativeExternalScope: externalOnly && inventory.authoritativeExternalScope,
                physicalDriveIdentityResolver: scanPhysicalDriveIdentityResolver
            ).enrichingWholeDiskNames { cachedWholeDiskName($0) }
        }

        var fallbackVolumes = inventoryVolumes(inventory)
        var absent = Set<String>()
        if fromCache {
            fallbackVolumes = fallbackVolumes.filter { volume in
                guard !volume.isMounted else {
                    return true
                }
                let present = deviceNodePresenceResolver(volume.deviceNode)
                if !present {
                    absent.insert(volume.deviceIdentifier)
                    Log.info("Dropping cached NTFS volume \(volume.deviceIdentifier); its device node is no longer present")
                }
                return present
            }
            if let refreshed = refreshedCachedMountStates(
                fallbackVolumes,
                mountedStateResolver: mountedState
            ) {
                fallbackVolumes = refreshed
            } else {
                invalidateInventoryCache()
                absent.removeAll()
                scanPhysicalDriveIdentityCache.reset()
                mountedStateCache.removeAll(keepingCapacity: true)
                unavailableMountedStateKeys.removeAll(keepingCapacity: true)
                inventory = try diskutilListPlist(externalOnly: externalOnly, bypassCache: true).inventory
                fallbackVolumes = inventoryVolumes(inventory)
            }
        }
        var fallbackByIdentifier: [String: DiskVolume] = [:]
        for volume in fallbackVolumes {
            guard fallbackByIdentifier.updateValue(volume, forKey: volume.deviceIdentifier) == nil else {
                invalidateInventoryCache()
                throw AppError(message: "Ambiguous disk inventory for \(volume.deviceIdentifier)")
            }
        }
        let identifiers = allPartitionIdentifiers(
            in: inventory,
            lookup: partitionIdentifiers(forWholeDisk:)
        ).filter { identifier in
            guard !absent.contains(identifier) else { return false }
            guard externalOnly, let fallbackVolume = fallbackByIdentifier[identifier] else {
                return true
            }
            return fallbackVolume.isExternal
        }
        var volumes: [DiskVolume] = []
        var seen = Set<String>()

        for fallbackVolume in fallbackVolumes {
            if externalOnly && !fallbackVolume.isExternal {
                continue
            }
            let baseVolume: DiskVolume
            if canTrustInventoryVolume(fallbackVolume) {
                baseVolume = fallbackVolume
            } else {
                baseVolume = resolvedPartitionInfo(
                    for: fallbackVolume.deviceIdentifier,
                    snapshots: inventory.snapshots,
                    mountedStateResolver: mountedState,
                    physicalDriveIdentityResolver: scanPhysicalDriveIdentityResolver
                ) ?? fallbackVolume
            }
            let volume = baseVolume
                .mergingPhysicalDriveMetadata(from: fallbackVolume)
                .mergingPhysicalDriveMetadata(
                    parentWholeDisk: baseVolume.parentWholeDisk ?? fallbackVolume.parentWholeDisk,
                    parentWholeDiskName: baseVolume.parentWholeDiskName
                        ?? fallbackVolume.parentWholeDiskName
                        ?? cachedWholeDiskName(baseVolume.parentWholeDisk ?? fallbackVolume.parentWholeDisk)
                )
            guard volume.isNTFS else {
                continue
            }
            if externalOnly && !volume.isExternal {
                continue
            }
            volumes.append(volume)
            seen.insert(volume.deviceIdentifier)
        }

        for identifier in identifiers where !seen.contains(identifier) {
            guard let baseVolume = resolvedPartitionInfo(
                for: identifier,
                snapshots: inventory.snapshots,
                mountedStateResolver: mountedState,
                physicalDriveIdentityResolver: scanPhysicalDriveIdentityResolver
            ), baseVolume.isNTFS else {
                continue
            }
            let volume = baseVolume.mergingPhysicalDriveMetadata(
                parentWholeDisk: baseVolume.parentWholeDisk,
                parentWholeDiskName: baseVolume.parentWholeDiskName ?? cachedWholeDiskName(baseVolume.parentWholeDisk),
                fallbackIsInternal: externalOnly && inventory.authoritativeExternalScope ? false : nil
            )
            if externalOnly && !volume.isExternal {
                continue
            }
            volumes.append(volume)
        }

        return volumes.sorted { $0.deviceIdentifier < $1.deviceIdentifier }
    }

    private func fallbackVolumesOnListFailure(externalOnly: Bool, originalError: Error) throws -> [DiskVolume] {
        do {
            let fallbackVolumes = try listNTFSVolumesFromDeviceNodes(externalOnly: externalOnly)
            if !fallbackVolumes.isEmpty {
                Log.warning("Returning \(fallbackVolumes.count) NTFS volume(s) from direct /dev partition scan after global diskutil list failure")
                return fallbackVolumes
            }
        } catch let fallbackError {
            Log.warning("Direct /dev partition scan also failed: \(fallbackError.localizedDescription)")
        }

        throw originalError
    }

    func listNTFSVolumesFromDeviceNodes(externalOnly: Bool) throws -> [DiskVolume] {
        try listNTFSVolumesFromDeviceNodes(
            externalOnly: externalOnly,
            deviceDirectoryEntries: nil,
            scanTimeout: Self.defaultDeviceNodeScanTimeout
        )
    }

    func listNTFSVolumesFromDeviceNodes(
        externalOnly: Bool,
        deviceDirectoryEntries: [String]?,
        scanTimeout: TimeInterval
    ) throws -> [DiskVolume] {
        let entries: [String]
        if let deviceDirectoryEntries {
            entries = deviceDirectoryEntries
        } else {
            entries = try FileManager.default.contentsOfDirectory(atPath: "/dev")
        }
        let identifiers = partitionIdentifiers(fromDevDirectoryEntries: entries)
        let scanPhysicalDriveIdentityCache = PhysicalDriveIdentityCache(
            resolver: physicalDriveIdentityResolver
        )
        let scanPhysicalDriveIdentityResolver: (String, [String: Any]) -> String? = { wholeDisk, metadata in
            scanPhysicalDriveIdentityCache.resolve(wholeDisk, metadata: metadata)
        }
        var volumes: [DiskVolume] = []
        var seen = Set<String>()
        let scanDeadline = DispatchTime.now().uptimeNanoseconds
            + UInt64(max(0, scanTimeout) * 1_000_000_000)

        for identifier in identifiers where !seen.contains(identifier) {
            guard DispatchTime.now().uptimeNanoseconds < scanDeadline else {
                Log.warning(
                    "Stopping direct /dev partition scan after its aggregate \(scanTimeout)s deadline"
                )
                break
            }

            let volume: DiskVolume
            do {
                volume = try info(
                    for: identifier,
                    physicalDriveIdentityResolver: scanPhysicalDriveIdentityResolver
                )
            } catch {
                if Self.isDiskutilTimeout(error) {
                    Log.warning(
                        "diskutil info timed out for \(identifier); continuing direct /dev scan until its aggregate deadline"
                    )
                }
                continue
            }

            guard volume.isNTFS else {
                continue
            }
            if externalOnly && !volume.isExternal {
                continue
            }
            volumes.append(volume)
            seen.insert(volume.deviceIdentifier)
        }

        return volumes.sorted { $0.deviceIdentifier < $1.deviceIdentifier }
    }

    func partitionIdentifiers(fromDevDirectoryEntries entries: [String]) -> [String] {
        partitionIdentifiers(fromDiskListIdentifiers: entries)
    }

    func partitionIdentifiers(fromDiskListIdentifiers identifiers: some Sequence<String>) -> [String] {
        identifiers
            .filter(isPartitionIdentifier)
            .sorted()
    }

    func isPartitionIdentifier(_ identifier: String) -> Bool {
        // /dev contains many unrelated names. Parse disk<digits>s<digits>
        // directly without an ICU search or an integer-size limit.
        let bytes = identifier.utf8
        guard bytes.starts(with: "disk".utf8) else { return false }
        var separator = false
        var digit = false
        for byte in bytes.dropFirst(4) {
            if byte >= 48 && byte <= 57 {
                digit = true
            } else if byte == UInt8(ascii: "s"), !separator, digit {
                separator = true
                digit = false
            } else {
                return false
            }
        }
        return separator && digit
    }

    public func info(for deviceIdentifier: String) throws -> DiskVolume {
        try info(
            for: deviceIdentifier,
            physicalDriveIdentityResolver: physicalDriveIdentityResolver
        )
    }

    // A label is presentation data. The registered mount check only needs
    // fresh identity and mount state if durable identifiers are available.
    func attachmentInfo(for deviceIdentifier: String) throws -> DiskVolume {
        try info(for: deviceIdentifier, physicalDriveIdentityResolver: physicalDriveIdentityResolver,
                 identityOnly: true)
    }

    private func info(
        for deviceIdentifier: String,
        physicalDriveIdentityResolver identityResolver: (String, [String: Any]) -> String?,
        identityOnly: Bool = false
    ) throws -> DiskVolume {
        let normalized = normalizeDeviceIdentifier(deviceIdentifier)
        guard normalized.range(
            of: #"^disk[0-9]+(?:s[0-9]+)?$"#,
            options: .regularExpression
        ) != nil else {
            throw AppError(message: "Invalid disk identifier: \(deviceIdentifier)")
        }
        let plist = try diskutilPlist(
            arguments: ["info", "-plist", "/dev/\(normalized)"],
            description: "diskutil info for \(normalized)",
            timeout: 12
        )
        if let errorMessage = stringValue(plist, key: "ErrorMessage") {
            throw AppError(message: errorMessage)
        }
        guard !plist.isEmpty else {
            throw AppError(message: "Unable to parse diskutil info for \(normalized)")
        }
        guard stringValue(plist, key: "DeviceIdentifier") == normalized,
              stringValue(plist, key: "DeviceNode") == "/dev/\(normalized)" else {
            throw AppError(message: "diskutil info returned a mismatched device identity for \(normalized)")
        }
        let parsedVolume = parseDiskVolume(
            plist,
            fallbackIdentifier: normalized,
            physicalDriveIdentityResolver: identityResolver
        )
        if identityOnly && parsedVolume.hasDurableIdentity { return parsedVolume }
        let labelResolution = resolvingNTFSLabelIfNeeded(
            parsedVolume,
            diskutilProvidedVolumeName: stringValue(plist, key: "VolumeName") != nil
        )
        guard labelResolution.attemptedLookup else {
            return labelResolution.volume
        }

        let refreshedPlist = try diskutilPlist(
            arguments: ["info", "-plist", "/dev/\(normalized)"],
            description: "post-label diskutil info for \(normalized)",
            timeout: 12
        )
        guard stringValue(refreshedPlist, key: "DeviceIdentifier") == normalized,
              stringValue(refreshedPlist, key: "DeviceNode") == "/dev/\(normalized)" else {
            throw AppError(message: "diskutil info returned a mismatched device identity for \(normalized) after label lookup")
        }
        let refreshedVolume = parseDiskVolume(
            refreshedPlist,
            fallbackIdentifier: normalized,
            physicalDriveIdentityResolver: identityResolver
        )
        let identityMatches = parsedVolume.hasDurableIdentity
            ? parsedVolume.matchesDurableIdentity(of: refreshedVolume)
            : parsedVolume.intrinsicStableIdentity == refreshedVolume.intrinsicStableIdentity
        guard identityMatches else {
            throw AppError(message: "The disk identity changed during NTFS label lookup for \(normalized)")
        }
        guard refreshedVolume.isNTFS, !refreshedVolume.isMounted else {
            Log.warning("Discarding on-disk NTFS label for \(normalized): filesystem or mount state changed during lookup")
            return refreshedVolume
        }
        return labelResolution.volume
    }

    private func resolvingNTFSLabelIfNeeded(
        _ volume: DiskVolume,
        diskutilProvidedVolumeName: Bool
    ) -> (volume: DiskVolume, attemptedLookup: Bool) {
        guard volume.isNTFS,
              !volume.isMounted,
              !diskutilProvidedVolumeName else {
            return (volume, false)
        }

        if let cached = cachedNTFSLabel(for: volume) {
            guard let label = cached.label else {
                return (volume, false)
            }
            return (volumeApplyingNTFSLabel(label, to: volume), false)
        }

        let label = ntfsLabelReader(volume).flatMap(Self.normalizedVolumeName)
        rememberNTFSLabel(label, for: volume)
        guard let label else {
            return (volume, true)
        }

        return (volumeApplyingNTFSLabel(label, to: volume), true)
    }

    private func volumeApplyingNTFSLabel(_ label: String, to volume: DiskVolume) -> DiskVolume {
        DiskVolume(
            deviceIdentifier: volume.deviceIdentifier,
            deviceNode: volume.deviceNode,
            stableIdentity: volume.stableIdentity,
            volumeUUID: volume.volumeUUID,
            diskUUID: volume.diskUUID,
            mediaUUID: volume.mediaUUID,
            physicalDriveIdentity: volume.physicalDriveIdentity,
            parentWholeDisk: volume.parentWholeDisk,
            parentWholeDiskName: volume.parentWholeDiskName,
            partitionMapPartitionOffset: volume.partitionMapPartitionOffset,
            size: volume.size,
            volumeName: label,
            mediaName: volume.mediaName == volume.deviceIdentifier ? label : volume.mediaName,
            filesystemType: volume.filesystemType,
            filesystemName: volume.filesystemName,
            mountPoint: volume.mountPoint,
            isMounted: volume.isMounted,
            isWritable: volume.isWritable,
            hasAuthoritativeMountState: volume.hasAuthoritativeMountState,
            isInternal: volume.isInternal
        )
    }

    private func cachedNTFSLabel(for volume: DiskVolume) -> CachedNTFSLabel? {
        guard inventoryCacheTTL > 0, volume.hasDurableIdentity else {
            return nil
        }

        let key = ntfsLabelCacheKey(for: volume)
        inventoryCacheLock.lock()
        let cached = ntfsLabelCache[key]
        inventoryCacheLock.unlock()
        guard let cached else {
            return nil
        }
        guard now().timeIntervalSince(cached.createdAt) < inventoryCacheTTL else {
            inventoryCacheLock.lock()
            ntfsLabelCache.removeValue(forKey: key)
            inventoryCacheLock.unlock()
            return nil
        }
        return cached
    }

    private func rememberNTFSLabel(_ label: String?, for volume: DiskVolume) {
        guard inventoryCacheTTL > 0, volume.hasDurableIdentity else {
            return
        }

        let key = ntfsLabelCacheKey(for: volume)
        inventoryCacheLock.lock()
        ntfsLabelCache[key] = CachedNTFSLabel(label: label, createdAt: now())
        inventoryCacheLock.unlock()
    }

    private func ntfsLabelCacheKey(for volume: DiskVolume) -> String {
        [
            volume.deviceIdentifier,
            volume.stableIdentity,
            volume.volumeUUID ?? "",
            volume.diskUUID ?? "",
            volume.mediaUUID ?? "",
            volume.physicalDriveIdentity ?? "",
            volume.parentWholeDisk ?? "",
            volume.partitionMapPartitionOffset.map(String.init) ?? "",
            volume.size.map(String.init) ?? ""
        ].joined(separator: "\u{1f}")
    }

    public func normalizeDeviceIdentifier(_ raw: String) -> String {
        if raw.hasPrefix("/dev/") {
            return String(raw.dropFirst("/dev/".count))
        }
        return raw
    }

    public func parseDiskVolume(_ plist: [String: Any], fallbackIdentifier: String) -> DiskVolume {
        parseDiskVolume(
            plist,
            fallbackIdentifier: fallbackIdentifier,
            physicalDriveIdentityResolver: physicalDriveIdentityResolver
        )
    }

    private func parseDiskVolume(
        _ plist: [String: Any],
        fallbackIdentifier: String,
        physicalDriveIdentityResolver identityResolver: (String, [String: Any]) -> String?
    ) -> DiskVolume {
        let identifier = stringValue(plist, key: "DeviceIdentifier") ?? fallbackIdentifier
        let node = stringValue(plist, key: "DeviceNode") ?? "/dev/\(identifier)"
        let mountPoint = stringValue(plist, key: "MountPoint")
        let hasUsableMountPoint = mountPoint != nil
        let rawMounted = boolValue(plist, key: "Mounted") ?? hasUsableMountPoint
        let isMounted = rawMounted && hasUsableMountPoint
        let isWritable = isMounted && (boolValue(plist, key: "Writable") ?? boolValue(plist, key: "WritableVolume") ?? false)
        let volumeUUID = firstNonEmpty([
            stringValue(plist, key: "VolumeUUID"),
            stringValue(plist, key: "APFSVolumeUUID")
        ])
        let diskUUID = stringValue(plist, key: "DiskUUID")
        let mediaUUID = firstNonEmpty([
            stringValue(plist, key: "MediaUUID"),
            stringValue(plist, key: "UUID")
        ])
        let partitionOffset = int64Value(plist, key: "PartitionMapPartitionOffset")
        let size = firstNonNil([
            int64Value(plist, key: "Size"),
            int64Value(plist, key: "IOKitSize"),
            int64Value(plist, key: "TotalSize"),
            int64Value(plist, key: "VolumeSize")
        ])
        let mountedVolumeName = isMounted
            ? mountPoint.flatMap {
                cachedMountedVolumeName(
                    $0,
                    cacheIdentity: [
                        identifier,
                        volumeUUID ?? "",
                        diskUUID ?? "",
                        mediaUUID ?? "",
                        partitionOffset.map(String.init) ?? "",
                        size.map(String.init) ?? ""
                    ].joined(separator: "\u{1f}")
                )
            }
            : nil
        let volumeName = firstNonEmpty([
            mountedVolumeName,
            stringValue(plist, key: "VolumeName"),
            stringValue(plist, key: "MediaName"),
            identifier
        ]) ?? identifier
        let mediaName = firstNonEmpty([
            stringValue(plist, key: "MediaName"),
            volumeName
        ]) ?? volumeName

        let parentWholeDisk = stringValue(plist, key: "ParentWholeDisk")
        return DiskVolume(
            deviceIdentifier: identifier,
            deviceNode: node,
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            physicalDriveIdentity: identityResolver(parentWholeDisk ?? identifier, plist),
            parentWholeDisk: parentWholeDisk,
            parentWholeDiskName: parentWholeDiskName(from: plist),
            partitionMapPartitionOffset: partitionOffset,
            size: size,
            volumeName: volumeName,
            mediaName: mediaName,
            filesystemType: stringValue(plist, key: "FilesystemType"),
            filesystemName: stringValue(plist, key: "FilesystemName"),
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            hasAuthoritativeMountState: true,
            isInternal: consistentBoolValue(
                plist,
                keys: ["Internal", "OSInternal", "OSInternalMedia"]
            )
        )
    }

    private static func normalizedVolumeName(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.utf8.count <= 255,
              value.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }
        return value
    }

    public func parseDiskListVolumes(
        _ plist: [String: Any],
        authoritativeExternalScope: Bool = false
    ) -> [DiskVolume] {
        parseDiskListVolumes(
            plist,
            authoritativeExternalScope: authoritativeExternalScope,
            physicalDriveIdentityResolver: physicalDriveIdentityResolver
        )
    }

    private func parseDiskListVolumes(
        _ plist: [String: Any],
        authoritativeExternalScope: Bool,
        physicalDriveIdentityResolver identityResolver: (String, [String: Any]) -> String?
    ) -> [DiskVolume] {
        guard let nodes = plist["AllDisksAndPartitions"] as? [[String: Any]] else {
            return []
        }

        var attemptedPhysicalDriveIdentities = Set<String>()
        var physicalDriveIdentities: [String: String] = [:]
        func cachedPhysicalDriveIdentity(
            for wholeDisk: String,
            metadata: [String: Any]
        ) -> String? {
            let normalized = normalizeDeviceIdentifier(wholeDisk)
            guard attemptedPhysicalDriveIdentities.insert(normalized).inserted else {
                return physicalDriveIdentities[normalized]
            }
            let identity = identityResolver(normalized, metadata)
            if let identity {
                physicalDriveIdentities[normalized] = identity
            }
            return identity
        }

        var volumes: [DiskVolume] = []
        for node in nodes {
            collectDiskListVolumes(
                node,
                inheritedInternal: authoritativeExternalScope ? false : nil,
                parentWholeDisk: stringValue(node, key: "DeviceIdentifier"),
                parentWholeDiskName: physicalDriveName(from: node),
                physicalDriveIdentityResolver: cachedPhysicalDriveIdentity,
                into: &volumes
            )
        }
        return volumes
    }

    private func diskutilListPlist(
        externalOnly: Bool,
        bypassCache: Bool = false
    ) throws -> (inventory: DiskInventory, fromCache: Bool) {
        inventoryCacheLock.lock()
        let generation = inventoryGeneration
        let cached = inventoryCache[externalOnly]
        inventoryCacheLock.unlock()
        if !bypassCache, let cached, now().timeIntervalSince(cached.createdAt) < inventoryCacheTTL {
            return (cached.inventory, true)
        }

        let (plist, externalScope) = try fetchDiskList(externalOnly: externalOnly)
        let createdAt = now()
        let fresh = indexedInventory(from: plist, authoritativeExternalScope: externalScope)
        // A disk event during diskutil or indexing invalidates this entire snapshot.
        inventoryCacheLock.lock()
        defer { inventoryCacheLock.unlock() }
        guard inventoryGeneration == generation else {
            throw SupersededInventory()
        }
        if inventoryCacheTTL > 0 {
            inventoryCache[externalOnly] = CachedInventory(inventory: fresh, createdAt: createdAt)
        }
        return (fresh, false)
    }

    private func fetchDiskList(externalOnly: Bool) throws -> (plist: [String: Any], authoritativeExternalScope: Bool) {
        if externalOnly {
            do {
                let plist = try diskutilPlist(
                    arguments: ["list", "-plist", "external", "physical"],
                    description: "diskutil external physical list",
                    timeout: 20
                )
                return (plist, true)
            } catch {
                Log.warning("External physical disk inventory failed; falling back to the global disk list: \(error.localizedDescription)")
            }
        }
        return (try diskutilPlist(arguments: ["list", "-plist"], description: "diskutil list", timeout: 20), false)
    }

    func allPartitionIdentifiers(
        in inventory: DiskInventory,
        lookup: (String) throws -> [String]
    ) -> [String] {
        guard inventory.partitionIdentifiers.isEmpty else {
            return inventory.partitionIdentifiers
        }

        // Whole-disk queries are live fallback data, not part of the cached plist.
        var identifiers = Set<String>()
        for wholeDisk in inventory.plist["WholeDisks"] as? [String] ?? [] {
            do {
                identifiers.formUnion(try lookup(wholeDisk))
            } catch {
                Log.warning("Unable to enumerate partitions for \(wholeDisk): \(error.localizedDescription)")
            }
        }
        return partitionIdentifiers(fromDiskListIdentifiers: identifiers)
    }

    private func partitionIdentifiers(forWholeDisk wholeDisk: String) throws -> [String] {
        let normalized = normalizeDeviceIdentifier(wholeDisk)
        let result = try Shell.runChecked("/usr/sbin/diskutil", ["list", "-plist", "/dev/\(normalized)"], timeout: 20)
        guard let plist = try parsePlistDictionary(from: result.stdout) else {
            throw AppError(message: "Unable to parse diskutil list output for \(normalized)")
        }

        if let allDisks = plist["AllDisks"] as? [String], !allDisks.isEmpty {
            return allDisks
        }

        var output: [String] = []
        visitDiskListNodes(in: plist) { _, identifier, _ in
            output.append(identifier)
        }
        return output
    }

    private func collectDiskListVolumes(
        _ node: [String: Any],
        inheritedInternal: Bool?,
        parentWholeDisk: String?,
        parentWholeDiskName: String?,
        physicalDriveIdentityResolver: (String, [String: Any]) -> String?,
        into volumes: inout [DiskVolume]
    ) {
        let isInternal = consistentBoolValue(
            node,
            keys: ["Internal", "OSInternal", "OSInternalMedia"],
            fallbackIfMissing: inheritedInternal
        )

        if let partitions = node["Partitions"] as? [[String: Any]] {
            let wholeDisk = stringValue(node, key: "DeviceIdentifier") ?? parentWholeDisk
            let wholeDiskName = physicalDriveName(from: node) ?? parentWholeDiskName ?? wholeDisk
            let physicalDriveIdentity = wholeDisk.flatMap {
                physicalDriveIdentityResolver($0, node)
            }
            for partition in partitions {
                collectDiskListVolumes(
                    partition,
                    inheritedInternal: isInternal,
                    parentWholeDisk: wholeDisk,
                    parentWholeDiskName: wholeDiskName,
                    physicalDriveIdentityResolver: { wholeDisk, metadata in
                        physicalDriveIdentity ?? physicalDriveIdentityResolver(wholeDisk, metadata)
                    },
                    into: &volumes
                )
            }
            return
        }

        guard let identifier = stringValue(node, key: "DeviceIdentifier") else {
            return
        }

        let content = stringValue(node, key: "Content")
        let volumeName = firstNonEmpty([
            stringValue(node, key: "VolumeName"),
            stringValue(node, key: "MediaName"),
            identifier
        ]) ?? identifier
        let mountPoint = stringValue(node, key: "MountPoint")
        let filesystemType = diskListFilesystemType(from: content)
        let filesystemName = filesystemNameForDiskListContent(content)
        let size = int64Value(node, key: "Size")
        let rawMounted = boolValue(node, key: "Mounted") ?? (mountPoint != nil)
        let isMounted = rawMounted && mountPoint != nil
        let isWritable = isMounted && (boolValue(node, key: "Writable") ?? boolValue(node, key: "WritableVolume") ?? false)
        let hasAuthoritativeMountState = !isMounted
            || node["Writable"] != nil
            || node["WritableVolume"] != nil

        let volume = DiskVolume(
            deviceIdentifier: identifier,
            deviceNode: "/dev/\(identifier)",
            diskUUID: stringValue(node, key: "DiskUUID"),
            physicalDriveIdentity: parentWholeDisk.flatMap {
                physicalDriveIdentityResolver($0, node)
            } ?? physicalDriveIdentityResolver(identifier, node),
            parentWholeDisk: parentWholeDisk,
            parentWholeDiskName: parentWholeDiskName,
            size: size,
            volumeName: volumeName,
            mediaName: firstNonEmpty([stringValue(node, key: "MediaName"), volumeName]) ?? volumeName,
            filesystemType: filesystemType,
            filesystemName: filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            hasAuthoritativeMountState: hasAuthoritativeMountState,
            isInternal: isInternal
        )

        if volume.isNTFS {
            volumes.append(volume)
        }
    }

    struct DiskInventory {
        let plist: [String: Any]
        let authoritativeExternalScope: Bool
        let partitionIdentifiers: [String]
        let snapshots: [String: DiskListPartitionSnapshot]
    }

    private struct CachedInventory {
        let inventory: DiskInventory
        let createdAt: Date
    }

    private struct CachedParentWholeDiskName {
        let name: String?
        let createdAt: Date
    }

    struct DiskListPartitionSnapshot {
        let deviceIdentifier: String
        let volumeUUID: String?
        let diskUUID: String?
        let mediaUUID: String?
        let parentWholeDisk: String?
        let partitionMapPartitionOffset: Int64?
        let size: Int64?
        let mountPoint: String?
    }

    private struct CachedMountedInfo {
        let volume: DiskVolume
        let createdAt: Date
    }

    private struct CachedMountedVolumeName {
        let name: String?
        let createdAt: Date
    }

    private struct CachedNTFSLabel {
        let label: String?
        let createdAt: Date
    }

    private struct MountedStateCacheKey: Hashable {
        let mountPoint: String
        let deviceIdentifier: String
    }

    private struct MountedStateSnapshot {
        let isMounted: Bool
        let isWritable: Bool

        init(_ state: MountedState) {
            isMounted = state.isMounted
            isWritable = state.isWritable
        }

        var value: MountedState {
            (isMounted: isMounted, isWritable: isWritable)
        }
    }

    private func resolvedPartitionInfo(
        for identifier: String,
        snapshots: [String: DiskListPartitionSnapshot],
        mountedStateResolver: (String, String) -> MountedState?,
        physicalDriveIdentityResolver identityResolver: (String, [String: Any]) -> String?
    ) -> DiskVolume? {
        if let snapshot = snapshots[identifier],
           let cached = cachedMountedInfo(
               for: identifier,
               snapshot: snapshot,
               mountedStateResolver: mountedStateResolver
           ) {
            return cached
        }

        guard let fresh = try? info(
            for: identifier,
            physicalDriveIdentityResolver: identityResolver
        ) else {
            return nil
        }
        if let snapshot = snapshots[identifier], fresh.isMounted {
            rememberMountedInfo(fresh, snapshot: snapshot)
        }
        return fresh
    }

    private func cachedMountedInfo(
        for identifier: String,
        snapshot: DiskListPartitionSnapshot,
        mountedStateResolver: (String, String) -> MountedState?
    ) -> DiskVolume? {
        guard inventoryCacheTTL > 0 else {
            return nil
        }

        inventoryCacheLock.lock()
        let cached = mountedInfoCache[identifier]
        inventoryCacheLock.unlock()

        guard let cached else {
            return nil
        }
        guard now().timeIntervalSince(cached.createdAt) < inventoryCacheTTL,
              cachedMountedInfoMatches(cached.volume, snapshot: snapshot),
              let mountPoint = cached.volume.mountPoint,
              let state = mountedStateResolver(mountPoint, identifier),
              state.isMounted else {
            forgetMountedInfo(for: identifier)
            return nil
        }

        return cached.volume.copyForMountState(
            mountPoint: mountPoint,
            isMounted: true,
            isWritable: state.isWritable,
            hasAuthoritativeMountState: true
        )
    }

    private func rememberMountedInfo(
        _ volume: DiskVolume,
        snapshot: DiskListPartitionSnapshot
    ) {
        guard inventoryCacheTTL > 0,
              volume.isMounted,
              volume.mountPoint == snapshot.mountPoint,
              cachedMountedInfoMatches(volume, snapshot: snapshot) else {
            return
        }

        inventoryCacheLock.lock()
        mountedInfoCache[volume.deviceIdentifier] = CachedMountedInfo(
            volume: volume,
            createdAt: now()
        )
        inventoryCacheLock.unlock()
    }

    private func forgetMountedInfo(for identifier: String) {
        inventoryCacheLock.lock()
        mountedInfoCache.removeValue(forKey: identifier)
        inventoryCacheLock.unlock()
    }

    private func cachedMountedVolumeName(
        _ mountPoint: String,
        cacheIdentity: String
    ) -> String? {
        guard inventoryCacheTTL > 0 else {
            return Self.normalizedVolumeName(mountedVolumeNameResolver(mountPoint))
        }

        let key = "\((mountPoint as NSString).standardizingPath)\u{1e}\(cacheIdentity)"
        inventoryCacheLock.lock()
        let cached = mountedVolumeNameCache[key]
        inventoryCacheLock.unlock()
        if let cached,
           now().timeIntervalSince(cached.createdAt) < inventoryCacheTTL {
            return cached.name
        }

        let name = Self.normalizedVolumeName(mountedVolumeNameResolver(mountPoint))
        inventoryCacheLock.lock()
        mountedVolumeNameCache[key] = CachedMountedVolumeName(name: name, createdAt: now())
        inventoryCacheLock.unlock()
        return name
    }

    private func cachedMountedInfoMatches(
        _ volume: DiskVolume,
        snapshot: DiskListPartitionSnapshot
    ) -> Bool {
        guard volume.deviceIdentifier == snapshot.deviceIdentifier,
              volume.isMounted,
              let mountPoint = volume.mountPoint,
              !mountPoint.isEmpty,
              snapshot.mountPoint == mountPoint else {
            return false
        }

        let durablePairs: [(expected: String, actual: String?)] = [
            (snapshot.volumeUUID, volume.volumeUUID),
            (snapshot.diskUUID, volume.diskUUID),
            (snapshot.mediaUUID, volume.mediaUUID)
        ].compactMap { expected, actual -> (String, String?)? in
            guard let expected, !expected.isEmpty else {
                return nil
            }
            return (expected, actual)
        }
        guard !durablePairs.isEmpty,
              durablePairs.allSatisfy({ expected, actual in
                  guard let actual else {
                      return false
                  }
                  return expected.caseInsensitiveCompare(actual) == .orderedSame
              }) else {
            return false
        }

        if let snapshotParent = snapshot.parentWholeDisk,
           volume.parentWholeDisk != snapshotParent {
            return false
        }
        if let snapshotOffset = snapshot.partitionMapPartitionOffset,
           volume.partitionMapPartitionOffset != snapshotOffset {
            return false
        }
        if let snapshotSize = snapshot.size,
           volume.size != snapshotSize {
            return false
        }
        return true
    }

    func indexedInventory(from plist: [String: Any], authoritativeExternalScope: Bool) -> DiskInventory {
        var identifiers: [String] = []
        var snapshots: [String: DiskListPartitionSnapshot] = [:]
        visitDiskListNodes(in: plist) { node, raw, isLeaf in
            // Enumeration uses raw IDs on every node; snapshot keys use trimmed leaf IDs.
            let isPartition = isPartitionIdentifier(raw)
            if isPartition {
                identifiers.append(raw)
            }
            guard isLeaf else {
                return
            }
            let identifier = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (identifier == raw ? isPartition : isPartitionIdentifier(identifier)) else {
                return
            }
            snapshots[identifier] = DiskListPartitionSnapshot(
                deviceIdentifier: identifier,
                volumeUUID: firstNonEmpty([
                    stringValue(node, key: "VolumeUUID"),
                    stringValue(node, key: "APFSVolumeUUID")
                ]),
                diskUUID: stringValue(node, key: "DiskUUID"),
                mediaUUID: firstNonEmpty([
                    stringValue(node, key: "MediaUUID"),
                    stringValue(node, key: "UUID")
                ]),
                parentWholeDisk: stringValue(node, key: "ParentWholeDisk"),
                partitionMapPartitionOffset: int64Value(node, key: "PartitionMapPartitionOffset"),
                size: int64Value(node, key: "Size"),
                mountPoint: stringValue(node, key: "MountPoint")
            )
        }
        return DiskInventory(
            plist: plist,
            authoritativeExternalScope: authoritativeExternalScope,
            partitionIdentifiers: identifiers.sorted(),
            snapshots: snapshots
        )
    }

    private func refreshedCachedMountStates(
        _ volumes: [DiskVolume],
        mountedStateResolver: (String, String) -> MountedState?
    ) -> [DiskVolume]? {
        var refreshed: [DiskVolume] = []
        refreshed.reserveCapacity(volumes.count)

        for volume in volumes {
            guard volume.isMounted,
                  let mountPoint = volume.mountPoint,
                  !mountPoint.isEmpty else {
                refreshed.append(volume)
                continue
            }

            guard let state = mountedStateResolver(mountPoint, volume.deviceIdentifier) else {
                return nil
            }
            refreshed.append(
                volume.copyForMountState(
                    mountPoint: state.isMounted ? mountPoint : nil,
                    isMounted: state.isMounted,
                    isWritable: state.isWritable,
                    hasAuthoritativeMountState: true
                )
            )
        }

        return refreshed
    }

    private func parentWholeDiskName(from plist: [String: Any]) -> String? {
        let isPartition = boolValue(plist, key: "PartitionMapPartition") ?? false
        let isWholeDisk = boolValue(plist, key: "WholeDisk") ?? false
        if isPartition || (!isWholeDisk && stringValue(plist, key: "ParentWholeDisk") != nil) {
            return stringValue(plist, key: "ParentWholeDiskName")
        }

        return firstNonEmpty([
            stringValue(plist, key: "ParentWholeDiskName"),
            physicalDriveName(from: plist)
        ])
    }

    private func physicalDriveName(from node: [String: Any]) -> String? {
        firstNonEmpty([
            stringValue(node, key: "MediaName"),
            stringValue(node, key: "IORegistryEntryName")
        ])
    }

    private func diskListFilesystemType(from content: String?) -> String? {
        guard let content else {
            return nil
        }
        if content.localizedCaseInsensitiveContains("Windows_NTFS") {
            return "ntfs"
        }
        if content.localizedCaseInsensitiveContains("ntfsaccess") {
            return "ntfsaccess"
        }
        return content.lowercased()
    }

    private func filesystemNameForDiskListContent(_ content: String?) -> String? {
        guard let content else {
            return nil
        }
        if content.localizedCaseInsensitiveContains("Windows_NTFS") {
            return "Windows NT Filesystem"
        }
        if content.localizedCaseInsensitiveContains("ntfsaccess") {
            return "NTFS Access"
        }
        return content
    }

    private func visitDiskListNodes(
        in plist: [String: Any],
        _ visit: (_ node: [String: Any], _ identifier: String, _ isLeaf: Bool) -> Void
    ) {
        func walk(_ nodes: [[String: Any]]) {
            for node in nodes {
                let partitions = node["Partitions"] as? [[String: Any]]
                if let identifier = node["DeviceIdentifier"] as? String {
                    visit(node, identifier, partitions == nil)
                }
                if let partitions {
                    walk(partitions)
                }
            }
        }
        if let nodes = plist["AllDisksAndPartitions"] as? [[String: Any]] {
            walk(nodes)
        }
    }

    private func diskutilPlist(arguments: [String], description: String, timeout: TimeInterval) throws -> [String: Any] {
        try diskutilPlistRunner(arguments, description, timeout)
    }

    private func canTrustInventoryVolume(_ volume: DiskVolume) -> Bool {
        volume.isNTFS
            && volume.hasDurableIdentity
            && volume.physicalDriveIdentity != nil
            && volume.parentWholeDisk != nil
            && volume.size != nil
            && volume.hasAuthoritativeMountState
    }

    private static func defaultDiskutilPlist(arguments: [String], description: String, timeout: TimeInterval) throws -> [String: Any] {
        if arguments.count == 3, arguments[0] == "info", arguments[1] == "-plist",
           arguments[2].hasPrefix("/dev/"),
           let snapshot = try NativeMountMetadata.read(String(arguments[2].dropFirst(5))) {
            return snapshot.attributes
        }
        var lastError: Error?
        for attempt in 1...3 {
            do {
                let result = try Shell.runChecked("/usr/sbin/diskutil", arguments, timeout: timeout)
                guard let plist = try parsePlistDictionaryBody(from: result.stdout) else {
                    throw AppError(message: "Unable to parse \(description)")
                }
                return plist
            } catch {
                lastError = error
                if Self.isDiskutilTimeout(error) {
                    break
                }
                if attempt < 3 {
                    Thread.sleep(forTimeInterval: 0.2 * Double(attempt))
                }
            }
        }
        throw lastError ?? AppError(message: "Unable to parse \(description)")
    }

    func parsePlistDictionary(from string: String) throws -> [String: Any]? {
        try Self.parsePlistDictionaryBody(from: string)
    }

    private static func parsePlistDictionaryBody(from string: String) throws -> [String: Any]? {
        let body = plistBody(from: string)
        guard let data = body.data(using: .utf8) else {
            return nil
        }
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return object as? [String: Any]
    }

    private static func plistBody(from string: String) -> String {
        guard let start = string.range(of: "<?xml") ?? string.range(of: "<plist"),
              let end = string.range(of: "</plist>", options: .backwards) else {
            return string
        }

        return String(string[start.lowerBound..<end.upperBound])
    }

    private static func isDiskutilTimeout(_ error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("timed out")
            || message.contains("timeout")
            || message.contains("not responding")
    }

    private func stringValue(_ dictionary: [String: Any], key: String) -> String? {
        guard let raw = dictionary[key] as? String else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func boolValue(_ dictionary: [String: Any], key: String) -> Bool? {
        if let value = dictionary[key] as? Bool {
            return value
        }
        if let number = dictionary[key] as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private func consistentBoolValue(
        _ dictionary: [String: Any],
        keys: [String],
        fallbackIfMissing: Bool? = nil
    ) -> Bool? {
        let values = keys.compactMap { boolValue(dictionary, key: $0) }
        guard let first = values.first else {
            return fallbackIfMissing
        }
        guard values.dropFirst().allSatisfy({ $0 == first }) else {
            return nil
        }
        return first
    }

    private func int64Value(_ dictionary: [String: Any], key: String) -> Int64? {
        if let value = dictionary[key] as? Int64 {
            return value
        }
        if let value = dictionary[key] as? Int {
            return Int64(value)
        }
        if let value = dictionary[key] as? NSNumber {
            return value.int64Value
        }
        if let raw = dictionary[key] as? String,
           let value = Int64(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return value
        }
        return nil
    }

    private func firstNonNil<T>(_ values: [T?]) -> T? {
        for value in values {
            if let value {
                return value
            }
        }
        return nil
    }

    private func firstNonEmpty(_ values: [String?]) -> String? {
        for value in values {
            if let value, !value.isEmpty {
                return value
            }
        }
        return nil
    }
}

private extension Array where Element == DiskVolume {
    func enrichingWholeDiskNames(_ nameForWholeDisk: (String) -> String?) -> [DiskVolume] {
        var namesByWholeDisk: [String: String] = [:]
        var queriedWholeDisks = Set<String>()

        return map { volume in
            guard let wholeDisk = volume.parentWholeDisk,
                  !wholeDisk.isEmpty,
                  volume.parentWholeDiskName == wholeDisk else {
                return volume
            }

            if !queriedWholeDisks.contains(wholeDisk) {
                queriedWholeDisks.insert(wholeDisk)
                if let name = nameForWholeDisk(wholeDisk), !name.isEmpty {
                    namesByWholeDisk[wholeDisk] = name
                }
            }

            guard let name = namesByWholeDisk[wholeDisk], !name.isEmpty else {
                return volume
            }

            return volume.mergingPhysicalDriveMetadata(
                parentWholeDisk: wholeDisk,
                parentWholeDiskName: name
            )
        }
    }
}
