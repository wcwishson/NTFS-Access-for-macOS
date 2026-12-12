import Darwin
import Foundation
import NTFSAccessCore
import NTFSAccessShared

@main
struct NTFSAccessCtlMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "help"

        do {
            switch command {
            case "help", "--help", "-h":
                printHelp()
            case "doctor":
                runDoctor()
            case "status":
                try runStatus()
            case "list-volumes":
                try runListVolumes(arguments: Array(args.dropFirst()))
            case "list-filesystems":
                try runListFilesystems()
            case "notifications":
                try runNotifications(arguments: Array(args.dropFirst()))
            case "durability":
                try runDurability(arguments: Array(args.dropFirst()))
            case "scan-now":
                try runScanNow(arguments: Array(args.dropFirst()))
            case "retry-mounts":
                try runRetryMounts(arguments: Array(args.dropFirst()))
            case "repair-volume":
                try runRepairVolume(arguments: Array(args.dropFirst()))
            case "eject-volume":
                try runEjectVolume(arguments: Array(args.dropFirst()))
            case "partition-ntfs":
                try runPartitionNTFS(arguments: Array(args.dropFirst()))
            case "tail-log":
                try runTailLog(arguments: Array(args.dropFirst()))
            default:
                throw AppError(message: "Unknown command: \(command)")
            }
        } catch XPCClientError.timeout where command == "repair-volume"
            || (command == "retry-mounts" && (args.contains("--wait") || args.contains("--blocking"))) {
            fputs("Error: The reply timed out; the service may still be working. Run 'ntfsaccessctl list-volumes' before retrying.\n", stderr)
            exit(1)
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func printSuccessfulOperation(_ result: OperationResultDTO) throws {
        guard result.success else {
            let message = result.message.isEmpty ? "Operation failed" : result.message
            throw AppError(message: message)
        }
        print(result.message)
    }

    private static func runDoctor() {
        let report = DependencyChecker.run(requireRoot: false)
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

    private static func runStatus() throws {
        let state = try XPCClient().getServiceStateSync()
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

    private static func runListVolumes(arguments: [String]) throws {
        for argument in arguments where argument != "--verbose" {
            throw AppError(message: "Unknown list-volumes option: \(argument)")
        }

        let verbose = arguments.contains("--verbose")
        let states = try XPCClient().getVolumeStatesSync()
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

    private static func runScanNow(arguments: [String]) throws {
        let wait = arguments.contains("--wait") || arguments.contains("--blocking")
        let result = try wait
            ? XPCClient().scanNowBlockingSync()
            : XPCClient().scanNowSync()
        try printSuccessfulOperation(result)
    }

    private static func runRetryMounts(arguments: [String]) throws {
        for argument in arguments where argument != "--wait" && argument != "--blocking" {
            throw AppError(message: "Unknown retry-mounts option: \(argument)")
        }

        let wait = arguments.contains("--wait") || arguments.contains("--blocking")
        let client = XPCClient()
        let result = try wait ? client.retryMountsBlockingSync() : client.retryMountsSync()
        try printSuccessfulOperation(result)
    }

    private static func runRepairVolume(arguments: [String]) throws {
        var stableIdentity: String?
        var action = VolumeRecoveryActionRaw.retryMount
        var index = 0

        while index < arguments.count {
            switch arguments[index] {
            case "--stable-identity", "--device":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing value after \(arguments[index])")
                }
                stableIdentity = arguments[index + 1]
                index += 2
            case "--action":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing value after --action")
                }
                guard let parsed = VolumeRecoveryActionRaw(rawValue: arguments[index + 1]) else {
                    throw AppError(message: "Unknown repair action: \(arguments[index + 1])")
                }
                action = parsed
                index += 2
            default:
                throw AppError(message: "Unknown repair-volume option: \(arguments[index])")
            }
        }

        guard let stableIdentity, !stableIdentity.isEmpty else {
            throw AppError(message: "repair-volume requires --stable-identity <id> or --device <diskXsY>")
        }

        let result = try XPCClient().repairVolumeSync(stableIdentity: stableIdentity, action: action)
        try printSuccessfulOperation(result)
    }

    private static func runEjectVolume(arguments: [String]) throws {
        var stableIdentity: String?
        var index = 0

        while index < arguments.count {
            switch arguments[index] {
            case "--stable-identity", "--device":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing value after \(arguments[index])")
                }
                stableIdentity = arguments[index + 1]
                index += 2
            default:
                throw AppError(message: "Unknown eject-volume option: \(arguments[index])")
            }
        }

        guard let stableIdentity, !stableIdentity.isEmpty else {
            throw AppError(message: "eject-volume requires --stable-identity <id> or --device <diskXsY>")
        }

        let result = try XPCClient().ejectVolumeSync(stableIdentity: stableIdentity)
        try printSuccessfulOperation(result)
    }

    private static func runNotifications(arguments: [String]) throws {
        let subcommand = arguments.first ?? "status"
        let client = XPCClient()

        switch subcommand {
        case "status":
            let state = try client.getServiceStateSync()
            print("notificationsEnabled=\(state.notificationsEnabled)")
        case "on":
            let result = try client.setNotificationsEnabledSync(true)
            try printSuccessfulOperation(result)
        case "off":
            let result = try client.setNotificationsEnabledSync(false)
            try printSuccessfulOperation(result)
        default:
            throw AppError(message: "Unknown notifications command: \(subcommand)")
        }
    }

    private static func runDurability(arguments: [String]) throws {
        let subcommand = arguments.first ?? "status"
        let client = XPCClient()

        switch subcommand {
        case "status":
            let state = try client.getServiceStateSync()
            print("durabilityMode=\(state.durabilityModeRawValue)")
            if state.warningCount > 0 {
                print("warningCount=\(state.warningCount)")
                print("lastWarning=\(state.lastWarning)")
            }
        case "performance":
            let result = try client.setDurabilityModeSync(.performance)
            try printSuccessfulOperation(result)
        case "balanced":
            let result = try client.setDurabilityModeSync(.balanced)
            try printSuccessfulOperation(result)
        case "conservative":
            let result = try client.setDurabilityModeSync(.conservative)
            try printSuccessfulOperation(result)
        default:
            throw AppError(message: "Unknown durability command: \(subcommand)")
        }
    }

    private static func runListFilesystems() throws {
        let output = try FileSystemPersonalityInspector.listFormattableFileSystems()
        print(output, terminator: output.hasSuffix("\n") ? "" : "\n")
    }

    private static func runPartitionNTFS(arguments: [String]) throws {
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
                    .split(separator: ",")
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
        for line in summary.humanReadableLines {
            print(line)
        }
        if dryRunOnly {
            guard !confirmed, typedConfirmation == nil else {
                throw AppError(message: "--dry-run cannot be combined with destructive confirmation options.")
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

    private static func runTailLog(arguments: [String]) throws {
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

    private static func printHelp() {
        print(
            """
            ntfsaccessctl commands:
              doctor
              status
              list-volumes
              list-filesystems
              notifications [status|on|off]
              durability [status|performance|balanced|conservative]
              scan-now [--wait]
              retry-mounts [--wait]
              repair-volume --stable-identity <id>|--device <diskXsY> [--action retryMount|retryWritableTakeover|rescan]
              eject-volume --stable-identity <id>|--device <diskXsY>
              partition-ntfs --disk /dev/diskX --names NameA,NameB[,NameC] --dry-run
              partition-ntfs --disk /dev/diskX --names NameA,NameB[,NameC] --yes-destroy --confirm "PHRASE SHOWN BY DRY-RUN" (currently disabled: diskutil cannot pin a device descriptor)
              tail-log [N]
"""
        )
    }
}
