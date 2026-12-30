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
    // Delays, as the mock-ups show them.
    a("echo.time", 1, 2000, 375, "ms"); a("echo.sync", 0, 3, 0, "", names: ["FREE", "1/32", "1/16", "1/8"])
    a("echo.feedback", 0, 95, 62, "%"); a("echo.tone", 500, 20_000, 6000, "Hz", log: true); a("echo.pingpong", 0, 1, 0, "on")
    a("echo.mix", 0, 100, 40, "%")
    a("dd.timel", 20, 5000, 375, "ms"); a("dd.timer", 20, 5000, 500, "ms"); a("dd.feedback", 0, 10, 5, ""); a("dd.width", 0, 100, 50, "%")
    a("dd.lowcut", 20, 640, 80, "Hz", log: true); a("dd.highcut", 1000, 20_000, 9000, "Hz", log: true); a("dd.sync", 0, 1, 0, "on")
    a("dd.link", 0, 1, 0, "on"); a("dd.tap", 0, 1, 0, "on")
    if face == "STEREO DELAY" { a("dd.output", -60, 12, 0, "dB") }
    a("offset.left", 0, 9600, 0, ""); a("offset.right", 0, 9600, 240, ""); a("offset.link", 0, 1, 0, "on"); a("offset.flipL", 0, 1, 0, "on")
    a("offset.flipR", 0, 1, 0, "on"); a("offset.swap", 0, 1, 0, "on"); a("offset.output", -24, 12, 0, "dB")
    let taps = face == "TAPGRID" ? 14.0 : 9
    a("tapgrid.taps", 1, 26, taps, ""); a("tapgrid.sync", 0, 1, 1, "on")
    a("tapgrid.grid", 0, 8, 5, "", names: ["1/64", "1/32", "1/16T", "1/16", "1/8T", "1/8", "1/4T", "1/4", "1/2"])
    a("tapgrid.feedback", 0, 95, 30, "%"); a("tapgrid.fbtap", 1, 26, 4, ""); a("tapgrid.mix", 0, 100, 35, "%")
    a("tapgrid.lowcut", 20, 2000, 80, "Hz", log: true); a("tapgrid.highcut", 1000, 20_000, 12_000, "Hz", log: true); a("tapgrid.selected", 1, 26, 1, "")
    let pans = [0.62, -0.18, -0.53, 0.47, 0.25, -0.73, 0.1, 0.56, -0.43, -0.33, 0.6, -0.02, -0.6, 0.36]
    for n in 1...26 {
        a("tapgrid.time\(n)", 1, 4000, Double(n) * 250, "ms", log: true)
        a("tapgrid.level\(n)", -60, 6, n <= 9 ? [-3.0, -6, -8, -10, -10, -12, -14, -16, -16][n - 1] : -12, "dB")
        a("tapgrid.pan\(n)", -1, 1, n <= pans.count ? pans[n - 1] : 0, "")
        a("tapgrid.cutoff\(n)", 200, 20_000, 12_000, "Hz", log: true); a("tapgrid.pitch\(n)", -12, 12, 0, "st"); a("tapgrid.mute\(n)", 0, 1, 0, "on")
    }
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
        let beforeTargets = e.accessTargets(open, p, texts: s.texts)
        let k = e.layout(open).k
        let moreHit = CGPoint(x: before.maxX - (87 - 15) * k, y: before.minY + 14 * k)
        _ = e.scene(open, p); _ = e.press(moreHit, size: open, p: p, time: 1)
        _ = e.release(moreHit, size: open, p: p)
        e.step(1)
        let after = e.hudFrame(e.layout(open), hud).card
        check(e.moreOpen, name + ": More opens")
        check(after.width > before.width + 50 && abs(after.height - before.height) < 0.01 && abs(after.minX - before.minX) < 0.01,
              name + ": More widens to the right at the same height (\(before) → \(after))")
        check(after.minX >= 0 && after.maxX <= open.width, name + ": More stays inside the face (\(after.maxX))")
        s = e.scene(open, p)
        let expandedTargets = e.accessTargets(open, p, texts: s.texts)
        for ctl in hud.controls {
            let key = "parameter:" + ctl.id
            check(beforeTargets.first(where: { $0.key == key })?.rect == expandedTargets.first(where: { $0.key == key })?.rect,
                  name + ": original \(ctl.id) hit target remains stationary")
        }
        for ctl in hud.more where p.has(ctl.id) {
            check(expandedTargets.contains { $0.key == "parameter:" + ctl.id && $0.rect.minX >= before.maxX - 0.01 && $0.rect.maxX <= after.maxX + 0.01 },
                  name + ": More control \(ctl.id) fits on right")
        }
        try! JSONSerialization.data(withJSONObject: json(s, open)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-more.json"))
        _ = e.scene(open, p); _ = e.press(moreHit, size: open, p: p, time: 2)
        _ = e.release(moreHit, size: open, p: p)
        e.step(1)
        check(!e.moreOpen, name + ": Less closes it")
    }
    // Accessibility uses the actual drawn HUD and drag value path, never an unrelated control.
    _ = e.scene(open, p)
    let visible = e.accessTargets(open, p, texts: s.texts)
    let ids = Set(visible.map(\.key))
    check(ids.count == visible.count && visible.allSatisfy {
        CGRect(origin: .zero, size: open).contains($0.rect)
    }, name + ": unique on-screen accessibility elements")
    if let ctl = hud.controls.first(where: { p.has($0.id) && !p.isSwitch($0.id) }),
       let target = visible.first(where: { $0.key == "parameter:" + ctl.id }) {
        let t = min(max(p.norm(ctl.id) + 0.02, 0), 1)
        check(target.adjustable && target.value == p.text(ctl.id)
            && e.accessAdjust(ctl.id, by: 1, p: p) == [.begin(ctl.id), .set(ctl.id, t), .end(ctl.id)],
            name + ": accessible adjustment uses one real undoable parameter edit")
    } else if hud.controls.contains(where: { p.has($0.id) && !p.isSwitch($0.id) }) {
        check(false, name + ": visible continuous parameter has no accessibility element")
    }
    // A ring or slider drag moves its parameter, one begin and one end.
    let card = e.hudFrame(e.layout(open), hud).card
    let first = hud.controls[0]
    let k = e.layout(open).k
    let start = CGPoint(x: card.minX + (16.5 + 44) * k, y: card.minY + 75 * k)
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
    let close = CGPoint(x: card.maxX - 16 * k, y: card.minY + 14 * k)
    _ = e.scene(open, p); _ = e.press(close, size: open, p: p, time: 9)
    _ = e.release(close, size: open, p: p)
    e.step(1)
    check(e.hudIndex == nil && e.layout(open).strip.height == 0, name + ": ✕ closes the HUD")
}

/// A deliberately moving graph point proves the shared latch itself. Even if a new
/// face accidentally uses a live reading for a node, its already selected card is stable.
final class MovingHUDProbe: FaceDesign {
    let name = "HUD ANCHOR PROBE"
    let accent = FaceTone.ink
    let suite: Bool
    var live = CGPoint(x: 0.24, y: 0.70)
    init(suite: Bool) { self.suite = suite }
    func titles(_ p: FaceParams) -> (String, String) { ("Meter", "") }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Anchor parameter", controls: [FaceCtl("probe.position", "Position", .ring)])
    }
    func draw(_ s: inout FaceScene, graph: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        [FaceNode(at: CGPoint(x: graph.minX + graph.width * live.x, y: graph.minY + graph.height * live.y),
                  hud: 0, dragX: "probe.position")]
    }
}

func steadyHUD(_ e: NativeFaceEngine, _ p: TestParams, _ size: CGSize) -> CGRect {
    e.step(1)
    _ = e.scene(size, p)
    // A side switch is read during scene; settle the intentional slide before measuring.
    e.step(1)
    _ = e.scene(size, p)
    let h = e.design.hud(e.hudIndex ?? e.lastHUD, p)
    return e.design.suite ? e.suiteCard(e.layout(size), h).card : e.hudFrame(e.layout(size), h).card
}

for isSuite in [false, true] {
    let d = MovingHUDProbe(suite: isSuite), e = NativeFaceEngine(design: d), p = TestParams()
    p.p["probe.position"] = .init(lo: 0, hi: 1, v: 0.24, unit: "")
    let size = isSuite ? NativeFaceEngine.suiteSize : open
    _ = e.scene(size, p)
    e.pick(0, node: 0)
    let before = steadyHUD(e, p, size)
    // The real scene paints one neutral tinted backing; accessibility preferences
    // may replace only its alpha, not any controls, labels, or card position.
    let translucent = e.scene(size, p)
    let smoke = translucent.shapes.layers.enumerated().filter { $0.element.paint == HUDSmoke.fill(solid: false) }
    check(smoke.count == 1, "HUD Smoke: one neutral translucent backing, suite=\(isSuite)")
    e.solidHUDGlass = true
    let solid = e.scene(size, p)
    check(solid.texts == translucent.texts && solid.cover == translucent.cover &&
          solid.shapes.layers.count == translucent.shapes.layers.count,
          "HUD Smoke: accessibility does not move or hide labels, suite=\(isSuite)")
    if let index = smoke.first?.offset, solid.shapes.layers.indices.contains(index) {
        check(solid.shapes.layers[index].paint == HUDSmoke.dark,
              "HUD Smoke: accessibility removes translucency, suite=\(isSuite)")
        check(zip(solid.shapes.layers, translucent.shapes.layers).enumerated().allSatisfy {
            $0.offset == index || $0.element.0.paint == $0.element.1.paint
        }, "HUD Smoke: no other face color changes, suite=\(isSuite)")
    }
    check(steadyHUD(e, p, size) == before, "HUD Smoke: card unchanged with solid glass")
    e.solidHUDGlass = false
    let anchor = e.hudAnchor(e.layout(size))
    for i in 0..<20 {
        d.live = CGPoint(x: i % 2 == 0 ? 0.95 : 0.08, y: i % 2 == 0 ? 0.17 : 0.94)
        let after = steadyHUD(e, p, size)
        check(after == before && e.hudAnchor(e.layout(size)) == anchor,
              "HUD: entire card and anchor invariant under moving signal, suite=\(isSuite)")
    }
    // Real parameter position edits refresh the selected logical node's anchor.
    d.live = CGPoint(x: 0.70, y: 0.48)
    e.userMovedNode(parameters: ["probe.position"])
    _ = steadyHUD(e, p, size)
    check(e.hudAnchor(e.layout(size)) != anchor &&
          abs(e.hudAnchor(e.layout(size)).x - e.nodes[0].at.x) < 0.001,
          "HUD: user edit reattaches to its actual node, suite=\(isSuite)")
    let resized = CGSize(width: 667, height: 375)
    _ = steadyHUD(e, p, resized)
    let g = e.layout(resized).graph
    check(abs((e.hudAnchor(e.layout(resized)).x - g.minX) / g.width - 0.70) < 0.001,
          "HUD: logical anchor follows window resize, suite=\(isSuite)")
}

/// Check both the real card and its control points, before/after a signal-only update.
func verifySignalHUD(_ name: String, _ d: FaceDesign, _ p: TestParams, _ size: CGSize = open,
                     change: () -> Void) {
    let e = NativeFaceEngine(design: d)
    _ = e.scene(size, p)
    guard let node = e.nodes.first else { return }
    e.pick(node.hud, node: 0)
    let initial = steadyHUD(e, p, size)
    let marks = e.nodes.map(\.at), title = d.hud(node.hud, p).title
    change()
    let after = steadyHUD(e, p, size)
    check(after == initial && e.nodes.map(\.at) == marks && d.hud(node.hud, p).title == title,
          name + ": detector/waveform changes leave entire card and logical controls fixed")
}

for name in DynamicsFaces.names {
    guard let d = DynamicsFaces.make(name) as? DynamicsFace else { check(false, name + " has no face"); continue }
    let p = params(name)
    let h = FaceHistory()
    feed(h, face: name)
    d.history = h
    verifySignalHUD(name, d, p) {
        // A different input/output ratio and a scrolling tail completely replace the history.
        let input = [Float](repeating: 0.8, count: 2 * 128_000)
        let output = [Float](repeating: 0.05, count: 2 * 128_000)
        input.withUnsafeBufferPointer { a in output.withUnsafeBufferPointer { b in
            h.push(input: a.baseAddress, inputPairs: 128_000, output: b.baseAddress, outputPairs: 128_000)
        } }
    }
    feed(h, face: name)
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
    verifySignalHUD(name, d, p) {
        f.meters = meters(name, (0..<64).map { i in i >= 35 && i <= 40 ? 12 : 0 })
        f.reduction = 11
        f.curve = (0..<120).map { i in i > 90 ? -11 : 0 }
        let tone = (0..<4096).flatMap { i -> [Float] in
            let v = Float(sin(Double(i) * 0.47) * 0.5)
            return [v, v]
        }
        tone.withUnsafeBufferPointer { b in f.spectrum.push(b.baseAddress!, count: 4096) }
    }
    feedSpectrum(f)
    f.meters = meters(name, f.meters)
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

// The delay faces, on stand-in timing (the app hands in the plug-ins' own).
let delayMaths = DelayMaths(echoSeconds: { p in p.value("echo.time") / 1000 },
                            stereoSeconds: { p in (p.value("dd.timel") / 1000, p.on("dd.link") ? p.value("dd.timel") / 1000 : p.value("dd.timer") / 1000) },
                            wet: { x in (1 - exp(-1.386_294_4 * x)) / 0.75 })
for name in DelayFaces.names {
    guard let d = DelayFaces.make(name, maths: delayMaths) else { check(false, name + " has no face"); continue }
    let p = params(name)
    exercise(name, d, p, target: { L in
        var sc = FaceScene()
        let nodes = d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)
        return nodes[min(name == "TAPGRID" ? 5 : name == "MULTI-TAP DESIGNER" ? 3 : 0, nodes.count - 1)].at
    }, allowsNoPoint: false)
    var sc = FaceScene()
    let g = CGRect(x: 17, y: 80, width: 892, height: 380)
    let nodes = d.draw(&sc, graph: g, k: 1, p: p, picked: nil)
    check(nodes.allSatisfy { n in [n.dragX, n.dragY].compactMap { $0 }.allSatisfy(p.has) && (n.dragX ?? n.dragY) != nil },
          name + ": every point drags a setting it has")
    for n in nodes { check(g.insetBy(dx: -1, dy: -1).contains(n.at), name + ": point \(n.at) is on the display") }
}
// Every repeat where the loop puts it: ECHO at 375 ms with 62 % feedback repeats every 375 ms, each
// 0.62 of the last; PING PONG puts them left, right, left.
do {
    let hits = DelayLoop.echo(seconds: 0.375, feedback: 0.62, wet: 1, pingPong: false, span: 3)
    check(hits.count == 8 && abs(hits[1].time - 0.75) < 0.0015 && abs(hits[1].left / hits[0].left - 0.62) < 0.001,
          "ECHO: repeats every 375 ms at 62 % of the last (\(hits.prefix(3)))")
    let ping = DelayLoop.echo(seconds: 0.375, feedback: 0.62, wet: 1, pingPong: true, span: 3)
    check(ping.count > 3 && ping[0].right == 0 && ping[1].left == 0 && ping[2].right == 0, "ECHO: ping pong goes left, right, left")
    let st = DelayLoop.stereo(left: 0.375, right: 0.5, feedback: 0.49, width: 0, span: 3.38)
    check(st.contains { abs($0.time - 0.375) < 0.0015 && $0.left > 0.69 && $0.right == 0 } && st.contains { abs($0.time - 0.5) < 0.0015 && $0.right > 0.69 },
          "STEREO DELAY: each side repeats at its own time")
    // SAMPLE DELAY: 240 samples on the right moves its point right by 240 of the 4,800 shown.
    let p = params("SAMPLE DELAY"), d = SampleDelayFace("SAMPLE DELAY", .rgb(0, 200, 235))
    var sc = FaceScene()
    let g = CGRect(x: 0, y: 0, width: 4800, height: 400)
    let a = d.draw(&sc, graph: g, k: 1, p: p, picked: nil)
    p.p["offset.right"]?.v = 480
    let b = d.draw(&sc, graph: g, k: 1, p: p, picked: nil)
    check(abs(b[1].at.x - a[1].at.x - 240) < 0.5, "SAMPLE DELAY: the right point follows its samples (\(a[1].at.x) → \(b[1].at.x))")
}

// The suite faces (FINISHER, STEREO SPREAD) at the mock-ups' size: a whole plug-in on one face.
let suite = NativeFaceEngine.suiteSize
func save(_ e: NativeFaceEngine, _ p: TestParams, _ name: String) {
    let s = e.scene(suite, p)
    try! JSONSerialization.data(withJSONObject: json(s, suite)).write(to: URL(fileURLWithPath: "\(outDir)/\(name).json"))
}
/// A tap the window takes as the finger lifts (the iPad's bring-to-front tap), with a wobble.
@discardableResult
func tap(_ e: NativeFaceEngine, _ p: TestParams, _ at: CGPoint, _ time: inout Double, moving: Bool = false) -> [FaceEvent] {
    _ = e.scene(suite, p)
    time += 1
    let a = e.press(at, size: suite, p: p, time: time)
    let b = e.taken(CGPoint(x: at.x + 4, y: at.y + 3), size: suite, p: p, windowMoving: moving)
    e.step(1)
    _ = e.scene(suite, p)
    return a + b
}
func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
/// The engine's hits of one kind, as laid out now.
func hitRects(_ e: NativeFaceEngine, _ p: TestParams, _ match: (NativeFaceEngine.Hit) -> Bool) -> [CGRect] {
    _ = e.scene(suite, p)
    return e.hits.filter { match($0.1) }.map(\.0)
}
func finisherFeed() -> FaceFeed {
    let f = FaceFeed()
    feedSpectrum(f)
    feed(f.history, face: "LIMITER")
    var m = [Float](repeating: 0, count: 64)
    m[0] = -12.8; m[1] = -0.8; m[2] = -2.6
    for b in 0..<4 { m[18 + b] = [3, 5, 2, 4][b]; m[30 + b] = [30, 45, 60, 40][b] }
    f.meters = m
    var o = FaceOutput()
    o.lufs = -12.8; o.momentary = -12.4; o.truePeak = -0.8; o.left = -9; o.right = -10.5
    o.correlation = 0.72; o.balance = 0.04; o.stereo = true
    for i in 0..<180 {
        let t = Double(i)
        let v: Double = -12.8 + 2.4 * sin(t * 0.21) + sin(t * 0.05)
        o.history.append(Float(v))
    }
    f.output = o
    return f
}

/// One suite HUD: its ids exist, More widens it at the same height, its first control drags,
/// every switch on its foot flips, ✕ closes it.
func exerciseCard(_ name: String, _ e: NativeFaceEngine, _ d: FaceDesign, _ p: TestParams, _ time: inout Double) {
    guard let index = e.hudIndex else { check(false, name + ": no HUD open"); return }
    let hud = d.hud(index, p)
    for id in (hud.controls + hud.more).map(\.id) + [hud.power, hud.listen].compactMap({ $0 }) {
        check(p.has(id), name + ": \(id) is one of the plug-in's parameters")
    }
    for f in hud.foot { if case .toggle(let id, _) = f { check(p.has(id), name + ": \(id) is one of the plug-in's parameters") } }
    let L = e.layout(suite)
    let card = e.suiteCard(L, hud).card
    check(card.minX >= 0 && card.maxX <= suite.width && card.maxY <= L.graph.maxY, name + ": the card stays on the face (\(card))")
    if !hud.more.isEmpty {
        let more = hitRects(e, p) { if case .more = $0 { return true }; return false }
        let beforeBase = hud.controls.map { ctl in hitRects(e, p) { if case .ctl(let c) = $0 { return c.id == ctl.id }; return false } }
        check(more.count == 1, name + ": the card has More")
        if let m = more.first {
            tap(e, p, centre(m), &time)
            let wide = e.suiteCard(e.layout(suite), hud).card
            check(e.moreOpen && wide.width > card.width + 50 && abs(wide.height - card.height) < 0.01 && abs(wide.minX - card.minX) < 0.01,
                  name + ": More widens the card to the right at the same height (\(card) → \(wide))")
            check(wide.minX >= 0 && wide.maxX <= suite.width, name + ": More stays on the face (\(wide.maxX))")
            save(e, p, name + "-more")
            for (i, ctl) in hud.controls.enumerated() {
                check(beforeBase[i] == hitRects(e, p) { if case .ctl(let c) = $0 { return c.id == ctl.id }; return false },
                      name + ": base \(ctl.id) remains stationary")
            }
            for ctl in hud.more {
                let rects = hitRects(e, p) { if case .ctl(let c) = $0 { return c.id == ctl.id }; return false }
                check(rects.count == 1 && rects.allSatisfy { $0.minX >= card.maxX - 0.01 && $0.maxX <= wide.maxX + 0.01 },
                      name + ": More \(ctl.id) is fully right of original card")
            }
            let less = hitRects(e, p) { if case .more = $0 { return true }; return false }
            check(more == less, name + ": More and Less remain in the same place")
            if let l = less.first { tap(e, p, centre(l), &time) }
            check(!e.moreOpen, name + ": Less closes it")
        }
    }
    // The first control: a drag raises it inside one edit.
    let first = hud.controls[0]
    if let r = hitRects(e, p, { if case .ctl(let c) = $0 { return c.id == first.id }; return false }).first {
        let start = centre(r), before = p.norm(first.id)
        time += 1
        var ev = e.press(start, size: suite, p: p, time: time)
        check(ev.contains(.begin(first.id)), name + ": pressing \(first.label) begins an edit")
        let to = first.style == .ring ? CGPoint(x: start.x, y: start.y - 40) : CGPoint(x: start.x + 20, y: start.y)
        ev = e.move(to, size: suite, p: p)
        let saved = p.p[first.id]
        if case .set(let id, let v)? = ev.first { p.set(id, v) }
        ev = e.release(to, size: suite, p: p)
        check(ev.contains(.end(first.id)) && p.norm(first.id) > before + 0.05, name + ": dragging \(first.label) raises it")
        p.p[first.id] = saved
        time += 1
    } else { check(false, name + ": \(first.label) is on the card") }
    // Every switch on the card flips its setting.
    var ids: [String] = []
    for f in hud.foot { if case .toggle(let id, _) = f, p.has(id) { ids.append(id) } }
    if let l = hud.listen { ids.append(l) }
    for id in ids {
        let r = hitRects(e, p) {
            if case .foot(.toggle(let i, _)) = $0 { return i == id }
            return false
        }.filter { card.contains(centre($0)) }
        guard let r = r.first else { check(false, name + ": \(id) is on the card's foot"); continue }
        let was = p.on(id)
        let ev = tap(e, p, centre(r), &time)
        check(ev.contains(.setValue(id, was ? 0 : 1)), name + ": \(id) flips (\(ev))")
    }
    // ✕ puts it away.
    if let x = hitRects(e, p, { if case .close = $0 { return true }; return false }).first {
        tap(e, p, centre(x), &time)
        check(e.hudIndex == nil, name + ": ✕ closes the HUD")
    } else { check(false, name + ": the card has ✕") }
}

// FINISHER: each page from its pill, its HUDs, its own keys.
do {
    let d = FinisherFace(), p = params("FINISHER"), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    d.feed = finisherFeed()
    var time = 0.0
    check(d.tabs == ["Overview", "Dynamics", "Exciter", "Imager", "Maximizer", "Assist"], "FINISHER: six pages (\(d.tabs))")
    let pills = hitRects(e, p) { if case .tab = $0 { return true }; return false }
    check(pills.count == d.tabs.count, "FINISHER: a pill a page")
    for i in d.tabs.indices.reversed() {
        tap(e, p, centre(pills[i]), &time)
        check(d.tab == i, "FINISHER: a tap on \(d.tabs[i]) shows it (page \(d.tab))")
    }
    tap(e, p, centre(pills[3]), &time, moving: true)
    check(d.tab == 0, "FINISHER: a pill under a window move doesn't switch")
    for i in d.tabs.indices {
        let name = "FINISHER-" + d.tabs[i]
        tap(e, p, centre(pills[i]), &time)
        save(e, p, name + "-idle")
        let L = e.layout(suite)
        let scene = e.scene(suite, p)
        // The stereo field lives on Overview and the Imager, inside the face's own region.
        if i == 0 || i == 3 {
            check(scene.scope.map { L.graph.contains($0) && $0.width > 200 && $0.height > 100 } ?? false, name + ": shows the stereo field (\(String(describing: scene.scope)))")
        } else {
            check(scene.scope == nil, name + ": no stereo field")
        }
        // A point opens its HUD (Overview: the loudness history opens Assist).
        let nodes = e.nodes
        if i == 0 {
            let at = CGPoint(x: L.graph.maxX - 120, y: L.graph.maxY - 60)
            tap(e, p, at, &time)
            check(e.hudIndex == 0, name + ": the loudness history opens Assist (\(String(describing: e.hudIndex)))")
        } else {
            let band = nodes.filter { $0.dragY != nil }
            check(!band.isEmpty, name + ": has points")
            guard let n = band.first else { continue }
            tap(e, p, n.at, &time)
            check(e.hudIndex == n.hud, name + ": its point opens its HUD")
            let hud = d.hud(n.hud, p)
            if let sw = FinisherFace.sectionSwitch[i] {
                check(hud.power == sw || hud.foot.contains { if case .toggle(sw, _) = $0 { return true }; return false },
                      name + ": its HUD holds the page's switch")
            }
        }
        if let f = d.feed {
            let before = steadyHUD(e, p, suite)
            let meters = f.meters, output = f.output
            f.meters = Array(repeating: -10, count: meters.count)
            f.output.lufs = -55; f.output.correlation = -0.9; f.output.balance = 0.83
            check(steadyHUD(e, p, suite) == before,
                  name + ": output signal and reduction do not move or resize the card")
            f.meters = meters; f.output = output
        }
        save(e, p, name + "-open")
        exerciseCard(name, e, d, p, &time)
    }
    // Crossover handles drag sideways.
    tap(e, p, centre(pills[1]), &time)
    if let x = e.nodes.first(where: { $0.dragX == "finisher.dyn.x1" }) {
        let before = p.norm("finisher.dyn.x1")
        time += 1
        _ = e.press(x.at, size: suite, p: p, time: time)
        let ev = e.move(CGPoint(x: x.at.x + 40, y: x.at.y), size: suite, p: p)
        if case .set(let id, let v)? = ev.first { check(id == "finisher.dyn.x1" && v > before, "FINISHER: dragging a crossover right raises it") }
        else { check(false, "FINISHER: the crossover drag sets nothing") }
        _ = e.release(CGPoint(x: x.at.x + 40, y: x.at.y), size: suite, p: p)
    } else { check(false, "FINISHER: Dynamics has crossover handles") }
    // Compressor / Limiter swaps the lines.
    let limiter = hitRects(e, p) { if case .local(FinisherFace.Key.limiter) = $0 { return true }; return false }
    if let r = limiter.first { tap(e, p, centre(r), &time) }
    check(d.showLimiter && e.nodes.contains { $0.dragY == "finisher.dyn.lthr1" }, "FINISHER: Limiter shows the limiter thresholds")
    // Imager: the field's pages and Expand.
    tap(e, p, centre(pills[3]), &time)
    let small = e.scene(suite, p).scope ?? .zero
    for (j, mode) in SuiteScope.order.enumerated().reversed() {
        let keys = hitRects(e, p) { if case .local(FinisherFace.Key.scope + mode) = $0 { return true }; return false }
        check(keys.count == 1, "FINISHER: Imager has the \(j) field key")
        if let r = keys.first { tap(e, p, centre(r), &time) }
        check(d.scopeMode == mode && e.scene(suite, p).scopeMode == mode, "FINISHER: the field key \(j) shows its picture")
        save(e, p, "FINISHER-Imager-field\(j)")
    }
    if let r = hitRects(e, p, { if case .local(FinisherFace.Key.expand) = $0 { return true }; return false }).first { tap(e, p, centre(r), &time) }
    let big = e.scene(suite, p).scope ?? .zero
    check(d.expanded && big.height > small.height + 80, "FINISHER: Expand gives the field the page (\(small) → \(big))")
    save(e, p, "FINISHER-Imager-expanded")
    // An Exciter that is off dims its points; a band that is off dims only its own.
    tap(e, p, centre(pills[2]), &time)
    p.p["finisher.exc.on"]!.v = 0
    _ = e.scene(suite, p)
    check(!e.nodes.isEmpty && e.nodes.allSatisfy(\.dim), "FINISHER: Exciter off dims its points")
    p.p["finisher.exc.on"]!.v = 1
    p.p["finisher.exc.on2"]!.v = 0
    _ = e.scene(suite, p)
    let lines = e.nodes.filter { $0.dragY != nil }
    check(lines.enumerated().allSatisfy { $0.element.dim == ($0.offset == 1) }, "FINISHER: only the band that is off is dim")
    p.p["finisher.exc.on2"]!.v = 1
    // The footer's switches flip; the header's keys do what they say.
    tap(e, p, centre(pills[0]), &time)
    for id in ["finisher.dyn.on", "finisher.exc.on", "finisher.img.on", "finisher.max.on", "finisher.gainmatch", "finisher.assist.on"] {
        let r = hitRects(e, p) { if case .foot(.toggle(let i, _)) = $0 { return i == id }; return false }
        guard let r = r.first else { check(false, "FINISHER: \(id) is on the Overview footer"); continue }
        let was = p.on(id)
        check(tap(e, p, centre(r), &time).contains(.setValue(id, was ? 0 : 1)), "FINISHER: the footer's \(id) flips")
    }
    let header: [(NativeFaceEngine.Hit, FaceEvent?)] = [(.compare, .compare), (.closeWindow, .closeWindow), (.resetMeters, .resetMeters),
                                                        (.undo, .undo), (.redo, .redo), (.prev, .presetPrevious), (.next, .presetNext)]
    for (h, want) in header {
        let r = hitRects(e, p) { "\($0)" == "\(h)" }
        check(r.count == 1, "FINISHER: the header has \(h)")
        if let r = r.first, let want { check(tap(e, p, centre(r), &time).contains(want), "FINISHER: \(h) does \(want)") }
    }
    // Under a window move nothing acts.
    if let r = hitRects(e, p, { if case .closeWindow = $0 { return true }; return false }).first {
        check(!tap(e, p, centre(r), &time, moving: true).contains(.closeWindow), "FINISHER: ✕ under a window move does nothing")
    }
}

// STEREO SPREAD: the field, its pages, the Spread HUD.
do {
    let d = StereoSpreadFace(), p = params("STEREO SPREAD"), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    d.feed = finisherFeed()
    var time = 0.0
    let L = e.layout(suite)
    let scope = e.scene(suite, p).scope
    check(scope.map { L.graph.contains($0) && $0.width > 600 && $0.height > 280 } ?? false, "STEREO SPREAD: the field fills the face (\(String(describing: scope)))")
    for (j, mode) in SuiteScope.order.enumerated() {
        if let r = hitRects(e, p, { if case .local(StereoSpreadFace.scopeKey + mode) = $0 { return true }; return false }).first {
            tap(e, p, centre(r), &time)
        } else { check(false, "STEREO SPREAD: field key \(j)") }
        check(e.scene(suite, p).scopeMode == mode, "STEREO SPREAD: field key \(j) shows its picture")
        save(e, p, "STEREO-SPREAD-field\(j)")
    }
    tap(e, p, centre(hitRects(e, p) { if case .local(StereoSpreadFace.scopeKey + StereoScopeMode.level.rawValue) = $0 { return true }; return false }[0]), &time)
    save(e, p, "STEREO-SPREAD-idle")
    tap(e, p, CGPoint(x: scope!.midX, y: scope!.midY), &time)
    check(e.hudIndex == 0, "STEREO SPREAD: a tap on the field opens Spread")
    save(e, p, "STEREO-SPREAD-open")
    exerciseCard("STEREO-SPREAD", e, d, p, &time)
    for id in ["im.monocheck", "im.phase"] {
        guard let r = hitRects(e, p, { if case .foot(.toggle(let i, _)) = $0 { return i == id }; return false }).first else {
            check(false, "STEREO SPREAD: \(id) on the footer"); continue
        }
        let was = p.on(id)
        check(tap(e, p, centre(r), &time).contains(.setValue(id, was ? 0 : 1)), "STEREO SPREAD: the footer's \(id) flips")
    }
}
for n in DynamicsFaces.names {
    let e = NativeFaceEngine(design: DynamicsFaces.make(n)!)
    check(e.scene(idle, params(n)).scope == nil, n + ": no stereo field")
}

// PRISM EQ: the mock-up's six bands (a low cut, four bells, a high shelf), the test mix on the
// analyzer; a band picked, Dynamic then Spectral widen its card; a double tap adds a band, the bin
// removes it, the meter opens Output.
func prismParams() -> TestParams {
    let t = TestParams()
    func a(_ id: String, _ lo: Double, _ hi: Double, _ v: Double, _ u: String, log: Bool = false, names: [String]? = nil) {
        t.p[id] = .init(lo: lo, hi: hi, v: v, unit: u, log: log, names: names)
    }
    let shapes = ["BELL", "LOW SHELF", "HIGH SHELF", "LOW CUT", "HIGH CUT", "NOTCH", "BAND PASS", "TILT", "FLAT TILT", "ALL PASS"]
    let mock: [(shape: Double, f: Double, g: Double, q: Double)] = [(3, 47, 0, 0.71), (0, 116, 3.7, 1.18), (0, 370, -4.6, 1.3),
                                                                   (0, 1500, 2.0, 1.0), (0, 3900, 4.5, 1.2), (2, 10_000, -2.8, 0.71)]
    for b in 0..<24 {
        let n = b + 1, m = b < mock.count ? mock[b] : (0, 1000, 0, 1)
        a("prismeq.\(n).used", 0, 1, b < mock.count ? 1 : 0, "on"); a("prismeq.\(n).on", 0, 1, 1, "on")
        a("prismeq.\(n).shape", 0, 9, m.0, "", names: shapes); a("prismeq.\(n).freq", 10, 30_000, m.1, "Hz", log: true)
        a("prismeq.\(n).gain", -36, 36, m.2, "dB"); a("prismeq.\(n).q", 0.1, 40, m.3, "", log: true)
        a("prismeq.\(n).slope", 0, 8, 3, "", names: ["6 dB/oct", "12 dB/oct", "18 dB/oct", "24 dB/oct", "36 dB/oct", "48 dB/oct", "72 dB/oct", "96 dB/oct", "BRICKWALL"])
        a("prismeq.\(n).place", 0, 4, 0, "", names: ["STEREO", "LEFT", "RIGHT", "MID", "SIDE"])
        a("prismeq.\(n).dyn", 0, 1, 0, "on"); a("prismeq.\(n).spec", 0, 1, 0, "on"); a("prismeq.\(n).solo", 0, 1, 0, "on")
        a("prismeq.\(n).range", -30, 30, -3, "dB"); a("prismeq.\(n).thresh", -80, 0, -26, "dB")
        a("prismeq.\(n).attack", 0, 100, 50, "ms"); a("prismeq.\(n).release", 0, 100, 50, "ms"); a("prismeq.\(n).dens", 0, 100, 68, "%")
        for f in ["key", "auto", "tilt", "reson"] { a("prismeq.\(n).\(f)", 0, 1, 0, "on") }
        a("prismeq.\(n).free", 0, 1, 0, "", names: ["Band", "Free"])
        a("prismeq.\(n).low", 10, 30_000, 20, "Hz", log: true)
        a("prismeq.\(n).high", 10, 30_000, 20_000, "Hz", log: true)
    }
    a("prismeq.output", -24, 24, 0, "dB"); a("prismeq.scale", 0, 200, 100, "%"); a("prismeq.pan", -1, 1, 0, "")
    a("prismeq.analyzer", 0, 3, 2, "", names: ["OFF", "PRE", "POST", "PRE + POST"]); a("prismeq.view", 0, 5, 2, "", names: ["3", "6", "12", "24", "30", "36"])
    a("prismeq.analyzerrange", 0, 2, 1, "", names: ["60 dB", "90 dB", "120 dB"])
    for f in ["autogain", "invert", "gainq"] { a("prismeq.\(f)", 0, 1, 0, "on") }
    a("prismeq.phase", 0, 2, 0, "", names: ["ZERO LATENCY", "NATURAL", "LINEAR"]); a("prismeq.resol", 0, 3, 1, "", names: ["LOW", "MEDIUM", "HIGH", "MAX"])
    a("prismeq.char", 0, 2, 0, "", names: ["CLEAN", "SUBTLE", "WARM"])
    return t
}
do {
    let p = prismParams()
    let feedP = FaceFeed()
    feedSpectrum(feedP)
    let post = feedP.spectrum.db.map { $0 + 6 }
    var liveReading = PrismFaceReading(pre: post, post: post, moves: [Double](repeating: 0, count: 24), peak: -9, held: -6,
                                    detectorLevels: [-120, -16] + [Double](repeating: -120, count: 22))
    var collisionMask = [Bool](repeating: false, count: PrismFace.points)
    let maths = PrismFaceMaths(eqRanges: [3, 6, 12, 24, 30, 36], analyzerBottoms: [-60, -90, -120], band: { slot, extra, hz in
        let n = slot + 1, f = p.value("prismeq.\(n).freq"), q = p.value("prismeq.\(n).q"), g = p.value("prismeq.\(n).gain") + extra
        switch Int(p.value("prismeq.\(n).shape")) {
        case 3: return hz.map { 2 * biquadDB(0, f, 0.71, 0, $0) }
        case 4: return hz.map { 2 * biquadDB(7, f, 0.71, 0, $0) }
        case 1: return hz.map { biquadDB(1, f, q, g, $0) }
        case 2: return hz.map { biquadDB(6, f, q, g, $0) }
        default: return hz.map { biquadDB(2, f, q, g, $0) }
        }
    }, live: { liveReading }, collisions: { collisionMask })
    let d = PrismFace(maths: maths), e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    var time = 0.0
    let face = CGSize(width: 926, height: 662)
    func save(_ name: String, _ size: CGSize? = nil) {
        let size = size ?? face
        let s = e.scene(size, p)
        try! JSONSerialization.data(withJSONObject: json(s, size)).write(to: URL(fileURLWithPath: "\(outDir)/\(name).json"))
    }
    func tapAt(_ at: CGPoint) -> [FaceEvent] {
        _ = e.scene(face, p)
        time += 0.2
        let a = e.press(at, size: face, p: p, time: time)
        return a + e.release(at, size: face, p: p)
    }
    // Drive the native scene with calibrated dBFS readings, not a made-up gain curve.
    let originalReading = liveReading
    liveReading.post = [Float](repeating: -45, count: PrismFace.points)
    func trace(_ s: FaceScene) -> [CGPoint]? {
        s.shapes.layers.first(where: { $0.paint == FaceTone.ink.alpha(0.62) && $0.lines.first?.count == PrismFace.points })?.lines.first
    }
    let first = e.scene(face, p)
    let firstBand = e.nodes[1].at
    let l = e.layout(face), plot = PrismFace.plot(l.graph, k: l.k)
    let analyzer = trace(first)
    // Output peak bars are physically independent of either graph scale.
    func meterRects(_ s: FaceScene) -> [CGRect] {
        s.shapes.layers.flatMap { layer in
            layer.rects.filter { $0.minX > l.graph.maxX }
        }
    }
    let meter = meterRects(first)
    check(analyzer?.count == PrismFace.points && analyzer?.allSatisfy { abs($0.y - plot.midY) < 0.001 } == true,
          "PRISM EQ: -45 dBFS is halfway down the independent 90 dB analyzer scale")
    check(first.texts.contains { $0.text == "−90" && $0.ink == FaceTone.ink2 && $0.at.x < plot.minX } &&
          first.texts.contains { $0.text == "+12" && $0.ink == d.accent && $0.at.x > plot.maxX } &&
          first.texts.contains { $0.text == "−12" && $0.ink == d.accent && $0.at.x > plot.maxX },
          "PRISM EQ: the gray dBFS and gold gain axes are independently labeled")
    p.p["prismeq.view"]!.v = 0
    let zoom = e.scene(face, p)
    check(trace(zoom) == analyzer && e.nodes[1].at != firstBand && !meter.isEmpty && meterRects(zoom) == meter,
          "PRISM EQ: gain zoom changes the band's geometry, never the measured background")
    p.p["prismeq.view"]!.v = 2
    p.p["prismeq.analyzerrange"]!.v = 2
    let expanded = e.scene(face, p)
    check(trace(expanded)?.allSatisfy { abs($0.y - (plot.minY + plot.height * 0.375)) < 0.001 } == true &&
          e.nodes[1].at == firstBand && meterRects(expanded) == meter && expanded.texts.contains { $0.text == "−120" && $0.ink == FaceTone.ink2 },
          "PRISM EQ: changing analyzer range changes only the measured spectrum and its scale")
    p.p["prismeq.analyzerrange"]!.v = 1
    liveReading.post = [Float](repeating: -91, count: PrismFace.points)
    check(trace(e.scene(face, p)) == nil, "PRISM EQ: samples beneath the selected floor are not drawn as a false line")
    p.p["prismeq.analyzerrange"]!.v = 2
    check(trace(e.scene(face, p)) != nil, "PRISM EQ: quiet samples below -90 are visible in the 120 dB range")
    liveReading.post = [Float](repeating: -120, count: PrismFace.points)
    p.p["prismeq.analyzer"]!.v = 3
    liveReading.pre = [Float](repeating: -45, count: PrismFace.points)
    let preOnly = e.scene(face, p)
    check(preOnly.shapes.layers.contains { $0.paint == FaceTone.ink.alpha(0.22) && $0.lines.first?.count == PrismFace.points },
          "PRISM EQ: Pre+Post retains a real pre-EQ trace even with silent post-EQ")
    p.p["prismeq.analyzer"]!.v = 2
    p.p["prismeq.analyzerrange"]!.v = 1
    liveReading = originalReading
    // Verify the gold combined curve, not just the background analyzer and the node readouts.
    func gold(_ s: FaceScene) -> [CGPoint] {
        s.shapes.layers.first(where: { $0.paint == d.accent && ($0.lines.first?.count ?? 0) >= 150 })?.lines.first ?? []
    }
    let staticGold = gold(e.scene(face, p))
    let staticNodes = e.nodes.map(\.at)
    p.p["prismeq.2.dyn"]!.v = 1; p.p["prismeq.2.spec"]!.v = 1; p.p["prismeq.2.reson"]!.v = 1
    liveReading.spectralMove = [Double](repeating: 0, count: PrismFace.points)
    let baselineGold = gold(e.scene(face, p))
    liveReading.moves[1] = -12 // the band's largest spectral-bin movement, not a wide band cut
    check(gold(e.scene(face, p)) == baselineGold, "PRISM EQ: spectral maximum is not drawn as a second broadband cut")
    let bin = 95
    liveReading.spectralMove[bin] = -6
    let dip = gold(e.scene(face, p))
    check(dip.count == PrismFace.points && baselineGold.count == dip.count &&
          abs(dip[bin].y - baselineGold[bin].y - 6 * plot.height / 24) < 0.01 &&
          dip[bin - 1] == baselineGold[bin - 1] && dip[bin + 1] == baselineGold[bin + 1] &&
          e.nodes.map(\.at) == staticNodes,
          "PRISM EQ: measured spectral resonance creates exactly its localized cut in the gold response, no node jitter")
    // The workspace's measured collision mask changes only the overlay, not node positions.
    collisionMask[bin] = true
    let collisionInk = FaceInk.rgb(246, 48, 46).alpha(0.22)
    let marked = e.scene(face, p)
    check(marked.shapes.layers.contains { $0.paint == collisionInk && !$0.rects.isEmpty } &&
          gold(marked) == dip && e.nodes.map(\.at) == staticNodes,
          "PRISM EQ: collision highlight is localized and leaves the actual EQ and its editable nodes unchanged")
    e.slotOn = false
    let bypassed = e.scene(face, p)
    let bypassLine = bypassed.shapes.layers.first { $0.paint == FaceTone.ink3 && ($0.lines.first?.count ?? 0) == 150 }?.lines.first
    check(gold(bypassed).isEmpty && bypassLine?.allSatisfy { abs($0.y - plot.midY) < 0.001 } == true &&
          trace(bypassed) == nil && !bypassed.shapes.layers.contains { $0.paint == collisionInk },
          "PRISM EQ: bypass is flat at unity with no stale analyzer, dynamic movement, or collision overlay")
    collisionMask[bin] = false
    e.slotOn = true
    liveReading.spectralMove = [Double](repeating: 0, count: PrismFace.points)
    check(gold(e.scene(face, p)) == baselineGold, "PRISM EQ: no spectral movement restores baseline despite stale peak readback")
    p.p["prismeq.2.reson"]!.v = 0
    liveReading.spectralMove[bin] = 3
    let boost = gold(e.scene(face, p))
    check(boost.count == PrismFace.points && abs(boost[bin].y - baselineGold[bin].y + 3 * plot.height / 24) < 0.01,
          "PRISM EQ: ordinary spectral boosts also move the actual combined gold response")
    p.p["prismeq.2.spec"]!.v = 0; liveReading.moves[1] = -4
    check(gold(e.scene(face, p)) != staticGold && e.nodes.map(\.at) == staticNodes,
          "PRISM EQ: ordinary whole-band dynamics still contribute their own actual gain response")
    p.p["prismeq.2.dyn"]!.v = 0
    check(gold(e.scene(face, p)) == staticGold, "PRISM EQ: inactive dynamic bands cannot retain the old live curve")
    liveReading = originalReading
    save("PRISM-EQ-idle", CGSize(width: 926, height: 502))   // the idle mock-up's shape
    _ = e.scene(face, p)   // points back at the test size
    check(e.nodes.count == 6 && e.layout(face).strip.height == 0, "PRISM EQ: six bands, no card while nothing is picked")
    let idleAccess = e.accessTargets(face, p, texts: [])
    if let n = idleAccess.first(where: { $0.key == "node:1:1" }) {
        _ = e.accessActivate(n.action, size: face, p: p)
        check(e.hudIndex == 1, "PRISM EQ: accessibility selects the actual band")
        e.dismiss(); e.step(1); _ = e.scene(face, p)
    } else { check(false, "PRISM EQ: band 2 lacks accessibility element") }
    _ = tapAt(e.nodes[1].at)
    e.step(1)
    check(e.hudIndex == 1, "PRISM EQ: a band's point opens its card")
    let hud = d.hud(1, p)
    check(hud.title == "Band 2" && hud.controls.map(\.label) == ["Frequency", "Gain", "Q"] && hud.remove && hud.listen != nil,
          "PRISM EQ: Band 2's card holds Frequency, Gain, Q, listen and the bin")
    for id in (hud.controls.map(\.id) + [hud.power, hud.chip, hud.listen].compactMap { $0 }) { check(p.has(id), "PRISM EQ: \(id) is a parameter") }
    // Every former settings option belongs to the face footer with the same stable ID.
    let globals = ["prismeq.phase", "prismeq.resol", "prismeq.char", "prismeq.analyzer", "prismeq.analyzerrange", "prismeq.view",
                   "prismeq.autogain", "prismeq.gainq", "prismeq.invert"]
    check(PrismFace.leadingSettings + PrismFace.trailingSettings == globals && d.settings(nil, p) == globals,
          "PRISM EQ: all nine original Settings values have direct footer IDs")
    check(d.settings(1, p) == globals + ["key", "auto", "free", "tilt", "reson"].map { "prismeq.2." + $0 },
          "PRISM EQ: selected bell exposes all five original detector settings")
    check(d.settings(0, p) == globals && d.settings(PrismFace.outputHUD, p) == globals && PrismFace.bandSettings(-1, shape: 0).isEmpty,
          "PRISM EQ: cut, output and invalid selection do not target another band's settings")
    let box = CGRect(x: 10, y: 20, width: 24, height: 14)
    let glyphs = (0..<10).map { PrismFace.shapeGlyph($0, in: box) }
    for i in glyphs.indices {
        check(glyphs[i].count >= 2 && glyphs[i].allSatisfy { $0.x >= box.minX && $0.x <= box.maxX && $0.y >= box.minY && $0.y <= box.maxY },
              "PRISM EQ: shape \(i) has a bounded, meaningful response glyph")
        check(glyphs.indices.filter { $0 != i }.allSatisfy { glyphs[$0] != glyphs[i] },
              "PRISM EQ: shape \(i) glyph is distinct")
        p.p["prismeq.2.shape"]!.v = Double(i)
        let scene = e.scene(face, p)
        if let chip = e.menuKeys(face, p).first(where: { $0.kind == .choice("prismeq.2.shape") }) {
            let k = e.layout(face).k
            let expected = PrismFace.shapeGlyph(i, in: CGRect(x: chip.rect.minX + 6 * k, y: chip.rect.minY + 4 * k, width: 22 * k, height: 13 * k))
            check(scene.shapes.layers.contains { $0.lines.contains(expected) } &&
                  expected.allSatisfy { chip.rect.contains($0) }, "PRISM EQ: selected shape \(i) is actually rendered inside its dropdown hit target")
        } else { check(false, "PRISM EQ: shape \(i) menu key missing") }
    }
    p.p["prismeq.2.shape"]!.v = 0
    _ = e.scene(face, p)
    save("PRISM-EQ-open")
    let closed = e.hudFrame(e.layout(face), hud).card
    p.p["prismeq.2.dyn"]!.v = 1
    _ = e.scene(face, p); e.step(1)
    let wide = e.hudFrame(e.layout(face), d.hud(1, p)).card
    check(wide.width > closed.width + 200 && abs(wide.minX - closed.minX) < 0.01 && abs(wide.height - closed.height) < 0.01,
          "PRISM EQ: Dynamic widens the card to the right (\(closed) → \(wide))")
    // Small and full-sized HUDs reserve the whole right expansion; no cropped threshold.
    for compact in [CGSize(width: 280, height: 180), CGSize(width: 510, height: 288),
                    CGSize(width: 667, height: 375), face] {
        let scene = e.scene(compact, p)
        let card = e.hudFrame(e.layout(compact), d.hud(1, p)).card
        check(card.minX >= -0.01 && card.maxX <= compact.width + 0.01 && card.maxY <= compact.height + 0.01,
              "PRISM EQ: expanded detector HUD fits \(compact)")
        let access = e.accessTargets(compact, p, texts: scene.texts)
        if let threshold = access.first(where: { $0.key == "parameter:prismeq.2.thresh" }) {
            check(threshold.adjustable && threshold.value == p.text("prismeq.2.thresh"),
                  "PRISM EQ: real threshold accessible at \(compact)")
        } else { check(false, "PRISM EQ: missing threshold accessibility at \(compact)") }
    }
    _ = e.scene(face, p)
    let stableDynamic = steadyHUD(e, p, face)
    let initialReading = liveReading
    liveReading.post = [Float](repeating: -10, count: PrismFace.points)
    liveReading.detectorLevels = [Double](repeating: -60, count: liveReading.detectorLevels.count)
    liveReading.moves[1] = -12
    check(steadyHUD(e, p, face) == stableDynamic,
          "PRISM EQ: threshold detector, reduction and analyzer do not move or resize the selected card")
    liveReading = initialReading
    _ = steadyHUD(e, p, face)
    save("PRISM-EQ-dynamic")
    // The threshold slider sets where it is pressed.
    let level = e.hits.compactMap { r, h -> CGRect? in if case .level = h { return r }; return nil }
    check(level.count == 1, "PRISM EQ: Dynamic shows the threshold slider")
    if let r = level.first {
        time += 1
        let ev = e.press(CGPoint(x: r.midX, y: r.minY + 12), size: face, p: p, time: time)
        check(ev.contains(.begin("prismeq.2.thresh")) && ev.contains { if case .set("prismeq.2.thresh", let v) = $0 { return v > 0.85 }; return false },
              "PRISM EQ: pressing the top of the threshold slider sets a high threshold")
        _ = e.release(CGPoint(x: r.midX, y: r.minY + 12), size: face, p: p)
    }
    // Direct range drag begins and ends a single edit and never writes gain or frequency.
    let dynScene = e.scene(face, p)
    check(e.menuKeys(face, p).contains { $0.kind == .choice("prismeq.2.free") },
          "PRISM EQ: Band / Free selector is available in the dynamic HUD")
    check(d.hud(1, p).side?.detectorDB == -16, "PRISM EQ: threshold uses the detector level")
    if let handle = dynScene.graphHandles.first(where: { $0.parameter == "prismeq.2.range" }) {
        time += 1
        let start = handle.at, end = CGPoint(x: start.x + 20, y: start.y + 40)
        check(e.press(start, size: face, p: p, time: time) == [.begin("prismeq.2.range")],
              "PRISM EQ: range triangle grabs its own parameter")
        let ev = e.move(end, size: face, p: p)
        check(ev.contains { if case .setValue("prismeq.2.range", let value) = $0 { return value < -3 }; return false },
              "PRISM EQ: pull down increases dynamic cut; horizontal motion does not edit frequency")
        check(e.release(end, size: face, p: p) == [.end("prismeq.2.range")], "PRISM EQ: range undo transaction ends")
    } else { check(false, "PRISM EQ: range triangle is drawn") }
    check(dynScene.graphHandles.allSatisfy { !$0.parameter.hasSuffix(".low") && !$0.parameter.hasSuffix(".high") },
          "PRISM EQ: detector handles hidden in Band mode")
    p.p["prismeq.2.free"]!.v = 1
    p.p["prismeq.2.low"]!.v = 200
    p.p["prismeq.2.high"]!.v = 3000
    let freeScene = e.scene(face, p)
    save("PRISM-EQ-free")
    save("PRISM-EQ-free-compact", CGSize(width: 667, height: 375))
    _ = e.scene(face, p)
    let lowHandles = freeScene.graphHandles.filter { $0.parameter == "prismeq.2.low" }
    if lowHandles.count == 2, let high = freeScene.graphHandles.first(where: { $0.parameter == "prismeq.2.high" }) {
        let low = lowHandles[1], body = lowHandles[0]
        time += 1
        check(e.press(low.at, size: face, p: p, time: time) == [.begin("prismeq.2.low")], "PRISM EQ: low sidechain handle")
        let lowMove = e.move(CGPoint(x: low.at.x + 60, y: low.at.y), size: face, p: p)
        check(lowMove.contains { if case .setValue("prismeq.2.low", let v) = $0 { return v > 200 && v <= 3000 / 1.1 }; return false },
              "PRISM EQ: low drag edits only detector low")
        _ = e.release(low.at, size: face, p: p)
        time += 1
        check(e.press(high.at, size: face, p: p, time: time) == [.begin("prismeq.2.high")], "PRISM EQ: high sidechain handle")
        let highMove = e.move(CGPoint(x: high.at.x - 10_000, y: high.at.y), size: face, p: p)
        check(highMove.contains { if case .setValue("prismeq.2.high", let v) = $0 { return abs(v - 220) < 0.01 }; return false },
              "PRISM EQ: high drag cannot cross the low cutoff")
        _ = e.release(high.at, size: face, p: p)
        time += 1
        check(e.press(body.at, size: face, p: p, time: time) == [.begin("prismeq.2.low")], "PRISM EQ: range body grabs both cutoffs")
        let both = e.move(CGPoint(x: body.at.x + 80, y: body.at.y), size: face, p: p)
        check(both.contains { if case .setPair("prismeq.2.low", let a, "prismeq.2.high", let b) = $0 {
            return a > 200 && b > 3000 && abs(b / a - 15) < 0.0001
        }; return false }, "PRISM EQ: body shifts both cutoffs atomically by equal octaves")
        let clamped = e.move(CGPoint(x: body.at.x + 10_000, y: body.at.y), size: face, p: p)
        check(clamped.contains { if case .setPair("prismeq.2.low", let a, "prismeq.2.high", let b) = $0 {
            return abs(b - 30_000) < 0.01 && abs(b / a - 15) < 0.0001
        }; return false }, "PRISM EQ: whole detector range clamps without changing width")
        check(e.cancel() == [.end("prismeq.2.low")], "PRISM EQ: cancelled direct drag closes the undo transaction")
    } else { check(false, "PRISM EQ: Free shows low, high and range body targets") }
    p.p["prismeq.2.free"]!.v = 0
    p.p["prismeq.2.spec"]!.v = 1
    _ = e.scene(face, p)
    check(e.hits.contains { if case .drag(let c, false, _) = $0.1 { return c.id == "prismeq.2.dens" }; return false }, "PRISM EQ: Spectral shows the density slider")
    let resonKey = FaceFoot.toggle("prismeq.2.reson", "Resonance")
    let spectralKey = FaceFoot.toggle("prismeq.2.spec", "Spectral")
    let keys = d.hud(1, p).foot
    check(keys.firstIndex(of: resonKey) == keys.firstIndex(of: spectralKey).map { $0 + 1 },
          "PRISM EQ: Resonance is directly after Spectral while Spectral is active")
    if let r = e.hits.first(where: { if case .foot(let key) = $0.1 { return key == resonKey }; return false })?.0 {
        let ev = tapAt(CGPoint(x: r.midX, y: r.midY))
        check(ev.contains(.begin("prismeq.2.reson")) && ev.contains(.setValue("prismeq.2.reson", 1)) &&
              ev.contains(.end("prismeq.2.reson")), "PRISM EQ: Resonance is a real undoable band toggle")
        p.p["prismeq.2.reson"]!.v = 1
        check(d.hud(1, p).foot.contains(resonKey), "PRISM EQ: enabled resonance stays available")
    } else { check(false, "PRISM EQ: Resonance toggle has a native touch target") }

    save("PRISM-EQ-spectral")
    p.p["prismeq.2.spec"]!.v = 0; p.p["prismeq.2.dyn"]!.v = 0
    check(!d.hud(1, p).foot.contains(resonKey) && p.on("prismeq.2.reson"),
          "PRISM EQ: hiding Spectral hides Resonance without erasing its saved setting")
    _ = e.scene(face, p); e.step(1); _ = e.scene(face, p)
    // The bin removes the band and puts the card away.
    if let bin = e.hits.first(where: { if case .remove = $0.1 { return true }; return false })?.0 {
        let ev = tapAt(CGPoint(x: bin.midX, y: bin.midY))
        check(ev.contains(.act("REMOVE", ["hud": 1])) && e.hudIndex == nil, "PRISM EQ: the bin removes Band 2")
    } else { check(false, "PRISM EQ: the card has a bin") }
    // A double tap on the graph adds a band where it lands.
    let L = e.layout(face)
    let spot = CGPoint(x: L.graph.minX + 520, y: L.graph.minY + 60)
    time += 1
    let firstTap = tapAt(spot)
    check(!firstTap.contains { if case .act("ADD", _) = $0 { return true }; return false }, "PRISM EQ: single empty-graph tap never adds a band")
    let ev = tapAt(spot)
    if case .act("ADD", let f)? = ev.first {
        check(f["hz"].map { $0 > 800 && $0 < 3000 } == true && f["db"].map { $0 > 6 } == true, "PRISM EQ: a double tap adds a band where it lands (\(f))")
        if let hz = f["hz"], let db = f["db"] {
            // A successful source ADD updates the first free parameter slot; emulate its
            // resulting parameter snapshot, then verify a distinct second empty-graph add.
            p.p["prismeq.7.used"]!.v = 1
            p.p["prismeq.7.freq"]!.v = hz
            p.p["prismeq.7.gain"]!.v = db
            _ = e.scene(face, p)
            check(e.nodes.count == 7, "PRISM EQ: native scene reflects the first added band")
            let elsewhere = CGPoint(x: L.graph.minX + 720, y: L.graph.minY + 45)
            time += 1
            let single = tapAt(elsewhere)
            check(!single.contains { if case .act("ADD", _) = $0 { return true }; return false }, "PRISM EQ: a single tap elsewhere adds nothing")
            let another = tapAt(elsewhere)
            if case .act("ADD", let second)? = another.first, let hz2 = second["hz"], let db2 = second["db"] {
                check(hz2 > hz && db2.isFinite, "PRISM EQ: second ADD targets a distinct graph frequency")
                p.p["prismeq.8.used"]!.v = 1
                p.p["prismeq.8.freq"]!.v = hz2
                p.p["prismeq.8.gain"]!.v = db2
                _ = e.scene(face, p)
                check(e.nodes.count == 8, "PRISM EQ: both added bands appear in the native scene")
            } else { check(false, "PRISM EQ: a second double tap adds a different band") }
        } else { check(false, "PRISM EQ: ADD result has finite frequency and gain") }
    } else { check(false, "PRISM EQ: a double tap adds a band (\(ev))") }
    // A tap on the meter opens Output; a tap on the graph puts it away.
    _ = tapAt(CGPoint(x: L.graph.maxX - 6, y: L.graph.midY))
    check(e.hudIndex == PrismFace.outputHUD, "PRISM EQ: the meter opens Output")
    _ = tapAt(CGPoint(x: L.graph.minX + 300, y: L.graph.maxY - 20))
    check(e.hudIndex == nil, "PRISM EQ: a tap on the graph puts the card away")
}


// The meters (Model/NativeFaceMeters.swift): each draws idle and open from its plug-in's meters,
// its points open its card, every control on the card is one of the plug-in's parameters, and
// the card's keys act (a slider drag, a switch, a menu).
func meterParams(_ name: String) -> TestParams {
    let t = TestParams()
    func a(_ id: String, _ lo: Double, _ hi: Double, _ v: Double, _ u: String, names: [String]? = nil) {
        t.p[id] = .init(lo: lo, hi: hi, v: v, unit: u, names: names)
    }
    a("studiobpm.sensitivity", 5, 100, 52, "%"); a("studiobpm.lowbpm", 40, 120, 60, ""); a("studiobpm.highbpm", 120, 260, 200, "")
    a("studiocorr.smooth", 50, 1500, 300, "ms"); a("studiocorr.history", 0, 2, 1, "", names: ["4 s", "8 s", "16 s"])
    a("studiocorr.scope", 0, 2, 0, "", names: ["Polar sample", "Polar level", "Lissajous"])
    a("levelmeter.mode", 0, 1, 1, "", names: ["PEAK + RMS", "TRUE PEAK + RMS"]); a("levelmeter.range", 0, 1, 0, "", names: ["−60 to +12", "−72 to +12"])
    a("levelmeter.hold", 0, 1, 1, "on")
    a("lufs.target", 0, 4, 0, "", names: ["−14 STREAMING", "−16 SPOKEN", "−18 IMMERSIVE", "−23 BROADCAST", "−24 BROADCAST US"])
    a("lufs.peak", 0, 1, 0, "", names: ["−1 dBTP", "−2 dBTP"]); a("lufs.pause", 0, 1, 0, "on"); a("lufs.autoreset", 0, 1, 1, "on")
    a("tuner.reference", 430, 450, 440, "Hz"); a("tuner.mute", 0, 1, 0, "on"); a("tuner.hold", 0, 1, 0, "on")
    return t
}
func meterFeed(_ name: String, _ f: FaceFeed) {
    feed(f.history, face: "BPM")
    switch name {
    case "BPM COUNTER": f.meters = [94, 0.96, 0.4, 0]
    case "CORRELATION METER": f.meters = [0.71, 0.3]
    case "LEVEL METER": f.meters = [-5.0, -6.6, -14, -15, -3.8, -5.4, 0, 0]
    case "LUFS METER": f.meters = [-13.5, -13.9, -13.8, 6.2, -1.2, -1.6, -9, -11, 60, -3]
    case "TUNER": f.meters = [0.4, 0.4, 0, 220.5, 440, 0, 1]
    default: break
    }
}
var clock = 1000.0
FaceClock.now = { clock }
for name in MeterFaces.names {
    guard let d = MeterFaces.make(name), let fed = d as? FaceFed else { check(false, name + " has no face"); continue }
    let p = meterParams(name)
    let f = FaceFeed()
    meterFeed(name, f)
    fed.feed = f
    verifySignalHUD(name, d, p) {
        switch name {
        case "BPM COUNTER": f.meters = [162, 0.4, 0.8, 1]
        case "CORRELATION METER": f.meters = [-0.85, 0.02]
        case "LEVEL METER": f.meters = [-40, -12, -45, -15, -8, -3, 0, 0]
        case "LUFS METER": f.meters = [-20, -42, -30, 13, -10, -20, -30, -40, 120, -7]
        case "TUNER": f.meters = [0.4, 0.1, 0, 457, 440, 0, 1]
        default: break
        }
        clock += 2
    }
    meterFeed(name, f)
    // Lines over time: a few seconds of frames so they fill.
    let e = NativeFaceEngine(design: d)
    e.reduceMotion = true
    for _ in 0..<240 { clock += 1.0 / 30; _ = e.scene(idle, p) }
    let si = e.scene(idle, p)
    try! JSONSerialization.data(withJSONObject: json(si, idle)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-idle.json"))
    check(e.layout(idle).strip.height == 0, name + ": idle has no strip")
    check(!e.nodes.isEmpty, name + ": the display has a point")
    let first = e.nodes[0].at
    var t = 0.0
    _ = e.press(first, size: open, p: p, time: t); _ = e.release(first, size: open, p: p)
    e.step(1)
    check(e.hudIndex != nil, name + ": its point opens the card")
    let so = e.scene(open, p)
    try! JSONSerialization.data(withJSONObject: json(so, open)).write(to: URL(fileURLWithPath: "\(outDir)/\(name)-open.json"))
    let hud = d.hud(e.hudIndex ?? 0, p)
    let ids = hud.controls.map(\.id) + hud.foot.compactMap { f -> String? in
        switch f { case .toggle(let id, _), .menu(let id), .labeled(let id, _): return id; case .reset: return nil }
    } + [hud.chip].compactMap { $0 }
    for id in ids { check(p.has(id), name + ": \(id) is one of the plug-in's parameters") }
    let card = e.hudFrame(e.layout(open), hud).card
    check(card.minX >= 11.9 && card.maxX <= open.width - 11.9, name + ": the card sits inside the face (\(card))")
    // Every control on the card is a key the engine answers.
    for ctl in hud.controls {
        guard let r = e.hits.first(where: { if case .ctl(let c) = $0.1 { return c.id == ctl.id }; return false })?.0 else {
            check(false, name + ": \(ctl.label) has no key"); continue
        }
        t += 1
        let start = CGPoint(x: r.midX, y: r.midY)
        let before = p.norm(ctl.id)
        var ev = e.press(start, size: open, p: p, time: t)
        check(ev.contains(.begin(ctl.id)), name + ": pressing \(ctl.label) begins an edit")
        let to = ctl.style == .ring ? CGPoint(x: start.x, y: start.y - 30) : CGPoint(x: start.x + 30, y: start.y)
        ev = e.move(to, size: open, p: p)
        let saved = p.p[ctl.id]
        if case .set(let id, let v)? = ev.first { p.set(id, v) }
        ev = e.release(to, size: open, p: p)
        check(ev.contains(.end(ctl.id)) && p.norm(ctl.id) > before + 0.02, name + ": dragging \(ctl.label) raises it")
        p.p[ctl.id] = saved
        _ = e.scene(open, p)
    }
    for foot in hud.foot {
        guard let r = e.hits.first(where: { if case .foot(let f) = $0.1 { return f == foot }; return false })?.0 else {
            check(false, name + ": \(foot) has no key"); continue
        }
        t += 1
        let at = CGPoint(x: r.midX, y: r.midY)
        _ = e.press(at, size: open, p: p, time: t)
        let ev = e.release(at, size: open, p: p)
        switch foot {
        case .toggle(let id, _): check(ev.contains(.setValue(id, p.on(id) ? 0 : 1)), name + ": \(id) switches")
        case .menu(let id): check(ev.contains { if case .menu(id, _) = $0 { return true }; return false }, name + ": \(id) opens its menu")
        default: break
        }
        _ = e.scene(open, p)
    }
    if let chip = hud.chip {
        let ok = e.menuKeys(open, p).contains { $0.kind == .choice(chip) }
        check(ok, name + ": the \(chip) chip opens its menu")
    }
}
// LEVEL METER: each row opens its own side; TUNER: Hold keeps the note after the sound stops.
do {
    let d = LevelMeterFace(), f = FaceFeed(); meterFeed("LEVEL METER", f); d.feed = f
    let p = meterParams("LEVEL METER"), e = NativeFaceEngine(design: d)
    _ = e.scene(idle, p)
    _ = e.press(e.nodes[1].at, size: idle, p: p, time: 50); _ = e.release(e.nodes[1].at, size: idle, p: p)
    check(d.hud(e.hudIndex ?? 0, p).title == "Right", "LEVEL METER: the lower row opens Right")
    let t = TunerFace(), tf = FaceFeed(); meterFeed("TUNER", tf); t.feed = tf
    let tp = meterParams("TUNER"); tp.p["tuner.hold"]!.v = 1
    var sc = FaceScene()
    _ = t.draw(&sc, graph: CGRect(x: 17, y: 77, width: 892, height: 417), k: 1, p: tp, picked: nil)
    check(sc.texts.contains { $0.text == "A3" }, "TUNER: 220.5 Hz reads A3")
    check(sc.texts.contains { $0.text == "+4 ct" }, "TUNER: 220.5 Hz is +4 ct (\(sc.texts.map(\.text)))")
    tf.meters[3] = 0
    sc = FaceScene()
    _ = t.draw(&sc, graph: CGRect(x: 17, y: 77, width: 892, height: 417), k: 1, p: tp, picked: nil)
    check(sc.texts.contains { $0.text == "A3" }, "TUNER: Hold keeps A3 after the sound stops")
    tp.p["tuner.hold"]!.v = 0
    sc = FaceScene()
    _ = t.draw(&sc, graph: CGRect(x: 17, y: 77, width: 892, height: 417), k: 1, p: tp, picked: nil)
    check(!sc.texts.contains { $0.text == "A3" }, "TUNER: without Hold the note goes when the sound stops")
}


// DOWNSHIFT and SWINGSHIFT (Model/NativeFaceLanes.swift): input over output, the card's controls.
func laneParams() -> TestParams {
    let t = TestParams()
    func a(_ id: String, _ lo: Double, _ hi: Double, _ v: Double, _ u: String, log: Bool = false, names: [String]? = nil) {
        t.p[id] = .init(lo: lo, hi: hi, v: v, unit: u, log: log, names: names)
    }
    a("downshift.power", 0, 1, 1, "on"); a("downshift.gear", 0, 2, 1, "", names: ["1.5×", "2×", "4×"])
    a("downshift.loop", 0, 9, 5, "", names: ["1/16", "1/8T", "1/8", "1/4", "1/2", "1 BAR", "2 BARS", "4 BARS", "8 BARS", "ALL"])
    a("downshift.smooth", 0, 500, 10, "ms"); a("downshift.smoothmode", 0, 3, 1, "", names: ["PERC", "SUSTAIN", "SWELL", "FX"])
    a("downshift.bandlow", 20, 20_000, 20, "Hz", log: true); a("downshift.bandhigh", 20, 20_000, 20_000, "Hz", log: true)
    a("downshift.bandsolo", 0, 1, 0, "on"); a("downshift.mix", 0, 100, 100, "%")
    let fades = ["FAST", "1/16", "1/8", "1/4", "1/2", "1 BAR", "2 BARS", "4 BARS", "8 BARS", "16 BARS"]
    a("downshift.fadein", 0, 9, 0, "", names: fades); a("downshift.fadeout", 0, 9, 0, "", names: fades)
    a("swing.grid", 0, 1, 1, "", names: ["1/8", "1/16"]); a("swing.amount", 50, 80, 62, "%"); a("swing.mode", 0, 1, 0, "", names: ["STRETCH", "TAPE"])
    a("swing.grain", 15, 120, 40, "ms"); a("swing.mix", 0, 100, 100, "%")
    return t
}
for name in LaneFaces.names {
    guard let d = LaneFaces.make(name), let fed = d as? FaceFed else { check(false, name + " has no face"); continue }
    let f = FaceFeed(); feed(f.history, face: "LANES"); fed.feed = f
    let p = laneParams()
    exercise(name, d, p, target: { L in
        var sc = FaceScene()
        return d.draw(&sc, graph: L.graph, k: L.k, p: p, picked: nil)[0].at
    }, allowsNoPoint: false)
    var sc = FaceScene()
    let nodes = d.draw(&sc, graph: CGRect(x: 17, y: 31, width: 892, height: 463), k: 1, p: p, picked: nil)
    check(nodes.count == 2 && nodes[1].dragX.map(p.has) ?? nodes[1].dragY.map(p.has) ?? false, name + ": the lower point drags a setting it has")
    for id in d.settings(0, p) { check(p.has(id), name + ": setting \(id) is one of the plug-in's parameters") }
}

// Actual pitch/meter faces (these fixtures are injected only in the Linux test).
do {
    let h = PitchFaceHistory(count: 4, channels: 2, stride: 4)
    h.push(version: 0, values: [60,64])
    check(h.samples.allSatisfy { $0.allSatisfy(\.isNaN) }, "pitch history starts empty")
    h.push(version: 4, values: [60,64])
    h.push(version: 5, values: [61,65])
    check(h.samples.last == [60,64], "pitch history does not advance on drawing alone")
    h.push(version: 16, values: [62,66])
    check(h.samples[1].allSatisfy(\.isNaN) && h.samples[2].allSatisfy(\.isNaN) && h.samples.last == [62,66], "pitch history records elapsed audio and does not invent missing notes")
    let sung = VoicePitchFace.voiceValues([60.25,0.2,0,72,64,67,-1,0], shape:true)
    check(sung[0] == 60.25 && sung[1] == 72 && sung[2] == 64 && sung[3] == 67 && sung[4].isNaN && sung[5].isNaN, "shapeshift uses actual meter pitch, disabled/quiet voices blank")
    check(VoicePitchFace.voiceValues([60,0,0,72,64,67,-1,0],shape:true).allSatisfy(\.isNaN), "silence draws no pitch")
    let grouped = VoicePitchFace.runs([[60.1],[60.2],[.nan],[61.1],[61.25],[62.1]],voice:0)
    check(grouped.count == 3 && grouped[0].first == 0 && grouped[0].last == 1 && grouped[1].first == 3 && grouped[2].pitch == 62,
          "voice roll groups real consecutive pitch samples and never bridges silence")
    let p = TestParams()
    p.p["ph.freeze"] = .init(lo:0,hi:1,v:0,unit:"on")
    p.p["ph.decay"] = .init(lo:0,hi:20000,v:3000,unit:"ms")
    let d = PhantomFace(), e = NativeFaceEngine(design:d)
    e.reduceMotion = true
    let s = e.scene(idle,p)
    check(s.texts.contains { $0.text == "Live" } && s.texts.contains { $0.text == "3.0 s" && $0.at.x == idle.width/2 }, "phantom live status and centered decay")
    p.p["ph.decay"]?.v = 0
    let empty = e.scene(idle,p)
    check(empty.texts.contains { $0.text == "Decay off · 0 ms" } &&
          empty.texts.contains { $0.text.contains("Waiting for audio") },
          "phantom default decay is off and an empty input is explicit")
    p.p["ph.decay"]?.v = 3000
    if let (r,id) = s.toggleKeys.first {
        let pt = CGPoint(x:r.midX,y:r.midY)
        _ = e.press(pt,size:idle,p:p,time:0)
        let ev = e.release(pt,size:idle,p:p)
        check(id == "ph.freeze" && ev == [.begin(id),.setValue(id,1),.end(id)], "phantom top-right Hold performs one real parameter edit")
        p.p[id]?.v = 1
        check(e.scene(idle,p).texts.contains {$0.text == "Hold"}, "phantom reflects the actual frozen state")
    } else { check(false,"phantom top-right switch") }
    let f = FaceFeed(); d.feed = f
    check(f.spectrum.stereoEnergy, "phantom explicitly measures stereo energy")
    let sceneWithoutHeld = e.scene(idle,p)
    check(sceneWithoutHeld.texts.contains {$0.text.contains("No spectrum captured")}, "phantom freeze with no input does not invent held audio")
    // A wide stereo source must not disappear through L+R cancellation.
    let audio = (0..<9600).map { i in Float(sin(2*Double.pi*220*Double(i/2)/48000))*0.15 * (i % 2 == 0 ? 1 : -1) }
    let mono = FaceSpectrum()
    audio.withUnsafeBufferPointer { b in mono.push(b.baseAddress!,count:4800) }
    check(!mono.hasSound, "test input is genuinely opposite polarity")
    // Real magnitude calibration: independent L/R FFT powers, hard-pan −3 dB vs stereo.
    for balance: Float in [1, -1, 0] {
        let analyzer = FaceSpectrum(); analyzer.stereoEnergy = true
        let binTone = (0..<4096).map { i in Float(sin(2*Double.pi*40*Double(i/2)/2048)) * (i % 2 == 0 ? 1 : balance) }
        binTone.withUnsafeBufferPointer { b in analyzer.push(b.baseAddress!,count:2048) }
        let peak = analyzer.db.max()!
        let target: Float = balance == 0 ? -3.01 : 0
        check(abs(peak-target) < 1.0, "phantom calibrated stereo input (right gain \(balance))")
    }
    for _ in 0..<40 {
        audio.withUnsafeBufferPointer { b in
            f.spectrum.push(b.baseAddress!,count:4800)
            f.history.push(input:b.baseAddress,inputPairs:4800,output:b.baseAddress,outputPairs:4800)
        }
        _ = e.scene(idle,p)
    }
    let liveScene = e.scene(idle,p)
    check(liveScene.shapes.layers.contains { $0.lines.contains { $0.count == 56 } } &&
          !liveScene.texts.contains {$0.text.contains("No spectrum captured")},
          "phantom draws real input through anti-phase stereo, not mono cancellation")
    f.meters = Array(repeating:-40,count:57); f.meters[56] = 1
    let scene = e.scene(idle,p)
    check(scene.shapes.layers.contains { !$0.strips.isEmpty }, "phantom renders DSP held-spectrum envelope")
    check(scene.shapes.layers.contains { $0.lines.contains { $0.count == 56 } }, "phantom uses real blue spectral waterfall traces")
    try! JSONSerialization.data(withJSONObject:json(scene,idle)).write(to:URL(fileURLWithPath:"\(outDir)/PHANTOM-hold.json"))
    check(!d.updateInputActivity(received:false,seconds:0.1) &&
          d.updateInputActivity(received:false,seconds:0.4), "phantom detects a genuinely stopped input tap")
    let stopped = e.scene(idle,p)
    check(stopped.shapes.layers.contains { !$0.strips.isEmpty },
          "phantom keeps valid frozen data when the live tap stops")
    p.p["ph.freeze"]?.v = 0
    let released = e.scene(idle,p)
    check(!released.shapes.layers.contains { !$0.strips.isEmpty } &&
          released.texts.contains { $0.text.contains("Waiting for audio") },
          "phantom discards stale live and released-held traces, without fabricating samples")
    check(d.updateInputActivity(received:true,seconds:0.02), "phantom resumes on fresh input")
    // SHAPESHIFT still uses its voice-selectable contextual graph. PITCHLINE has a
    // separate direct-control face, usable even without a recorded or currently sung note.
    let shapeFace = VoicePitchFace(shape: true), shapeFeed = FaceFeed()
    shapeFace.feed = shapeFeed
    let shapeUI = NativeFaceEngine(design: shapeFace)
    shapeUI.reduceMotion = true
    let shapeEmpty = shapeUI.scene(idle,p)
    check(shapeEmpty.texts.contains { $0.text == "Waiting for audio" }, "voice face explains silence")
    if let label = shapeEmpty.texts.first(where: { $0.text == "Lead" }) {
        _ = shapeUI.press(label.at,size:idle,p:p,time:0)
        _ = shapeUI.release(label.at,size:idle,p:p)
        check(shapeUI.hudIndex == 0, "voice controls open from legend before input")
    } else { check(false,"voice controls legend visible") }
    shapeFeed.meters = [0,0.2,0,0,0,0,0,0]
    check(shapeUI.scene(idle,p).texts.contains { $0.text == "Waiting for a stable pitch" }, "voice face explains unpitched audio")

    let pp = TestParams()
    for (id, hi, names) in [
        ("root", 11.0, ["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"]),
        ("scale", 1.0, ["Major","Double Harmonic Minor"]),
        ("style", 1.0, ["Modern","Classic"]),
        ("mode", 2.0, ["Live","Low Latency","High Quality"]),
        ("range", 3.0, ["Soprano","Alto / Tenor","Low Male","Instrument"])] {
        pp.p["pitchline." + id] = .init(lo:0,hi:hi,v:id == "style" ? 0 : hi,unit:"",names:names)
    }
    for id in ["speed","amount","humanize","flex","vibrato","detune","transpose","formant","mix"] {
        pp.p["pitchline." + id] = .init(lo:0,hi:100,v:50,unit:"%")
    }
    for id in ["learn","songkey","formanton"] + (0..<12).map({ "bypass\($0)" }) {
        pp.p["pitchline." + id] = .init(lo:0,hi:1,v:id == "formanton" ? 1 : 0,unit:"on")
    }
    let pitchFace = VoicePitchFace(shape:false), pitchFeed = FaceFeed()
    pitchFace.feed = pitchFeed
    let pitchUI = NativeFaceEngine(design:pitchFace)
    pitchUI.reduceMotion = true
    for size in [open, CGSize(width:460,height:300), CGSize(width:320,height:150)] {
        let basic = pitchUI.scene(size,pp)
        check(basic.texts.contains {$0.text == "Waiting for audio"} && pitchUI.hudIndex == nil && pitchUI.nodes.isEmpty,
              "PITCHLINE basic controls are visible without a selected note or a live signal")
        let basicIDs = Set(basic.controlKeys.map { $0.1.id } + basic.choiceKeys.map { $0.1 } + basic.toggleKeys.map { $0.1 })
        let essentials = ["root","scale","style","mode","range","speed","amount","humanize","flex","formant","mix","formanton","songkey","learn"]
        check(Set(essentials.map { "pitchline." + $0 }).isSubset(of: basicIDs),
              "PITCHLINE essentials are directly exposed on the basic face")
        check(basic.texts.contains {$0.text == "Double Harmonic Minor"} && basic.texts.contains {$0.text == "High Quality"},
              "PITCHLINE full long choices remain legible text and open real menus")
        var all = Set<String>()
        for advanced in [false, true] {
            let scene = pitchUI.scene(size,pp)
            let rectangles = scene.controlKeys.map { $0.0 } + scene.choiceKeys.map { $0.0 } + scene.toggleKeys.map { $0.0 } + scene.localKeys.map { $0.0 }
            let frame = CGRect(origin: .zero, size: size)
            check(rectangles.allSatisfy { frame.contains($0) }, "PITCHLINE every direct control fits the window")
            for i in rectangles.indices {
                check(!rectangles.dropFirst(i + 1).contains(where: { $0.intersection(rectangles[i]).width > 0.001 && $0.intersection(rectangles[i]).height > 0.001 }),
                      "PITCHLINE distinct hit areas")
            }
            for (r, ctl) in scene.controlKeys {
                all.insert(ctl.id)
                let pt = CGPoint(x:r.midX,y:r.midY)
                check(pitchUI.press(pt,size:size,p:pp,time:1).contains(.begin(ctl.id)), "PITCHLINE real knob begins " + ctl.id)
                let drag = CGPoint(x:pt.x,y:pt.y-5)
                check(pitchUI.move(drag,size:size,p:pp).contains { if case .set(let id,let value) = $0 { return id == ctl.id && value > pp.norm(id) }; return false },
                    "PITCHLINE knob moves real parameter " + ctl.id)
                check(pitchUI.release(drag,size:size,p:pp).contains(.end(ctl.id)), "PITCHLINE one undoable gesture " + ctl.id)
            }
            for (r, id) in scene.choiceKeys {
                all.insert(id)
                check(pitchUI.menuKeys(size,pp).contains {$0.kind == .choice(id) && $0.rect == r}, "PITCHLINE direct native menu " + id)
            }
            for (r, id) in scene.toggleKeys {
                all.insert(id)
                let pt = CGPoint(x:r.midX,y:r.midY)
                _ = pitchUI.press(pt,size:size,p:pp,time:3)
                check(pitchUI.release(pt,size:size,p:pp).contains(.setValue(id,pp.on(id) ? 0 : 1)), "PITCHLINE real toggle " + id)
            }
            let access = Set(pitchUI.accessTargets(size,pp,texts:scene.texts).map(\.key))
            for id in (scene.controlKeys.map {$0.1.id} + scene.toggleKeys.map {$0.1}) {
                check(access.contains("parameter:" + id), "PITCHLINE direct accessible " + id)
            }
            guard let key = scene.texts.first(where: {$0.text == (advanced ? "Basic controls" : "More controls")}) else {
                check(false, "PITCHLINE missing separate advanced key"); continue
            }
            _ = pitchUI.press(key.at,size:size,p:pp,time:4); _ = pitchUI.release(key.at,size:size,p:pp)
            check(pitchUI.hudIndex == nil, "PITCHLINE extra controls do not open a note HUD")
        }
        check(all == Set(pp.p.keys), "All 29 PITCHLINE parameters available between Basic and More")
    }
    // Classic makes the real DSP use Live, and does not apply Modern-only formant/flex.
    pp.p["pitchline.style"]?.v = 1
    let classicFace = pitchUI.scene(open,pp)
    check(classicFace.texts.contains {$0.text == "LIVE · Classic"} &&
          !classicFace.controlKeys.contains {$0.1.id == "pitchline.formant" || $0.1.id == "pitchline.flex"},
          "PITCHLINE Classic exposes the actual active DSP mode without changing the saved modern controls")
    pp.p["pitchline.style"]?.v = 0
    let basicBlock = [Float](repeating:0.2,count:4800)
    pitchFeed.meters = [0,-1,0,0.2,0,0,0,0]
    check(pitchUI.scene(open,pp).texts.contains {$0.text == "Waiting for a stable pitch"}, "PITCHLINE unpitched input does not fake a detected note")
    let before = pitchUI.scene(open,pp).controlKeys.map {$0.0}
    for _ in 0..<8 {
        // Distinct input (C4), intended target (C♯4), actual output (D4) proves the latter
        // is read from the output detector, not fabricated from its intended target.
        pitchFeed.meters = [60.1,61,0,0.2,0,0,62.1,0.2]
        basicBlock.withUnsafeBufferPointer { b in pitchFeed.history.push(input:b.baseAddress,inputPairs:2400,output:b.baseAddress,outputPairs:2400) }
        _ = pitchUI.scene(open,pp)
    }
    let pitchLive = pitchUI.scene(open,pp)
    check(["C4","C♯4","D4"].allSatisfy { note in pitchLive.texts.contains {$0.text == note} },
          "PITCHLINE input, intended target and actual wet note readouts are independent")
    check(pitchLive.shapes.layers.contains {$0.paint == FaceInk.rgb(58,229,130) && !$0.lines.isEmpty} && before == pitchLive.controlKeys.map {$0.0},
          "PITCHLINE real green output trace updates without moving its basic controls")
    try! JSONSerialization.data(withJSONObject:json(pitchLive,open)).write(to:URL(fileURLWithPath:"\(outDir)/PITCHLINE-basic.json"))
    check(pitchFace.updateInputActivity(received:false,seconds:0.5) && pitchUI.scene(open,pp).texts.contains {$0.text == "Waiting for audio"},
          "PITCHLINE stopped input clears measured notes without changing controls")
    let voice = VoicePitchFace(shape:true)
    let vf = FaceFeed()
    voice.feed = vf
    let ve = NativeFaceEngine(design:voice)
    ve.reduceMotion = true
    let block = [Float](repeating:0.2,count:4800)
    // Meter fixtures, not app-generated notes: audio time advances one column per update.
    for i in 0..<120 {
        let n = Float([57,59,60,64,62,60,57,59,62][i*9/120]) + Float(sin(Double(i)*0.9))*0.16
        vf.meters = [n-5,0.2,0,n,n+4,n+7,-1,0]
        block.withUnsafeBufferPointer { b in vf.history.push(input:b.baseAddress,inputPairs:2400,output:b.baseAddress,outputPairs:2400) }
        _ = ve.scene(idle,p)
    }
    let v = ve.scene(idle,p)
    let lead = v.shapes.layers.filter {$0.paint == FaceInk.rgb(255,127,28).alpha(0.84) && !$0.rects.isEmpty}
    check(v.texts.contains {$0.text == "Voice 4"} && lead.count > 2, "shapeshift real contiguous lead blocks and four harmony labels")
    check(v.shapes.layers.contains { $0.lines.contains { $0.count > 30 } }, "shapeshift pitch trace follows measured samples")
    if let r = lead.last?.rects.first {
        let at = CGPoint(x:r.midX,y:r.midY)
        _ = ve.press(at,size:idle,p:p,time:0)
        _ = ve.release(at,size:idle,p:p)
        check(ve.hudIndex == 0, "touching a real lead block opens contextual lead controls")
        _ = ve.scene(idle,p)
        check(ve.design.hud(0,p).controls.first?.id == "shape.pitch", "lead contextual card edits real pitch parameter")
    } else { check(false,"lead note blocks available for touch") }
    try! JSONSerialization.data(withJSONObject:json(ve.scene(open,p),open)).write(to:URL(fileURLWithPath:"\(outDir)/SHAPESHIFT-live.json"))
    let stableVoice = steadyHUD(ve, p, open)
    // Change detected pitches and advance the scrolling note history beyond its original range.
    for _ in 0..<10 {
        vf.meters = [83, 0.3, 0, 86, 91, 93, 95, 97]
        block.withUnsafeBufferPointer { b in vf.history.push(input:b.baseAddress,inputPairs:2400,output:b.baseAddress,outputPairs:2400) }
        _ = ve.scene(open, p)
    }
    check(steadyHUD(ve, p, open) == stableVoice, "SHAPESHIFT: measured notes scroll without moving or resizing selected voice HUD")
    // If the rack sleeps or playback stops, its last meters must not remain a live note.
    check(!voice.updateInputActivity(received:false,seconds:0.2), "voice history tolerates a brief missed display frame")
    check(voice.updateInputActivity(received:false,seconds:0.4), "voice clears stale pitch when actual input tap stops")
    check(steadyHUD(ve, p, open) == stableVoice, "SHAPESHIFT: disappearing note cannot move or resize selected voice HUD")
    check(ve.scene(idle,p).texts.contains { $0.text == "Waiting for audio" }, "voice no longer treats stale meter as active")
    check(!voice.updateInputActivity(received:false,seconds:0.5), "voice idle does not trigger repeat redraws")
    check(voice.updateInputActivity(received:true,seconds:0.01), "voice resumes from real input")
}

// Utility faces: actual stereo samples, actual parameter gestures, one-shot route and alignment keys.
do {
    let names = UtilityFaces.names
    let p = params("OFFSET")
    func a(_ id: String, _ lo: Double, _ hi: Double, _ v: Double, _ u: String = "", names: [String]? = nil) {
        p.p[id] = .init(lo: lo, hi: hi, v: v, unit: u, names: names)
    }
    a("trim.input",-24,24,0,"dB"); a("trim.output",-24,24,0,"dB"); a("trim.pan",-1,1,0)
    for id in ["trim.phaseL","trim.phaseR","trim.swap","trim.mono","ls.invert","im.bypass","test.replace","outpost.invert"] { a(id,0,1,0,"on") }
    a("ls.delay",-10,10,0,"ms"); a("ls.rotate",-90,90,0)
    a("test.frequency",20,20000,440,"Hz"); a("test.level",-60,0,-18,"dB"); a("test.shape",0,3,0,names:["SINE","SQUARE","WHITE","PINK"])
    a("outpost.send",0,6,0,names:(0..<7).map { "Pair \($0+1)" }); a("outpost.return",0,7,1,names:(0..<8).map { "Pair \($0+1)" })
    a("outpost.sendlevel",-24,12,0,"dB"); a("outpost.returnlevel",-24,24,0,"dB"); a("outpost.latency",0,19200,512); a("outpost.mix",0,100,100,"%")
    // Synthetic bursts are a test fixture only; production scenes display their actual taps.
    let input: [Float] = (0..<24000).flatMap { i in
        let envelope = Float(exp(-Double(i % 3000) / 700))
        return [0.45 * envelope * sin(Float(i)*0.13), 0.38 * envelope * sin(Float(i)*0.11)]
    }
    let output = input.map { $0*1.5 }
    for name in names {
        guard let d = UtilityFaces.make(name) else { check(false, name + " native utility factory"); continue }
        let f = FaceFeed(); d.feed = f
        input.withUnsafeBufferPointer { a in output.withUnsafeBufferPointer { b in
            _ = d.samples.push(input:a.baseAddress!,inputPairs:input.count/2,output:b.baseAddress!,outputPairs:output.count/2)
        } }
        check(d.samples.samples(output:false,right:true,count:2) == [input[input.count-3],input[input.count-1]],name+": stereo history retains real right samples")
        check(d.samples.samples(output:true,right:false,count:2) == [output[output.count-4],output[output.count-2]],name+": output history is independent")
        if d.kind == .lockstep {
            d.samples.key = stride(from:0,to:input.count,by:2).map { input[$0] }
            d.samples.track = stride(from:0,to:input.count,by:2).map { input[$0] }
            d.samples.keyName = "Kick"; f.meters = [0.95,1]
        }
        if d.kind == .direction {
            f.output.correlation = 0.71; f.output.balance = 0.2
            for i in 0..<160 { d.samples.recordCorrelation(0.7+0.1*sin(Float(i)*0.22)) }
        }
        let engine = NativeFaceEngine(design:d); engine.reduceMotion = true
        let size = CGSize(width:926,height:620)
        let scene = engine.scene(size,p)
        check(!scene.texts.isEmpty && !engine.nodes.isEmpty,name+": native graph and nodes")
        save(engine,p,name.replacingOccurrences(of:"/",with:"-")+"-utility-idle")
        let node=engine.nodes[0]
        _ = engine.press(node.at,size:size,p:p,time:1); _ = engine.release(node.at,size:size,p:p)
        engine.step(1); _ = engine.scene(size,p)
        check(engine.hudIndex == 0 && engine.layout(size).strip.height > 0,name+": selects first node and opens its HUD")
        if let ctl = d.hud(0,p).controls.first, let hit = engine.hits.first(where: { if case .ctl(let c) = $0.1 { return c.id == ctl.id }; return false }) {
            let at = CGPoint(x:hit.0.midX,y:hit.0.midY)
            let to = CGPoint(x:at.x+20,y:at.y-20)
            check(engine.press(at,size:size,p:p,time:2).contains(.begin(ctl.id)),name+": begins actual HUD parameter gesture")
            check(engine.move(to,size:size,p:p).contains { if case .set(let id,_) = $0 { return id == ctl.id }; return false },name+": HUD parameter gesture emits real change")
            check(engine.release(to,size:size,p:p).contains(.end(ctl.id)),name+": HUD parameter gesture closes undo step")
        } else { check(false,name+": no first HUD control hit target") }
        save(engine,p,name.replacingOccurrences(of:"/",with:"-")+"-utility-open")
        for i in 0...(d.kind == .gain || d.kind == .offset || d.kind == .route ? 1 : 0) {
            let hud=d.hud(i,p)
            for ctl in hud.controls+hud.more { check(p.has(ctl.id),name+": real parameter \(ctl.id)") }
        }
        if d.kind == .lockstep || d.kind == .route {
            engine.dismiss(); engine.step(1); _=engine.scene(size,p)
            let code=d.kind == .lockstep ? 1 : 2
            if let key=engine.hits.first(where: { if case .local(code) = $0.1 { return true }; return false })?.0 {
                let pt=CGPoint(x:key.midX,y:key.midY)
                _=engine.press(pt,size:size,p:p,time:3)
                check(engine.release(pt,size:size,p:p).contains(.act(d.kind == .lockstep ? "ANALYZE" : "PING",[:])),name+": invokes real action")
            } else { check(false,name+": action key absent") }
        }
        if d.kind == .lockstep { check(engine.menuKeys(size,p).contains { $0.kind == .choice("utility:key") },"LOCKSTEP: key track selector") }
        if d.kind == .direction { check(scene.scope != nil,"DIRECTION MIXER: actual output scope") }
        _=engine.scene(CGSize(width:540,height:300),p)
    }
}

print(bad == 0 ? "native faces: passed" : "native faces: \(bad) failed")
exit(bad == 0 ? 0 : 1)
