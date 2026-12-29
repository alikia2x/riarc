"""Hash client-owned sources and reject direct dependencies on Chromium internals."""

from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import re
import sys


REPO_ROOT = Path(__file__).resolve().parents[1]
SOURCE_SUFFIXES = {".c", ".cc", ".cpp", ".h", ".hh", ".hpp", ".m", ".mm", ".swift", ".py"}
EXCLUDED_PARTS = {".git", ".jj", ".build", "build", "DerivedData", "out", "node_modules", "engine"}
CHROMIUM_INCLUDE = re.compile(
    r"^\s*#\s*(?:include|import)\s*[<\"]"
    r"(?:base/|chrome/|components/|content/|media/|mojo/|net/|third_party/|ui/|v8/|url/)"
    r"|^\s*#\s*(?:include|import)\s*[<\"](?:cef_|chromium|blink/|WebKit/)",
    re.MULTILINE,
)
FORBIDDEN_BACKEND_IMPORT = re.compile(r"^\s*import\s+(?:CEF|Chromium|WebKit)(?:\s|$)", re.MULTILINE)
FORBIDDEN_BACKEND_SYMBOL = re.compile(r"\b(?:WKWebView|Cef[A-Z][A-Za-z0-9_]*|cef_[A-Za-z0-9_]+)\b")
FORBIDDEN_ENGINE_ENTRYPOINT = re.compile(r"\b(?:ri_engine_run|ri_get_api_versioned)\b")
ALLOWED_ENGINE_ENTRYPOINT_PREFIX = "client/macos/App/"


def source_files(root: Path) -> list[Path]:
    return sorted(path for path in root.rglob("*")
                   if path.is_file() and path.suffix in SOURCE_SUFFIXES
                   and not any(part in EXCLUDED_PARTS for part in path.relative_to(root).parts))


def source_digest(root: Path) -> str:
    digest = hashlib.sha256()
    for path in source_files(root):
        rel = path.relative_to(root).as_posix().encode("utf-8")
        content = path.read_bytes()
        digest.update(len(rel).to_bytes(8, "big"))
        digest.update(rel)
        digest.update(len(content).to_bytes(8, "big"))
        digest.update(content)
    return digest.hexdigest()


def chromium_include_violations(root: Path) -> list[str]:
    violations: list[str] = []
    for path in source_files(root):
        content = path.read_text(encoding="utf-8", errors="replace")
        for match in CHROMIUM_INCLUDE.finditer(content):
            line = content.count("\n", 0, match.start()) + 1
            include = match.group(0).strip()
            violations.append(f"{path.relative_to(root)}:{line}: {include}")
        for match in FORBIDDEN_BACKEND_IMPORT.finditer(content):
            line = content.count("\n", 0, match.start()) + 1
            violations.append(f"{path.relative_to(root)}:{line}: {match.group(0).strip()}")
        for match in FORBIDDEN_BACKEND_SYMBOL.finditer(content):
            line = content.count("\n", 0, match.start()) + 1
            violations.append(f"{path.relative_to(root)}:{line}: forbidden backend symbol {match.group(0)}")
    return violations


def _is_allowed_engine_entrypoint(path: Path, scan_root: Path, repo_root: Path | None) -> bool:
    resolved_path = path.resolve()
    resolved_scan_root = scan_root.resolve()
    if repo_root is not None:
        resolved_repo = repo_root.resolve()
        if resolved_path.is_relative_to(resolved_repo):
            rel_repo = resolved_path.relative_to(resolved_repo).as_posix()
            return rel_repo.startswith(ALLOWED_ENGINE_ENTRYPOINT_PREFIX)
    if resolved_path.is_relative_to(REPO_ROOT):
        rel_repo = resolved_path.relative_to(REPO_ROOT).as_posix()
        return rel_repo.startswith(ALLOWED_ENGINE_ENTRYPOINT_PREFIX)

    rel_scan = resolved_path.relative_to(resolved_scan_root).as_posix()
    if resolved_scan_root.name == "client":
        return rel_scan.startswith("macos/App/")
    return rel_scan.startswith(ALLOWED_ENGINE_ENTRYPOINT_PREFIX)


def engine_entrypoint_violations(root: Path, *, repo_root: Path | None = None) -> list[str]:
    violations: list[str] = []
    for path in source_files(root):
        if _is_allowed_engine_entrypoint(path, root, repo_root):
            continue
        content = path.read_text(encoding="utf-8", errors="replace")
        for match in FORBIDDEN_ENGINE_ENTRYPOINT.finditer(content):
            line = content.count("\n", 0, match.start()) + 1
            violations.append(
                f"{path.relative_to(root)}:{line}: forbidden engine entrypoint "
                f"{match.group(0)} outside {ALLOWED_ENGINE_ENTRYPOINT_PREFIX}"
            )
    return violations


def boundary_violations(root: Path, *, repo_root: Path | None = None) -> list[str]:
    violations = chromium_include_violations(root)
    violations.extend(engine_entrypoint_violations(root, repo_root=repo_root))
    return violations


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify client and sample sources respect Chromium and SDK entrypoint boundaries."
    )
    parser.add_argument(
        "--scan-dir",
        action="append",
        required=True,
        dest="scan_dirs",
        help="Directory to scan for boundary violations (repeatable).",
    )
    parser.add_argument(
        "--repo-root",
        default=None,
        help="Optional repository root used to resolve allowed entrypoint paths.",
    )
    args = parser.parse_args(argv)
    repo_root = Path(args.repo_root).resolve() if args.repo_root else None

    all_violations: list[str] = []
    for raw_dir in args.scan_dirs:
        scan_dir = Path(raw_dir)
        if not scan_dir.is_dir():
            print(f"Error: scan directory does not exist: {scan_dir}", file=sys.stderr)
            return 2
        for violation in boundary_violations(scan_dir, repo_root=repo_root):
            all_violations.append(f"{scan_dir.as_posix()}/{violation}")

    if all_violations:
        for violation in all_violations:
            print(f"Boundary violation: {violation}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
