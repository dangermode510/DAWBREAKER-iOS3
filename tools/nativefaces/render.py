# Draws a native face scene (main.swift's JSON) as a picture, the way the Metal renderer lays
# each layer: one colour's shapes joined into one coverage, then laid over what is there.
# Text in Inter (the app draws it in the system font). Usage: render.py scene.json out.png [scale]
import os
import json, sys
from PIL import Image, ImageDraw, ImageFont

def font(size, weight):
    name = {'regular': 'Inter-Regular', 'medium': 'Inter-Medium', 'semibold': 'Inter-SemiBold', 'bold': 'Inter-Bold'}[weight]
    for d in ('/usr/share/fonts/opentype/inter/',):
        try: return ImageFont.truetype(d + name + '.otf', max(1, int(round(size))))
        except OSError: pass
    return ImageFont.load_default()

def render(scene, scale=2, ss=2):
    S = scale * ss
    W, H = int(scene['w'] * S), int(scene['h'] * S)
    img = Image.new('RGB', (W, H), (0, 0, 0))
    for l in scene['layers']:
        m = Image.new('L', (W, H), 0)
        d = ImageDraw.Draw(m)
        P = lambda x, y: (x * S, y * S)
        if l['mode'] == 'fill':
            for x, y, w, h in l['rects']:
                if w * S < 1 or h * S < 1: continue
                d.rectangle([x * S, y * S, (x + w) * S - 1, (y + h) * S - 1], fill=255)
            for x, y, w, h in l['ellipses']:
                if w <= 0 or h <= 0: continue
                d.ellipse([x * S, y * S, (x + w) * S, (y + h) * S], fill=255)
            for st in l['strips']:
                if len(st) < 2: continue
                pts = [P(x, t) for x, t, b in st] + [P(x, b) for x, t, b in reversed(st)]
                d.polygon(pts, fill=255)
        else:
            w = l['width'] * S
            for ln in l['lines']:
                pts = [P(x, y) for x, y in ln]
                d.line(pts, fill=255, width=max(1, int(round(w))))
                if l.get('round'):
                    r = w / 2
                    for x, y in pts: d.ellipse([x - r, y - r, x + r, y + r], fill=255)
        if 'clip' in l:
            x, y, w, h = l['clip']
            c = Image.new('L', (W, H), 0)
            ImageDraw.Draw(c).rectangle([x * S, y * S, (x + w) * S, (y + h) * S], fill=255)
            from PIL import ImageChops
            m = ImageChops.multiply(m, c)
        r, g, b, a = l['ink']
        m = m.point(lambda v: int(v * a))
        img.paste(Image.new('RGB', (W, H), (int(r * 255), int(g * 255), int(b * 255))), (0, 0), m)
    img = img.resize((W // ss, H // ss), Image.LANCZOS)
    d = ImageDraw.Draw(img)
    for t in scene['texts']:
        f = font(t['size'] * scale, t['weight'])
        x, y = t['x'] * scale, t['y'] * scale
        r, g, b, a = t['ink']
        anchor = {'left': 'ls', 'center': 'ms', 'right': 'rs'}[t['align']]
        d.text((x, y), t['text'], font=f, fill=(int(r * 255), int(g * 255), int(b * 255)), anchor=anchor)
    if 'scope' in scene:
        # The live vectorscope is its own view on the iPad: a picture of it from
        # tools/stereofield/render.sh (NATIVEFACES_SCOPE=<png>), else its frame.
        x, y, w, h = [v * scale for v in scene['scope']]
        shot = os.environ.get('NATIVEFACES_SCOPE')
        if shot and os.path.exists(shot):
            img.paste(Image.open(shot).convert('RGB').resize((int(w), int(h)), Image.LANCZOS), (int(x), int(y)))
        else:
            d.rectangle([x, y, x + w, y + h], fill=(13, 22, 36), outline=(90, 110, 130))
            d.text((x + w / 2, y + h / 2), 'live vectorscope', font=font(13 * scale, 'regular'), fill=(150, 160, 170), anchor='mm')
    return img

if __name__ == '__main__':
    scene = json.load(open(sys.argv[1]))
    render(scene, float(sys.argv[3]) if len(sys.argv) > 3 else 2).save(sys.argv[2])
