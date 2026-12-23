// The native plug-in faces on Linux (tools/nativefaces/check.sh): every face drawn from a test
// sound into a JSON scene (shapes and text) that render.py turns into a picture beside its
// mock-up, and the HUD's behaviour driven by touches.
import Foundation

/// The parameters the faces read, as the plug-ins declare them (ids, ranges, defaults, units).
final class TestParams: FaceParams {
    struct P { var lo: Double; var hi: Double; var v: Double; var unit: String; var log = false; var names: [String]? = nil }
    var p: [String: P] = [:]
    func has(_ id: String) -> Bool { p[id] != nil }
    func norm(_ id: String) -> Double {
        guard let x = p[id] else { return 0 }
        if x.log { return log(x.v / x.lo) / log(x.hi / x.lo) }
        return (x.v - x.lo) / (x.hi - x.lo)
    }
    func set(_ id: String, _ t: Double) {
        guard var x = p[id] else { return }
        x.v = x.log ? x.lo * pow(x.hi / x.lo, t) : x.lo + t * (x.hi - x.lo)
        if x.names != nil { x.v = x.v.rounded() }
        p[id] = x
    }
    func value(_ id: String) -> Double { p[id]?.v ?? 0 }
    func range(_ id: String) -> ClosedRange<Double> { (p[id]?.lo ?? 0)...(p[id]?.hi ?? 1) }
    func text(_ id: String) -> String {
        guard let x = p[id] else { return "" }
        if let n = x.names { return n[min(max(Int(x.v), 0), n.count - 1)] }
        switch x.unit {
        case "dB": return String(format: x.v > 0.05 && x.lo < 0 ? "+%.1f dB" : "%.1f dB", x.v).replacingOccurrences(of: "-", with: "−")
        case "ms": return x.v < 10 ? String(format: "%.1f ms", x.v) : String(format: "%.0f ms", x.v)
        case "%": return x.lo < 0 && x.v > 0 ? String(format: "+%.0f%%", x.v) : String(format: "%.0f%%", x.v)
        default: return String(format: "%.1f", x.v)
        }
    }
    func choices(_ id: String) -> [String]? { p[id]?.names }
    func isSwitch(_ id: String) -> Bool { p[id]?.names != nil || p[id]?.unit == "on" }
    func label(_ id: String) -> String { id }
}

func params(_ face: String) -> TestParams {
    let t = TestParams()
    func a(_ id: String, _ lo: Double, _ hi: Double, _ v: Double, _ u: String, log: Bool = false, names: [String]? = nil) {
        t.p[id] = .init(lo: lo, hi: hi, v: v, unit: u, log: log, names: names)
    }
    // Values as the mock-ups show them.
    a("press.input", -24, 24, 6, "dB"); a("press.output", -24, 24, 0, "dB"); a("press.attack", 0.1, 10, 3, "ms")
    a("press.release", 50, 1000, 150, "ms"); a("press.ratio", 0, 3, 1, "", names: ["2:1", "4:1", "8:1", "12:1"]); a("press.mix", 0, 100, 100, "%")
    a("master.glue", 0, 10, 4, ""); a("master.width", 0, 200, 100, "%"); a("master.air", 0, 6, 1.5, "dB")
    a("master.ceiling", -3, 0, -0.5, "dB"); a("master.loudness", 0, 12, 5, "dB")
    a("brick.ceiling", -12, 0, -0.3, "dB"); a("brick.gain", 0, 24, 9, "dB"); a("brick.release", 10, 1000, 80, "ms", log: true)
    a("silence.threshold", -80, 0, -24, "dB"); a("silence.range", -80, 0, face == "EXPANDER" ? -30 : -60, "dB")
    a("silence.attack", 0.1, 50, 1, "ms", log: true); a("silence.hold", 1, 500, 30, "ms", log: true); a("silence.release", 5, 1000, 100, "ms", log: true)
    a("transient.attack", -100, 100, 40, "%"); a("transient.sustain", -100, 100, 20, "%"); a("transient.output", -12, 12, 0, "dB")
    a("edge.drive", 0, 30, 12, "dB"); a("edge.shape", 0, 100, 30, "%"); a("edge.output", -24, 0, -6, "dB")
    return t
}

/// Four seconds of a drum loop: eight hits, each a decaying noisy tone, and what a dynamics
/// plug-in leaves of it (gain pulled down after each hit, recovering).
func feed(_ h: FaceHistory, face: String) {
    let rate = 32_000.0
    h.setRate(rate)
    let n = Int(rate * 4)
    var inp = [Float](repeating: 0, count: 2 * n), out = [Float](repeating: 0, count: 2 * n)
    var seed: UInt32 = 7
    func noise() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) * 2 - 1 }
    let beat = n / 8
    for i in 0..<n {
        let t = i % beat, local = Double(t) / rate
        let env = exp(-local * 7) * (t < 40 ? Double(t) / 40 : 1)
        let accent = (i / beat) % 2 == 0 ? 1.0 : 0.8
        let x = Float(env * accent * 0.9) * (0.6 * noise() + 0.4 * Float(sin(Double(i) * 0.09)))
        let gr = Float(face == "NOISE GATE" || face == "EXPANDER" ? (env > 0.25 ? 1 : 0.05) : 1 - 0.55 * exp(-local * 3) * (local < 0.01 ? local / 0.01 : 1))
        inp[2 * i] = x; inp[2 * i + 1] = x
        out[2 * i] = x * gr; out[2 * i + 1] = x * gr
    }
    inp.withUnsafeBufferPointer { a in out.withUnsafeBufferPointer { b in
        h.push(input: a.baseAddress, inputPairs: n, output: b.baseAddress, outputPairs: n)
    } }
}

func json(_ s: FaceScene, _ size: CGSize) -> [String: Any] {
    func ink(_ i: FaceInk) -> [Double] { [i.r, i.g, i.b, i.a] }
    func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }
    var layers: [[String: Any]] = []
    for l in s.shapes.layers {
        var d: [String: Any] = ["ink": ink(l.paint)]
        switch l.mode {
        case .fill: d["mode"] = "fill"
        case .stroke(let w, let r): d["mode"] = "stroke"; d["width"] = Double(w); d["round"] = r
        }
        if let c = l.clip { d["clip"] = rect(c) }
        d["rects"] = l.rects.map(rect)
        d["ellipses"] = l.ellipses.map(rect)
        d["strips"] = l.strips.map { $0.map { [Double($0.x), Double($0.top), Double($0.bottom)] } }
        d["lines"] = l.lines.map { $0.map { [Double($0.x), Double($0.y)] } }
        layers.append(d)
    }
    let texts: [[String: Any]] = s.texts.map { t in
        let w: String
        switch t.weight { case .regular: w = "regular"; case .medium: w = "medium"; case .semibold: w = "semibold"; case .bold: w = "bold" }
        let al: String
        switch t.align { case .left: al = "left"; case .center: al = "center"; case .right: al = "right" }
        return ["text": t.text, "x": Double(t.at.x), "y": Double(t.at.y), "size": Double(t.size), "weight": w, "ink": ink(t.ink), "align": al]
    }
    return ["w": Double(size.width), "h": Double(size.height), "layers": layers, "texts": texts]
}

var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("  FAIL " + what) } }

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp"
// The mock-ups' face is 926 × 623 points with the HUD open, 926 × 494 idle.
let open = CGSize(width: 926, height: 623), idle = CGSize(width: 926, height: 494)
for name in DynamicsFaces.names {
    guard let d = DynamicsFaces.make(name) as? DynamicsFace else { check(false, name + " has no face"); continue }
    let p = params(name)
    let h = FaceHistory()
    feed(h, face: name)
    d.history = h
    let e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    // Idle: no strip, the display down to the face's foot.
    var s = e.scene(idle, p)
    try! JSONSerialization.data(withJSONObject: json(s, idle)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-idle.json"))
    check(e.layout(idle).strip.height == 0, name + ": idle has no strip")
    // Pick the point nearest the mock-up's picked point: 66 % across.
    _ = e.scene(open, p)
    let L = e.layout(open)
    let target = CGPoint(x: L.graph.minX + L.graph.width * 0.66, y: L.graph.midY)
    _ = e.scene(open, p); _ = e.press(target, size: open, p: p, time: 0)
    _ = e.release(target, size: open, p: p)
    if e.hudIndex == nil {
        // Not on a point: pick one by its place.
        let s0 = e.scene(open, p)
        _ = s0
    }
    e.step(1)
    check(e.hudIndex != nil || d.dips > 0, name + ": a point opens its HUD")
    if e.hudIndex == nil { e.pick(0, node: 1); e.step(1) }
    s = e.scene(open, p)
    check(e.layout(open).strip.height > 100, name + ": the strip shows under the display")
    try! JSONSerialization.data(withJSONObject: json(s, open)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-open.json"))
    // More widens the same HUD, never taller.
    let hud = d.hud(0, p)
    if !hud.more.isEmpty {
        let before = e.hudFrame(e.layout(open), hud).card
        let moreHit = CGPoint(x: before.minX + before.width - 87 + 15, y: before.minY + 14)
        _ = e.scene(open, p); _ = e.press(moreHit, size: open, p: p, time: 1)
        _ = e.release(moreHit, size: open, p: p)
        e.step(1)
        let after = e.hudFrame(e.layout(open), hud).card
        check(e.moreOpen, name + ": More opens")
        check(after.width > before.width + 50 && abs(after.height - before.height) < 0.01 && abs(after.minX - before.minX) < 0.01,
              name + ": More widens to the right at the same height (\(before) → \(after))")
        s = e.scene(open, p)
        try! JSONSerialization.data(withJSONObject: json(s, open)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-more.json"))
        _ = e.scene(open, p); _ = e.press(moreHit, size: open, p: p, time: 2)
        _ = e.release(moreHit, size: open, p: p)
        e.step(1)
        check(!e.moreOpen, name + ": Less closes it")
    }
    // A ring or slider drag moves its parameter, one begin and one end.
    let card = e.hudFrame(e.layout(open), hud).card
    let first = hud.controls[0]
    let start = CGPoint(x: card.minX + 16.5 + 44, y: card.minY + 75)
    let before = p.norm(first.id)
    _ = e.scene(open, p)
    var ev = e.press(start, size: open, p: p, time: 5)
    check(ev.contains(.begin(first.id)), name + ": pressing \(first.label) begins an edit")
    let to = first.style == .ring ? CGPoint(x: start.x, y: start.y - 40) : CGPoint(x: start.x + 20, y: start.y)
    ev = e.move(to, size: open, p: p)
    if case .set(let id, let v)? = ev.first { p.set(id, v) }
    ev = e.release(to, size: open, p: p)
    check(ev.contains(.end(first.id)) && p.norm(first.id) > before + 0.05, name + ": dragging \(first.label) raises it")
    // ✕ closes the HUD and the strip goes away.
    let close = CGPoint(x: card.maxX - 16, y: card.minY + 14)
    _ = e.scene(open, p); _ = e.press(close, size: open, p: p, time: 9)
    _ = e.release(close, size: open, p: p)
    e.step(1)
    check(e.hudIndex == nil && e.layout(open).strip.height == 0, name + ": ✕ closes the HUD")
}
print(bad == 0 ? "native faces: passed" : "native faces: \(bad) failed")
exit(bad == 0 ? 0 : 1)
