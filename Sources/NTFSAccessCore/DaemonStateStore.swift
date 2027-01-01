import Foundation
import NTFSAccessShared

public final class DaemonStateStore {
    private let queue = DispatchQueue(label: "com.ntfsaccess.mountd.state")
    private let daemonInstanceIdentifier: String

    private var serviceState = ServiceStateDTO(
        health: .unavailable,
        managedVolumeCount: 0,
        degradedVolumeCount: 0,
        lastError: "service starting",
        updatedAt: Date(),
        notificationsEnabled: true,
        durabilityModeRawValue: MountDurabilityMode.defaultMode.sharedRawValue
    )

    private var volumeStates: [String: VolumeStateDTO] = [:]
    private var sortedVolumeStates: [VolumeStateDTO] = []
    private var durabilityMode: MountDurabilityMode = MountDurabilityMode.defaultMode
    private var generation: Int64 = 0

    public init(
        notificationsEnabled: Bool = true,
        durabilityMode: MountDurabilityMode = MountDurabilityMode.defaultMode,
        daemonInstanceIdentifier: String = UUID().uuidString
    ) {
        self.daemonInstanceIdentifier = daemonInstanceIdentifier
        self.durabilityMode = durabilityMode
        serviceState = ServiceStateDTO(
            health: .unavailable,
            managedVolumeCount: 0,
            degradedVolumeCount: 0,
            lastError: "service starting",
            updatedAt: Date(),
            notificationsEnabled: notificationsEnabled,
            durabilityModeRawValue: durabilityMode.sharedRawValue
        )
    }

    // Disk-change scans report volume health. They cannot confirm or clear a
    // failed physical eject. Keep that result scoped to this exact attachment.
    var resolveEjectTarget: (String, String) -> DriveEjectTarget? = DriveEjectTarget.resolve
    private var driveEjectFailures: [String: String] = [:]

    func recordDriveEjectResult(token: String, failure: String?) {
        queue.sync { driveEjectFailures[token] = failure }
    }

    public func update(from result: ReconcileResult) {
        queue.sync {
            let previousServiceState = serviceState
            let previousVolumeStates = volumeStates
            let notificationsEnabled = serviceState.notificationsEnabled
            let currentOperation = serviceState.operation
            let currentOperationStartedAt = serviceState.operationStartedAt
            let currentOperationMessage = serviceState.operationMessage
            var map: [String: VolumeStateDTO] = [:]
            var activeTokens = Set<String>()
            for volume in result.volumes {
                let target = volume.isExternal && !volume.parentWholeDisk.isEmpty
                    ? resolveEjectTarget(volume.deviceIdentifier, volume.parentWholeDisk) : nil
                if let target { activeTokens.insert(target.token) }
                let token = target?.token ?? ""
                map[volume.stableIdentity] = volume.toDTO(
                    driveEjectToken: token, driveEjectFailure: driveEjectFailures[token] ?? "")
            }
            driveEjectFailures = driveEjectFailures.filter { activeTokens.contains($0.key) }
            var nextServiceState = result.serviceState(
                notificationsEnabled: notificationsEnabled,
                durabilityMode: durabilityMode
            )
            if currentOperation != .idle || !driveEjectFailures.isEmpty {
                let driveWarning = !driveEjectFailures.isEmpty &&
                    (nextServiceState.health == .healthy || driveEjectFailures.values.contains(nextServiceState.lastError))
                nextServiceState = ServiceStateDTO(
                    health: driveWarning ? .warning : nextServiceState.health,
                    managedVolumeCount: nextServiceState.managedVolumeCount,
                    degradedVolumeCount: nextServiceState.degradedVolumeCount,
                    lastError: nextServiceState.lastError,
                    updatedAt: nextServiceState.updatedAt,
                    notificationsEnabled: nextServiceState.notificationsEnabled,
                    durabilityModeRawValue: nextServiceState.durabilityModeRawValue,
                    warningCount: nextServiceState.warningCount + driveEjectFailures.count,
                    lastWarning: driveEjectFailures.values.sorted().first ?? nextServiceState.lastWarning,
                    operation: currentOperation,
                    operationStartedAt: currentOperationStartedAt,
                    operationMessage: currentOperationMessage
                )
            }

            guard !(equivalentServiceState(previousServiceState, to: nextServiceState)
                    && equivalentVolumeStates(previousVolumeStates, to: map)) else {
                return
            }

            serviceState = nextServiceState
            volumeStates = map
            sortedVolumeStates = map.values.sorted { $0.stableIdentity < $1.stableIdentity }
            generation += 1
        }
    }

    private func equivalentServiceState(_ lhs: ServiceStateDTO, to rhs: ServiceStateDTO) -> Bool {
        lhs.healthRawValue == rhs.healthRawValue
            && lhs.managedVolumeCount == rhs.managedVolumeCount
            && lhs.degradedVolumeCount == rhs.degradedVolumeCount
            && lhs.lastError == rhs.lastError
            && lhs.notificationsEnabled == rhs.notificationsEnabled
            && lhs.durabilityModeRawValue == rhs.durabilityModeRawValue
            && lhs.warningCount == rhs.warningCount
            && lhs.lastWarning == rhs.lastWarning
            && lhs.operationRawValue == rhs.operationRawValue
            && lhs.operationStartedAt == rhs.operationStartedAt
            && lhs.operationMessage == rhs.operationMessage
    }

    private func equivalentVolumeStates(
        _ lhs: [String: VolumeStateDTO],
        to rhs: [String: VolumeStateDTO]
    ) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }

        for (identity, left) in lhs {
            guard let right = rhs[identity],
                  left.deviceIdentifier == right.deviceIdentifier,
                  left.stableIdentity == right.stableIdentity,
                  left.parentWholeDisk == right.parentWholeDisk,
                  left.parentWholeDiskName == right.parentWholeDiskName,
                  left.driveEjectToken == right.driveEjectToken,
                  left.driveEjectFailure == right.driveEjectFailure,
                  left.volumeName == right.volumeName,
                  left.mountPoint == right.mountPoint,
                  left.isExternal == right.isExternal,
                  left.modeRawValue == right.modeRawValue,
                  left.reason == right.reason,
                  left.presentationStateRawValue == right.presentationStateRawValue,
                  left.statusColorRawValue == right.statusColorRawValue,
                  left.primaryActionRawValue == right.primaryActionRawValue,
                  left.isActionable == right.isActionable else {
                return false
            }
        }
        return true
    }

    public func markError(_ message: String) {
        queue.sync {
            serviceState = ServiceStateDTO(
                health: .error,
                managedVolumeCount: serviceState.managedVolumeCount,
                degradedVolumeCount: serviceState.degradedVolumeCount,
                lastError: message,
                updatedAt: Date(),
                notificationsEnabled: serviceState.notificationsEnabled,
                durabilityModeRawValue: durabilityMode.sharedRawValue,
                warningCount: serviceState.warningCount,
                lastWarning: serviceState.lastWarning,
                operation: serviceState.operation,
                operationStartedAt: serviceState.operationStartedAt,
                operationMessage: serviceState.operationMessage
            )
            generation += 1
        }
    }

    public func setNotificationsEnabled(_ enabled: Bool) {
        queue.sync {
            serviceState = ServiceStateDTO(
                health: serviceState.health,
                managedVolumeCount: serviceState.managedVolumeCount,
                degradedVolumeCount: serviceState.degradedVolumeCount,
                lastError: serviceState.lastError,
                updatedAt: Date(),
                notificationsEnabled: enabled,
                durabilityModeRawValue: durabilityMode.sharedRawValue,
                warningCount: serviceState.warningCount,
                lastWarning: serviceState.lastWarning,
                operation: serviceState.operation,
                operationStartedAt: serviceState.operationStartedAt,
                operationMessage: serviceState.operationMessage
            )
            generation += 1
        }
    }

    public func setDurabilityMode(_ mode: MountDurabilityMode) {
        queue.sync {
            durabilityMode = mode
            serviceState = ServiceStateDTO(
                health: serviceState.health,
                managedVolumeCount: serviceState.managedVolumeCount,
                degradedVolumeCount: serviceState.degradedVolumeCount,
                lastError: serviceState.lastError,
                updatedAt: Date(),
                notificationsEnabled: serviceState.notificationsEnabled,
                durabilityModeRawValue: mode.sharedRawValue,
                warningCount: serviceState.warningCount,
                lastWarning: serviceState.lastWarning,
                operation: serviceState.operation,
                operationStartedAt: serviceState.operationStartedAt,
                operationMessage: serviceState.operationMessage
            )
            generation += 1
        }
    }

    public func beginOperation(_ operation: ServiceOperationRaw, message: String) {
        queue.sync {
            serviceState = ServiceStateDTO(
                health: serviceState.health,
                managedVolumeCount: serviceState.managedVolumeCount,
                degradedVolumeCount: serviceState.degradedVolumeCount,
                lastError: serviceState.lastError,
                updatedAt: Date(),
                notificationsEnabled: serviceState.notificationsEnabled,
                durabilityModeRawValue: durabilityMode.sharedRawValue,
                warningCount: serviceState.warningCount,
                lastWarning: serviceState.lastWarning,
                operation: operation,
                operationStartedAt: Date(),
                operationMessage: message
            )
            generation += 1
        }
    }

    public func finishOperation(message: String = "") {
        queue.sync {
            serviceState = ServiceStateDTO(
                health: serviceState.health,
                managedVolumeCount: serviceState.managedVolumeCount,
                degradedVolumeCount: serviceState.degradedVolumeCount,
                lastError: serviceState.lastError,
                updatedAt: Date(),
                notificationsEnabled: serviceState.notificationsEnabled,
                durabilityModeRawValue: durabilityMode.sharedRawValue,
                warningCount: serviceState.warningCount,
                lastWarning: serviceState.lastWarning,
                operation: .idle,
                operationStartedAt: nil,
                operationMessage: message
            )
            generation += 1
        }
    }

    public func currentDashboardState() -> DashboardStateDTO {
        queue.sync {
            DashboardStateDTO(
                daemonInstanceIdentifier: daemonInstanceIdentifier,
                generation: generation,
                serviceState: serviceState,
                volumeStates: sortedVolumeStates
            )
        }
    }

    public func currentServiceState() -> ServiceStateDTO {
        queue.sync { serviceState }
    }

    public func currentVolumeStates() -> [VolumeStateDTO] {
        queue.sync { sortedVolumeStates }
    }
}
