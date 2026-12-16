#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["default"])' "$(cd "$(dirname "$0")/.." && pwd)/config/chromium-versions.json")"
source="${RIARC_CHROMIUM_SRC:-$repo/engine/current/src}"
jobs="${RIARC_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
skip_chromium=0
skip_client=0
verify_incremental=0
package_app=1
plan_only=0
depot_tools="${DEPOT_TOOLS_DIR:-}"
if [[ -z "$depot_tools" && -d "$repo/engine/depot_tools" ]]; then
	depot_tools="$repo/engine/depot_tools"
fi
# Resolve the local Ninja before depot_tools adds its bootstrap wrapper to PATH.
ninja_bin="${RIARC_NINJA_BIN:-$(command -v ninja || true)}"

usage() {
	cat <<'EOF'
Usage: scripts/build-sdk.sh [--source /absolute/chromium/src] [--version VERSION] [--jobs N]
       [--client-only | --engine-only] [--verify-incremental] [--no-package] [--plan]

Build the Chromium-hosted Riarc SDK as the Riarc application bundle.
The default source is engine/current/src. Canonical engine/versions workspaces
and external source trees are supported. Source pins are checked before builds.
Existing GN outputs and Ninja command/dependency records are retained.
The engine build is repackaged as build/Riarc.app unless --no-package is set.
--plan prepares the engine build and prints Ninja's plan without compiling chrome
or packaging the application.
EOF
}

while (($#)); do
	case "$1" in
		--source) source="${2:?--source requires a path}"; shift 2 ;;
		--version) version="${2:?--version requires a version}"; shift 2 ;;
		--jobs) jobs="${2:?--jobs requires a count}"; shift 2 ;;
		--client-only) skip_chromium=1; shift ;;
		--engine-only) skip_client=1; shift ;;
		--verify-incremental) verify_incremental=1; shift ;;
		--no-package) package_app=0; shift ;;
		--plan) plan_only=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done
((skip_chromium == 0 || skip_client == 0)) || {
	echo "--client-only and --engine-only cannot be combined." >&2; exit 2;
}
((skip_chromium == 0 || verify_incremental == 0)) || {
	echo "--verify-incremental requires an engine build." >&2; exit 2;
}
((skip_chromium == 0 || plan_only == 0)) || {
	echo "--plan requires an engine build." >&2; exit 2;
}

[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "--jobs must be a positive integer" >&2; exit 2; }
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
	echo "This SDK build is pinned for macOS arm64." >&2; exit 2;
}
tools=(python3 clang++)
if [[ -n "$depot_tools" ]]; then export PATH="$depot_tools:$PATH"; fi
for tool in "${tools[@]}"; do
	command -v "$tool" >/dev/null || { echo "Required tool not found on PATH: $tool" >&2; exit 2; }
done

if ((skip_chromium == 0)); then
	# Resolve a keg-installed Ninja when Homebrew has not linked it into PATH.
	if [[ -z "$ninja_bin" ]]; then
		for candidate in /opt/homebrew/opt/ninja/bin/ninja /usr/local/opt/ninja/bin/ninja; do
			if [[ -x "$candidate" ]]; then ninja_bin="$candidate"; break; fi
		done
	fi
	[[ -x "$ninja_bin" ]] || { echo "Local Ninja executable not found: $ninja_bin" >&2; exit 2; }
	[[ -n "$source" ]] || { echo "Set RIARC_CHROMIUM_SRC or pass --source." >&2; exit 2; }
	python3 "$repo/scripts/verify-source.py" "$source" --version "$version"
	min_free_gib="${RIARC_BUILD_MIN_FREE_GIB:-25}"
	[[ "$min_free_gib" =~ ^[1-9][0-9]*$ ]] || { echo "RIARC_BUILD_MIN_FREE_GIB must be a positive integer" >&2; exit 2; }
	available_kib="$(df -Pk "$source" | awk 'NR == 2 {print $4}')"
	if ((available_kib < min_free_gib * 1024 * 1024)); then
		echo "Need at least ${min_free_gib} GiB free beside the Chromium source; available: $((available_kib / 1024 / 1024)) GiB." >&2
		exit 2
	fi
	RIARC_NINJA_BIN="$ninja_bin" DEPOT_TOOLS_DIR="$depot_tools" "$repo/scripts/prepare-source.sh" --source "$source" --version "$version"
	"$repo/scripts/apply-patches.sh" --source "$source" --version "$version"
	hermetic_sdk="$("$repo/scripts/ensure-hermetic-sdk.sh")"
	hermetic_sdk="$(cd "$hermetic_sdk" && pwd -P)"
	export RIARC_HERMETIC_SDK_PATH="$hermetic_sdk"
	out="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["gnOutput"])' "$repo/config/chromium-build.json")"
	sdk_path="$out/sdk/MacOSX.sdk"
	sdk_link="$source/$sdk_path"
	mkdir -p "$(dirname "$sdk_link")"
	rm -f "$source/$out/sdk/MacOSX27.sdk"
	if [[ -d "$source/$out/sdk/xcode_links" ]]; then
		find "$source/$out/sdk/xcode_links" -maxdepth 1 -type l ! -exec test -e {} \; -delete
	fi
	if [[ "$(readlink "$sdk_link" || true)" != "$hermetic_sdk" ]]; then
		ln -sfn "$hermetic_sdk" "$sdk_link"
	fi
	args_file="$repo/config/args.gn"
	gn_args="$(cat "$args_file")"
	gn_args+=$'\n'"mac_sdk_path = \"//$sdk_path\""
	gn_bin="$source/out/Riarc/gn"
	[[ -x "$gn_bin" ]] || { echo "Pinned source-built GN is missing: $gn_bin" >&2; exit 1; }
	export PATH="$(dirname "$gn_bin"):$PATH"
	build_args="$source/$out/args.gn"
	if [[ ! -f "$source/$out/build.ninja" || ! -f "$build_args" || "$(cat "$build_args")" != "$gn_args" ]]; then
		"$gn_bin" gen "$source/$out" --root="$source" --threads="$jobs" \
			--args="$gn_args" --fail-on-unused-args
	fi
	# Ninja owns compilation, response files, linking, signing, and incremental state.
	if ((plan_only)); then
		"$ninja_bin" -C "$source/$out" build.ninja
		"$ninja_bin" -C "$source/$out" -n chrome
		exit
	fi
	nice -n 5 "$ninja_bin" -C "$source/$out" -j"$jobs" chrome
	if ((verify_incremental)); then
		plan="$("$ninja_bin" -C "$source/$out" -n chrome)"
		printf '%s\n' "$plan"
		if [[ "$plan" != *"ninja: no work to do."* ]]; then
			echo "Incremental verification failed: the completed engine still has pending build actions." >&2
			exit 1
		fi
	fi
	if ((package_app)); then
		"$repo/scripts/package-app.sh" --engine "$source/$out/Chromium.app"
	fi
fi

if ((skip_client == 0)); then
	mkdir -p "$repo/build"
	python3 "$repo/scripts/macos_sdk.py" --exec -- xcrun clang++ -std=c++20 -fobjc-arc -fmodules -dynamiclib -framework AppKit \
		-I"$repo/sdk/include" \
		-I"$repo/sdk/macos" \
		"$repo/sdk/macos/RIBrowser.mm" "$repo/samples/macos/main.mm" \
		-o "$repo/build/libRiarcSample.dylib"
	echo "Built the sample client: $repo/build/libRiarcSample.dylib"
fi
