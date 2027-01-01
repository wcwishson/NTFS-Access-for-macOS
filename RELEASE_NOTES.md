NTFS Access 1.0.4 gives you a new dashboard in six languages. Drives you eject in Finder stay ejected, and Disk Utility can format an external drive as NTFS without waiting for a second scan.

### Download

**[Download `NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.4/NTFSAccess-installer.pkg)** · Apple silicon · macOS 13 or later · [macFUSE](https://macfuse.github.io/) required

**Coming from 1.0.3 or earlier?** Wait for file transfers to finish, eject your NTFS drives and open the new installer. Keep your existing macFUSE installation if it’s working. Check **System Settings > Privacy & Security > Full Disk Access > NTFS Access**, then reconnect your drive. The app is locally signed. The installer is unsigned and has not been notarized by Apple.

### What’s New in 1.0.4

- **Find a drive or a volume at a glance.** Select a drive for SMART health and USB connection details when available. Select a volume for its free space, format and Finder location.
- **Mount and eject from one button.** See progress as soon as you click. **Mount All** brings back eligible NTFS volumes. **Eject All** ejects the whole drive, including other formats.
- **Work in Finder.** Rename writable volumes, keep spaces in names and rescan without bringing back a drive you just ejected.
- **Choose your language.** Open **Settings > Language** for English, Arabic, Chinese, French, Russian or Spanish. On macOS 14 and later, the sidebar button stays beside the window controls.

![Projects selected on a sample SSD in the new dashboard](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.4/docs/images/window.png)

- **Format in Disk Utility.** Choosing **Windows NT File System (NTFS Access)** now avoids a second disk scan that could time out. Erasing deletes data. Resizing NTFS partitions remains unsupported.
- **Check for updates.** Weekly GitHub checks are on by default. Turn them off in **Settings** or use **Check for updates** whenever you like. You choose when to install.
- **Use Terminal or an agent.** Run `ntfsaccessctl dashboard --json` to see available actions. See the [command guide](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/docs/command-line.md) for examples.

[Quick Start and troubleshooting](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/README.md)

**Installer SHA-256**

`644ad2a056e9be43eaa0c15a33e5c0c43063b2c909e0e7ef9a0b09e859b84fad`

---

<details>
<summary><b>العربية</b></summary>

<div dir="rtl">

يقدّم NTFS Access 1.0.4 نافذة جديدة بست لغات. تبقى الأقراص التي أخرجتها من Finder خارج الخدمة حتى تعيد تركيبها، وعولجت مشكلة انتهاء المهلة عند التهيئة في أداة القرص.

### التنزيل

**[تنزيل `NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.4/NTFSAccess-installer.pkg)** · شريحة Apple · ‏macOS 13 أو أحدث · يتطلب [macFUSE](https://macfuse.github.io/)

**هل تحدّث من الإصدار 1.0.3 أو أقدم؟** انتظر انتهاء النسخ وأخرج أقراص NTFS وافتح حزمة التثبيت. احتفظ بنسخة macFUSE الحالية إذا كانت تعمل. تحقق من إذن الوصول الكامل إلى القرص لتطبيق NTFS Access قبل إعادة توصيل القرص. الحزمة غير موقّعة ولم توثّقها Apple.

### الجديد في الإصدار 1.0.4

- اختر القرص لعرض حالة SMART وبيانات اتصال USB عند توفرها، أو اختر وحدة التخزين لعرض المساحة المتاحة والتنسيق ونقطة التركيب.
- يتبدّل الزر بين **تركيب** و**إخراج** ويعرض التقدم فورًا. يشمل **إخراج الكل** أقسام التنسيقات الأخرى.
- يمكنك تغيير أسماء الوحدات القابلة للكتابة في Finder مع الاحتفاظ بالمسافات. اختر لغتك من **الإعدادات** ثم **اللغة**.

![وحدة التخزين Projects في الواجهة العربية](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.4/docs/images/window-ar.png)

- لم تعد التهيئة تنتظر فحصًا ثانيًا للقرص. يحذف المسح البيانات، ولا يتوفر تغيير حجم أقسام NTFS حتى الآن.
- يمكن إيقاف التحقق الأسبوعي من التحديثات على GitHub. أنت تختار موعد التثبيت.
- يبيّن الأمر `ntfsaccessctl dashboard --json` الإجراءات المتاحة للبرامج النصية والوكلاء.

[البدء السريع وحل المشكلات](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/docs/lang/README.ar.md)

</div>

</details>

<details>
<summary><b>中文</b></summary>

NTFS Access 1.0.4 带来支持六种语言的新界面，修复了在访达推出后硬盘又自动挂载的问题，也解决了磁盘工具格式化 NTFS 时可能出现的超时。

### 下载

**[下载 `NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.4/NTFSAccess-installer.pkg)** · Apple 芯片 · macOS 13 或更高版本 · 需要 [macFUSE](https://macfuse.github.io/)

**从 1.0.3 或更早版本升级？** 等待拷贝完成，推出 NTFS 硬盘，再打开安装包。正常使用的 macFUSE 无需重装。检查**系统设置 > 隐私与安全性 > 完全磁盘访问权限**中的 NTFS Access，再接回硬盘。安装包未签名，未经 Apple 公证。

### 1.0.4 的新功能

- 选中硬盘可查看设备支持的 SMART 健康信息和 USB 连接速度。选中宗卷可查看剩余空间、格式和挂载点。
- **挂载**和**推出**共用一个按钮，点按后立即显示进度。**全部推出**也会推出其他格式的分区。
- 可在访达中给可写宗卷改名，名称中的空格会保留。在**设置 > 语言**中选择六种语言之一。

![中文界面中的 Projects 宗卷](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.4/docs/images/window-zh.png)

- 磁盘工具格式化时不再等待第二次扫描。抹掉会清空所选目标。暂不支持缩小 NTFS 分区。
- 默认每周检查 GitHub 更新，可在**设置**中关闭。由你决定何时下载安装。
- 终端和智能体可用 `ntfsaccessctl dashboard --json` 查看可用操作。

[快速上手与常见问题](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/docs/lang/README.zh.md)

</details>

<details>
<summary><b>Français</b></summary>

NTFS Access 1.0.4 propose une nouvelle fenêtre en six langues. Les volumes éjectés dans le Finder restent éjectés et le formatage NTFS dans Utilitaire de disque évite un délai d’attente excessif.

### Téléchargement

**[Télécharger `NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.4/NTFSAccess-installer.pkg)** · Puce Apple · macOS 13 ou ultérieur · [macFUSE](https://macfuse.github.io/) requis

**Vous venez de la version 1.0.3 ou d’une version antérieure ?** Attendez la fin des transferts, éjectez vos disques NTFS et ouvrez le paquet. Gardez macFUSE s’il fonctionne déjà. Vérifiez l’accès complet au disque pour NTFS Access avant de rebrancher le disque. Le paquet est sans signature ni notarisation Apple.

### Nouveautés de la version 1.0.4

- Sélectionnez le disque pour consulter l’état SMART et la connexion USB si disponibles. Cliquez sur un volume pour voir son espace libre, son format et son point de montage.
- **Monter** et **Éjecter** partagent un bouton avec indicateur de progression. **Tout éjecter** inclut les partitions d’autres formats.
- Renommez les volumes accessibles en écriture dans le Finder. Les espaces sont conservés. Choisissez votre langue dans **Réglages > Langue**.

![Le volume Projects dans la fenêtre en français](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.4/docs/images/window-fr.png)

- Le formatage évite une seconde analyse du disque. L’effacement supprime les données. Le redimensionnement NTFS reste indisponible.
- La recherche hebdomadaire sur GitHub est facultative. Vous choisissez quand installer une mise à jour.
- Pour les scripts et les agents, `ntfsaccessctl dashboard --json` indique les actions possibles.

[Premiers pas et dépannage](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/docs/lang/README.fr.md)

</details>

<details>
<summary><b>Русский</b></summary>

В NTFS Access 1.0.4 появилось новое окно на шести языках. Диски, извлечённые в Finder, больше не подключаются сами. Исправлена ошибка превышения времени ожидания при форматировании в Дисковой утилите.

### Скачать

**[Скачать `NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.4/NTFSAccess-installer.pkg)** · Чип Apple · macOS 13 или новее · Требуется [macFUSE](https://macfuse.github.io/)

**Обновляетесь с версии 1.0.3 или более ранней?** Завершите копирование, извлеките диски NTFS и откройте установщик. Работающий macFUSE переустанавливать не нужно. Проверьте полный доступ к диску для NTFS Access и подключите диск снова. Установщик без подписи и нотариального заверения Apple.

### Что нового в версии 1.0.4

- Выберите диск для просмотра доступных данных SMART и параметров USB. Выберите том, чтобы увидеть свободное место, формат и точку подключения.
- Одна кнопка с индикатором хода операции переключается между **Подключить** и **Извлечь**. **Извлечь все** охватывает и разделы других форматов.
- При переименовании доступного для записи тома в Finder сохраняются пробелы в имени. Выберите язык в меню **Настройки > Язык**.

![Том Projects в новом окне на русском языке](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.4/docs/images/window-ru.png)

- При форматировании больше не нужно ждать повторного поиска диска. Стирание удаляет данные. Изменять размер разделов NTFS пока нельзя.
- Еженедельную проверку обновлений на GitHub можно отключить. Время установки выбираете вы.
- Команда `ntfsaccessctl dashboard --json` показывает доступные действия для сценариев и агентов.

[Начало работы и решение проблем](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/docs/lang/README.ru.md)

</details>

<details>
<summary><b>Español</b></summary>

NTFS Access 1.0.4 estrena una ventana en seis idiomas. Los discos expulsados desde el Finder permanecen expulsados y se ha corregido un error de tiempo de espera al formatear en Utilidad de Discos.

### Descarga

**[Descargar `NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/download/v1.0.4/NTFSAccess-installer.pkg)** · Chip de Apple · macOS 13 o posterior · Requiere [macFUSE](https://macfuse.github.io/)

**¿Vienes de la versión 1.0.3 o de una anterior?** Espera a que terminen las copias, expulsa tus discos NTFS y abre el instalador. Conserva macFUSE si funciona. Comprueba el acceso total al disco de NTFS Access antes de reconectar el disco. El instalador carece de firma y de notarización de Apple.

### Novedades de la versión 1.0.4

- Selecciona un disco para consultar su estado SMART y su conexión USB cuando estén disponibles. Selecciona un volumen para ver el espacio libre, el formato y el punto de montaje.
- **Montar** y **Expulsar** comparten un botón con indicador de progreso. **Expulsar todo** incluye las particiones de otros formatos.
- Cambia el nombre de los volúmenes con permiso de escritura en el Finder sin perder los espacios. Elige tu idioma en **Ajustes > Idioma**.

![El volumen Projects en la nueva ventana en español](https://raw.githubusercontent.com/wcwishson/NTFS-Access-for-macOS/v1.0.4/docs/images/window-es.png)

- El formateo evita una segunda búsqueda de discos. Borrar elimina los datos. Todavía no se puede cambiar el tamaño de una partición NTFS.
- La consulta semanal a GitHub se puede desactivar. Tú decides cuándo instalar cada actualización.
- Los scripts y agentes pueden usar `ntfsaccessctl dashboard --json` para consultar las acciones disponibles.

[Primeros pasos y solución de problemas](https://github.com/wcwishson/NTFS-Access-for-macOS/blob/v1.0.4/docs/lang/README.es.md)

</details>
