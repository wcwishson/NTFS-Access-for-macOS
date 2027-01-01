# NTFS Access for macOS

[Back to the user guide](../README.md)

## Command Line and Agents

Use the installed tool at `/usr/local/bin/ntfsaccessctl`. These commands read information without opening a window.

```bash
ntfsaccessctl help --json
ntfsaccessctl dashboard --json
ntfsaccessctl settings --json
ntfsaccessctl report --json
```

Start with **dashboard**. Each drive and volume lists its available actions. Read the current `deviceIdentifier` or `stableIdentity` before acting. Disk numbers can change after reconnecting. Use `--device diskXsY` or `--stable-identity ID` in place of `SELECTOR` in the table.

| Task | Command after `ntfsaccessctl` |
|---|---|
| Read service health or volume list | `status` or `list-volumes --verbose` |
| Inspect one drive or partition | `dashboard --disk diskX` or `details SELECTOR` |
| Request health, hardware and connection details | `drive-info SELECTOR --json` |
| Rescan and wait for completion | `scan-now --wait` |
| Mount, eject or use the suggested fix | `mount SELECTOR`, `eject SELECTOR`, `fix SELECTOR` |
| Mount eligible ejected NTFS volumes on one drive | `mount-all --disk diskX --token "TOKEN"` |
| Eject the physical drive, including other formats | `eject-all --disk diskX --token "TOKEN"` |
| Read a local report or copy it | `report` or `report --copy` |
| Read or change settings | `settings` or `settings set NAME VALUE` |
| Check for updates | `check-update` |
| Open Finder, the dashboard or Disk Utility | `open SELECTOR`, `show`, `disk-utility` |
| Open GitHub, the latest release or Full Disk Access | `star`, `releases`, `privacy-settings` |
| Quit only the menu app | `quit` |

Drive changes, scans and changes to service settings require administrator rights. For example, use `sudo /usr/local/bin/ntfsaccessctl scan-now --wait --json`. Run personal settings, browser and clipboard commands as your regular user. An agent should request authorization when needed and never collect a password. macOS privacy approvals still require your attention.

For whole-drive actions, copy the exact `token` from that drive’s current dashboard entry and quote it. It changes when the device or partition layout changes. If the command stops, refresh the dashboard to see which volumes remain mounted. Avoid automatically retrying after a timeout or a busy drive.

Use `on` or `off` for `start-with-mac`, `start-minimized`, `tips` and `auto-updates`. Choose `system`, `light` or `dark` for `appearance`. Choose `system`, `en`, `zh`, `ar`, `fr`, `ru` or `es` for `language`.

Every command accepts `--json`. The tool writes one JSON object to standard output with `schemaVersion`, `command` and `ok`. Success includes `data`. Failure includes `error.code` and `error.message` and exits with a nonzero status. The dashboard contains drive names and paths. Use `report` when sharing a summary. Formatting stays in Disk Utility. Partition previews cannot resize or erase a drive.

## Build From Source

Source builds require Swift 6.2 or later, macFUSE, and the managed NTFS toolchain.

```bash
./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps
sudo ./scripts/bootstrap_ntfs_toolchain.sh
./scripts/package_pkg.sh
```

The installer appears at `dist/NTFSAccess-installer.pkg`.

## Uninstall

Finish copying files, close documents on the drive and eject your NTFS drives before uninstalling NTFS Access.

```bash
sudo /Library/Application\ Support/NTFSAccess/uninstall.sh
```
