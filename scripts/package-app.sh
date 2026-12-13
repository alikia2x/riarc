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
sign_mode="${RIARC_SIGN_MODE:-}"
if [[ -z "$sign_mode" ]]; then
	if [[ "${RIARC_RELEASE:-0}" == "1" ]]; then
		sign_mode="release"
	else
		sign_mode="dev"
	fi
fi

usage() {
	cat <<'EOF'
Usage: scripts/package-app.sh [--engine /path/to/Chromium.app] [--output /path/to/Riarc.app]
       [--bundle-id com.example.app] [--name "Display Name"] [--icon /path/to/AppIcon.icns]

Repackage the engine build as the Riarc application bundle. The default engine
is discovered from RIARC_CHROMIUM_APP, then the canonical engine workspace, then
build/Chromium.app. Unchanged inputs are reused; the bundle is re-signed after
its Info.plist changes because that file is covered by the signature.

Signing is always explicit (never auto-guessed from the local keychain):
  - Default dev mode (RIARC_SIGN_MODE=dev): signs the outer bundle with
    RIARC_CODESIGN_IDENTITY when explicitly provided, or ad-hoc ("-") when unset.
  - Release mode (RIARC_SIGN_MODE=release or RIARC_RELEASE=1): strictly requires
    RIARC_CODESIGN_IDENTITY to resolve to a valid "Developer ID Application:"
    certificate, signs all nested libraries, helpers, Chromium Framework, and
    the outer bundle inside-out with hardened runtime, secure timestamps, and
    entitlements, and verifies with codesign --verify --deep --strict.
EOF
}

resolve_codesign_identity() {
	case "$sign_mode" in
		dev)
			if [[ -n "${RIARC_CODESIGN_IDENTITY:-}" ]]; then
				sign_identity="$RIARC_CODESIGN_IDENTITY"
				if [[ "$sign_identity" == "-" ]]; then
					sign_identity_label="ad-hoc (-)"
				else
					sign_identity_label="$sign_identity (explicit RIARC_CODESIGN_IDENTITY)"
				fi
			else
				sign_identity="-"
				sign_identity_label="ad-hoc (-; set RIARC_CODESIGN_IDENTITY to sign with a certificate)"
			fi
			;;
		release)
			if [[ -z "${RIARC_CODESIGN_IDENTITY:-}" || "$RIARC_CODESIGN_IDENTITY" == "-" ]]; then
				echo "Release signing requires RIARC_CODESIGN_IDENTITY set to a valid 'Developer ID Application:' identity." >&2
				exit 2
			fi
			local resolved=""
			resolved="$(python3 - "$RIARC_CODESIGN_IDENTITY" <<'PY'
import re
import subprocess
import sys

requested = sys.argv[1].strip()
proc = subprocess.run(
	["security", "find-identity", "-v", "-p", "codesigning"],
	capture_output=True,
	text=True,
	check=False,
)
pattern = re.compile(r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"\s*$')
matches = {}
for line in proc.stdout.splitlines():
	match = pattern.match(line)
	if not match:
		continue
	sha1, name = match.group(1).upper(), match.group(2)
	if requested.upper() == sha1 or requested == name:
		matches[sha1] = name

if not matches:
	sys.stderr.write(
		f"Release signing identity not found among valid codesigning identities: {requested}\n"
	)
	sys.exit(2)
if len(matches) > 1:
	sys.stderr.write(
		f"Release signing identity is ambiguous across multiple certificates: {requested}\n"
		"Pass the 40-character SHA-1 hash in RIARC_CODESIGN_IDENTITY.\n"
	)
	sys.exit(2)

sha1, name = next(iter(matches.items()))
if not name.startswith("Developer ID Application:"):
	sys.stderr.write(
		f"Release signing requires a 'Developer ID Application:' identity; got: {name} ({sha1})\n"
	)
	sys.exit(2)

print(f"{sha1}\t{name}")
PY
			)"
			sign_identity="${resolved%%$'\t'*}"
			local cert_name="${resolved#*$'\t'}"
			sign_identity_label="$cert_name ($sign_identity; release hardened runtime)"
			;;
		*)
			echo "Unknown RIARC_SIGN_MODE: $sign_mode (expected 'dev' or 'release')" >&2
			exit 2
			;;
	esac
}

sign_release_bundle() {
	local bundle="$1"
	local framework_dir="$bundle/Contents/Frameworks/Chromium Framework.framework"
	local framework_current="$framework_dir/Versions/Current"
	local app_entitlements="$repo/config/entitlements/app.plist"
	local helper_jit_entitlements="$repo/config/entitlements/helper-jit.plist"

	[[ -d "$framework_current" ]] || {
		echo "Missing Chromium Framework Current version at $framework_current" >&2
		exit 2
	}
	[[ -f "$app_entitlements" && -f "$helper_jit_entitlements" ]] || {
		echo "Missing release signing entitlements in $repo/config/entitlements" >&2
		exit 2
	}

	# 1. Sign nested dylibs inside Chromium Framework (dylibs do not take --options runtime).
	if [[ -d "$framework_current/Libraries" ]]; then
		while IFS= read -r dylib; do
			codesign --force --sign "$sign_identity" --timestamp "$dylib"
		done < <(find "$framework_current/Libraries" -maxdepth 1 -type f -name '*.dylib' | sort)
	fi

	# 2. Sign standalone helper executables and helper .app bundles inside Chromium Framework.
	if [[ -d "$framework_current/Helpers" ]]; then
		while IFS= read -r helper_bin; do
			codesign --force --sign "$sign_identity" \
				--options runtime,restrict,kill,library --timestamp "$helper_bin"
		done < <(find "$framework_current/Helpers" -maxdepth 1 -type f -perm -111 | sort)

		while IFS= read -r helper_app; do
			local helper_name
			helper_name="$(basename "$helper_app")"
			case "$helper_name" in
				*"(Renderer).app"|*"(Aperitif Renderer).app"|*"(GPU).app"|*"(Aperitif GPU).app")
					# Renderer and GPU helpers require the JIT entitlement, which is
					# incompatible with library validation.
					codesign --force --sign "$sign_identity" \
						--options runtime,restrict,kill --timestamp \
						--entitlements "$helper_jit_entitlements" "$helper_app"
					;;
				*)
					codesign --force --sign "$sign_identity" \
						--options runtime,restrict,kill,library --timestamp "$helper_app"
					;;
			esac
		done < <(find "$framework_current/Helpers" -maxdepth 1 -type d -name '*.app' | sort)
	fi

	# 3. Sign Chromium Framework itself.
	codesign --force --sign "$sign_identity" --timestamp "$framework_dir"

	# 4. Sign the outer Riarc bundle with hardened runtime, secure timestamp, and entitlements.
	codesign --force --sign "$sign_identity" --identifier "$bundle_id" \
		--options runtime,restrict,kill,library --timestamp \
		--entitlements "$app_entitlements" "$bundle"

	codesign --verify --deep --strict "$bundle"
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

[[ "$(uname -s)" == Darwin ]] || { echo "Bundling is macOS only." >&2; exit 2; }
sign_identity=""
sign_identity_label=""
resolve_codesign_identity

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
# re-signed after rebranding. In dev mode only the outer bundle is signed; in
# release mode every nested dylib, helper, framework, and the outer bundle are
# signed inside-out with hardened runtime and secure timestamps.
if [[ "$sign_mode" == "release" ]]; then
	sign_release_bundle "$staging"
else
	codesign --force --sign "$sign_identity" --identifier "$bundle_id" "$staging"
	codesign --verify --strict "$staging"
fi
mv "$staging" "$output"

echo "Packaged $display_name $version as $output"
echo "  Bundle identifier: $bundle_id"
echo "  Executable       : $output/Contents/MacOS/$display_name"
echo "  Sign mode        : $sign_mode"
echo "  Code signature   : $sign_identity_label"
