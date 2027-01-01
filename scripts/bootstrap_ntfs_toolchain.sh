#!/bin/bash
set -euo pipefail
readonly TRUSTED_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
export PATH="$TRUSTED_PATH"
export LC_ALL=C
export LANG=C

DEFAULT_PREFIX="/Library/NTFSAccess/toolchain"
RUNTIME_PREFIX="$DEFAULT_PREFIX"
DEFAULT_REF="d3ace19838ce37cfde55294e76841e6d2f393f9e"
DEFAULT_SOURCE_SHA256="0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84"
DEFAULT_URL_BASE="https://codeload.github.com/tuxera/ntfs-3g/tar.gz"
MACFUSE_LIBRARY_REF="5c08befc7090bbe7f7c666dc2941aaba9e8537de"
MACFUSE_LIBRARY_SOURCE_SHA256="ed4e172fedca0116113898ca484ba18e74970f48fa43a0a9129e9726a766c1d4"
MACFUSE_LIBRARY_URL_BASE="https://codeload.github.com/macfuse/library/tar.gz"
MACFUSE_VENDOR_LIBRARY_SHA256="1aa7efa1c13265baead0d7e83591742af0bccf210fa0a6de364e28163a0dba15"
MACFUSE_VENDOR_UNSIGNED_SHA256="4789c225a5be5fcdf25062a8120d145ce9ed62910391197c01094d9604f52a1a"
MACFUSE_MINIMUM_MACOS_VERSION="13.0"
MACFUSE_REQUIRED_ARCHITECTURES=("x86_64" "arm64")
MACFUSE_EXPORTED_SYMBOLS_SHA256="5b7c8c93c7c7e1e876deca3b2a12aad587905052f43ceab4033729d804a4b450"
MACFUSE_EXPECTED_INSTALL_NAME="/usr/local/lib/libfuse.2.dylib"
MACFUSE_EXPECTED_COMPATIBILITY_VERSION="12.0.0"
MACFUSE_EXPECTED_CURRENT_VERSION="12.9.0"
SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && /bin/pwd -P)"
PINNED_DEVICE_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0001-pinned-device-fsname.patch"
PINNED_DEVICE_PATCH_SHA256="3180c05dfe954d6280d8ac7a30bb1dfe498dff08549175550a50983cc03c1c83"
PINNED_DESTDIR_INSTALL_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0002-destdir-safe-library-install.patch"
PINNED_DESTDIR_INSTALL_PATCH_SHA256="594f8942340b5f9c617d71296427b1d18c6925571e8631ee469098d8b8fe9abd"
PINNED_LOWLEVEL_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0025-generation-aware-lowlevel-adaptive-mtime.patch"
PINNED_LOWLEVEL_PATCH_SHA256="8f1ba9c3a29589ab0631233980b51f7bfbec18b9528405393cf903490e7ca4f3"
PINNED_LIBRARY_CORRECTNESS_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0027-library-correctness.patch"
PINNED_LIBRARY_CORRECTNESS_PATCH_SHA256="ed14c92be67434a89d1888b87df0609363a2f47c837a41f3458a7f05fc72fd26"
PINNED_XATTR_FALLBACK_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0028-darwin-xattr-fallback.patch"
PINNED_XATTR_FALLBACK_PATCH_SHA256="7d44951ed68ba8ddb13a6de0ce48cba53b18c634066a2d9403b24d1d983b6d83"
PINNED_LOOKUP_ERROR_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0029-lookup-error-cache.patch"
PINNED_LOOKUP_ERROR_PATCH_SHA256="7b714215d545294e352509f6529e82d0a758d758b2a0ce5ed01ca0bd5e6ab514"
PINNED_DIRECTORY_SYNC_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0030-lowlevel-directory-fsync.patch"
PINNED_DIRECTORY_SYNC_PATCH_SHA256="09c0b10bc3ea294805409576d1c5fa84dc2b57e2b34c253e9ef73aeb66aed51d"
PINNED_CREATION_TIME_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0034-darwin-creation-time.patch"
PINNED_CREATION_TIME_PATCH_SHA256="5f37461f351d0c06d90057614a49bad7e0c68307a94b34f6b438bc66877a10f3"
PINNED_WRITE_ERROR_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0035-lowlevel-write-error-propagation.patch"
PINNED_WRITE_ERROR_PATCH_SHA256="1135c6579fedd65b60632e5f07308574d9f1494706f0e985f3f4984be1707ece"
PINNED_UNICODE_LOOKUP_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0036-darwin-unicode-negative-cache.patch"
PINNED_UNICODE_LOOKUP_PATCH_SHA256="8de523d267cd747627d88f4da21ada499225636ddae4dbe957ff7d93f2aac730"
PINNED_WRITEBACK_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0037-lowlevel-writeback-errors.patch"
PINNED_WRITEBACK_PATCH_SHA256="e1a85b890746fe3a84431e75b797c394fbed74e1d05268587db8b4ed978a4220"
PINNED_DEVICE_SYNC_ERROR_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0038-darwin-device-sync-errors.patch"
PINNED_DEVICE_SYNC_ERROR_PATCH_SHA256="6b0ac441a6552d88899dd3d29a11177882aa1bf5a23e7fe35caf499f7631fb9c"
PINNED_VOLUME_RENAME_PATCH="$SCRIPT_DIR/../Patches/ntfs-3g/0039-darwin-volume-rename.patch"
PINNED_VOLUME_RENAME_PATCH_SHA256="bfaf784f26efbef97d739c4eac895565d0b6aa19892b67fb4a14034cb693f787"
MACFUSE_LIBRARY_SOURCE="/usr/local/lib/libfuse.2.dylib"
MACFUSE_LICENSE_SOURCE="/Library/Filesystems/macfuse.fs/Contents/Resources/License.rtf"
MACFUSE_BUNDLE="/Library/Filesystems/macfuse.fs"
MACFUSE_FRAMEWORKS_SOURCE="$MACFUSE_BUNDLE/Contents/Frameworks"
MACFUSE_MFMOUNT_SOURCE="$MACFUSE_FRAMEWORKS_SOURCE/MFMount.framework/Versions/A/MFMount"
MACFUSE_TEAM_ID="3T5GSNBU6W"
MANAGED_MARKER_NAME=".ntfsaccess-managed-toolchain"
LEGACY_VERSION_ONE_MANAGED_MARKER_CONTENT="NTFSAccessToolchainVersion=1"
LEGACY_VERSION_TWO_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=2
NTFSAccessToolchainProfile=link-aware-attr-cache-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
MacFUSELibraryRef=5c08befc7090bbe7f7c666dc2941aaba9e8537de
MacFUSELibrarySourceSHA256=ed4e172fedca0116113898ca484ba18e74970f48fa43a0a9129e9726a766c1d4
MacFUSELinkAwarePatchSHA256=db13648ffac158faa9b03e75855fe0d7a075aa29929848fc7d916dfbea83bd44
NTFSAttrTimeoutPatchSHA256=ef47431387592f5b8a62bba5a40ff4f898f9fbbec69c5b6630652b40fe8a2abe
NTFSAttrTimeoutSeconds=10
MacOSMinimumVersion=13.0
MacFUSEArchitectures=x86_64,arm64'
LEGACY_VERSION_THREE_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=3
NTFSAccessToolchainProfile=link-aware-attr-cache-adaptive-mtime-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
MacFUSELibraryRef=5c08befc7090bbe7f7c666dc2941aaba9e8537de
MacFUSELibrarySourceSHA256=ed4e172fedca0116113898ca484ba18e74970f48fa43a0a9129e9726a766c1d4
MacFUSELinkAwarePatchSHA256=db13648ffac158faa9b03e75855fe0d7a075aa29929848fc7d916dfbea83bd44
NTFSAttrTimeoutPatchSHA256=ef47431387592f5b8a62bba5a40ff4f898f9fbbec69c5b6630652b40fe8a2abe
NTFSAdaptiveMtimePatchSHA256=a688c32030234f7a6e5adfec0c6b470ba79eb6b01f43b3901f12be55bf12f9c1
NTFSSerializedAdaptiveMtimeStatePatchSHA256=f92f19c306617b9f5b5cdc85b911460348485cba3343b366392bdc58c87833dc
NTFSExistingOpenAdaptiveMtimeStatePatchSHA256=bec6103a953ce5762ae22e19e038672980c446ab061752cf5d1aca36f1e0c7dd
NTFSRuntimeGatedAdaptiveMtimePatchSHA256=8c9c9f4ccf5a2f8def5a8381a5a91ab6dfcb62256b163ff094580ca0ce5d5a47
NTFSAdaptiveMtimeMarkerPatchSHA256=e0ffeb3636d0f62b5aa7b50beaa6401f7046aaade9ebea2d98766f566c42fc0c
NTFSAttrTimeoutSeconds=10
NTFSAdaptiveMtimeMode=2
NTFSAdaptiveMtimeScope=existing-open
MacOSMinimumVersion=13.0
MacFUSEArchitectures=x86_64,arm64'
LEGACY_VERSION_FOUR_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=4
NTFSAccessToolchainProfile=generation-aware-lowlevel-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
NTFSPinnedDevicePatchSHA256=3180c05dfe954d6280d8ac7a30bb1dfe498dff08549175550a50983cc03c1c83
NTFSDESTDIRInstallPatchSHA256=594f8942340b5f9c617d71296427b1d18c6925571e8631ee469098d8b8fe9abd
NTFSLowLevelPatchSHA256=8f1ba9c3a29589ab0631233980b51f7bfbec18b9528405393cf903490e7ca4f3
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
LEGACY_VERSION_FIVE_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=5
NTFSAccessToolchainProfile=generation-aware-lowlevel-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
NTFSPinnedDevicePatchSHA256=3180c05dfe954d6280d8ac7a30bb1dfe498dff08549175550a50983cc03c1c83
NTFSDESTDIRInstallPatchSHA256=594f8942340b5f9c617d71296427b1d18c6925571e8631ee469098d8b8fe9abd
NTFSLowLevelPatchSHA256=8f1ba9c3a29589ab0631233980b51f7bfbec18b9528405393cf903490e7ca4f3
NTFSLibraryCorrectnessPatchSHA256=ed14c92be67434a89d1888b87df0609363a2f47c837a41f3458a7f05fc72fd26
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
LEGACY_VERSION_SIX_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=6
NTFSAccessToolchainProfile=generation-aware-lowlevel-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
NTFSPinnedDevicePatchSHA256=3180c05dfe954d6280d8ac7a30bb1dfe498dff08549175550a50983cc03c1c83
NTFSDESTDIRInstallPatchSHA256=594f8942340b5f9c617d71296427b1d18c6925571e8631ee469098d8b8fe9abd
NTFSLowLevelPatchSHA256=8f1ba9c3a29589ab0631233980b51f7bfbec18b9528405393cf903490e7ca4f3
NTFSLibraryCorrectnessPatchSHA256=ed14c92be67434a89d1888b87df0609363a2f47c837a41f3458a7f05fc72fd26
NTFSXattrFallbackPatchSHA256=7d44951ed68ba8ddb13a6de0ce48cba53b18c634066a2d9403b24d1d983b6d83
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
LEGACY_VERSION_SEVEN_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=7
NTFSAccessToolchainProfile=generation-aware-lowlevel-v1
NTFS3GRef=d3ace19838ce37cfde55294e76841e6d2f393f9e
NTFS3GSourceSHA256=0c8aee5840077776fe24dbb74ac6bd539eea5911de343a23191f44e1fbe5df84
NTFSPinnedDevicePatchSHA256=3180c05dfe954d6280d8ac7a30bb1dfe498dff08549175550a50983cc03c1c83
NTFSDESTDIRInstallPatchSHA256=594f8942340b5f9c617d71296427b1d18c6925571e8631ee469098d8b8fe9abd
NTFSLowLevelPatchSHA256=8f1ba9c3a29589ab0631233980b51f7bfbec18b9528405393cf903490e7ca4f3
NTFSLibraryCorrectnessPatchSHA256=ed14c92be67434a89d1888b87df0609363a2f47c837a41f3458a7f05fc72fd26
NTFSXattrFallbackPatchSHA256=7d44951ed68ba8ddb13a6de0ce48cba53b18c634066a2d9403b24d1d983b6d83
NTFSLookupErrorPatchSHA256=7b714215d545294e352509f6529e82d0a758d758b2a0ce5ed01ca0bd5e6ab514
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
LEGACY_VERSION_EIGHT_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=8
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
LEGACY_VERSION_NINE_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=9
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
LEGACY_VERSION_TEN_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=10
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
LEGACY_VERSION_ELEVEN_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=11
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
LEGACY_VERSION_TWELVE_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=12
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
LEGACY_VERSION_THIRTEEN_MANAGED_MARKER_CONTENT='NTFSAccessToolchainVersion=13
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
MANAGED_MARKER_CONTENT="NTFSAccessToolchainVersion=14
NTFSAccessToolchainProfile=generation-aware-lowlevel-v1
NTFS3GRef=$DEFAULT_REF
NTFS3GSourceSHA256=$DEFAULT_SOURCE_SHA256
NTFSPinnedDevicePatchSHA256=$PINNED_DEVICE_PATCH_SHA256
NTFSDESTDIRInstallPatchSHA256=$PINNED_DESTDIR_INSTALL_PATCH_SHA256
NTFSLowLevelPatchSHA256=$PINNED_LOWLEVEL_PATCH_SHA256
NTFSLibraryCorrectnessPatchSHA256=$PINNED_LIBRARY_CORRECTNESS_PATCH_SHA256
NTFSXattrFallbackPatchSHA256=$PINNED_XATTR_FALLBACK_PATCH_SHA256
NTFSLookupErrorPatchSHA256=$PINNED_LOOKUP_ERROR_PATCH_SHA256
NTFSDirectorySyncPatchSHA256=$PINNED_DIRECTORY_SYNC_PATCH_SHA256
NTFSCreationTimePatchSHA256=$PINNED_CREATION_TIME_PATCH_SHA256
NTFSWriteErrorPatchSHA256=$PINNED_WRITE_ERROR_PATCH_SHA256
NTFSUnicodeLookupPatchSHA256=$PINNED_UNICODE_LOOKUP_PATCH_SHA256
NTFSWritebackPatchSHA256=$PINNED_WRITEBACK_PATCH_SHA256
NTFSDeviceSyncErrorPatchSHA256=$PINNED_DEVICE_SYNC_ERROR_PATCH_SHA256
NTFSVolumeRenamePatchSHA256=$PINNED_VOLUME_RENAME_PATCH_SHA256
NTFSFrontend=lowlevel-generation-aware
NTFSLowLevelAdaptiveMtimeMode=2
NTFSRuntimePrefix=$RUNTIME_PREFIX
MacFUSEHeaderRef=$MACFUSE_LIBRARY_REF
MacFUSEHeaderSourceSHA256=$MACFUSE_LIBRARY_SOURCE_SHA256
MacFUSEVendorTeamID=$MACFUSE_TEAM_ID
MacFUSEVendorLibrarySHA256=$MACFUSE_VENDOR_LIBRARY_SHA256
MacFUSEVendorUnsignedSHA256=$MACFUSE_VENDOR_UNSIGNED_SHA256
MacFUSECompatibilityVersion=$MACFUSE_EXPECTED_COMPATIBILITY_VERSION
MacFUSECurrentVersion=$MACFUSE_EXPECTED_CURRENT_VERSION
MacOSMinimumVersion=$MACFUSE_MINIMUM_MACOS_VERSION
MacFUSEArchitectures=x86_64,arm64"
LEGACY_PACKAGE_ID="com.ntfsaccess.pkg.component"
LEGACY_APP_PATH="/Applications/NTFS Access.app"

PREFIX="${NTFSACCESS_TOOLCHAIN_ROOT:-$DEFAULT_PREFIX}"
SOURCE_REF="$DEFAULT_REF"
INSTALL_BUILD_DEPS=0
KEEP_BUILD_DIR=0
ADOPT_LEGACY_INSTALLED_PREFIX=0
BUILD_DIR=""
DOWNLOAD_URL=""
MACFUSE_DOWNLOAD_URL="$MACFUSE_LIBRARY_URL_BASE/$MACFUSE_LIBRARY_REF"
BUILD_USER=""
BUILD_UID=""
BUILD_HOME=""
BUILD_PATH="$TRUSTED_PATH"
BREW_PATH=""
BREW_PREFIX=""
BUILD_OWNER_MARKER=""
STAGING_DIR=""
MACFUSE_SOURCE_DIR=""
INSTALL_TREE=""
ACTIVE_INSTALL_BACKUP=""
INSTALL_ACTIVATED=0
INSTALL_LOCK_PATH=""
INSTALL_LOCK_ACQUIRED=0
ACTIVATION_TRANSACTION_ROOT=""
ACTIVATION_TRANSACTION_STATE=""
ACTIVATION_TRANSACTION_VERSION=""
ACTIVATION_TRANSACTION_CANDIDATE_ID=""
ACTIVATION_TRANSACTION_PREVIOUS_ID=""
ACTIVATION_TRANSACTION_PEER_NAME=""
ACTIVATION_TRANSACTION_CANDIDATE_NAME=""
SNAPSHOT_HASHES=()

NTFS_RUNTIME_ARTIFACTS=(
  "bin/ntfs-3g"
  "bin/ntfs-3g.probe"
  "bin/ntfsfix"
  "sbin/mkntfs"
  "sbin/ntfslabel"
  "lib/libntfs-3g.89.dylib"
)

RUNTIME_ARTIFACTS=(
  "${NTFS_RUNTIME_ARTIFACTS[@]}"
  "lib/libfuse.2.dylib"
)

DATA_ARTIFACTS=(
  "share/licenses/macfuse/License.rtf"
  "$MANAGED_MARKER_NAME"
)

MANAGED_DIRECTORIES=(
  "bin"
  "sbin"
  "lib"
  "share"
  "share/licenses"
  "share/licenses/macfuse"
)

REJECTED_ENVIRONMENT_VARIABLES=(
  BASH_ENV ENV CDPATH GLOBIGNORE
  PERL5OPT PERL5LIB PERLLIB RUBYOPT RUBYLIB
  DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH DYLD_FRAMEWORK_PATH
  DYLD_FALLBACK_LIBRARY_PATH DYLD_FALLBACK_FRAMEWORK_PATH LD_LIBRARY_PATH
  CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH LIBRARY_PATH
  SDKROOT DEVELOPER_DIR MACOSX_DEPLOYMENT_TARGET CONFIG_SITE
  CC CXX CPP LD AR AS NM RANLIB STRIP OBJCOPY INSTALL MAKE
  PKG_CONFIG_PATH ACLOCAL_PATH ACLOCAL_FLAGS CPPFLAGS LDFLAGS
  LIBGCRYPT_CONFIG LIBTOOLIZE FUSE_MODULE_CFLAGS FUSE_MODULE_LIBS
  MAKEFLAGS MFLAGS CONFIG_SHELL
)

usage() {
  cat <<EOF
usage: ./scripts/bootstrap_ntfs_toolchain.sh [--prefix <path>] [--ref <git-ref>] [--install-build-deps] [--keep-build-dir] [--adopt-legacy-installed-prefix]

Builds and installs the managed NTFS Access toolchain from the upstream ntfs-3g source.

Defaults:
  prefix: $DEFAULT_PREFIX
  ref:    $DEFAULT_REF
  archive SHA-256: $DEFAULT_SOURCE_SHA256

Notes:
  - macFUSE is still required separately for its system extension and MFMount framework.
  - The bundled Library-2 shim is copied from the authenticated macFUSE vendor install.
  - The default prefix requires root. When run through sudo, source download/build work is delegated to the invoking console user.
  - --install-build-deps uses Homebrew to install: autoconf automake libtool pkgconf libgcrypt gettext
  - --adopt-legacy-installed-prefix permits one verified migration of the unmarked
    toolchain installed by NTFS Access 1.0.0 through 1.0.2 at the default prefix.
  - Homebrew must not run as root. On macOS, use:
      1. ./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps
      2. sudo ./scripts/bootstrap_ntfs_toolchain.sh
EOF
}

cleanup() {
  local exit_status=$?
  local install_parent=""
  local preserve_install_tree=0

  trap - EXIT
  set +e

  if [[ "$exit_status" -ne 0 && -n "$ACTIVATION_TRANSACTION_ROOT" \
      && ( -e "$ACTIVATION_TRANSACTION_ROOT" || -L "$ACTIVATION_TRANSACTION_ROOT" ) ]]; then
    if recover_interrupted_activation_transaction; then
      INSTALL_ACTIVATED=0
      ACTIVE_INSTALL_BACKUP=""
      INSTALL_TREE=""
    else
      preserve_install_tree=1
      echo "Automatic toolchain recovery failed; preserving the transaction journal and toolchain trees." >&2
    fi
  fi

  if [[ "$preserve_install_tree" -eq 0 && -n "$INSTALL_TREE" \
      && -d "$INSTALL_TREE" && ! -L "$INSTALL_TREE" ]]; then
    install_parent="$(/usr/bin/dirname "$PREFIX")"
    if [[ "$(/usr/bin/dirname "$INSTALL_TREE")" == "$install_parent" && "$(/usr/bin/basename "$INSTALL_TREE")" == .ntfsaccess-toolchain.new.* ]]; then
      /bin/rm -rf "$INSTALL_TREE" 2>/dev/null || true
    fi
  fi

  if [[ "$KEEP_BUILD_DIR" -eq 0 && -n "$BUILD_DIR" && "$BUILD_DIR" == /tmp/ntfsaccess-toolchain.* && -d "$BUILD_DIR" ]]; then
    local owner=""
    owner="$(/usr/bin/stat -f '%u' "$BUILD_DIR" 2>/dev/null || true)"
    if [[ -n "$BUILD_UID" && "$owner" == "$BUILD_UID" && -f "$BUILD_OWNER_MARKER" && "$(/bin/cat "$BUILD_OWNER_MARKER" 2>/dev/null)" == "$BUILD_UID" ]]; then
      if [[ "$EUID" -eq 0 ]]; then
        run_as_build_user /bin/rm -rf "$BUILD_DIR" 2>/dev/null || true
      else
        /bin/rm -rf "$BUILD_DIR"
      fi
    fi
  fi

  release_install_lock

  exit "$exit_status"
}

reject_injected_environment() {
  local variable_name=""
  for variable_name in "${REJECTED_ENVIRONMENT_VARIABLES[@]}"; do
    if /usr/bin/printenv "$variable_name" >/dev/null 2>&1; then
      echo "Refusing inherited build environment variable: $variable_name" >&2
      return 1
    fi
  done
}

clear_build_environment() {
  unset BASH_ENV ENV CDPATH GLOBIGNORE
  unset PERL5OPT PERL5LIB PERLLIB RUBYOPT RUBYLIB
  unset DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH DYLD_FRAMEWORK_PATH
  unset DYLD_FALLBACK_LIBRARY_PATH DYLD_FALLBACK_FRAMEWORK_PATH LD_LIBRARY_PATH
  unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH LIBRARY_PATH
  unset SDKROOT DEVELOPER_DIR MACOSX_DEPLOYMENT_TARGET CONFIG_SITE
  unset CC CXX CPP LD AR AS NM RANLIB STRIP OBJCOPY INSTALL MAKE
  unset PKG_CONFIG_PATH ACLOCAL_PATH ACLOCAL_FLAGS CPPFLAGS LDFLAGS
  unset LIBGCRYPT_CONFIG LIBTOOLIZE FUSE_MODULE_CFLAGS FUSE_MODULE_LIBS
  unset MAKEFLAGS MFLAGS CONFIG_SHELL
}

parse_arguments() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prefix)
        [[ $# -ge 2 ]] || { echo "--prefix requires a path" >&2; exit 64; }
        PREFIX="$2"
        shift 2
        ;;
      --ref)
        [[ $# -ge 2 ]] || { echo "--ref requires a git ref" >&2; exit 64; }
        SOURCE_REF="$2"
        shift 2
        ;;
      --install-build-deps)
        INSTALL_BUILD_DEPS=1
        shift
        ;;
      --keep-build-dir)
        KEEP_BUILD_DIR=1
        shift
        ;;
      --adopt-legacy-installed-prefix)
        ADOPT_LEGACY_INSTALLED_PREFIX=1
        shift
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
  done
  DOWNLOAD_URL="$DEFAULT_URL_BASE/$SOURCE_REF"
}

find_brew() {
  local candidates=(
    "/opt/homebrew/bin/brew"
    "/usr/local/bin/brew"
  )
  local candidate=""
  for candidate in "${candidates[@]}"; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

brew_prefix_for_path() {
  case "$1" in
    /opt/homebrew/bin/brew)
      printf '%s\n' /opt/homebrew
      ;;
    /usr/local/bin/brew)
      printf '%s\n' /usr/local
      ;;
    *)
      echo "Unsupported Homebrew path: $1" >&2
      return 1
      ;;
  esac
}

parse_home_directory_record() {
  local record="$1"
  local prefix="NFSHomeDirectory: "
  local home=""

  [[ "$record" == "$prefix"* ]] || return 1
  home="${record#"$prefix"}"
  if [[ -z "$home" || "$home" != /* || "$home" == *$'\n'* || "$home" == *$'\r'* ]]; then
    return 1
  fi
  /usr/bin/printf '%s\n' "$home"
}

resolve_build_user() {
  local home_record=""
  if [[ "$EUID" -ne 0 ]]; then
    BUILD_USER="${USER:-$(/usr/bin/id -un)}"
  else
    BUILD_USER="${SUDO_USER:-}"
    if [[ -z "$BUILD_USER" || "$BUILD_USER" == "root" ]]; then
      BUILD_USER="$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || true)"
    fi
  fi

  if [[ -z "$BUILD_USER" || ! "$BUILD_USER" =~ ^[A-Za-z0-9._-]+$ || "$BUILD_USER" == "root" ]]; then
    echo "Unable to identify a non-root build user; refusing to build." >&2
    exit 1
  fi
  BUILD_UID="$(/usr/bin/id -u "$BUILD_USER" 2>/dev/null || true)"
  [[ "$BUILD_UID" =~ ^[1-9][0-9]*$ ]] || {
    echo "Build user is not a non-root account: $BUILD_USER" >&2
    exit 1
  }
  home_record="$(/usr/bin/dscl . -read "/Users/$BUILD_USER" NFSHomeDirectory 2>/dev/null || true)"
  BUILD_HOME="$(parse_home_directory_record "$home_record" || true)"
  [[ -n "$BUILD_HOME" && -d "$BUILD_HOME" && ! -L "$BUILD_HOME" ]] || {
    echo "Unable to resolve a safe home directory for build user $BUILD_USER" >&2
    exit 1
  }
}

run_as_build_user() {
  local env_args=(
    "HOME=$BUILD_HOME"
    "PATH=$BUILD_PATH"
    "TMPDIR=/tmp"
    "SHELL=/bin/bash"
  )
  local variable_name current_value
  for variable_name in PKG_CONFIG_PATH ACLOCAL_PATH ACLOCAL_FLAGS CPPFLAGS LDFLAGS LIBGCRYPT_CONFIG LIBTOOLIZE; do
    current_value="${!variable_name:-}"
    if [[ -n "$current_value" ]]; then
      env_args+=("$variable_name=$current_value")
    fi
  done

  if [[ "$EUID" -eq 0 ]]; then
    /usr/bin/sudo -n -u "$BUILD_USER" -- /usr/bin/env -i "${env_args[@]}" "$@"
  else
    /usr/bin/env -i "${env_args[@]}" "$@"
  fi
}

prepend_brew_path() {
  local brew_path="$1"
  local brew_prefix
  brew_prefix="$(brew_prefix_for_path "$brew_path")"
  BREW_PATH="$brew_path"
  BREW_PREFIX="$brew_prefix"
  BUILD_PATH="$brew_prefix/bin:$brew_prefix/sbin:$TRUSTED_PATH"
  if [[ "$EUID" -ne 0 ]]; then
    export PATH="$BUILD_PATH"
  else
    # Root must keep a fixed system PATH. Homebrew is exposed only inside the
    # non-root build-user environment below.
    export PATH="$TRUSTED_PATH"
  fi
}

prepend_env_path() {
  local variable_name="$1"
  local path_entry="$2"
  local current_value="${!variable_name:-}"
  if [[ ! -d "$path_entry" ]]; then
    return 0
  fi
  case ":$current_value:" in
    *":$path_entry:"*)
      return 0
      ;;
  esac
  if [[ -n "$current_value" ]]; then
    export "$variable_name=$path_entry:$current_value"
  else
    export "$variable_name=$path_entry"
  fi
}

prepend_flag() {
  local variable_name="$1"
  local flag_value="$2"
  local current_value="${!variable_name:-}"
  case " $current_value " in
    *" $flag_value "*)
      return 0
      ;;
  esac
  if [[ -n "$current_value" ]]; then
    export "$variable_name=$flag_value $current_value"
  else
    export "$variable_name=$flag_value"
  fi
}

build_command_exists() {
  local command_name="$1"
  if [[ "$EUID" -eq 0 ]]; then
    run_as_build_user /bin/bash -c 'command -v "$1" >/dev/null 2>&1' /bin/bash "$command_name"
  else
    command -v "$command_name" >/dev/null 2>&1
  fi
}

build_pkg_config_has() {
  local package_name="$1"
  if [[ "$EUID" -eq 0 ]]; then
    run_as_build_user pkg-config --exists "$package_name"
  else
    pkg-config --exists "$package_name"
  fi
}

require_command() {
  local command_name="$1"
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Missing required command: $command_name" >&2
    exit 1
  fi
}

validate_prefix_shape() {
  local path="$1"
  local remaining=""
  local component=""

  if [[ "$path" != /* || "$path" == "/" || "$path" == *"//"* || "$path" == *$'\n'* || "$path" == *$'\r'* ]]; then
    echo "Unsafe toolchain prefix: $path" >&2
    exit 1
  fi

  remaining="${path#/}"
  while [[ -n "$remaining" ]]; do
    component="${remaining%%/*}"
    if [[ "$component" == "." || "$component" == ".." ]]; then
      echo "Toolchain prefix contains an unsafe path component: $path" >&2
      exit 1
    fi
    if [[ "$remaining" == */* ]]; then
      remaining="${remaining#*/}"
    else
      remaining=""
    fi
  done
}

validate_root_owned_directory() {
  local path="$1"

  if [[ ! -d "$path" || -L "$path" ]]; then
    echo "Unsafe root toolchain directory: $path" >&2
    return 1
  fi
  validate_root_owned_path "$path"
}

root_path_permissions_are_trusted() {
  local path="$1"
  local group="$2"
  local mode="$3"

  [[ "$group" =~ ^[0-9]+$ && "$mode" =~ ^[0-7]+$ ]] || return 1
  if (( (8#$mode & 022) == 0 )); then
    return 0
  fi
  [[ "$path" == "/Applications" && "$group" == "80" && "$mode" == "775" ]]
}

validate_root_owned_path() {
  local path="$1"
  local owner=""
  local group=""
  local mode=""

  owner="$(/usr/bin/stat -f '%u' "$path" 2>/dev/null || true)"
  if [[ "$owner" != "0" ]]; then
    echo "Unsafe ownership for root toolchain path: $path" >&2
    return 1
  fi

  group="$(/usr/bin/stat -f '%g' "$path" 2>/dev/null || true)"
  mode="$(/usr/bin/stat -f '%Lp' "$path" 2>/dev/null || true)"
  if ! root_path_permissions_are_trusted "$path" "$group" "$mode"; then
    echo "Unsafe permissions for root toolchain path: $path" >&2
    return 1
  fi
  if path_has_acl "$path"; then
    echo "Unsafe ACL for root toolchain path: $path" >&2
    return 1
  fi
}

validate_secure_runtime_dependency() {
  local path="$1"
  local remaining=""
  local component=""
  local current_path="/"

  if [[ "$path" != /* || "$path" == *"//"* || "$path" == *$'\n'* || "$path" == *$'\r'* ]]; then
    echo "Unsafe absolute runtime dependency path: $path" >&2
    return 1
  fi

  remaining="${path#/}"
  while [[ -n "$remaining" ]]; do
    component="${remaining%%/*}"
    if [[ -z "$component" || "$component" == "." || "$component" == ".." ]]; then
      echo "Unsafe runtime dependency path component: $path" >&2
      return 1
    fi
    current_path="${current_path%/}/$component"
    if [[ -L "$current_path" || ! -e "$current_path" ]]; then
      echo "Runtime dependency path is missing or symlinked: $current_path" >&2
      return 1
    fi
    validate_root_owned_path "$current_path" || return 1

    if [[ "$remaining" == */* ]]; then
      remaining="${remaining#*/}"
    else
      remaining=""
    fi
  done

  if [[ ! -f "$path" ]]; then
    echo "Runtime dependency is not a regular file: $path" >&2
    return 1
  fi
}

validate_installed_path() {
  local path="$1"
  local expected_uid="$BUILD_UID"
  local owner=""
  local mode=""

  if [[ "$EUID" -eq 0 ]]; then
    expected_uid=0
  fi
  owner="$(/usr/bin/stat -f '%u' "$path" 2>/dev/null || true)"
  if [[ -z "$expected_uid" || "$owner" != "$expected_uid" ]]; then
    echo "Installed toolchain path has an unexpected owner: $path" >&2
    return 1
  fi
  mode="$(/usr/bin/stat -f '%Lp' "$path" 2>/dev/null || true)"
  if [[ ! "$mode" =~ ^[0-7]+$ ]] || (( (8#$mode & 022) != 0 )); then
    echo "Installed toolchain path has unsafe permissions: $path" >&2
    return 1
  fi
  if path_has_acl "$path"; then
    echo "Installed toolchain path has an unexpected ACL: $path" >&2
    return 1
  fi
}

validate_managed_marker() {
  local marker_path="$1"
  local expected_content="${2:-$MANAGED_MARKER_CONTENT}"
  local expected_size=$((${#expected_content} + 1))
  [[ -f "$marker_path" && ! -L "$marker_path" ]] || return 1
  [[ "$(/usr/bin/stat -f '%z' "$marker_path" 2>/dev/null)" == "$expected_size" ]] || return 1
  [[ "$(/bin/cat "$marker_path")" == "$expected_content" ]]
}

validate_prefix_ancestors() {
  local path="$1"
  local remaining="${path#/}"
  local component=""
  local current_path="/"

  if [[ "$EUID" -eq 0 ]]; then
    validate_root_owned_directory "/" || exit 1
  fi

  while [[ -n "$remaining" ]]; do
    component="${remaining%%/*}"
    current_path="${current_path%/}/$component"

    if [[ -L "$current_path" ]]; then
      echo "Toolchain prefix ancestor must not be a symlink: $current_path" >&2
      exit 1
    fi
    if [[ -e "$current_path" ]]; then
      if [[ ! -d "$current_path" ]]; then
        echo "Toolchain prefix ancestor is not a directory: $current_path" >&2
        exit 1
      fi
      if [[ "$EUID" -eq 0 ]]; then
        validate_root_owned_directory "$current_path" || exit 1
      fi
    else
      break
    fi

    if [[ "$remaining" == */* ]]; then
      remaining="${remaining#*/}"
    else
      remaining=""
    fi
  done
}

validate_managed_prefix() {
  local marker_path="$PREFIX/$MANAGED_MARKER_NAME"
  local marker_value=""

  if [[ ! -d "$PREFIX" || -L "$PREFIX" ]]; then
    echo "Existing toolchain prefix is unavailable or unsafe: $PREFIX" >&2
    return 1
  fi
  if [[ ! -f "$marker_path" || -L "$marker_path" ]]; then
    if [[ ! -e "$marker_path" && ! -L "$marker_path" && "$ADOPT_LEGACY_INSTALLED_PREFIX" -eq 1 ]]; then
      validate_legacy_installed_prefix
      return $?
    fi
    echo "Refusing to replace an existing prefix without NTFS Access provenance: $PREFIX" >&2
    return 1
  fi
  validate_installed_path "$marker_path" || return 1
  marker_value="$(/bin/cat "$marker_path")" || return 1
  case "$marker_value" in
    "$MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_ONE_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_ONE_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_TWO_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_TWO_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_THREE_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_THREE_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_FOUR_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_FOUR_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_FIVE_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_FIVE_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_SIX_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_SIX_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_SEVEN_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_SEVEN_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_EIGHT_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_EIGHT_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_NINE_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_NINE_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_TEN_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_TEN_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_ELEVEN_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_ELEVEN_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_TWELVE_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_TWELVE_MANAGED_MARKER_CONTENT"
      ;;
    "$LEGACY_VERSION_THIRTEEN_MANAGED_MARKER_CONTENT")
      validate_managed_snapshot_with_marker "$PREFIX" "$LEGACY_VERSION_THIRTEEN_MANAGED_MARKER_CONTENT"
      ;;
    *)
      echo "Refusing to replace a prefix with invalid NTFS Access provenance: $PREFIX" >&2
      return 1
      ;;
  esac
}

validate_known_legacy_app_identity() {
  local output=""
  local cdhash=""

  /usr/bin/codesign --verify --deep --strict "$LEGACY_APP_PATH" || return 1
  output="$(/usr/bin/codesign -d --verbose=4 "$LEGACY_APP_PATH" 2>&1)" || return 1
  cdhash="$(/usr/bin/awk -F= '$1 == "CDHash" { print $2; exit }' <<< "$output")"
  case "$cdhash" in
    bc56dbaca934f1fd0ff011462aab46944351a591 | \
    8f9e09a6a2c6c9c0e46a2c82f60e4e0c1389aff4 | \
    115b154ea93af858e38f849697e6a02862aaf5f5 | \
    4259af8122a5e7012550874a32800aebf7501d88)
      return 0
      ;;
    *)
      echo "The installed NTFS Access app has an unrecognized legacy code identity: ${cdhash:-missing}" >&2
      return 1
      ;;
  esac
}

validate_legacy_installed_prefix() {
  local receipt_info=""
  local receipt_files=""
  local receipt_version=""
  local app_version=""
  local relative_path=""
  local installed_path=""
  local app_path=""
  local path=""
  local link_target=""

  [[ "$EUID" -eq 0 && "$PREFIX" == "$DEFAULT_PREFIX" ]] || {
    echo "Legacy toolchain adoption requires root and the default NTFS Access prefix." >&2
    return 1
  }
  validate_prefix_ancestors "$PREFIX"
  validate_prefix_ancestors "$LEGACY_APP_PATH"
  [[ -d "$LEGACY_APP_PATH" && ! -L "$LEGACY_APP_PATH" ]] || {
    echo "The installed NTFS Access app is unavailable for legacy toolchain verification." >&2
    return 1
  }
  validate_known_legacy_app_identity || {
    echo "The installed NTFS Access app failed authenticated legacy identity verification." >&2
    return 1
  }
  [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$LEGACY_APP_PATH/Contents/Info.plist" 2>/dev/null)" == "com.ntfsaccess.menu" ]] || {
    echo "The installed app is not the expected NTFS Access bundle." >&2
    return 1
  }

  receipt_info="$(/usr/sbin/pkgutil --pkg-info-plist "$LEGACY_PACKAGE_ID" 2>/dev/null)" || {
    echo "The legacy NTFS Access package receipt is unavailable." >&2
    return 1
  }
  receipt_version="$(/usr/bin/printf '%s' "$receipt_info" | /usr/bin/plutil -extract pkg-version raw -o - -- - 2>/dev/null)" || return 1
  [[ "$receipt_version" =~ ^1\.0\.[0-2]$ ]] || {
    echo "The installed package version is not eligible for legacy toolchain adoption: $receipt_version" >&2
    return 1
  }
  app_version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$LEGACY_APP_PATH/Contents/Info.plist" 2>/dev/null)" || return 1
  [[ "$app_version" == "$receipt_version" ]] || {
    echo "The installed app and package receipt versions do not match." >&2
    return 1
  }
  receipt_files="$(/usr/sbin/pkgutil --files "$LEGACY_PACKAGE_ID" 2>/dev/null)" || return 1
  /usr/bin/printf '%s\n' "$receipt_files" | /usr/bin/awk '$0 == "Applications/NTFS Access.app" { found = 1 } END { exit(found ? 0 : 1) }' || {
    echo "The legacy package receipt does not account for the installed app." >&2
    return 1
  }

  while IFS= read -r -d '' path; do
    if [[ -L "$path" ]]; then
      link_target="$(/usr/bin/readlink "$path" 2>/dev/null || true)"
      [[ "$path" == "$PREFIX/lib/libntfs-3g.dylib" && "$link_target" == "libntfs-3g.89.dylib" ]] || {
        echo "Legacy toolchain contains an unexpected symbolic link: $path" >&2
        return 1
      }
      continue
    fi
    [[ -d "$path" || -f "$path" ]] || {
      echo "Legacy toolchain contains an unexpected file type: $path" >&2
      return 1
    }
    validate_root_owned_path "$path" || return 1
    if [[ -f "$path" && "$(/usr/bin/stat -f '%l' "$path" 2>/dev/null)" != "1" ]]; then
      echo "Legacy toolchain contains a multiply linked file: $path" >&2
      return 1
    fi
  done < <(/usr/bin/find "$PREFIX" -xdev -print0)

  for relative_path in "${NTFS_RUNTIME_ARTIFACTS[@]}"; do
    installed_path="$PREFIX/$relative_path"
    app_path="$LEGACY_APP_PATH/Contents/Library/NTFSAccess/toolchain/$relative_path"
    validate_secure_runtime_dependency "$installed_path" || return 1
    validate_secure_runtime_dependency "$app_path" || return 1
    [[ "$(/usr/bin/stat -f '%l' "$installed_path" 2>/dev/null)" == "1" \
      && "$(/usr/bin/stat -f '%l' "$app_path" 2>/dev/null)" == "1" ]] || {
      echo "Legacy runtime verification requires single-link files: $relative_path" >&2
      return 1
    }
    /usr/bin/cmp -s "$installed_path" "$app_path" || {
      echo "Legacy runtime does not match the signed installed app: $relative_path" >&2
      return 1
    }
    /usr/bin/printf '%s\n' "$receipt_files" | /usr/bin/awk -v expected="Library/NTFSAccess/toolchain/$relative_path" '$0 == expected { found = 1 } END { exit(found ? 0 : 1) }' || {
      echo "The legacy package receipt does not account for runtime path: $relative_path" >&2
      return 1
    }
  done
}

acquire_install_lock() {
  local prefix_parent=""
  local lock_owner=""
  local expected_owner="$BUILD_UID"

  prefix_parent="$(/usr/bin/dirname "$PREFIX")"
  INSTALL_LOCK_PATH="$prefix_parent/.ntfsaccess-toolchain.lock"
  if [[ -e "$INSTALL_LOCK_PATH" && -L "$INSTALL_LOCK_PATH" ]]; then
    echo "Toolchain transaction lock must not be a symlink: $INSTALL_LOCK_PATH" >&2
    return 1
  fi
  if ! /usr/bin/shlock -p "$$" -f "$INSTALL_LOCK_PATH"; then
    echo "Another NTFS Access toolchain transaction is already running." >&2
    return 1
  fi
  INSTALL_LOCK_ACQUIRED=1

  if [[ ! -f "$INSTALL_LOCK_PATH" || -L "$INSTALL_LOCK_PATH" || "$(/bin/cat "$INSTALL_LOCK_PATH" 2>/dev/null)" != "$$" ]]; then
    echo "Unable to verify the NTFS Access toolchain transaction lock." >&2
    return 1
  fi
  if [[ "$EUID" -eq 0 ]]; then
    expected_owner=0
  fi
  lock_owner="$(/usr/bin/stat -f '%u' "$INSTALL_LOCK_PATH" 2>/dev/null || true)"
  if [[ -z "$expected_owner" || "$lock_owner" != "$expected_owner" ]]; then
    echo "Toolchain transaction lock has an unexpected owner." >&2
    return 1
  fi
  /bin/chmod 600 "$INSTALL_LOCK_PATH"
}

release_install_lock() {
  local prefix_parent=""

  [[ "$INSTALL_LOCK_ACQUIRED" -eq 1 && -n "$INSTALL_LOCK_PATH" ]] || return 0
  prefix_parent="$(/usr/bin/dirname "$PREFIX")"
  if [[ "$INSTALL_LOCK_PATH" == "$prefix_parent/.ntfsaccess-toolchain.lock" \
    && -f "$INSTALL_LOCK_PATH" && ! -L "$INSTALL_LOCK_PATH" \
    && "$(/bin/cat "$INSTALL_LOCK_PATH" 2>/dev/null)" == "$$" ]]; then
    /bin/rm -f "$INSTALL_LOCK_PATH"
  fi
  INSTALL_LOCK_ACQUIRED=0
  INSTALL_LOCK_PATH=""
}

find_existing_ancestor() {
  local probe_path="$1"
  while [[ ! -e "$probe_path" && ! -L "$probe_path" && "$probe_path" != "/" ]]; do
    probe_path="$(/usr/bin/dirname "$probe_path")"
  done
  printf '%s\n' "$probe_path"
}

can_prepare_path() {
  local target_path="$1"
  local existing_ancestor
  existing_ancestor="$(find_existing_ancestor "$target_path")"
  [[ ! -L "$existing_ancestor" && -d "$existing_ancestor" && -w "$existing_ancestor" ]] || return 1
  validate_prefix_ancestors "$existing_ancestor"
}

print_dependency_install_next_steps() {
  cat <<EOF
Homebrew build dependencies are installed.

The target prefix still requires root:
  $PREFIX

Continue with:
  sudo ./scripts/bootstrap_ntfs_toolchain.sh
EOF
}

ensure_writable_prefix() {
  local prefix_parent
  validate_prefix_shape "$PREFIX"
  validate_prefix_ancestors "$PREFIX"

  if [[ -L "$PREFIX" ]]; then
    echo "Toolchain prefix must not be a symlink: $PREFIX" >&2
    exit 1
  fi
  if [[ -e "$PREFIX" && ! -d "$PREFIX" ]]; then
    echo "Toolchain prefix is not a directory: $PREFIX" >&2
    exit 1
  fi

  prefix_parent="$(/usr/bin/dirname "$PREFIX")"

  if [[ ! -e "$prefix_parent" ]]; then
    if ! can_prepare_path "$prefix_parent"; then
      if [[ "$INSTALL_BUILD_DEPS" -eq 1 && "$EUID" -ne 0 ]]; then
        print_dependency_install_next_steps
        exit 0
      fi
      echo "Prefix parent is not writable: $prefix_parent" >&2
      echo "Rerun with sudo or choose a writable --prefix." >&2
      exit 1
    fi
    /bin/mkdir -p "$prefix_parent"
  fi

  validate_prefix_ancestors "$prefix_parent"

  if [[ ! -d "$prefix_parent" || ! -w "$prefix_parent" ]]; then
    if [[ "$INSTALL_BUILD_DEPS" -eq 1 && "$EUID" -ne 0 ]]; then
      print_dependency_install_next_steps
      exit 0
    fi
    echo "Prefix parent is not writable: $prefix_parent" >&2
    echo "Rerun with sudo or choose a writable --prefix." >&2
    exit 1
  fi

  if [[ -e "$PREFIX" && ! -w "$PREFIX" ]]; then
    if [[ "$INSTALL_BUILD_DEPS" -eq 1 && "$EUID" -ne 0 ]]; then
      print_dependency_install_next_steps
      exit 0
    fi
    echo "Prefix is not writable: $PREFIX" >&2
    echo "Rerun with sudo or choose a writable --prefix." >&2
    exit 1
  fi

  if [[ -e "$PREFIX" ]]; then
    validate_managed_prefix || exit 1
  fi

  validate_prefix_ancestors "$PREFIX"
}

ensure_build_deps() {
  local missing=()

  if ! build_command_exists autoreconf; then
    missing+=("autoconf")
    missing+=("automake")
  fi

  if ! build_command_exists libtoolize && ! build_command_exists glibtoolize; then
    missing+=("libtool")
  fi

  if ! build_command_exists pkg-config; then
    missing+=("pkgconf")
  fi

  if ! build_command_exists libgcrypt-config && ! build_pkg_config_has libgcrypt; then
    missing+=("libgcrypt")
  fi

  if [[ -z "$BREW_PREFIX" || ! -d "$BREW_PREFIX/opt/gettext/share/gettext/m4" ]]; then
    missing+=("gettext")
  fi

  if [[ "${#missing[@]}" -eq 0 ]]; then
    return 0
  fi

  if [[ "$INSTALL_BUILD_DEPS" -ne 1 ]]; then
    echo "Missing build dependencies: ${missing[*]}" >&2
    echo "Install them manually, or rerun with --install-build-deps." >&2
    echo "On macOS, do not combine --install-build-deps with sudo." >&2
    exit 1
  fi

  if [[ "$EUID" -eq 0 ]]; then
    echo "Homebrew build dependencies cannot be installed as root." >&2
    echo "Run these two commands instead:" >&2
    echo "  ./scripts/bootstrap_ntfs_toolchain.sh --install-build-deps" >&2
    echo "  sudo ./scripts/bootstrap_ntfs_toolchain.sh" >&2
    exit 1
  fi

  if [[ -z "$BREW_PATH" ]]; then
    echo "Homebrew not found; cannot auto-install build dependencies." >&2
    exit 1
  fi

  "$BREW_PATH" install autoconf automake libtool pkgconf libgcrypt gettext
}

configure_brew_environment() {
  local brew_path=""
  local brew_prefix=""
  local formula=""
  local formula_prefix=""
  local aclocal_flags=()
  local aclocal_paths=()

  brew_path="$(find_brew || true)"
  if [[ -z "$brew_path" ]]; then
    return 0
  fi

  prepend_brew_path "$brew_path"
  brew_prefix="$BREW_PREFIX"
  prepend_env_path PKG_CONFIG_PATH "$brew_prefix/lib/pkgconfig"
  prepend_env_path PKG_CONFIG_PATH "$brew_prefix/share/pkgconfig"
  prepend_env_path ACLOCAL_PATH "$brew_prefix/share/aclocal"
  prepend_env_path ACLOCAL_PATH "$brew_prefix/opt/gettext/share/gettext/m4"

  for formula in libgcrypt libgpg-error; do
    formula_prefix="$brew_prefix/opt/$formula"
    if [[ ! -d "$formula_prefix" ]]; then
      continue
    fi
    BUILD_PATH="$formula_prefix/bin:$formula_prefix/sbin:$BUILD_PATH"
    if [[ "$EUID" -ne 0 ]]; then
      export PATH="$BUILD_PATH"
    fi
    prepend_env_path PKG_CONFIG_PATH "$formula_prefix/lib/pkgconfig"
    prepend_env_path PKG_CONFIG_PATH "$formula_prefix/share/pkgconfig"
    prepend_env_path ACLOCAL_PATH "$formula_prefix/share/aclocal"
    prepend_flag CPPFLAGS "-I$formula_prefix/include"
    prepend_flag LDFLAGS "-L$formula_prefix/lib"
    if [[ "$formula" == "libgcrypt" && -x "$formula_prefix/bin/libgcrypt-config" ]]; then
      export LIBGCRYPT_CONFIG="$formula_prefix/bin/libgcrypt-config"
    fi
  done

  IFS=':' read -r -a aclocal_paths <<<"${ACLOCAL_PATH:-}"
  for formula_prefix in "${aclocal_paths[@]}"; do
    if [[ -d "$formula_prefix" ]]; then
      aclocal_flags+=("-I" "$formula_prefix")
    fi
  done
  if [[ "${#aclocal_flags[@]}" -gt 0 ]]; then
    export ACLOCAL_FLAGS="${aclocal_flags[*]}"
  fi
}

configure_macfuse_build_environment() {
  local architectures=""
  local host_architecture=""

  verify_macfuse_framework "$MACFUSE_MFMOUNT_SOURCE" || exit 1
  verify_macfuse_library_source "$MACFUSE_LIBRARY_SOURCE" || exit 1
  architectures="$(mach_o_architectures "$MACFUSE_MFMOUNT_SOURCE")" || exit 1
  host_architecture="$(/usr/bin/uname -m)"
  case " $architectures " in
    *" $host_architecture "*) ;;
    *)
      echo "macFUSE framework does not contain the host architecture $host_architecture." >&2
      exit 1
      ;;
  esac
  prepend_flag LDFLAGS "-F$MACFUSE_FRAMEWORKS_SOURCE"
}

prepare_environment() {
  local brew_path=""
  resolve_build_user
  brew_path="$(find_brew || true)"
  if [[ -n "$brew_path" ]]; then
    prepend_brew_path "$brew_path"
  fi
  configure_brew_environment
  configure_macfuse_build_environment

  require_command curl
  require_command clang
  require_command lipo
  require_command nm
  require_command otool
  require_command patch
  require_command shasum
  require_command tar
  require_command vtool
  require_command xcode-select

  if ! build_command_exists make; then
    echo "Missing required build command: make" >&2
    exit 1
  fi

  if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
    echo "Xcode Command Line Tools are required." >&2
    exit 1
  fi

  ensure_build_deps

  if build_command_exists glibtoolize && ! build_command_exists libtoolize; then
    export LIBTOOLIZE="glibtoolize"
  fi

  if ! build_command_exists autoreconf; then
    echo "Missing required build command: autoreconf" >&2
    exit 1
  fi
  if ! build_command_exists pkg-config; then
    echo "Missing required build command: pkg-config" >&2
    exit 1
  fi
}

download_https_archive() {
  local url="$1"
  local destination="$2"

  run_as_build_user /usr/bin/curl \
    -L --fail --show-error \
    --proto '=https' --proto-redir '=https' \
    --retry 4 --retry-delay 2 --retry-all-errors --retry-max-time 600 \
    --connect-timeout 30 --max-time 300 \
    "$url" -o "$destination"
}

download_macfuse_library_source() {
  local macfuse_archive_path="$BUILD_DIR/macfuse-library.tar.gz"
  local macfuse_actual_sha256=""

  if [[ -z "$MACFUSE_LIBRARY_REF" || -z "$MACFUSE_LIBRARY_SOURCE_SHA256" ]]; then
    echo "No pinned SHA-256 is configured for macFUSE Library; refusing to extract." >&2
    exit 1
  fi
  download_https_archive "$MACFUSE_DOWNLOAD_URL" "$macfuse_archive_path"
  if ! macfuse_actual_sha256="$(run_as_build_user /usr/bin/shasum -a 256 "$macfuse_archive_path" | /usr/bin/awk '{ print $1 }')"; then
    echo "Unable to calculate the macFUSE Library archive SHA-256; refusing to extract." >&2
    exit 1
  fi
  if [[ ! "$macfuse_actual_sha256" =~ ^[[:xdigit:]]{64}$ ]]; then
    echo "macFUSE Library archive SHA-256 output was invalid; refusing to extract." >&2
    exit 1
  fi
  if [[ "$macfuse_actual_sha256" != "$MACFUSE_LIBRARY_SOURCE_SHA256" ]]; then
    echo "macFUSE Library archive SHA-256 verification failed; refusing to extract." >&2
    echo "Expected: $MACFUSE_LIBRARY_SOURCE_SHA256" >&2
    echo "Actual:   $macfuse_actual_sha256" >&2
    exit 1
  fi

  run_as_build_user /usr/bin/tar -xzf "$macfuse_archive_path" -C "$BUILD_DIR"
  MACFUSE_SOURCE_DIR="$BUILD_DIR/library-$MACFUSE_LIBRARY_REF"
  if [[ ! -d "$MACFUSE_SOURCE_DIR" || -L "$MACFUSE_SOURCE_DIR" ]]; then
    echo "Unable to locate the pinned macFUSE Library source tree." >&2
    exit 1
  fi
}

download_source() {
  BUILD_DIR="$(run_as_build_user /usr/bin/mktemp -d /tmp/ntfsaccess-toolchain.XXXXXX)"
  [[ "$BUILD_DIR" == /tmp/ntfsaccess-toolchain.* && -d "$BUILD_DIR" ]] || {
    echo "Unable to create a safe build directory." >&2
    exit 1
  }
  [[ "$(/usr/bin/stat -f '%u' "$BUILD_DIR")" == "$BUILD_UID" ]] || {
    echo "Build directory is not owned by the non-root build user." >&2
    exit 1
  }
  BUILD_OWNER_MARKER="$BUILD_DIR/.ntfsaccess-build-owner"
  run_as_build_user /usr/bin/perl -e '
    my ($path, $uid) = @ARGV;
    open(my $handle, ">", $path) or die "open: $!\n";
    print {$handle} "$uid\n" or die "write: $!\n";
    close($handle) or die "close: $!\n";
  ' "$BUILD_OWNER_MARKER" "$BUILD_UID"
  local archive_path="$BUILD_DIR/ntfs-3g.tar.gz"

  if [[ "$SOURCE_REF" != "$DEFAULT_REF" ]]; then
    echo "No pinned SHA-256 is configured for ntfs-3g ref $SOURCE_REF; refusing to extract." >&2
    echo "Update DEFAULT_REF and DEFAULT_SOURCE_SHA256 together only after reviewing the new source archive." >&2
    exit 1
  fi

  download_https_archive "$DOWNLOAD_URL" "$archive_path"

  local actual_sha256
  if ! actual_sha256="$(run_as_build_user /usr/bin/shasum -a 256 "$archive_path" | /usr/bin/awk '{ print $1 }')"; then
    echo "Unable to calculate the ntfs-3g archive SHA-256; refusing to extract." >&2
    exit 1
  fi
  if [[ ! "$actual_sha256" =~ ^[[:xdigit:]]{64}$ ]]; then
    echo "ntfs-3g archive SHA-256 output was invalid; refusing to extract." >&2
    exit 1
  fi
  if [[ "$actual_sha256" != "$DEFAULT_SOURCE_SHA256" ]]; then
    echo "ntfs-3g archive SHA-256 verification failed; refusing to extract." >&2
    echo "Expected: $DEFAULT_SOURCE_SHA256" >&2
    echo "Actual:   $actual_sha256" >&2
    exit 1
  fi

  run_as_build_user /usr/bin/tar -xzf "$archive_path" -C "$BUILD_DIR"
  download_macfuse_library_source
  local unexpected_owner
  unexpected_owner="$(/usr/bin/find "$BUILD_DIR" ! -uid "$BUILD_UID" -print -quit)"
  [[ -z "$unexpected_owner" ]] || {
    echo "Unexpected root-owned source artifact after extraction: $unexpected_owner" >&2
    exit 1
  }
}

verify_and_apply_reviewed_patch() {
  local patch_label="$1"
  local patch_path="$2"
  local expected_sha256="$3"
  local source_dir="$4"

  if [[ ! -f "$patch_path" || -L "$patch_path" ]]; then
    echo "$patch_label patch is missing or unsafe: $patch_path" >&2
    exit 1
  fi
  local patch_sha256
  patch_sha256="$(/usr/bin/shasum -a 256 "$patch_path" | /usr/bin/awk '{ print $1 }')" || {
    echo "Unable to hash the $patch_label patch." >&2
    exit 1
  }
  [[ "$patch_sha256" == "$expected_sha256" ]] || {
    echo "$patch_label patch SHA-256 verification failed." >&2
    exit 1
  }
  run_as_build_user /usr/bin/patch --batch --forward -p1 -d "$source_dir" -i "$patch_path"
}

verify_and_apply_pinned_device_patch() {
  verify_and_apply_reviewed_patch \
    "Pinned-device" \
    "$PINNED_DEVICE_PATCH" \
    "$PINNED_DEVICE_PATCH_SHA256" \
    "$1"
}

verify_and_apply_destdir_install_patch() {
  verify_and_apply_reviewed_patch \
    "DESTDIR-install" \
    "$PINNED_DESTDIR_INSTALL_PATCH" \
    "$PINNED_DESTDIR_INSTALL_PATCH_SHA256" \
    "$1"
}

verify_and_apply_lowlevel_patch() {
  verify_and_apply_reviewed_patch \
    "Generation-aware-lowlevel" \
    "$PINNED_LOWLEVEL_PATCH" \
    "$PINNED_LOWLEVEL_PATCH_SHA256" \
    "$1"
}

verify_and_apply_library_correctness_patch() {
  verify_and_apply_reviewed_patch \
    "Library-correctness" \
    "$PINNED_LIBRARY_CORRECTNESS_PATCH" \
    "$PINNED_LIBRARY_CORRECTNESS_PATCH_SHA256" \
    "$1"
}

verify_and_apply_xattr_fallback_patch() {
  verify_and_apply_reviewed_patch \
    "Darwin-xattr-fallback" \
    "$PINNED_XATTR_FALLBACK_PATCH" \
    "$PINNED_XATTR_FALLBACK_PATCH_SHA256" \
    "$1"
}

verify_and_apply_lookup_error_patch() {
  verify_and_apply_reviewed_patch \
    "Lookup-error-cache" \
    "$PINNED_LOOKUP_ERROR_PATCH" \
    "$PINNED_LOOKUP_ERROR_PATCH_SHA256" \
    "$1"
}

verify_and_apply_directory_sync_patch() {
  verify_and_apply_reviewed_patch \
    "Lowlevel-directory-sync" \
    "$PINNED_DIRECTORY_SYNC_PATCH" \
    "$PINNED_DIRECTORY_SYNC_PATCH_SHA256" \
    "$1"
}

verify_and_apply_creation_time_patch() {
  verify_and_apply_reviewed_patch \
    "Darwin-creation-time" \
    "$PINNED_CREATION_TIME_PATCH" \
    "$PINNED_CREATION_TIME_PATCH_SHA256" \
    "$1"
}

verify_and_apply_write_error_patch() {
  verify_and_apply_reviewed_patch \
    "Lowlevel-write-error" \
    "$PINNED_WRITE_ERROR_PATCH" \
    "$PINNED_WRITE_ERROR_PATCH_SHA256" \
    "$1"
}

verify_and_apply_unicode_lookup_patch() {
  verify_and_apply_reviewed_patch \
    "Darwin-unicode-lookup" \
    "$PINNED_UNICODE_LOOKUP_PATCH" \
    "$PINNED_UNICODE_LOOKUP_PATCH_SHA256" \
    "$1"
}

verify_and_apply_writeback_patch() {
  verify_and_apply_reviewed_patch \
    "Lowlevel-writeback-errors" \
    "$PINNED_WRITEBACK_PATCH" \
    "$PINNED_WRITEBACK_PATCH_SHA256" \
    "$1"
}

verify_and_apply_device_sync_error_patch() {
  verify_and_apply_reviewed_patch \
    "Darwin-device-sync-errors" \
    "$PINNED_DEVICE_SYNC_ERROR_PATCH" \
    "$PINNED_DEVICE_SYNC_ERROR_PATCH_SHA256" \
    "$1"
}

verify_and_apply_volume_rename_patch() {
  verify_and_apply_reviewed_patch \
    "Darwin-volume-rename" \
    "$PINNED_VOLUME_RENAME_PATCH" \
    "$PINNED_VOLUME_RENAME_PATCH_SHA256" \
    "$1"
}

prepare_pinned_macfuse_headers() {
  run_as_build_user /bin/bash -c '
    set -euo pipefail
    source_dir="$1"
    minimum_macos_version="$2"
    frameworks="$3"
    cd "$source_dir"
    export CC=/usr/bin/clang
    export CFLAGS="-O2 -g -fno-strict-aliasing -Wall -mmacosx-version-min=$minimum_macos_version"
    export CPPFLAGS="-F$frameworks"
    export LDFLAGS="-F$frameworks -mmacosx-version-min=$minimum_macos_version"
    /bin/bash ./makeconf.sh
    ./configure --prefix=/usr/local --disable-util --disable-example --disable-mtab
    for header in fuse.h fuse_common.h fuse_lowlevel.h fuse_opt.h config.h; do
      [[ -f "include/$header" && ! -L "include/$header" ]] || {
        echo "Pinned macFUSE source did not produce a required header: $header" >&2
        exit 1
      }
    done
  ' /bin/bash \
    "$MACFUSE_SOURCE_DIR" \
    "$MACFUSE_MINIMUM_MACOS_VERSION" \
    "$MACFUSE_FRAMEWORKS_SOURCE"
}

build_source() {
  local source_dir
  source_dir="$(/usr/bin/find "$BUILD_DIR" -maxdepth 1 -type d -name 'ntfs-3g-*' -print -quit)"
  if [[ -z "$source_dir" ]]; then
    echo "Unable to locate unpacked ntfs-3g source tree in $BUILD_DIR" >&2
    exit 1
  fi

  local jobs
  jobs="$(/usr/sbin/sysctl -n hw.ncpu 2>/dev/null || /bin/echo 4)"
  prepare_pinned_macfuse_headers
  verify_and_apply_pinned_device_patch "$source_dir"
  verify_and_apply_destdir_install_patch "$source_dir"
  verify_and_apply_lowlevel_patch "$source_dir"
  verify_and_apply_library_correctness_patch "$source_dir"
  verify_and_apply_xattr_fallback_patch "$source_dir"
  verify_and_apply_lookup_error_patch "$source_dir"
  verify_and_apply_directory_sync_patch "$source_dir"
  verify_and_apply_creation_time_patch "$source_dir"
  verify_and_apply_write_error_patch "$source_dir"
  verify_and_apply_unicode_lookup_patch "$source_dir"
  verify_and_apply_writeback_patch "$source_dir"
  verify_and_apply_device_sync_error_patch "$source_dir"
  verify_and_apply_volume_rename_patch "$source_dir"

  STAGING_DIR="$(run_as_build_user /usr/bin/mktemp -d "$BUILD_DIR/stage.XXXXXX")"
  [[ "$STAGING_DIR" == "$BUILD_DIR/stage."* && -d "$STAGING_DIR" ]] || {
    echo "Unable to create a safe staging directory." >&2
    exit 1
  }
  [[ "$(/usr/bin/stat -f '%u' "$STAGING_DIR")" == "$BUILD_UID" ]] || {
    echo "Staging directory is not owned by the non-root build user." >&2
    exit 1
  }

  run_as_build_user /bin/bash -c '
    set -euo pipefail
    source_dir="$1"
    runtime_prefix="$2"
    jobs="$3"
    staging_dir="$4"
    macfuse_library="$5"
    macfuse_include="$6"
    minimum_macos_version="$7"
    cd "$source_dir"
    export CC=/usr/bin/clang
    export CFLAGS="-O2 -g -Wall -DNTFSACCESS_ADAPTIVE_MTIME_MODE=2 -mmacosx-version-min=$minimum_macos_version"
    export LDFLAGS="${LDFLAGS:+$LDFLAGS }-mmacosx-version-min=$minimum_macos_version"
    export MACOSX_DEPLOYMENT_TARGET="$minimum_macos_version"
    /bin/bash ./autogen.sh
    FUSE_MODULE_CFLAGS="-I$macfuse_include -D_FILE_OFFSET_BITS=64" \
    FUSE_MODULE_LIBS="$macfuse_library -pthread" ./configure \
      --prefix="$runtime_prefix" \
      --exec-prefix="$runtime_prefix" \
      --enable-extras \
      --disable-static
    if [[ "$(/usr/bin/id -u)" == "0" ]]; then
      echo "Refusing to run make as root." >&2
      exit 1
    fi
    /usr/bin/make -j"$jobs"
    /usr/bin/make install DESTDIR="$staging_dir"
  ' /bin/bash \
    "$source_dir" \
    "$RUNTIME_PREFIX" \
    "$jobs" \
    "$STAGING_DIR" \
    "$MACFUSE_LIBRARY_SOURCE" \
    "$MACFUSE_SOURCE_DIR/include" \
    "$MACFUSE_MINIMUM_MACOS_VERSION"

  promote_lowlevel_frontend

  local unexpected_owner
  unexpected_owner="$(/usr/bin/find "$BUILD_DIR" ! -uid "$BUILD_UID" -print -quit)"
  [[ -z "$unexpected_owner" ]] || {
    echo "Root-owned source artifact detected before installation: $unexpected_owner" >&2
    exit 1
  }
}

promote_lowlevel_frontend() {
  local staged_root="$STAGING_DIR$RUNTIME_PREFIX"
  local lowlevel_worker="$staged_root/bin/lowntfs-3g"
  local packaged_worker="$staged_root/bin/ntfs-3g"
  local path=""

  for path in "$lowlevel_worker" "$packaged_worker"; do
    if [[ ! -f "$path" || -L "$path" \
        || "$(/usr/bin/stat -f '%u' "$path" 2>/dev/null)" != "$BUILD_UID" \
        || "$(/usr/bin/stat -f '%l' "$path" 2>/dev/null)" != "1" ]]; then
      echo "Staged NTFS frontend is unavailable or unsafe: $path" >&2
      exit 1
    fi
  done

  run_as_build_user /bin/mv -f "$lowlevel_worker" "$packaged_worker"
  [[ -f "$packaged_worker" && ! -L "$packaged_worker" \
      && "$(/usr/bin/stat -f '%u' "$packaged_worker")" == "$BUILD_UID" \
      && "$(/usr/bin/stat -f '%l' "$packaged_worker")" == "1" ]] || {
    echo "Unable to promote the generation-aware low-level frontend." >&2
    exit 1
  }
}

validate_install_command() {
  local owner=""
  local mode=""

  [[ -x /usr/bin/install && ! -L /usr/bin/install ]] || {
    echo "Required system installer is unavailable or unsafe: /usr/bin/install" >&2
    exit 1
  }
  owner="$(/usr/bin/stat -f '%u' /usr/bin/install 2>/dev/null || true)"
  mode="$(/usr/bin/stat -f '%Lp' /usr/bin/install 2>/dev/null || true)"
  if [[ "$owner" != "0" || ! "$mode" =~ ^[0-7]+$ ]] || (( (8#$mode & 022) != 0 )); then
    echo "Required system installer is not a safe root-owned executable: /usr/bin/install" >&2
    exit 1
  fi
}

path_has_acl() {
  local path="$1"
  /bin/ls -lde "$path" 2>/dev/null | /usr/bin/awk 'NR > 1 { found = 1 } END { exit(found ? 0 : 1) }'
}

binary_contains_literal() {
  local binary="$1"
  local literal="$2"
  /usr/bin/strings "$binary" | /usr/bin/grep -F "$literal" >/dev/null
}

unsigned_macho_sha256() {
  local source="$1"
  local temporary_directory=""
  local temporary_file=""
  local digest=""

  temporary_directory="$(/usr/bin/mktemp -d /private/tmp/ntfsaccess-unsigned-macho.XXXXXX)" || return 1
  temporary_file="$temporary_directory/payload"
  /bin/chmod 700 "$temporary_directory" || return 1
  if ! /bin/cp "$source" "$temporary_file" \
      || ! /usr/bin/codesign --remove-signature "$temporary_file" >/dev/null 2>&1; then
    /bin/rm -f "$temporary_file"
    /bin/rmdir "$temporary_directory" 2>/dev/null || true
    return 1
  fi
  digest="$(/usr/bin/shasum -a 256 "$temporary_file" | /usr/bin/awk '{ print $1 }')" || digest=""
  /bin/rm -f "$temporary_file"
  /bin/rmdir "$temporary_directory" 2>/dev/null || true
  [[ "$digest" =~ ^[[:xdigit:]]{64}$ ]] || return 1
  /usr/bin/printf '%s\n' "$digest"
}

validate_generation_aware_lowlevel_toolchain() {
  local root="${1%/}"
  local path="$root/bin/ntfs-3g"

  if ! binary_contains_literal "$path" "$RUNTIME_PREFIX/lib/ntfs-3g"; then
    echo "Managed ntfs-3g does not contain the canonical runtime plugin path: $path" >&2
    return 1
  fi
  if ! binary_contains_literal "$path" 'NTFSAccessLowLevelAdaptiveMtime=existing-open-v1'; then
    echo "Managed ntfs-3g is not the generation-aware low-level frontend: $path" >&2
    return 1
  fi
  if ! binary_contains_literal "$path" 'NTFSAccessFinder=volume-rename-v1'; then
    echo "Managed ntfs-3g lacks Finder volume renaming." >&2
    return 1
  fi
  if ! binary_contains_literal "$path" 'NTFSAccessWritebackErrors=close-v1'; then
    echo "Managed ntfs-3g lacks writeback error reporting." >&2
    return 1
  fi
  if ! binary_contains_literal "$root/lib/libntfs-3g.89.dylib" 'NTFSAccessDeviceSyncErrors=full-v1'; then
    echo "Managed NTFS library lacks device sync error reporting." >&2
    return 1
  fi
  if binary_contains_literal "$path" 'attr_timeout=10'; then
    echo "Rejected version-3 attribute cache marker found in managed ntfs-3g: $path" >&2
    return 1
  fi
  if binary_contains_literal "$path" 'NTFSAccessAdaptiveMtime=existing-open-v1'; then
    echo "Rejected version-3 adaptive mtime marker found in managed ntfs-3g: $path" >&2
    return 1
  fi
  path="$root/lib/libfuse.2.dylib"
  if binary_contains_literal "$path" 'NTFSAccessLinkAwareAttrTimeout=1'; then
    echo "Rejected link-aware libfuse marker found in managed library: $path" >&2
    return 1
  fi
}

atomic_exchange_paths() {
  local first_path="$1"
  local second_path="$2"
  local parent_path=""

  if [[ ! -d "$first_path" || -L "$first_path" || ! -d "$second_path" || -L "$second_path" ]]; then
    echo "Atomic toolchain exchange requires two real directories." >&2
    return 1
  fi
  if [[ "$(/usr/bin/dirname "$first_path")" != "$(/usr/bin/dirname "$second_path")" ]]; then
    echo "Atomic toolchain exchange requires paths in the same directory." >&2
    return 1
  fi
  if [[ ! -x /usr/bin/ruby || -L /usr/bin/ruby ]]; then
    echo "System Ruby is required for atomic toolchain activation." >&2
    return 1
  fi

  parent_path="$(/usr/bin/dirname "$first_path")"
  /usr/bin/env -i PATH="$TRUSTED_PATH" LC_ALL=C LANG=C \
    /usr/bin/ruby --disable-gems -rfiddle -e '
      renamex = Fiddle::Function.new(
        Fiddle::Handle::DEFAULT["renamex_np"],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT],
        Fiddle::TYPE_INT
      )
      result = renamex.call(ARGV[0], ARGV[1], 2) # RENAME_SWAP
      abort("renamex_np(RENAME_SWAP) failed: errno #{Fiddle.last_error}") unless result == 0
    ' "$first_path" "$second_path" || return 1
  if ! durably_sync_paths "$parent_path"; then
    echo "Toolchain exchange completed, but its parent directory could not be durably synchronized." >&2
    return 2
  fi
}

durably_sync_paths() {
  [[ "$#" -gt 0 ]] || return 0
  /usr/bin/perl -MIO::Handle -MFcntl=O_RDONLY -e '
    for my $path (@ARGV) {
      sysopen(my $handle, $path, O_RDONLY) or die "open $path: $!\n";
      $handle->sync or die "fsync $path: $!\n";
    }
  ' "$@"
}

validate_managed_snapshot_shape() {
  local root="${1%/}"
  local expected_uid="$BUILD_UID"
  local specifications=("directory:0755:.")
  local relative_path=""

  if [[ "$EUID" -eq 0 ]]; then expected_uid=0; fi
  [[ -n "$expected_uid" ]] || return 1
  for relative_path in "${MANAGED_DIRECTORIES[@]}"; do
    specifications+=("directory:0755:$relative_path")
  done
  for relative_path in "${RUNTIME_ARTIFACTS[@]}"; do
    specifications+=("file:0755:$relative_path")
  done
  for relative_path in "${DATA_ARTIFACTS[@]}"; do
    specifications+=("file:0644:$relative_path")
  done

  /usr/bin/perl -MFile::Find -MFcntl=:mode -e '
    use strict;
    use warnings;

    my ($root, $expected_uid, @specifications) = @ARGV;
    my %expected;
    for my $specification (@specifications) {
      my ($type, $mode, $relative) = split(/:/, $specification, 3);
      defined($relative) && $relative ne "" && !$expected{$relative}
        or die "invalid or duplicate managed-tree specification\n";
      $expected{$relative} = [$type, oct($mode)];
    }
    my @root_stat = lstat($root);
    @root_stat && S_ISDIR($root_stat[2]) && !S_ISLNK($root_stat[2])
      or die "managed snapshot root is not a real directory\n";
    my $root_device = $root_stat[0];
    my %seen;

    sub acl_line_count {
      my ($path) = @_;
      open(my $handle, "-|", "/bin/ls", "-lde", $path)
        or die "start ACL inspection for $path: $!\n";
      my $lines = 0;
      $lines += 1 while <$handle>;
      close($handle) or die "ACL inspection failed for $path\n";
      return $lines;
    }

    find({
      no_chdir => 1,
      wanted => sub {
        my $path = $File::Find::name;
        my @metadata = lstat($path);
        @metadata or die "lstat $path: $!\n";
        if (S_ISDIR($metadata[2]) && $metadata[0] != $root_device) {
          $File::Find::prune = 1;
          die "managed snapshot crosses a filesystem boundary: $path\n";
        }
        my $relative = $path eq $root ? "." : substr($path, length($root) + 1);
        my $specification = $expected{$relative}
          or die "unexpected managed snapshot entry: $relative\n";
        !$seen{$relative}++ or die "duplicate managed snapshot entry: $relative\n";
        my ($type, $mode) = @$specification;
        if ($type eq "directory") {
          S_ISDIR($metadata[2]) && !S_ISLNK($metadata[2])
            or die "managed snapshot directory has the wrong type: $relative\n";
        } elsif ($type eq "file") {
          S_ISREG($metadata[2]) && !S_ISLNK($metadata[2]) && $metadata[3] == 1
            or die "managed snapshot file has the wrong type or link count: $relative\n";
        } else {
          die "invalid managed snapshot type: $type\n";
        }
        $metadata[4] == $expected_uid
          or die "managed snapshot entry has the wrong owner: $relative\n";
        ($metadata[2] & 07777) == $mode
          or die "managed snapshot entry has the wrong mode: $relative\n";
        acl_line_count($path) == 1
          or die "managed snapshot entry has an ACL or unsafe name: $relative\n";
      }
    }, $root);

    for my $relative (keys %expected) {
      $seen{$relative} or die "managed snapshot entry is missing: $relative\n";
    }
  ' "$root" "$expected_uid" "${specifications[@]}"
}

validate_managed_snapshot_with_marker() {
  local root="${1%/}"
  local expected_marker="$2"
  local relative_path=""
  local marker_value=""

  validate_managed_snapshot_shape "$root" || return 1
  for relative_path in "${RUNTIME_ARTIFACTS[@]}"; do
    validate_macho_artifact "$root/$relative_path" "$relative_path" final "$root" || return 1
  done
  marker_value="$(/bin/cat "$root/$MANAGED_MARKER_NAME")" || return 1
  [[ "$marker_value" == "$expected_marker" ]] \
    && validate_managed_marker "$root/$MANAGED_MARKER_NAME" "$expected_marker" || {
    echo "Managed toolchain provenance marker is invalid: $root" >&2
    return 1
  }
  if [[ "$expected_marker" == "$MANAGED_MARKER_CONTENT" ]]; then
    validate_generation_aware_lowlevel_toolchain "$root" || return 1
  fi
}

validate_managed_snapshot() {
  validate_managed_snapshot_with_marker "${1%/}" "$MANAGED_MARKER_CONTENT"
}

durably_sync_managed_snapshot() {
  local root="${1%/}"
  local paths=()
  local relative_path=""
  local index=0

  validate_managed_snapshot_shape "$root" || return 1
  for relative_path in "${RUNTIME_ARTIFACTS[@]}" "${DATA_ARTIFACTS[@]}"; do
    paths+=("$root/$relative_path")
  done
  for ((index=${#MANAGED_DIRECTORIES[@]} - 1; index >= 0; index--)); do
    paths+=("$root/${MANAGED_DIRECTORIES[$index]}")
  done
  paths+=("$root")
  durably_sync_paths "${paths[@]}"
}

toolchain_snapshot_id() {
  local root="$1"
  root="${root%/}"
  [[ -d "$root" && ! -L "$root" ]] || return 1
  /usr/bin/perl -MFile::Find -MDigest::SHA -MFcntl=:DEFAULT,O_NOFOLLOW -MFcntl=:mode -e '
    use strict;
    use warnings;

    my $root = shift @ARGV;
    my @root_stat = lstat($root);
    @root_stat && S_ISDIR($root_stat[2]) && !S_ISLNK($root_stat[2])
      or die "snapshot root is not a real directory\n";
    my $root_device = $root_stat[0];
    my @paths;
    find({
      no_chdir => 1,
      wanted => sub {
        my $path = $File::Find::name;
        my @metadata = lstat($path);
        @metadata or die "lstat $path: $!\n";
        if (S_ISDIR($metadata[2]) && $metadata[0] != $root_device) {
          $File::Find::prune = 1;
          die "snapshot crosses a filesystem boundary: $path\n";
        }
        push @paths, $path;
      }
    }, $root);

    my $snapshot = Digest::SHA->new(256);
    sub add_field {
      my ($value) = @_;
      $value = "" unless defined $value;
      $snapshot->add(pack("N", length($value)), $value);
    }
    sub command_output {
      my (@command) = @_;
      open(my $handle, "-|", @command) or die "start @command: $!\n";
      local $/;
      my $output = <$handle> // "";
      close($handle) or die "command failed: @command\n";
      return $output;
    }

    for my $path (sort { $a cmp $b } @paths) {
      my @before = lstat($path);
      @before or die "lstat $path: $!\n";
      my $relative = $path eq $root ? "." : substr($path, length($root) + 1);
      my $type = S_ISDIR($before[2]) ? "directory"
        : S_ISREG($before[2]) ? "file"
        : S_ISLNK($before[2]) ? "symlink"
        : die "unsupported snapshot entry type: $path\n";
      if ($type eq "file" && $before[3] != 1) {
        die "snapshot file has multiple hard links: $path\n";
      }

      my $acl_listing = command_output("/bin/ls", "-lde", $path);
      my @acl_lines = split(/\n/, $acl_listing, -1);
      pop @acl_lines if @acl_lines && $acl_lines[-1] eq "";
      @acl_lines == 1 or die "snapshot entry has an ACL or unsafe name: $path\n";
      my $flags = command_output("/usr/bin/stat", "-f", "%f", $path);
      chomp $flags;
      $flags =~ /^\d+$/ or die "invalid file flags for $path\n";
      my $extended_attributes = command_output("/usr/bin/xattr", "-l", $path);

      add_field($relative);
      add_field($type);
      add_field(join(":", $before[4], $before[5], $before[2] & 07777, $before[3], $flags));
      add_field($extended_attributes);

      if ($type eq "file") {
        sysopen(my $handle, $path, O_RDONLY | O_NOFOLLOW)
          or die "open snapshot file $path: $!\n";
        my @opened = stat($handle);
        @opened && S_ISREG($opened[2]) && $opened[3] == 1
          or die "snapshot file changed before hashing: $path\n";
        my $file_hash = Digest::SHA->new(256);
        while (1) {
          my $read = sysread($handle, my $buffer, 1024 * 1024);
          defined($read) or die "read snapshot file $path: $!\n";
          last if $read == 0;
          $file_hash->add($buffer);
        }
        my @after = stat($handle);
        @after or die "restat snapshot file $path: $!\n";
        for my $index (0, 1, 2, 3, 4, 5, 7, 9, 10) {
          $opened[$index] == $after[$index]
            or die "snapshot file changed while hashing: $path\n";
        }
        close($handle) or die "close snapshot file $path: $!\n";
        add_field($file_hash->hexdigest);
      } elsif ($type eq "symlink") {
        my $target = readlink($path);
        defined($target) or die "readlink $path: $!\n";
        add_field($target);
      } else {
        add_field("");
      }
    }
    print $snapshot->hexdigest, "\n";
  ' "$root"
}

snapshot_matches_identity() {
  local path="$1"
  local expected_id="$2"
  local actual_id=""
  [[ -d "$path" && ! -L "$path" ]] || return 1
  actual_id="$(toolchain_snapshot_id "$path")" || return 1
  [[ "$actual_id" == "$expected_id" ]]
}

remove_identified_snapshot() {
  local path="$1"
  local expected_id="$2"
  snapshot_matches_identity "$path" "$expected_id" || return 1
  /bin/rm -rf "$path" || return 1
  [[ ! -e "$path" && ! -L "$path" ]]
}

configure_activation_transaction_paths() {
  local prefix_parent=""
  prefix_parent="$(/usr/bin/dirname "$PREFIX")"
  ACTIVATION_TRANSACTION_ROOT="$prefix_parent/.ntfsaccess-toolchain.transaction"
  ACTIVATION_TRANSACTION_STATE="$ACTIVATION_TRANSACTION_ROOT/state"
  ACTIVATION_TRANSACTION_VERSION="$ACTIVATION_TRANSACTION_ROOT/version"
  ACTIVATION_TRANSACTION_CANDIDATE_ID="$ACTIVATION_TRANSACTION_ROOT/candidate-id"
  ACTIVATION_TRANSACTION_PREVIOUS_ID="$ACTIVATION_TRANSACTION_ROOT/previous-id"
  ACTIVATION_TRANSACTION_PEER_NAME="$ACTIVATION_TRANSACTION_ROOT/peer-name"
  ACTIVATION_TRANSACTION_CANDIDATE_NAME="$ACTIVATION_TRANSACTION_ROOT/candidate-name"
}

validate_activation_transaction_file() {
  local path="$1"
  [[ -f "$path" && ! -L "$path" ]] || return 1
  validate_installed_path "$path" || return 1
  [[ "$(/usr/bin/stat -f '%Lp' "$path")" == "600" ]]
}

validate_activation_transaction() {
  local state=""
  local peer_name=""
  [[ -d "$ACTIVATION_TRANSACTION_ROOT" && ! -L "$ACTIVATION_TRANSACTION_ROOT" ]] || return 1
  validate_installed_path "$ACTIVATION_TRANSACTION_ROOT" || return 1
  [[ "$(/usr/bin/stat -f '%Lp' "$ACTIVATION_TRANSACTION_ROOT")" == "700" ]] || return 1
  validate_activation_transaction_file "$ACTIVATION_TRANSACTION_VERSION" || return 1
  validate_activation_transaction_file "$ACTIVATION_TRANSACTION_STATE" || return 1
  validate_activation_transaction_file "$ACTIVATION_TRANSACTION_CANDIDATE_ID" || return 1
  validate_activation_transaction_file "$ACTIVATION_TRANSACTION_PREVIOUS_ID" || return 1
  validate_activation_transaction_file "$ACTIVATION_TRANSACTION_PEER_NAME" || return 1
  validate_activation_transaction_file "$ACTIVATION_TRANSACTION_CANDIDATE_NAME" || return 1
  [[ "$(<"$ACTIVATION_TRANSACTION_VERSION")" == "2" ]] || return 1
  state="$(<"$ACTIVATION_TRANSACTION_STATE")"
  [[ "$state" == "prepared" || "$state" == "committed" ]] || return 1
  [[ "$(<"$ACTIVATION_TRANSACTION_CANDIDATE_ID")" =~ ^[[:xdigit:]]{64}$ ]] || return 1
  [[ "$(<"$ACTIVATION_TRANSACTION_PREVIOUS_ID")" == "absent" \
      || "$(<"$ACTIVATION_TRANSACTION_PREVIOUS_ID")" =~ ^[[:xdigit:]]{64}$ ]] || return 1
  peer_name="$(<"$ACTIVATION_TRANSACTION_PEER_NAME")"
  [[ "$peer_name" == .ntfsaccess-toolchain.previous.* \
      && "$peer_name" != */* && "$peer_name" != *$'\n'* && "$peer_name" != *$'\r'* ]] || return 1
  peer_name="$(<"$ACTIVATION_TRANSACTION_CANDIDATE_NAME")"
  [[ "$peer_name" == .ntfsaccess-toolchain.new.* \
      && "$peer_name" != */* && "$peer_name" != *$'\n'* && "$peer_name" != *$'\r'* ]] || return 1
}

write_activation_transaction_state() {
  local state="$1"
  local temporary=""
  validate_activation_transaction || return 1
  temporary="$(/usr/bin/mktemp "$ACTIVATION_TRANSACTION_ROOT/.state.XXXXXX")" || return 1
  /usr/bin/printf '%s\n' "$state" > "$temporary" || return 1
  /bin/chmod 600 "$temporary" || return 1
  if [[ "$EUID" -eq 0 ]]; then /usr/sbin/chown root:wheel "$temporary" || return 1; fi
  durably_sync_paths "$temporary" || return 1
  /bin/mv -f "$temporary" "$ACTIVATION_TRANSACTION_STATE" || return 1
  durably_sync_paths "$ACTIVATION_TRANSACTION_ROOT" || return 1
  validate_activation_transaction
}

prepare_activation_transaction() {
  local candidate_id="$1"
  local previous_id="$2"
  local peer_name="$3"
  local candidate_name="$4"
  local prefix_parent=""
  local staging=""

  configure_activation_transaction_paths
  [[ ! -e "$ACTIVATION_TRANSACTION_ROOT" && ! -L "$ACTIVATION_TRANSACTION_ROOT" ]] || return 1
  prefix_parent="$(/usr/bin/dirname "$PREFIX")"
  staging="$(/usr/bin/mktemp -d "$prefix_parent/.ntfsaccess-toolchain.transaction.preparing.XXXXXX")" || return 1
  if ! (
    set -e
    /bin/chmod 700 "$staging" || exit 1
    if [[ "$EUID" -eq 0 ]]; then /usr/sbin/chown root:wheel "$staging" || exit 1; fi
    for entry in version state candidate-id previous-id peer-name candidate-name; do
      /usr/bin/install -m 600 /dev/null "$staging/$entry" || exit 1
      if [[ "$EUID" -eq 0 ]]; then /usr/sbin/chown root:wheel "$staging/$entry" || exit 1; fi
    done
    /usr/bin/printf '2\n' > "$staging/version" || exit 1
    /usr/bin/printf 'prepared\n' > "$staging/state" || exit 1
    /usr/bin/printf '%s\n' "$candidate_id" > "$staging/candidate-id" || exit 1
    /usr/bin/printf '%s\n' "$previous_id" > "$staging/previous-id" || exit 1
    /usr/bin/printf '%s\n' "$peer_name" > "$staging/peer-name" || exit 1
    /usr/bin/printf '%s\n' "$candidate_name" > "$staging/candidate-name" || exit 1
    durably_sync_paths "$staging/version" "$staging/state" "$staging/candidate-id" \
      "$staging/previous-id" "$staging/peer-name" "$staging/candidate-name" "$staging" || exit 1
  ); then
    if [[ "$(/usr/bin/dirname "$staging")" == "$prefix_parent" \
        && "$(/usr/bin/basename "$staging")" == .ntfsaccess-toolchain.transaction.preparing.* \
        && -d "$staging" && ! -L "$staging" ]]; then
      /bin/rm -rf "$staging" || true
      durably_sync_paths "$prefix_parent" || true
    fi
    return 1
  fi
  if ! /bin/mv "$staging" "$ACTIVATION_TRANSACTION_ROOT"; then
    if [[ "$(/usr/bin/dirname "$staging")" == "$prefix_parent" \
        && "$(/usr/bin/basename "$staging")" == .ntfsaccess-toolchain.transaction.preparing.* \
        && -d "$staging" && ! -L "$staging" ]]; then
      /bin/rm -rf "$staging" || true
      durably_sync_paths "$prefix_parent" || true
    fi
    return 1
  fi
  durably_sync_paths "$prefix_parent" || return 1
  validate_activation_transaction
}

recover_interrupted_activation_transaction() {
  local prefix_parent=""
  local peer_name=""
  local peer_path=""
  local candidate_name=""
  local candidate_path=""
  local state=""
  local candidate_id=""
  local previous_id=""
  local prefix_id=""
  local peer_id=""
  local staged_candidate_id=""

  configure_activation_transaction_paths
  [[ -e "$ACTIVATION_TRANSACTION_ROOT" || -L "$ACTIVATION_TRANSACTION_ROOT" ]] || return 0
  validate_activation_transaction || {
    echo "Refusing to recover an unrecognized NTFS Access toolchain transaction." >&2
    return 1
  }
  prefix_parent="$(/usr/bin/dirname "$PREFIX")"
  peer_name="$(<"$ACTIVATION_TRANSACTION_PEER_NAME")"
  peer_path="$prefix_parent/$peer_name"
  candidate_name="$(<"$ACTIVATION_TRANSACTION_CANDIDATE_NAME")"
  candidate_path="$prefix_parent/$candidate_name"
  state="$(<"$ACTIVATION_TRANSACTION_STATE")"
  candidate_id="$(<"$ACTIVATION_TRANSACTION_CANDIDATE_ID")"
  previous_id="$(<"$ACTIVATION_TRANSACTION_PREVIOUS_ID")"
  for tree_path in "$PREFIX" "$peer_path" "$candidate_path"; do
    if [[ -e "$tree_path" || -L "$tree_path" ]]; then
      [[ -d "$tree_path" && ! -L "$tree_path" ]] || {
        echo "Toolchain transaction path is not a real directory: $tree_path" >&2
        return 1
      }
    fi
  done
  if [[ -d "$PREFIX" ]]; then prefix_id="$(toolchain_snapshot_id "$PREFIX")" || return 1; fi
  if [[ -d "$peer_path" ]]; then peer_id="$(toolchain_snapshot_id "$peer_path")" || return 1; fi
  if [[ -d "$candidate_path" ]]; then staged_candidate_id="$(toolchain_snapshot_id "$candidate_path")" || return 1; fi

  if [[ "$state" == "committed" ]]; then
    [[ "$prefix_id" == "$candidate_id" ]] || return 1
    [[ ( ! -e "$peer_path" && ! -L "$peer_path" ) || "$peer_id" == "$previous_id" ]] || return 1
    [[ ( ! -e "$candidate_path" && ! -L "$candidate_path" ) || "$staged_candidate_id" == "$candidate_id" ]] || return 1
    if [[ -d "$peer_path" ]]; then
      [[ "$previous_id" != "absent" ]] || return 1
      remove_identified_snapshot "$peer_path" "$previous_id" || return 1
    fi
    if [[ -d "$candidate_path" ]]; then
      remove_identified_snapshot "$candidate_path" "$candidate_id" || return 1
    fi
  elif [[ "$previous_id" == "absent" ]]; then
    if [[ "$prefix_id" == "$candidate_id" ]]; then remove_identified_snapshot "$PREFIX" "$candidate_id" || return 1; fi
    [[ ! -e "$PREFIX" && ! -L "$PREFIX" ]] || return 1
    if [[ "$peer_id" == "$candidate_id" ]]; then remove_identified_snapshot "$peer_path" "$candidate_id" || return 1; fi
    [[ ! -e "$peer_path" && ! -L "$peer_path" ]] || return 1
    if [[ "$staged_candidate_id" == "$candidate_id" ]]; then remove_identified_snapshot "$candidate_path" "$candidate_id" || return 1; fi
    [[ ! -e "$candidate_path" && ! -L "$candidate_path" ]] || return 1
  elif [[ "$prefix_id" == "$candidate_id" && "$peer_id" == "$previous_id" ]]; then
    snapshot_matches_identity "$PREFIX" "$candidate_id" || return 1
    snapshot_matches_identity "$peer_path" "$previous_id" || return 1
    atomic_exchange_paths "$PREFIX" "$peer_path" || return 1
    remove_identified_snapshot "$peer_path" "$candidate_id" || return 1
  elif [[ "$prefix_id" == "$previous_id" && "$peer_id" == "$candidate_id" ]]; then
    remove_identified_snapshot "$peer_path" "$candidate_id" || return 1
  elif [[ "$prefix_id" == "$previous_id" && -z "$peer_id" \
      && "$staged_candidate_id" == "$candidate_id" ]]; then
    remove_identified_snapshot "$candidate_path" "$candidate_id" || return 1
  elif [[ "$prefix_id" == "$previous_id" && -z "$peer_id" \
      && -z "$staged_candidate_id" ]]; then
    : # Candidate cleanup completed before the prepared journal was removed.
  else
    echo "Toolchain transaction trees do not match their durable identities; refusing recovery." >&2
    return 1
  fi
  durably_sync_paths "$prefix_parent" || return 1
  /bin/rm -rf "$ACTIVATION_TRANSACTION_ROOT" || return 1
  [[ ! -e "$ACTIVATION_TRANSACTION_ROOT" && ! -L "$ACTIVATION_TRANSACTION_ROOT" ]] || return 1
  durably_sync_paths "$prefix_parent"
}

secure_copy_staged_artifact() {
  local source_path="$1"
  local destination_path="$2"
  local expected_uid="${3:-$BUILD_UID}"

  /usr/bin/perl -MIO::Handle -MFcntl=:DEFAULT,O_NOFOLLOW -MFcntl=:mode -MDigest::SHA -e '
    use strict;
    use warnings;

    my ($source, $destination, $expected_uid) = @ARGV;
    sysopen(my $input, $source, O_RDONLY | O_NOFOLLOW)
      or die "open source: $!\n";
    my @before = stat($input);
    @before or die "stat source: $!\n";
    S_ISREG($before[2]) or die "source is not regular\n";
    $before[3] == 1 or die "source has multiple hard links\n";
    $before[4] == $expected_uid or die "source owner changed\n";
    ($before[2] & 0022) == 0 or die "source is group/world writable\n";

    sysopen(my $output, $destination, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600)
      or die "create destination: $!\n";
    binmode($input);
    binmode($output);
    my $digest = Digest::SHA->new(256);
    while (1) {
      my $read = sysread($input, my $buffer, 1024 * 1024);
      defined($read) or die "read source: $!\n";
      last if $read == 0;
      $digest->add($buffer);
      my $offset = 0;
      while ($offset < $read) {
        my $written = syswrite($output, $buffer, $read - $offset, $offset);
        defined($written) && $written > 0 or die "write destination: $!\n";
        $offset += $written;
      }
    }
    $output->sync or die "fsync destination: $!\n";
    close($output) or die "close destination: $!\n";

    my @after = stat($input);
    @after or die "restat source: $!\n";
    for my $index (0, 1, 3, 4, 7, 9, 10) {
      $before[$index] == $after[$index] or die "source changed while copying\n";
    }
    close($input) or die "close source: $!\n";
    print $digest->hexdigest, "\n";
  ' "$source_path" "$destination_path" "$expected_uid"
}

mach_o_architectures() {
  /usr/bin/lipo -archs "$1" 2>/dev/null
}

architectures_cover() {
  local consumer="$1"
  local dependency="$2"
  local consumer_architectures=""
  local dependency_architectures=""
  local architecture=""

  consumer_architectures="$(mach_o_architectures "$consumer")" || return 1
  dependency_architectures="$(mach_o_architectures "$dependency")" || return 1
  for architecture in $consumer_architectures; do
    case " $dependency_architectures " in
      *" $architecture "*) ;;
      *)
        echo "Dependency does not contain required architecture $architecture: $consumer -> $dependency" >&2
        return 1
        ;;
    esac
  done
}

macfuse_exported_symbols_hash() {
  local path="$1"
  local architecture="$2"
  /usr/bin/nm -arch "$architecture" -gjU "$path" | \
    /usr/bin/sort | \
    /usr/bin/shasum -a 256 | \
    /usr/bin/awk '{ print $1 }'
}

verify_exact_macfuse_architectures() {
  local path="$1"
  local architectures=""
  local architecture=""
  local required=""
  local actual_count=0

  architectures="$(/usr/bin/lipo -archs "$path" 2>/dev/null)" || return 1
  for required in "${MACFUSE_REQUIRED_ARCHITECTURES[@]}"; do
    case " $architectures " in
      *" $required "*) ;;
      *)
        echo "macFUSE custom library is missing required architecture $required: $path" >&2
        return 1
        ;;
    esac
  done
  for architecture in $architectures; do
    actual_count=$((actual_count + 1))
    case " ${MACFUSE_REQUIRED_ARCHITECTURES[*]} " in
      *" $architecture "*) ;;
      *)
        echo "macFUSE custom library has an unexpected architecture $architecture: $path" >&2
        return 1
        ;;
    esac
  done
  [[ "$actual_count" -eq "${#MACFUSE_REQUIRED_ARCHITECTURES[@]}" ]] || return 1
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

verify_compatible_macos_deployment_target() {
  local path="$1"
  local architectures=""
  local architecture=""
  local deployment_target=""

  architectures="$(mach_o_architectures "$path")" || return 1
  for architecture in $architectures; do
    deployment_target="$(/usr/bin/vtool -show-build -arch "$architecture" "$path" | /usr/bin/awk '$1 == "minos" { print $2; exit }')" || return 1
    if ! macos_version_is_at_most "$deployment_target" "$MACFUSE_MINIMUM_MACOS_VERSION"; then
      echo "Runtime requires a newer macOS release than $MACFUSE_MINIMUM_MACOS_VERSION: $path ($architecture $deployment_target)" >&2
      return 1
    fi
  done
}

verify_safe_macfuse_library_abi() {
  local path="$1"
  local architecture=""
  local install_name=""
  local version_line=""
  local deployment_target=""
  local library_symbols_hash=""
  local vendor_symbols_hash=""
  local unsigned_hash=""

  [[ -f "$path" && ! -L "$path" ]] || {
    echo "macFUSE library is missing or unsafe: $path" >&2
    return 1
  }
  if binary_contains_literal "$path" 'NTFSAccessLinkAwareAttrTimeout=1'; then
    echo "Rejected link-aware libfuse marker found in managed library: $path" >&2
    return 1
  fi
  unsigned_hash="$(unsigned_macho_sha256 "$path")" || return 1
  [[ "$unsigned_hash" == "$MACFUSE_VENDOR_UNSIGNED_SHA256" ]] || {
    echo "macFUSE library does not match the authenticated vendor payload: $path" >&2
    return 1
  }
  verify_exact_macfuse_architectures "$path" || return 1
  verify_exact_macfuse_architectures "$MACFUSE_LIBRARY_SOURCE" || {
    echo "macFUSE vendor ABI reference is not universal." >&2
    return 1
  }

  for architecture in "${MACFUSE_REQUIRED_ARCHITECTURES[@]}"; do
    install_name="$(/usr/bin/otool -arch "$architecture" -D "$path" | /usr/bin/awk 'NR == 2 { print }')" || return 1
    [[ "$install_name" == "$MACFUSE_EXPECTED_INSTALL_NAME" ]] || {
      echo "macFUSE library install name mismatch for $architecture: $install_name" >&2
      return 1
    }
    version_line="$(/usr/bin/otool -arch "$architecture" -L "$path" | /usr/bin/sed -n '2p')" || return 1
    [[ "$version_line" == *"$MACFUSE_EXPECTED_INSTALL_NAME (compatibility version $MACFUSE_EXPECTED_COMPATIBILITY_VERSION, current version $MACFUSE_EXPECTED_CURRENT_VERSION)"* ]] || {
      echo "macFUSE library ABI version mismatch for $architecture." >&2
      return 1
    }
    deployment_target="$(/usr/bin/vtool -show-build -arch "$architecture" "$path" | /usr/bin/awk '$1 == "minos" { print $2; exit }')" || return 1
    macos_version_is_at_most "$deployment_target" "$MACFUSE_MINIMUM_MACOS_VERSION" || {
      echo "macFUSE library deployment target is too new for $architecture: $deployment_target" >&2
      return 1
    }
    library_symbols_hash="$(macfuse_exported_symbols_hash "$path" "$architecture")" || return 1
    [[ "$library_symbols_hash" == "$MACFUSE_EXPORTED_SYMBOLS_SHA256" ]] || {
      echo "macFUSE library exported-symbol hash mismatch for $architecture." >&2
      return 1
    }
    vendor_symbols_hash="$(macfuse_exported_symbols_hash "$MACFUSE_LIBRARY_SOURCE" "$architecture")" || return 1
    [[ "$vendor_symbols_hash" == "$MACFUSE_EXPORTED_SYMBOLS_SHA256" ]] || {
      echo "macFUSE vendor ABI reference does not match the pinned symbol contract for $architecture." >&2
      return 1
    }
  done

  validate_macho_artifact "$path" "lib/libfuse.2.dylib" source \
    "$(/usr/bin/dirname "$(/usr/bin/dirname "$path")")" || return 1
}

verify_macfuse_vendor_library() {
  local path="$1"
  local requirement="=anchor apple generic and certificate leaf[subject.OU] = \"$MACFUSE_TEAM_ID\" and identifier \"libfuse.2\""

  /usr/bin/codesign --verify --strict --verbose=2 -R "$requirement" "$path" || {
    echo "macFUSE userspace library failed vendor signature verification: $path" >&2
    return 1
  }
}

verify_macfuse_library_source() {
  local path="$1"
  local architectures=""
  local host_architecture=""
  local source_hash=""

  [[ "$path" == "$MACFUSE_LIBRARY_SOURCE" && -f "$path" && ! -L "$path" ]] || {
    echo "macFUSE userspace library is missing, symlinked, or noncanonical: $path" >&2
    return 1
  }
  validate_root_owned_path "$path" || return 1
  if path_has_acl "$path"; then
    echo "macFUSE userspace library has an unexpected ACL: $path" >&2
    return 1
  fi
  verify_macfuse_vendor_library "$path" || return 1
  source_hash="$(/usr/bin/shasum -a 256 "$path" | /usr/bin/awk '{ print $1 }')" || return 1
  [[ "$source_hash" == "$MACFUSE_VENDOR_LIBRARY_SHA256" ]] || {
    echo "macFUSE vendor library SHA-256 does not match the qualified 5.3.3 payload." >&2
    return 1
  }
  verify_safe_macfuse_library_abi "$path" || return 1
  architectures="$(mach_o_architectures "$path")" || return 1
  host_architecture="$(/usr/bin/uname -m)"
  case " $architectures " in
    *" $host_architecture "*) ;;
    *)
      echo "macFUSE userspace library does not contain the host architecture $host_architecture." >&2
      return 1
      ;;
  esac
}

verify_macfuse_framework() {
  local path="$1"
  local expected="$MACFUSE_MFMOUNT_SOURCE"
  local requirement="=anchor apple generic and certificate leaf[subject.OU] = \"$MACFUSE_TEAM_ID\" and identifier \"io.macfuse.frameworks.mount\""

  [[ "$path" == "$expected" ]] || {
    echo "Unexpected macFUSE framework path: $path" >&2
    return 1
  }
  validate_secure_runtime_dependency "$path" || return 1
  /usr/bin/codesign --verify --strict --verbose=2 -R "$requirement" "$path" || {
    echo "macFUSE framework failed signature verification: $path" >&2
    return 1
  }
}

validate_external_macfuse_dependency() {
  local consumer="$1"
  local dependency="$2"

  verify_macfuse_framework "$dependency" || return 1
  architectures_cover "$consumer" "$dependency"
}

dependency_count() {
  local path="$1"
  local expected="$2"
  /usr/bin/otool -L "$path" | /usr/bin/awk -v expected="$expected" '/compatibility version/ && $1 == expected { count += 1 } END { print count + 0 }'
}

validate_macho_artifact() {
  local path="$1"
  local relative_path="$2"
  local phase="${3:-final}"
  local toolchain_root="${4:-$PREFIX}"
  local file_description=""
  local architectures=""
  local host_architecture=""
  local dependency=""
  local dylib_id=""
  local mach_header=""
  local resolved_dependency=""
  local requires_libntfs=0
  local saw_libntfs=0
  local saw_libfuse=0

  file_description="$(/usr/bin/file -b "$path")"
  [[ "$file_description" == *"Mach-O"* ]] || {
    echo "Runtime artifact is not a Mach-O file: $path ($file_description)" >&2
    return 1
  }
  mach_header="$(/usr/bin/otool -hv "$path")" || return 1
  case "$relative_path" in
    lib/*.dylib)
      [[ "$mach_header" == *" DYLIB "* ]] || {
        echo "Runtime library is not a Mach-O dylib: $path ($file_description)" >&2
        return 1
      }
      ;;
    *)
      requires_libntfs=1
      [[ "$mach_header" == *" EXECUTE "* ]] || {
        echo "Runtime tool is not a Mach-O executable: $path ($file_description)" >&2
        return 1
      }
      ;;
  esac

  host_architecture="$(/usr/bin/uname -m)"
  architectures="$(mach_o_architectures "$path")" || return 1
  case " $architectures " in
    *" $host_architecture "*) ;;
    *)
      echo "Runtime does not contain the host architecture $host_architecture: $path ($architectures)" >&2
      return 1
      ;;
  esac

  if /usr/bin/otool -l "$path" | /usr/bin/awk '$1 == "cmd" && $2 == "LC_RPATH" { found = 1 } END { exit(found ? 0 : 1) }'; then
    echo "Runtime contains an unexpected LC_RPATH: $path" >&2
    return 1
  fi

  if [[ "$relative_path" == lib/*.dylib ]]; then
    dylib_id="$(/usr/bin/otool -D "$path" | /usr/bin/awk 'NR == 2 { print }')"
    case "$relative_path:$phase:$dylib_id" in
      "lib/libntfs-3g.89.dylib:source:$RUNTIME_PREFIX/lib/libntfs-3g.89.dylib" | \
      "lib/libntfs-3g.89.dylib:source:@loader_path/libntfs-3g.89.dylib" | \
      "lib/libntfs-3g.89.dylib:final:@loader_path/libntfs-3g.89.dylib" | \
      "lib/libfuse.2.dylib:source:/usr/local/lib/libfuse.2.dylib" | \
      "lib/libfuse.2.dylib:final:/usr/local/lib/libfuse.2.dylib") ;;
      *)
        echo "Runtime library has an unexpected install name: $relative_path -> $dylib_id" >&2
        return 1
        ;;
    esac
  fi

  while IFS= read -r dependency; do
    [[ -n "$dependency" || "$dependency" == "$dylib_id" ]] || continue
    [[ "$dependency" != "$dylib_id" ]] || continue
    case "$dependency" in
      /usr/lib/* | /System/Library/*)
        ;;
      @loader_path/../lib/libntfs-3g.89.dylib)
        [[ "$relative_path" == bin/* || "$relative_path" == sbin/* ]] || {
          echo "Managed libntfs dependency has an invalid loader layout: $path -> $dependency" >&2
          return 1
        }
        resolved_dependency="$toolchain_root/lib/libntfs-3g.89.dylib"
        [[ -f "$resolved_dependency" && ! -L "$resolved_dependency" ]] || {
          echo "Managed libntfs dependency is missing: $resolved_dependency" >&2
          return 1
        }
        architectures_cover "$path" "$resolved_dependency" || return 1
        saw_libntfs=1
        ;;
      @loader_path/../lib/libfuse.2.dylib)
        [[ "$relative_path" == "bin/ntfs-3g" ]] || {
          echo "Managed libfuse dependency has an invalid loader layout: $path -> $dependency" >&2
          return 1
        }
        resolved_dependency="$toolchain_root/lib/libfuse.2.dylib"
        [[ -f "$resolved_dependency" && ! -L "$resolved_dependency" ]] || {
          echo "Managed libfuse dependency is missing: $resolved_dependency" >&2
          return 1
        }
        architectures_cover "$path" "$resolved_dependency" || return 1
        saw_libfuse=1
        ;;
      "$RUNTIME_PREFIX/lib/libntfs-3g.89.dylib")
        [[ "$phase" == "source" && ( "$relative_path" == bin/* || "$relative_path" == sbin/* ) ]] || {
          echo "Absolute managed libntfs dependency survived finalization: $path -> $dependency" >&2
          return 1
        }
        saw_libntfs=1
        ;;
      "$MACFUSE_LIBRARY_SOURCE")
        [[ "$phase" == "source" && "$relative_path" == "bin/ntfs-3g" ]] || {
          echo "External libfuse dependency survived finalization: $path -> $dependency" >&2
          return 1
        }
        saw_libfuse=1
        ;;
      "$MACFUSE_MFMOUNT_SOURCE")
        [[ "$relative_path" == "lib/libfuse.2.dylib" ]] || {
          echo "Unexpected direct macFUSE framework dependency: $path -> $dependency" >&2
          return 1
        }
        validate_external_macfuse_dependency "$path" "$dependency" || return 1
        ;;
      @loader_path/* | @rpath/* | @executable_path/*)
        echo "Runtime has a malformed or unresolvable dynamic dependency: $path -> $dependency" >&2
        return 1
        ;;
      *)
        echo "Runtime has an untrusted dynamic dependency: $path -> $dependency" >&2
        return 1
        ;;
    esac
  done < <(/usr/bin/otool -L "$path" | /usr/bin/awk '/compatibility version/ { print $1 }' | /usr/bin/sort -u)

  if [[ "$requires_libntfs" -eq 1 && "$saw_libntfs" -ne 1 ]]; then
    echo "Runtime tool does not link the managed libntfs-3g: $path" >&2
    return 1
  fi
  if [[ "$relative_path" == "bin/ntfs-3g" && "$saw_libfuse" -ne 1 ]]; then
    echo "ntfs-3g does not link the managed libfuse: $path" >&2
    return 1
  fi
  if [[ "$phase" == "final" ]]; then
    if ! /usr/bin/codesign --verify --strict --verbose=2 "$path"; then
      echo "Final runtime signature verification failed: $path" >&2
      return 1
    fi
  fi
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
  [[ "$desired_count" =~ ^[0-9]+$ && "$desired_count" -le 1 ]] || {
    echo "Runtime has duplicate target dependency entries: $path -> $desired" >&2
    return 1
  }
  for old_dependency in "$@"; do
    old_count="$(dependency_count "$path" "$old_dependency")" || return 1
    [[ "$old_count" =~ ^[0-9]+$ && "$old_count" -le 1 ]] || {
      echo "Runtime has duplicate source dependency entries: $path -> $old_dependency" >&2
      return 1
    }
    if [[ "$old_count" -eq 1 ]]; then
      [[ -z "$matched_old" ]] || {
        echo "Runtime contains multiple competing dependency locations: $path" >&2
        return 1
      }
      matched_old="$old_dependency"
    fi
  done

  if [[ "$desired_count" -eq 1 && -z "$matched_old" ]]; then
    return 0
  fi
  if [[ "$desired_count" -ne 0 || -z "$matched_old" ]]; then
    echo "Required runtime dependency is missing or ambiguous: $path -> $desired" >&2
    return 1
  fi
  /usr/bin/install_name_tool -change "$matched_old" "$desired" "$path"
  if [[ "$(dependency_count "$path" "$desired")" != "1" || "$(dependency_count "$path" "$matched_old")" != "0" ]]; then
    echo "Runtime dependency rewrite did not take effect: $path -> $desired" >&2
    return 1
  fi
}

ensure_dylib_id() {
  local path="$1"
  local desired="$2"
  shift 2
  local current=""
  local allowed=""

  current="$(/usr/bin/otool -D "$path" | /usr/bin/awk 'NR == 2 { print }')" || return 1
  if [[ "$current" == "$desired" ]]; then
    return 0
  fi
  for allowed in "$@"; do
    if [[ "$current" == "$allowed" ]]; then
      /usr/bin/install_name_tool -id "$desired" "$path"
      [[ "$(/usr/bin/otool -D "$path" | /usr/bin/awk 'NR == 2 { print }')" == "$desired" ]] || {
        echo "Runtime install-name rewrite did not take effect: $path" >&2
        return 1
      }
      return 0
    fi
  done
  echo "Runtime library has an unexpected install name: $path -> $current" >&2
  return 1
}

copy_authenticated_macfuse_payload() {
  local library_destination="$INSTALL_TREE/lib/libfuse.2.dylib"
  local license_destination="$INSTALL_TREE/share/licenses/macfuse/License.rtf"
  local library_source="$MACFUSE_LIBRARY_SOURCE"

  verify_macfuse_library_source "$library_source" || return 1
  secure_copy_staged_artifact "$library_source" "$library_destination" 0 >/dev/null || return 1
  /usr/bin/cmp -s "$library_source" "$library_destination" || {
    echo "Copied macFUSE library does not match its authenticated vendor source." >&2
    return 1
  }
  verify_safe_macfuse_library_abi "$library_destination" || return 1

  validate_secure_runtime_dependency "$MACFUSE_LICENSE_SOURCE" || return 1
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$MACFUSE_BUNDLE" || {
    echo "macFUSE bundle signature verification failed; refusing to copy its license." >&2
    return 1
  }
  secure_copy_staged_artifact "$MACFUSE_LICENSE_SOURCE" "$license_destination" 0 >/dev/null || return 1
  /usr/bin/cmp -s "$MACFUSE_LICENSE_SOURCE" "$license_destination" || {
    echo "Copied macFUSE license does not match its authenticated source." >&2
    return 1
  }
  /bin/chmod 755 "$library_destination" || return 1
  /bin/chmod 644 "$license_destination" || return 1
}

finalize_toolchain_snapshot() {
  local relative_path=""
  local path=""
  local snapshot_hash=""

  for relative_path in "${RUNTIME_ARTIFACTS[@]}"; do
    validate_macho_artifact "$INSTALL_TREE/$relative_path" "$relative_path" source "$INSTALL_TREE" || return 1
  done

  for relative_path in bin/ntfs-3g bin/ntfs-3g.probe bin/ntfsfix sbin/mkntfs sbin/ntfslabel; do
    rewrite_required_dependency \
      "$INSTALL_TREE/$relative_path" \
      '@loader_path/../lib/libntfs-3g.89.dylib' \
      "$RUNTIME_PREFIX/lib/libntfs-3g.89.dylib" || return 1
  done
  rewrite_required_dependency \
    "$INSTALL_TREE/bin/ntfs-3g" \
    '@loader_path/../lib/libfuse.2.dylib' \
    "$MACFUSE_LIBRARY_SOURCE" || return 1
  ensure_dylib_id \
    "$INSTALL_TREE/lib/libntfs-3g.89.dylib" \
    '@loader_path/libntfs-3g.89.dylib' \
    "$RUNTIME_PREFIX/lib/libntfs-3g.89.dylib" || return 1
  /usr/bin/codesign --force --sign - "$INSTALL_TREE/lib/libntfs-3g.89.dylib" || return 1
  /usr/bin/codesign --force --sign - "$INSTALL_TREE/lib/libfuse.2.dylib" || return 1
  for relative_path in bin/ntfs-3g bin/ntfs-3g.probe bin/ntfsfix sbin/mkntfs sbin/ntfslabel; do
    /usr/bin/codesign --force --sign - "$INSTALL_TREE/$relative_path" || return 1
  done

  SNAPSHOT_HASHES=()
  for relative_path in "${RUNTIME_ARTIFACTS[@]}"; do
    path="$INSTALL_TREE/$relative_path"
    validate_macho_artifact "$path" "$relative_path" final "$INSTALL_TREE" || return 1
    verify_compatible_macos_deployment_target "$path" || return 1
    snapshot_hash="$(/usr/bin/shasum -a 256 "$path" | /usr/bin/awk '{ print $1 }')" || return 1
    [[ "$snapshot_hash" =~ ^[[:xdigit:]]{64}$ ]] || {
      echo "Unable to hash finalized runtime artifact: $path" >&2
      return 1
    }
    SNAPSHOT_HASHES+=("$snapshot_hash")
  done
  verify_safe_macfuse_library_abi "$INSTALL_TREE/lib/libfuse.2.dylib" || return 1
  return 0
}

validate_staged_artifact() {
  local relative_path="$1"
  local staged_path="$STAGING_DIR$RUNTIME_PREFIX/$relative_path"
  local staged_root="$STAGING_DIR$RUNTIME_PREFIX"
  local directory=""

  if [[ ! -d "$STAGING_DIR" || -L "$STAGING_DIR" ]]; then
    echo "Staging directory is unavailable or unsafe: $STAGING_DIR" >&2
    exit 1
  fi
  if [[ ! -d "$staged_root" || -L "$staged_root" ]]; then
    echo "Staged toolchain root is unavailable or unsafe: $staged_root" >&2
    exit 1
  fi
  for directory in bin sbin lib; do
    if [[ ! -d "$staged_root/$directory" || -L "$staged_root/$directory" ]]; then
      echo "Staged toolchain directory is unavailable or unsafe: $staged_root/$directory" >&2
      exit 1
    fi
  done
  if [[ ! -f "$staged_path" || -L "$staged_path" ]]; then
    echo "Expected staged runtime artifact is missing, symlinked, or not regular: $staged_path" >&2
    exit 1
  fi
  if [[ "$(/usr/bin/stat -f '%u' "$staged_path" 2>/dev/null)" != "$BUILD_UID" ]]; then
    echo "Expected staged runtime artifact has an unexpected owner: $staged_path" >&2
    exit 1
  fi
  if [[ "$(/usr/bin/stat -f '%l' "$staged_path" 2>/dev/null)" != "1" ]]; then
    echo "Expected staged runtime artifact has multiple hard links: $staged_path" >&2
    exit 1
  fi
  if path_has_acl "$staged_path"; then
    echo "Expected staged runtime artifact has an ACL: $staged_path" >&2
    exit 1
  fi
  validate_macho_artifact "$staged_path" "$relative_path" source "$staged_root" || return 1
  verify_compatible_macos_deployment_target "$staged_path"
}

validate_staged_artifacts() {
  local relative_path=""
  for relative_path in "${NTFS_RUNTIME_ARTIFACTS[@]}"; do
    validate_staged_artifact "$relative_path"
  done
}

install_staged_artifacts() {
  local relative_path=""
  local source_path=""
  local snapshot_path=""
  local prefix_parent=""
  local backup_path=""
  local retired_tree=""
  local unexpected_symlink=""
  local candidate_id=""
  local previous_id="absent"
  local exchange_status=0

  validate_install_command
  validate_staged_artifacts
  prefix_parent="$(/usr/bin/dirname "$PREFIX")"
  validate_prefix_ancestors "$prefix_parent"
  INSTALL_TREE="$(/usr/bin/mktemp -d "$prefix_parent/.ntfsaccess-toolchain.new.XXXXXX")"
  [[ -d "$INSTALL_TREE" && ! -L "$INSTALL_TREE" ]] || {
    echo "Unable to create a private final toolchain snapshot." >&2
    exit 1
  }
  /bin/chmod 700 "$INSTALL_TREE"
  if [[ "$EUID" -eq 0 ]]; then
    /usr/sbin/chown root:wheel "$INSTALL_TREE"
  fi
  /usr/bin/install -d -m 700 \
    "$INSTALL_TREE/bin" \
    "$INSTALL_TREE/sbin" \
    "$INSTALL_TREE/lib" \
    "$INSTALL_TREE/share/licenses/macfuse"

  for relative_path in "${NTFS_RUNTIME_ARTIFACTS[@]}"; do
    source_path="$STAGING_DIR$RUNTIME_PREFIX/$relative_path"
    snapshot_path="$INSTALL_TREE/$relative_path"
    secure_copy_staged_artifact "$source_path" "$snapshot_path" >/dev/null || {
      echo "Unable to copy a stable snapshot of staged runtime artifact: $source_path" >&2
      exit 1
    }
    /bin/chmod 755 "$snapshot_path"
    if [[ "$EUID" -eq 0 ]]; then
      /usr/sbin/chown root:wheel "$snapshot_path"
    fi
  done

  copy_authenticated_macfuse_payload || exit 1
  /usr/bin/printf '%s\n' "$MANAGED_MARKER_CONTENT" > "$INSTALL_TREE/$MANAGED_MARKER_NAME"
  /bin/chmod 644 "$INSTALL_TREE/$MANAGED_MARKER_NAME"
  if [[ "$EUID" -eq 0 ]]; then
    /usr/sbin/chown root:wheel \
      "$INSTALL_TREE/lib/libfuse.2.dylib" \
      "$INSTALL_TREE/share/licenses/macfuse/License.rtf" \
      "$INSTALL_TREE/$MANAGED_MARKER_NAME"
  fi
  finalize_toolchain_snapshot || exit 1

  /bin/chmod -RN "$INSTALL_TREE"
  /bin/chmod 755 \
    "$INSTALL_TREE" \
    "$INSTALL_TREE/bin" \
    "$INSTALL_TREE/sbin" \
    "$INSTALL_TREE/lib" \
    "$INSTALL_TREE/share" \
    "$INSTALL_TREE/share/licenses" \
    "$INSTALL_TREE/share/licenses/macfuse"
  unexpected_symlink="$(/usr/bin/find "$INSTALL_TREE" -type l -print -quit)"
  [[ -z "$unexpected_symlink" ]] || {
    echo "Final toolchain snapshot contains a symlink: $unexpected_symlink" >&2
    exit 1
  }
  for snapshot_path in \
    "$INSTALL_TREE" \
    "$INSTALL_TREE/bin" \
    "$INSTALL_TREE/sbin" \
    "$INSTALL_TREE/lib" \
    "$INSTALL_TREE/share" \
    "$INSTALL_TREE/share/licenses" \
    "$INSTALL_TREE/share/licenses/macfuse"; do
    if path_has_acl "$snapshot_path"; then
      echo "Final toolchain snapshot contains an ACL: $snapshot_path" >&2
      exit 1
    fi
    validate_installed_path "$snapshot_path" || exit 1
  done
  for relative_path in "${RUNTIME_ARTIFACTS[@]}" "${DATA_ARTIFACTS[@]}"; do
    if path_has_acl "$INSTALL_TREE/$relative_path"; then
      echo "Final toolchain snapshot contains an ACL: $INSTALL_TREE/$relative_path" >&2
      exit 1
    fi
    validate_installed_path "$INSTALL_TREE/$relative_path" || exit 1
  done
  validate_managed_snapshot "$INSTALL_TREE" || {
    echo "Final toolchain snapshot failed complete managed-tree validation." >&2
    exit 1
  }
  verify_safe_macfuse_library_abi "$INSTALL_TREE/lib/libfuse.2.dylib" || exit 1
  /usr/bin/cmp -s "$MACFUSE_LICENSE_SOURCE" "$INSTALL_TREE/share/licenses/macfuse/License.rtf" || {
    echo "Final toolchain macFUSE license does not match its authenticated source." >&2
    exit 1
  }
  durably_sync_managed_snapshot "$INSTALL_TREE" || {
    echo "Unable to durably synchronize the final toolchain snapshot before activation." >&2
    exit 1
  }

  backup_path="$prefix_parent/.ntfsaccess-toolchain.previous.$$"
  [[ ! -e "$backup_path" && ! -L "$backup_path" ]] || {
    echo "Refusing to overwrite an existing toolchain backup path: $backup_path" >&2
    exit 1
  }
  if [[ -e "$PREFIX" ]]; then
    validate_managed_prefix || exit 1
    [[ -d "$PREFIX" && ! -L "$PREFIX" ]] || {
      echo "Existing toolchain prefix is unavailable or unsafe: $PREFIX" >&2
      exit 1
    }
    previous_id="$(toolchain_snapshot_id "$PREFIX")" || {
      echo "Unable to identify the existing toolchain before activation." >&2
      exit 1
    }
  fi
  candidate_id="$(toolchain_snapshot_id "$INSTALL_TREE")" || {
    echo "Unable to identify the validated candidate toolchain before activation." >&2
    exit 1
  }
  prepare_activation_transaction \
    "$candidate_id" \
    "$previous_id" \
    "$(/usr/bin/basename "$backup_path")" \
    "$(/usr/bin/basename "$INSTALL_TREE")" || {
    echo "Unable to durably prepare the toolchain activation transaction." >&2
    exit 1
  }

  if [[ -e "$PREFIX" ]]; then
    snapshot_matches_identity "$PREFIX" "$previous_id" || {
      echo "Existing toolchain changed after activation review; refusing to continue." >&2
      exit 1
    }
    snapshot_matches_identity "$INSTALL_TREE" "$candidate_id" || {
      echo "Candidate toolchain changed after activation review; refusing to continue." >&2
      exit 1
    }
    /bin/mv "$INSTALL_TREE" "$backup_path"
    durably_sync_paths "$prefix_parent" || exit 1
    INSTALL_TREE="$backup_path"
    snapshot_matches_identity "$PREFIX" "$previous_id" || exit 1
    snapshot_matches_identity "$backup_path" "$candidate_id" || exit 1
    exchange_status=0
    atomic_exchange_paths "$PREFIX" "$backup_path" || exchange_status=$?
    if [[ "$exchange_status" -ne 0 ]]; then
      if [[ "$exchange_status" -eq 2 ]]; then
        ACTIVE_INSTALL_BACKUP="$backup_path"
        INSTALL_TREE=""
        INSTALL_ACTIVATED=1
        echo "Toolchain activation could not be durably confirmed; recovery evidence was preserved." >&2
      else
        if remove_identified_snapshot "$backup_path" "$candidate_id"; then
          INSTALL_TREE=""
        fi
        echo "Unable to atomically activate the new toolchain; the existing installation was not changed." >&2
      fi
      exit 1
    fi
    ACTIVE_INSTALL_BACKUP="$backup_path"
    INSTALL_TREE=""
  else
    snapshot_matches_identity "$INSTALL_TREE" "$candidate_id" || {
      echo "Candidate toolchain changed after activation review; refusing to continue." >&2
      exit 1
    }
    /bin/mv "$INSTALL_TREE" "$backup_path"
    durably_sync_paths "$prefix_parent" || exit 1
    snapshot_matches_identity "$backup_path" "$candidate_id" || exit 1
    /bin/mv "$backup_path" "$PREFIX"
    durably_sync_paths "$prefix_parent" || exit 1
    INSTALL_TREE=""
  fi
  INSTALL_ACTIVATED=1

  verify_installation || exit 1
  snapshot_matches_identity "$PREFIX" "$candidate_id" || {
    echo "Activated toolchain identity changed before commit." >&2
    exit 1
  }
  write_activation_transaction_state committed || exit 1

  retired_tree="$ACTIVE_INSTALL_BACKUP"
  ACTIVE_INSTALL_BACKUP=""
  INSTALL_ACTIVATED=0
  if [[ -n "$retired_tree" ]]; then
    remove_identified_snapshot "$retired_tree" "$previous_id" || exit 1
  fi
  /bin/rm -rf "$ACTIVATION_TRANSACTION_ROOT" || exit 1
  [[ ! -e "$ACTIVATION_TRANSACTION_ROOT" && ! -L "$ACTIVATION_TRANSACTION_ROOT" ]] || exit 1
  durably_sync_paths "$prefix_parent" || exit 1
}

verify_installation() {
  local relative_path=""
  local path=""
  local mode=""
  local expected_hash=""
  local actual_hash=""
  local index=0
  local marker_value=""
  local unexpected_symlink=""

  for path in \
    "$PREFIX" \
    "$PREFIX/bin" \
    "$PREFIX/sbin" \
    "$PREFIX/lib" \
    "$PREFIX/share" \
    "$PREFIX/share/licenses" \
    "$PREFIX/share/licenses/macfuse"; do
    if [[ ! -d "$path" || -L "$path" ]]; then
      echo "Installed toolchain directory is missing or symlinked: $path" >&2
      exit 1
    fi
    validate_installed_path "$path" || exit 1
    mode="$(/usr/bin/stat -f '%Lp' "$path")"
    [[ "$mode" == "755" ]] || {
      echo "Installed toolchain directory has an unexpected mode: $path ($mode)" >&2
      exit 1
    }
  done

  for relative_path in "${RUNTIME_ARTIFACTS[@]}"; do
    path="$PREFIX/$relative_path"
    if [[ ! -f "$path" || -L "$path" || ! -x "$path" ]]; then
      echo "Expected installed runtime artifact is missing, symlinked, or not executable: $path" >&2
      exit 1
    fi
    mode="$(/usr/bin/stat -f '%Lp' "$path")"
    [[ "$mode" == "755" ]] || {
      echo "Installed runtime artifact has an unexpected mode: $path ($mode)" >&2
      exit 1
    }
    if path_has_acl "$path"; then
      echo "Installed runtime artifact has an unexpected ACL: $path" >&2
      exit 1
    fi
    validate_installed_path "$path" || exit 1
    expected_hash="${SNAPSHOT_HASHES[$index]:-}"
    actual_hash="$(/usr/bin/shasum -a 256 "$path" | /usr/bin/awk '{ print $1 }')"
    if [[ -z "$expected_hash" || "$actual_hash" != "$expected_hash" ]]; then
      echo "Installed runtime artifact does not match its validated snapshot: $path" >&2
      exit 1
    fi
    validate_macho_artifact "$path" "$relative_path"
    verify_compatible_macos_deployment_target "$path" || exit 1
    index=$((index + 1))
  done

  unexpected_symlink="$(/usr/bin/find "$PREFIX" -type l -print -quit)"
  [[ -z "$unexpected_symlink" ]] || {
    echo "Installed toolchain contains a symlink: $unexpected_symlink" >&2
    exit 1
  }
  for relative_path in "${DATA_ARTIFACTS[@]}"; do
    path="$PREFIX/$relative_path"
    if [[ ! -f "$path" || -L "$path" ]]; then
      echo "Installed toolchain data artifact is missing or symlinked: $path" >&2
      exit 1
    fi
    validate_installed_path "$path" || exit 1
  done
  marker_value="$(/bin/cat "$PREFIX/$MANAGED_MARKER_NAME")" || exit 1
  [[ "$marker_value" == "$MANAGED_MARKER_CONTENT" ]] \
    && validate_managed_marker "$PREFIX/$MANAGED_MARKER_NAME" || {
    echo "Installed toolchain provenance marker is invalid." >&2
    exit 1
  }
  validate_managed_snapshot "$PREFIX" || exit 1
  return 0
}

print_summary() {
  cat <<EOF
Managed NTFS toolchain installed.

Prefix:
  $PREFIX

Installed tools:
  $PREFIX/bin/ntfs-3g
  $PREFIX/bin/ntfs-3g.probe
  $PREFIX/bin/ntfsfix
  $PREFIX/sbin/mkntfs
  $PREFIX/sbin/ntfslabel
  $PREFIX/lib/libntfs-3g.89.dylib
  $PREFIX/lib/libfuse.2.dylib
  $PREFIX/share/licenses/macfuse/License.rtf

Next steps:
  1. Install macFUSE if it is not already installed:
       brew install --cask macfuse
  2. Re-run the readiness check:
       ./scripts/verify_install.sh --host-readiness
  3. Run a real host install without --uninstall-after if you want Disk Utility/Finder testing to remain installed:
       sudo ./scripts/verify_install.sh --install
EOF
}

main() {
  reject_injected_environment
  clear_build_environment
  parse_arguments "$@"
  trap cleanup EXIT
  prepare_environment
  ensure_writable_prefix
  acquire_install_lock
  recover_interrupted_activation_transaction
  if [[ -e "$PREFIX" ]]; then validate_managed_prefix; fi
  download_source
  build_source
  install_staged_artifacts
  print_summary
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
