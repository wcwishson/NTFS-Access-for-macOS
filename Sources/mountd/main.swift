import Darwin
import NTFSMountDaemonCore

// Keep the existing launchd and mount wrapper ABI across upgrades and rollback.
// This executable has no dashboard entry point.
let arguments = CommandLine.arguments
if arguments.count == 2 && arguments[1] == "--mountd" {
    MountDaemonProcess.run()
} else if arguments.dropFirst().first == "--mount-helper" {
    let helperArguments = Array(arguments.dropFirst(2))
    Darwin.exit(MountHelperProcess.run(arguments: helperArguments))
} else {
    Darwin.exit(EX_USAGE)
}
