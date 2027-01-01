# NTFS Access for macOS

Plug a Windows NTFS drive into your Mac and open it in **Finder**. On supported external drives, you can drag files both ways, rename folders and save changes straight to the drive. Your existing files stay in place. You don’t need to reformat the drive.

**[Download NTFS Access for macOS](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest)** · Apple silicon · macOS 13 or later · Free

English · [العربية](docs/lang/README.ar.md) · [中文](docs/lang/README.zh.md) · [Français](docs/lang/README.fr.md) · [Русский](docs/lang/README.ru.md) · [Español](docs/lang/README.es.md)

**New in 1.0.5** · Reconnect a drive and you can see it in the sidebar while macOS gets it ready. NTFS volumes also come back faster when you click **Mount** after ejecting them.

![The sample drive Portable SSD in NTFS Access, with Projects selected and ready to use in Finder](docs/images/window.png)

Choose **`NTFSAccess-installer.pkg`**. You’ll also need [macFUSE](https://macfuse.github.io/). If it’s already installed and working, you can skip that step.

Using a Mac drive on a Windows PC? See [APFS Access for Windows](https://github.com/wcwishson/APFS-Access-For-Windows).

## Quick Start

1. Back up important files. If you’re upgrading, finish any transfers and eject your NTFS drives first.
2. Install [macFUSE](https://macfuse.github.io/) if needed. Follow the macOS approval prompts and restart if asked.
3. Open **`NTFSAccess-installer.pkg`** in Finder and approve the installation with an administrator account. The package includes the menu bar app, background service and Disk Utility formatter.
4. In **System Settings > Privacy & Security > Full Disk Access**, enable **NTFS Access**. Check this again after upgrading.
5. Connect your drive and click the NTFS Access icon in the menu bar. You may see **Scanning** and then **Mounting…** in the sidebar. Leave the drive connected while these checks run.
6. Select the volume under the drive’s name. When you see green **Read/write**, click **Open**. The volume also appears under **Locations** in Finder.

**About macOS approval** · The app is locally signed. The installer is unsigned and has not been notarized by Apple. macOS may block it or ask for approval. Use the installer from this project’s release page and check its SHA-256 there.

## What You Should See

On macOS 26 and later, the dashboard uses Liquid Glass. Earlier versions use standard macOS controls.

In the example above, **Portable SSD** is the drive. **Projects** and **Archive** are the two volumes on it. Projects is ready to use, while Archive is ejected. You can mount Archive without interrupting work on Projects.

- **Select the drive** to see its connection, partition map, USB version and link speed. Some drives also report SMART health, temperature, estimated life remaining and lifetime reads and writes. A USB enclosure may hide some readings. Actual file transfers can be slower than the link speed.
- **Select a volume** to see used and available space, format, device name, allocation unit and mount point. Click **Open** to go there in Finder.
- **Use the toolbar** to rescan (⌘R), open Disk Utility or change Settings (⌘,). On macOS 14 or later the **Sidebar** button stays beside the window controls. Press **⌃⌘S** to hide or show the sidebar on all supported versions.

| Status | What to do |
| --- | --- |
| 🟢 Read/write | Open, copy, rename and save files in Finder. |
| 🟡 Read-only or warning | Read the message. If the drive is read-only, you can still copy files off it. |
| 🔴 Needs attention | Check the explanation. Use **Fix** when offered, or follow the Windows or macOS instructions. |
| Scanning or Mounting… | Leave the drive connected. The controls appear when the check finishes. |
| ⚪ Ejected | Click **Mount** to use the volume again without unplugging the cable. |

### In Your Language

Open **Settings > Language** to choose English, Arabic, Chinese, French, Russian or Spanish. The app follows macOS by default. Changing the language leaves your drive and file names alone.

<p>
  <a href="docs/lang/README.ar.md"><img src="docs/images/window-ar.png" width="48%" alt="NTFS Access in Arabic"></a>
  <a href="docs/lang/README.zh.md"><img src="docs/images/window-zh.png" width="48%" alt="NTFS Access in Chinese"></a>
  <a href="docs/lang/README.fr.md"><img src="docs/images/window-fr.png" width="48%" alt="NTFS Access in French"></a>
  <a href="docs/lang/README.ru.md"><img src="docs/images/window-ru.png" width="48%" alt="NTFS Access in Russian"></a>
</p>

Choose **Appearance** for light, dark or automatic mode. **Show tips** explains controls as you point to them. Turn on **Start with this Mac** to open NTFS Access when you sign in. **Start minimized** leaves just the menu bar icon.

## Everyday Use

### Working in Finder

Create folders, move photos, edit documents and rename a writable volume in Finder. Closing the dashboard keeps the menu bar icon available. Right-click it for mount, eject, appearance and update commands. Quitting the menu app leaves mounted volumes and ongoing transfers available.

### Ejecting and Reconnecting

- **Eject** affects the selected partition. The same button becomes **Mount**. A volume you eject in Finder stays ejected through a rescan.
- **Mount All** appears when at least two NTFS volumes on one drive are ready to mount. It skips volumes that are already mounted or need attention.
- **Eject All** appears on drives with multiple data partitions. It ejects the whole device, including partitions in other formats. Save your work, close files and wait for copies to finish. Before unplugging, check that every volume has disappeared from Finder.

### Formatting a Drive

To prepare an empty external drive for Windows, click **Disk Utility**, select the intended drive or partition, then choose **Erase > Windows NT File System (NTFS Access)**. Check its name and capacity before confirming. **Erase deletes everything on the selected target.** If you only want to copy files to an existing NTFS volume, open it in Finder instead.

Disk Utility can’t shrink an NTFS volume with this release. Free space inside a volume still belongs to it. The command-line partition tool only previews changes.

## Updates & Privacy

**Updating from 1.0.4?** Open **Settings > Check for updates** and click **View update 1.0.5** to open GitHub. Download **`NTFSAccess-installer.pkg`**. Finish any transfers, eject your NTFS drives and run the installer. The app checks for updates automatically, but you choose when to install them.

**Check GitHub weekly** is on by default. The check asks GitHub for the latest release without including drive details, filenames or logs. Turn it off in **Settings** to stay offline.

## Troubleshooting

- **Missing from Finder?** Click **Rescan** and check **Finder > Settings > Sidebar > External disks**. If the volume is mounted, **Open** takes you there directly.
- **Read-only after using Windows?** A hibernated or unsafe volume can prevent writing. Follow the app’s message, then safely eject the drive in Windows before reconnecting it.
- **Drive in use?** Leave it connected. Close files, wait for transfers to finish and try ejecting again. Check the remaining volumes if some have already disappeared.
- **Older Mac files won’t copy?** Some very small resource forks need to be preserved in an archive. Create a ZIP on the Mac first. NTFS Access treats file names as case-sensitive.
- **Still stuck?** Open **Settings > Problem report**. Review it before copying it to [GitHub Issues](https://github.com/wcwishson/NTFS-Access-for-macOS/issues). The report leaves out drive names and file paths. Issues are public, so leave personal details out of your message.

If NTFS Access helped you, [give it a star on GitHub](https://github.com/wcwishson/NTFS-Access-for-macOS) to help other Mac users find it.

---

## Command Line & Developer Notes

Run `ntfsaccessctl dashboard --json` to see connected volumes and available actions. The [command guide](docs/command-line.md) covers scripts, agents, building from source and uninstalling.
