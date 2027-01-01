#!/usr/bin/env bash
# Build the RiArc native macOS client and Swift layout tests.
#
# Artifacts:
#   build/RiArc                 executable that owns main() and links Chromium Framework
#   build/libRiarc.dylib        host-loaded client used by the SDK contract harness
#   build/riarc-layout-tests    Swift layout and interaction test runner (--tests)
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo/build"

target_arch="${RIARC_TARGET_ARCH:-$(uname -m)}"
deployment_target="${RIARC_MACOS_DEPLOYMENT_TARGET:-14.0}"
build_config="${RIARC_BUILD_CONFIG:-}"
target_mode="all"
clean_cache=0
jobs="${RIARC_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

usage() {
	cat <<'EOF'
Usage: scripts/build-client.sh [--release | --debug] [--all | --app-only | --dylib-only | --tests]
       [--target all|app|dylib|tests] [--clean] [--jobs N]
       [--deployment-target 14.0] [--arch arm64]

Build the native macOS RiArc client artifacts or Swift layout tests.
Targets macOS 14.0 by default.
  - Debug mode (default): parallel batched incremental Swift compilation into an
    invalidated object cache under build/.swift-cache, sharing compiled objects
    between build/libRiarc.dylib and build/RiArc and skipping dsymutil.
  - Release mode (--release, RIARC_BUILD_CONFIG=release, RIARC_RELEASE=1, or
    RIARC_SIGN_MODE=release): clean non-incremental whole-module-optimization
    build (-O -whole-module-optimization -g) with .dSYM generation.
EOF
}

while (($#)); do
	case "$1" in
		--release) build_config="release"; shift ;;
		--debug) build_config="debug"; shift ;;
		--all) target_mode="all"; shift ;;
		--app-only) target_mode="app"; shift ;;
		--dylib-only) target_mode="dylib"; shift ;;
		--tests) target_mode="tests"; shift ;;
		--target) target_mode="${2:?--target requires all, app, dylib, or tests}"; shift 2 ;;
		--clean) clean_cache=1; shift ;;
		--jobs) jobs="${2:?--jobs requires a positive integer}"; shift 2 ;;
		--deployment-target) deployment_target="${2:?--deployment-target requires a version}"; shift 2 ;;
		--arch) target_arch="${2:?--arch requires an architecture}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
done

case "$target_mode" in
	all|app|dylib|tests) ;;
	*) echo "Unknown target: $target_mode (expected all, app, dylib, or tests)" >&2; exit 2 ;;
esac

[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "--jobs must be a positive integer" >&2; exit 2; }

if [[ -z "$build_config" ]]; then
	if [[ "$target_mode" != "tests" && ( "${RIARC_RELEASE:-0}" == "1" || "${RIARC_SIGN_MODE:-}" == "release" ) ]]; then
		build_config="release"
	else
		build_config="debug"
	fi
fi

case "$build_config" in
	release|debug) ;;
	*)
		echo "Unknown RIARC_BUILD_CONFIG: $build_config (expected 'release' or 'debug')" >&2
		exit 2
		;;
esac

swift_target="${target_arch}-apple-macos${deployment_target}"

framework_dir=""
discovered_app=""
if [[ "$target_mode" == "all" || "$target_mode" == "app" ]]; then
	explicit_engine=0
	if [[ -n "${RIARC_FRAMEWORK_DIR:-}" ]]; then
		framework_dir="$RIARC_FRAMEWORK_DIR"
		explicit_engine=1
	elif [[ -n "${RIARC_ENGINE_OUT:-}" ]]; then
		framework_dir="$RIARC_ENGINE_OUT/Chromium.app/Contents/Frameworks"
		discovered_app="$RIARC_ENGINE_OUT/Chromium.app"
		explicit_engine=1
	elif [[ -n "${RIARC_CHROMIUM_APP:-}" ]]; then
		framework_dir="$RIARC_CHROMIUM_APP/Contents/Frameworks"
		discovered_app="$RIARC_CHROMIUM_APP"
		explicit_engine=1
	else
		for candidate_app in \
			"$repo/engine/current/src/out/Riarc/Chromium.app" \
			"$repo/build/Chromium.app" \
			"$repo/build/Riarc.app"; do
			if [[ -d "$candidate_app/Contents/Frameworks/Chromium Framework.framework" ]]; then
				framework_dir="$candidate_app/Contents/Frameworks"
				discovered_app="$candidate_app"
				break
			fi
		done
		if [[ -z "$framework_dir" ]]; then
			framework_dir="$repo/engine/current/src/out/Riarc/Chromium.app/Contents/Frameworks"
		fi
	fi
	if [[ ! -d "$framework_dir/Chromium Framework.framework" ]]; then
		if [[ "$target_mode" == "app" || "$explicit_engine" == "1" ]]; then
			echo "Chromium Framework not found at $framework_dir" >&2
			echo "Run 'make fetch-sdk' to install the prebuilt SDK into build/Chromium.app," >&2
			echo "'make sdk' to build from source, or set RIARC_CHROMIUM_APP / RIARC_FRAMEWORK_DIR." >&2
			exit 1
		fi
		echo "warning: Chromium Framework not found at $framework_dir (also checked build/Chromium.app and build/Riarc.app); skipping build/RiArc" >&2
		framework_dir=""
		discovered_app=""
	elif [[ -n "$discovered_app" && "${RIARC_SKIP_SDK_COMPAT_CHECK:-0}" != "1" && -f "$repo/scripts/sdk_manifest.py" ]]; then
		trimmed_app="${discovered_app%/}"
		if [[ -f "$(dirname "$trimmed_app")/.$(basename "$trimmed_app").riarc-sdk.json" ]]; then
			python3 "$repo/scripts/sdk_manifest.py" --repo "$repo" verify-installed --app "$trimmed_app" --quiet
		fi
	fi
fi

exec python3 - \
	"$repo" \
	"$swift_target" \
	"$build_config" \
	"$target_mode" \
	"$framework_dir" \
	"$jobs" \
	"$clean_cache" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

repo = Path(sys.argv[1]).resolve()
swift_target = sys.argv[2]
build_config = sys.argv[3]
target_mode = sys.argv[4]
framework_dir = Path(sys.argv[5]) if sys.argv[5] else None
jobs = int(sys.argv[6])
clean_cache = sys.argv[7] == "1"

build_dir = repo / "build"
build_dir.mkdir(parents=True, exist_ok=True)
bridging_header = repo / "sdk/include/riarc.h"
script_path = repo / "scripts/build-client.sh"
sdk_helper_path = repo / "scripts/macos_sdk.py"
sys.path.insert(0, str(repo / "scripts"))
import macos_sdk

try:
    resolved_sdk = macos_sdk.resolve_macos_sdk()
except macos_sdk.MacOSSDKNotFoundError as exc:
    print(f"Error: {exc}", file=sys.stderr)
    sys.exit(1)

tool_env = macos_sdk.build_sdk_env(resolved_sdk)
common_link_flags = [
    "-lsqlite3",
    "-framework", "Security",
    "-framework", "SecurityInterface",
]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def file_stat_sig(path: Path) -> list:
    st = path.stat()
    return [st.st_size, st.st_mtime_ns]


def files_sig(paths: list[Path]) -> list:
    return [[str(p.relative_to(repo)), *file_stat_sig(p)] for p in paths]


def run_cmd(cmd: list[str], cwd: Path | None = None) -> None:
    proc = subprocess.run(cmd, cwd=str(cwd) if cwd is not None else None, env=tool_env)
    if proc.returncode != 0:
        sys.exit(proc.returncode)


def compute_toolchain_fingerprint(module_name: str, compile_flags: list[str]) -> str:
    swift_ver = subprocess.check_output(
        ["xcrun", "swiftc", "--version"],
        text=True,
        stderr=subprocess.STDOUT,
        env=tool_env,
    ).strip()
    payload = {
        "swift_version": swift_ver,
        "sdk_path": str(resolved_sdk.path),
        "sdk_version": resolved_sdk.version,
        "swift_target": swift_target,
        "build_config": build_config,
        "module_name": module_name,
        "compile_flags": compile_flags,
        "bridging_header_sha256": sha256_file(bridging_header),
        "script_sha256": sha256_file(script_path),
        "sdk_helper_sha256": sha256_file(sdk_helper_path),
    }
    return hashlib.sha256(json.dumps(payload, sort_keys=True).encode("utf-8")).hexdigest()


def load_manifest(path: Path) -> dict | None:
    if not path.is_file():
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None


def write_manifest(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(path)


def is_output_current(
    manifest_path: Path,
    output_path: Path,
    expected_inputs: dict,
    require_dsym: bool = False,
) -> bool:
    if clean_cache or not output_path.is_file():
        return False
    if require_dsym and not Path(str(output_path) + ".dSYM").is_dir():
        return False
    manifest = load_manifest(manifest_path)
    if not manifest:
        return False
    if manifest.get("inputs") != expected_inputs:
        return False
    if manifest.get("output_stat") != file_stat_sig(output_path):
        return False
    return True


def prepare_incremental_cache(
    cache_dir: Path,
    cache_key: str,
    sources: list[Path],
) -> tuple[Path, dict[Path, Path]]:
    key_file = cache_dir / ".cache-key"
    existing_key = key_file.read_text(encoding="utf-8").strip() if key_file.is_file() else ""
    if clean_cache or existing_key != cache_key:
        if cache_dir.exists():
            shutil.rmtree(cache_dir)
        cache_dir.mkdir(parents=True, exist_ok=True)
        key_file.write_text(cache_key + "\n", encoding="utf-8")
    else:
        cache_dir.mkdir(parents=True, exist_ok=True)

    ofm: dict[str, dict[str, str]] = {
        "": {
            "swift-dependencies": str(cache_dir / "master.swiftdeps"),
            "dependencies": str(cache_dir / "master.d"),
        }
    }
    expected_files = {
        ".cache-key",
        "output-file-map.json",
        "master.swiftdeps",
        "master.d",
        "master.swiftdeps~",
    }
    obj_map: dict[Path, Path] = {}
    for src in sources:
        rel = src.relative_to(repo).as_posix()
        stem = rel.replace("/", "__")
        if stem.endswith(".swift"):
            stem = stem[:-6]
        obj = cache_dir / f"{stem}.o"
        sdeps = cache_dir / f"{stem}.swiftdeps"
        deps = cache_dir / f"{stem}.d"
        ofm[str(src)] = {
            "object": str(obj),
            "swift-dependencies": str(sdeps),
            "dependencies": str(deps),
        }
        obj_map[src] = obj
        expected_files.update({obj.name, sdeps.name, deps.name, sdeps.name + "~"})

    # Prune orphaned objects/deps from deleted or renamed Swift files.
    for entry in cache_dir.iterdir():
        if entry.name not in expected_files and entry.suffix in (".o", ".swiftdeps", ".d"):
            entry.unlink(missing_ok=True)

    ofm_path = cache_dir / "output-file-map.json"
    ofm_text = json.dumps(ofm, indent=2, sort_keys=True) + "\n"
    if not ofm_path.is_file() or ofm_path.read_text(encoding="utf-8") != ofm_text:
        ofm_path.write_text(ofm_text, encoding="utf-8")
    return ofm_path, obj_map


def remove_stale_dsym(binary_path: Path) -> None:
    dsym = Path(str(binary_path) + ".dSYM")
    if dsym.exists():
        shutil.rmtree(dsym)


if target_mode == "tests":
    client_lib_sources = sorted(
        p for p in (repo / "client/macos").rglob("*.swift")
        if p.is_file() and "App" not in p.relative_to(repo / "client/macos").parts
    )
    test_sources = sorted(p for p in (repo / "tests/macos").rglob("*.swift") if p.is_file())
    all_test_sources = client_lib_sources + test_sources
    module_name = "RiArcLayoutTests"
    compile_flags = (
        ["-O", "-whole-module-optimization", "-num-threads", str(jobs)]
        if build_config == "release"
        else ["-Onone"]
    )
    cache_key = compute_toolchain_fingerprint(module_name, compile_flags)
    test_bin = build_dir / "riarc-layout-tests"
    manifest_path = build_dir / f".swift-cache/tests-{swift_target}-{build_config}.manifest.json"
    inputs = {
        "cache_key": cache_key,
        "sources": files_sig(all_test_sources),
    }
    if is_output_current(manifest_path, test_bin, inputs):
        print(f"Up to date: {test_bin} ({swift_target}, {build_config})")
        sys.exit(0)

    if build_config == "release":
        (build_dir / ".swift-cache").mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="release-tests-", dir=str(build_dir / ".swift-cache")) as work_dir:
            run_cmd([
                "xcrun", "swiftc",
                "-target", swift_target,
                *compile_flags,
                "-parse-as-library",
                "-module-name", module_name,
                "-import-objc-header", str(bridging_header),
                *[str(s) for s in all_test_sources],
                *common_link_flags,
                "-o", str(test_bin),
            ], cwd=Path(work_dir))
    else:
        cache_dir = build_dir / f".swift-cache/tests-{swift_target}-debug"
        ofm_path, obj_map = prepare_incremental_cache(cache_dir, cache_key, all_test_sources)
        run_cmd([
            "xcrun", "swiftc",
            "-target", swift_target,
            *compile_flags,
            "-incremental",
            "-enable-batch-mode",
            "-j", str(jobs),
            "-parse-as-library",
            "-module-name", module_name,
            "-import-objc-header", str(bridging_header),
            "-output-file-map", str(ofm_path),
            "-c",
            *[str(s) for s in all_test_sources],
        ], cwd=cache_dir)
        run_cmd([
            "xcrun", "swiftc",
            "-target", swift_target,
            "-module-name", module_name,
            *[str(obj_map[s]) for s in all_test_sources],
            *common_link_flags,
            "-o", str(test_bin),
        ], cwd=cache_dir)
        remove_stale_dsym(test_bin)

    write_manifest(manifest_path, {
        "inputs": inputs,
        "output_stat": file_stat_sig(test_bin),
    })
    print(f"Built {test_bin} ({swift_target}, {build_config})")
    sys.exit(0)


# Client targets: all, app, dylib
all_sources = sorted(p for p in (repo / "client/macos").rglob("*.swift") if p.is_file())
library_sources = [p for p in all_sources if p.name != "RiArcMain.swift"]

want_dylib = target_mode in ("all", "dylib")
want_app = target_mode in ("all", "app") and framework_dir is not None

dylib_out = build_dir / "libRiarc.dylib"
app_out = build_dir / "RiArc"
config_stamp = build_dir / ".riarc-client-config"
desired_config_stamp = f"{swift_target}:{build_config}"

module_name = "RiArc"
compile_flags = (
    ["-O", "-whole-module-optimization", "-num-threads", str(jobs), "-g"]
    if build_config == "release"
    else ["-Onone", "-g"]
)
cache_key = compute_toolchain_fingerprint(module_name, compile_flags)

dylib_manifest = build_dir / f".swift-cache/dylib-{swift_target}-{build_config}.manifest.json"
app_manifest = build_dir / f".swift-cache/app-{swift_target}-{build_config}.manifest.json"

dylib_inputs = {
    "cache_key": cache_key,
    "sources": files_sig(library_sources),
}

app_inputs = None
if want_app:
    fw_bin = (framework_dir / "Chromium Framework.framework/Chromium Framework").resolve()
    app_inputs = {
        "cache_key": cache_key,
        "sources": files_sig(all_sources),
        "framework_binary": [str(fw_bin), *file_stat_sig(fw_bin)],
        "config_stamp": desired_config_stamp,
    }

require_dsym = build_config == "release"
dylib_current = (not want_dylib) or is_output_current(
    dylib_manifest, dylib_out, dylib_inputs, require_dsym=require_dsym
)
app_current = (not want_app) or (
    is_output_current(app_manifest, app_out, app_inputs, require_dsym=require_dsym)
    and config_stamp.is_file()
    and config_stamp.read_text(encoding="utf-8").strip() == desired_config_stamp
)

if dylib_current and app_current:
    built = []
    if want_dylib:
        built.append(str(dylib_out))
    if want_app:
        built.append(str(app_out))
    print(f"Up to date: {', '.join(built)} ({swift_target}, {build_config})")
    sys.exit(0)

if build_config == "release":
    (build_dir / ".swift-cache").mkdir(parents=True, exist_ok=True)
    if want_dylib and not dylib_current:
        with tempfile.TemporaryDirectory(prefix="release-dylib-", dir=str(build_dir / ".swift-cache")) as work_dir:
            run_cmd([
                "xcrun", "swiftc",
                "-target", swift_target,
                *compile_flags,
                "-emit-library",
                "-module-name", module_name,
                "-import-objc-header", str(bridging_header),
                *[str(s) for s in library_sources],
                *common_link_flags,
                "-o", str(dylib_out),
            ], cwd=Path(work_dir))
        write_manifest(dylib_manifest, {
            "inputs": dylib_inputs,
            "output_stat": file_stat_sig(dylib_out),
        })
        print(f"Built {dylib_out} ({swift_target}, {build_config})")

    if want_app and not app_current:
        with tempfile.TemporaryDirectory(prefix="release-app-", dir=str(build_dir / ".swift-cache")) as work_dir:
            run_cmd([
                "xcrun", "swiftc",
                "-target", swift_target,
                *compile_flags,
                "-parse-as-library",
                "-module-name", module_name,
                "-import-objc-header", str(bridging_header),
                *[str(s) for s in all_sources],
                "-F", str(framework_dir),
                "-framework", "Chromium Framework",
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                *common_link_flags,
                "-o", str(app_out),
            ], cwd=Path(work_dir))
        config_stamp.write_text(desired_config_stamp + "\n", encoding="utf-8")
        write_manifest(app_manifest, {
            "inputs": app_inputs,
            "output_stat": file_stat_sig(app_out),
        })
        print(f"Built {app_out} ({swift_target}, {build_config})")
    sys.exit(0)

# Debug build: compile all client Swift sources once into the shared incremental
# object cache, then link only the requested stale artifacts without dsymutil.
cache_dir = build_dir / f".swift-cache/client-{swift_target}-debug"
ofm_path, obj_map = prepare_incremental_cache(cache_dir, cache_key, all_sources)

run_cmd([
    "xcrun", "swiftc",
    "-target", swift_target,
    *compile_flags,
    "-incremental",
    "-enable-batch-mode",
    "-j", str(jobs),
    "-parse-as-library",
    "-module-name", module_name,
    "-import-objc-header", str(bridging_header),
    "-output-file-map", str(ofm_path),
    "-c",
    *[str(s) for s in all_sources],
], cwd=cache_dir)

if want_dylib and not dylib_current:
    run_cmd([
        "xcrun", "swiftc",
        "-target", swift_target,
        "-module-name", module_name,
        "-emit-library",
        *[str(obj_map[s]) for s in library_sources],
        *common_link_flags,
        "-o", str(dylib_out),
    ], cwd=cache_dir)
    remove_stale_dsym(dylib_out)
    write_manifest(dylib_manifest, {
        "inputs": dylib_inputs,
        "output_stat": file_stat_sig(dylib_out),
    })
    print(f"Built {dylib_out} ({swift_target}, {build_config})")

if want_app and not app_current:
    run_cmd([
        "xcrun", "swiftc",
        "-target", swift_target,
        "-module-name", module_name,
        *[str(obj_map[s]) for s in all_sources],
        "-F", str(framework_dir),
        "-framework", "Chromium Framework",
        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        *common_link_flags,
        "-o", str(app_out),
    ], cwd=cache_dir)
    remove_stale_dsym(app_out)
    config_stamp.write_text(desired_config_stamp + "\n", encoding="utf-8")
    write_manifest(app_manifest, {
        "inputs": app_inputs,
        "output_stat": file_stat_sig(app_out),
    })
    print(f"Built {app_out} ({swift_target}, {build_config})")
PY
