#!/usr/bin/env python3
"""Builds the step sequencer's drum kits and patterns (Resources/DrumKits) from the drum machine's
kit table, sound manifest and pattern bank, read straight from that app's git repository at one commit.

  DrumKits.json     every kit: id, name, bank (VINTAGE / MODERN / TEXTURE / DRUM MACHINE ERA), genre tab,
                    genre, hidden flag, and its sounds (pad, file, name)
  DrumPatterns.json every pattern: style, name, tempo, swing and its lanes (one character a step)
  Samples/          the sound files the kits use (only those; files no kit uses any more are removed)

Sound organization (kept exactly as the source commit has it):
  - Acoustic drums (ac_*, va_*) are Vintage only: no Modern kit plays one.
  - The 13 live-drummer pattern styles are Vintage only (DrumKitLibrary.vintageStyles); the KIT menu
    leaves the live-drummer genres out of Modern (DrumKitLibrary.liveDrummerGenres).
  - Every WEST COAST kit outside Vintage plays only @prod.by.iiinfinite sounds (plus the Bay Area 808).
  - Vintage's TRAP / WEST COAST tabs are hidden (kept for old projects); its drum-machine-era genres
    form their own DRUM MACHINE ERA bank, listed only with Vintage, and play synthesized sounds
    (machine_era.py) instead of the source's samples.
The script checks those rules before it writes anything.

No product names go into the data: "BK " prefixes are dropped from sound, style and pattern names.
Patterns longer than four bars (64 steps) keep their first four bars.

DAWBREAKER's own one-shot kits and sounds (tools/drumkits/own_kits.json: the 28 "<STYLE> PACK A/B" kits
and every bke_* one-shot, stored in Samples/ as Apple Lossless .caf) are added after the source's kits
of the same bank and tab; their files are never fetched or removed. DrumKits.json "sounds" lists those
one-shots for the Library (Sounds), kit or not.

Usage (from the DAWBREAKER repo root):
  tools/drumkits/build_kits.py path/to/BreakBoss [commit]      (commit defaults to fe7f59d)
  Normally run through tools/drumkits/sync_breakboss.py, which records the commit and counts.
"""
import json, os, re, subprocess, sys

if len(sys.argv) < 2:
    sys.exit(__doc__)
repo = os.path.abspath(sys.argv[1])
requested = sys.argv[2] if len(sys.argv) > 2 else "fe7f59d"
src = subprocess.run(["git", "-C", repo, "rev-parse", "--verify", "--end-of-options", requested + "^{commit}"],
                     capture_output=True, check=True, text=True).stdout.strip()
if not re.fullmatch(r"[a-f0-9]{40,64}", src):
    sys.exit("Invalid source commit")
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
out = os.path.join(root, "DAWBREAKER.swiftpm", "Resources", "DrumKits")
app = "BreakBoss.swiftpm"
res = f"{app}/Resources"

def show(path, binary=False):
    return subprocess.run(["git", "-C", repo, "show", f"{src}:{path}"], capture_output=True, check=True,
                          text=not binary).stdout

def clean(name):
    name = re.sub(r"\bBK\b\s*", "", name).strip()
    return re.sub(r"\s+", " ", name)

# Kit rules from KitLibrary.swift at the source commit.
FAMILIES = ["TRAP", "WEST COAST", "SOUL & R&B", "BREAKS", "POP", "WORLD"]
VINTAGE_HIDDEN_FAMILIES = {"TRAP", "WEST COAST"}
MACHINE_ERA_GENRES = {"NEW JACK SWING", "DIGITAL DANCEHALL", "KWAITO", "2000S R&B", "80S POP"}
LIVE_DRUMMER_GENRES = {"ROCK", "POP ROCK", "LIVE ROCK", "SOFT ROCK", "ARENA ROCK", "LIVE SOUL"}
VINTAGE_STYLES = {"Neo Soul", "Dilla Time", "Boom Bap", "90s Rap", "70s Soul", "80s Breaks", "Rock",
                  "Vintage R&B", "Live Soul", "East Coast", "Lo-fi", "Live Pop", "World & Latin",
                  "Editions Vol 8 Vintage"}   # BreakBoss 5307642: Vol 8 is Vintage-only
BAY_AREA_808_STEM = "bb_808_d1_08"   # any audio format (the app may ship lossless-compressed files)

def sound_leaf(value):
    if not isinstance(value, str) or not value or value.startswith(".") or "/" in value or "\\" in value or any(ord(c)<32 or ord(c)==127 for c in value) or len(value.encode())>255:
        raise ValueError("Invalid sample filename")
    if os.path.splitext(value)[1].lower() not in {".wav",".caf",".aif",".aiff",".m4a",".flac",".mp3"}:
        raise ValueError("Invalid sample file type")
    return value

manifest = json.loads(show(f"{res}/StockSamples/manifest.json"))
for item in manifest["assignments"]:
    sound_leaf(item["file"])
BAY_AREA_808 = next((a["file"] for a in manifest["assignments"] if os.path.splitext(a["file"])[0] == BAY_AREA_808_STEM),
                    BAY_AREA_808_STEM + ".wav")
factory = show(f"{app}/FactoryKits.swift")
table = {}
for line in factory.splitlines():
    parts = line.split("|")
    if len(parts) == 10 and re.match(r"^[a-z0-9-]+$", parts[0]):
        table[parts[0]] = {"name": parts[1], "mode": parts[7], "tab": parts[8], "genre": parts[9]}
iiinfinite = set(re.search(r'iiinfiniteList = "([^"]*)"', factory).group(1).split())

sounds = {}
for a in manifest["assignments"]:
    sounds.setdefault(a["kitID"], []).append({"pad": a["pad"], "file": a["file"], "name": clean(a["displayName"])})

def bank(info):
    if info["mode"] == "vintage" and info["genre"] in MACHINE_ERA_GENRES:
        return "DRUM MACHINE ERA"
    return info["mode"].upper()

kits = {}
for kid, info in table.items():
    if kid not in sounds:
        continue
    k = {"id": kid, "name": clean(info["name"]), "bank": bank(info), "tab": info["tab"], "genre": info["genre"],
         "sounds": sorted(sounds[kid], key=lambda s: s["pad"])}
    if info["mode"] == "vintage" and info["tab"] in VINTAGE_HIDDEN_FAMILIES:
        k["hidden"] = True
    kits[kid] = k

# DAWBREAKER's own one-shot kits and sounds (kept through every build).
own = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "own_kits.json")))
for k in own["kits"]:
    assert k["id"] not in kits, f"the source now ships a kit with DAWBREAKER's own id {k['id']}"
    kits[k["id"]] = k
own_files = {sound_leaf(s["file"]) for s in own["sounds"]} | {sound_leaf(s["file"]) for k in own["kits"] for s in k["sounds"]}

# DRUM MACHINE ERA kits play synthesized sounds (machine_era.py), not the source's samples.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import machine_era
os.makedirs(os.path.join(out, "Samples"), exist_ok=True)
synthesized = machine_era.kits(os.path.join(out, "Samples"))
for kid, k in kits.items():
    if k["bank"] == "DRUM MACHINE ERA":
        assert kid in synthesized, f"no synthesized sounds for {kid}"
        k["sounds"] = synthesized[kid]
synth_files = {s["file"] for v in synthesized.values() for s in v}

# Browser order (KitLibrary.browserOrder): Modern, Vintage, Texture tab by tab, then DRUM MACHINE ERA,
# then the hidden kits (old projects only).
def rank(k):
    return FAMILIES.index(k["tab"]) if k["tab"] in FAMILIES else len(FAMILIES)
ordered = []
for b in ["MODERN", "VINTAGE", "TEXTURE"]:
    mine = [k for k in kits.values() if k["bank"] == b and not k.get("hidden")]
    ordered += [k for _, k in sorted(enumerate(mine), key=lambda e: (rank(e[1]), e[0]))]
ordered += [k for k in kits.values() if k["bank"] == "DRUM MACHINE ERA" and not k.get("hidden")]
ordered += [k for k in kits.values() if k.get("hidden")]

# Styles DAWBREAKER leaves out (tools/drumkits/dropped_styles.txt).
dropped_file = os.path.join(root, "tools", "drumkits", "dropped_styles.txt")
DROPPED = {l.strip() for l in open(dropped_file) if l.strip() and not l.startswith("#")} if os.path.exists(dropped_file) else set()
patterns = []
for p in json.loads(show(f"{res}/PatternBank.json"))["patterns"]:
    if p["style"] in DROPPED:
        continue
    q = {"style": clean(p["style"]), "name": clean(p["name"]), "bpm": p["bpm"], "swing": p["swing"],
         "lanes": {k: v[:64] for k, v in p["lanes"].items()}}
    for key in ("shift", "swingLanes", "ghostChance"):
        if p.get(key):
            q[key] = p[key]
    patterns.append(q)

# The organization rules, checked before anything is written.
def acoustic(f): return f.startswith("ac_") or f.startswith("va_")
bad = [k["id"] for k in ordered if k["bank"] == "MODERN" and any(acoustic(s["file"]) for s in k["sounds"])]
assert not bad, f"Modern kits with acoustic sounds: {bad[:5]}"
bad = [k["id"] for k in ordered if k["bank"] == "VINTAGE" and not k.get("hidden")
       and not all(acoustic(s["file"]) for s in k["sounds"])]
assert not bad, f"Vintage kits with non-acoustic sounds: {bad[:5]}"
bad = [(k["id"], s["file"]) for k in ordered if k["tab"] == "WEST COAST" and k["bank"] != "VINTAGE"
       for s in k["sounds"] if s["file"] not in iiinfinite and s["file"] != BAY_AREA_808]
assert not bad, f"West Coast kits with other sounds: {bad[:5]}"
bad = [(k["id"], s["file"]) for k in ordered if k["bank"] == "DRUM MACHINE ERA" for s in k["sounds"] if s["file"] not in synth_files]
assert not bad, f"Drum Machine Era kits with sampled sounds: {bad[:5]}"
styles = {p["style"] for p in patterns}
assert VINTAGE_STYLES <= styles, f"missing styles: {VINTAGE_STYLES - styles}"

os.makedirs(os.path.join(out, "Samples"), exist_ok=True)
files = sorted({s["file"] for k in ordered for s in k["sounds"]})
# The kits name every sound "<name>.wav"; since BreakBoss 1014474 the app stores them as Apple Lossless
# "<name>.caf" (same audio). Each is copied as the file the app stores; DrumKitLibrary.sampleURL reads
# the .caf for a .wav name.
stored_names = set(os.path.basename(p) for p in subprocess.run(
    ["git", "-C", repo, "ls-tree", "--name-only", src, f"{res}/StockSamples/"], capture_output=True, check=True, text=True).stdout.split())
def stored(f):
    caf = os.path.splitext(f)[0] + ".caf"
    return f if f in stored_names or caf not in stored_names else caf
on_disk = set()
for f in sorted(own_files):
    name = os.path.splitext(f)[0] + ".caf"
    assert os.path.exists(os.path.join(out, "Samples", name)), f"own sound missing: {name}"
    on_disk.add(name)
for f in files:
    if f in synth_files or f in own_files:
        on_disk.add(f)
        continue
    name = stored(f)
    on_disk.add(name)
    dest = os.path.join(out, "Samples", sound_leaf(name))
    if os.path.islink(dest): raise ValueError("Symlink sample destination")
    data = show(f"{res}/StockSamples/{name}", binary=True)
    if not os.path.exists(dest) or open(dest, "rb").read() != data:
        with open(dest, "wb") as fh:
            fh.write(data)
removed = [f for f in os.listdir(os.path.join(out, "Samples")) if f not in on_disk]
for f in removed:
    os.remove(os.path.join(out, "Samples", f))
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "west_coast_sounds.txt"), "w") as fh:
    fh.write("# The only sound files West Coast / Bay Area kits outside Vintage may play (@prod.by.iiinfinite folders,\n"
             "# plus the Bay Area 808). Written by build_kits.py; read by check.py.\n")
    fh.write("\n".join(sorted(iiinfinite | {BAY_AREA_808})) + "\n")
with open(os.path.join(out, "DrumKits.json"), "w") as fh:
    json.dump({"version": 2, "kits": ordered, "sounds": [{"file": s["file"], "name": s["name"]} for s in own["sounds"]]},
              fh, separators=(",", ":"))
with open(os.path.join(out, "DrumPatterns.json"), "w") as fh:
    json.dump({"version": 1, "patterns": patterns}, fh, separators=(",", ":"))
print(f"{len(ordered)} kits, {len(files)} sounds ({len(removed)} removed), {len(patterns)} patterns → {out}")
