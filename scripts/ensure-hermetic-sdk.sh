#!/usr/bin/env bash
# Ensure a hermetic snapshot of the macOS SDK and its build metadata exist.
#
# Chromium encodes Xcode and SDK metadata into compiler defines and Info.plist
# entries. Snapshotting both the SDK tree and its metadata prevents host macOS
# or Xcode updates from invalidating incremental engine builds.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
target_dir="${RIARC_HERMETIC_SDK_PATH:-$repo/engine/sdk/MacOSX.sdk}"
force=0

usage() {
	cat <<'EOF'
Usage: scripts/ensure-hermetic-sdk.sh [--target /path/to/MacOSX.sdk] [--force]

Verify or provision a hermetic macOS SDK snapshot and riarc-sdk-metadata.json.
Existing snapshots are reused unless --force is passed or metadata is missing.
EOF
}

while (($#)); do
	case "$1" in
		--target) target_dir="${2:?--target requires a path}"; shift 2 ;;
		--force) force=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

metadata_file="$(dirname "$target_dir")/riarc-sdk-metadata.json"

if ((force == 0)) && [[ ! -L "$target_dir" ]] && \
	[[ -f "$target_dir/System/Library/CoreServices/SystemVersion.plist" ]] && \
	[[ -f "$metadata_file" ]]; then
	echo "$target_dir"
	exit 0
fi

system_sdk="$(xcrun -sdk macosx --show-sdk-path 2>/dev/null || true)"
if [[ -z "$system_sdk" || ! -d "$system_sdk" ]]; then
	dev_dir="$(xcode-select -print-path 2>/dev/null || true)"
	if [[ -n "$dev_dir" && -d "$dev_dir/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" ]]; then
		system_sdk="$dev_dir/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
	fi
fi

[[ -n "$system_sdk" && -d "$system_sdk" ]] || {
	echo "Failed to locate a valid system macOS SDK to snapshot." >&2
	exit 1
}

mkdir -p "$(dirname "$target_dir")"
if [[ -L "$target_dir" ]]; then
	rm -f "$target_dir"
fi
echo "Creating hermetic macOS SDK snapshot at $target_dir from $system_sdk..." >&2
rsync -a --delete "$system_sdk/" "$target_dir/"

python3 - "$target_dir" "$metadata_file" "$system_sdk" <<'PY'
import json
import os
import plistlib
import subprocess
import sys

sdk_dir, metadata_path, source_sdk = sys.argv[1:4]

with open(os.path.join(sdk_dir, "SDKSettings.json"), "r", encoding="utf-8") as f:
    sdk_settings = json.load(f)
with open(os.path.join(sdk_dir, "System/Library/CoreServices/SystemVersion.plist"), "rb") as f:
    sys_plist = plistlib.load(f)

sdk_version = str(sdk_settings["Version"])
sdk_build_version = str(sys_plist["ProductBuildVersion"])

xcode_lines = subprocess.check_output(["xcodebuild", "-version"], text=True).splitlines()
version_verbatim = xcode_lines[0].split()[-1]
parts = (version_verbatim.split(".") + ["0", "0", "0"])[:3]
xcode_version = ("%2s%s%s" % (parts[0], parts[1], parts[2])).replace(" ", "0")
xcode_version_int = int(xcode_version, 10)
xcode_build = xcode_lines[-1].split()[-1]

machine_os_build = subprocess.check_output(["sw_vers", "-buildVersion"], text=True).strip()
sdk_platform_path = subprocess.check_output(
    ["xcrun", "-sdk", "macosx", "--show-sdk-platform-path"], text=True
).strip().rstrip("/")
dev_dir = subprocess.check_output(["xcode-select", "-print-path"], text=True).strip().rstrip("/")
toolchains_path = os.path.join(dev_dir, "Toolchains/XcodeDefault.xctoolchain")
mac_bin_path = os.path.join(toolchains_path, "usr/bin") + "/"

metadata = {
    "schemaVersion": 1,
    "sdkVersion": sdk_version,
    "sdkBuildVersion": sdk_build_version,
    "xcodeVersion": xcode_version,
    "xcodeVersionInt": xcode_version_int,
    "xcodeVersionVerbatim": version_verbatim,
    "xcodeBuild": xcode_build,
    "machineOSBuild": machine_os_build,
    "macBinPath": mac_bin_path,
    "sdkPlatformPath": sdk_platform_path,
    "toolchainsPath": toolchains_path,
    "sourceSdkPath": source_sdk,
}

tmp_path = metadata_path + ".tmp"
with open(tmp_path, "w", encoding="utf-8") as f:
    json.dump(metadata, f, indent=2)
    f.write("\n")
os.replace(tmp_path, metadata_path)
PY

echo "$target_dir"
