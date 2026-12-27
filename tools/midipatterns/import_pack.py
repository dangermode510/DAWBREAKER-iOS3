#!/usr/bin/env python3
"""Imports a factory MIDI pattern pack into DAWBREAKER (Library › MIDI Files › Factory Patterns).

A pack is a folder of genre folders of Standard MIDI Files plus a catalogue.json listing each file
(title, genre, key, bpm, bars, chords, degrees, file). The import replaces everything in
DAWBREAKER.swiftpm/Resources/MIDIPatterns: every old pattern file is removed, the pack's files are
copied in flat (the app bundle flattens Resources anyway, and every name is unique), and
MIDIPatterns.json is written for Model/MIDIPatternLibrary.swift.

Genre names that would break the repository's naming rule (tools/names/forbidden.txt) are renamed
through GENRE_NAMES, in the folder, the title, the file name and the file's own track name.

Usage (from the repo root):  tools/midipatterns/import_pack.py <unpacked pack folder> [output folder]
"""

import json
import os
import re
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)

import smf  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(here, "..", "..", "DAWBREAKER.swiftpm", "Resources", "MIDIPatterns"))
INDEX = "MIDIPatterns.json"

# Pack genre → Library genre, where the pack's name can't be used. The keys are the pack's own
# folder names, read from the input and never shown in the app.
GENRE_NAMES = {
    "Motown": "Sixties Soul",  # names-check: input folder name, mapped away on import
    "Classical Inspired": "Classical",  # names-check: input folder name, mapped away on import
}


def rename_track(data, name):
    """The file with every track-name meta event (FF 03) replaced by `name`; all else byte for byte."""
    assert data[:4] == b"MThd"
    out, pos = bytearray(data[:14]), 14
    while pos < len(data):
        assert data[pos:pos + 4] == b"MTrk", "not a track chunk"
        length = int.from_bytes(data[pos + 4:pos + 8], "big")
        p, end, body, status = pos + 8, pos + 8 + length, bytearray(), 0

        def read_vlq(i):
            n = 0
            while True:
                b = data[i]
                i += 1
                n = (n << 7) | (b & 0x7F)
                if b < 0x80:
                    return n, i

        while p < end:
            start = p
            _, p = read_vlq(p)
            delta = data[start:p]
            b = data[p]
            if b == 0xFF:
                kind = data[p + 1]
                ln, q = read_vlq(p + 2)
                if kind == 0x03:
                    body += delta + smf.meta(0x03, name.encode("utf-8"))
                else:
                    body += data[start:q + ln]
                p = q + ln
            elif b in (0xF0, 0xF7):
                ln, q = read_vlq(p + 1)
                body += data[start:q + ln]
                p = q + ln
            else:
                if b & 0x80:
                    status = b
                    p += 1
                p += 1 if (status & 0xF0) in (0xC0, 0xD0) else 2
                body += data[start:p]
        out += b"MTrk" + len(body).to_bytes(4, "big") + body
        pos = end
    return bytes(out)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def relative_file(root, value, *, nested=True):
    if not isinstance(value,str) or not value or "\\" in value or any(ord(c)<32 or ord(c)==127 for c in value):
        raise ValueError("Invalid file path")
    parts=value.split("/")
    if not nested and len(parts)!=1 or any(p in ("",".","..") or len(p.encode())>255 for p in parts):
        raise ValueError("Invalid file path")
    current=os.path.abspath(root)
    for part in parts:
        current=os.path.join(current,part)
        if os.path.islink(current): raise ValueError("Symlink path")
    if os.path.commonpath([os.path.realpath(root),os.path.realpath(current)])!=os.path.realpath(root):
        raise ValueError("Path escapes root")
    return current

def entries(pack):
    """The pack's catalogue as Library index entries, renamed, with the source file for each."""
    out = []
    for e in json.load(open(os.path.join(pack, "catalogue.json"), encoding="utf-8")):
        genre = GENRE_NAMES.get(e["genre"], e["genre"])
        assert e["title"].startswith(e["genre"]), e["title"]
        title = genre + e["title"][len(e["genre"]):]
        filename = "%s - %s - %d BPM.mid" % (title, e["key"], e["bpm"])
        relative_file(pack, filename, nested=False) # validate a flat output name before deleting any output
        source = relative_file(pack, e["file"])
        if not os.path.isfile(source) or os.path.getsize(source) > 16 * 1024 * 1024:
            raise ValueError("Invalid or oversized MIDI source")
        out.append(({
            "id": slug(title),
            "title": title,
            "genre": genre,
            "part": "Chords",
            "style": "Chord loop",
            "key": e["key"],
            "bpm": e["bpm"],
            "bars": e["bars"],
            "beatsPerBar": 4,
            "chords": e["chords"],
            "progression": " | ".join(e["chords"]),
            "tracks": [title],
            "file": filename,
        }, source))
    return out


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    pack = sys.argv[1]
    out = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUT
    items = entries(pack)
    names = [i["file"] for i, _ in items]
    assert len(set(names)) == len(names), "two patterns share a file name"
    assert len({i["id"] for i, _ in items}) == len(items), "two patterns share an id"
    if os.path.islink(out): raise ValueError("Symlink output folder")
    os.makedirs(out, exist_ok=True)
    for item, _ in items:
        relative_file(out, item["file"], nested=False)
    for old in os.listdir(out):
        if old.endswith(".mid") or old == INDEX:
            os.remove(os.path.join(out, old))
    for item, src in items:
        with open(src, "rb") as f:
            data = f.read()
        with open(relative_file(out, item["file"], nested=False), "wb") as f:
            f.write(rename_track(data, item["title"]))
    genres = sorted({i["genre"] for i, _ in items}, key=str.lower)
    order = {g: n for n, g in enumerate(genres)}
    patterns = [i for i, _ in sorted(items, key=lambda it: (order[it[0]["genre"]], it[0]["title"]))]
    with open(os.path.join(out, INDEX), "w", encoding="utf-8") as f:
        json.dump({"version": 2, "genres": genres, "patterns": patterns}, f, indent=1, ensure_ascii=False)
        f.write("\n")
    print("imported %d patterns in %d genres into %s" % (len(patterns), len(genres), out))


if __name__ == "__main__":
    main()
