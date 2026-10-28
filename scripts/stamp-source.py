#!/usr/bin/env python3
"""Record provenance for an extracted official Chromium source archive."""

import argparse
import hashlib
import json
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
PINS = json.loads((REPO / "config/chromium-versions.json").read_text())


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--version", default=PINS["default"], choices=PINS["versions"])
    args = parser.parse_args()
    source, archive = args.source.resolve(), args.archive.resolve()
    pin = PINS["versions"][args.version]
    expected = pin.get("sourceArchiveSha256")
    if not expected:
        parser.error(f"no official source archive digest is pinned for {args.version}")
    if not (source / "chrome/VERSION").is_file():
        parser.error(f"{source} is not a Chromium source tree")
    actual = sha256(archive)
    if actual != expected:
        parser.error(f"archive SHA256 mismatch: got {actual}; expected {expected}")
    marker = {"version": args.version, "tag": pin["tag"], "commit": pin["commit"],
              "sourceArchive": pin["sourceArchive"], "sourceArchiveSha256": actual}
    marker_path = source / ".riarc-source.json"
    if marker_path.exists():
        parser.error(f"refusing to overwrite existing provenance marker: {marker_path}")
    marker_path.write_text(json.dumps(marker, indent=2) + "\n")
    print(f"Stamped {args.version} source with verified archive digest {actual}")


if __name__ == "__main__":
    main()
