"""Hash client-owned sources and reject direct dependencies on Chromium internals."""

from __future__ import annotations

import hashlib
import re
from pathlib import Path


SOURCE_SUFFIXES = {".c", ".cc", ".cpp", ".h", ".hh", ".hpp", ".m", ".mm", ".swift", ".py"}
EXCLUDED_PARTS = {".git", ".build", "build", "DerivedData", "out", "node_modules", "engine"}
CHROMIUM_INCLUDE = re.compile(
    r"^\s*#\s*(?:include|import)\s*[<\"]"
    r"(?:base/|chrome/|components/|content/|media/|mojo/|net/|third_party/|ui/|v8/|url/)"
    r"|^\s*#\s*(?:include|import)\s*[<\"](?:cef_|chromium|blink/|WebKit/)",
    re.MULTILINE,
)
FORBIDDEN_BACKEND_IMPORT = re.compile(r"^\s*import\s+(?:CEF|Chromium|WebKit)(?:\s|$)", re.MULTILINE)
FORBIDDEN_BACKEND_SYMBOL = re.compile(r"\b(?:WKWebView|Cef[A-Z][A-Za-z0-9_]*|cef_[A-Za-z0-9_]+)\b")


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
