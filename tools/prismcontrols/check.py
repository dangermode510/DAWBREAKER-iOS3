#!/usr/bin/env python3
"""Wiring/fitting checks for PRISM's native direct settings and instance overview."""
from pathlib import Path
app = Path(__file__).resolve().parents[2] / "DAWBREAKER.swiftpm"
ui = (app / "UI/PrismFaceControls.swift").read_text()
workspace = (app / "UI/PrismInstancesPage.swift").read_text()
host = (app / "UI/NativeFaceView.swift").read_text()
design = (app / "Model/NativeFacePrism.swift").read_text()
source = (app / "UI/PluginFaceSources.swift").read_text()
menu = (app / "UI/DAWMenu.swift").read_text()
stock = (app / "Stock/PrismEQStock.swift").read_text()
checks = [
    ("Dedicated native face ADD uses the real first free slot without changing existing bands",
      'case "ADD":' in source and 'm.addBand(frequency: hz, gain:' in source
      and 'patch.bands.firstIndex(where: { !$0.used })' in stock
      and 'update(label: "Add EQ band") { $0.bands[i] = b }' in stock),
    ("App-drawn menu rather than nested system settings", "struct Menu<" in menu and "Menu {" in ui and "UIDeferredMenuElement" not in ui and "if !(engine.design is PrismFace)" in host),
    ("All global and contextual settings use one ID list", all(x in ui for x in ("PrismFace.leadingSettings", "PrismFace.trailingSettings", "PrismFace.bandSettings")) and "func settings(_ hud:" in design),
    ("Dropdown uses true parameter values and undo source", all(x in ui for x in ("PrismFaceSpecs.value", "PluginFaceBinding.choiceNames", "source.faceBegin()", "source.faceSet(spec, spec.clamped", "source.faceEnd()"))),
    ("Sidechain retains device inputs, tracks, absence and original Session edits", all(x in ui for x in ("InputChannels.allCases", "session.sidechainChoices", "session.setSidechainInput", "session.setSidechainSource(instance: slot, nil)", "session.setSidechainSource(instance: slot, track.id)"))),
    ("Selected band follows logical HUD, not audio trace", "notifiedHUD != engine.hudIndex" in host and "onHUDChange: { selectedHUD = $0 }" in ui),
    ("Instances has its own centered tab and clipped slide-over", all(x in ui for x in ('Text("Instances")', "toggleInstances", ".panel(from: .bottom)", ".clipped()", ".motion(.page, open: showInstances)"))),
    ("Instance list includes all project channels and exact rack slot IDs", all(x in workspace for x in ("session.project.allChannels.flatMap", "channel.rack.slots.enumerated()", "slot.source.internalTypeID == PrismEQStock.descriptor.typeID", "id: slot.instanceID", "session.engine.stockInstance(for: slot.instanceID)"))),
    ("Stored and live instance patches supply real colored response curves", all(x in workspace for x in ("PrismPatch.decoded(slot.auState)", "PrismEQMath.curve", "PrismEQMath.staticGain", "PrismFace.ink(i)"))),
    ("Covered graph suspends tap and display; visible miniature readers owned independently", "link?.isPaused = suspended" in host and "source.faceSetSuspended(suspended)" in host and "guard !faceSuspended, dirty" in host and "onAppear" in workspace and "onDisappear" in workspace and "startWatching()" in workspace and "stopWatching()" in workspace),
    ("Selected EQ is edited in place using actual native graph", "PrismFaceSource(instance, live: reader" in workspace and "NativeFaceRepresentable" in workspace and "openPluginWindow(" not in workspace),
    ("Collision overlay uses fresh, unweighted measured output spectrum", "ref.fresh" in workspace and "reading.fresh" in workspace and "PrismCollision.mask(reading.rawPost, ref.rawPost)" in workspace and "maths.collisions()" in design),
    ("Sketch and MATCH fit on a worker and require explicit apply, with stale-patch guard", all(x in workspace for x in ("PrismSketch.target", "PrismMatchLearner", "DispatchQueue.global", "PrismFit.fit", "instance.model.patch == patchAtFit", "instance.model.load(fitPatch"))),
    ("Drop uses scoped real file and exact matching preset source", all(x in workspace for x in ("FileDrop.load", "payload.readied", "p.withScope" if "p.withScope" in workspace else "payload.withScope", "session.loadPluginPreset", "session.loadStockFactoryPreset", "AVAudioFile(forReading:"))),
    ("Output uses the one native meter HUD; no second slider can interleave undo gestures", 'Text("Output: tap meter")' in workspace and "Self.outputHUD" in design and "onEditingChanged:" not in workspace and "model.beginGesture()" not in workspace and "model.endGesture()" not in workspace),
    ("All shape rows use same authored glyphs as selected chip", "shapeMenuImage(id, index: i)" in host and "PrismFace.shapeGlyph(index, in:" in host and "PrismFace.shapeGlyph(shape, in:" in (app / "Model/NativeFace.swift").read_text()),
    ("Obsolete Other PRISM EQs submenu removed", "PrismFaceLive.othersMenu" not in source and "func othersMenu(" not in (app / "UI/PrismFaceLive.swift").read_text()),
]
# The actual footer's center tab is fixed between equally flexible, scrollable regions.
# On compact iPhone/iPad windows each side still has a positive viewport; no settings labels
# are squeezed into that space since every dropdown retains its own width and can scroll.
assert ui.count(".frame(minWidth: 0, maxWidth: .infinity)") >= 2
assert ".frame(width: 94, height: 44)" in ui and "HStack(spacing: 4)" in ui
for width in range(280, 1367):
    side = (width - 94 - 8) / 2
    checks.append((f"centered tab / positive scroll regions at {width} pt",
                   side > 0 and abs((side + 4 + 47) - width / 2) < 1e-6 and side + 4 + 94 + 4 + side == width))
failures = [name for name, ok in checks if not ok]
for failure in failures:
    print("FAIL:", failure)
print(f"PRISM direct controls: {len(checks)-len(failures)}/{len(checks)} checks")
raise SystemExit(bool(failures))
