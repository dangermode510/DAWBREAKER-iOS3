"""A moving part's picture must be clear round its edge: no pixel in its outer ring may carry any
alpha. A faint lit or tinted border (a cut-out's leftover box, a light fringe) reads on the face as
a square or ring round the part. Plain Python (no imaging library): 8-bit RGBA PNGs.
Usage: edge.py picture.png [ring width, default 2]."""
import struct, sys, zlib

def rgba_rows(path):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos, idat, w = 8, b"", 0
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            w, h, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", body)
            assert depth == 8 and color == 6 and interlace == 0, "expected 8-bit RGBA, not interlaced"
        elif kind == b"IDAT":
            idat += body
        pos += 12 + n
    raw, stride, prev, rows = zlib.decompress(idat), w * 4, bytearray(w * 4), []
    for y in range(h):
        f, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - 4] if i >= 4 else 0
            b = prev[i]
            c = prev[i - 4] if i >= 4 else 0
            if f == 1: line[i] = (line[i] + a) & 255
            elif f == 2: line[i] = (line[i] + b) & 255
            elif f == 3: line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line); prev = line
    return w, h, rows

path = sys.argv[1]
ring = int(sys.argv[2]) if len(sys.argv) > 2 else 2
w, h, rows = rgba_rows(path)
worst = 0
for y, line in enumerate(rows):
    xs = range(w) if y < ring or y >= h - ring else list(range(ring)) + list(range(w - ring, w))
    for x in xs:
        worst = max(worst, line[x * 4 + 3])
if worst > 0:
    print(f"  FAIL {path.split('/')[-1]}: alpha {worst} at its edge (a visible box or fringe round the part)")
    sys.exit(1)
