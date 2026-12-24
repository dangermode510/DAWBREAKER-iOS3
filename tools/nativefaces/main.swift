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
        case "Hz": return x.v >= 1000 ? String(format: "%.1f kHz", x.v / 1000) : String(format: "%.0f Hz", x.v)
        case "st": return String(format: x.v > 0 ? "+%.0f st" : "%.0f st", x.v).replacingOccurrences(of: "-", with: "−")
        case "s": return String(format: "%.1f s", x.v)
        case "oct": return String(format: "%.1f oct", x.v)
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
    // Spectrum faces.
    let freqs = [30.0, 92, 240, 590, 1400, 3400, 9000, 17_000], gains = [2.0, 3, -2.2, 1.8, -0.9, 3.6, 2.5, 2]
    for n in 1...8 {
        a("truephase.on\(n)", 0, 1, 1, "on"); a("truephase.freq\(n)", 20, 20_000, freqs[n - 1], "Hz", log: true)
        if n == 1 || n == 8 {
            a("truephase.gain\(n)", 0, 4, gains[n - 1], "", names: ["6 dB", "12 dB", "24 dB", "36 dB", "48 dB"])
            a("truephase.q\(n)", 0.3, 2, 0.71, "", log: true)
        } else {
            a("truephase.gain\(n)", -24, 24, gains[n - 1], "dB"); a("truephase.q\(n)", 0.1, 12, n == 4 ? 1.4 : 1, "", log: true)
        }
    }
    a("truephase.output", -24, 24, 0, "dB"); a("truephase.view", 0, 1, 1, "", names: ["OFF", "POST"])
    a("mirror.learn", 0, 2, 1, "", names: ["OFF", "REFERENCE", "CURRENT"]); a("mirror.amount", -100, 200, 100, "%")
    a("mirror.smooth", 0, 1, 0.4, ""); a("mirror.range", 3, 24, 12, "dB"); a("mirror.lowcut", 20, 500, 20, "Hz", log: true)
    a("mirror.highcut", 2000, 20_000, 20_000, "Hz", log: true); a("mirror.output", -24, 24, 0, "dB"); a("mirror.on", 0, 1, 1, "on")
    a("defuse.depth", 0, 20, 9, "dB"); a("defuse.sharp", 0, 100, 50, "%"); a("defuse.select", 0, 100, 40, "%")
    a("defuse.attack", 5, 100, 20, "ms"); a("defuse.release", 60, 500, 150, "ms"); a("defuse.low", 50, 2000, 50, "Hz", log: true)
    a("defuse.high", 1000, 20_000, 20_000, "Hz", log: true); a("defuse.lowweight", 0, 200, 100, "%"); a("defuse.highweight", 0, 200, 100, "%")
    a("defuse.mode", 0, 4, 0, "", names: ["STEREO", "L / R", "MID / SIDE", "MID ONLY", "SIDE ONLY"]); a("defuse.delta", 0, 1, 0, "on"); a("defuse.mix", 0, 100, 100, "%")
    a("sibil.frequency", 2000, 12_000, 6500, "Hz", log: true); a("sibil.threshold", -40, 0, -26, "dB"); a("sibil.range", 0, 24, 10, "dB")
    a("sibil.listen", 0, 1, 0, "on"); a("sibil.split", 0, 1, 1, "on")
    a("sp.threshold", -80, 0, -30, "dB"); a("sp.tilt", -6, 6, -3, "dB"); a("sp.ratio", 1, 20, 3, "", log: true); a("sp.range", 0, 30, 12, "dB")
    a("sp.mode", 0, 1, 0, "", names: ["DOWN", "UP"]); a("sp.attack", 1, 200, 10, "ms", log: true); a("sp.release", 10, 2000, 150, "ms", log: true)
    a("sp.smooth", 0, 100, 30, "%"); a("sp.low", 20, 20_000, 20, "Hz", log: true); a("sp.high", 20, 20_000, 20_000, "Hz", log: true)
    a("sp.stereo", 0, 2, 0, "", names: ["STEREO", "L·R", "MID·SIDE"]); a("sp.delta", 0, 1, 0, "on"); a("sp.mix", 0, 100, 100, "%"); a("sp.output", -24, 24, 0, "dB")
    a("exciter.frequency", 800, 14_000, 5000, "Hz", log: true); a("exciter.drive", 0, 100, 45, "%"); a("exciter.harmonics", 0, 100, 45, "%")
    a("exciter.color", 0, 1, 1, "", names: ["WARM", "AIR"]); a("exciter.mix", 0, 100, 70, "%"); a("exciter.output", -18, 12, 0, "dB")
    a("formant.shift", -12, 12, 3, "st"); a("formant.tilt", -100, 100, -14, "%"); a("formant.drive", 0, 100, 0, "%"); a("formant.mix", 0, 100, 100, "%")
    a("formant.output", -12, 12, 0, "dB"); a("formant.pitch", -24, 24, 0, "st"); a("formant.link", 0, 1, 0, "on"); a("formant.robot", 0, 1, 0, "on")
    a("rs.mode", 0, 3, 0, "", names: ["SCALE", "CHORD", "HARMONIC", "INHARMONIC"]); a("rs.root", 0, 11, 4, "", names: ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"])
    a("rs.octave", 0, 4, 2, "", names: ["1", "2", "3", "4", "5"]); a("rs.scale", 0, 17, 1, "", names: ["MAJOR", "MINOR"] + (2...17).map { "SCALE \($0)" })
    a("rs.songkey", 0, 1, 0, "on"); a("rs.chord", 0, 9, 1, "", names: ["MAJOR", "MINOR", "SUS2", "SUS4", "MAJ 7", "MIN 7", "DOM 7", "ADD 9", "POWER", "DIM"])
    a("rs.voices", 1, 16, 11, ""); a("rs.stretch", 0, 100, 40, "%"); a("rs.decay", 0.05, 20, 2, "s", log: true); a("rs.damp", 0, 100, 30, "%")
    a("rs.amount", -24, 12, 0, "dB"); a("rs.tone", 0, 100, 50, "%"); a("rs.transient", 0, 100, 0, "%"); a("rs.width", 0, 100, 60, "%")
    a("rs.mix", 0, 100, 50, "%"); a("rs.output", -24, 12, 0, "dB")
    a("shrapnel.center", 40, 16_000, 1200, "Hz", log: true); a("shrapnel.width", 0.2, 10, 5, "oct"); a("shrapnel.threshold", -80, 0, -36, "dB")
    a("shrapnel.super", -60, 12, 0, "dB"); a("shrapnel.sub", -60, 12, -18, "dB"); a("shrapnel.outside", -60, 12, 0, "dB")
    a("shrapnel.smooth", 20, 500, 60, "ms"); a("shrapnel.rate", 0, 10, 0, "Hz"); a("shrapnel.depth", 0, 4, 1, "oct"); a("shrapnel.mix", 0, 100, 100, "%")
    a("hush.noise", 0, 30, 14, "dB"); a("hush.sense", -10, 10, 0, "dB"); a("hush.mode", 0, 2, 0, "", names: ["ADAPTIVE", "LEARN", "FIXED"])
    a("hush.adapt", 1, 20, 5, "%"); a("hush.verb", 0, 30, 6, "dB"); a("hush.decay", 0.1, 4, 0.8, "s", log: true); a("hush.early", 10, 120, 40, "ms")
    a("hush.smooth", 0, 100, 50, "%"); a("hush.listen", 0, 1, 0, "", names: ["CLEAN", "REMOVED"]); a("hush.output", -12, 12, 0, "dB")
    // Band faces.
    a("quadpress.x1", 30, 1000, 120, "Hz", log: true); a("quadpress.x2", 150, 6000, 1000, "Hz", log: true); a("quadpress.x3", 1000, 16_000, 5500, "Hz", log: true)
    a("quadpress.detect", 0, 1, 1, "", names: ["PEAK", "RMS"]); a("quadpress.output", -24, 24, 0, "dB"); a("quadpress.mix", 0, 100, 100, "%")
    for (n, thr) in zip(1...4, [-17.0, -20, -22, -27]) {
        a("quadpress.thresh\(n)", -60, 0, thr, "dB"); a("quadpress.ratio\(n)", 1, 20, 4, "", log: true); a("quadpress.attack\(n)", 0.1, 200, 8, "ms", log: true)
        a("quadpress.release\(n)", 5, 2000, 120, "ms", log: true); a("quadpress.expand\(n)", -90, -20, -90, "dB"); a("quadpress.gain\(n)", -24, 24, 0, "dB")
        a("quadpress.solo\(n)", 0, 1, 0, "on"); a("quadpress.bypass\(n)", 0, 1, 0, "on")
    }
    a("bandpress.lowx", 40, 1000, 150, "Hz", log: true); a("bandpress.highx", 1000, 12_000, 3000, "Hz", log: true)
    a("bandpress.lowt", -40, 0, -22, "dB"); a("bandpress.midt", -40, 0, -22, "dB"); a("bandpress.hight", -40, 0, -26, "dB")
    a("bandpress.ratio", 1, 10, 3, ""); a("bandpress.release", 20, 1000, 150, "ms"); a("bandpress.output", -12, 12, 0, "dB")
    a("im.xlow", 40, 1000, 150, "Hz", log: true); a("im.xhigh", 1000, 12_000, 3000, "Hz", log: true)
    for (k, v) in [("low", 30.0), ("mid", 20), ("high", 0)] { a("im.\(k)Atk", -100, 100, v, "%"); a("im.\(k)Sus", -100, 100, 0, "%") }
    a("im.length", 50, 1000, 300, "ms", log: true); a("im.punch", 0, 100, 40, "%"); a("im.sat", 0, 100, 0, "%"); a("im.drive", 0, 24, 9, "dB")
    a("im.auto", 0, 1, 1, "on"); a("im.mix", 0, 100, 100, "%"); a("im.output", -24, 12, 0, "dB")
    a("satx.low", 0, 10, 4, ""); a("satx.mid", 0, 10, 5, ""); a("satx.high", 0, 10, 3, ""); a("satx.output", -18, 6, 0, "dB")
    a("satx.lowx", 60, 600, 150, "Hz", log: true); a("satx.highx", 1500, 12_000, 3000, "Hz", log: true)
    a("satx.mode", 0, 2, 0, "", names: ["TUBE", "TAPE", "TRANS"]); a("satx.link", 0, 1, 1, "on")
    a("scorch.x1", 40, 1000, 120, "Hz", log: true); a("scorch.x2", 200, 6000, 1000, "Hz", log: true); a("scorch.x3", 1000, 16_000, 5500, "Hz", log: true)
    for (n, d) in zip(1...4, [8.0, 6, 9, 5]) {
        a("scorch.drive\(n)", 0, 24, d, "dB"); a("scorch.type\(n)", 0, 3, 0, "", names: ["TUBE", "TAPE", "FOLD", "FUZZ"])
        a("scorch.level\(n)", -12, 12, 0, "dB"); a("scorch.solo\(n)", 0, 1, 0, "on")
    }
    a("scorch.mix", 0, 100, 100, "%"); a("scorch.output", -12, 12, 0, "dB")
    a("blast.x1", 40, 1000, 120, "Hz", log: true); a("blast.x2", 200, 6000, 1000, "Hz", log: true); a("blast.x3", 1000, 16_000, 5500, "Hz", log: true)
    for (n, w) in zip(1...4, [20.0, 90, 130, 160]) { a("blast.width\(n)", 0, 200, w, "%"); a("blast.gain\(n)", -12, 12, 0, "dB"); a("blast.solo\(n)", 0, 1, 0, "on") }
    a("blast.output", -12, 12, 0, "dB")
    // Drive faces.
    a("dist.drive", 0, 10, 6, ""); a("dist.tone", 0, 10, 5, ""); a("dist.lowcut", 20, 500, 60, "Hz", log: true)
    a("dist.highcut", 2000, 20_000, 12_000, "Hz", log: true); a("dist.bias", -1, 1, 0, ""); a("dist.output", -30, 6, -12, "dB")
    a("dist.mode", 0, 1, 1, "", names: ["SOFT", "HARD"]); a("dist.in", 0, 1, 1, "on")
    a("over.drive", 0, 10, 6, ""); a("over.tone", 0, 10, 5, ""); a("over.level", 0, 10, 6, ""); a("over.mix", 0, 100, 100, "%")
    a("over.circuit", 0, 1, 0, "", names: ["TUBE", "DIODE"])
    a("studiophase.drive", 0, 36, 14, "dB"); a("studiophase.warp", 0, 100, 45, "%"); a("studiophase.mix", 0, 100, 65, "%")
    a("studiophase.output", -24, 12, -6, "dB")
    a("dd.drive", 0, 10, 5, ""); a("dd.clip", 0, 10, 5, ""); a("dd.bits", 4, 16, 16, ""); a("dd.rate", 1000, 48_000, 48_000, "Hz", log: true)
    a("dd.tone", -12, 12, 0, "dB"); a("dd.output", -60, 0, -6, "dB"); a("dd.mode", 0, 1, 0, "", names: ["SOFT", "HARD"])
    a("crush.bits", 1, 16, 4, ""); a("crush.rate", 100, 44_000, 11_000, "Hz", log: true); a("crush.drive", 0, 10, 3, "")
    a("crush.mix", 0, 100, 100, "%"); a("crush.lowpass", 20, 20_000, 20_000, "Hz", log: true)
    a("crush.mode", 0, 1, 1, "", names: ["CLEAN", "DIRTY"]); a("crush.antialias", 0, 1, 1, "on")
    // FINISHER.
    for (n, thr) in zip(1...4, [-17.0, -20, -22, -27]) {
        a("finisher.dyn.on\(n)", 0, 1, 1, "on"); a("finisher.dyn.solo\(n)", 0, 1, 0, "on")
        a("finisher.dyn.cthr\(n)", -60, 0, thr, "dB"); a("finisher.dyn.cratio\(n)", 1, 10, 2.5, "", log: true)
        a("finisher.dyn.catt\(n)", 0.5, 200, 16, "ms", log: true); a("finisher.dyn.crel\(n)", 10, 2000, 140, "ms", log: true)
        a("finisher.dyn.cknee\(n)", 0, 12, 4.4, "dB"); a("finisher.dyn.lthr\(n)", -60, 0, thr + 8, "dB"); a("finisher.dyn.lratio\(n)", 1, 20, 6, "", log: true)
        a("finisher.dyn.latt\(n)", 0.1, 50, 5, "ms", log: true); a("finisher.dyn.lrel\(n)", 5, 1000, 80, "ms", log: true); a("finisher.dyn.lknee\(n)", 0, 12, 2.8, "dB")
        a("finisher.dyn.par\(n)", 0, 100, 100, "%"); a("finisher.dyn.gain\(n)", -12, 12, 0, "dB")
        a("finisher.exc.on\(n)", 0, 1, 1, "on"); a("finisher.exc.solo\(n)", 0, 1, 0, "on"); a("finisher.exc.amount\(n)", 0, 10, [2.0, 3, 4, 3][n - 1], "")
        a("finisher.exc.mix\(n)", 0, 100, 50, "%"); a("finisher.exc.type\(n)", 0, 3, 0, "", names: ["TAPE", "TUBE", "TRIODE", "HARD"])
        a("finisher.img.on\(n)", 0, 1, 1, "on"); a("finisher.img.solo\(n)", 0, 1, 0, "on"); a("finisher.img.width\(n)", 0, 200, [40.0, 100, 120, 150][n - 1], "%")
    }
    for (sec, xs) in [("dyn", [120.0, 1000, 5500]), ("exc", [100.0, 550, 6000]), ("img", [150.0, 800, 5000])] {
        a("finisher.\(sec).x1", 40, 1000, xs[0], "Hz", log: true); a("finisher.\(sec).x2", 200, 6000, xs[1], "Hz", log: true)
        a("finisher.\(sec).x3", 1000, 16_000, xs[2], "Hz", log: true)
    }
    a("finisher.dyn.on", 0, 1, 1, "on"); a("finisher.dyn.adaptive", 0, 1, 1, "on"); a("finisher.dyn.auto", 0, 1, 0, "on")
    a("finisher.dyn.detect", 0, 2, 1, "", names: ["PEAK", "ENV", "RMS"]); a("finisher.dyn.mode", 0, 1, 0, "", names: ["STEREO", "MID / SIDE"])
    a("finisher.exc.on", 0, 1, 1, "on"); a("finisher.exc.mode", 0, 2, 0, "", names: ["STEREO", "MID ONLY", "SIDE ONLY"])
    a("finisher.img.on", 0, 1, 1, "on"); a("finisher.img.link", 0, 1, 0, "on"); a("finisher.img.st.on", 0, 1, 0, "on")
    a("finisher.img.st.delay", 0, 20, 5, "ms"); a("finisher.img.st.mode", 0, 1, 0, "", names: ["I", "II"])
    a("finisher.max.on", 0, 1, 1, "on"); a("finisher.max.mode", 0, 3, 0, "", names: ["CLEAN", "PUNCH", "SMOOTH", "LOUD"])
    a("finisher.gain", 0, 24, 6, "dB"); a("finisher.ceiling", -6, 0, -1, "dB"); a("finisher.max.char", 0, 10, 3, ""); a("finisher.max.transient", 0, 100, 0, "%")
    a("finisher.max.ind.transient", 0, 100, 0, "%"); a("finisher.max.ind.sustain", 0, 100, 0, "%"); a("finisher.lufs", -24, -5, -14, "")
    a("finisher.input", -24, 24, 0, "dB"); a("finisher.output", -24, 0, 0, "dB"); a("finisher.max.tp", 0, 1, 1, "on"); a("finisher.lock", 0, 1, 0, "on")
    a("finisher.max.ind.link", 0, 1, 1, "on"); a("finisher.gainmatch", 0, 1, 0, "on"); a("finisher.on", 0, 1, 1, "on")
    for i in 1...6 { a("finisher.eq\(i)", -9, 9, [1.5, 0.5, -1, 1, 0.5, 2][i - 1], "dB") }
    a("finisher.eqamount", 0, 150, 100, "%"); a("finisher.glue", 0, 100, 30, "%"); a("finisher.width", 0, 200, 100, "%")
    a("finisher.character", 0, 3, 0, "", names: ["CLEAN", "WARM", "PUNCH", "OPEN"]); a("finisher.assist.on", 0, 1, 1, "on")
    // STEREO SPREAD.
    a("im.width", 0, 200, 125, "%"); a("im.balance", -100, 100, 0, ""); a("im.bassmono", 0, 1, 0, "", names: ["OFF", "ON"])
    a("im.bassfreq", 20, 250, 120, "Hz", log: true); a("im.delay", 0, 10, 0, "ms"); a("im.output", -12, 12, 0, "dB")
    a("im.monocheck", 0, 1, 0, "on"); a("im.phase", 0, 1, 0, "on")
    a("finisher.analyze", 0, 1, 0, "on"); a("finisher.target", 0, 4, 1, "", names: ["-16 LUFS", "-14 LUFS", "-11 LUFS", "-9 LUFS", "REFERENCE"])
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
    var out: [String: Any] = ["w": Double(size.width), "h": Double(size.height), "layers": layers, "texts": texts]
    if let r = s.scope { out["scope"] = rect(r) }
    return out
}

var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("  FAIL " + what) } }

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp"
// The mock-ups' face is 926 × 623 points with the HUD open, 926 × 494 idle.
let open = CGSize(width: 926, height: 623), idle = CGSize(width: 926, height: 494)
/// Drives one face: idle, a point picked, More / Less, a control dragged, ✕.
func exercise(_ name: String, _ d: FaceDesign, _ p: TestParams, target: (NativeFaceEngine.Layout) -> CGPoint, allowsNoPoint: Bool) {
    let e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    // Idle: no strip, the display down to the face's foot.
    var s = e.scene(idle, p)
    try! JSONSerialization.data(withJSONObject: json(s, idle)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-idle.json"))
    check(e.layout(idle).strip.height == 0, name + ": idle has no strip")
    _ = e.scene(open, p)
    let pt = target(e.layout(open))
    _ = e.scene(open, p); _ = e.press(pt, size: open, p: p, time: 0)
    _ = e.release(pt, size: open, p: p)
    e.step(1)
    check(e.hudIndex != nil || allowsNoPoint, name + ": a point opens its HUD")
    if e.hudIndex == nil { e.pick(0, node: 1); e.step(1) }
    s = e.scene(open, p)
    check(e.layout(open).strip.height > 100, name + ": the strip shows under the display")
    try! JSONSerialization.data(withJSONObject: json(s, open)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-open.json"))
    let hud = d.hud(e.hudIndex ?? 0, p)
    for id in (hud.controls + hud.more).map(\.id) + [hud.power, hud.chip, hud.listen].compactMap({ $0 }) {
        check(p.has(id), name + ": \(id) is one of the plug-in's parameters")
    }
    // More widens the same HUD, never taller.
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
        check(after.maxX <= open.width - 11.9, name + ": More stays inside the face (\(after.maxX))")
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
    let saved = p.p[first.id]
    if case .set(let id, let v)? = ev.first { p.set(id, v) }
    ev = e.release(to, size: open, p: p)
    check(ev.contains(.end(first.id)) && p.norm(first.id) > before + 0.05, name + ": dragging \(first.label) raises it")
    p.p[first.id] = saved
    // ✕ closes the HUD and the strip goes away.
    let close = CGPoint(x: card.maxX - 16, y: card.minY + 14)
    _ = e.scene(open, p); _ = e.press(close, size: open, p: p, time: 9)
    _ = e.release(close, size: open, p: p)
    e.step(1)
    check(e.hudIndex == nil && e.layout(open).strip.height == 0, name + ": ✕ closes the HUD")
}

for name in DynamicsFaces.names {
    guard let d = DynamicsFaces.make(name) as? DynamicsFace else { check(false, name + " has no face"); continue }
    let p = params(name)
    let h = FaceHistory()
    feed(h, face: name)
    d.history = h
    // The point nearest the mock-up's picked point: 66 % across.
    exercise(name, d, p, target: { L in CGPoint(x: L.graph.minX + L.graph.width * 0.66, y: L.graph.midY) }, allowsNoPoint: d.dips > 0)
}

// The spectrum faces: the plug-ins' maths stood in for by the same formulas (TRUEPHASE's bands
// as second-order sections, RESONANCE's scale on E minor), a test mix on the analyzer and test
// numbers in the plug-ins' meters.
func biquadDB(_ kind: Int, _ f: Double, _ q: Double, _ g: Double, _ hz: Double) -> Double {
    let rate = 48_000.0, w0 = 2 * Double.pi * f / rate, cw = cos(w0), sw = sin(w0), alpha = sw / (2 * q), A = pow(10, g / 40)
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
    switch kind {
    case 0: b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = b0; a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
    case 7: b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = b0; a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
    case 1, 6:
        let s = 2 * sqrt(A) * alpha, sg: Double = kind == 1 ? -1 : 1
        b0 = A * ((A + 1) + sg * (A - 1) * cw + s); b1 = -2 * sg * A * ((A - 1) + sg * (A + 1) * cw); b2 = A * ((A + 1) + sg * (A - 1) * cw - s)
        a0 = (A + 1) - sg * (A - 1) * cw + s; a1 = 2 * sg * ((A - 1) - sg * (A + 1) * cw); a2 = (A + 1) - sg * (A - 1) * cw - s
    default: b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A; a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
    }
    let w = 2 * Double.pi * hz / rate
    func mag(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
        let re = c0 + c1 * cos(w) + c2 * cos(2 * w), im = -c1 * sin(w) - c2 * sin(2 * w)
        return re * re + im * im
    }
    return 10 * log10(mag(b0, b1, b2) / mag(a0, a1, a2))
}
func testBand(_ b: Int, _ f: Double, _ g: Double, _ q: Double, _ hz: Double) -> Double {
    if b == 0 || b == 7 {
        let sections = Double(max(1, Int(g)))
        return sections * biquadDB(b, f, q, 0, hz)
    }
    return biquadDB(b, f, q, g, hz)
}
func testResonators(_ p: FaceParams) -> [Double] {
    let minor = [0, 2, 3, 5, 7, 8, 10]
    let base: Double = 12 * (p.value("rs.octave") + 2) + p.value("rs.root")
    var out: [Double] = []
    for k in 0..<Int(p.value("rs.voices")) {
        let note: Double = base + Double(minor[k % 7] + 12 * (k / 7))
        out.append(440 * pow(2, (note - 69) / 12))
    }
    return out
}
func testTilt(_ tilt: Double, _ hz: Double) -> Double {
    let d: Double = tilt / 100 * 2.4 * log2(hz / 1000)
    return min(max(d, -12), 12)
}
let maths = SpectrumMaths(eqBand: testBand, resonators: testResonators, formantTilt: testTilt)

/// A test mix: a bass and a chord's harmonics, a hat's noise, two seconds at 48 kHz.
func feedSpectrum(_ f: FaceFeed) {
    let rate = 48_000.0, n = 96_000
    f.spectrum.setRate(rate); f.history.setRate(rate)
    var seed: UInt32 = 3
    func noise() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) * 2 - 1 }
    var buf = [Float](repeating: 0, count: 2 * n)
    var lp: Float = 0
    for i in 0..<n {
        let t = Double(i) / rate
        var x = 0.0
        for (root, amp) in [(55.0, 0.35), (220.0, 0.12), (277.2, 0.1), (329.6, 0.1)] {
            for h in 1...24 { x += amp / Double(h) * sin(2 * Double.pi * root * Double(h) * t + Double(h)) }
        }
        let w = noise()
        lp += 0.3 * (w - lp)
        let y = Float(x * 0.5) + 0.006 * (w - lp) + 0.05 * lp
        buf[2 * i] = y; buf[2 * i + 1] = y
    }
    buf.withUnsafeBufferPointer { b in
        var i = 0
        while i < n {
            let c = min(800, n - i)
            f.spectrum.push(b.baseAddress! + 2 * i, count: c)
            f.history.push(input: b.baseAddress! + 2 * i, inputPairs: c, output: b.baseAddress! + 2 * i, outputPairs: c)
            i += c
        }
    }
    // Meters as the plug-ins write them.
    var m = [Float](repeating: 0, count: 64)
    for b in 0..<56 { m[b] = 0 }
    for (b, d) in [(10, 7.0), (18, 6.0), (25, 9.0), (33, 6.5), (40, 5.5), (48, 5.0)] as [(Int, Float)] {
        for j in -2...2 where b + j >= 0 && b + j < 56 { m[b + j] = max(m[b + j], d * (1 - Float(abs(j)) / 3)) }
    }
    f.meters = m
    f.reduction = 6
    f.curve = (0..<120).map { b in 6 * sin(Double(b) / 9) * cos(Double(b) / 23) }
}

/// The meters each reducer writes (DEFUSE: cuts ≥ 0 per 56 bands; SPECTRAL PRESS from 20 and
/// HUSH from 40: changes ≤ 0 per 20 bands; HUSH's learned noise from 20; SHRAPNEL's band levels
/// from 2).
func meters(_ name: String, _ cut: [Float]) -> [Float] {
    var m = [Float](repeating: 0, count: 64)
    switch name {
    case "DEFUSE": for b in 0..<56 { m[b] = cut[b] }
    case "SPECTRAL PRESS", "HUSH":
        let first = name == "HUSH" ? 40 : 20
        for b in 0..<20 { m[first + b] = -cut[min(55, Int(Double(b) * 2.8 + 6))] }
        if name == "HUSH" { for b in 0..<20 { m[20 + b] = -70 + Float(b % 3) * 2 - Float(b) * 0.6 } }
    case "SHRAPNEL": for b in 0..<56 { m[2 + b] = -60 + Float(b % 7) * 6 }
    default: break
    }
    return m
}

let picks = ["TRUEPHASE EQ": 3, "MIRROR EQ": 1, "DEFUSE": 2, "SPECTRAL PRESS": 2, "HUSH": 2, "FORMANT": 1, "RESONANCE": 4]
for name in SpectrumFaces.names {
    guard let d = SpectrumFaces.make(name, maths: maths) as? SpectrumFace else { check(false, name + " has no face"); continue }
    let p = params(name)
    let f = FaceFeed()
    feedSpectrum(f)
    f.meters = meters(name, f.meters)
    d.feed = f
    exercise(name, d, p, target: { L in
        var scratch = FaceScene()
        let nodes = d.draw(&scratch, graph: L.graph, k: L.k, p: p, picked: nil)
        return nodes[min(picks[name] ?? 0, nodes.count - 1)].at
    }, allowsNoPoint: false)
}
// The band faces: QUADPRESS gain reduction, IMPACT gain and SCORCH harmonics in the meters.
for name in BandFaces.names {
    guard let d = BandFaces.make(name) as? BandFace else { check(false, name + " has no face"); continue }
    let p = params(name)
    let f = FaceFeed()
    feedSpectrum(f)
    var m = [Float](repeating: 0, count: 64)
    switch name {
    case "QUADPRESS": m[0] = -4; m[1] = -6; m[2] = -3; m[3] = -5
    case "IMPACT": m[0] = 3; m[1] = 2; m[2] = 0
    case "SCORCH": m[0] = 60; m[1] = 45; m[2] = 70; m[3] = 40
    default: break
    }
    d.feed = f
    // A few columns of readings so the trails move.
    var scratch = FaceScene()
    for i in 0..<BandFace.trailLength {
        var mm = m
        for b in 0..<4 { mm[b] = m[b] * Float(0.5 + 0.5 * sin(Double(i) * 0.4 + Double(b))) }
        f.meters = mm
        f.history.push(input: [Float](repeating: 0.1, count: 2 * 600), inputPairs: 600, output: [Float](repeating: 0.1, count: 2 * 600), outputPairs: 600)
        _ = d.draw(&scratch, graph: CGRect(x: 17, y: 80, width: 892, height: 300), k: 1, p: p, picked: nil)
    }
    exercise(name, d, p, target: { L in
        var sc = FaceScene()
        let nodes = d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)
        return nodes[1].at
    }, allowsNoPoint: false)
}

// The drive faces, on stand-in shapers (the app hands in the plug-ins' own).
func testTransfer(_ face: String, _ p: FaceParams, _ x: Float) -> Float {
    let g = Float(1 + p.value(face == "DISTORTION" ? "dist.drive" : "over.drive") * 1.2)
    return tanhf(x * g) / tanhf(g)
}
func testProcess(_ face: String, _ p: FaceParams, _ wave: [Float], _ rate: Double) -> [Float] {
    switch face {
    case "PHASE DISTORTION":
        let k = Float(p.value("studiophase.warp") / 100 * 1.5)
        return wave.map { x in let t = asinf(max(-0.9999, min(0.9999, x))); return sinf(t + k * sinf(2 * t)) }
    case "DISTORTION PLUS", "BITCRUSHER":
        let bits = Float(p.value(face == "BITCRUSHER" ? "crush.bits" : "dd.bits"))
        let rateHz = p.value(face == "BITCRUSHER" ? "crush.rate" : "dd.rate")
        let q = powf(2, bits - 1)
        var phase = 0.0, hold: Float = 0
        return wave.map { x in
            phase += rateHz / rate
            if phase >= 1 { phase -= floor(phase); hold = (max(-0.95, min(0.95, x * 1.3)) * q).rounded() / q }
            return hold
        }
    default:
        return wave
    }
}
let driveMaths = DriveMaths(transfer: testTransfer, process: testProcess)
for name in DriveFaces.names {
    guard let d = DriveFaces.make(name, maths: driveMaths) else { check(false, name + " has no face"); continue }
    let p = params(name)
    exercise(name, d, p, target: { L in
        var sc = FaceScene()
        let nodes = d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)
        return nodes[min(1, nodes.count - 1)].at
    }, allowsNoPoint: false)
    // A drag on a point moves its setting.
    var sc = FaceScene()
    let nodes = d.draw(&sc, graph: CGRect(x: 17, y: 80, width: 892, height: 380), k: 1, p: p, picked: nil)
    check(nodes.count >= 2 && nodes.allSatisfy { $0.dragY != nil && p.has($0.dragY!) }, name + ": every point drags a setting it has")
}

// FINISHER: every section from the title row.
for (i, tab) in ["Dynamics", "Exciter", "Imager", "Maximizer", "Assist"].enumerated() {
    let d = FinisherFace()
    let p = params("FINISHER")
    let f = FaceFeed()
    feedSpectrum(f)
    var m = [Float](repeating: 0, count: 64)
    m[0] = -12.8; m[1] = -0.8
    for b in 0..<4 { m[18 + b] = [-3, -5, -2, -4][b]; m[30 + b] = [30, 45, 60, 40][b] }
    f.meters = m
    d.feed = f
    d.selectTab(i)
    check(d.tab == i, "FINISHER: \(tab) is picked from the title row")
    exercise("FINISHER-" + tab, d, p, target: { L in
        var sc = FaceScene()
        let nodes = d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)
        return nodes[min(1, nodes.count - 1)].at
    }, allowsNoPoint: false)
}
// The live vectorscope: FINISHER's Imager and STEREO SPREAD lay it out, inside the display, with
// room for its picture; no other section or face does.
func scopeRect(_ d: FaceDesign, _ size: CGSize) -> CGRect? {
    let e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    let L = e.layout(size)
    return e.scene(size, params(d.name)).scope.map { r in
        check(L.display.contains(r), d.name + ": the scope stays inside the display (\(r) in \(L.display))")
        return r
    }
}
for i in 0..<5 {
    let d = FinisherFace()
    d.selectTab(i)
    let r = scopeRect(d, idle)
    if i == 2 {
        check((r?.width ?? 0) > 400 && (r?.height ?? 0) > 120, "FINISHER: Imager shows the vectorscope (\(String(describing: r)))")
    } else {
        check(r == nil, "FINISHER: only the Imager shows the vectorscope (section \(i))")
    }
}
for n in DynamicsFaces.names { check(scopeRect(DynamicsFaces.make(n)!, idle) == nil, n + ": no vectorscope") }

// STEREO SPREAD: the scope over its WIDTH and BALANCE tracks; the tracks' points drag them sideways.
do {
    let d = StereoSpreadFace(), p = params("STEREO SPREAD")
    let r = scopeRect(d, idle)
    check((r?.width ?? 0) > 600 && (r?.height ?? 0) > 250, "STEREO SPREAD: the vectorscope fills the display (\(String(describing: r)))")
    exercise("STEREO-SPREAD", d, p, target: { L in
        var sc = FaceScene()
        return d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)[0].at
    }, allowsNoPoint: false)
    let e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    _ = e.scene(idle, p)
    var sc = FaceScene()
    let L = e.layout(idle)
    let nodes = d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)
    check(nodes.count == 2 && nodes.allSatisfy { !(r ?? .zero).contains($0.at) }, "STEREO SPREAD: the two points sit under the scope")
    for (i, id) in [(0, "im.width"), (1, "im.balance")] {
        let before = p.norm(id)
        var ev = e.press(nodes[i].at, size: idle, p: p, time: Double(20 + i))
        check(ev.contains(.begin(id)), "STEREO SPREAD: pressing the \(id) point begins an edit")
        ev = e.move(CGPoint(x: nodes[i].at.x + 40, y: nodes[i].at.y), size: idle, p: p)
        if case .set(let got, let v)? = ev.first { check(got == id && v > before, "STEREO SPREAD: dragging right raises \(id)") } else { check(false, "STEREO SPREAD: \(id) drag sets nothing") }
        ev = e.release(CGPoint(x: nodes[i].at.x + 40, y: nodes[i].at.y), size: idle, p: p)
        check(ev.contains(.end(id)), "STEREO SPREAD: \(id) edit ends")
    }
}

// A touch taken away mid-press (the top bar moving the window) ends the edit and fires no key.
do {
    let d = FinisherFace(), p = params("FINISHER"), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    _ = e.scene(idle, p)
    let undo = CGPoint(x: 19, y: 15)
    _ = e.press(undo, size: idle, p: p, time: 0)
    check(e.cancel().isEmpty, "a cancelled press on undo ends without undoing")
    check(e.release(undo, size: idle, p: p).isEmpty, "nothing is left to release after a cancel")
}

// A tap on a tab switches the section and closes the HUD.
do {
    let d = FinisherFace(), p = params("FINISHER"), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    e.pick(1, node: 1); e.step(1)
    _ = e.scene(open, p)
    let tabPoint = CGPoint(x: 17 + FaceMetrics.width("Dynamics", 14, bold: true) + 26 + 20, y: 31 + 24)
    _ = e.press(tabPoint, size: open, p: p, time: 0); _ = e.release(tabPoint, size: open, p: p)
    check(d.tab == 1 && e.hudIndex == nil, "FINISHER: tapping Exciter shows it and closes the HUD (tab \(d.tab))")
}

// On the iPad the window's bring-to-front tap takes the touch as the finger lifts, so the face
// sees it cancelled, not ended: a tap that UIKit takes away still switches tabs and presses HUD
// keys, with a fingertip's wobble; only a window move by the top bar keeps every key still.
do {
    let d = FinisherFace(), p = params("FINISHER"), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    _ = e.scene(idle, p)
    let L = e.layout(idle), k = L.k
    var x = 17 * k
    var centres: [CGPoint] = []
    for name in d.tabs {
        let w = FaceMetrics.width(name, 14 * k, bold: true)
        centres.append(CGPoint(x: x + w / 2, y: L.display.minY + 24 * k))
        x += w + 26 * k
    }
    for (i, c) in centres.enumerated().reversed() {
        _ = e.scene(idle, p)
        _ = e.press(c, size: idle, p: p, time: Double(40 + i))
        _ = e.move(CGPoint(x: c.x + 5, y: c.y + 4), size: idle, p: p)
        _ = e.taken(CGPoint(x: c.x + 5, y: c.y + 4), size: idle, p: p, windowMoving: false)
        check(d.tab == i, "FINISHER: a taken tap on \(d.tabs[i]) shows it (tab \(d.tab))")
    }
    _ = e.scene(idle, p)
    _ = e.press(centres[3], size: idle, p: p, time: 60)
    _ = e.taken(centres[3], size: idle, p: p, windowMoving: true)
    check(d.tab == 0, "FINISHER: a tab under a window move doesn't switch")
}
// Every switch in every FINISHER HUD flips its setting when tapped (touch taken as it lifts), and
// each section's HUDs hold that section's own switch.
for tab in 0..<5 {
    let d = FinisherFace(), p = params("FINISHER"), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    d.selectTab(tab)
    let huds = tab == 0 ? Array(0..<8) : tab < 3 ? Array(0..<4) : tab == 3 ? [0] : Array(0..<6)
    for local in huds {
        let index = tab * FinisherFace.stride + local
        let hud = d.hud(index, p)
        check(hud.power == FinisherFace.sectionSwitch[tab] || hud.foot.contains(.toggle(FinisherFace.sectionSwitch[tab], d.tabs[tab])),
              "FINISHER \(d.tabs[tab]) HUD \(local): holds the section's switch")
        e.pick(index, node: nil); e.step(1)
        _ = e.scene(open, p)
        let L = e.layout(open), k = L.k
        let c = e.hudFrame(L, hud).card
        let n = hud.foot.count
        let span = e.hudFrame(L, hud).baseWidth - 2 * NativeFaceEngine.pad * k, gap = 6 * k
        let w = (span - gap * CGFloat(max(n - 1, 0))) / CGFloat(max(n, 1))
        for (i, f) in hud.foot.enumerated() {
            guard case .toggle(let id, _) = f, p.has(id) else { continue }
            let at = CGPoint(x: c.minX + NativeFaceEngine.pad * k + CGFloat(i) * (w + gap) + w / 2, y: c.minY + (NativeFaceEngine.hudHeight - 6 + 11) * k)
            let was = p.on(id)
            _ = e.press(at, size: open, p: p, time: Double(100 + tab * 20 + local * 3 + i) * 10)
            let ev = e.taken(at, size: open, p: p, windowMoving: false)
            check(ev.contains(.setValue(id, was ? 0 : 1)), "FINISHER \(d.tabs[tab]) HUD \(local): \(id) switch flips (\(ev))")
        }
    }
}
// A section that is off: its points dim and its readout says Off.
do {
    let d = FinisherFace(), p = params("FINISHER")
    d.selectTab(1)
    p.p["finisher.exc.on"]!.v = 0
    var sc = FaceScene()
    let nodes = d.draw(&sc, graph: CGRect(x: 17, y: 100, width: 892, height: 300), k: 1, p: p, picked: nil)
    check(!nodes.isEmpty && nodes.allSatisfy(\.dim), "FINISHER: Exciter off dims its points")
    check(d.titles(p).1 == "Exciter\tOff", "FINISHER: Exciter off says so (\(d.titles(p).1))")
    p.p["finisher.exc.on"]!.v = 1
    p.p["finisher.exc.on2"]!.v = 0
    let again = d.draw(&sc, graph: CGRect(x: 17, y: 100, width: 892, height: 300), k: 1, p: p, picked: nil)
    check(again.enumerated().allSatisfy { $0.element.dim == ($0.offset == 1) }, "FINISHER: only the band that is off is dim")
}

print(bad == 0 ? "native faces: passed" : "native faces: \(bad) failed")
exit(bad == 0 ? 0 : 1)
