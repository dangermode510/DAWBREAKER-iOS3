#!/usr/bin/env python3
"""Build the Spaces response catalog from a pinned AutoEq checkout.

Usage: python3 tools/spaces/build_catalog.py /path/to/AutoEq
The source responses and targets are attributed in Resources/SpacesProfilesSource.txt.
The output is deterministic, compact, and read only when the Spaces picker opens.
"""
import csv
import json
import math
import subprocess
import sys
from pathlib import Path

COUNT = 128
FREQUENCIES = [20 * 1000 ** (i / (COUNT - 1)) for i in range(COUNT)]
TARGETS = {
    "over-ear": {
        "flat": "Harman over-ear 2018 without bass.csv",
        "harman": "Harman over-ear 2018.csv",
        "studio": "oratory1990 optimum hifi over-ear.csv",
    },
    "in-ear": {
        "flat": "Harman in-ear 2019 without bass.csv",
        "harman": "Harman in-ear 2019.csv",
        "studio": "oratory1990 in-ear.csv",
    },
}


def sample(path):
    with path.open(newline="", encoding="utf-8-sig") as handle:
        rows = csv.DictReader(handle)
        pairs = []
        for row in rows:
            try:
                hz = float(row["frequency"])
                db = float(row["raw"])
            except (KeyError, TypeError, ValueError):
                continue
            if math.isfinite(hz) and math.isfinite(db) and hz > 0:
                pairs.append((hz, db))
    pairs.sort()
    if len(pairs) < 8 or pairs[0][0] > 30 or pairs[-1][0] < 16000:
        raise ValueError(f"Incomplete response: {path}")
    out = []
    k = 0
    for hz in FREQUENCIES:
        while k + 1 < len(pairs) - 1 and pairs[k + 1][0] < hz:
            k += 1
        a, b = pairs[k], pairs[k + 1]
        weight = max(0, min(1, math.log(hz / a[0]) / math.log(b[0] / a[0])))
        out.append(round((a[1] + (b[1] - a[1]) * weight) * 10))
    return out


def main(root):
    root = Path(root)
    revision = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
    profiles = []
    with (root / "measurements/oratory1990/name_index.tsv").open(newline="", encoding="utf-8") as handle:
        rig_for_name = {row["name"]: row["rig"].strip().replace("GRAS GRAS", "GRAS").replace("GRAS43", "GRAS 43")
                        for row in csv.DictReader(handle, delimiter="\t") if row["name"]}
    for path in sorted((root / "measurements/oratory1990/data").rglob("*.csv")):
        kind = path.parent.name
        profiles.append({
            "id": f"{kind}/{path.stem}",
            "name": path.stem,
            "kind": kind,
            "rig": rig_for_name.get(path.stem, ""),
            "db10": sample(path),
        })
    if len(profiles) < 667:
        raise ValueError(f"Expected more than 666 measured profiles; got {len(profiles)}")
    targets = {}
    for kind, variants in TARGETS.items():
        targets[kind] = {name: sample(root / "targets" / filename) for name, filename in variants.items()}
    targets["earbud"] = targets["in-ear"]
    doc = {"version": 1, "upstreamRevision": revision, "profiles": profiles, "targets": targets}
    out = Path(__file__).resolve().parents[2] / "DAWBREAKER.swiftpm/Resources/SpacesProfiles.json"
    out.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Wrote {len(profiles)} profiles to {out}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Pass a pinned AutoEq checkout path")
    main(sys.argv[1])
