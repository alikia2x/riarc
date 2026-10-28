#!/usr/bin/env python3
"""Avoid nested multiprocessing in Blink's local bindings generation."""
import argparse
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source", type=Path)
args = parser.parse_args()
path = args.source / "third_party/blink/renderer/bindings/BUILD.gn"
text = path.read_text()
anchor = "    args += invoker.targets\n"
replacement = '    args += [ "--single_process" ]\n' + anchor
if replacement in text:
    print("Blink bindings configured for local builds")
elif text.count(anchor) == 1:
    path.write_text(text.replace(anchor, replacement, 1))
    print("Disabled nested multiprocessing for Blink bindings")
else:
    raise SystemExit("Bindings generation layout changed")
