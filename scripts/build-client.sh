#!/usr/bin/env bash
# Build the RiArc native client.
#
# Produces two artifacts from the same sources:
#   build/RiArc                 executable that owns main() and links the engine framework
#   build/libRiarc.dylib        host-loaded client used by the SDK contract harness
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo/build"

framework_dir="$repo/engine/current/src/out/Riarc/Chromium.app/Contents/Frameworks"
if [[ -n "${RIARC_FRAMEWORK_DIR:-}" ]]; then
	framework_dir="$RIARC_FRAMEWORK_DIR"
elif [[ -n "${RIARC_ENGINE_OUT:-}" ]]; then
	framework_dir="$RIARC_ENGINE_OUT/Chromium.app/Contents/Frameworks"
elif [[ ! -d "$framework_dir/Chromium Framework.framework" && -d "$repo/build/Riarc.app/Contents/Frameworks/Chromium Framework.framework" ]]; then
	framework_dir="$repo/build/Riarc.app/Contents/Frameworks"
fi
if [[ ! -d "$framework_dir/Chromium Framework.framework" ]]; then
	echo "warning: Chromium Framework not found at $framework_dir; skipping build/RiArc" >&2
	framework_dir=""
fi

sources=()
while IFS= read -r path; do sources+=("$path"); done < <(find "$repo/client/macos" -name '*.swift' -type f | sort)
library_sources=()
for path in "${sources[@]}"; do
	[[ "$(basename "$path")" == "RiArcMain.swift" ]] && continue
	library_sources+=("$path")
done

xcrun swiftc -emit-library -import-objc-header "$repo/sdk/include/riarc.h" \
	"${library_sources[@]}" -lsqlite3 -o "$repo/build/libRiarc.dylib"
echo "Built $repo/build/libRiarc.dylib"

if [[ -n "$framework_dir" ]]; then
	xcrun swiftc -parse-as-library -import-objc-header "$repo/sdk/include/riarc.h" \
		"${sources[@]}" \
		-F "$framework_dir" -framework "Chromium Framework" \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		-lsqlite3 -o "$repo/build/RiArc"
	echo "Built $repo/build/RiArc"
fi
