# NTFS Access for macOS

Read and write files on a Windows NTFS drive directly in Finder. NTFS Access lets you copy files back to a supported drive without reformatting it. Open the menu bar dashboard to check which partitions are writable or to eject the drive.

**[Download the free installer](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest)** · Apple silicon · macOS 13 or later · Requires [macFUSE](https://macfuse.github.io)

Choose **`NTFSAccess-installer.pkg`**. Review the [requirements](#requirements) before installing. If Windows left the drive hibernated or marked it as unsafe, NTFS Access keeps it read-only.

Using a Mac drive on a Windows PC instead? See [APFS Access for Windows](https://github.com/wcwishson/APFS-Access-For-Windows).

The app bundle inside the package is ad-hoc signed. The installer package is unsigned and not notarized because the project does not yet use an Apple Developer ID. macOS may show security or privacy prompts during installation.

## Requirements

- Apple Silicon Mac
- macOS 13 or newer
- macFUSE installed and approved in System Settings
- Administrator password for installation
- Full Disk Access enabled for `NTFS Access.app`

NTFS Access relies on macFUSE because macOS does not provide a public built-in way for third-party apps to mount NTFS volumes as writable filesystems. NTFS Access uses macFUSE plus a bundled `ntfs-3g` toolchain for the filesystem layer, then adds macOS integration, safety checks, a dashboard, installer support, and recovery controls.

## Install

1. Install macFUSE from [macfuse.github.io](https://macfuse.github.io) and approve it if macOS asks.
2. Download `NTFSAccess-installer.pkg` from Releases.
3. Before upgrading, eject your NTFS drives. Open the package in Finder and follow the installer.
4. Open System Settings -> Privacy & Security -> Full Disk Access.
5. Enable Full Disk Access for `NTFS Access.app`.
6. Reconnect the drive or click `Fix` in the NTFS Access dashboard. Check for read/write access before saving files.

## Use

- Plug in an NTFS drive and wait a few seconds.
- Click the NTFS Access menu bar icon to open the `NTFS Drives` dashboard.
- Use `Start with this Mac` to choose whether NTFS Access opens automatically when you log in.
- Turn on `Start minimized` to hide the dashboard at login and keep the menu bar icon available. This also enables `Start with this Mac`. Turning off `Start with this Mac` clears both settings.
- Use Finder normally when a partition is shown as read/write.
- Click `Fix` on a non-green partition after granting Full Disk Access or reconnecting a drive.
- Click `Eject` before unplugging a partition.

Disk Utility can erase a test drive or partition as `Windows NT File System (NTFS Access)`. NTFS Access cannot resize partitions in Disk Utility. Its command-line partition tool supports previews only.

## Safety

- Keep backups of important drives.
- Do not test formatting or partitioning on a drive that contains data you care about.
- If NTFS Access detects an unsafe NTFS state, such as a dirty or hibernated Windows volume, it keeps the drive read-only instead of forcing writes.
- Because this build is not Developer ID signed or notarized, reinstalling a rebuilt package can make macOS ask for privacy approval again.

## Included Tools

- Menu bar dashboard with physical-drive grouping and per-partition status
- Dashboard startup controls for opening at login and starting minimized
- Per-partition `Fix`, rescan, reveal, and eject controls
- Automatic NTFS scan and remount service
- Read-only fallback preservation when writable takeover is unsafe or blocked
- Disk Utility formatter bundle for `Windows NT File System (NTFS Access)`
- Bundled NTFS toolchain
- Diagnostic command-line tool at `/usr/local/bin/ntfsaccessctl`
- Installer and uninstaller

## Command-Line Checks

```bash
ntfsaccessctl doctor
ntfsaccessctl status
ntfsaccessctl list-volumes
ntfsaccessctl scan-now --wait
```

To retry mounting a partition, check its current device identifier with `ntfsaccessctl list-volumes` and substitute it for `diskXsY` below.

```bash
ntfsaccessctl repair-volume --device diskXsY
```

## Build From Source

Source builds require Swift 6.2 or later, macFUSE, and the managed NTFS toolchain.

```bash
./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps
sudo ./scripts/bootstrap_ntfs_toolchain.sh
./scripts/package_pkg.sh
```

The installer appears at the following path.

```text
dist/NTFSAccess-installer.pkg
```

## Uninstall

```bash
sudo /Library/Application\ Support/NTFSAccess/uninstall.sh
```
