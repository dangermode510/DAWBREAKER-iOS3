#!/usr/bin/env python3
"""Source integration check for the three graph-first instruments; no Apple SDK required."""
from pathlib import Path
import re
app = Path(__file__).resolve().parents[2] / 'DAWBREAKER.swiftpm'
model = (app/'UI/InstrumentFacesModelled.swift').read_text()
dsp = (app/'Engine/Kit/ModelledDSP.swift').read_text()
face = (app/'Stock/BreakBoss/BreaKingGraphFace.swift').read_text()
entry = (app/'Stock/BreakBoss/BBFaceplateView.swift').read_text()
pads = (app/'Stock/BreakBoss/BBScopeAndPads.swift').read_text()
registry = (app/'Stock/Kit/KitInstruments.swift').read_text()
for prefix, expected in {
    'chamber': {'section','players','spread','width','vibrato','vibRate','bow','body','attack','release','room'},
    'hornline': {'instrument','players','spread','brightness','breath','growl','mute','scoop','vibrato','attack','release','room'}
}.items():
    observed = set(re.findall(rf'"{prefix}\.([a-zA-Z]+)"', model))
    assert expected <= observed, (prefix, expected-observed)
    for suffix in expected | {'artic','dynSource','keyswitch'}:
        assert f'"{prefix}.{suffix}"' in dsp, (prefix,suffix)
    assert f'InstrumentFaces.{prefix}($0)' in registry
    assert f'FaceHUDSection.voice("{prefix}"' in model
assert all(x in model for x in ('prefix + ".artic"', 'prefix + ".keyswitch"', 'prefix + ".dynSource"',
                                'KitFaceMeters.level','FaceStrikeScreen(instance','ChamberScreen(instance',
                                'FacePiano(instance','whites: 36','hud = nil'))
assert 'if controller.isPlugin {' in entry and 'BreaKingGraphFace(controller:' in entry
for x in ('BreaKingPadKeys.graphRows','BreaKingPadKeys.letters','PadView(controller:', 'TrackFX.params(controller.mode)',
          'controller.selectMode(', 'controller.selectPlayMode(', 'controller.playedSample(selected)',
          'ScopeView(controller:', 'KitBrowserPanel(controller:', 'PatternBrowserPanel(controller:', 'controller.panic()'):
    assert x in face, x
assert 'controller.padDown(pad' in pads and 'controller.padRelease(pad)' in pads
assert 'KnockController.dawPadNote?(controller, Pad.firstNote + pad' in pads
assert 'handleDrop(providers)' in pads
assert 'Image(L.' not in face and 'plateImageName(' not in face, 'No baked faceplate or simulated meter allowed'
print('Graph-first instrument source integration: passed.')
