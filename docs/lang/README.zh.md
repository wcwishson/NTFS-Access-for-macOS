# NTFS Access for macOS

把 Windows 上用的 NTFS 移动硬盘接到 Mac，在**访达**里就能打开。对于支持的外置硬盘，你可以双向拷贝文件、给文件夹改名，也可以直接把编辑后的文档存回硬盘。已有的 NTFS 宗卷无需重新格式化。

**[下载 NTFS Access](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest)** · 搭载 Apple 芯片的 Mac · macOS 13 或更高版本 · 免费

[English](../../README.md) · [العربية](README.ar.md) · 中文 · [Français](README.fr.md) · [Русский](README.ru.md) · [Español](README.es.md)

**1.0.6 提供两个版本，任选其一即可。**

![示例移动硬盘 Portable SSD 上的 Projects 宗卷已可读写](../images/window-zh.png)

**Light** · [`NTFSAccess-Light-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-Light-installer.pkg) · 直接在访达中读写 NTFS，无管理界面、菜单栏图标或自动更新检查。

**Full** · [`NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-installer.pkg) · 增加管理界面、菜单栏、硬盘信息和自动更新。

两个版本均需 [macFUSE](https://macfuse.github.io/)，都支持磁盘工具格式化和命令行控制。切换到 Light 会移除管理应用和登录项。

想在 Windows 上读写 Mac 硬盘？试试 [APFS Access for Windows](https://github.com/wcwishson/APFS-Access-For-Windows)。

## 快速上手

1. 先备份重要文件。升级前，等文件传输完成，再推出所有 NTFS 硬盘。
2. 如有需要，安装 [macFUSE](https://macfuse.github.io/)，按 macOS 提示允许使用，并在系统要求时重新启动。
3. 用管理员账户批准所选安装包。Light 用户完成第 4 步后即可在访达中使用硬盘。
4. 在**系统设置 > 隐私与安全性 > 完全磁盘访问权限**中启用 **NTFS Access**。升级后也请检查此项。
5. **Full** · 连接硬盘，点按菜单栏中的 NTFS Access 图标。边栏可能先显示**正在扫描**，随后显示**正在挂载…**。请保持硬盘连接。
6. **Full** · 选择硬盘名称下的宗卷。状态变为绿色的**可读写**后，点按**打开**。也可以在访达边栏的**位置**中找到它。

应用采用本地签名。安装包未签名，未经 Apple 公证，macOS 可能阻止安装或要求批准。请从本项目的发布页下载，并核对 SHA-256。

## 看懂主窗口

图中的 **Portable SSD** 是硬盘，**Projects** 和 **Archive** 是上面的两个宗卷。Projects 正在使用，Archive 已推出。你可以单独挂载 Archive。

- **选择硬盘**可查看分区表、USB 版本和连接速度。部分设备还会显示 SMART 健康状况、温度、剩余寿命和累计读写量。硬盘盒可能限制这些信息的读取。
- **选择宗卷**可查看已用及可用空间、格式、分配单元和挂载点。绿色表示可读写，黄色表示只读或有警告，红色表示需要处理，灰色可能表示正在扫描或未挂载。
- **重新扫描**可刷新列表（⌘R）。按 **⌃⌘S** 可显示或隐藏边栏。macOS 14 及以上版本的**边栏**按钮始终在左上角。

### 语言和外观

应用默认跟随 macOS。在**设置 > 语言**中可选择英语、阿拉伯语、中文、法语、俄语或西班牙语。硬盘名和文件名会保持原样。还可设置浅色或深色外观、显示提示、登录时启动和启动时最小化。

## 日常使用

- 在访达中整理文件，也可以给可写的宗卷改名。关闭主窗口后，右键点按菜单栏图标仍可挂载或推出宗卷。退出应用不会自动推出硬盘。
- 选择硬盘即可按实际顺序查看数据分区。展开边栏中的 APFS 分区可查看其中的宗卷。标为**非托管**的宗卷由 macOS 管理。
- **推出宗卷**和**挂载宗卷**仅影响所选的 NTFS 宗卷。在访达中推出后，重新扫描也会保留推出状态。
- **全部挂载**会挂载硬盘上可用的 NTFS、APFS、exFAT、FAT 和 HFS+ 宗卷。如果已安装的驱动程序向 macOS 确认 ext2、ext3、ext4 或 Btrfs 宗卷可以挂载，应用会请求只读访问。已锁定或不支持的宗卷仍会显示，但不会挂载。可在“磁盘工具”中解锁加密宗卷。
- **全部推出**会推出整个硬盘，包括非托管宗卷。拔线前请等待拷贝完成，关闭文件，确认所有宗卷均已从访达中消失。
- **未挂载**只表示该宗卷未挂载。如果提示**硬盘未推出**，请勿拔线。关闭所有宗卷（包括 APFS）上打开的文件，再点按**全部推出**。
- 如需把空硬盘格式化为 NTFS，点按**磁盘工具**，核对目标和容量，选择**抹掉**和 **Windows NT File System (NTFS Access)**。**抹掉会删除所选目标上的全部数据。** 此版本不能缩小 NTFS 分区，命令行工具只能预览分区更改。

## 更新与隐私

**使用 1.0.4 或 1.0.5？** 打开**设置**，点按**检查更新**，再点按**查看更新**。在 GitHub 下载一次 `NTFSAccess-installer.pkg` (Full) / `NTFSAccess-Light-installer.pkg` (Light)。等文件传输完成，推出 NTFS 宗卷，再运行安装包。

Full 每周检查更新。仅更新管理界面时，点按“更新并重启应用”即可，无需管理员密码或推出硬盘。更新引擎前，请完成文件传输，推出 NTFS 宗卷并批准安装。Light 请手动下载 Light 安装包。

检查时不会发送硬盘详情、文件名或日志。要离线使用，请在设置中关闭**自动下载更新**。

## 常见问题

- **访达里没有硬盘？** 检查**访达 > 设置 > 边栏 > 外置磁盘**，或直接点按**打开**。
- **只能读取？** 查看状态提示。若显示**修复**，按提示操作。若 Windows 仍在休眠或文件系统需要检查，请回到 Windows 处理并安全弹出硬盘。
- **硬盘正在使用？** 保持连接，关闭文件，等待拷贝结束后重试。
- **旧文件拷贝失败？** 少数含微小资源分支的旧 Mac 文件可先压缩成 ZIP 再拷贝。文件名区分大小写。
- **需要帮助？** 在**设置 > 问题报告**中预览并复制摘要。报告省略硬盘名称和文件路径。[GitHub Issues](https://github.com/wcwishson/NTFS-Access-for-macOS/issues) 公开可见，请勿附上私人信息。

如果这款应用帮到了你，欢迎[在 GitHub 上点个星](https://github.com/wcwishson/NTFS-Access-for-macOS)。

---

## 命令行和开发者说明

运行 `ntfsaccessctl dashboard --json` 查看可用操作。[命令行指南（英文）](../command-line.md)包含脚本、智能体、编译及卸载说明。
