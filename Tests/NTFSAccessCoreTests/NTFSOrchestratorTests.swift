@testable import NTFSAccessCore
import NTFSAccessShared
import XCTest

final class NTFSOrchestratorTests: XCTestCase {
    func testBoundSafetyMounterAvoidsUnboundProbeBeforeReadWriteMount() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: false, reason: "unbound probe must not run"))
        let mounter = BoundSafetyFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy, result.lastError)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(probe.deviceNodes, [])
        XCTAssertEqual(mounter.boundSafetyCallCount, 1)
    }

    func testDependencyReportIsReusedUntilTTLExpires() {
        let mounted = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Other",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: mounted)
        var dependencyChecks = 0
        var currentTime = Date(timeIntervalSince1970: 1_000)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: {
                dependencyChecks += 1
                return Self.readyDependencies()
            },
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            now: { currentTime }
        )

        let firstResult = orchestrator.reconcile()
        let secondResult = orchestrator.reconcile()
        XCTAssertEqual(firstResult.health, .healthy, firstResult.lastError)
        XCTAssertEqual(secondResult.health, .healthy, secondResult.lastError)
        XCTAssertEqual(dependencyChecks, 1)

        currentTime = currentTime.addingTimeInterval(61)
        _ = orchestrator.reconcile()
        XCTAssertEqual(dependencyChecks, 2)
    }

    func testMountedFingerprintAvoidsDefaultMountPathExistenceProbe() {
        let mounted = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/Other",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: mounted)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy, result.lastError)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
    }

    func testMissingMountedFingerprintStillUsesMountPathExistenceProbe() {
        let mounted = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/Other",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: mounted)
        scanner.unavailableFingerprintMountPoints.insert(mounted.mountPoint ?? "")
        var mountPathExistenceChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in
                mountPathExistenceChecks += 1
                return true
            },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy, result.lastError)
        XCTAssertGreaterThan(mountPathExistenceChecks, 0)
    }

    func testDiskEventInvalidatesDependencyReportCache() {
        let mounted = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Other",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: mounted)
        var dependencyChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: {
                dependencyChecks += 1
                return Self.readyDependencies()
            },
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            dependencyReportCacheTTL: 3_600
        )

        _ = orchestrator.reconcile()
        _ = orchestrator.reconcile()
        XCTAssertEqual(dependencyChecks, 1)

        orchestrator.invalidateWriteProbeCache()
        _ = orchestrator.reconcile()
        XCTAssertEqual(dependencyChecks, 2)
    }

    func testMountMutationForcesFreshDependencyReport() {
        let unmounted = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: unmounted)
        var dependencyChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: {
                dependencyChecks += 1
                return Self.readyDependencies()
            },
            dependencyReportCacheTTL: 3_600
        )

        _ = orchestrator.reconcile()
        XCTAssertGreaterThanOrEqual(dependencyChecks, 2)
    }

    func testMutationDependencyReportIsSharedAcrossVolumesInOneReconcile() {
        let first = DiskVolume.testVolume(
            deviceIdentifier: "disk4s1",
            volumeName: "First",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let second = DiskVolume.testVolume(
            deviceIdentifier: "disk4s2",
            volumeName: "Second",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [first, second])
        var dependencyChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: {
                dependencyChecks += 1
                return Self.dependenciesWithoutRegisteredFormatter()
            },
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            dependencyReportCacheTTL: 3_600
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy, result.lastError)
        XCTAssertEqual(result.volumes.map(\.mode), [.readWrite, .readWrite])
        XCTAssertEqual(dependencyChecks, 2)
    }

    func testMutationDependencyReportIsRefreshedAfterAFailedVolumeMutation() {
        let first = DiskVolume.testVolume(
            deviceIdentifier: "disk4s1",
            volumeName: "First",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let second = DiskVolume.testVolume(
            deviceIdentifier: "disk4s2",
            volumeName: "Second",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [first, second])
        let mounter = FakeMounter(scanner: scanner)
        let failure = AppError(message: "simulated writable mount failure")
        mounter.mountReadWriteFailuresRemaining = 1
        mounter.mountReadOnlyError = failure
        mounter.mountNativeReadOnlyError = failure
        var dependencyChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: {
                dependencyChecks += 1
                return Self.dependenciesWithoutRegisteredFormatter()
            },
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            dependencyReportCacheTTL: 3_600
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.volumes.count, 2)
        XCTAssertEqual(dependencyChecks, 3)
    }

    func testResetRetryStateClearsMounterTerminalFailureCircuit() {
        let scanner = FakeDiskScanner(volume: .testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        ))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            dependencyCheck: Self.readyDependencies
        )

        orchestrator.resetRetryState()
        orchestrator.resetRetryState(for: "disk4s1")

        XCTAssertEqual(mounter.resetMountFailureCircuitCallCount, 2)
    }

    func testRetryBackoffUsesInjectedClockForBothRegistrationAndEligibility() {
        var currentDate = Date(timeIntervalSince1970: 100)
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let failure = AppError(message: "mount failed")
        mounter.mountRegisteredPersonalityError = failure
        mounter.mountReadWriteError = failure
        mounter.mountReadOnlyError = failure
        mounter.mountNativeReadOnlyError = failure
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in false },
            managedMountPointIsActive: { _ in false },
            now: { currentDate }
        )

        _ = orchestrator.reconcile()
        let callsAfterFirstFailure = mounter.calls.count
        _ = orchestrator.reconcile()
        XCTAssertEqual(mounter.calls.count, callsAfterFirstFailure)

        currentDate = currentDate.addingTimeInterval(2)
        _ = orchestrator.reconcile()
        XCTAssertGreaterThan(mounter.calls.count, callsAfterFirstFailure)
    }

    func testEjectWithoutVisibleMountBlocksOnPendingWorkerAndCanRetry() {
        let mounted = DiskVolume.testVolume(
            diskUUID: "EJECT-PENDING-UUID", filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
            mountPoint: "/Volumes/OriginalName", isMounted: true, isWritable: true
        )
        let scanner = FakeDiskScanner(volume: mounted)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies, mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )
        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        scanner.volume = mounted.copy(mountPoint: nil, isMounted: false, isWritable: false)
        scanner.mountedFingerprintResolver = { _ in nil }
        mounter.workerExitError = NTFSWorkerExitError.timedOut(deviceIdentifier: "disk4s1", pids: [111])

        let pending = orchestrator.ejectVolume(stableIdentity: mounted.stableIdentity)
        XCTAssertTrue(pending.lastError.contains("final flush"), pending.lastError)
        XCTAssertEqual(mounter.workerExitVolumes.last?.mountPoint, mounted.mountPoint)
        XCTAssertFalse(pending.volumes.first?.reason.contains("User ejected") ?? true)
        XCTAssertTrue(mounter.calls.isEmpty)

        mounter.workerExitError = nil
        let completed = orchestrator.ejectVolume(stableIdentity: mounted.stableIdentity)
        XCTAssertEqual(completed.lastError, "")
        XCTAssertEqual(completed.volumes.first?.mode, .unmounted)
        XCTAssertEqual(mounter.workerExitVolumes.count, 2)
        XCTAssertTrue(mounter.calls.isEmpty)
    }

    func testPendingRegisteredWorkerDoesNotFallBackToDirectOrNativeMount() {
        let scanner = FakeDiskScanner(volume: .testVolume(
            filesystemType: "ntfs", filesystemName: "Windows NT Filesystem",
            mountPoint: nil, isMounted: false, isWritable: false
        ))
        let mounter = FakeMounter(scanner: scanner)
        mounter.mountRegisteredPersonalityError = NTFSWorkerExitError.timedOut(deviceIdentifier: "disk4s1", pids: [111])
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in false }, managedMountPointIsActive: { _ in false }
        )

        let result = orchestrator.reconcile()

        XCTAssertTrue(result.lastError.contains("final flush"), result.lastError)
        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertFalse(scanner.volume.isMounted)
    }

    func testEjectWaitsForDelayedUnmountConfirmation() {
        let mounted = DiskVolume.testVolume(
            diskUUID: "EJECT-DELAYED-UUID",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let unmounted = mounted.copy(mountPoint: nil, isMounted: false, isWritable: false)
        let scanner = FakeDiskScanner(volume: mounted)
        let mounter = FakeMounter(scanner: scanner)
        var sleeps: [TimeInterval] = []
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            ejectConfirmationTimeout: 1,
            ejectConfirmationPollInterval: 0.01,
            sleep: { sleeps.append($0) }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        scanner.infoSequences[mounted.deviceIdentifier] = [mounted, unmounted]
        let expectedFingerprint = MountedFilesystemFingerprint(
            source: mounted.deviceNode,
            target: mounted.mountPoint ?? "",
            filesystemType: mounted.filesystemType ?? "macfuse",
            fsid0: 701,
            fsid1: 702
        )
        var fingerprintReads = 0
        scanner.mountedFingerprintResolver = { _ in
            fingerprintReads += 1
            return fingerprintReads == 1 ? expectedFingerprint : nil
        }

        let result = orchestrator.ejectVolume(stableIdentity: mounted.stableIdentity)

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,false)"])
        XCTAssertEqual(sleeps.count, 1)
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
    }

    func testEjectRejectsReplacementThatReusesBSDNode() {
        let original = DiskVolume.testVolume(
            diskUUID: "ORIGINAL-EJECT-UUID",
            physicalDriveIdentity: "original-eject-drive",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let replacement = DiskVolume.testVolume(
            deviceIdentifier: original.deviceIdentifier,
            diskUUID: "REPLACEMENT-EJECT-UUID",
            physicalDriveIdentity: "replacement-eject-drive",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: original.mountPoint,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: original)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        _ = orchestrator.reconcile()
        scanner.volume = replacement
        mounter.calls.removeAll()

        let result = orchestrator.ejectVolume(stableIdentity: original.stableIdentity)

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(result.health, .error)
        XCTAssertTrue(result.lastError.contains("refusing to eject a different device"), result.lastError)
    }

    func testScanFailureWithChangedMountFingerprintDoesNotRetainGreenState() {
        let mountPoint = "/Volumes/Passport"
        let volume = DiskVolume.testVolume(
            diskUUID: "FINGERPRINT-ORIGINAL-UUID",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: mountPoint,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            registeredMountFailureCooldown: 0
        )

        _ = orchestrator.reconcile()
        scanner.mountedFingerprintOverrides[mountPoint] = MountedFilesystemFingerprint(
            source: volume.deviceNode,
            target: mountPoint,
            filesystemType: "ntfsaccess",
            fsid0: 999,
            fsid1: 1000
        )
        scanner.listError = AppError(message: "temporary disk scan failure")
        scanner.infoError = AppError(message: "temporary direct disk info failure")

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .warning)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertTrue(result.volumes.first?.reason.contains("fingerprint") == true)
        XCTAssertEqual(result.volumes.first?.toDTO().presentationState, .readWriteWarning)
        XCTAssertEqual(result.volumes.first?.toDTO().primaryAction, .rescan)
    }

    func testVolumeDTOMapsReadWriteVolumeToGreenOpenInFinderState() {
        let transition = Date(timeIntervalSince1970: 1_000)
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            stableIdentity: "volumeuuid-green",
            volumeName: "Passport",
            mountPoint: "/Volumes/Passport",
            isExternal: true,
            mode: .readWrite,
            reason: "",
            lastTransitionAt: transition
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .readWriteVerified)
        XCTAssertEqual(dto.statusColor, .green)
        XCTAssertEqual(dto.primaryAction, .openInFinder)
        XCTAssertFalse(dto.isActionable)
        XCTAssertEqual(dto.lastCheckedAt, transition)
    }

    func testVolumeDTOMapsReadWriteWarningToYellowRescanState() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "/Volumes/Passport",
            isExternal: true,
            mode: .readWrite,
            reason: "retaining the last verified NTFS Access read-write state after transient scan failure",
            lastTransitionAt: Date(timeIntervalSince1970: 1_001)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .readWriteWarning)
        XCTAssertEqual(dto.statusColor, .yellow)
        XCTAssertEqual(dto.primaryAction, .rescan)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsReadOnlyFallbackToYellowWritableTakeoverState() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isExternal: true,
            mode: .readOnly,
            reason: "mounted read-only fallback after writable NTFS Access mount failed",
            lastTransitionAt: Date(timeIntervalSince1970: 1_002)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .readOnlyFallback)
        XCTAssertEqual(dto.statusColor, .yellow)
        XCTAssertEqual(dto.primaryAction, .retryWritableTakeover)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsNativeReadOnlyToYellowWritableTakeoverState() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "/Volumes/Passport",
            isExternal: true,
            mode: .readOnly,
            reason: "restored native macOS read-only mount after writable takeover failed",
            lastTransitionAt: Date(timeIntervalSince1970: 1_003)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .nativeReadOnly)
        XCTAssertEqual(dto.statusColor, .yellow)
        XCTAssertEqual(dto.primaryAction, .retryWritableTakeover)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsRawAccessDeniedToRedFullDiskAccessState() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "",
            isExternal: true,
            mode: .unmounted,
            reason: "Error opening '/dev/disk4s1': Operation not permitted",
            lastTransitionAt: Date(timeIntervalSince1970: 1_004)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .rawAccessDenied)
        XCTAssertEqual(dto.statusColor, .red)
        XCTAssertEqual(dto.primaryAction, .openFullDiskAccess)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsRawDeniedNativeReadOnlyFallbackToRetryWritableTakeover() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "/Volumes/Passport",
            isExternal: true,
            mode: .readOnly,
            reason: "Native macOS read-only mount retained because raw disk access is not authorized. Grant Full Disk Access to NTFS Access.app, then retry.",
            lastTransitionAt: Date(timeIntervalSince1970: 1_004)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .nativeReadOnly)
        XCTAssertEqual(dto.statusColor, .yellow)
        XCTAssertEqual(dto.primaryAction, .retryWritableTakeover)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsUnsafeNTFSToRedWindowsCleanupGuidanceState() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "/Volumes/Passport",
            isExternal: true,
            mode: .readOnly,
            reason: "dirty NTFS journal; hibernated Windows session detected",
            lastTransitionAt: Date(timeIntervalSince1970: 1_005)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .unsafeNTFS)
        XCTAssertEqual(dto.statusColor, .red)
        XCTAssertEqual(dto.primaryAction, .showWindowsCleanupGuidance)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsMacFUSEUnavailableToRedGuidanceState() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "",
            isExternal: true,
            mode: .unmounted,
            reason: "macFUSE helper not available",
            lastTransitionAt: Date(timeIntervalSince1970: 1_006)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .macFUSEUnavailable)
        XCTAssertEqual(dto.statusColor, .red)
        XCTAssertEqual(dto.primaryAction, .showMacFUSEGuidance)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsPausedMacFUSEAutomaticRetriesToExplicitFix() {
        let dto = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "",
            isExternal: true,
            mode: .unmounted,
            reason: "macFUSE could not activate. Automatic retries paused to prevent repeated macOS approval dialogs.",
            lastTransitionAt: Date(timeIntervalSince1970: 1_006)
        ).toDTO()

        XCTAssertEqual(dto.presentationState, .macFUSEUnavailable)
        XCTAssertEqual(dto.statusColor, .red)
        XCTAssertEqual(dto.primaryAction, .retryMount)
        XCTAssertTrue(dto.isActionable)
    }

    func testVolumeDTOMapsDisconnectedAndScanningStatesToGray() {
        let disconnected = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            volumeName: "Passport",
            mountPoint: "",
            isExternal: true,
            mode: .unmounted,
            reason: "device disconnected",
            lastTransitionAt: Date(timeIntervalSince1970: 1_007)
        ).toDTO()
        let scanning = ManagedVolumeState(
            deviceIdentifier: "disk4s2",
            volumeName: "Passport2",
            mountPoint: "",
            isExternal: true,
            mode: .unmounted,
            reason: "scan running",
            lastTransitionAt: Date(timeIntervalSince1970: 1_008)
        ).toDTO()

        XCTAssertEqual(disconnected.presentationState, .disconnected)
        XCTAssertEqual(disconnected.statusColor, .gray)
        XCTAssertEqual(disconnected.primaryAction, .none)
        XCTAssertFalse(disconnected.isActionable)
        XCTAssertEqual(scanning.presentationState, .scanning)
        XCTAssertEqual(scanning.statusColor, .gray)
        XCTAssertEqual(scanning.primaryAction, .none)
        XCTAssertFalse(scanning.isActionable)
    }

    func testVolumeDTOMapsUserUnmountedStateToGrayRetry() {
        let state = ManagedVolumeState(
            deviceIdentifier: "disk4s1",
            stableIdentity: "volume-1",
            parentWholeDisk: "disk4",
            parentWholeDiskName: "External Drive",
            volumeName: "Passport",
            mountPoint: "",
            isExternal: true,
            mode: .unmounted,
            reason: "User unmounted this NTFS partition. Click Fix to mount it again.",
            lastTransitionAt: Date()
        ).toDTO()

        XCTAssertEqual(state.presentationState, .ejected)
        XCTAssertEqual(state.statusColor, .gray)
        XCTAssertEqual(state.primaryAction, .retryMount)
    }

    func testMountedNativeReadOnlySafeVolumeUsesRegisteredFormatterWhenRawDeviceAccessCheckIsDenied() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            rawAccessReadinessCheckInterval: 0
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
        XCTAssertEqual(result.volumes.first?.toDTO().presentationState, .readWriteVerified)
    }

    func testNativeReadOnlyRawAccessDenialIsNotRetriedOnEveryScan() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            rawAccessReadinessCheckInterval: 0
        )

        let firstResult = orchestrator.reconcile()
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.health, .degradedReadOnly)
        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1"])
        XCTAssertEqual(mounter.rawReadCheckCount, 1)
        XCTAssertEqual(mounter.calls, [])
    }

    func testNativeReadOnlyRawAccessBackoffSurvivesDiskRenumberingWhenDiskUUIDMatches() {
        let initialVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk4s1",
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let renumberedVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk9s1",
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            rawAccessReadinessCheckInterval: 60
        )

        let firstResult = orchestrator.reconcile()
        scanner.volume = renumberedVolume
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.volumes.first?.deviceIdentifier, "disk4s1")
        XCTAssertEqual(secondResult.volumes.first?.deviceIdentifier, "disk9s1")
        XCTAssertEqual(secondResult.volumes.first?.stableIdentity, "diskuuid-2D253235-C29F-4EDA-B308-13F6DB9DA6DD")
        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1", "/dev/disk9s1"])
        XCTAssertEqual(mounter.rawReadCheckCount, 1)
        XCTAssertEqual(mounter.calls, [])
    }

    func testNativeReadOnlySafetyProbeIsRevalidatedAfterCacheTTL() {
        var currentDate = Date(timeIntervalSince1970: 1_000)
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: false, reason: "dirty NTFS journal"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            now: { currentDate },
            nativeReadOnlyProbeCacheTTL: 60
        )

        _ = orchestrator.reconcile()
        _ = orchestrator.reconcile()
        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1"])

        currentDate.addTimeInterval(61)
        _ = orchestrator.reconcile()
        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1", "/dev/disk4s1"])
        XCTAssertEqual(mounter.calls, [])
    }

    func testNativeReadOnlySafetyProbeCacheInvalidatesOnExplicitRetry() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: volume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: false, reason: "dirty NTFS journal"))
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        _ = orchestrator.reconcile()
        orchestrator.invalidateWriteProbeCache()
        _ = orchestrator.reconcile()

        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1", "/dev/disk4s1"])
    }

    func testMountedNativeReadOnlySafeVolumeCanBeTakenOverWhenRawDeviceAccessIsAvailable() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            rawAccessReadinessCheckInterval: 0
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
    }

    func testNativeReadOnlyTakeoverRejectsClonedReplacementAfterUnmount() {
        let original = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            physicalDriveIdentity: "original-physical-drive",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let replacement = DiskVolume.testVolume(
            deviceIdentifier: original.deviceIdentifier,
            diskUUID: original.diskUUID,
            physicalDriveIdentity: "replacement-physical-drive",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: original)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.afterUnmount = { unmounted in
            scanner.infoSequences[unmounted.deviceIdentifier] = [unmounted, replacement]
        }
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)"])
        XCTAssertEqual(result.health, .error)
        XCTAssertNotEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertTrue(result.lastError.contains("identity changed after unmounting"), result.lastError)
    }

    func testForceUnmountRejectsForeignFilesystemAtOriginalMountPoint() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let mountPoint = volume.mountPoint ?? ""
        mounter.afterUnmount = { unmounted in
            scanner.mountedFingerprintOverrides[mountPoint] = MountedFilesystemFingerprint(
                source: "/dev/disk9s1",
                target: mountPoint,
                filesystemType: "apfs",
                fsid0: 901,
                fsid1: 902
            )
        }
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)"])
        XCTAssertEqual(result.health, .degradedReadOnly)
        XCTAssertEqual(result.volumes.first?.mode, .readOnly)
        XCTAssertTrue(result.volumes.first?.reason.contains("different filesystem") == true, result.volumes.first?.reason ?? "")
    }

    func testUnmountedMountDoesNotTrustClonedReplacementAfterMount() {
        let original = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            physicalDriveIdentity: "original-physical-drive",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let replacement = DiskVolume.testVolume(
            deviceIdentifier: original.deviceIdentifier,
            diskUUID: original.diskUUID,
            physicalDriveIdentity: "replacement-physical-drive",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-diskuuid-2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: original)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.afterWritableMount = { _ in scanner.volume = replacement }
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountReadWrite(disk4s1)"])
        XCTAssertEqual(writeProbeCount, 0)
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertTrue(result.lastError.contains("mount command returned success but volume not mounted"), result.lastError)
    }

    func testFreshDirectMountDoesNotRepeatMutationInfoRefresh() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountReadWrite(disk4s1)"])
        XCTAssertEqual(scanner.infoRequestCount, 2)
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
    }

    func testFreshMountUsesKernelStateWhenDiskutilStillReportsUnmounted() {
        let volume = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        mounter.afterWritableMount = { _ in scanner.volume = volume }
        scanner.mountedObservationResolver = { path in
            MountedFilesystemObservation(
                fingerprint: MountedFilesystemFingerprint(
                    source: volume.deviceNode, target: path,
                    filesystemType: "macfuse", fsid0: 71, fsid1: 19
                ),
                source: volume.deviceNode,
                isWritable: true
            )
        }
        var writeProbes = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { _, _ in writeProbes += 1; return .success(()) },
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(mounter.calls, ["mountReadWrite(disk4s1)"])
        XCTAssertEqual(scanner.infoRequestCount, 2)
        XCTAssertEqual(writeProbes, 1)
    }

    func testFreshMountDoesNotSubstituteForeignOrUnverifiedKernelState() {
        for (source, filesystem, target, writable) in [
            ("/dev/disk99s1", "macfuse", "expected", Optional(true)),
            ("/dev/disk4s1", "apfs", "expected", Optional(true)),
            ("/dev/disk4s1", "macfuse", "/Volumes/Other", Optional(true)),
            ("/dev/disk4s1", "macfuse", "expected", Optional<Bool>.none)
        ] {
            let volume = DiskVolume.testVolume(
                diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
                filesystemType: "ntfs", filesystemName: "Windows NT Filesystem",
                mountPoint: nil, isMounted: false, isWritable: false
            )
            let scanner = FakeDiskScanner(volume: volume)
            let mounter = FakeMounter(scanner: scanner)
            mounter.afterWritableMount = { _ in scanner.volume = volume }
            scanner.mountedObservationResolver = { path in
                MountedFilesystemObservation(
                    fingerprint: MountedFilesystemFingerprint(
                        source: source, target: target == "expected" ? path : target,
                        filesystemType: filesystem, fsid0: 71, fsid1: 19
                    ), source: source, isWritable: writable
                )
            }
            var writeProbes = 0
            let orchestrator = NTFSOrchestrator(
                scanner: scanner,
                probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
                mounter: mounter,
                mountPointWriteProbe: { _, _ in writeProbes += 1; return .success(()) },
                dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
                mountPathExists: { _ in true },
                managedMountPointIsActive: { _ in true }
            )

            let result = orchestrator.reconcile()

            XCTAssertEqual(result.volumes.first?.mode, .unmounted, "\(source), \(filesystem), \(target)")
            XCTAssertEqual(writeProbes, 0)
        }
    }

    func testRegisteredMountRejectsClonedReplacementBeforeNativeFallback() {
        let original = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            physicalDriveIdentity: "original-physical-drive",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let replacement = DiskVolume.testVolume(
            deviceIdentifier: original.deviceIdentifier,
            diskUUID: original.diskUUID,
            physicalDriveIdentity: "replacement-physical-drive",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: original)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = FakeMounter(scanner: scanner)
        mounter.afterRegisteredPersonalityMount = { _ in scanner.volume = replacement }
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(writeProbeCount, 0)
        XCTAssertEqual(result.health, .error)
        XCTAssertNotEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertTrue(result.lastError.contains("possibly replaced disk"), result.lastError)
    }

    func testNativeReadOnlyVolumeRetriesTakeoverAfterRawAccessBecomesAvailable() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = BoundSafetyFakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            rawAccessReadinessCheckInterval: 0
        )

        _ = orchestrator.reconcile()
        mounter.rawDeviceReadable = true
        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.rawReadCheckCount, 2)
        XCTAssertEqual(probe.deviceNodes, ["/dev/disk4s1"])
        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountReadWrite(disk4s1)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
    }

    func testNativeReadOnlyFallbackRetriesTakeoverAfterPreviousTakeoverFailure() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let temporaryError = AppError(message: "temporary raw disk denial")
        mounter.mountRegisteredPersonalityError = temporaryError
        mounter.mountReadWriteError = AppError(message: "temporary raw disk denial")
        mounter.mountReadOnlyError = AppError(message: "temporary raw disk denial")
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            registeredMountFailureCooldown: 0
        )

        let firstResult = orchestrator.reconcile()
        mounter.mountRegisteredPersonalityError = nil
        mounter.mountReadWriteError = nil
        mounter.mountReadOnlyError = nil
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "mountReadWrite(disk4s1)",
            "mountReadOnly(disk4s1)",
            "mountNativeReadOnly(disk4s1)",
            "unmount(disk4s1,true)",
            "mountUsingRegisteredPersonality(disk4s1,false)"
        ])
        XCTAssertEqual(firstResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.health, .healthy)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
    }

    func testUnsafeNativeReadOnlyVolumeIsRetainedWhenRawDeviceAccessIsDenied() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Unsafe",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: false, reason: "dirty NTFS journal"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let firstResult = orchestrator.reconcile()
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(firstResult.health, .degradedReadOnly)
        XCTAssertEqual(firstResult.volumes.first?.mode, .readOnly)
        XCTAssertEqual(firstResult.volumes.first?.mountPoint, "/Volumes/Unsafe")
        XCTAssertTrue(firstResult.volumes.first?.reason.contains("dirty NTFS journal") == true)
        XCTAssertEqual(secondResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readOnly)
    }

    func testUnsafeNativeReadOnlyVolumeIsRestoredWithoutRepeatedTakeoverAttemptsWhenRawDeviceAccessIsAvailable() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Unsafe",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: false, reason: "dirty NTFS journal"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let firstResult = orchestrator.reconcile()
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(firstResult.health, .degradedReadOnly)
        XCTAssertEqual(firstResult.volumes.first?.mode, .readOnly)
        XCTAssertTrue(firstResult.volumes.first?.reason.contains("dirty NTFS journal") == true)
        XCTAssertEqual(secondResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readOnly)
    }

    func testUnmountedBundleManagedSafeVolumeMountsThroughRegisteredFilesystemPersonality() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "Windows NT File System (NTFS Access)",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
        XCTAssertEqual(writeProbeCount, 1)
    }

    func testRegisteredFilesystemRootOnlyWritableResultFallsBackToDirectWritableMount() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporaryDirectory.path)
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let rootOnlyMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk4s1")
        try FileManager.default.createDirectory(at: rootOnlyMountPoint, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: rootOnlyMountPoint.path)

        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "Windows NT File System (NTFS Access)",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.registeredPersonalityMountPointOverride = rootOnlyMountPoint.path
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: MountConfiguration(mountRoot: temporaryDirectory.path),
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "unmount(disk4s1,true)",
            "mountReadWrite(disk4s1)"
        ])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/NTFSAccess-disk4s1")
    }

    func testMountedBundleManagedReadOnlySafeVolumeIsRemountedWritable() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "Windows NT File System (NTFS Access)",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.reason, "")
    }

    func testKnownManagedWritableMountReportedReadOnlyStaysReadWriteWhenUserWriteProbeSucceeds() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let firstResult = orchestrator.reconcile()
        mounter.calls.removeAll()
        scanner.volume = initialVolume.copy(mountPoint: initialVolume.mountPoint, isMounted: true, isWritable: false)

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(secondResult.health, .healthy)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
        XCTAssertEqual(secondResult.volumes.first?.reason, "")
        XCTAssertEqual(mounter.calls, [])
    }

    func testRegisteredFilesystemReadOnlyResultFallsBackToDirectWritableMount() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "Windows NT File System (NTFS Access)",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.registeredPersonalityMountsReadOnly = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "unmount(disk4s1,true)",
            "mountReadWrite(disk4s1)"
        ])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/NTFSAccess-disk4s1")
    }

    func testNativeReadOnlyNTFSVolumeTakeoverUsesRegisteredFilesystemPersonality() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            rawAccessReadinessCheckInterval: 0
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
    }

    func testNativeReadOnlyTakeoverUsesRegisteredFilesystemWhenRawWriteProbeIsDenied() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            rawAccessReadinessCheckInterval: 0
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.toDTO().presentationState, .readWriteVerified)
    }

    func testNativeReadOnlyTakeoverUsesRegisteredFilesystemWhenRawWriteProbeIsBusy() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Resource busy"
        ))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            rawAccessReadinessCheckInterval: 0
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.toDTO().presentationState, .readWriteVerified)
    }

    func testNativeReadOnlyTakeoverStopsAfterRawDiskDenialAndRestoresNativeReadOnly() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        mounter.mountRegisteredPersonalityError = AppError(
            message: "diskutil mount failed for disk4s1: Volume on disk4s1 failed to mount"
        )
        mounter.mountReadWriteError = AppError(
            message: "Mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1."
        )
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            nativeReadOnlyTakeoverRetryInterval: 300,
            rawAccessReadinessCheckInterval: 0
        )

        let firstResult = orchestrator.reconcile()
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "mountReadWrite(disk4s1)",
            "mountNativeReadOnly(disk4s1)"
        ])
        XCTAssertEqual(firstResult.health, .degradedReadOnly)
        XCTAssertEqual(firstResult.volumes.first?.mode, .readOnly)
        XCTAssertEqual(firstResult.volumes.first?.mountPoint, "/Volumes/Passport")
        XCTAssertTrue(firstResult.volumes.first?.reason.contains("macOS raw disk access policy") == true)
        XCTAssertEqual(firstResult.volumes.first?.toDTO().presentationState, .nativeReadOnly)
        XCTAssertEqual(firstResult.volumes.first?.toDTO().primaryAction, .retryWritableTakeover)
        XCTAssertEqual(secondResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readOnly)
    }

    func testNativeReadOnlyFallbackWithRegisteredFormatterRetriesWithoutRawReadability() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        mounter.mountRegisteredPersonalityError = AppError(
            message: "diskutil mount failed for disk4s1: Volume on disk4s1 failed to mount"
        )
        mounter.mountReadWriteError = AppError(
            message: "Mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1."
        )
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            nativeReadOnlyTakeoverRetryInterval: 0,
            rawAccessReadinessCheckInterval: 60,
            registeredMountFailureCooldown: 0
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        mounter.mountRegisteredPersonalityError = nil

        let retryResult = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountUsingRegisteredPersonality(disk4s1,false)"
        ])
        XCTAssertEqual(retryResult.health, .healthy)
        XCTAssertEqual(retryResult.volumes.first?.mode, .readWrite)
    }

    func testNativeReadOnlyTakeoverStopsWhenDiskutilInfoTimesOutAfterUnmount() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )
        scanner.infoErrorAfterUnmount = AppError(message: "Command timed out: /usr/sbin/diskutil info -plist /dev/disk4s1")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)"])
        XCTAssertEqual(result.health, .degradedReadOnly)
        XCTAssertEqual(result.volumes.first?.mode, .readOnly)
        XCTAssertTrue(result.volumes.first?.reason.contains("Unable to confirm") == true)
    }

    func testScanListFailureRefreshesKnownVolumeDirectlyInsteadOfLeavingStaleUnmountedState() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let firstResult = orchestrator.reconcile()
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(secondResult.health, .healthy)
        XCTAssertEqual(secondResult.lastError, "")
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
        XCTAssertEqual(secondResult.volumes.first?.mountPoint, "/Volumes/Passport")
    }

    func testScanFailureKeepsHealthyKnownStateWhenDirectRefreshAlsoGlitches() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let firstResult = orchestrator.reconcile()
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")
        scanner.infoError = AppError(message: "The data could not be read because it is not in the correct format.")

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(secondResult.health, .healthy)
        XCTAssertEqual(secondResult.lastError, "")
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
        XCTAssertEqual(secondResult.volumes.first?.mountPoint, "/Volumes/Passport")
    }

    func testScanFailureDoesNotRetainReadWriteStateWhenManagedMountPointDisappeared() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { path in path != "/Volumes/Passport" },
            managedMountPointIsActive: { _ in true }
        )

        _ = orchestrator.reconcile()
        mounter.mountRegisteredPersonalityError = AppError(message: "temporary remount failure")
        mounter.mountReadWriteError = AppError(message: "temporary remount failure")
        scanner.volume = scanner.volume.copy(mountPoint: "/Volumes/Passport", isMounted: true, isWritable: true)
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(secondResult.health, .error)
        XCTAssertEqual(secondResult.volumes.first?.mode, .unmounted)
        XCTAssertTrue(secondResult.volumes.first?.reason.contains("managed mount point is missing") == true)
        XCTAssertTrue(secondResult.volumes.first?.reason.contains("temporary remount failure") == true)
    }

    func testScanFailureDoesNotRetainCollapsedManagedMountWhenSiblingRecoveryFails() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let firstMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk13s2")
        let secondMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk13s3")
        try FileManager.default.createDirectory(at: secondMountPoint, withIntermediateDirectories: true)

        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "E933632A-F931-4AB9-8A69-FA76FA7F3725",
            volumeName: "HP_NTFS_A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: firstMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s3",
            diskUUID: "5C5AECB7-A1B0-4F8A-8B6E-C4449B7323D8",
            volumeName: "HP_NTFS_B",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: secondMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { path in path == secondMountPoint.path },
            managedMountPointIsActive: { path in path == secondMountPoint.path }
        )

        _ = orchestrator.reconcile()
        mounter.mountRegisteredPersonalityError = AppError(message: "temporary remount failure")
        mounter.mountReadWriteError = AppError(message: "temporary remount failure")
        scanner.volumes = [
            firstVolume.copy(mountPoint: firstMountPoint.path, isMounted: true, isWritable: true),
            secondVolume.copy(mountPoint: secondMountPoint.path, isMounted: true, isWritable: true)
        ]
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.managedVolumeCount, 2)
        XCTAssertEqual(result.volumes.count, 2)
        let collapsed = result.volumes.first { $0.deviceIdentifier == "disk13s2" }
        let healthy = result.volumes.first { $0.deviceIdentifier == "disk13s3" }
        XCTAssertEqual(collapsed?.mode, .unmounted)
        XCTAssertTrue(collapsed?.reason.contains("managed mount point is missing") == true)
        XCTAssertTrue(collapsed?.reason.contains("temporary remount failure") == true)
        XCTAssertEqual(healthy?.mode, .readWrite)
        XCTAssertEqual(healthy?.mountPoint, secondMountPoint.path)
    }

    func testScanFailureRetainsKnownUnmountedNTFSVolumesWhenDirectRefreshAlsoGlitches() {
        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "E933632A-F931-4AB9-8A69-FA76FA7F3725",
            volumeName: "HP_NTFS_A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s3",
            diskUUID: "5C5AECB7-A1B0-4F8A-8B6E-C4449B7323D8",
            volumeName: "HP_NTFS_B",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.mountRegisteredPersonalityError = AppError(message: "diskutil mount failed")
        mounter.mountReadWriteError = AppError(message: "temporary direct mount failure")
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in false },
            managedMountPointIsActive: { _ in false }
        )

        _ = orchestrator.reconcile()
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")
        scanner.infoError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.managedVolumeCount, 2)
        XCTAssertEqual(Set(result.volumes.map(\.deviceIdentifier)), ["disk12s2", "disk12s3"])
        XCTAssertEqual(Set(result.volumes.map(\.mode)), [.readOnly])
        XCTAssertTrue(result.lastError.contains("Scan failed"))
    }

    func testConcurrentDiskUtilityMountIsVerifiedAndKeptConnected() {
        let original = DiskVolume.testVolume(
            filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
            mountPoint: nil, isMounted: false, isWritable: false
        )
        let scanner = FakeDiskScanner(volume: original)
        let mounter = FakeMounter(scanner: scanner)
        mounter.beforeRegisteredFailure = {
            scanner.volume = original.copy(mountPoint: "/Volumes/Shared", isMounted: true, isWritable: true)
        }
        mounter.mountRegisteredPersonalityError = AppError(message: "Mount target changed while binding")
        var probed = [String]()
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { path, _ in probed.append(path); return .success(()) },
            dependencyCheck: Self.readyDependencies
        )
        let result = orchestrator.reconcile()
        XCTAssertEqual(result.volumes.first?.mode, .readWrite, result.lastError)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Shared")
        XCTAssertEqual(probed, ["/Volumes/Shared"])
        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
    }

    func testRegisteredMountFailureUsesDirectPathDuringCooldownAndRetriesAfterExpiry() {
        var currentDate = Date(timeIntervalSince1970: 1_000)
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "Windows NT File System (NTFS Access)",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.mountRegisteredPersonalityError = AppError(message: "diskutil mount failed")
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            now: { currentDate },
            registeredMountFailureCooldown: 600
        )

        let firstResult = orchestrator.reconcile()
        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(mounter.calls, [
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "mountReadWrite(disk4s1)"
        ])

        scanner.volume = initialVolume
        mounter.calls.removeAll()
        let cooledDownResult = orchestrator.reconcile()
        XCTAssertEqual(cooledDownResult.health, .healthy)
        XCTAssertEqual(mounter.calls, ["mountReadWrite(disk4s1)"])

        currentDate = currentDate.addingTimeInterval(601)
        scanner.volume = initialVolume
        mounter.calls.removeAll()
        let retriedResult = orchestrator.reconcile()
        XCTAssertEqual(retriedResult.health, .healthy)
        XCTAssertEqual(mounter.calls, [
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "mountReadWrite(disk4s1)"
        ])
    }

    func testRegisteredMountCooldownDoesNotOutliveDetachedVolume() {
        let original = DiskVolume.testVolume(
            filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
            mountPoint: nil, isMounted: false, isWritable: false
        )
        let scanner = FakeDiskScanner(volume: original)
        let mounter = FakeMounter(scanner: scanner)
        mounter.mountRegisteredPersonalityError = AppError(message: "temporary failure")
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies, mountPathExists: { _ in false },
            managedMountPointIsActive: { _ in false }, registeredMountFailureCooldown: 600
        )
        _ = orchestrator.reconcile()
        XCTAssertTrue(mounter.calls.contains("mountReadWrite(disk4s1)"))
        scanner.volumes = []
        XCTAssertTrue(orchestrator.reconcile().volumes.isEmpty)

        scanner.volumes = [original]
        mounter.calls.removeAll()
        mounter.mountRegisteredPersonalityError = nil
        _ = orchestrator.reconcile()
        XCTAssertEqual(mounter.calls.first, "mountUsingRegisteredPersonality(disk4s1,false)")
    }

    func testTargetedRefreshDoesNotKeepMissingSiblingGreen() throws {
        var missingPath: String?
        let scanner = FakeDiskScanner(volumes: [1, 2].map { index in
            DiskVolume.testVolume(
                deviceIdentifier: "disk4s\(index)", diskUUID: "CHECK-\(index)", parentWholeDisk: "disk4",
                volumeName: "Part\(index)", filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
                mountPoint: "/Volumes/Part\(index)", isMounted: true, isWritable: true
            )
        })
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies, mountPathExists: { $0 != missingPath },
            managedMountPointIsActive: { $0 != missingPath }
        )
        let initial = orchestrator.reconcile()
        XCTAssertEqual(initial.health, .healthy)
        let sibling = try XCTUnwrap(initial.volumes.last)
        missingPath = sibling.mountPoint
        let result = orchestrator.reconcileKnownVolume(stableIdentity: "disk4s1")
        let missing = try XCTUnwrap(result.volumes.first { $0.stableIdentity == sibling.stableIdentity })
        XCTAssertEqual(missing.mode, .unmounted)
        XCTAssertEqual(result.health, .error)
        XCTAssertTrue(mounter.calls.isEmpty)
    }

    func testScanFailureDoesNotRetainReadWriteStateWhenManagedMountPointIsOnlyAStaleDirectory() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { path in path == "/Volumes/Passport" },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        mounter.mountRegisteredPersonalityError = AppError(message: "temporary remount failure")
        mounter.mountReadWriteError = AppError(message: "temporary remount failure")
        scanner.volume = scanner.volume.copy(mountPoint: "/Volumes/Passport", isMounted: true, isWritable: true)
        activeMount = false
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(secondResult.health, .error)
        XCTAssertEqual(secondResult.volumes.first?.mode, .unmounted)
        XCTAssertTrue(secondResult.volumes.first?.reason.contains("active filesystem mount") == true)
        XCTAssertTrue(secondResult.volumes.first?.reason.contains("temporary remount failure") == true)
    }

    func testScanFailureRecoversCollapsedKnownManagedMountAfterCurrentIdentityRefresh() {
        let initialVolume = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        var mountPathExistsCalls = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in
                mountPathExistsCalls += 1
                return true
            },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        mountPathExistsCalls = 0
        mounter.calls.removeAll()
        activeMount = false
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountReadWrite(disk4s1)"])
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/NTFSAccess-diskuuid-2D253235-C29F-4EDA-B308-13F6DB9DA6DD")
    }

    func testScanFailureDoesNotRetainCollapsedManagedMountWhenDirectIdentityCannotBeVerified() {
        let initialVolume = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        var mountPathExistsCalls = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in
                mountPathExistsCalls += 1
                return true
            },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        mountPathExistsCalls = 0
        mounter.calls.removeAll()
        activeMount = false
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")
        scanner.infoError = AppError(message: "disk info unavailable")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.warningCount, 0)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertTrue(result.lastError.contains("disk info unavailable"), result.lastError)
        XCTAssertEqual(mountPathExistsCalls, 1)
    }

    func testRepeatedDiskutilTimeoutScanFailureDoesNotRecoverWithoutDirectIdentityRefresh() {
        let initialVolume = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        activeMount = false
        scanner.listError = AppError(message: "Command timed out: /usr/sbin/diskutil list -plist")
        scanner.infoError = AppError(message: "Command timed out: /usr/sbin/diskutil info -plist /dev/disk4s1")

        let warningResult = orchestrator.reconcile()
        let result = orchestrator.reconcile()

        XCTAssertEqual(warningResult.health, .error)
        XCTAssertEqual(warningResult.volumes.first?.mode, .unmounted)
        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertEqual(result.volumes.first?.stableIdentity, "diskuuid-2D253235-C29F-4EDA-B308-13F6DB9DA6DD")
        XCTAssertTrue(result.lastError.contains("Command timed out") == true, result.lastError)
    }

    func testUnmountedWritableMountSuccessWithInfoRefreshFailureDoesNotReportHealthy() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )
        scanner.infoErrorAfterWritableMount = AppError(message: "diskutil info unavailable after mount")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountReadWrite(disk4s1)"])
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertTrue(result.lastError.contains("mount command returned success but volume not mounted") == true, result.lastError)
    }

    func testUnmountedListSnapshotIsNotMountedWhenFreshIdentityLookupFails() {
        let initialVolume = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        scanner.infoError = AppError(message: "diskutil info unavailable for fresh identity check")
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(probe.deviceNodes, [])
        XCTAssertEqual(result.health, .error)
        XCTAssertTrue(result.lastError.contains("fresh identity check"), result.lastError)
    }

    func testUnmountedWritableMountWithInfoRefreshFailureDoesNotTrustActiveMountProbe() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let expectedMountPoint = "/Volumes/NTFSAccess-disk4s1"
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { $0 == expectedMountPoint },
            managedMountPointIsActive: { $0 == expectedMountPoint }
        )
        scanner.infoErrorAfterWritableMount = AppError(message: "diskutil info unavailable after mount")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountReadWrite(disk4s1)"])
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertEqual(result.volumes.first?.mountPoint, expectedMountPoint)
    }

    func testMountedWritableVolumeWithUserPermissionFailureReportsWarning() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: { _, _ in .failure(AppError(message: "Permission denied (EACCES)")) },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountUsingRegisteredPersonality(disk4s1,false)"
        ])
        XCTAssertEqual(result.health, .warning)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertTrue(result.volumes.first?.reason.contains("permissions or ACLs") == true, result.volumes.first?.reason ?? "")
    }

    func testKnownManagedWritableMountRetainsReadWriteAcrossTransientWriteProbeTimeout() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var shouldTimeout = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                shouldTimeout
                    ? .failure(AppError(message: "Command timed out while waiting for /bin/launchctl asuser write probe"))
                    : .success(())
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            writeProbeRevalidationInterval: 0
        )

        let firstResult = orchestrator.reconcile()
        mounter.calls.removeAll()
        shouldTimeout = true
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(firstResult.volumes.first?.mode, .readWrite)
        XCTAssertEqual(secondResult.health, .warning)
        XCTAssertEqual(secondResult.warningCount, 1)
        XCTAssertTrue(secondResult.lastWarning.contains("retaining the last verified NTFS Access read-write state"), secondResult.lastWarning)
        XCTAssertEqual(secondResult.degradedVolumeCount, 0)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
        XCTAssertTrue(secondResult.volumes.first?.reason.contains("retaining the last verified NTFS Access read-write state") == true, secondResult.volumes.first?.reason ?? "")
        XCTAssertEqual(mounter.calls, [])
    }

    func testTransientWriteProbeTimeoutReusesOneMountObservation() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/Other",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        var shouldTimeout = false
        var mountPathExistenceChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: { _, _ in
                shouldTimeout
                    ? .failure(AppError(message: "Command timed out while waiting for write probe"))
                    : .success(())
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in
                mountPathExistenceChecks += 1
                return true
            },
            managedMountPointIsActive: { _ in true },
            writeProbeRevalidationInterval: 0
        )

        _ = orchestrator.reconcile()
        shouldTimeout = true
        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .warning, result.lastError)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(mountPathExistenceChecks, 2)
        XCTAssertEqual(scanner.mountedObservationRequestCount, 2)
    }

    func testFullWritableVolumeIsReportedAsReadWriteWarningNotReadOnly() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/gg",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                .failure(AppError(message: "No space left on device (ENOSPC)"))
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .warning)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertTrue(result.volumes.first?.reason.contains("no free space") == true)
        XCTAssertEqual(mounter.calls, [])
    }

    func testSuccessfulWriteProbeIsReusedUntilRevalidationIntervalExpires() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/gg",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        var currentTime = Date(timeIntervalSince1970: 1_000)
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            now: { currentTime },
            writeProbeRevalidationInterval: 60
        )

        XCTAssertEqual(orchestrator.reconcile().health, .healthy)
        currentTime.addTimeInterval(30)
        XCTAssertEqual(orchestrator.reconcile().health, .healthy)
        XCTAssertEqual(writeProbeCount, 1)

        currentTime.addTimeInterval(31)
        XCTAssertEqual(orchestrator.reconcile().health, .healthy)
        XCTAssertEqual(writeProbeCount, 2)
    }

    func testMountedStateObservationIsSharedWithinOneReconcile() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/gg",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            writeProbeRevalidationInterval: 3_600
        )

        XCTAssertEqual(orchestrator.reconcile().health, .healthy)
        XCTAssertEqual(scanner.mountedSourceRequests.count, 0)
        XCTAssertEqual(scanner.mountedFingerprintRequestCount, 1)

        XCTAssertEqual(orchestrator.reconcile().health, .healthy)
        XCTAssertEqual(scanner.mountedSourceRequests.count, 0)
        XCTAssertEqual(scanner.mountedFingerprintRequestCount, 2)
    }

    func testMountObservationUsesCombinedScannerProbe() {
        let mountPoint = "/Volumes/gg"
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: mountPoint,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        scanner.mountedObservationResolver = { point in
            XCTAssertEqual(point, mountPoint)
            return MountedFilesystemObservation(
                fingerprint: MountedFilesystemFingerprint(
                    source: volume.deviceNode,
                    target: mountPoint,
                    filesystemType: "ntfsaccess",
                    fsid0: 17,
                    fsid1: 37
                ),
                source: volume.deviceNode
            )
        }
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy, result.lastError)
        XCTAssertEqual(scanner.mountedObservationRequestCount, 1)
        XCTAssertEqual(scanner.mountedFingerprintRequestCount, 0)
        XCTAssertEqual(scanner.mountedSourceRequests.count, 0)
    }

    func testCachedWriteProbeIsRejectedWhenMountSourceChanges() {
        let mountPoint = "/Volumes/gg"
        let volume = DiskVolume.testVolume(
            diskUUID: "2D253235-C29F-4EDA-B308-13F6DB9DA6DD",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: mountPoint,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            writeProbeRevalidationInterval: 3_600
        )

        XCTAssertEqual(orchestrator.reconcile().health, .healthy)
        XCTAssertEqual(writeProbeCount, 1)

        scanner.mountedFingerprintOverrides[mountPoint] = MountedFilesystemFingerprint(
            source: "/dev/disk9s1",
            target: mountPoint,
            filesystemType: "ntfsaccess",
            fsid0: 17,
            fsid1: 37
        )
        mounter.mountRegisteredPersonalityError = AppError(message: "replacement source must not be probed")
        mounter.mountReadWriteError = AppError(message: "replacement source must not be probed")
        let result = orchestrator.reconcile()

        XCTAssertEqual(scanner.mountedSourceRequests.count, 0)
        XCTAssertEqual(writeProbeCount, 1)
        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertTrue(result.lastError.contains("different filesystem"), result.lastError)
    }

    func testExplicitReadOnlyWriteFailureRemainsReadOnly() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/gg",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                .failure(AppError(message: "Read-only file system (EROFS)"))
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .degradedReadOnly)
        XCTAssertEqual(result.volumes.first?.mode, .readOnly)
        XCTAssertTrue(result.volumes.first?.reason.contains("EROFS") == true)
        XCTAssertEqual(mounter.calls, [])
    }

    func testDuplicateVolumeUUIDsUseLayoutDisambiguatedMountIdentities() {
        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            volumeUUID: "1A2B3C4D-1111-2222-3333-444455556666",
            parentWholeDisk: "disk12",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Clone",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            volumeUUID: "1A2B3C4D-1111-2222-3333-444455556666",
            parentWholeDisk: "disk13",
            partitionMapPartitionOffset: 2_097_152,
            size: 4_000_000_000,
            volumeName: "Clone",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.count, 2)
        XCTAssertEqual(Set(result.volumes.map(\.mode)), [.readWrite])

        let stableIdentities = Set(result.volumes.map(\.stableIdentity))
        XCTAssertEqual(stableIdentities.count, 2)
        XCTAssertTrue(stableIdentities.contains("volumeuuid-1A2B3C4D-1111-2222-3333-444455556666-layout-disk12-1048576-2000000000"))
        XCTAssertTrue(stableIdentities.contains("volumeuuid-1A2B3C4D-1111-2222-3333-444455556666-layout-disk13-2097152-4000000000"))

        let mountPoints = Set(result.volumes.map(\.mountPoint))
        XCTAssertEqual(mountPoints.count, 2)
        XCTAssertTrue(mountPoints.contains("/Volumes/NTFSAccess-volumeuuid-1A2B3C4D-1111-2222-3333-444455556666-layout-disk12-1048576-2000000000"))
        XCTAssertTrue(mountPoints.contains("/Volumes/NTFSAccess-volumeuuid-1A2B3C4D-1111-2222-3333-444455556666-layout-disk13-2097152-4000000000"))

        let firstIdentity = "volumeuuid-1A2B3C4D-1111-2222-3333-444455556666-layout-disk12-1048576-2000000000"
        scanner.volume = firstVolume.copy(
            mountPoint: "/Volumes/NTFSAccess-\(firstIdentity)",
            isMounted: true,
            isWritable: true
        )

        let targetedResult = orchestrator.reconcileKnownVolume(stableIdentity: firstIdentity)

        XCTAssertEqual(targetedResult.volumes.count, 2)
        XCTAssertEqual(Set(targetedResult.volumes.map(\.stableIdentity)), stableIdentities)
        XCTAssertFalse(targetedResult.volumes.contains {
            $0.stableIdentity == "volumeuuid-1A2B3C4D-1111-2222-3333-444455556666"
        })
    }

    func testHardwareBoundCloneIdentitySurvivesPeerDetachAndDiskRenumbering() {
        let sharedUUID = "1A2B3C4D-1111-2222-3333-444455556666"
        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            volumeUUID: sharedUUID,
            physicalDriveIdentity: "hardware-a",
            parentWholeDisk: "disk12",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Clone",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            volumeUUID: sharedUUID,
            physicalDriveIdentity: "hardware-b",
            parentWholeDisk: "disk13",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Clone",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        scanner.infoReturnsIntrinsicIdentity = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let firstResult = orchestrator.reconcile()
        let firstIdentity = try! XCTUnwrap(firstResult.volumes.first {
            $0.deviceIdentifier == "disk12s2"
        }?.stableIdentity)
        XCTAssertFalse(firstIdentity.contains("disk12"))
        let detachedPeerMountPoint = try! XCTUnwrap(firstResult.volumes.first {
            $0.deviceIdentifier == "disk13s2"
        }?.mountPoint)
        scanner.unavailableFingerprintMountPoints.insert(detachedPeerMountPoint)

        scanner.volumes = [
            DiskVolume.testVolume(
                deviceIdentifier: "disk19s2",
                volumeUUID: sharedUUID,
                physicalDriveIdentity: "hardware-a",
                parentWholeDisk: "disk19",
                partitionMapPartitionOffset: 1_048_576,
                size: 2_000_000_000,
                volumeName: "Clone",
                filesystemType: "ntfsaccess",
                filesystemName: "NTFS Access",
                mountPoint: MountConfiguration().mountPoint(for: firstVolume.copyWithStableIdentity(firstIdentity)),
                isMounted: true,
                isWritable: true
            )
        ]

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(secondResult.volumes.count, 1)
        XCTAssertEqual(secondResult.volumes.first?.stableIdentity, firstIdentity)
        XCTAssertEqual(secondResult.volumes.first?.deviceIdentifier, "disk19s2")
    }

    func testIdenticalHardwareBoundClonesUseParentAndDeviceDisambiguators() {
        let sharedUUID = "1A2B3C4D-1111-2222-3333-444455556666"
        let sharedPhysicalIdentity = "shared-enclosure-identity"
        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            volumeUUID: sharedUUID,
            physicalDriveIdentity: sharedPhysicalIdentity,
            parentWholeDisk: "disk12",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Clone",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            volumeUUID: sharedUUID,
            physicalDriveIdentity: sharedPhysicalIdentity,
            parentWholeDisk: "disk13",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "Clone",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        scanner.infoReturnsIntrinsicIdentity = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.count, 2)
        XCTAssertEqual(Set(result.volumes.map(\.stableIdentity)).count, 2)
        XCTAssertEqual(Set(result.volumes.map(\.mountPoint)).count, 2)
        XCTAssertTrue(result.volumes.contains {
            $0.deviceIdentifier == "disk12s2"
                && $0.stableIdentity.hasSuffix("-parent-disk12-device-disk12s2")
        })
        XCTAssertTrue(result.volumes.contains {
            $0.deviceIdentifier == "disk13s2"
                && $0.stableIdentity.hasSuffix("-parent-disk13-device-disk13s2")
        })

        let originalIDs = result.volumes.map(\.stableIdentity)
        guard let first = originalIDs.first else { return XCTFail("Missing clone identity") }
        let targeted = orchestrator.reconcileKnownVolume(stableIdentity: first)
        XCTAssertEqual(targeted.volumes.map(\.stableIdentity), originalIDs)

        scanner.listError = AppError(message: "temporary list failure")
        scanner.infoErrorsByIdentifier["disk13s2"] = AppError(message: "temporary probe timeout")
        let recovered = orchestrator.reconcile()
        XCTAssertEqual(recovered.volumes.map(\.stableIdentity), originalIDs)
    }

    func testHardwareBoundUUIDLessIdentitySurvivesDiskRenumbering() throws {
        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            physicalDriveIdentity: "hardware-a",
            parentWholeDisk: "disk12",
            partitionMapPartitionOffset: 1_048_576,
            size: 2_000_000_000,
            volumeName: "No UUID",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume])
        scanner.infoReturnsIntrinsicIdentity = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let firstResult = orchestrator.reconcile()
        let firstIdentity = try XCTUnwrap(firstResult.volumes.first?.stableIdentity)
        XCTAssertFalse(firstIdentity.contains("disk12"))

        scanner.volumes = [
            DiskVolume.testVolume(
                deviceIdentifier: "disk19s2",
                physicalDriveIdentity: "hardware-a",
                parentWholeDisk: "disk19",
                partitionMapPartitionOffset: 1_048_576,
                size: 2_000_000_000,
                volumeName: "No UUID",
                filesystemType: "ntfsaccess",
                filesystemName: "NTFS Access",
                mountPoint: MountConfiguration().mountPoint(
                    for: firstVolume.copyWithStableIdentity(firstIdentity)
                ),
                isMounted: true,
                isWritable: true
            )
        ]

        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(secondResult.volumes.first?.stableIdentity, firstIdentity)
        XCTAssertEqual(secondResult.volumes.first?.deviceIdentifier, "disk19s2")
    }

    func testPersistentEIOAfterManagedRemountIsReportedAsFailure() throws {
        let temporaryRoot = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }
        let mountConfiguration = MountConfiguration(mountRoot: temporaryRoot.path)
        let unmountedVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let mountPoint = mountConfiguration.mountPoint(for: unmountedVolume)
        try FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
        let volume = unmountedVolume.copy(mountPoint: mountPoint, isMounted: true, isWritable: true)
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner, mountConfiguration: mountConfiguration)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                .failure(AppError(message: "Input/output error (EIO)"))
            },
            mountConfiguration: mountConfiguration,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .error)
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertTrue(result.lastError.contains("EIO"), result.lastError)
        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountReadWrite(disk4s1)"
        ])
    }

    func testManagedEIORecoveryPerformsOneRemountAndReturnsHealthyWhenProbeRecovers() throws {
        let temporaryRoot = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }
        let mountConfiguration = MountConfiguration(mountRoot: temporaryRoot.path)
        let unmountedVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let mountPoint = mountConfiguration.mountPoint(for: unmountedVolume)
        try FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
        let volume = unmountedVolume.copy(mountPoint: mountPoint, isMounted: true, isWritable: true)
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner, mountConfiguration: mountConfiguration)
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return writeProbeCount == 1
                    ? .failure(AppError(message: "No such device (ENODEV)"))
                    : .success(())
            },
            mountConfiguration: mountConfiguration,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(
            result.health,
            .healthy,
            "\(result.lastError) | \(result.volumes.first?.reason ?? "missing state")"
        )
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(writeProbeCount, 2)
        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountReadWrite(disk4s1)"
        ])
    }

    func testEjectAllValidatesDriveAndWaitsForEveryWorkerWithoutAffectingOtherDrives() throws {
        let partitions = (2...13).map { "disk4s\($0)" }
        let volumes = (partitions + ["disk7s2"]).map { name in
            DiskVolume.testVolume(deviceIdentifier: name, diskUUID: name,
                parentWholeDisk: String(name.prefix(5)), volumeName: name,
                filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
                mountPoint: "/Volumes/\(name)", isMounted: true, isWritable: true)
        }
        let scanner = FakeDiskScanner(volumes: volumes)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(scanner: scanner, mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe, dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true }, managedMountPointIsActive: { _ in true },
            attachmentIdentity: { _ in "ioregistry-0000000000000008" })
        let initial = orchestrator.reconcile()
        let id = try XCTUnwrap(initial.volumes.first { $0.deviceIdentifier == "disk4s13" }?.stableIdentity)
        let dataPartitions = Dictionary(uniqueKeysWithValues: partitions.enumerated().map { ($0.element, UInt64(10 + $0.offset)) })
        let registry = FormatTargetRegistry(partition: ["BSD Name": "disk4s13", "Whole": false],
            whole: ["BSD Name": "disk4", "Whole": true],
            transport: ["Physical Interconnect": "USB", "Physical Interconnect Location": "External"],
            partitionID: 21, wholeID: 8, dataPartitions: dataPartitions)
        let target = try XCTUnwrap(DriveEjectTarget(device: "disk4s13", disk: "disk4", registry: registry))
        orchestrator.resolveEjectTarget = { _, _ in target }
        var attempts = 0
        var busy = true
        orchestrator.ejectPhysicalDrive = { drive, flush in
            attempts += 1
            XCTAssertEqual(drive, target)
            if busy { throw AppError(message: "Drive busy") }
            try flush()
            scanner.volumes = volumes.map { $0.parentWholeDisk == drive.disk
                ? $0.copy(mountPoint: nil, isMounted: false, isWritable: false) : $0 }
        }
        XCTAssertEqual(orchestrator.ejectDrive(stableIdentity: id, token: "old").outcome, .rejected)
        XCTAssertEqual(attempts, 0)
        let blocked = orchestrator.ejectDrive(stableIdentity: id, token: target.token)
        XCTAssertEqual(blocked.outcome, .failed)
        XCTAssertTrue(blocked.state.lastError.contains("busy"))
        XCTAssertEqual(blocked.state.volumes.count, volumes.count)
        XCTAssertTrue(blocked.state.volumes.allSatisfy { $0.mode == .readWrite })
        XCTAssertTrue(mounter.workerExitVolumes.isEmpty)
        busy = false
        mounter.workerExitError = AppError(message: "still flushing")
        XCTAssertTrue(orchestrator.ejectDrive(stableIdentity: id, token: target.token).state.lastError.contains("flushing"))
        mounter.workerExitError = nil
        mounter.workerExitVolumes.removeAll()
        let done = orchestrator.ejectDrive(stableIdentity: id, token: target.token)
        XCTAssertEqual(done.outcome, .ejected)
        XCTAssertEqual(done.state.lastError, "")
        XCTAssertEqual(mounter.workerExitVolumes.map(\.deviceIdentifier).sorted(), partitions.sorted())
        for snapshot in [done.state, orchestrator.reconcile()] {
            XCTAssertEqual(snapshot.volumes.filter { $0.mode == .unmounted }.map(\.deviceIdentifier).sorted(), partitions.sorted())
            XCTAssertEqual(snapshot.volumes.filter { $0.mode == .readWrite }.map(\.deviceIdentifier), ["disk7s2"])
        }
        XCTAssertTrue(mounter.calls.isEmpty)
    }

    func testFinderEjectSurvivesRescansAndReleasesOnlyTheRequestedPartition() throws {
        let volumes = [1, 2].map { index in
            DiskVolume.testVolume(
                deviceIdentifier: "disk4s\(index)", diskUUID: "NTFS-\(index)", parentWholeDisk: "disk4",
                volumeName: "Part\(index)", filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
                mountPoint: "/Volumes/Part\(index)", isMounted: true, isWritable: true
            )
        }
        let scanner = FakeDiskScanner(volumes: volumes)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies, mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }, attachmentIdentity: { _ in "connection" }
        )
        XCTAssertEqual(orchestrator.reconcile().volumes.map(\.mode), [.readWrite, .readWrite])
        orchestrator.driveEjections.record("disk4")
        // Approval alone does not prove the disk unmounted.
        XCTAssertEqual(orchestrator.reconcile().volumes.map(\.mode), [.readWrite, .readWrite])
        scanner.volumes = volumes.map { $0.copy(mountPoint: nil, isMounted: false, isWritable: false) }
        for _ in 0..<3 {
            orchestrator.invalidateWriteProbeCache()
            let result = orchestrator.reconcile()
            XCTAssertEqual(result.health, .healthy)
            XCTAssertEqual(result.lastError, "")
            XCTAssertEqual(result.volumes.count, 2)
            for state in result.volumes {
                XCTAssertEqual(state.mode, .unmounted)
                XCTAssertEqual(state.mountPoint, "")
                XCTAssertTrue(state.reason.contains("User unmounted this volume"))
                XCTAssertFalse(state.reason.contains("ejected this drive"))
                XCTAssertEqual(state.toDTO().presentationState, .ejected)
                XCTAssertEqual(state.toDTO().statusColor, .gray)
                XCTAssertEqual(state.toDTO().primaryAction, .retryMount)
            }
        }
        XCTAssertTrue(mounter.calls.isEmpty)
        let first = try XCTUnwrap(orchestrator.reconcile().volumes.first)
        orchestrator.resetRetryState(for: first.stableIdentity)
        let result = orchestrator.reconcileKnownVolume(stableIdentity: first.stableIdentity)
        XCTAssertEqual(result.volumes.map(\.mode), [.readWrite, .unmounted])
        XCTAssertEqual(orchestrator.reconcile().volumes.map(\.mode), [.readWrite, .unmounted])
        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
    }

    func testFinderEjectFollowsConnectionAcrossMissingInventoryButNotReplug() {
        let volume = DiskVolume.testVolume(
            deviceIdentifier: "disk4s2", diskUUID: "SAME-UUID", parentWholeDisk: "disk4",
            filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
            mountPoint: nil, isMounted: false, isWritable: false
        )
        var attachment: String? = "original"
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies, attachmentIdentity: { _ in attachment }
        )
        orchestrator.driveEjections.record("disk7")
        XCTAssertFalse(orchestrator.driveEjections.holds(volume))
        orchestrator.driveEjections.record("/dev/rdisk4s2")
        XCTAssertEqual(orchestrator.reconcile().volumes.first?.mode, .unmounted)
        scanner.volumes = []
        XCTAssertTrue(orchestrator.reconcile().volumes.isEmpty)
        scanner.volumes = [volume]
        attachment = nil
        XCTAssertEqual(orchestrator.reconcile().volumes.first?.mode, .unmounted)
        attachment = "original"
        XCTAssertEqual(orchestrator.reconcile().volumes.first?.mode, .unmounted)
        XCTAssertTrue(mounter.calls.isEmpty)
        attachment = "reconnected"
        XCTAssertEqual(orchestrator.reconcile().volumes.first?.mode, .readWrite)
        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s2,false)"])
    }

    func testFinderEjectDuringRegisteredMountPreventsDirectAndReadOnlyFallbacks() {
        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
            mountPoint: nil, isMounted: false, isWritable: false
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies, attachmentIdentity: { _ in "connection" }
        )
        mounter.mountRegisteredPersonalityError = AppError(message: "eject in progress")
        mounter.beforeRegisteredFailure = { [tracker = orchestrator.driveEjections] in tracker.record("disk4") }
        let result = orchestrator.reconcile()
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.toDTO().presentationState, .ejected)
        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
    }

    func testSiblingRefreshNeverRemountsAnExplicitlyEjectedPartition() throws {
        for targeted in [true, false] {
            let volumes = [1, 2].map { index in
                DiskVolume.testVolume(
                    deviceIdentifier: "disk4s\(index)", diskUUID: "SIBLING-\(index)", parentWholeDisk: "disk4",
                    volumeName: "Part\(index)", filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
                    mountPoint: "/Volumes/Part\(index)", isMounted: true, isWritable: true
                )
            }
            let scanner = FakeDiskScanner(volumes: volumes)
            let mounter = FakeMounter(scanner: scanner)
            let orchestrator = NTFSOrchestrator(
                scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
                mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
                dependencyCheck: Self.readyDependencies, mountPathExists: { _ in true },
                managedMountPointIsActive: { _ in true }, ejectConfirmationTimeout: 0
            )
            let initial = orchestrator.reconcile()
            let first = try XCTUnwrap(initial.volumes.first)
            let sibling = try XCTUnwrap(initial.volumes.last)
            XCTAssertNotEqual(first.stableIdentity, sibling.stableIdentity)
            XCTAssertEqual(orchestrator.ejectVolume(stableIdentity: sibling.stableIdentity).lastError, "")
            mounter.calls.removeAll()
            if targeted {
                _ = orchestrator.reconcileKnownVolume(stableIdentity: first.stableIdentity)
            } else {
                scanner.listError = AppError(message: "temporary list failure")
                scanner.infoErrorsByIdentifier[sibling.deviceIdentifier] = AppError(message: "temporary probe timeout")
                _ = orchestrator.reconcile()
                scanner.listError = nil
                scanner.infoErrorsByIdentifier.removeAll()
            }
            let next = orchestrator.reconcile()
            let ejected = try XCTUnwrap(next.volumes.first { $0.stableIdentity == sibling.stableIdentity })
            XCTAssertEqual(ejected.mode, .unmounted)
            XCTAssertTrue(ejected.reason.contains("User ejected this partition"), ejected.reason)
            XCTAssertTrue(mounter.calls.isEmpty, "targeted=\(targeted): \(mounter.calls)")
        }
    }

    func testTargetedRefreshPreservesPhysicalDriveMetadataFromPreviousState() {
        let initialVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            parentWholeDisk: "disk13",
            parentWholeDiskName: "ESD-S1C",
            volumeName: "NVME A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk13s2",
            isMounted: true,
            isWritable: true
        )
        let targetedInfoVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            parentWholeDisk: "disk13",
            volumeName: "NVME A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk13s2",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        let firstResult = orchestrator.reconcile()
        scanner.volume = targetedInfoVolume
        let targetedResult = orchestrator.reconcileKnownVolume(stableIdentity: initialVolume.stableIdentity)

        XCTAssertEqual(firstResult.volumes.first?.parentWholeDiskName, "ESD-S1C")
        XCTAssertEqual(targetedResult.volumes.first?.parentWholeDisk, "disk13")
        XCTAssertEqual(targetedResult.volumes.first?.parentWholeDiskName, "ESD-S1C")
    }

    func testHealthyReadWriteReconcileUpgradesPlaceholderPhysicalDriveName() {
        let placeholderVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            parentWholeDisk: "disk13",
            parentWholeDiskName: "disk13",
            volumeName: "NVME A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk13s2",
            isMounted: true,
            isWritable: true
        )
        let enrichedVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            parentWholeDisk: "disk13",
            parentWholeDiskName: "ESD-S1C",
            volumeName: "NVME A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk13s2",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: placeholderVolume)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: FakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        XCTAssertEqual(orchestrator.reconcile().volumes.first?.parentWholeDiskName, "disk13")

        scanner.volume = enrichedVolume
        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.parentWholeDiskName, "ESD-S1C")
    }

    func testVerifiedManagedWritableMountStaysHealthyAcrossRepeatedVerificationProbes() {
        var currentDate = Date(timeIntervalSince1970: 1_000)
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            now: { currentDate }
        )

        let firstResult = orchestrator.reconcile()
        currentDate = currentDate.addingTimeInterval(11)
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(secondResult.health, .healthy)
        XCTAssertEqual(secondResult.warningCount, 0)
        XCTAssertEqual(secondResult.lastWarning, "")
        XCTAssertEqual(secondResult.degradedVolumeCount, 0)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
    }

    func testScanFailureDropsKnownStateWhenDirectRefreshFindsDifferentStableIdentityOnSameDiskNode() {
        let initialVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "E933632A-F931-4AB9-8A69-FA76FA7F3725",
            volumeName: "HP_NTFS_A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-diskuuid-E933632A-F931-4AB9-8A69-FA76FA7F3725",
            isMounted: true,
            isWritable: true
        )
        let replacementVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "44F90E9B-83CE-4BC7-BBD1-2A2F895E060A",
            volumeName: "OTHER_NTFS",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        scanner.volume = replacementVolume
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 0)
        XCTAssertEqual(result.volumes.count, 0)
    }

    func testEmptyScanRetainsActiveKnownManagedMount() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let mountConfiguration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let volume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            volumeName: "gg",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: nil,
            isMounted: true,
            isWritable: true
        )
        let managedMountPoint = mountConfiguration.mountPoint(for: volume)
        try FileManager.default.createDirectory(atPath: managedMountPoint, withIntermediateDirectories: true)
        let managedVolume = volume.copy(
            mountPoint: managedMountPoint,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: managedVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var mountPathExistenceChecks = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: mountConfiguration,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: {
                mountPathExistenceChecks += 1
                return $0 == managedVolume.mountPoint ?? ""
            },
            managedMountPointIsActive: { $0 == managedVolume.mountPoint ?? "" }
        )

        let firstResult = orchestrator.reconcile()
        let checksBeforeOmittedVolumeRecovery = mountPathExistenceChecks
        scanner.volumes = []
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .healthy)
        XCTAssertEqual(secondResult.health, .healthy)
        XCTAssertEqual(secondResult.managedVolumeCount, 1)
        XCTAssertEqual(secondResult.volumes.first?.deviceIdentifier, "disk12s2")
        XCTAssertEqual(secondResult.volumes.first?.stableIdentity, "diskuuid-FB66280B-1743-4B91-A5A1-4567CF9A4B37")
        XCTAssertEqual(secondResult.volumes.first?.mode, .readWrite)
        XCTAssertEqual(
            mountPathExistenceChecks - checksBeforeOmittedVolumeRecovery,
            1,
            "omitted-volume recovery should reuse one cached mount observation"
        )
    }

    func testEmptyScanRetainsOnlyExactKernelMountAsWarningDuringBlockedProbe() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = MountConfiguration(mountRoot: root.path)
        let initial = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2", diskUUID: "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            volumeName: "gg", filesystemType: "ntfsaccess", filesystemName: "NTFS Access",
            mountPoint: nil, isMounted: true, isWritable: true
        )
        let path = config.mountPoint(for: initial)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let volume = initial.copy(mountPoint: path, isMounted: true, isWritable: true)
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner, probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter, mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: config, dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true }, managedMountPointIsActive: { _ in true }
        )
        let first = orchestrator.reconcile()
        XCTAssertEqual(first.volumes.first?.mode, .readWrite)
        let expected = try XCTUnwrap(scanner.mountedFingerprint(at: path))
        scanner.kernelMount = expected
        scanner.volumes = []
        scanner.mountedObservationResolver = { _ in MountedFilesystemObservation(fingerprint: nil, source: nil) }
        let uncertain = orchestrator.reconcile()
        XCTAssertEqual(uncertain.managedVolumeCount, 1)
        XCTAssertEqual(uncertain.health, .warning)
        XCTAssertEqual(uncertain.volumes.first?.toDTO().statusColor, .yellow)
        XCTAssertEqual(uncertain.volumes.first?.toDTO().primaryAction, .rescan)
        XCTAssertEqual(scanner.kernelChecks, 1)

        scanner.mountedObservationResolver = nil
        scanner.volumes = [volume]
        let restored = orchestrator.reconcile()
        XCTAssertEqual(restored.health, .healthy)
        XCTAssertEqual(restored.volumes.first?.toDTO().statusColor, .green)
        XCTAssertEqual(scanner.kernelChecks, 1, "healthy scans should not query the mount table")

        scanner.volumes = []
        scanner.mountedObservationResolver = { _ in
            MountedFilesystemObservation(fingerprint: nil, source: "/dev/disk99s2")
        }
        XCTAssertEqual(orchestrator.reconcile().managedVolumeCount, 0, "conflicting source wins over cached mount")
        XCTAssertEqual(scanner.kernelChecks, 1)
        scanner.mountedObservationResolver = nil
        scanner.volumes = [volume]
        XCTAssertEqual(orchestrator.reconcile().health, .healthy)

        scanner.volumes = []
        scanner.mountedObservationResolver = { _ in MountedFilesystemObservation(fingerprint: nil, source: nil) }
        scanner.kernelMount = MountedFilesystemFingerprint(
            source: expected.source, target: expected.target, filesystemType: expected.filesystemType,
            fsid0: expected.fsid0, fsid1: expected.fsid1 + 1
        )
        XCTAssertEqual(orchestrator.reconcile().managedVolumeCount, 0, "reused device with new fsid")
    }

    func testEmptyScanDoesNotRetainKnownManagedMountAfterMountDisappears() {
        let managedVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            volumeName: "gg",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-diskuuid-FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: managedVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in activeMount },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        activeMount = false
        scanner.volumes = []
        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 0)
        XCTAssertEqual(result.volumes.count, 0)
    }

    func testScanFailureDropsCollapsedKnownManagedMountWhenDeviceNoLongerExists() {
        let managedVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            volumeName: "gg",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-diskuuid-FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: managedVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in activeMount },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        activeMount = false
        scanner.volumes = []
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")
        scanner.infoErrorsByIdentifier["disk12s2"] = AppError(message: "Could not find disk: /dev/disk12s2")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 0)
        XCTAssertEqual(result.volumes.count, 0)
    }

    func testScanFailureDropsCollapsedKnownManagedMountAfterDeviceIsReformattedAwayFromNTFS() {
        let managedVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            volumeName: "NVME A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-diskuuid-4C0C0133-D379-45D1-ADDA-7BA72266BB22",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: managedVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var activeMount = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in activeMount },
            managedMountPointIsActive: { _ in activeMount }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        activeMount = false
        scanner.volume = managedVolume.copy(
            volumeName: "Untitled 2",
            mediaName: "Untitled 2",
            filesystemType: "apfs",
            filesystemName: "APFS",
            mountPoint: nil,
            isMounted: false,
            isWritable: true
        )
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 0)
        XCTAssertEqual(result.volumes.count, 0)
    }

    func testScanFailureRecoversOnlyCollapsedManagedSiblingInMultiDriveSetup() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let firstMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk13s2")
        let secondMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk13s3")
        try FileManager.default.createDirectory(at: firstMountPoint, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondMountPoint, withIntermediateDirectories: true)

        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            diskUUID: "E933632A-F931-4AB9-8A69-FA76FA7F3725",
            volumeName: "HP_NTFS_A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: firstMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s3",
            diskUUID: "5C5AECB7-A1B0-4F8A-8B6E-C4449B7323D8",
            volumeName: "HP_NTFS_B",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: secondMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var collapsedSecondMount = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: MountConfiguration(mountRoot: temporaryDirectory.path),
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { path in !collapsedSecondMount || path != secondMountPoint.path }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        collapsedSecondMount = true
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk13s3,true)", "mountUsingRegisteredPersonality(disk13s3,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 2)
        let first = result.volumes.first { $0.deviceIdentifier == "disk13s2" }
        let second = result.volumes.first { $0.deviceIdentifier == "disk13s3" }
        XCTAssertEqual(first?.mode, .readWrite)
        XCTAssertEqual(first?.mountPoint, firstMountPoint.path)
        XCTAssertEqual(second?.mode, .readWrite)
    }

    func testCollapsedRecoveryRefusesClonedReplacementAfterInitialDirectRefreshFailure() {
        let original = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            diskUUID: "FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            physicalDriveIdentity: "original-physical-drive",
            volumeName: "gg",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-diskuuid-FB66280B-1743-4B91-A5A1-4567CF9A4B37",
            isMounted: true,
            isWritable: true
        )
        let replacement = DiskVolume.testVolume(
            deviceIdentifier: original.deviceIdentifier,
            diskUUID: original.diskUUID,
            physicalDriveIdentity: "replacement-physical-drive",
            volumeName: original.volumeName,
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: original)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        var mountIsActive = true
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in mountIsActive },
            managedMountPointIsActive: { _ in mountIsActive }
        )

        _ = orchestrator.reconcile()
        mounter.calls.removeAll()
        scanner.volume = replacement
        scanner.listError = AppError(message: "global disk scan failed")
        scanner.infoFailuresRemainingByIdentifier[original.deviceIdentifier] = 1
        scanner.infoErrorsByIdentifier[original.deviceIdentifier] = AppError(message: "transient direct refresh failure")
        mountIsActive = false

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [])
        XCTAssertEqual(probe.deviceNodes, [])
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        XCTAssertTrue(result.lastError.contains("could not verify current identity"), result.lastError)
    }

    func testKnownVolumeRefreshUpdatesLabelAfterReformatWhenGlobalScanGlitches() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        _ = orchestrator.reconcile()
        scanner.volume = scanner.volume.copy(
            volumeName: "HP_NTFS_A",
            mediaName: "HP_NTFS_A",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.volumeName, "HP_NTFS_A")
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
    }

    func testKnownVolumeRefreshDropsStateAfterVolumeIsReformattedAwayFromNTFSWhenGlobalScanGlitches() {
        let samsungNTFS = DiskVolume.testVolume(
            deviceIdentifier: "disk12s2",
            volumeName: "SAMSUNG_NTFS",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk12s2",
            isMounted: true,
            isWritable: true
        )
        let hpNTFS = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            volumeName: "HP_NTFS_A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/NTFSAccess-disk13s2",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volumes: [samsungNTFS, hpNTFS])
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        _ = orchestrator.reconcile()
        scanner.volumes = [
            samsungNTFS.copy(
                volumeName: "APFS_TOMORROW",
                mediaName: "APFS_TOMORROW",
                filesystemType: "apfs",
                filesystemName: "APFS",
                mountPoint: "/Volumes/APFS_TOMORROW",
                isMounted: true,
                isWritable: true
            ),
            hpNTFS
        ]
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 1)
        XCTAssertEqual(result.volumes.map(\.deviceIdentifier), ["disk13s2"])
        XCTAssertEqual(result.volumes.first?.volumeName, "HP_NTFS_A")
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertFalse(result.lastError.contains("SAMSUNG_NTFS"))
    }

    func testScanListFailureWithPartialDirectRefreshKeepsUnrefreshedSiblingState() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let firstMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk13s2")
        let secondMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk13s3")
        try FileManager.default.createDirectory(at: firstMountPoint, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondMountPoint, withIntermediateDirectories: true)

        let firstVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s2",
            volumeName: "HP_NTFS_A",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: firstMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let secondVolume = DiskVolume.testVolume(
            deviceIdentifier: "disk13s3",
            volumeName: "HP_NTFS_B",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: secondMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volumes: [firstVolume, secondVolume])
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: MountConfiguration(mountRoot: temporaryDirectory.path),
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true }
        )

        _ = orchestrator.reconcile()
        scanner.volumes = [
            firstVolume.copy(
                volumeName: "HP_NTFS_A_RENAMED",
                mediaName: "HP_NTFS_A_RENAMED",
                mountPoint: firstMountPoint.path,
                isMounted: true,
                isWritable: true
            )
        ]
        scanner.listError = AppError(message: "The data could not be read because it is not in the correct format.")
        scanner.infoErrorsByIdentifier["disk13s3"] = AppError(message: "disk13s3 info timeout")

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.managedVolumeCount, 2)
        XCTAssertEqual(result.volumes.count, 2)
        let refreshed = result.volumes.first { $0.deviceIdentifier == "disk13s2" }
        let retained = result.volumes.first { $0.deviceIdentifier == "disk13s3" }
        XCTAssertEqual(refreshed?.volumeName, "HP_NTFS_A_RENAMED")
        XCTAssertEqual(refreshed?.mode, .readWrite)
        XCTAssertEqual(retained?.volumeName, "HP_NTFS_B")
        XCTAssertEqual(retained?.mountPoint, secondMountPoint.path)
        XCTAssertEqual(retained?.mode, .readWrite)
    }

    func testMissingManagedMountPointIsForceRemountedInsteadOfOnlyReportedUnhealthy() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/NTFSAccess-disk4s1",
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.reason, "")
    }

    func testDefaultManagedMountActivityRejectsAnAccessibleStaleDirectory() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let mountConfiguration = MountConfiguration(mountRoot: temporaryDirectory.path)
        let untrustedMountPoint = temporaryDirectory
            .appendingPathComponent("NTFSAccess-stale-directory")
        try FileManager.default.createDirectory(at: untrustedMountPoint, withIntermediateDirectories: true)

        let volume = DiskVolume.testVolume(
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: untrustedMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: volume)
        let mounter = FakeMounter(scanner: scanner, mountConfiguration: mountConfiguration)
        var remounted = false
        scanner.mountedObservationResolver = { mountPoint in
            guard remounted else {
                return MountedFilesystemObservation(fingerprint: nil, source: nil)
            }
            return MountedFilesystemObservation(
                fingerprint: MountedFilesystemFingerprint(
                    source: volume.deviceNode,
                    target: mountPoint,
                    filesystemType: "ntfsaccess",
                    fsid0: 41,
                    fsid1: 42
                ),
                source: volume.deviceNode
            )
        }
        mounter.afterRegisteredPersonalityMount = { _ in
            remounted = true
        }
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: mountConfiguration,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "unmount(disk4s1,true)",
            "mountUsingRegisteredPersonality(disk4s1,false)"
        ])
        XCTAssertEqual(result.health, .healthy, result.lastError)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertNotEqual(result.volumes.first?.mountPoint, untrustedMountPoint.path)
    }

    func testRootOnlyManagedMountPointIsForceRemountedInsteadOfOnlyReportedUnhealthy() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporaryDirectory.path)
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let rootOnlyMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk4s1")
        try FileManager.default.createDirectory(at: rootOnlyMountPoint, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: rootOnlyMountPoint.path)

        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: rootOnlyMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: MountConfiguration(mountRoot: temporaryDirectory.path),
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.reason, "")
    }

    func testCollapsedManagedMountPointIsForceRemountedInsteadOfOnlyReportedUnhealthy() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporaryDirectory.path)
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let collapsedMountPoint = temporaryDirectory.appendingPathComponent("NTFSAccess-disk4s1")
        try FileManager.default.createDirectory(at: collapsedMountPoint, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: collapsedMountPoint.path)

        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: collapsedMountPoint.path,
            isMounted: true,
            isWritable: true
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            mountConfiguration: MountConfiguration(mountRoot: temporaryDirectory.path),
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["unmount(disk4s1,true)", "mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
    }

    func testRawDevicePermissionDeniedKeepsClearFailureReasonAfterNativeRecoveryFails() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        mounter.mountRegisteredPersonalityError = AppError(
            message: "diskutil mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1."
        )
        mounter.mountNativeReadOnlyError = AppError(message: "Native mount also denied")
        mounter.mountReadWriteError = AppError(
            message: "Mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1. Granting admin rights is not enough; the helper must run from an approved filesystem/privileged-helper context."
        )
        mounter.mountReadOnlyError = AppError(
            message: "Mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1. Granting admin rights is not enough; the helper must run from an approved filesystem/privileged-helper context."
        )
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(result.health, .error)
        XCTAssertTrue(result.lastError.contains("macOS denied raw disk access"))
        XCTAssertTrue(result.volumes.first?.reason.contains("macOS denied raw disk access") == true)
    }

    func testUnmountedVolumeRestoresNativeReadOnlyWhenRawDeviceDeniedDuringMount() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let rawDenied = AppError(
            message: "Mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1."
        )
        mounter.mountRegisteredPersonalityError = rawDenied
        mounter.mountReadWriteError = rawDenied
        mounter.mountReadOnlyError = rawDenied
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, [
            "mountUsingRegisteredPersonality(disk4s1,false)",
            "mountReadWrite(disk4s1)",
            "mountReadOnly(disk4s1)",
            "mountNativeReadOnly(disk4s1)"
        ])
        XCTAssertEqual(result.health, .degradedReadOnly)
        XCTAssertEqual(result.volumes.first?.mode, .readOnly)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
        XCTAssertTrue(result.volumes.first?.reason.contains("macOS denied raw disk access") == true)
        XCTAssertTrue(result.volumes.first?.reason.localizedCaseInsensitiveContains("restored native macOS read-only") == true)
    }

    func testReadOnlyFallbackKeepsDetailedPreviousFailureReasonOnLaterScans() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = FakeMounter(scanner: scanner)
        let rawDenied = AppError(message: "Mount failed for disk4s1: macOS denied raw disk access to /dev/disk4s1.")
        mounter.mountRegisteredPersonalityError = rawDenied
        mounter.mountReadWriteError = rawDenied
        mounter.mountReadOnlyError = rawDenied
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let firstResult = orchestrator.reconcile()
        let secondResult = orchestrator.reconcile()

        XCTAssertEqual(firstResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.health, .degradedReadOnly)
        XCTAssertEqual(secondResult.volumes.first?.mode, .readOnly)
        XCTAssertTrue(secondResult.volumes.first?.reason.contains("macOS denied raw disk access") == true)
    }

    func testUnmountedVolumeRestoresNativeReadOnlyWhenWriteProbeIsDeniedByMacOS() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountNativeReadOnly(disk4s1)"])
        XCTAssertEqual(result.health, .degradedReadOnly)
        XCTAssertEqual(result.volumes.first?.mode, .readOnly)
        XCTAssertEqual(result.volumes.first?.mountPoint, "/Volumes/Passport")
        XCTAssertTrue(result.volumes.first?.reason.contains("raw disk access") == true)
        XCTAssertEqual(result.volumes.first?.toDTO().presentationState, .nativeReadOnly)
        XCTAssertEqual(result.volumes.first?.toDTO().primaryAction, .retryWritableTakeover)
    }

    func testUnmountedVolumeFallsBackReadOnlyWhenWriteSafetyProbeIsUnavailable() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "ntfs-3g.probe not available; refusing writable mount without safety check"
        ))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountReadOnly(disk4s1)"])
        XCTAssertEqual(result.health, .degradedReadOnly)
        XCTAssertEqual(result.volumes.first?.mode, .readOnly)
        XCTAssertEqual(result.volumes.first?.reason, "ntfs-3g.probe not available; refusing writable mount without safety check")
    }

    func testUnmountedVolumeUsesRegisteredFilesystemPersonalityWhenRawWriteProbeIsDenied() {
        let initialVolume = DiskVolume.testVolume(
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false
        )
        let scanner = FakeDiskScanner(volume: initialVolume)
        let probe = FakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = FakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )

        let result = orchestrator.reconcile()

        XCTAssertEqual(mounter.calls, ["mountUsingRegisteredPersonality(disk4s1,false)"])
        XCTAssertEqual(result.health, .healthy)
        XCTAssertEqual(result.volumes.first?.mode, .readWrite)
    }

    private static func readyDependencies() -> DependencyReport {
        DependencyReport(
            operatingSystem: "test",
            architecture: "arm64",
            ntfs3gPath: "/tmp/ntfs-3g",
            ntfs3gProbePath: "/tmp/ntfs-3g.probe",
            mkntfsPath: "/tmp/mkntfs",
            ntfsfixPath: "/tmp/ntfsfix",
            ntfslabelPath: "/tmp/ntfslabel",
            macFUSEHelperPath: "/tmp/mount_macfuse",
            formatterBundlePath: "/Library/Filesystems/ntfsaccess.fs",
            formatterBundleInstalled: true,
            formatterPersonalityRegistered: true,
            formatterProbeOrders: ["Windows_NTFS": 500],
            ntfsFormatterPersonalityName: "NTFS Access",
            detectedNTFSPersonalities: ["NTFS Access"],
            installedAppSignatureDescription: "signed",
            runningMountDaemonProgram: "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp",
            runningMountDaemonSignatureDescription: "signed",
            installedMountWrapperUsesAppHelper: true,
            mountIssues: [],
            formatIssues: [],
            advisoryNotes: []
        )
    }

    private static func dependenciesWithoutRegisteredFormatter() -> DependencyReport {
        DependencyReport(
            operatingSystem: "test",
            architecture: "arm64",
            ntfs3gPath: "/tmp/ntfs-3g",
            ntfs3gProbePath: "/tmp/ntfs-3g.probe",
            mkntfsPath: "/tmp/mkntfs",
            ntfsfixPath: "/tmp/ntfsfix",
            ntfslabelPath: "/tmp/ntfslabel",
            macFUSEHelperPath: "/tmp/mount_macfuse",
            formatterBundlePath: "/Library/Filesystems/ntfsaccess.fs",
            formatterBundleInstalled: false,
            formatterPersonalityRegistered: false,
            formatterProbeOrders: [:],
            ntfsFormatterPersonalityName: "NTFS Access",
            detectedNTFSPersonalities: [],
            installedAppSignatureDescription: "signed",
            runningMountDaemonProgram: "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp",
            runningMountDaemonSignatureDescription: "signed",
            installedMountWrapperUsesAppHelper: true,
            mountIssues: [],
            formatIssues: [],
            advisoryNotes: []
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-orchestrator-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func successfulWriteProbe(_ mountPoint: String, _ user: ConsoleUser) -> Result<Void, Error> {
        .success(())
    }
}

private final class FakeDiskScanner: DiskScanning {
    var kernelMount: MountedFilesystemFingerprint?
    private(set) var kernelChecks = 0

    func stillListsMount(_ fingerprint: MountedFilesystemFingerprint) -> Bool {
        kernelChecks += 1
        return kernelMount == fingerprint
    }

    var mountedSourceOverrides: [String: String] = [:]
    var mountedFingerprintOverrides: [String: MountedFilesystemFingerprint] = [:]
    var mountedObservationResolver: ((String) -> MountedFilesystemObservation)?
    var mountedFingerprintResolver: ((String) -> MountedFilesystemFingerprint?)?
    var unavailableFingerprintMountPoints: Set<String> = []
    var infoSequences: [String: [DiskVolume]] = [:]
    private(set) var mountedSourceRequests: [String] = []
    private(set) var mountedFingerprintRequestCount = 0
    private(set) var mountedObservationRequestCount = 0
    private(set) var infoRequestCount = 0
    private var observedMountedSources: [String: String] = [:]
    private var observedMountedFingerprints: [String: MountedFilesystemFingerprint] = [:]

    var volume: DiskVolume {
        get { volumes[0] }
        set {
            if let index = volumes.firstIndex(where: { $0.deviceIdentifier == newValue.deviceIdentifier }) {
                volumes[index] = newValue
            } else {
                volumes = [newValue]
            }
            recordMountedSource(for: newValue)
        }
    }
    var volumes: [DiskVolume]
    var listError: Error?
    var infoError: Error?
    var infoErrorAfterUnmount: Error?
    var infoErrorAfterWritableMount: Error?
    var infoErrorsByIdentifier: [String: Error] = [:]
    var infoFailuresRemainingByIdentifier: [String: Int] = [:]
    var infoReturnsIntrinsicIdentity = false

    init(volume: DiskVolume) {
        self.volumes = [volume]
        recordMountedSource(for: volume)
    }

    init(volumes: [DiskVolume]) {
        self.volumes = volumes
        volumes.forEach(recordMountedSource)
    }

    func listNTFSVolumes(externalOnly: Bool) throws -> [DiskVolume] {
        if let listError {
            throw listError
        }
        volumes.forEach(recordMountedSource)
        return volumes
    }

    func info(for deviceIdentifier: String) throws -> DiskVolume {
        infoRequestCount += 1
        if var sequence = infoSequences[deviceIdentifier], !sequence.isEmpty {
            let result = sequence.removeFirst()
            infoSequences[deviceIdentifier] = sequence
            recordMountedSource(for: result)
            return result
        }
        if let remaining = infoFailuresRemainingByIdentifier[deviceIdentifier], remaining > 0,
           let error = infoErrorsByIdentifier[deviceIdentifier] {
            infoFailuresRemainingByIdentifier[deviceIdentifier] = remaining - 1
            throw error
        }
        if infoFailuresRemainingByIdentifier[deviceIdentifier] == nil,
           let error = infoErrorsByIdentifier[deviceIdentifier] {
            throw error
        }
        if let infoErrorAfterUnmount,
           let volume = volumes.first(where: { $0.deviceIdentifier == deviceIdentifier }) ?? volumes.first,
           !volume.isMounted {
            throw infoErrorAfterUnmount
        }
        if let infoErrorAfterWritableMount,
           let volume = volumes.first(where: { $0.deviceIdentifier == deviceIdentifier }) ?? volumes.first,
           volume.isMounted,
           volume.isWritable {
            throw infoErrorAfterWritableMount
        }
        if let infoError {
            throw infoError
        }
        let result = volumes.first { $0.deviceIdentifier == deviceIdentifier } ?? volume
        recordMountedSource(for: result)
        return infoReturnsIntrinsicIdentity
            ? result.copyWithStableIdentity(result.intrinsicStableIdentity)
            : result
    }

    func mountedSource(at mountPoint: String) -> String? {
        mountedSourceRequests.append(mountPoint)
        return mountedSourceOverrides[mountPoint] ?? observedMountedSources[mountPoint]
    }

    func mountedObservation(at mountPoint: String) -> MountedFilesystemObservation {
        mountedObservationRequestCount += 1
        if let mountedObservationResolver {
            return mountedObservationResolver(mountPoint)
        }
        let fingerprint = mountedFingerprint(at: mountPoint)
        return MountedFilesystemObservation(
            fingerprint: fingerprint,
            source: fingerprint?.source ?? mountedSource(at: mountPoint)
        )
    }

    func mountedFingerprint(at mountPoint: String) -> MountedFilesystemFingerprint? {
        mountedFingerprintRequestCount += 1
        if let mountedFingerprintResolver {
            return mountedFingerprintResolver(mountPoint)
        }
        guard !unavailableFingerprintMountPoints.contains(mountPoint) else {
            return nil
        }
        if let override = mountedFingerprintOverrides[mountPoint] {
            return override
        }
        if let volume = volumes.first(where: { $0.mountPoint == mountPoint && $0.isMounted }) {
            let seed = volume.deviceIdentifier.utf8.reduce(Int32(17)) { partial, byte in
                partial &* 31 &+ Int32(byte)
            }
            let fingerprint = MountedFilesystemFingerprint(
                source: volume.deviceNode,
                target: mountPoint,
                filesystemType: volume.filesystemType ?? "macfuse",
                fsid0: seed == 0 ? 1 : seed,
                fsid1: 37
            )
            observedMountedFingerprints[mountPoint] = fingerprint
            return fingerprint
        }
        return observedMountedFingerprints[mountPoint]
    }

    private func recordMountedSource(for volume: DiskVolume) {
        if volume.isMounted, let mountPoint = volume.mountPoint, !mountPoint.isEmpty {
            observedMountedSources[mountPoint] = volume.deviceNode
            let seed = volume.deviceIdentifier.utf8.reduce(Int32(17)) { partial, byte in
                partial &* 31 &+ Int32(byte)
            }
            observedMountedFingerprints[mountPoint] = MountedFilesystemFingerprint(
                source: volume.deviceNode,
                target: mountPoint,
                filesystemType: volume.filesystemType ?? "macfuse",
                fsid0: seed == 0 ? 1 : seed,
                fsid1: 37
            )
        } else {
            observedMountedSources = observedMountedSources.filter { $0.value != volume.deviceNode }
            observedMountedFingerprints = observedMountedFingerprints.filter { $0.value.source != volume.deviceNode }
        }
    }
}

private final class FakeProbe: WriteSafetyProbing {
    let result: ProbeResult
    private(set) var deviceNodes: [String] = []

    init(result: ProbeResult) {
        self.result = result
    }

    func checkWriteSafety(deviceNode: String) -> ProbeResult {
        deviceNodes.append(deviceNode)
        return result
    }
}

private class FakeMounter: VolumeMounting {
    var workerExitError: Error?
    var workerExitVolumes: [DiskVolume] = []

    func waitForWorkerExit(volume: DiskVolume) throws {
        workerExitVolumes.append(volume)
        if let workerExitError { throw workerExitError }
    }

    var calls: [String] = []
    var rawDeviceReadable = true
    var afterUnmount: ((DiskVolume) -> Void)?
    var afterWritableMount: ((DiskVolume) -> Void)?
    var afterRegisteredPersonalityMount: ((DiskVolume) -> Void)?
    private(set) var rawReadCheckCount = 0
    private(set) var resetMountFailureCircuitCallCount = 0
    var mountReadWriteError: Error?
    var mountReadWriteFailuresRemaining = 0
    var mountReadOnlyError: Error?
    var mountNativeReadOnlyError: Error?
    var mountRegisteredPersonalityError: Error?
    var beforeRegisteredFailure: (() -> Void)?
    var registeredPersonalityMountsReadOnly = false
    var registeredPersonalityMountPointOverride: String?
    private let scanner: FakeDiskScanner
    private let mountConfiguration: MountConfiguration

    init(scanner: FakeDiskScanner, mountConfiguration: MountConfiguration = MountConfiguration()) {
        self.scanner = scanner
        self.mountConfiguration = mountConfiguration
    }

    func mountReadWrite(volume: DiskVolume, user: ConsoleUser) throws -> String {
        calls.append("mountReadWrite(\(volume.deviceIdentifier))")
        if mountReadWriteFailuresRemaining > 0 {
            mountReadWriteFailuresRemaining -= 1
            throw AppError(message: "simulated writable mount failure")
        }
        if let mountReadWriteError {
            throw mountReadWriteError
        }
        let mountPoint = mountConfiguration.mountPoint(for: volume)
        let mounted = volume.copy(mountPoint: mountPoint, isMounted: true, isWritable: true)
        scanner.volume = mounted
        afterWritableMount?(mounted)
        return mountPoint
    }

    func mountReadOnly(volume: DiskVolume, user: ConsoleUser) throws -> String {
        calls.append("mountReadOnly(\(volume.deviceIdentifier))")
        if let mountReadOnlyError {
            throw mountReadOnlyError
        }
        let mountPoint = mountConfiguration.mountPoint(for: volume)
        scanner.volume = volume.copy(mountPoint: mountPoint, isMounted: true, isWritable: false)
        return mountPoint
    }

    func unmount(volume: DiskVolume, force: Bool) throws {
        calls.append("unmount(\(volume.deviceIdentifier),\(force))")
        let current = scanner.volumes.first { $0.deviceIdentifier == volume.deviceIdentifier } ?? scanner.volume
        let unmounted = current.copy(mountPoint: nil, isMounted: false, isWritable: false)
        scanner.volume = unmounted
        afterUnmount?(unmounted)
    }

    func mountNativeReadOnly(deviceIdentifier: String) throws {
        calls.append("mountNativeReadOnly(\(deviceIdentifier))")
        if let mountNativeReadOnlyError {
            throw mountNativeReadOnlyError
        }
        let volume = scanner.volumes.first { $0.deviceIdentifier == deviceIdentifier } ?? scanner.volume
        scanner.volume = volume.copy(mountPoint: "/Volumes/\(volume.volumeName)", isMounted: true, isWritable: false)
    }

    func mountUsingRegisteredPersonality(deviceIdentifier: String, readOnly: Bool) throws {
        calls.append("mountUsingRegisteredPersonality(\(deviceIdentifier),\(readOnly))")
        if let mountRegisteredPersonalityError {
            beforeRegisteredFailure?()
            throw mountRegisteredPersonalityError
        }
        let volume = scanner.volumes.first { $0.deviceIdentifier == deviceIdentifier } ?? scanner.volume
        let mounted = volume.copy(
            mountPoint: registeredPersonalityMountPointOverride ?? "/Volumes/\(volume.volumeName)",
            isMounted: true,
            isWritable: !readOnly && !registeredPersonalityMountsReadOnly
        )
        scanner.volume = mounted
        afterRegisteredPersonalityMount?(mounted)
    }

    func canReadRawDevice(_ deviceNode: String) -> Bool {
        rawReadCheckCount += 1
        return rawDeviceReadable
    }

    func resetMountFailureCircuit() {
        resetMountFailureCircuitCallCount += 1
    }
}

private final class BoundSafetyFakeMounter: FakeMounter, BoundWriteSafetyMounting {
    var boundSafetyResult = ProbeResult(safeForWrite: true, reason: "safe")
    private(set) var boundSafetyCallCount = 0

    func mountReadWriteWithBoundSafety(volume: DiskVolume, user: ConsoleUser) throws -> String {
        boundSafetyCallCount += 1
        guard boundSafetyResult.safeForWrite else {
            throw WritableMountSafetyError(
                deviceIdentifier: volume.deviceIdentifier,
                probeResult: boundSafetyResult
            )
        }
        return try mountReadWrite(volume: volume, user: user)
    }
}

private extension DiskVolume {
    static func testVolume(
        deviceIdentifier: String = "disk4s1",
        volumeUUID: String? = nil,
        diskUUID: String? = nil,
        mediaUUID: String? = nil,
        physicalDriveIdentity: String? = nil,
        parentWholeDisk: String? = nil,
        parentWholeDiskName: String? = nil,
        partitionMapPartitionOffset: Int64? = nil,
        size: Int64? = nil,
        volumeName: String = "Passport",
        filesystemType: String?,
        filesystemName: String?,
        mountPoint: String?,
        isMounted: Bool,
        isWritable: Bool
    ) -> DiskVolume {
        DiskVolume(
            deviceIdentifier: deviceIdentifier,
            deviceNode: "/dev/\(deviceIdentifier)",
            volumeUUID: volumeUUID,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            physicalDriveIdentity: physicalDriveIdentity
                ?? (partitionMapPartitionOffset == nil && size == nil ? "test-physical-drive" : nil),
            parentWholeDisk: parentWholeDisk,
            parentWholeDiskName: parentWholeDiskName,
            partitionMapPartitionOffset: partitionMapPartitionOffset,
            size: size,
            volumeName: volumeName,
            mediaName: volumeName,
            filesystemType: filesystemType,
            filesystemName: filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            isInternal: false
        )
    }

    func copy(
        volumeName: String? = nil,
        mediaName: String? = nil,
        filesystemType: String? = nil,
        filesystemName: String? = nil,
        mountPoint: String?,
        isMounted: Bool,
        isWritable: Bool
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
            volumeName: volumeName ?? self.volumeName,
            mediaName: mediaName ?? self.mediaName,
            filesystemType: filesystemType ?? self.filesystemType,
            filesystemName: filesystemName ?? self.filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            isInternal: isInternal
        )
    }
}
