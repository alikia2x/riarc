#!/usr/bin/env python3
"""Resolve a valid installed macOS SDK independent of stale shell SDKROOT state."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import subprocess
import sys
from typing import Callable, Mapping, Sequence


class MacOSSDKNotFoundError(RuntimeError):
    """Raised when no valid macOS SDK can be located on the host."""


@dataclass(frozen=True)
class ResolvedMacOSSDK:
    path: Path
    version: str
    developer_dir: Path | None = None


def _version_sort_key(version: str) -> tuple[int, ...]:
    parts = [int(token) for token in re.findall(r"\d+", version)]
    return tuple(parts) if parts else (0,)


def read_macos_sdk_version(sdk_path: Path) -> str | None:
    """Return the macOS SDK version if sdk_path is a valid macOS SDK directory."""
    if not sdk_path.is_dir():
        return None

    json_path = sdk_path / "SDKSettings.json"
    if json_path.is_file():
        try:
            data = json.loads(json_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError, ValueError):
            data = None
        if isinstance(data, dict):
            canonical = data.get("CanonicalName")
            if canonical is not None and not str(canonical).lower().startswith("macosx"):
                return None
            version = str(data.get("Version", "")).strip()
            if version:
                return version

    plist_path = sdk_path / "SDKSettings.plist"
    if plist_path.is_file():
        try:
            with plist_path.open("rb") as handle:
                data = plistlib.load(handle)
        except (OSError, plistlib.InvalidFileException, ValueError):
            data = None
        if isinstance(data, dict):
            canonical = data.get("CanonicalName")
            if canonical is not None and not str(canonical).lower().startswith("macosx"):
                return None
            version = str(data.get("Version", "")).strip()
            if version:
                return version

    return None


def default_developer_dir_candidates() -> list[Path]:
    """Return standard installed Xcode and Command Line Tools developer directories."""
    candidates: list[Path] = []
    seen: set[str] = set()

    def add(path: Path) -> None:
        key = str(path)
        if key not in seen:
            seen.add(key)
            candidates.append(path)

    add(Path("/Applications/Xcode.app/Contents/Developer"))
    apps_dir = Path("/Applications")
    if apps_dir.is_dir():
        for app in sorted(apps_dir.glob("Xcode*.app")):
            add(app / "Contents/Developer")
    add(Path("/Library/Developer/CommandLineTools"))
    return candidates


def _run_tool(
    cmd: Sequence[str],
    env: Mapping[str, str],
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> subprocess.CompletedProcess[str] | None:
    try:
        return run_cmd(
            list(cmd),
            capture_output=True,
            text=True,
            check=False,
            env=dict(env),
        )
    except OSError:
        return None


def _query_xcrun_sdk(
    env: Mapping[str, str],
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> tuple[Path, str] | None:
    proc = _run_tool(["xcrun", "--sdk", "macosx", "--show-sdk-path"], env, run_cmd)
    if proc is None or proc.returncode != 0:
        return None
    raw_path = proc.stdout.strip()
    if not raw_path:
        return None
    sdk_path = Path(raw_path)
    version = read_macos_sdk_version(sdk_path)
    if version is None:
        return None
    return sdk_path, version


def _find_sdk_in_developer_dir(dev_dir: Path) -> tuple[Path, str] | None:
    for sdks_dir in (
        dev_dir / "Platforms/MacOSX.platform/Developer/SDKs",
        dev_dir / "SDKs",
    ):
        if not sdks_dir.is_dir():
            continue
        default_sdk = sdks_dir / "MacOSX.sdk"
        version = read_macos_sdk_version(default_sdk)
        if version is not None:
            return default_sdk, version

        versioned: list[tuple[tuple[int, ...], str, Path, str]] = []
        for entry in sorted(sdks_dir.glob("MacOSX*.sdk")):
            entry_version = read_macos_sdk_version(entry)
            if entry_version is not None:
                versioned.append((_version_sort_key(entry_version), entry.name, entry, entry_version))
        if versioned:
            _, _, best_path, best_version = max(versioned, key=lambda item: (item[0], item[1]))
            return best_path, best_version
    return None


def _active_developer_dir(
    env: Mapping[str, str],
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> Path | None:
    explicit = env.get("DEVELOPER_DIR", "").strip()
    if explicit:
        return Path(explicit)
    proc = _run_tool(["xcode-select", "-p"], env, run_cmd)
    if proc is None or proc.returncode != 0:
        return None
    raw = proc.stdout.strip()
    return Path(raw) if raw else None


def resolve_macos_sdk(
    env: Mapping[str, str] | None = None,
    *,
    developer_dir_candidates: Sequence[Path] | None = None,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> ResolvedMacOSSDK:
    """Resolve a valid installed macOS SDK path, version, and matching DEVELOPER_DIR.

    Ignores inherited SDKROOT while querying the active developer directory so
    stale, nonexistent, or cross-toolchain SDKROOT values (such as a Command Line
    Tools SDKROOT when Xcode is active) never break xcrun or swiftc.
    """
    source_env = dict(os.environ if env is None else env)
    inherited_sdkroot = source_env.get("SDKROOT", "").strip()
    inherited_dev_dir = source_env.get("DEVELOPER_DIR", "").strip()

    clean_env = {k: v for k, v in source_env.items() if k != "SDKROOT"}
    if not inherited_dev_dir:
        clean_env.pop("DEVELOPER_DIR", None)

    # 1. Active developer directory via xcrun --sdk macosx (with SDKROOT stripped).
    active_result = _query_xcrun_sdk(clean_env, run_cmd)
    if active_result is not None:
        sdk_path, version = active_result
        return ResolvedMacOSSDK(path=sdk_path, version=version, developer_dir=None)

    # 2. Direct filesystem probe of the active developer directory.
    checked_dev_dirs: set[str] = set()
    active_dev_dir = _active_developer_dir(clean_env, run_cmd)
    if active_dev_dir is not None:
        checked_dev_dirs.add(str(active_dev_dir))
        direct = _find_sdk_in_developer_dir(active_dev_dir)
        if direct is not None:
            sdk_path, version = direct
            return ResolvedMacOSSDK(path=sdk_path, version=version, developer_dir=active_dev_dir)

    # 3. Fallback across installed Xcode and Command Line Tools developer directories.
    candidates = (
        list(developer_dir_candidates)
        if developer_dir_candidates is not None
        else default_developer_dir_candidates()
    )
    for dev_dir in candidates:
        key = str(dev_dir)
        if key in checked_dev_dirs or not dev_dir.is_dir():
            continue
        checked_dev_dirs.add(key)

        probe_env = dict(clean_env)
        probe_env["DEVELOPER_DIR"] = key
        xcrun_result = _query_xcrun_sdk(probe_env, run_cmd)
        if xcrun_result is not None:
            sdk_path, version = xcrun_result
            return ResolvedMacOSSDK(path=sdk_path, version=version, developer_dir=dev_dir)

        direct = _find_sdk_in_developer_dir(dev_dir)
        if direct is not None:
            sdk_path, version = direct
            return ResolvedMacOSSDK(path=sdk_path, version=version, developer_dir=dev_dir)

    # 4. Last-resort fallback to an explicit valid macOS SDK in inherited SDKROOT.
    if inherited_sdkroot:
        sdkroot_path = Path(inherited_sdkroot)
        version = read_macos_sdk_version(sdkroot_path)
        if version is not None:
            return ResolvedMacOSSDK(path=sdkroot_path, version=version, developer_dir=None)

    details = ["Unable to locate a valid macOS SDK."]
    if inherited_sdkroot:
        details.append(f"  Inherited SDKROOT      : {inherited_sdkroot} (invalid or unusable)")
    if inherited_dev_dir:
        details.append(f"  Inherited DEVELOPER_DIR: {inherited_dev_dir}")
    elif active_dev_dir is not None:
        details.append(f"  Active developer dir   : {active_dev_dir}")
    details.extend([
        "Install Xcode or Apple Command Line Tools, or select an installed developer directory:",
        "  xcode-select --install",
        "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer",
        "If your shell exports a stale SDKROOT, clear it with: unset SDKROOT",
    ])
    raise MacOSSDKNotFoundError("\n".join(details))


def build_sdk_env(
    resolved: ResolvedMacOSSDK,
    base_env: Mapping[str, str] | None = None,
) -> dict[str, str]:
    """Return a copy of base_env configured with the resolved SDKROOT and DEVELOPER_DIR."""
    env = dict(os.environ if base_env is None else base_env)
    env["SDKROOT"] = str(resolved.path)
    if resolved.developer_dir is not None:
        env["DEVELOPER_DIR"] = str(resolved.developer_dir)
    elif env.get("DEVELOPER_DIR", "").strip() == "":
        env.pop("DEVELOPER_DIR", None)
    return env


def format_shell_exports(resolved: ResolvedMacOSSDK) -> str:
    lines = [f"export SDKROOT={shlex.quote(str(resolved.path))}"]
    if resolved.developer_dir is not None:
        lines.append(f"export DEVELOPER_DIR={shlex.quote(str(resolved.developer_dir))}")
    return "\n".join(lines)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--show-sdk-path", action="store_true", help="Print the resolved macOS SDK path")
    mode.add_argument("--show-sdk-version", action="store_true", help="Print the resolved macOS SDK version")
    mode.add_argument("--shell-exports", action="store_true", help="Print shell export statements for SDKROOT/DEVELOPER_DIR")
    mode.add_argument("--exec", dest="exec_cmd", action="store_true", help="Execute a command with the resolved SDK environment")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="Command to run with --exec (prefix with --)")
    args = parser.parse_args(argv)

    try:
        resolved = resolve_macos_sdk()
    except MacOSSDKNotFoundError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    if args.show_sdk_path:
        print(resolved.path)
        return 0
    if args.show_sdk_version:
        print(resolved.version)
        return 0
    if args.shell_exports:
        print(format_shell_exports(resolved))
        return 0

    cmd = list(args.command)
    if cmd and cmd[0] == "--":
        cmd = cmd[1:]
    if not cmd:
        print("Error: --exec requires a command after '--'.", file=sys.stderr)
        return 2

    env = build_sdk_env(resolved)
    try:
        os.execvpe(cmd[0], cmd, env)
    except FileNotFoundError:
        print(f"Error: command not found: {cmd[0]}", file=sys.stderr)
        return 127


if __name__ == "__main__":
    raise SystemExit(main())
