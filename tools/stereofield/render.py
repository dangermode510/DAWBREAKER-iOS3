# Turns render.swift's SVG + raw phosphor pixels into one HTML page per view (shot.js has
# Chromium draw them to PNG).
# Usage: python3 -I render.py <dir>
import sys, base64, io, re
from PIL import Image
d = sys.argv[1]
if True:
    for name in ["level", "sample", "lissajous"]:
        svg = open(f"{d}/{name}.svg").read()
        m = re.search(r"data-w='(\d+)' data-h='(\d+)'", svg)
        w, h = int(m.group(1)), int(m.group(2))
        img = Image.frombytes("RGBA", (w, h), open(f"{d}/{name}.rgba", "rb").read())
        # Premultiplied → straight alpha for PNG.
        px = img.load()
        for y in range(h):
            for x in range(w):
                r, g, bl, a = px[x, y]
                if a: px[x, y] = (min(255, r * 255 // a), min(255, g * 255 // a), min(255, bl * 255 // a), a)
        buf = io.BytesIO(); img.save(buf, "PNG")
        svg = svg.replace("__DOTS__", "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode())
        open(f"{d}/{name}.html", "w").write(f"<html><head><meta charset='utf-8'></head><body style='margin:0;background:#000'>{svg}</body></html>")
