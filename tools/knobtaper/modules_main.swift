import Foundation
// Every 500-series module (listed and retired): each continuous control audited by Taper
// (READOUT, TRAVEL, EVEN, EXACT, RESPONSE) on the real module, 256-frame blocks.
// KT_ONLY=NAME (display name or type ID) for one module, KT_SKIP=travel|response to leave a part out.
let env = ProcessInfo.processInfo.environment
let only = env["KT_ONLY"], skipPart = env["KT_SKIP"] ?? ""

func render(_ d: ProcessorDescriptor, _ values: [ParameterID: Double], _ input: ([Float], [Float]),
            jump: (ParameterID, Double)? = nil, instant: Bool = false) -> ([Float], [Float]) {
    let p = d.make()
    p.prepare(sampleRate: Taper.rate, maximumFrames: Taper.frames)
    for s in d.parameters { p.setParameter(s.id, value: values[s.id] ?? s.defaultValue) }
    p.reset()
    var l = input.0, r = input.1
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames)
    defer { fl.deallocate(); fr.deallocate() }
    var i = 0
    while i < l.count {
        if let (id, v) = jump, i == Taper.jumpFrame { p.setParameter(id, value: v); if instant { (p as? ModuleBase)?.skipGlide() } }
        let n = min(Taper.frames, l.count - i)
        for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
        p.process(StereoBlock(left: fl, right: fr, frames: n))
        for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
        i += n
    }
    return (l, r)
}

var failed: [String] = []
var audited = 0, notes = 0
for d in EffectCatalog.loadable where only == nil || d.displayName == only || d.typeID == only {
    let retired = EffectCatalog.all.contains { $0.typeID == d.typeID } ? "" : " [retired]"
    print("== \(d.displayName)\(retired)")
    for s in d.parameters where !s.isSwitch {
        audited += 1
        var problems: [String] = []
        // The readout, alone and with the control it depends on at each of its settings.
        let ctxID = ParameterDisplay.context(of: s.id)
        let ctxSpec = ctxID.flatMap { d.spec($0) }
        let contexts: [Double?] = ctxSpec.map { c in stride(from: c.minimum, through: c.maximum, by: 1).map { Optional($0) } } ?? [nil]
        for c in contexts { problems += Taper.readout(s, context: c).map { c == nil ? $0 : "\($0) (\(ctxSpec!.label) \(ctxSpec!.formatted(c!)))" } }
        var line = "  reads " + [0.0, 0.5, 1.0].map { s.formatted(s.denormalized($0)) }.joined(separator: " | ")
        let even = KnobClass.isAmount(s)
        if !skipPart.contains("travel") {
            let isDuckDB = s.id.rawValue.hasSuffix(".reverbDuck") && d.category == .reverb
            let isSpringLow = s.id.rawValue == "spring.reverbLow"
            // Physical dB attenuation must not be graded as a linear amplitude amount. Hold
            // the detector open, and prove the actual output's entire 101-point attenuation
            // curve against its analytic endpoint exactly as a gain law.
            let threshold = isDuckDB ? d.parameters.first { $0.id.rawValue.hasSuffix(".reverbThreshold") }?.id : nil
            let sw = Taper.sweep(even: even) { u in
                var values = [s.id: s.denormalized(u)]
                if let threshold { values[threshold] = -60 }
                return render(d, values, Taper.music)
            }
            if isDuckDB {
                let full = 1 - pow(10, -s.maximum / 20)
                var worst = 0.0
                for p in Taper.percents {
                    let db = s.denormalized(Double(p) / 100)
                    let expected = (1 - pow(10, -db / 20)) / full
                    worst = max(worst, abs(sw.moved[p] - expected))
                }
                line += String(format: "  physical dB travel worst %.2f pp", worst * 100)
                if sw.silent || !worst.isFinite || worst > 0.02 { problems.append("actual wet attenuation does not follow the dB control") }
            } else if isSpringLow {
                // The SPRING transducer is already high-passed at 140 Hz. An ordinary
                // program scarcely contains its live wet energy near the 20..31 Hz sweep,
                // so probe the actual tank at its corner, at 100% wet, instead of pretending
                // the output should move uniformly for unrelated program material.
                var worst = 0.0
                for percent in [1, 5, 11, 20, 30, 40, 50, 60, 70, 80, 90, 100] {
                    let hz = s.denormalized(Double(percent) / 100)
                    let tone = (0..<Taper.count).map { Float(sin(Double($0) * 2 * .pi * hz / Taper.rate) * 0.5) }
                    let ref = Taper.power(render(d, ["spring.mix": 10, s.id: s.minimum], (tone, tone)))
                    let cut = Taper.power(render(d, ["spring.mix": 10, s.id: hz], (tone, tone)))
                    let db = KD.db(cut / max(ref, 1e-24))
                    if ref < 1e-12 || !db.isFinite { problems.append("spring's low-cut corner probe had no wet signal"); break }
                    worst = max(worst, abs(db - 20 * log10(0.71)))
                }
                line += String(format: "  actual wet corner worst %.2f dB", worst)
                if worst > 0.8 { problems.append("spring's measured corner does not match its filter") }
            } else if sw.silent { line += "  travel n/a (no change on the program at the other defaults)" } else {
                line += "  moved " + sw.line
                for p in sw.problems {
                    if let why = KnobClass.travelExcuse(p, s, even: even, context: nil, renderSeconds: Double(Taper.count) / Taper.rate) { line += " (\(p): \(why))"; notes += 1; continue }
                    if let why = KnobClass.evenByConstruction[s.id], p.hasPrefix("uneven") || p.hasPrefix("dead low") || p.hasPrefix("falls back") { line += " (\(p): \(why))"; notes += 1; continue }
                    if !even, let why = KnobClass.quietByDesign[s.id], p.hasPrefix("flat") || p.hasPrefix("1 %") { line += " (\(p): \(why))"; notes += 1; continue }
                    problems.append(p)
                }
            }
        }
        if !skipPart.contains("response") {
            var rs = Taper.response { a, b, instant, input in
                render(d, [s.id: s.denormalized(a)], input, jump: b.map { (s.id, s.denormalized($0)) }, instant: instant)
            }
            line += rs.ms.map { String(format: "  response %.1f ms", $0) } ?? "  response n/a (keeps memory)"
            if rs.clickDB > -100 { line += String(format: " click %+.0f dB", rs.clickDB) }
            if let why = KnobClass.glideByDesign[s.id], !rs.problems.isEmpty { line += " (glide by design: \(why))"; rs.problems.removeAll() }
            for p in rs.problems {
                if p.hasPrefix("slow") && KnobClass.setsATime(s) { line += " (sets a time)"; continue }
                if p.hasPrefix("slow"), let why = KnobClass.settlesByDesign[s.id] { line += " (settles: \(why))"; continue }
                if let why = KnobClass.clickByDesign[s.id] { line += " (by design: \(why))"; continue }
                problems.append(p)
            }
        }
        let name = "\(d.displayName)\(retired) \(s.label) [\(s.id.rawValue)]\(even ? " (amount)" : "")"
        print("  \(problems.isEmpty ? "ok  " : "FAIL") \(s.label) [\(s.id.rawValue)]\(even ? " (amount)" : "")\(line)")
        for p in problems { print("         \(p)") }
        if !problems.isEmpty { failed.append(name) }
    }
}
print("R KNOB TAPER (500-series): \(audited) knobs, \(failed.count) failing, \(notes) notes\(failed.isEmpty ? ": pass" : "")")
if !failed.isEmpty { exit(1) }
