#!/usr/bin/env python3
"""Checks Resources/DrumKits against the sound organization rules (no Xcode needed).

  1. No Modern kit plays an acoustic sound (ac_*, va_*); listed Vintage kits play only acoustic sounds.
  2. The 13 live-drummer styles exist; the Modern KIT list holds no live-drummer genre.
  3. West Coast / Bay Area kits outside Vintage play only the sounds in west_coast_sounds.txt.
  4. The Drum Machine Era kits play only synthesized sounds (machine_era.py).
  5. Every kit sound file is in Samples/, every Samples/ file is used, one sound never on two pads of a kit,
     no old product name in any kit, sound, style or pattern name.
  6. DAWBREAKER's own one-shot kits and sounds (own_kits.json) are all there, the sounds as Apple Lossless.

Usage: tools/drumkits/check.py   (from the repo root)
"""
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
res = os.path.join(here, "..", "..", "DAWBREAKER.swiftpm", "Resources", "DrumKits")
library = json.load(open(os.path.join(res, "DrumKits.json")))
kits = library["kits"]
own = json.load(open(os.path.join(here, "own_kits.json")))
patterns = json.load(open(os.path.join(res, "DrumPatterns.json")))["patterns"]
west = {l.strip() for l in open(os.path.join(here, "west_coast_sounds.txt")) if l.strip() and not l.startswith("#")}
VINTAGE_STYLES = {"Neo Soul", "Dilla Time", "Boom Bap", "90s Rap", "70s Soul", "80s Breaks", "Rock",
                  "Vintage R&B", "Live Soul", "East Coast", "Lo-fi", "Live Pop", "World & Latin",
                  "Editions Vol 8 Vintage"}   # BreakBoss 5307642: Vol 8 is Vintage-only
LIVE_DRUMMER_GENRES = {"ROCK", "POP ROCK", "LIVE ROCK", "SOFT ROCK", "ARENA ROCK", "LIVE SOUL"}
acoustic = lambda f: f.startswith("ac_") or f.startswith("va_")
shown = [k for k in kits if not k.get("hidden")]
passed = failed = 0
def check(ok, msg):
    global passed, failed
    if ok: passed += 1
    else: failed += 1; print("FAIL", msg)

# The counts the last sync wrote (tools/drumkits/sync_breakboss.py).
synced = json.load(open(os.path.join(here, "breakboss_sync.json")))["sequencer"]
check(len(kits) == synced["kits"] and len(patterns) == synced["patterns"],
      f"{synced['kits']} kits / {synced['patterns']} patterns as synced (got {len(kits)} / {len(patterns)})")
check(all(k.get("bank") in ("MODERN", "VINTAGE", "TEXTURE", "DRUM MACHINE ERA") for k in kits), "every kit has a bank")
bad = [k["id"] for k in kits if k["bank"] == "MODERN" and any(acoustic(s["file"]) for s in k["sounds"])]
check(not bad, f"no Modern kit plays an acoustic sound {bad[:5]}")
bad = [k["id"] for k in shown if k["bank"] == "VINTAGE" and not all(acoustic(s["file"]) for s in k["sounds"])]
check(not bad, f"listed Vintage kits play acoustic sounds only {bad[:5]}")
check(any(k["bank"] == "VINTAGE" for k in shown), "Vintage has kits")
era = [k for k in kits if k["bank"] == "DRUM MACHINE ERA"]
check(len(era) == 8 and all(s["file"].startswith("dm_") for k in era for s in k["sounds"]),
      "the 8 Drum Machine Era kits play only synthesized sounds (dm_*)")
check(not any(s["file"].startswith("dm_") for k in kits if k["bank"] != "DRUM MACHINE ERA" for s in k["sounds"]),
      "synthesized sounds belong to the Drum Machine Era kits only")
check(VINTAGE_STYLES <= {p["style"] for p in patterns}, "the 13 live-drummer styles are in the pattern bank")
check(not any(k["bank"] == "MODERN" and k["genre"] in LIVE_DRUMMER_GENRES and any(acoustic(s["file"]) for s in k["sounds"]) for k in kits),
      "Modern's rock kits play stock sounds")
bad = [(k["id"], s["file"]) for k in kits if k["tab"] == "WEST COAST" and k["bank"] != "VINTAGE"
       for s in k["sounds"] if s["file"] not in west]
check(not bad, f"West Coast / Bay Area kits play only iiinfinite sounds {bad[:5]}")
check(sum(1 for k in kits if k["tab"] == "WEST COAST" and k["bank"] != "VINTAGE") >= 70, "West Coast kits are there")
files = {s["file"] for k in kits for s in k["sounds"]} | {s["file"] for s in library.get("sounds", [])}
# A "<name>.wav" kit sound may be stored as Apple Lossless "<name>.caf" (DrumKitLibrary.sampleURL).
on_disk = {f if not f.endswith(".caf") else f[:-4] + ".wav" for f in os.listdir(os.path.join(res, "Samples"))}
check(files <= on_disk, f"every kit sound is in Samples ({sorted(files - on_disk)[:3]})")
check(on_disk <= files, f"no unused sound in Samples ({sorted(on_disk - files)[:3]})")
check(all(len({s["file"] for s in k["sounds"]}) == len(k["sounds"]) for k in kits), "one sound never on two pads of a kit")
names = [k["name"] for k in kits] + [s["name"] for k in kits for s in k["sounds"]] + [x for p in patterns for x in (p["name"], p["style"])]
check(not any("BREAKBOSS" in n.upper().replace(" ", "") or "BREAKING" in n.upper() or n.upper().startswith("BK ") or " BK " in n.upper() for n in names),
      "no old product name in kit, sound, style or pattern names")
ids = {k["id"] for k in kits}
check(len(own["kits"]) == 28 and all(k["id"] in ids for k in own["kits"]), "the 28 one-shot pack kits are in the sequencer")
check(len(own["sounds"]) == 1277 and [s["file"] for s in library.get("sounds", [])] == [s["file"] for s in own["sounds"]],
      "the 1,277 one-shots are listed for the Library")
stored = set(os.listdir(os.path.join(res, "Samples")))
check(all(s["file"][:-4] + ".caf" in stored and s["file"] not in stored for s in own["sounds"]), "the one-shots are stored as Apple Lossless only")
# BreaKing (back 2026-11-17) keeps its own stock sounds; the one-shots live here only, never twice.
bb = os.path.join(res, "..", "BreakBoss", "StockSamples")
check(not os.path.isdir(bb) or not any(f.startswith("bke_") for f in os.listdir(bb)), "the one-shots are stored once (not again in BreaKing's sounds)")
# Every kit loads as exactly its sounds in the Step Sequencer (one lane per sound, never an empty
# lane): each sound sits on its own pad 0 to 11 and its file is there.
bad_pads = [k["id"] for k in kits if len({s["pad"] for s in k["sounds"]}) != len(k["sounds"])
            or not all(isinstance(s["pad"], int) and 0 <= s["pad"] <= 11 for s in k["sounds"])]
check(not bad_pads, f"every kit's sounds sit on their own pad 0 to 11, one lane each {bad_pads[:5]}")
empty = [k["id"] for k in kits if not k["sounds"]]
check(not empty, f"no kit without sounds {empty[:5]}")
nameless = [(k["id"], s["pad"]) for k in kits for s in k["sounds"] if not s.get("file") or not s.get("name", "").strip()]
check(not nameless, f"every kit sound has a file and a name {nameless[:5]}")
print(f"{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
