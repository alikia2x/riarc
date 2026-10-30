#!/usr/bin/env bash
# Incrementally update an archive-backed Chromium source tree without clobbering
# its GN output, downloaded toolchains, or local work files.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
source="${RIARC_CHROMIUM_SRC:-}"
staging=""
version=""

usage() {
  cat <<'EOF'
Usage: scripts/upgrade-source.sh --source /external/chromium/src --staging /external/new-version/src --version VERSION

Both source trees must be archive-backed, SHA-stamped Chromium pins. The target
tree is updated in place to match the new archive's source files. Its out/
directory, Chromium-downloaded host tools, and local Riarc overlay remain in
place so Ninja can reuse valid outputs. Upstream-deleted files are removed.
Reapply the overlay and exact reviewed Chromium patches after syncing.
EOF
}

while (($#)); do
  case "$1" in
    --source) source="${2:?--source requires a path}"; shift 2 ;;
    --staging) staging="${2:?--staging requires a path}"; shift 2 ;;
    --version) version="${2:?--version requires a version}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -n "$source" && -n "$staging" && -n "$version" ]] || { usage >&2; exit 2; }
source="$(cd "$source" && pwd)"
staging="$(cd "$staging" && pwd)"
[[ "$source" != "$staging" ]] || { echo "Target and staging source must be different paths." >&2; exit 2; }
[[ "$(basename "$source")" == src && "$(basename "$staging")" == src ]] || {
  echo "Both Chromium directories must be named src." >&2; exit 2;
}
python3 "$repo/scripts/verify-source.py" "$staging" --version "$version"
old_version="$(python3 - "$source/chrome/VERSION" <<'PY'
from pathlib import Path
import sys
values = dict(line.split('=', 1) for line in Path(sys.argv[1]).read_text().splitlines() if '=' in line)
print('.'.join(values.get(k, '') for k in ('MAJOR', 'MINOR', 'BUILD', 'PATCH')))
PY
)"
python3 "$repo/scripts/verify-source.py" "$source" --version "$old_version"
[[ "$old_version" != "$version" ]] || { echo "Source already has Chromium $version."; exit 0; }

# Keep generated build state, pinned host-tool installs, and the managed overlay.
# All other paths follow the verified source archive, including upstream
# deletions. Ad-hoc source files in the target are not treated as Chromium input.
rsync -rlp --checksum --delete \
  --exclude '/out/***' \
  --exclude '/.git/***' \
  --exclude '/.riarc-source.json' \
  --exclude '/.riarc-toolchain.json' \
  --exclude '/riarc/***' \
  --exclude '/third_party/cpython3/host/***' \
  --exclude '/third_party/llvm-build/***' \
  --exclude '/third_party/llvm-libclang/***' \
  --exclude '/third_party/rust-toolchain/***' \
  --exclude '/third_party/node/***' \
  --exclude '/third_party/typescript/***' \
  --exclude '/third_party/devtools-frontend/src/third_party/esbuild/***' \
  --exclude '/third_party/devtools-frontend/src/third_party/typescript/***' \
  --exclude '/buildtools/mac/***' \
  --exclude '/buildtools/mac_arm64/***' \
  "$staging/" "$source/"
cp "$staging/.riarc-source.json" "$source/.riarc-source.json"
python3 "$repo/scripts/verify-source.py" "$source" --version "$version"
echo "Updated $source from Chromium $old_version to $version; existing out/ and toolchain outputs were retained."
echo "Reapply the SDK overlay and reviewed Chromium patches, then run scripts/build-sdk.sh to regenerate GN and build."
