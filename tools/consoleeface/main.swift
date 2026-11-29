// CONSOLE E stock plug-in check: the face's every control through the real touch code, every
// audio control heard, the core strip DSP unchanged, the new controls measured, CPU.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "PASS  " : "FAIL  ") + what)
    if !ok { failures += 1 }
}
let appPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "DAWBREAKER.swiftpm"

// MARK: A plain parameter store with the plug-in's specs (what FaceState is on the iPad)

final class Store: VintageParameters {
    var values: [Double] = ConsoleEChannel.params.map(\.spec.defaultValue)
    var gestures = 0
    func spec(_ id: String) -> ParameterSpec { ConsoleEChannel.params[ConsoleEChannel.ix[id]].spec }
    func value(_ id: String) -> Double { values[ConsoleEChannel.ix[id]] }
    func range(_ id: String) -> (min: Double, max: Double, def: Double) { let p = spec(id); return (p.minimum, p.maximum, p.defaultValue) }
    func begin() { gestures += 1 }
    func set(_ id: String, _ v: Double) { values[ConsoleEChannel.ix[id]] = spec(id).clamped(v) }
    func end() {}
    func position(_ id: String, of v: Double) -> Double { spec(id).normalized(v) }
    func value(_ id: String, atPosition t: Double) -> Double { spec(id).denormalized(t) }
}

let panel = ConsoleEFaceArt.panel
let scale: CGFloat = ConsoleEFaceArt.openWidth / ConsoleEFaceArt.size.width   // screen points per plate pixel (the window's opening size)

/// Presses a control where a finger would and moves it: knobs / fader dragged `dy` screen points,
/// keys tapped. Returns the store after.
@discardableResult
func touch(_ store: Store, _ index: Int, dy: CGFloat = -120) -> Bool {
    let c = panel.controls[index]
    let plate = c.hit.target
    let screen = CGPoint(x: plate.x * scale, y: plate.y * scale)
    guard var t = VintageTouch(panel: panel, plate: plate, screen: screen, scale: scale, params: store) else { return false }
    var taps = VintageTaps()
    switch c.action {
    case .knob, .fader, .selector:
        var p = screen
        for _ in 0..<12 { p.y += dy / 12; t.move(to: p, fine: false, params: store) }
    default: break
    }
    t.end(params: store, taps: &taps)
    return true
}

// MARK: 1. Every control: its own place takes the touch, and the touch moves it

let ids = Set(ConsoleEChannel.params.map { $0.spec.id.rawValue })
for (i, c) in panel.controls.enumerated() {
    check(ids.contains(c.id), "control \(c.id) is a parameter")
    check(panel.control(at: c.hit.target) == i, "\(c.id): a press on it reaches it (nothing on top)")
    let store = Store()
    if case .choose(let v) = c.action {
        // Put the group on the other key first, then tap this one.
        store.set(c.id, v == 0 ? 1 : 0)
        let before = store.value(c.id)
        touch(store, i)
        check(store.value(c.id) == v && before != v, "\(c.id) = \(v): a tap picks it")
        continue
    }
    if c.id == "cee.fader" {
        let before = store.value(c.id)
        touch(store, i, dy: 60)
        check(store.value(c.id) < before - 3, "fader: dragged down it falls (\(before) → \(String(format: "%.1f", store.value(c.id))) dB)")
        let low = store.value(c.id)
        touch(store, i, dy: -200)
        check(store.value(c.id) > low + 3, "fader: dragged up it rises")
        continue
    }
    let before = store.value(c.id)
    // Turn away from the end it sits at.
    touch(store, i, dy: store.position(c.id, of: before) > 0.5 ? 120 : -120)
    let after = store.value(c.id)
    switch c.action {
    case .toggle: check(after != before, "\(c.id): a tap flips it (\(before) → \(after))")
    default: check(after != before, "\(c.id): dragging it turns it (\(before) → \(String(format: "%.3g", after)))")
    }
    if case .knob = c.action {
        // A double-tap puts it back.
        let s2 = Store(); s2.values = store.values
        var taps = VintageTaps()
        let plate = c.hit.target, screen = CGPoint(x: plate.x * scale, y: plate.y * scale)
        let now = Date()
        for k in 0..<2 {
            var t = VintageTouch(panel: panel, plate: plate, screen: screen, scale: scale, params: s2)!
            t.end(params: s2, now: now.addingTimeInterval(Double(k) * 0.1), taps: &taps)
        }
        check(abs(s2.value(c.id) - s2.range(c.id).def) < 1e-9, "\(c.id): double-tap returns it to its default")
    }
}
// Every face part is a control, and every knob part's parameter is on the panel.
let panelIDs = Set(panel.controls.map(\.id))
for k in ConsoleEFaceArt.knobs { check(panelIDs.contains(k.param), "knob \(k.id) has a touch area") }
for (_, k) in ConsoleEFaceArt.keys { check(panelIDs.contains(k.param), "key \(k.param) has a touch area") }
// Reference panel has three rotary controls in each dynamics subsection and
// restores the missing low-mid bandwidth control. The attack parameter remains
// available in the parameter list; the face now uses a fast-attack switch.
let compressorKnobs = Set(ConsoleEFaceArt.knobs.filter { ["ratio", "threshold", "release"].contains($0.id) }.map(\.id))
let gateKnobs = Set(ConsoleEFaceArt.knobs.filter { $0.id.hasPrefix("gate") }.map(\.id))
check(compressorKnobs == Set(["ratio", "threshold", "release"]), "reference compressor has three rotaries")
check(gateKnobs == Set(["gaterange", "gatethresh", "gaterelease"]), "reference gate has three rotaries")
check(panelIDs.contains("cee.lmfq"), "LMF Q has a dedicated live rotary")
check(panelIDs.contains("cee.gatefast") && panelIDs.contains("cee.dynin"), "reference dynamics switches are wired")
check(!panelIDs.contains("cee.gateattack"), "no extra gate attack rotary on face")
// A frequency knob turns evenly by octaves: half its travel is the geometric middle.
do {
    let s = Store(); let spec = s.spec("cee.hmffreq")
    let mid = spec.denormalized(0.5)
    check(abs(mid - (600 * 7000).squareRoot()) < 1, "HMF FREQ knob: half-way is \(Int(mid)) Hz (log taper)")
}

// MARK: 2. Every picture the face names exists

let fm = FileManager.default
var pictures = [ConsoleEFaceArt.plate, ConsoleEFaceArt.faderImage, ConsoleEFaceArt.meterSwitchUp, ConsoleEFaceArt.meterSwitchDown]
pictures += ConsoleEFaceArt.knobs.map(\.image)
for (_, k) in ConsoleEFaceArt.keys { pictures += [k.on, k.off] }
for l in Array(ConsoleEFaceArt.lamps.values) { pictures += ["cef_lamp_\(l.colour)_on", "cef_lamp_\(l.colour)_off"] }
for l in ConsoleEFaceArt.meterLEDs.map(\.lamp) + ConsoleEFaceArt.reductionLEDs.map(\.lamp) { pictures += ["cef_led_\(l.colour)_on", "cef_led_\(l.colour)_off"] }
for name in Set(pictures).sorted() {
    let png = "\(appPath)/Resources/ConsoleEFace/\(name).png", jpg = "\(appPath)/Resources/ConsoleEFace/\(name).jpg"
    check(fm.fileExists(atPath: png) || fm.fileExists(atPath: jpg), "picture \(name)")
}

// The plate picture is exactly the face's size (the window is the plate's shape, so any border
// round the panels would be dead space in the window), and its edges are panel, not black.
do {
    let path = "\(appPath)/Resources/ConsoleEFace/\(ConsoleEFaceArt.plate).jpg"
    let bytes = [UInt8](fm.contents(atPath: path) ?? Data())
    var size: (w: Int, h: Int)?
    var i = 2
    while i + 9 < bytes.count, bytes[i] == 0xFF {
        let marker = bytes[i + 1], length = Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
        if (0xC0...0xC3).contains(marker) {
            size = (Int(bytes[i + 7]) << 8 | Int(bytes[i + 8]), Int(bytes[i + 5]) << 8 | Int(bytes[i + 6]))
            break
        }
        i += 2 + length
    }
    check(size?.w == Int(ConsoleEFaceArt.size.width) && size?.h == Int(ConsoleEFaceArt.size.height),
          "plate picture is \(size.map { "\($0.w) × \($0.h)" } ?? "unreadable"), the face's \(Int(ConsoleEFaceArt.size.width)) × \(Int(ConsoleEFaceArt.size.height))")
    let bounds = CGRect(origin: .zero, size: ConsoleEFaceArt.size)
    var parts: [(String, CGRect)] = ConsoleEFaceArt.knobs.map {
        ($0.id, CGRect(x: $0.center.x - $0.radius, y: $0.center.y - $0.radius, width: $0.radius * 2, height: $0.radius * 2))
    }
    for (name, k) in ConsoleEFaceArt.keys { parts.append((name, k.frame)) }
    for (name, r) in ConsoleEFaceArt.plateKeys { parts.append((name, r)) }
    parts.append(("meter switch", ConsoleEFaceArt.meterSwitch))
    for (name, r) in parts { check(bounds.contains(r), "\(name) sits on the cropped plate") }
}

// MARK: 3. Audio: every control heard

let rate = 48_000.0
let frames = 128
/// Test programme: two tones (100 Hz + 3 kHz), different on each side, in bursts with quiet gaps
/// (so the compressor, gate and release all act), peaking near −6 dBFS.
let length = Int(rate * 1.2)
var source = [Float](repeating: 0, count: length * 2)
for i in 0..<length {
    let t = Double(i) / rate
    let on = (i / Int(rate * 0.15)) % 2 == 0
    let env = on ? 1.0 : 0.02
    let x = env * (0.3 * sin(2 * .pi * 100 * t) + 0.2 * sin(2 * .pi * 3000 * t))
    source[2 * i] = Float(x)
    source[2 * i + 1] = Float(x * 0.6 + env * 0.05 * sin(2 * .pi * 750 * t))
}

func render(_ values: [Double], key: Bool = false) -> [Float] {
    let dsp = ConsoleEChannelDSP()
    dsp.prepare(sampleRate: rate, maximumFrames: frames)
    let store = UnsafeMutablePointer<Double>.allocate(capacity: values.count)
    store.initialize(from: values, count: values.count)
    defer { store.deallocate() }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let kl = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    defer { l.deallocate(); r.deallocate(); kl.deallocate() }
    var out = [Float](repeating: 0, count: length * 2)
    var at = 0
    while at < length {
        let n = min(frames, length - at)
        for i in 0..<n { l[i] = source[2 * (at + i)]; r[i] = source[2 * (at + i) + 1]; kl[i] = ((at + i) / 2400) % 2 == 0 ? 0.9 : 0 }
        if key { dsp.setSidechain(left: UnsafePointer(kl), right: UnsafePointer(kl), frames: n) }
        dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: UnsafePointer(store)))
        for i in 0..<n { out[2 * (at + i)] = l[i]; out[2 * (at + i) + 1] = r[i] }
        at += n
    }
    return out
}
func difference(_ a: [Float], _ b: [Float]) -> Double {
    var e = 0.0, s = 0.0
    for i in 0..<a.count { let d = Double(a[i] - b[i]); e += d * d; s += Double(b[i] * b[i]) }
    return 10 * log10(max(e, 1e-30) / max(s, 1e-30))
}
func rmsDB(_ a: [Float], from: Int = 0, to: Int? = nil) -> Double {
    var s = 0.0; let end = to ?? a.count
    for i in from..<end { s += Double(a[i] * a[i]) }
    return 10 * log10(max(s / Double(end - from), 1e-30))
}
func defaults() -> Store { Store() }

/// The settings that make each control audible (a compressor's knobs need CMP IN, and so on).
func context(_ id: String, _ s: Store) {
    let comp = ["cee.dynin", "cee.ratio", "cee.fastattack", "cee.threshold", "cee.release", "cee.link", "cee.dynsc", "cee.posteq"]
    let gate = ["cee.gatefast", "cee.gatemode", "cee.gaterange", "cee.gatethresh", "cee.gateattack", "cee.gaterelease", "cee.extsc"]
    if comp.contains(id) || id == "cee.cmpin" || id == "cee.predyn" {
        if id != "cee.cmpin" { s.set("cee.cmpin", 1) }
        s.set("cee.threshold", -20); s.set("cee.ratio", 10)
    }
    if gate.contains(id) || id == "cee.gate" {
        if id != "cee.gate" { s.set("cee.gate", 1) }
        s.set("cee.gatethresh", -6); s.set("cee.gaterange", 30)
    }
    if id == "cee.dynsc" || id == "cee.posteq" { s.set("cee.hf", 15); s.set("cee.lf", 15) }
    if id == "cee.predyn" { s.set("cee.hpfin", 1); s.set("cee.hpf", 300) }
    if id == "cee.hpf" { s.set("cee.hpfin", 1) }
    if ["cee.hffreq", "cee.hfbell"].contains(id) { s.set("cee.hf", 12) }
    if ["cee.hmffreq", "cee.hmfq", "cee.black"].contains(id) { s.set("cee.hmf", 12) }
    if ["cee.lmffreq", "cee.lmfq"].contains(id) { s.set("cee.lmf", 12) }
    if ["cee.lffreq", "cee.lfbell"].contains(id) { s.set("cee.lf", 12) }
    if id == "cee.eqin" { s.set("cee.hf", 12) }
    if id == "cee.mic" { s.set("cee.flip", 1) }
    if id == "cee.flip" { s.set("cee.line", 6) }
    if id == "cee.soloband" { s.set("cee.solo", 1); s.set("cee.hf", 6) }
    if id == "cee.extrawide" || id == "cee.widthfilter" { s.set("cee.width", 0.6) }
    if id == "cee.widthfilter" { s.set("cee.extrawide", 1) }
    if id == "cee.hpfslope" { s.set("cee.hpfin", 1); s.set("cee.hpf", 200) }
    if id == "cee.lpfslope" { s.set("cee.lpf", 4000) }
    if id == "cee.gatefast" { s.set("cee.gateattack", 20) }
    if id == "cee.release" { s.set("cee.release", 100) }
}
/// Display-only settings (the meter's HOLD and IN / OUT) are checked on the meters, not the sound.
let displayOnly: Set<String> = ["cee.hold", "cee.meterin"]
for p in ConsoleEChannel.params {
    let id = p.spec.id.rawValue
    if displayOnly.contains(id) { continue }
    let a = defaults(); context(id, a)
    let b = Store(); b.values = a.values
    // The change the face makes: a tap for a switch / key, otherwise half a turn.
    if let i = panel.controls.firstIndex(where: { $0.id == id }) {
        switch panel.controls[i].action {
        case .choose: b.set(id, b.value(id) >= 0.5 ? 0 : 1)
        case .fader: touch(b, i, dy: 60)
        default: touch(b, i, dy: b.position(id, of: b.value(id)) > 0.5 ? 200 : -200)
        }
    } else {
        // In the control list only: step or move it half its range.
        if p.spec.unit == .steps || p.spec.unit == .toggle {
            b.set(id, (b.value(id) + 1).truncatingRemainder(dividingBy: b.range(id).max + 1))
            // HPF SLOPE: "EQ TYPE" is 12 dB/oct with BROWN, so step to 24.
            if id == "cee.hpfslope" { b.set(id, 2) }
        } else {
            let t = b.position(id, of: b.value(id))
            b.set(id, b.value(id, atPosition: t > 0.5 ? t - 0.5 : t + 0.5))
        }
    }
    let key = id == "cee.extsc"
    let d = difference(render(b.values, key: key), render(a.values, key: key))
    check(d > -60, "\(id): \(String(format: "%.3g", a.value(id))) → \(String(format: "%.3g", b.value(id))) changes the sound (difference \(String(format: "%.1f", d)) dB)")
}

// MARK: 4. The mixer's strip is unchanged (new controls at their defaults)

do {
    let old = OldChannelStripDSP(sampleRate: rate), new = ChannelStripDSP(sampleRate: rate)
    old.prepare(sampleRate: rate); new.prepare(sampleRate: rate)
    // A busy setting: compressor, gate, EQ, filters, width.
    let settings: [(Int, Float)] = [(10, -15), (11, 6), (12, 0.3), (14, -10), (15, 20), (18, 1), (22, 6), (25, -4), (31, 3), (34, 5), (24, 1), (40, 0.7), (5, 80)]
    for (i, v) in settings {
        old.setParameter(OldStripParameter(rawValue: i)!, value: v)
        new.setParameter(StripParameter(rawValue: i)!, value: v)
    }
    var worst: Float = 0
    for i in 0..<length {
        let a = old.process(left: source[2 * i], right: source[2 * i + 1])
        let b = new.process(left: source[2 * i], right: source[2 * i + 1])
        worst = max(worst, abs(a.0 - b.0), abs(a.1 - b.1))
    }
    check(worst == 0, "Console E core DSP: sample-identical to before (largest difference \(worst))")
    check(StripParameter.allCases.count <= 64, "strip parameters fit the mailbox's 64-bit mask (\(StripParameter.allCases.count))")
}

// MARK: 5. The new controls, measured

do {
    let s = defaults(); s.set("cee.power", 0); s.set("cee.hf", 12); s.set("cee.line", 10); s.set("cee.fader", -20)
    let out = render(s.values)
    var exact = true
    for i in 0..<out.count where out[i] != source[i] { exact = false; break }
    check(exact, "POWER out: bit-exact pass-through")
}
do {
    // Defaults: unity level (BROWN keeps its parked filters in the path, as on the mixer strip;
    // BLACK takes them out, so it is transparent).
    let flat = render(defaults().values)
    check(abs(rmsDB(flat) - rmsDB(source)) < 0.1, "defaults: unity level (\(String(format: "%+.2f", rmsDB(flat) - rmsDB(source))) dB)")
    let black = defaults(); black.set("cee.black", 1)
    let clean = render(black.values)
    check(difference(clean, source) < -100, "defaults with BLACK: transparent (\(String(format: "%.1f", difference(clean, source))) dB)")
    let s = defaults(); s.set("cee.line", 6)
    check(abs(rmsDB(render(s.values)) - rmsDB(source) - 6) < 0.05, "LINE +6: +6.0 dB")
    let m = defaults(); m.set("cee.flip", 1); m.set("cee.mic", 40)
    check(abs(rmsDB(render(m.values)) - rmsDB(source) + 10) < 0.05, "FLIP in, MIC 40: −10.0 dB (MIC 50 = unity)")
    let f = defaults(); f.set("cee.fader", -10); f.set("cee.output", 4)
    check(abs(rmsDB(render(f.values)) - rmsDB(source) + 6) < 0.05, "fader −10 + OUTPUT +4: −6.0 dB")
    let z = defaults(); z.set("cee.fader", ConsoleEChannel.faderFloor)
    check(rmsDB(render(z.values)) < -200, "fader fully down: off")
}
do {
    // Only the three original rotary controls; no hidden manual makeup or auto release.
    let base = defaults(); context("cee.ratio", base)
    check(!ids.contains("cee.compress") && !ids.contains("cee.attack") && !ids.contains("cee.autorelease"), "non-hardware compressor parameters removed")
    check(panelIDs.contains("cee.fastattack"), "F. ATK is a real touch control")
    let fast = Store(); fast.values = base.values; fast.set("cee.fastattack", 1)
    let start = Int(rate * 0.30) * 2, end = start + Int(rate * 0.005) * 2
    let a = rmsDB(render(fast.values), from: start, to: end), b = rmsDB(render(base.values), from: start, to: end)
    check(b > a, "F. ATK catches the burst sooner than program-dependent normal attack")
    let link = Store(); link.values = base.values
    let unlinked = Store(); unlinked.values = base.values; unlinked.set("cee.link", 0)
    check(difference(render(unlinked.values), render(link.values)) > -40, "LINK out: each side compresses on its own")
}
do {
    // The gate's ATTACK: a slow one opens later.
    let base = defaults(); context("cee.gaterange", base)
    let fast = Store(); fast.values = base.values; fast.set("cee.gateattack", 0.1)
    let slow = Store(); slow.values = base.values; slow.set("cee.gateattack", 20)
    let start = Int(rate * 0.30) * 2, end = start + Int(rate * 0.004) * 2
    let a = rmsDB(render(fast.values), from: start, to: end), b = rmsDB(render(slow.values), from: start, to: end)
    check(a > b + 1, "gate ATTACK 0.1 ms opens faster than 20 ms (\(String(format: "%.1f", a - b)) dB in the first 4 ms)")
}
do {
    // Meters: the output meter reads the level, the GR column the reduction, HOLD is the face's.
    let dsp = ConsoleEChannelDSP(); dsp.prepare(sampleRate: rate, maximumFrames: frames)
    let s = defaults(); context("cee.ratio", s)
    let store = UnsafeMutablePointer<Double>.allocate(capacity: s.values.count); store.initialize(from: s.values, count: s.values.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let m = UnsafeMutablePointer<Float>.allocate(capacity: 64); m.initialize(repeating: 0, count: 64)
    for b in 0..<40 {
        for i in 0..<frames { let t = Double(b * frames + i) / rate; l[i] = Float(0.5 * sin(2 * .pi * 200 * t)); r[i] = l[i] }
        dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
    }
    dsp.meter(m)
    check(abs(20 * log10(Double(m[ConsoleEChannel.Meter.input])) - 20 * log10(0.5)) < 0.2, "meter IN reads the −6 dBFS input")
    check(m[ConsoleEChannel.Meter.reduction] > 3, "GR column reads the reduction (\(String(format: "%.1f", m[ConsoleEChannel.Meter.reduction])) dB)")
    for i in 0..<frames { l[i] = 2; r[i] = 2 }
    dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
    dsp.meter(m)
    check(m[ConsoleEChannel.Meter.inputOverload] == 1, "OVLD lights over 0 dBFS")
    store.deallocate(); l.deallocate(); r.deallocate(); m.deallocate()
}

do {
    // The meter's OUT / IN switch: OUT reads what leaves the plug-in, IN the incoming signal after
    // the input stage. LINE +6 and OUTPUT −10 on a −12 dBFS tone: IN reads −6, OUT −16.
    let dsp = ConsoleEChannelDSP(); dsp.prepare(sampleRate: rate, maximumFrames: frames)
    let s = defaults(); s.set("cee.line", 6); s.set("cee.output", -10)
    let store = UnsafeMutablePointer<Double>.allocate(capacity: s.values.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let m = UnsafeMutablePointer<Float>.allocate(capacity: 64); m.initialize(repeating: 0, count: 64)
    func run(_ values: [Double]) -> (input: Double, output: Double) {
        store.initialize(from: values, count: values.count)
        dsp.reset()
        for b in 0..<40 {
            for i in 0..<frames { let t = Double(b * frames + i) / rate; l[i] = Float(0.25 * sin(2 * .pi * 1000 * t)); r[i] = l[i] }
            dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
        }
        dsp.meter(m)
        func db(_ slot: Int) -> Double { 20 * log10(Double(m[slot])) }
        return (db(ConsoleEChannel.Meter.input), db(ConsoleEChannel.Meter.output))
    }
    let level = run(s.values)
    check(abs(level.input - -6.02) < 0.3, "meter input slot reads the incoming −6 dBFS (\(String(format: "%.1f", level.input)))")
    check(abs(level.output - -16.02) < 0.5, "meter output slot reads the −16 dBFS output (\(String(format: "%.1f", level.output)))")
    let pads = Store(); pads.values = s.values; pads.set("cee.pad", 1)
    let padded = run(pads.values)
    check(abs(padded.input - -26.02) < 0.3, "PAD in: the input slot reads after the pad (\(String(format: "%.1f", padded.input)))")
    _ = run(s.values)
    // The switch itself, pressed where a finger would: OUT (up) by default, IN after a tap, OUT again.
    let face = Store(); face.values = s.values
    guard let sw = panel.controls.firstIndex(where: { $0.id == "cee.meterin" }) else { preconditionFailure("meter switch missing") }
    func shown() -> Double {
        20 * log10(Double(ConsoleEChannel.Meter.shown({ m[$0] }, inputSelected: face.value("cee.meterin") >= 0.5)))
    }
    check(face.value("cee.meterin") == 0 && abs(shown() - -16.02) < 0.5, "switch at OUT (default): the meter shows the output (\(String(format: "%.1f", shown())))")
    touch(face, sw)
    check(face.value("cee.meterin") == 1 && abs(shown() - -6.02) < 0.3, "switch tapped to IN: the meter shows the input (\(String(format: "%.1f", shown())))")
    touch(face, sw)
    check(face.value("cee.meterin") == 0 && abs(shown() - -16.02) < 0.5, "tapped back to OUT: the output again")
    check(ConsoleEChannel.stripValue(.meterInput, s.values.withUnsafeBufferPointer { KitValues(base: $0.baseAddress!) }) == 0,
          "the switch never changes the sound")
    store.deallocate(); l.deallocate(); r.deallocate(); m.deallocate()
}

// MARK: 6. CPU: everything on

do {
    let s = defaults()
    for id in ["cee.cmpin", "cee.gate", "cee.hpfin", "cee.xfmr", "cee.predyn", "cee.dynsc", "cee.black"] { s.set(id, 1) }
    s.set("cee.link", 0); s.set("cee.fastattack", 1); s.set("cee.hf", 4); s.set("cee.hmf", -3); s.set("cee.lmf", 2); s.set("cee.lf", 3)
    s.set("cee.lpf", 12000); s.set("cee.width", 0.8); s.set("cee.threshold", -15); s.set("cee.gatethresh", -20)
    let seconds = Double(length) / rate
    var best = Double.infinity
    for _ in 0..<5 {
        let t0 = Date(); _ = render(s.values); best = min(best, Date().timeIntervalSince(t0))
    }
    let cpu = best / seconds * 100
    check(cpu < 2, "CPU with every section on: \(String(format: "%.2f", cpu)) % of one core (limit 2 %)")
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
