#!/usr/bin/env python3
"""Measures where each 500-series face prints its knob labels and writes UI/FaceTagPlacement.swift.

    pip install pillow numpy
    python3 tools/face_tags.py            # from the repository root

A knob's value tag sits under the knob. Each face prints the knob's name (and sometimes its
unit) just below it, at a different distance on every face, so one fixed offset covered the
names (Tyrone, 2026-11-05: the readouts covered FEEDBACK, TONE, MIX, PRESENCE…). This script
reads the face art: under each knob it finds the printed text (rows with sharp left-right
edges; the knob's drop shadow and brushed metal have none) and puts the tag's top just below
it. If that would run into another knob, the tag goes just under the knob when that leaves
the name clear, else onto the knob's lower edge. Run it again after a face's art or knob
layout changes.
"""
import os
import re
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PKG = os.path.join(ROOT, "DAWBREAKER.swiftpm")
ART = os.path.join(PKG, "Resources", "FXFaces")
OUT = os.path.join(PKG, "UI", "FaceTagPlacement.swift")
LAYOUTS = ["UI/ApprovedFaces.swift", "UI/ApprovedFaces500.swift"]
FACE_HEIGHT = 600.0     # points: a face's usual height on screen, for the tag's size
SKIRT = 1.08            # just under the knob, in knob radii below its centre


def layouts():
    out = {}
    for rel in LAYOUTS:
        s = open(os.path.join(PKG, rel), encoding="utf-8").read()
        for m in re.finditer(r'm\["([^"]+)"\]\s*=\s*FaceLayout\(image:\s*"([^"]+)",\s*size:\s*CGSize\(width:\s*([\d.]+),\s*height:\s*([\d.]+)\)', s):
            nxt = re.search(r'm\["', s[m.end():])
            body = s[m.end():m.end() + (nxt.start() if nxt else len(s))]
            knobs = [(k.group(1), float(k.group(2)), float(k.group(3)), float(k.group(4)))
                     for k in re.finditer(r'FaceKnob\(id:\s*"([^"]+)",\s*x:\s*([\d.]+),\s*y:\s*([\d.]+),\s*r:\s*([\d.]+)', body)]
            out[m.group(1)] = (m.group(2), float(m.group(3)), float(m.group(4)), knobs)
    return out


def text_blocks(im, cx, cy, rp):
    """Runs of rows with printed text under the knob, in knob radii below its centre."""
    h, w = im.shape
    y0, y1 = int(cy + rp * 0.9), int(min(h - 1, cy + rp * 2.4))
    x0, x1 = int(max(0, cx - rp * 0.6)), int(min(w, cx + rp * 0.6))
    band = im[y0:y1, x0:x1]
    if band.size == 0:
        return []
    rows = np.where((np.abs(np.diff(band, axis=1)) > 35).mean(axis=1) > 0.03)[0]
    if not len(rows):
        return []
    blocks, start, prev = [], rows[0], rows[0]
    for r in rows[1:]:
        if r - prev > max(3, rp * 0.04):
            blocks.append((start, prev))
            start = r
        prev = r
    blocks.append((start, prev))
    return [((y0 + a - cy) / rp, (y0 + b - cy) / rp) for a, b in blocks]


def label(im, cx, cy, rp):
    """(top, bottom) of the knob's printed name, or None."""
    blocks = [(max(a, 1.1), b) for a, b in text_blocks(im, cx, cy, rp) if b > 1.1]
    if not blocks or blocks[0][0] >= 2.0:
        return None
    top, bottom = blocks[0]
    for a, b in blocks[1:]:
        if a - bottom < 0.22 and b - top < 0.7:
            bottom = b
        else:
            break
    return (top, bottom) if bottom - top < 0.7 else None


def main():
    files = {os.path.splitext(f)[0]: f for f in os.listdir(ART)}
    placement = {}
    for type_id, (image, lw, lh, knobs) in sorted(layouts().items()):
        if image not in files:
            sys.exit(f"{type_id}: no art named {image}")
        im = np.asarray(Image.open(os.path.join(ART, files[image])).convert("L"), dtype=float)
        h, w = im.shape
        px_per_pt = w / (lw * FACE_HEIGHT / lh)
        for kid, x, y, r in knobs:
            cx, cy, rp = x * w, y * h, r * w
            font = max(8, min(13, rp / px_per_pt * 0.42))           # KnobValueTag's size for this knob
            tag_h = font * 1.44 * px_per_pt / rp                      # in knob radii
            half_w = (font * 0.62 * 6 + font * 0.8) / 2 * px_per_pt   # a six-character value

            def hits(top):
                for other, x2, y2, r2 in knobs:
                    if other == kid:
                        continue
                    ox, oy, orad = x2 * w, y2 * h, r2 * w
                    nx = min(max(ox, cx - half_w), cx + half_w)
                    ny = min(max(oy, cy + top * rp), cy + (top + tag_h) * rp)
                    if (nx - ox) ** 2 + (ny - oy) ** 2 < orad ** 2:
                        return True
                return False

            found = label(im, cx, cy, rp)
            top = found[1] if found else SKIRT
            if hits(top + 0.04):
                if (found is None or found[0] > SKIRT + tag_h + 0.03) and not hits(SKIRT + 0.04):
                    top = SKIRT
                else:
                    top = 0.98 - tag_h
            placement[kid] = round(top, 3)

    lines = [
        "// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.",
        "import CoreGraphics",
        "",
        "// MARK: - Where each face knob's value tag sits (generated by tools/face_tags.py; do not edit)",
        "//",
        "// The top of the tag, in knob radii below the knob's centre: just below the name the face",
        "// prints under that knob, so the tag never covers it. Run the script again after a face's",
        "// art or knob layout changes.",
        "",
        "enum FaceTagPlacement {",
        "    static let top: [String: CGFloat] = [",
    ]
    for kid in sorted(placement):
        lines.append(f'        "{kid}": {placement[kid]},')
    lines += ["    ]", "}", ""]
    with open(OUT, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))
    print(f"FaceTagPlacement: {len(placement)} knobs")


if __name__ == "__main__":
    main()
