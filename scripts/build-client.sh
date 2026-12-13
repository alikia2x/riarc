#!/usr/bin/env bash
# Build the RiArc native client.
#
# Produces two artifacts from the same sources:
#   build/RiArc                 executable that owns main() and links the engine framework
#   build/libRiarc.dylib        host-loaded client used by the SDK contract harness
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo/build"

target_arch="${RIARC_TARGET_ARCH:-$(uname -m)}"
deployment_target="${RIARC_MACOS_DEPLOYMENT_TARGET:-13.0}"
build_config="${RIARC_BUILD_CONFIG:-}"

usage() {
	cat <<'EOF'
Usage: scripts/build-client.sh [--release | --debug] [--deployment-target 13.0] [--arch arm64]

Build the native macOS RiArc client executable and host-loaded dylib.
Targets macOS 13.0 by default. Defaults to fast debug builds (-Onone -g) for local
development; pass --release (or RIARC_BUILD_CONFIG=release / RIARC_RELEASE=1 /
RIARC_SIGN_MODE=release) for optimized release builds (-O -whole-module-optimization).
EOF
}

while (($#)); do
	case "$1" in
		--release) build_config="release"; shift ;;
		--debug) build_config="debug"; shift ;;
		--deployment-target) deployment_target="${2:?--deployment-target requires a version}"; shift 2 ;;
		--arch) target_arch="${2:?--arch requires an architecture}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

if [[ -z "$build_config" ]]; then
	if [[ "${RIARC_RELEASE:-0}" == "1" || "${RIARC_SIGN_MODE:-}" == "release" ]]; then
		build_config="release"
	else
		build_config="debug"
	fi
fi

swift_flags=()
case "$build_config" in
	release)
		swift_flags=(-O -whole-module-optimization)
		;;
	debug)
		swift_flags=(-Onone -g)
		;;
	*)
		echo "Unknown RIARC_BUILD_CONFIG: $build_config (expected 'release' or 'debug')" >&2
		exit 2
		;;
esac

swift_target="${target_arch}-apple-macos${deployment_target}"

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

xcrun swiftc -target "$swift_target" "${swift_flags[@]}" \
	-emit-library -import-objc-header "$repo/sdk/include/riarc.h" \
	"${library_sources[@]}" -lsqlite3 -o "$repo/build/libRiarc.dylib"
echo "Built $repo/build/libRiarc.dylib ($swift_target, $build_config)"

if [[ -n "$framework_dir" ]]; then
	xcrun swiftc -target "$swift_target" "${swift_flags[@]}" \
		-parse-as-library -import-objc-header "$repo/sdk/include/riarc.h" \
		"${sources[@]}" \
		-F "$framework_dir" -framework "Chromium Framework" \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		-lsqlite3 -o "$repo/build/RiArc"
	printf '%s:%s\n' "$swift_target" "$build_config" > "$repo/build/.riarc-client-config"
	echo "Built $repo/build/RiArc ($swift_target, $build_config)"
fi
