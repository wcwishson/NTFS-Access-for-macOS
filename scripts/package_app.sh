#!/bin/bash
set -euo pipefail
readonly TRUSTED_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
export PATH="$TRUSTED_PATH"
export LC_ALL=C
export LANG=C
unset BASH_ENV ENV CDPATH GLOBIGNORE PERL5OPT PERL5LIB PERLLIB RUBYOPT RUBYLIB
unset DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH DYLD_FRAMEWORK_PATH
unset DYLD_FALLBACK_LIBRARY_PATH DYLD_FALLBACK_FRAMEWORK_PATH LD_LIBRARY_PATH

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
export COPYFILE_DISABLE=1

strip_metadata() {
  local target_path="$1"
  /usr/bin/find "$target_path" -exec /usr/bin/xattr -d com.apple.provenance {} + >/dev/null 2>&1 || true
  /usr/bin/xattr -cr "$target_path" 2>/dev/null || true
}

APP_DIR="$ROOT_DIR/dist/NTFS Access.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
RUNTIME="$ROOT_DIR/dist/PrivilegedRuntime"
TOOLCHAIN_DIR="$ROOT_DIR/dist/toolchain"
TOOLCHAIN_BIN_DIR="$TOOLCHAIN_DIR/bin"
TOOLCHAIN_SBIN_DIR="$TOOLCHAIN_DIR/sbin"
TOOLCHAIN_LIB_DIR="$TOOLCHAIN_DIR/lib"
TOOLCHAIN_LICENSE_DIR="$TOOLCHAIN_DIR/share/licenses/macfuse"
SOURCE_TOOLCHAIN_OVERRIDE="${NTFSACCESS_SOURCE_TOOLCHAIN_ROOT:-}"
SOURCE_TOOLCHAIN_IS_EXPLICIT=0
if [[ -n "$SOURCE_TOOLCHAIN_OVERRIDE" ]]; then
  SOURCE_TOOLCHAIN_IS_EXPLICIT=1
fi
MANAGED_TOOLCHAIN_ROOT="${SOURCE_TOOLCHAIN_OVERRIDE:-/Library/NTFSAccess/toolchain}"
MANAGED_TOOLCHAIN_BIN_DIR="$MANAGED_TOOLCHAIN_ROOT/bin"
MANAGED_TOOLCHAIN_SBIN_DIR="$MANAGED_TOOLCHAIN_ROOT/sbin"
MANAGED_TOOLCHAIN_LIB_DIR="$MANAGED_TOOLCHAIN_ROOT/lib"
MANAGED_TOOLCHAIN_LICENSE_DIR="$MANAGED_TOOLCHAIN_ROOT/share/licenses/macfuse"
CANONICAL_RUNTIME_PREFIX="/Library/NTFSAccess/toolchain"
MACFUSE_FRAMEWORK_BINARY="/Library/Filesystems/macfuse.fs/Contents/Frameworks/MFMount.framework/Versions/A/MFMount"
MACFUSE_TEAM_ID="3T5GSNBU6W"
PACKAGE_MINIMUM_MACOS_VERSION="13.0"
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
LOCAL_CODESIGN_IDENTITY="${NTFSACCESS_LOCAL_CODESIGN_IDENTITY:-NTFS Access Local Signing}"
CODESIGN_IDENTITY="${NTFSACCESS_CODESIGN_IDENTITY:-}"

resolve_codesign_identity() {
  [[ -z "$CODESIGN_IDENTITY" ]] || return 0
  if /usr/bin/security find-certificate -c "$LOCAL_CODESIGN_IDENTITY" -p >/dev/null 2>&1; then
    CODESIGN_IDENTITY="$LOCAL_CODESIGN_IDENTITY"
  else
    CODESIGN_IDENTITY="-"
  fi
}

codesign_file() {
  /usr/bin/codesign --force --sign "$CODESIGN_IDENTITY" "$@"
}

codesign_hardened_file() {
  /usr/bin/codesign --force --options runtime --sign "$CODESIGN_IDENTITY" "$@"
}

binary_contains_literal() {
  local binary="$1"
  local literal="$2"
  /usr/bin/strings "$binary" | /usr/bin/grep -F "$literal" >/dev/null
}

validate_generation_aware_lowlevel_toolchain() {
  if ! binary_contains_literal "$TOOLCHAIN_BIN_DIR/ntfs-3g" "$CANONICAL_RUNTIME_PREFIX/lib/ntfs-3g"; then
    echo "Managed ntfs-3g does not contain the canonical runtime plugin path." >&2
    return 1
  fi
  if ! binary_contains_literal "$TOOLCHAIN_BIN_DIR/ntfs-3g" 'NTFSAccessLowLevelAdaptiveMtime=existing-open-v1'; then
    echo "Managed ntfs-3g is not the generation-aware low-level frontend." >&2
    return 1
  fi
  if ! binary_contains_literal "$TOOLCHAIN_BIN_DIR/ntfs-3g" 'NTFSAccessFinder=volume-rename-v1'; then
    echo "Managed ntfs-3g lacks Finder volume renaming." >&2
    return 1
  fi
  if ! binary_contains_literal "$TOOLCHAIN_BIN_DIR/ntfs-3g" 'NTFSAccessWritebackErrors=close-v1'; then
    echo "Managed ntfs-3g lacks writeback error reporting." >&2
    return 1
  fi
  if ! binary_contains_literal "$TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib" 'NTFSAccessDeviceSyncErrors=full-v1'; then
    echo "Managed NTFS library lacks device sync error reporting." >&2
    return 1
  fi
  if binary_contains_literal "$TOOLCHAIN_BIN_DIR/ntfs-3g" 'attr_timeout=10'; then
    echo "Rejected version-3 attribute cache marker found in managed ntfs-3g." >&2
    return 1
  fi
  if binary_contains_literal "$TOOLCHAIN_BIN_DIR/ntfs-3g" 'NTFSAccessAdaptiveMtime=existing-open-v1'; then
    echo "Rejected version-3 adaptive mtime marker found in managed ntfs-3g." >&2
    return 1
  fi
  if binary_contains_literal "$TOOLCHAIN_LIB_DIR/libfuse.2.dylib" 'NTFSAccessLinkAwareAttrTimeout=1'; then
    echo "Rejected link-aware libfuse marker found in managed library." >&2
    return 1
  fi
}

path_has_acl() {
  /bin/ls -lde "$1" 2>/dev/null | /usr/bin/awk 'NR > 1 { found = 1 } END { exit(found ? 0 : 1) }'
}

validate_protected_source_path() {
  local path="$1"
  local remaining=""
  local component=""
  local current="/"
  local owner=""
  local mode=""

  [[ "$path" == /* && "$path" != *"//"* && "$path" != *$'\n'* && "$path" != *$'\r'* ]] || {
    echo "Unsafe protected toolchain source path: $path" >&2
    return 1
  }
  remaining="${path#/}"
  while [[ -n "$remaining" ]]; do
    component="${remaining%%/*}"
    [[ -n "$component" && "$component" != "." && "$component" != ".." ]] || return 1
    current="${current%/}/$component"
    if [[ -L "$current" || ! -e "$current" ]]; then
      echo "Protected toolchain source is missing or symlinked: $current" >&2
      return 1
    fi
    owner="$(/usr/bin/stat -f '%u' "$current" 2>/dev/null || true)"
    mode="$(/usr/bin/stat -f '%Lp' "$current" 2>/dev/null || true)"
    if [[ "$owner" != "0" || ! "$mode" =~ ^[0-7]+$ ]] || (( (8#$mode & 022) != 0 )); then
      echo "Protected toolchain source has unsafe ownership or permissions: $current" >&2
      return 1
    fi
    if path_has_acl "$current"; then
      echo "Protected toolchain source has an ACL: $current" >&2
      return 1
    fi
    if [[ "$remaining" == */* ]]; then
      remaining="${remaining#*/}"
    else
      remaining=""
    fi
  done
}

validate_regular_source_file() {
  local path="$1"
  if [[ "$SOURCE_TOOLCHAIN_IS_EXPLICIT" -eq 1 ]]; then
    validate_private_toolchain_source_path "$path" || return 1
  else
    validate_protected_source_path "$path" || return 1
  fi
  if [[ ! -f "$path" || -L "$path" || "$(/usr/bin/stat -f '%l' "$path")" != "1" ]]; then
    echo "Protected toolchain source is not a single-link regular file: $path" >&2
    return 1
  fi
}

validate_private_toolchain_source_path() {
  local path="$1"
  local root="$MANAGED_TOOLCHAIN_ROOT"
  local expected_uid="$(/usr/bin/id -u)"
  local relative=""
  local remaining=""
  local component=""
  local current=""
  local owner=""
  local mode=""

  [[ "$root" == /* && "$root" != "/" && "$root" != *"//"* \
      && "$root" != *$'\n'* && "$root" != *$'\r'* \
      && "$root" != *"/../"* && "$root" != */.. \
      && "$root" != *"/./"* && "$root" != */. ]] || {
    echo "Unsafe explicit toolchain source root: $root" >&2
    return 1
  }
  case "$path" in
    "$root" | "$root"/*) ;;
    *)
      echo "Explicit toolchain source escaped its selected root: $path" >&2
      return 1
      ;;
  esac

  relative="${path#"$root"}"
  relative="${relative#/}"
  current="$root"
  remaining="$relative"
  while :; do
    if [[ -L "$current" || ! -e "$current" ]]; then
      echo "Explicit toolchain source is missing or symlinked: $current" >&2
      return 1
    fi
    owner="$(/usr/bin/stat -f '%u' "$current" 2>/dev/null || true)"
    mode="$(/usr/bin/stat -f '%Lp' "$current" 2>/dev/null || true)"
    if [[ "$owner" != "$expected_uid" || ! "$mode" =~ ^[0-7]+$ ]] \
        || (( (8#$mode & 022) != 0 )); then
      echo "Explicit toolchain source has unsafe ownership or permissions: $current" >&2
      return 1
    fi
    if path_has_acl "$current"; then
      echo "Explicit toolchain source has an ACL: $current" >&2
      return 1
    fi
    [[ -n "$remaining" ]] || break
    component="${remaining%%/*}"
    [[ -n "$component" && "$component" != "." && "$component" != ".." ]] || return 1
    current="${current%/}/$component"
    if [[ "$remaining" == */* ]]; then
      remaining="${remaining#*/}"
    else
      remaining=""
    fi
  done
}

validate_managed_toolchain_marker() {
  local marker_path="$MANAGED_TOOLCHAIN_ROOT/.ntfsaccess-managed-toolchain"

  validate_regular_source_file "$marker_path" || return 1
  if [[ "$(/bin/cat "$marker_path")" != "$MANAGED_MARKER_CONTENT" ]]; then
    echo "Managed NTFS toolchain provenance marker is invalid." >&2
    return 1
  fi
}

dependency_count() {
  local path="$1"
  local expected="$2"
  /usr/bin/otool -L "$path" | /usr/bin/awk -v expected="$expected" '/compatibility version/ && $1 == expected { found = 1 } END { print found ? 1 : 0 }'
}

rewrite_required_dependency() {
  local path="$1"
  local desired="$2"
  shift 2
  local desired_count=""
  local old_dependency=""
  local old_count=""
  local matched_old=""

  desired_count="$(dependency_count "$path" "$desired")" || return 1
  [[ "$desired_count" =~ ^[0-9]+$ && "$desired_count" -le 1 ]] || return 1
  for old_dependency in "$@"; do
    old_count="$(dependency_count "$path" "$old_dependency")" || return 1
    [[ "$old_count" =~ ^[0-9]+$ && "$old_count" -le 1 ]] || return 1
    if [[ "$old_count" -eq 1 ]]; then
      [[ -z "$matched_old" ]] || {
        echo "Multiple competing dependency locations in $path" >&2
        return 1
      }
      matched_old="$old_dependency"
    fi
  done
  if [[ "$desired_count" -eq 1 && -z "$matched_old" ]]; then
    return 0
  fi
  if [[ "$desired_count" -ne 0 || -z "$matched_old" ]]; then
    echo "Required dependency is missing or ambiguous: $path -> $desired" >&2
    return 1
  fi
  /usr/bin/install_name_tool -change "$matched_old" "$desired" "$path"
  [[ "$(dependency_count "$path" "$desired")" == "1" && "$(dependency_count "$path" "$matched_old")" == "0" ]] || {
    echo "Dependency rewrite did not take effect: $path -> $desired" >&2
    return 1
  }
}

ensure_dylib_id() {
  local path="$1"
  local desired="$2"
  shift 2
  local current=""
  local allowed=""

  current="$(/usr/bin/otool -D "$path" | /usr/bin/awk 'NR == 2 { print }')" || return 1
  [[ "$current" != "$desired" ]] || return 0
  for allowed in "$@"; do
    if [[ "$current" == "$allowed" ]]; then
      /usr/bin/install_name_tool -id "$desired" "$path"
      [[ "$(/usr/bin/otool -D "$path" | /usr/bin/awk 'NR == 2 { print }')" == "$desired" ]] || return 1
      return 0
    fi
  done
  echo "Unexpected dylib install name: $path -> $current" >&2
  return 1
}

require_arm64_macho() {
  local path="$1"
  local architectures=""
  architectures="$(/usr/bin/lipo -archs "$path" 2>/dev/null)" || {
    echo "Packaged runtime is not a Mach-O file: $path" >&2
    return 1
  }
  [[ "$architectures" == "arm64" ]] || {
    echo "Packaged runtime must be arm64-only: $path ($architectures)" >&2
    return 1
  }
}

require_macho_contains_arm64() {
  local path="$1"
  local architectures=""
  architectures="$(/usr/bin/lipo -archs "$path" 2>/dev/null)" || return 1
  case " $architectures " in
    *" arm64 "*) ;;
    *)
      echo "Packaged dependency lacks arm64: $path ($architectures)" >&2
      return 1
      ;;
  esac
}

require_universal_macho() {
  local path="$1"
  local architectures=""
  architectures="$(/usr/bin/lipo -archs "$path" 2>/dev/null)" || return 1
  case " $architectures " in
    *" arm64 "*) ;;
    *) return 1 ;;
  esac
  case " $architectures " in
    *" x86_64 "*) ;;
    *) return 1 ;;
  esac
  [[ "$(/usr/bin/wc -w <<< "$architectures" | /usr/bin/tr -d ' ')" == "2" ]] || {
    echo "Packaged libfuse has unexpected architectures: $path ($architectures)" >&2
    return 1
  }
}

macos_version_is_at_most() {
  local actual="$1"
  local maximum="$2"
  local actual_major=""
  local actual_minor=""
  local actual_patch=""
  local maximum_major=""
  local maximum_minor=""
  local maximum_patch=""

  [[ "$actual" =~ ^[0-9]+(\.[0-9]+){0,2}$ \
      && "$maximum" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || return 1
  IFS=. read -r actual_major actual_minor actual_patch <<< "$actual"
  IFS=. read -r maximum_major maximum_minor maximum_patch <<< "$maximum"
  actual_minor="${actual_minor:-0}"
  actual_patch="${actual_patch:-0}"
  maximum_minor="${maximum_minor:-0}"
  maximum_patch="${maximum_patch:-0}"

  if (( 10#$actual_major != 10#$maximum_major )); then
    (( 10#$actual_major < 10#$maximum_major ))
  elif (( 10#$actual_minor != 10#$maximum_minor )); then
    (( 10#$actual_minor < 10#$maximum_minor ))
  else
    (( 10#$actual_patch <= 10#$maximum_patch ))
  fi
}

require_compatible_macos_deployment_target() {
  local path="$1"
  local architectures=""
  local architecture=""
  local deployment_target=""

  architectures="$(/usr/bin/lipo -archs "$path" 2>/dev/null)" || return 1
  for architecture in $architectures; do
    deployment_target="$(/usr/bin/vtool -show-build -arch "$architecture" "$path" | /usr/bin/awk '$1 == "minos" { print $2; exit }')" || return 1
    if ! macos_version_is_at_most "$deployment_target" "$PACKAGE_MINIMUM_MACOS_VERSION"; then
      echo "Packaged runtime requires a newer macOS release than $PACKAGE_MINIMUM_MACOS_VERSION: $path ($architecture $deployment_target)" >&2
      return 1
    fi
  done
}

validate_packaged_toolchain_artifact() {
  local path="$1"
  local relative_path="$2"
  local dependency=""
  local dylib_id=""
  local saw_libntfs=0
  local saw_libfuse=0
  local resolved=""
  local requirement="=anchor apple generic and certificate leaf[subject.OU] = \"$MACFUSE_TEAM_ID\" and identifier \"io.macfuse.frameworks.mount\""

  if [[ "$relative_path" == "lib/libfuse.2.dylib" ]]; then
    require_universal_macho "$path" || return 1
  else
    require_arm64_macho "$path" || return 1
  fi
  require_compatible_macos_deployment_target "$path" || return 1
  if /usr/bin/otool -l "$path" | /usr/bin/awk '$1 == "cmd" && $2 == "LC_RPATH" { found = 1 } END { exit(found ? 0 : 1) }'; then
    echo "Packaged runtime contains an LC_RPATH: $path" >&2
    return 1
  fi
  if [[ "$relative_path" == lib/*.dylib ]]; then
    dylib_id="$(/usr/bin/otool -D "$path" | /usr/bin/awk 'NR == 2 { print }')"
    case "$relative_path:$dylib_id" in
      "lib/libntfs-3g.89.dylib:@loader_path/libntfs-3g.89.dylib" | \
      "lib/libfuse.2.dylib:/usr/local/lib/libfuse.2.dylib") ;;
      *)
        echo "Packaged library has an invalid install name: $relative_path -> $dylib_id" >&2
        return 1
        ;;
    esac
  fi
  while IFS= read -r dependency; do
    [[ -n "$dependency" ]] || continue
    [[ "$dependency" != "$dylib_id" ]] || continue
    case "$dependency" in
      /usr/lib/* | /System/Library/*) ;;
      @loader_path/../lib/libntfs-3g.89.dylib)
        [[ "$relative_path" == bin/* || "$relative_path" == sbin/* ]] || return 1
        resolved="$TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib"
        [[ -f "$resolved" && ! -L "$resolved" ]] || return 1
        require_arm64_macho "$resolved" || return 1
        saw_libntfs=1
        ;;
      @loader_path/../lib/libfuse.2.dylib)
        [[ "$relative_path" == "bin/ntfs-3g" ]] || return 1
        resolved="$TOOLCHAIN_LIB_DIR/libfuse.2.dylib"
        [[ -f "$resolved" && ! -L "$resolved" ]] || return 1
        require_macho_contains_arm64 "$resolved" || return 1
        saw_libfuse=1
        ;;
      "$MACFUSE_FRAMEWORK_BINARY")
        [[ "$relative_path" == "lib/libfuse.2.dylib" ]] || return 1
        validate_protected_source_path "$dependency" || return 1
        /usr/bin/codesign --verify --strict --verbose=2 -R "$requirement" "$dependency" || return 1
        case " $(/usr/bin/lipo -archs "$dependency") " in
          *" arm64 "*) ;;
          *) return 1 ;;
        esac
        ;;
      @loader_path/* | @rpath/* | @executable_path/* | /usr/local/*)
        echo "Packaged runtime contains a malformed or unsafe dependency: $path -> $dependency" >&2
        return 1
        ;;
      *)
        echo "Packaged runtime contains an untrusted dependency: $path -> $dependency" >&2
        return 1
        ;;
    esac
  done < <(/usr/bin/otool -L "$path" | /usr/bin/awk '/compatibility version/ { print $1 }' | /usr/bin/sort -u)

  if [[ "$relative_path" != lib/*.dylib && "$saw_libntfs" -ne 1 ]]; then
    echo "Packaged NTFS tool does not link bundled libntfs-3g: $path" >&2
    return 1
  fi
  if [[ "$relative_path" == "bin/ntfs-3g" && "$saw_libfuse" -ne 1 ]]; then
    echo "Packaged ntfs-3g does not link bundled libfuse: $path" >&2
    return 1
  fi
  if [[ "$relative_path" == "lib/libfuse.2.dylib" ]]; then
    /usr/bin/codesign --verify --strict --verbose=2 "$path"
  else
    /usr/bin/codesign --verify --strict --verbose=2 "$path"
  fi
}

copy_toolchain_binary() {
  local source_dir="$1"
  local target_dir="$2"
  local binary="$3"
  local source_path="$source_dir/$binary"
  local target_path="$target_dir/$binary"

  if [[ ! -x "$source_path" ]]; then
    echo "Required NTFS tool not found: $source_path" >&2
    exit 66
  fi
  validate_regular_source_file "$source_path" || exit 66
  /usr/bin/codesign --verify --strict --verbose=2 "$source_path" || exit 66
  /usr/bin/ditto --noextattr --noqtn "$source_path" "$target_path"
  /bin/chmod 755 "$target_path"
}

copy_toolchain_file() {
  local source_path="$1"
  local target_path="$2"
  local mode="$3"
  validate_regular_source_file "$source_path" || exit 66
  if [[ "$mode" == "755" ]]; then
    /usr/bin/codesign --verify --strict --verbose=2 "$source_path" || exit 66
  fi
  /usr/bin/ditto --noextattr --noqtn "$source_path" "$target_path"
  /bin/chmod "$mode" "$target_path"
}

main() {
resolve_codesign_identity
"$ROOT_DIR/scripts/build.sh"

/bin/rm -rf "$APP_DIR" "$RUNTIME" "$TOOLCHAIN_DIR"
/bin/mkdir -p "$RUNTIME/Contents/MacOS"
/bin/mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$HELPERS_DIR" "$TOOLCHAIN_BIN_DIR" "$TOOLCHAIN_SBIN_DIR" "$TOOLCHAIN_LIB_DIR" "$TOOLCHAIN_LICENSE_DIR"

if [[ "$SOURCE_TOOLCHAIN_IS_EXPLICIT" -eq 1 ]]; then
  validate_private_toolchain_source_path "$MANAGED_TOOLCHAIN_ROOT" || exit 66
else
  validate_protected_source_path "$MANAGED_TOOLCHAIN_ROOT" || exit 66
fi
validate_managed_toolchain_marker || exit 66

/usr/bin/ditto --noextattr --noqtn "$ROOT_DIR/.build/release/NTFSMenuApp" "$MACOS_DIR/NTFSMenuApp"
/bin/chmod 755 "$MACOS_DIR/NTFSMenuApp"
if binary_contains_literal "$MACOS_DIR/NTFSMenuApp" '/Users/'; then
  echo "Refusing to package NTFSMenuApp with an embedded local build path." >&2
  exit 1
fi
# The protected binary keeps its historical filename for the filesystem wrapper,
# privacy attribution and in-flight installer rollback. Its Swift target is mountd.
for binary in mountd ntfsaccessctl newfs_ntfsaccess; do
  target="$RUNTIME/Contents/MacOS/$binary"
  if [[ "$binary" == mountd ]]; then target="$RUNTIME/Contents/MacOS/NTFSMenuApp"; fi
  /usr/bin/install -m 755 "$ROOT_DIR/.build/release/$binary" "$target"
  require_arm64_macho "$target"
  if binary_contains_literal "$target" '/Users/'; then
    echo "Local build path in $binary." >&2
    exit 1
  fi
done

/usr/bin/ditto --noextattr --noqtn "$ROOT_DIR/Sources/NTFSMenuApp/Resources/MenuBarIdle.pdf" "$RESOURCES_DIR/MenuBarIdle.pdf"
/usr/bin/ditto --noextattr --noqtn "$ROOT_DIR/Sources/NTFSMenuApp/Resources/MenuBarDegraded.pdf" "$RESOURCES_DIR/MenuBarDegraded.pdf"
/usr/bin/ditto --noextattr --noqtn "$ROOT_DIR/Sources/NTFSMenuApp/Resources/MenuBarError.pdf" "$RESOURCES_DIR/MenuBarError.pdf"
/usr/bin/swift "$ROOT_DIR/scripts/generate_app_icon.swift" >/dev/null
/usr/bin/ditto --noextattr --noqtn "$ROOT_DIR/Sources/NTFSMenuApp/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

copy_toolchain_file "$MANAGED_TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib" "$TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib" 755
copy_toolchain_file "$MANAGED_TOOLCHAIN_LIB_DIR/libfuse.2.dylib" "$TOOLCHAIN_LIB_DIR/libfuse.2.dylib" 755
copy_toolchain_file "$MANAGED_TOOLCHAIN_LICENSE_DIR/License.rtf" "$TOOLCHAIN_LICENSE_DIR/License.rtf" 644
copy_toolchain_file "$MANAGED_TOOLCHAIN_ROOT/.ntfsaccess-managed-toolchain" "$TOOLCHAIN_DIR/.ntfsaccess-managed-toolchain" 644
/usr/bin/cmp -s "$MANAGED_TOOLCHAIN_LIB_DIR/libfuse.2.dylib" "$TOOLCHAIN_LIB_DIR/libfuse.2.dylib" || {
  echo "Copied libfuse does not preserve the authenticated managed-toolchain bytes." >&2
  exit 1
}

for binary in ntfs-3g ntfs-3g.probe ntfsfix; do
  copy_toolchain_binary "$MANAGED_TOOLCHAIN_BIN_DIR" "$TOOLCHAIN_BIN_DIR" "$binary"
done

for binary in mkntfs ntfslabel; do
  copy_toolchain_binary "$MANAGED_TOOLCHAIN_SBIN_DIR" "$TOOLCHAIN_SBIN_DIR" "$binary"
done

for path in \
  "$TOOLCHAIN_BIN_DIR/ntfs-3g" \
  "$TOOLCHAIN_BIN_DIR/ntfs-3g.probe" \
  "$TOOLCHAIN_BIN_DIR/ntfsfix" \
  "$TOOLCHAIN_SBIN_DIR/mkntfs" \
  "$TOOLCHAIN_SBIN_DIR/ntfslabel"; do
  rewrite_required_dependency \
    "$path" \
    '@loader_path/../lib/libntfs-3g.89.dylib' \
    "$MANAGED_TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib"
done
rewrite_required_dependency \
  "$TOOLCHAIN_BIN_DIR/ntfs-3g" \
  '@loader_path/../lib/libfuse.2.dylib' \
  /usr/local/lib/libfuse.2.dylib
ensure_dylib_id \
  "$TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib" \
  '@loader_path/libntfs-3g.89.dylib' \
  "$MANAGED_TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib"
validate_generation_aware_lowlevel_toolchain || exit 1

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>NTFS Access</string>
  <key>CFBundleDisplayName</key>
  <string>NTFS Access</string>
  <key>CFBundleIdentifier</key>
  <string>com.ntfsaccess.menu</string>
  <key>CFBundleVersion</key>
  <string>1.0.6</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.6</string>
  <key>CFBundleExecutable</key>
  <string>NTFSMenuApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
</dict>
</plist>
PLIST

/usr/bin/find "$APP_DIR" \( -name '._*' -o -name '.DS_Store' \) -delete
strip_metadata "$APP_DIR"

echo "Codesigning identity: $CODESIGN_IDENTITY"

codesign_file "$TOOLCHAIN_LIB_DIR/libntfs-3g.89.dylib"
codesign_file "$TOOLCHAIN_LIB_DIR/libfuse.2.dylib"
for binary in ntfs-3g ntfs-3g.probe ntfsfix; do
  codesign_file "$TOOLCHAIN_BIN_DIR/$binary"
done
for binary in mkntfs ntfslabel; do
  codesign_file "$TOOLCHAIN_SBIN_DIR/$binary"
done

for relative_path in \
  bin/ntfs-3g \
  bin/ntfs-3g.probe \
  bin/ntfsfix \
  sbin/mkntfs \
  sbin/ntfslabel \
  lib/libntfs-3g.89.dylib \
  lib/libfuse.2.dylib; do
  validate_packaged_toolchain_artifact "$TOOLCHAIN_DIR/$relative_path" "$relative_path"
  if binary_contains_literal "$TOOLCHAIN_DIR/$relative_path" '/Users/'; then
    echo "Refusing to package $relative_path with an embedded local build path." >&2
    exit 1
  fi
done
/usr/bin/cmp -s "$MANAGED_TOOLCHAIN_LICENSE_DIR/License.rtf" "$TOOLCHAIN_LICENSE_DIR/License.rtf" || {
  echo "Packaged macFUSE license does not preserve the authenticated source bytes." >&2
  exit 1
}
/usr/bin/cmp -s "$MANAGED_TOOLCHAIN_ROOT/.ntfsaccess-managed-toolchain" "$TOOLCHAIN_DIR/.ntfsaccess-managed-toolchain" || {
  echo "Packaged toolchain provenance marker changed during packaging." >&2
  exit 1
}

# Exclude only the dashboard target. Any change to the service, shared code,
# CLI, runtime policy or installer must use a full, authorized package.
engine_id="$(
  { /usr/bin/find Sources Packaging -type f ! -path 'Sources/NTFSMenuApp/*' ! -name '.DS_Store' ! -name '._*'
    printf '%s\n' Package.swift scripts/build.sh scripts/package_app.sh scripts/package_pkg.sh
  } | /usr/bin/sort | while IFS= read -r file; do /usr/bin/shasum -a 256 "$file"; done |
    /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}'
)"
[[ "$engine_id" =~ ^[0-9a-f]{64}$ ]] || exit 1
/usr/bin/plutil -insert NTFSAccessEngineID -string "$engine_id" "$CONTENTS_DIR/Info.plist"
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$CONTENTS_DIR/Info.plist")"
version="${NTFSACCESS_DASHBOARD_VERSION:-$version}"
[[ "$version" =~ ^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$ ]] || exit 1
for field in CFBundleVersion CFBundleShortVersionString; do
  /usr/bin/plutil -replace "$field" -string "$version" "$CONTENTS_DIR/Info.plist"
done
require_arm64_macho "$MACOS_DIR/NTFSMenuApp"
codesign_hardened_file "$APP_DIR"
/usr/bin/codesign --verify --deep --strict "$APP_DIR"
dashboard_hash="$(/usr/bin/codesign -dvvv "$APP_DIR" 2>&1 | /usr/bin/awk -F= '$1=="CDHash" {print $2}' | /usr/bin/xxd -r -p | /usr/bin/base64)"
[[ -n "$dashboard_hash" ]] || exit 1
/bin/cp "$CONTENTS_DIR/Info.plist" "$RUNTIME/Contents/Info.plist"
# PackageKit resolves upgrade-bundle entries by identifier. Reusing the
# dashboard's ID merges one of the two trees with the legacy installation.
/usr/bin/plutil -replace CFBundleIdentifier -string com.ntfsaccess.mountd "$RUNTIME/Contents/Info.plist"
/usr/bin/plutil -remove CFBundleIconFile "$RUNTIME/Contents/Info.plist"
/usr/bin/plutil -insert NTFSAccessEdition -string Full "$RUNTIME/Contents/Info.plist"
/usr/bin/plutil -insert NTFSAccessDashboardHash -data "$dashboard_hash" "$RUNTIME/Contents/Info.plist"
codesign_hardened_file "$RUNTIME/Contents/MacOS/ntfsaccessctl"
codesign_hardened_file "$RUNTIME/Contents/MacOS/newfs_ntfsaccess"
codesign_hardened_file "$RUNTIME"
/usr/bin/codesign --verify --deep --strict "$RUNTIME"
echo "Packaged app: $APP_DIR"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
