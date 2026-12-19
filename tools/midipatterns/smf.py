"""A small Standard MIDI File reader and the two encoders the factory-pattern import needs.

Written by hand so the tools need nothing beyond Python 3. `read` checks the files (hung notes,
overlaps, lengths); `vlq` and `meta` re-encode a track name when import_pack.py renames one."""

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
