#!/usr/bin/env python3
"""Builds the step sequencer's drum kits and patterns (Resources/DrumKits) from the stock kits,
sounds and pattern bank kept in git history (removed with the old drum machine in be65819).

  DrumKits.json     every kit: id, name, genre tab, genre, and its sounds (pad, file, name)
  DrumPatterns.json every pattern: style, name, tempo, swing and its lanes (one character a step)
  Samples/       the sound files the kits use (only those)

No product names go into the data: "BK " prefixes are dropped from sound, style and pattern names.
Patterns longer than four bars (64 steps) keep their first four bars.

Usage: tools/drumkits/build_kits.py [source-commit]   (run from the repo root)
"""
import json, os, re, subprocess, sys

src = sys.argv[1] if len(sys.argv) > 1 else "be65819^"
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
app = os.path.join(root, "DAWBREAKER.swiftpm")
out = os.path.join(app, "Resources", "DrumKits")
old_res = "DAWBREAKER.swiftpm/Resources/BreakBoss"
old_kits = "DAWBREAKER.swiftpm/Stock/BreakBoss/BBFactoryKits.swift"

def show(path, binary=False):
    return subprocess.run(["git", "-C", root, "show", f"{src}:{path}"], capture_output=True, check=True,
                          text=not binary).stdout

def clean(name):
    name = re.sub(r"\bBK\b\s*", "", name).strip()
    return re.sub(r"\s+", " ", name)

manifest = json.loads(show(f"{old_res}/StockSamples/manifest.json"))
table = {}
for line in show(old_kits).splitlines():
    parts = line.split("|")
    if len(parts) == 10 and re.match(r"^[a-z0-9-]+$", parts[0]):
        table[parts[0]] = {"name": parts[1], "tab": parts[8], "genre": parts[9]}

kits, order = {}, []
for a in manifest["assignments"]:
    kid = a["kitID"]
    if kid not in kits:
        info = table.get(kid, {"name": kid.replace("-", " ").upper(), "tab": "OTHER", "genre": "OTHER"})
        kits[kid] = {"id": kid, "name": clean(info["name"]), "tab": info["tab"], "genre": info["genre"], "sounds": []}
        order.append(kid)
    kits[kid]["sounds"].append({"pad": a["pad"], "file": a["file"], "name": clean(a["displayName"])})
for k in kits.values():
    k["sounds"].sort(key=lambda s: s["pad"])
# The factory table's order first (genre by genre), then any others.
ranked = [k for k in table if k in kits] + [k for k in order if k not in table]

patterns = []
for p in json.loads(show(f"{old_res}/PatternBank.json"))["patterns"]:
    q = {"style": clean(p["style"]), "name": clean(p["name"]), "bpm": p["bpm"], "swing": p["swing"],
         "lanes": {k: v[:64] for k, v in p["lanes"].items()}}
    for key in ("shift", "swingLanes", "ghostChance"):
        if p.get(key):
            q[key] = p[key]
    patterns.append(q)

os.makedirs(os.path.join(out, "Samples"), exist_ok=True)
files = sorted({s["file"] for k in kits.values() for s in k["sounds"]})
for f in files:
    dest = os.path.join(out, "Samples", f)
    if not os.path.exists(dest):
        with open(dest, "wb") as fh:
            fh.write(show(f"{old_res}/StockSamples/{f}", binary=True))
with open(os.path.join(out, "DrumKits.json"), "w") as fh:
    json.dump({"version": 1, "kits": [kits[k] for k in ranked]}, fh, separators=(",", ":"))
with open(os.path.join(out, "DrumPatterns.json"), "w") as fh:
    json.dump({"version": 1, "patterns": patterns}, fh, separators=(",", ":"))
print(f"{len(ranked)} kits, {len(files)} sounds, {len(patterns)} patterns → {out}")
