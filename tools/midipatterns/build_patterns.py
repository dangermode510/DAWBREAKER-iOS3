#!/usr/bin/env python3
"""Builds DAWBREAKER's 1,706 factory MIDI patterns (Library › MIDI Files › Factory Patterns).

  DAWBREAKER.swiftpm/Resources/MIDIPatterns/MIDIPatterns.json   the index the app reads
  DAWBREAKER.swiftpm/Resources/MIDIPatterns/*.mid                 one Standard MIDI File each

Every file is format 1 at 480 PPQ: a conductor track (tempo, time signature, key signature) and one
named track per part (chords, bass, melody). The first 200 are written out in
tools/midipatterns/catalogue.py; 100 more per genre come from its progression templates in
expansion.py; six owner-requested progression shapes complete the set. The voicing, comping, bass and melody rules are in theory.py and parts.py. The build is
deterministic: the same catalogue always writes the same bytes (tools/midipatterns/check.sh
rebuilds into a temporary folder and compares).

Usage (from the DAWBREAKER repo root):  tools/midipatterns/build_patterns.py [output folder]
"""

import json
import os
import random
import re
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import theory  # noqa: E402
import parts  # noqa: E402
import smf  # noqa: E402
import expansion  # noqa: E402
from catalogue import GENRES, CURATED_PROGRESSIONS  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
DEFAULT_OUT = os.path.join(ROOT, "DAWBREAKER.swiftpm", "Resources", "MIDIPatterns")

# Stab and riff styles leave the low register to the bass; keys styles carry a left-hand root.
NO_LEFT_HAND = {"house_off", "house_piano", "techno_stab", "trance_gate", "future_chop", "afro_stab",
                "gqom_stab", "kwaito", "funk16", "montuno", "dembow", "cumbia"}
# General MIDI programs so the files also sound sensible outside the app.
CHORD_PROGRAM = {"pad": 89, "pad_roll": 4, "trance_gate": 81, "future_chop": 81, "synth_pulse8": 81,
                 "techno_stab": 81, "house_piano": 0, "montuno": 0, "rock8": 29, "rock_drive": 29,
                 "arp_bachata": 24, "bossa": 24, "cumbia": 21, "gospel": 16, "arp_trip": 11}
MELODY_PROGRAM = {"bell": 11, "riff": 29, "whine": 80, "pluck": 12, "arp16": 81, "arp_trip": 11,
                  "jazzhead": 65, "bebop": 65, "latin": 73, "vocal": 52, "neo": 4, "deep": 4}
BASS_PROGRAM = {"walking": 32, "rock": 33, "rock_gallop": 33, "tumbao": 32, "bossa": 32, "cumbia": 33,
                "bolero": 32, "neo": 33, "rnb": 33}
PART_TITLE = {"chords": "Chords", "melody": "Melody", "bass": "Bass", "full": "Full Loop"}


def parse_key(key):
    tonic, _, mode = key.partition(" ")
    if mode not in theory.SCALES:
        raise ValueError("unknown mode in key %r" % key)
    return tonic, mode


def key_short(key):
    tonic, mode = parse_key(key)
    short = {"major": "maj", "minor": "min", "dorian": "dor", "phrygian": "phr", "harmonic minor": "harm min",
             "blues": "blues", "major blues": "blues", "mixolydian": "mix", "lydian": "lyd", "phrygian dominant": "phr dom"}[mode]
    return tonic + " " + short


def moved(prog, from_key, to_key):
    """A progression written in from_key, played in to_key (same mode family)."""
    a, _ = parse_key(from_key)
    b, mode = parse_key(to_key)
    semis = (theory.pc_of(b) - theory.pc_of(a)) % 12
    if semis == 0:
        return prog
    flats = theory.uses_flats(b, mode)
    out = []
    for bar in prog.split("|"):
        out.append(" ".join(t if t == "." else theory.transpose_symbol(t, semis, flats) for t in bar.split()))
    return " | ".join(out)


def chord_list(prog):
    seen = []
    for tok in prog.replace("|", " ").split():
        if tok != "." and tok not in seen:
            seen.append(tok)
    return seen


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def seed_of(text):
    return zlib.crc32(text.encode("utf-8"))


def build(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for f in os.listdir(out_dir):
        if f.endswith(".mid") or f == "MIDIPatterns.json":
            os.remove(os.path.join(out_dir, f))
    index = []
    for g in GENRES:
        genre = g["genre"]
        swing, swing8 = g.get("swing", 0.5), g.get("swing8", 0.5)
        late, roll = g.get("late", 0), g.get("roll", 0)
        progs = g["progs"]

        def sub_of(i):
            return progs[i][6] if len(progs[i]) > 6 else g["feel"]

        def emit(part, title, key, bpm, prog, sub, tracks_spec, set_no=1):
            tonic, mode = parse_key(key)
            bpb = 3 if "3/4" in sub else 4
            tl, bars = parts.timeline(prog, bpb)
            pid = slug("%s %s %s" % (genre, PART_TITLE[part], title))
            rng = random.Random(seed_of(pid))
            scale_root = theory.pc_of(tonic)
            smf_parts = []
            for name, kind, style, extra in tracks_spec:
                if kind == "chords":
                    voicing = extra
                    lh = False if (part == "full" or style in NO_LEFT_HAND) else ("low" if voicing == "rootless" else True)
                    notes = parts.chords_part(tl, bars, bpb, style, voicing, left_hand=lh)
                    r = roll if style in parts.KEYS_FEEL or style == "pad_roll" else 0
                    ticks = parts.to_ticks(notes, bpb, bars, swing, swing8, late, r, rng)
                    program = CHORD_PROGRAM.get(style, 4)
                    channel = 0
                elif kind == "bass":
                    scale_pcs = [(scale_root + i) % 12 for i in theory.SCALES[mode]]
                    notes = parts.bass_part(tl, bars, bpb, style, scale_pcs, rng)
                    ticks = parts.to_ticks(notes, bpb, bars, swing, swing8, late // 2, 0, rng)
                    program = BASS_PROGRAM.get(style, 38)
                    channel = 1
                else:
                    scale_pcs = [(scale_root + i) % 12 for i in theory.SCALES[extra]]
                    notes = parts.melody_part(tl, bars, bpb, style, scale_pcs, scale_root, rng)
                    ticks = parts.to_ticks(notes, bpb, bars, swing, swing8, late, 0, rng)
                    program = MELODY_PROGRAM.get(style, 80)
                    channel = 2
                smf_parts.append({"name": name, "channel": channel, "program": program, "notes": ticks})
            file_name = "%s %s - %s - %s %d.mid" % (genre, PART_TITLE[part], title, key_short(key), bpm)
            smf.write(os.path.join(out_dir, file_name), title, bpm, bpb, theory.key_signature(tonic, mode), bars, smf_parts)
            index.append({
                "id": pid, "title": title, "genre": genre, "part": PART_TITLE[part], "style": sub,
                "set": set_no, "key": key, "bpm": bpm, "bars": bars, "beatsPerBar": bpb,
                "chords": chord_list(prog), "progression": prog, "tracks": [p["name"] for p in smf_parts], "file": file_name,
            })

        for (title, key, bpm, prog, style, voicing, *rest) in progs[:6]:
            sub = rest[0] if rest else g["feel"]
            emit("chords", title, key, bpm, prog, sub, [(title + " Chords", "chords", style, voicing)])
        for title, pi, key, bpm, style, scale in g["melodies"]:
            p = progs[pi]
            emit("melody", title, key, bpm, moved(p[3], p[1], key), sub_of(pi), [(title, "melody", style, scale)])
        for title, pi, key, bpm, style in g["basses"]:
            p = progs[pi]
            emit("bass", title, key, bpm, moved(p[3], p[1], key), sub_of(pi), [(title, "bass", style, None)])
        title, pi, key, bpm, cstyle, bstyle, mstyle, scale = g["full"]
        p = progs[pi]
        emit("full", title, key, bpm, moved(p[3], p[1], key), sub_of(pi), [
            ("Chords", "chords", cstyle, p[5]), ("Bass", "bass", bstyle, None), ("Melody", "melody", mstyle, scale)])
        # The second set: 100 more from the genre's templates (expansion.py), never repeating a
        # progression of the first set or a name anywhere in the library.
        taken = [expansion.shape(pr[3]) for pr in progs]
        used = [e["title"] for e in index]
        for part, title, key, bpm, prog, sub, spec in expansion.expand(genre, taken, used):
            emit(part, title, key, bpm, prog, sub or g["feel"], spec, 2)
        for home, title, key, bpm, prog, style, voicing in CURATED_PROGRESSIONS:
            if home == genre:
                emit("chords", title, key, bpm, prog, "Owner progressions", [(title + " Chords", "chords", style, voicing)], 3)
    with open(os.path.join(out_dir, "MIDIPatterns.json"), "w") as f:
        json.dump({"version": 1, "genres": [g["genre"] for g in GENRES], "patterns": index}, f, indent=1, ensure_ascii=True)
        f.write("\n")
    return index


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_OUT
    idx = build(out)
    print("wrote %d patterns to %s" % (len(idx), out))
