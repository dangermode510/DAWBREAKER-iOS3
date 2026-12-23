#!/bin/sh
# OPTICAL's face pictures (UI/OpticalPartArt.swift, Resources/VintageComp/vcomp_optical_*): every
# picture the placement file names exists at its box's size; every moving part and shadow fades to
# nothing before its edge (no square outline round a knob); no colour hides under zero alpha (no
# fringe); every knob has all its frames; under each knob the plate keeps only the model's fixed
# bushing (no pointer), which every frame covers; every parameter has a control on the face.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
python3 -I - "$app" <<'PY'
import re, sys, os
import numpy as np
from PIL import Image
app = sys.argv[1]
res = os.path.join(app, "Resources/VintageComp")
art = open(os.path.join(app, "UI/OpticalPartArt.swift")).read()
face = open(os.path.join(app, "UI/OpticalFace.swift")).read()
dsp = open(os.path.join(app, "Engine/Kit/OpticalDSP.swift")).read()
fails = 0
def line(ok, text):
    global fails
    print(("  ok    " if ok else "  FAIL  ") + text)
    if not ok: fails += 1
boxes = {m[0]: tuple(float(v) for v in m[1:]) for m in re.findall(r'"(\w+)": CGRect\(x: ([\d.]+), y: ([\d.]+), width: ([\d.]+), height: ([\d.]+)\)', art)}
pivots = {m[0]: (float(m[1]), float(m[2])) for m in re.findall(r'"(\w+)": CGPoint\(x: ([\d.]+), y: ([\d.]+)\)', art)}
size = tuple(int(v) for v in re.search(r'plateSize = CGSize\(width: (\d+), height: (\d+)\)', art).groups())
plate = np.array(Image.open(os.path.join(res, "vcomp_optical_plate.png")).convert("RGBA"))
line(plate.shape[1] == size[0] and plate.shape[0] == size[1], "plate is %dx%d as placed" % (plate.shape[1], plate.shape[0]))
line(plate[..., 3].min() == 0 and plate[size[1] // 2, size[0] // 2, 3] == 255, "plate: opaque panel, transparent outside it and through the rack slots")
missing, wrong, edged, fringe = [], [], [], []
for name, (x, y, w, h) in boxes.items():
    p = os.path.join(res, name + ".png")
    if not os.path.exists(p): missing.append(name); continue
    im = np.array(Image.open(p).convert("RGBA"))
    if im.shape[1] != int(w) or im.shape[0] != int(h): wrong.append(name)
    a = im[..., 3]
    if max(a[0].max(), a[-1].max(), a[:, 0].max(), a[:, -1].max()) > 0: edged.append(name)
    if im[a == 0, :3].max(initial=0) > 0: fringe.append(name)
    if not (0 <= x and 0 <= y and x + w <= size[0] and y + h <= size[1]): wrong.append(name + " (off the plate)")
line(not missing, "%d pictures placed, all present %s" % (len(boxes), missing[:5]))
line(not wrong, "each picture is its box's size, on the plate %s" % wrong[:5])
line(not edged, "every part and shadow fades out before its edge (no square outlines) %s" % edged[:5])
line(not fringe, "no colour under zero alpha (no light or dark fringe) %s" % fringe[:5])
frames = list(range(-130, 131, 10))
for k in ["gain", "ratio", "threshold", "attack", "release"]:
    names = ["vcomp_optical_%s_%s%03d" % (k, "p" if f >= 0 else "m", abs(f)) for f in frames]
    have = all(n in boxes for n in names) and "vcomp_optical_%s_shadow" % k in boxes
    pv = pivots.get("vcomp_optical_" + k)
    centred = pv is not None and all(abs(boxes[n][0] + boxes[n][2] / 2 - pv[0]) <= 1.5 and abs(boxes[n][1] + boxes[n][3] / 2 - pv[1]) <= 1.5 for n in names if n in boxes)
    line(have and centred, "%s: %d frames every 10 degrees and a shadow, each centred on the pivot" % (k.upper(), len(frames)))
    # Under each knob the plate keeps only the model's fixed bushing (a plain dark disc the knob sits
    # on): no white pointer baked in, and every frame's cap covers the bushing completely.
    px, py = int(pv[0]), int(pv[1])
    yy, xx = np.mgrid[-60:61, -60:61]
    disc = (xx * xx + yy * yy) <= 55 * 55
    patch = plate[py - 60:py + 61, px - 60:px + 61, :3].astype(float)
    lum = patch.mean(axis=2)
    bushing = disc & (patch[..., 2] - patch[..., 0] < 40)
    line(lum[disc & bushing].max(initial=0) < 120, "%s: plate under the knob is the plain bushing, no pointer (brightest %.0f)" % (k.upper(), lum[disc & bushing].max(initial=0)))
    covered = True
    for n in names:
        x, y, w, h = boxes[n]
        a = np.array(Image.open(os.path.join(res, n + ".png")).convert("RGBA"))[..., 3]
        ys, xs = np.nonzero(bushing)
        ax = (xs - 60 + px - int(x)); ay = (ys - 60 + py - int(y))
        covered = covered and a[ay, ax].min() >= 250
    line(covered, "%s: every frame's cap covers the bushing (%d px of it)" % (k.upper(), int(bushing.sum())))
for k in ["meter_select", "timing_select", "sidechain_bus"]:
    line(all("vcomp_optical_%s_%d" % (k, i) in boxes and "vcomp_optical_%s_%d_shadow" % (k, i) in boxes for i in range(3)), "%s: three positions, each with its shadow" % k)
for k in ["power_on", "power_off", "in_in", "in_out"]:
    line("vcomp_optical_" + k in boxes and "vcomp_optical_%s_shadow" % k in boxes, k + ": picture and shadow")
line(all("vcomp_optical_" + k in boxes for k in ["lamp_on", "lamp_off", "vu_dial", "vu_dim", "vu_glass", "vu_needle"]), "lamp dark and lit; VU card lit and dim, glass, needle")
nb = boxes["vcomp_optical_vu_needle"]; npv = pivots["vcomp_optical_vu_needle"]
line(abs(nb[0] + nb[2] / 2 - npv[0]) <= 1.5 and nb[1] < npv[1] <= nb[1] + nb[3] + 1, "needle stands straight up from its pivot")
ids = re.findall(r'\.(?:knob|steps|toggle)\("(optical\.\w+)"', dsp)
line(len(ids) == 10 and all('"%s"' % i in face or i.split(".")[1] in ("power", "in") and ('"%s"' % i) in face for i in ids), "every parameter has a control on the face: " + ", ".join(i.split(".")[1] for i in ids))
print("optical faces: " + ("%d FAILED" % fails if fails else "all passed"))
sys.exit(1 if fails else 0)
PY
