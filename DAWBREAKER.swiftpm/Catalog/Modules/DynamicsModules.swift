// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DYNAMICS: PRESS · GLUE · FAST · GLOW · BANDPRESS · BRICK · TRANSIENT · SILENCE · SIBIL · MASTER (DESK, a channel strip, is in ApprovedModules.swift under CHANNEL STRIP)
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
    /// The thresholds ramp per sample: a turn moves the gain reduction smoothly (it acts on
    /// the gain at once, with no attack in between).
    private var thrLow = GainRamp(), thrMid = GainRamp(), thrHigh = GainRamp()
    private var out = GainRamp()
    override func update() {
        // Each section sets its own coefficients (assigning one filter to the other would also
        // copy its memory and click while a crossover turns).
        lowLP.set(.lowpass, frequency: Double(p(I.lowX)), q: 0.707, sampleRate: sampleRate)
        lowLP2.set(.lowpass, frequency: Double(p(I.lowX)), q: 0.707, sampleRate: sampleRate)
        highHP.set(.highpass, frequency: Double(p(I.highX)), q: 0.707, sampleRate: sampleRate)
        highHP2.set(.highpass, frequency: Double(p(I.highX)), q: 0.707, sampleRate: sampleRate)
        for k in 0..<3 {
            envs[k].set(attack: 0.005, release: Double(p(I.release)) / 1000, sampleRate: sampleRate)
            gcs[k].ratio = p(I.ratio); gcs[k].kneeDB = 6
        }
        thrLow.set(p(I.lowT)); thrMid.set(p(I.midT)); thrHigh.set(p(I.highT))
        out.set(dbToLin(p(I.output)))
    }
    override func reset() { super.reset(); lowLP.reset(); lowLP2.reset(); highHP.reset(); highHP2.reset(); for k in 0..<3 { envs[k].reset() }; out.snap(); thrLow.snap(); thrMid.snap(); thrHigh.snap() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        out.begin(frames: b.frames); thrLow.begin(frames: b.frames); thrMid.begin(frames: b.frames); thrHigh.begin(frames: b.frames)
        for i in 0..<b.frames {
            gcs[0].thresholdDB = thrLow.next(); gcs[1].thresholdDB = thrMid.next(); gcs[2].thresholdDB = thrHigh.next()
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
            let o = out.next()
            b.left[i] = ol * o; b.right[i] = orr * o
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
    private var ceiling: Float = 1, gain = GainRamp()
    // Look-ahead: the gain each sample needs, its minimum over the look-ahead window, then a
    // moving average over the same length. The gain is already down when the peak arrives and
    // it ramps there smoothly instead of stepping (a hardware brickwall's look-ahead attack),
    // so limiting doesn't crackle. The final clamp only catches float rounding.
    private var needWindow: [Float] = []
    private var pw = 0
    private var box: [Float] = []
    private var bw = 0
    private var boxSum: Double = 0
    override func setup() {
        lookahead = max(8, Int(sampleRate * 0.0015))
        dl.prepare(maxSeconds: 0.01, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.01, sampleRate: sampleRate)
        needWindow = [Float](repeating: 1, count: lookahead + 1)
        box = [Float](repeating: 1, count: lookahead)
        boxSum = Double(lookahead); pw = 0; bw = 0
    }
    override func update() {
        ceiling = dbToLin(p(I.ceiling)); gain.set(dbToLin(p(I.gain)))
        releaseCoef = Float(exp(-1 / (Double(p(I.release)) / 1000 * sampleRate)))
    }
    override func reset() {
        super.reset(); dl.reset(); dr.reset(); gainEnv = 1; gain.snap()
        for i in needWindow.indices { needWindow[i] = 1 }
        for i in box.indices { box[i] = 1 }
        boxSum = Double(box.count); pw = 0; bw = 0
    }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        let n = needWindow.count, nb = box.count
        guard n > 1, nb > 0 else { return }
        gain.begin(frames: b.frames)
        for i in 0..<b.frames {
            let g = gain.next()
            let l = b.left[i] * g, r = b.right[i] * g
            let pk = max(abs(l), abs(r))
            needWindow[pw] = pk > ceiling ? ceiling / pk : 1; pw += 1; if pw >= n { pw = 0 }
            var m: Float = 1
            for k in 0..<n where needWindow[k] < m { m = needWindow[k] }
            boxSum += Double(m - box[bw]); box[bw] = m; bw += 1; if bw >= nb { bw = 0 }
            let need = min(1, Float(boxSum / Double(nb)))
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
    private var out = GainRamp()
    override func update() {
        fast.set(attack: 0.0005, release: 0.03, sampleRate: sampleRate)
        slow.set(attack: 0.02, release: 0.3, sampleRate: sampleRate)
        out.set(dbToLin(p(I.output)))
    }
    override func reset() { super.reset(); fast.reset(); slow.reset(); out.snap() }
    override func render(_ b: StereoBlock) {
        let a = p(I.attack) / 100, s = p(I.sustain) / 100
        var worst: Float = 0
        out.begin(frames: b.frames)
        for i in 0..<b.frames {
            let x = max(abs(b.left[i]), abs(b.right[i]))
            let f = fast.process(x), sl = slow.process(x)
            let diff = linToDb(f + 1e-6) - linToDb(sl + 1e-6)   // + on attacks, − in the tail
            var g: Float = 0
            // SUSTAIN works on the tail at full strength (it was half, about 1 dB at ±100 % on a mix).
            if diff > 0 { g = diff * a * 0.5 } else { g = -diff * s }
            if -g > worst { worst = -g }
            let lin = dbToLin(max(-24, min(24, g))) * out.next()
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
    private var aCoef: Float = 0, rCoef: Float = 0, thr: Float = 0, closeThr: Float = 0, floorLin: Float = 0
    /// A hardware gate opens at THRESH and closes 4 dB under it (hysteresis), so a note
    /// hovering at the threshold doesn't make it chatter.
    private var isOpen = false
    override func update() {
        env.set(attack: 0.0002, release: 0.005, sampleRate: sampleRate)
        aCoef = Float(exp(-1 / (Double(p(I.attack)) / 1000 * sampleRate)))
        rCoef = Float(exp(-1 / (Double(p(I.release)) / 1000 * sampleRate)))
        holdFrames = Int(Double(p(I.hold)) / 1000 * sampleRate)
        thr = dbToLin(p(I.threshold)); closeThr = dbToLin(p(I.threshold) - 4); floorLin = dbToLin(p(I.range))
    }
    override func reset() { super.reset(); env.reset(); g = 0; isOpen = false; holdLeft = 0 }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        for i in 0..<b.frames {
            let level = env.process(max(abs(b.left[i]), abs(b.right[i])))
            if level > thr { isOpen = true } else if level < closeThr { isOpen = false }
            let open = isOpen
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
    private var air = DAWStereoBiquad(), width = GainRamp()
    override func setup() { glue.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames); limiter.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames) }
    override func update() {
        // GLUE pulls the threshold down to −24 dB and the ratio up from 2:1 to 4:1 (it stopped at
        // −20 dB and 2:1, under 1 dB of change from 0 to 10).
        glue.setParameter("glue.threshold", value: Double(-2 - p(I.glue) * 2.2)); glue.setParameter("glue.ratio", value: Double(2 + p(I.glue) * 0.2))
        glue.setParameter("glue.attack", value: 10); glue.setParameter("glue.release", value: 0.6); glue.setParameter("glue.makeup", value: Double(p(I.glue) * 0.6))
        limiter.setParameter("brick.ceiling", value: Double(p(I.ceiling))); limiter.setParameter("brick.gain", value: Double(p(I.loudness))); limiter.setParameter("brick.release", value: 120)
        // MASTER's own controls already glide: the inner units take each value as it comes
        // (their gains still ramp per sample), so a turn isn't smoothed twice.
        glue.skipGlide(); limiter.skipGlide()
        air.set(.highShelf, frequency: 12000, q: 0.6, gainDB: Double(p(I.air)), sampleRate: sampleRate)
        width.set(p(I.width) / 100)
    }
    override func reset() { super.reset(); glue.reset(); limiter.reset(); air.reset(); width.snap() }
    override func render(_ b: StereoBlock) {
        glue.process(b)
        width.begin(frames: b.frames)
        for i in 0..<b.frames {
            let m = (b.left[i] + b.right[i]) * 0.5, s = (b.left[i] - b.right[i]) * 0.5 * width.next()
            b.left[i] = air.l.process(m + s); b.right[i] = air.r.process(m - s)
        }
        limiter.process(b)
        gainReductionDB = max(glue.gainReductionDB, limiter.gainReductionDB)
    }
}
