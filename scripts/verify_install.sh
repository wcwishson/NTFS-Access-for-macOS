#!/bin/bash
set -euo pipefail

PATH="/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE_PATH="$ROOT_DIR/dist/NTFSAccess-installer.pkg"
COMPONENT_PACKAGE_PATH="$ROOT_DIR/dist/ntfsaccess-component.pkg"
EDITION=Full
DO_INSTALL=0
DO_STAGED_INSTALL=0
DO_HOST_READINESS=0
UNINSTALL_AFTER=0
KEEP_STAGED_VOLUME=0
ALLOW_LIMITED_INSTALL=0
STAGED_DMG=""
STAGED_MOUNT=""
STAGED_DEVICE=""
DEFAULT_TOOLCHAIN_ROOT="/Library/NTFSAccess/toolchain"
MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=14
NTFSAccessToolchainProfile=generation-aware-lowlevel-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
NTFSPinnedDevicePatchSHA256=3180c05dfe954d6280d8ac7a30bb1dfe498dff08549175550a50983cc03c1c83
NTFSDESTDIRInstallPatchSHA256=594f8942340b5f9c617d71296427b1d18c6925571e8631ee469098d8b8fe9abd
NTFSLowLevelPatchSHA256=8f1ba9c3a29589ab0631233980b51f7bfbec18b9528405393cf903490e7ca4f3
NTFSLibraryCorrectnessPatchSHA256=ed14c92be67434a89d1888b87df0609363a2f47c837a41f3458a7f05fc72fd26
NTFSXattrFallbackPatchSHA256=7d44951ed68ba8ddb13a6de0ce48cba53b18c634066a2d9403b24d1d983b6d83
NTFSLookupErrorPatchSHA256=7b714215d545294e352509f6529e82d0a758d758b2a0ce5ed01ca0bd5e6ab514
NTFSDirectorySyncPatchSHA256=09c0b10bc3ea294805409576d1c5fa84dc2b57e2b34c253e9ef73aeb66aed51d
NTFSCreationTimePatchSHA256=5f37461f351d0c06d90057614a49bad7e0c68307a94b34f6b438bc66877a10f3
NTFSWriteErrorPatchSHA256=1135c6579fedd65b60632e5f07308574d9f1494706f0e985f3f4984be1707ece
NTFSUnicodeLookupPatchSHA256=8de523d267cd747627d88f4da21ada499225636ddae4dbe957ff7d93f2aac730
NTFSWritebackPatchSHA256=e1a85b890746fe3a84431e75b797c394fbed74e1d05268587db8b4ed978a4220
NTFSDeviceSyncErrorPatchSHA256=6b0ac441a6552d88899dd3d29a11177882aa1bf5a23e7fe35caf499f7631fb9c
NTFSVolumeRenamePatchSHA256=bfaf784f26efbef97d739c4eac895565d0b6aa19892b67fb4a14034cb693f787
NTFSFrontend=lowlevel-generation-aware
NTFSLowLevelAdaptiveMtimeMode=2
NTFSRuntimePrefix=/Library/NTFSAccess/toolchain
MacFUSEHeaderRef=5c08befc7090bbe7f7c666dc2941aaba9e8537de
MacFUSEHeaderSourceSHA256=ed4e172fedca0116113898ca484ba18e74970f48fa43a0a9129e9726a766c1d4
MacFUSEVendorTeamID=3T5GSNBU6W
MacFUSEVendorLibrarySHA256=1aa7efa1c13265baead0d7e83591742af0bccf210fa0a6de364e28163a0dba15
MacFUSEVendorUnsignedSHA256=4789c225a5be5fcdf25062a8120d145ce9ed62910391197c01094d9604f52a1a
MacFUSECompatibilityVersion=12.0.0
MacFUSECurrentVersion=12.9.0
MacOSMinimumVersion=13.0
MacFUSEArchitectures=x86_64,arm64'
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
LEGACY_LIVE_TEST_SCRIPT_NAMES=(
  live_multi_device_admin_batch.sh
  live_ntfs_downloads_copy_probe.sh
  live_ntfs_filename_matrix.sh
  live_ntfs_filesystem_soak.sh
  live_ntfs_finder_metadata_probe.sh
  live_ntfs_finder_workflow_probe.sh
  live_ntfs_format_matrix_probe.sh
  live_ntfs_full_validation.sh
  live_ntfs_guided_sleep_wake.sh
  live_ntfs_guided_unplug_replug.sh
  live_ntfs_metadata_package_matrix.sh
  live_ntfs_multi_volume_flow.sh
  live_ntfs_overnight_stress.sh
  live_ntfs_performance_probe.sh
  live_ntfs_remount_churn.sh
  live_ntfs_special_feature_probe.sh
  run_live_apfs_restore_guard.sh
  run_live_deadline_guarded_stress.sh
  run_live_multi_device_admin_batch.sh
  run_live_two_physical_admin_setup.sh
  run_live_two_physical_user_stress.sh
  run_live_user_validation_batch.sh
)

usage() {
  cat <<'EOF'
usage: ./scripts/verify_install.sh [--light] [--host-readiness] [--staged-install] [--install] [--allow-limited-install] [--uninstall-after] [--keep-staged-volume]

Default mode performs dry-run package verification only.
Use --host-readiness to report whether the current machine can perform live host verification.
Use --staged-install to check payload layout and alternate-root script behavior on a temporary mounted volume without mutating the host.
This does not exercise Full Disk Access, launchd service transitions, macFUSE, NTFS mounts, or live upgrade recovery.
It replays the expanded component payload plus its install scripts because Apple `installer` itself requires root even for alternate volumes.
Use --install to perform a real system install; requires root.
Use --allow-limited-install with --install to perform a manual root-side replay of the packaged payload and scripts so host install verification can proceed without macFUSE/ntfs-3g/mkntfs/ntfsfix.
Use --uninstall-after with --install to remove the package after verification.
Use --keep-staged-volume with --staged-install to retain the temporary disk image for inspection on failure.
EOF
}

cleanup() {
  local mounted=0

  if [[ -n "$STAGED_DEVICE" ]]; then
    hdiutil detach "$STAGED_DEVICE" >/dev/null 2>&1 || true
    if [[ -n "$STAGED_MOUNT" ]] && mount | grep -Fq " on $STAGED_MOUNT "; then
      hdiutil detach -force "$STAGED_DEVICE" >/dev/null 2>&1 || true
    fi
  elif [[ -n "$STAGED_MOUNT" ]]; then
    hdiutil detach "$STAGED_MOUNT" >/dev/null 2>&1 || true
  fi

  if [[ -n "$STAGED_MOUNT" ]]; then
    for _ in {1..15}; do
      if mount | grep -Fq " on $STAGED_MOUNT "; then
        mounted=1
        sleep 1
      else
        mounted=0
        break
      fi
    done
  fi

  if [[ "$KEEP_STAGED_VOLUME" -eq 0 ]]; then
    if [[ "$mounted" -eq 0 && -n "$STAGED_MOUNT" ]]; then
      rm -rf "$STAGED_MOUNT"
    fi
    if [[ "$mounted" -eq 0 && -n "$STAGED_DMG" ]]; then
      rm -f "$STAGED_DMG"
    fi
    if [[ "$mounted" -eq 1 ]]; then
      echo "Unable to detach staged verification volume; preserving it for inspection: $STAGED_MOUNT" >&2
    fi
  fi

  return 0
}

trap cleanup EXIT

cleanup_workspace_bundle_conflicts() {
  local expanded_root=""
  for expanded_root in \
    "$ROOT_DIR/dist/component-expanded" \
    "$ROOT_DIR/dist/final-expanded" \
    "$ROOT_DIR/dist/installer-expanded"; do
    if [[ -d "$expanded_root" ]]; then
      if [[ -x "$LSREGISTER" && -d "$expanded_root/Payload/Applications/NTFS Access.app" ]]; then
        "$LSREGISTER" -u "$expanded_root/Payload/Applications/NTFS Access.app" >/dev/null 2>&1 || true
      fi
      rm -rf "$expanded_root"
    fi
  done
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --light)
      EDITION=Light
      PACKAGE_PATH="$ROOT_DIR/dist/NTFSAccess-Light-installer.pkg"
      COMPONENT_PACKAGE_PATH="$ROOT_DIR/dist/ntfsaccess-light-component.pkg"
      ;;
    --host-readiness)
      DO_HOST_READINESS=1
      ;;
    --staged-install)
      DO_STAGED_INSTALL=1
      ;;
    --install)
      DO_INSTALL=1
      ;;
    --allow-limited-install)
      ALLOW_LIMITED_INSTALL=1
      ;;
    --uninstall-after)
      UNINSTALL_AFTER=1
      ;;
    --keep-staged-volume)
      KEEP_STAGED_VOLUME=1
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
  shift
done

if [[ "$DO_INSTALL" -eq 1 && "$DO_STAGED_INSTALL" -eq 1 ]]; then
  echo "--install and --staged-install are mutually exclusive." >&2
  exit 64
fi

if [[ "$ALLOW_LIMITED_INSTALL" -eq 1 && "$DO_INSTALL" -eq 0 ]]; then
  echo "--allow-limited-install requires --install." >&2
  exit 64
fi

require_payload_entry() {
  local payload="$1"
  local entry="$2"
  if ! grep -Fqx "$entry" <<<"$payload"; then
    echo "Missing payload entry: $entry" >&2
    exit 1
  fi
}

require_payload_excluded() {
  local payload="$1"
  local entry="$2"
  if grep -Fq -- "$entry" <<<"$payload"; then
    echo "Unexpected production payload entry: $entry" >&2
    exit 1
  fi
}

join_target_path() {
  local target_root="$1"
  local path="$2"
  if [[ "$target_root" == "/" ]]; then
    printf '%s\n' "$path"
  else
    printf '%s%s\n' "${target_root%/}" "$path"
  fi
}

require_installed_path() {
  local target_root="$1"
  local path="$2"
  local full_path
  full_path="$(join_target_path "$target_root" "$path")"
  if [[ ! -e "$full_path" ]]; then
    echo "Installed path missing: $full_path" >&2
    exit 1
  fi
}

require_removed_path() {
  local target_root="$1"
  local path="$2"
  local full_path
  full_path="$(join_target_path "$target_root" "$path")"
  if [[ -e "$full_path" || -L "$full_path" ]]; then
    echo "Installed path still present after uninstall: $full_path" >&2
    exit 1
  fi
}

verify_upgrade_bundles() {
  # A clean payload verifies even if PackageKit would merge the old tools
  # into the new dashboard. Each upgrade ID must identify exactly one tree.
  local info="$1" id path
  for id in com.ntfsaccess.mountd com.ntfsaccess.menu; do
    if [[ "$id" == com.ntfsaccess.mountd ]]; then
      path="./Library/NTFSAccess/PrivilegedRuntime"
    elif [[ "$EDITION" == Full ]]; then
      path="./Applications/NTFS Access.app"
    else
      continue
    fi
    [[ "$(/usr/bin/xmllint --xpath "count(/pkg-info/bundle[@id='$id']) = 1 and
      count(/pkg-info/bundle[@id='$id' and @path='$path']) = 1 and
      count(/pkg-info/upgrade-bundle/bundle[@id='$id']) = 1" "$info")" == true ]] || {
      echo "Missing or ambiguous upgrade bundle: $path" >&2
      return 1
    }
  done
}

verify_expanded_payload() {
  local expanded_parent
  local expanded_dir
  expanded_parent="$(mktemp -d /private/tmp/ntfsaccess-expand-parent.XXXXXX)"
  expanded_dir="$expanded_parent/component"
  pkgutil --expand-full "$COMPONENT_PACKAGE_PATH" "$expanded_dir" >/dev/null
  if find "$expanded_dir/Payload" -name '._*' -print -quit | grep -q .; then
    echo "Expanded payload contains AppleDouble metadata files." >&2
    rm -rf "$expanded_parent"
    exit 1
  fi
  if ! verify_upgrade_bundles "$expanded_dir/PackageInfo" || ! verify_privileged_runtime_identity "$expanded_dir/Payload" || ! verify_installed_generation_aware_lowlevel_toolchain "$expanded_dir/Payload"; then
    rm -rf "$expanded_parent"
    exit 1
  fi
  rm -rf "$expanded_parent"
}

create_staged_volume() {
  local attach_output=""
  STAGED_DMG="$(mktemp -u /private/tmp/ntfsaccess-verify.XXXXXX).dmg"
  STAGED_MOUNT="$(mktemp -d /private/tmp/ntfsaccess-verify-mount.XXXXXX)"
  hdiutil create -size 256m -fs APFS -volname NTFSAccessVerify "$STAGED_DMG" >/dev/null
  attach_output="$(hdiutil attach -mountpoint "$STAGED_MOUNT" -nobrowse -noverify "$STAGED_DMG")"
  STAGED_DEVICE="$(awk 'NR == 1 { first = $1 } END { print first }' <<<"$attach_output")"
  if [[ "$STAGED_DEVICE" != /dev/* ]]; then
    echo "Unable to determine staged disk device from hdiutil output." >&2
    exit 1
  fi
}

verify_installed_paths() {
  local target_root="$1"
  require_installed_path "$target_root" "/Library/Filesystems/ntfsaccess.fs/Contents/Info.plist"
  require_installed_path "$target_root" "/Library/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess"
  require_installed_path "$target_root" "/Library/Filesystems/ntfsaccess.fs/Contents/Resources/newfs_ntfsaccess"
  require_installed_path "$target_root" "/Library/Application Support/NTFSAccess/uninstall.sh"
  if [[ "$EDITION" == Full ]]; then
    require_installed_path "$target_root" "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
    require_installed_path "$target_root" "/Library/LaunchAgents/com.ntfsaccess.menu.plist"
  else
    require_removed_path "$target_root" "/Applications/NTFS Access.app"
    require_removed_path "$target_root" "/Library/LaunchAgents/com.ntfsaccess.menu.plist"
  fi
  require_installed_path "$target_root" "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/bin/ntfs-3g"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/bin/ntfs-3g.probe"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/bin/ntfsfix"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/sbin/mkntfs"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/sbin/ntfslabel"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/lib/libntfs-3g.89.dylib"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/lib/libfuse.2.dylib"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf"
  require_installed_path "$target_root" "/Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain"
  require_installed_path "$target_root" "/usr/local/bin/ntfsaccessctl"
  require_installed_path "$target_root" "/usr/local/bin/newfs_ntfsaccess"
  require_installed_path "$target_root" "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/ntfsaccessctl"
  require_installed_path "$target_root" "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/newfs_ntfsaccess"
  verify_installed_generation_aware_lowlevel_toolchain "$target_root"
}

seed_stale_livejob_support() {
  local target_root="$1"
  local script_name=""
  local support_root
  local stage_root
  local daemon_dir
  local log_dir

  support_root="$(join_target_path "$target_root" "/Library/Application Support/NTFSAccess")"
  stage_root="$(join_target_path "$target_root" "/Users/Shared/NTFSAccessLiveBatch")"
  daemon_dir="$(join_target_path "$target_root" "/Library/LaunchDaemons")"
  log_dir="$(join_target_path "$target_root" "/var/log")"

  mkdir -p "$support_root/live-tests/scripts" "$stage_root/requests" "$stage_root/logs" "$daemon_dir" "$log_dir"
  touch \
    "$support_root/live_job_runner.sh" \
    "$stage_root/requests/live-job.trigger" \
    "$daemon_dir/com.ntfsaccess.livejob.plist" \
    "$log_dir/ntfsaccess-livejob.log"
  for script_name in "${LEGACY_LIVE_TEST_SCRIPT_NAMES[@]}"; do
    touch "$support_root/live-tests/scripts/$script_name"
  done
  printf '%s\n' "preserve-unknown-live-test" > "$support_root/live-tests/scripts/user-owned.sh"
  printf '%s\n' "preserve-shared-live-batch" > "$stage_root/requests/live-job.conf"
}

verify_stale_livejob_support_removed() {
  local target_root="$1"
  local script_name=""
  local support_root
  support_root="$(join_target_path "$target_root" "/Library/Application Support/NTFSAccess")"
  require_removed_path "$target_root" "/Library/Application Support/NTFSAccess/live_job_runner.sh"
  require_removed_path "$target_root" "/Library/LaunchDaemons/com.ntfsaccess.livejob.plist"
  require_removed_path "$target_root" "/var/log/ntfsaccess-livejob.log"
  for script_name in "${LEGACY_LIVE_TEST_SCRIPT_NAMES[@]}"; do
    require_removed_path "$target_root" "/Library/Application Support/NTFSAccess/live-tests/scripts/$script_name"
  done
  if [[ "$(cat "$support_root/live-tests/scripts/user-owned.sh" 2>/dev/null || true)" != "preserve-unknown-live-test" ]]; then
    echo "Install or uninstall removed unknown content from the legacy live-test directory." >&2
    exit 1
  fi
}

verify_stale_livejob_support_present() {
  local target_root="$1"
  local script_name=""
  require_installed_path "$target_root" "/Library/Application Support/NTFSAccess/live_job_runner.sh"
  require_installed_path "$target_root" "/Library/LaunchDaemons/com.ntfsaccess.livejob.plist"
  require_installed_path "$target_root" "/var/log/ntfsaccess-livejob.log"
  for script_name in "${LEGACY_LIVE_TEST_SCRIPT_NAMES[@]}"; do
    require_installed_path "$target_root" "/Library/Application Support/NTFSAccess/live-tests/scripts/$script_name"
  done
  require_installed_path "$target_root" "/Library/Application Support/NTFSAccess/live-tests/scripts/user-owned.sh"
}

verify_shared_live_batch_preserved() {
  local target_root="$1"
  local stage_config
  stage_config="$(join_target_path "$target_root" "/Users/Shared/NTFSAccessLiveBatch/requests/live-job.conf")"
  if [[ "$(cat "$stage_config" 2>/dev/null || true)" != "preserve-shared-live-batch" ]]; then
    echo "Install or uninstall modified the user-owned shared live-test staging directory." >&2
    exit 1
  fi
}

verify_mount_wrapper_routes_through_app() {
  local target_root="$1"
  local wrapper
  wrapper="$(join_target_path "$target_root" "/Library/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess")"
  if ! grep -Fq "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp" "$wrapper"; then
    echo "Filesystem mount wrapper does not delegate through the protected runtime: $wrapper" >&2
    exit 1
  fi
  if ! grep -Fq -- "--mount-helper" "$wrapper"; then
    echo "Filesystem mount wrapper does not pass --mount-helper: $wrapper" >&2
    exit 1
  fi
}

verify_privileged_runtime_identity() {
  local target_root="$1"
  local app_path
  local runtime_path
  app_path="$(join_target_path "$target_root" "/Applications/NTFS Access.app")"
  runtime_path="$(join_target_path "$target_root" "/Library/NTFSAccess/PrivilegedRuntime")"
  /usr/bin/codesign --verify --deep --strict "$runtime_path" || return 1
  local plist="$runtime_path/Contents/Info.plist"
  [[ "$(/usr/bin/plutil -extract NTFSAccessEdition raw -o - "$plist")" == "$EDITION" ]] || return 1
  local tool
  for tool in ntfsaccessctl newfs_ntfsaccess; do
    /usr/bin/cmp -s "$runtime_path/Contents/MacOS/$tool" "$(join_target_path "$target_root" "/usr/local/bin/$tool")" || return 1
  done
  if [[ "$EDITION" == Light ]]; then
    [[ ! -e "$app_path" && ! -e "$(join_target_path "$target_root" "/Library/LaunchAgents/com.ntfsaccess.menu.plist")" ]] || return 1
    ! /usr/bin/plutil -extract NTFSAccessDashboardHash raw -o - "$plist" >/dev/null 2>&1
    return
  fi
  /usr/bin/codesign --verify --deep --strict "$app_path" || return 1
  local actual expected
  actual="$(/usr/bin/codesign -dvvv "$app_path" 2>&1 | /usr/bin/awk -F= '$1=="CDHash" {print $2}' | /usr/bin/xxd -r -p | /usr/bin/base64)"
  expected="$(/usr/bin/plutil -extract NTFSAccessDashboardHash raw -o - "$plist")"
  [[ -n "$expected" && "$expected" == "$actual" ]] || return 1
  [[ "$(/usr/bin/plutil -extract NTFSAccessEngineID raw -o - "$plist")" == "$(/usr/bin/plutil -extract NTFSAccessEngineID raw -o - "$app_path/Contents/Info.plist")" ]] || return 1
  if /usr/bin/cmp -s "$app_path/Contents/MacOS/NTFSMenuApp" "$runtime_path/Contents/MacOS/NTFSMenuApp"; then
    echo "Dashboard and engine must be separate binaries." >&2
    return 1
  fi
  if binary_contains_literal "$app_path/Contents/MacOS/NTFSMenuApp" '/Users/'; then
    echo "Packaged NTFSMenuApp contains a local user build path." >&2
    return 1
  fi
}

binary_contains_literal() {
  local binary="$1"
  local literal="$2"
  /usr/bin/strings "$binary" | /usr/bin/grep -F "$literal" >/dev/null
}

verify_installed_generation_aware_lowlevel_toolchain() {
  local target_root="$1"
  local toolchain_root=""
  local marker_path=""

  toolchain_root="$(join_target_path "$target_root" "/Library/NTFSAccess/toolchain")"
  marker_path="$toolchain_root/.ntfsaccess-managed-toolchain"
  if [[ ! -f "$marker_path" || -L "$marker_path" \
      || "$(/bin/cat "$marker_path" 2>/dev/null || true)" != "$MANAGED_MARKER_CONTENT" ]]; then
    echo "Installed NTFS toolchain provenance marker is missing or invalid: $marker_path" >&2
    return 1
  fi
  if ! binary_contains_literal "$toolchain_root/bin/ntfs-3g" "$DEFAULT_TOOLCHAIN_ROOT/lib/ntfs-3g"; then
    echo "Managed ntfs-3g does not contain the canonical runtime plugin path." >&2
    return 1
  fi
  if ! binary_contains_literal "$toolchain_root/bin/ntfs-3g" 'NTFSAccessLowLevelAdaptiveMtime=existing-open-v1'; then
    echo "Managed ntfs-3g is not the generation-aware low-level frontend." >&2
    return 1
  fi
  if ! binary_contains_literal "$toolchain_root/bin/ntfs-3g" 'NTFSAccessFinder=volume-rename-v1'; then
    echo "Managed ntfs-3g lacks Finder volume renaming." >&2
    return 1
  fi
  if ! binary_contains_literal "$toolchain_root/bin/ntfs-3g" 'NTFSAccessWritebackErrors=close-v1'; then
    echo "Managed ntfs-3g lacks writeback error reporting." >&2
    return 1
  fi
  if ! binary_contains_literal "$toolchain_root/lib/libntfs-3g.89.dylib" 'NTFSAccessDeviceSyncErrors=full-v1'; then
    echo "Managed NTFS library lacks device sync error reporting." >&2
    return 1
  fi
  if binary_contains_literal "$toolchain_root/bin/ntfs-3g" 'attr_timeout=10'; then
    echo "Rejected version-3 attribute cache marker found in installed ntfs-3g." >&2
    return 1
  fi
  if binary_contains_literal "$toolchain_root/bin/ntfs-3g" 'NTFSAccessAdaptiveMtime=existing-open-v1'; then
    echo "Rejected version-3 adaptive mtime marker found in installed ntfs-3g." >&2
    return 1
  fi
  if binary_contains_literal "$toolchain_root/lib/libfuse.2.dylib" 'NTFSAccessLinkAwareAttrTimeout=1'; then
    echo "Rejected link-aware libfuse marker found in installed library." >&2
    return 1
  fi
}

verify_removed_paths() {
  local target_root="$1"
  require_removed_path "$target_root" "/Library/Filesystems/ntfsaccess.fs"
  require_removed_path "$target_root" "/Library/NTFSAccess"
  require_removed_path "$target_root" "/Library/Application Support/NTFSAccess/uninstall.sh"
  require_removed_path "$target_root" "/Library/Application Support/NTFSAccess/live_job_runner.sh"
  require_removed_path "$target_root" "/Applications/NTFS Access.app"
  require_removed_path "$target_root" "/usr/local/bin/ntfsaccessctl"
  require_removed_path "$target_root" "/usr/local/bin/newfs_ntfsaccess"
  require_removed_path "$target_root" "/Library/LaunchDaemons/com.ntfsaccess.mountd.plist"
  require_removed_path "$target_root" "/Library/LaunchDaemons/com.ntfsaccess.livejob.plist"
  require_removed_path "$target_root" "/Library/LaunchAgents/com.ntfsaccess.menu.plist"
}

seed_preserved_support_content() {
  local target_root="$1"
  local support_root
  support_root="$(join_target_path "$target_root" "/Library/Application Support/NTFSAccess")"
  mkdir -p "$support_root/disabled/user-backup"
  printf '%s\n' "preserve" > "$support_root/disabled/user-backup/sentinel.txt"
  printf '%s\n' "preserve" > "$support_root/daemon-settings.plist"
}

verify_preserved_support_content() {
  local target_root="$1"
  local support_root
  support_root="$(join_target_path "$target_root" "/Library/Application Support/NTFSAccess")"
  if [[ "$(cat "$support_root/disabled/user-backup/sentinel.txt" 2>/dev/null || true)" != "preserve" ]]; then
    echo "Uninstall or upgrade removed preserved backup content under Application Support." >&2
    exit 1
  fi
  if [[ "$(cat "$support_root/daemon-settings.plist" 2>/dev/null || true)" != "preserve" ]]; then
    echo "Uninstall or upgrade removed preserved daemon settings under Application Support." >&2
    exit 1
  fi
}

have_tool() {
  local tool_name="$1"
  shift
  local candidate=""

  if [[ -n "${NTFSACCESS_TOOLCHAIN_BIN:-}" && -x "${NTFSACCESS_TOOLCHAIN_BIN%/}/$tool_name" ]]; then
    return 0
  fi

  if [[ -n "${NTFSACCESS_TOOLCHAIN_ROOT:-}" ]]; then
    for candidate in "${NTFSACCESS_TOOLCHAIN_ROOT%/}/bin/$tool_name" "${NTFSACCESS_TOOLCHAIN_ROOT%/}/sbin/$tool_name"; do
      if [[ -x "$candidate" ]]; then
        return 0
      fi
    done
  fi

  for candidate in "$DEFAULT_TOOLCHAIN_ROOT/bin/$tool_name" "$DEFAULT_TOOLCHAIN_ROOT/sbin/$tool_name"; do
    if [[ -x "$candidate" ]]; then
      return 0
    fi
  done

  if command -v "$tool_name" >/dev/null 2>&1; then
    return 0
  fi

  for candidate in "$@"; do
    if [[ -x "$candidate" ]]; then
      return 0
    fi
  done
  return 1
}

print_host_readiness() {
  local have_root=0
  local have_ntfs3g=0
  local have_mkntfs=0
  local have_ntfsfix=0
  local have_macfuse=0
  local existing_personality=0
  local diskutil_available=1
  local diskutil_output=""

  if [[ "$EUID" -eq 0 ]]; then
    have_root=1
  elif sudo -n true >/dev/null 2>&1; then
    have_root=1
  fi

  if have_tool ntfs-3g /opt/homebrew/bin/ntfs-3g /usr/local/bin/ntfs-3g; then
    have_ntfs3g=1
  fi
  if have_tool mkntfs /opt/homebrew/bin/mkntfs /usr/local/bin/mkntfs; then
    have_mkntfs=1
  fi
  if have_tool ntfsfix /opt/homebrew/bin/ntfsfix /usr/local/bin/ntfsfix; then
    have_ntfsfix=1
  fi
  if [[ -x /Library/Filesystems/macfuse.fs/Contents/Resources/mount_macfuse ]] || command -v mount_macfuse >/dev/null 2>&1; then
    have_macfuse=1
  fi
  diskutil_output="$(
    /usr/sbin/diskutil listFilesystems 2>/dev/null || true
  )"
  if [[ -z "$diskutil_output" ]]; then
    diskutil_available=0
  fi
  if grep -Fq "NTFS Access" <<<"$diskutil_output"; then
    existing_personality=1
  fi

  echo "Host readiness:"
  if [[ "$have_root" -eq 1 ]]; then
    echo "- root access: available"
  else
    echo "- root access: unavailable for non-interactive runs"
  fi
  if [[ "$have_ntfs3g" -eq 1 ]]; then
    echo "- ntfs-3g: present"
  else
    echo "- ntfs-3g: missing"
  fi
  if [[ "$have_mkntfs" -eq 1 ]]; then
    echo "- mkntfs: present"
  else
    echo "- mkntfs: missing"
  fi
  if [[ "$have_ntfsfix" -eq 1 ]]; then
    echo "- ntfsfix: present"
  else
    echo "- ntfsfix: missing"
  fi
  if [[ "$have_macfuse" -eq 1 ]]; then
    echo "- macFUSE: present"
  else
    echo "- macFUSE: missing"
  fi
  if [[ "$diskutil_available" -eq 0 ]]; then
    echo "- NTFS Access filesystem personality: unable to check because diskutil/DiskManagement is unavailable in this execution context"
  elif [[ "$existing_personality" -eq 1 ]]; then
    echo "- NTFS Access filesystem personality: already visible in diskutil"
  else
    echo "- NTFS Access filesystem personality: not currently visible in diskutil"
  fi

  if [[ "$have_root" -eq 1 ]]; then
    if [[ "$have_ntfs3g" -eq 1 && "$have_mkntfs" -eq 1 && "$have_ntfsfix" -eq 1 && "$have_macfuse" -eq 1 ]]; then
      echo "Recommended live verification command:"
      echo "  sudo ./scripts/verify_install.sh --install --uninstall-after"
    else
      if [[ "$have_ntfs3g" -eq 0 || "$have_mkntfs" -eq 0 || "$have_ntfsfix" -eq 0 ]]; then
        echo "Recommended managed toolchain bootstrap:"
        echo "  ./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps"
        echo "  sudo ./scripts/bootstrap_ntfs_toolchain.sh"
      fi
      if [[ "$have_macfuse" -eq 0 ]]; then
        echo "Recommended macFUSE install:"
        echo "  brew install --cask macfuse"
      fi
      echo "Recommended live verification command with limited mode:"
      echo "  sudo ./scripts/verify_install.sh --install --allow-limited-install --uninstall-after"
    fi
  else
    echo "Live host verification is blocked until root access is available."
  fi

  return 0
}

run_component_script() {
  local expanded_dir="$1"
  local script_name="$2"
  local target_root="$3"
  local script_path="$expanded_dir/Scripts/$script_name"
  if [[ ! -f "$script_path" || ! -x "$script_path" ]]; then
    echo "Required package script is missing or not executable: $script_path" >&2
    return 1
  fi
  if [[ "$ALLOW_LIMITED_INSTALL" -eq 1 ]]; then
    env ALLOW_LIMITED_INSTALL=1 "$script_path" "$COMPONENT_PACKAGE_PATH" "/" "$target_root"
  else
    "$script_path" "$COMPONENT_PACKAGE_PATH" "/" "$target_root"
  fi
}

perform_component_install_cycle() {
  local target_root="$1"
  local expanded_parent
  local expanded_dir
  expanded_parent="$(mktemp -d /private/tmp/ntfsaccess-staged-component.XXXXXX)"
  expanded_dir="$expanded_parent/component"
  pkgutil --expand-full "$COMPONENT_PACKAGE_PATH" "$expanded_dir" >/dev/null

  if [[ "$target_root" != "/" ]]; then
    seed_preserved_support_content "$target_root"
    seed_stale_livejob_support "$target_root"
  fi
  run_component_script "$expanded_dir" "preinstall" "$target_root"
  if [[ "$target_root" != "/" ]]; then
    verify_stale_livejob_support_present "$target_root"
    verify_shared_live_batch_preserved "$target_root"
    verify_preserved_support_content "$target_root"
  fi
  /usr/bin/ditto "$expanded_dir/Payload" "$target_root"
  if [[ "$target_root" != "/" ]]; then
    seed_stale_livejob_support "$target_root"
  fi
  run_component_script "$expanded_dir" "postinstall" "$target_root"
  if [[ "$target_root" != "/" ]]; then
    verify_stale_livejob_support_removed "$target_root"
    verify_shared_live_batch_preserved "$target_root"
    verify_preserved_support_content "$target_root"
  fi
  verify_installed_paths "$target_root"
  verify_mount_wrapper_routes_through_app "$target_root"
  verify_privileged_runtime_identity "$target_root"

  if [[ "$target_root" != "/" ]]; then
    seed_stale_livejob_support "$target_root"
  fi
  run_component_script "$expanded_dir" "preinstall" "$target_root"
  if [[ "$target_root" != "/" ]]; then
    verify_stale_livejob_support_present "$target_root"
    verify_shared_live_batch_preserved "$target_root"
    verify_preserved_support_content "$target_root"
  fi
  /usr/bin/ditto "$expanded_dir/Payload" "$target_root"
  if [[ "$target_root" != "/" ]]; then
    seed_stale_livejob_support "$target_root"
  fi
  run_component_script "$expanded_dir" "postinstall" "$target_root"
  if [[ "$target_root" != "/" ]]; then
    verify_stale_livejob_support_removed "$target_root"
    verify_shared_live_batch_preserved "$target_root"
    verify_preserved_support_content "$target_root"
  fi
  verify_installed_paths "$target_root"
  verify_mount_wrapper_routes_through_app "$target_root"
  verify_privileged_runtime_identity "$target_root"

  rm -rf "$expanded_parent"
}

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  return 0
fi

if [[ ! -f "$PACKAGE_PATH" ]]; then
  echo "Installer package not found: $PACKAGE_PATH" >&2
  exit 1
fi

if [[ ! -f "$COMPONENT_PACKAGE_PATH" ]]; then
  echo "Component package not found: $COMPONENT_PACKAGE_PATH" >&2
  exit 1
fi

payload="$(pkgutil --payload-files "$COMPONENT_PACKAGE_PATH")"
require_payload_entry "$payload" "./Library/Filesystems/ntfsaccess.fs/Contents/Info.plist"
require_payload_entry "$payload" "./Library/Filesystems/ntfsaccess.fs/Contents/Resources/mount_ntfsaccess"
require_payload_entry "$payload" "./Library/Filesystems/ntfsaccess.fs/Contents/Resources/newfs_ntfsaccess"
require_payload_excluded "$payload" "/Library/Application Support/NTFSAccess/live_job_runner.sh"
require_payload_excluded "$payload" "/Library/Application Support/NTFSAccess/live-tests/"
require_payload_excluded "$payload" "/Library/LaunchDaemons/com.ntfsaccess.livejob.plist"
if [[ "$EDITION" == Full ]]; then
  require_payload_entry "$payload" "./Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
  require_payload_entry "$payload" "./Library/LaunchAgents/com.ntfsaccess.menu.plist"
  require_payload_excluded "$payload" "./Applications/NTFS Access.app/Contents/MacOS/ntfsaccessctl"
  require_payload_excluded "$payload" "./Applications/NTFS Access.app/Contents/MacOS/newfs_ntfsaccess"
  require_payload_excluded "$payload" "./Applications/NTFS Access.app/Contents/Library/NTFSAccess/"
else
  require_payload_excluded "$payload" "./Applications/"
  require_payload_excluded "$payload" "./Library/LaunchAgents/"
fi
require_payload_entry "$payload" "./Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp"
require_payload_entry "$payload" "./Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/ntfsaccessctl"
require_payload_entry "$payload" "./Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/newfs_ntfsaccess"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/bin/ntfs-3g"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/bin/ntfs-3g.probe"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/bin/ntfsfix"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/sbin/mkntfs"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/sbin/ntfslabel"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/lib/libntfs-3g.89.dylib"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/lib/libfuse.2.dylib"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/share/licenses/macfuse/License.rtf"
require_payload_entry "$payload" "./Library/NTFSAccess/toolchain/.ntfsaccess-managed-toolchain"
require_payload_entry "$payload" "./usr/local/bin/ntfsaccessctl"
require_payload_entry "$payload" "./usr/local/bin/newfs_ntfsaccess"
verify_expanded_payload

echo "Package payload contains expected NTFS Access files."

metadata_noise_count="$(grep -Ec '(^|/)\._' <<<"$payload" || true)"
if [[ "$metadata_noise_count" -gt 0 ]]; then
  echo "Note: pkgutil --payload-files reports $metadata_noise_count AppleDouble BOM entries from com.apple.provenance metadata; the expanded payload tree itself is clean."
fi

if [[ "$DO_INSTALL" -eq 0 && "$DO_STAGED_INSTALL" -eq 0 ]]; then
  if [[ "$DO_HOST_READINESS" -eq 1 ]]; then
    print_host_readiness
  fi
  echo "Dry-run verification complete. Use --staged-install for a non-root install cycle or --install as root for live host verification."
  exit 0
fi

if [[ "$DO_STAGED_INSTALL" -eq 1 ]]; then
  cleanup_workspace_bundle_conflicts
  create_staged_volume
  perform_component_install_cycle "$STAGED_MOUNT"
  seed_stale_livejob_support "$STAGED_MOUNT"
  NTFSACCESS_TARGET_ROOT="$STAGED_MOUNT" /bin/bash "$(join_target_path "$STAGED_MOUNT" "/Library/Application Support/NTFSAccess/uninstall.sh")"
  verify_removed_paths "$STAGED_MOUNT"
  verify_stale_livejob_support_removed "$STAGED_MOUNT"
  verify_preserved_support_content "$STAGED_MOUNT"
  verify_shared_live_batch_preserved "$STAGED_MOUNT"
  echo "Staged package-layout and alternate-root lifecycle checks succeeded at $STAGED_MOUNT."
  echo "Full Disk Access, launchd, macFUSE, NTFS mounting, and live runtime recovery were not exercised."
  exit 0
fi

if [[ "$EUID" -ne 0 ]]; then
  echo "--install requires root privileges." >&2
  exit 1
fi

cleanup_workspace_bundle_conflicts

if [[ "$ALLOW_LIMITED_INSTALL" -eq 1 ]]; then
  perform_component_install_cycle "/"
else
  /usr/sbin/installer -pkg "$PACKAGE_PATH" -target /
fi

verify_installed_paths "/"
verify_mount_wrapper_routes_through_app "/"
verify_privileged_runtime_identity "/"

diskutil_filesystems="$(/usr/sbin/diskutil listFilesystems)"
if ! grep -Fq "NTFS Access" <<< "$diskutil_filesystems"; then
  echo "Disk Utility personality registration check failed: NTFS Access not listed." >&2
  exit 1
fi

echo "Live install verification succeeded."

if [[ "$UNINSTALL_AFTER" -eq 1 ]]; then
  /bin/bash "/Library/Application Support/NTFSAccess/uninstall.sh"
  verify_removed_paths "/"
  echo "Uninstall verification completed."
fi
