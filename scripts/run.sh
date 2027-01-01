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

chromium_bin="${RIARC_CHROMIUM:-}"

has_engine_bundle=0
if [[ -n "${RIARC_CHROMIUM_APP:-}" && -d "$RIARC_CHROMIUM_APP" ]] || \
	[[ -d "$repo/engine/current/src/out/Riarc/Chromium.app" ]] || \
	[[ -d "$repo/build/Chromium.app" ]]; then
	has_engine_bundle=1
fi

use_native_app=0
if [[ -n "$chromium_bin" ]]; then
	if [[ "$chromium_bin" == *"/Riarc.app/"* || "$chromium_bin" == *"/RiArc.app/"* || "$(basename "$chromium_bin")" == "RiArc" || "$(basename "$chromium_bin")" == "Riarc" ]]; then
		use_native_app=1
	fi
elif ((has_engine_bundle)) || [[ -x "$repo/build/Riarc.app/Contents/MacOS/RiArc" ]]; then
	use_native_app=1
fi

if ((use_native_app)); then
	if ((has_engine_bundle)); then
		if [[ -z "${RIARC_CLIENT_EXECUTABLE:-}" ]]; then
			"$repo/scripts/build-client.sh" --app-only
		fi
		RIARC_CLIENT_EXECUTABLE="${RIARC_CLIENT_EXECUTABLE:-$repo/build/RiArc}" \
			"$repo/scripts/package-app.sh" --if-needed
	elif [[ -d "$repo/build/Riarc.app/Contents/Frameworks/Chromium Framework.framework" ]]; then
		if [[ -z "${RIARC_CLIENT_EXECUTABLE:-}" ]]; then
			"$repo/scripts/build-client.sh" --app-only
		fi
		RIARC_CLIENT_EXECUTABLE="${RIARC_CLIENT_EXECUTABLE:-$repo/build/RiArc}" \
			"$repo/scripts/package-app.sh" --engine "$repo/build/Riarc.app" --output "$repo/build/Riarc.app" --if-needed
	fi
else
	"$repo/scripts/build-client.sh" --dylib-only
fi

# Check the packaged RiArc bundle first, then the raw engine workspace.
if [[ -z "$chromium_bin" || ! -x "$chromium_bin" ]]; then
	candidates=(
		"$repo/build/Riarc.app/Contents/MacOS/RiArc"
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
	echo "Error: RiArc engine executable not found." >&2
	echo "" >&2
	echo "Expected locations:" >&2
	echo "  $repo/build/Riarc.app/Contents/MacOS/RiArc" >&2
	echo "  $repo/engine/current/src/out/Riarc/Chromium.app" >&2
	echo "" >&2
	echo "Download the prebuilt SDK:" >&2
	echo "  make fetch-sdk" >&2
	echo "" >&2
	echo "Or build the engine and package the bundle:" >&2
	echo "  make sdk" >&2
	echo "" >&2
	echo "Or configure an existing host:" >&2
	echo "  1. Symlink your Chromium build to engine/current:" >&2
	echo "     ln -s versions/<version> \"$repo/engine/current\"" >&2
	echo "  2. Specify in .riarc.env (gitignored):" >&2
	echo "     echo 'RIARC_CHROMIUM=/path/to/Riarc.app/Contents/MacOS/RiArc' > \"$repo/.riarc.env\"" >&2
	echo "  3. Pass via environment variable:" >&2
	echo "     RIARC_CHROMIUM=/path/to/Riarc.app/Contents/MacOS/RiArc make run" >&2
	exit 1
fi

profile_dir="${RIARC_PROFILE_DIR:-$HOME/Library/Application Support/RiArc-Dev}"
install -d -m 700 "$profile_dir"

if [[ "${RIARC_NO_LAUNCH:-0}" == "1" ]]; then
	echo "==> Ready to launch RiArc (RIARC_NO_LAUNCH=1)"
	echo "    Executable : $chromium_bin"
	echo "    Profile    : $profile_dir"
	exit 0
fi

if [[ "$chromium_bin" == *"/Riarc.app/"* || "$chromium_bin" == *"/RiArc.app/"* || "$(basename "$chromium_bin")" == "RiArc" || "$(basename "$chromium_bin")" == "Riarc" ]]; then
	echo "==> Launching RiArc (native embedding)..."
	echo "    Executable : $chromium_bin"
	echo "    Profile    : $profile_dir"
	exec "$chromium_bin" \
		--user-data-dir="$profile_dir" \
		--no-first-run \
		--no-default-browser-check \
		"$@"
else
	# Optional Swift client; the ObjC sample exports the same v2 entry point.
	client="${RIARC_CLIENT:-$repo/build/libRiarc.dylib}"
	[[ -f "$client" ]] || client="$repo/build/libRiarcSample.dylib"
	[[ -f "$client" ]] || { echo "Error: no client dylib in $repo/build." >&2; echo "Run 'make client' first." >&2; exit 1; }

	echo "==> Launching Chromium host (injected client fallback)..."
	echo "    Host       : $chromium_bin"
	echo "    Client     : $client"
	echo "    Profile    : $profile_dir"
	exec "$chromium_bin" \
		--riarc-client="$client" \
		--user-data-dir="$profile_dir" \
		--no-first-run \
		--no-default-browser-check \
		"$@"
fi
