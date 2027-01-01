import AppKit
import Darwin
import Foundation
import NTFSAccessControl
import NTFSAccessCore
import NTFSAccessShared

@main @MainActor
struct NTFSAccessCtlMain {
    let command: String
    let json: Bool
    private let client = XPCClient()

    static func main() async {
        let raw = Array(CommandLine.arguments.dropFirst())
        let args = raw.filter { $0 != "--json" }
        let cli = Self(command: args.first ?? "help", json: raw.contains("--json"))
        do {
            guard raw.count - args.count <= 1 else { throw AppError(message: "Duplicate --json flag.") }
            try await cli.run(Array(args.dropFirst()))
        } catch {
            let failure = Failure(error)
            if cli.json {
                cli.write(Failed(command: cli.command, error: failure))
            } else {
                fputs("Error: \(failure.message)\n", stderr)
            }
            exit(1)
        }
    }

    private func run(_ args: [String]) async throws {
        let takesArguments = ["list-volumes", "dashboard", "details", "drive-info", "notifications", "durability",
                              "scan-now", "retry-mounts", "repair-volume", "mount", "fix", "eject-volume",
                              "eject", "open", "mount-all", "eject-all", "partition-ntfs", "tail-log",
                              "settings", "report", "apply-signed-update", "install-update", "install-dashboard"]
        if !args.isEmpty && !takesArguments.contains(command) {
            throw AppError(message: "Unexpected arguments for \(command).")
        }
        if DashboardInstallation.edition == "Light",
           ["show", "quit", "settings", "install-update", "download-update", "install-dashboard"].contains(command) {
            throw Failure(code: "light_edition", message: "This command requires Full. To stay on Light, use the Light installer.")
        }
        switch command {
        case "help", "--help", "-h": printHelp()
        case "version", "--version":
            let version = ReleaseCheck.current
            emit(["version": version, "edition": DashboardInstallation.edition ?? "Legacy",
                  "dashboardHash": DashboardInstallation.dashboardHash ?? "",
                  "engineVersion": DashboardInstallation.engineVersion ?? version], version)
        case "doctor": runDoctor()
        case "status": try runStatus()
        case "list-volumes": try runListVolumes(arguments: args)
        case "list-filesystems": try runListFilesystems()
        case "notifications": try runNotifications(arguments: args)
        case "durability": try runDurability(arguments: args)
        case "scan-now": try runScanNow(arguments: args)
        case "retry-mounts": try runRetryMounts(arguments: args)
        case "dashboard": try dashboard(args)
        case "drive-info": try driveInfo(args)
        case "mount", "fix", "open", "details", "eject", "eject-volume", "repair-volume": try volume(args)
        case "mount-all", "eject-all": try drive(args)
        case "partition-ntfs": try runPartitionNTFS(arguments: args)
        case "tail-log": try runTailLog(arguments: args)
        case "settings": try settings(args)
        case "report": try report(args)
        case "apply-signed-update":
            do { try UpdateInstallation.apply(args) }
            catch UpdateError.mounted { exit(20) }
            catch UpdateError.busy { exit(21) }
            catch UpdateError.signature { exit(22) }
            catch UpdateError.systemInstaller { exit(23) }
        case "install-dashboard":
            try asUser()
            guard args.count == 1 else { throw AppError(message: "Use install-dashboard DIRECTORY.") }
            let folder = URL(fileURLWithPath: args[0], isDirectory: true)
            let data = try Data(contentsOf: folder.appendingPathComponent("NTFSAccess-dashboard.json"))
            guard let ticket = DashboardRelease.verified(data) else { throw UpdateError.signature }
            let archive = try Data(contentsOf: folder.appendingPathComponent("NTFSAccess-dashboard.zip"))
            try await DashboardInstallation.install(ticket: data, archive: archive, expected: ticket.version)
            emit(["version": ticket.version, "component": "dashboard"], "Dashboard updated.")
        case "download-update":
            try asUser()
            let release = try await ReleaseCheck.latestRelease()
            if release.available {
                let verified = try await SignedUpdate.prepare(release)
                emit(["state": "ready", "component": verified.component, "version": verified.version], "Ready to install " + verified.version)
            } else {
                emit(["state": "current", "version": release.installed], "Up to date")
            }
        case "update-status":
            try asUser()
            if DashboardInstallation.edition == "Light" {
                emit(["state": "manual", "edition": "Light", "version": ReleaseCheck.current], "Use the Light installer to update.")
            } else if let staged = await SignedUpdate.cached() {
                emit(["state": "ready", "component": staged.component, "version": staged.version], "Ready to install " + staged.version)
            } else {
                emit(["state": "idle", "version": ReleaseCheck.current], "No verified update downloaded.")
            }
        case "install-update":
            try asUser()
            guard args.count == 2, args[0] == "--version" else {
                throw AppError(message: "Use install-update --version X.Y.Z with the downloaded version.")
            }
            try await UpdateInstallation.install(version: args[1])
            emit(["state": "installed", "version": args[1]], "Installed " + args[1])
        case "check-update":
            try asUser()
            let release = try await ReleaseCheck.latestRelease()
            emit(release, "Installed \(release.installed), latest \(release.latest), update available \(release.available)")
        case "show", "quit", "disk-utility", "privacy-settings", "github", "like", "star", "releases":
            try application()
        default: throw AppError(message: "Unknown command: \(command)")
        }
    }

    private func asUser() throws {
        guard geteuid() != 0 else {
            throw Failure(code: "user_required", message: "Run this command as the signed-in user without sudo.")
        }
    }

    private func admin() throws {
        guard geteuid() == 0 else {
            throw Failure(code: "admin_required", message: "This service change requires administrator privileges. Run the installed command with sudo.")
        }
    }

    private func printSuccessfulOperation(_ result: OperationResultDTO) throws {
        guard result.success else {
            throw Failure(code: "operation_failed", message: result.message.isEmpty ? "Operation failed" : result.message)
        }
        emit(["message": result.message], result.message)
    }

    private func dashboard(_ args: [String]) throws {
        guard args.isEmpty || (args.count == 2 && args[0] == "--disk") else {
            throw AppError(message: "Use dashboard [--disk diskX].")
        }
        let snapshot = try client.getDashboardStateSync()
        let rows = snapshot.volumeStates.filter { $0.isExternal && (args.isEmpty || $0.parentWholeDisk == args[1]) }
        if !args.isEmpty && rows.isEmpty { throw Failure(code: "not_found", message: "Drive unavailable.") }
        let drives = Dictionary(grouping: rows, by: \.parentWholeDisk)
        let data = DashboardResult(generation: snapshot.generation, service: snapshot.serviceState,
            drives: drives.keys.sorted().map { DriveResult(disk: $0, rows: drives[$0] ?? []) })
        emit(data)
    }

    private func driveInfo(_ args: [String]) throws {
        let target = try VolumeSelector(args)
        let row = try target.resolve(client.getVolumeStatesSync())
        let info: DriveInfo
        do {
            info = try DriveInfo.read(device: row.deviceIdentifier, parent: row.parentWholeDisk)
        } catch {
            throw Failure(code: "unavailable", message: error.localizedDescription)
        }
        guard let current = try? target.resolve(client.getVolumeStatesSync()),
              current.stableIdentity == row.stableIdentity, current.deviceIdentifier == row.deviceIdentifier,
              current.parentWholeDisk == row.parentWholeDisk, current.driveEjectToken == row.driveEjectToken else {
            throw Failure(code: "unavailable", message: "Drive changed. Refresh the dashboard and try again.")
        }
        emit(info)
    }

    private func volume(_ args: [String]) throws {
        var selector = args
        var action: VolumeRecoveryActionRaw = .retryMount
        if command == "repair-volume", let i = selector.firstIndex(of: "--action") {
            guard i + 1 < selector.count, let value = VolumeRecoveryActionRaw(rawValue: selector[i + 1]),
                  value != .none && value != .openInFinder else {
                throw AppError(message: "Expected a valid repair action.")
            }
            selector.removeSubrange(i...i + 1)
            action = value
        }
        let target = try VolumeSelector(selector)
        if !["open", "details"].contains(command) { try admin() }
        let row = try target.resolve(client.getVolumeStatesSync())
        let id = row.stableIdentity
        if command == "details" { return emit(VolumeResult(row)) }
        if command != "repair-volume" && !row.dashboardActions.contains(command == "eject-volume" ? "eject" : command) {
            throw Failure(code: "unavailable", message: "Action unavailable for \(row.deviceIdentifier). Check details.")
        }
        switch command {
        case "open":
            try asUser()
            guard row.mountPoint.hasPrefix("/Volumes/"),
                  DriveStorage.read(device: row.deviceIdentifier, parent: row.parentWholeDisk,
                                    mountPoint: row.mountPoint)?.volumeBytes != nil,
                  NSWorkspace.shared.open(URL(fileURLWithPath: row.mountPoint, isDirectory: true)) else {
                throw Failure(code: "unavailable", message: "Could not verify or open the mount point.")
            }
            emit(["mountPoint": row.mountPoint], row.mountPoint)
        case "eject", "eject-volume":
            try printSuccessfulOperation(client.ejectVolumeSync(stableIdentity: id))
        default:
            if command == "fix" { action = row.primaryAction }
            let response = try client.repairVolumeSync(stableIdentity: id, action: action)
            if [.openFullDiskAccess, .showMacFUSEGuidance, .showWindowsCleanupGuidance].contains(action), response.success {
                throw Failure(code: "user_action_required", message: response.message)
            }
            try printSuccessfulOperation(response)
        }
    }

    private func drive(_ args: [String]) throws {
        guard args.count == 4, args[0] == "--disk", args[2] == "--token", !args[3].isEmpty else {
            throw AppError(message: "Use --disk diskX --token TOKEN from the current dashboard.")
        }
        try admin()
        let group = try DriveCommands(disk: args[1], rows: client.getVolumeStatesSync(), expected: args[3])
        if command == "eject-all" {
            guard let anchor = group.members.first else {
                throw Failure(code: "unavailable", message: "Eject All is unavailable for this drive.")
            }
            try printSuccessfulOperation(client.ejectDriveSync(stableIdentity: anchor.stableIdentity, token: group.token))
        } else {
            let result = try group.mountAll(client: client)
            guard result.offline.isEmpty else {
                throw Failure(code: "partial_mount", message: "Still offline: " + result.offline.joined(separator: ", ")
                              + ". Check dashboard for locked or unsupported volumes.", mountResult: result)
            }
            emit(result, result.mounted.isEmpty ? "All volumes already mounted." : "Mounted " + result.mounted.joined(separator: ", "))
        }
    }

    private func settings(_ args: [String]) throws {
        try asUser()
        // macOS treats the copy inside NTFS Access.app as part of the menu
        // bundle. Only the standalone tool needs to select its suite explicitly.
        let store = Bundle.main.bundleIdentifier == DashboardPreferences.domain
            ? UserDefaults.standard : UserDefaults(suiteName: DashboardPreferences.domain)
        guard let defaults = store else {
            throw Failure(code: "unavailable", message: "Cannot access menu preferences.")
        }
        let launch = AppLaunchPreferences(defaults: defaults)
        if args.count == 3, args[0] == "set" {
            try DashboardPreferences.set(args[1], args[2], defaults: defaults, launch: launch)
            guard defaults.synchronize() else {
                throw Failure(code: "save_failed", message: "Unable to save menu preferences.")
            }
            DistributedNotificationCenter.default().postNotificationName(DashboardPreferences.changed,
                object: nil, userInfo: nil, deliverImmediately: true)
        } else if !args.isEmpty && args != ["get"] {
            throw AppError(message: "Use settings [get | set NAME VALUE].")
        }
        emit(DashboardPreferences(defaults: defaults, launch: launch.configuration))
    }

    private func application() throws {
        try asUser()
        let workspace = NSWorkspace.shared
        if command == "quit" {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: DashboardPreferences.domain)
                .filter { $0.bundleURL.map { DashboardInstallation.appPaths.contains($0.path) } == true }
            guard apps.allSatisfy({ $0.terminate() }) else {
                throw Failure(code: "operation_failed", message: "The menu app could not be asked to quit.")
            }
            return emit(["requested": apps.count], apps.isEmpty ? "Already closed." : "Quit requested.")
        }
        let url: URL?
        switch command {
        case "show": url = URL(fileURLWithPath: "/Applications/NTFS Access.app")
        case "disk-utility": url = workspace.urlForApplication(withBundleIdentifier: "com.apple.DiskUtility")
        case "privacy-settings": url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        case "releases": url = ReleaseCheck.releases
        default: url = ReleaseCheck.repository
        }
        guard let url, workspace.open(url) else {
            throw Failure(code: "operation_failed", message: "macOS could not open the requested destination.")
        }
        emit(["opened": url.absoluteString], "Opened \(url.absoluteString)")
    }

    private func report(_ args: [String]) throws {
        guard args.isEmpty || args == ["--copy"] else { throw AppError(message: "Use report [--copy].") }
        if !args.isEmpty { try asUser() }
        let snapshot = try client.getDashboardStateSync()
        let rows = snapshot.volumeStates.filter(\.isExternal)
        let report = ProblemReport(health: snapshot.serviceState.health, operation: snapshot.serviceState.operation,
                                   volumes: rows.map(\.presentationState), mounted: rows.filter { !$0.mountPoint.isEmpty }.count)
        if !args.isEmpty {
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(report.text, forType: .string) else {
                throw Failure(code: "operation_failed", message: "Could not copy the report.")
            }
        }
        emit(report, report.text)
    }

    private func runDoctor() {
        let report = DependencyChecker.run(requireRoot: false)
        if json { return emit(DoctorResult(report: report, mountReady: report.mountReady, formatReady: report.formatReady)) }
        print("System: \(report.operatingSystem)")
        print("Architecture: \(report.architecture)")
        print("Formatter personality: \(report.ntfsFormatterPersonalityName)")
        print("ntfs-3g: \(report.ntfs3gPath ?? "not found")")
        print("ntfs-3g.probe: \(report.ntfs3gProbePath ?? "not found")")
        print("mkntfs: \(report.mkntfsPath ?? "not found")")
        print("ntfsfix: \(report.ntfsfixPath ?? "not found")")
        print("ntfslabel: \(report.ntfslabelPath ?? "not found")")
        print("macFUSE helper: \(report.macFUSEHelperPath ?? "not found")")
        print("macFUSE installed files version: \(report.macFUSEInstalledVersion ?? "unknown")")
        print("macFUSE loaded runtime version: \(report.macFUSELoadedVersion ?? "unknown")")
        print("macFUSE active boot image version: \(report.macFUSEActiveAuxKCVersion ?? "unknown")")
        print("macFUSE readiness: \(report.macFUSEReadiness.rawValue)")
        print("Formatter bundle path: \(report.formatterBundlePath ?? "not found")")
        print("Formatter bundle installed: \(report.formatterBundleInstalled)")
        print("Formatter personality registered: \(report.formatterPersonalityRegistered)")
        print("Installed app signature: \(report.installedAppSignatureDescription)")
        print("Running mount daemon: \(report.runningMountDaemonProgram ?? "not running")")
        print("Running mount daemon signature: \(report.runningMountDaemonSignatureDescription)")
        print("Filesystem mount wrapper uses app helper: \(report.installedMountWrapperUsesAppHelper)")
        if !report.formatterProbeOrders.isEmpty {
            let formattedOrders = report.formatterProbeOrders
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")
            print("Formatter probe orders: \(formattedOrders)")
        }
        if !report.detectedNTFSPersonalities.isEmpty {
            print("Detected NTFS personalities: \(report.detectedNTFSPersonalities.joined(separator: ", "))")
        }

        print("Mount readiness: \(report.mountReady ? "ready" : "blocked")")
        for issue in report.mountIssues {
            print("- [mount] \(issue)")
        }

        print("Format readiness: \(report.formatReady ? "ready" : "blocked")")
        for issue in report.formatIssues {
            print("- [format] \(issue)")
        }

        for note in report.advisoryNotes {
            print("- [note] \(note)")
        }
    }

    private func runStatus() throws {
        let state = try client.getServiceStateSync()
        if json { return emit(state) }
        print("health=\(state.healthRawValue)")
        print("managedVolumeCount=\(state.managedVolumeCount)")
        print("degradedVolumeCount=\(state.degradedVolumeCount)")
        print("notificationsEnabled=\(state.notificationsEnabled)")
        print("durabilityMode=\(state.durabilityModeRawValue)")
        if state.warningCount > 0 {
            print("warningCount=\(state.warningCount)")
            print("lastWarning=\(state.lastWarning)")
        }
        if !state.lastError.isEmpty {
            print("lastError=\(state.lastError)")
        }
    }

    private func runListVolumes(arguments: [String]) throws {
        for argument in arguments where argument != "--verbose" {
            throw AppError(message: "Unknown list-volumes option: \(argument)")
        }

        let verbose = arguments.contains("--verbose")
        let states = try client.getVolumeStatesSync()
        if json { return emit(states) }
        if states.isEmpty {
            print("No managed NTFS volumes")
            return
        }

        print(verbose
            ? "DEVICE\tMODE\tMOUNTPOINT\tNAME\tPARENT_WHOLE_DISK\tPARENT_WHOLE_DISK_NAME\tREASON"
            : "DEVICE\tMODE\tMOUNTPOINT\tNAME\tREASON"
        )
        for state in states {
            let reason = state.reason.replacingOccurrences(of: "\n", with: " ")
            if verbose {
                print("\(state.deviceIdentifier)\t\(state.modeRawValue)\t\(state.mountPoint)\t\(state.volumeName)\t\(state.parentWholeDisk)\t\(state.parentWholeDiskName)\t\(reason)")
            } else {
                print("\(state.deviceIdentifier)\t\(state.modeRawValue)\t\(state.mountPoint)\t\(state.volumeName)\t\(reason)")
            }
        }
    }

    private func runScanNow(arguments: [String]) throws {
        guard arguments.count <= 1, arguments.allSatisfy({ ["--wait", "--blocking"].contains($0) }) else {
            throw AppError(message: "Expected one optional --wait flag.")
        }
        try admin()
        let wait = !arguments.isEmpty
        let result = try wait
            ? client.scanNowBlockingSync()
            : client.scanNowSync()
        try printSuccessfulOperation(result)
    }

    private func runRetryMounts(arguments: [String]) throws {
        guard arguments.count <= 1, arguments.allSatisfy({ ["--wait", "--blocking"].contains($0) }) else {
            throw AppError(message: "Unknown retry-mounts option. Use one optional --wait flag.")
        }
        try admin()
        let wait = !arguments.isEmpty
        let result = try wait ? client.retryMountsBlockingSync() : client.retryMountsSync()
        try printSuccessfulOperation(result)
    }

    private func runNotifications(arguments: [String]) throws {
        guard arguments.count <= 1 else { throw AppError(message: "Expected one value.") }
        let subcommand = arguments.first ?? "status"

        switch subcommand {
        case "status":
            let state = try client.getServiceStateSync()
            if json { return emit(["notificationsEnabled": state.notificationsEnabled]) }
            print("notificationsEnabled=\(state.notificationsEnabled)")
        case "on":
            try admin()
            let result = try client.setNotificationsEnabledSync(true)
            try printSuccessfulOperation(result)
        case "off":
            try admin()
            let result = try client.setNotificationsEnabledSync(false)
            try printSuccessfulOperation(result)
        default:
            throw AppError(message: "Unknown notifications command: \(subcommand)")
        }
    }

    private func runDurability(arguments: [String]) throws {
        guard arguments.count <= 1 else { throw AppError(message: "Expected one value.") }
        let subcommand = arguments.first ?? "status"

        switch subcommand {
        case "status":
            let state = try client.getServiceStateSync()
            if json { return emit(state) }
            print("durabilityMode=\(state.durabilityModeRawValue)")
            if state.warningCount > 0 {
                print("warningCount=\(state.warningCount)")
                print("lastWarning=\(state.lastWarning)")
            }
        case "performance":
            try admin()
            let result = try client.setDurabilityModeSync(.performance)
            try printSuccessfulOperation(result)
        case "balanced":
            try admin()
            let result = try client.setDurabilityModeSync(.balanced)
            try printSuccessfulOperation(result)
        case "conservative":
            try admin()
            let result = try client.setDurabilityModeSync(.conservative)
            try printSuccessfulOperation(result)
        default:
            throw AppError(message: "Unknown durability command: \(subcommand)")
        }
    }

    private func runListFilesystems() throws {
        if json {
            let raw = try Shell.runChecked("/usr/sbin/diskutil", ["listFilesystems", "-plist"], timeout: 20)
            return emit(try PropertyListDecoder().decode([FileSystemResult].self, from: Data(raw.stdout.utf8)))
        }
        let output = try FileSystemPersonalityInspector.listFormattableFileSystems()
        print(output, terminator: output.hasSuffix("\n") ? "" : "\n")
    }

    private func runPartitionNTFS(arguments: [String]) throws {
        for flag in ["--disk", "--names", "--dry-run", "--confirm", "--yes-destroy"] {
            guard arguments.filter({ $0 == flag }).count <= 1 else {
                throw AppError(message: "Duplicate partition option: \(flag)")
            }
        }
        var wholeDisk: String?
        var names: [String] = []
        var dryRunOnly = false
        var confirmed = false
        var typedConfirmation: String?
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--disk":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing value after --disk")
                }
                wholeDisk = arguments[index + 1]
                index += 2
            case "--names":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing value after --names")
                }
                names = arguments[index + 1]
                    .split(separator: ",", omittingEmptySubsequences: false)
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                index += 2
            case "--yes-destroy":
                confirmed = true
                index += 1
            case "--dry-run":
                dryRunOnly = true
                index += 1
            case "--confirm":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing value after --confirm")
                }
                typedConfirmation = arguments[index + 1]
                index += 2
            default:
                throw AppError(message: "Unknown partition-ntfs option: \(argument)")
            }
        }

        guard let wholeDisk else {
            throw AppError(message: "Missing --disk /dev/diskX")
        }
        let request = try NTFSPartitionRequest(wholeDisk: wholeDisk, volumeNames: names)
        let partitioner = NTFSPartitioner()
        let summary = try partitioner.dryRunSummary(request: request)
        if !json {
            for line in summary.humanReadableLines { print(line) }
        }
        if dryRunOnly {
            guard !confirmed, typedConfirmation == nil else {
                throw AppError(message: "--dry-run cannot be combined with destructive confirmation options.")
            }
            if json {
                return emit(PartitionPreview(disk: summary.deviceIdentifier, sizeBytes: summary.sizeBytes,
                    partitionMap: summary.partitionMap, plannedVolumeNames: summary.plannedVolumeNames))
            }
            print("Execution disabled: public diskutil cannot partition a descriptor-pinned whole disk safely.")
            return
        }

        guard confirmed else {
            throw AppError(message: "Refusing to partition without --yes-destroy. This erases the whole disk.")
        }
        guard let typedConfirmation else {
            throw AppError(message: "Refusing to partition without --confirm \"\(summary.confirmationPhrase)\".")
        }

        let result = try partitioner.partition(
            request: request,
            expectedSummary: summary,
            confirmation: typedConfirmation
        )
        if !result.stdoutTrimmed.isEmpty {
            print(result.stdoutTrimmed)
        }
        if !result.stderrTrimmed.isEmpty {
            fputs(result.stderrTrimmed + "\n", stderr)
        }
    }

    private func runTailLog(arguments: [String]) throws {
        guard arguments.count <= 1 else {
            throw AppError(message: "tail-log accepts at most one line-count argument")
        }
        let lines: Int
        if let argument = arguments.first {
            guard let parsed = Int(argument), (0...10_000).contains(parsed) else {
                throw AppError(message: "tail-log line count must be between 0 and 10000")
            }
            lines = parsed
        } else {
            lines = 200
        }
        let windows: [(String, TimeInterval)] = [
            ("15m", 12),
            ("5m", 8),
            ("1m", 6)
        ]

        var lastError: Error?
        for (window, timeout) in windows {
            do {
                let result = try Shell.runChecked(
                    "/usr/bin/log",
                    [
                        "show",
                        "--style", "compact",
                        "--predicate", "subsystem == 'com.ntfsaccess'",
                        "--last", window
                    ],
                    timeout: timeout
                )

                let outputLines = result.stdout.split(separator: "\n")
                let tail = outputLines.suffix(lines)
                if json { return emit(["lines": tail.map(String.init)]) }
                for line in tail {
                    print(String(line))
                }
                if tail.isEmpty {
                    print("No recent NTFS Access log entries found in the last \(window).")
                }
                return
            } catch {
                lastError = error
                if !error.localizedDescription.localizedCaseInsensitiveContains("timed out") {
                    throw error
                }
            }
        }

        if let lastError {
            throw lastError
        }
    }

    private func printHelp() {
        let usage = """
        ntfsaccessctl COMMAND [--json]
        Read the current dashboard first. Use one volume selector, --device diskXsY or --stable-identity ID.
        Read-only commands
          help | version | doctor | status | list-volumes [--verbose] | list-filesystems
          dashboard [--disk diskX] | details SELECTOR | report [--copy] | tail-log [N]
          drive-info SELECTOR (on-demand SMART health, hardware and USB connection)
        Administrator commands
          scan-now [--wait] | retry-mounts [--wait]
          mount SELECTOR | eject SELECTOR | fix SELECTOR | eject-volume SELECTOR
          repair-volume SELECTOR [--action retryMount|retryWritableTakeover|rescan]
          mount-all --disk diskX --token TOKEN (NTFS and supported macOS volumes)
          eject-all --disk diskX --token TOKEN (entire drive, including other formats)
          notifications [status|on|off]
          durability [status|performance|balanced|conservative]
          Reading notifications and durability needs no administrator rights.
        Signed-in user commands
          settings [get] | settings set NAME VALUE
          start-with-mac, start-minimized, tips, auto-updates accept on or off
          language accepts system, en, zh, ar, fr, ru, es
          appearance accepts system, light, dark
          show | quit | open SELECTOR | disk-utility | privacy-settings
          check-update | download-update | update-status | install-update --version X.Y.Z
          install-dashboard DIRECTORY (signed dashboard update for Full)
          github | like | star | releases
        Preview only
          partition-ntfs --disk /dev/diskX --names NameA,NameB[,NameC] --dry-run
        """
        emit(CommandHelp(usage: usage), usage)
    }
}
