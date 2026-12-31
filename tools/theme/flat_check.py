#!/usr/bin/env python3
"""Source wiring + independent sRGB alpha/contrast checks for flat Spatial controls.

This is not an iPad render or a SwiftUI typecheck. Parse numeric values from the source
palette and opacity table, rather than comparing only a hypothetical design.
"""
from pathlib import Path
import re

app = Path(__file__).resolve().parents[2] / 'DAWBREAKER.swiftpm'
ui = app / 'UI'
checks = 0
fails = []

def check(c, label):
    global checks
    checks += 1
    if not c:
        fails.append(label)

def source(name):
    return (ui / name).read_text()

def section(s, start, end):
    return s.split(start, 1)[1].split(end, 1)[0]

def active_code(s):
    return '\n'.join(l.split('//', 1)[0] for l in s.splitlines())

spatial = source('SpatialShell.swift')
neu = source('Neumorphism.swift')
palette = source('Palette.swift')

check('static func backdropRGB(_ p: ColorPalette) -> PaletteRGB { p.canvasRGB }' in spatial,
      'static backdrop must follow the palette canvas, not a blue lighting effect')
check('Color(hue: hue, saturation:' in spatial and 'CustomBackdrop' in spatial,
      'saved custom hue remains available')
check('colors: [fill.opacity(opacity), fill.opacity(opacity)]' in spatial,
      'frost cover must be uniform over the whole shape')
check(spatial.count('colors: [edge, edge]') == 2, 'flat normal and increased-contrast rims')
for name, body in [
    ('SpatialGlass', section(spatial, 'struct SpatialGlass', 'struct SpatialBar')),
    ('SpatialBar', section(spatial, 'struct SpatialBar', 'struct ShellBackdrop')),
    ('Precision controls', section(neu, 'private var vector: some View', 'struct NeuBar')),
    ('main fader', section(source('AltShell.swift'), 'struct AltFader: View', '\n}\n')),
    ('dock fader', section(source('FaderDock.swift'), 'struct DockFader: View', '\n}\n')),
    ('track power', section(source('TrackPowerLight.swift'), 'struct TrackPowerLight: View', '\n}\n')),
    ('modern knob', section(source('SpatialFX.swift'), 'struct SpatialFXKnobArt: View', 'struct SpatialFXDial')),
    ('modern fallback', source('StockFaceHybrid.swift')),
    ('new track carousel style', section(source('NewTrackCarouselView.swift'), 'enum NewTrackCarouselStyle', '\n}\n')),
    ('stock hot-cue pad', section(source('QuickSamplerFace.swift'), 'private var pressGate = PressGate()', '\n}\n')),
]:
    code = active_code(body)
    check(not re.search(r'\.shadow\(|RadialGradient\(|AngularGradient\(|\.blur\(', code),
          f'{name}: no visual depth')
    check(not re.search(r'gradient.*startPoint', code.replace('LinearGradient(colors: [edge, edge], startPoint: .top, endPoint: .bottom)', ''), re.I), f'{name}: no directional fill')
press = section(source('AltShell.swift'), 'struct ShellKeyPress: ButtonStyle', 'extension View')
check('.brightness(down ? Self.darken : 0)' in press and '.scaleEffect' not in press,
      'flat press feedback retains size')
check('reduceMotion ? nil' in press, 'reduce motion remains honored')
check('paletteWatch.hud && !onFace' in neu and 'paletteWatch.spatial && !onFace' in neu and 'soft\n' in neu,
      'explicit hardware faces retain their own separate treatment')
check('if p.spatial || p.crayon {\n            Color.clear' in spatial, 'Spatial window has no duplicate shade or cast depth')
check(spatial.count('shape.fill(.thinMaterial)') == 1, 'one native compositor material recipe')
check('palette.spatial && !palette.solidGlass' in spatial and 'shape.fill(palette.popover)' in spatial, 'accessibility and Precision Dark bypass backdrop sampling')
check('tint.opacity(region.muted || heldQuiet ? 0.16 : 1)' in source('TracksRegionView.swift'),
      'flat solid active clip color; quiet clips retain opacity')
check('shape.fill(palette.popover.opacity(cover))' in palette, 'modal uses tested uniform cover')
check('shape.strokeBorder' in palette, 'modal retains visible edge')
check('if p.strongEdges {' in spatial, 'separate strong contrast rim')
# Shared material wiring: overlapping windows use one live compositor sample; fixed sibling
# panes tint one bounded blurred arrangement backing (never a duplicate interactive view).
for file in ('RootView.swift','FaderDock.swift','EffectBrowserView.swift','QuickTrackView.swift','TrackInspectorPanel.swift'):
    check('MenuGlass(blursBackdrop: false)' in source(file), file + ': fixed dock uses shared passive backing without another material sample')
for file in ('SettingsWindow.swift','UserManualReader.swift','NewTrackPanel.swift'):
    check('.background(MenuGlass())' in source(file), file + ': overlapping window shared material')
for file in ('DAWMenu.swift','HelpTip.swift','NewTapeWindow.swift','InstaMasterWindow.swift'):
    check('SmokedGlassSurface(shape:' in source(file), file + ': app-drawn overlay material')
for file in ('AudioTrackInputMenu.swift','TrackFocusViews.swift','QuickTrackView.swift','MIDIFileDropChoiceView.swift','MixGroupsPanel.swift'):
    s = source(file)
    check('.smokedPopover(paletteWatch)' in s and '.shellPopoverScene()' in s, file + ': Spatial native popover bypasses opaque canvas')
check('background && !(smokedPopover && p.spatial)' in palette, 'only shell popovers bypass the Spatial canvas')
check('SmokedGlassSurface(shape: shape, palette: paletteWatch, cover: SpatialLook.windowOpacity(paletteWatch))' in spatial, 'floating windows (including Play Surface) own one material')
check('TimelineView' not in spatial and 'CADisplayLink' not in spatial, 'no material frame timer')
backdrop = section(spatial, 'struct DockArrangementBackdrop: View', '// MARK: - Floating windows')
root = source('RootView.swift')
for code in ('Canvas { context, size in', 'blurred.addFilter(.blur(radius: blurRadius))', 'for region in track.regions',
             'map.x(region.startBeats)', 'map.width(region.lengthBeats)', '.intersection(bleed)',
             'visibleClips < 512', '.allowsHitTesting(false)', '.accessibilityHidden(true)'):
    check(code in backdrop, 'passive real arrangement backdrop: ' + code)
for code in ('paletteWatch.spatial && !paletteWatch.solidGlass', 'tracks: session.project.arrangeTracks',
             'DockArrangementBackdrop(scroll: session.arrangeScroll', '.background { if frostDocks { ShellBackdrop() } }'):
    check(code in root, 'backdrop wired only behind Spatial docks; real editing area crisp: ' + code)
check('TracksAreaView()' not in backdrop and 'RegionView(' not in backdrop, 'no duplicate interactive tracks, waveforms or gestures')
smoke_hex = re.search(r'p\.spatial && !p\.solidGlass && !p\.isLight \? PaletteRGB\(hex: (0x[\dA-Fa-f]+)\)', spatial).group(1)
check('ColorPalette.spatialPalette(id, tone: tone)' in palette and 'p.textSecondaryRGB = spatialDarkSecondaryRGB' in palette, 'live Spatial ink and self-test use the same recipe')
check('paletteWatch.spatial && !paletteWatch.solidGlass' in source('SettingsWindow.swift') and '? 0.18 : paletteWatch.isLight' in source('SettingsWindow.swift'), 'Settings does not bury the frost behind a heavy black scrim')



# A compact parser for the deliberately literal PaletteRGB role table.
def rgb(h):
    x = int(h, 16)
    return tuple(((x >> shift) & 255) / 255 for shift in (16, 8, 0))

def mix(a,b,alpha):
    return tuple((1-alpha)*x + alpha*y for x,y in zip(a,b))

def lum(c):
    def linear(x): return x/12.92 if x <= .04045 else ((x+.055)/1.055)**2.4
    return sum(x*y for x,y in zip(map(linear,c),(.2126,.7152,.0722)))

def contrast(a,b):
    hi,lo = sorted((lum(a),lum(b)),reverse=True)
    return (hi+.05)/(lo+.05)

def roles(line):
    return {k: rgb(v) for k,v in re.findall(r'(\w+RGB):\s*\.init\(hex:\s*(0x[\dA-Fa-f]+)\)', line)}

def opacity(name, id, tone):
    light = tone != "dark"
    # Each getter's exact Swift table. Translate its ternaries directly to test values,
    # guarded against source changes so a future different cover isn't silently ignored.
    body = section(spatial, 'static func '+name+'(', '\n    }') if name in ('paneOpacity','windowOpacity','contextMenuOpacity') else spatial.split('static func '+name+'(',1)[1].split('\n',1)[0]
    check('p.solidGlass ? 1 :' in body, f'{name}: accessibility solid fallback')
    tables = {
        'paneOpacity': ('p.id == .graphite ? 0.76 : 0.60', .60 if light or id != 'graphite' else .76),
        'windowOpacity': ('p.isLight ? (p.tone == .white ? 0.84 : 0.78) : 0.85', .84 if tone == 'white' else .78 if tone == 'grey' else .85),
        'plateOpacity': ('p.isLight ? 0.30 : p.id == .graphite ? 0.48 : 0.42', .30 if light else .48 if id == 'graphite' else .42),
        'contextMenuOpacity': ('p.isLight ? 0.84 : 0.85', .84 if light else .85)
    }
    rule, cover = tables[name]
    check(rule in body, f'{name}: contrast regression follows actual cover')
    return cover

dark = section(palette, 'static func make(_ id: PaletteID) -> ColorPalette', 'static let all:')
baseRoles = {}
for id, area in re.findall(r'case \.(\w+):\s*(.*?)(?=\n        case \.|\n        \})', dark, re.S):
    baseRoles[id] = roles(area)
check(set(baseRoles) == {'studioBlack','graphite','midnightBlue','red'}, 'all four source palettes parsed')
light = section(palette, 'static func make(_ id: PaletteID, tone:', 'static func shell(')
lightRoles = {t: roles(section(light, 'case .'+t+':','case .grey:') if t == 'white' else light.split('case .grey:',1)[1])
              for t in ('white','grey')}
darkPrimary = rgb(re.search(r'darkTextPrimaryRGB = PaletteRGB\(hex: (0x[\dA-Fa-f]+)',palette).group(1))
darkSecondary = rgb(re.search(r'spatialDarkSecondaryRGB = PaletteRGB\(hex: (0x[\dA-Fa-f]+)',palette).group(1))
black,white = rgb('0x000000'),rgb('0xFFFFFF')
minima = {'bare smoked glass primary': 100, 'bare smoked glass secondary': 100, 'key': 100, 'panel primary': 100, 'panel secondary': 100, 'list primary': 100, 'list secondary': 100, 'modal primary': 100, 'modal secondary': 100}

def verify(a,b,target,label,kind):
    c = contrast(a,b)
    minima[kind] = min(minima[kind],c)
    check(c >= target, f'{label}, {kind}: {c:.2f}:1 below {target}:1')

for id,base in baseRoles.items():
    for tone in ('dark','grey','white'):
        light = tone != 'dark'
        p = lightRoles[tone] if light else base
        name = f'{id}/{tone}'
        primary = p.get('textPrimaryRGB',darkPrimary)
        secondary = p.get('textSecondaryRGB',darkSecondary)
        pane = opacity('paneOpacity',id,tone)
        window = opacity('windowOpacity',id,tone)
        plate = opacity('plateOpacity',id,tone)
        menu = opacity('contextMenuOpacity',id,tone)
        smoke = p['popoverRGB'] if light else rgb(smoke_hex)
        if not light:
            floor = mix(black, smoke, window)
            check(min(floor) >= 44/255 and max(floor)-min(floor) <= 1/255, name + ': empty dock stays neutral grey, not black')
        # Actual tint-only separation (before the platform material), not a hypothetical alpha.
        # Ensure the broad color patch can still affect the window instead of nearly opaque grey.
        transmission = 1 - window
        check(.15 <= transmission <= .28, name + ': window must transmit 15–28% before native frost')
        check(max(abs(a-b) for a,b in zip(mix(black,smoke,window),mix(rgb('0x00A3FF'),smoke,window))) >= .15,
              name + ': a saturated region changes the smoked body')
        for behind in (black, white, rgb('0xE0302A'), rgb('0x00FF00'), rgb('0x0000FF')):
            win = mix(behind,smoke,window)
            verify(primary,win,7,name,'bare smoked glass primary')
            verify(secondary,win,4.5,name,'bare smoked glass secondary')
            panel = mix(win,p['panelRGB'],pane)
            key = mix(win,p['controlRGB'],pane)
            verify(primary,panel,7,name,'panel primary')
            verify(secondary,panel,4.5,name,'panel secondary')
            verify(primary,key,4.5,name,'key')
            dim = mix(behind,black,.16 if light else .31)
            modal = mix(dim,smoke,menu)
            verify(primary,modal,7,name,'modal primary')
            verify(secondary,modal,4.5,name,'modal secondary')
            settings = mix(mix(behind,black,.18),smoke,window)
            verify(primary,settings,7,name,'bare smoked glass primary')
            verify(secondary,settings,4.5,name,'bare smoked glass secondary')
        listBg = mix(p['canvasRGB'],p['panelRGB'],plate)
        verify(primary,listBg,7,name,'list primary')
        verify(secondary,listBg,4.5,name,'list secondary')

# Crayon Session is a real third shell, not a project property. Test actual palette literals
# against worst grain extremes (up to 16% white or brown on a lit wax fill).
crayon = section(palette, 'static func crayonPaper(', '/// Precision Dark:')
paper = roles(crayon)
for surface in ['canvasRGB', 'panelRGB', 'popoverRGB', 'controlRGB', 'wellRGB']:
    for ink in ['textPrimaryRGB', 'textSecondaryRGB']:
        check(contrast(paper[surface], paper[ink]) >= 4.5, f'Crayon {ink} / {surface}')
        check(contrast(mix(paper[surface], rgb('A52A2A'), .16), paper[ink]) >= 4.5,
              f'Crayon graphite on darker paper tooth: {ink} / {surface}')
for accent in re.findall(r'accent = (0x[\dA-Fa-f]+)', crayon):
    for paperRole in ['canvasRGB','panelRGB','wellRGB']:
        check(contrast(rgb(accent), paper[paperRole]) >= 3, 'Crayon accent distinguishable on ' + paperRole)
    check(contrast(rgb(accent), paper['accentInkRGB']) >= 4.5, 'Crayon accent/white label')

for f in fails: print('FAIL:',f)
print(f'Flat UI: {checks-len(fails)}/{checks} source and contrast checks passed')
print('Minimum WCAG contrast:', ', '.join(f'{k}={v:.2f}:1' for k,v in minima.items()))
raise SystemExit(bool(fails))
