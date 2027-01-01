#!/usr/bin/env bash
# Package a built Chromium.app into a stripped, deterministic prebuilt SDK archive
# with SHA-256 checksum and versioned manifest JSON.
#
# Never mutates the source engine build directory.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="${RIARC_CHROMIUM_APP:-}"
output_dir="${RIARC_SDK_OUTPUT_DIR:-$repo/build/sdk-dist}"
format="${RIARC_SDK_FORMAT:-tar.zst}"
compression_level="${RIARC_SDK_COMPRESSION_LEVEL:-}"
default_url_template='https://github.com/alikia2x/riarc/releases/download/{releaseTag}/{filename}'
url_template="${RIARC_SDK_URL_TEMPLATE:-$default_url_template}"
explicit_url="${RIARC_SDK_URL:-}"
sign_identity="${RIARC_SDK_CODESIGN_IDENTITY:--}"
keychain="${RIARC_CODESIGN_KEYCHAIN:-}"
min_macos="${RIARC_MACOS_DEPLOYMENT_TARGET:-14.0}"
chromium_src="${RIARC_CHROMIUM_SRC:-}"
chromium_version=""
strip_symbols=1
write_config=0
dry_run=0

usage() {
	cat <<'EOF'
Usage: scripts/package-sdk.sh [options]

Package a built Chromium.app into a distributable prebuilt developer SDK archive
without mutating the source engine build.

Options:
  --engine PATH             Source Chromium.app (default: RIARC_CHROMIUM_APP or
                            engine/current/src/out/Riarc/Chromium.app)
  --output-dir DIR          Output directory for archive, .sha256, and
                            sdk-manifest.json (default: build/sdk-dist)
  --version VERSION         Expected Chromium version (default: config/chromium-versions.json)
  --format tar.zst|tar.gz   Archive compression format (default: tar.zst)
  --compression-level N     Optional zstd (1-19) or gzip (1-9) compression level
  --url-template TEMPLATE   Release URL template with {releaseTag}, {filename},
                            {chromiumVersion}, {targetArch}, {sdkShortId}
  --url URL                 Explicit https:// download URL written to the manifest
  --sign-identity IDENTITY  Codesign identity for staged Chromium.app (default: "-"
                            for ad-hoc; pass a "Developer ID Application:" identity
                            for signed SDK archives)
  --keychain PATH           Optional keychain path for codesign
  --min-macos VERSION       Client deployment target recorded in manifest (default: 14.0)
  --chromium-src PATH       Chromium src/ root for bundling BSD-3-Clause/LGPL notices
  --no-strip                Skip symbol and N_OSO stripping (keeps unstripped build)
  --write-config            Update config/sdk-manifest.json (ignored under --dry-run)
  --dry-run                 Run staging, stripping, verification, archiving, and
                            manifest generation in a temp directory without writing
                            to --output-dir or config/sdk-manifest.json
  -h, --help                Show this help text

Environment variables:
  RIARC_CHROMIUM_APP          Default source Chromium.app path
  RIARC_SDK_OUTPUT_DIR        Default output directory
  RIARC_SDK_FORMAT            Default archive format (tar.zst or tar.gz)
  RIARC_SDK_COMPRESSION_LEVEL Default compression level
  RIARC_SDK_URL_TEMPLATE      Default URL template
  RIARC_SDK_URL               Default explicit download URL
  RIARC_SDK_CODESIGN_IDENTITY Default codesign identity (default: "-")
  RIARC_CODESIGN_KEYCHAIN     Optional codesign keychain path
  RIARC_CHROMIUM_SRC          Optional Chromium src/ directory for license notices
  SOURCE_DATE_EPOCH           Unix timestamp normalized into tar entries

Notes:
  - Developer SDK archives require is_official_build = false in config/args.gn so
    --riarc-client remains compiled in for make smoke.
  - Because Chromium patches use "RiArc Safe Storage" for Keychain encryption,
    repackaging with ad-hoc signatures changes the CDHash each build and may
    trigger repeated macOS Keychain prompts. Contributors should configure a
    local Apple Development certificate in config/local.env (see
    config/local.env.example).
EOF
}

while (($#)); do
	case "$1" in
		--engine) engine="${2:?--engine requires a path}"; shift 2 ;;
		--output-dir) output_dir="${2:?--output-dir requires a directory}"; shift 2 ;;
		--version) chromium_version="${2:?--version requires a version}"; shift 2 ;;
		--format) format="${2:?--format requires tar.zst or tar.gz}"; shift 2 ;;
		--compression-level) compression_level="${2:?--compression-level requires an integer}"; shift 2 ;;
		--url-template) url_template="${2:?--url-template requires a value}"; shift 2 ;;
		--url) explicit_url="${2:?--url requires a URL}"; shift 2 ;;
		--sign-identity) sign_identity="${2:?--sign-identity requires an identity}"; shift 2 ;;
		--keychain) keychain="${2:?--keychain requires a path}"; shift 2 ;;
		--min-macos) min_macos="${2:?--min-macos requires a version}"; shift 2 ;;
		--chromium-src) chromium_src="${2:?--chromium-src requires a path}"; shift 2 ;;
		--no-strip) strip_symbols=0; shift ;;
		--write-config) write_config=1; shift ;;
		--dry-run) dry_run=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

[[ "$(uname -s)" == Darwin ]] || { echo "SDK packaging is macOS only." >&2; exit 2; }

case "$format" in
	tar.zst|tar.gz) ;;
	*) echo "Unsupported format: $format (expected tar.zst or tar.gz)" >&2; exit 2 ;;
esac

if [[ -n "$compression_level" ]] && [[ ! "$compression_level" =~ ^[1-9][0-9]*$ ]]; then
	echo "--compression-level must be a positive integer (got: $compression_level)" >&2
	exit 2
fi

if [[ -n "$explicit_url" && "$explicit_url" != https://* && "$explicit_url" != file://* ]]; then
	echo "--url must use https:// or file:// (got: $explicit_url)" >&2
	exit 2
fi

if [[ -n "$keychain" ]]; then
	keychain="${keychain/#\~/$HOME}"
	[[ -f "$keychain" ]] || { echo "Codesign keychain not found: $keychain" >&2; exit 2; }
fi

if [[ -z "$engine" ]]; then
	engine="$repo/engine/current/src/out/Riarc/Chromium.app"
fi
[[ -d "$engine" ]] || {
	echo "Source Chromium.app not found: $engine" >&2
	echo "Build the engine with 'make sdk' or pass --engine /path/to/Chromium.app." >&2
	exit 2
}
engine="$(cd "$engine" && pwd)"

if [[ -z "$chromium_version" ]]; then
	chromium_version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["default"])' "$repo/config/chromium-versions.json")"
fi

if [[ "$format" == "tar.zst" ]]; then
	command -v zstd >/dev/null 2>&1 || {
		echo "zstd not found in PATH. Install it with 'brew install zstd' or pass --format tar.gz." >&2
		exit 2
	}
fi

for tool in python3 ditto codesign otool nm strip; do
	command -v "$tool" >/dev/null 2>&1 || {
		echo "Required tool not found in PATH: $tool" >&2
		exit 2
	}
done

# Validate config/args.gn keeps is_official_build = false and compute metadata before copying.
sdk_digest_args=(digest --version "$chromium_version" --min-macos "$min_macos" --format "$format")
archive_filename="$(python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" "${sdk_digest_args[@]}" --filename)"
sdk_short_id="$(python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" "${sdk_digest_args[@]}" --short)"
release_tag="$(python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" "${sdk_digest_args[@]}" --release-tag)"

# Reject is_official_build = true loudly before staging 600 MiB of binaries.
python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" generate \
	--version "$chromium_version" \
	--min-macos "$min_macos" \
	--format "$format" \
	--url-template "$url_template" \
	>/dev/null

source_info="$engine/Contents/Info.plist"
[[ -f "$source_info" ]] || { echo "Missing Info.plist: $source_info" >&2; exit 2; }
bundle_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$source_info")"
if [[ "$bundle_version" != "$chromium_version" ]]; then
	echo "Engine version mismatch: $engine has $bundle_version, expected $chromium_version." >&2
	exit 2
fi
engine_min_macos="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$source_info" 2>/dev/null || true)"
source_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$source_info")"
[[ -x "$engine/Contents/MacOS/$source_executable" ]] || {
	echo "Missing executable inside engine bundle: $engine/Contents/MacOS/$source_executable" >&2
	exit 2
}

staging_root="$(mktemp -d "${TMPDIR:-/tmp}/riarc-sdk-package.XXXXXX")"
cleanup() {
	rm -rf "$staging_root"
}
trap cleanup EXIT

staged_app="$staging_root/Chromium.app"
echo "==> Cloning Chromium.app into staging directory (source remains untouched)..."
if ! ditto --clone "$engine" "$staged_app" 2>/dev/null; then
	rm -rf "$staged_app"
	ditto "$engine" "$staged_app"
fi

fw_root="$staged_app/Contents/Frameworks/Chromium Framework.framework"
fw_current="$fw_root/Versions/Current"
fw_bin="$fw_current/Chromium Framework"
[[ -f "$fw_bin" ]] || { echo "Missing Chromium Framework binary: $fw_bin" >&2; exit 2; }

verify_exported_symbol() {
	local binary="$1"
	local symbol="$2"
	if ! nm -gU "$binary" 2>/dev/null | grep -Eq "[[:space:]]${symbol}$"; then
		echo "Required exported symbol ${symbol} missing from ${binary}" >&2
		exit 1
	fi
}

count_oso_entries() {
	local binary="$1"
	local count
	count="$(nm -a "$binary" 2>/dev/null | grep -c ' OSO ' || true)"
	printf '%s' "${count:-0}"
}

verify_exported_symbol "$fw_bin" "_ri_engine_run"

signing_label="ad-hoc"
codesign_identity_json=""
if [[ "$sign_identity" != "-" ]]; then
	signing_label="signed"
	codesign_identity_json="$sign_identity"
fi

strip_mode="none"
oso_before=0
oso_after=0
if ((strip_symbols)); then
	strip_mode="local-and-debug"
	echo "==> Stripping local and debug symbols (including N_OSO paths)..."
	macho_list=()
	while IFS= read -r bin_path; do
		[[ -n "$bin_path" ]] && macho_list+=("$bin_path")
	done < <(python3 "$repo/scripts/sdk_manifest.py" list-macho --app "$staged_app")

	((${#macho_list[@]} > 0)) || { echo "No Mach-O binaries found inside $staged_app" >&2; exit 1; }
	for bin_path in "${macho_list[@]}"; do
		before_count="$(count_oso_entries "$bin_path")"
		oso_before=$((oso_before + before_count))
		# -S removes debug symbols (including N_OSO source object paths);
		# -x removes non-global local symbols while preserving exported ABI symbols.
		strip -x -S "$bin_path"
		after_count="$(count_oso_entries "$bin_path")"
		oso_after=$((oso_after + after_count))
		if ((after_count != 0)); then
			echo "Error: $after_count N_OSO entries remain in $bin_path after stripping." >&2
			exit 1
		fi
	done
	verify_exported_symbol "$fw_bin" "_ri_engine_run"
	echo "    Stripped ${#macho_list[@]} Mach-O file(s); N_OSO entries: ${oso_before} -> ${oso_after}"
else
	echo "==> Skipping symbol stripping (--no-strip)"
fi

# Bundle attribution notices (RiArc Apache 2.0, Chromium BSD-3-Clause, FFmpeg LGPL v2.1+).
if [[ -z "$chromium_src" ]]; then
	inferred_src="$(cd "$engine/../../.." 2>/dev/null && pwd || true)"
	if [[ -n "$inferred_src" && -f "$inferred_src/LICENSE" && -d "$inferred_src/third_party/ffmpeg" ]]; then
		chromium_src="$inferred_src"
	elif [[ -d "$repo/engine/current/src" ]]; then
		chromium_src="$repo/engine/current/src"
	fi
fi
notices_dir="$staged_app/Contents/Resources/THIRD_PARTY_LICENSES"
bundled_notices=0
missing_notices=()
mkdir -p "$notices_dir"
if [[ -f "$repo/LICENSE" ]]; then
	cp "$repo/LICENSE" "$notices_dir/RIARC-LICENSE"
	bundled_notices=$((bundled_notices + 1))
else
	missing_notices+=("RIARC-LICENSE")
fi
if [[ -n "$chromium_src" && -f "$chromium_src/LICENSE" ]]; then
	cp "$chromium_src/LICENSE" "$notices_dir/CHROMIUM-LICENSE"
	bundled_notices=$((bundled_notices + 1))
else
	missing_notices+=("CHROMIUM-LICENSE")
fi
if [[ -n "$chromium_src" && -f "$chromium_src/third_party/ffmpeg/COPYING.LGPLv2.1" ]]; then
	cp "$chromium_src/third_party/ffmpeg/COPYING.LGPLv2.1" "$notices_dir/FFMPEG-COPYING.LGPLv2.1"
	bundled_notices=$((bundled_notices + 1))
else
	missing_notices+=("FFMPEG-COPYING.LGPLv2.1")
fi
if ((${#missing_notices[@]} > 0)); then
	echo "warning: missing third-party license notice(s): ${missing_notices[*]}" >&2
	echo "         Pass --chromium-src /path/to/chromium/src when redistributing SDK binaries." >&2
else
	echo "==> Bundled $bundled_notices license notice file(s) into Contents/Resources/THIRD_PARTY_LICENSES/"
fi
if ! grep -Eq '^[[:space:]]*generate_about_credits[[:space:]]*=[[:space:]]*true([[:space:]]|#|$)' "$repo/config/args.gn"; then
	echo "warning: config/args.gn does not set generate_about_credits = true; chrome://credits may contain a placeholder stub." >&2
fi

echo "==> Checking runtime link paths..."
python3 "$repo/scripts/sdk_manifest.py" check-links --app "$staged_app"

run_codesign() {
	local target="$1"
	local cmd=(codesign --force --sign "$sign_identity")
	if [[ -n "$keychain" ]]; then
		cmd+=(--keychain "$keychain")
	fi
	if [[ "$sign_identity" != "-" ]]; then
		cmd+=(--timestamp)
	fi
	cmd+=("$target")
	"${cmd[@]}"
}

echo "==> Re-signing staged Chromium.app inside-out (${signing_label})..."
if [[ -d "$fw_current/Libraries" ]]; then
	while IFS= read -r dylib; do
		run_codesign "$dylib"
	done < <(find "$fw_current/Libraries" -maxdepth 1 -type f -name '*.dylib' | sort)
fi
if [[ -d "$fw_current/Helpers" ]]; then
	while IFS= read -r helper_bin; do
		run_codesign "$helper_bin"
	done < <(find "$fw_current/Helpers" -maxdepth 1 -type f -perm +111 | sort)
	while IFS= read -r helper_app; do
		run_codesign "$helper_app"
	done < <(find "$fw_current/Helpers" -maxdepth 1 -type d -name '*.app' | sort)
fi
run_codesign "$fw_root"
run_codesign "$staged_app"
codesign --verify --deep --strict "$staged_app"

dest_dir="$output_dir"
if ((dry_run)); then
	dest_dir="$staging_root/out"
	echo "==> [dry-run] Writing archive and manifest into temporary directory (no repo changes)"
fi
mkdir -p "$dest_dir"

archive_path="$dest_dir/$archive_filename"
echo "==> Creating deterministic archive ($format): $archive_filename"
archive_args=(archive --source "$staged_app" --output "$archive_path" --format "$format")
if [[ -n "$compression_level" ]]; then
	archive_args+=(--compression-level "$compression_level")
fi
archive_meta="$(python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" "${archive_args[@]}")"
read -r archive_sha256 archive_size uncompressed_size < <(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d["sha256"], d["sizeBytes"], d["uncompressedSizeBytes"])' "$archive_meta")

printf '%s  %s\n' "$archive_sha256" "$archive_filename" > "$dest_dir/${archive_filename}.sha256"

manifest_path="$dest_dir/sdk-manifest.json"
gen_args=(
	generate
	--version "$chromium_version"
	--min-macos "$min_macos"
	--format "$format"
	--url-template "$url_template"
	--sha256 "$archive_sha256"
	--size-bytes "$archive_size"
	--uncompressed-size-bytes "$uncompressed_size"
	--strip-mode "$strip_mode"
	--signing "$signing_label"
	--output "$manifest_path"
)
if [[ -n "$engine_min_macos" ]]; then
	gen_args+=(--engine-min-macos "$engine_min_macos")
fi
if [[ -n "$explicit_url" ]]; then
	gen_args+=(--url "$explicit_url")
fi
if [[ -n "$codesign_identity_json" ]]; then
	gen_args+=(--codesign-identity "$codesign_identity_json")
fi
if ((strip_symbols == 0)); then
	gen_args+=(--not-stripped)
fi
if ((write_config && dry_run == 0)); then
	gen_args+=(--write-config)
fi
python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" "${gen_args[@]}"

echo ""
if ((dry_run)); then
	echo "[dry-run] SDK package verification succeeded."
else
	echo "Packaged RiArc Chromium SDK:"
	echo "  Archive      : $archive_path"
	echo "  Checksum     : $dest_dir/${archive_filename}.sha256"
	echo "  Manifest     : $manifest_path"
	if ((write_config)); then
		echo "  Config       : $repo/config/sdk-manifest.json (updated)"
	fi
fi
echo "  Release tag  : $release_tag"
echo "  SDK ID       : $sdk_short_id"
echo "  SHA-256      : $archive_sha256"
echo "  Archive size : $archive_size bytes"
echo "  Uncompressed : $uncompressed_size bytes"
echo "  Signing      : $signing_label"
if ((dry_run)); then
	echo "  Manifest JSON:"
	cat "$manifest_path"
fi
echo ""
echo "Note: Keychain encryption uses service \"RiArc Safe Storage\"."
echo "      Ad-hoc repackaging changes CDHash on every build; configure an Apple"
echo "      Development certificate in config/local.env to avoid repeated prompts."
