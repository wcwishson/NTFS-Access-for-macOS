# NTFS Access pour macOS

Branchez un disque NTFS utilisé sous Windows à votre Mac et ouvrez-le dans le **Finder**. Sur les disques externes compatibles, vous pouvez copier des fichiers dans les deux sens, renommer des dossiers et enregistrer vos modifications directement sur le disque, sans le reformater.

**[Télécharger NTFS Access](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest)** · Mac avec puce Apple · macOS 13 ou version ultérieure · Gratuit

[English](../../README.md) · [العربية](README.ar.md) · [中文](README.zh.md) · Français · [Русский](README.ru.md) · [Español](README.es.md)

**La version 1.0.6 propose deux éditions au choix.**

![Le volume Projects du disque d’exemple Portable SSD est prêt pour la lecture et l’écriture](../images/window-fr.png)

**Light** · [`NTFSAccess-Light-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-Light-installer.pkg) · Lecture et écriture dans le Finder sans tableau de bord, icône de menu ni vérification automatique.

**Full** · [`NTFSAccess-installer.pkg`](https://github.com/wcwishson/NTFS-Access-for-macOS/releases/latest/download/NTFSAccess-installer.pkg) · Ajoute le tableau de bord, la barre des menus, les informations du disque et les mises à jour automatiques.

Les deux éditions nécessitent [macFUSE](https://macfuse.github.io/) et incluent le formatage dans Utilitaire de disque et les commandes du Terminal. Passer à Light supprime l’app de gestion et son ouverture à la connexion.

Vous utilisez un disque Mac sous Windows ? Essayez [APFS Access for Windows](https://github.com/wcwishson/APFS-Access-For-Windows).

## Premiers pas

1. Sauvegardez les fichiers importants. Avant une mise à jour, attendez la fin des copies et éjectez vos disques NTFS.
2. Installez [macFUSE](https://macfuse.github.io/) si nécessaire. Suivez les demandes d’autorisation de macOS et redémarrez si le système vous le demande.
3. Autorisez le paquet choisi avec un compte administrateur. Avec Light, après l’étape 4, branchez le disque et utilisez le Finder.
4. Activez **NTFS Access** dans **Réglages Système > Confidentialité et sécurité > Accès complet au disque**. Vérifiez ce réglage après chaque mise à jour.
5. **Full** · Branchez le disque et cliquez sur l’icône NTFS Access dans la barre des menus. La barre latérale peut afficher **Analyse en cours** puis **Montage…**. Laissez le disque branché.
6. **Full** · Sélectionnez le volume sous le nom du disque. Quand **Lecture et écriture** apparaît en vert, cliquez sur **Ouvrir**. Le volume figure aussi dans **Emplacements** dans le Finder.

L’app est signée localement. Le paquet d’installation est sans signature ni notarisation Apple. macOS peut bloquer l’installation ou demander votre accord. Utilisez la page officielle du projet et vérifiez la somme SHA-256.

## Se repérer dans la fenêtre

Sur l’illustration, **Portable SSD** contient deux volumes. Vous pouvez travailler sur **Projects** et monter **Archive** séparément.

- **Disque** · Consultez la table de partition, la version USB et la vitesse de connexion. Selon le boîtier, l’état SMART, la température, la durée de vie restante et les volumes de données transférées sont aussi disponibles.
- **Volume** · Vérifiez l’espace libre, le format, l’unité d’allocation et le point de montage. Le vert indique que vous pouvez écrire. Le jaune signale une lecture seule ou un avertissement. En rouge, suivez le message. Le gris peut indiquer une analyse en cours ou un volume éjecté.
- **Barre d’outils** · Cliquez sur **Actualiser** (⌘R). Utilisez **⌃⌘S** pour afficher ou masquer la barre latérale. À partir de macOS 14, le bouton **Barre latérale** reste en haut à gauche.

### Langue et apparence

L’app suit macOS par défaut. Dans **Réglages > Langue**, choisissez l’anglais, l’arabe, le chinois, le français, le russe ou l’espagnol. Les noms des fichiers restent inchangés. Réglez aussi l’apparence, les conseils, l’ouverture à la connexion et le démarrage en mode réduit.

## Au quotidien

- Organisez vos fichiers et renommez un volume accessible en écriture dans le Finder. Un clic droit sur l’icône de la barre des menus donne accès aux commandes rapides. Quitter l’app laisse les volumes montés.
- Sélectionnez le disque pour voir ses partitions dans leur ordre physique. Dépliez une partition APFS dans la barre latérale pour voir ses volumes. macOS gère les volumes marqués **Non géré**.
- **Éjecter le volume** et **Monter le volume** concernent uniquement le volume NTFS sélectionné. Un volume éjecté dans le Finder reste démonté après une actualisation.
- **Tout monter** monte les volumes NTFS, APFS, exFAT, FAT et HFS+ disponibles. Si un pilote indique à macOS qu’un volume ext2, ext3, ext4 ou Btrfs peut être monté, l’app demande un accès en lecture seule. Les volumes verrouillés ou incompatibles restent visibles et démontés. Utilisez Utilitaire de disque pour déverrouiller les volumes chiffrés.
- **Tout éjecter** concerne le disque entier, y compris les volumes non gérés. Avant de le débrancher, attendez la fin des copies, fermez les fichiers et vérifiez que tous les volumes ont disparu du Finder.
- **Démonté** concerne un seul volume. Si le message **Disque non éjecté** apparaît, laissez le disque branché. Fermez les fichiers ouverts sur tous les volumes, y compris APFS, puis réessayez **Tout éjecter**.
- Pour préparer un disque vide, ouvrez **Utilitaire de disque**, vérifiez le nom et la capacité, puis choisissez **Effacer** et **Windows NT File System (NTFS Access)**. **L’effacement supprime toutes les données de la cible.** Cette version ne réduit pas les partitions NTFS. La ligne de commande permet uniquement de prévisualiser le partitionnement.

## Mises à jour et confidentialité

**Vous utilisez la version 1.0.4 ou 1.0.5 ?** Dans **Réglages**, cliquez sur **Rechercher des mises à jour**, puis sur **Voir la version**. Téléchargez une dernière fois `NTFSAccess-installer.pkg` (Full) / `NTFSAccess-Light-installer.pkg` (Light) sur GitHub. Terminez les transferts et éjectez les volumes NTFS avant de lancer le programme.

Full recherche les mises à jour chaque semaine. Une mise à jour de l’interface seule permet de relancer l’app sans éjecter les disques ni saisir de mot de passe administrateur. Pour le moteur, terminez les transferts, éjectez les volumes NTFS et autorisez l’installation. Pour Light, téléchargez manuellement le programme d’installation Light.

Aucune information sur vos disques, aucun nom de fichier ni journal ne sont transmis. Désactivez **Télécharger les mises à jour automatiquement** pour rester hors ligne.

## Dépannage

- **Disque absent du Finder ?** Vérifiez **Finder > Réglages > Barre latérale > Disques externes** ou cliquez sur **Ouvrir**.
- **Lecture seule ?** Lisez le message et utilisez **Corriger** si l’option apparaît. Si Windows a laissé le disque en veille prolongée ou doit le vérifier, réglez le problème sous Windows et éjectez le disque correctement.
- **Disque occupé ?** Laissez-le branché. Fermez les fichiers et attendez la fin des transferts avant de réessayer.
- **Fichiers anciens ?** Les noms sont sensibles à la casse. Pour certains anciens fichiers Mac contenant une très petite fourche de ressources, créez une archive ZIP sur le Mac avant la copie.
- **Besoin d’aide ?** Consultez **Réglages > Rapport de problème** avant de copier le résumé dans [GitHub Issues](https://github.com/wcwishson/NTFS-Access-for-macOS/issues). Le rapport omet les noms de disques et les chemins. Les demandes sont publiques, évitez toute donnée personnelle.

Si l’app vous aide, [ajoutez une étoile sur GitHub](https://github.com/wcwishson/NTFS-Access-for-macOS).

---

## Ligne de commande et développement

`ntfsaccessctl dashboard --json` indique les actions disponibles. Le [guide en anglais](../command-line.md) couvre les scripts, les agents, la compilation et la désinstallation.
