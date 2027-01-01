@testable import NTFSAccessCore
@testable import NTFSAccessShared
@testable import NTFSMountDaemonCore
import Security
import XCTest

final class DaemonRunnerTests: XCTestCase {
    func testUnavailableDiskWatcherUsesShortScansUntilInstallationRecovers() {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        var attempts = 0
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore(),
            diskWatcherInstaller: {
                attempts += 1
                return attempts >= 2
            })
        runner.installDiskWatcher()
        XCTAssertEqual(runner.periodicScanIntervalSeconds, 3)
        runner.retryDiskWatcherIfNeeded()
        XCTAssertEqual(runner.periodicScanIntervalSeconds, 60)
        runner.retryDiskWatcherIfNeeded()
        XCTAssertEqual(attempts, 2)
    }

    func testUnavailableDiskWatcherPreservesAnExplicitShorterScanInterval() {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore(),
            configuration: DaemonConfiguration(scanIntervalSeconds: 1), diskWatcherInstaller: { false })
        runner.installDiskWatcher()
        XCTAssertEqual(runner.periodicScanIntervalSeconds, 1)
        runner.retryDiskWatcherIfNeeded()
        XCTAssertEqual(runner.periodicScanIntervalSeconds, 1)
    }

    func testDefaultPeriodicScanIntervalIsBoundedForLowControlPlaneOverhead() {
        XCTAssertEqual(DaemonConfiguration.defaultScanIntervalSeconds, 60)
        XCTAssertEqual(DaemonConfiguration().scanIntervalSeconds, 60)
    }
    func testScanNowQueuesScanWithoutBlockingStatusPath() {
        let initialVolume = DiskVolume(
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
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.scanNow(reason: "test")

        eventually(timeout: 1) {
            !stateStore.currentVolumeStates().isEmpty
        }
        let states = stateStore.currentVolumeStates()
        XCTAssertEqual(states.first?.mode, .readWrite)
        XCTAssertEqual(states.first?.mountPoint, "/Volumes/Passport")
    }

    func testScanNowReturnsQuicklyWhenAnotherScanIsAlreadyRunning() {
        let initialVolume = DiskVolume(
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
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.4
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.triggerScan(reason: "slow background")
        Thread.sleep(forTimeInterval: 0.05)

        let start = Date()
        runner.scanNow(reason: "manual while busy")
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertLessThan(elapsed, 0.2)
    }

    func testScanNowBlockingWaitsForReconcileBeforeReturning() {
        let initialVolume = DiskVolume(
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
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.1
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.scanNowBlocking(reason: "test blocking")

        let states = stateStore.currentVolumeStates()
        XCTAssertEqual(states.first?.mode, .readWrite)
        XCTAssertEqual(states.first?.mountPoint, "/Volumes/Passport")
    }

    func testTargetedScanRefreshesOneKnownVolumeWithoutDroppingSibling() {
        let firstVolume = Self.unmountedTestVolume()
        let secondVolume = DiskVolume(
            deviceIdentifier: "disk5s1",
            deviceNode: "/dev/disk5s1",
            volumeName: "Archive",
            mediaName: "Archive",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: false
        )
        let scanner = RunnerFakeDiskScanner(volumes: [firstVolume, secondVolume])
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.scanNowBlocking(reason: "initial")
        XCTAssertEqual(stateStore.currentVolumeStates().count, 2)
        let listCallsAfterInitialScan = scanner.listCallCount
        scanner.replaceVolume(DiskVolume(
            deviceIdentifier: firstVolume.deviceIdentifier,
            deviceNode: firstVolume.deviceNode,
            stableIdentity: firstVolume.stableIdentity,
            volumeName: "Renamed",
            mediaName: "Renamed",
            filesystemType: firstVolume.filesystemType,
            filesystemName: firstVolume.filesystemName,
            mountPoint: nil,
            isMounted: false,
            isWritable: false,
            isInternal: firstVolume.isInternal
        ))

        runner.scanVolumeBlocking(stableIdentity: firstVolume.stableIdentity, reason: "targeted")

        let states = stateStore.currentVolumeStates()
        XCTAssertEqual(states.count, 2)
        XCTAssertEqual(states.first { $0.stableIdentity == firstVolume.stableIdentity }?.volumeName, "Renamed")
        XCTAssertEqual(states.first { $0.stableIdentity == secondVolume.stableIdentity }?.volumeName, "Archive")
        XCTAssertEqual(scanner.listCallCount, listCallsAfterInitialScan)
        XCTAssertGreaterThan(scanner.infoCallCount(for: firstVolume.deviceIdentifier), 0)
    }

    func testTargetedScanRemovesKnownStateWhenDirectEvidenceShowsTargetIsNoLongerNTFS() {
        let initialVolume = Self.unmountedTestVolume()
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.scanNowBlocking(reason: "initial")
        XCTAssertEqual(stateStore.currentVolumeStates().count, 1)
        scanner.replaceVolume(DiskVolume(
            deviceIdentifier: initialVolume.deviceIdentifier,
            deviceNode: initialVolume.deviceNode,
            stableIdentity: initialVolume.stableIdentity,
            volumeName: "Reformatted",
            mediaName: "Reformatted",
            filesystemType: "apfs",
            filesystemName: "APFS",
            mountPoint: "/Volumes/Reformatted",
            isMounted: true,
            isWritable: true,
            isInternal: false
        ))

        runner.scanVolumeBlocking(stableIdentity: initialVolume.stableIdentity, reason: "targeted")

        XCTAssertTrue(stateStore.currentVolumeStates().isEmpty)
    }

    func testBurstOfNonBlockingTargetedScansForOneVolumeCoalesces() {
        let initialVolume = Self.unmountedTestVolume()
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.scanNowBlocking(reason: "initial")
        let baselineInfoCalls = scanner.infoCallCount(for: initialVolume.deviceIdentifier)
        let firstInfoGate = DispatchSemaphore(value: 0)
        scanner.infoGate = firstInfoGate

        for index in 0..<20 {
            runner.scanVolume(
                stableIdentity: initialVolume.stableIdentity,
                reason: "rescan-\(index)"
            )
        }

        eventually(timeout: 1) {
            scanner.infoCallCount(for: initialVolume.deviceIdentifier) > baselineInfoCalls
        }
        XCTAssertEqual(scanner.infoCallCount(for: initialVolume.deviceIdentifier), baselineInfoCalls + 1)
        scanner.infoGate = nil
        firstInfoGate.signal()
        eventually(timeout: 3) {
            stateStore.currentServiceState().operation == .idle
        }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertLessThan(scanner.infoCallCount(for: initialVolume.deviceIdentifier) - baselineInfoCalls, 20)
    }

    func testServiceStateShowsScanProgressWhileScanIsRunning() {
        let initialVolume = Self.unmountedTestVolume()
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.25
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.triggerScan(reason: "slow test")

        eventually(timeout: 1) {
            stateStore.currentServiceState().operation == .scanning
                && stateStore.currentServiceState().operationMessage.contains("slow test")
        }
        eventually(timeout: 1) {
            stateStore.currentServiceState().operation == .idle
                && stateStore.currentVolumeStates().first?.mode == .readWrite
        }
    }

    func testPeriodicScanDoesNotExposeProgressOrAdvanceStableDashboardGeneration() {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        scanner.listDelay = 0.25
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(
            orchestrator: orchestrator,
            stateStore: stateStore,
            configuration: DaemonConfiguration(scanIntervalSeconds: 1)
        )

        runner.startScanLoop()
        eventually(timeout: 2) {
            scanner.listCallFinishedAt(index: 0) != nil
                && stateStore.currentServiceState().operation == .idle
                && stateStore.currentVolumeStates().first?.mode == .readWrite
        }
        let stableGeneration = stateStore.currentDashboardState().generation

        eventually(timeout: 3) {
            scanner.listCallFinishedAt(index: 1) != nil
        }

        XCTAssertEqual(stateStore.currentServiceState().operation, .idle)
        XCTAssertEqual(stateStore.currentDashboardState().generation, stableGeneration)
    }

    func testXPCScanNowReplyQueuesFreshScanWithoutWaitingForDiskutil() throws {
        let initialVolume = Self.unmountedTestVolume()
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.3
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)
        let settingsURL = try makeTemporaryDirectory().appendingPathComponent("settings.plist")
        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: DaemonSettingsStore(fileURL: settingsURL),
            orchestrator: orchestrator,
            authorizer: AllowAllAuthorizer(),
            rateLimiter: XPCMutationRateLimiter(minimumInterval: 0)
        )
        let replyReceived = expectation(description: "scan-now reply")
        let start = Date()

        service.scanNow { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.message, "scan queued")
            replyReceived.fulfill()
        }

        wait(for: [replyReceived], timeout: 0.1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.2)

        eventually(timeout: 1) {
            !stateStore.currentVolumeStates().isEmpty
        }
        let states = stateStore.currentVolumeStates()
        XCTAssertEqual(states.first?.mode, .readWrite)
        XCTAssertEqual(states.first?.mountPoint, "/Volumes/Passport")
    }

    func testXPCScanNowBlockingWaitsForFreshScanBeforeReplying() throws {
        let initialVolume = Self.unmountedTestVolume()
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.1
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)
        let settingsURL = try makeTemporaryDirectory().appendingPathComponent("settings.plist")
        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: DaemonSettingsStore(fileURL: settingsURL),
            orchestrator: orchestrator,
            authorizer: AllowAllAuthorizer(),
            rateLimiter: XPCMutationRateLimiter(minimumInterval: 0)
        )
        let replyReceived = expectation(description: "blocking scan-now reply")

        service.scanNowBlocking { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.message, "scan completed")
            XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readWrite)
            replyReceived.fulfill()
        }

        wait(for: [replyReceived], timeout: 1)
    }

    func testXPCConnectionAuthorizerRestrictsDetailedStateToRootOrConsoleUser() throws {
        let connectionAuthorizer = XPCConnectionAuthorizer(
            consoleUserProvider: { ConsoleUser(uid: 501, gid: 20) }
        )
        let fixture = try makeServiceFixture(connectionAuthorizer: connectionAuthorizer)

        XCTAssertTrue(fixture.service.connectionAuthorizationForTesting(identity: XPCClientIdentity(
            uid: 0,
            gid: 0,
            executablePath: "/usr/local/bin/ntfsaccessctl"
        )).allowed)
        XCTAssertTrue(fixture.service.connectionAuthorizationForTesting(identity: XPCClientIdentity(
            uid: 501,
            gid: 20,
            executablePath: "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
        )).allowed)
        XCTAssertTrue(fixture.service.connectionAuthorizationForTesting(identity: XPCClientIdentity(
            uid: 501,
            gid: 20,
            executablePath: "/usr/local/bin/ntfsaccessctl"
        )).allowed)
        XCTAssertTrue(fixture.service.connectionAuthorizationForTesting(identity: XPCClientIdentity(
            uid: 501,
            gid: 20,
            executablePath: NTFSAccessPaths.privilegedRuntimeCLIExecutablePath
        )).allowed)

        let nonConsole = fixture.service.connectionAuthorizationForTesting(identity: XPCClientIdentity(
            uid: 502,
            gid: 20,
            executablePath: "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
        ))
        XCTAssertFalse(nonConsole.allowed)
        XCTAssertTrue(nonConsole.reason.contains("root or the signed-in console user"), nonConsole.reason)

        let copiedClient = fixture.service.connectionAuthorizationForTesting(identity: XPCClientIdentity(
            uid: 501,
            gid: 20,
            executablePath: "/tmp/ntfsaccessctl"
        ))
        XCTAssertFalse(copiedClient.allowed)
        XCTAssertTrue(copiedClient.reason.contains("installed NTFS Access path"), copiedClient.reason)
    }

    func testXPCClientKindRecognizesResolvedProtectedRuntimeExecutables() {
        XCTAssertEqual(
            XPCClientIdentity(
                uid: 0,
                gid: 0,
                executablePath: NTFSAccessPaths.privilegedRuntimeExecutablePath
            ).kind,
            .unknown
        )
        XCTAssertEqual(
            XPCClientIdentity(
                uid: 0,
                gid: 0,
                executablePath: NTFSAccessPaths.privilegedRuntimeCLIExecutablePath
            ).kind,
            .commandLine
        )
    }

    func testDashboardStateCapturesOneGenerationOfServiceAndVolumes() throws {
        let fixture = try makeServiceFixture()
        let initial = fixture.stateStore.currentDashboardState()

        fixture.service.scanNowBlocking { _ in }
        let reconciled = fixture.stateStore.currentDashboardState()

        XCTAssertEqual(initial.daemonInstanceIdentifier, reconciled.daemonInstanceIdentifier)
        XCTAssertGreaterThan(reconciled.generation, initial.generation)
        XCTAssertEqual(reconciled.serviceState.managedVolumeCount, reconciled.volumeStates.count)
        XCTAssertEqual(reconciled.volumeStates.first?.mode, .readWrite)

        let encoded = try NSKeyedArchiver.archivedData(withRootObject: reconciled, requiringSecureCoding: true)
        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [DashboardStateDTO.self, ServiceStateDTO.self, NSArray.self, VolumeStateDTO.self],
            from: encoded
        ) as? DashboardStateDTO)
        XCTAssertEqual(decoded.daemonInstanceIdentifier, reconciled.daemonInstanceIdentifier)
        XCTAssertEqual(decoded.generation, reconciled.generation)
        XCTAssertEqual(decoded.serviceState.managedVolumeCount, decoded.volumeStates.count)
    }

    func testXPCDeniedMutatingCallsDoNotScanRetryOrPersistSettings() throws {
        let fixture = try makeServiceFixture(authorizer: DenyAllAuthorizer())
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 2500, gid: 20, pid: 123))

        let scanResult = waitForOperation { session.scanNow($0) }
        let blockingScanResult = waitForOperation { session.scanNowBlocking($0) }
        let retryResult = waitForOperation { session.retryMounts($0) }
        let blockingRetryResult = waitForOperation { session.retryMountsBlocking($0) }
        let driveResult = waitForOperation { session.ejectDrive(stableIdentity: "volume", token: "stale", reply: $0) }
        let notificationsResult = waitForOperation { session.setNotificationsEnabled(false, reply: $0) }
        let durabilityResult = waitForOperation { session.setDurabilityMode(MountDurabilityMode.conservative.rawValue, reply: $0) }

        for result in [scanResult, blockingScanResult, retryResult, blockingRetryResult, driveResult, notificationsResult, durabilityResult] {
            XCTAssertFalse(result.success)
            XCTAssertTrue(result.message.contains("Not authorized"), result.message)
        }
        XCTAssertEqual(fixture.scanner.listCallCount, 0)
        XCTAssertEqual(fixture.settingsStore.load().notificationsEnabled, true)
        XCTAssertEqual(fixture.settingsStore.load().durabilityMode, .balanced)
        XCTAssertEqual(fixture.stateStore.currentServiceState().notificationsEnabled, true)
        XCTAssertEqual(fixture.stateStore.currentServiceState().durabilityMode, .balanced)
    }

    func testXPCDeniedRepairVolumeDoesNotScanOrMutate() throws {
        let fixture = try makeServiceFixture(authorizer: DenyAllAuthorizer())
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 2500, gid: 20, pid: 123))

        let result = waitForOperation {
            session.repairVolume(
                stableIdentity: "disk4s1",
                actionRawValue: VolumeRecoveryActionRaw.retryMount.rawValue,
                reply: $0
            )
        }

        XCTAssertFalse(result.success)
        XCTAssertTrue(result.message.contains("Not authorized"), result.message)
        XCTAssertEqual(fixture.scanner.listCallCount, 0)
    }

    func testXPCRepairGuidanceOnlyActionsDoNotScan() throws {
        let fixture = try makeServiceFixture()
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let unsafeResult = waitForOperation {
            session.repairVolume(
                stableIdentity: "disk4s1",
                actionRawValue: VolumeRecoveryActionRaw.showWindowsCleanupGuidance.rawValue,
                reply: $0
            )
        }
        let macFUSEResult = waitForOperation {
            session.repairVolume(
                stableIdentity: "disk4s1",
                actionRawValue: VolumeRecoveryActionRaw.showMacFUSEGuidance.rawValue,
                reply: $0
            )
        }

        XCTAssertTrue(unsafeResult.success, unsafeResult.message)
        XCTAssertTrue(unsafeResult.message.localizedCaseInsensitiveContains("Windows"), unsafeResult.message)
        XCTAssertTrue(macFUSEResult.success, macFUSEResult.message)
        XCTAssertTrue(macFUSEResult.message.localizedCaseInsensitiveContains("macFUSE"), macFUSEResult.message)
        XCTAssertEqual(fixture.scanner.listCallCount, 0)
    }

    func testXPCRepairRetryActionClearsBackoffAndCompletesTargetedScan() throws {
        let initialVolume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false,
            isInternal: false
        )
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.25
        scanner.infoDelay = 0.25
        let probe = RunnerFakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = RunnerFakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            nativeReadOnlyTakeoverRetryInterval: 3600,
            rawAccessReadinessCheckInterval: 3600
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)
        let settingsURL = try makeTemporaryDirectory().appendingPathComponent("settings.plist")
        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: DaemonSettingsStore(fileURL: settingsURL),
            orchestrator: orchestrator,
            authorizer: AllowAllAuthorizer(),
            rateLimiter: XPCMutationRateLimiter(minimumInterval: 0)
        )
        service.scanNowBlocking { _ in }
        XCTAssertEqual(stateStore.currentVolumeStates().first?.presentationState, .nativeReadOnly)

        probe.result = ProbeResult(safeForWrite: true, reason: "write probe passed")
        mounter.rawDeviceReadable = true
        let session = service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))
        let replyReceived = expectation(description: "repair retry reply")
        let start = Date()

        session.repairVolume(
            stableIdentity: initialVolume.stableIdentity,
            actionRawValue: VolumeRecoveryActionRaw.retryWritableTakeover.rawValue
        ) { result in
            XCTAssertTrue(result.success, result.message)
            XCTAssertEqual(result.message, "repair completed")
            replyReceived.fulfill()
        }

        wait(for: [replyReceived], timeout: 1)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.24)
        XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readWrite)
    }

    func testXPCRepairRejectsNonActionableGreenState() throws {
        let fixture = try makeServiceFixture()
        fixture.service.scanNowBlocking { _ in }
        XCTAssertEqual(fixture.stateStore.currentVolumeStates().first?.presentationState, .readWriteVerified)
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let result = waitForOperation {
            session.repairVolume(
                stableIdentity: fixture.scanner.volume.stableIdentity,
                actionRawValue: VolumeRecoveryActionRaw.retryMount.rawValue,
                reply: $0
            )
        }

        XCTAssertFalse(result.success)
        XCTAssertTrue(result.message.contains("not actionable"), result.message)
    }

    func testXPCEjectVolumeUnmountsPartitionAndKeepsItUnmountedUntilRetry() throws {
        let fixture = try makeServiceFixture()
        fixture.service.scanNowBlocking { _ in }
        let initialState = try XCTUnwrap(fixture.stateStore.currentVolumeStates().first)
        XCTAssertEqual(initialState.mode, .readWrite)
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let ejectResult = waitForOperation {
            session.ejectVolume(stableIdentity: initialState.stableIdentity, reply: $0)
        }

        XCTAssertTrue(ejectResult.success, ejectResult.message)
        XCTAssertEqual(ejectResult.message, "Partition ejected.")
        eventually(timeout: 1) {
            fixture.stateStore.currentVolumeStates().first?.mode == .unmounted
        }
        XCTAssertEqual(fixture.mounter.unmountCallCount, 1)

        let scanResult = waitForOperation { session.scanNowBlocking($0) }
        XCTAssertTrue(scanResult.success, scanResult.message)
        XCTAssertEqual(fixture.stateStore.currentVolumeStates().first?.mode, .unmounted)
        let ejected = try XCTUnwrap(fixture.stateStore.currentVolumeStates().first)
        XCTAssertEqual(ejected.presentationState, .ejected)
        XCTAssertEqual(ejected.primaryAction, .retryMount)
        XCTAssertTrue(ejected.reason.contains("User ejected this partition"))
        XCTAssertEqual(fixture.mounter.unmountCallCount, 1)

        let retryResult = waitForOperation { session.retryMountsBlocking($0) }
        XCTAssertTrue(retryResult.success, retryResult.message)
        XCTAssertEqual(fixture.stateStore.currentVolumeStates().first?.mode, .readWrite)
    }

    func testXPCEjectReportsUnmountFailure() throws {
        let fixture = try makeServiceFixture()
        fixture.service.scanNowBlocking { _ in }
        let initialState = try XCTUnwrap(fixture.stateStore.currentVolumeStates().first)
        fixture.mounter.unmountError = AppError(message: "device is busy")
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let result = waitForOperation {
            session.ejectVolume(stableIdentity: initialState.stableIdentity, reply: $0)
        }

        XCTAssertFalse(result.success)
        XCTAssertTrue(result.message.contains("device is busy"), result.message)
        XCTAssertEqual(fixture.stateStore.currentVolumeStates().first?.mode, .readWrite)
    }

    func testXPCRepairRetryMountWaitsForTargetedScanAndClearsEjectedState() throws {
        let fixture = try makeServiceFixture()
        fixture.service.scanNowBlocking { _ in }
        let initialState = try XCTUnwrap(fixture.stateStore.currentVolumeStates().first)
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let ejectResult = waitForOperation {
            session.ejectVolume(stableIdentity: initialState.stableIdentity, reply: $0)
        }
        XCTAssertTrue(ejectResult.success, ejectResult.message)
        eventually(timeout: 1) {
            fixture.stateStore.currentVolumeStates().first?.mode == .unmounted
        }

        fixture.scanner.infoDelay = 0.2
        let start = Date()
        let repairResult = waitForOperation {
            session.repairVolume(
                stableIdentity: initialState.stableIdentity,
                actionRawValue: VolumeRecoveryActionRaw.retryMount.rawValue,
                reply: $0
            )
        }

        XCTAssertTrue(repairResult.success, repairResult.message)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.18)
        let repairedState = try XCTUnwrap(fixture.stateStore.currentVolumeStates().first)
        XCTAssertEqual(repairedState.mode, .readWrite)
        XCTAssertFalse(repairedState.reason.localizedCaseInsensitiveContains("user ejected"))
    }

    func testXPCAllowedMutatingCallsPreserveExistingBehavior() throws {
        let fixture = try makeServiceFixture()
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let scanResult = waitForOperation { session.scanNow($0) }
        XCTAssertTrue(scanResult.success, scanResult.message)
        eventually(timeout: 1) {
            fixture.stateStore.currentVolumeStates().first?.mode == .readWrite
        }

        fixture.scanner.volume = Self.unmountedTestVolume()
        let blockingScanResult = waitForOperation { session.scanNowBlocking($0) }
        XCTAssertTrue(blockingScanResult.success, blockingScanResult.message)
        XCTAssertEqual(fixture.stateStore.currentVolumeStates().first?.mode, .readWrite)

        let notificationsResult = waitForOperation { session.setNotificationsEnabled(false, reply: $0) }
        XCTAssertTrue(notificationsResult.success, notificationsResult.message)
        XCTAssertFalse(fixture.settingsStore.load().notificationsEnabled)
        XCTAssertFalse(fixture.stateStore.currentServiceState().notificationsEnabled)

        let unmountsBeforeSettingChange = fixture.mounter.unmountCallCount
        let durabilityResult = waitForOperation { session.setDurabilityMode(MountDurabilityMode.performance.rawValue, reply: $0) }
        XCTAssertTrue(durabilityResult.success, durabilityResult.message)
        XCTAssertTrue(durabilityResult.message.contains("active mounts keep their current options"))
        XCTAssertEqual(fixture.settingsStore.load().durabilityMode, .performance)
        XCTAssertEqual(fixture.stateStore.currentServiceState().durabilityMode, .performance)
        XCTAssertEqual(fixture.mounter.unmountCallCount, unmountsBeforeSettingChange)
    }

    func testXPCRateLimitsScanAndRetryBurstsPerUser() throws {
        let limiter = XPCMutationRateLimiter(minimumInterval: 30)
        let fixture = try makeServiceFixture(rateLimiter: limiter)
        let session = fixture.service.sessionForTesting(identity: XPCClientIdentity(uid: 501, gid: 20, pid: 123))

        let firstScan = waitForOperation { session.scanNowBlocking($0) }
        let secondScan = waitForOperation { session.scanNowBlocking($0) }
        XCTAssertTrue(firstScan.success, firstScan.message)
        XCTAssertFalse(secondScan.success)
        XCTAssertTrue(secondScan.message.contains("Rate limited"), secondScan.message)

        fixture.probe.result = ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        )
        fixture.mounter.rawDeviceReadable = false
        let firstRetry = waitForOperation { session.retryMounts($0) }
        let secondRetry = waitForOperation { session.retryMounts($0) }
        XCTAssertTrue(firstRetry.success, firstRetry.message)
        XCTAssertFalse(secondRetry.success)
        XCTAssertTrue(secondRetry.message.contains("Rate limited"), secondRetry.message)
    }

    func testMutatingXPCAuthorizerAllowsConsoleGUIAndRootCLIButRejectsNonRootCLI() {
        let authorizer = MutatingXPCAuthorizer(
            consoleUserProvider: { ConsoleUser(uid: 501, gid: 20) }
        )

        XCTAssertTrue(authorizer.authorization(
            for: .retryMounts,
            client: XPCClientIdentity(
                uid: 501,
                gid: 20,
                executablePath: "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
            )
        ).allowed)
        XCTAssertTrue(authorizer.authorization(
            for: .setDurabilityMode,
            client: XPCClientIdentity(uid: 0, gid: 0, executablePath: "/usr/local/bin/ntfsaccessctl")
        ).allowed)

        let nonRootCLI = authorizer.authorization(
            for: .ejectVolume,
            client: XPCClientIdentity(uid: 501, gid: 20, executablePath: "/usr/local/bin/ntfsaccessctl")
        )
        XCTAssertFalse(nonRootCLI.allowed)
        XCTAssertTrue(nonRootCLI.reason.contains("command-line mutations require root"), nonRootCLI.reason)

        let nonConsoleGUI = authorizer.authorization(
            for: .scanNowBlocking,
            client: XPCClientIdentity(
                uid: 777,
                gid: 20,
                executablePath: "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
            )
        )
        XCTAssertFalse(nonConsoleGUI.allowed)
        XCTAssertTrue(nonConsoleGUI.reason.contains("signed-in console user's"), nonConsoleGUI.reason)
    }

    func testXPCClientCodeSigningRequirementUsesExactSortedUniqueCDHashes() throws {
        let first = Data(repeating: 0x11, count: 20)
        let second = Data(repeating: 0xaa, count: 20)

        let requirement = try XPCClientCodeSigningRequirement.requirement(cdHashes: [second, first, second])
        XCTAssertEqual(
            requirement,
            "cdhash H\"1111111111111111111111111111111111111111\" or cdhash H\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\""
        )
        var parsedRequirement: SecRequirement?
        XCTAssertEqual(
            SecRequirementCreateWithString(requirement as CFString, SecCSFlags(), &parsedRequirement),
            errSecSuccess
        )
        XCTAssertNotNil(parsedRequirement)
        XCTAssertThrowsError(try XPCClientCodeSigningRequirement.requirement(cdHashes: []))
        XCTAssertThrowsError(try XPCClientCodeSigningRequirement.requirement(cdHashes: [Data(repeating: 0, count: 19)]))
    }

    func testXPCClientTrustDetectsExtendedACLs() throws {
        let directory = try makeTemporaryDirectory()
        XCTAssertFalse(try XPCClientCodeSigningRequirement.hasExtendedACL(at: directory.path))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/chmod")
        process.arguments = ["+a", "everyone allow write", directory.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(try XPCClientCodeSigningRequirement.hasExtendedACL(at: directory.path))
    }

    func testXPCRetryMountsClearsRawAccessBackoffAndQueuesFreshScanWithoutWaiting() throws {
        let initialVolume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false,
            isInternal: false
        )
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.25
        let probe = RunnerFakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = RunnerFakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            nativeReadOnlyTakeoverRetryInterval: 3600,
            rawAccessReadinessCheckInterval: 3600
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)
        let settingsURL = try makeTemporaryDirectory().appendingPathComponent("settings.plist")
        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: DaemonSettingsStore(fileURL: settingsURL),
            orchestrator: orchestrator,
            authorizer: AllowAllAuthorizer(),
            rateLimiter: XPCMutationRateLimiter(minimumInterval: 0)
        )
        service.scanNowBlocking { _ in }
        XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readOnly)

        probe.result = ProbeResult(safeForWrite: true, reason: "write probe passed")
        mounter.rawDeviceReadable = true
        let replyReceived = expectation(description: "retry-mounts reply")
        let start = Date()

        service.retryMounts { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.message, "retry queued")
            replyReceived.fulfill()
        }

        wait(for: [replyReceived], timeout: 0.1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.2)
        eventually(timeout: 1) {
            stateStore.currentVolumeStates().first?.mode == .readWrite
        }
    }

    func testXPCRetryMountsBlockingClearsRawAccessBackoffAndWaitsForFreshScan() throws {
        let initialVolume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfs",
            filesystemName: "Windows NT Filesystem",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: false,
            isInternal: false
        )
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        let probe = RunnerFakeProbe(result: ProbeResult(
            safeForWrite: false,
            reason: "Error opening '/dev/disk4s1': Operation not permitted"
        ))
        let mounter = RunnerFakeMounter(scanner: scanner)
        mounter.rawDeviceReadable = false
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.dependenciesWithoutRegisteredFormatter,
            nativeReadOnlyTakeoverRetryInterval: 3600,
            rawAccessReadinessCheckInterval: 3600
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)
        let settingsURL = try makeTemporaryDirectory().appendingPathComponent("settings.plist")
        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: DaemonSettingsStore(fileURL: settingsURL),
            orchestrator: orchestrator,
            authorizer: AllowAllAuthorizer(),
            rateLimiter: XPCMutationRateLimiter(minimumInterval: 0)
        )

        service.scanNowBlocking { _ in }
        XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readOnly)

        probe.result = ProbeResult(safeForWrite: true, reason: "write probe passed")
        mounter.rawDeviceReadable = true
        let replyReceived = expectation(description: "retry-mounts reply")

        service.retryMountsBlocking { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.message, "retry completed")
            XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readWrite)
            replyReceived.fulfill()
        }

        wait(for: [replyReceived], timeout: 1)
    }

    func testBurstScanRequestsCoalesceWhileScanIsRunning() {
        let initialVolume = DiskVolume(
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
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.01
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        for index in 0..<20 {
            runner.triggerScan(reason: "burst-\(index)")
        }
        runner.scanNowBlocking(reason: "flush")

        XCTAssertLessThanOrEqual(scanner.listCallCount, 2)
        XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readWrite)
    }

    func testBurstDiskDisappearedEventsCoalesceWhileScanIsRunning() {
        let initialVolume = DiskVolume(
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
        let scanner = RunnerFakeDiskScanner(volume: initialVolume)
        scanner.listDelay = 0.01
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        for _ in 0..<20 {
            runner.handleDiskDisappeared()
        }
        runner.scanNowBlocking(reason: "flush disappeared events")

        XCTAssertLessThanOrEqual(scanner.listCallCount, 2)
        XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readWrite)
    }

    func testInitialDiskEnumerationBurstIsIncludedInSingleStartupScan() throws {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        scanner.listDelay = 0.2
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore())

        runner.startScanLoop()
        for _ in 0..<50 {
            runner.handleDiskAppeared()
        }

        eventually(timeout: 2) {
            scanner.listCallFinishedAt(index: 0) != nil
        }
        Thread.sleep(forTimeInterval: DaemonRunner.coalescedScanDebounceDelay * 3)

        XCTAssertEqual(
            scanner.listCallCount,
            1,
            "Disk Arbitration's initial enumeration must be represented by the startup inventory"
        )
    }

    func testDiskEventAfterStartupInventoryStillQueuesFollowUpScan() {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        scanner.listDelay = 0.2
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore())

        runner.startScanLoop()
        eventually(timeout: 2) {
            scanner.listCallStartedAt(index: 0) != nil
        }
        runner.handleDiskAppeared()

        eventually(timeout: 2) {
            scanner.listCallFinishedAt(index: 1) != nil
        }
        XCTAssertEqual(scanner.listCallCount, 2)
    }

    func testCoalescedDiskEventFollowUpWaitsForShortDebounce() throws {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        scanner.listDelay = 0.2
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore())

        runner.triggerScan(reason: "initial")
        eventually(timeout: 1) {
            scanner.listCallStartedAt(index: 0) != nil
        }
        for _ in 0..<20 {
            runner.handleDiskDescriptionChanged()
        }

        eventually(timeout: 1) {
            scanner.listCallFinishedAt(index: 0) != nil
        }
        let firstFinishedAt = try XCTUnwrap(scanner.listCallFinishedAt(index: 0))
        Thread.sleep(forTimeInterval: DaemonRunner.coalescedScanDebounceDelay / 2)
        XCTAssertNil(scanner.listCallStartedAt(index: 1))

        eventually(timeout: 1) {
            scanner.listCallStartedAt(index: 1) != nil
        }
        let secondStartedAt = try XCTUnwrap(scanner.listCallStartedAt(index: 1))
        XCTAssertGreaterThanOrEqual(
            secondStartedAt.timeIntervalSince(firstFinishedAt),
            DaemonRunner.coalescedScanDebounceDelay / 2
        )
    }

    func testBlockingScanWaitsForAlreadyQueuedCoalescedFollowUp() {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        scanner.listDelay = 0.2
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore())

        runner.triggerScan(reason: "initial")
        eventually(timeout: 1) {
            scanner.listCallStartedAt(index: 0) != nil
        }
        runner.handleDiskDescriptionChanged()

        runner.scanNowBlocking(reason: "blocking flush")

        XCTAssertNotNil(
            scanner.listCallStartedAt(index: 1),
            "blocking scans must include a coalesced follow-up that was queued before they waited"
        )
    }

    func testPeriodicScanWaitsForIdleIntervalAfterSlowScanCompletes() throws {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        scanner.listDelay = 1.2
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let runner = DaemonRunner(
            orchestrator: orchestrator,
            stateStore: DaemonStateStore(),
            configuration: DaemonConfiguration(scanIntervalSeconds: 1)
        )

        runner.startScanLoop()
        eventually(timeout: 2) {
            scanner.listCallFinishedAt(index: 0) != nil
        }
        eventually(timeout: 2) {
            scanner.listCallStartedAt(index: 1) != nil
        }

        let firstFinishedAt = try XCTUnwrap(scanner.listCallFinishedAt(index: 0))
        let secondStartedAt = try XCTUnwrap(scanner.listCallStartedAt(index: 1))
        XCTAssertGreaterThanOrEqual(
            secondStartedAt.timeIntervalSince(firstFinishedAt),
            0.9,
            "A slow scan must be followed by a complete idle interval before the next periodic scan"
        )
    }

    func testPeriodicScanWaitsForIdleIntervalAfterSlowEjectCompletes() throws {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        let mounter = RunnerFakeMounter(scanner: scanner)
        mounter.unmountDelay = 1.3
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(
            orchestrator: orchestrator,
            stateStore: stateStore,
            configuration: DaemonConfiguration(scanIntervalSeconds: 1)
        )

        runner.startScanLoop()
        eventually(timeout: 1) {
            stateStore.currentVolumeStates().first?.mode == .readWrite
        }
        let stableIdentity = try XCTUnwrap(stateStore.currentVolumeStates().first?.stableIdentity)

        let result = runner.ejectVolumeBlocking(stableIdentity: stableIdentity)
        let ejectFinishedAt = Date()
        XCTAssertEqual(result.volumes.first?.mode, .unmounted)
        eventually(timeout: 2) {
            scanner.listCallStartedAt(index: 1) != nil
        }

        let nextScanStartedAt = try XCTUnwrap(scanner.listCallStartedAt(index: 1))
        XCTAssertGreaterThanOrEqual(
            nextScanStartedAt.timeIntervalSince(ejectFinishedAt),
            0.9,
            "A periodic deadline that expires during eject must not scan immediately afterward"
        )
    }

    func testDiskEventInvalidatesSuccessfulWriteProbeCache() {
        let mountedVolume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )
        let scanner = RunnerFakeDiskScanner(volume: mountedVolume)
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            writeProbeRevalidationInterval: 3_600
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)

        runner.scanNowBlocking(reason: "baseline")
        runner.scanNowBlocking(reason: "cached refresh")
        XCTAssertEqual(writeProbeCount, 1)

        runner.handleDiskDescriptionChanged()
        runner.scanNowBlocking(reason: "flush disk event")

        XCTAssertEqual(writeProbeCount, 2)
        XCTAssertEqual(stateStore.currentVolumeStates().first?.mode, .readWrite)
    }

    func testCoalescedDiskEventInvalidatesSuccessfulWriteProbeCache() {
        let mountedVolume = DiskVolume(
            deviceIdentifier: "disk4s1",
            deviceNode: "/dev/disk4s1",
            volumeName: "Passport",
            mediaName: "Passport",
            filesystemType: "ntfsaccess",
            filesystemName: "NTFS Access",
            mountPoint: "/Volumes/Passport",
            isMounted: true,
            isWritable: true,
            isInternal: false
        )
        let scanner = RunnerFakeDiskScanner(volume: mountedVolume)
        scanner.listDelay = 0.2
        var writeProbeCount = 0
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe")),
            mounter: RunnerFakeMounter(scanner: scanner),
            mountPointWriteProbe: { _, _ in
                writeProbeCount += 1
                return .success(())
            },
            dependencyCheck: Self.readyDependencies,
            mountPathExists: { _ in true },
            managedMountPointIsActive: { _ in true },
            writeProbeRevalidationInterval: 3_600
        )
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: DaemonStateStore())

        runner.triggerScan(reason: "startup")
        eventually(timeout: 1) {
            scanner.listCallStartedAt(index: 0) != nil
        }
        runner.handleDiskDescriptionChanged()

        eventually(timeout: 2) {
            scanner.listCallFinishedAt(index: 1) != nil && writeProbeCount == 2
        }

        XCTAssertEqual(writeProbeCount, 2)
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

    private func eventually(timeout: TimeInterval, predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() {
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertTrue(predicate())
    }

    private static func successfulWriteProbe(_ mountPoint: String, _ user: ConsoleUser) -> Result<Void, Error> {
        .success(())
    }

    private static func unmountedTestVolume() -> DiskVolume {
        DiskVolume(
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
    }

    private func makeServiceFixture(
        authorizer: XPCMutatingAuthorizing = AllowAllAuthorizer(),
        connectionAuthorizer: XPCConnectionAuthorizing = XPCConnectionAuthorizer(),
        rateLimiter: XPCMutationRateLimiting = XPCMutationRateLimiter(minimumInterval: 0)
    ) throws -> ServiceFixture {
        let scanner = RunnerFakeDiskScanner(volume: Self.unmountedTestVolume())
        let probe = RunnerFakeProbe(result: ProbeResult(safeForWrite: true, reason: "safe"))
        let mounter = RunnerFakeMounter(scanner: scanner)
        let orchestrator = NTFSOrchestrator(
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            mountPointWriteProbe: Self.successfulWriteProbe,
            dependencyCheck: Self.readyDependencies
        )
        let stateStore = DaemonStateStore()
        let runner = DaemonRunner(orchestrator: orchestrator, stateStore: stateStore)
        let settingsURL = try makeTemporaryDirectory().appendingPathComponent("settings.plist")
        let settingsStore = DaemonSettingsStore(fileURL: settingsURL)
        let service = MountdXPCService(
            stateStore: stateStore,
            runner: runner,
            settingsStore: settingsStore,
            orchestrator: orchestrator,
            authorizer: authorizer,
            connectionAuthorizer: connectionAuthorizer,
            rateLimiter: rateLimiter
        )

        return ServiceFixture(
            service: service,
            scanner: scanner,
            probe: probe,
            mounter: mounter,
            stateStore: stateStore,
            settingsStore: settingsStore
        )
    }

    private func waitForOperation(
        _ invoke: (@escaping (OperationResultDTO) -> Void) -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> OperationResultDTO {
        let expectation = expectation(description: "operation reply")
        var output: OperationResultDTO?

        invoke { result in
            output = result
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1)
        return output ?? OperationResultDTO(success: false, message: "missing reply")
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-daemon-runner-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

private struct ServiceFixture {
    let service: MountdXPCService
    let scanner: RunnerFakeDiskScanner
    let probe: RunnerFakeProbe
    let mounter: RunnerFakeMounter
    let stateStore: DaemonStateStore
    let settingsStore: DaemonSettingsStore
}

private struct AllowAllAuthorizer: XPCMutatingAuthorizing {
    func authorization(for mutation: XPCMutation, client: XPCClientIdentity) -> XPCMutationAuthorization {
        .allowed
    }
}

private struct DenyAllAuthorizer: XPCMutatingAuthorizing {
    func authorization(for mutation: XPCMutation, client: XPCClientIdentity) -> XPCMutationAuthorization {
        XPCMutationAuthorization(allowed: false, reason: "test denied")
    }
}

private final class RunnerFakeDiskScanner: DiskScanning {
    var volume: DiskVolume {
        get { volumes[0] }
        set {
            let newValue = Self.withDefaultMutationIdentity(newValue)
            if let index = volumes.firstIndex(where: { $0.deviceIdentifier == newValue.deviceIdentifier }) {
                volumes[index] = newValue
            } else {
                volumes = [newValue]
            }
            recordMountedSource(for: newValue)
        }
    }
    var listDelay: TimeInterval = 0
    var infoDelay: TimeInterval = 0
    var infoGate: DispatchSemaphore?
    private let listCallLock = NSLock()
    private var listCallStartedTimes: [Date] = []
    private var listCallFinishedTimes: [Date] = []
    var listCallCount: Int {
        listCallLock.lock()
        defer { listCallLock.unlock() }
        return listCallStartedTimes.count
    }
    private var infoCallCounts: [String: Int] = [:]
    private var observedMountedSources: [String: String] = [:]
    private var volumes: [DiskVolume]

    init(volume: DiskVolume) {
        let volume = Self.withDefaultMutationIdentity(volume)
        self.volumes = [volume]
        recordMountedSource(for: volume)
    }

    init(volumes: [DiskVolume]) {
        self.volumes = volumes.map(Self.withDefaultMutationIdentity)
        self.volumes.forEach(recordMountedSource)
    }

    func listNTFSVolumes(externalOnly: Bool) throws -> [DiskVolume] {
        listCallLock.lock()
        listCallStartedTimes.append(Date())
        listCallLock.unlock()
        if listDelay > 0 {
            Thread.sleep(forTimeInterval: listDelay)
        }
        listCallLock.lock()
        listCallFinishedTimes.append(Date())
        listCallLock.unlock()
        return volumes
    }

    func listCallStartedAt(index: Int) -> Date? {
        listCallLock.lock()
        defer { listCallLock.unlock() }
        guard listCallStartedTimes.indices.contains(index) else { return nil }
        return listCallStartedTimes[index]
    }

    func listCallFinishedAt(index: Int) -> Date? {
        listCallLock.lock()
        defer { listCallLock.unlock() }
        guard listCallFinishedTimes.indices.contains(index) else { return nil }
        return listCallFinishedTimes[index]
    }

    func info(for deviceIdentifier: String) throws -> DiskVolume {
        infoCallCounts[deviceIdentifier, default: 0] += 1
        infoGate?.wait()
        if infoDelay > 0 {
            Thread.sleep(forTimeInterval: infoDelay)
        }
        if let matched = volumes.first(where: { $0.deviceIdentifier == deviceIdentifier }) {
            return matched
        }
        return volumes[0]
    }

    func mountedSource(at mountPoint: String) -> String? {
        observedMountedSources[mountPoint]
    }

    func mountedFingerprint(at mountPoint: String) -> MountedFilesystemFingerprint? {
        guard let source = observedMountedSources[mountPoint],
              let volume = volumes.first(where: { $0.mountPoint == mountPoint && $0.isMounted }) else {
            return nil
        }
        let seed = volume.deviceIdentifier.utf8.reduce(Int32(17)) { partial, byte in
            partial &* 31 &+ Int32(byte)
        }
        return MountedFilesystemFingerprint(
            source: source,
            target: mountPoint,
            filesystemType: volume.filesystemType ?? "macfuse",
            fsid0: seed == 0 ? 1 : seed,
            fsid1: 37
        )
    }

    func replaceVolume(_ newVolume: DiskVolume) {
        let newVolume = Self.withDefaultMutationIdentity(newVolume)
        if let index = volumes.firstIndex(where: { $0.deviceIdentifier == newVolume.deviceIdentifier }) {
            volumes[index] = newVolume
        } else {
            volumes.append(newVolume)
        }
        recordMountedSource(for: newVolume)
    }

    func infoCallCount(for deviceIdentifier: String) -> Int {
        infoCallCounts[deviceIdentifier, default: 0]
    }

    private func recordMountedSource(for volume: DiskVolume) {
        observedMountedSources = observedMountedSources.filter { $0.value != volume.deviceNode }
        if volume.isMounted, let mountPoint = volume.mountPoint, !mountPoint.isEmpty {
            observedMountedSources[mountPoint] = volume.deviceNode
        }
    }

    private static func withDefaultMutationIdentity(_ volume: DiskVolume) -> DiskVolume {
        guard volume.volumeUUID == nil,
              volume.diskUUID == nil,
              volume.mediaUUID == nil,
              volume.physicalDriveIdentity == nil else {
            return volume
        }
        return DiskVolume(
            deviceIdentifier: volume.deviceIdentifier,
            deviceNode: volume.deviceNode,
            stableIdentity: volume.stableIdentity,
            volumeUUID: volume.volumeUUID,
            diskUUID: volume.diskUUID,
            mediaUUID: volume.mediaUUID,
            physicalDriveIdentity: "runner-test-physical-\(volume.parentWholeDisk ?? volume.deviceIdentifier)",
            parentWholeDisk: volume.parentWholeDisk,
            parentWholeDiskName: volume.parentWholeDiskName,
            partitionMapPartitionOffset: volume.partitionMapPartitionOffset,
            size: volume.size,
            volumeName: volume.volumeName,
            mediaName: volume.mediaName,
            filesystemType: volume.filesystemType,
            filesystemName: volume.filesystemName,
            mountPoint: volume.mountPoint,
            isMounted: volume.isMounted,
            isWritable: volume.isWritable,
            isInternal: volume.isInternal
        )
    }
}

private final class RunnerFakeProbe: WriteSafetyProbing {
    var result: ProbeResult

    init(result: ProbeResult) {
        self.result = result
    }

    func checkWriteSafety(deviceNode: String) -> ProbeResult {
        result
    }
}

private final class RunnerFakeMounter: VolumeMounting {
    func waitForWorkerExit(volume: DiskVolume) throws {}

    private let scanner: RunnerFakeDiskScanner
    var rawDeviceReadable = true
    var unmountError: Error?
    var unmountDelay: TimeInterval = 0
    private(set) var unmountCallCount = 0

    init(scanner: RunnerFakeDiskScanner) {
        self.scanner = scanner
    }

    func mountReadWrite(volume: DiskVolume, user: ConsoleUser) throws -> String {
        let mountPoint = "/Volumes/NTFSAccess-\(volume.deviceIdentifier)"
        scanner.volume = DiskVolume(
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
            volumeName: volume.volumeName,
            mediaName: volume.mediaName,
            filesystemType: volume.filesystemType,
            filesystemName: volume.filesystemName,
            mountPoint: mountPoint,
            isMounted: true,
            isWritable: true,
            isInternal: volume.isInternal
        )
        return mountPoint
    }

    func mountReadOnly(volume: DiskVolume, user: ConsoleUser) throws -> String {
        XCTFail("read-only mount should not be used for a safe writable test volume")
        return ""
    }

    func canReadRawDevice(_ deviceNode: String) -> Bool {
        rawDeviceReadable
    }

    func unmount(volume: DiskVolume, force: Bool) throws {
        unmountCallCount += 1
        if unmountDelay > 0 {
            Thread.sleep(forTimeInterval: unmountDelay)
        }
        if let unmountError {
            throw unmountError
        }
        scanner.volume = scanner.volume.copy(mountPoint: nil, isMounted: false, isWritable: false)
    }

    func mountNativeReadOnly(deviceIdentifier: String) throws {
        XCTFail("native read-only mount should not be used for a safe writable test volume")
    }

    func mountUsingRegisteredPersonality(deviceIdentifier: String, readOnly: Bool) throws {
        scanner.volume = scanner.volume.copy(
            mountPoint: "/Volumes/\(scanner.volume.volumeName)",
            isMounted: true,
            isWritable: !readOnly
        )
    }
}

private extension DiskVolume {
    func copy(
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
            volumeName: volumeName,
            mediaName: mediaName,
            filesystemType: filesystemType,
            filesystemName: filesystemName,
            mountPoint: mountPoint,
            isMounted: isMounted,
            isWritable: isWritable,
            isInternal: isInternal
        )
    }
}
