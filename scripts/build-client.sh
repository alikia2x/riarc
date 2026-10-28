#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo/build"
mapfile_placeholder=()
while IFS= read -r path; do
	mapfile_placeholder+=("$path")
done < <(find "$repo/client/macos" -name '*.swift' -type f | sort)
xcrun swiftc -emit-library -import-objc-header "$repo/sdk/include/riarc.h" \
	"${mapfile_placeholder[@]}" -o "$repo/build/libRiarc.dylib"
echo "Built $repo/build/libRiarc.dylib"
