#!/usr/bin/env bash
# Repackage the built Chromium host as the Riarc application bundle.
#
# The engine build produces a stock Chromium.app. This step makes the shipped
# bundle Riarc's own: its executable name, bundle identifier, display name and
# icon. Chromium Framework and its helper processes keep their upstream names
# and signatures, so the rendering host is unchanged while macOS sees Riarc as
# the application that owns windows, Dock presence, the menu bar, TCC privacy
# prompts and the code signature.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="${RIARC_CHROMIUM_APP:-}"
output="$repo/build/Riarc.app"
bundle_id="com.riarc.browser"
display_name="Riarc"
icon=""

usage() {
	cat <<'EOF'
Usage: scripts/package-app.sh [--engine /path/to/Chromium.app] [--output /path/to/Riarc.app]
       [--bundle-id com.example.app] [--name "Display Name"] [--icon /path/to/AppIcon.icns]

Repackage the engine build as the Riarc application bundle. The default engine
is discovered from RIARC_CHROMIUM_APP, then the canonical engine workspace, then
build/Chromium.app. Unchanged inputs are reused; the bundle is re-signed ad hoc
after its Info.plist changes because that file is covered by the signature.
EOF
}

while (($#)); do
	case "$1" in
		--engine) engine="${2:?--engine requires a path}"; shift 2 ;;
		--output) output="${2:?--output requires a path}"; shift 2 ;;
		--bundle-id) bundle_id="${2:?--bundle-id requires a value}"; shift 2 ;;
		--name) display_name="${2:?--name requires a value}"; shift 2 ;;
		--icon) icon="${2:?--icon requires a path}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

if [[ -z "$engine" ]]; then
	for candidate in \
		"$repo/engine/current/src/out/Riarc/Chromium.app" \
		"$repo/build/Chromium.app"; do
		if [[ -d "$candidate" ]]; then
			engine="$candidate"
			break
		fi
	done
fi
[[ -n "$engine" && -d "$engine" ]] || {
	echo "Engine application bundle not found." >&2
	echo "Pass --engine or set RIARC_CHROMIUM_APP." >&2
	exit 2
}
engine="$(cd "$engine" && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "Bundling is macOS only." >&2; exit 2; }

source_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$engine/Contents/Info.plist")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$engine/Contents/Info.plist")"
[[ -x "$engine/Contents/MacOS/$source_executable" ]] || {
	echo "Missing engine executable: $engine/Contents/MacOS/$source_executable" >&2
	exit 2
}

# The shipped executable is the RiArc client, not Chromium's launcher. It owns
# main() and links Chromium Framework from Contents/Frameworks.
client_executable="${RIARC_CLIENT_EXECUTABLE:-$repo/build/RiArc}"
if [[ -z "${RIARC_CLIENT_EXECUTABLE:-}" ]]; then
	rebuild_client=0
	framework_bin="$engine/Contents/Frameworks/Chromium Framework.framework/Chromium Framework"
	if [[ ! -x "$client_executable" || "$framework_bin" -nt "$client_executable" || "$repo/sdk/include/riarc.h" -nt "$client_executable" ]]; then
		rebuild_client=1
	else
		while IFS= read -r swift_file; do
			if [[ "$swift_file" -nt "$client_executable" ]]; then
				rebuild_client=1
				break
			fi
		done < <(find "$repo/client/macos" -name '*.swift' -type f)
	fi
	if ((rebuild_client)); then
		echo "Building native client at $client_executable with scripts/build-client.sh..."
		RIARC_FRAMEWORK_DIR="$engine/Contents/Frameworks" "$repo/scripts/build-client.sh"
	fi
fi
[[ -x "$client_executable" ]] || {
	echo "Missing client executable: $client_executable" >&2
	echo "Run 'make client' first, or pass RIARC_CLIENT_EXECUTABLE." >&2
	exit 2
}

staging="$output.staging"
rm -rf "$staging" "$output"
mkdir -p "$(dirname "$output")"
# Clone the bundle without duplicating blocks on APFS; fall back to a copy.
ditto "$engine" "$staging"

rm -f "$staging/Contents/MacOS/$source_executable"
cp "$client_executable" "$staging/Contents/MacOS/$display_name"
chmod +x "$staging/Contents/MacOS/$display_name"
plist="$staging/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $display_name" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $display_name" "$plist"
if /usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$plist" >/dev/null 2>&1; then
	/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $display_name" "$plist"
else
	/usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $display_name" "$plist"
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$plist"

# Upstream updater and crash keys would point the repackaged browser at
# Chromium's own release channels; Riarc must not inherit them.
for key in KSProductID KSUpdateURL KSVersion SUFeedURL SUPublicEDKey; do
	if /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null 2>&1; then
		/usr/libexec/PlistBuddy -c "Delete :$key" "$plist"
	fi
done

if [[ -n "$icon" ]]; then
	[[ -f "$icon" ]] || { echo "Icon not found: $icon" >&2; exit 2; }
	cp "$icon" "$staging/Contents/Resources/app.icns"
fi

# The outer Info.plist is covered by the code signature, so the bundle must be
# re-signed after rebranding. Helper bundles and the framework keep their
# original signatures; only the outer bundle is rewritten.
codesign --force --sign - --identifier "$bundle_id" "$staging"
codesign --verify --strict "$staging"
mv "$staging" "$output"

echo "Packaged $display_name $version as $output"
echo "  Bundle identifier: $bundle_id"
echo "  Executable       : $output/Contents/MacOS/$display_name"
