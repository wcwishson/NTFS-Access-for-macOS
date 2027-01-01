#!/bin/bash
set -Eeuo pipefail

PATH="/usr/bin:/bin:/usr/sbin:/sbin"
export PATH
umask 077

RAW_TARGET_ROOT="${NTFSACCESS_TARGET_ROOT:-/}"
[ -n "$RAW_TARGET_ROOT" ] || RAW_TARGET_ROOT="/"
ACTION="${1:-uninstall}"
case "$ACTION" in
  uninstall | --recover-only) ;;
  *)
    echo "Usage: uninstall.sh [--recover-only]" >&2
    exit 64
    ;;
esac

canonical_target_root() {
  local raw="$1"
  local current="/"
  local component=""
  local canonical=""
  local -a components=()

  [[ "$raw" == /* ]] || {
    echo "Error: alternate install root must be an absolute path: $raw" >&2
    return 1
  }
  case "/${raw#/}/" in
    *"/../"* | *"/./"*)
      echo "Error: alternate install root contains a traversal component: $raw" >&2
      return 1
      ;;
  esac
  while [ "$raw" != "/" ] && [[ "$raw" == */ ]]; do
    raw="${raw%/}"
  done
  if [ "$raw" != "/" ]; then
    IFS='/' read -r -a components <<< "${raw#/}"
    for component in "${components[@]}"; do
      [ -n "$component" ] || continue
      current="${current%/}/$component"
      if [ -L "$current" ]; then
        echo "Error: refusing a symlinked alternate install root ancestor: $current" >&2
        return 1
      fi
      [ -d "$current" ] || {
        echo "Error: alternate install root ancestor is unavailable: $current" >&2
        return 1
      }
    done
  fi
  canonical="$(cd "$raw" && /bin/pwd -P)" || return 1
  [ -n "$canonical" ] && [ -d "$canonical" ] && [ ! -L "$canonical" ] || {
    echo "Error: alternate install root is unavailable or unsafe: $raw" >&2
    return 1
  }
  printf '%s\n' "$canonical"
}

TARGET_ROOT="$(canonical_target_root "$RAW_TARGET_ROOT")"

target_path() {
  local path="$1"
  if [ "$TARGET_ROOT" = "/" ]; then
    printf '%s\n' "$path"
  else
    printf '%s%s\n' "${TARGET_ROOT%/}" "$path"
  fi
}

DAEMON_PLIST="$(target_path "/Library/LaunchDaemons/com.ntfsaccess.mountd.plist")"
LIVEJOB_PLIST="$(target_path "/Library/LaunchDaemons/com.ntfsaccess.livejob.plist")"
AGENT_PLIST="$(target_path "/Library/LaunchAgents/com.ntfsaccess.menu.plist")"
APP_PATH="$(target_path "/Applications/NTFS Access.app")"
APP_SUPPORT="$(target_path "/Library/Application Support/NTFSAccess")"
UNINSTALL_PATH="$APP_SUPPORT/uninstall.sh"
LIVEJOB_RUNNER="$APP_SUPPORT/live_job_runner.sh"
FILESYSTEM_BUNDLE="$(target_path "/Library/Filesystems/ntfsaccess.fs")"
TOOLCHAIN_ROOT="$(target_path "/Library/NTFSAccess")"
NEWFS_PATH="$(target_path "/usr/local/bin/newfs_ntfsaccess")"
CLI_PATH="$(target_path "/usr/local/bin/ntfsaccessctl")"
ROLLBACK_ROOT="$APP_SUPPORT/upgrade-rollback"
UPGRADE_TRANSACTION_ROOT="$APP_SUPPORT/upgrade-transaction"
UPGRADE_TRANSACTION_STATE="$UPGRADE_TRANSACTION_ROOT/state"
UPGRADE_TRANSACTION_VERSION="$UPGRADE_TRANSACTION_ROOT/version"
LEGACY_MOUNTD_PATH="$APP_SUPPORT/mountd"
LIVE_TESTS_ROOT="$APP_SUPPORT/live-tests"
LIVE_TESTS_SCRIPTS_ROOT="$LIVE_TESTS_ROOT/scripts"
LEGACY_LIVE_TEST_SCRIPTS=(
  "$LIVE_TESTS_SCRIPTS_ROOT/live_multi_device_admin_batch.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_downloads_copy_probe.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_filename_matrix.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_filesystem_soak.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_finder_metadata_probe.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_finder_workflow_probe.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_format_matrix_probe.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_full_validation.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_guided_sleep_wake.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_guided_unplug_replug.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_metadata_package_matrix.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_multi_volume_flow.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_overnight_stress.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_performance_probe.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_remount_churn.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/live_ntfs_special_feature_probe.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/run_live_apfs_restore_guard.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/run_live_deadline_guarded_stress.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/run_live_multi_device_admin_batch.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/run_live_two_physical_admin_setup.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/run_live_two_physical_user_stress.sh"
  "$LIVE_TESTS_SCRIPTS_ROOT/run_live_user_validation_batch.sh"
)
NTFS3G_PATHS=(
  "$(target_path "/Library/NTFSAccess/PrivilegedRuntime/Contents/Library/NTFSAccess/toolchain/bin/ntfs-3g")"
  "$APP_SUPPORT/upgrade-rollback/PreviousRuntime/Contents/Library/NTFSAccess/toolchain/bin/ntfs-3g"
  "$(target_path "/Applications/NTFS Access.app/Contents/Library/NTFSAccess/toolchain/bin/ntfs-3g")"
  "$(target_path "/Library/NTFSAccess/toolchain/bin/ntfs-3g")"
)
PROTECTED_DAEMON_EXECUTABLE="$(target_path "/Library/NTFSAccess/PrivilegedRuntime/Contents/MacOS/NTFSMenuApp")"
LEGACY_DAEMON_EXECUTABLE="$(target_path "/Applications/NTFS Access.app/Contents/MacOS/NTFSMenuApp")"
ROLLBACK_DAEMON_EXECUTABLE="$ROLLBACK_ROOT/PreviousRuntime/Contents/MacOS/NTFSMenuApp"
PROTECTED_RUNTIME="$(target_path "/Library/NTFSAccess/PrivilegedRuntime")"
LEGACY_RUNTIME="$(target_path "/Applications/NTFS Access.app")"
ROLLBACK_RUNTIME="$ROLLBACK_ROOT/PreviousRuntime"
ROLLBACK_ORIGINAL_PLIST="$ROLLBACK_ROOT/PreviousDaemonPlist"
DAEMON_EXECUTABLE=""
LIVEJOB_LOG="$(target_path "/var/log/ntfsaccess-livejob.log")"
UNINSTALL_TRANSACTION_ROOT="$APP_SUPPORT/uninstall-transaction"
UNINSTALL_TRANSACTION_STATE="$UNINSTALL_TRANSACTION_ROOT/state"
UNINSTALL_TRANSACTION_VERSION="$UNINSTALL_TRANSACTION_ROOT/version"
UNINSTALL_TRANSACTION_QUARANTINE="$UNINSTALL_TRANSACTION_ROOT/quarantine"
UNINSTALL_QUARANTINE="$UNINSTALL_TRANSACTION_QUARANTINE"
LAUNCHCTL_OUTPUT=""
SERVICE_WAS_DISABLED=0
AGENT_WAS_DISABLED=0
LIVEJOB_WAS_DISABLED=0
UNINSTALL_MANAGED_PATHS=(
  "$DAEMON_PLIST"
  "$LIVEJOB_PLIST"
  "$AGENT_PLIST"
  "$APP_PATH"
  "$FILESYSTEM_BUNDLE"
  "$TOOLCHAIN_ROOT"
  "$NEWFS_PATH"
  "$CLI_PATH"
  "$UNINSTALL_PATH"
  "$LIVEJOB_RUNNER"
  "$LIVEJOB_LOG"
  "$LEGACY_MOUNTD_PATH"
  "$ROLLBACK_ROOT"
  "${LEGACY_LIVE_TEST_SCRIPTS[@]}"
)

path_has_acl() {
  local path="$1"
  local output=""
  local line_count=""

  if ! output="$(/bin/ls -lde "$path" 2>/dev/null)"; then
    return 2
  fi
  if ! line_count="$(/usr/bin/awk 'END { print NR }' <<< "$output")"; then
    return 2
  fi
  [ "$line_count" -gt 1 ] && return 0
  return 1
}

path_has_no_acl() {
  local status=0
  if path_has_acl "$1"; then
    return 1
  else
    status=$?
  fi
  if [ "$status" -eq 2 ]; then
    echo "Error: ACL state cannot be inspected: $1" >&2
  fi
  [ "$status" -eq 1 ]
}

durably_sync_paths() {
  [ "$#" -gt 0 ] || return 0
  [ -x /usr/bin/perl ] || {
    echo "Error: /usr/bin/perl is required to durably record uninstall recovery state." >&2
    return 1
  }
  /usr/bin/perl -MIO::Handle -MFcntl=O_RDONLY -e '
    for my $path (@ARGV) {
      sysopen(my $handle, $path, O_RDONLY) or die "open $path: $!\n";
      $handle->sync or die "fsync $path: $!\n";
    }
  ' "$@"
}

launchctl_service_state() {
  local target="$1"
  local output=""

  if output="$(/bin/launchctl print "$target" 2>&1)"; then
    LAUNCHCTL_OUTPUT="$output"
    return 0
  fi
  LAUNCHCTL_OUTPUT="$output"
  if [[ "$output" == *"Could not find service"* ]] \
      || [[ "$output" == *"No such process"* ]] \
      || [[ "$output" == *"service not found"* ]]; then
    return 1
  fi
  echo "Error: launchd state cannot be inspected for $target: ${output:-unknown launchctl error}" >&2
  return 2
}

launchd_disabled_state() {
  local domain="$1"
  local label="$2"
  local output=""

  if ! output="$(/bin/launchctl print-disabled "$domain" 2>&1)"; then
    echo "Error: launchd disabled state cannot be inspected for $domain/$label: ${output:-unknown launchctl error}" >&2
    return 2
  fi
  if /usr/bin/grep -F '"'$label'" => disabled' <<< "$output" >/dev/null; then
    return 0
  fi
  return 1
}

restore_recorded_disabled_state() {
  local domain="$1"
  local label="$2"
  local disabled="$3"

  case "$disabled" in
    0) /bin/launchctl enable "$domain/$label" ;;
    1) /bin/launchctl disable "$domain/$label" ;;
    *) return 1 ;;
  esac
}

trusted_root_owned_path() {
  local path="$1"
  local current=""
  local owner=""
  local group=""
  local mode=""

  [ -e "$path" ] && [ ! -L "$path" ] || return 1
  owner="$(/usr/bin/stat -f '%u' "$path" 2>/dev/null || true)"
  group="$(/usr/bin/stat -f '%g' "$path" 2>/dev/null || true)"
  mode="$(/usr/bin/stat -f '%Lp' "$path" 2>/dev/null || true)"
  [ "$owner" = "0" ] && [ "$group" = "0" ] && [[ "$mode" =~ ^[0-7]+$ ]] || return 1
  (( (8#$mode & 0022) == 0 )) || return 1
  path_has_no_acl "$path" || return 1

  current="$(/usr/bin/dirname "$path")"
  while [ -n "$current" ] && [ "$current" != "/" ]; do
    [ ! -L "$current" ] && [ -d "$current" ] || return 1
    owner="$(/usr/bin/stat -f '%u' "$current" 2>/dev/null || true)"
    group="$(/usr/bin/stat -f '%g' "$current" 2>/dev/null || true)"
    mode="$(/usr/bin/stat -f '%Lp' "$current" 2>/dev/null || true)"
    [ "$owner" = "0" ] && [[ "$mode" =~ ^[0-7]+$ ]] || return 1
    if (( (8#$mode & 0022) != 0 )); then
      [ "$current" = "/Applications" ] && [ "$group" = "80" ] && [ "$mode" = "775" ] || return 1
    fi
    path_has_no_acl "$current" || return 1
    current="$(/usr/bin/dirname "$current")"
  done
}

trusted_executable() {
  local path="$1"
  [ -x "$path" ] && [ -f "$path" ] || return 1
  trusted_root_owned_path "$path"
}

require_lifecycle_tools() {
  local tool=""
  for tool in \
    /bin/kill \
    /bin/launchctl \
    /bin/chmod \
    /bin/mkdir \
    /bin/mv \
    /bin/ps \
    /bin/rm \
    /bin/rmdir \
    /bin/sleep \
    /sbin/mount \
    /sbin/umount \
    /usr/bin/dirname \
    /usr/bin/open \
    /usr/bin/plutil \
    /usr/bin/stat \
    /usr/sbin/chown \
    /usr/sbin/diskutil; do
    if [ ! -x "$tool" ]; then
      echo "Error: required lifecycle tool is unavailable: $tool" >&2
      return 1
    fi
  done

  if ! launchctl_service_state system; then
    echo "Error: launchd system state cannot be inspected; refusing to quiesce the installed service." >&2
    return 1
  fi
}

PROCESS_IDS=()
PROCESS_COMM=""
PROCESS_COMMAND=""
PROCESS_START_ID=""

snapshot_process_ids() {
  local output=""
  local pid=""
  PROCESS_IDS=()
  if ! output="$(/bin/ps -axo pid=)"; then
    echo "Error: process state cannot be inspected; refusing to manage mount workers." >&2
    return 1
  fi
  while IFS= read -r pid; do
    pid="${pid//[[:space:]]/}"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    PROCESS_IDS+=("$pid")
  done <<< "$output"
}

# Only for stopping/restarting the signed-in user's dashboard. Never use
# this predicate to authenticate or locate a privileged executable.
is_dashboard_process() {
  local pid="$1" actual="$2" factory="$3" uid="" home=""
  [ "$actual" = "$factory" ] && return 0
  local suffix="/Library/Application Support/com.ntfsaccess.menu/Dashboard/NTFS Access.app/Contents/MacOS/NTFSMenuApp"
  [[ "$actual" == *"$suffix" ]] || return 1
  uid="$(/bin/ps -p "$pid" -o uid=)" || return 1
  uid="${uid//[[:space:]]/}"
  [[ "$uid" =~ ^[1-9][0-9]*$ ]] || return 1
  home="$(/usr/bin/perl -T -e 'my @u = getpwuid(shift); print $u[7] if @u' "$uid")" || return 1
  [[ "$home" == /* && "$actual" = "$home$suffix" ]]
}

inspect_process() {
  local pid="$1"
  local start_before=""
  local start_after=""
  PROCESS_COMM=""
  PROCESS_COMMAND=""
  PROCESS_START_ID=""
  if ! start_before="$(/bin/ps -p "$pid" -o lstart= 2>/dev/null)"; then
    if /bin/kill -0 "$pid" 2>/dev/null; then
      echo "Error: process $pid exists but its start identity cannot be inspected." >&2
      return 1
    fi
    return 2
  fi
  if ! PROCESS_COMM="$(/bin/ps -p "$pid" -o comm= 2>/dev/null)"; then
    if /bin/kill -0 "$pid" 2>/dev/null; then
      echo "Error: process $pid exists but its executable cannot be inspected." >&2
      return 1
    fi
    return 2
  fi
  if ! PROCESS_COMMAND="$(/bin/ps -p "$pid" -o command= 2>/dev/null)"; then
    if /bin/kill -0 "$pid" 2>/dev/null; then
      echo "Error: process $pid exists but its arguments cannot be inspected." >&2
      return 1
    fi
    return 2
  fi
  if ! start_after="$(/bin/ps -p "$pid" -o lstart= 2>/dev/null)"; then
    if /bin/kill -0 "$pid" 2>/dev/null; then
      echo "Error: process $pid exists but its start identity cannot be revalidated." >&2
      return 1
    fi
    return 2
  fi
  start_before="${start_before#"${start_before%%[![:space:]]*}"}"
  start_before="${start_before%"${start_before##*[![:space:]]}"}"
  start_after="${start_after#"${start_after%%[![:space:]]*}"}"
  start_after="${start_after%"${start_after##*[![:space:]]}"}"
  PROCESS_COMM="${PROCESS_COMM#"${PROCESS_COMM%%[![:space:]]*}"}"
  PROCESS_COMMAND="${PROCESS_COMMAND#"${PROCESS_COMMAND%%[![:space:]]*}"}"
  [ -n "$start_before" ] && [ "$start_before" = "$start_after" ] \
    && [ -n "$PROCESS_COMM" ] && [ -n "$PROCESS_COMMAND" ] || return 2
  PROCESS_START_ID="$start_after"
}

signal_process_if_unchanged() {
  local signal="$1"
  local pid="$2"
  local expected_start="$3"
  local status=0

  if inspect_process "$pid"; then
    :
  else
    status=$?
    [ "$status" -eq 2 ] && return 0
    return "$status"
  fi
  [ "$PROCESS_START_ID" = "$expected_start" ] || return 0
  if /bin/kill "-$signal" "$pid" >/dev/null 2>&1; then
    return 0
  fi
  if inspect_process "$pid"; then
    if [ "$PROCESS_START_ID" = "$expected_start" ]; then
      echo "Error: unable to signal verified process $pid." >&2
      return 1
    fi
  else
    status=$?
    [ "$status" -eq 2 ] || return "$status"
  fi
  return 0
}

stop_existing_menu_app() {
  local menu_binary="$LEGACY_DAEMON_EXECUTABLE"
  local pid=""
  local status=0
  local waited=0
  local live=0
  local executable=""
  local process_spec=""
  local expected_start=""
  local -a menu_pids=()
  local -a verified_processes=()

  snapshot_process_ids
  if [ "${#PROCESS_IDS[@]}" -gt 0 ]; then
    for pid in "${PROCESS_IDS[@]}"; do
      inspect_process "$pid" || {
        status=$?
        [ "$status" -eq 2 ] && continue
        return "$status"
      }
      is_dashboard_process "$pid" "$PROCESS_COMM" "$menu_binary" || continue
      menu_pids+=("$pid")
    done
  fi

  if [ "${#menu_pids[@]}" -gt 0 ]; then
    for pid in "${menu_pids[@]}"; do
      if ! inspect_process "$pid"; then
        status=$?
        [ "$status" -eq 2 ] && continue
        return "$status"
      fi
      is_dashboard_process "$pid" "$PROCESS_COMM" "$menu_binary" \
        && verified_processes+=("$pid"$'\t'"$PROCESS_START_ID")
    done
  fi
  [ "${#verified_processes[@]}" -gt 0 ] || return 0
  MENU_WAS_RUNNING=1
  if [ -d "$UNINSTALL_TRANSACTION_ROOT" ] && [ ! -L "$UNINSTALL_TRANSACTION_ROOT" ]; then
    write_uninstall_transaction_value "$UNINSTALL_TRANSACTION_ROOT/menu-running" 1
  fi
  for process_spec in "${verified_processes[@]}"; do
    IFS=$'\t' read -r pid expected_start <<< "$process_spec"
    signal_process_if_unchanged TERM "$pid" "$expected_start" || return 1
  done
  while [ "$waited" -lt 10 ]; do
    live=0
    for process_spec in "${verified_processes[@]}"; do
      IFS=$'\t' read -r pid expected_start <<< "$process_spec"
      if inspect_process "$pid"; then
        executable="$PROCESS_COMM"
        [ "$PROCESS_START_ID" = "$expected_start" ] \
          && is_dashboard_process "$pid" "$executable" "$menu_binary" && live=1
      else
        status=$?
        [ "$status" -eq 2 ] || return "$status"
      fi
    done
    [ "$live" -eq 0 ] && return 0
    /bin/sleep 1
    waited=$((waited + 1))
  done
  for process_spec in "${verified_processes[@]}"; do
    IFS=$'\t' read -r pid expected_start <<< "$process_spec"
    signal_process_if_unchanged KILL "$pid" "$expected_start" || return 1
  done
  /bin/sleep 1
  for process_spec in "${verified_processes[@]}"; do
    IFS=$'\t' read -r pid expected_start <<< "$process_spec"
    if inspect_process "$pid"; then
      executable="$PROCESS_COMM"
    else
      status=$?
      [ "$status" -eq 2 ] && continue
      return "$status"
    fi
    [ "$PROCESS_START_ID" != "$expected_start" ] \
      || ! is_dashboard_process "$pid" "$executable" "$menu_binary" || {
      echo "Error: NTFS Access menu process survived bounded termination." >&2
      return 1
    }
  done
}

wait_for_service_unloaded() {
  local label="$1"
  local waited=0
  local status=0
  while true; do
    if launchctl_service_state "system/$label"; then
      status=0
    else
      status=$?
    fi
    [ "$status" -ne 1 ] || return 0
    [ "$status" -ne 2 ] || return 1
    if [ "$waited" -ge 30 ]; then
      echo "Error: $label did not unload within 30s" >&2
      return 1
    fi
    /bin/sleep 1
    waited=$((waited + 1))
  done
}

validate_app_support_path() {
  if [ -L "$APP_SUPPORT" ]; then
    echo "Error: refusing to operate through a symlinked NTFS Access application support path." >&2
    return 1
  fi
  if [ -e "$APP_SUPPORT" ] && [ ! -d "$APP_SUPPORT" ]; then
    echo "Error: NTFS Access application support path is not a directory." >&2
    return 1
  fi
}

validate_alternate_root_ancestors() {
  local relative_path=""
  local current=""
  local component=""
  local -a components=()

  [ "$TARGET_ROOT" != "/" ] || return 0
  current="${TARGET_ROOT%/}"
  [ -n "$current" ] || current="/"
  while [ "$current" != "/" ]; do
    if [ -L "$current" ]; then
      echo "Error: refusing a symlinked alternate install root ancestor: $current" >&2
      return 1
    fi
    [ -d "$current" ] || {
      echo "Error: alternate install root ancestor is unavailable: $current" >&2
      return 1
    }
    current="$(/usr/bin/dirname "$current")"
  done
  [[ "$TARGET_ROOT" == /* ]] && [ -d "$TARGET_ROOT" ] && [ ! -L "$TARGET_ROOT" ] || {
    echo "Error: alternate install root is unavailable or unsafe: $TARGET_ROOT" >&2
    return 1
  }

  for relative_path in \
    "/Applications" \
    "/Library/Application Support" \
    "/Library/Filesystems" \
    "/Library/NTFSAccess" \
    "/Library/LaunchDaemons" \
    "/Library/LaunchAgents" \
    "/usr/local/bin" \
    "/var/log"; do
    current="${TARGET_ROOT%/}"
    IFS='/' read -r -a components <<< "${relative_path#/}"
    for component in "${components[@]}"; do
      current="$current/$component"
      if [ -L "$current" ]; then
        echo "Error: refusing to operate through symlinked alternate-root ancestor: $current" >&2
        return 1
      fi
      if [ -e "$current" ] && [ ! -d "$current" ]; then
        echo "Error: alternate-root ancestor is not a directory: $current" >&2
        return 1
      fi
    done
  done
}

is_managed_ntfs3g_path() {
  local executable="$1"
  local candidate=""
  for candidate in "${NTFS3G_PATHS[@]}"; do
    [ "$executable" = "$candidate" ] && return 0
  done
  return 1
}

WORKER_EXECUTABLE=""
WORKER_DEVICE=""
WORKER_MOUNT_POINT=""
WORKER_OPTIONS=""

parse_worker_command() {
  local command_line="$1"
  local candidate=""
  local arguments=""
  local option_marker=""
  local extra=""

  WORKER_EXECUTABLE=""
  WORKER_DEVICE=""
  WORKER_MOUNT_POINT=""
  WORKER_OPTIONS=""
  for candidate in "${NTFS3G_PATHS[@]}"; do
    if [[ "$command_line" == "$candidate "* ]]; then
      WORKER_EXECUTABLE="$candidate"
      arguments="${command_line#"$candidate "}"
      break
    fi
  done
  [ -n "$WORKER_EXECUTABLE" ] || return 1
  read -r WORKER_DEVICE WORKER_MOUNT_POINT option_marker WORKER_OPTIONS extra <<< "$arguments"
  [ -z "$extra" ] && [ "$option_marker" = "-o" ] && [ -n "$WORKER_OPTIONS" ]
}

worker_command_matches_mount() {
  local command_line="$1"
  local expected_device="$2"
  local expected_mount_point="$3"
  local raw_device="/dev/rdisk${expected_device#/dev/disk}"

  parse_worker_command "$command_line" || return 1
  [ "$WORKER_MOUNT_POINT" = "$expected_mount_point" ] || return 1
  [ "$WORKER_DEVICE" = "$expected_device" ] || [ "$WORKER_DEVICE" = "$raw_device" ]
}

worker_command_is_managed_shape() {
  local command_line="$1"
  parse_worker_command "$command_line" || return 1
  [[ "$WORKER_DEVICE" =~ ^/dev/r?disk[0-9]+s[0-9]+$ ]] || return 1
  [[ "$WORKER_MOUNT_POINT" == /Volumes/NTFSAccess-* ]]
}

MOUNT_TABLE=""
MANAGED_MOUNT_SPECS=()
MANAGED_WORKER_SPECS=()
RECOVERY_MOUNT_SPECS=()
INTERRUPTED_TRANSACTION_RECOVERED=0

snapshot_mount_table() {
  if ! MOUNT_TABLE="$(/sbin/mount)"; then
    echo "Error: active mounts cannot be inspected; refusing to continue." >&2
    return 1
  fi
}

managed_ntfsaccess_device_for_mount() {
  local mount_point="$1"
  local mount_record="$2"
  local info=""
  local filesystem_type=""
  local reported_mount_point=""
  local device_node=""

  info="$(/usr/sbin/diskutil info -plist "$mount_point" 2>/dev/null)" || return 1
  filesystem_type="$(printf '%s' "$info" | /usr/bin/plutil -extract FilesystemType raw -o - - 2>/dev/null)" || return 1
  reported_mount_point="$(printf '%s' "$info" | /usr/bin/plutil -extract MountPoint raw -o - - 2>/dev/null)" || return 1
  device_node="$(printf '%s' "$info" | /usr/bin/plutil -extract DeviceNode raw -o - - 2>/dev/null)" || return 1

  [ "$filesystem_type" = "ntfsaccess" ] || return 1
  [ "$reported_mount_point" = "$mount_point" ] || return 1
  [[ "$device_node" =~ ^/dev/disk[0-9]+s[0-9]+$ ]] || return 1
  [[ "$mount_record" == "$device_node on $mount_point (macfuse,"* ]] || return 1
  printf '%s\n' "$device_node"
}

collect_managed_mount_specs() {
  local mount_record=""
  local source=""
  local marker=""
  local mount_point=""
  local options=""
  local device_node=""
  MANAGED_MOUNT_SPECS=()

  snapshot_mount_table
  while IFS= read -r mount_record; do
    read -r source marker mount_point options <<< "$mount_record"
    [[ "$mount_point" == /Volumes/NTFSAccess-* ]] || continue
    if [ "$marker" != "on" ] || [ ! -d "$mount_point" ] || [ -L "$mount_point" ]; then
      echo "Error: refusing to manage malformed or unsafe active mount record: $mount_record" >&2
      return 1
    fi
    if ! device_node="$(managed_ntfsaccess_device_for_mount "$mount_point" "$mount_record")"; then
      echo "Error: refusing to manage active mount at $mount_point because NTFS Access ownership could not be proven." >&2
      return 1
    fi
    MANAGED_MOUNT_SPECS+=("$device_node"$'\t'"$mount_point")
  done <<< "$MOUNT_TABLE"
}

write_managed_mount_journal() {
  local spec=""
  local device_node=""
  local mount_point=""
  local index=0
  [ "${#MANAGED_MOUNT_SPECS[@]}" -le 128 ] && [ "${#MANAGED_WORKER_SPECS[@]}" -le 128 ] || return 1

  if [ "${#MANAGED_MOUNT_SPECS[@]}" -gt 0 ]; then
    for spec in "${MANAGED_MOUNT_SPECS[@]}"; do
      IFS=$'\t' read -r device_node mount_point <<< "$spec"
      write_uninstall_transaction_value \
        "$UNINSTALL_TRANSACTION_ROOT/mounts/$index" \
        "$device_node"$'\t'"$mount_point"
      index=$((index + 1))
    done
  fi
  if [ "${#MANAGED_WORKER_SPECS[@]}" -gt 0 ]; then
    for index in "${!MANAGED_WORKER_SPECS[@]}"; do
      write_uninstall_transaction_value \
        "$UNINSTALL_TRANSACTION_ROOT/workers/$index" "${MANAGED_WORKER_SPECS[$index]}" || return 1
    done
  fi
}

mount_spec_matches_worker() {
  local worker_command="$1"
  local spec=""
  local device_node=""
  local mount_point=""
  [ "${#MANAGED_MOUNT_SPECS[@]}" -gt 0 ] || return 1
  for spec in "${MANAGED_MOUNT_SPECS[@]}"; do
    IFS=$'\t' read -r device_node mount_point <<< "$spec"
    if worker_command_matches_mount "$worker_command" "$device_node" "$mount_point"; then
      return 0
    fi
  done
  return 1
}

collect_managed_worker_specs() {
  local pid=""
  local status=0
  local spec=""
  local device_node=""
  local mount_point=""
  local worker_spec=""
  local worker_pid=""
  local worker_device=""
  local worker_mount_point=""
  local worker_start=""
  local executable_index=""
  local worker_count=0
  MANAGED_WORKER_SPECS=()

  snapshot_process_ids
  if [ "${#PROCESS_IDS[@]}" -gt 0 ]; then
    for pid in "${PROCESS_IDS[@]}"; do
      inspect_process "$pid" || {
        status=$?
        [ "$status" -eq 2 ] && continue
        return "$status"
      }
      is_managed_ntfs3g_path "$PROCESS_COMM" || continue
      trusted_executable "$PROCESS_COMM" || {
        echo "Error: the running NTFS Access mount worker executable is not trusted." >&2
        return 1
      }
      if ! worker_command_is_managed_shape "$PROCESS_COMMAND" || ! mount_spec_matches_worker "$PROCESS_COMMAND"; then
        echo "Error: refusing to signal NTFS Access ntfs-3g process $pid because its ownership cannot be matched to one active managed mount." >&2
        return 1
      fi

      parse_worker_command "$PROCESS_COMMAND" || return 1
      worker_device="$WORKER_DEVICE"
      worker_mount_point="$WORKER_MOUNT_POINT"
      [ "$WORKER_EXECUTABLE" = "$PROCESS_COMM" ] || {
        echo "Error: NTFS Access mount worker executable changed during inspection." >&2
        return 1
      }
      executable_index=0
      while [ "${NTFS3G_PATHS[$executable_index]}" != "$PROCESS_COMM" ]; do
        executable_index=$((executable_index + 1))
      done
      MANAGED_WORKER_SPECS+=("$pid"$'\t'"$worker_device"$'\t'"$worker_mount_point"$'\t'"$PROCESS_START_ID"$'\t'"$executable_index")
    done
  fi

  if [ "${#MANAGED_MOUNT_SPECS[@]}" -gt 0 ]; then
    for spec in "${MANAGED_MOUNT_SPECS[@]}"; do
      IFS=$'\t' read -r device_node mount_point <<< "$spec"
      worker_count=0
      if [ "${#MANAGED_WORKER_SPECS[@]}" -gt 0 ]; then
        for worker_spec in "${MANAGED_WORKER_SPECS[@]}"; do
          IFS=$'\t' read -r worker_pid worker_device worker_mount_point worker_start executable_index <<< "$worker_spec"
          if [ "$worker_mount_point" = "$mount_point" ]; then
            worker_count=$((worker_count + 1))
          fi
        done
      fi
      if [ "$worker_count" -ne 1 ]; then
        echo "Error: expected exactly one proven NTFS Access mount worker for $device_node at $mount_point; found $worker_count." >&2
        return 1
      fi
    done
  fi
}

collect_managed_lifecycle_state() {
  collect_managed_mount_specs
  collect_managed_worker_specs
}

ensure_no_active_managed_mounts() {
  local mount_record=""
  local source=""
  local marker=""
  local mount_point=""
  local options=""
  snapshot_mount_table
  while IFS= read -r mount_record; do
    read -r source marker mount_point options <<< "$mount_record"
    if [[ "$mount_point" == /Volumes/NTFSAccess-* ]]; then
      echo "Error: active mount remains at $mount_point; refusing to terminate workers or continue uninstall." >&2
      return 1
    fi
  done <<< "$MOUNT_TABLE"
}

verify_mount_before_unmount() {
  local expected_device="$1"
  local expected_mount_point="$2"
  local mount_record=""
  local source=""
  local marker=""
  local mount_point=""
  local options=""
  local current_device=""

  snapshot_mount_table
  while IFS= read -r mount_record; do
    read -r source marker mount_point options <<< "$mount_record"
    [ "$mount_point" = "$expected_mount_point" ] || continue
    if ! current_device="$(managed_ntfsaccess_device_for_mount "$mount_point" "$mount_record")"; then
      echo "Error: mount ownership changed before unmount at $mount_point; refusing to continue." >&2
      return 1
    fi
    if [ "$current_device" != "$expected_device" ]; then
      echo "Error: device at $mount_point changed from $expected_device to $current_device; refusing to continue." >&2
      return 1
    fi
    return 0
  done <<< "$MOUNT_TABLE"
  return 2
}

stop_owned_ntfs3g_workers() {
  local spec=""
  local pid=""
  local expected_device=""
  local expected_mount_point=""
  local expected_start=""
  local executable_index=""
  local recovery_check="${1:-0}"
  local active_mount=""
  local status=0
  local deadline=$((SECONDS + 300))
  local -a live_processes=()
  local -a pending_processes=()
  local -a active_mounts=()

  [ "${#MANAGED_WORKER_SPECS[@]}" -gt 0 ] || return 0
  if [ "$recovery_check" -eq 0 ]; then
    ensure_no_active_managed_mounts || return 1
  fi
  live_processes=("${MANAGED_WORKER_SPECS[@]}")

  # Detach can return before final writeback. Share one deadline across workers.
  while :; do
    pending_processes=()
    for spec in "${live_processes[@]}"; do
      IFS=$'\t' read -r pid expected_device expected_mount_point expected_start executable_index <<< "$spec"
      if inspect_process "$pid"; then
        :
      else
        status=$?
        [ "$status" -eq 2 ] || return "$status"
        # inspect_process can also return 2 for an incomplete/racing snapshot.
        if /bin/kill -0 "$pid" 2>/dev/null; then
          echo "Error: mount worker $pid is still present but its identity is uncertain; refusing to continue uninstall." >&2
          return 1
        fi
        continue
      fi
      [ "$PROCESS_START_ID" = "$expected_start" ] || continue
      if ! is_managed_ntfs3g_path "$PROCESS_COMM" \
          || ! worker_command_matches_mount "$PROCESS_COMMAND" "$expected_device" "$expected_mount_point" \
          || [ "$WORKER_EXECUTABLE" != "$PROCESS_COMM" ] \
          || [ "$WORKER_DEVICE" != "$expected_device" ] \
          || [ "$PROCESS_COMM" != "${NTFS3G_PATHS[$executable_index]}" ]; then
        echo "Error: captured mount worker $pid changed executable or mount identity; refusing to continue uninstall." >&2
        return 1
      fi
      if [ "$recovery_check" -eq 1 ]; then
        trusted_executable "$PROCESS_COMM" || return 1
        if verify_mount_before_unmount "${expected_device/\/dev\/rdisk/\/dev\/disk}" "$expected_mount_point"; then
          if [ "${#active_mounts[@]}" -gt 0 ]; then
            for active_mount in "${active_mounts[@]}"; do
              if [ "$active_mount" = "$expected_mount_point" ]; then
                echo "Error: multiple live workers claim $expected_mount_point; uninstall recovery is deferred." >&2
                return 1
              fi
            done
          fi
          active_mounts+=("$expected_mount_point")
          continue
        else
          status=$?
          [ "$status" -eq 2 ] || return "$status"
        fi
        echo "Error: detached mount worker $pid is still draining; recovery is deferred. Keep the drive connected and retry recovery after it exits." >&2
        return 1
      fi
      pending_processes+=("$spec")
    done
    [ "${#pending_processes[@]}" -gt 0 ] || return 0
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "Error: NTFS Access mount workers are still draining after 300 seconds; no termination signal was sent. Keep the drive connected and retry after they exit." >&2
      return 1
    fi
    live_processes=("${pending_processes[@]}")
    /bin/sleep 1 || return 1
  done
}

is_managed_helper_executable() {
  local executable="$1"
  [ "$executable" = "$PROTECTED_DAEMON_EXECUTABLE" ] \
    || [ "$executable" = "$LEGACY_DAEMON_EXECUTABLE" ] \
    || [ "$executable" = "$ROLLBACK_DAEMON_EXECUTABLE" ]
}

helper_command_matches_managed_mount() {
  local executable="$1"
  local command_line="$2"
  local arguments=""
  local device=""
  local mount_point=""
  local fixed=""
  local access=""
  local suid=""
  local dev=""
  local extra=""
  local spec=""
  local expected_device=""
  local expected_mount_point=""

  [[ "$command_line" == "$executable --mount-helper "* ]] || return 1
  arguments="${command_line#"$executable --mount-helper "}"
  read -r device mount_point fixed access suid dev extra <<< "$arguments"
  [ -z "$extra" ] || return 1
  [[ "$device" =~ ^/dev/r?disk[0-9]+s[0-9]+$ ]] || return 1
  [[ "$mount_point" == /Volumes/NTFSAccess-* ]] || return 1
  [ -z "$fixed" ] || [ "$fixed" = "fixed" ] || [ "$fixed" = "removable" ] || return 1
  [ -z "$access" ] || [ "$access" = "readonly" ] || [ "$access" = "writable" ] || return 1
  [ -z "$suid" ] || [ "$suid" = "suid" ] || [ "$suid" = "nosuid" ] || return 1
  [ -z "$dev" ] || [ "$dev" = "dev" ] || [ "$dev" = "nodev" ] || return 1

  [ "${#MANAGED_MOUNT_SPECS[@]}" -gt 0 ] || return 1
  for spec in "${MANAGED_MOUNT_SPECS[@]}"; do
    IFS=$'\t' read -r expected_device expected_mount_point <<< "$spec"
    if [ "$mount_point" = "$expected_mount_point" ] \
        && { [ "$device" = "$expected_device" ] \
          || [ "$device" = "/dev/rdisk${expected_device#/dev/disk}" ]; }; then
      return 0
    fi
  done
  return 1
}

stop_owned_mount_helpers() {
  local pid=""
  local process_spec=""
  local expected_start=""
  local status=0
  local waited=0
  local live=0
  local -a helper_processes=()

  snapshot_process_ids
  if [ "${#PROCESS_IDS[@]}" -gt 0 ]; then
    for pid in "${PROCESS_IDS[@]}"; do
      inspect_process "$pid" || {
        status=$?
        [ "$status" -eq 2 ] && continue
        return "$status"
      }
      is_managed_helper_executable "$PROCESS_COMM" || continue
      trusted_executable "$PROCESS_COMM" || return 1
      helper_command_matches_managed_mount "$PROCESS_COMM" "$PROCESS_COMMAND" || continue
      helper_processes+=("$pid"$'\t'"$PROCESS_START_ID")
    done
  fi
  [ "${#helper_processes[@]}" -gt 0 ] || return 0
  for process_spec in "${helper_processes[@]}"; do
    IFS=$'\t' read -r pid expected_start <<< "$process_spec"
    signal_process_if_unchanged TERM "$pid" "$expected_start" || return 1
  done
  while [ "$waited" -lt 10 ]; do
    live=0
    for process_spec in "${helper_processes[@]}"; do
      IFS=$'\t' read -r pid expected_start <<< "$process_spec"
      inspect_process "$pid" >/dev/null 2>&1 || continue
      if [ "$PROCESS_START_ID" = "$expected_start" ] \
          && is_managed_helper_executable "$PROCESS_COMM" \
          && helper_command_matches_managed_mount "$PROCESS_COMM" "$PROCESS_COMMAND"; then
        live=1
      fi
    done
    [ "$live" -eq 0 ] && return 0
    /bin/sleep 1
    waited=$((waited + 1))
  done
  echo "Error: a verified NTFS Access mount helper survived bounded termination." >&2
  return 1
}

SERVICE_WAS_LOADED=0
LIVEJOB_WAS_LOADED=0
AGENT_WAS_LOADED=0
MENU_WAS_RUNNING=0
CONSOLE_UID=""

validate_daemon_recovery_configuration() {
  local executable=""
  local previous_executable=""
  trusted_root_owned_path "$DAEMON_PLIST" || return 1
  /usr/bin/plutil -lint "$DAEMON_PLIST" >/dev/null || return 1
  [ "$(/usr/bin/plutil -extract Label raw -o - "$DAEMON_PLIST")" = "com.ntfsaccess.mountd" ] || return 1
  executable="$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$DAEMON_PLIST")" || return 1
  [ "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$DAEMON_PLIST")" = "--mountd" ] || return 1
  if /usr/bin/plutil -extract ProgramArguments.2 raw -o - "$DAEMON_PLIST" >/dev/null 2>&1; then
    return 1
  fi
  trusted_executable "$executable" || return 1
  case "$executable" in
    "$PROTECTED_DAEMON_EXECUTABLE")
      /usr/bin/codesign --verify --deep --strict "$PROTECTED_RUNTIME" || return 1
      ;;
    "$LEGACY_DAEMON_EXECUTABLE")
      validate_known_legacy_runtime_identity "$LEGACY_RUNTIME" || return 1
      ;;
    "$ROLLBACK_DAEMON_EXECUTABLE")
      trusted_root_owned_path "$ROLLBACK_ORIGINAL_PLIST" || return 1
      /usr/bin/plutil -lint "$ROLLBACK_ORIGINAL_PLIST" >/dev/null || return 1
      previous_executable="$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$ROLLBACK_ORIGINAL_PLIST")" || return 1
      /usr/bin/codesign --verify --deep --strict "$ROLLBACK_RUNTIME" || return 1
      case "$previous_executable" in
        "$PROTECTED_DAEMON_EXECUTABLE") ;;
        "$LEGACY_DAEMON_EXECUTABLE") validate_known_legacy_runtime_identity "$ROLLBACK_RUNTIME" || return 1 ;;
        *) return 1 ;;
      esac
      ;;
    *) return 1 ;;
  esac
  DAEMON_EXECUTABLE="$executable"
}

validate_known_legacy_runtime_identity() {
  local root="$1"
  local output=""
  local cdhash=""

  /usr/bin/codesign --verify --deep --strict "$root" || return 1
  output="$(/usr/bin/codesign -d --verbose=4 "$root" 2>&1)" || return 1
  cdhash="$(/usr/bin/awk -F= '$1 == "CDHash" { print $2; exit }' <<< "$output")"
  case "$cdhash" in
    bc56dbaca934f1fd0ff011462aab46944351a591 | \
    8f9e09a6a2c6c9c0e46a2c82f60e4e0c1389aff4 | \
    115b154ea93af858e38f849697e6a02862aaf5f5 | \
    4259af8122a5e7012550874a32800aebf7501d88)
      return 0
      ;;
    *)
      echo "Error: recovery runtime has an unrecognized legacy code identity: ${cdhash:-missing}" >&2
      return 1
      ;;
  esac
}

uninstall_symlink_is_allowed() {
  local root="$1"
  local path="$2"
  local target=""
  case "${path#"$root"/}" in
    Contents/Library/NTFSAccess/toolchain/lib/libntfs-3g.dylib | \
    toolchain/lib/libntfs-3g.dylib)
      target="$(/usr/bin/readlink "$path" 2>/dev/null)" || return 1
      [ "$target" = "libntfs-3g.89.dylib" ]
      ;;
    *) return 1 ;;
  esac
}

validate_removable_tree() {
  local root="$1"
  local description="$2"
  local manifest=""
  local path=""
  local metadata=""
  local owner=""
  local group=""
  local mode=""

  [ -d "$root" ] && [ ! -L "$root" ] || return 1
  manifest="$(/usr/bin/mktemp /tmp/ntfsaccess-uninstall-tree.XXXXXX)"
  /usr/bin/find -x "$root" -print0 > "$manifest" || {
    /bin/rm -f "$manifest"
    return 1
  }
  while IFS= read -r -d '' path; do
    if [ "$TARGET_ROOT" = "/" ] && ! path_has_no_acl "$path"; then
      /bin/rm -f "$manifest"
      echo "Error: refusing ACL-bearing entry in $description: $path" >&2
      return 1
    fi
    if [ -L "$path" ]; then
      uninstall_symlink_is_allowed "$root" "$path" || {
        /bin/rm -f "$manifest"
        echo "Error: refusing an unrecognized symlink in $description: $path" >&2
        return 1
      }
      continue
    fi
    if [ ! -d "$path" ] && [ ! -f "$path" ]; then
      /bin/rm -f "$manifest"
      echo "Error: refusing an unexpected file type in $description: $path" >&2
      return 1
    fi
    if [ "$TARGET_ROOT" = "/" ]; then
      metadata="$(/usr/bin/stat -f '%u:%g:%Lp' "$path" 2>/dev/null)" || {
        /bin/rm -f "$manifest"
        return 1
      }
      IFS=':' read -r owner group mode <<< "$metadata"
      if [ "$owner" != "0" ] || [ "$group" != "0" ] || [[ ! "$mode" =~ ^[0-7]+$ ]] \
          || (( (8#$mode & 0022) != 0 )); then
        /bin/rm -f "$manifest"
        echo "Error: refusing untrusted metadata in $description: $path" >&2
        return 1
      fi
    fi
  done < "$manifest"
  /bin/rm -f "$manifest"
}

validate_removable_file() {
  local path="$1"
  [ -f "$path" ] && [ ! -L "$path" ] || return 1
  [ "$TARGET_ROOT" != "/" ] || trusted_root_owned_path "$path"
}

validate_removable_payloads() {
  local path=""
  local description=""
  local directory=""
  local -a directories=("$APP_PATH" "$FILESYSTEM_BUNDLE" "$TOOLCHAIN_ROOT")
  local -a descriptions=("application bundle" "filesystem bundle" "managed toolchain")
  local -a removable_files=(
    "$DAEMON_PLIST" "$LIVEJOB_PLIST" "$AGENT_PLIST"
    "$NEWFS_PATH" "$CLI_PATH" "$UNINSTALL_PATH" "$LIVEJOB_RUNNER"
    "$LIVEJOB_LOG" "$LEGACY_MOUNTD_PATH"
    "${LEGACY_LIVE_TEST_SCRIPTS[@]}"
  )
  local index=0

  for index in "${!directories[@]}"; do
    path="${directories[$index]}"
    [ ! -e "$path" ] && [ ! -L "$path" ] && continue
    description="${descriptions[$index]}"
    validate_removable_tree "$path" "$description" || return 1
    if [ "$path" = "$APP_PATH" ] && [ "$TARGET_ROOT" = "/" ]; then
      /usr/bin/codesign --verify --deep --strict "$path" || return 1
    fi
  done

  for directory in "$LIVE_TESTS_ROOT" "$LIVE_TESTS_SCRIPTS_ROOT"; do
    [ ! -e "$directory" ] && [ ! -L "$directory" ] && continue
    [ -d "$directory" ] && [ ! -L "$directory" ] || {
      echo "Error: refusing unsafe legacy live-test directory during uninstall: $directory" >&2
      return 1
    }
    [ "$TARGET_ROOT" != "/" ] || trusted_root_owned_path "$directory" || {
      echo "Error: refusing untrusted legacy live-test directory during uninstall: $directory" >&2
      return 1
    }
  done

  for path in "${removable_files[@]}"; do
    [ ! -e "$path" ] && [ ! -L "$path" ] && continue
    validate_removable_file "$path" || {
      echo "Error: refusing unsafe managed payload during uninstall: $path" >&2
      return 1
    }
  done

  if [ -e "$ROLLBACK_ROOT" ] || [ -L "$ROLLBACK_ROOT" ]; then
    [ -d "$ROLLBACK_ROOT" ] && [ ! -L "$ROLLBACK_ROOT" ] || return 1
    [ -f "$ROLLBACK_ROOT/transaction-version" ] && [ ! -L "$ROLLBACK_ROOT/transaction-version" ] \
      && { [ "$(<"$ROLLBACK_ROOT/transaction-version")" = "2" ] \
        || [ "$(<"$ROLLBACK_ROOT/transaction-version")" = "3" ]; } || {
        echo "Error: refusing to remove an unrecognized rollback directory: $ROLLBACK_ROOT" >&2
        return 1
      }
    validate_removable_tree "$ROLLBACK_ROOT" "upgrade rollback snapshot" || return 1
  fi
}

recover_or_reject_upgrade_transaction_before_uninstall() {
  local state=""

  [ -e "$UPGRADE_TRANSACTION_ROOT" ] || [ -L "$UPGRADE_TRANSACTION_ROOT" ] || return 0
  [ -d "$UPGRADE_TRANSACTION_ROOT" ] && [ ! -L "$UPGRADE_TRANSACTION_ROOT" ] \
    && validate_uninstall_transaction_file "$UPGRADE_TRANSACTION_VERSION" 644 \
    && [ "$(<"$UPGRADE_TRANSACTION_VERSION")" = "1" ] \
    && validate_uninstall_transaction_file "$UPGRADE_TRANSACTION_STATE" 644 || {
      echo "Error: refusing uninstall while an unrecognized upgrade transaction exists." >&2
      return 1
    }
  state="$(<"$UPGRADE_TRANSACTION_STATE")"
  if [ "$state" = "committed" ]; then
    /bin/rm -rf "$UPGRADE_TRANSACTION_ROOT"
    return 0
  fi
  echo "Error: finish or recover the interrupted NTFS Access upgrade before uninstalling." >&2
  return 1
}

validate_uninstall_transaction_file() {
  local path="$1"
  local expected_mode="$2"
  local metadata=""

  [ -f "$path" ] && [ ! -L "$path" ] || return 1
  metadata="$(/usr/bin/stat -f '%u:%g:%Lp' "$path" 2>/dev/null)" || return 1
  if [ "$TARGET_ROOT" = "/" ]; then
    [ "$metadata" = "0:0:$expected_mode" ] && path_has_no_acl "$path"
  else
    [ "${metadata##*:}" = "$expected_mode" ]
  fi
}

validate_uninstall_transaction_directory() {
  local path="$1"
  local expected_mode="$2"
  local metadata=""

  [ -d "$path" ] && [ ! -L "$path" ] || return 1
  metadata="$(/usr/bin/stat -f '%u:%g:%Lp' "$path" 2>/dev/null)" || return 1
  if [ "$TARGET_ROOT" = "/" ]; then
    [ "$metadata" = "0:0:$expected_mode" ] && path_has_no_acl "$path"
  else
    [ "${metadata##*:}" = "$expected_mode" ]
  fi
}

validate_uninstall_transaction() {
  local state=""
  local version=""

  validate_uninstall_transaction_directory "$UNINSTALL_TRANSACTION_ROOT" 755 || return 1
  validate_uninstall_transaction_directory "$UNINSTALL_TRANSACTION_ROOT/moved" 755 || return 1
  validate_uninstall_transaction_directory "$UNINSTALL_TRANSACTION_ROOT/mounts" 755 || return 1
  validate_uninstall_transaction_directory "$UNINSTALL_TRANSACTION_QUARANTINE" 700 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_VERSION" 644 || return 1
  version="$(<"$UNINSTALL_TRANSACTION_VERSION")"
  case "$version" in
    1) ;;
    2) validate_uninstall_transaction_directory "$UNINSTALL_TRANSACTION_ROOT/workers" 755 || return 1 ;;
    *) return 1 ;;
  esac
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_STATE" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/service-disabled" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/agent-disabled" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/livejob-disabled" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/service-loaded" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/agent-loaded" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/livejob-loaded" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/console-uid" 644 || return 1
  validate_uninstall_transaction_file "$UNINSTALL_TRANSACTION_ROOT/menu-running" 644 || return 1
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/service-disabled")" in 0|1) ;; *) return 1 ;; esac
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/agent-disabled")" in 0|1) ;; *) return 1 ;; esac
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/livejob-disabled")" in 0|1) ;; *) return 1 ;; esac
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/service-loaded")" in 0|1) ;; *) return 1 ;; esac
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/agent-loaded")" in 0|1) ;; *) return 1 ;; esac
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/livejob-loaded")" in 0|1) ;; *) return 1 ;; esac
  case "$(<"$UNINSTALL_TRANSACTION_ROOT/menu-running")" in 0|1) ;; *) return 1 ;; esac
  [[ "$(<"$UNINSTALL_TRANSACTION_ROOT/console-uid")" =~ ^[0-9]+$ ]] || return 1
  state="$(<"$UNINSTALL_TRANSACTION_STATE")"
  [ "$state" = "prepared" ] || [ "$state" = "quiescing" ] \
    || [ "$state" = "quarantined" ] || [ "$state" = "recovered" ] \
    || [ "$state" = "committed" ] || return 1
}

write_uninstall_transaction_value() {
  local path="$1"
  local value="$2"
  local temporary="$path.tmp.$$"

  [[ "$path" == "$UNINSTALL_TRANSACTION_ROOT/"* ]] || return 1
  [ -d "$(/usr/bin/dirname "$path")" ] && [ ! -L "$(/usr/bin/dirname "$path")" ] || return 1
  [ ! -e "$temporary" ] && [ ! -L "$temporary" ] || return 1
  printf '%s\n' "$value" > "$temporary"
  /bin/chmod 644 "$temporary"
  [ "$TARGET_ROOT" != "/" ] || /usr/sbin/chown root:wheel "$temporary"
  durably_sync_paths "$temporary"
  /bin/mv -f "$temporary" "$path"
  durably_sync_paths "$(/usr/bin/dirname "$path")"
}

prepare_uninstall_transaction() {
  local staging="$APP_SUPPORT/.uninstall-transaction-preparing.$$"

  [ ! -e "$UNINSTALL_TRANSACTION_ROOT" ] && [ ! -L "$UNINSTALL_TRANSACTION_ROOT" ] || {
    echo "Error: an uninstall transaction already exists after recovery." >&2
    return 1
  }
  [ ! -e "$staging" ] && [ ! -L "$staging" ] || return 1
  if [ ! -d "$APP_SUPPORT" ]; then
    /bin/mkdir -p "$APP_SUPPORT"
  fi
  [ -d "$APP_SUPPORT" ] && [ ! -L "$APP_SUPPORT" ] || return 1
  if [ "$TARGET_ROOT" = "/" ]; then
    /usr/sbin/chown root:wheel "$APP_SUPPORT"
    /bin/chmod 755 "$APP_SUPPORT"
    path_has_no_acl "$APP_SUPPORT" || return 1
  fi

  (
    trap '/bin/rm -rf "$staging"' EXIT
    /bin/mkdir "$staging"
    /bin/mkdir "$staging/moved"
    /bin/mkdir "$staging/mounts"
    /bin/mkdir "$staging/workers"
    /bin/mkdir "$staging/quarantine"
    printf '2\n' > "$staging/version"
    printf 'prepared\n' > "$staging/state"
    printf '%s\n' "$SERVICE_WAS_DISABLED" > "$staging/service-disabled"
    printf '%s\n' "$AGENT_WAS_DISABLED" > "$staging/agent-disabled"
    printf '%s\n' "$LIVEJOB_WAS_DISABLED" > "$staging/livejob-disabled"
    printf '%s\n' "$SERVICE_WAS_LOADED" > "$staging/service-loaded"
    printf '%s\n' "$AGENT_WAS_LOADED" > "$staging/agent-loaded"
    printf '%s\n' "$LIVEJOB_WAS_LOADED" > "$staging/livejob-loaded"
    printf '%s\n' "${CONSOLE_UID:-0}" > "$staging/console-uid"
    printf '%s\n' "$MENU_WAS_RUNNING" > "$staging/menu-running"
    /bin/chmod 755 "$staging" "$staging/moved" "$staging/mounts" "$staging/workers"
    /bin/chmod 700 "$staging/quarantine"
    /bin/chmod 644 \
      "$staging/version" \
      "$staging/state" \
      "$staging/service-disabled" \
      "$staging/agent-disabled" \
      "$staging/livejob-disabled" \
      "$staging/service-loaded" \
      "$staging/agent-loaded" \
      "$staging/livejob-loaded" \
      "$staging/console-uid" \
      "$staging/menu-running"
    if [ "$TARGET_ROOT" = "/" ]; then
      /usr/sbin/chown root:wheel \
        "$staging" \
        "$staging/moved" \
        "$staging/mounts" \
        "$staging/workers" \
        "$staging/quarantine" \
        "$staging/version" \
        "$staging/state" \
        "$staging/service-disabled" \
        "$staging/agent-disabled" \
        "$staging/livejob-disabled" \
        "$staging/service-loaded" \
        "$staging/agent-loaded" \
        "$staging/livejob-loaded" \
        "$staging/console-uid" \
        "$staging/menu-running"
    fi
    durably_sync_paths \
      "$staging/version" \
      "$staging/state" \
      "$staging/service-disabled" \
      "$staging/agent-disabled" \
      "$staging/livejob-disabled" \
      "$staging/service-loaded" \
      "$staging/agent-loaded" \
      "$staging/livejob-loaded" \
      "$staging/console-uid" \
      "$staging/menu-running" \
      "$staging/moved" \
      "$staging/mounts" \
      "$staging/workers" \
      "$staging/quarantine" \
      "$staging"
    /bin/mv "$staging" "$UNINSTALL_TRANSACTION_ROOT"
    durably_sync_paths "$APP_SUPPORT"
    trap - EXIT
  )
  validate_uninstall_transaction
}

recover_interrupted_uninstall_transaction() {
  local state=""
  local marker=""
  local source=""
  local destination=""
  local index=0
  local entry=""
  local entry_name=""
  local mount_spec=""

  [ -e "$UNINSTALL_TRANSACTION_ROOT" ] || [ -L "$UNINSTALL_TRANSACTION_ROOT" ] || return 0
  validate_uninstall_transaction || {
    echo "Error: refusing to recover an unrecognized uninstall transaction journal." >&2
    return 1
  }
  state="$(<"$UNINSTALL_TRANSACTION_STATE")"
  if [ "$state" = "committed" ]; then
    /bin/rm -rf "$UNINSTALL_TRANSACTION_ROOT"
    INTERRUPTED_TRANSACTION_RECOVERED=0
    return 0
  fi

  SERVICE_WAS_DISABLED="$(<"$UNINSTALL_TRANSACTION_ROOT/service-disabled")"
  AGENT_WAS_DISABLED="$(<"$UNINSTALL_TRANSACTION_ROOT/agent-disabled")"
  LIVEJOB_WAS_DISABLED="$(<"$UNINSTALL_TRANSACTION_ROOT/livejob-disabled")"
  SERVICE_WAS_LOADED="$(<"$UNINSTALL_TRANSACTION_ROOT/service-loaded")"
  AGENT_WAS_LOADED="$(<"$UNINSTALL_TRANSACTION_ROOT/agent-loaded")"
  LIVEJOB_WAS_LOADED="$(<"$UNINSTALL_TRANSACTION_ROOT/livejob-loaded")"
  CONSOLE_UID="$(<"$UNINSTALL_TRANSACTION_ROOT/console-uid")"
  MENU_WAS_RUNNING="$(<"$UNINSTALL_TRANSACTION_ROOT/menu-running")"
  RECOVERY_MOUNT_SPECS=()
  for entry in "$UNINSTALL_TRANSACTION_ROOT/mounts"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    entry_name="${entry##*/}"
    [[ "$entry_name" =~ ^[0-9]+$ ]] || return 1
    validate_uninstall_transaction_file "$entry" 644 || return 1
    mount_spec="$(<"$entry")"
    [[ "$mount_spec" == /dev/disk[0-9]*s[0-9]*$'\t'/Volumes/NTFSAccess-* ]] || return 1
    RECOVERY_MOUNT_SPECS+=("$mount_spec")
  done

  for entry in "$UNINSTALL_TRANSACTION_ROOT/moved"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    entry_name="${entry##*/}"
    [[ "$entry_name" =~ ^[0-9]+$ ]] \
      && [ "$entry_name" -lt "${#UNINSTALL_MANAGED_PATHS[@]}" ] || return 1
    validate_uninstall_transaction_file "$entry" 644 || return 1
  done

  if [ "$state" != "recovered" ]; then
    for ((index = ${#UNINSTALL_MANAGED_PATHS[@]} - 1; index >= 0; index--)); do
      marker="$UNINSTALL_TRANSACTION_ROOT/moved/$index"
      [ -e "$marker" ] || [ -L "$marker" ] || continue
      validate_uninstall_transaction_file "$marker" 644 || return 1
      source="${UNINSTALL_MANAGED_PATHS[$index]}"
      [ "$(<"$marker")" = "$source" ] || return 1
      destination="$UNINSTALL_TRANSACTION_QUARANTINE/$index"
      if [ -e "$source" ] || [ -L "$source" ]; then
        [ ! -e "$destination" ] && [ ! -L "$destination" ] || {
          echo "Error: interrupted uninstall has both an installed path and its quarantine copy: $source" >&2
          return 1
        }
      elif [ -e "$destination" ] || [ -L "$destination" ]; then
        /bin/mv "$destination" "$source" || return 1
        durably_sync_paths "$UNINSTALL_TRANSACTION_QUARANTINE" "$(/usr/bin/dirname "$source")" || return 1
      else
        echo "Error: interrupted uninstall lost managed payload evidence for $source." >&2
        return 1
      fi
      /bin/rm -f "$marker"
      durably_sync_paths "$UNINSTALL_TRANSACTION_ROOT/moved" || return 1
    done

    for entry in "$UNINSTALL_TRANSACTION_QUARANTINE"/* \
        "$UNINSTALL_TRANSACTION_QUARANTINE"/.[!.]* \
        "$UNINSTALL_TRANSACTION_QUARANTINE"/..?*; do
      [ -e "$entry" ] || [ -L "$entry" ] || continue
      echo "Error: uninstall quarantine contains an entry without a recovery marker: $entry" >&2
      return 1
    done
    write_uninstall_transaction_value "$UNINSTALL_TRANSACTION_STATE" recovered
  fi
  INTERRUPTED_TRANSACTION_RECOVERED=1
}

preflight_uninstall() {
  local status=0

  require_lifecycle_tools
  validate_app_support_path
  collect_managed_lifecycle_state

  if launchctl_service_state system/com.ntfsaccess.mountd; then
    SERVICE_WAS_LOADED=1
  else
    status=$?
    [ "$status" -eq 1 ] || return 1
  fi
  if launchd_disabled_state system com.ntfsaccess.mountd; then
    SERVICE_WAS_DISABLED=1
  else
    status=$?
    [ "$status" -eq 1 ] || return 1
  fi
  if launchctl_service_state system/com.ntfsaccess.livejob; then
    LIVEJOB_WAS_LOADED=1
  else
    status=$?
    [ "$status" -eq 1 ] || return 1
  fi
  if launchd_disabled_state system com.ntfsaccess.livejob; then
    LIVEJOB_WAS_DISABLED=1
  else
    status=$?
    [ "$status" -eq 1 ] || return 1
  fi

  CONSOLE_UID="$(/usr/bin/stat -f '%u' /dev/console 2>/dev/null)" || {
    echo "Error: console-user state cannot be inspected before uninstall." >&2
    return 1
  }
  [[ "$CONSOLE_UID" =~ ^[0-9]+$ ]] || return 1
  if [ "$CONSOLE_UID" != "0" ]; then
    if launchctl_service_state "gui/$CONSOLE_UID/com.ntfsaccess.menu"; then
      AGENT_WAS_LOADED=1
    else
      status=$?
      [ "$status" -eq 1 ] || return 1
    fi
    if launchd_disabled_state "gui/$CONSOLE_UID" com.ntfsaccess.menu; then
      AGENT_WAS_DISABLED=1
    else
      status=$?
      [ "$status" -eq 1 ] || return 1
    fi
  fi

  if [ "$SERVICE_WAS_LOADED" -eq 1 ] || [ "${#MANAGED_MOUNT_SPECS[@]}" -gt 0 ]; then
    validate_daemon_recovery_configuration || {
      echo "Error: installed daemon cannot be trusted for failure recovery." >&2
      return 1
    }
  fi
  if [ "$AGENT_WAS_LOADED" -eq 1 ]; then
    trusted_root_owned_path "$AGENT_PLIST" && trusted_executable "$LEGACY_DAEMON_EXECUTABLE" || {
      echo "Error: installed menu agent cannot be trusted for failure recovery." >&2
      return 1
    }
  fi
  if [ "$LIVEJOB_WAS_LOADED" -eq 1 ]; then
    trusted_root_owned_path "$LIVEJOB_PLIST" && trusted_executable "$LIVEJOB_RUNNER" || {
      echo "Error: installed legacy live-job service cannot be trusted for failure recovery." >&2
      return 1
    }
  fi
  validate_removable_payloads
}

wait_for_mount_point_restored() {
  local device_node="$1"
  local mount_point="$2"
  local waited=0
  local info=""
  local reported_mount=""
  local reported_device=""
  local filesystem_type=""

  while [ "$waited" -lt 15 ]; do
    info="$(/usr/sbin/diskutil info -plist "$device_node" 2>/dev/null)" || info=""
    if [ -n "$info" ]; then
      reported_mount="$(printf '%s' "$info" | /usr/bin/plutil -extract MountPoint raw -o - - 2>/dev/null)" || reported_mount=""
      reported_device="$(printf '%s' "$info" | /usr/bin/plutil -extract DeviceNode raw -o - - 2>/dev/null)" || reported_device=""
      filesystem_type="$(printf '%s' "$info" | /usr/bin/plutil -extract FilesystemType raw -o - - 2>/dev/null)" || filesystem_type=""
      if [ "$reported_mount" = "$mount_point" ] && [ "$reported_device" = "$device_node" ] \
          && [ "$filesystem_type" = "ntfsaccess" ]; then
        return 0
      fi
    fi
    /bin/sleep 1
    waited=$((waited + 1))
  done
  return 1
}

restore_journaled_mounts() {
  local spec=""
  local device_node=""
  local mount_point=""

  [ "${#RECOVERY_MOUNT_SPECS[@]}" -gt 0 ] || return 0
  for spec in "${RECOVERY_MOUNT_SPECS[@]}"; do
    IFS=$'\t' read -r device_node mount_point <<< "$spec"
    [[ "$device_node" =~ ^/dev/disk[0-9]+s[0-9]+$ ]] \
      && [[ "$mount_point" == /Volumes/NTFSAccess-* ]] || return 1
    if /usr/sbin/diskutil info -plist "$device_node" >/dev/null 2>&1; then
      /bin/launchctl kickstart -k system/com.ntfsaccess.mountd >/dev/null 2>&1 || return 1
      wait_for_mount_point_restored "$device_node" "$mount_point" || return 1
    fi
  done
}

verify_uninstall_recovery_workers() {
  local entry="" row="" pid="" device="" mount_point="" start="" executable_index="" extra=""
  local mount_spec="" expected_device="" expected_mount_point="" matched=0 status=0 index=0
  local known="" known_pid="" known_device="" known_mount="" known_start="" known_index="" found=0
  local inventory="" executable=""
  local -a MANAGED_WORKER_SPECS=()

  # Version 2 records observations, never executable authority or shell commands.
  if [ "$(<"$UNINSTALL_TRANSACTION_VERSION")" = 2 ]; then
    for entry in "$UNINSTALL_TRANSACTION_ROOT/workers"/*; do
      [ -e "$entry" ] || [ -L "$entry" ] || continue
      [[ "${entry##*/}" =~ ^[0-9]{1,3}$ ]] || return 1
      validate_uninstall_transaction_file "$entry" 644 || return 1
      [ "$(/usr/bin/stat -f '%z' "$entry")" -le 1024 ] || return 1
      row="$(<"$entry")"
      [[ "$row" != *$'\n'* && "$row" != *$'\r'* ]] || return 1
      IFS=$'\t' read -r pid device mount_point start executable_index extra <<< "$row"
      [[ "$pid" =~ ^[1-9][0-9]{0,9}$ ]] && [ "$pid" -le 2147483647 ] || return 1
      [[ "$device" =~ ^/dev/r?disk[0-9]+s[0-9]+$ ]] || return 1
      [[ "$mount_point" =~ ^/Volumes/NTFSAccess-[^/[:space:]]+$ ]] || return 1
      [ -n "$start" ] && [ "${#start}" -le 64 ] && [ -z "$extra" ] || return 1
      case "$executable_index" in 0|1|2|3) ;; *) return 1 ;; esac
      matched=0
      if [ "${#RECOVERY_MOUNT_SPECS[@]}" -gt 0 ]; then
        for mount_spec in "${RECOVERY_MOUNT_SPECS[@]}"; do
          IFS=$'\t' read -r expected_device expected_mount_point <<< "$mount_spec"
          if [ "${device/\/dev\/rdisk/\/dev\/disk}" = "$expected_device" ] && [ "$mount_point" = "$expected_mount_point" ]; then
            matched=1
          fi
        done
      fi
      [ "$matched" -eq 1 ] || return 1
      [ "${#MANAGED_WORKER_SPECS[@]}" -lt 128 ] || return 1
      MANAGED_WORKER_SPECS+=("$row")
    done
  fi

  # Reconstruct legacy journals and detect additional workers for recorded mounts.
  # Missing saved identities alone must never be treated as proof of exit.
  if [ "${#RECOVERY_MOUNT_SPECS[@]}" -gt 0 ]; then
    if ! inventory="$(/bin/ps -axww -o pid=,comm=)"; then
      echo "Error: worker candidate inventory is unavailable; uninstall recovery is deferred." >&2
      return 1
    fi
    while IFS= read -r row; do
        [ -n "$row" ] || continue
        read -r pid executable <<< "$row"
        [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
        if [ -z "$executable" ]; then
          if /bin/kill -0 "$pid" 2>/dev/null; then
            echo "Error: live process $pid has no executable identity; uninstall recovery is deferred." >&2
            return 1
          fi
          continue
        fi
        is_managed_ntfs3g_path "$executable" || continue
        if inspect_process "$pid"; then
          :
        else
          status=$?
          [ "$status" -eq 2 ] || return "$status"
          if /bin/kill -0 "$pid" 2>/dev/null; then
            echo "Error: process $pid has uncertain identity; uninstall recovery is deferred." >&2
            return 1
          fi
          continue
        fi
        is_managed_ntfs3g_path "$PROCESS_COMM" || continue
        trusted_executable "$PROCESS_COMM" || return 1
        worker_command_is_managed_shape "$PROCESS_COMMAND" && [ "$WORKER_EXECUTABLE" = "$PROCESS_COMM" ] || return 1
        matched=0
        for mount_spec in "${RECOVERY_MOUNT_SPECS[@]}"; do
          IFS=$'\t' read -r expected_device expected_mount_point <<< "$mount_spec"
          if worker_command_matches_mount "$PROCESS_COMMAND" "$expected_device" "$expected_mount_point"; then
            matched=1
            break
          fi
        done
        [ "$matched" -eq 1 ] || continue
        found=0
        if [ "${#MANAGED_WORKER_SPECS[@]}" -gt 0 ]; then
          for known in "${MANAGED_WORKER_SPECS[@]}"; do
            IFS=$'\t' read -r known_pid known_device known_mount known_start known_index <<< "$known"
            if [ "$known_pid" = "$pid" ] && [ "$known_start" = "$PROCESS_START_ID" ]; then found=1; break; fi
          done
        fi
        [ "$found" -eq 0 ] || continue
        index=0
        while [ "${NTFS3G_PATHS[$index]}" != "$PROCESS_COMM" ]; do index=$((index + 1)); done
        [ "${#MANAGED_WORKER_SPECS[@]}" -lt 128 ] || return 1
        MANAGED_WORKER_SPECS+=("$pid"$'\t'"$WORKER_DEVICE"$'\t'"$WORKER_MOUNT_POINT"$'\t'"$PROCESS_START_ID"$'\t'"$index")
    done <<< "$inventory"
  fi
  stop_owned_ntfs3g_workers 1
}

restore_recovered_uninstall_runtime() {
  local status=0
  local recovery_status=0
  local service_ready=1
  local livejob_ready=1
  local agent_ready=1

  [ "$INTERRUPTED_TRANSACTION_RECOVERED" -eq 1 ] || return 0
  validate_uninstall_transaction || return 1
  [ "$(<"$UNINSTALL_TRANSACTION_STATE")" = "recovered" ] || return 1
  if [ "$TARGET_ROOT" != "/" ]; then
    /bin/rm -rf "$UNINSTALL_TRANSACTION_ROOT"
    INTERRUPTED_TRANSACTION_RECOVERED=0
    return 0
  fi
  verify_uninstall_recovery_workers || return 1
  if [ "$SERVICE_WAS_LOADED" -eq 1 ]; then
    validate_daemon_recovery_configuration || service_ready=0
    if [ "$service_ready" -eq 1 ]; then
      /bin/launchctl enable system/com.ntfsaccess.mountd || service_ready=0
    fi
    if [ "$service_ready" -eq 1 ]; then
      if launchctl_service_state system/com.ntfsaccess.mountd; then
        :
      else
        status=$?
        if [ "$status" -eq 1 ]; then
          /bin/launchctl bootstrap system "$DAEMON_PLIST" || service_ready=0
        else
          service_ready=0
        fi
      fi
    fi
    if [ "$service_ready" -eq 1 ]; then
      /bin/launchctl kickstart -k system/com.ntfsaccess.mountd >/dev/null 2>&1 || true
      wait_for_service_running com.ntfsaccess.mountd "$DAEMON_EXECUTABLE" || service_ready=0
    fi
    if [ "$service_ready" -eq 1 ]; then
      restore_journaled_mounts || service_ready=0
    fi
    [ "$service_ready" -eq 1 ] || recovery_status=1
  elif [ "${#RECOVERY_MOUNT_SPECS[@]}" -gt 0 ]; then
    echo "Error: interrupted uninstall recorded active mounts without a loaded recovery daemon." >&2
    recovery_status=1
  fi
  restore_recorded_disabled_state system com.ntfsaccess.mountd "$SERVICE_WAS_DISABLED" \
    || recovery_status=1

  if [ "$LIVEJOB_WAS_LOADED" -eq 1 ]; then
    trusted_root_owned_path "$LIVEJOB_PLIST" && trusted_executable "$LIVEJOB_RUNNER" || livejob_ready=0
    if [ "$livejob_ready" -eq 1 ]; then
      /bin/launchctl enable system/com.ntfsaccess.livejob || livejob_ready=0
    fi
    if [ "$livejob_ready" -eq 1 ]; then
      if launchctl_service_state system/com.ntfsaccess.livejob; then
        :
      else
        status=$?
        if [ "$status" -eq 1 ]; then
          /bin/launchctl bootstrap system "$LIVEJOB_PLIST" || livejob_ready=0
          if [ "$livejob_ready" -eq 1 ] \
              && ! launchctl_service_state system/com.ntfsaccess.livejob; then
            echo "Error: live-job service did not register after bootstrap." >&2
            livejob_ready=0
          fi
        else
          livejob_ready=0
        fi
      fi
    fi
    [ "$livejob_ready" -eq 1 ] || recovery_status=1
  fi
  restore_recorded_disabled_state system com.ntfsaccess.livejob "$LIVEJOB_WAS_DISABLED" \
    || recovery_status=1

  if [[ "$CONSOLE_UID" =~ ^[0-9]+$ ]] && [ "$CONSOLE_UID" != "0" ]; then
    if [ "$AGENT_WAS_LOADED" -eq 1 ]; then
      trusted_root_owned_path "$AGENT_PLIST" && trusted_executable "$LEGACY_DAEMON_EXECUTABLE" || agent_ready=0
      if [ "$agent_ready" -eq 1 ]; then
        /bin/launchctl enable "gui/$CONSOLE_UID/com.ntfsaccess.menu" || agent_ready=0
      fi
      if [ "$agent_ready" -eq 1 ]; then
        if launchctl_service_state "gui/$CONSOLE_UID/com.ntfsaccess.menu"; then
          :
        else
          status=$?
          if [ "$status" -eq 1 ]; then
            /bin/launchctl bootstrap "gui/$CONSOLE_UID" "$AGENT_PLIST" || agent_ready=0
          else
            agent_ready=0
          fi
        fi
      fi
      if [ "$agent_ready" -eq 1 ]; then
        /bin/launchctl kickstart -k "gui/$CONSOLE_UID/com.ntfsaccess.menu" >/dev/null 2>&1 || true
        wait_for_agent_running "$CONSOLE_UID" || agent_ready=0
      fi
      [ "$agent_ready" -eq 1 ] || recovery_status=1
    elif [ "$MENU_WAS_RUNNING" -eq 1 ]; then
      /bin/launchctl asuser "$CONSOLE_UID" /usr/bin/open "$APP_PATH" >/dev/null 2>&1 \
        || recovery_status=1
    fi
    restore_recorded_disabled_state "gui/$CONSOLE_UID" com.ntfsaccess.menu "$AGENT_WAS_DISABLED" \
      || recovery_status=1
  fi
  [ "$recovery_status" -eq 0 ] || return 1
  INTERRUPTED_TRANSACTION_RECOVERED=0
  /bin/rm -rf "$UNINSTALL_TRANSACTION_ROOT"
}

wait_for_service_running() {
  local label="$1"
  local expected_executable="$2"
  local waited=0
  local output=""
  local pid=""
  local executable=""
  while [ "$waited" -lt 15 ]; do
    output="$(/bin/launchctl print "system/$label" 2>/dev/null)" || output=""
    pid="$(/usr/bin/awk '$1 == "pid" && $2 == "=" { print $3 }' <<< "$output")"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
      executable="$(/bin/ps -p "$pid" -o comm= 2>/dev/null)" || executable=""
      executable="${executable#"${executable%%[![:space:]]*}"}"
      [ "$executable" = "$expected_executable" ] && return 0
    fi
    /bin/sleep 1
    waited=$((waited + 1))
  done
  return 1
}

wait_for_agent_running() {
  local uid="$1"
  local waited=0
  local output=""
  local pid=""
  local executable=""
  while [ "$waited" -lt 15 ]; do
    output="$(/bin/launchctl print "gui/$uid/com.ntfsaccess.menu" 2>/dev/null)" || output=""
    pid="$(/usr/bin/awk '$1 == "pid" && $2 == "=" { print $3 }' <<< "$output")"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
      executable="$(/bin/ps -p "$pid" -o comm= 2>/dev/null)" || executable=""
      executable="${executable#"${executable%%[![:space:]]*}"}"
      [ "$executable" = "$LEGACY_DAEMON_EXECUTABLE" ] && return 0
    fi
    /bin/sleep 1
    waited=$((waited + 1))
  done
  return 1
}

restore_quarantined_payloads() {
  recover_interrupted_uninstall_transaction
}

recover_uninstall_failure() {
  local original_status="$1"
  local recovery_ok=1
  trap - ERR
  set +e
  restore_quarantined_payloads || recovery_ok=0
  [ "$recovery_ok" -eq 0 ] || restore_recovered_uninstall_runtime || recovery_ok=0

  if [ "$recovery_ok" -eq 1 ]; then
    echo "Error: uninstall failed; managed payloads and prior services were restored." >&2
  else
    echo "Error: uninstall failed and automatic recovery was incomplete; retained quarantine: $UNINSTALL_QUARANTINE" >&2
  fi
  exit "$original_status"
}

quiesce_managed_mounts() {
  local spec=""
  local device_node=""
  local mount_point=""
  local status=0

  if [ "${#MANAGED_MOUNT_SPECS[@]}" -gt 0 ]; then
    for spec in "${MANAGED_MOUNT_SPECS[@]}"; do
      IFS=$'\t' read -r device_node mount_point <<< "$spec"
      verify_mount_before_unmount "$device_node" "$mount_point" || {
        status=$?
        [ "$status" -eq 2 ] && continue
        return "$status"
      }
      if ! /sbin/umount "$mount_point"; then
        echo "Error: unable to unmount $device_node at $mount_point cleanly. Close files on the drive and retry uninstall." >&2
        return 1
      fi
    done
  fi
  ensure_no_active_managed_mounts
  stop_owned_mount_helpers
  stop_owned_ntfs3g_workers
}

quarantine_managed_payloads() {
  local path=""
  local destination=""
  local marker=""
  local index=0

  validate_uninstall_transaction
  for index in "${!UNINSTALL_MANAGED_PATHS[@]}"; do
    path="${UNINSTALL_MANAGED_PATHS[$index]}"
    [ -e "$path" ] || [ -L "$path" ] || continue
    case "$path" in
      "$UNINSTALL_TRANSACTION_ROOT" | "$UNINSTALL_TRANSACTION_ROOT"/*) continue ;;
    esac
    destination="$UNINSTALL_QUARANTINE/$index"
    marker="$UNINSTALL_TRANSACTION_ROOT/moved/$index"
    [ ! -e "$destination" ] && [ ! -L "$destination" ] || return 1
    [ ! -e "$marker" ] && [ ! -L "$marker" ] || return 1
    write_uninstall_transaction_value "$marker" "$path"
    /bin/mv "$path" "$destination" || return 1
    durably_sync_paths "$(/usr/bin/dirname "$path")" "$UNINSTALL_TRANSACTION_QUARANTINE"
  done
}

discard_uninstall_quarantine() {
  validate_uninstall_transaction || return 1
  [ "$(<"$UNINSTALL_TRANSACTION_STATE")" = "committed" ] || return 1
  /bin/rm -rf "$UNINSTALL_TRANSACTION_ROOT" || {
    echo "Warning: uninstall completed, but detached payload cleanup remains at $UNINSTALL_QUARANTINE" >&2
    return 0
  }
  /bin/rmdir "$LIVE_TESTS_SCRIPTS_ROOT" >/dev/null 2>&1 || true
  /bin/rmdir "$LIVE_TESTS_ROOT" >/dev/null 2>&1 || true
  /bin/rmdir "$APP_SUPPORT" >/dev/null 2>&1 || true
}

if [ "$ACTION" = "--recover-only" ]; then
  validate_alternate_root_ancestors
  validate_app_support_path
  if [ -e "$UNINSTALL_TRANSACTION_ROOT" ] || [ -L "$UNINSTALL_TRANSACTION_ROOT" ]; then
    [ "$TARGET_ROOT" != "/" ] || require_lifecycle_tools
    recover_interrupted_uninstall_transaction
    restore_recovered_uninstall_runtime
  fi
  echo "NTFS Access interrupted uninstall recovery completed for $TARGET_ROOT"
  exit 0
fi

if [ "$TARGET_ROOT" = "/" ]; then
  validate_alternate_root_ancestors
  validate_app_support_path
  recover_interrupted_uninstall_transaction
  restore_recovered_uninstall_runtime
  recover_or_reject_upgrade_transaction_before_uninstall
  preflight_uninstall
  prepare_uninstall_transaction
  trap 'recover_uninstall_failure $?' ERR
  write_managed_mount_journal
  write_uninstall_transaction_value "$UNINSTALL_TRANSACTION_STATE" quiescing

  stop_existing_menu_app
  if [ "$SERVICE_WAS_LOADED" -eq 1 ]; then
    /bin/launchctl bootout system "$DAEMON_PLIST" >/dev/null 2>&1 || true
    /bin/launchctl bootout system/com.ntfsaccess.mountd >/dev/null 2>&1 || true
    wait_for_service_unloaded com.ntfsaccess.mountd
  fi
  quiesce_managed_mounts

  if [ "$LIVEJOB_WAS_LOADED" -eq 1 ]; then
    /bin/launchctl bootout system "$LIVEJOB_PLIST" >/dev/null 2>&1 || true
    /bin/launchctl bootout system/com.ntfsaccess.livejob >/dev/null 2>&1 || true
    wait_for_service_unloaded com.ntfsaccess.livejob
  fi

  if [ "$AGENT_WAS_LOADED" -eq 1 ]; then
    /bin/launchctl bootout "gui/$CONSOLE_UID" "$AGENT_PLIST" >/dev/null 2>&1 || true
    if launchctl_service_state "gui/$CONSOLE_UID/com.ntfsaccess.menu"; then
      echo "Error: NTFS Access menu agent remained loaded during uninstall." >&2
      false
    else
      agent_status=$?
      [ "$agent_status" -eq 1 ] || false
    fi
  fi
else
  validate_alternate_root_ancestors
  validate_app_support_path
  recover_interrupted_uninstall_transaction
  restore_recovered_uninstall_runtime
  recover_or_reject_upgrade_transaction_before_uninstall
  validate_removable_payloads
  prepare_uninstall_transaction
  trap 'recover_uninstall_failure $?' ERR
  write_uninstall_transaction_value "$UNINSTALL_TRANSACTION_STATE" quiescing
fi

quarantine_managed_payloads
write_uninstall_transaction_value "$UNINSTALL_TRANSACTION_STATE" quarantined
write_uninstall_transaction_value "$UNINSTALL_TRANSACTION_STATE" committed
trap - ERR
discard_uninstall_quarantine

echo "NTFS Access uninstalled from $TARGET_ROOT"
