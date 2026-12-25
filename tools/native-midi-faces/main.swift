import Foundation

var failures = 0
func check(_ v: Bool, _ message: String) {
    print(v ? "ok: \(message)" : "FAIL: \(message)")
    if !v { failures += 1 }
}

func ccRun(rate: Double, hz: Double, block: Int, duration: Double) -> [(Int, UInt8)] {
    let m = ControlModule(descriptor: ControlModule.descriptor)
    m.prepare(sampleRate: rate, maximumFrames: block)
    m.setParameter("control.rate", value: hz)
    let ip = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
    let op = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: block+1)
    defer { ip.deallocate(); op.deallocate() }
    var h = HostTiming(); h.sampleRate = rate
    let limit = Int(rate*duration)
    var frame = 0, out: [(Int, UInt8)] = []
    while frame < limit {
        let frames = min(block, limit-frame)
        let n = m.process(frames: frames, host: h, input: UnsafePointer(ip), inputCount: 0, output: op, capacity: block+1)
        for i in 0..<n where op[i].b0 == 0xB0 { out.append((frame+Int(op[i].sampleOffset),op[i].b2)) }
        frame += frames
    }
    return out
}

for rate in [44_100.0, 48_000.0, 96_000.0] {
    for hz in [0.05, 1.0, 20.0] {
        let duration = 2.1/hz
        let a = ccRun(rate: rate, hz: hz, block: 256, duration: duration)
        let b = ccRun(rate: rate, hz: hz, block: 127, duration: duration)
        check(a.map { $0.0 } == b.map { $0.0 } && a.map { $0.1 } == b.map { $0.1 }, "\(rate) Hz sample rate, \(hz) Hz LFO independent of block size")
        let rising = a.indices.dropFirst().filter { a[$0-1].1 < 64 && a[$0].1 >= 64 }
        let first = rising.first.map { Double(a[$0].0)/rate } ?? -1
        check(abs(first-1/hz) < max(0.003, 0.015/hz), "\(rate) Hz sample rate, \(hz) Hz LFO cycle near \(1/hz)s; got \(first)s")
        check(a.allSatisfy { $0.0 % 64 == 0 }, "actual CC samples remain on a 64-frame grid")
    }
}

final class TestParams: FaceParams {
    let d: MidiProcessorDescriptor
    var values: [String: Double] = [:]
    init(_ d: MidiProcessorDescriptor) { self.d = d }
    func spec(_ id: String) -> ParameterSpec? { d.parameters.first { $0.id.rawValue == id } }
    func has(_ id: String) -> Bool { spec(id) != nil }
    func norm(_ id: String) -> Double { let r = range(id); return (value(id)-r.lowerBound)/max(0.00001,r.upperBound-r.lowerBound) }
    func value(_ id: String) -> Double { values[id] ?? spec(id)?.defaultValue ?? 0 }
    func range(_ id: String) -> ClosedRange<Double> { guard let s = spec(id) else { return 0...1 }; return s.minimum...s.maximum }
    func text(_ id: String) -> String { spec(id)?.formatted(value(id)) ?? "" }
    func choices(_ id: String) -> [String]? { guard let s = spec(id), s.unit == .steps else { return nil }; return s.stepNames }
    func isSwitch(_ id: String) -> Bool { spec(id)?.isSwitch ?? false }
    func label(_ id: String) -> String { spec(id)?.label ?? id }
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
    var out: [String: Any] = ["w": Double(size.width), "h": Double(size.height), "layers": layers, "texts": texts]
    if let r = s.scope { out["scope"] = rect(r) }
    return out
}

for d in MidiEffectCatalog.all where NativeMidiFace.names.contains(d.displayName) {
    let p = TestParams(d), face = NativeMidiFace(d.displayName), e = NativeFaceEngine(design: face)
    // Every parameter must exist and be reachable in the one contextual HUD.
    let hud = face.hud(0,p)
    let ids = hud.controls.map(\.id) + hud.more.map(\.id) + [hud.chip].compactMap { $0 } + hud.foot.compactMap { f in
        if case .toggle(let id, _) = f { return id }
        return f.menuID
    }
    check(Set(ids) == Set(d.parameters.map { $0.id.rawValue }), "\(d.displayName): all original parameter IDs exposed")
    let m = d.make() as! MidiModuleBase
    m.prepare(sampleRate: 48_000, maximumFrames: 256)
    let ip = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 3)
    let op = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1024)
    var note = AUv3Unit.MIDIEventBytes(); note.b0 = 0x90; note.b1 = 60; note.b2 = 100; note.length = 3
    ip[0] = note; note.b1 = 67; ip[1] = note; note.b0 = 0xB0; note.b1 = 1; note.b2 = 76; ip[2] = note
    var host = HostTiming(); host.playing = true; host.valid = true; host.sampleRate = 48_000; host.tempo = 120
    for block in 0..<750 {
        host.frame = Int64(block * 256); host.clock = host.frame; host.beat = Double(host.frame)/24_000
        var n = 0
        if block % 90 == 0 {
            ip[0].b0 = 0x90; ip[0].b1 = UInt8(48 + 3*(block/90 % 5)); ip[1].b0 = 0x90; ip[1].b1 = ip[0].b1+7
            ip[2].b2 = UInt8(16 + 13*(block/90 % 8)); n = 3
        } else if block % 90 == 64 { ip[0].b0 = 0x80; ip[1].b0 = 0x80; n = 2 }
        _ = m.process(frames: 256, host: host, input: UnsafePointer(ip), inputCount: n, output: op, capacity: 1024)
    }
    ip.deallocate(); op.deallocate()
    face.activity = { m.activity }
    check(face.refresh(at: 1, enabled: true), "\(d.displayName): recorded activity invalidates face")
    for size in [CGSize(width: 926, height: 623), CGSize(width: 510, height: 288)] {
        e.reduceMotion = true
        let s = e.scene(size,p)
        check(!s.texts.isEmpty && !s.shapes.layers.isEmpty, "\(d.displayName) native scene \(size)")
        _ = e.press(CGPoint(x:size.width/2,y:size.height/3), size:size,p:p,time:1)
        e.reduceMotion = true; e.step(1)
        let opened = e.scene(size,p)
        if let dir = ProcessInfo.processInfo.environment["MIDIFACE_PICTURES"] {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(d.displayName)-\(Int(size.width)).json")
            try! JSONSerialization.data(withJSONObject: json(opened,size)).write(to:url)
        }
        check(e.hudIndex == 0, "\(d.displayName): graph opens contextual controls")
    }
    check(face.refresh(at: 2, enabled:false), "\(d.displayName): bypass clears activity")
}
check(!NativeMidiFace.names.contains("KEYMAP"), "KEYMAP remains original face")
exit(Int32(failures == 0 ? 0 : 1))
