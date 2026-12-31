"""Source-level material parity and composited nominal text contrast."""
from pathlib import Path
from itertools import product
import re

root = Path(__file__).resolve().parents[2] / 'DAWBREAKER.swiftpm'
read = lambda p: (root / p).read_text()
native = read('Model/NativeFace.swift')
suite = read('Model/NativeFaceSuite.swift')
web = read('Resources/PluginFaces/dbface_hud.js')
swiftui = read('UI/InstrumentHUD.swift')
shell = read('UI/SpatialShell.swift')
ink = tuple(map(int, re.search(r'static let dark = FaceInk.rgb\((\d+), (\d+), (\d+)\)', native).groups()))
light = tuple(map(int, re.search(r'static let light = FaceInk.rgb\((\d+), (\d+), (\d+)\)', native).groups()))
cover = float(re.search(r'static let cover: Double = ([\d.]+)', native)[1])
edge = float(re.search(r'static let edge = FaceInk.rgb\(255, 255, 255, ([\d.]+)\)', native)[1])
assert ink == (31,31,31) and light == (237,237,237)
assert cover == 0.90 and edge == 0.22
assert "static let clearCover: Double = 0.25" in native
assert "setHUDClear(ShellTheme.isSpatial)" in read("UI/NativeFaceView.swift")
assert "hudClearFrost()?.25" in web
assert "setClearFrost(clearFrost)" in read("UI/PluginWebFace.swift")
match = re.search(r'HUD_SMOKE=\{ink:(\d+),cover:([.\d]+),edge:([.\d]+),lowW:(\d+),lowH:(\d+)\}', web)
assert float(match[1]) == ink[0] and float(match[2]) == cover and float(match[3]) == edge
assert int(match[4])*int(match[5]) == 2048
assert native.count('HUDSmoke.fill(solid: solidHUDGlass, clear: clearHUDGlass)') == suite.count('HUDSmoke.fill(solid: solidHUDGlass, clear: clearHUDGlass)') == 1
# The HUD uses an explicit neutral pigment, independent of the shell's
# default tint (the Spatial shell now uses smokeRGB rather than popover RGB).
# Verify both the frosted HUD override and the accessibility-solid path.
surface = shell[shell.index('struct SmokedGlassSurface<'):shell.index('private struct WindowBodyFill')]
assert 'palette.spatial && !palette.solidGlass' in surface
assert 'shape.fill(.thinMaterial)' in surface
assert 'if let pigment { shape.fill(pigment.opacity(cover)) }' in surface
assert 'if let pigment { shape.fill(pigment) }' in surface
assert 'material.solidGlass = palette.solidGlass || reduceTransparency || contrast == .increased' in swiftui
assert 'cover: ShellTheme.isSpatial ? HUDSmoke.clearCover : HUDSmoke.cover, pigment: tint' in swiftui
for p in ['UI/InstrumentHUD.swift','UI/SpacesPanel.swift','Editors/NoteHUD.swift','UI/InstrumentFacesModelled.swift','Stock/BreakBoss/BreaKingGraphFace.swift']:
    assert '.modifier(FaceHUDGlass(' in read(p), p
assert 'accessibilityReduceTransparency' in swiftui and 'colorSchemeContrast' in swiftui
assert 'view.setHUDSolid(reduceTransparency || contrast == .increased)' in read('UI/NativeFaceView.swift')
assert 'prefers-reduced-transparency' in web and 'prefers-contrast: more' in web
paint = web[web.index('function frostHUD('):web.index('/* ---- a control')]
assert paint.count('drawImage(') == 2 and paint.count("document.createElement('canvas')") == 1
assert 'getImageData' not in paint and 'requestAnimationFrame' not in paint
def luminance(rgb):
    return sum((c/255/12.92 if c/255<=.04045 else ((c/255+.055)/1.055)**2.4)*weight
               for c,weight in zip(rgb,(.2126,.7152,.0722)))
def contrast(a,b):
    a,b=sorted((luminance(a),luminance(b)))
    return (b+.05)/(a+.05)
def composite(over,under):
    return tuple(o*cover+u*(1-cover) for o,u in zip(over,under))
colors = [(ink, (243,243,245)), (ink,(196,198,202)), (ink,(154,162,173)),
          (ink,(182,186,195)), (light,(22,24,28)), (light,(85,91,102)), (light,(46,50,56))]
count=0; minimum=100
for background in product(range(0,256,17),repeat=3):
    for tint,label in colors:
        c=contrast(composite(tint,background),label)
        assert c >= 4.5,(background,tint,label,c)
        minimum=min(minimum,c); count+=1
print(f'HUD material check: {count:,} nominal contrast composites passed; minimum {minimum:.2f}:1; native/web/SwiftUI source parity passed')
