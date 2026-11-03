#!/usr/bin/env bash
# Ensure a hermetic snapshot of the macOS SDK exists inside the workspace.
#
# Upstream Chromium and modern large C++ builds require hermetic toolchains so
# that host Xcode / macOS updates do not alter compiler input paths or force
# unintended full rebuilds of tens of thousands of targets.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
target_dir="${RIARC_HERMETIC_SDK_PATH:-$repo/engine/sdk/MacOSX27.sdk}"
force=0

usage() {
	cat <<'EOF'
Usage: scripts/ensure-hermetic-sdk.sh [--target /path/to/MacOSX27.sdk] [--force]

Verify or provision a hermetic macOS SDK snapshot in the workspace.
If the snapshot does not exist, it copies the system Xcode SDK into the
target directory and sets up the canonical MacOSX.sdk symlink.
EOF
}

while (($#)); do
	case "$1" in
		--target) target_dir="${2:?--target requires a path}"; shift 2 ;;
		--force) force=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

if ((force == 0)) && [[ -f "$target_dir/System/Library/CoreServices/SystemVersion.plist" ]]; then
	echo "$target_dir"
	exit 0
fi

system_sdk="$(xcrun -sdk macosx --show-sdk-path 2>/dev/null || true)"
if [[ -z "$system_sdk" || ! -d "$system_sdk" ]]; then
	for candidate in \
		"/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" \
		"/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk" \
		"/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.sdk"; do
		if [[ -d "$candidate" ]]; then
			system_sdk="$candidate"
			break
		fi
	done
fi

[[ -n "$system_sdk" && -d "$system_sdk" ]] || {
	echo "Failed to locate a valid system macOS SDK to snapshot." >&2
	exit 1
}

mkdir -p "$(dirname "$target_dir")"
echo "Creating hermetic macOS SDK snapshot at $target_dir from $system_sdk..." >&2
rsync -a --delete "$system_sdk/" "$target_dir/"

parent_dir="$(dirname "$target_dir")"
base_name="$(basename "$target_dir")"
if [[ "$base_name" != "MacOSX.sdk" ]]; then
	ln -sfn "$base_name" "$parent_dir/MacOSX.sdk"
fi

echo "$target_dir"
