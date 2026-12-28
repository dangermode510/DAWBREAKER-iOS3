#!/usr/bin/env python3
"""Verify exact original and explicitly reviewed face file revisions."""
import hashlib
import sys
from pathlib import Path
HERE = Path(__file__).resolve().parent
FACES = Path(sys.argv[1])
def read_manifest(name):
    entries = {}
    for line in (HERE / name).read_text().splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        digest, path = line.split()
        if path in entries or Path(path).name != path or len(digest) != 64:
            raise ValueError(f"invalid {name} entry: {path}")
        entries[path] = digest
    return entries
original = read_manifest("approved.sha256")
revision = read_manifest("approved_revisions.sha256")
if not revision.keys() <= original.keys() or any(revision[n] == original[n] for n in revision):
    raise ValueError("revision must refer to genuinely revised original face")
bad = []
for name,digest in (original | revision).items():
    path = FACES / name
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        bad.append(name)
        print(f"FAIL: approved face {name} changed from pinned revision")
if bad: sys.exit(1)
print(f"approved files: all {len(original)} exact ({len(revision)} reviewed historical revisions)")
