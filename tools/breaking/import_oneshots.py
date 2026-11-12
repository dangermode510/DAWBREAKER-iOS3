#!/usr/bin/env python3
"""Adds a folder of drum one-shots to BreaKing's stock sounds, kits and library (2026-11-12).

    python3 -I tools/breaking/import_oneshots.py SOURCE_DIR [--apply]

SOURCE_DIR holds one folder per pack (Trap, RnB, Vintage, Experimental), each with one folder per
kind ("Kick", "Snares", "808s", "Open Hats + Crashes + Etc"...). Nothing of the source names ships:
every sound becomes a BreaKing sound named "BK NO n KIND" (numbers run on from the highest BK number
of that kind already in the manifest; an 808 carries its key, "BK NO 31 F1 808"), saved as
Resources/BreakBoss/StockSamples/bke_<kind>_<nnn>.wav at 48 kHz / 16-bit stereo with every tag and
text chunk stripped (ffmpeg, soxr). The sound itself is not levelled or changed.

The name's first words decide the style (ATL, MEMPHIS, TORONTO, NEW WAVE; TRAP SOUL, TORONTO, 90S,
2000S; BOOM BAP, SOUL, LIVE; CLEAN, DIGITAL, DISTORTED, UNIQUE) and each style gets an A and a B kit
(KITS below) that share no sound: its own sounds first, then the pack's unstyled ones, then the pack's other styles.
A pad with nothing that fits stays EMPTY. Writes manifest.json (sounds, assignments, emptyPads),
sample_names.json (stock), and tools/breaking/oneshots.json (what became what, without source names),
and prints the kit table lines for Stock/BreakBoss/BBFactoryKits.swift. Without --apply it only reports.
"""
import collections, json, os, re, subprocess, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.join(HERE, "..", "..", "DAWBREAKER.swiftpm")
STOCK = os.path.join(APP, "Resources", "BreakBoss", "StockSamples")
MANIFEST = os.path.join(STOCK, "manifest.json")
NAMES = os.path.join(STOCK, "sample_names.json")
REPORT = os.path.join(HERE, "oneshots.json")

FOLDER_KIND = {"808s": "808", "Bass": "808", "808 - Bass": "808", "808 + Bass": "808", "Clap": "CLAP", "FX": "FX",
               "Hihat": "HIHAT", "Hi-Hats": "HIHAT", "Live Hi Hats": "HIHAT", "Kick": "KICK", "Open Hat": "OPEN HAT",
               "OH": "OPEN HAT", "Percs": "PERC", "Rims": "RIM", "Snare": "SNARE", "Snares": "SNARE", "VOX": "FX",
               "Accent - Bounce Snares": "SNARE", "Bounce Snares": "SNARE", "Accent Snares": "SNARE", "Crashes": "CRASH",
               "Snaps": "SNAP", "Open Hats + Crashes + Etc": None, "Rims + Claps": None}
WORD_KIND = [(r"open ?hat|\bOH\b", "OPEN HAT"), (r"crash", "CRASH"), (r"ride", "RIDE"), (r"cymbal", "CYMBAL"), (r"\btom", "TOM"),
             (r"tamb", "TAMB"), (r"shaker", "SHAKER"), (r"bongo|conga|perc", "PERC"), (r"clap", "CLAP"), (r"snap", "SNAP"),
             (r"rim", "RIM"), (r"snare", "SNARE"), (r"kick", "KICK"), (r"hi ?-?hat|\bhat", "HIHAT"), (r"808|bass", "808"),
             (r"riser", "RISER"), (r"scratch", "SCRATCH"), (r"texture", "TEXTURE"), (r"vox|vocal", "FX"), (r"fx", "FX")]
# A word in the name that names a different kind than its folder wins for these (a crash in an open hats folder).
OVERRIDES = {"CRASH", "RIDE", "TOM", "TAMB", "SHAKER", "OPEN HAT", "RISER", "SCRATCH", "TEXTURE"}
STYLES = {
    "Trap": [("ATL", "ATL"), ("Memphis", "MEMPHIS"), ("Toronto", "TORONTO"), ("New Wave", "NEW WAVE")],
    "RnB": [("Trap Soul", "TRAP SOUL"), ("Toronto", "TORONTO"), ("90's|90s", "90S"), ("2000s", "2000S")],
    "Vintage": [("LIVE SET", "LIVE"), ("Boom Bap", "BOOM BAP"), ("Soul", "SOUL")],
    "Experimental": [("Clean", "CLEAN"), ("Digital", "DIGITAL"), ("Distorted", "DISTORTED"), ("Unique", "UNIQUE")],
}
# The manifest's library section for each name word.
SECTION = {"KICK": "KICK", "SNARE": "SNARE", "CLAP": "CLAP", "RIM": "RIM", "SNAP": "RIM", "HIHAT": "HAT", "OPEN HAT": "OPEN HAT",
           "808": "808", "PERC": "PERC", "SHAKER": "PERC", "TAMB": "PERC", "TOM": "TOM", "CRASH": "CYMBAL", "RIDE": "CYMBAL",
           "CYMBAL": "CYMBAL", "FX": "FX", "RISER": "FX", "SCRATCH": "FX", "TEXTURE": "FX"}
# Kits: id stem (Vintage is BreaKing's acoustic bank, ac_/va_ sounds only, so the sampled boom bap and soul kits
# sit in Modern beside the other sampled kits) | name stem | synth voice | groove style | tempo | 808 Hz | mode bank | genre tab | pack | style.
KITS = """
bk-atl|BK ATL|modernTrap|trapAtlanta|140|32.7|modern|TRAP|Trap|ATL
bk-memphis|BK MEMPHIS|drumMastery|trapMemphis|140|32.7|modern|TRAP|Trap|MEMPHIS
bk-toronto|BK TORONTO|modernTrap|trapToronto|136|32.7|modern|TRAP|Trap|TORONTO
bk-new-wave|BK NEW WAVE|modernTrap|trapAtlanta|150|32.7|modern|TRAP|Trap|NEW WAVE
bk-trap-soul|BK TRAP SOUL|westBounce|trapSoul|70|32.7|modern|SOUL & R&B|RnB|TRAP SOUL
bk-toronto-rnb|BK TORONTO RNB|westBounce|trapToronto|66|32.7|modern|SOUL & R&B|RnB|TORONTO
bk-2000s-rnb|BK 2000S RNB|westBounce|rnb|92|32.7|modern|SOUL & R&B|RnB|2000S
bk-90s-rnb|BK 90S RNB|west90s|pop90s|96|32.7|modern|SOUL & R&B|RnB|90S
bk-boom-bap|BK BOOM BAP|funkBreak|boomBap|90|32.7|modern|BREAKS|Vintage|BOOM BAP
bk-soul|BK SOUL|gospelChops|funkBreak|88|32.7|modern|SOUL & R&B|Vintage|SOUL
bk-clean|BK CLEAN|looseBreak|experimental|140|32.7|texture|TRAP|Experimental|CLEAN
bk-digital|BK DIGITAL|looseBreak|experimental|140|32.7|texture|TRAP|Experimental|DIGITAL
bk-distorted|BK DISTORTED|looseBreak|experimental|145|32.7|texture|TRAP|Experimental|DISTORTED
bk-unique|BK UNIQUE|looseBreak|experimental|130|32.7|texture|TRAP|Experimental|UNIQUE
"""
# Pad -> the name words that can fill it, best first.
PADS = [["KICK"], ["SNARE"], ["CLAP"], ["RIM", "SNAP"], ["HIHAT"], ["OPEN HAT"], ["808"],
        ["PERC", "SHAKER", "TAMB"], ["PERC", "TAMB", "SHAKER"], ["TOM"], ["TOM"], ["CRASH", "RIDE", "CYMBAL"]]
SEED0 = 2001
NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def classify(pack, folder, fname):
    head = re.split(r"\s+-\s+", os.path.splitext(fname)[0])[0]
    kind = FOLDER_KIND.get(folder, None)
    for rx, k in WORD_KIND:
        if re.search(rx, head, re.I):
            if kind is None or k in OVERRIDES or (kind == "PERC" and k in ("CLAP", "RIM", "SNAP")):
                kind = k
            break
    kind = kind or "PERC"
    style = next((s for rx, s in STYLES.get(pack, []) if re.search(rx, head, re.I)), None)
    return kind, style


def decode(path):
    """48 kHz 16-bit stereo PCM bytes of a file (no metadata), and the samples as floats."""
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-map_metadata", "-1", "-af", "aresample=48000:resampler=soxr:precision=28",
                          "-ac", "2", "-f", "s16le", "-acodec", "pcm_s16le", "-"], check=True, capture_output=True).stdout
    return raw, np.frombuffer(raw, dtype="<i2").reshape(-1, 2).astype(np.float32) / 32768


def wav_bytes(pcm):
    import struct
    n = len(pcm)
    return (b"RIFF" + struct.pack("<I", 36 + n) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 2, 48000, 48000 * 4, 4, 16)
            + b"data" + struct.pack("<I", n) + pcm)


def key_808(x):
    """The 808's note (C1...B1 style), from the autocorrelation of its body (50 to 450 ms in)."""
    m = x.mean(axis=1)
    seg = m[2400:21600]
    if len(seg) < 4800 or np.max(np.abs(seg)) < 1e-4:
        return None
    seg = seg - seg.mean()
    ac = np.correlate(seg, seg, "full")[len(seg) - 1:]
    lo, hi = int(48000 / 130), int(48000 / 27)
    lag = lo + int(np.argmax(ac[lo:hi]))
    hz = 48000 / lag
    midi = int(round(69 + 12 * np.log2(hz / 440)))
    return f"{NOTE_NAMES[midi % 12]}{midi // 12 - 1}"


def main():
    src = sys.argv[1]
    apply = "--apply" in sys.argv
    manifest = json.load(open(MANIFEST))
    top = collections.defaultdict(int)
    for s in manifest["sounds"]:
        m = re.match(r"BK NO (\d+) (?:[A-G]#?\d )?(?:V\d+ )?(.+)$", s["name"])
        if m:
            top[m.group(2)] = max(top[m.group(2)], int(m.group(1)))
    known = {s["file"] for s in manifest["sounds"]}
    rows = []
    for pack in sorted(os.listdir(src)):
        for folder in sorted(os.listdir(os.path.join(src, pack))):
            for f in sorted(os.listdir(os.path.join(src, pack, folder))):
                if f.lower().endswith(".wav") and not f.startswith("._"):
                    kind, style = classify(pack, folder, f)
                    rows.append({"path": os.path.join(src, pack, folder, f), "pack": pack, "kind": kind, "style": style})
    rows.sort(key=lambda r: (r["pack"], r["style"] or "~", r["kind"], os.path.basename(r["path"]).lower()))
    count = collections.defaultdict(int)
    for r in rows:
        k = r["kind"]
        top[k] += 1
        count[k] += 1
        slug = k.lower().replace(" ", "")
        r["file"] = f"bke_{slug}_{count[k]:03d}.wav"
        r["number"] = top[k]
        assert r["file"] not in known, r["file"]
    # Audio: decode, 808 keys, write.
    for i, r in enumerate(rows):
        pcm, x = decode(r["path"])
        key = key_808(x) if r["kind"] == "808" else None
        r["name"] = f"BK NO {r['number']} " + (f"{key} " if key else "") + r["kind"]
        if apply:
            open(os.path.join(STOCK, r["file"]), "wb").write(wav_bytes(pcm))
        if i % 200 == 0:
            print(f"  {i}/{len(rows)}", file=sys.stderr)
    # Kits.
    by = collections.defaultdict(list)
    for r in rows:
        by[(r["pack"], r["style"], r["kind"])].append(r)
    lines, assignments, empty = [], [], []
    seed = SEED0
    for line in KITS.strip().splitlines():
        stem, name, voice, groove, tempo, hz, mode, tab, pack, style = line.split("|")
        others = [s for _, s in STYLES[pack] if s != style]
        pair_used = set()
        for letter in ("a", "b"):
            kit_id = f"{stem}-{letter}"
            used = set(pair_used) if letter == "b" else set()   # A and B share no sounds
            for pad, words in enumerate(PADS):
                pick = None
                for pool in [style, None] + others:
                    cands = [r for w in words for r in by[(pack, pool, w)] if r["file"] not in used]
                    if cands:
                        pick = cands[0]
                        break
                if pick:
                    used.add(pick["file"])
                    pair_used.add(pick["file"])
                    assignments.append({"kitID": kit_id, "pad": pad, "file": pick["file"], "displayName": pick["name"]})
                else:
                    empty.append({"kitID": kit_id, "pad": pad})
            lines.append(f"{kit_id}|{name} {letter.upper()}|{voice}|{groove}|{tempo}|{seed}|{hz}|{mode}|{tab}|{name}")
            seed += 1
    print("\n".join(lines))
    print(f"{len(rows)} sounds, {len(lines)} kits, {len(assignments)} pads, {len(empty)} empty", file=sys.stderr)
    if not apply:
        return
    manifest["sounds"] += [{"file": r["file"], "name": r["name"], "type": SECTION[r["kind"]]} for r in rows]
    manifest["assignments"] += assignments
    manifest["emptyPads"] = manifest.get("emptyPads", []) + empty
    json.dump(manifest, open(MANIFEST, "w"), separators=(",", ":"))
    names = json.load(open(NAMES))
    for r in rows:
        names["stock"][re.sub(r"[^a-z0-9]", "", os.path.splitext(r["file"])[0].lower())] = r["file"]
    json.dump(names, open(NAMES, "w"), indent=0)
    json.dump({"version": 1, "kits": lines, "sounds": [{"file": r["file"], "name": r["name"], "pack": r["pack"], "style": r["style"],
                                                         "kind": r["kind"]} for r in rows]}, open(REPORT, "w"), indent=1)


if __name__ == "__main__":
    main()
