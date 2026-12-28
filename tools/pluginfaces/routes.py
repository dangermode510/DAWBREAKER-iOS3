#!/usr/bin/env python3
"""Determine actually reachable canvas faces from the native and web dispatch tables.
Fail closed if a route changes instead of silently omitting a newly reachable face.
"""
import json
import re
import sys
from pathlib import Path
app = Path(sys.argv[1])
def read(path):
    return (app / path).read_text()
def names(s):
    body = re.search(r'static let names(?:\s*:\s*Set<String>)?\s*=\s*\[(.*?)\]', s, re.S)
    if not body:
        raise ValueError("face registry names list missing")
    return set(re.findall(r'"([^"\n]+)"', body[1]))
host = read("UI/NativeFaceView.swift")
has = re.search(r'static func has\(_ name: String\) -> Bool \{(.*?)\n    \}', host, re.S)
assert has, "native stock route changed"
families = dict(BandFaces="Bands", DelayFaces="Delay", DriveFaces="Drive", DynamicsFaces="Dynamics",
                LaneFaces="Lanes", MeterFaces="Meters", ModulationFaces="Modulation", SpectrumFaces="Spectrum",
                StereoFaces="Stereo", UtilityFaces="Utility")
assert set(re.findall(r'(\w+)\.names\.contains\(n\)', has[1])) == set(families), "native family table changed"
direct = re.search(r'\[(.*?)\]\.contains\(n\)', has[1], re.S)
assert direct, "native dedicated face list changed"
native = set(re.findall(r'"([^"\n]+)"', direct[1]))
for file in families.values():
    native |= names(read(f"Model/NativeFace{file}.swift"))
kit = read("Stock/Kit/KitPlugin.swift")
assert kit.index("if NativeFaces.has(definition.name)") < kit.index("if PluginFaceDesigns.has(definition)"), "native kit route no longer precedes web fallback"
midi = read("UI/PluginWindowView.swift")
assert "if NativeMidiFace.names.contains(midiModule.displayName)" in midi and "PluginWebFace(midiModule.displayName)" in midi, "MIDI route changed"
native |= names(read("Model/NativeMidiFace.swift"))
catalog = read("Stock/StockPlugins.swift")
for name, stem, face in [("PRISM EQ","PrismEQ","NativePrismFace"), ("DOWNSHIFT","Downshift","NativeDownshiftFace"), ("RED CLIP","RedClip","NativeRedClipFace")]:
    src = read(f"Stock/{stem}Stock.swift")
    assert f"{stem}Stock.descriptor," in catalog
    assert f'AnyView({face}(instance: self))' in src
    native.add(name)
assert not any(re.search(r'danger[.]prismeq|"PRISM EQ"', p.read_text()) for p in (app / "Stock/Kit").rglob("*.swift")), "alternate PRISM kit route found"
web = names(read("Model/PluginFaceBridge.swift"))
assert native <= web, f"native route missing from face inventory: {native-web}"
reachable = web - native
assert reachable, "expected shipped canvas fallback disappeared; review new route"
print(json.dumps(sorted(reachable)))
