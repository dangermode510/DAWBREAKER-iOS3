var passes = 0, fails = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passes += 1 } else { fails += 1; print("FAIL " + message) }
}
let outDir = CommandLine.arguments[1]
let p = TestParams()
for i in 0..<19 {
    let id = RedClipNativeDesign.id(i)
    let mode = [5, 6, 10, 13].contains(i), flag = [7, 8, 11, 14, 15].contains(i)
    let lo: Double = i == 2 ? -36 : [0, 4].contains(i) ? -12 : 0
    let hi: Double = mode ? 2 : flag ? 1 : i == 2 ? 0 : [0, 1, 4].contains(i) ? 12 : 100
    let v: Double = i == 2 ? -9 : [3, 17].contains(i) ? 100 : 0
    p.p[id] = .init(lo: lo, hi: hi, v: v, unit: i == 2 || [0, 1, 4].contains(i) ? "dB" : "%",
                    names: mode ? ["Hard", "Classic", "Modern"] : nil)
}
let columns: [RedClipFaceColumn] = (0..<400).map { i in
    let x = Float(abs(sin(Double(i) * 0.071)) * 1.4 + 0.15)
    return .init(input: x, clipped: min(x, 0.355))
}
let red = RedClipNativeDesign { columns }
let s = TestParams()
let ids = ["ss.input", "ss.output", "ss.mix", "ss.order", "ss.quality", "ss.match", "ss.rs.on", "ss.rate",
           "ss.jitter", "ss.aa", "ss.aastr", "ss.recon", "ss.interp", "ss.clock", "ss.bc.on", "ss.bits",
           "ss.quant", "ss.dither", "ss.shape", "ss.bclink", "ss.pre.on", "ss.pre.mode", "ss.pre.freq",
           "ss.pre.res", "ss.pre.slope", "ss.post.on", "ss.post.mode", "ss.post.freq", "ss.post.res",
           "ss.post.slope", "ss.drv.on", "ss.drv.mode", "ss.drv.drive", "ss.drv.tone", "ss.drv.bias",
           "ss.drv.comp", "ss.noise.on", "ss.noise", "ss.noise.color"]
for id in ids { s.p[id] = .init(lo: 0, hi: 100, v: 25, unit: "%") }
s.p["ss.rate"] = .init(lo: 250, hi: 96000, v: 2500, unit: "Hz", log: true)
s.p["ss.bits"] = .init(lo: 3, hi: 24, v: 6, unit: "bit")
s.p["ss.rs.on"] = .init(lo: 0, hi: 1, v: 1, unit: "%")
s.p["ss.interp"] = .init(lo: 0, hi: 2, v: 0, unit: "%", names: ["Hold", "Linear", "Sinc"])
for id in ["ss.pre.mode", "ss.post.mode", "ss.drv.mode"] { s.p[id]?.names = ["Low pass", "High pass", "Band pass"] }
for id in ["ss.pre.slope", "ss.post.slope"] { s.p[id]?.names = ["12 dB", "24 dB", "48 dB"] }
let clean: [Float] = (0..<360).map { Float(sin(Double($0) * 0.048) * 0.68) }
let sampler = SuperSamplerNativeDesign { _ in
    .init(input: clean, output: clean.indices.map { (clean[($0 / 12) * 12] * 8).rounded() / 8 })
}
func save(_ name: String, _ scene: FaceScene, _ size: CGSize) {
    try! JSONSerialization.data(withJSONObject: json(scene, size)).write(to: URL(fileURLWithPath: "\(outDir)/\(name).json"))
}
func covered(_ face: FaceDesign, _ p: TestParams, huds: Int) -> Set<String> {
    var result = Set(face.settings(nil, p))
    for i in 0..<huds {
        let h = face.hud(i, p)
        result.formUnion((h.controls + h.more).map(\.id))
        if let power = h.power { result.insert(power) }
        if let chip = h.chip { result.insert(chip) }
        for f in h.foot {
            if case .toggle(let id, _) = f { result.insert(id) }
            if let m = f.menuID { result.insert(m) }
        }
    }
    return result
}
check(covered(red, p, huds: 1) == Set(p.p.keys), "all Red Clip parameters map to the graph or options")
check(covered(sampler, s, huds: 3) == Set(ids), "all Super Sampler parameters map to one of the HUDs or options")
check(RedClipNativeDesign.peak(0) == 0 && RedClipNativeDesign.peak(1) > RedClipNativeDesign.peak(0.1), "dB graph handles silence and level")
let size = CGSize(width: 926, height: 623)
let small = CGSize(width: 680, height: 430)
func testFace(_ face: FaceDesign, _ p: TestParams, _ tag: String, _ ids: [String]) {
    let e = NativeFaceEngine(design: face); e.reduceMotion = true
    let scene = e.scene(size, p)
    check(e.hudIndex == nil && e.layout(size).strip.height == 0, "\(tag) starts graph-only")
    save(tag + "-idle", scene, size)
    for (i, id) in ids.enumerated() {
        e.pick(nil); e.step(1); _ = e.scene(size, p)
        check(e.nodes.count > i && e.nodes[i].dragY == id, "\(tag) node \(i) has real drag parameter")
        guard e.nodes.count > i else { continue }
        let start = e.nodes[i].at
        let begin = e.press(start, size: size, p: p, time: Double(i * 3))
        e.step(1); _ = e.scene(size, p)
        check(e.hudIndex != nil && begin.contains(.begin(id)), "\(tag) picks and begins drag")
        let end = CGPoint(x: start.x, y: start.y - 12)
        let move = e.move(end, size: size, p: p)
        check(move.contains { if case .set(let got, _) = $0 { return got == id }; return false }, "\(tag) drag moves intended parameter")
        check(e.release(end, size: size, p: p).contains(.end(id)), "\(tag) drag ends the transaction")
        e.step(1); let open = e.scene(size, p)
        save(tag + "-hud\(i)", open, size)
        if let more = e.hits.first(where: { if case .more = $0.1 { return true }; return false }) {
            let at = CGPoint(x: more.0.midX, y: more.0.midY)
            _ = e.press(at, size: size, p: p, time: Double(i * 3 + 1))
            _ = e.release(at, size: size, p: p); e.step(1)
            let expanded = e.scene(size, p)
            save(tag + "-hud\(i)-more", expanded, size)
            check(e.moreOpen, "\(tag) More opens")
            // On a compact but practical landscape window all HUD labels stay inside.
            let compact = e.scene(small, p)
            save(tag + "-hud\(i)-small", compact, small)
            let bounds = CGRect(origin: .zero, size: small)
            check(compact.texts.allSatisfy { bounds.insetBy(dx: -2, dy: -2).contains($0.at) }, "\(tag) compact HUD stays in the face")
        }
    }
}
testFace(red, p, "redclip", [RedClipNativeDesign.id(2)])
testFace(sampler, s, "supersampler", ["ss.bits", "ss.drv.drive", "ss.post.freq"])
print("clip/sampler native faces: \(passes) passed, \(fails) failed")
exit(fails == 0 ? 0 : 1)
