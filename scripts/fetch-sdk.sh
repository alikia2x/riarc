#!/usr/bin/env bash
# Download, verify, strip quarantine, and atomically install the prebuilt
# RiArc Chromium.app SDK bundle into build/Chromium.app.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
manifest="${RIARC_SDK_MANIFEST:-$repo/config/sdk-manifest.json}"
url_override="${RIARC_SDK_URL:-}"
url_template_override="${RIARC_SDK_URL_TEMPLATE:-}"
local_archive=""
cache_dir="${RIARC_SDK_CACHE_DIR:-$HOME/Library/Caches/RiArc/sdk}"
output="${RIARC_SDK_INSTALL_PATH:-$repo/build/Chromium.app}"
retries="${RIARC_SDK_RETRIES:-3}"
retry_delay="${RIARC_SDK_RETRY_DELAY:-2}"
auth_token_env="${RIARC_SDK_AUTH_TOKEN_ENV:-}"
force=0
verify_only=0
offline=0
skip_compat_check=0
allow_insecure_http=0

usage() {
	cat <<'EOF'
Usage: scripts/fetch-sdk.sh [options]

Download, verify SHA-256, strip macOS quarantine attributes, and atomically
install the prebuilt Chromium.app SDK into build/Chromium.app.

Options:
  --manifest PATH         SDK manifest JSON (default: config/sdk-manifest.json)
  --url URL               Override download URL (https:// or file://)
  --url-template TEMPLATE Override URL template when manifest has no explicit URL
  --archive PATH          Install directly from a local archive file (offline)
  --cache-dir DIR         Download cache directory (default: ~/Library/Caches/RiArc/sdk)
  --output PATH           Install destination (default: build/Chromium.app)
  --force                 Re-download/reinstall even if already up to date
  --verify-only           Verify installed bundle and manifest without downloading
  --offline               Never access the network; fail if not installed or cached
  --skip-compat-check     Skip checking manifest digests against current repo sources
  --allow-insecure-http   Allow plain http:// download URLs (not recommended)
  --retries N             Download retry count (default: 3)
  --retry-delay SECONDS   Delay between retries in seconds (default: 2)
  --auth-token-env NAME   Read Bearer token from env var NAME for GitHub downloads
  -h, --help              Show this help text

Environment variables:
  RIARC_SDK_MANIFEST        Default manifest path
  RIARC_SDK_URL             Default download URL override
  RIARC_SDK_URL_TEMPLATE    Default URL template override
  RIARC_SDK_CACHE_DIR       Default cache directory
  RIARC_SDK_INSTALL_PATH    Default install destination (build/Chromium.app)
  RIARC_SDK_RETRIES         Default download retry count
  RIARC_SDK_RETRY_DELAY     Default retry delay in seconds
  RIARC_SDK_AUTH_TOKEN_ENV  Env var name containing an optional Bearer token
EOF
}

while (($#)); do
	case "$1" in
		--manifest) manifest="${2:?--manifest requires a path}"; shift 2 ;;
		--url) url_override="${2:?--url requires a URL}"; shift 2 ;;
		--url-template) url_template_override="${2:?--url-template requires a template}"; shift 2 ;;
		--archive) local_archive="${2:?--archive requires a path}"; shift 2 ;;
		--cache-dir) cache_dir="${2:?--cache-dir requires a directory}"; shift 2 ;;
		--output) output="${2:?--output requires a path}"; shift 2 ;;
		--force) force=1; shift ;;
		--verify-only) verify_only=1; shift ;;
		--offline) offline=1; shift ;;
		--skip-compat-check) skip_compat_check=1; shift ;;
		--allow-insecure-http) allow_insecure_http=1; shift ;;
		--retries) retries="${2:?--retries requires a non-negative integer}"; shift 2 ;;
		--retry-delay) retry_delay="${2:?--retry-delay requires a non-negative integer}"; shift 2 ;;
		--auth-token-env) auth_token_env="${2:?--auth-token-env requires a variable name}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

while [[ "$output" == */ && "$output" != "/" ]]; do
	output="${output%/}"
done

[[ "$retries" =~ ^[0-9]+$ ]] || { echo "--retries must be a non-negative integer" >&2; exit 2; }
[[ "$retry_delay" =~ ^[0-9]+$ ]] || { echo "--retry-delay must be a non-negative integer" >&2; exit 2; }

if [[ "$(uname -s)" != Darwin ]]; then
	echo "Prebuilt RiArc Chromium SDK is macOS only." >&2
	exit 2
fi

if [[ ! -f "$manifest" ]]; then
	echo "SDK manifest not found: $manifest" >&2
	exit 1
fi

manifest_meta="$(python3 - "$manifest" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
if data.get("schemaVersion") != 1:
    sys.stderr.write(f"Unsupported SDK manifest schemaVersion: {data.get('schemaVersion')!r}\n")
    sys.exit(1)
archive = data.get("archive") or {}
fields = [
    str(data.get("chromiumVersion") or ""),
    str(data.get("targetArch") or ""),
    str(data.get("sdkDigest") or ""),
    str(data.get("sdkShortId") or ""),
    str(archive.get("format") or ""),
    str(archive.get("filename") or ""),
    str(archive.get("sha256") or ""),
    str(archive.get("sizeBytes") or ""),
]
print("\t".join(fields))
PY
)"
IFS=$'\t' read -r expected_version expected_arch expected_digest expected_short_id archive_format archive_filename expected_sha256 expected_size <<<"$manifest_meta"

host_arch="$(uname -m)"
if [[ -n "$expected_arch" && "$host_arch" != "$expected_arch" ]]; then
	echo "Architecture mismatch: host is $host_arch, SDK manifest targets $expected_arch." >&2
	exit 2
fi

if ((skip_compat_check == 0)); then
	python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" verify --manifest "$manifest" --quiet
fi

if ((verify_only)); then
	python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" verify-installed \
		--app "$output" \
		--manifest "$manifest" \
		--require-sidecar
	codesign --verify --deep --strict "$output"
	echo "Verified code signature: $output"
	exit 0
fi

# Check whether the installed bundle already matches the manifest exactly.
if ((force == 0)) && [[ -d "$output" ]]; then
	if python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" verify-installed \
		--app "$output" \
		--manifest "$manifest" \
		--require-sidecar \
		--quiet >/dev/null 2>&1; then
		echo "Up to date: Chromium SDK $expected_version ($expected_short_id) at $output"
		exit 0
	fi
fi

# Require a valid published SHA-256 before installing any archive.
if [[ ! "$expected_sha256" =~ ^[0-9a-fA-F]{64}$ ]]; then
	echo "Error: SDK manifest does not contain a published archive SHA-256 ($manifest)." >&2
	echo "Publish an SDK archive with 'make package-sdk' (or './scripts/package-sdk.sh --write-config')," >&2
	echo "or build Chromium locally with 'make sdk'." >&2
	exit 1
fi
expected_sha256="$(printf '%s' "$expected_sha256" | tr '[:upper:]' '[:lower:]')"

if [[ "$archive_format" == "tar.zst" ]]; then
	command -v zstd >/dev/null 2>&1 || {
		echo "zstd is required to extract $archive_filename. Install it with 'brew install zstd'." >&2
		exit 2
	}
fi

sha256_file() {
	shasum -a 256 "$1" | awk '{print tolower($1)}'
}

verify_archive_file() {
	local path="$1"
	local actual
	actual="$(sha256_file "$path")"
	if [[ "$actual" != "$expected_sha256" ]]; then
		echo "Error: SHA-256 verification failed for $path" >&2
		echo "  expected: $expected_sha256" >&2
		echo "  actual  : $actual" >&2
		return 1
	fi
	return 0
}

archive_to_install=""
if [[ -n "$local_archive" ]]; then
	[[ -f "$local_archive" ]] || { echo "Local archive not found: $local_archive" >&2; exit 2; }
	verify_archive_file "$local_archive" || exit 1
	archive_to_install="$local_archive"
	echo "==> Using verified local archive: $archive_to_install"
else
	mkdir -p "$cache_dir"
	cached_archive="$cache_dir/$archive_filename"
	if ((force == 0)) && [[ -f "$cached_archive" ]]; then
		if verify_archive_file "$cached_archive" 2>/dev/null; then
			archive_to_install="$cached_archive"
			echo "==> Using verified cached archive: $archive_to_install"
		else
			echo "warning: cached archive failed SHA-256 check; discarding $cached_archive" >&2
			rm -f "$cached_archive"
		fi
	fi

	if [[ -z "$archive_to_install" ]]; then
		if ((offline)); then
			echo "Error: SDK archive not cached at $cached_archive and --offline was specified." >&2
			echo "Provide --archive /path/to/$archive_filename or remove --offline to download." >&2
			exit 1
		fi

		if [[ -n "$url_override" ]]; then
			download_url="$url_override"
		elif [[ -n "$url_template_override" ]]; then
			download_url="$(python3 "$repo/scripts/sdk_manifest.py" expand-url --manifest "$manifest" --url-template "$url_template_override")"
		else
			download_url="$(python3 "$repo/scripts/sdk_manifest.py" expand-url --manifest "$manifest")"
		fi

		if [[ "$download_url" == http://* && "$allow_insecure_http" == "0" ]]; then
			echo "Error: refusing insecure http:// SDK URL: $download_url" >&2
			echo "Use https:// (or pass --allow-insecure-http only for trusted local testing)." >&2
			exit 2
		fi

		part_file="${cached_archive}.part"
		if [[ "$download_url" == file://* ]]; then
			src_file="$(python3 -c 'import sys; from urllib.parse import unquote, urlparse; print(unquote(urlparse(sys.argv[1]).path))' "$download_url")"
			[[ -f "$src_file" ]] || { echo "Error: file:// SDK archive not found: $src_file" >&2; exit 1; }
			echo "==> Copying SDK archive from $download_url..."
			cp "$src_file" "$part_file"
		else
			command -v curl >/dev/null 2>&1 || { echo "curl not found in PATH." >&2; exit 2; }
			echo "==> Downloading Chromium SDK $expected_version ($expected_short_id)..."
			echo "    URL  : $download_url"
			echo "    Dest : $cached_archive"

			curl_cmd=(
				curl
				--fail
				--location
				--show-error
				--retry "$retries"
				--retry-delay "$retry_delay"
				--retry-all-errors
				--continue-at -
				--output "$part_file"
			)
			if [[ -n "$auth_token_env" ]]; then
				token_val="${!auth_token_env:-}"
				if [[ -n "$token_val" ]]; then
					curl_cmd+=(--header "Authorization: Bearer $token_val")
				fi
			fi
			curl_cmd+=("$download_url")

			if ! "${curl_cmd[@]}"; then
				# A stale partial file larger than or equal to the remote file triggers
				# HTTP 416; retry once cleanly from byte 0.
				if [[ -f "$part_file" ]]; then
					echo "warning: resumable download failed; retrying cleanly from byte 0..." >&2
					rm -f "$part_file"
					"${curl_cmd[@]}" || {
						rm -f "$part_file"
						echo "Error: failed to download SDK archive from $download_url" >&2
						exit 1
					}
				else
					echo "Error: failed to download SDK archive from $download_url" >&2
					exit 1
				fi
			fi
		fi

		if ! verify_archive_file "$part_file"; then
			rm -f "$part_file" "$cached_archive"
			exit 1
		fi
		mv -f "$part_file" "$cached_archive"
		archive_to_install="$cached_archive"
	fi
fi

output_dir="$(dirname "$output")"
output_name="$(basename "$output")"
mkdir -p "$output_dir"
staging_root="$(mktemp -d "$output_dir/.riarc-sdk-install.XXXXXX")"
backup="$staging_root/previous-$output_name"
cleanup() {
	rm -rf "$staging_root"
}
trap cleanup EXIT

echo "==> Extracting SDK archive into staging directory..."
python3 "$repo/scripts/sdk_manifest.py" extract \
	--archive "$archive_to_install" \
	--dest "$staging_root/unpacked" \
	--format "$archive_format"

staged_app="$staging_root/unpacked/Chromium.app"
if [[ ! -d "$staged_app" ]]; then
	echo "Error: archive did not contain Chromium.app at root ($archive_to_install)." >&2
	exit 1
fi

# Remove macOS quarantine attributes before signature verification and installation.
if command -v xattr >/dev/null 2>&1; then
	xattr -dr com.apple.quarantine "$staged_app" 2>/dev/null || true
fi

staged_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$staged_app/Contents/Info.plist")"
if [[ "$staged_version" != "$expected_version" ]]; then
	echo "Error: extracted Chromium.app version $staged_version does not match manifest $expected_version." >&2
	exit 1
fi
[[ -f "$staged_app/Contents/Frameworks/Chromium Framework.framework/Versions/Current/Chromium Framework" ]] || {
	echo "Error: extracted Chromium.app is missing Chromium Framework binary." >&2
	exit 1
}

echo "==> Verifying code signature..."
codesign --verify --deep --strict "$staged_app"

# Atomically swap into destination, rolling back on failure.
if [[ -e "$output" ]]; then
	mv "$output" "$backup"
	if ! mv "$staged_app" "$output"; then
		mv "$backup" "$output" || true
		echo "Error: failed to move staged Chromium.app into $output" >&2
		exit 1
	fi
else
	mv "$staged_app" "$output"
fi

python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" write-sidecar \
	--manifest "$manifest" \
	--app "$output"

echo "Installed RiArc Chromium SDK $expected_version ($expected_short_id) to $output"
if [[ ! -f "$repo/config/local.env" ]]; then
	echo "Tip: configure an Apple Development certificate in config/local.env (see"
	echo "     config/local.env.example) to avoid repeated Keychain prompts for"
	echo "     \"RiArc Safe Storage\" during local dev repackaging."
fi
