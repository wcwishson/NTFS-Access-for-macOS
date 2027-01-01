import Foundation

/// Bundled in the executable so the dashboard and menu work fully offline,
/// including when the system language differs from the app preference.
struct DashboardStrings: Sendable {
    static let languages = [("en", "English"), ("zh", "中文"), ("ar", "العربية"),
                            ("fr", "Français"), ("ru", "Русский"), ("es", "Español")]
    let code: String
    private let index: Int
    var locale: Locale { Locale(identifier: code) }
    var isRTL: Bool { code == "ar" }

    init(_ choice: String, preferred: [String] = Locale.preferredLanguages) {
        let codes = Self.languages.map(\.0)
        let system = preferred.map { String($0.prefix(2)).lowercased() }.first(where: codes.contains)
        let resolved = choice == "system" ? system ?? "en" : choice
        index = codes.firstIndex(of: resolved) ?? 0
        code = codes[index]
    }

    func callAsFunction(_ key: String) -> String {
        guard let row = Self.table[key], row.indices.contains(index) else { return key }
        return row[index]
    }

    static let table: [String: [String]] = {
        let lines = catalog.split(separator: "\n").map { $0.components(separatedBy: "|") }
        return Dictionary(uniqueKeysWithValues: lines.map { ($0[0], $0) })
    }()

    // English | Chinese | Arabic | French | Russian | Spanish
    private static let catalog = """
    External|外置设备|خارجية|Externes|Внешние|Externos
    Sidebar|边栏|الشريط الجانبي|Barre latérale|Боковая панель|Barra lateral
    Show Sidebar|显示边栏|إظهار الشريط الجانبي|Afficher la barre latérale|Показать боковую панель|Mostrar barra lateral
    Hide Sidebar|隐藏边栏|إخفاء الشريط الجانبي|Masquer la barre latérale|Скрыть боковую панель|Ocultar barra lateral
    External drive|外置硬盘|قرص خارجي|Disque externe|Внешний диск|Disco externo
    Volumes|宗卷|وحدات التخزين|Volumes|Тома|Volúmenes
    Volume|宗卷|وحدة التخزين|Volume|Том|Volumen
    Drive|硬盘|القرص|Disque|Диск|Disco
    Mounted|已挂载|مركّب|Montés|Подключено|Montados
    Open in Finder|在访达中打开|فتح في فايندر|Ouvrir dans le Finder|Открыть в Finder|Abrir en Finder
    Open|打开|فتح|Ouvrir|Открыть|Abrir
    Mount|挂载|تركيب|Monter|Подключить|Montar
    Eject|推出|إخراج|Éjecter|Извлечь|Expulsar
    Eject All|全部推出|إخراج الكل|Tout éjecter|Извлечь все|Expulsar todo
    Mount All|全部挂载|تركيب الكل|Tout monter|Подключить все|Montar todo
    Details|详细信息|التفاصيل|Détails|Сведения|Detalles
    Lifetime statistics|累计使用情况|إحصاءات الاستخدام|Statistiques cumulées|Статистика за всё время|Estadísticas acumuladas
    Reading drive information…|正在读取硬盘信息…|جارٍ قراءة معلومات القرص…|Lecture des informations du disque…|Чтение сведений о диске…|Leyendo información del disco…
    Drive Health|硬盘健康|صحة القرص|État du disque|Состояние диска|Salud del disco
    Unavailable|不可用|غير متاح|Indisponible|Недоступно|No disponible
    Verified|正常|سليم|Vérifié|В норме|Verificado
    Failing|故障预警|خطر تعطل|Défaillance|Угроза сбоя|Riesgo de fallo
    Temperature|温度|الحرارة|Température|Температура|Temperatura
    Est. life left|预估剩余寿命|العمر المتبقي تقديريًا|Durée de vie estimée restante|Остаток ресурса|Vida restante estimada
    Check the drive and back up important files.|请检查硬盘并备份重要文件。|افحص القرص وانسخ ملفاتك المهمة احتياطيًا.|Vérifiez le disque et sauvegardez vos fichiers importants.|Проверьте диск и сохраните копии важных файлов.|Revisa el disco y haz una copia de tus archivos importantes.
    SMART status is unavailable for this connection.|当前连接无法获取 SMART 状态。|حالة SMART غير متاحة عبر هذا الاتصال.|L’état SMART est indisponible pour cette connexion.|Состояние SMART недоступно при этом подключении.|El estado SMART no está disponible con esta conexión.
    Available spare|可用备用空间|المساحة الاحتياطية المتاحة|Réserve disponible|Запас блоков|Reserva disponible
    Power-on hours|通电小时数|ساعات التشغيل|Heures de fonctionnement|Часы работы|Horas de funcionamiento
    Power cycles|通电次数|دورات التشغيل|Cycles de mise sous tension|Включения|Ciclos de encendido
    Unsafe shutdowns|异常断电次数|مرات الإيقاف غير الآمن|Arrêts incorrects|Аварийные выключения|Apagados no seguros
    Media errors|介质错误|أخطاء الوسائط|Erreurs du support|Ошибки носителя|Errores del medio
    Lifetime reads|累计读取量|إجمالي البيانات المقروءة|Total lu|Всего прочитано|Lecturas totales
    Lifetime writes|累计写入量|إجمالي البيانات المكتوبة|Total écrit|Всего записано|Escrituras totales
    Enclosure|硬盘盒|علبة القرص|Boîtier|Корпус|Carcasa
    Interface|接口|الواجهة|Interface|Интерфейс|Interfaz
    Link speed|连接速率|سرعة الاتصال|Vitesse de liaison|Скорость соединения|Velocidad del enlace
    Transfer protocol|传输协议|بروتوكول النقل|Protocole de transfert|Протокол передачи|Protocolo de transferencia
    Hardware|硬件|الأجهزة|Matériel|Оборудование|Hardware
    Model|型号|الطراز|Modèle|Модель|Modelo
    Firmware|固件版本|البرنامج الثابت|Micrologiciel|Прошивка|Firmware
    Drive type|硬盘类型|نوع القرص|Type de disque|Тип диска|Tipo de disco
    Sector size|扇区大小|حجم القطاع|Taille de secteur|Размер сектора|Tamaño de sector
    Allocation unit|分配单元大小|وحدة التخصيص|Unité d’allocation|Размер кластера|Unidad de asignación
    Fix|修复|إصلاح|Corriger|Исправить|Corregir
    Rescan|重新扫描|إعادة الفحص|Actualiser|Обновить|Actualizar
    Disk Utility|磁盘工具|أداة القرص|Utilitaire de disque|Дисковая утилита|Utilidad de Discos
    Open Disk Utility to format or partition a drive.|在磁盘工具中格式化硬盘或进行分区。|افتح أداة القرص للتهيئة أو التقسيم.|Ouvrez Utilitaire de disque pour formater ou partitionner un disque.|Откройте Дисковую утилиту для форматирования или создания разделов.|Abre Utilidad de Discos para formatear o particionar un disco.
    Eject only this partition.|仅推出此分区。|إخراج هذا القسم فقط.|Éjecter cette partition uniquement.|Извлечь только этот раздел.|Expulsar solo esta partición.
    Eject the entire drive, including non-NTFS partitions.|推出整块硬盘，包括非 NTFS 分区。|إخراج القرص بالكامل، بما في ذلك الأقسام غير المهيأة بنظام NTFS.|Éjecter le disque entier, y compris les partitions non NTFS.|Извлечь весь диск, включая разделы других форматов.|Expulsar todo el disco, incluidas las particiones que no son NTFS.
    Storage|储存空间|التخزين|Stockage|Хранилище|Almacenamiento
    Capacity|容量|السعة|Capacité|Ёмкость|Capacidad
    Used|已用|المستخدم|Utilisé|Занято|En uso
    Available|可用|المتاح|Disponible|Доступно|Disponible
    Connection|连接方式|الاتصال|Connexion|Подключение|Conexión
    Partition map|分区图|مخطط الأقسام|Table de partition|Схема разделов|Mapa de particiones
    Device|设备|الجهاز|Appareil|Устройство|Dispositivo
    Mount point|挂载点|نقطة التركيب|Point de montage|Точка подключения|Punto de montaje
    Format|格式|التنسيق|Format|Формат|Formato
    Status|状态|الحالة|État|Состояние|Estado
    Last checked|上次检查|آخر فحص|Dernier contrôle|Последняя проверка|Última comprobación
    Problem report|问题报告|تقرير المشكلة|Rapport de problème|Отчёт о проблеме|Informe de problemas
    Nothing is sent. Review before copying.|不会发送任何信息。复制前请先检查。|لن يتم إرسال أي شيء. راجع التقرير قبل النسخ.|Aucun envoi. Vérifiez le rapport avant de le copier.|Ничего не отправляется. Проверьте отчёт перед копированием.|No se envía nada. Revísalo antes de copiar.
    Copy|复制|نسخ|Copier|Копировать|Copiar
    Copied|已复制|تم النسخ|Copié|Скопировано|Copiado
    Check GitHub weekly|每周在 GitHub 检查更新|البحث عن تحديثات أسبوعيًا على GitHub|Vérifier les mises à jour sur GitHub chaque semaine|Проверять обновления на GitHub еженедельно|Buscar actualizaciones en GitHub cada semana
    Check for updates|检查更新|البحث عن تحديثات|Rechercher des mises à jour|Проверить обновления|Buscar actualizaciones
    View update|查看更新|عرض التحديث|Voir la version|Версия|Ver versión
    Checking…|正在检查…|جارٍ البحث…|Recherche…|Проверка…|Buscando…
    Up to date|已是最新版本|أحدث إصدار مثبّت|À jour|Установлена последняя версия|Al día
    Could not check for updates.|无法检查更新。|تعذّر التحقق من التحديثات.|Impossible de rechercher les mises à jour.|Не удалось проверить обновления.|No se pudieron buscar actualizaciones.
    Could not open GitHub.|无法打开 GitHub。|تعذّر فتح GitHub.|Impossible d’ouvrir GitHub.|Не удалось открыть GitHub.|No se pudo abrir GitHub.
    Like the app? Star on GitHub|喜欢这款应用？在 GitHub 上点个星|أعجبك التطبيق؟ امنحه نجمة على GitHub|L’app vous plaît ? Ajoutez une étoile sur GitHub|Нравится приложение? Поставьте звезду на GitHub|¿Te gusta la app? Dale una estrella en GitHub
    Settings|设置|الإعدادات|Réglages|Настройки|Ajustes
    About NTFS Access|关于 NTFS Access|حول NTFS Access|À propos de NTFS Access|О программе NTFS Access|Acerca de NTFS Access
    Services|服务|الخدمات|Services|Службы|Servicios
    Hide NTFS Access|隐藏 NTFS Access|إخفاء NTFS Access|Masquer NTFS Access|Скрыть NTFS Access|Ocultar NTFS Access
    Hide Others|隐藏其他|إخفاء التطبيقات الأخرى|Masquer les autres|Скрыть остальные|Ocultar el resto
    Show All|全部显示|إظهار الكل|Tout afficher|Показать все|Mostrar todo
    Quit NTFS Access|退出 NTFS Access|إنهاء NTFS Access|Quitter NTFS Access|Завершить NTFS Access|Salir de NTFS Access
    Edit|编辑|تحرير|Édition|Правка|Edición
    Select All|全选|تحديد الكل|Tout sélectionner|Выбрать все|Seleccionar todo
    Window|窗口|نافذة|Fenêtre|Окно|Ventana
    Close|关闭|إغلاق|Fermer|Закрыть|Cerrar
    Minimize|最小化|تصغير|Placer dans le Dock|Свернуть|Minimizar
    Zoom|缩放|تكبير|Zoom|Масштаб|Zoom
    Language|语言|اللغة|Langue|Язык|Idioma
    Follow macOS|跟随 macOS|حسب macOS|Suivre macOS|Как в macOS|Según macOS
    Appearance|外观|المظهر|Apparence|Оформление|Aspecto
    Light|浅色|فاتح|Clair|Светлое|Claro
    Dark|深色|داكن|Sombre|Тёмное|Oscuro
    Start with this Mac|登录时启动|الفتح عند تسجيل الدخول|Ouvrir à la connexion|Запуск при входе|Abrir al iniciar sesión
    Start minimized|启动时最小化|البدء مصغّرًا|Démarrer en mode réduit|Запускать свёрнутым|Iniciar minimizado
    Show tips|显示提示|إظهار التلميحات|Afficher les conseils|Показывать подсказки|Mostrar consejos
    Quit|退出|إنهاء|Quitter|Завершить|Salir
    Done|完成|تم|Terminé|Готово|Listo
    Could not update startup settings.|无法更新启动设置。|تعذر تحديث إعدادات بدء التشغيل.|Impossible de modifier les options de démarrage.|Не удалось изменить настройки запуска.|No se pudieron actualizar los ajustes de inicio.
    Could not open Disk Utility.|无法打开磁盘工具。|تعذر فتح أداة القرص.|Impossible d’ouvrir Utilitaire de disque.|Не удалось открыть Дисковую утилиту.|No se pudo abrir Utilidad de Discos.
    No external NTFS drives connected.|未连接外置 NTFS 硬盘。|لا توجد أقراص NTFS خارجية متصلة.|Aucun disque NTFS externe connecté.|Нет подключённых внешних дисков NTFS.|No hay discos NTFS externos conectados.
    Connect a drive to see its volumes here.|连接硬盘后，可在这里查看宗卷。|وصّل قرصًا لعرض وحدات التخزين هنا.|Branchez un disque pour afficher ses volumes.|Подключите диск, чтобы увидеть его тома.|Conecta un disco para ver sus volúmenes aquí.
    Service active|服务正常|الخدمة نشطة|Service actif|Служба активна|Servicio activo
    Service unavailable|服务不可用|الخدمة غير متاحة|Service indisponible|Служба недоступна|Servicio no disponible
    Needs attention|需要处理|يتطلب الانتباه|À vérifier|Требует внимания|Requiere atención
    Read/write|可读写|قراءة وكتابة|Lecture et écriture|Чтение и запись|Lectura y escritura
    Read/write warning|读写警告|تحذير القراءة والكتابة|Avertissement de lecture et d’écriture|Предупреждение о записи|Aviso de lectura y escritura
    Read-only fallback|仅可读取|للقراءة فقط|Lecture seule|Только чтение|Solo lectura
    macOS read-only|macOS 只读|للقراءة فقط في macOS|Lecture seule macOS|Только чтение в macOS|Solo lectura de macOS
    Failed to mount|挂载失败|تعذر التركيب|Échec du montage|Не удалось подключить|No se pudo montar
    Full Disk Access refresh needed|请重新授权完全磁盘访问权限|جدّد إذن الوصول الكامل للقرص|Renouvelez l’accès complet au disque|Обновите полный доступ к диску|Renueva el acceso total al disco
    macFUSE unavailable|macFUSE 不可用|macFUSE غير متاح|macFUSE indisponible|macFUSE недоступен|macFUSE no disponible
    Windows cleanup needed|需在 Windows 中检查|يلزم الفحص في Windows|Vérification requise dans Windows|Нужна проверка в Windows|Se requiere una revisión en Windows
    Ejected|已推出|تم الإخراج|Éjecté|Извлечён|Expulsado
    Scanning|正在扫描|جارٍ الفحص|Analyse en cours|Поиск дисков|Explorando
    Disconnected|已断开连接|غير متصل|Déconnecté|Отключён|Desconectado
    Ignored|已忽略|تم التجاهل|Ignoré|Пропущен|Omitido
    Mounting…|正在挂载…|جارٍ التركيب…|Montage…|Подключение…|Montando…
    Ejecting…|正在推出…|جارٍ الإخراج…|Éjection…|Извлечение…|Expulsando…
    Ejecting drive…|正在推出硬盘…|جارٍ إخراج القرص…|Éjection du disque…|Извлечение диска…|Expulsando el disco…
    Checking access…|正在检查访问权限…|جارٍ التحقق من الوصول…|Vérification de l’accès…|Проверка доступа…|Comprobando el acceso…
    Drive in use. Close open files and try again.|硬盘正在使用中。请关闭打开的文件后重试。|القرص قيد الاستخدام. أغلق الملفات وحاول مجددًا.|Disque utilisé. Fermez les fichiers et réessayez.|Диск занят. Закройте файлы и повторите попытку.|Disco en uso. Cierra los archivos y vuelve a intentarlo.
    Mount the volume to see available space.|挂载宗卷以查看可用空间。|ركّب وحدة التخزين لعرض المساحة المتاحة.|Montez le volume pour afficher l’espace disponible.|Подключите том, чтобы увидеть свободное место.|Monta el volumen para ver el espacio disponible.
    Check Full Disk Access in System Settings.|请在系统设置中检查完全磁盘访问权限。|تحقق من الوصول الكامل للقرص في إعدادات النظام.|Vérifiez l’accès complet au disque dans Réglages Système.|Проверьте полный доступ к диску в настройках системы.|Comprueba el acceso total al disco en Ajustes del Sistema.
    Approve or reinstall macFUSE to enable writing.|请批准或重新安装 macFUSE 以启用写入。|اسمح بتشغيل macFUSE أو أعد تثبيته للكتابة.|Autorisez ou réinstallez macFUSE pour activer l’écriture.|Разрешите или переустановите macFUSE для записи.|Autoriza o reinstala macFUSE para habilitar la escritura.
    Check the drive in Windows and shut Windows down fully.|请在 Windows 中检查硬盘并完全关机。|افحص القرص في Windows ثم أوقف التشغيل بالكامل.|Vérifiez le disque dans Windows et arrêtez complètement Windows.|Проверьте диск в Windows и полностью завершите работу.|Comprueba el disco en Windows y apaga Windows por completo.
    Keep the drive connected until ejection finishes.|请等待推出完成后再拔出硬盘。|أبقِ القرص متصلاً حتى يكتمل الإخراج.|Laissez le disque branché jusqu’à la fin de l’éjection.|Не отключайте диск до завершения извлечения.|Deja el disco conectado hasta que termine la expulsión.
    """
}
