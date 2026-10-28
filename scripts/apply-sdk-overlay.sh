#!/usr/bin/env bash
# Copy only the SDK source-owned path into an external Chromium source tree.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
source="${1:-${RIARC_CHROMIUM_SRC:-}}"
version="${2:-}"
[[ -n "$source" ]] || { echo "Usage: scripts/apply-sdk-overlay.sh /external/chromium/src" >&2; exit 2; }
source="$(cd "$source" && pwd)"
if [[ -n "$version" ]]; then
  python3 "$repo/scripts/verify-source.py" "$source" --version "$version"
else
  python3 "$repo/scripts/verify-source.py" "$source"
fi
target="$source/riarc/sdk"
mkdir -p "$target"
rsync -rlp --delete --checksum "$repo/sdk/" "$target/"
echo "Applied the Riarc SDK source overlay to $target"
