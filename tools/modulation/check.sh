#!/bin/sh
# Universal modulation on Linux (no Xcode): the app's own Model/Modulation.swift (sources,
# routes, loop refusal, saving) and Engine/ModulationCore.swift (every source, the route law),
# compiled as they are with a stand-in AutomationTarget. Measures each source's behaviour, the
# depth / bipolar / invert / curve law, clamping, smoothing, and the CPU of a full rack.
# Usage: tools/modulation/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stub.swift" <<'SWIFT'
import Foundation
enum AutomationTarget: Codable, Hashable { case volume, pan, send(Int), parameter(instance: UUID, id: String), dryWet(instance: UUID) }
SWIFT
# The engine plan must run the sources only for tracks with routes, and before the plug-ins.
grep -qF 'if let mod = t.modulation {' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift" || { echo "FAIL the graph runs a track's modulation"; exit 1; }
grep -qF 'guard !dests.isEmpty || !rest.isEmpty else { modulationPlans[track.id] = nil; modulationTargets[track.id] = nil; return nil }' "$app/Engine/ModulationBuild.swift" ||
  { echo "FAIL a track without routes has no plan"; exit 1; }
grep -qF 'for r in rack.routes where r.depth != 0' "$app/Engine/ModulationBuild.swift" || { echo "FAIL only routed sources run"; exit 1; }
# The window's wiring: it stacks, hides with Shift-V, makes room for the docks, closes with ⌘W,
# CONNECT hears every control setter, and knobs carry the ring and the Modulate menu.
rule() { grep -qF "$2" "$app/$1" || { echo "FAIL $3"; exit 1; }; }
rule Model/WindowStack.swift 'case modulation' "the window has its place in the window stack"
rule UI/FloatingWindowStack.swift 'ModulationLayer().zIndex(stack.z(.modulation))' "the window draws in the window stack"
rule UI/ModulationWindow.swift '.floatingWindow(.window(.modulation))' "a press on the window brings it to the front"
rule UI/ModulationWindow.swift '.windowBody(corner: corner)' "the window takes the theme's window body"
rule Model/Session+ModulationWindow.swift 'raiseFloatingWindow(.modulation)' "opening the window brings it to the front"
rule Model/Session+PopUpWindows.swift 'modulationOpen' "Shift-V hides the window with the pop-ups"
rule Model/Session+WindowStack.swift 'if modulationOpen { shown.insert(.modulation) }' "the window counts as shown"
rule UI/DockClearance.swift 'modulationFrame = $0' "the window makes room for the docks"
rule UI/Shortcuts.swift 'case "Modulation (focused track)": session.toggleModulationWindow()' "Shift-M opens the window"
rule UI/Shortcuts.swift 'session.closeModulationWindow() }' "⌘W closes the window when it is in front"
rule Model/Session+MIDILearn.swift 'if modulationPick != nil { modulationTouched(target, channel: channel) }' "CONNECT hears track controls"
rule Model/Session+MIDILearn.swift 'guard midiLearnOn || modulationPick != nil, let channel = channelHolding(instance: instance) else { return }' "CONNECT hears plug-in controls"
rule Model/Session+Controls.swift 'finishModulationPick()' "a turning knob connects when the finger lifts"
rule UI/PluginControlViews.swift 'ModulationRing(session: session, channel: channel, target: target' "plug-in knobs draw the modulation ring"
rule UI/PluginControlViews.swift 'ModulateMenuItems(session: session, channel: channel, target: target)' "plug-in knobs carry the Modulate menu"
rule UI/TracksMenus.swift 'session.openModulationWindow(for: first)' "the track menu opens the window"
rule UI/MixerStripParts.swift 'session.openModulationWindow(for: channelID)' "the mixer strip menu opens the window"
rule Model/Session+ModulationWindow.swift 'endGesture(label: label)' "a slider drag is one undo step"
rule Engine/AudioGraph.swift 'if let mod = b.modulation { mod.runFront(' "an aux runs its modulation before its plug-ins"
rule Engine/AudioGraph.swift 'if let mod = b.modulation { mod.applyStrip(node: b.node) }' "an aux's volume, pan and sends follow its modulation"
rule Engine/AudioGraph.swift 'if let mod = master.modulation { mod.runFront(' "the master runs its modulation"
rule Engine/AudioGraph.swift 'if playing, let auto = b.automation { auto.applyFront(' "an aux plays its automation"
rule Engine/AudioGraph.swift 'if playing, let auto = master.automation { auto.applyStrip(' "the master plays its automation"
rule Engine/AudioGraph.swift 'for k in tracks[i].modKeySources' "a track renders after the tracks its SIDECHAIN modulators hear"
rule Engine/AudioEngine.swift 'for src in c.modulation.keySources' "a SIDECHAIN modulator's key gets a tap"
rule UI/ModulationWindow.swift 'choiceRow("Key", keys, source.keySource)' "a SIDECHAIN picks its key in the window"
rule UI/ModulationWindow.swift '.onDrag { NSItemProvider(object: ModulationDrag.payload(channel: channel, source: source.id) as NSString) }' "a modulator's name drags"
rule UI/PluginControlViews.swift '.modifier(PluginKnobModulationDrop(session: session, channel: channel, target: target))' "plug-in knobs take a dragged modulator"
rule UI/InstrumentFaceKit.swift '.modifier(FaceModulationDrop(modulation: modulation))' "stock face knobs take a dragged modulator"
rule UI/InstrumentFaceKit.swift 'ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: size - 8, tint: accent)' "stock face knobs draw the modulation ring"
rule UI/InstrumentFaceKit.swift 'ModulateMenuItems(session: m.session, channel: m.channel, target: m.target)' "stock face knobs carry the Modulate menu"
rule UI/ApprovedFaces.swift 'modulation: session.faceModulation(instance: instanceID, parameter: k.id)' "500-series face knobs know their modulation target"
rule UI/ApprovedFaces.swift '.modifier(KnobModulation(modulation: modulation))' "500-series face knobs carry the Modulate menu and take drops"
rule UI/ApprovedFaces.swift 'ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: r * 2' "500-series face knobs draw the modulation ring"
rule UI/VintageCompFaces.swift '.modifier(KnobModulation(modulation: modulation))' "vintage compressor knobs carry the Modulate menu and take drops"
rule UI/VintageCompFaces.swift 'ModulationRing(session: m.session' "vintage compressor knobs draw the modulation ring"
rule UI/VintageEQFaces.swift 'ModulateMenuItems(session: m.session, channel: m.channel, target: m.target)' "vintage EQ controls carry the Modulate menu"
rule UI/VintageEQFaces.swift 'VintageModulationDrop(session: handle.session' "vintage EQ controls take a dragged modulator"
rule UI/VintageEQFaces.swift 'ModulationRing(session: m.session' "vintage EQ controls draw the modulation ring"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ m: String) { if ok { passed += 1 } else { failed.append(m) } }
func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }

let sr = 48000.0, frames = 256
func block(beat: Double = 0, tempo: Double = 120, playing: Bool = false) -> ModBlock {
    ModBlock(frames: frames, sampleRate: sr, beat: beat, tempo: tempo, playing: playing)
}
func settings(_ kind: ModSourceKind, _ edit: (inout ModSource) -> Void = { _ in }) -> ModSourceSettings {
    var s = ModSource(kind: kind); s.smoothing = 0; edit(&s); return ModSourceSettings(s)
}
let blockSec = Double(frames) / sr

// LFO waves.
check(near(ModCore.wave(.sine, 0), 0) && near(ModCore.wave(.sine, 0.5), 1) && near(ModCore.wave(.sine, 0.25), 0.5), "SINE: 0 at the start, 1 halfway")
check(near(ModCore.wave(.triangle, 0.25), 0.5) && near(ModCore.wave(.triangle, 0.5), 1), "TRIANGLE rises to 1 halfway")
check(near(ModCore.wave(.sawUp, 0.3), 0.3) && near(ModCore.wave(.sawDown, 0.3), 0.7), "SAW UP and SAW DOWN")
check(ModCore.wave(.square, 0.2) == 1 && ModCore.wave(.square, 0.7) == 0, "SQUARE")

// Locked to the song: the value is the song position's, the same on every play.
do {
    let s = settings(.lfo) { $0.syncBeats = 4; $0.wave = .sawUp }
    var a = ModSourceState(), b = ModSourceState()
    let v1 = ModCore.run(s, &a, block(beat: 1, playing: true))
    _ = ModCore.run(s, &b, block(beat: 3, playing: true))
    let v2 = ModCore.run(s, &b, block(beat: 1, playing: true))
    check(near(v1, 0.25) && near(v2, v1), "LFO on 1 bar: a quarter of the way at beat 1, the same after a jump back")
    let p = settings(.lfo) { $0.syncBeats = 4; $0.wave = .sawUp; $0.phase = 0.5 }
    var c = ModSourceState()
    check(near(ModCore.run(p, &c, block(beat: 1, playing: true)), 0.75), "PHASE moves the cycle's start")
}
// Free running: a 2 Hz LFO comes round every half second.
do {
    let s = settings(.lfo) { $0.sync = false; $0.rateHz = 2; $0.wave = .sawUp }
    var st = ModSourceState()
    let blocks = Int((0.5 / blockSec).rounded())
    var first = 0.0, last = 0.0
    for i in 0..<blocks { let v = ModCore.run(s, &st, block()); if i == 0 { first = v }; last = v }
    check(abs(last - first) < 0.02 || abs(last - first) > 0.97, "a free 2 Hz LFO repeats every 0.5 s (\(first) → \(last))")
    // Stopped but synced: runs at the tempo.
    let t = settings(.lfo) { $0.syncBeats = 1; $0.wave = .sawUp }
    var u = ModSourceState()
    let a = ModCore.run(t, &u, block(tempo: 120))
    let b = ModCore.run(t, &u, block(tempo: 120))
    check(near(b - a, 2 * blockSec, 1e-9), "a synced LFO keeps time with the tempo while stopped (1 beat at 120 = 2 Hz)")
}
// RANDOM: holds within a step, changes on the next, same every run (seeded by its id).
do {
    var src = ModSource(kind: .random); src.smoothing = 0; src.syncBeats = 1
    let s = ModSourceSettings(src)
    var a = ModSourceState(), b = ModSourceState()
    let x1 = ModCore.run(s, &a, block(beat: 0.1, playing: true)), x2 = ModCore.run(s, &a, block(beat: 0.6, playing: true))
    let x3 = ModCore.run(s, &a, block(beat: 1.1, playing: true))
    check(x1 == x2 && x3 != x2, "RANDOM holds through a step and moves on the next")
    check(ModCore.run(s, &b, block(beat: 0.1, playing: true)) == x1, "RANDOM plays the same values on every run")
    var sm = src; sm.smoothRandom = true
    let g = ModSourceSettings(sm); var c = ModSourceState()
    let y1 = ModCore.run(g, &c, block(beat: 2.1, playing: true)), y2 = ModCore.run(g, &c, block(beat: 2.5, playing: true))
    check(y1 != y2, "smooth RANDOM glides inside a step")
}
// STEPS.
do {
    let v = [0.0, 0.5, 1.0, 0.25]
    check(ModCore.steps(v, count: 4, glide: 0, at: 1.3) == 0.5 && ModCore.steps(v, count: 4, glide: 0, at: 5.3) == 0.5, "STEPS: step 2, and again a cycle later")
    check(ModCore.steps(v, count: 2, glide: 0, at: 2.2) == 0, "STEPS: only the first COUNT steps play")
    check(near(ModCore.steps(v, count: 4, glide: 0.5, at: 1.75), 0.75), "STEPS: GLIDE slides into the next step")
}
// SHAPE.
do {
    let pts = [ModShapePoint(time: 0, level: 0), ModShapePoint(time: 0.5, level: 1), ModShapePoint(time: 1, level: 0)]
    check(near(ModCore.shape(pts, 0.25), 0.5) && near(ModCore.shape(pts, 0.5), 1) && near(ModCore.shape(pts, 0.9), 0.2), "SHAPE: straight lines between its points")
    let once = settings(.shape) { $0.points = pts; $0.loops = false; $0.syncBeats = 2 }   // 1 s at 120
    var st = ModSourceState()
    var on = block(tempo: 120); on.noteOns = 1
    _ = ModCore.run(once, &st, on)
    var v = 0.0
    for _ in 0..<Int((0.5 / blockSec).rounded()) { v = ModCore.run(once, &st, block(tempo: 120)) }
    check(v > 0.95, "SHAPE one shot: at the top half way through its length after a note (\(v))")
}
// ENVELOPE: attack, sustain, release.
do {
    let s = settings(.envelope) { $0.attack = 0.05; $0.decay = 0.1; $0.sustain = 0.5; $0.release = 0.2 }
    var st = ModSourceState()
    var on = block(); on.noteOns = 1
    var v = ModCore.run(s, &st, on)
    for _ in 0..<Int((0.05 / blockSec).rounded()) { v = ModCore.run(s, &st, block()) }
    check(v > 0.9, "ENVELOPE reaches the top in its ATTACK (\(v))")
    for _ in 0..<Int((0.5 / blockSec).rounded()) { v = ModCore.run(s, &st, block()) }
    check(near(v, 0.5, 0.01), "ENVELOPE holds SUSTAIN while the note is held (\(v))")
    var off = block(); off.noteOffs = 1
    v = ModCore.run(s, &st, off)
    for _ in 0..<Int((0.3 / blockSec).rounded()) { v = ModCore.run(s, &st, block()) }
    check(v < 0.01, "ENVELOPE falls away in its RELEASE (\(v))")
}
// VELOCITY, NOTE PITCH, PRESSURE, MACRO.
do {
    var on = block(); on.noteOns = 1; on.lastVelocity = 127; on.lastPitch = 0
    var a = ModSourceState(), b = ModSourceState(), c = ModSourceState()
    check(ModCore.run(settings(.velocity), &a, on) == 1 && ModCore.run(settings(.velocity), &a, block()) == 1, "VELOCITY: the last note's, held")
    check(ModCore.run(settings(.pitch), &b, on) == 0, "NOTE PITCH: 0 for the lowest note")
    var pr = block(); pr.pressure = 127
    check(ModCore.run(settings(.pressure), &c, pr) == 1, "PRESSURE follows the key's pressure")
    var m = ModSourceState()
    check(ModCore.run(settings(.macro) { $0.macroValue = 0.3 }, &m, block()) == 0.3, "MACRO is its knob")
}
// FOLLOWER: rises in ATTACK, falls in RELEASE.
do {
    let s = settings(.follower) { $0.attack = 0.01; $0.release = 0.2 }
    var st = ModSourceState()
    var loud = block(); loud.level = 1
    var v = 0.0
    for _ in 0..<Int((0.05 / blockSec).rounded()) { v = ModCore.run(s, &st, loud) }
    check(v > 0.95, "FOLLOWER rises to a loud sound (\(v))")
    for _ in 0..<Int((0.2 / blockSec).rounded()) { v = ModCore.run(s, &st, block()) }
    check(v > 0.25 && v < 0.5, "FOLLOWER falls over its RELEASE, not at once (\(v))")
}
// SIDECHAIN: follows the level the plan hands it (its key's), with the same ATTACK and RELEASE.
do {
    let s = settings(.sidechain) { $0.attack = 0.01; $0.release = 0.2 }
    var st = ModSourceState()
    var loud = block(); loud.level = 1
    var v = 0.0
    for _ in 0..<Int((0.05 / blockSec).rounded()) { v = ModCore.run(s, &st, loud) }
    check(v > 0.95, "SIDECHAIN rises to a loud key (\(v))")
    for _ in 0..<Int((0.2 / blockSec).rounded()) { v = ModCore.run(s, &st, block()) }
    check(v > 0.25 && v < 0.5, "SIDECHAIN falls over its RELEASE (\(v))")
    check(ModSource(kind: .sidechain).attack == 0.005 && ModSource(kind: .sidechain).keySource == nil, "a new SIDECHAIN starts fast and with no key")
}
// Smoothing takes the step out of a MACRO jump.
do {
    var src = ModSource(kind: .macro); src.smoothing = 0.02
    var s = ModSourceSettings(src); var st = ModSourceState()
    _ = ModCore.run(s, &st, block())
    s.macroValue = 1
    let v = ModCore.run(s, &st, block())
    check(v > 0 && v < 0.5, "SMOOTHING glides a jump over several blocks (\(v) after one)")
}
// The route law.
check(near(ModCore.push(source: 0.5, depth: 1, bipolar: true, invert: false, curve: 0), 0), "bipolar: the source's middle leaves the target where it is")
check(near(ModCore.push(source: 1, depth: 0.5, bipolar: true, invert: false, curve: 0), 0.5) &&
      near(ModCore.push(source: 0, depth: 0.5, bipolar: true, invert: false, curve: 0), -0.5), "bipolar swings both ways by DEPTH")
check(near(ModCore.push(source: 0, depth: 0.5, bipolar: false, invert: false, curve: 0), 0), "unipolar: the source's bottom leaves the target where it is")
check(near(ModCore.push(source: 1, depth: 0.5, bipolar: false, invert: true, curve: 0), -0.5), "INVERT pulls the other way")
check(near(ModCore.push(source: 0.5, depth: 1, bipolar: false, invert: false, curve: 1), 0.25) &&
      near(ModCore.push(source: 0.25, depth: 1, bipolar: false, invert: false, curve: -1), 0.5), "CURVE bends the source (x² and √x)")
check(near(ModCore.apply(base: 1000, pushes: 0.25, minimum: 20, maximum: 20020), 6000), "a push is a share of the target's whole range")
check(ModCore.apply(base: 0.9, pushes: 0.5, minimum: 0, maximum: 1) == 1 && ModCore.apply(base: 0.1, pushes: -0.5, minimum: 0, maximum: 1) == 0,
      "two sources that add past the range are held inside it")

// The rack: routes, loops, saving.
var rack = ModRack()
let lfo = rack.addSource(.lfo)!, fol = rack.addSource(.follower)!
let inst = UUID(), other = UUID()
let cutoff = AutomationTarget.parameter(instance: other, id: "cutoff"), pitch = AutomationTarget.parameter(instance: inst, id: "pitch")
check(rack.connect(lfo, to: cutoff, instrumentInstance: inst) != nil && rack.connect(lfo, to: .volume, instrumentInstance: inst) != nil,
      "one source reaches several targets")
check(rack.connect(fol, to: cutoff, instrumentInstance: inst) != nil && rack.routes(to: cutoff).count == 2, "several sources reach one target")
check(rack.connect(lfo, to: cutoff, instrumentInstance: inst) == nil, "a second route between the same two is refused")
check(rack.connect(fol, to: pitch, instrumentInstance: inst) == nil, "a FOLLOWER can't move the instrument it listens to (no loop)")
check(rack.connect(lfo, to: pitch, instrumentInstance: inst) != nil, "an LFO can move the instrument")
rack.removeSource(lfo)
check(rack.routes.allSatisfy { $0.source == fol } && rack.sources.count == 1, "removing a source removes its routes")
for _ in 0..<40 { rack.addSource(.lfo) }
check(rack.sources.count == ModRack.maxSources, "no more than \(ModRack.maxSources) sources")
let data = try! JSONEncoder().encode(rack)
check((try? JSONDecoder().decode(ModRack.self, from: data)) == rack, "the rack saves and loads unchanged")
// SIDECHAIN keys: only routed ones are kept, each channel once; a SIDECHAIN may move the
// instrument (it hears another channel, not the instrument).
do {
    var r = ModRack()
    let key = UUID()
    let a = r.addSource(.sidechain)!, b = r.addSource(.sidechain)!, c = r.addSource(.sidechain)!
    r.updateKey(a, key); r.updateKey(b, key); r.updateKey(c, UUID())
    check(r.keySources.isEmpty, "a SIDECHAIN with no route needs no key")
    _ = r.connect(a, to: .volume, instrumentInstance: inst); _ = r.connect(b, to: cutoff, instrumentInstance: inst)
    check(r.keySources == [key], "two routed SIDECHAINs on one key: one key kept (\(r.keySources.count))")
    check(r.connect(a, to: pitch, instrumentInstance: inst) != nil, "a SIDECHAIN can move the instrument")
    let saved = try! JSONEncoder().encode(r)
    check((try? JSONDecoder().decode(ModRack.self, from: saved))?.source(a)?.keySource == key, "the key saves with the song")
}
let old = #"{"kind":"lfo","name":"OLD"}"#.data(using: .utf8)!
let decoded = try? JSONDecoder().decode(ModSource.self, from: old)
check(decoded?.name == "OLD" && decoded?.syncBeats == 1 && decoded?.wave == .sine, "a source saved before a setting existed opens with its default")

// CPU: a full rack (16 sources, 64 routes) per 256-frame block.
do {
    let kinds: [ModSourceKind] = [.lfo, .envelope, .shape, .random, .steps, .velocity, .pitch, .pressure, .follower, .macro, .lfo, .random, .steps, .lfo, .shape, .envelope]
    var s = kinds.map { k -> ModSourceSettings in var x = ModSource(kind: k); x.sync = k != .random; return ModSourceSettings(x) }
    var st = [ModSourceState](repeating: ModSourceState(), count: 16)
    var vals = [Double](repeating: 0, count: 16)
    var sink = 0.0
    let blocks = 40_000
    let t0 = DispatchTime.now().uptimeNanoseconds
    for n in 0..<blocks {
        var b = block(beat: Double(n) * 0.01, playing: true); b.level = 0.3; if n % 50 == 0 { b.noteOns = 1 }
        for i in 0..<16 { vals[i] = ModCore.run(s[i], &st[i], b) }
        for r in 0..<64 { sink += ModCore.apply(base: 0.5, pushes: ModCore.push(source: vals[r % 16], depth: 0.3, bipolar: true, invert: r % 3 == 0, curve: 0.2), minimum: 0, maximum: 1) }
    }
    let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
    s[0].macroValue = sink
    let pct = secs / (Double(blocks * frames) / sr) * 100
    print(String(format: "modulation CPU: %.3f %% of one core (16 sources, 64 routes, 48 kHz, 256-frame blocks)", pct))
    check(pct < 0.25, "a full modulation rack stays under 0.25 % of one core (\(pct) %)")
}

// The Modulation window (Model/ModulationRules.swift): CONNECT, the knob ring, the sliders.
do {
    let ch = UUID(), other = UUID(), src = UUID()
    let pick = ModulationPick(channel: ch, source: src)
    check(pick.touched(channel: ch) == .connect, "CONNECT wires a control moved on its own track")
    check(pick.touched(channel: other) == .otherTrack, "CONNECT refuses a control on another track")
    let both = ModulationRingMath.reach(base: 0.5, routes: [(0.25, true, false)])
    check(near(both.lowerBound, 0.25) && near(both.upperBound, 0.75), "a ± route's ring spans depth both ways (\(both))")
    let up = ModulationRingMath.reach(base: 0.5, routes: [(0.25, false, false)])
    check(near(up.lowerBound, 0.5) && near(up.upperBound, 0.75), "a + route's ring spans upward only (\(up))")
    let inv = ModulationRingMath.reach(base: 0.5, routes: [(0.25, false, true)])
    check(near(inv.lowerBound, 0.25) && near(inv.upperBound, 0.5), "an inverted + route's ring spans downward (\(inv))")
    let held = ModulationRingMath.reach(base: 0.9, routes: [(0.5, true, false), (0.3, false, false)])
    check(near(held.lowerBound, 0.4) && near(held.upperBound, 1), "two routes add, held inside the range (\(held))")
    check(near(ModulationRingMath.share(-12, minimum: -60, maximum: 6), 48.0 / 66), "a value reads as its share of the range")
    for (name, law, values) in [("seconds", ModSliderLaw.seconds, [0.001, 0.02, 1, 10]), ("hertz", ModSliderLaw.hertz, [0.01, 0.5, 2, 50]),
                                ("depth", ModSliderLaw.depth, [-1, -0.3, 0, 0.75, 1]), ("curve", ModSliderLaw.curve, [-1, 0, 0.4]),
                                ("smoothing", ModSliderLaw.smoothing, [0, 0.005, 0.2, 1]), ("phase", ModSliderLaw.phase, [0, 0.25, 1])] {
        for v in values { check(near(law.value(law.position(v)), v, 1e-9), "\(name): \(v) survives slider and back") }
        check(near(law.position(law.value(0)), 0) && near(law.position(law.value(1)), 1), "\(name): the slider's ends are the range's ends")
    }
    check(near(ModSliderLaw.depth.position(0), 0.5), "DEPTH 0 sits in the slider's middle")
    check(ModSliderLaw.depth.text(0.5) == "+50 %" && ModSliderLaw.depth.text(-0.25) == "-25 %", "DEPTH reads signed percent")
    check(ModSliderLaw.seconds.text(0.02) == "20 ms" && ModSliderLaw.seconds.text(2.5) == "2.50 s", "times read ms under a second")
    check(near(ModSliderLaw.hertz.position(sqrt(0.01 * 50)), 0.5, 1e-9), "RATE: equal ratios get equal travel")
    let noteBeats = ModSliderLaw.noteLengths.map(\.beats)
    check(noteBeats == noteBeats.sorted() && Set(noteBeats).count == noteBeats.count && noteBeats.contains(1), "synced rates rise, none twice, 1/4 among them")
    let pts = ModSource(kind: .shape).points
    check(ModShapeEdit.nearest(pts, to: (0.12, 0.95)) == 1, "a press takes the nearest shape point")
    let m0 = ModShapeEdit.moved(pts, 0, time: 0.4, level: 0.7)
    check(near(m0[0].time, 0) && near(m0[0].level, 0.7), "the first point stays at the start, its level moves")
    let mLast = ModShapeEdit.moved(pts, pts.count - 1, time: 0.2, level: -3)
    check(near(mLast[pts.count - 1].time, 1) && near(mLast[pts.count - 1].level, 0), "the last point stays at the end, level held to 0…1")
    let mid = ModShapeEdit.moved(pts, 2, time: 0.01, level: 0.5)
    check(near(mid[2].time, pts[1].time), "a middle point can't pass its neighbour (\(mid[2].time))")
    check(ModShapeEdit.moved(pts, 9, time: 0, level: 0) == pts, "a point that isn't there changes nothing")
}

// Drag and drop: the payload carries the channel and the source and reads back; other text doesn't.
do {
    let c = UUID(), s = UUID()
    let back = ModulationDrag.parse(ModulationDrag.payload(channel: c, source: s))
    check(back?.channel == c && back?.source == s, "a dragged modulator's payload reads back")
    check(ModulationDrag.parse("hello") == nil && ModulationDrag.parse(ModulationDrag.prefix + "x:y") == nil, "other dropped text is not a modulator")
}

extension ModRack {
    mutating func updateKey(_ id: UUID, _ key: UUID) { if let i = sources.firstIndex(where: { $0.id == id }) { sources[i].keySource = key } }
}

print("modulation: \(passed) passed, \(failed.count) failed")
for f in failed { print("FAIL \(f)") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stub.swift" "$app/Model/ModSource.swift" "$app/Model/Modulation.swift" "$app/Engine/ModulationCore.swift" "$app/Model/ModulationRules.swift" "$app/Model/PluginWindowLayout.swift" "$work/main.swift" -o "$work/mod"
"$work/mod"
echo "modulation: pass"
