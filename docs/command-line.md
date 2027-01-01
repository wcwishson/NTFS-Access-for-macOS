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
| Mount accessible volumes across one physical drive | `mount-all --disk diskX --token "TOKEN"` |
| Eject the physical drive, including other formats | `eject-all --disk diskX --token "TOKEN"` |
| Read a local report or copy it | `report` or `report --copy` |
| Read or change settings | `settings` or `settings set NAME VALUE` |
| Check for a new version without downloading | `check-update` |
| Download and verify the latest update | `download-update` |
| Check which update is ready, even offline | `update-status` |
| Install the verified version and restart NTFS Access | `install-update --version X.Y.Z` |
| Open Finder, the dashboard or Disk Utility | `open SELECTOR`, `show`, `disk-utility` |
| Open GitHub, the latest release or Full Disk Access | `star`, `releases`, `privacy-settings` |
| Quit only the menu app | `quit` |

Drive changes, scans and changes to service settings require administrator rights. For example, use `sudo /usr/local/bin/ntfsaccessctl scan-now --wait --json`. Run personal settings, browser and clipboard commands as your regular user. An agent should request authorization when needed and never collect a password. macOS privacy approvals still require your attention.

For whole-drive actions, copy the exact `token` from that drive’s current dashboard entry and quote it. It changes when the device or partition layout changes. On a verified drive with multiple data partitions, `partitions` lists those partitions in physical order and groups APFS volumes by partition. Each partition has a `managed` flag. The drive’s top-level `volumes` list contains only NTFS volumes managed by the app.

`mount-all` skips mounted volumes and asks macOS to mount accessible APFS, exFAT, FAT and HFS+ volumes alongside eligible NTFS volumes. For ext2, ext3, ext4 and Btrfs, it requests read-only access only when a driver identifies a mountable volume to macOS. The partition type by itself is insufficient. The `nativeReadOnly` flag describes the requested access for a new mount. It does not describe the permissions of a volume already mounted by another app. Mount All never unlocks encrypted volumes. If volumes remain offline, the command exits with a failure status and reports `partial_mount`. Read `error.mountResult.mounted` for newly mounted devices, `offline` for the remaining devices and `locked` for the ones that need unlocking. Check the dashboard again before retrying.

An empty mount point on one volume does not confirm that the whole drive was ejected. When the drive reports activity counters, `eject-all` checks them before unmounting the first volume. macOS can still refuse a busy volume during ejection, even after idle volumes have unmounted. If `eject-all` fails or times out, keep the drive connected. Check `driveEjectFailure` on its volume entries and look in Finder for other mounted volumes, including APFS. Close open files before retrying.

Run `ntfsaccessctl version --json` to check the edition, dashboard version and installed engine version. Both editions support drive commands. Light has no dashboard, login item or automatic downloads. Use the Light installer for upgrades.

With Full, run update commands as the signed-in user and use the version returned by `update-status --json`. A ready update with `component` set to `dashboard` restarts only the interface. Leave drives mounted. For `engine`, finish transfers, eject NTFS volumes and approve the macOS installation. The update never forces an eject.

Use `on` or `off` for `start-with-mac`, `start-minimized`, `tips` and `auto-updates`. Choose `system`, `light` or `dark` for `appearance`. Choose `system`, `en`, `zh`, `ar`, `fr`, `ru` or `es` for `language`.

Every command accepts `--json`. The tool writes one JSON object to standard output with `schemaVersion`, `command` and `ok`. Success includes `data`. Failure includes `error.code` and `error.message` and exits with a nonzero status. The dashboard contains drive names and paths. Use `report` when sharing a summary. Formatting stays in Disk Utility. Partition previews cannot resize or erase a drive.

## Build From Source

Source builds require Swift 6.2 or later, macFUSE, and the managed NTFS toolchain.

```bash
./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps
sudo ./scripts/bootstrap_ntfs_toolchain.sh
./scripts/package_pkg.sh
```

Full appears at `dist/NTFSAccess-installer.pkg` and Light at `dist/NTFSAccess-Light-installer.pkg`. Each installer works on its own.

With Full, `ntfsaccessctl install-dashboard DIRECTORY` accepts a matching `NTFSAccess-dashboard.zip` and `NTFSAccess-dashboard.json` from the same release. This requires a dashboard signed for your installed engine. If the engine has changed, use the Full installer instead.

## Uninstall

Finish copying files, close documents on the drive and eject your NTFS drives before uninstalling NTFS Access.

```bash
sudo /Library/Application\ Support/NTFSAccess/uninstall.sh
```
