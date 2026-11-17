#!/usr/bin/env python3
"""Shell text floor (UI/ShellTheme.swift ShellType): no shell label is set below 9 pt.

Scans UI/ and Editors/ for `.system(size: N` with N < 9. Exempt, because they keep their own
lettering: plug-in faces and the 500-series (face files, Stock/), the Classic console strip and
VU dial, the LCD bar's printed legends, meter scales, and per line: Classic's printed engraving
(Analog.engraving, Hardware.creamInk, Hardware.ink), SF Symbol glyphs (Image(systemName:)),
and the brand mark."""
import os, re, sys

APP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "DAWBREAKER.swiftpm")
FACE = re.compile(r"(Face|500|Gear|Kit|Analog|Chop|ArpStock|PlaySurface|Tape|Reel|Rack|Console|PluginControl|Immersive)")
FILES_EXEMPT = {"AltLCD.swift", "Hardware.swift", "MeterLeaves.swift", "MixerPluginSlots.swift"}
LINE_EXEMPT = ("Analog.engraving", "Hardware.creamInk", "Hardware.ink", "Image(systemName", 'Text("//")')
SIZE = re.compile(r"\.system\(size:\s*([0-9]+(?:\.[0-9]+)?)\s*[,)]")

failures = []
checked = 0
for folder in ("UI", "Editors"):
    for name in sorted(os.listdir(os.path.join(APP, folder))):
        if not name.endswith(".swift") or FACE.search(name) or name in FILES_EXEMPT:
            continue
        checked += 1
        with open(os.path.join(APP, folder, name), encoding="utf-8") as handle:
            lines = handle.read().splitlines()
        for n, line in enumerate(lines, 1):
            code = line.split("//")[0] if 'Text("//")' not in line else line
            # The style may sit on the modifier line just after the font.
            near = line + (lines[n] if n < len(lines) else "")
            if any(x in near for x in LINE_EXEMPT):
                continue
            for m in SIZE.finditer(code):
                if float(m.group(1)) < 9:
                    failures.append(f"{folder}/{name}:{n}: {m.group(1)} pt")

shell = open(os.path.join(APP, "UI", "ShellTheme.swift"), encoding="utf-8").read()
if "static let floor: CGFloat = 9" not in shell:
    failures.append("ShellType.floor is 9 pt")
if "static let steps: [CGFloat] = [caption, small, body, control, title, heading]" not in shell:
    failures.append("ShellType has its six steps")

for f in failures:
    print("  FAIL", f)
print(f"typescale: {checked} shell files, {len(failures)} below the 9 pt floor")
sys.exit(1 if failures else 0)
