#!/usr/bin/env python3
"""Install the official Chromium M155 macOS-arm64 Rust, Node, TS and esbuild tools.

The archive source's DEPS files normally hand these pins to gclient. Chromium's
source archive marks itself non-git, but its current SUBMODULES gclient mode
still asks Git for submodule state. This helper performs only the small, exact
host-tool installs directly; it does not alter source DEPS or invent a Git HEAD.
"""

import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

REPO = Path(__file__).resolve().parents[1]
PINS = json.loads((REPO / "config/chromium-versions.json").read_text())
TOOLS = json.loads((REPO / "config/toolchain.json").read_text())


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def install_node(source, downloads):
    node = TOOLS["officialChromiumResources"]["macArm64"]["node"]
    object_name = node["objectName"]
    archive = downloads / f"node-{object_name}.tar.gz"
    output_dir = source / "third_party/node/mac_arm64"
    executable = output_dir / "node-darwin-arm64/bin/node"
    marker = output_dir / ".riarc-package-sha256"
    if executable.is_file() and marker.is_file() and marker.read_text().strip() == node["sha256"]:
        print(f"Node already installed: {executable}")
        return
    downloads.mkdir(parents=True, exist_ok=True)
    if not archive.is_file() or sha256(archive) != node["sha256"]:
        partial = archive.with_suffix(archive.suffix + ".partial")
        urllib.request.urlretrieve(node["url"], partial)
        if sha256(partial) != node["sha256"] or partial.stat().st_size != node["sizeBytes"]:
            raise RuntimeError("Chromium-pinned Node archive failed its SHA256 or size check")
        partial.replace(archive)
    else:
        if archive.stat().st_size != node["sizeBytes"]:
            raise RuntimeError("Cached Chromium-pinned Node archive has the wrong size")
    if output_dir.exists():
        shutil.rmtree(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive, "r:gz") as tar:
        members = tar.getmembers()
        for member in members:
            name = Path(member.name)
            if name.is_absolute() or ".." in name.parts:
                raise RuntimeError(f"Unsafe member in pinned Node archive: {member.name}")
            if member.issym() or member.islnk():
                target = Path(member.linkname)
                if target.is_absolute() or ".." in target.parts:
                    raise RuntimeError(f"Unsafe link in pinned Node archive: {member.name}")
        tar.extractall(output_dir, members=members)
    if not executable.is_file():
        raise RuntimeError(f"Node archive did not provide expected binary: {executable}")
    marker.write_text(node["sha256"] + "\n")
    print(f"Installed Chromium-pinned Node at {executable}")


def install_rust_libclang(source, downloads):
    """Install Chromium's separate Rust clang bindings/dylib GCS package."""
    package = TOOLS["officialChromiumResources"]["macArm64"]["rustLibclang"]
    output_dir = source / "third_party/llvm-libclang"
    expected_binding = output_dir / "bindings/python/clang/cindex.py"
    marker = output_dir / ".riarc-package-sha256"
    if expected_binding.is_file() and marker.is_file() and marker.read_text().strip() == package["sha256"]:
        print(f"Rust libclang already installed: {expected_binding}")
        return

    archive = downloads / Path(package["objectName"]).name
    downloads.mkdir(parents=True, exist_ok=True)
    if not archive.is_file() or archive.stat().st_size != package["sizeBytes"] or sha256(archive) != package["sha256"]:
        partial = archive.with_suffix(archive.suffix + ".partial")
        urllib.request.urlretrieve(package["url"], partial)
        if partial.stat().st_size != package["sizeBytes"] or sha256(partial) != package["sha256"]:
            partial.unlink(missing_ok=True)
            raise RuntimeError("Chromium-pinned Rust libclang archive failed its SHA256 or size check")
        partial.replace(archive)

    # Stage beside the source tree so the final directory swap is on the same
    # filesystem and a failed extraction leaves a previous install untouched.
    staged = Path(tempfile.mkdtemp(prefix=".riarc-llvm-libclang-", dir=source.parent))
    try:
        with tarfile.open(archive, "r:xz") as tar:
            members = tar.getmembers()
            for member in members:
                name = Path(member.name)
                if name.is_absolute() or ".." in name.parts or member.issym() or member.islnk():
                    raise RuntimeError(f"Unsafe member in pinned Rust libclang archive: {member.name}")
            tar.extractall(staged, members=members)
        if not (staged / "bindings/python/clang/cindex.py").is_file():
            raise RuntimeError("Pinned Rust libclang archive lacks bindings/python/clang/cindex.py")
        (staged / ".riarc-package-sha256").write_text(package["sha256"] + "\n")
        previous = source.parent / ".riarc-llvm-libclang-previous"
        if previous.exists():
            shutil.rmtree(previous)
        if output_dir.exists():
            output_dir.replace(previous)
        staged.replace(output_dir)
        if previous.exists():
            shutil.rmtree(previous)
    except BaseException:
        if staged.exists():
            shutil.rmtree(staged)
        raise
    print(f"Installed Chromium-pinned Rust libclang at {output_dir}")


def install_cipd(cipd, target, package):
    target.mkdir(parents=True, exist_ok=True)
    marker = target / ".cipd_version"
    if marker.is_file() and package.split()[-1] in marker.read_text():
        print(f"CIPD package already installed at {target}")
        return
    subprocess.run(
        [str(cipd), "ensure", "-root", str(target), "-ensure-file", "-"],
        input=f"$ParanoidMode CheckPresence\n{package}\n",
        text=True,
        check=True,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--version", default=PINS["default"], choices=PINS["versions"])
    parser.add_argument("--depot-tools", type=Path, required=True)
    parser.add_argument("--downloads", type=Path)
    parser.add_argument("--skip-rust", action="store_true")
    args = parser.parse_args()
    source = args.source.resolve()
    subprocess.run([sys.executable, str(REPO / "scripts/verify-source.py"), str(source), "--version", args.version], check=True)
    toolchain_version = TOOLS["officialChromiumResources"]["sourceVersion"]
    supported_milestone = PINS["versions"][toolchain_version]["milestone"]
    if PINS["versions"][args.version]["milestone"] != supported_milestone:
        parser.error(f"official host tool package manifest currently covers M{supported_milestone} pins only")
    downloads = args.downloads.resolve() if args.downloads else source.parent / "downloads"
    install_node(source, downloads)
    install_rust_libclang(source, downloads)

    cipd = args.depot_tools.resolve() / "cipd"
    if not cipd.is_file():
        parser.error(f"CIPD client not found: {cipd}")
    resources = TOOLS["officialChromiumResources"]["macArm64"]
    chromium_deps = (source / "DEPS").read_text()
    angle_metal = re.search(
        r"'src/ui/gl/resources/angle-metal':\s*\{.*?'package':\s*'([^']+)'.*?'version':\s*'([^']+)'",
        chromium_deps,
        re.DOTALL,
    )
    if not angle_metal:
        raise RuntimeError("Chromium DEPS does not specify ANGLE Metal resources")
    install_cipd(
        cipd,
        source / "ui/gl/resources/angle-metal",
        f"{angle_metal.group(1)} {angle_metal.group(2)}",
    )
    dawn_deps = (source / "third_party/dawn/DEPS").read_text()
    dawn_go = re.search(r"'dawn_go_version':\s*'([^']+)'", dawn_deps)
    if not dawn_go:
        raise RuntimeError("Dawn DEPS does not specify its Go toolchain")
    install_cipd(
        cipd,
        source / "third_party/dawn/tools/golang/mac-arm64",
        f"infra/3pp/tools/go/mac-arm64 {dawn_go.group(1)}",
    )
    install_cipd(
        cipd,
        source / "third_party/cpython3/host",
        f"infra/3pp/tools/cpython3/mac-arm64 {resources['cpythonCipd']}",
    )
    install_cipd(
        cipd,
        source / "third_party/typescript/mac-arm64/src",
        f"chromium/third_party/typescript/mac-arm64 {resources['typescriptCipd']}",
    )
    install_cipd(
        cipd,
        source / "third_party/devtools-frontend/src/third_party/typescript/mac-arm64/src",
        f"chromium/third_party/typescript/mac-arm64 {resources['typescriptCipd']}",
    )
    install_cipd(
        cipd,
        source / "third_party/devtools-frontend/src/third_party/esbuild",
        f"infra/3pp/tools/esbuild/mac-arm64 {resources['esbuildCipd']}",
    )
    if not args.skip_rust:
        env = os.environ.copy()
        env["PATH"] = f"{args.depot_tools.resolve()}:{env.get('PATH', '')}"
        env["DEPOT_TOOLS_UPDATE"] = "0"
        subprocess.run([sys.executable, str(source / "tools/rust/update_rust.py")], cwd=source, env=env, check=True)

    (source / ".riarc-toolchain.json").write_text(json.dumps({
        "sourceVersion": args.version,
        "nodeSha256": resources["node"]["sha256"],
        "typescriptCipd": resources["typescriptCipd"],
        "esbuildCipd": resources["esbuildCipd"],
        "rustRevision": resources["rust"]["revision"],
        "rustLibclangSha256": resources["rustLibclang"]["sha256"],
        "clangRevision": resources["clang"]["revision"],
    }, indent=2) + "\n")
    print(f"Installed official Chromium host tools for {args.version} in {source}")


if __name__ == "__main__":
    main()
