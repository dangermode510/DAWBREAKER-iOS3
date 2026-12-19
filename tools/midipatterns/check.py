#!/usr/bin/env python3
"""Checks the factory MIDI patterns (Resources/MIDIPatterns) file by file.

  - the index (MIDIPatterns.json) and the folder hold exactly the same files: none missing, none
    left over from an older pack
  - 8,000 chord loops, 80 genres of 100 each, genres listed A to Z, unique ids, titles and names
  - every file reads back: 480 PPQ, one track named as the index lists it, tempo and 4/4 as listed,
    notes, no hung notes, no same-pitch overlaps, nothing past the last bar, the track ends on the
    last bar line (the app's clip then loops at the full length)
  - every key's mode is one the app's degree line can read (major, minor, dorian)
  - no two files share the same note-on pattern (start tick, pitch)
Usage: tools/midipatterns/check.py
"""

import json
import os
import sys
from collections import Counter

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)

import import_pack  # noqa: E402
import smf  # noqa: E402

folder = import_pack.DEFAULT_OUT
fails = []


def fail(msg):
    fails.append(msg)


index = json.load(open(os.path.join(folder, import_pack.INDEX), encoding="utf-8"))
pats = index["patterns"]
listed = {p["file"] for p in pats}
present = {f for f in os.listdir(folder) if f != import_pack.INDEX}
for f in sorted(present - listed)[:5]:
    fail("%s is in the folder but not the index (an old pattern left behind?)" % f)
for f in sorted(listed - present)[:5]:
    fail("%s is listed but missing" % f)

if len(pats) != 8000:
    fail("%d patterns, expected 8,000" % len(pats))
genres = index["genres"]
if len(genres) != 80:
    fail("%d genres, expected 80" % len(genres))
if genres != sorted(genres, key=str.lower):
    fail("genres are not listed A to Z")
per = Counter(p["genre"] for p in pats)
for g in genres:
    if per[g] != 100:
        fail("%s has %d patterns, expected 100" % (g, per[g]))
if set(per) != set(genres):
    fail("patterns name genres the index doesn't list: %s" % sorted(set(per) - set(genres)))
for field in ("id", "title", "file"):
    dupes = [v for v, n in Counter(p[field] for p in pats).items() if n > 1]
    if dupes:
        fail("%d repeated %ss, e.g. %s" % (len(dupes), field, dupes[0]))

modes = Counter(p["key"].split(" ", 1)[1] for p in pats)
for m in modes:
    if m not in ("major", "minor", "dorian"):
        fail("mode %r has no degree line in the app" % m)

onsets = {}
for p in pats:
    name = p["file"]
    if p["part"] != "Chords" or p["beatsPerBar"] != 4 or p["bars"] not in (4, 8) or not p["chords"]:
        fail("%s: index entry not a 4 or 8 bar 4/4 chord loop" % name)
    with open(os.path.join(folder, name), "rb") as f:
        ppq, fmt, tracks = smf.read(f.read())
    if ppq != smf.PPQ:
        fail("%s: %d PPQ" % (name, ppq))
    metas = {}
    for t in tracks:
        metas.update(t["meta"])
    tempo = 60_000_000 / int.from_bytes(metas[0x51], "big") if 0x51 in metas else None
    if tempo is None or abs(tempo - p["bpm"]) > 0.01:
        fail("%s: tempo %s, listed %d" % (name, tempo, p["bpm"]))
    if metas.get(0x58, b"")[:2] != bytes([4, 2]):
        fail("%s: not in 4/4" % name)
    named = [t["name"] for t in tracks if t["notes"]]
    if named != p["tracks"]:
        fail("%s: tracks %s, listed %s" % (name, named, p["tracks"]))
    end = p["bars"] * 4 * ppq
    notes = [n for t in tracks for n in t["notes"]]
    if not notes:
        fail("%s: no notes" % name)
    if any(t["hung"] or t["overlaps"] for t in tracks):
        fail("%s: hung or overlapping notes" % name)
    if any(n[1] > end for n in notes):
        fail("%s: a note runs past bar %d" % (name, p["bars"]))
    if any(t["end"] != end for t in tracks if t["notes"]):
        fail("%s: the track doesn't end on the last bar line" % name)
    shape = tuple(sorted((n[0], n[2]) for n in notes))
    if shape in onsets:
        fail("%s plays the same notes as %s" % (name, onsets[shape]))
    onsets[shape] = name

if fails:
    for f in fails[:40]:
        print("  FAIL " + f)
    print("midi patterns: %d problems" % len(fails))
    sys.exit(1)
print("midi patterns: %d files, %d genres, modes %s, ok" % (len(pats), len(genres), dict(modes)))
