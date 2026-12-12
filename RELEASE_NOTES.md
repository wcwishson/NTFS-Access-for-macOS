# NTFS Access 1.0.3

This update improves how NTFS Access handles file saves and drive reconnections in Finder.

## What's changed

- Apps get clearer feedback when a drive cannot finish writing a file, including when space runs out.
- NTFS Access checks that it is still working with the same drive before retrying a mount after a disconnect.
- Turning on **Start minimized** now enables **Start with this Mac**. Turning off automatic startup clears both settings.
- The installer checks whether it can update the filesystem bundle before switching the background service.

## Install or upgrade

Use an Apple silicon Mac running macOS 13 or later. Back up important files and eject connected NTFS drives before upgrading.

1. Install and approve [macFUSE](https://macfuse.github.io) if needed. Restart your Mac if prompted.
2. Open `NTFSAccess-installer.pkg` in Finder and follow the installer.
3. In **System Settings > Privacy & Security > Full Disk Access**, check that **NTFS Access** is enabled. macOS may ask you to approve it again.
4. Reconnect your drive. Open the menu bar dashboard and check that the partition shows read/write access before saving files.

The app is ad hoc signed. The installer is unsigned and has not been notarized by Apple. macOS may block installation or ask for approval. If the installer reports that it cannot update the filesystem bundle, stop the upgrade and check installation permissions before retrying.

## Limits

- A drive left in an unsafe state by Windows may stay read-only. Safely eject it in Windows before reconnecting it to your Mac.
- The command-line partition tool can preview changes only. This release cannot resize partitions in Disk Utility.

## Installer SHA-256

`58a8a7fd2041a74abfae6e934514bd08a82d736786de20d22cfe6b3502a0e963`
