# NTFS Access para macOS

Conecta a tu Mac un disco NTFS que uses en Windows y ábrelo en el **Finder**. En discos externos compatibles puedes copiar archivos en ambas direcciones, cambiar el nombre de las carpetas y guardar los cambios directamente en el disco sin reformatearlo.

**[Descargar NTFS Access](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest)** · Mac con chip de Apple · macOS 13 o posterior · Gratis

[English](../../README.md) · [العربية](README.ar.md) · [中文](README.zh.md) · [Français](README.fr.md) · [Русский](README.ru.md) · Español

**En la versión 1.0.6 puedes elegir una de dos ediciones.**

![El volumen Projects del disco de ejemplo Portable SSD está listo para leer y escribir](../images/window-es.png)

**Light** · [`NTFSAccess-Light-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-Light-installer.pkg) · Lectura y escritura en el Finder sin panel, icono de menú ni comprobaciones automáticas.

**Full** · [`NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-installer.pkg) · Añade el panel, la barra de menús, información del disco y actualizaciones automáticas.

Ambas requieren [macFUSE](https://macfuse.github.io/) e incluyen el formato en Utilidad de Discos y los controles por terminal. Al pasar a Light se eliminan la app de gestión y su inicio automático.

¿Quieres usar un disco de Mac en Windows? Prueba [APFS Access for Windows](https://github.com/wcwishson/APFS-Access-For-Windows).

## Primeros pasos

1. Haz una copia de seguridad de tus archivos importantes. Si vas a actualizar la app, espera a que terminen las transferencias y expulsa los discos NTFS.
2. Instala [macFUSE](https://macfuse.github.io/) si hace falta. Sigue las indicaciones de macOS para autorizarlo y reinicia el Mac si te lo pide.
3. Autoriza el paquete elegido con una cuenta de administrador. Con Light, tras el paso 4 conecta el disco y usa el Finder.
4. Activa **NTFS Access** en **Ajustes del Sistema > Privacidad y seguridad > Acceso total al disco**. Comprueba el permiso después de actualizar.
5. **Full** · Conecta el disco y haz clic en el icono de NTFS Access en la barra de menús. Puede que veas **Explorando** y después **Montando…** en la barra lateral. Mantén el disco conectado.
6. **Full** · Selecciona el volumen bajo el nombre del disco. Cuando veas **Lectura y escritura** en verde, pulsa **Abrir**. También lo encontrarás en **Ubicaciones** en el Finder.

La app lleva una firma local. El instalador carece de firma y de notarización de Apple. macOS puede bloquearlo o pedirte autorización. Usa la página de versiones del proyecto y comprueba la suma SHA-256.

## La ventana principal

En el ejemplo, **Portable SSD** tiene dos volúmenes. Puedes seguir trabajando en **Projects** mientras montas **Archive**.

- **Disco** · Consulta el esquema de particiones, la versión USB y la velocidad de conexión. Según el dispositivo y la carcasa, también podrás ver el estado SMART, la temperatura, la vida útil restante y los datos leídos y escritos.
- **Volumen** · Comprueba el espacio libre, el formato, la unidad de asignación y el punto de montaje. El verde indica que puedes escribir. El amarillo indica solo lectura o una advertencia. Si ves rojo, lee el mensaje. El gris puede indicar que el volumen se está examinando o que ya se expulsó.
- **Barra de herramientas** · Pulsa **Actualizar** (⌘R) para volver a buscar discos. **⌃⌘S** muestra u oculta la barra lateral. En macOS 14 o posterior, **Barra lateral** permanece arriba a la izquierda.

### Idioma y aspecto

La app usa el idioma de macOS de forma predeterminada. En **Ajustes > Idioma** puedes elegir inglés, árabe, chino, francés, ruso o español. Los nombres de tus archivos se conservan. También puedes elegir el aspecto, mostrar consejos y abrir la app minimizada al iniciar sesión.

## Uso diario

- Organiza tus archivos y cambia el nombre de los volúmenes con permiso de escritura en el Finder. Haz clic derecho en el icono de la barra de menús para acceder a los controles rápidos. Salir de la app deja los volúmenes montados.
- Selecciona el disco para ver sus particiones en orden físico. Despliega cada partición APFS en la barra lateral para ver sus volúmenes. macOS controla los que aparecen como **Sin gestionar**.
- **Expulsar volumen** y **Montar volumen** solo afectan al volumen NTFS seleccionado. Si lo expulsas en el Finder, actualizar la lista respeta tu decisión.
- **Montar todo** monta los volúmenes NTFS, APFS, exFAT, FAT y HFS+ disponibles. Si un controlador indica a macOS que puede montar un volumen ext2, ext3, ext4 o Btrfs, se solicita acceso de solo lectura. Los volúmenes bloqueados o incompatibles siguen visibles sin montarse. Usa Utilidad de Discos para desbloquear los cifrados.
- **Expulsar todo** expulsa el disco completo, incluidos los volúmenes sin gestionar. Antes de desconectarlo, espera a que terminen las copias, cierra los archivos y comprueba que todos los volúmenes hayan desaparecido del Finder.
- **Desmontado** se refiere a un solo volumen. Si ves **Disco sin expulsar**, déjalo conectado. Cierra los archivos de todos los volúmenes, incluidos los APFS, y vuelve a pulsar **Expulsar todo**.
- Para preparar un disco vacío, abre **Utilidad de Discos**, comprueba el nombre y la capacidad y elige **Borrar** y **Windows NT File System (NTFS Access)**. **Se eliminarán todos los datos del destino seleccionado.** Esta versión no permite reducir particiones NTFS. La herramienta de particionado solo ofrece una vista previa.

## Actualizaciones y privacidad

**¿Usas la versión 1.0.4 o 1.0.5?** En **Ajustes**, pulsa **Buscar actualizaciones** y después **Ver versión**. Descarga `NTFSAccess-installer.pkg` (Full) / `NTFSAccess-Light-installer.pkg` (Light) de GitHub una última vez. Termina las transferencias y expulsa los volúmenes NTFS antes de ejecutarlo.

Full busca actualizaciones cada semana. Si solo cambia la interfaz, actualiza y reinicia la app sin expulsar discos ni introducir la contraseña de administrador. Para actualizar el motor, termina las transferencias, expulsa los volúmenes NTFS y autoriza la instalación. En Light, descarga el instalador de Light manualmente.

No se envían datos de discos, nombres de archivos ni registros. Desactiva **Descargar actualizaciones automáticamente** para trabajar sin conexión.

## Solución de problemas

- **¿No ves el disco?** Comprueba **Finder > Ajustes > Barra lateral > Discos externos** o pulsa **Abrir**.
- **¿Solo lectura?** Lee el aviso y usa **Corregir** si aparece. Si Windows está en hibernación o tiene que revisar el disco, resuelve el problema allí y expúlsalo de forma segura.
- **¿Disco en uso?** Déjalo conectado, cierra los archivos y espera a que terminen las transferencias antes de volver a intentarlo.
- **¿Archivos antiguos?** Los nombres distinguen mayúsculas y minúsculas. Si falla la copia de un archivo antiguo de Mac con una bifurcación de recursos muy pequeña, comprímelo en un ZIP en el Mac.
- **¿Necesitas ayuda?** Revisa **Ajustes > Informe de problemas** antes de copiar el resumen en [GitHub Issues](https://github.com/wcwishson/NTFS-Access-for-macOS/issues). El informe omite rutas y nombres de discos. Las consultas son públicas, así que evita incluir datos personales.

Si te ha servido, [dale una estrella en GitHub](https://github.com/wcwishson/NTFS-Access-for-macOS).

---

## Terminal y desarrollo

`ntfsaccessctl dashboard --json` muestra las acciones disponibles. La [guía en inglés](../command-line.md) explica cómo usar scripts y agentes, compilar la app y desinstalarla.
