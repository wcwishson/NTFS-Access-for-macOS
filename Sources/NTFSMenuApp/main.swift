import AppKit
import Darwin
import NTFSAccessControl
import NTFSAccessCore
import NTFSAccessShared

guard getuid() != 0, geteuid() != 0,
      !CommandLine.arguments.contains("--mount-helper"),
      !CommandLine.arguments.contains("--mountd") else { exit(EX_USAGE) }

// A previous per-user update may remain after switching to Light or uninstalling.
if Bundle.main.bundlePath != NTFSAccessPaths.appBundlePath,
   DashboardInstallation.appPaths.contains(Bundle.main.bundlePath),
   DashboardInstallation.activeCopyIsUnavailable { exit(EX_UNAVAILABLE) }
DashboardInstallation.startUpdatedCopyIfPresent()
if CommandLine.arguments.contains("--dashboard-restart"),
   (try? XPCClient().getServiceStateSync(timeout: 6)) == nil { exit(EX_UNAVAILABLE) }

let app = NSApplication.shared
let delegate = AppController()
app.delegate = delegate
app.run()
