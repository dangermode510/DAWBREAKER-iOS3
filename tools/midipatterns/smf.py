"""A small Standard MIDI File writer and reader (format 1, 480 PPQ) for the factory patterns.

Written by hand so the build needs nothing beyond Python 3. The reader exists only to check the
files after they are written (hung notes, overlaps, lengths)."""

import struct

PPQ = 480


def vlq(n):
    out = [n & 0x7F]
    n >>= 7
    while n:
        out.append((n & 0x7F) | 0x80)
        n >>= 7
    return bytes(reversed(out))


def meta(kind, data):
    return b"\xff" + bytes([kind]) + vlq(len(data)) + data


def track_chunk(events, end_tick):
    """events: (tick, order, bytes); order puts note-offs before note-ons at the same tick."""
    body = b""
    last = 0
    for tick, _, data in sorted(events, key=lambda e: (e[0], e[1])):
        assert tick >= last, "events out of order"
        body += vlq(tick - last) + data
        last = tick
    assert end_tick >= last, "a note runs past the end of the pattern"
    body += vlq(end_tick - last) + meta(0x2F, b"")
    return b"MTrk" + struct.pack(">I", len(body)) + body


def write(path, name, bpm, beats_per_bar, key_sig, bars, parts):
    """parts: list of dicts {name, channel, program, notes: [(start, dur, pitch, vel)]} in ticks."""
    end = bars * beats_per_bar * PPQ
    conductor = [
        (0, 0, meta(0x03, name.encode("utf-8"))),
        (0, 1, meta(0x51, struct.pack(">I", round(60_000_000 / bpm))[1:])),
        (0, 2, meta(0x58, bytes([beats_per_bar, 2, 24, 8]))),
        (0, 3, meta(0x59, struct.pack(">bB", key_sig[0], key_sig[1]))),
    ]
    chunks = [track_chunk(conductor, end)]
    for part in parts:
        ch = part["channel"]
        ev = [(0, 0, meta(0x03, part["name"].encode("utf-8"))),
              (0, 1, bytes([0xC0 | ch, part["program"]]))]
        for start, dur, pitch, vel in part["notes"]:
            ev.append((start, 3, bytes([0x90 | ch, pitch, vel])))
            ev.append((start + dur, 2, bytes([0x80 | ch, pitch, 0])))
        chunks.append(track_chunk(ev, end))
    header = b"MThd" + struct.pack(">IHHH", 6, 1, len(chunks), PPQ)
    data = header + b"".join(chunks)
    with open(path, "wb") as f:
        f.write(data)
    return data


def read(data):
    """Returns (ppq, tracks) where each track is {name, notes: [(start, end, pitch, vel, ch)], end, hung}."""
    assert data[:4] == b"MThd"
    fmt, ntrk, ppq = struct.unpack(">HHH", data[8:14])
    pos, tracks = 14, []
    for _ in range(ntrk):
        assert data[pos:pos + 4] == b"MTrk"
        length = struct.unpack(">I", data[pos + 4:pos + 8])[0]
        p, end, tick, status = pos + 8, pos + 8 + length, 0, 0
        open_notes, notes, name, overlaps, meta_events = {}, [], "", 0, {}
        while p < end:
            d = 0
            while True:
                b = data[p]; p += 1
                d = (d << 7) | (b & 0x7F)
                if b < 0x80:
                    break
            tick += d
            b = data[p]
            if b == 0xFF:
                kind, p = data[p + 1], p + 2
                ln = 0
                while True:
                    c = data[p]; p += 1
                    ln = (ln << 7) | (c & 0x7F)
                    if c < 0x80:
                        break
                payload = data[p:p + ln]; p += ln
                meta_events[kind] = payload
                if kind == 0x03:
                    name = payload.decode("utf-8")
                continue
            if b & 0x80:
                status = b; p += 1
            hi = status & 0xF0
            if hi in (0x80, 0x90):
                pitch, vel = data[p], data[p + 1]; p += 2
                key = (status & 0x0F, pitch)
                if hi == 0x90 and vel > 0:
                    if key in open_notes:
                        overlaps += 1
                    open_notes[key] = (tick, vel)
                else:
                    if key in open_notes:
                        s, v = open_notes.pop(key)
                        notes.append((s, tick, pitch, v, status & 0x0F))
            elif hi in (0xC0, 0xD0):
                p += 1
            else:
                p += 2
        tracks.append({"name": name, "notes": notes, "end": tick, "hung": len(open_notes),
                       "overlaps": overlaps, "meta": meta_events})
        pos = end
    return ppq, fmt, tracks
