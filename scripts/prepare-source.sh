#!/usr/bin/env bash
# Prepare a verified official Chromium source archive without pretending it is
# a Git checkout. Chromium's archive DEPS declares non_git_source, but current
# gclient runhooks still asks Git for submodule diffs; install the small pinned
# host tools directly and bootstrap GN using Chromium's own archive script.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
source="${RIARC_CHROMIUM_SRC:-$repo/engine/current/src}"
version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["default"])' "$repo/config/chromium-versions.json")"
depot_tools="${DEPOT_TOOLS_DIR:-}"
python_bin="${RIARC_PYTHON_BIN:-$(command -v python3)}"
jobs="${RIARC_BOOTSTRAP_JOBS:-4}"

usage() {
	cat <<'EOF'
Usage: scripts/prepare-source.sh [--source /absolute/chromium/src] [--version VERSION]

Verify a pinned official Chromium source archive, install its exact pinned
macOS-arm64 clang/Rust/Node/TypeScript/esbuild tools, and bootstrap GN from the
archive. This avoids Git-only gclient hooks for Chromium's non-git source tar.
The default source is engine/current/src. Generated files and installed tools
remain in the selected engine workspace; downloads use its adjacent cache.
Set DEPOT_TOOLS_DIR and optionally RIARC_PYTHON_BIN to use external tools.
EOF
}

while (($#)); do
	case "$1" in
		--source) source="${2:?--source requires a path}"; shift 2 ;;
		--version) version="${2:?--version requires a version}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

[[ -n "$source" ]] || { echo "Set RIARC_CHROMIUM_SRC or pass --source." >&2; exit 2; }
[[ -x "$python_bin" ]] || { echo "Python not executable: $python_bin" >&2; exit 2; }
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "RIARC_BOOTSTRAP_JOBS must be a positive integer" >&2; exit 2; }
source="$(cd "$source" && pwd)"
"$python_bin" "$repo/scripts/verify-source.py" "$source" --version "$version"
if [[ -z "$depot_tools" ]]; then
	if [[ -d "$repo/engine/depot_tools" ]]; then
		depot_tools="$repo/engine/depot_tools"
	else
		depot_tools="$(cd "$source/.." && pwd)/depot_tools"
	fi
fi
[[ -d "$depot_tools" ]] || { echo "depot_tools not found: $depot_tools" >&2; exit 2; }
export DEPOT_TOOLS_DIR="$depot_tools"
export DEPOT_TOOLS_UPDATE=0
export VPYTHON_BYPASS="manually managed python"
export PATH="$(dirname "$python_bin"):$depot_tools:${PATH}"
export NINJA="${RIARC_NINJA_BIN:-$(command -v ninja || true)}"
if [[ -z "$NINJA" ]]; then
	for candidate in /opt/homebrew/opt/ninja/bin/ninja /usr/local/opt/ninja/bin/ninja; do
		if [[ -x "$candidate" ]]; then NINJA="$candidate"; break; fi
	done
fi
[[ -n "$NINJA" ]] || { echo "ninja not found; install the pinned host tools or add ninja to PATH" >&2; exit 2; }

"$python_bin" "$repo/scripts/install-pinned-tools.py" "$source" \
	--version "$version" --depot-tools "$depot_tools"

clang="${source}/third_party/llvm-build/Release+Asserts/bin/clang"
echo "Preparing the Chromium-pinned clang and Mach-O inspection tools"
(cd "$source" && "$python_bin" tools/clang/scripts/update.py)
(cd "$source" && "$python_bin" tools/clang/scripts/update.py --package objdump)
[[ -x "$clang" ]] || { echo "Chromium-pinned clang was not installed: $clang" >&2; exit 1; }

gn_bin="$source/out/Riarc/gn"
if [[ ! -x "$gn_bin" ]]; then
	echo "Bootstrapping GN from the official Chromium source archive"
	(cd "$source" && CC=/usr/bin/clang CXX=/usr/bin/clang++ AR=/usr/bin/ar \
		CXXFLAGS="-Wno-error=unused-variable" \
		"$python_bin" tools/gn/bootstrap/bootstrap.py \
		--output out/Riarc/gn --build-path out/Riarc --jobs "$jobs" \
		--skip-generate-buildfiles)
fi
[[ -x "$gn_bin" ]] || { echo "GN bootstrap did not produce $gn_bin" >&2; exit 1; }
echo "Chromium $version source prepared at $source"
echo "GN binary: $gn_bin"
