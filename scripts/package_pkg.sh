#!/bin/bash
set -euo pipefail

readonly TRUSTED_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
export PATH="$TRUSTED_PATH"
export LC_ALL=C
export LANG=C
unset BASH_ENV ENV CDPATH GLOBIGNORE PERL5OPT PERL5LIB PERLLIB RUBYOPT RUBYLIB
unset DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH DYLD_FRAMEWORK_PATH
unset DYLD_FALLBACK_LIBRARY_PATH DYLD_FALLBACK_FRAMEWORK_PATH LD_LIBRARY_PATH

ROOT_DIR="$(cd "$(/usr/bin/dirname "$0")/.." && /bin/pwd -P)"
cd "$ROOT_DIR"
export COPYFILE_DISABLE=1

strip_metadata() {
  local target_path="$1"
  /usr/bin/find "$target_path" -exec /usr/bin/xattr -d com.apple.provenance {} + >/dev/null 2>&1 || true
  /usr/bin/xattr -cr "$target_path" 2>/dev/null || true
}

/bin/bash ./scripts/package_app.sh

DIST_DIR="$ROOT_DIR/dist"
PKGROOT="$DIST_DIR/pkgroot"
COMPONENT_PKG="$DIST_DIR/ntfsaccess-component.pkg"
FINAL_PKG="$DIST_DIR/NTFSAccess-installer.pkg"
COMPONENT_PLIST="$ROOT_DIR/Packaging/component-properties.plist"

cleanup_path() {
  local path="$1"
  /bin/rm -rf "$path" 2>/dev/null || true
}

cleanup_path "$PKGROOT"
cleanup_path "$COMPONENT_PKG"
cleanup_path "$FINAL_PKG"
cleanup_path "$DIST_DIR/NTFSAccess-update.json"
cleanup_path "$DIST_DIR/NTFSAccess-dashboard.zip"
cleanup_path "$DIST_DIR/NTFSAccess-dashboard.json"
cleanup_path "$DIST_DIR/NTFSAccess-Light-installer.pkg"
cleanup_path "$DIST_DIR/component-expanded"
cleanup_path "$DIST_DIR/final-expanded"
cleanup_path "$DIST_DIR/installer-expanded"

/bin/mkdir -p "$PKGROOT/Applications" \
         "$PKGROOT/Library/Application Support/NTFSAccess" \
         "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources" \
         "$PKGROOT/Library/LaunchDaemons" \
         "$PKGROOT/Library/LaunchAgents" \
         "$PKGROOT/Library/NTFSAccess" \
         "$PKGROOT/usr/local/bin"

/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/NTFS Access.app" "$PKGROOT/Applications/NTFS Access.app"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/PrivilegedRuntime" "$PKGROOT/Library/NTFSAccess/PrivilegedRuntime"
/usr/bin/install -m 755 "$ROOT_DIR/Packaging/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess" "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess"
/usr/bin/install -m 755 "$DIST_DIR/PrivilegedRuntime/Contents/MacOS/ntfsaccessctl" "$PKGROOT/usr/local/bin/ntfsaccessctl"
/usr/bin/install -m 755 "$DIST_DIR/PrivilegedRuntime/Contents/MacOS/newfs_ntfsaccess" "$PKGROOT/usr/local/bin/newfs_ntfsaccess"
/usr/bin/install -m 755 "$ROOT_DIR/Packaging/Scripts/uninstall.sh" "$PKGROOT/Library/Application Support/NTFSAccess/uninstall.sh"
/usr/bin/install -m 644 "$ROOT_DIR/Packaging/LaunchDaemons/com.ntfsaccess.mountd.plist" "$PKGROOT/Library/LaunchDaemons/com.ntfsaccess.mountd.plist"
/usr/bin/install -m 644 "$ROOT_DIR/Packaging/LaunchAgents/com.ntfsaccess.menu.plist" "$PKGROOT/Library/LaunchAgents/com.ntfsaccess.menu.plist"
/usr/bin/install -m 644 "$ROOT_DIR/Packaging/Filesystems/ntfsaccess.fs/Contents/Info.plist" "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Info.plist"
/usr/bin/install -m 755 "$ROOT_DIR/Packaging/Filesystems/ntfsaccess.fs/Contents/Resources/ntfsaccess.util" "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/ntfsaccess.util"
/usr/bin/install -m 755 "$DIST_DIR/PrivilegedRuntime/Contents/MacOS/newfs_ntfsaccess" "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/newfs_ntfsaccess"

/bin/mkdir -p "$PKGROOT/Library/NTFSAccess/toolchain/bin" \
         "$PKGROOT/Library/NTFSAccess/toolchain/sbin" \
         "$PKGROOT/Library/NTFSAccess/toolchain/lib" \
         "$PKGROOT/Library/NTFSAccess/toolchain/share/licenses/macfuse"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/bin/ntfs-3g" "$PKGROOT/Library/NTFSAccess/toolchain/bin/ntfs-3g"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/bin/ntfs-3g.probe" "$PKGROOT/Library/NTFSAccess/toolchain/bin/ntfs-3g.probe"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/bin/ntfsfix" "$PKGROOT/Library/NTFSAccess/toolchain/bin/ntfsfix"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/sbin/mkntfs" "$PKGROOT/Library/NTFSAccess/toolchain/sbin/mkntfs"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/sbin/ntfslabel" "$PKGROOT/Library/NTFSAccess/toolchain/sbin/ntfslabel"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/lib/libntfs-3g.89.dylib" "$PKGROOT/Library/NTFSAccess/toolchain/lib/libntfs-3g.89.dylib"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/lib/libfuse.2.dylib" "$PKGROOT/Library/NTFSAccess/toolchain/lib/libfuse.2.dylib"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/share/licenses/macfuse/License.rtf" "$PKGROOT/Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf"
/usr/bin/ditto --noextattr --noqtn "$DIST_DIR/toolchain/.ntfsaccess-managed-toolchain" "$PKGROOT/Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain"

/bin/chmod 755 "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess"
/bin/chmod 755 "$PKGROOT/usr/local/bin/ntfsaccessctl"
/bin/chmod 755 "$PKGROOT/usr/local/bin/newfs_ntfsaccess"
/bin/chmod 755 "$PKGROOT/Library/Application Support/NTFSAccess/uninstall.sh"
/bin/chmod 755 "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess"
/bin/chmod 755 "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/ntfsaccess.util"
/bin/chmod 755 "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/newfs_ntfsaccess"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/bin/ntfs-3g"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/bin/ntfs-3g.probe"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/bin/ntfsfix"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/sbin/mkntfs"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/sbin/ntfslabel"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/lib/libntfs-3g.89.dylib"
/bin/chmod 755 "$PKGROOT/Library/NTFSAccess/toolchain/lib/libfuse.2.dylib"
/bin/chmod 644 "$PKGROOT/Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf"
/bin/chmod 644 "$PKGROOT/Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain"
/bin/chmod 644 "$PKGROOT/Library/LaunchDaemons/com.ntfsaccess.mountd.plist"
/bin/chmod 644 "$PKGROOT/Library/LaunchAgents/com.ntfsaccess.menu.plist"
/bin/chmod 644 "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Info.plist"

/usr/bin/find "$PKGROOT" \( -name '._*' -o -name '.DS_Store' \) -delete
strip_metadata "$PKGROOT"

for mode_path in \
  "$PKGROOT/Library/NTFSAccess/toolchain/lib/libfuse.2.dylib:755" \
  "$PKGROOT/Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf:644" \
  "$PKGROOT/Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain:644"; do
  path="${mode_path%:*}"
  expected_mode="${mode_path##*:}"
  actual_mode="$(/usr/bin/stat -f '%Lp' "$path")"
  [[ "$actual_mode" == "$expected_mode" ]] || {
    echo "Unexpected package payload mode: $path ($actual_mode, expected $expected_mode)" >&2
    exit 1
  }
done

/usr/bin/cmp -s \
  "$DIST_DIR/toolchain/lib/libfuse.2.dylib" \
  "$PKGROOT/Library/NTFSAccess/toolchain/lib/libfuse.2.dylib" || {
  echo "Component payload changed the authenticated libfuse bytes." >&2
  exit 1
}
/usr/bin/cmp -s \
  "$DIST_DIR/toolchain/.ntfsaccess-managed-toolchain" \
  "$PKGROOT/Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain" || {
  echo "Component payload changed the toolchain provenance marker bytes." >&2
  exit 1
}
/usr/bin/cmp -s \
  "$DIST_DIR/toolchain/share/licenses/macfuse/License.rtf" \
  "$PKGROOT/Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf" || {
  echo "Component payload changed the macFUSE license bytes." >&2
  exit 1
}
/usr/bin/cmp -s \
  "$DIST_DIR/PrivilegedRuntime/Contents/MacOS/ntfsaccessctl" \
  "$PKGROOT/usr/local/bin/ntfsaccessctl" || {
  echo "Component payload changed the authenticated ntfsaccessctl bytes." >&2
  exit 1
}
/usr/bin/cmp -s \
  "$DIST_DIR/PrivilegedRuntime/Contents/MacOS/newfs_ntfsaccess" \
  "$PKGROOT/usr/local/bin/newfs_ntfsaccess" || {
  echo "Component payload changed the authenticated newfs_ntfsaccess bytes." >&2
  exit 1
}
/usr/bin/cmp -s \
  "$DIST_DIR/PrivilegedRuntime/Contents/MacOS/newfs_ntfsaccess" \
  "$PKGROOT/Library/Filesystems/ntfsaccess.fs/Contents/Resources/newfs_ntfsaccess" || {
  echo "Filesystem payload changed the authenticated newfs_ntfsaccess bytes." >&2
  exit 1
}

/bin/bash -c '
  set -euo pipefail
  source "$1/scripts/package_app.sh"
  TOOLCHAIN_DIR="$2"
  TOOLCHAIN_BIN_DIR="$TOOLCHAIN_DIR/bin"
  TOOLCHAIN_LIB_DIR="$TOOLCHAIN_DIR/lib"
  MANAGED_TOOLCHAIN_ROOT="$TOOLCHAIN_DIR"
  SOURCE_TOOLCHAIN_IS_EXPLICIT=1
  validate_managed_toolchain_marker
  validate_generation_aware_lowlevel_toolchain
  for relative_path in \
    bin/ntfs-3g \
    bin/ntfs-3g.probe \
    bin/ntfsfix \
    sbin/mkntfs \
    sbin/ntfslabel \
    lib/libntfs-3g.89.dylib \
    lib/libfuse.2.dylib; do
    validate_packaged_toolchain_artifact "$TOOLCHAIN_DIR/$relative_path" "$relative_path"
  done
' /bin/bash "$ROOT_DIR" "$PKGROOT/Library/NTFSAccess/toolchain"

version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$DIST_DIR/NTFS Access.app/Contents/Info.plist")"
package_edition() {
  local distribution="$1"
  /usr/bin/pkgbuild \
    --root "$PKGROOT" \
    --component-plist "$COMPONENT_PLIST" \
    --scripts "$ROOT_DIR/Packaging/Scripts" \
    --identifier "com.ntfsaccess.pkg.component" \
    --version "$version" \
    --ownership recommended \
    --filter '\.DS_Store$' \
    --filter '(^|/)\._' \
    "$COMPONENT_PKG"

  component_payload="$(/usr/sbin/pkgutil --payload-files "$COMPONENT_PKG")"
  for required_entry in \
    './Library/NTFSAccess/toolchain/lib/libfuse.2.dylib' \
    './Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf' \
    './Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain'; do
    if ! /usr/bin/printf '%s\n' "$component_payload" | /usr/bin/awk -v expected="$required_entry" '$0 == expected { found = 1 } END { exit(found ? 0 : 1) }'; then
      echo "Component package is missing required payload entry: $required_entry" >&2
      exit 1
    fi
  done

  /usr/bin/productbuild \
    --distribution "$distribution" \
    --package-path "$DIST_DIR" \
    "$FINAL_PKG"

  echo "Created installer: $FINAL_PKG"

}

# Keep the original asset name and receipt for existing Full installations.
distribution_full="$DIST_DIR/distribution-full.xml"
/usr/bin/sed "s/version=\"1\\.0\\.6\"/version=\"$version\"/" Packaging/distribution.xml > "$distribution_full"
package_edition "$distribution_full"
(
  PKGROOT="$DIST_DIR/pkgroot-light"
  cleanup_path "$PKGROOT"
  /usr/bin/ditto --noextattr --noqtn "$DIST_DIR/pkgroot" "$PKGROOT"
  /bin/rm -rf "$PKGROOT/Applications" "$PKGROOT/Library/LaunchAgents"
  runtime="$PKGROOT/Library/NTFSAccess/PrivilegedRuntime"
  /usr/bin/plutil -remove NTFSAccessDashboardHash "$runtime/Contents/Info.plist"
  /usr/bin/plutil -replace NTFSAccessEdition -string Light "$runtime/Contents/Info.plist"
  /bin/bash -c 'source "$1/scripts/package_app.sh"; resolve_codesign_identity; codesign_hardened_file "$2"' bash "$ROOT_DIR" "$runtime"
  /usr/bin/codesign --verify --deep --strict "$runtime"
  COMPONENT_PLIST="$DIST_DIR/light-components.plist"
  /usr/bin/plutil -remove 1 -o "$COMPONENT_PLIST" Packaging/component-properties.plist
  COMPONENT_PKG="$DIST_DIR/ntfsaccess-light-component.pkg"
  FINAL_PKG="$DIST_DIR/NTFSAccess-Light-installer.pkg"
  /usr/bin/sed -e 's/NTFS Access</NTFS Access Light</g' -e 's/ntfsaccess-component.pkg/ntfsaccess-light-component.pkg/g' \
    "$distribution_full" > "$DIST_DIR/distribution-light.xml"
  package_edition "$DIST_DIR/distribution-light.xml"
)

# Opt in only on the release Mac. Ordinary builds never touch the signing key.
if [[ "${NTFSACCESS_SIGN_UPDATE:-0}" == 1 ]]; then
  version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$DIST_DIR/NTFS Access.app/Contents/Info.plist")"
  /usr/bin/swift "$ROOT_DIR/scripts/sign_update.swift" "$version" "$FINAL_PKG"
fi
