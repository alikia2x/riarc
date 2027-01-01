#!/usr/bin/env bash
# Repackage the built Chromium host as the RiArc application bundle.
#
# The engine build produces a stock Chromium.app. This step makes the shipped
# bundle RiArc's own: executable, bundle identifiers (outer, framework, and
# helpers), display names, privacy prompt strings, URL scheme, UTIs, data
# directory name, icon, optional provisioning profile, consistent inside-out
# code signatures, and optional release notarization.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="${RIARC_CHROMIUM_APP:-}"
output="$repo/build/Riarc.app"
bundle_id="com.riarc.browser"
display_name="RiArc"
product_dir_name="RiArc"
icon=""
keychain="${RIARC_CODESIGN_KEYCHAIN:-}"
provision_profile="${RIARC_PROVISION_PROFILE:-}"
update_feed_url="${RIARC_UPDATE_FEED_URL:-}"
update_public_key="${RIARC_UPDATE_PUBLIC_KEY:-}"
app_short_version="${RIARC_APP_VERSION:-}"
app_bundle_version="${RIARC_BUNDLE_VERSION:-}"
min_system_version="${RIARC_MACOS_DEPLOYMENT_TARGET:-14.0}"
notarize="${RIARC_NOTARIZE:-0}"
notary_profile="${RIARC_NOTARY_PROFILE:-}"
notary_keychain="${RIARC_NOTARY_KEYCHAIN:-}"
verify_spctl="${RIARC_VERIFY_SPCTL:-0}"
clean_package=0
if_needed=0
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
       [--provision-profile /path/to/embedded.provisionprofile]
       [--app-version 1.0.0] [--bundle-version 100]
       [--update-feed-url https://updates.example.com/appcast.xml]
       [--update-public-key BASE64_ED25519_KEY]
       [--clean] [--if-needed]
       [--notarize --notary-profile PROFILE [--notary-keychain /path/to/keychain]]
       [--spctl]

Repackage the engine build as the RiArc application bundle. The default engine
is discovered from RIARC_CHROMIUM_APP, then the canonical engine workspace, then
build/Chromium.app. Staging happens in a temporary directory beside the target
and swaps atomically only after signing and verification succeed.

Signing is always explicit (never auto-guessed from the local keychain) and
always signs inside-out (dylibs, helpers, Chromium Framework, and outer bundle):
  - Default dev mode (RIARC_SIGN_MODE=dev): loads RIARC_CODESIGN_IDENTITY and
    RIARC_CODESIGN_KEYCHAIN from config/local.env (or RIARC_LOCAL_CONFIG) when
    present and not already set in the environment or via --keychain.
    When signing with a real certificate, enables Hardened Runtime and merges
    com.apple.security.get-task-allow with the base entitlements (without
    secure timestamps) so local dev builds match release entitlements while
    remaining debuggable offline. When ad-hoc ("-"), signs without Hardened
    Runtime or entitlements so offline smoke tests (--riarc-client) work.
    Set RIARC_LOCAL_CONFIG="" to skip loading config/local.env.
  - Dev-only fast bundle refresh: when an existing bundle matches the current
    engine, signing identity, entitlements, provisioning profile, icon, and
    packaging script fingerprint (and --clean is not set), only the outer
    executable is swapped, re-signed, and verified with codesign --verify.
    Pass --if-needed to skip repackaging altogether when the client binary is
    also unchanged. Never used in release mode or with --clean.
  - Release mode (RIARC_SIGN_MODE=release or RIARC_RELEASE=1): ignores
    config/local.env, strictly requires RIARC_CODESIGN_IDENTITY to resolve to a
    valid "Developer ID Application:" certificate, enables Hardened Runtime,
    secure timestamps, and release entitlements (without get-task-allow), and
    verifies with codesign --verify --deep --strict. Pass --notarize with
    --notary-profile (or RIARC_NOTARIZE=1 and RIARC_NOTARY_PROFILE) to run
    notarytool submission, stapling, and Gatekeeper (spctl) assessment.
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
	local identity_was_explicit=0
	if [[ -n "${RIARC_CODESIGN_IDENTITY+x}" ]]; then
		identity_was_explicit=1
	fi
	if ((identity_was_explicit == 0)) && [[ -n "$loaded_identity" ]]; then
		RIARC_CODESIGN_IDENTITY="$loaded_identity"
	fi
	if ((identity_was_explicit == 0)) && [[ -z "$keychain" && -n "$loaded_keychain" ]]; then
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
				use_hardened_runtime=0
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
	use_hardened_runtime=1
	if [[ "$sign_mode" == "release" ]]; then
		sign_identity_label="$cert_name ($sign_identity; release hardened runtime)"
	else
		sign_identity_label="$cert_name ($sign_identity; dev hardened runtime + get-task-allow)"
	fi
}

prepare_entitlements() {
	local work_dir="$1"
	local base_app="$repo/config/entitlements/app.plist"
	local base_jit="$repo/config/entitlements/helper-jit.plist"

	effective_app_entitlements=""
	effective_helper_jit_entitlements=""
	effective_helper_std_entitlements=""

	if ((use_hardened_runtime == 0)); then
		return
	fi

	[[ -f "$base_app" && -f "$base_jit" ]] || {
		echo "Missing signing entitlements in $repo/config/entitlements" >&2
		exit 2
	}

	if [[ "$sign_mode" == "release" ]]; then
		effective_app_entitlements="$base_app"
		effective_helper_jit_entitlements="$base_jit"
		effective_helper_std_entitlements=""
		return
	fi

	local ent_dir="$work_dir/entitlements"
	mkdir -p "$ent_dir"
	effective_app_entitlements="$ent_dir/app-dev.plist"
	effective_helper_jit_entitlements="$ent_dir/helper-jit-dev.plist"
	effective_helper_std_entitlements="$ent_dir/helper-std-dev.plist"

	python3 - "$base_app" "$base_jit" "$effective_app_entitlements" "$effective_helper_jit_entitlements" "$effective_helper_std_entitlements" <<'PY'
import pathlib
import plistlib
import sys

base_app = pathlib.Path(sys.argv[1])
base_jit = pathlib.Path(sys.argv[2])
out_app = pathlib.Path(sys.argv[3])
out_jit = pathlib.Path(sys.argv[4])
out_std = pathlib.Path(sys.argv[5])

with base_app.open("rb") as handle:
    app_data = plistlib.load(handle)
app_data["com.apple.security.get-task-allow"] = True
with out_app.open("wb") as handle:
    plistlib.dump(app_data, handle, fmt=plistlib.FMT_XML, sort_keys=True)

with base_jit.open("rb") as handle:
    jit_data = plistlib.load(handle)
jit_data["com.apple.security.get-task-allow"] = True
with out_jit.open("wb") as handle:
    plistlib.dump(jit_data, handle, fmt=plistlib.FMT_XML, sort_keys=True)

with out_std.open("wb") as handle:
    plistlib.dump({"com.apple.security.get-task-allow": True}, handle, fmt=plistlib.FMT_XML, sort_keys=True)
PY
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
	fi
	if ((use_hardened_runtime)); then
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

clone_bundle() {
	local src="$1"
	local dst="$2"
	if ! ditto --clone "$src" "$dst" 2>/dev/null; then
		rm -rf "$dst"
		ditto "$src" "$dst"
	fi
}

rebrand_bundle() {
	local bundle="$1"
	python3 - "$bundle" "$bundle_id" "$display_name" "$product_dir_name" "$icon" "$sign_mode" \
		"$update_feed_url" "$update_public_key" "$app_short_version" "$app_bundle_version" \
		"$min_system_version" <<'PY'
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
update_feed_url = sys.argv[7]
update_public_key = sys.argv[8]
app_short_version = sys.argv[9]
app_bundle_version = sys.argv[10]
min_system_version = sys.argv[11]

url_scheme = re.sub(r"[^a-z0-9]+", "", display_name.lower()) or "riarc"
removed_utis = {"org.chromium.extension", "org.chromium.shortcut"}
sidebar_item_uti_id = "org.riarc.sidebar-item"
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


def is_plist_bytes(path: pathlib.Path) -> bool:
    with path.open("rb") as handle:
        head = handle.read(8)
    return head.startswith(b"bplist") or head.lstrip().startswith(b"<?xml")


def batch_convert_strings_to_binary(paths: list[pathlib.Path]) -> None:
    to_convert = [str(p) for p in paths if not is_plist_bytes(p)]
    if to_convert:
        subprocess.run(["plutil", "-convert", "binary1", *to_convert], check=True)


outer_plist_path = bundle / "Contents/Info.plist"
with outer_plist_path.open("rb") as handle:
    outer_plist = plistlib.load(handle)

source_bundle_id = str(outer_plist.get("CFBundleIdentifier", "org.chromium.Chromium"))
chromium_version = str(outer_plist.get("CFBundleShortVersionString", "")).strip()
outer_plist["CFBundleExecutable"] = display_name
outer_plist["CFBundleName"] = display_name
outer_plist["CFBundleDisplayName"] = display_name
outer_plist["CFBundleIdentifier"] = bundle_id
outer_plist["CrProductDirName"] = product_dir_name
outer_plist["CFBundleSignature"] = "????"
if min_system_version:
    outer_plist["LSMinimumSystemVersion"] = min_system_version
if chromium_version:
    outer_plist["RiArcChromiumVersion"] = chromium_version
if app_short_version:
    outer_plist["CFBundleShortVersionString"] = app_short_version
if app_bundle_version:
    outer_plist["CFBundleVersion"] = app_bundle_version
if sign_mode == "release":
    outer_plist["RiarcReleaseBuild"] = True
else:
    outer_plist.pop("RiarcReleaseBuild", None)

if has_custom_icon:
    outer_plist.pop("CFBundleIconName", None)

for key in list(outer_plist.keys()):
    if key in updater_keys or key.startswith("KSChannelID-"):
        outer_plist.pop(key, None)

if update_feed_url:
    outer_plist["SUFeedURL"] = update_feed_url
if update_public_key:
    outer_plist["SUPublicEDKey"] = update_public_key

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
        and entry.get("UTTypeIdentifier") != sidebar_item_uti_id
    ]
else:
    remaining_utis = []
remaining_utis.append({
    "UTTypeConformsTo": ["public.data"],
    "UTTypeDescription": f"{display_name} Sidebar Item",
    "UTTypeIdentifier": sidebar_item_uti_id,
    "UTTypeTagSpecification": {},
})
outer_plist["UTExportedTypeDeclarations"] = remaining_utis

with outer_plist_path.open("wb") as handle:
    plistlib.dump(outer_plist, handle, fmt=plistlib.FMT_XML, sort_keys=True)

pkginfo_path = bundle / "Contents/PkgInfo"
if pkginfo_path.is_file():
    pkginfo_path.write_bytes(b"APPL????")

# Collect all InfoPlist.strings across the outer app and helper bundles so
# plutil runs at most once instead of once per localization file.
outer_strings_paths = sorted((bundle / "Contents/Resources").glob("*.lproj/InfoPlist.strings"))
framework_current = bundle / "Contents/Frameworks/Chromium Framework.framework/Versions/Current"
helpers_dir = framework_current / "Helpers"
helper_apps = sorted(helpers_dir.glob("*.app")) if helpers_dir.is_dir() else []
helper_strings_paths: list[pathlib.Path] = []
for helper_app in helper_apps:
    helper_strings_paths.extend(
        sorted(helper_app.glob("Contents/Resources/*.lproj/InfoPlist.strings"))
    )

batch_convert_strings_to_binary(outer_strings_paths + helper_strings_paths)

for strings_path in outer_strings_paths:
    with strings_path.open("rb") as handle:
        entries = plistlib.load(handle)
    entries.pop("Chromium Shortcut", None)
    updated = {}
    for key, val in entries.items():
        updated[key] = rewrite_brand_text(val) if isinstance(val, str) else val
    updated["CFBundleDisplayName"] = display_name
    updated["CFBundleName"] = display_name
    with strings_path.open("wb") as handle:
        plistlib.dump(updated, handle, fmt=plistlib.FMT_BINARY, sort_keys=True)

# Rebrand Chromium Framework and Helper bundle IDs and user-facing names.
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

for helper_app in helper_apps:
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

for helper_strings in helper_strings_paths:
    with helper_strings.open("rb") as handle:
        entries = plistlib.load(handle)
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

	[[ -d "$framework_current" ]] || {
		echo "Missing Chromium Framework Current version at $framework_current" >&2
		exit 2
	}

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
			run_codesign "$helper_bin" "$helper_bin_id" "runtime,restrict,kill,library" "$effective_helper_std_entitlements"
		done < <(find "$framework_current/Helpers" -maxdepth 1 -type f -perm +111 | sort)

		while IFS= read -r helper_app; do
			local helper_name helper_id
			helper_name="$(basename "$helper_app")"
			helper_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$helper_app/Contents/Info.plist")"
			case "$helper_name" in
				*"(Renderer).app"|*"(Aperitif Renderer).app"|*"(GPU).app"|*"(Aperitif GPU).app")
					# Renderer and GPU helpers require the JIT entitlement, which is
					# incompatible with library validation.
					run_codesign "$helper_app" "$helper_id" "runtime,restrict,kill" "$effective_helper_jit_entitlements"
					;;
				*)
					run_codesign "$helper_app" "$helper_id" "runtime,restrict,kill,library" "$effective_helper_std_entitlements"
					;;
			esac
		done < <(find "$framework_current/Helpers" -maxdepth 1 -type d -name '*.app' | sort)
	fi

	# 3. Sign Chromium Framework itself (framework is a dylib; no runtime options).
	local framework_id
	framework_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$framework_current/Resources/Info.plist")"
	run_codesign "$framework_dir" "$framework_id" "" ""

	# 4. Sign the outer RiArc bundle.
	run_codesign "$bundle" "$bundle_id" "runtime,restrict,kill,library" "$effective_app_entitlements"

	codesign --verify --deep --strict "$bundle"
}

notarize_and_assess_release_bundle() {
	local bundle="$1"
	local work_dir="$2"

	if ((notarize)); then
		local archive="$work_dir/notarize.zip"
		ditto -c -k --keepParent "$bundle" "$archive"
		local submit_cmd=(env -u SDKROOT xcrun notarytool submit "$archive" --keychain-profile "$notary_profile" --wait --output-format json)
		if [[ -n "$notary_keychain" ]]; then
			submit_cmd+=(--keychain "$notary_keychain")
		fi
		local submit_json=""
		submit_json="$("${submit_cmd[@]}")"
		python3 - "$submit_json" <<'PY'
import json
import sys

raw = sys.argv[1].strip()
try:
    data = json.loads(raw)
except json.JSONDecodeError as exc:
    sys.stderr.write(f"Notarization returned invalid JSON output: {exc}\n{raw}\n")
    sys.exit(1)

status = str(data.get("status", ""))
sub_id = str(data.get("id", ""))
if status != "Accepted":
    msg = data.get("message", "")
    sys.stderr.write(
        f"Notarization failed with status={status!r} (id={sub_id or 'unknown'}): {msg}\n"
    )
    sys.exit(1)
PY
		env -u SDKROOT xcrun stapler staple -v "$bundle"
		env -u SDKROOT xcrun stapler validate -v "$bundle"
		spctl --assess --type execute --verbose=4 "$bundle"
	elif ((verify_spctl)); then
		spctl --assess --type execute --verbose=4 "$bundle"
	fi
}

compute_package_state() {
	local mode="$1"
	local stamp_file="$2"
	python3 - \
		"$mode" \
		"$stamp_file" \
		"$repo" \
		"$engine" \
		"$output" \
		"$client_executable" \
		"$sign_mode" \
		"$sign_identity" \
		"$use_hardened_runtime" \
		"$bundle_id" \
		"$display_name" \
		"$product_dir_name" \
		"$icon" \
		"$provision_profile" \
		"$clean_package" \
		"$if_needed" \
		"$update_feed_url" \
		"$update_public_key" \
		"$app_short_version" \
		"$app_bundle_version" \
		"$min_system_version" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import sys

action = sys.argv[1]
stamp_path = Path(sys.argv[2])
repo = Path(sys.argv[3])
engine = Path(sys.argv[4])
output = Path(sys.argv[5])
client_exe = Path(sys.argv[6])
sign_mode = sys.argv[7]
sign_identity = sys.argv[8]
use_hr = sys.argv[9] == "1"
bundle_id = sys.argv[10]
display_name = sys.argv[11]
product_dir_name = sys.argv[12]
icon = sys.argv[13]
provision_profile = sys.argv[14]
clean_package = sys.argv[15] == "1"
if_needed = sys.argv[16] == "1"
update_feed_url = sys.argv[17]
update_public_key = sys.argv[18]
app_short_version = sys.argv[19]
app_bundle_version = sys.argv[20]
min_system_version = sys.argv[21]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def stat_sig(path: Path) -> list | None:
    try:
        st = path.stat()
    except OSError:
        return None
    return [st.st_size, st.st_mtime_ns]


def engine_snapshot(app: Path) -> dict:
    fw_root = app / "Contents/Frameworks/Chromium Framework.framework"
    fw_current_link = fw_root / "Versions/Current"
    current_target = os.readlink(fw_current_link) if fw_current_link.is_symlink() else ""
    fw_current = fw_current_link
    entries: list[list] = []

    def add_tree_entries(prefix: str, root_dir: Path) -> None:
        if not root_dir.is_dir():
            return
        for current_root, dirs, files in os.walk(root_dir):
            dirs.sort()
            files.sort()
            current_path = Path(current_root)
            for name in files:
                p = current_path / name
                rel_path = f"{prefix}/{p.relative_to(root_dir).as_posix()}"
                if p.is_symlink():
                    entries.append([rel_path, "symlink", os.readlink(p)])
                else:
                    sig = stat_sig(p)
                    if sig is not None:
                        entries.append([rel_path, *sig])

    add_tree_entries("Contents/Resources", app / "Contents/Resources")

    if fw_current.is_dir():
        fw_bin = fw_current / "Chromium Framework"
        sig = stat_sig(fw_bin)
        if sig is not None:
            entries.append(["Chromium Framework", *sig])
        add_tree_entries("Resources", fw_current / "Resources")
        libs_dir = fw_current / "Libraries"
        if libs_dir.is_dir():
            for p in sorted(libs_dir.glob("*.dylib")):
                sig = stat_sig(p)
                if sig is not None:
                    entries.append([f"Libraries/{p.name}", *sig])
        helpers_dir = fw_current / "Helpers"
        if helpers_dir.is_dir():
            for p in sorted(helpers_dir.iterdir()):
                if p.is_file():
                    sig = stat_sig(p)
                    if sig is not None:
                        entries.append([f"Helpers/{p.name}", *sig])
                elif p.is_dir() and p.name.endswith(".app"):
                    for sub in (p / "Contents/Info.plist",):
                        sig = stat_sig(sub)
                        if sig is not None:
                            entries.append([f"Helpers/{p.name}/Contents/Info.plist", *sig])
                    macos_dir = p / "Contents/MacOS"
                    if macos_dir.is_dir():
                        for exe in sorted(macos_dir.iterdir()):
                            sig = stat_sig(exe)
                            if sig is not None:
                                entries.append([f"Helpers/{p.name}/Contents/MacOS/{exe.name}", *sig])
    return {
        "engine_path": str(app),
        "info_plist_sha256": sha256_file(app / "Contents/Info.plist"),
        "framework_current_target": current_target,
        "entries": entries,
    }


ent_app = repo / "config/entitlements/app.plist"
ent_jit = repo / "config/entitlements/helper-jit.plist"
script_file = repo / "scripts/package-app.sh"

fingerprint_payload = {
    "sign_mode": sign_mode,
    "sign_identity": sign_identity,
    "use_hardened_runtime": use_hr,
    "bundle_id": bundle_id,
    "display_name": display_name,
    "product_dir_name": product_dir_name,
    "icon_sha256": sha256_file(Path(icon)) if icon else "",
    "provision_profile_sha256": sha256_file(Path(provision_profile)) if provision_profile else "",
    "update_feed_url": update_feed_url,
    "update_public_key": update_public_key,
    "app_short_version": app_short_version,
    "app_bundle_version": app_bundle_version,
    "min_system_version": min_system_version,
    "app_entitlements_sha256": sha256_file(ent_app) if ent_app.is_file() else "",
    "helper_jit_entitlements_sha256": sha256_file(ent_jit) if ent_jit.is_file() else "",
    "script_sha256": sha256_file(script_file),
    "engine": engine_snapshot(engine),
}
bundle_fingerprint = hashlib.sha256(
    json.dumps(fingerprint_payload, sort_keys=True).encode("utf-8")
).hexdigest()
client_sha256 = sha256_file(client_exe)

out_info_plist = output / "Contents/Info.plist"
out_exe = output / "Contents/MacOS" / display_name
out_fw_bin = output / "Contents/Frameworks/Chromium Framework.framework/Versions/Current/Chromium Framework"
out_fw_plist = output / "Contents/Frameworks/Chromium Framework.framework/Versions/Current/Resources/Info.plist"
out_code_resources = output / "Contents/_CodeSignature/CodeResources"
out_provision = output / "Contents/embedded.provisionprofile"

if action == "write":
    stamp = {
        "bundle_fingerprint": bundle_fingerprint,
        "client_sha256": client_sha256,
        "installed_executable_stat": stat_sig(out_exe),
        "installed_info_plist_stat": stat_sig(out_info_plist),
        "installed_framework_bin_stat": stat_sig(out_fw_bin),
        "installed_framework_plist_stat": stat_sig(out_fw_plist),
        "has_code_resources": out_code_resources.is_file(),
        "has_provision_profile": bool(provision_profile),
    }
    tmp = stamp_path.with_suffix(stamp_path.suffix + ".tmp")
    tmp.write_text(json.dumps(stamp, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(stamp_path)
    sys.exit(0)

# action == "decide"
if sign_mode != "dev" or clean_package:
    print("full")
    sys.exit(0)

if not stamp_path.is_file() or not output.is_dir():
    print("full")
    sys.exit(0)

try:
    stamp = json.loads(stamp_path.read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    print("full")
    sys.exit(0)

if stamp.get("bundle_fingerprint") != bundle_fingerprint:
    print("full")
    sys.exit(0)

if not out_exe.is_file() or not out_info_plist.is_file():
    print("full")
    sys.exit(0)

if stamp.get("installed_info_plist_stat") != stat_sig(out_info_plist):
    print("full")
    sys.exit(0)
if stamp.get("installed_framework_bin_stat") != stat_sig(out_fw_bin):
    print("full")
    sys.exit(0)
if stamp.get("installed_framework_plist_stat") != stat_sig(out_fw_plist):
    print("full")
    sys.exit(0)
if stamp.get("has_code_resources") and not out_code_resources.is_file():
    print("full")
    sys.exit(0)
if bool(provision_profile) != out_provision.is_file():
    print("full")
    sys.exit(0)

if (
    if_needed
    and stamp.get("client_sha256") == client_sha256
    and stamp.get("installed_executable_stat") == stat_sig(out_exe)
):
    print("skip")
    sys.exit(0)

print("fast")
PY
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
		--provision-profile) provision_profile="${2:?--provision-profile requires a path}"; shift 2 ;;
		--app-version) app_short_version="${2:?--app-version requires a value}"; shift 2 ;;
		--bundle-version) app_bundle_version="${2:?--bundle-version requires a value}"; shift 2 ;;
		--update-feed-url) update_feed_url="${2:?--update-feed-url requires a URL}"; shift 2 ;;
		--update-public-key) update_public_key="${2:?--update-public-key requires a base64 key}"; shift 2 ;;
		--clean) clean_package=1; shift ;;
		--if-needed) if_needed=1; shift ;;
		--notarize) notarize=1; shift ;;
		--notary-profile) notary_profile="${2:?--notary-profile requires a profile name}"; shift 2 ;;
		--notary-keychain) notary_keychain="${2:?--notary-keychain requires a path}"; shift 2 ;;
		--spctl) verify_spctl=1; shift ;;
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
use_hardened_runtime=0
resolve_codesign_identity

if [[ -n "$provision_profile" ]]; then
	provision_profile="${provision_profile/#\~/$HOME}"
	[[ -f "$provision_profile" ]] || {
		echo "Provisioning profile not found: $provision_profile" >&2
		exit 2
	}
fi

if [[ -n "$notary_keychain" ]]; then
	notary_keychain="${notary_keychain/#\~/$HOME}"
	[[ -f "$notary_keychain" ]] || {
		echo "Notary keychain not found: $notary_keychain" >&2
		exit 2
	}
fi

if [[ -n "$update_feed_url" || -n "$update_public_key" ]]; then
	python3 - "$update_feed_url" "$update_public_key" <<'PY'
import base64
import binascii
import sys
from urllib.parse import urlparse

feed_url = sys.argv[1]
public_key = sys.argv[2]

if feed_url:
    parsed = urlparse(feed_url)
    if parsed.scheme != "https" or not parsed.netloc:
        sys.stderr.write(
            f"RIARC_UPDATE_FEED_URL must be a valid https:// URL (got: {feed_url})\n"
        )
        sys.exit(2)

if public_key:
    try:
        decoded = base64.b64decode(public_key, validate=True)
    except (binascii.Error, ValueError):
        sys.stderr.write("RIARC_UPDATE_PUBLIC_KEY must be valid base64.\n")
        sys.exit(2)
    if len(decoded) != 32:
        sys.stderr.write(
            f"RIARC_UPDATE_PUBLIC_KEY must decode to a 32-byte Ed25519 public key (got {len(decoded)} bytes).\n"
        )
        sys.exit(2)
PY
fi

if [[ "$notarize" != "0" && "$notarize" != "1" ]]; then
	echo "RIARC_NOTARIZE must be 0 or 1 (got: $notarize)" >&2
	exit 2
fi
if [[ "$verify_spctl" != "0" && "$verify_spctl" != "1" ]]; then
	echo "RIARC_VERIFY_SPCTL must be 0 or 1 (got: $verify_spctl)" >&2
	exit 2
fi

if ((notarize)); then
	if [[ "$sign_mode" != "release" ]]; then
		echo "Notarization is only supported in release signing mode (RIARC_SIGN_MODE=release or RIARC_RELEASE=1)." >&2
		exit 2
	fi
	if [[ -z "$notary_profile" ]]; then
		echo "Notarization requires --notary-profile or RIARC_NOTARY_PROFILE." >&2
		exit 2
	fi
fi

if ((verify_spctl)) && [[ "$sign_mode" != "release" ]]; then
	echo "Gatekeeper assessment (--spctl / RIARC_VERIFY_SPCTL=1) is only supported in release signing mode." >&2
	exit 2
fi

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
	echo "Run 'make fetch-sdk' to download the prebuilt SDK into build/Chromium.app," >&2
	echo "run 'make sdk' to build from source, or pass --engine / set RIARC_CHROMIUM_APP." >&2
	exit 2
}
engine="$(cd "$engine" && pwd)"

if [[ "${RIARC_SKIP_SDK_COMPAT_CHECK:-0}" != "1" && -f "$repo/scripts/sdk_manifest.py" && -f "$(dirname "$engine")/.$(basename "$engine").riarc-sdk.json" ]]; then
	python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" verify-installed --app "$engine" --quiet
fi

if [[ -n "$icon" && ! -f "$icon" ]]; then
	echo "Icon not found: $icon" >&2
	exit 2
fi

source_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$engine/Contents/Info.plist")"
chromium_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$engine/Contents/Info.plist")"
version="${app_short_version:-$chromium_version}"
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
	RIARC_FRAMEWORK_DIR="$engine/Contents/Frameworks" \
		RIARC_BUILD_CONFIG="$desired_config" \
		"$repo/scripts/build-client.sh" --app-only
fi
[[ -x "$client_executable" ]] || {
	echo "Missing client executable: $client_executable" >&2
	echo "Run 'make client' first, or pass RIARC_CLIENT_EXECUTABLE." >&2
	exit 2
}

output_dir="$(dirname "$output")"
output_name="$(basename "$output")"
mkdir -p "$output_dir"
stamp_file="$output_dir/.${output_name}.riarc-stamp.json"

package_action="$(compute_package_state decide "$stamp_file")"
if [[ "$package_action" == "skip" ]]; then
	echo "Up to date: $display_name $version at $output (dev fast check)"
	exit 0
fi

staging_root="$(mktemp -d "$output_dir/.riarc-package.XXXXXX")"
staging="$staging_root/$output_name"
backup="$staging_root/previous-$output_name"
cleanup() {
	rm -rf "$staging_root"
}
trap cleanup EXIT

effective_app_entitlements=""
effective_helper_jit_entitlements=""
effective_helper_std_entitlements=""
prepare_entitlements "$staging_root"

if [[ "$package_action" == "fast" ]]; then
	clone_bundle "$output" "$staging"
	cp "$client_executable" "$staging/Contents/MacOS/$display_name"
	chmod +x "$staging/Contents/MacOS/$display_name"
	run_codesign "$staging" "$bundle_id" "runtime,restrict,kill,library" "$effective_app_entitlements"
	codesign --verify --strict "$staging"
else
	clone_bundle "$engine" "$staging"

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

	if [[ -n "$provision_profile" ]]; then
		cp "$provision_profile" "$staging/Contents/embedded.provisionprofile"
	else
		rm -f "$staging/Contents/embedded.provisionprofile"
	fi

	rebrand_bundle "$staging"
	sign_bundle_inside_out "$staging"
	notarize_and_assess_release_bundle "$staging" "$staging_root"
fi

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

compute_package_state write "$stamp_file"

echo "Packaged $display_name $version as $output"
echo "  Bundle identifier: $bundle_id"
echo "  Chromium version : $chromium_version"
if [[ -n "$app_bundle_version" ]]; then
	echo "  Bundle version   : $app_bundle_version"
fi
if [[ -n "$update_feed_url" ]]; then
	echo "  Update feed URL  : $update_feed_url"
fi
echo "  Data directory   : ~/Library/Application Support/$product_dir_name"
echo "  Executable       : $output/Contents/MacOS/$display_name"
echo "  Package path     : $package_action"
echo "  Sign mode        : $sign_mode"
echo "  Code signature   : $sign_identity_label"
if [[ -n "$provision_profile" ]]; then
	echo "  Provisioning     : $provision_profile"
fi
if ((notarize)); then
	echo "  Notarization     : accepted, stapled, and spctl-verified ($notary_profile)"
elif ((verify_spctl)); then
	echo "  Gatekeeper       : spctl-verified"
fi
