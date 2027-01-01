import CryptoKit
import Foundation
import NTFSAccessShared

public enum MacFUSEReadiness: String, Equatable, Sendable, Encodable {
    case notInstalled = "not_installed"
    case installedNotLoaded = "installed_not_loaded"
    case restartRequired = "restart_required"
    case runtimeUnknown = "runtime_unknown"
    case versionMismatch = "version_mismatch"
    case ready
}

public struct DependencyReport: Encodable {
    public let operatingSystem: String
    public let architecture: String
    public let ntfs3gPath: String?
    public let ntfs3gProbePath: String?
    public let mkntfsPath: String?
    public let ntfsfixPath: String?
    public let ntfslabelPath: String?
    public let macFUSEHelperPath: String?
    public let macFUSEInstalledVersion: String?
    public let macFUSELoadedVersion: String?
    public let macFUSEActiveAuxKCVersion: String?
    public let macFUSEReadiness: MacFUSEReadiness
    public let formatterBundlePath: String?
    public let formatterBundleInstalled: Bool
    public let formatterPersonalityRegistered: Bool
    public let formatterProbeOrders: [String: Int]
    public let ntfsFormatterPersonalityName: String
    public let detectedNTFSPersonalities: [String]
    public let installedAppSignatureDescription: String
    public let runningMountDaemonProgram: String?
    public let runningMountDaemonSignatureDescription: String
    public let installedMountWrapperUsesAppHelper: Bool
    public let mountIssues: [String]
    public let formatIssues: [String]
    public let advisoryNotes: [String]

    public init(
        operatingSystem: String,
        architecture: String,
        ntfs3gPath: String?,
        ntfs3gProbePath: String?,
        mkntfsPath: String?,
        ntfsfixPath: String?,
        ntfslabelPath: String?,
        macFUSEHelperPath: String?,
        macFUSEInstalledVersion: String? = nil,
        macFUSELoadedVersion: String? = nil,
        macFUSEActiveAuxKCVersion: String? = nil,
        macFUSEReadiness: MacFUSEReadiness = .ready,
        formatterBundlePath: String?,
        formatterBundleInstalled: Bool,
        formatterPersonalityRegistered: Bool,
        formatterProbeOrders: [String: Int],
        ntfsFormatterPersonalityName: String,
        detectedNTFSPersonalities: [String],
        installedAppSignatureDescription: String,
        runningMountDaemonProgram: String?,
        runningMountDaemonSignatureDescription: String,
        installedMountWrapperUsesAppHelper: Bool,
        mountIssues: [String],
        formatIssues: [String],
        advisoryNotes: [String]
    ) {
        self.operatingSystem = operatingSystem
        self.architecture = architecture
        self.ntfs3gPath = ntfs3gPath
        self.ntfs3gProbePath = ntfs3gProbePath
        self.mkntfsPath = mkntfsPath
        self.ntfsfixPath = ntfsfixPath
        self.ntfslabelPath = ntfslabelPath
        self.macFUSEHelperPath = macFUSEHelperPath
        self.macFUSEInstalledVersion = macFUSEInstalledVersion
        self.macFUSELoadedVersion = macFUSELoadedVersion
        self.macFUSEActiveAuxKCVersion = macFUSEActiveAuxKCVersion
        self.macFUSEReadiness = macFUSEReadiness
        self.formatterBundlePath = formatterBundlePath
        self.formatterBundleInstalled = formatterBundleInstalled
        self.formatterPersonalityRegistered = formatterPersonalityRegistered
        self.formatterProbeOrders = formatterProbeOrders
        self.ntfsFormatterPersonalityName = ntfsFormatterPersonalityName
        self.detectedNTFSPersonalities = detectedNTFSPersonalities
        self.installedAppSignatureDescription = installedAppSignatureDescription
        self.runningMountDaemonProgram = runningMountDaemonProgram
        self.runningMountDaemonSignatureDescription = runningMountDaemonSignatureDescription
        self.installedMountWrapperUsesAppHelper = installedMountWrapperUsesAppHelper
        self.mountIssues = mountIssues
        self.formatIssues = formatIssues
        self.advisoryNotes = advisoryNotes
    }

    public var isHealthy: Bool {
        mountIssues.isEmpty && formatIssues.isEmpty
    }

    public var issues: [String] {
        mountIssues + formatIssues
    }

    public var mountReady: Bool {
        mountIssues.isEmpty
    }

    public var formatReady: Bool {
        formatIssues.isEmpty
    }
}

public enum MountDurabilityMode: String, Codable, CaseIterable, Sendable {
    case performance
    case balanced
    case conservative

    public static let defaultMode: MountDurabilityMode = .balanced

    public var sharedRawValue: String {
        rawValue
    }

    public init(sharedRawValue: String) {
        self = MountDurabilityMode(rawValue: sharedRawValue) ?? Self.defaultMode
    }
}

public struct DaemonSettings: Codable, Equatable, Sendable {
    public var notificationsEnabled: Bool
    public var durabilityMode: MountDurabilityMode

    public init(
        notificationsEnabled: Bool = true,
        durabilityMode: MountDurabilityMode = MountDurabilityMode.defaultMode
    ) {
        self.notificationsEnabled = notificationsEnabled
        self.durabilityMode = durabilityMode
    }
}

public struct DiskVolume: Equatable {
    public let deviceIdentifier: String
    public let deviceNode: String
    public let stableIdentity: String
    public let volumeUUID: String?
    public let diskUUID: String?
    public let mediaUUID: String?
    public let physicalDriveIdentity: String?
    public let parentWholeDisk: String?
    public let parentWholeDiskName: String?
    public let partitionMapPartitionOffset: Int64?
    public let size: Int64?
    public let volumeName: String
    public let mediaName: String
    public let filesystemType: String?
    public let filesystemName: String?
    public let mountPoint: String?
    public let isMounted: Bool
    public let isWritable: Bool
    /// True when the source inventory supplied authoritative mount and write state.
    /// Synthetic/test volumes and partial disk-list records leave this false so
    /// the scanner can retain its slower direct-info verification path.
    public let hasAuthoritativeMountState: Bool
    public let isInternal: Bool?

    public init(
        deviceIdentifier: String,
        deviceNode: String,
        stableIdentity: String? = nil,
        volumeUUID: String? = nil,
        diskUUID: String? = nil,
        mediaUUID: String? = nil,
        physicalDriveIdentity: String? = nil,
        parentWholeDisk: String? = nil,
        parentWholeDiskName: String? = nil,
        partitionMapPartitionOffset: Int64? = nil,
        size: Int64? = nil,
        volumeName: String,
        mediaName: String,
        filesystemType: String?,
        filesystemName: String?,
        mountPoint: String?,
        isMounted: Bool,
        isWritable: Bool,
        hasAuthoritativeMountState: Bool = false,
        isInternal: Bool?
    ) {
        self.deviceIdentifier = deviceIdentifier
        self.deviceNode = deviceNode
        self.volumeUUID = volumeUUID
        self.diskUUID = diskUUID
        self.mediaUUID = mediaUUID
        self.physicalDriveIdentity = physicalDriveIdentity
        self.parentWholeDisk = parentWholeDisk
        self.parentWholeDiskName = parentWholeDiskName
        self.partitionMapPartitionOffset = partitionMapPartitionOffset
        self.size = size
        self.stableIdentity = stableIdentity ?? DiskVolume.makeStableIdentity(
            deviceIdentifier: deviceIdentifier,
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            volumeName: volumeName,
            filesystemType: filesystemType,
            partitionMapPartitionOffset: partitionMapPartitionOffset,
            size: size
        )
        self.volumeName = volumeName
        self.mediaName = mediaName
        self.filesystemType = filesystemType
        self.filesystemName = filesystemName
        self.mountPoint = mountPoint
        self.isMounted = isMounted
        self.isWritable = isWritable
        self.hasAuthoritativeMountState = hasAuthoritativeMountState
        self.isInternal = isInternal
    }

    public var intrinsicStableIdentity: String {
        DiskVolume.makeStableIdentity(
            deviceIdentifier: deviceIdentifier,
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            volumeName: volumeName,
            filesystemType: filesystemType,
            partitionMapPartitionOffset: partitionMapPartitionOffset,
            size: size
        )
    }

    public func matchesDurableIdentity(of candidate: DiskVolume) -> Bool {
        guard isNTFS,
              candidate.isNTFS,
              hasDurableIdentity,
              candidate.hasDurableIdentity else {
            return false
        }

        var hasDurableEvidence = false
        for (expectedValue, candidateValue) in [
            (volumeUUID, candidate.volumeUUID),
            (diskUUID, candidate.diskUUID),
            (mediaUUID, candidate.mediaUUID)
        ] {
            guard let expectedValue, !expectedValue.isEmpty else {
                continue
            }
            guard let candidateValue,
                  expectedValue.caseInsensitiveCompare(candidateValue) == .orderedSame else {
                return false
            }
            hasDurableEvidence = true
        }

        if let physicalDriveIdentity {
            guard candidate.physicalDriveIdentity == physicalDriveIdentity else {
                return false
            }
            hasDurableEvidence = true
        }

        if let partitionMapPartitionOffset {
            guard candidate.partitionMapPartitionOffset == partitionMapPartitionOffset else {
                return false
            }
        }

        if let size {
            guard candidate.size == size else {
                return false
            }
        }

        // BSD names and parent disk names are allocated dynamically and must
        // not participate in durable matching. When UUIDs are unavailable,
        // the physical-drive identity remains the durable evidence; any
        // geometry supplied by both observations is still checked above.

        // A BSD node is allocated dynamically and is deliberately never enough
        // to authorize an eject or unmount by itself. Layout metadata narrows a
        // match, but a replacement device can reproduce the same partition map.
        return hasDurableEvidence
    }

    public var hasDurableIdentity: Bool {
        [volumeUUID, diskUUID, mediaUUID, physicalDriveIdentity]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .contains(where: { !$0.isEmpty })
    }

    private static func makeStableIdentity(
        deviceIdentifier: String,
        volumeUUID: String?,
        diskUUID: String?,
        mediaUUID: String?,
        volumeName: String,
        filesystemType: String?,
        partitionMapPartitionOffset: Int64?,
        size: Int64?
    ) -> String {
        if let value = normalizedIdentityValue(volumeUUID) {
            return "volumeuuid-\(value)"
        }
        if let value = normalizedIdentityValue(diskUUID) {
            return "diskuuid-\(value)"
        }
        if let value = normalizedIdentityValue(mediaUUID) {
            return "mediauuid-\(value)"
        }
        if let offset = partitionMapPartitionOffset, let size {
            return "layout-\(fallbackIdentityComponent(volumeName))-\(offset)-\(size)"
        }
        return deviceIdentifier
    }

    private static func normalizedIdentityValue(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : normalizedIdentityComponent(value)
    }

    private static func normalizedIdentityComponent(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        let cleaned = String(raw.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : "_"
        })
            .trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        return cleaned.isEmpty ? "unknown" : cleaned
    }

    private static func fallbackIdentityComponent(_ raw: String) -> String {
        let canonical = raw.precomposedStringWithCanonicalMapping
        let cleaned = normalizedIdentityComponent(canonical)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        let needsDigest = canonical.unicodeScalars.contains { !allowed.contains($0) }
            || cleaned.utf8.count > 64
        guard needsDigest else {
            return cleaned
        }

        let prefix = String(cleaned.prefix(64))
        let digest = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(prefix)-\(digest)"
    }

    public var isNTFS: Bool {
        let loweredType = filesystemType?.lowercased()
        let loweredName = filesystemName?.lowercased()
        let typeMatch = loweredType == "ntfs" || loweredType == "ntfsaccess"
        let nameMatch = loweredName?.contains("ntfs") == true
        return typeMatch || nameMatch
    }

    public var isExternal: Bool {
        isInternal == false
    }

    public var isManagedByNTFSAccessBundle: Bool {
        filesystemType?.lowercased() == "ntfsaccess" || filesystemName?.lowercased().contains("ntfs access") == true
    }

    public func copyForMountState(
        mountPoint: String?,
        isMounted: Bool,
        isWritable: Bool,
        hasAuthoritativeMountState: Bool? = nil
    ) -> DiskVolume {
        DiskVolume(
            deviceIdentifier: deviceIdentifier,
            deviceNode: deviceNode,
            stableIdentity: stableIdentity,
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            physicalDriveIdentity: physicalDriveIdentity,
            parentWholeDisk: parentWholeDisk,
            parentWholeDiskName: parentWholeDiskName,
            partitionMapPartitionOffset: partitionMapPartitionOffset,
            size: size,
            volumeName: volumeName,
            mediaName: mediaName,
            filesystemType: filesystemType,
            filesystemName: filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            hasAuthoritativeMountState: hasAuthoritativeMountState ?? self.hasAuthoritativeMountState,
            isInternal: isInternal
        )
    }

    public func copyWithStableIdentity(_ stableIdentity: String) -> DiskVolume {
        DiskVolume(
            deviceIdentifier: deviceIdentifier,
            deviceNode: deviceNode,
            stableIdentity: stableIdentity,
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            physicalDriveIdentity: physicalDriveIdentity,
            parentWholeDisk: parentWholeDisk,
            parentWholeDiskName: parentWholeDiskName,
            partitionMapPartitionOffset: partitionMapPartitionOffset,
            size: size,
            volumeName: volumeName,
            mediaName: mediaName,
            filesystemType: filesystemType,
            filesystemName: filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            hasAuthoritativeMountState: hasAuthoritativeMountState,
            isInternal: isInternal
        )
    }

    public func mergingPhysicalDriveMetadata(from fallback: DiskVolume) -> DiskVolume {
        mergingPhysicalDriveMetadata(
            parentWholeDisk: fallback.parentWholeDisk,
            parentWholeDiskName: fallback.parentWholeDiskName,
            fallbackPhysicalDriveIdentity: fallback.physicalDriveIdentity,
            fallbackIsInternal: fallback.isInternal
        )
    }

    public func mergingVerifiedDisplayMetadata(from fallback: DiskVolume) -> DiskVolume {
        mergingPhysicalDriveMetadata(
            parentWholeDisk: nil,
            parentWholeDiskName: fallback.parentWholeDiskName
        )
    }

    public func mergingPhysicalDriveMetadata(
        parentWholeDisk fallbackParentWholeDisk: String?,
        parentWholeDiskName fallbackParentWholeDiskName: String?,
        fallbackPhysicalDriveIdentity: String? = nil,
        fallbackIsInternal: Bool? = nil
    ) -> DiskVolume {
        DiskVolume(
            deviceIdentifier: deviceIdentifier,
            deviceNode: deviceNode,
            stableIdentity: stableIdentity,
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            physicalDriveIdentity: physicalDriveIdentity ?? fallbackPhysicalDriveIdentity,
            parentWholeDisk: Self.nonEmpty(parentWholeDisk) ?? Self.nonEmpty(fallbackParentWholeDisk),
            parentWholeDiskName: Self.mergedWholeDiskName(
                currentName: parentWholeDiskName,
                currentWholeDisk: parentWholeDisk,
                fallbackName: fallbackParentWholeDiskName
            ),
            partitionMapPartitionOffset: partitionMapPartitionOffset,
            size: size,
            volumeName: volumeName,
            mediaName: mediaName,
            filesystemType: filesystemType,
            filesystemName: filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            hasAuthoritativeMountState: hasAuthoritativeMountState,
            isInternal: isInternal ?? fallbackIsInternal
        )
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func mergedWholeDiskName(
        currentName: String?,
        currentWholeDisk: String?,
        fallbackName: String?
    ) -> String? {
        let current = nonEmpty(currentName)
        let fallback = nonEmpty(fallbackName)
        if current == nonEmpty(currentWholeDisk), let fallback {
            return fallback
        }
        return current ?? fallback
    }
}

public struct ManagedVolumeState {
    public let deviceIdentifier: String
    public let stableIdentity: String
    public let parentWholeDisk: String
    public let parentWholeDiskName: String
    public let volumeName: String
    public let mountPoint: String
    public let isExternal: Bool
    public let mode: VolumeMode
    public let reason: String
    public let lastTransitionAt: Date

    public init(
        deviceIdentifier: String,
        stableIdentity: String? = nil,
        parentWholeDisk: String? = nil,
        parentWholeDiskName: String? = nil,
        volumeName: String,
        mountPoint: String,
        isExternal: Bool,
        mode: VolumeMode,
        reason: String,
        lastTransitionAt: Date
    ) {
        self.deviceIdentifier = deviceIdentifier
        self.stableIdentity = stableIdentity ?? deviceIdentifier
        self.parentWholeDisk = parentWholeDisk ?? ""
        self.parentWholeDiskName = parentWholeDiskName ?? ""
        self.volumeName = volumeName
        self.mountPoint = mountPoint
        self.isExternal = isExternal
        self.mode = mode
        self.reason = reason
        self.lastTransitionAt = lastTransitionAt
    }

    public init(
        volume: DiskVolume,
        mountPoint: String? = nil,
        mode: VolumeMode,
        reason: String,
        lastTransitionAt: Date
    ) {
        self.init(
            deviceIdentifier: volume.deviceIdentifier,
            stableIdentity: volume.stableIdentity,
            parentWholeDisk: volume.parentWholeDisk,
            parentWholeDiskName: volume.parentWholeDiskName,
            volumeName: volume.volumeName,
            mountPoint: mountPoint ?? volume.mountPoint ?? "",
            isExternal: volume.isExternal,
            mode: mode,
            reason: reason,
            lastTransitionAt: lastTransitionAt
        )
    }

    public func toDTO(driveEjectToken: String = "") -> VolumeStateDTO {
        VolumeStateDTO(
            deviceIdentifier: deviceIdentifier,
            stableIdentity: stableIdentity,
            parentWholeDisk: parentWholeDisk,
            parentWholeDiskName: parentWholeDiskName,
            volumeName: volumeName,
            mountPoint: mountPoint,
            isExternal: isExternal,
            mode: mode,
            reason: reason,
            lastTransitionAt: lastTransitionAt,
            driveEjectToken: driveEjectToken
        )
    }
}

public struct ReconcileResult {
    public let volumes: [ManagedVolumeState]
    public let health: ServiceHealth
    public let lastError: String
    public let managedVolumeCount: Int
    public let degradedVolumeCount: Int
    public let warningCount: Int
    public let lastWarning: String

    public init(
        volumes: [ManagedVolumeState],
        health: ServiceHealth,
        lastError: String,
        managedVolumeCount: Int,
        degradedVolumeCount: Int,
        warningCount: Int = 0,
        lastWarning: String = ""
    ) {
        self.volumes = volumes
        self.health = health
        self.lastError = lastError
        self.managedVolumeCount = managedVolumeCount
        self.degradedVolumeCount = degradedVolumeCount
        self.warningCount = warningCount
        self.lastWarning = lastWarning
    }

    public func serviceState(notificationsEnabled: Bool) -> ServiceStateDTO {
        serviceState(
            notificationsEnabled: notificationsEnabled,
            durabilityMode: MountDurabilityMode.defaultMode
        )
    }

    public func serviceState(
        notificationsEnabled: Bool,
        durabilityMode: MountDurabilityMode
    ) -> ServiceStateDTO {
        ServiceStateDTO(
            health: health,
            managedVolumeCount: managedVolumeCount,
            degradedVolumeCount: degradedVolumeCount,
            lastError: lastError,
            updatedAt: Date(),
            notificationsEnabled: notificationsEnabled,
            durabilityModeRawValue: durabilityMode.sharedRawValue,
            warningCount: warningCount,
            lastWarning: lastWarning
        )
    }
}

public struct DaemonConfiguration {
    public static let defaultScanIntervalSeconds: TimeInterval = 60

    public let mountRoot: String
    public let scanIntervalSeconds: TimeInterval
    public let manageExternalOnly: Bool
    public let attemptNativeReadOnlyTakeover: Bool

    public init(
        mountRoot: String = "/Volumes",
        scanIntervalSeconds: TimeInterval = DaemonConfiguration.defaultScanIntervalSeconds,
        manageExternalOnly: Bool = true,
        attemptNativeReadOnlyTakeover: Bool = false
    ) {
        self.mountRoot = mountRoot
        self.scanIntervalSeconds = max(1, scanIntervalSeconds)
        self.manageExternalOnly = manageExternalOnly
        self.attemptNativeReadOnlyTakeover = attemptNativeReadOnlyTakeover
    }
}

public enum NTFSAccessPaths {
    public static let appBundlePath = "/Applications/NTFS Access.app"
    public static let privilegedRuntimePath = "/Library/NTFSAccess/PrivilegedRuntime"
    public static let privilegedRuntimeExecutablePath = "\(privilegedRuntimePath)/Contents/MacOS/NTFSMenuApp"
    public static let privilegedRuntimeCLIExecutablePath = "\(privilegedRuntimePath)/Contents/MacOS/ntfsaccessctl"
    public static let appBundledToolchainRootPath = "\(appBundlePath)/Contents/Library/NTFSAccess/toolchain"
    public static let appBundledToolchainBinPath = "\(appBundledToolchainRootPath)/bin"
    public static let appBundledToolchainSbinPath = "\(appBundledToolchainRootPath)/sbin"
    public static let appBundledToolchainLibPath = "\(appBundledToolchainRootPath)/lib"
    public static let supportDirectoryPath = "/Library/Application Support/NTFSAccess"
    public static let daemonSettingsPath = "\(supportDirectoryPath)/daemon-settings.plist"
    public static let managedToolchainRootPath = "/Library/NTFSAccess/toolchain"
    public static let managedToolchainBinPath = "\(managedToolchainRootPath)/bin"
    public static let managedToolchainSbinPath = "\(managedToolchainRootPath)/sbin"
    public static let formatterBundleName = "ntfsaccess.fs"
    public static let formatterBundlePath = "/Library/Filesystems/\(formatterBundleName)"
    public static let formatterInfoPlistPath = "\(formatterBundlePath)/Contents/Info.plist"
    public static let formatterResourcesPath = "\(formatterBundlePath)/Contents/Resources"
    public static let formatterPersonalityName = "NTFS Access"
    public static let formatterUserVisibleName = "Windows NT File System (NTFS Access)"
}
