#!/usr/bin/env python3
"""Compute, emit, verify, and package deterministic RiArc Chromium SDK manifests."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import gzip
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
from typing import Any, Mapping, Sequence


SCHEMA_VERSION = 1
DEFAULT_MIN_MACOS = "14.0"
DEFAULT_ARCHIVE_FORMAT = "tar.zst"
DEFAULT_URL_TEMPLATE = "https://github.com/alikia2x/riarc/releases/download/{releaseTag}/{filename}"
DEFAULT_SOURCE_DATE_EPOCH = 1704067200  # 2024-01-01T00:00:00Z
MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce",  # MH_MAGIC
    b"\xce\xfa\xed\xfe",  # MH_CIGAM
    b"\xfe\xed\xfa\xcf",  # MH_MAGIC_64
    b"\xcf\xfa\xed\xfe",  # MH_CIGAM_64
    b"\xca\xfe\xba\xbe",  # FAT_MAGIC
    b"\xbe\xba\xfe\xca",  # FAT_CIGAM
}
ALLOWED_LINK_PREFIXES = (
    "@executable_path/",
    "@loader_path/",
    "@rpath/",
    "/System/Library/",
    "/usr/lib/",
)
IGNORED_NAMES = {".DS_Store", "__pycache__"}
IGNORED_SUFFIXES = {".pyc", ".pyo"}
HEX64_RE = re.compile(r"^[0-9a-f]{64}$")


class SDKManifestError(RuntimeError):
    """Raised when SDK manifest generation, parsing, or verification fails."""


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def canonical_json_bytes(obj: Any) -> bytes:
    return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode("utf-8")


def parse_gn_bool(text: str, key: str) -> bool | None:
    pattern = re.compile(rf"^\s*{re.escape(key)}\s*=\s*(true|false)\s*(?:#.*)?$")
    value: bool | None = None
    for line in text.splitlines():
        match = pattern.match(line)
        if match:
            value = match.group(1) == "true"
    return value


def load_json_file(path: Path) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        raise SDKManifestError(f"Unable to read JSON file {path}: {exc}") from exc
    except json.JSONDecodeError as exc:
        raise SDKManifestError(f"Invalid JSON in {path}: {exc}") from exc
    if not isinstance(data, dict):
        raise SDKManifestError(f"Expected JSON object in {path}")
    return data


def sidecar_path_for_app(app_path: Path) -> Path:
    resolved_name = app_path.name.rstrip("/")
    return app_path.parent / f".{resolved_name}.riarc-sdk.json"


def _resolve_patch_dir(repo: Path, chromium_version: str) -> Path:
    milestone = chromium_version.split(".", 1)[0]
    for candidate in (
        repo / "patches/chromium" / chromium_version,
        repo / "patches/chromium" / milestone,
    ):
        if candidate.is_dir():
            return candidate
    raise SDKManifestError(
        f"No Chromium patch directory found for {chromium_version} "
        f"(checked patches/chromium/{chromium_version} and patches/chromium/{milestone})."
    )


def _hash_file_list(repo: Path, paths: Sequence[Path]) -> str:
    records = []
    for path in sorted(paths, key=lambda p: p.relative_to(repo).as_posix()):
        records.append({
            "path": path.relative_to(repo).as_posix(),
            "sha256": sha256_file(path),
        })
    return sha256_bytes(canonical_json_bytes(records))


def _collect_sdk_chromium_files(sdk_chromium_dir: Path) -> list[Path]:
    if not sdk_chromium_dir.is_dir():
        raise SDKManifestError(f"Missing sdk/chromium directory: {sdk_chromium_dir}")
    files: list[Path] = []
    for root, dirs, filenames in os.walk(sdk_chromium_dir):
        dirs[:] = sorted(d for d in dirs if d not in IGNORED_NAMES)
        for name in sorted(filenames):
            if name in IGNORED_NAMES or name.startswith("._"):
                continue
            p = Path(root) / name
            if p.suffix.lower() in IGNORED_SUFFIXES:
                continue
            if p.is_file():
                files.append(p)
    if not files:
        raise SDKManifestError(f"No source files found under {sdk_chromium_dir}")
    return files


@dataclass(frozen=True)
class ComputedSDKIdentity:
    chromium_version: str
    chromium_commit: str
    target_arch: str
    min_macos_version: str
    is_official_build: bool
    sdk_digest: str
    sdk_short_id: str
    inputs: dict[str, Any]


def compute_sdk_identity(
    repo: Path,
    *,
    chromium_version: str | None = None,
    target_arch: str | None = None,
    min_macos_version: str = DEFAULT_MIN_MACOS,
) -> ComputedSDKIdentity:
    repo = repo.resolve()
    versions_data = load_json_file(repo / "config/chromium-versions.json")
    resolved_version = chromium_version or str(versions_data.get("default", "")).strip()
    if not resolved_version:
        raise SDKManifestError("config/chromium-versions.json is missing 'default'.")
    versions_map = versions_data.get("versions")
    if not isinstance(versions_map, dict) or resolved_version not in versions_map:
        raise SDKManifestError(
            f"Chromium version {resolved_version!r} is not pinned in config/chromium-versions.json."
        )
    version_entry = versions_map[resolved_version]
    chromium_commit = str(version_entry.get("commit", "")).strip()
    resolved_arch = target_arch or str(versions_data.get("architecture", "arm64")).strip() or "arm64"

    riarc_header = repo / "sdk/include/riarc.h"
    if not riarc_header.is_file():
        raise SDKManifestError(f"Missing C ABI header: {riarc_header}")
    riarc_header_sha256 = sha256_file(riarc_header)

    sdk_files = _collect_sdk_chromium_files(repo / "sdk/chromium")
    sdk_chromium_sha256 = _hash_file_list(repo, sdk_files)

    patch_dir = _resolve_patch_dir(repo, resolved_version)
    patch_files = sorted(p for p in patch_dir.glob("*.patch") if p.is_file())
    if not patch_files:
        raise SDKManifestError(f"No *.patch files found in {patch_dir}")
    patches_sha256 = _hash_file_list(repo, patch_files)

    args_gn_path = repo / "config/args.gn"
    chromium_build_path = repo / "config/chromium-build.json"
    if not args_gn_path.is_file():
        raise SDKManifestError(f"Missing GN args file: {args_gn_path}")
    if not chromium_build_path.is_file():
        raise SDKManifestError(f"Missing build config file: {chromium_build_path}")

    args_gn_text = args_gn_path.read_text(encoding="utf-8")
    is_official = parse_gn_bool(args_gn_text, "is_official_build")
    if is_official is None:
        raise SDKManifestError(
            "config/args.gn must explicitly set is_official_build = false for developer SDK builds."
        )

    engine_config_payload = {
        "architecture": resolved_arch,
        "versionEntry": {
            "tag": version_entry.get("tag"),
            "commit": version_entry.get("commit"),
            "sourceArchiveSha256": version_entry.get("sourceArchiveSha256"),
        },
        "argsGnSha256": sha256_bytes(args_gn_text.encode("utf-8")),
        "chromiumBuildSha256": sha256_file(chromium_build_path),
    }
    engine_config_sha256 = sha256_bytes(canonical_json_bytes(engine_config_payload))

    inputs = {
        "riarcHeaderSha256": riarc_header_sha256,
        "sdkChromiumSha256": sdk_chromium_sha256,
        "patchesSha256": patches_sha256,
        "engineConfigSha256": engine_config_sha256,
        "sdkFileCount": len(sdk_files),
        "patchCount": len(patch_files),
    }
    digest_payload = {
        "schemaVersion": SCHEMA_VERSION,
        "chromiumVersion": resolved_version,
        "targetArch": resolved_arch,
        "minMacOSVersion": min_macos_version,
        "isOfficialBuild": is_official,
        "inputs": inputs,
    }
    sdk_digest = sha256_bytes(canonical_json_bytes(digest_payload))
    return ComputedSDKIdentity(
        chromium_version=resolved_version,
        chromium_commit=chromium_commit,
        target_arch=resolved_arch,
        min_macos_version=min_macos_version,
        is_official_build=is_official,
        sdk_digest=sdk_digest,
        sdk_short_id=sdk_digest[:12],
        inputs=inputs,
    )


def default_archive_filename(chromium_version: str, target_arch: str, short_id: str, fmt: str) -> str:
    if fmt not in ("tar.zst", "tar.gz"):
        raise SDKManifestError(f"Unsupported archive format: {fmt!r} (expected tar.zst or tar.gz)")
    return f"riarc-chromium-sdk-{chromium_version}-macos-{target_arch}-{short_id}.{fmt}"


def default_release_tag(chromium_version: str, short_id: str) -> str:
    return f"sdk-{chromium_version}-{short_id}"


def expand_url_template(template: str, manifest: Mapping[str, Any]) -> str:
    archive = manifest.get("archive") or {}
    replacements = {
        "releaseTag": str(archive.get("releaseTag", "")),
        "filename": str(archive.get("filename", "")),
        "chromiumVersion": str(manifest.get("chromiumVersion", "")),
        "targetArch": str(manifest.get("targetArch", "")),
        "sdkShortId": str(manifest.get("sdkShortId", "")),
    }
    try:
        return template.format(**replacements)
    except KeyError as exc:
        raise SDKManifestError(f"Unknown placeholder {exc} in SDK URL template: {template}") from exc


def build_manifest(
    repo: Path,
    *,
    chromium_version: str | None = None,
    target_arch: str | None = None,
    min_macos_version: str = DEFAULT_MIN_MACOS,
    engine_min_macos_version: str | None = None,
    archive_format: str = DEFAULT_ARCHIVE_FORMAT,
    url_template: str = DEFAULT_URL_TEMPLATE,
    url: str | None = None,
    archive_path: Path | None = None,
    archive_sha256: str | None = None,
    size_bytes: int | None = None,
    uncompressed_size_bytes: int | None = None,
    symbols_stripped: bool = True,
    strip_mode: str = "local-and-debug",
    local_oso_removed: bool = True,
    signing: str = "ad-hoc",
    codesign_identity: str | None = None,
    allow_official_build: bool = False,
) -> dict[str, Any]:
    identity = compute_sdk_identity(
        repo,
        chromium_version=chromium_version,
        target_arch=target_arch,
        min_macos_version=min_macos_version,
    )
    if identity.is_official_build and not allow_official_build:
        raise SDKManifestError(
            "config/args.gn sets is_official_build = true, which compiles out --riarc-client "
            "in sdk/chromium/ri_chrome_main_extra_parts.mm and breaks make smoke. "
            "Developer SDK archives must keep is_official_build = false."
        )

    filename = default_archive_filename(
        identity.chromium_version,
        identity.target_arch,
        identity.sdk_short_id,
        archive_format,
    )
    release_tag = default_release_tag(identity.chromium_version, identity.sdk_short_id)

    resolved_sha256 = archive_sha256
    resolved_size = size_bytes
    if archive_path is not None:
        if not archive_path.is_file():
            raise SDKManifestError(f"Archive file not found: {archive_path}")
        resolved_sha256 = resolved_sha256 or sha256_file(archive_path)
        resolved_size = resolved_size if resolved_size is not None else archive_path.stat().st_size

    if resolved_sha256 is not None:
        resolved_sha256 = resolved_sha256.lower()
        if not HEX64_RE.match(resolved_sha256):
            raise SDKManifestError(f"Invalid SHA-256 digest: {resolved_sha256!r}")

    return {
        "schemaVersion": SCHEMA_VERSION,
        "chromiumVersion": identity.chromium_version,
        "chromiumCommit": identity.chromium_commit,
        "targetArch": identity.target_arch,
        "minMacOSVersion": identity.min_macos_version,
        "engineMinSystemVersion": engine_min_macos_version,
        "isOfficialBuild": identity.is_official_build,
        "sdkDigest": identity.sdk_digest,
        "sdkShortId": identity.sdk_short_id,
        "inputs": identity.inputs,
        "build": {
            "symbolsStripped": symbols_stripped,
            "stripMode": strip_mode,
            "localOsoRemoved": local_oso_removed,
            "signing": signing,
            "codesignIdentity": codesign_identity,
        },
        "archive": {
            "format": archive_format,
            "filename": filename,
            "releaseTag": release_tag,
            "urlTemplate": url_template,
            "url": url,
            "sha256": resolved_sha256,
            "sizeBytes": resolved_size,
            "uncompressedSizeBytes": uncompressed_size_bytes,
        },
    }


def compare_manifest_to_identity(
    manifest: Mapping[str, Any],
    identity: ComputedSDKIdentity,
    *,
    require_archive: bool = False,
) -> list[str]:
    errors: list[str] = []
    if manifest.get("schemaVersion") != SCHEMA_VERSION:
        errors.append(
            f"Unsupported manifest schemaVersion: {manifest.get('schemaVersion')!r} "
            f"(expected {SCHEMA_VERSION})."
        )
        return errors

    if manifest.get("chromiumVersion") != identity.chromium_version:
        errors.append(
            f"Chromium version mismatch: manifest={manifest.get('chromiumVersion')!r}, "
            f"repo={identity.chromium_version!r}."
        )
    if manifest.get("targetArch") != identity.target_arch:
        errors.append(
            f"Target arch mismatch: manifest={manifest.get('targetArch')!r}, "
            f"repo={identity.target_arch!r}."
        )
    if manifest.get("isOfficialBuild") is True:
        errors.append(
            "Manifest declares isOfficialBuild=true, which compiles out --riarc-client "
            "and breaks make smoke. Developer SDK archives require isOfficialBuild=false."
        )
    if manifest.get("isOfficialBuild") != identity.is_official_build:
        errors.append(
            f"isOfficialBuild mismatch: manifest={manifest.get('isOfficialBuild')!r}, "
            f"repo={identity.is_official_build!r}."
        )

    manifest_inputs = manifest.get("inputs")
    if not isinstance(manifest_inputs, dict):
        errors.append("Manifest is missing 'inputs' object.")
    else:
        for key, label in (
            ("riarcHeaderSha256", "sdk/include/riarc.h"),
            ("sdkChromiumSha256", "sdk/chromium/"),
            ("patchesSha256", f"patches/chromium/{identity.chromium_version}/"),
            ("engineConfigSha256", "engine config (config/args.gn, config/chromium-build.json, config/chromium-versions.json)"),
        ):
            if manifest_inputs.get(key) != identity.inputs[key]:
                errors.append(
                    f"Input digest mismatch for {label} ({key}): "
                    f"manifest={manifest_inputs.get(key)!r}, repo={identity.inputs[key]!r}."
                )

    if manifest.get("sdkDigest") != identity.sdk_digest:
        errors.append(
            f"SDK digest mismatch: manifest={manifest.get('sdkDigest')!r}, "
            f"repo={identity.sdk_digest!r}."
        )

    if require_archive:
        archive = manifest.get("archive")
        if not isinstance(archive, dict):
            errors.append("Manifest is missing 'archive' object.")
        else:
            sha = archive.get("sha256")
            if not isinstance(sha, str) or not HEX64_RE.match(sha.lower()):
                errors.append(
                    "Manifest archive.sha256 is missing or not published yet. "
                    "Build and publish an SDK archive with scripts/package-sdk.sh, "
                    "or build locally with 'make sdk'."
                )
            size = archive.get("sizeBytes")
            if not isinstance(size, int) or size <= 0:
                errors.append("Manifest archive.sizeBytes must be a positive integer.")

    return errors


def read_bundle_info(app_path: Path) -> dict[str, Any]:
    plist_path = app_path / "Contents/Info.plist"
    if not plist_path.is_file():
        raise SDKManifestError(f"Missing bundle Info.plist: {plist_path}")
    try:
        with plist_path.open("rb") as handle:
            data = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException, ValueError) as exc:
        raise SDKManifestError(f"Unable to parse Info.plist at {plist_path}: {exc}") from exc
    if not isinstance(data, dict):
        raise SDKManifestError(f"Expected dictionary in {plist_path}")
    return data


def verify_installed_app(
    repo: Path,
    app_path: Path,
    *,
    manifest_path: Path | None = None,
    require_sidecar: bool = False,
) -> list[str]:
    errors: list[str] = []
    if not app_path.is_dir():
        return [
            f"Chromium SDK bundle not found at {app_path}. "
            "Run 'make fetch-sdk' to download the prebuilt SDK or 'make sdk' to build from source."
        ]

    fw_bin = app_path / "Contents/Frameworks/Chromium Framework.framework/Versions/Current/Chromium Framework"
    if not fw_bin.is_file():
        return [
            f"Chromium Framework binary missing inside {app_path} ({fw_bin}). "
            "Run 'make fetch-sdk --force' (or './scripts/fetch-sdk.sh --force') to reinstall."
        ]

    try:
        info = read_bundle_info(app_path)
    except SDKManifestError as exc:
        return [str(exc)]

    bundle_version = str(info.get("CFBundleShortVersionString", "")).strip()
    target_manifest: dict[str, Any] | None = None
    if manifest_path is not None and manifest_path.is_file():
        try:
            target_manifest = load_json_file(manifest_path)
        except SDKManifestError as exc:
            return [str(exc)]

    try:
        identity = compute_sdk_identity(
            repo,
            chromium_version=(
                str(target_manifest.get("chromiumVersion", "")).strip() or None
                if target_manifest
                else None
            ),
            target_arch=(
                str(target_manifest.get("targetArch", "")).strip() or None
                if target_manifest
                else None
            ),
        )
    except SDKManifestError as exc:
        return [str(exc)]

    if bundle_version and bundle_version != identity.chromium_version:
        errors.append(
            f"Installed Chromium.app version mismatch at {app_path}: "
            f"bundle={bundle_version}, repo={identity.chromium_version}."
        )

    sidecar = sidecar_path_for_app(app_path)
    if not sidecar.is_file():
        if require_sidecar:
            errors.append(
                f"Installed SDK metadata sidecar missing at {sidecar}. "
                "Reinstall via 'make fetch-sdk' (./scripts/fetch-sdk.sh --force)."
            )
        return errors

    try:
        installed = load_json_file(sidecar)
    except SDKManifestError as exc:
        return [str(exc)]

    errors.extend(compare_manifest_to_identity(installed, identity, require_archive=False))
    if target_manifest is not None:
        pinned_archive = target_manifest.get("archive") or {}
        installed_archive = installed.get("archive") or {}
        pinned_sha = pinned_archive.get("sha256")
        if isinstance(pinned_sha, str) and HEX64_RE.match(pinned_sha.lower()):
            if installed_archive.get("sha256") != pinned_sha.lower():
                errors.append(
                    f"Installed archive SHA-256 mismatch: installed={installed_archive.get('sha256')!r}, "
                    f"manifest={pinned_sha.lower()!r}."
                )
    return errors


def list_macho_files(app_path: Path) -> list[Path]:
    result: list[Path] = []
    for root, dirs, filenames in os.walk(app_path):
        dirs.sort()
        for name in sorted(filenames):
            p = Path(root) / name
            if p.is_symlink() or not p.is_file():
                continue
            try:
                with p.open("rb") as handle:
                    magic = handle.read(4)
            except OSError:
                continue
            if magic not in MACHO_MAGICS:
                continue
            # Filter out Java .class files which share the 0xcafebabe fat magic.
            if p.suffix.lower() == ".class":
                continue
            if magic in (b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"):
                st = p.stat()
                if not (st.st_mode & 0o111) and p.suffix.lower() != ".dylib" and p.name != "Chromium Framework":
                    continue
            result.append(p)
    return result


def check_macho_link_paths(app_path: Path) -> list[str]:
    errors: list[str] = []
    with tempfile.TemporaryDirectory(prefix="riarc-otool-links-") as link_dir:
        link_root = Path(link_dir)
        for idx, binary in enumerate(list_macho_files(app_path)):
            rel = binary.relative_to(app_path).as_posix()
            # otool-classic parses paths ending in "(...)" such as
            # "Chromium Helper (Alerts)" as static-archive member references.
            target_path = binary
            if "(" in str(binary) or ")" in str(binary):
                target_path = link_root / f"bin-{idx}"
                target_path.symlink_to(binary)

            proc = subprocess.run(
                ["otool", "-l", str(target_path)],
                capture_output=True,
                text=True,
                check=False,
            )
            if proc.returncode != 0:
                errors.append(f"otool -l failed on {rel}: {proc.stderr.strip()}")
                continue
            lines = proc.stdout.splitlines()
            for line_idx, line in enumerate(lines):
                cmd = line.strip()
                if cmd in ("cmd LC_ID_DYLIB", "cmd LC_LOAD_DYLIB", "cmd LC_LOAD_WEAK_DYLIB", "cmd LC_REEXPORT_DYLIB"):
                    for sub in lines[line_idx + 1:line_idx + 6]:
                        sub_s = sub.strip()
                        if sub_s.startswith("name "):
                            dep_path = sub_s[5:].split(" (offset", 1)[0].strip()
                            if dep_path.startswith(ALLOWED_LINK_PREFIXES):
                                break
                            # Upstream Chromium builds libvulkan.dylib with LC_ID_DYLIB "./libvulkan.dylib".
                            if cmd == "cmd LC_ID_DYLIB" and dep_path.startswith("./") and "/" not in dep_path[2:] and dep_path != "./..":
                                break
                            errors.append(f"Disallowed runtime link path in {rel} ({cmd[4:]}): {dep_path}")
                            break
                elif cmd == "cmd LC_RPATH":
                    for sub in lines[line_idx + 1:line_idx + 5]:
                        sub_s = sub.strip()
                        if sub_s.startswith("path "):
                            rpath = sub_s[5:].split(" (offset", 1)[0].strip()
                            if not rpath.startswith(ALLOWED_LINK_PREFIXES):
                                errors.append(f"Disallowed LC_RPATH in {rel}: {rpath}")
                            break
    return errors


def directory_size_bytes(path: Path) -> int:
    total = 0
    for root, dirs, filenames in os.walk(path):
        dirs.sort()
        for name in filenames:
            p = Path(root) / name
            if p.is_symlink():
                total += len(os.readlink(p).encode("utf-8"))
            elif p.is_file():
                total += p.stat().st_size
    return total


def _iter_bundle_entries(source_dir: Path) -> list[tuple[Path, str]]:
    entries: list[tuple[Path, str]] = []
    root_name = source_dir.name
    entries.append((source_dir, root_name))
    for current_root, dirs, filenames in os.walk(source_dir, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in IGNORED_NAMES and not d.startswith("._"))
        filenames = sorted(f for f in filenames if f not in IGNORED_NAMES and not f.startswith("._"))
        cur = Path(current_root)
        for d in dirs:
            p = cur / d
            rel = f"{root_name}/{p.relative_to(source_dir).as_posix()}"
            entries.append((p, rel))
        for f in filenames:
            p = cur / f
            rel = f"{root_name}/{p.relative_to(source_dir).as_posix()}"
            entries.append((p, rel))
    entries.sort(key=lambda item: item[1])
    return entries


def _write_deterministic_tar_stream(source_dir: Path, fileobj: io.BufferedWriter | Any, mtime: int) -> None:
    with tarfile.open(fileobj=fileobj, mode="w|", format=tarfile.PAX_FORMAT) as tf:
        for path, arcname in _iter_bundle_entries(source_dir):
            st = path.lstat()
            info = tarfile.TarInfo(name=arcname)
            info.uid = 0
            info.gid = 0
            info.uname = ""
            info.gname = ""
            info.mtime = mtime
            if stat.S_ISLNK(st.st_mode):
                info.type = tarfile.SYMTYPE
                info.linkname = os.readlink(path)
                info.mode = 0o777
                tf.addfile(info)
            elif stat.S_ISDIR(st.st_mode):
                info.type = tarfile.DIRTYPE
                info.mode = 0o755
                tf.addfile(info)
            elif stat.S_ISREG(st.st_mode):
                info.type = tarfile.REGTYPE
                info.size = st.st_size
                info.mode = 0o755 if (st.st_mode & 0o111) else 0o644
                with path.open("rb") as handle:
                    tf.addfile(info, handle)
            else:
                raise SDKManifestError(f"Unsupported special file in SDK bundle: {path}")


def create_deterministic_archive(
    source_dir: Path,
    output_archive: Path,
    *,
    fmt: str = DEFAULT_ARCHIVE_FORMAT,
    compression_level: int | None = None,
    mtime: int = DEFAULT_SOURCE_DATE_EPOCH,
) -> tuple[str, int]:
    if not source_dir.is_dir():
        raise SDKManifestError(f"Source directory not found: {source_dir}")
    output_archive.parent.mkdir(parents=True, exist_ok=True)
    tmp_out = output_archive.with_suffix(output_archive.suffix + ".tmp")
    if tmp_out.exists():
        tmp_out.unlink()

    if fmt == "tar.zst":
        zstd_bin = shutil.which("zstd")
        if not zstd_bin:
            raise SDKManifestError(
                "zstd is required to create .tar.zst archives. Install it with 'brew install zstd' "
                "or pass --format tar.gz."
            )
        level = compression_level if compression_level is not None else 10
        proc = subprocess.Popen(
            [zstd_bin, "-q", "-f", "--single-thread", f"-{level}", "-o", str(tmp_out)],
            stdin=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        assert proc.stdin is not None
        try:
            _write_deterministic_tar_stream(source_dir, proc.stdin, mtime)
        except Exception:
            proc.stdin.close()
            if proc.stderr:
                proc.stderr.close()
            proc.kill()
            proc.wait()
            tmp_out.unlink(missing_ok=True)
            raise
        proc.stdin.close()
        stderr = proc.stderr.read().decode("utf-8", errors="replace") if proc.stderr else ""
        if proc.stderr:
            proc.stderr.close()
        rc = proc.wait()
        if rc != 0:
            tmp_out.unlink(missing_ok=True)
            raise SDKManifestError(f"zstd compression failed (exit {rc}): {stderr.strip()}")
    elif fmt == "tar.gz":
        level = compression_level if compression_level is not None else 6
        try:
            with tmp_out.open("wb") as raw_out:
                with gzip.GzipFile(filename="", mode="wb", compresslevel=level, mtime=0, fileobj=raw_out) as gz:
                    _write_deterministic_tar_stream(source_dir, gz, mtime)
        except Exception:
            tmp_out.unlink(missing_ok=True)
            raise
    else:
        raise SDKManifestError(f"Unsupported archive format: {fmt!r} (expected tar.zst or tar.gz)")

    tmp_out.replace(output_archive)
    return sha256_file(output_archive), output_archive.stat().st_size


def _validate_tar_members(tf: tarfile.TarFile, dest_dir: Path) -> list[tarfile.TarInfo]:
    dest_resolved = dest_dir.resolve()
    members = tf.getmembers()
    for member in members:
        name = member.name
        if not name or name.startswith("/") or "\x00" in name:
            raise SDKManifestError(f"Unsafe archive entry path: {name!r}")
        pure = PurePosixPath(name)
        if ".." in pure.parts:
            raise SDKManifestError(f"Archive entry escapes destination: {name!r}")
        if not (member.isfile() or member.isdir() or member.issym()):
            raise SDKManifestError(f"Disallowed archive entry type for {name!r}")
        target = (dest_resolved / name).resolve()
        try:
            target.relative_to(dest_resolved)
        except ValueError as exc:
            raise SDKManifestError(f"Archive entry escapes destination: {name!r}") from exc
        if member.issym():
            link_target = member.linkname
            if not link_target or link_target.startswith("/"):
                raise SDKManifestError(f"Disallowed absolute symlink in archive: {name!r} -> {link_target!r}")
            resolved_link = (target.parent / link_target).resolve()
            try:
                resolved_link.relative_to(dest_resolved)
            except ValueError as exc:
                raise SDKManifestError(
                    f"Symlink escapes destination in archive: {name!r} -> {link_target!r}"
                ) from exc
    return members


def safe_extract_archive(archive_path: Path, dest_dir: Path, fmt: str | None = None) -> None:
    if not archive_path.is_file():
        raise SDKManifestError(f"Archive not found: {archive_path}")
    dest_dir.mkdir(parents=True, exist_ok=True)
    resolved_fmt = fmt
    if resolved_fmt is None:
        lower = archive_path.name.lower()
        if lower.endswith(".tar.zst") or lower.endswith(".tzst"):
            resolved_fmt = "tar.zst"
        elif lower.endswith(".tar.gz") or lower.endswith(".tgz"):
            resolved_fmt = "tar.gz"
        else:
            raise SDKManifestError(f"Cannot infer archive format from filename: {archive_path.name}")

    def extract_tar_file(tar_path: Path | None, fileobj: Any | None = None) -> None:
        with tarfile.open(name=tar_path, fileobj=fileobj, mode="r:*") as tf:
            members = _validate_tar_members(tf, dest_dir)
            # Extract directories and regular files first, then symlinks, avoiding
            # ordering hazards while preserving exact POSIX modes.
            dirs = [m for m in members if m.isdir()]
            files = [m for m in members if m.isfile()]
            links = [m for m in members if m.issym()]
            for m in dirs:
                out_path = dest_dir / m.name
                out_path.mkdir(parents=True, exist_ok=True)
                os.chmod(out_path, 0o755)
            for m in files:
                out_path = dest_dir / m.name
                out_path.parent.mkdir(parents=True, exist_ok=True)
                extracted = tf.extractfile(m)
                if extracted is None:
                    raise SDKManifestError(f"Unable to extract regular file: {m.name!r}")
                with extracted, out_path.open("wb") as handle:
                    shutil.copyfileobj(extracted, handle, length=1024 * 1024)
                os.chmod(out_path, m.mode & 0o777)
            for m in links:
                out_path = dest_dir / m.name
                out_path.parent.mkdir(parents=True, exist_ok=True)
                if out_path.is_symlink() or out_path.exists():
                    out_path.unlink()
                os.symlink(m.linkname, out_path)

    if resolved_fmt == "tar.zst":
        zstd_bin = shutil.which("zstd")
        if not zstd_bin:
            raise SDKManifestError(
                "zstd is required to extract .tar.zst archives. Install it with 'brew install zstd'."
            )
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-untar-") as temp_dir:
            tar_file = Path(temp_dir) / "archive.tar"
            proc = subprocess.run(
                [zstd_bin, "-d", "-q", "-f", str(archive_path), "-o", str(tar_file)],
                capture_output=True,
                text=True,
                check=False,
            )
            if proc.returncode != 0:
                raise SDKManifestError(f"zstd decompression failed: {proc.stderr.strip()}")
            extract_tar_file(tar_file)
    elif resolved_fmt == "tar.gz":
        extract_tar_file(archive_path)
    else:
        raise SDKManifestError(f"Unsupported archive format: {resolved_fmt!r}")


def write_json_atomic(path: Path, data: Mapping[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    tmp.replace(path)


def _cmd_generate(args: argparse.Namespace) -> int:
    repo = Path(args.repo).resolve()
    engine_min_macos = args.engine_min_macos
    if engine_min_macos is None and args.engine_app:
        info = read_bundle_info(Path(args.engine_app))
        raw = info.get("LSMinimumSystemVersion")
        if raw is not None:
            engine_min_macos = str(raw).strip() or None

    manifest = build_manifest(
        repo,
        chromium_version=args.version,
        target_arch=args.arch,
        min_macos_version=args.min_macos,
        engine_min_macos_version=engine_min_macos,
        archive_format=args.format,
        url_template=args.url_template,
        url=args.url,
        archive_path=Path(args.archive) if args.archive else None,
        archive_sha256=args.sha256,
        size_bytes=args.size_bytes,
        uncompressed_size_bytes=args.uncompressed_size_bytes,
        symbols_stripped=not args.not_stripped,
        strip_mode=args.strip_mode,
        local_oso_removed=not args.not_stripped,
        signing=args.signing,
        codesign_identity=args.codesign_identity,
        allow_official_build=args.allow_official_build,
    )
    rendered = json.dumps(manifest, indent=2) + "\n"
    if args.output:
        write_json_atomic(Path(args.output), manifest)
    if args.write_config:
        write_json_atomic(repo / "config/sdk-manifest.json", manifest)
    if not args.output and not args.write_config:
        sys.stdout.write(rendered)
    elif args.stdout:
        sys.stdout.write(rendered)
    return 0


def _cmd_digest(args: argparse.Namespace) -> int:
    repo = Path(args.repo).resolve()
    identity = compute_sdk_identity(
        repo,
        chromium_version=args.version,
        target_arch=args.arch,
        min_macos_version=args.min_macos,
    )
    if args.short:
        print(identity.sdk_short_id)
    elif args.release_tag:
        print(default_release_tag(identity.chromium_version, identity.sdk_short_id))
    elif args.filename:
        print(default_archive_filename(identity.chromium_version, identity.target_arch, identity.sdk_short_id, args.format))
    elif args.cache_key:
        print(f"riarc-sdk-{identity.chromium_version}-{identity.target_arch}-{identity.sdk_short_id}")
    else:
        print(identity.sdk_digest)
    return 0


def _cmd_verify(args: argparse.Namespace) -> int:
    repo = Path(args.repo).resolve()
    manifest_path = Path(args.manifest) if args.manifest else repo / "config/sdk-manifest.json"
    manifest = load_json_file(manifest_path)
    identity = compute_sdk_identity(
        repo,
        chromium_version=args.version,
        target_arch=args.arch,
        min_macos_version=args.min_macos,
    )
    errors = compare_manifest_to_identity(manifest, identity, require_archive=args.require_archive)
    if errors:
        print(f"SDK manifest verification failed ({manifest_path}):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        print(
            "Regenerate config/sdk-manifest.json after publishing the matching SDK archive, "
            "or run 'make sdk' to build locally.",
            file=sys.stderr,
        )
        return 1
    if not args.quiet:
        print(
            f"SDK manifest valid: Chromium {identity.chromium_version} "
            f"({identity.target_arch}, digest {identity.sdk_short_id})"
        )
    return 0


def _cmd_verify_installed(args: argparse.Namespace) -> int:
    repo = Path(args.repo).resolve()
    app_path = Path(args.app)
    manifest_path = Path(args.manifest) if args.manifest else repo / "config/sdk-manifest.json"
    errors = verify_installed_app(
        repo,
        app_path,
        manifest_path=manifest_path if manifest_path.is_file() else None,
        require_sidecar=args.require_sidecar,
    )
    if errors:
        print(f"Installed Chromium SDK compatibility check failed ({app_path}):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        print(
            "Run 'make fetch-sdk' (or './scripts/fetch-sdk.sh --force') to install the matching prebuilt SDK, "
            "or set RIARC_SKIP_SDK_COMPAT_CHECK=1 to bypass temporarily.",
            file=sys.stderr,
        )
        return 1
    if not args.quiet:
        print(f"Installed Chromium SDK compatible: {app_path}")
    return 0


def _cmd_check_links(args: argparse.Namespace) -> int:
    errors = check_macho_link_paths(Path(args.app))
    if errors:
        print("Runtime link path check failed:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1
    print(f"Runtime link paths clean: {args.app}")
    return 0


def _cmd_list_macho(args: argparse.Namespace) -> int:
    app_path = Path(args.app)
    for binary in list_macho_files(app_path):
        print(binary)
    return 0


def _cmd_archive(args: argparse.Namespace) -> int:
    source = Path(args.source)
    output = Path(args.output)
    mtime = args.mtime
    if mtime is None:
        env_epoch = os.environ.get("SOURCE_DATE_EPOCH", "").strip()
        mtime = int(env_epoch) if env_epoch else DEFAULT_SOURCE_DATE_EPOCH
    sha256, size_bytes = create_deterministic_archive(
        source,
        output,
        fmt=args.format,
        compression_level=args.compression_level,
        mtime=mtime,
    )
    uncompressed = directory_size_bytes(source)
    print(json.dumps({
        "archive": str(output),
        "format": args.format,
        "sha256": sha256,
        "sizeBytes": size_bytes,
        "uncompressedSizeBytes": uncompressed,
    }))
    return 0


def _cmd_extract(args: argparse.Namespace) -> int:
    safe_extract_archive(Path(args.archive), Path(args.dest), fmt=args.format)
    return 0


def _cmd_expand_url(args: argparse.Namespace) -> int:
    manifest = load_json_file(Path(args.manifest))
    template = args.url_template
    if not template:
        archive = manifest.get("archive") or {}
        if archive.get("url"):
            print(archive["url"])
            return 0
        template = str(archive.get("urlTemplate") or DEFAULT_URL_TEMPLATE)
    print(expand_url_template(template, manifest))
    return 0


def _cmd_write_sidecar(args: argparse.Namespace) -> int:
    manifest = load_json_file(Path(args.manifest))
    app_path = Path(args.app).resolve()
    sidecar_data = dict(manifest)
    sidecar_data["installPath"] = str(app_path)
    sidecar_data["installedAt"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    sidecar = sidecar_path_for_app(Path(args.app))
    write_json_atomic(sidecar, sidecar_data)
    return 0


def build_parser() -> argparse.ArgumentParser:
    default_repo = str(Path(__file__).resolve().parents[1])
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=default_repo, help="Repository root directory")
    sub = parser.add_subparsers(dest="command", required=True)

    p_gen = sub.add_parser("generate", help="Generate an SDK manifest JSON file")
    p_gen.add_argument("--version", default=None)
    p_gen.add_argument("--arch", default=None)
    p_gen.add_argument("--min-macos", default=DEFAULT_MIN_MACOS)
    p_gen.add_argument("--engine-min-macos", default=None)
    p_gen.add_argument("--engine-app", default=None)
    p_gen.add_argument("--format", default=DEFAULT_ARCHIVE_FORMAT, choices=("tar.zst", "tar.gz"))
    p_gen.add_argument("--url-template", default=DEFAULT_URL_TEMPLATE)
    p_gen.add_argument("--url", default=None)
    p_gen.add_argument("--archive", default=None)
    p_gen.add_argument("--sha256", default=None)
    p_gen.add_argument("--size-bytes", type=int, default=None)
    p_gen.add_argument("--uncompressed-size-bytes", type=int, default=None)
    p_gen.add_argument("--not-stripped", action="store_true")
    p_gen.add_argument("--strip-mode", default="local-and-debug")
    p_gen.add_argument("--signing", default="ad-hoc")
    p_gen.add_argument("--codesign-identity", default=None)
    p_gen.add_argument("--allow-official-build", action="store_true")
    p_gen.add_argument("--output", default=None)
    p_gen.add_argument("--write-config", action="store_true")
    p_gen.add_argument("--stdout", action="store_true")
    p_gen.set_defaults(func=_cmd_generate)

    p_dig = sub.add_parser("digest", help="Print the computed SDK compatibility digest or identifiers")
    p_dig.add_argument("--version", default=None)
    p_dig.add_argument("--arch", default=None)
    p_dig.add_argument("--min-macos", default=DEFAULT_MIN_MACOS)
    p_dig.add_argument("--format", default=DEFAULT_ARCHIVE_FORMAT, choices=("tar.zst", "tar.gz"))
    mode = p_dig.add_mutually_exclusive_group()
    mode.add_argument("--short", action="store_true")
    mode.add_argument("--release-tag", action="store_true")
    mode.add_argument("--filename", action="store_true")
    mode.add_argument("--cache-key", action="store_true")
    p_dig.set_defaults(func=_cmd_digest)

    p_ver = sub.add_parser("verify", help="Verify a manifest JSON against current repository inputs")
    p_ver.add_argument("--manifest", default=None)
    p_ver.add_argument("--version", default=None)
    p_ver.add_argument("--arch", default=None)
    p_ver.add_argument("--min-macos", default=DEFAULT_MIN_MACOS)
    p_ver.add_argument("--require-archive", action="store_true")
    p_ver.add_argument("--quiet", action="store_true")
    p_ver.set_defaults(func=_cmd_verify)

    p_inst = sub.add_parser("verify-installed", help="Verify an installed Chromium.app against repository inputs")
    p_inst.add_argument("--app", required=True)
    p_inst.add_argument("--manifest", default=None)
    p_inst.add_argument("--require-sidecar", action="store_true")
    p_inst.add_argument("--quiet", action="store_true")
    p_inst.set_defaults(func=_cmd_verify_installed)

    p_links = sub.add_parser("check-links", help="Verify Mach-O runtime link paths contain no host-local paths")
    p_links.add_argument("--app", required=True)
    p_links.set_defaults(func=_cmd_check_links)

    p_macho = sub.add_parser("list-macho", help="List Mach-O binaries inside an app bundle")
    p_macho.add_argument("--app", required=True)
    p_macho.set_defaults(func=_cmd_list_macho)

    p_arch = sub.add_parser("archive", help="Create a deterministic tar.zst or tar.gz archive of a bundle")
    p_arch.add_argument("--source", required=True)
    p_arch.add_argument("--output", required=True)
    p_arch.add_argument("--format", default=DEFAULT_ARCHIVE_FORMAT, choices=("tar.zst", "tar.gz"))
    p_arch.add_argument("--compression-level", type=int, default=None)
    p_arch.add_argument("--mtime", type=int, default=None)
    p_arch.set_defaults(func=_cmd_archive)

    p_ext = sub.add_parser("extract", help="Safely extract a tar.zst or tar.gz archive")
    p_ext.add_argument("--archive", required=True)
    p_ext.add_argument("--dest", required=True)
    p_ext.add_argument("--format", default=None, choices=("tar.zst", "tar.gz"))
    p_ext.set_defaults(func=_cmd_extract)

    p_url = sub.add_parser("expand-url", help="Resolve download URL from manifest and optional template override")
    p_url.add_argument("--manifest", required=True)
    p_url.add_argument("--url-template", default=None)
    p_url.set_defaults(func=_cmd_expand_url)

    p_side = sub.add_parser("write-sidecar", help="Write the installed SDK sidecar metadata file beside Chromium.app")
    p_side.add_argument("--manifest", required=True)
    p_side.add_argument("--app", required=True)
    p_side.set_defaults(func=_cmd_write_sidecar)

    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.func(args))
    except SDKManifestError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
