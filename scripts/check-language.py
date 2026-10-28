#!/usr/bin/env python3
"""Scan repository files to ensure language compliance (zero non-English characters)."""

import os
import re
import sys

ZH_PATTERN = re.compile(r"[\u4e00-\u9fff]")
IGNORED_PATTERNS = ["/.", "/build", "/__pycache__", "/tools/arc-archive", "/references", "/engine"]
IGNORED_EXTENSIONS = {".png", ".jpg", ".jpeg", ".gif", ".ico", ".dylib", ".so", ".o", ".a", ".pdf", ".zip"}


def check_language(root_dir="."):
    violations = 0
    for root, _, files in os.walk(root_dir):
        if any(ignored in root for ignored in IGNORED_PATTERNS):
            continue
        for filename in files:
            ext = os.path.splitext(filename)[1].lower()
            if ext in IGNORED_EXTENSIONS:
                continue
            filepath = os.path.join(root, filename)
            try:
                with open(filepath, "r", encoding="utf-8", errors="ignore") as fp:
                    for line_num, line in enumerate(fp, 1):
                        if ZH_PATTERN.search(line):
                            print(f"Language violation at {filepath}:{line_num}: {line.strip()[:60]}", file=sys.stderr)
                            violations += 1
            except Exception as e:
                print(f"Failed to read {filepath}: {e}", file=sys.stderr)
    return violations


if __name__ == "__main__":
    count = check_language(".")
    if count > 0:
        print(f"Error: Found {count} non-English character violations.", file=sys.stderr)
        sys.exit(1)
    print("    Language compliance clean.")
