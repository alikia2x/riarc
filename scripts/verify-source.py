#!/usr/bin/env python3
"""Verify a canonical or external Chromium source tree against the exact pins."""

import argparse
import json
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
PINS = json.loads((REPO / "config/chromium-versions.json").read_text())


def fail(message):
    raise SystemExit(f"error: {message}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Chromium src directory in engine/versions or an external workspace")
    parser.add_argument("--version", default=PINS["default"], choices=PINS["versions"])
    args = parser.parse_args()
    source = args.source.resolve()
    repo = REPO.resolve()
    if source == repo or repo in source.parents:
        relative = source.relative_to(repo).parts
        if not (len(relative) == 4 and relative[:2] == ("engine", "versions")
                and relative[2] in PINS["versions"] and relative[3] == "src"):
            fail("Chromium sources inside the checkout must use engine/versions/<pinned-version>/src")
    version_file = source / "chrome/VERSION"
    if not version_file.is_file():
        fail(f"not a Chromium src tree: missing {version_file}")
    version_fields = dict(line.split("=", 1) for line in version_file.read_text().splitlines() if "=" in line)
    actual_version = ".".join(version_fields.get(key, "") for key in ("MAJOR", "MINOR", "BUILD", "PATCH"))
    pin = PINS["versions"][args.version]
    if actual_version != args.version:
        fail(f"source version is {actual_version}; expected exact pin {args.version}")
    git_dir = source / ".git"
    if git_dir.exists():
        actual_commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=source, text=True).strip()
        if actual_commit != pin["commit"]:
            fail(f"source commit is {actual_commit}; expected {pin['commit']} ({pin['tag']})")
    else:
        marker = source / ".riarc-source.json"
        if not marker.is_file():
            fail("archive source has no .git; verify its archive SHA256 and run stamp-source.py")
        metadata = json.loads(marker.read_text())
        if metadata.get("version") != args.version or metadata.get("commit") != pin["commit"]:
            fail("archive source marker does not match the selected exact pin")
        if pin.get("sourceArchiveSha256") and metadata.get("sourceArchiveSha256") != pin["sourceArchiveSha256"]:
            fail("archive source marker has a mismatched archive SHA256")
    print(f"Verified Chromium {args.version} at {source}")


if __name__ == "__main__":
    main()
