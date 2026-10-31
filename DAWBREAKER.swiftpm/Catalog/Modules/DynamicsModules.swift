// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DYNAMICS: PRESS · GLUE · FAST · GLOW · BANDPRESS · BRICK · TRANSIENT · SILENCE · SIBIL · DESK · MASTER
//
// Original Danger Audio designs in the spirit of classic 500-series dynamics: a VCA channel
// compressor, a bus compressor, a FET-style grabber, an optical leveller, a three-band,
// a brickwall limiter, a transient shaper, a gate, a de-esser, a console channel and a
// mastering chain. Gain reduction telemetry drives the GR meters on the faces.

/// Feed-forward gain computer shared by the compressors. Returns linear gain for an input level.
struct GainComputer {
    var thresholdDB: Float = -18
    var ratio: Float = 4
    var kneeDB: Float = 6
    var makeupLin: Float = 1
    @inline(__always) func gainDB(forLevelDB x: Float) -> Float {
        let over = x - thresholdDB
        if kneeDB > 0 && abs(over) <= kneeDB / 2 {
            let t = over + kneeDB / 2
            return -(1 - 1 / ratio) * t * t / (2 * kneeDB)
        }
        return over > 0 ? -(1 - 1 / ratio) * over : 0
    }
}

final class PressModule: ModuleBase {
    enum I { static let threshold = 0, ratio = 1, attack = 2, release = 3, knee = 4, makeup = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.press", displayName: "PRESS", subtitle: "VCA channel compressor", category: .dynamics,
        searchTags: ["compressor", "vca", "channel", "dynamics"],
        parameters: [.db("press.threshold", "THRESH", -60, 0, -18), .num("press.ratio", "RATIO", 1, 20, 4),
                     .ms("press.attack", "ATTACK", 0.1, 100, 10), .ms("press.release", "RELEASE", 10, 2000, 120),
                     .db("press.knee", "KNEE", 0, 24, 6), .db("press.makeup", "MAKEUP", 0, 24, 0)],
        dryWetIsCorrelated: true, make: { PressModule(descriptor: PressModule.descriptor) })
    private var env = DAWEnvelopeFollower()
    private var gc = GainComputer()
    private var gr: Float = 0
    override func update() {
        env.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 1000, sampleRate: sampleRate)
        gc.thresholdDB = p(I.threshold); gc.ratio = max(1, p(I.ratio)); gc.kneeDB = p(I.knee); gc.makeupLin = dbToLin(p(I.makeup))
    }
    override func reset() { super.reset(); env.reset() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        for i in 0..<b.frames {
            let level = env.process(max(abs(b.left[i]), abs(b.right[i])))
            let g = gc.gainDB(forLevelDB: linToDb(level))
            if -g > worst { worst = -g }
            let lin = dbToLin(g) * gc.makeupLin
            b.left[i] *= lin; b.right[i] *= lin
        }
        gainReductionDB = worst
    }
}

final class GlueModule: ModuleBase {
    enum I { static let threshold = 0, ratio = 1, attack = 2, release = 3, makeup = 4, mix = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.glue", displayName: "GLUE", subtitle: "Bus compressor", category: .dynamics,
        searchTags: ["bus", "compressor", "glue", "mix", "master"],
        parameters: [.db("glue.threshold", "THRESH", -40, 0, -12), .steps("glue.ratio", label: "RATIO", names: ["2:1", "4:1", "10:1"], defaultIndex: 1),
                     .steps("glue.attack", label: "ATTACK", names: ["0.1", "0.3", "1", "3", "10", "30"], defaultIndex: 4),
                     .steps("glue.release", label: "RELEASE", names: ["0.1", "0.3", "0.6", "1.2", "AUTO"], defaultIndex: 4),
                     .db("glue.makeup", "MAKEUP", 0, 20, 0), .pct("glue.mix", "MIX", 100)],
        dryWetIsCorrelated: true, make: { GlueModule(descriptor: GlueModule.descriptor) })
    private var envFast = DAWEnvelopeFollower(), envSlow = DAWEnvelopeFollower()
    private var gc = GainComputer()
    private var auto = false
    override func update() {
        let attacks = [0.0001, 0.0003, 0.001, 0.003, 0.01, 0.03]
        let releases = [0.1, 0.3, 0.6, 1.2, 0.3]
        auto = step(I.release) == 4
        envFast.set(attack: attacks[step(I.attack)], release: releases[step(I.release)], sampleRate: sampleRate)
        envSlow.set(attack: attacks[step(I.attack)], release: 2.5, sampleRate: sampleRate)
        gc.thresholdDB = p(I.threshold); gc.ratio = [2, 4, 10][step(I.ratio)]; gc.kneeDB = 8; gc.makeupLin = dbToLin(p(I.makeup))
    }
    override func reset() { super.reset(); envFast.reset(); envSlow.reset() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        let mix = p(I.mix) / 100
        for i in 0..<b.frames {
            let x = max(abs(b.left[i]), abs(b.right[i]))
            var level = envFast.processSquared(x)
            if auto { level = max(level, envSlow.processSquared(x)) }
            let g = gc.gainDB(forLevelDB: linToDb(level))
            if -g > worst { worst = -g }
            let lin = dbToLin(g) * gc.makeupLin
            b.left[i] = lerp(b.left[i], b.left[i] * lin, mix)
            b.right[i] = lerp(b.right[i], b.right[i] * lin, mix)
        }
        gainReductionDB = worst
    }
}

final class FastModule: ModuleBase {
    enum I { static let input = 0, output = 1, attack = 2, release = 3, ratio = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.fast", displayName: "FAST", subtitle: "FET grabber", category: .dynamics,
        searchTags: ["fet", "compressor", "fast", "drums", "vocal", "all buttons"],
        parameters: [.db("fast.input", "INPUT", -20, 30, 0), .db("fast.output", "OUTPUT", -20, 20, 0),
                     .num("fast.attack", "ATTACK", 1, 7, 4), .num("fast.release", "RELEASE", 1, 7, 4),
                     .steps("fast.ratio", label: "RATIO", names: ["4", "8", "12", "20", "ALL"], defaultIndex: 0)],
        dryWetIsCorrelated: true, make: { FastModule(descriptor: FastModule.descriptor) })
    private var env = DAWEnvelopeFollower()
    private var gc = GainComputer()
    private var inGain: Float = 1, outGain: Float = 1, all = false
    override func update() {
        // 1 = slowest … 7 = fastest, like the knobs it is modelled after.
        let a = 0.0008 * pow(0.02 / 0.0008, Double(p(I.attack) - 1) / 6)
        let r = 1.1 * pow(0.05 / 1.1, Double(p(I.release) - 1) / 6)
        env.set(attack: a, release: r, sampleRate: sampleRate)
        all = step(I.ratio) == 4
        gc.thresholdDB = -12; gc.ratio = [4, 8, 12, 20, 20][step(I.ratio)]; gc.kneeDB = all ? 0 : 3
        inGain = dbToLin(p(I.input)); outGain = dbToLin(p(I.output))
    }
    override func reset() { super.reset(); env.reset() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        for i in 0..<b.frames {
            var l = b.left[i] * inGain, r = b.right[i] * inGain
            let level = env.process(max(abs(l), abs(r)))
            var g = gc.gainDB(forLevelDB: linToDb(level))
            if all { g *= 1.3 }
            if -g > worst { worst = -g }
            let lin = dbToLin(g)
            l *= lin; r *= lin
            // FET colour: a little tanh on the way out.
            b.left[i] = Shaper.tanhFast(l * 0.9) * 1.1 * outGain
            b.right[i] = Shaper.tanhFast(r * 0.9) * 1.1 * outGain
        }
        gainReductionDB = worst
    }
}

final class GlowModule: ModuleBase {
    enum I { static let gain = 0, peak = 1, mode = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.glow", displayName: "GLOW", subtitle: "Optical leveller", category: .dynamics,
        searchTags: ["opto", "optical", "leveller", "vocal", "bass", "smooth"],
        parameters: [.num("glow.gain", "GAIN", 0, 100, 50), .num("glow.peak", "PEAK REDUCTION", 0, 100, 40),
                     .steps("glow.mode", label: "MODE", names: ["COMPRESS", "LIMIT"], defaultIndex: 0)],
        dryWetIsCorrelated: true, make: { GlowModule(descriptor: GlowModule.descriptor) })
    private var env = DAWEnvelopeFollower()
    private var cell: Float = 0        // the photocell's slow memory
    private var gc = GainComputer()
    private var makeup: Float = 1
    override func update() {
        env.set(attack: 0.01, release: 0.06, sampleRate: sampleRate)
        gc.thresholdDB = -40 + (1 - p(I.peak) / 100) * 40
        gc.ratio = step(I.mode) == 0 ? 3 : 12
        gc.kneeDB = 12
        makeup = dbToLin(p(I.gain) / 100 * 30 - 10)
    }
    override func reset() { super.reset(); env.reset(); cell = 0 }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        // Optical release: fast at first, then slow (two time constants on the cell).
        let slow = Float(exp(-1 / (1.5 * sampleRate))), fast = Float(exp(-1 / (0.08 * sampleRate)))
        for i in 0..<b.frames {
            let level = env.process(max(abs(b.left[i]), abs(b.right[i])))
            let want = -gc.gainDB(forLevelDB: linToDb(level))
            if want > cell { cell = want + fast * (cell - want) } else { cell = want + (cell > 3 ? slow : fast) * (cell - want) }
            if cell > worst { worst = cell }
            let lin = dbToLin(-cell) * makeup
            b.left[i] *= lin; b.right[i] *= lin
        }
        gainReductionDB = worst
    }
}

final class BandPressModule: ModuleBase {
    enum I { static let lowX = 0, highX = 1, lowT = 2, midT = 3, highT = 4, ratio = 5, release = 6, output = 7 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.bandpress", displayName: "BANDPRESS", subtitle: "Three-band compressor", category: .dynamics,
        searchTags: ["multiband", "three band", "compressor", "mastering"],
        parameters: [.hz("bandpress.lowx", "LOW X", 40, 1000, 150), .hz("bandpress.highx", "HIGH X", 1000, 12000, 3000),
                     .db("bandpress.lowt", "LOW", -40, 0, -14), .db("bandpress.midt", "MID", -40, 0, -14), .db("bandpress.hight", "HIGH", -40, 0, -14),
                     .num("bandpress.ratio", "RATIO", 1, 10, 3), .ms("bandpress.release", "RELEASE", 20, 1000, 150), .db("bandpress.output", "OUTPUT", -12, 12, 0)],
        dryWetIsCorrelated: true, make: { BandPressModule(descriptor: BandPressModule.descriptor) })
    private var lowLP = DAWStereoBiquad(), lowLP2 = DAWStereoBiquad(), highHP = DAWStereoBiquad(), highHP2 = DAWStereoBiquad()
    private var envs = [DAWEnvelopeFollower(), DAWEnvelopeFollower(), DAWEnvelopeFollower()]
    private var gcs = [GainComputer(), GainComputer(), GainComputer()]
    private var out: Float = 1
    override func update() {
        lowLP.set(.lowpass, frequency: Double(p(I.lowX)), q: 0.707, sampleRate: sampleRate); lowLP2 = lowLP
        highHP.set(.highpass, frequency: Double(p(I.highX)), q: 0.707, sampleRate: sampleRate); highHP2 = highHP
        for k in 0..<3 {
            envs[k].set(attack: 0.005, release: Double(p(I.release)) / 1000, sampleRate: sampleRate)
            gcs[k].thresholdDB = p([I.lowT, I.midT, I.highT][k]); gcs[k].ratio = p(I.ratio); gcs[k].kneeDB = 6
        }
        out = dbToLin(p(I.output))
    }
    override func reset() { super.reset(); lowLP.reset(); lowLP2.reset(); highHP.reset(); highHP2.reset(); for k in 0..<3 { envs[k].reset() } }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            let lowL = lowLP2.l.process(lowLP.l.process(l)), lowR = lowLP2.r.process(lowLP.r.process(r))
            let highL = highHP2.l.process(highHP.l.process(l)), highR = highHP2.r.process(highHP.r.process(r))
            let midL = l - lowL - highL, midR = r - lowR - highR
            var ol: Float = 0, orr: Float = 0
            // No arrays here: three bands, written out (nothing may allocate on the audio thread).
            let g0 = gcs[0].gainDB(forLevelDB: linToDb(envs[0].process(max(abs(lowL), abs(lowR)))))
            let g1 = gcs[1].gainDB(forLevelDB: linToDb(envs[1].process(max(abs(midL), abs(midR)))))
            let g2 = gcs[2].gainDB(forLevelDB: linToDb(envs[2].process(max(abs(highL), abs(highR)))))
            worst = max(worst, -g0, -g1, -g2)
            ol = lowL * dbToLin(g0) + midL * dbToLin(g1) + highL * dbToLin(g2)
            orr = lowR * dbToLin(g0) + midR * dbToLin(g1) + highR * dbToLin(g2)
            b.left[i] = ol * out; b.right[i] = orr * out
        }
        gainReductionDB = worst
    }
}

final class BrickModule: ModuleBase {
    enum I { static let ceiling = 0, gain = 1, release = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.brick", displayName: "BRICK", subtitle: "Brickwall limiter", category: .dynamics,
        searchTags: ["limiter", "brickwall", "ceiling", "master", "loud"],
        parameters: [.db("brick.ceiling", "CEILING", -12, 0, -0.3), .db("brick.gain", "GAIN", 0, 24, 0), .ms("brick.release", "RELEASE", 10, 1000, 80)],
        dryWetIsCorrelated: true, make: { BrickModule(descriptor: BrickModule.descriptor) })
    override var latencySamples: Int { lookahead }
    private var lookahead = 64
    private let dl = DelayLine(), dr = DelayLine()
    private var gainEnv: Float = 1
    private var releaseCoef: Float = 0
    private var ceiling: Float = 1, gain: Float = 1
    private var peakWindow: [Float] = []
    private var pw = 0
    override func setup() {
        lookahead = Int(sampleRate * 0.0015)
        dl.prepare(maxSeconds: 0.01, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.01, sampleRate: sampleRate)
        peakWindow = [Float](repeating: 0, count: lookahead + 1)
    }
    override func update() {
        ceiling = dbToLin(p(I.ceiling)); gain = dbToLin(p(I.gain))
        releaseCoef = Float(exp(-1 / (Double(p(I.release)) / 1000 * sampleRate)))
    }
    override func reset() { super.reset(); dl.reset(); dr.reset(); gainEnv = 1; for i in peakWindow.indices { peakWindow[i] = 0 } }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        let n = peakWindow.count
        for i in 0..<b.frames {
            let l = b.left[i] * gain, r = b.right[i] * gain
            let pk = max(abs(l), abs(r))
            peakWindow[pw] = pk; pw += 1; if pw >= n { pw = 0 }
            // The gain needed for the loudest sample inside the lookahead window.
            var m: Float = 0
            for k in 0..<n where peakWindow[k] > m { m = peakWindow[k] }
            let need = m > ceiling ? ceiling / m : 1
            if need < gainEnv { gainEnv = need } else { gainEnv = need + releaseCoef * (gainEnv - need) }
            dl.push(l); dr.push(r)
            let ol = dl.readInt(lookahead) * gainEnv, orr = dr.readInt(lookahead) * gainEnv
            b.left[i] = max(-ceiling, min(ceiling, ol)); b.right[i] = max(-ceiling, min(ceiling, orr))
            let red = -linToDb(gainEnv)
            if red > worst { worst = red }
        }
        gainReductionDB = worst
    }
}

final class TransientModule: ModuleBase {
    enum I { static let attack = 0, sustain = 1, output = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.transient", displayName: "TRANSIENT", subtitle: "Transient shaper", category: .dynamics,
        searchTags: ["transient", "attack", "sustain", "drums", "punch"],
        parameters: [.pct("transient.attack", "ATTACK", 0, -100, 100), .pct("transient.sustain", "SUSTAIN", 0, -100, 100), .db("transient.output", "OUTPUT", -12, 12, 0)],
        dryWetIsCorrelated: true, make: { TransientModule(descriptor: TransientModule.descriptor) })
    private var fast = DAWEnvelopeFollower(), slow = DAWEnvelopeFollower()
    private var out: Float = 1
    override func update() {
        fast.set(attack: 0.0005, release: 0.03, sampleRate: sampleRate)
        slow.set(attack: 0.02, release: 0.3, sampleRate: sampleRate)
        out = dbToLin(p(I.output))
    }
    override func reset() { super.reset(); fast.reset(); slow.reset() }
    override func render(_ b: StereoBlock) {
        let a = p(I.attack) / 100, s = p(I.sustain) / 100
        var worst: Float = 0
        for i in 0..<b.frames {
            let x = max(abs(b.left[i]), abs(b.right[i]))
            let f = fast.process(x), sl = slow.process(x)
            let diff = linToDb(f + 1e-6) - linToDb(sl + 1e-6)   // + on attacks, − in the tail
            var g: Float = 0
            if diff > 0 { g = diff * a * 0.5 } else { g = -diff * s * 0.5 }
            if -g > worst { worst = -g }
            let lin = dbToLin(max(-24, min(24, g))) * out
            b.left[i] *= lin; b.right[i] *= lin
        }
        gainReductionDB = worst
    }
}

final class SilenceModule: ModuleBase {
    enum I { static let threshold = 0, range = 1, attack = 2, hold = 3, release = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.silence", displayName: "SILENCE", subtitle: "Gate / expander", category: .dynamics,
        searchTags: ["gate", "expander", "noise", "silence"],
        parameters: [.db("silence.threshold", "THRESH", -80, 0, -40), .db("silence.range", "RANGE", -80, 0, -60),
                     .ms("silence.attack", "ATTACK", 0.1, 50, 1), .ms("silence.hold", "HOLD", 1, 500, 30), .ms("silence.release", "RELEASE", 5, 1000, 100)],
        dryWetIsCorrelated: true, make: { SilenceModule(descriptor: SilenceModule.descriptor) })
    private var env = DAWEnvelopeFollower()
    private var g: Float = 0, holdLeft = 0, holdFrames = 0
    private var aCoef: Float = 0, rCoef: Float = 0, thr: Float = 0, floorLin: Float = 0
    override func update() {
        env.set(attack: 0.0002, release: 0.005, sampleRate: sampleRate)
        aCoef = Float(exp(-1 / (Double(p(I.attack)) / 1000 * sampleRate)))
        rCoef = Float(exp(-1 / (Double(p(I.release)) / 1000 * sampleRate)))
        holdFrames = Int(Double(p(I.hold)) / 1000 * sampleRate)
        thr = dbToLin(p(I.threshold)); floorLin = dbToLin(p(I.range))
    }
    override func reset() { super.reset(); env.reset(); g = 0 }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        for i in 0..<b.frames {
            let level = env.process(max(abs(b.left[i]), abs(b.right[i])))
            let open = level > thr
            if open { holdLeft = holdFrames }
            let target: Float = (open || holdLeft > 0) ? 1 : floorLin
            if holdLeft > 0 { holdLeft -= 1 }
            g = target > g ? target + aCoef * (g - target) : target + rCoef * (g - target)
            b.left[i] *= g; b.right[i] *= g
            let red = -linToDb(g)
            if red > worst { worst = red }
        }
        gainReductionDB = min(worst, 80)
    }
}

final class SibilModule: ModuleBase {
    enum I { static let frequency = 0, threshold = 1, range = 2, listen = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.sibil", displayName: "SIBIL", subtitle: "De-esser", category: .dynamics,
        searchTags: ["de-esser", "deesser", "sibilance", "vocal", "ess"],
        parameters: [.hz("sibil.frequency", "FREQ", 2000, 12000, 6500), .db("sibil.threshold", "THRESH", -60, 0, -30),
                     .db("sibil.range", "RANGE", -24, 0, -12), .toggle("sibil.listen", label: "LISTEN")],
        dryWetIsCorrelated: true, make: { SibilModule(descriptor: SibilModule.descriptor) })
    private var detect = DAWStereoBiquad(), band = DAWStereoBiquad()
    private var env = DAWEnvelopeFollower()
    private var thr: Float = 0, range: Float = 0
    override func update() {
        detect.set(.bandpass, frequency: Double(p(I.frequency)), q: 1.2, sampleRate: sampleRate)
        band.set(.peak, frequency: Double(p(I.frequency)), q: 1.2, gainDB: 0, sampleRate: sampleRate)
        env.set(attack: 0.0005, release: 0.04, sampleRate: sampleRate)
        thr = p(I.threshold); range = p(I.range)
    }
    override func reset() { super.reset(); detect.reset(); band.reset(); env.reset() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        let listen = on(I.listen)
        for i in 0..<b.frames {
            let dl = detect.l.process(b.left[i]), dr = detect.r.process(b.right[i])
            let level = linToDb(env.process(max(abs(dl), abs(dr))) + 1e-7)
            let over = max(0, level - thr)
            let cut = max(range, -over * 2)        // dB, negative
            if -cut > worst { worst = -cut }
            // Dynamic band cut: blend the bandpassed part scaled down.
            let k = 1 - dbToLin(cut)
            if listen { b.left[i] = dl * k; b.right[i] = dr * k }
            else { b.left[i] -= dl * k; b.right[i] -= dr * k }
        }
        gainReductionDB = worst
    }
}

final class DeskModule: ModuleBase {
    enum I { static let hpf = 0, drive = 1, comp = 2, output = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.desk", displayName: "DESK", subtitle: "Console channel: HPF, drive, comp", category: .dynamics,
        searchTags: ["console", "channel", "desk", "preamp", "hpf", "compressor"],
        parameters: [.hz("desk.hpf", "HPF", 20, 400, 60), .num("desk.drive", "DRIVE", 0, 10, 2), .num("desk.comp", "COMP", 0, 10, 3), .db("desk.output", "OUTPUT", -12, 12, 0)],
        dryWetIsCorrelated: true, make: { DeskModule(descriptor: DeskModule.descriptor) })
    private var hp = DAWStereoBiquad()
    private var env = DAWEnvelopeFollower()
    private var gc = GainComputer()
    private var drive: Float = 1, out: Float = 1
    override func update() {
        hp.set(.highpass, frequency: Double(p(I.hpf)), q: 0.707, sampleRate: sampleRate)
        env.set(attack: 0.003, release: 0.15, sampleRate: sampleRate)
        gc.thresholdDB = -6 - p(I.comp) * 3; gc.ratio = 2 + p(I.comp) * 0.4; gc.kneeDB = 10
        drive = 1 + p(I.drive) * 0.6; out = dbToLin(p(I.output))
    }
    override func reset() { super.reset(); hp.reset(); env.reset() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        let compOn = p(I.comp) > 0.01
        for i in 0..<b.frames {
            var l = hp.l.process(b.left[i]), r = hp.r.process(b.right[i])
            l = Shaper.tube(l * drive, bias: 0.08) / drive; r = Shaper.tube(r * drive, bias: 0.08) / drive
            if compOn {
                let level = env.process(max(abs(l), abs(r)))
                let g = gc.gainDB(forLevelDB: linToDb(level))
                if -g > worst { worst = -g }
                let lin = dbToLin(g); l *= lin; r *= lin
            }
            b.left[i] = l * out; b.right[i] = r * out
        }
        gainReductionDB = worst
    }
}

final class MasterModule: ModuleBase {
    enum I { static let glue = 0, width = 1, air = 2, ceiling = 3, loudness = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.master", displayName: "MASTER", subtitle: "Mastering chain: glue, width, air, limiter", category: .dynamics,
        searchTags: ["master", "mastering", "limiter", "loud", "chain", "final"],
        parameters: [.num("master.glue", "GLUE", 0, 10, 3), .pct("master.width", "WIDTH", 100, 0, 200), .db("master.air", "AIR", 0, 6, 1.5),
                     .db("master.ceiling", "CEILING", -3, 0, -0.5), .db("master.loudness", "LOUDNESS", 0, 12, 3)],
        dryWetIsCorrelated: true, make: { MasterModule(descriptor: MasterModule.descriptor) })
    override var latencySamples: Int { limiter.latencySamples }
    private let glue = GlueModule(descriptor: GlueModule.descriptor)
    private let limiter = BrickModule(descriptor: BrickModule.descriptor)
    private var air = DAWStereoBiquad()
    override func setup() { glue.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames); limiter.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames) }
    override func update() {
        glue.setParameter("glue.threshold", value: Double(-4 - p(I.glue) * 2.4)); glue.setParameter("glue.ratio", value: 0)
        glue.setParameter("glue.attack", value: 5); glue.setParameter("glue.release", value: 4); glue.setParameter("glue.makeup", value: Double(p(I.glue) * 0.6))
        limiter.setParameter("brick.ceiling", value: Double(p(I.ceiling))); limiter.setParameter("brick.gain", value: Double(p(I.loudness))); limiter.setParameter("brick.release", value: 120)
        air.set(.highShelf, frequency: 12000, q: 0.6, gainDB: Double(p(I.air)), sampleRate: sampleRate)
    }
    override func reset() { super.reset(); glue.reset(); limiter.reset(); air.reset() }
    override func render(_ b: StereoBlock) {
        glue.process(b)
        let w = p(I.width) / 100
        for i in 0..<b.frames {
            let m = (b.left[i] + b.right[i]) * 0.5, s = (b.left[i] - b.right[i]) * 0.5 * w
            b.left[i] = air.l.process(m + s); b.right[i] = air.r.process(m - s)
        }
        limiter.process(b)
        gainReductionDB = max(glue.gainReductionDB, limiter.gainReductionDB)
    }
}
