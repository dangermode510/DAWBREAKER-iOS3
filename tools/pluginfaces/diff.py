# Pixel comparison of compare.js's pairs: share of pixels whose colour differs by more than 24 (sum of RGB).
import json, sys
from PIL import Image
import numpy as np
out = sys.argv[1]
res = json.load(open(out + "/result.json"))
worst = 0
for r in res:
    a = np.asarray(Image.open(f"{out}/{r['file']}_approved.png").convert("RGB"), dtype=np.int16)
    b = np.asarray(Image.open(f"{out}/{r['file']}_app.png").convert("RGB"), dtype=np.int16)
    if a.shape != b.shape:
        print(f"{r['name']:<20} SIZE {a.shape} vs {b.shape}"); worst = 100; continue
    d = (np.abs(a - b).sum(axis=2) > 24).mean() * 100
    worst = max(worst, d)
    errs = (" APP ERROR: " + r["errB"][0]) if r["errB"] else ""
    print(f"{r['name']:<20} {d:7.3f} % pixels differ{errs}")
print(f"faces: {len(res)}, largest difference {worst:.3f} %")
