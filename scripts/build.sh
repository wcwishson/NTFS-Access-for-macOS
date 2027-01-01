#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

./scripts/validate_menu_assets.sh
./scripts/validate_filesystem_bundle.sh
./scripts/sync_menu_assets.sh

# Swift Build can stamp the deployment target as the linked SDK. The OS
# chooses its control and window design from the latter. Keep them separate.
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(/usr/bin/xcrun --sdk macosx --show-sdk-version)"
swift build -c release --disable-sandbox --sdk "$sdk_path" -Xswiftc -gnone -Xlinker -S \
  -Xlinker -platform_version -Xlinker macos -Xlinker 13.0 -Xlinker "$sdk_version"

linked_sdk="$(/usr/bin/vtool -show-build .build/release/NTFSMenuApp | /usr/bin/awk '$1 == "sdk" { print $2; exit }')"
if [[ "${linked_sdk%.0}.0" != "${sdk_version%.0}.0" ]]; then
  echo "Unexpected SDK in the menu app. Expected $sdk_version, found $linked_sdk." >&2
  exit 1
fi

echo "Build complete"
