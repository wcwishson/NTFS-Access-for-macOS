NTFS Access 1.0.6 comes in two editions. **Choose one installer.** Both let you read and write files on supported external NTFS drives in Finder, format a partition in Disk Utility and control drives from Terminal.

### Download

| Edition | Choose this if you want |
| --- | --- |
| [**Full**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-installer.pkg) · `NTFSAccess-installer.pkg` | A dashboard, menu bar controls, drive information and automatic update downloads. |
| [**Light**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-Light-installer.pkg) · `NTFSAccess-Light-installer.pkg` | Finder access in the background. No dashboard, menu bar icon or automatic update checks. |

Apple silicon · macOS 13 or later · [macFUSE](https://macfuse.github.io/) required. Keep your existing copy of macFUSE if it works.

**Upgrading from 1.0.4 or 1.0.5?** Download one installer above. Choose Full to keep the dashboard. Finish transfers, eject NTFS volumes and run the installer. Check Full Disk Access in System Settings before reconnecting. Switching to Light removes the dashboard and its login item.

### What’s new

- **See the whole drive.** Full shows NTFS partitions alongside APFS containers, their volumes and other partitions. Select the drive for hardware details or a volume for its storage and mount status.
- **Eject one volume or the whole drive.** Eject Volume affects one NTFS volume. Eject All asks macOS to eject the whole drive. If a file is busy or the drive stays mounted, keep it connected. Mount All reconnects eligible volumes and leaves locked or unsupported ones offline.
- **Format a partition on a mixed drive.** Fixed a Disk Utility failure that could leave a new NTFS partition without a usable volume when macOS numbered it differently from the partition map. Erase deletes the contents of the selected target. This release does not shrink NTFS volumes.
- **Update from Full.** Future releases can download in the background. Click **Update & Restart** when ready. Dashboard-only updates keep drives mounted and need no administrator password. Engine updates still require ejecting NTFS volumes and approving installation. To update Light, download the new Light installer.

![The Full dashboard with an external NTFS volume ready in Finder](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.6/docs/images/window.png)

[Quick Start and troubleshooting](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/README.md) · [Command guide](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/docs/command-line.md)

The software is locally signed. Both installer packages are unsigned and have not been notarized by Apple. macOS may ask for approval or block installation.

**Installer SHA-256**

- Full `36f35f316232c168279b79d91095f1f8be1fde004a8198477aa2d1ba1e028c43`
- Light `e1b155a66f8dc5e17cfa9d009e153060bcd06b0931059a7ab1461c8bcba1eb19`

---

<details>
<summary><b>العربية</b></summary>

<div dir="rtl">

في NTFS Access 1.0.6، **ثبّت إصدارًا واحدًا فقط**. يتيح لك كلا الإصدارين قراءة الملفات وكتابتها على أقراص NTFS الخارجية في Finder، وتهيئة الأقسام في أداة القرص، وإدارة الأقراص من تطبيق الطرفية.

- يضم [**Full**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-installer.pkg) لوحة التحكم وأيقونة شريط القوائم ومعلومات القرص والتنزيل التلقائي للتحديثات.
- يعمل [**Light**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-Light-installer.pkg) في الخلفية من دون لوحة تحكم أو أيقونة في شريط القوائم أو بحث تلقائي عن التحديثات.

تحتاج إلى جهاز Mac بشريحة Apple ونظام macOS 13 أو أحدث و[macFUSE](https://macfuse.github.io/). للترقية من 1.0.4 أو 1.0.5، نزّل الحزمة التي تختارها. انتظر انتهاء نقل الملفات وأخرج وحدات NTFS ثم ثبّت الحزمة وتحقّق من إذن الوصول الكامل إلى القرص. يؤدي الانتقال إلى Light إلى إزالة لوحة التحكم وتشغيلها التلقائي. حزمتا التثبيت غير موقّعتين ولم توثّقهما Apple.

يعرض Full أقسام NTFS وحاويات APFS ووحدات التخزين بداخلها. يمكنك إخراج وحدة واحدة أو القرص بأكمله. أبقِ القرص موصولًا إذا كانت الملفات قيد الاستخدام. يتخطى أمر تركيب الكل الوحدات المقفلة أو غير المدعومة.

أصلحنا تعذّر تهيئة NTFS عند اختلاف ترقيم الأقسام. يمحو المسح بيانات الهدف المحدد. لا يتوفر تقليص وحدات NTFS حاليًا. في Full لن تتطلب التحديثات التي تخص لوحة التحكم وحدها كلمة مرور أو إخراج القرص. يتطلب تحديث المحرّك إخراج وحدات NTFS والموافقة على التثبيت. يجري تحديث Light يدويًا.

[البدء وحل المشكلات](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/docs/lang/README.ar.md)

</div>

</details>

<details>
<summary><b>中文</b></summary>

NTFS Access 1.0.6 提供两个版本，**只需安装一个**。两者均支持在访达中读写外置 NTFS 硬盘、在磁盘工具中格式化分区和通过命令行管理硬盘。

- [**Full**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-installer.pkg) 包含管理界面、菜单栏图标、硬盘信息和自动下载更新功能。
- [**Light**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-Light-installer.pkg) 在后台运行，直接使用访达即可。没有管理界面和菜单栏图标，也不会自动检查更新。

需要搭载 Apple 芯片的 Mac、macOS 13 或更高版本和 [macFUSE](https://macfuse.github.io/)。从 1.0.4 或 1.0.5 升级时，请手动下载所选安装包。等文件传输完成，推出 NTFS 宗卷，再安装并检查完全磁盘访问权限。切换到 Light 会移除管理界面和登录项。两个安装包均未签名，也未经过 Apple 公证。

Full 可显示同一硬盘上的 NTFS 分区、APFS 容器及其宗卷。推出单个宗卷只影响该宗卷。全部推出会请求推出整块硬盘，如有文件正在使用，请保持连接。全部挂载会跳过已锁定或不支持的宗卷。

此版本修复了分区编号不一致时磁盘工具无法完成 NTFS 格式化的问题。抹掉会删除所选目标上的数据，暂不支持缩小 NTFS 宗卷。今后 Full 可在后台下载更新。仅更新界面时，点按“更新并重启应用”即可，无需推出硬盘或输入管理员密码。引擎更新仍需推出 NTFS 宗卷并批准安装。Light 需手动更新。

[快速入门与常见问题](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/docs/lang/README.zh.md)

</details>

<details>
<summary><b>Français</b></summary>

Avec NTFS Access 1.0.6, **installez une seule édition**. Toutes deux permettent de lire et d’écrire sur un disque NTFS externe dans le Finder, de formater une partition avec Utilitaire de disque et de gérer les disques depuis le Terminal.

- [**Full**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-installer.pkg) inclut le tableau de bord, le menu, les informations du disque et le téléchargement automatique des mises à jour.
- [**Light**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-Light-installer.pkg) fonctionne en arrière-plan, sans tableau de bord, icône de menu ni recherche automatique de mises à jour.

Mac avec puce Apple, macOS 13 ou ultérieur et [macFUSE](https://macfuse.github.io/) requis. Depuis la version 1.0.4 ou 1.0.5, téléchargez le paquet choisi. Terminez les transferts, éjectez les volumes NTFS, installez le paquet et vérifiez l’accès complet au disque. Le passage à Light retire le tableau de bord et son ouverture à la connexion. Les deux paquets sont non signés et non notariés par Apple.

Full affiche les partitions NTFS, les conteneurs APFS et leurs volumes. Vous pouvez éjecter un seul volume ou le disque entier. Si un fichier est utilisé, laissez le disque branché. Le montage groupé ignore les volumes verrouillés ou non pris en charge.

Le formatage NTFS gère désormais les différences de numérotation des partitions. L’effacement supprime le contenu de la cible sélectionnée. La réduction d’un volume NTFS reste indisponible. Avec Full, les prochaines mises à jour du tableau de bord seul se feront sans mot de passe ni éjection. Les mises à jour du moteur demandent toujours d’éjecter les volumes NTFS et d’autoriser l’installation. Light se met à jour manuellement.

[Premiers pas et dépannage](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/docs/lang/README.fr.md)

</details>

<details>
<summary><b>Русский</b></summary>

В NTFS Access 1.0.6 **выберите один установщик**. В обеих версиях можно читать и записывать файлы на внешних дисках NTFS в Finder, форматировать разделы в Дисковой утилите и управлять дисками из Терминала.

- [**Full**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-installer.pkg) включает панель управления, значок в строке меню, сведения о диске и автоматическую загрузку обновлений.
- [**Light**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-Light-installer.pkg) работает в фоновом режиме без панели, значка в строке меню и автоматической проверки обновлений.

Нужны Mac с чипом Apple, macOS 13 или новее и [macFUSE](https://macfuse.github.io/). Если у вас версия 1.0.4 или 1.0.5, скачайте выбранный пакет. Завершите копирование, извлеките тома NTFS, запустите установщик и проверьте полный доступ к диску. При переходе на Light панель управления удаляется вместе с её автозапуском. Оба установщика не подписаны и не прошли нотариальное заверение Apple.

Full показывает разделы NTFS, контейнеры APFS и их тома. Можно извлечь один том или весь диск. Если файлы открыты, оставьте диск подключённым. При подключении всех томов заблокированные и неподдерживаемые тома пропускаются.

Исправлена ошибка форматирования NTFS при расхождении номеров разделов. Стирание удаляет данные на выбранном диске или разделе. Уменьшить том NTFS пока нельзя. В Full для будущих обновлений одной лишь панели не потребуются пароль и извлечение диска. Для обновления движка нужно извлечь тома NTFS и подтвердить установку. Light обновляется вручную.

[Начало работы и устранение неполадок](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/docs/lang/README.ru.md)

</details>

<details>
<summary><b>Español</b></summary>

Con NTFS Access 1.0.6, **instala una sola edición**. Ambas permiten leer y escribir en discos NTFS externos desde el Finder, formatear particiones con Utilidad de Discos y gestionar discos desde Terminal.

- [**Full**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-installer.pkg) incluye el panel, el icono de la barra de menús, información del disco y descargas automáticas de actualizaciones.
- [**Light**](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.6/NTFSAccess-Light-installer.pkg) funciona en segundo plano, sin panel, icono de menú ni búsquedas automáticas de actualizaciones.

Necesitas un Mac con chip de Apple, macOS 13 o posterior y [macFUSE](https://macfuse.github.io/). Si usas la versión 1.0.4 o 1.0.5, descarga el paquete elegido. Termina las transferencias, expulsa los volúmenes NTFS, instala el paquete y comprueba el acceso total al disco. Al pasar a Light se eliminan el panel y su inicio automático. Ningún instalador está firmado ni certificado por Apple.

Full muestra las particiones NTFS, los contenedores APFS y sus volúmenes. Puedes expulsar un volumen o el disco entero. Si hay archivos en uso, mantén el disco conectado. Al montar todos los volúmenes se omiten los bloqueados y los incompatibles.

Se ha corregido un fallo del formato NTFS cuando la numeración de las particiones no coincide. Borrar elimina los datos del destino elegido. Aún no se pueden reducir volúmenes NTFS. En Full, las próximas actualizaciones que solo cambien el panel no requerirán contraseña ni expulsar el disco. Para actualizar el motor tendrás que expulsar los volúmenes NTFS y aprobar la instalación. Light se actualiza manualmente.

[Primeros pasos y solución de problemas](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.6/docs/lang/README.es.md)

</details>
