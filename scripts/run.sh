#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"

# Load local environment overrides if present (gitignored)
if [[ -f "$repo/.riarc.env" ]]; then
	# shellcheck disable=SC1091
	source "$repo/.riarc.env"
elif [[ -f "$repo/.env" ]]; then
	# shellcheck disable=SC1091
	source "$repo/.env"
fi

"$repo/scripts/build-client.sh"

chromium_bin="${RIARC_CHROMIUM:-}"

# Check standard engine workspace and local build paths
if [[ -z "$chromium_bin" || ! -x "$chromium_bin" ]]; then
	candidates=(
		"$repo/engine/current/src/out/Riarc/Chromium.app/Contents/MacOS/Chromium"
		"$repo/engine/current/src/out/Release/Chromium.app/Contents/MacOS/Chromium"
		"$repo/build/Chromium.app/Contents/MacOS/Chromium"
		"/Applications/Chromium.app/Contents/MacOS/Chromium"
	)
	for candidate in "${candidates[@]}"; do
		if [[ -x "$candidate" ]]; then
			chromium_bin="$candidate"
			break
		fi
	done
fi

if [[ -z "$chromium_bin" || ! -x "$chromium_bin" ]]; then
	echo "Error: Chromium SDK host executable not found." >&2
	echo "" >&2
	echo "Expected location:" >&2
	echo "  $repo/engine/current/src/out/Riarc/Chromium.app" >&2
	echo "" >&2
	echo "Configure the host location using any of the following:" >&2
	echo "  1. Symlink your Chromium build to engine/current:" >&2
	echo "     ln -s versions/<version> \"$repo/engine/current\"" >&2
	echo "  2. Specify in .riarc.env (gitignored):" >&2
	echo "     echo 'RIARC_CHROMIUM=/path/to/Chromium.app/Contents/MacOS/Chromium' > \"$repo/.riarc.env\"" >&2
	echo "  3. Pass via environment variable:" >&2
	echo "     RIARC_CHROMIUM=/path/to/Chromium.app/Contents/MacOS/Chromium make run" >&2
	exit 1
fi

profile_dir="${RIARC_PROFILE_DIR:-/tmp/riarc-profile}"
mkdir -p "$profile_dir"

echo "==> Launching riarc..."
echo "    Engine : $chromium_bin"
echo "    Client : $repo/build/libRiarc.dylib"
echo "    Profile: $profile_dir"

exec "$chromium_bin" \
	--riarc-client="$repo/build/libRiarc.dylib" \
	--user-data-dir="$profile_dir" \
	--no-first-run \
	--no-default-browser-check \
	"$@"
