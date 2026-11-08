#!/bin/sh
# App icon check (Resources/Assets.xcassets/AppIcon.appiconset), no Xcode needed.
# App Store Connect rejects an app icon with an alpha channel or transparency, and the build
# needs one 1024x1024 universal PNG named in Contents.json (Xcode makes every smaller size
# from it). Pure Python standard library: reads the PNG chunks directly.
# Usage: tools/appicon/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
set_dir="$here/../../DAWBREAKER.swiftpm/Resources/Assets.xcassets/AppIcon.appiconset"
python3 -I - "$set_dir" <<'PY'
import json, os, struct, sys, zlib
folder = sys.argv[1]
fails = []
def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok: fails.append(what)
meta = json.load(open(os.path.join(folder, "Contents.json")))
images = meta.get("images", [])
check(len(images) == 1, "Contents.json lists exactly one icon image")
img = images[0] if images else {}
check(img.get("idiom") == "universal" and img.get("platform") == "ios" and img.get("size") == "1024x1024",
      "the icon is the universal iOS 1024x1024 slot")
path = os.path.join(folder, img.get("filename", ""))
check(os.path.isfile(path), f"{img.get('filename')} exists")
data = open(path, "rb").read()
check(data[:8] == b"\x89PNG\r\n\x1a\n", "file is a PNG")
pos, chunks, idat = 8, [], b""
while pos < len(data):
    n, kind = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + n]
    check(zlib.crc32(kind + body) & 0xffffffff == struct.unpack(">I", data[pos + 8 + n:pos + 12 + n])[0],
          f"chunk {kind.decode()} CRC") if kind in (b"IHDR", b"IEND") else None
    chunks.append(kind)
    if kind == b"IHDR": ihdr = body
    if kind == b"IDAT": idat += body
    pos += 12 + n
w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", ihdr)
check((w, h) == (1024, 1024), f"size {w}x{h} is 1024x1024")
check(ctype == 2, f"colour type {ctype} is RGB (2), no alpha channel")
check(depth == 8, f"bit depth {depth} is 8")
check(b"tRNS" not in chunks, "no tRNS transparency chunk")
check(interlace == 0, "not interlaced")
raw = zlib.decompress(idat)
check(len(raw) == h * (1 + w * 3), "pixel data decodes to the full 1024x1024 RGB image")
print("app icon: " + ("all checks passed" if not fails else f"{len(fails)} FAILED"))
sys.exit(1 if fails else 0)
PY
