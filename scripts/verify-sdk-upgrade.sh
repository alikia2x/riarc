#!/usr/bin/env bash
# Build two real Chromium versions and run the same frozen native client.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
source=""
staging=""
from_version="$(python3 - "$repo/config/chromium-versions.json" <<'PY'
import json
import sys

pins = json.load(open(sys.argv[1]))
for ver, meta in pins["versions"].items():
    if meta.get("role") == "same-milestone-upgrade-base":
        print(ver)
        break
PY
)"
to_version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["default"])' "$repo/config/chromium-versions.json")"
artifacts=""
jobs="${RIARC_BUILD_JOBS:-4}"

usage() {
  cat <<'EOF'
Usage: scripts/verify-sdk-upgrade.sh --source /external/working/src --staging /external/new/src
       [--from VERSION] [--to VERSION] [--artifacts /external/new-result-directory] [--jobs N]

Build the original engine, copy its full app bundle, freeze the native client,
and run first-version smoke. Only after smoke passes, update the working source
from the staged archive, build the new engine, and run both against the same
client and baseline. The working source is updated in place; build outputs are
reused. Logs, raw reports, source pins, and both apps remain in artifacts.
EOF
}
while (($#)); do
  case "$1" in
    --source) source="${2:?--source requires a path}"; shift 2 ;;
    --staging) staging="${2:?--staging requires a path}"; shift 2 ;;
    --from) from_version="${2:?--from requires a version}"; shift 2 ;;
    --to) to_version="${2:?--to requires a version}"; shift 2 ;;
    --artifacts) artifacts="${2:?--artifacts requires a path}"; shift 2 ;;
    --jobs) jobs="${2:?--jobs requires a count}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[[ -n "$source" && -n "$staging" ]] || { usage >&2; exit 2; }
source="$(cd "$source" && pwd)"
staging="$(cd "$staging" && pwd)"
python3 "$repo/scripts/verify-source.py" "$source" --version "$from_version"
python3 "$repo/scripts/verify-source.py" "$staging" --version "$to_version"
[[ "$from_version" != "$to_version" ]] || { echo "Two different versions are required." >&2; exit 2; }
[[ -n "$artifacts" ]] || artifacts="$(dirname "$source")/sdk-upgrade-${from_version}-to-${to_version}"
mkdir -p "$(dirname "$artifacts")"
mkdir "$artifacts"
artifacts="$(cd "$artifacts" && pwd)"
phase="prepare"
trap 'status=$?; if ((status != 0)); then echo "Upgrade verification stopped at $phase (exit $status). Evidence: $artifacts" >&2; fi' EXIT
cp "$repo/config/chromium-versions.json" "$artifacts/"

phase="build-$from_version"
echo "$phase; log: $artifacts/$phase.log"
"$repo/scripts/build-sdk.sh" --source "$source" --version "$from_version" --jobs "$jobs" > "$artifacts/$phase.log" 2>&1
mkdir "$artifacts/$from_version"
cp -cR "$source/out/Riarc/Chromium.app" "$artifacts/$from_version/Chromium.app"
cp "$source/.riarc-source.json" "$artifacts/$from_version/source.json"
cp -R "$repo/sdk/chromium" "$artifacts/$from_version/adapter"
client="$artifacts/libRiarcSample.dylib"
cp "$repo/build/libRiarcSample.dylib" "$client"
original="$artifacts/$from_version/Chromium.app/Contents/MacOS/Chromium"
updated="$artifacts/$to_version/Chromium.app/Contents/MacOS/Chromium"
contract=(python3 "$repo/tests/run_sdk_contract.py" --client "$client"
  --source-root "$repo/sdk/include" --source-root "$repo/sdk/macos"
  --source-root "$repo/samples" --source-root "$repo/tests"
  --client-source-root "$repo/samples/macos")

phase="smoke-$from_version"
echo "$phase; log: $artifacts/$phase.log"
"${contract[@]}" --engine "$from_version=$original" --expected-version "$from_version=$from_version" \
  --output "$artifacts/baseline.json" > "$artifacts/$phase.log" 2>&1

phase="upgrade-source"
echo "$phase; log: $artifacts/$phase.log"
"$repo/scripts/upgrade-source.sh" --source "$source" --staging "$staging" --version "$to_version" > "$artifacts/$phase.log" 2>&1

phase="build-$to_version"
echo "$phase; log: $artifacts/$phase.log"
"$repo/scripts/build-sdk.sh" --source "$source" --version "$to_version" --jobs "$jobs" --engine-only > "$artifacts/$phase.log" 2>&1
mkdir "$artifacts/$to_version"
cp -cR "$source/out/Riarc/Chromium.app" "$artifacts/$to_version/Chromium.app"
cp "$source/.riarc-source.json" "$artifacts/$to_version/source.json"
cp -R "$repo/sdk/chromium" "$artifacts/$to_version/adapter"

phase="acceptance"
echo "$phase; log: $artifacts/$phase.log"
"${contract[@]}" --engine "$from_version=$original" --engine "$to_version=$updated" \
  --expected-version "$from_version=$from_version" --expected-version "$to_version=$to_version" \
  --baseline "$artifacts/baseline.json" --output "$artifacts/acceptance.json" > "$artifacts/$phase.log" 2>&1
echo "Cross-version SDK acceptance passed: $artifacts/acceptance.json"
