#!/usr/bin/env bash
# Apply the reviewed Chromium host patches for one pinned version.
#
# Patches live in patches/chromium/<version>/ and are plain unified diffs rooted
# at the Chromium src/ directory. They are the only sanctioned way to change
# upstream Chromium sources; text substitution in build scripts is forbidden
# because it silently drifts when upstream formatting changes.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
source="${RIARC_CHROMIUM_SRC:-$repo/engine/current/src}"
version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["default"])' "$repo/config/chromium-versions.json")"
check_only=0

usage() {
	cat <<'EOF'
Usage: scripts/apply-patches.sh [--source /absolute/chromium/src] [--version VERSION] [--check]

Apply the SDK source overlay and the version-pinned Chromium host patches to a
verified source tree. Patches are matched against patches/chromium/<version>/ and
fall back to patches/chromium/<milestone>/ for milestone-wide changes. Each patch
must apply cleanly or already be applied; anything else aborts the run.

--check validates without writing files.
EOF
}

while (($#)); do
	case "$1" in
		--source) source="${2:?--source requires a path}"; shift 2 ;;
		--version) version="${2:?--version requires a version}"; shift 2 ;;
		--check) check_only=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

[[ -n "$source" ]] || { echo "Set RIARC_CHROMIUM_SRC or pass --source." >&2; exit 2; }
source="$(cd "$source" && pwd)"
python3 "$repo/scripts/verify-source.py" "$source" --version "$version"

patch_dir=""
for candidate in "$repo/patches/chromium/$version" "$repo/patches/chromium/${version%%.*}"; do
	if [[ -d "$candidate" ]]; then
		patch_dir="$candidate"
		break
	fi
done
[[ -n "$patch_dir" ]] || {
	echo "No reviewed Chromium patches exist for $version." >&2
	echo "Add patches/chromium/$version/ before building this version." >&2
	exit 2
}

patches=()
while IFS= read -r file; do patches+=("$file"); done < <(find "$patch_dir" -maxdepth 1 -name '*.patch' -type f | sort)
((${#patches[@]} > 0)) || { echo "No patch files in $patch_dir." >&2; exit 2; }

if ((check_only == 0)); then
	"$repo/scripts/apply-sdk-overlay.sh" "$source" "$version"
fi

applied=()
for patch_file in "${patches[@]}"; do
	name="$(basename "$patch_file")"
	if (cd "$source" && patch -p1 -R --dry-run -s -f -i "$patch_file" >/dev/null 2>&1); then
		applied+=("$name")
		continue
	fi
	if ! (cd "$source" && patch -p1 --dry-run -s -f -i "$patch_file" >/dev/null 2>&1); then
		echo "error: $name no longer applies to $version." >&2
		echo "Rebase the patch against the pristine archive and keep the review." >&2
		exit 1
	fi
	if ((check_only == 0)); then
		(cd "$source" && patch -p1 -s -f -i "$patch_file")
	fi
	applied+=("$name")
done

if ((check_only == 0)); then
	python3 - "$source" "$version" "$patch_dir" "${applied[@]}" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

source = Path(sys.argv[1])
version = sys.argv[2]
patch_dir = Path(sys.argv[3])
records = [{"name": name, "sha256": hashlib.sha256((patch_dir / name).read_bytes()).hexdigest()}
           for name in sys.argv[4:]]
(source / ".riarc-patches.json").write_text(
	json.dumps({"version": version, "patches": records}, indent=2) + "\n")
PY
fi

echo "Applied ${#applied[@]} reviewed patch(es) for $version from $patch_dir"
