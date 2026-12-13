#!/usr/bin/env bash
# Repackage the built Chromium host as the RiArc application bundle.
#
# The engine build produces a stock Chromium.app. This step makes the shipped
# bundle RiArc's own: executable, bundle identifiers (outer, framework, and
# helpers), display names, privacy prompt strings, URL scheme, UTIs, data
# directory name, icon, and consistent inside-out code signatures.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="${RIARC_CHROMIUM_APP:-}"
output="$repo/build/Riarc.app"
bundle_id="com.riarc.browser"
display_name="RiArc"
product_dir_name="RiArc"
icon=""
keychain="${RIARC_CODESIGN_KEYCHAIN:-}"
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
       [--bundle-id com.example.app] [--name "Display Name"] [--product-dir-name RiArc]
       [--icon /path/to/AppIcon.icns] [--keychain /path/to/login.keychain-db]

Repackage the engine build as the RiArc application bundle. The default engine
is discovered from RIARC_CHROMIUM_APP, then the canonical engine workspace, then
build/Chromium.app. Staging happens in a temporary directory beside the target
and swaps atomically only after signing and verification succeed.

Signing is always explicit (never auto-guessed from the local keychain) and
always signs inside-out (dylibs, helpers, Chromium Framework, and outer bundle):
  - Default dev mode (RIARC_SIGN_MODE=dev): loads RIARC_CODESIGN_IDENTITY and
    RIARC_CODESIGN_KEYCHAIN from config/local.env (or RIARC_LOCAL_CONFIG) when
    present and not already set in the environment or via --keychain; signs with
    RIARC_CODESIGN_IDENTITY when provided, or ad-hoc ("-") when unset, without
    hardened runtime or secure timestamps so local debugging and smoke tests work
    offline. Set RIARC_LOCAL_CONFIG="" to skip loading config/local.env.
  - Release mode (RIARC_SIGN_MODE=release or RIARC_RELEASE=1): ignores
    config/local.env, strictly requires RIARC_CODESIGN_IDENTITY to resolve to a
    valid "Developer ID Application:" certificate, enables hardened runtime,
    secure timestamps, and release entitlements, and verifies with
    codesign --verify --deep --strict.
  - Use --keychain or RIARC_CODESIGN_KEYCHAIN to scope certificate lookup and
    codesign to a specific keychain file.
EOF
}

load_local_dev_config() {
	if [[ "$sign_mode" != "dev" ]]; then
		return
	fi
	local config_path="${RIARC_LOCAL_CONFIG-$repo/config/local.env}"
	if [[ -z "$config_path" ]]; then
		return
	fi
	if [[ ! -f "$config_path" ]]; then
		if [[ -n "${RIARC_LOCAL_CONFIG:-}" ]]; then
			echo "Local signing config not found: $config_path" >&2
			exit 2
		fi
		return
	fi
	local loaded_identity=""
	local loaded_keychain=""
	loaded_identity="$(
		unset RIARC_CODESIGN_IDENTITY RIARC_CODESIGN_KEYCHAIN
		# shellcheck disable=SC1090
		source "$config_path"
		printf '%s' "${RIARC_CODESIGN_IDENTITY:-}"
	)"
	loaded_keychain="$(
		unset RIARC_CODESIGN_IDENTITY RIARC_CODESIGN_KEYCHAIN
		# shellcheck disable=SC1090
		source "$config_path"
		printf '%s' "${RIARC_CODESIGN_KEYCHAIN:-}"
	)"
	if [[ -z "${RIARC_CODESIGN_IDENTITY+x}" && -n "$loaded_identity" ]]; then
		RIARC_CODESIGN_IDENTITY="$loaded_identity"
	fi
	if [[ -z "$keychain" && -n "$loaded_keychain" ]]; then
		keychain="$loaded_keychain"
	fi
}

resolve_codesign_identity() {
	if [[ -n "$keychain" ]]; then
		keychain="${keychain/#\~/$HOME}"
	fi
	if [[ -n "$keychain" && ! -f "$keychain" ]]; then
		echo "Codesign keychain not found: $keychain" >&2
		exit 2
	fi

	case "$sign_mode" in
		dev)
			if [[ -z "${RIARC_CODESIGN_IDENTITY:-}" || "$RIARC_CODESIGN_IDENTITY" == "-" ]]; then
				sign_identity="-"
				if [[ "${RIARC_CODESIGN_IDENTITY:-}" == "-" ]]; then
					sign_identity_label="ad-hoc (-)"
				else
					sign_identity_label="ad-hoc (-; set RIARC_CODESIGN_IDENTITY to sign with a certificate)"
				fi
				return
			fi
			;;
		release)
			if [[ -z "${RIARC_CODESIGN_IDENTITY:-}" || "$RIARC_CODESIGN_IDENTITY" == "-" ]]; then
				echo "Release signing requires RIARC_CODESIGN_IDENTITY set to a valid 'Developer ID Application:' identity." >&2
				exit 2
			fi
			;;
		*)
			echo "Unknown RIARC_SIGN_MODE: $sign_mode (expected 'dev' or 'release')" >&2
			exit 2
			;;
	esac

	local resolved=""
	resolved="$(python3 - "$RIARC_CODESIGN_IDENTITY" "$sign_mode" "$keychain" <<'PY'
import re
import subprocess
import sys

requested = sys.argv[1].strip()
sign_mode = sys.argv[2]
keychain = sys.argv[3]

find_cmd = ["security", "find-identity", "-v", "-p", "codesigning"]
if keychain:
	find_cmd.append(keychain)
proc = subprocess.run(find_cmd, capture_output=True, text=True, check=False)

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
		f"Signing identity not found among valid codesigning identities: {requested}\n"
	)
	sys.exit(2)
if len(matches) > 1:
	sys.stderr.write(
		f"Signing identity is ambiguous across multiple certificates: {requested}\n"
		"Pass the 40-character SHA-1 hash in RIARC_CODESIGN_IDENTITY.\n"
	)
	sys.exit(2)

sha1, name = next(iter(matches.items()))
if sign_mode == "release" and not name.startswith("Developer ID Application:"):
	sys.stderr.write(
		f"Release signing requires a 'Developer ID Application:' identity; got: {name} ({sha1})\n"
	)
	sys.exit(2)

print(sha1)
print(name)
PY
	)"

	sign_identity="$(printf '%s\n' "$resolved" | sed -n '1p')"
	local cert_name
	cert_name="$(printf '%s\n' "$resolved" | sed -n '2p')"
	if [[ "$sign_mode" == "release" ]]; then
		sign_identity_label="$cert_name ($sign_identity; release hardened runtime)"
	else
		sign_identity_label="$cert_name ($sign_identity; explicit dev certificate)"
	fi
}

run_codesign() {
	local target="$1"
	local part_id="$2"
	local options_csv="$3"
	local entitlements="$4"

	local cmd=(codesign --force --sign "$sign_identity")
	if [[ -n "$keychain" ]]; then
		cmd+=(--keychain "$keychain")
	fi
	if [[ -n "$part_id" ]]; then
		cmd+=(--identifier "$part_id")
	fi
	if [[ "$sign_mode" == "release" ]]; then
		cmd+=(--timestamp)
		if [[ -n "$options_csv" ]]; then
			cmd+=(--options "$options_csv")
		fi
		if [[ -n "$entitlements" ]]; then
			cmd+=(--entitlements "$entitlements")
		fi
	fi
	cmd+=("$target")
	"${cmd[@]}"
}

rebrand_bundle() {
	local bundle="$1"
	python3 - "$bundle" "$bundle_id" "$display_name" "$product_dir_name" "$icon" "$sign_mode" <<'PY'
import json
import pathlib
import plistlib
import re
import subprocess
import sys

bundle = pathlib.Path(sys.argv[1])
bundle_id = sys.argv[2]
display_name = sys.argv[3]
product_dir_name = sys.argv[4]
has_custom_icon = bool(sys.argv[5])
sign_mode = sys.argv[6]

url_scheme = re.sub(r"[^a-z0-9]+", "", display_name.lower()) or "riarc"
removed_utis = {"org.chromium.extension", "org.chromium.shortcut"}
updater_keys = {
	"KSProductID",
	"KSUpdateURL",
	"KSVersion",
	"SUFeedURL",
	"SUPublicEDKey",
	"KSBrandID",
	"KSChannelID",
}

def rewrite_brand_text(value: str) -> str:
	# Replace standalone Chromium product name without corrupting upstream
	# "The Chromium Authors" copyright attribution.
	value = re.sub(r"Chromium(?!\s+Authors)", display_name, value)
	# Replace localized Hindi product name present in upstream hi.lproj.
	value = value.replace("\u0915\u094d\u0930\u094b\u092e\u093f\u092f\u092e", display_name)
	return value

def rewrite_bundle_id(existing: str, source_prefix: str) -> str:
	if existing == source_prefix:
		return bundle_id
	if existing.startswith(source_prefix + "."):
		return bundle_id + existing[len(source_prefix):]
	if existing.startswith("org.chromium.Chromium."):
		return bundle_id + existing[len("org.chromium.Chromium"):]
	return existing

outer_plist_path = bundle / "Contents/Info.plist"
with outer_plist_path.open("rb") as handle:
	outer_plist = plistlib.load(handle)

source_bundle_id = str(outer_plist.get("CFBundleIdentifier", "org.chromium.Chromium"))
outer_plist["CFBundleExecutable"] = display_name
outer_plist["CFBundleName"] = display_name
outer_plist["CFBundleDisplayName"] = display_name
outer_plist["CFBundleIdentifier"] = bundle_id
outer_plist["CrProductDirName"] = product_dir_name
outer_plist["CFBundleSignature"] = "????"
if sign_mode == "release":
	outer_plist["RiarcReleaseBuild"] = True
else:
	outer_plist.pop("RiarcReleaseBuild", None)

if has_custom_icon:
	outer_plist.pop("CFBundleIconName", None)

for key in list(outer_plist.keys()):
	if key in updater_keys or key.startswith("KSChannelID-"):
		outer_plist.pop(key, None)

url_types = outer_plist.get("CFBundleURLTypes")
if isinstance(url_types, list):
	for entry in url_types:
		schemes = entry.get("CFBundleURLSchemes")
		if isinstance(schemes, list):
			entry["CFBundleURLSchemes"] = [
				url_scheme if s in ("chromium", "google-chrome") else s
				for s in schemes
			]

doc_types = outer_plist.get("CFBundleDocumentTypes")
if isinstance(doc_types, list):
	filtered_docs = []
	for entry in doc_types:
		content_types = entry.get("LSItemContentTypes")
		if isinstance(content_types, list):
			remaining = [t for t in content_types if t not in removed_utis]
			if not remaining:
				continue
			entry["LSItemContentTypes"] = remaining
		filtered_docs.append(entry)
	outer_plist["CFBundleDocumentTypes"] = filtered_docs

exported_utis = outer_plist.get("UTExportedTypeDeclarations")
if isinstance(exported_utis, list):
	remaining_utis = [
		entry for entry in exported_utis
		if entry.get("UTTypeIdentifier") not in removed_utis
	]
	if remaining_utis:
		outer_plist["UTExportedTypeDeclarations"] = remaining_utis
	else:
		outer_plist.pop("UTExportedTypeDeclarations", None)

with outer_plist_path.open("wb") as handle:
	plistlib.dump(outer_plist, handle, fmt=plistlib.FMT_XML, sort_keys=True)

pkginfo_path = bundle / "Contents/PkgInfo"
if pkginfo_path.is_file():
	pkginfo_path.write_bytes(b"APPL????")

# Rebrand localized InfoPlist.strings (TCC usage prompts, Finder Get Info, display name).
for strings_path in sorted((bundle / "Contents/Resources").glob("*.lproj/InfoPlist.strings")):
	raw_json = subprocess.check_output(
		["plutil", "-convert", "json", "-o", "-", str(strings_path)]
	)
	entries = json.loads(raw_json)
	entries.pop("Chromium Shortcut", None)
	updated = {}
	for key, val in entries.items():
		updated[key] = rewrite_brand_text(val) if isinstance(val, str) else val
	updated["CFBundleDisplayName"] = display_name
	updated["CFBundleName"] = display_name
	with strings_path.open("wb") as handle:
		plistlib.dump(updated, handle, fmt=plistlib.FMT_BINARY, sort_keys=True)

# Rebrand Chromium Framework and Helper bundle IDs and user-facing names.
framework_current = bundle / "Contents/Frameworks/Chromium Framework.framework/Versions/Current"
for rel in ("Resources/Info.plist", "Resources/app_mode-Info.plist"):
	plist_path = framework_current / rel
	if not plist_path.is_file():
		continue
	with plist_path.open("rb") as handle:
		data = plistlib.load(handle)
	if "CFBundleIdentifier" in data:
		data["CFBundleIdentifier"] = rewrite_bundle_id(
			str(data["CFBundleIdentifier"]), source_bundle_id
		)
	with plist_path.open("wb") as handle:
		plistlib.dump(data, handle, fmt=plistlib.FMT_XML, sort_keys=True)

helpers_dir = framework_current / "Helpers"
if helpers_dir.is_dir():
	for helper_app in sorted(helpers_dir.glob("*.app")):
		helper_plist_path = helper_app / "Contents/Info.plist"
		if helper_plist_path.is_file():
			with helper_plist_path.open("rb") as handle:
				helper_plist = plistlib.load(handle)
			if "CFBundleIdentifier" in helper_plist:
				helper_plist["CFBundleIdentifier"] = rewrite_bundle_id(
					str(helper_plist["CFBundleIdentifier"]), source_bundle_id
				)
			for name_key in ("CFBundleDisplayName", "CFBundleName"):
				if isinstance(helper_plist.get(name_key), str):
					helper_plist[name_key] = re.sub(
						r"^Chromium\b", display_name, helper_plist[name_key]
					)
			if has_custom_icon and "Alerts" in helper_app.name:
				helper_plist.pop("CFBundleIconName", None)
			with helper_plist_path.open("wb") as handle:
				plistlib.dump(helper_plist, handle, fmt=plistlib.FMT_XML, sort_keys=True)
		for helper_strings in sorted(helper_app.glob("Contents/Resources/*.lproj/InfoPlist.strings")):
			raw_json = subprocess.check_output(
				["plutil", "-convert", "json", "-o", "-", str(helper_strings)]
			)
			entries = json.loads(raw_json)
			for key, val in list(entries.items()):
				if isinstance(val, str):
					entries[key] = rewrite_brand_text(val)
			if "CFBundleDisplayName" in entries:
				entries["CFBundleDisplayName"] = display_name
			with helper_strings.open("wb") as handle:
				plistlib.dump(entries, handle, fmt=plistlib.FMT_BINARY, sort_keys=True)
PY
}

sign_bundle_inside_out() {
	local bundle="$1"
	local framework_dir="$bundle/Contents/Frameworks/Chromium Framework.framework"
	local framework_current="$framework_dir/Versions/Current"
	local app_entitlements="$repo/config/entitlements/app.plist"
	local helper_jit_entitlements="$repo/config/entitlements/helper-jit.plist"

	[[ -d "$framework_current" ]] || {
		echo "Missing Chromium Framework Current version at $framework_current" >&2
		exit 2
	}
	if [[ "$sign_mode" == "release" ]]; then
		[[ -f "$app_entitlements" && -f "$helper_jit_entitlements" ]] || {
			echo "Missing release signing entitlements in $repo/config/entitlements" >&2
			exit 2
		}
	fi

	# 1. Sign nested dylibs inside Chromium Framework (dylibs do not take --options runtime).
	if [[ -d "$framework_current/Libraries" ]]; then
		while IFS= read -r dylib; do
			local dylib_id
			dylib_id="$(basename "$dylib" .dylib)"
			run_codesign "$dylib" "$dylib_id" "" ""
		done < <(find "$framework_current/Libraries" -maxdepth 1 -type f -name '*.dylib' | sort)
	fi

	# 2. Sign standalone helper executables and helper .app bundles inside Chromium Framework.
	if [[ -d "$framework_current/Helpers" ]]; then
		while IFS= read -r helper_bin; do
			local bin_name helper_bin_id
			bin_name="$(basename "$helper_bin")"
			if [[ "$bin_name" == "web_app_shortcut_copier" ]]; then
				helper_bin_id="${bundle_id}.web_app_shortcut_copier"
			else
				helper_bin_id="$bin_name"
			fi
			run_codesign "$helper_bin" "$helper_bin_id" "runtime,restrict,kill,library" ""
		done < <(find "$framework_current/Helpers" -maxdepth 1 -type f -perm +111 | sort)

		while IFS= read -r helper_app; do
			local helper_name helper_id
			helper_name="$(basename "$helper_app")"
			helper_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$helper_app/Contents/Info.plist")"
			case "$helper_name" in
				*"(Renderer).app"|*"(Aperitif Renderer).app"|*"(GPU).app"|*"(Aperitif GPU).app")
					# Renderer and GPU helpers require the JIT entitlement, which is
					# incompatible with library validation.
					run_codesign "$helper_app" "$helper_id" "runtime,restrict,kill" "$helper_jit_entitlements"
					;;
				*)
					run_codesign "$helper_app" "$helper_id" "runtime,restrict,kill,library" ""
					;;
			esac
		done < <(find "$framework_current/Helpers" -maxdepth 1 -type d -name '*.app' | sort)
	fi

	# 3. Sign Chromium Framework itself (framework is a dylib; no runtime options).
	local framework_id
	framework_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$framework_current/Resources/Info.plist")"
	run_codesign "$framework_dir" "$framework_id" "" ""

	# 4. Sign the outer RiArc bundle.
	run_codesign "$bundle" "$bundle_id" "runtime,restrict,kill,library" "$app_entitlements"

	codesign --verify --deep --strict "$bundle"
}

while (($#)); do
	case "$1" in
		--engine) engine="${2:?--engine requires a path}"; shift 2 ;;
		--output) output="${2:?--output requires a path}"; shift 2 ;;
		--bundle-id) bundle_id="${2:?--bundle-id requires a value}"; shift 2 ;;
		--name) display_name="${2:?--name requires a value}"; shift 2 ;;
		--product-dir-name) product_dir_name="${2:?--product-dir-name requires a value}"; shift 2 ;;
		--icon) icon="${2:?--icon requires a path}"; shift 2 ;;
		--keychain) keychain="${2:?--keychain requires a path}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

while [[ "$output" == */ && "$output" != "/" ]]; do
	output="${output%/}"
done

[[ "$(uname -s)" == Darwin ]] || { echo "Bundling is macOS only." >&2; exit 2; }
load_local_dev_config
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

if [[ -n "$icon" && ! -f "$icon" ]]; then
	echo "Icon not found: $icon" >&2
	exit 2
fi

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
	if [[ "$sign_mode" == "release" ]]; then
		desired_config="release"
	else
		desired_config="${RIARC_BUILD_CONFIG:-debug}"
	fi
	desired_target="${RIARC_TARGET_ARCH:-$(uname -m)}-apple-macos${RIARC_MACOS_DEPLOYMENT_TARGET:-13.0}"
	desired_stamp="${desired_target}:${desired_config}"
	current_stamp=""
	if [[ -f "$repo/build/.riarc-client-config" ]]; then
		current_stamp="$(cat "$repo/build/.riarc-client-config")"
	fi

	rebuild_client=0
	framework_bin="$engine/Contents/Frameworks/Chromium Framework.framework/Chromium Framework"
	if [[ ! -x "$client_executable" || "$current_stamp" != "$desired_stamp" || \
		"$framework_bin" -nt "$client_executable" || \
		"$repo/sdk/include/riarc.h" -nt "$client_executable" || \
		"$repo/scripts/build-client.sh" -nt "$client_executable" ]]; then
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
		echo "Building native client at $client_executable with scripts/build-client.sh ($desired_config)..."
		RIARC_FRAMEWORK_DIR="$engine/Contents/Frameworks" \
			RIARC_BUILD_CONFIG="$desired_config" \
			"$repo/scripts/build-client.sh"
	fi
fi
[[ -x "$client_executable" ]] || {
	echo "Missing client executable: $client_executable" >&2
	echo "Run 'make client' first, or pass RIARC_CLIENT_EXECUTABLE." >&2
	exit 2
}

output_dir="$(dirname "$output")"
output_name="$(basename "$output")"
mkdir -p "$output_dir"
staging_root="$(mktemp -d "$output_dir/.riarc-package.XXXXXX")"
staging="$staging_root/$output_name"
backup="$staging_root/previous-$output_name"
cleanup() {
	rm -rf "$staging_root"
}
trap cleanup EXIT

# Clone the bundle without duplicating blocks on APFS; fall back to a copy.
ditto "$engine" "$staging"

rm -f "$staging/Contents/MacOS/$source_executable"
cp "$client_executable" "$staging/Contents/MacOS/$display_name"
chmod +x "$staging/Contents/MacOS/$display_name"

if [[ -n "$icon" ]]; then
	cp "$icon" "$staging/Contents/Resources/app.icns"
	rm -f "$staging/Contents/Resources/Assets.car"
	helpers_root="$staging/Contents/Frameworks/Chromium Framework.framework/Versions/Current/Helpers"
	if [[ -d "$helpers_root" ]]; then
		while IFS= read -r alert_app; do
			mkdir -p "$alert_app/Contents/Resources"
			cp "$icon" "$alert_app/Contents/Resources/app.icns"
			rm -f "$alert_app/Contents/Resources/Assets.car"
		done < <(find "$helpers_root" -maxdepth 1 -type d -name '*Alerts*.app' | sort)
	fi
fi

rebrand_bundle "$staging"
sign_bundle_inside_out "$staging"

# Atomically replace any existing output bundle only after signing and
# verification succeed, rolling back if the final move fails.
if [[ -e "$output" ]]; then
	mv "$output" "$backup"
	if ! mv "$staging" "$output"; then
		mv "$backup" "$output" || true
		echo "Failed to move staged bundle into $output" >&2
		exit 1
	fi
else
	mv "$staging" "$output"
fi

echo "Packaged $display_name $version as $output"
echo "  Bundle identifier: $bundle_id"
echo "  Data directory   : ~/Library/Application Support/$product_dir_name"
echo "  Executable       : $output/Contents/MacOS/$display_name"
echo "  Sign mode        : $sign_mode"
echo "  Code signature   : $sign_identity_label"
