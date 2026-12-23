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
        // A steady hand (250 pt/s, under the grease's free speed): a 4 pt move every 16 ms.
        let steps = max(12, Int((abs(dy) / 4).rounded(.up)))
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        for _ in 0..<steps {
            p.y += dy / CGFloat(steps)
            clock = clock.addingTimeInterval(Double(abs(dy)) / Double(steps) / 250)
            t.move(to: p, fine: false, params: store, time: clock)
        }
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
for l in (ConsoleEFaceArt.meterLEDs + ConsoleEFaceArt.compReductionLEDs + ConsoleEFaceArt.gateReductionLEDs).map(\.lamp) { pictures += ["cef_led_\(l.colour)_on", "cef_led_\(l.colour)_off"] }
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
        default:
            let half = CGFloat(VintageFeel.knobTravel / 2)
            touch(b, i, dy: b.position(id, of: b.value(id)) > 0.5 ? half : -half)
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
    dsp.displayFeed.attach()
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
    check(m[ConsoleEChannel.Meter.compReduction] > 3, "compressor GR column reads the reduction (\(String(format: "%.1f", m[ConsoleEChannel.Meter.compReduction])) dB)")
    let displayed = dsp.displayFeed.read(after: 0)
    check(displayed.levels[ConsoleEChannel.Meter.compReduction] >= m[ConsoleEChannel.Meter.compReduction] - 0.05,
          "the live face feed receives compressor reduction from the processing DSP")
    for i in 0..<frames { l[i] = 2; r[i] = 2 }
    dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
    dsp.meter(m)
    check(m[ConsoleEChannel.Meter.inputOverload] == 1, "OVLD lights over 0 dBFS")
    check(dsp.displayFeed.read(after: displayed.serial).levels[ConsoleEChannel.Meter.inputOverload] == 1,
          "the live face feed receives overload from the processing DSP")
    dsp.displayFeed.detach()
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

do {
    // The gate has a separate live path to the second GR column, including with no compressor.
    let dsp = ConsoleEChannelDSP(); dsp.prepare(sampleRate: rate, maximumFrames: frames)
    dsp.displayFeed.attach()
    let s = defaults(); s.set("cee.gate", 1); s.set("cee.gatemode", 1)
    s.set("cee.gaterange", 20); s.set("cee.gatethresh", -10)
    let store = UnsafeMutablePointer<Double>.allocate(capacity: s.values.count)
    store.initialize(from: s.values, count: s.values.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    for b in 0..<40 {
        for i in 0..<frames {
            let t = Double(b * frames + i) / rate
            l[i] = Float(0.01 * sin(2 * .pi * 1000 * t))
            r[i] = l[i]
        }
        dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
    }
    let face = dsp.displayFeed.read(after: 0).levels
    check(face[ConsoleEChannel.Meter.gateReduction] > 1 && face[ConsoleEChannel.Meter.compReduction] == 0,
          "the live face feed receives gate reduction in its own column")
    dsp.displayFeed.detach()
    store.deallocate(); l.deallocate(); r.deallocate()
}

// MARK: 5b. The GR lights read the gain the audio really loses, live

/// Runs the plug-in on a steady 1 kHz tone of `amplitude` and returns the gain reduction the audio
/// really took over the last 100 ms (input level − output level, BLACK so the rest is transparent)
/// and what each GR column was reading at that moment.
func steadyReduction(_ s: Store, amplitude: Double) -> (measured: Double, comp: Double, gate: Double) {
    /// The output's gain (dB) over the last 100 ms of a steady tone, and the columns' readings then.
    func run(_ amplitude: Double, _ values: [Double]) -> (gain: Double, comp: Double, gate: Double) {
        let dsp = ConsoleEChannelDSP(); dsp.prepare(sampleRate: rate, maximumFrames: frames)
        let store = UnsafeMutablePointer<Double>.allocate(capacity: values.count); store.initialize(from: values, count: values.count)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let m = UnsafeMutablePointer<Float>.allocate(capacity: 64); m.initialize(repeating: 0, count: 64)
        defer { store.deallocate(); l.deallocate(); r.deallocate(); m.deallocate() }
        let blocks = Int(rate * 1.0) / frames, tail = Int(rate * 0.1) / frames
        var inPower = 0.0, outPower = 0.0
        for b in 0..<blocks {
            for i in 0..<frames { let t = Double(b * frames + i) / rate; l[i] = Float(amplitude * sin(2 * .pi * 1000 * t)); r[i] = l[i] }
            if b >= blocks - tail { for i in 0..<frames { inPower += Double(l[i] * l[i]) } }
            dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
            if b >= blocks - tail { for i in 0..<frames { outPower += Double(l[i] * l[i]) } }
        }
        dsp.meter(m)
        return (10 * log10(outPower / inPower), Double(m[ConsoleEChannel.Meter.compReduction]), Double(m[ConsoleEChannel.Meter.gateReduction]))
    }
    // The compressor's automatic make-up is measured too: the gain a tone far under every
    // threshold gets, with the gate out (GR meters show the reduction before make-up).
    let quiet = Store(); quiet.values = s.values; quiet.set("cee.gate", 0)
    let makeup = run(0.0001, quiet.values).gain
    let a = run(amplitude, s.values)
    return (makeup - a.gain, a.comp, a.gate)
}
func lit(_ column: [(db: Double, lamp: ConsoleELampPart)], _ reduction: Double) -> String {
    column.filter { ConsoleEChannel.Meter.lit(reduction, mark: $0.db) }.map { String(Int($0.db)) }.joined(separator: " ")
}
func f1(_ x: Double) -> String { String(format: "%.2f", x) }
do {
    // Compressor: RATIO 4, THRESHOLD 0 (−18 dBFS), −6 dBFS tone: 9 dB of reduction in theory.
    let c = defaults(); c.set("cee.black", 1); c.set("cee.cmpin", 1); c.set("cee.ratio", 4); c.set("cee.threshold", 0)
    let a = steadyReduction(c, amplitude: 0.5)
    check(abs(a.comp - a.measured) < 0.25, "compressor GR column reads \(f1(a.comp)) dB, the audio lost \(f1(a.measured)) dB (before make-up)")
    check(a.gate == 0, "gate GR column stays dark with only the compressor working (\(f1(a.gate)))")
    check(lit(ConsoleEFaceArt.compReductionLEDs, a.comp) == "1 3 6", "compressor at \(f1(a.comp)) dB lights 1 3 6 (\(lit(ConsoleEFaceArt.compReductionLEDs, a.comp)))")
    // Harder: RATIO 20, THRESHOLD −20 (−38 dBFS) on the same tone, past the 20 dB LED.
    let h = defaults(); h.set("cee.black", 1); h.set("cee.cmpin", 1); h.set("cee.ratio", 20); h.set("cee.threshold", -20)
    let b = steadyReduction(h, amplitude: 0.5)
    check(abs(b.comp - b.measured) < 0.25 && b.comp > 20, "heavy compression: GR column \(f1(b.comp)) dB, audio lost \(f1(b.measured)) dB, every LED lit (\(lit(ConsoleEFaceArt.compReductionLEDs, b.comp)))")
    // Expander (EXP IN): RANGE 20, THRESHOLD −10 (−28 dBFS), −40 dBFS tone: 12 dB down.
    let e = defaults(); e.set("cee.black", 1); e.set("cee.gate", 1); e.set("cee.gaterange", 20); e.set("cee.gatethresh", -10)
    let x = steadyReduction(e, amplitude: 0.01)
    check(abs(x.gate - x.measured) < 0.25, "expander GR column reads \(f1(x.gate)) dB, the audio lost \(f1(x.measured)) dB")
    check(x.comp == 0, "compressor GR column stays dark with only the expander working (\(f1(x.comp)))")
    check(lit(ConsoleEFaceArt.gateReductionLEDs, x.gate) == "1 3 6 10", "expander at \(f1(x.gate)) dB lights 1 3 6 10 (\(lit(ConsoleEFaceArt.gateReductionLEDs, x.gate)))")
    // GATE IN, shut: the whole RANGE.
    let g = defaults(); g.set("cee.black", 1); g.set("cee.gate", 1); g.set("cee.gatemode", 1); g.set("cee.gaterange", 20); g.set("cee.gatethresh", -10)
    let y = steadyReduction(g, amplitude: 0.01)
    check(abs(y.gate - y.measured) < 0.25 && abs(y.gate - 20) < 0.3 && lit(ConsoleEFaceArt.gateReductionLEDs, y.gate) == "1 3 6 10 15 20", "shut gate: GR column reads \(f1(y.gate)) dB (RANGE 20), the audio lost \(f1(y.measured)) dB, all six lit (\(lit(ConsoleEFaceArt.gateReductionLEDs, y.gate)))")
    // Both working: each column shows only its own section, and together they are the audio's loss.
    let both = defaults(); both.set("cee.black", 1); both.set("cee.cmpin", 1); both.set("cee.ratio", 4); both.set("cee.threshold", -10)
    both.set("cee.gate", 1); both.set("cee.gaterange", 20); both.set("cee.gatethresh", 10)
    let z = steadyReduction(both, amplitude: 0.1)
    check(z.comp > 1 && z.gate > 1 && abs(z.comp + z.gate - z.measured) < 0.25,
          "compressor \(f1(z.comp)) + expander \(f1(z.gate)) dB on their own columns = the audio's \(f1(z.measured)) dB")
}
do {
    // Live: the columns follow the real reduction frame by frame (30 frames a second), catching
    // every dip and letting go as the section does, not on a fixed fall. A reference strip with the
    // same settings gives the true reduction each block.
    let s = defaults(); s.set("cee.black", 1); s.set("cee.cmpin", 1); s.set("cee.ratio", 20); s.set("cee.threshold", -20)
    s.set("cee.release", 100); s.set("cee.gate", 1); s.set("cee.gatemode", 1); s.set("cee.gaterange", 30); s.set("cee.gatethresh", -6)
    s.set("cee.gaterelease", 100)
    let dsp = ConsoleEChannelDSP(); dsp.prepare(sampleRate: rate, maximumFrames: frames)
    let truth = ChannelStripDSP(sampleRate: rate); truth.prepare(sampleRate: rate)
    let values = s.values.withUnsafeBufferPointer { KitValues(base: $0.baseAddress!) }
    for p in StripParameter.allCases { truth.setParameter(p, value: ConsoleEChannel.stripValue(p, values)) }
    truth.reset()
    let store = UnsafeMutablePointer<Double>.allocate(capacity: s.values.count); store.initialize(from: s.values, count: s.values.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let m = UnsafeMutablePointer<Float>.allocate(capacity: 64); m.initialize(repeating: 0, count: 64)
    defer { store.deallocate(); l.deallocate(); r.deallocate(); m.deallocate() }
    // 0.4 s loud, 0.4 s quiet (the gate shuts, the compressor lets go), 0.4 s loud again.
    let blocks = Int(rate * 1.2) / frames
    var trueComp: [Float] = [], trueGate: [Float] = []
    var worst = 0.0, frameNo = 0, lateComp = (shown: 0.0, real: 0.0, old: 0.0), lateGate = 0.0, misses = 0
    var oldFall: Float = 0   // the column before: both sections summed, falling 20 dB a second
    let window = Int((ConsoleEChannel.ReductionHold.window * rate / Double(frames)).rounded(.up))
    // The hold's steps close on block edges, so it can reach back one step and one block further.
    let reach = Int(((ConsoleEChannel.ReductionHold.window + ConsoleEChannel.ReductionHold.step) * rate / Double(frames)).rounded(.up)) + 1
    for b in 0..<blocks {
        let loud = (b * frames) / Int(rate * 0.4) != 1
        for i in 0..<frames { let t = Double(b * frames + i) / rate; l[i] = Float((loud ? 0.5 : 0.002) * sin(2 * .pi * 1000 * t)); r[i] = l[i] }
        for i in 0..<frames { _ = truth.process(left: l[i], right: r[i]) }
        trueComp.append(truth.compressorReductionDB); trueGate.append(truth.gateReductionDB); truth.resetMeters()
        dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
        oldFall = max(trueComp[b] + trueGate[b], oldFall - Float(20 * Double(frames) / rate))
        // A screen frame: read the columns as the face does.
        if Double((b + 1) * frames) / rate >= Double(frameNo + 1) / 30 {
            frameNo += 1
            dsp.meter(m)
            for (shown, real) in [(m[ConsoleEChannel.Meter.compReduction], trueComp), (m[ConsoleEChannel.Meter.gateReduction], trueGate)] {
                // Never less than the reduction now, nor than a peak it rose to and fell back from
                // since the frame before (a dip the eye would miss); never more than the deepest
                // over the hold's longest reach.
                let now = real[b], before = real[max(0, b - window)]
                let sinceLast = real[max(0, b - window + 1)...b].max() ?? 0
                let mustShow = sinceLast > max(before, now) + 0.01 ? sinceLast : now
                let recent = real[max(0, b - reach + 1)...b].max() ?? 0
                if shown < mustShow - 0.01 || shown > recent + 0.01 { misses += 1 }
                worst = max(worst, Double(abs(shown - now)))
            }
            let t = Double((b + 1) * frames) / rate
            if t > 0.4 + 0.1, t < 0.45 + 0.1 {
                lateComp = (Double(m[ConsoleEChannel.Meter.compReduction]), Double(trueComp[b]), Double(oldFall))
            }
            if t > 0.8 + 0.07, t < 0.8 + 0.1 { lateGate = Double(m[ConsoleEChannel.Meter.gateReduction]) }
        }
    }
    check(misses == 0, "every screen frame: both columns show the real reduction now, or a dip since the frame before (\(frameNo) frames, \(misses) outside; largest gap from now \(f1(worst)) dB, a dip held one frame)")
    check(lateComp.old - lateComp.real > 20 && abs(lateComp.shown - lateComp.real) < 0.01,
          "0.1 s after the signal drops: compressor column \(f1(lateComp.shown)) dB, real \(f1(lateComp.real)) dB (the old summed column, falling 20 dB/s, showed \(f1(lateComp.old)) dB)")
    check(lateGate < 1, "signal returns: the gate column clears as the gate opens (\(f1(lateGate)) dB 70 ms later)")
    check(trueGate[Int(rate * 0.7) / frames] > 29, "gate shut in the quiet part: the real reduction is the 30 dB RANGE")
}

do {
    // A 6 ms burst that lands between two screen frames: the next frame still shows its peak.
    let s = defaults(); s.set("cee.black", 1); s.set("cee.cmpin", 1); s.set("cee.ratio", 20); s.set("cee.threshold", -20)
    s.set("cee.fastattack", 1); s.set("cee.release", 100)
    let dsp = ConsoleEChannelDSP(); dsp.prepare(sampleRate: rate, maximumFrames: frames)
    let truth = ChannelStripDSP(sampleRate: rate); truth.prepare(sampleRate: rate)
    let values = s.values.withUnsafeBufferPointer { KitValues(base: $0.baseAddress!) }
    for p in StripParameter.allCases { truth.setParameter(p, value: ConsoleEChannel.stripValue(p, values)) }
    truth.reset()
    let store = UnsafeMutablePointer<Double>.allocate(capacity: s.values.count); store.initialize(from: s.values, count: s.values.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let m = UnsafeMutablePointer<Float>.allocate(capacity: 64); m.initialize(repeating: 0, count: 64)
    defer { store.deallocate(); l.deallocate(); r.deallocate(); m.deallocate() }
    // Frames at 0.5 s and 0.5333 s; the burst runs 0.510 – 0.516 s.
    var peak: Float = 0, shown: Float = 0
    for b in 0..<(Int(rate * 0.534) / frames) {
        for i in 0..<frames {
            let t = Double(b * frames + i) / rate
            l[i] = Float((t >= 0.510 && t < 0.516 ? 0.9 : 0.001) * sin(2 * .pi * 1000 * t)); r[i] = l[i]
        }
        for i in 0..<frames { _ = truth.process(left: l[i], right: r[i]) }
        if Double(b * frames) / rate >= 0.5 { peak = max(peak, truth.compressorReductionDB) }
        truth.resetMeters()
        dsp.process(StereoBlock(left: l, right: r, frames: frames), KitValues(base: UnsafePointer(store)))
    }
    dsp.meter(m); shown = m[ConsoleEChannel.Meter.compReduction]
    check(peak > 10 && abs(shown - peak) < 0.01, "a 6 ms burst between two frames: the next frame shows its \(f1(Double(peak))) dB peak (\(f1(Double(shown))))")
}

// MARK: 5c. Every light is lightScale × its first size, on its panel, and nothing overlaps

do {
    typealias A = ConsoleEFaceArt
    // The lights' sizes before (plate units); each must now be exactly lightScale times.
    let before: [String: CGFloat] = ["line": 26, "mic": 26, "ovld": 24, "link": 22, "dynin": 22, "exmode": 18, "cmp": 22, "exp": 22,
                                     "gate": 22, "predyn": 23, "blk": 21, "brn": 21, "eqin": 21, "dynsc": 21, "preeq": 21, "overload": 21]
    let k = A.lightScale
    for (name, d) in before { check(A.lamps[name]?.diameter == d * k, "lamp \(name): \(A.lamps[name]?.diameter ?? 0) = \(k) × \(Int(d))") }
    check(A.lamps.count == before.count, "every lamp was doubled (\(A.lamps.count))")
    check(A.fastAttackLamp.diameter == 21 * k, "F. ATK lamp: \(k) × 21")
    check(A.meterLEDs.allSatisfy { $0.lamp.diameter == 23 * k }, "meter LEDs: \(k) × 23")
    check((A.compReductionLEDs + A.gateReductionLEDs).allSatisfy { $0.lamp.diameter == 18 * k }, "GR LEDs: \(k) × 18")

    enum Shape { case circle(CGPoint, CGFloat), box(CGRect), line(CGPoint, CGPoint) }
    struct Item { let name: String; let shape: Shape; let light: Bool; let group: String; var json: String }
    var items: [Item] = []
    func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
    func textBox(_ t: String, _ p: CGPoint, _ size: CGFloat) -> CGRect {
        // Bold condensed type: about half an em per character, caps about 0.72 em tall.
        let w = CGFloat(t.count) * size * 0.5, h = size * 0.72
        return CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
    }
    func r(_ c: CGRect) -> String { "[\(c.minX),\(c.minY),\(c.width),\(c.height)]" }
    let store = Store()
    for k in A.knobs {
        items.append(Item(name: "knob \(k.id)", shape: .circle(k.center, k.radius + 2), light: false, group: k.id,
                          json: "{\"t\":\"knob\",\"c\":[\(k.center.x),\(k.center.y)],\"r\":\(k.radius),\"img\":\"\(k.image)\",\"pos\":\(store.position(k.param, of: store.value(k.param)))}"))
        for (v, text) in A.scaleMarks[k.param] ?? [] {
            let place = A.scalePlaces(k, position: store.position(k.param, of: v))
            items.append(Item(name: "\(k.id) dot \(text)", shape: .circle(place.dot, 2.5), light: false, group: k.id,
                              json: "{\"t\":\"dot\",\"c\":[\(place.dot.x),\(place.dot.y)]}"))
            items.append(Item(name: "\(k.id) mark \(text)", shape: .box(textBox(text, place.text, A.scaleTextSize)), light: false, group: k.id,
                              json: "{\"t\":\"text\",\"s\":\"\(esc(text))\",\"c\":[\(place.text.x),\(place.text.y)],\"size\":\(A.scaleTextSize),\"dark\":false}"))
        }
    }
    for l in A.legends {
        items.append(Item(name: "legend \(l.text)@\(Int(l.at.y))", shape: .box(textBox(l.text, l.at, l.size)), light: false, group: "",
                          json: "{\"t\":\"text\",\"s\":\"\(esc(l.text))\",\"c\":[\(l.at.x),\(l.at.y)],\"size\":\(l.size),\"dark\":\(l.dark)}"))
    }
    for (name, k) in A.keys {
        items.append(Item(name: "key \(name)", shape: .box(k.displayFrame), light: false, group: "",
                          json: "{\"t\":\"sprite\",\"img\":\"\(k.off)\",\"r\":\(r(k.displayFrame))}"))
    }
    let capNames = ["link": "LINK", "sel": "SELECT", "eqin": "EQ\\nIN", "dynsc": "DYN\\nSC", "preeq": "PRE\\nDYN", "dynin": "DYN\\nIN",
                    "cmpin": "CMP\\nIN", "expin": "EXP\\nIN", "gatemode": "SELECT", "gatefast": "F. ATK", "hpfin": "HPF", "predyn": "PRE\\nDYN"]
    for (name, rect) in A.plateKeys {
        items.append(Item(name: "key \(name)", shape: .box(rect), light: false, group: "",
                          json: "{\"t\":\"cap\",\"s\":\"\(capNames[name] ?? name)\",\"r\":\(r(rect))}"))
    }
    items.append(Item(name: "key F. ATK", shape: .box(A.fastAttack), light: false, group: "", json: "{\"t\":\"cap\",\"s\":\"F. ATK\",\"r\":\(r(A.fastAttack))}"))
    items.append(Item(name: "meter switch", shape: .box(A.meterSwitch), light: false, group: "", json: "{\"t\":\"sprite\",\"img\":\"\(A.meterSwitchUp)\",\"r\":\(r(A.meterSwitch))}"))
    let faderTop = A.faderMarks[0].y - A.faderCap.height / 2, faderBottom = A.faderMarks[A.faderMarks.count - 1].y + A.faderCap.height / 2
    let faderTravel = CGRect(x: A.faderX - A.faderCap.width / 2, y: faderTop, width: A.faderCap.width, height: faderBottom - faderTop)
    items.append(Item(name: "fader travel", shape: .box(faderTravel), light: false, group: "", json:
        "{\"t\":\"sprite\",\"img\":\"\(A.faderImage)\",\"r\":\(r(CGRect(x: A.faderX - A.faderCap.width / 2, y: A.faderY(0) - A.faderCap.height / 2, width: A.faderCap.width, height: A.faderCap.height)))}"))
    for (n, rule) in A.rules.enumerated() {
        for (a, b) in zip(rule, rule.dropFirst()) {
            items.append(Item(name: "rule \(n)", shape: .line(a, b), light: false, group: "", json: "{\"t\":\"line\",\"a\":[\(a.x),\(a.y)],\"b\":[\(b.x),\(b.y)],\"dark\":false}"))
        }
    }
    let leds = A.meterLEDs.map(\.lamp)
    if let top = leds.first, let bottom = leds.last {
        let a = CGPoint(x: A.meterLineX, y: top.center.y - top.diameter / 2), b = CGPoint(x: A.meterLineX, y: bottom.center.y + bottom.diameter / 2)
        items.append(Item(name: "meter line", shape: .line(a, b), light: false, group: "", json: "{\"t\":\"line\",\"a\":[\(a.x),\(a.y)],\"b\":[\(b.x),\(b.y)],\"dark\":true}"))
        for led in leds {
            let a = CGPoint(x: A.meterLineX - 7, y: led.center.y), b = CGPoint(x: A.meterLineX, y: led.center.y)
            items.append(Item(name: "meter tick", shape: .line(a, b), light: false, group: "", json: "{\"t\":\"line\",\"a\":[\(a.x),\(a.y)],\"b\":[\(b.x),\(b.y)],\"dark\":true}"))
        }
    }
    var lights: [(String, ConsoleELampPart, Bool)] = A.lamps.map { ($0.key, $0.value, false) } + [("F. ATK", A.fastAttackLamp, false)]
    lights += A.meterLEDs.enumerated().map { ("meter \($0.offset)", $0.element.lamp, true) }
    lights += A.compReductionLEDs.map { ("comp GR \(Int($0.db))", $0.lamp, true) } + A.gateReductionLEDs.map { ("gate GR \(Int($0.db))", $0.lamp, true) }
    for (name, lamp, led) in lights {
        items.append(Item(name: "light \(name)", shape: .circle(lamp.center, lamp.diameter / 2), light: true, group: "",
                          json: "{\"t\":\"lamp\",\"c\":[\(lamp.center.x),\(lamp.center.y)],\"d\":\(lamp.diameter),\"img\":\"\(led ? "cef_led_" : "cef_lamp_")\(lamp.colour)\"}"))
    }

    func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9)))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
    func boxLine(_ c: CGRect, _ a: CGPoint, _ b: CGPoint) -> Bool {
        // Sampled along the segment: fine for the face's short rules.
        let n = Int(max(hypot(b.x - a.x, b.y - a.y), 1))
        return (0...n).contains { i in c.contains(CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / CGFloat(n), y: a.y + (b.y - a.y) * CGFloat(i) / CGFloat(n))) }
    }
    func overlaps(_ a: Shape, _ b: Shape) -> Bool {
        switch (a, b) {
        case let (.circle(p, r), .circle(q, s)): return hypot(p.x - q.x, p.y - q.y) < r + s
        case let (.circle(p, r), .box(c)), let (.box(c), .circle(p, r)):
            let x = max(c.minX, min(p.x, c.maxX)), y = max(c.minY, min(p.y, c.maxY))
            return hypot(p.x - x, p.y - y) < r
        case let (.box(c), .box(d)): return c.intersects(d) && !c.intersection(d).isEmpty && c.intersection(d).width > 0 && c.intersection(d).height > 0
        case let (.circle(p, r), .line(a, b)), let (.line(a, b), .circle(p, r)): return segmentDistance(p, a, b) < r + 0.8
        case let (.box(c), .line(a, b)), let (.line(a, b), .box(c)): return boxLine(c.insetBy(dx: -0.8, dy: -0.8), a, b)
        case (.line, .line): return false
        }
    }
    var clashes: [String] = []
    for i in items.indices {
        for j in items.indices where j > i {
            let a = items[i], b = items[j]
            if !a.group.isEmpty && a.group == b.group { continue }   // a knob and its own scale
            if overlaps(a.shape, b.shape) { clashes.append("\(a.name) × \(b.name)") }
        }
    }
    check(clashes.isEmpty, "nothing on the face overlaps anything else (\(items.count) parts\(clashes.isEmpty ? "" : ": " + clashes.joined(separator: "; ")))")
    // Each light sits inside its own panel (black panels or the repainted meter corner).
    let panels = [CGRect(x: 8, y: 8, width: 299, height: 1406), CGRect(x: 322, y: 8, width: 265, height: 1406), A.meterPanel]
    for (name, lamp, _) in lights {
        let box = CGRect(x: lamp.center.x - lamp.diameter / 2, y: lamp.center.y - lamp.diameter / 2, width: lamp.diameter, height: lamp.diameter)
        check(panels.contains { $0.insetBy(dx: 2, dy: 2).contains(box) }, "light \(name) sits inside its panel")
    }
    check(A.legends.filter { $0.dark }.allSatisfy { A.meterPanel.contains(textBox($0.text, $0.at, $0.size)) }, "the meter's names are on the repainted silver")
    // Optional: the layout as JSON, for a picture of the face (CEFACE_DUMP=path).
    if let path = ProcessInfo.processInfo.environment["CEFACE_DUMP"] {
        let json = "{\"size\":[\(A.size.width),\(A.size.height)],\"meterPanel\":\(r(A.meterPanel)),\"silver\":[\(A.silverTiles.map(r).joined(separator: ","))],\"items\":[" + items.map(\.json).joined(separator: ",\n") + "]}"
        try? json.write(toFile: path, atomically: true, encoding: .utf8)
    }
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

// A short event can finish while a resting face waits 200 ms for its next frame.
// It must survive a late UI frame as well; 32 buckets at 120 Hz lost a 400 ms-old peak.
do {
    let feed = ConsoleEChannel.DisplayFeed()
    var blink = ConsoleEChannel.DisplayFeed.Levels.zero
    blink[ConsoleEChannel.Meter.compReduction] = 10
    blink[ConsoleEChannel.Meter.gateReduction] = 3
    feed.publish(blink, seconds: 0.01)
    check(feed.read(after: 0).levels == .zero, "a closed face collects no readings")
    feed.attach()
    feed.publish(blink, seconds: 0.01)
    for _ in 0..<50 { feed.publish(.zero, seconds: 0.01) }
    let first = feed.read(after: 0)
    check(first.levels == blink && feed.read(after: 0).levels == blink, "a delayed quiet wake retains independent compressor and gate peaks for two readers")
    check(feed.read(after: first.serial).levels == .zero, "an already displayed peak releases")
    for _ in 0..<150 { feed.publish(.zero, seconds: 0.01) }
    check(feed.read(after: 0).levels == .zero, "a stale peak leaves the bounded history")
    feed.detach(); feed.attach()
    check(feed.read(after: 0).levels == .zero, "reopening begins with a clean meter")
    feed.detach()
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
