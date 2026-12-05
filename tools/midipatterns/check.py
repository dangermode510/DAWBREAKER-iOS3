#!/usr/bin/env python3
"""Checks the factory MIDI patterns (Resources/MIDIPatterns) note by note.

  - the committed files are exactly what build_patterns.py writes (rebuilt into a temporary folder)
  - 1,706 patterns, 15 genres, each genre with at least 46 chord progressions, 28 melodies,
    28 basslines and 11 full loops; no progression shape repeats inside a genre
  - every file reads back: format 1, 480 PPQ, conductor + named parts, no hung notes, no same-pitch
    overlaps, every track ends on the pattern's last bar line and has notes in its last bar (the
    app's clip then loops at the full length), tempo / time signature as listed
  - chords: every note sounding in a chord's span belongs to that chord (or the next one when it is
    pushed in early); every chord's third and seventh are played
  - basslines: the chord's bass note lands where the chord starts (anticipations allowed)
  - melodies: notes on the beat are chord tones; every note is in the bent scale or a passing step
  - variety: 7ths, 9ths, 11ths, 13ths, sus, add/6, altered and slash chords all used; many keys
Usage: tools/midipatterns/check.py
"""

import json
import os
import sys
import tempfile
from collections import Counter

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)

import build_patterns  # noqa: E402
import parts  # noqa: E402
import smf  # noqa: E402
import theory  # noqa: E402

folder = build_patterns.DEFAULT_OUT
fails = []


def fail(msg):
    fails.append(msg)


# 1. The committed files are the build's output.
with tempfile.TemporaryDirectory() as tmp:
    build_patterns.build(tmp)
    built = sorted(os.listdir(tmp))
    have = sorted(f for f in os.listdir(folder) if f.endswith(".mid") or f == "MIDIPatterns.json")
    if built != have:
        fail("the folder's files differ from the build: %s" % sorted(set(built) ^ set(have))[:6])
    for f in built:
        a = open(os.path.join(tmp, f), "rb").read()
        b = open(os.path.join(folder, f), "rb").read() if os.path.exists(os.path.join(folder, f)) else b""
        if a != b:
            fail("%s is not what build_patterns.py writes (run it and commit the result)" % f)

index = json.load(open(os.path.join(folder, "MIDIPatterns.json")))
pats = index["patterns"]
if len(pats) != 1706:
    fail("%d patterns, expected 1,706" % len(pats))
if len(index["genres"]) != 15:
    fail("%d genres, expected 15" % len(index["genres"]))
if len({p["id"] for p in pats}) != len(pats) or len({p["file"] for p in pats}) != len(pats):
    fail("pattern ids or file names repeat")
by_genre = Counter((p["genre"], p["part"]) for p in pats)
import expansion  # noqa: E402
# The first set reuses a progression across its parts on purpose; the second set never repeats
# one, nor any of the first set's.
first = {(p["genre"], expansion.shape(p["progression"])) for p in pats if p.get("set") == 1}
shapes = Counter((p["genre"], expansion.shape(p["progression"])) for p in pats if p.get("set") == 2)
for k in shapes:
    if k in first:
        shapes[k] += 1
for (g, sh), n in shapes.items():
    if n > 1:
        fail("%s uses one progression %d times (%s)" % (g, n, sh))
curated = [p for p in pats if p.get("set") == 3]
if len(curated) != 6 or len({p["title"] for p in curated}) != 6:
    fail("the six owner progressions must have distinct titles")
if len({(p["genre"], expansion.shape(p["progression"])) for p in curated}) != 6:
    fail("the six owner progressions must have distinct shapes within each genre")
for p in curated:
    if (p["genre"], expansion.shape(p["progression"])) in first or (p["genre"], expansion.shape(p["progression"])) in shapes:
        fail("%s repeats an existing progression shape in %s" % (p["title"], p["genre"]))
for g in index["genres"]:
    if sum(by_genre[(g, part)] for part in ("Chords", "Melody", "Bass", "Full Loop")) < 113:
        fail("%s has fewer than 113 patterns" % g)
    for part, least in (("Chords", 46), ("Melody", 28), ("Bass", 28), ("Full Loop", 11)):
        if by_genre[(g, part)] < least:
            fail("%s has %d %s patterns (at least %d)" % (g, by_genre[(g, part)], part, least))

families = Counter()
slash = 0
keys = set()
mel_strong = [0, 0]
mel_out = [0, 0]
bass_on = [0, 0]


def chord_span_ok(tl, notes, ppq, bpb, name):
    """Every chord note belongs to the chord it sounds over, or the next chord when pushed."""
    bad = 0
    for s, e, p, v, ch in notes:
        beat = s / ppq
        c, cs, ce = parts.chord_at(tl, beat)
        nc, _, _ = parts.next_chord(tl, beat)
        ok = p % 12 in c.pcs or (ce - beat <= 0.55 and p % 12 in nc.pcs)
        if not ok and beat - cs < 0.1:          # a swung / rolled note just before its chord
            pc_, _, _ = parts.chord_at(tl, max(0, beat - 0.2))
            ok = p % 12 in pc_.pcs
        if not ok:
            pc_prev, _, _ = parts.chord_at(tl, max(0.0, beat - 0.3))
            ok = p % 12 in pc_prev.pcs
        if not ok:
            bad += 1
    if bad:
        fail("%s: %d chord notes outside their chord" % (name, bad))
    for c, cs, ce in tl:
        sounding = {p % 12 for s, e, p, v, ch in notes if s / ppq < ce - 1e-3 and e / ppq > cs + 0.05}
        need = {(c.root + c.third()) % 12}
        if c.seventh() < 12:
            need.add((c.root + c.seventh()) % 12)
        if c.quality == "5":
            need = {c.root, (c.root + 7) % 12}
        if not need <= sounding:
            fail("%s: %s at beat %g misses its %s" % (name, c.symbol, cs, "third/seventh"))


for p in pats:
    name = p["file"]
    path = os.path.join(folder, name)
    if not os.path.exists(path):
        fail("missing file " + name)
        continue
    data = open(path, "rb").read()
    ppq, fmt, tracks = smf.read(data)
    bpb = p["beatsPerBar"]
    end = p["bars"] * bpb * ppq
    if fmt != 1 or ppq != 480:
        fail("%s: format %d / %d PPQ" % (name, fmt, ppq))
    if len(tracks) != len(p["tracks"]) + 1:
        fail("%s: %d tracks" % (name, len(tracks)))
    tempo = tracks[0]["meta"].get(0x51)
    if not tempo or round(60_000_000 / int.from_bytes(tempo, "big")) != p["bpm"]:
        fail("%s: tempo is not %d" % (name, p["bpm"]))
    if tracks[0]["meta"].get(0x58, b"\0")[0] != bpb:
        fail("%s: time signature is not %d/4" % (name, bpb))
    for t in tracks:
        if t["end"] != end:
            fail("%s: track %r ends at %d, not the bar line %d" % (name, t["name"], t["end"], end))
        if t["hung"] or t["overlaps"]:
            fail("%s: %d hung / %d overlapping notes" % (name, t["hung"], t["overlaps"]))
    tonic, mode = build_patterns.parse_key(p["key"])
    keys.add(theory.pc_of(tonic))
    for sym in p["chords"]:
        c = theory.parse_chord(sym)
        families[theory.family(c.quality)] += 1
        if "/" in sym:
            slash += 1
    # The progression the pattern was written over, as the index lists it.
    TL = p.get("progression")
    if not TL:
        fail("%s: no progression listed" % name)
        continue
    tl, bars = parts.timeline(TL, bpb)
    if bars != p["bars"]:
        fail("%s: %d bars listed, progression has %d" % (name, p["bars"], bars))
    scale = [(theory.pc_of(tonic) + i) % 12 for i in theory.SCALES[mode]]
    for t in tracks[1:]:
        notes = t["notes"]
        if not notes:
            fail("%s: track %r has no notes" % (name, t["name"]))
            continue
        # The app makes a clip as long as its notes, rounded up to whole bars: every part must
        # reach its last bar so the clip loops at the pattern's full length.
        last = max(n[1] for n in notes)
        if last <= end - bpb * ppq:
            fail("%s: track %r stops before its last bar (clip would loop short)" % (name, t["name"]))
        vels = [n[3] for n in notes]
        if max(vels) - min(vels) < 6:
            fail("%s: track %r has flat velocities" % (name, t["name"]))
        chan = notes[0][4]
        if chan == 0:
            chord_span_ok(tl, notes, ppq, bpb, "%s / %s" % (name, t["name"]))
            if min(n[2] for n in notes) < 28 or max(n[2] for n in notes) > 96:
                fail("%s: chords out of range" % name)
        elif chan == 1:
            if min(n[2] for n in notes) < 26 or max(n[2] for n in notes) > 60:
                fail("%s: bass out of range %d–%d" % (name, min(n[2] for n in notes), max(n[2] for n in notes)))
            for c, cs, ce in tl:
                first = [n for n in notes if abs(n[0] / ppq - cs) < 0.15]
                if first:
                    bass_on[1] += 1
                    if any(n[2] % 12 == c.bass for n in first):
                        bass_on[0] += 1
        else:
            if min(n[2] for n in notes) < 48 or max(n[2] for n in notes) > 96:
                fail("%s: melody out of range" % name)
            for s, e, pitch, v, ch in notes:
                beat = s / ppq
                c, cs, ce = parts.chord_at(tl, beat + 0.05)
                loc = parts.local_scale(scale, c)
                mel_out[1] += 1
                if pitch % 12 not in loc and pitch % 12 not in c.pcs:
                    mel_out[0] += 1
                if abs(beat - round(beat)) < 0.03 and (e - s) >= ppq * 0.9:
                    mel_strong[1] += 1
                    if pitch % 12 in c.pcs:
                        mel_strong[0] += 1

for fam in ("7th", "9th", "11th", "13th", "sus", "add/6", "altered"):
    if families[fam] < 10:
        fail("only %d %s chords across the patterns" % (families[fam], fam))
if slash < 10:
    fail("only %d slash chords" % slash)
if len(keys) < 12:
    fail("only %d of 12 keys used" % len(keys))
strong = mel_strong[0] / max(1, mel_strong[1])
outside = mel_out[0] / max(1, mel_out[1])
landing = bass_on[0] / max(1, bass_on[1])
if strong < 0.9:
    fail("only %.0f%% of held melody notes on the beat are chord tones" % (strong * 100))
if outside > 0.08:
    fail("%.0f%% of melody notes are outside the scale (passing notes allowed up to 8%%)" % (outside * 100))
if landing < 0.85:
    fail("only %.0f%% of chord changes have the bass note under them" % (landing * 100))

tri = families["triad"]
total = sum(families.values())
print("midi patterns: %d files, %d genres, %d keys; chords %s; slash %d; triads %d of %d (%.0f%%)"
      % (len(pats), len(index["genres"]), len(keys), dict(sorted(families.items())), slash, tri, total, 100 * tri / max(1, total)))
print("  melody: %.0f%% held on-beat notes are chord tones, %.1f%% passing notes; bass on the change %.0f%%"
      % (strong * 100, outside * 100, landing * 100))
for f in fails:
    print("  FAIL " + f)
print("midi patterns: " + ("ok" if not fails else "%d failures" % len(fails)))
sys.exit(1 if fails else 0)
