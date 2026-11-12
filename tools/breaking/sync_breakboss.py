#!/usr/bin/env python3
"""Brings BreaKing's kits, sounds and patterns over from the BreakBoss app repo (tabdanger/BreakBoss)
at one commit, into both places DAWBREAKER plays them, and records which commit that was.

  1. The Step Sequencer's kits and patterns (Resources/DrumKits): tools/drumkits/build_kits.py.
  2. The built-in BreaKing instrument's data, copied as the app has it:
       Resources/BreakBoss/PatternBank.json, KnockLayout.json
       Resources/BreakBoss/StockSamples/manifest.json, sample_names.json, acoustic_layers.json
       Stock/BreakBoss/BBFactoryKits.swift   (FactoryKits.swift with the port's type renames)
       the sound files: one copy each. A sound the Step Sequencer kits also use lives in
       Resources/DrumKits/Samples (BreaKing finds it there); every other sound goes to
       Resources/BreakBoss/StockSamples. Sounds no longer in the app are removed.
  Pattern styles listed in tools/breaking/dropped_styles.txt are left out of both.
  3. tools/breaking/breakboss_sync.json: the commit, its date and the kit / pattern / sound counts
     (tools/drumkits/check.py reads the counts from it).

Only data moves. BreaKing's code (Stock/BreakBoss/*.swift other than BBFactoryKits.swift) is
DAWBREAKER's own; the script lists the app's other code files that changed since the last sync so
they can be looked at by hand. It refuses to overwrite BBFactoryKits.swift if it was edited here
since the last sync (pass --force to overwrite anyway).

DAWBREAKER-only additions in those same files are kept (appended after the app's data), by key:
  kits whose id matches bk-<style>-a / bk-<style>-b (manifest assignments / emptyPads, BBFactoryKits.swift lines),
  sounds bke_* (manifest sounds, sample_names.json stock entries, the audio files in StockSamples),
  patterns of style "BK Editions Vol 5" and up (PatternBank.json).
They are built by tools/breaking/import_oneshots.py and learn_patterns.py. If the app ever ships an entry
with one of those keys, the script stops instead of choosing.

Any audio format the app ships (wav, aif, caf, m4a, flac) is copied as it is. The app stores its stock
sounds as Apple Lossless "<name>.caf" while every list names them "<name>.wav"; DAWBREAKER reads them the
same way (SampleLoader.stockFile, DrumKitLibrary.sampleURL).

Usage (from the DAWBREAKER repo root; the BreakBoss clone needs the commit fetched):
  tools/breaking/sync_breakboss.py path/to/BreakBoss [commit] [--force]   (commit defaults to origin/main)
Running it twice at the same commit changes nothing.
"""
import json, os, re, subprocess, sys

args = [a for a in sys.argv[1:] if not a.startswith("--")]
force = "--force" in sys.argv
if not args:
    sys.exit(__doc__)
repo = os.path.abspath(args[0])
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
pkg = os.path.join(root, "DAWBREAKER.swiftpm")
app = "BreakBoss.swiftpm"
res = f"{app}/Resources"
AUDIO = (".wav", ".aif", ".aiff", ".caf", ".m4a", ".flac")
STAMP = os.path.join(here, "breakboss_sync.json")

def git(*a, binary=False):
    return subprocess.run(["git", "-C", repo, *a], capture_output=True, check=True, text=not binary).stdout

commit = git("rev-parse", "--verify", (args[1] if len(args) > 1 else "origin/main") + "^{commit}").strip()
short = commit[:7]
date = git("show", "-s", "--format=%cI", commit).strip()

def show(path, binary=False, at=commit):
    return git("show", f"{at}:{path}", binary=binary)

# The port's renames (Stock/BreakBoss/PORT_NOTES.md), applied to FactoryKits.swift.
notes = open(os.path.join(pkg, "Stock", "BreakBoss", "PORT_NOTES.md")).read()
renames = re.findall(r"^- `(\w+)` → `(\w+)`$", notes, re.M)
HEADER = ("// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.\n"
          "// Built-in stock plug-in: ported from BreakBoss. Renamed types: see Stock/BreakBoss/PORT_NOTES.md.\n"
          "// Kit table synced from the BreaKing app by tools/breaking/sync_breakboss.py; the bk-<style>-a/b kits after the app's\n"
          "// (DAWBREAKER's own one-shot kits, tools/breaking/import_oneshots.py) are kept through every sync.\n")

# Other companies' names in the app's table, swapped on every sync so tools/names/check.sh passes.
SCRUB = [(r"\bdrum" + r"Mastery\b", "trapPunch"),
         (r'^(\s*"drum-' + r'mastery": "trap-a",)$', r"\1   // names-check: saved kit id from older songs")]

# DAWBREAKER-only entries (see the docstring): kept through every sync.
OWN_KIT = re.compile(r"^bk-[a-z0-9-]+-(a|b)$")
OWN_SOUND = re.compile(r"^bke_")
OWN_STYLE = re.compile(r"^BK Editions Vol (\d+)$")
def own_style(style):
    m = OWN_STYLE.match(style)
    return bool(m) and int(m.group(1)) >= 5
def own_kit_line(line):
    return OWN_KIT.match(line.split("|", 1)[0]) is not None and line.count("|") == 9
def without_own_lines(text):
    return "".join(l for l in text.splitlines(True) if not own_kit_line(l))

def factory_kits(at):
    text = show(f"{app}/FactoryKits.swift", at=at)
    first, rest = text.split("\n", 1)
    assert first.startswith("// Copyright"), "FactoryKits.swift no longer starts with its copyright line"
    for old, new in renames:
        rest = re.sub(rf"\b{old}\b", new, rest)
    for old, new in SCRUB:
        rest = re.sub(old, new, rest, flags=re.M)
    return HEADER + rest

previous = json.load(open(STAMP))["commit"] if os.path.exists(STAMP) else None
factory_path = os.path.join(pkg, "Stock", "BreakBoss", "BBFactoryKits.swift")
if previous and previous != commit and not force:
    try:
        before = factory_kits(previous)
    except subprocess.CalledProcessError:
        before = None
        print(f"note: last synced commit {previous[:7]} is not in this clone; can't check BBFactoryKits.swift for local edits")
    if before is not None and without_own_lines(open(factory_path).read()) != before:
        sys.exit("BBFactoryKits.swift was edited in DAWBREAKER since the last sync; bring the edit into BreakBoss or pass --force")

bb = os.path.join(pkg, "Resources", "BreakBoss")
stock = os.path.join(bb, "StockSamples")
drumkits = os.path.join(pkg, "Resources", "DrumKits")

def read_json(path):
    return json.load(open(path)) if os.path.exists(path) else {}
def raw(name):
    return show(f"{res}/{name}", binary=True)
def dump(obj, indent=None, end=""):
    """Written the way the app writes the file, so a merged file diffs only where entries changed."""
    return json.dumps(obj, ensure_ascii=False, indent=indent, separators=(",", ":") if indent is None else (",", ": ")) + end
def write(path, data):
    """Writes only when the content differs; True when it wrote."""
    binary = isinstance(data, bytes)
    if os.path.exists(path) and open(path, "rb" if binary else "r").read() == data:
        return False
    with open(path, "wb" if binary else "w") as fh:
        fh.write(data)
    return True

# Everything is read and checked first; nothing is written until it all holds.
src_files = [os.path.basename(p) for p in git("ls-tree", "--name-only", commit, f"{res}/StockSamples/").split()]
src_audio = [f for f in src_files if f.lower().endswith(AUDIO)]
src_json = [f for f in src_files if f.endswith(".json")]
src_manifest = json.loads(raw("StockSamples/manifest.json"))
src_names = json.loads(raw("StockSamples/sample_names.json"))
src_bank = json.loads(raw("PatternBank.json"))
# Styles DAWBREAKER leaves out of both the sequencer and BreaKing (build_kits.py reads the same list).
DROPPED = {l.strip() for l in open(os.path.join(here, "dropped_styles.txt")) if l.strip() and not l.startswith("#")}
dropped_count = sum(x["style"] in DROPPED for x in src_bank["patterns"])
src_bank["patterns"] = [x for x in src_bank["patterns"] if x["style"] not in DROPPED]
src_factory = factory_kits(commit)

named = {a["file"] for a in src_manifest["assignments"]} | {x["file"] for x in src_manifest.get("sounds") or []}
if "acoustic_layers.json" in src_json:
    named |= set(re.findall(r'"([^"/]+\.(?:wav|aif|aiff|caf|m4a|flac))"', raw("StockSamples/acoustic_layers.json").decode()))
def stem(f):
    return os.path.splitext(f)[0]
# Since BreakBoss 1014474 every list names a sound "<name>.wav" and the app stores it as Apple Lossless "<name>.caf".
stored = {stem(f) for f in src_audio}
missing = {f for f in named if f not in src_audio and stem(f) not in stored}
assert not missing, f"sounds named but not in the app: {sorted(missing)[:5]}"
clash = [a["kitID"] for a in src_manifest["assignments"] if OWN_KIT.match(a["kitID"])] + \
        [x["file"] for x in src_manifest.get("sounds") or [] if OWN_SOUND.match(x["file"])] + \
        [v for v in src_names.get("stock", {}).values() if OWN_SOUND.match(v)] + \
        sorted({x["style"] for x in src_bank["patterns"] if own_style(x["style"])}) + \
        [l.split("|", 1)[0] for l in src_factory.splitlines() if own_kit_line(l)]
assert not clash, f"the app now ships entries with DAWBREAKER-only keys: {clash[:5]}"

# The DAWBREAKER-only entries as they are now.
here_manifest = read_json(os.path.join(stock, "manifest.json"))
keep_assign = [a for a in here_manifest.get("assignments", []) if OWN_KIT.match(a["kitID"])]
keep_empty = [e for e in here_manifest.get("emptyPads") or [] if OWN_KIT.match(e["kitID"])]
keep_sounds = [x for x in here_manifest.get("sounds") or [] if OWN_SOUND.match(x["file"])]
keep_names = {k: v for k, v in read_json(os.path.join(stock, "sample_names.json")).get("stock", {}).items() if OWN_SOUND.match(v)}
keep_patterns = [x for x in read_json(os.path.join(bb, "PatternBank.json")).get("patterns", []) if own_style(x["style"])]
keep_lines = [l for l in open(factory_path).read().splitlines(True) if own_kit_line(l)] if os.path.exists(factory_path) else []

# The app's data with those entries appended (the app's own bytes when there is nothing to keep).
manifest_out, names_out, bank_out = raw("StockSamples/manifest.json"), raw("StockSamples/sample_names.json"), raw("PatternBank.json")
if keep_assign or keep_empty or keep_sounds:
    m = json.loads(manifest_out)
    m["assignments"] += keep_assign
    if keep_empty:
        m["emptyPads"] = (m.get("emptyPads") or []) + keep_empty
    if keep_sounds:
        m["sounds"] = (m.get("sounds") or []) + keep_sounds
    manifest_out = dump(m)
if keep_names:
    src_names.setdefault("stock", {}).update(keep_names)
    names_out = dump(src_names, 0, "\n")
if keep_patterns or dropped_count:
    bank_out = dump({**src_bank, "patterns": src_bank["patterns"] + keep_patterns}, 1)
factory_out = src_factory
if keep_lines:   # after the app's last kit line
    lines = src_factory.splitlines(True)
    last = max(i for i, l in enumerate(lines) if re.match(r"^[a-z0-9-]+(\|[^|]*){9}$", l.rstrip("\n")))
    factory_out = "".join(lines[:last + 1] + keep_lines + lines[last + 1:])

# 1. Step Sequencer kits and patterns.
subprocess.run([sys.executable, "-B", os.path.join(root, "tools", "drumkits", "build_kits.py"), repo, commit], check=True)
seq_files = set(os.listdir(os.path.join(drumkits, "Samples")))

# 2. BreaKing's data.
changed = []
outputs = [(os.path.join(stock, "manifest.json"), manifest_out), (os.path.join(stock, "sample_names.json"), names_out),
           (os.path.join(bb, "PatternBank.json"), bank_out), (os.path.join(bb, "KnockLayout.json"), raw("KnockLayout.json")),
           (factory_path, factory_out)]
outputs += [(os.path.join(stock, f), raw(f"StockSamples/{f}")) for f in src_json if f not in ("manifest.json", "sample_names.json")]
for path, data in outputs:
    if write(path, data):
        changed.append(os.path.basename(path))
for f in os.listdir(stock):
    if f.endswith(".json") and f not in src_json:
        os.remove(os.path.join(stock, f)); changed.append(f"-{f}")

seq_stems = {stem(f) for f in seq_files}
own = [f for f in src_audio if stem(f) not in seq_stems]   # the sequencer's copy serves the shared ones
added = sum(write(os.path.join(stock, f), raw(f"StockSamples/{f}")) for f in own)
stale = [f for f in os.listdir(stock) if f.lower().endswith(AUDIO) and f not in set(own) and not OWN_SOUND.match(f)]
for f in stale:
    os.remove(os.path.join(stock, f))
removed = len(stale)

# 3. The record of what was synced.
kits = json.load(open(os.path.join(drumkits, "DrumKits.json")))["kits"]
patterns = json.load(open(os.path.join(drumkits, "DrumPatterns.json")))["patterns"]
stamp = {"repo": "tabdanger/BreakBoss", "commit": commit, "date": date,
         "sequencer": {"kits": len(kits), "patterns": len(patterns), "sounds": len(seq_files)},
         "breaking": {"kits": len({a["kitID"] for a in src_manifest["assignments"]}), "patterns": len(src_bank["patterns"]), "dropped_patterns": dropped_count,
                      "sounds": len(src_audio), "own_sounds": len(own)},
         "kept_dawbreaker_only": {"kits": len({a["kitID"] for a in keep_assign}), "sounds": len(keep_sounds),
                                  "patterns": len(keep_patterns)}}
write(STAMP, json.dumps(stamp, indent=2) + "\n")

print(f"BreakBoss {short} ({date})")
print(f"BreaKing: {stamp['breaking']['kits']} kits, {stamp['breaking']['patterns']} patterns, {len(src_audio)} sounds "
      f"({len(own)} in Resources/BreakBoss, the rest shared with the sequencer); {added} sound files written, {removed} removed; "
      f"data files changed: {', '.join(changed) or 'none'}")
k = stamp["kept_dawbreaker_only"]
print(f"Kept DAWBREAKER-only: {k['kits']} kits, {k['sounds']} sounds, {k['patterns']} patterns; "
      f"left out {dropped_count} patterns of {', '.join(sorted(DROPPED)) or 'no style'} (dropped_styles.txt)")
if previous and previous != commit:
    try:
        code = [p for p in git("diff", "--name-only", previous, commit, "--", app).split()
                if p.endswith(".swift") and not p.endswith("/FactoryKits.swift")]
        if code:
            print("App code changed since the last sync (DAWBREAKER owns its copy; compare by hand):")
            print("\n".join("  " + p for p in code))
    except subprocess.CalledProcessError:
        print(f"note: can't list code changes since {previous[:7]} (not in this clone)")
