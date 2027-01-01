# NTFS Access for macOS

Plug a Windows NTFS drive into your Mac and open it in **Finder**. On supported external drives, you can drag files both ways, rename folders and save changes straight to the drive. Your existing files stay in place. You don’t need to reformat the drive.

**[Download NTFS Access for macOS](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest)** · Apple silicon · macOS 13 or later · Free

English · [العربية](docs/lang/README.ar.md) · [中文](docs/lang/README.zh.md) · [Français](docs/lang/README.fr.md) · [Русский](docs/lang/README.ru.md) · [Español](docs/lang/README.es.md)

## Choose one edition

| What you want | Installer |
| --- | --- |
| **Light** for working directly in Finder. Runs in the background without a dashboard, menu bar icon or automatic update checks. | [Download Light](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-Light-installer.pkg) |
| **Full** adds the dashboard, drive information, volume controls, menu bar and automatic update downloads. | [Download Full](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-installer.pkg) |

Both include the same NTFS support for Finder, Disk Utility formatting and command-line drive controls. Both require [macFUSE](https://macfuse.github.io/). Keep your existing copy if it works. To switch editions, finish transfers, eject NTFS volumes and run the other installer once. Switching to Light removes the management app and its login item.

![The Full dashboard showing Projects on a sample Portable SSD](docs/images/window.png)

Using a Mac drive on a Windows PC? See [APFS Access for Windows](https://github.com/wcwishson/APFS-Access-For-Windows).

## Quick Start

1. Back up important files. If you’re upgrading, finish any transfers and eject your NTFS drives first.
2. Install [macFUSE](https://macfuse.github.io/) if needed. Follow the macOS approval prompts and restart if asked.
3. Open the installer for your edition in Finder and approve the installation with an administrator account.
4. In **System Settings > Privacy & Security > Full Disk Access**, enable **NTFS Access**. Check this again after upgrading.
5. Connect your drive and leave it connected while macOS checks the volumes.

**Light** · Open Finder and select the volume under **Locations**. There is no app window or menu bar icon to open.

**Full** · Click the NTFS Access icon in the menu bar. Select your volume under the drive’s name. You may see **Scanning** and then **Mounting…**. When you see green **Read/write**, click **Open** to go to Finder.

**About macOS approval** · The app is locally signed. The installer is unsigned and has not been notarized by Apple. macOS may block it or ask for approval. Use the installer from this project’s release page and check its SHA-256 there.

## Using the Full Dashboard

On macOS 26 and later, the dashboard uses Liquid Glass. Earlier versions use standard macOS controls.

In the example above, **Portable SSD** is the drive. **Projects** and **Archive** are the two volumes on it. Projects is ready to use, while Archive is unmounted. You can mount Archive without interrupting work on Projects.

- **Select the drive** to see its connection, partition map, USB version and link speed. Some drives also report SMART health, temperature, estimated life remaining and lifetime reads and writes. A USB enclosure may hide some readings. Actual file transfers can be slower than the link speed.
- **Select a volume** to see used and available space, format, device name, allocation unit and mount point. Click **Open** to go there in Finder.
- **Use the toolbar** to rescan (⌘R), open Disk Utility or change Settings (⌘,). On macOS 14 or later the **Sidebar** button stays beside the window controls. Press **⌃⌘S** to hide or show the sidebar on all supported versions.

| Status | What to do |
| --- | --- |
| 🟢 Read/write | Open, copy, rename and save files in Finder. |
| 🟡 Read-only or warning | Read the message. If the drive is read-only, you can still copy files off it. |
| 🔴 Needs attention | Check the explanation. Use **Fix** when offered, or follow the Windows or macOS instructions. |
| Scanning or Mounting… | Leave the drive connected. The controls appear when the check finishes. |
| ⚪ Unmounted | This volume is offline. Other volumes may still be in use. Click **Mount** to use it again. |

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

- Select a drive to see its data partitions in physical order. Expand an APFS partition in the sidebar to see its volumes. **Not managed** means NTFS Access shows their status and leaves individual controls to macOS.
- **Eject Volume** and **Mount Volume** affect just the selected NTFS volume. On drives with one data partition, these buttons say **Eject** and **Mount**. A volume you eject in Finder stays ejected through a rescan.
- **Mount All** mounts eligible NTFS volumes and asks macOS to mount accessible APFS, exFAT, FAT and HFS+ volumes on the same drive. If a compatible driver tells macOS that an ext2, ext3, ext4 or Btrfs volume can be mounted, the app requests read-only access. Locked and unsupported volumes stay visible and offline. Use Disk Utility to unlock an encrypted volume.
- **Eject All** ejects the entire drive, including volumes marked **Not managed**. Keep the cable connected while the app checks for transfers and waits for macOS to eject the drive.
- **Drive not ejected** means you should leave the cable connected. Wait for transfers to finish, close open files on all volumes and try **Eject All** again. Wait for the operation to finish and check that every volume has disappeared from Finder before unplugging.

### Formatting a Drive

To prepare an empty external drive for Windows, click **Disk Utility**, select the intended drive or partition, then choose **Erase > Windows NT File System (NTFS Access)**. Check its name and capacity before confirming. **Erase deletes everything on the selected target.** If you only want to copy files to an existing NTFS volume, open it in Finder instead.

Disk Utility can’t shrink an NTFS volume with this release. Free space inside a volume still belongs to it. The command-line partition tool only previews changes.

## Updates & Privacy

**Upgrading from 1.0.4 or 1.0.5?** Download the installer for your edition once. Finish transfers and eject NTFS volumes before running it.

**Light** works offline. Download the latest Light installer when you want to update the engine.

**Full** checks GitHub weekly and downloads verified updates in the background. Click **Update & Restart** when it appears.

- **Dashboard only** updates the interface for your Mac account. Drives stay mounted and the engine keeps running. The update needs no administrator password.
- **Engine update** changes system files. Finish transfers and eject NTFS volumes first. Approve the update in macOS and follow any Installer prompts.

Checks do not send drive details, filenames or logs. Turn off **Download updates automatically** in Settings to stay offline.

## Troubleshooting

- **Missing from Finder?** Check **Finder > Settings > Sidebar > External disks**. In Full, click **Rescan**. If the volume is mounted, **Open** takes you there directly.
- **Read-only after using Windows?** A hibernated or unsafe volume can prevent writing. Safely eject the drive in Windows before reconnecting it to your Mac.
- **Drive in use?** Leave it connected. Close files, wait for transfers to finish and try ejecting again. Check the remaining volumes if some have already disappeared.
- **Older Mac files won’t copy?** Some very small resource forks need to be preserved in an archive. Create a ZIP on the Mac first. NTFS Access treats file names as case-sensitive.
- **Still stuck?** In Full, open **Settings > Problem report**. In Light, run `ntfsaccessctl report` in Terminal. Review the report before copying it to [GitHub Issues](https://github.com/wcwishson/NTFS-Access-for-macOS/issues). The report leaves out drive names and file paths. Issues are public, so leave personal details out of your message.

If NTFS Access helped you, [give it a star on GitHub](https://github.com/wcwishson/NTFS-Access-for-macOS) to help other Mac users find it.

---

## Command Line & Developer Notes

Run `ntfsaccessctl dashboard --json` to see connected volumes and available actions. The [command guide](docs/command-line.md) covers scripts, agents, building from source and uninstalling.
