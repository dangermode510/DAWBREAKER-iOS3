// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - QUADPRESS, MANGLE and FINISHER (DSP)

// MARK: QUADPRESS: four-band compressor / expander

enum QuadPress {
    static let bands = 4
    static let params: [KitParam] = {
        var p: [KitParam] = [
            .knob("quadpress.x1", "LOW / LO-MID", 30, 1000, 120, .hertz, log: true),
            .knob("quadpress.x2", "LO-MID / HI-MID", 150, 6000, 1000, .hertz, log: true),
            .knob("quadpress.x3", "HI-MID / HIGH", 1000, 16000, 5000, .hertz, log: true),
            .steps("quadpress.detect", "DETECT", ["PEAK", "RMS"], 1),
            .knob("quadpress.output", "OUTPUT", -24, 24, 0, .decibels),
            .knob("quadpress.mix", "MIX", 0, 100, 100, .percent)
        ]
        let names = ["LOW", "LO-MID", "HI-MID", "HIGH"]
        for b in 1...bands {
            let n = names[b - 1]
            p.append(.knob("quadpress.thresh\(b)", "\(n) THRESH", -60, 0, -18, .decibels))
            p.append(.knob("quadpress.ratio\(b)", "\(n) RATIO", 1, 20, 2.5, log: true))
            p.append(.knob("quadpress.attack\(b)", "\(n) ATTACK", 0.1, 200, b == 1 ? 20 : 8, .milliseconds, log: true))
            p.append(.knob("quadpress.release\(b)", "\(n) RELEASE", 5, 2000, b == 1 ? 250 : 120, .milliseconds, log: true))
            p.append(.knob("quadpress.expand\(b)", "\(n) EXPAND", -90, -20, -90, .decibels))
            p.append(.knob("quadpress.gain\(b)", "\(n) GAIN", -24, 24, 0, .decibels))
            p.append(.toggle("quadpress.solo\(b)", "\(n) SOLO", auto: false))
            p.append(.toggle("quadpress.bypass\(b)", "\(n) BYPASS"))
        }
        return p
    }()
    static let ix = KitIndex(params)
    static let x1 = ix["quadpress.x1"], x2 = ix["quadpress.x2"], x3 = ix["quadpress.x3"], detect = ix["quadpress.detect"]
    static let output = ix["quadpress.output"], mix = ix["quadpress.mix"], firstBand = ix["quadpress.thresh1"]
    static let fields = 8

    /// The three crossovers as they play: in order, at least a third of an octave apart.
    static func crossovers(_ a: Double, _ b: Double, _ c: Double) -> (Double, Double, Double) {
        let gap = pow(2, 1.0 / 3)
        let f1 = a
        let f2 = max(b, f1 * gap)
        let f3 = max(c, f2 * gap)
        return (f1, f2, min(f3, 20_000))
    }
}

final class QuadPressDSP: KitEffectDSP {
    /// Per channel: three crossovers (index c × 3 + k) and the allpasses that keep bands 1 and 2
    /// in phase with the higher crossovers (c × 3 + k).
    private let xo = KitStore(repeating: KitCrossover(), count: 6)
    private let ap = KitStore(repeating: KitCrossoverAllpass(), count: 6)
    private let comps = KitStore(repeating: KitCompressor(), count: 4)
    private let rmsEnv = KitStore(repeating: Float(0), count: 4)
    /// Per sample: each band's threshold (dB) and make-up, the mix and the output, so a knob
    /// that moves never steps the gain (GainRamp).
    private let thRamp = KitStore(repeating: GainRamp(), count: 4), mkRamp = KitStore(repeating: GainRamp(), count: 4)
    private var mixRamp = GainRamp(), outRamp = GainRamp()
    /// The crossover frequencies and each band's attack / release (set again only when they move).
    private let watch = KitWatch([QuadPress.x1, QuadPress.x2, QuadPress.x3] + (0..<4).flatMap { b -> [Int] in
        let base = QuadPress.firstBand + b * QuadPress.fields
        return [base + 2, base + 3]
    })
    private var rate: Double = 48_000
    private var gr = [Float](repeating: 0, count: 4)
    private var lv = [Float](repeating: 0, count: 4)
    var latencySamples: Int { 0 }

    deinit { xo.free(); ap.free(); comps.free(); rmsEnv.free(); watch.free(); thRamp.free(); mkRamp.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) { rate = sampleRate; watch.forget(); reset() }
    func reset() {
        for i in xo.indices { xo[i].reset(); ap[i].reset() }
        for b in 0..<4 { comps[b].reset(); rmsEnv[b] = 0; thRamp[b].snap(); mkRamp[b].snap() }
        mixRamp.snap(); outRamp.snap()
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        if watch.changed(v) {
            let (f1, f2, f3) = QuadPress.crossovers(v[QuadPress.x1], v[QuadPress.x2], v[QuadPress.x3])
            for c in 0..<2 {
                xo[c * 3].set(hz: f1, sampleRate: rate); xo[c * 3 + 1].set(hz: f2, sampleRate: rate); xo[c * 3 + 2].set(hz: f3, sampleRate: rate)
                // Band 1 (low) passes the phase of crossovers 2 and 3; band 2 that of crossover 3.
                ap[c * 3].set(hz: f2, sampleRate: rate); ap[c * 3 + 1].set(hz: f3, sampleRate: rate); ap[c * 3 + 2].set(hz: f3, sampleRate: rate)
            }
            for b in 0..<4 {
                let base = QuadPress.firstBand + b * QuadPress.fields
                comps[b].set(attackMs: v[base + 2], releaseMs: v[base + 3], sampleRate: rate)
            }
        }
        let rms = v.int(QuadPress.detect) == 1
        let n = block.frames
        outRamp.set(KitMath.dbGain(v.f(QuadPress.output))); outRamp.begin(frames: n)
        mixRamp.set(MixLaw.wet(v.f(QuadPress.mix) / 100)); mixRamp.begin(frames: n)
        // Each band's settings for the whole block (ratio, expander, bypass, solo); threshold and
        // make-up move per sample (thRamp, mkRamp).
        var anySolo = false
        var ratio: (Float, Float, Float, Float) = (0, 0, 0, 0), expand = ratio
        var bypass: (Bool, Bool, Bool, Bool) = (false, false, false, false), solo = bypass
        for b in 0..<4 {
            let base = QuadPress.firstBand + b * QuadPress.fields
            let e = v.f(base + 4)
            thRamp[b].set(v.f(base)); thRamp[b].begin(frames: n)
            mkRamp[b].set(KitMath.dbGain(v.f(base + 5))); mkRamp[b].begin(frames: n)
            let r = v.f(base + 1), x: Float = e <= -89.5 ? -200 : e
            let by = v.on(base + 7), so = v.on(base + 6)
            if so { anySolo = true }
            switch b {
            case 0: ratio.0 = r; expand.0 = x; bypass.0 = by; solo.0 = so
            case 1: ratio.1 = r; expand.1 = x; bypass.1 = by; solo.1 = so
            case 2: ratio.2 = r; expand.2 = x; bypass.2 = by; solo.2 = so
            default: ratio.3 = r; expand.3 = x; bypass.3 = by; solo.3 = so
            }
        }
        let rmsCoef = expf(-1 / (0.01 * Float(rate)))
        var maxGR: (Float, Float, Float, Float) = (0, 0, 0, 0)
        var maxLv: (Float, Float, Float, Float) = (0, 0, 0, 0)
        /// One band's gain for a sample (its compressor, or 1 when bypassed) and its meters.
        @inline(__always) func band(_ b: Int, _ l: Float, _ r: Float, _ ra: Float, _ ex: Float,
                                    _ by: Bool, _ so: Bool, _ y: inout (Float, Float), _ gr: inout Float, _ lv: inout Float) {
            var g: Float = 1
            if !by {
                var level = max(abs(l), abs(r))
                if rms {
                    let sq = (l * l + r * r) * 0.5
                    rmsEnv[b] = sq + rmsCoef * (rmsEnv[b] - sq)
                    level = sqrtf(max(rmsEnv[b], 0)) * 1.414
                }
                g = comps[b].gain(level: level, thresholdDB: thRamp[b].next(), ratio: ra, kneeDB: 6, expandBelowDB: ex, expandRatio: 2) * mkRamp[b].next()
            }
            if !anySolo || so { y.0 += l * g; y.1 += r * g }
            gr = min(gr, comps[b].reductionDB)
            lv = max(lv, max(abs(l), abs(r)) * g)
        }
        for i in 0..<block.frames {
            let inL = block.left[i], inR = block.right[i]
            let s1L = xo[0].split(inL), s2L = xo[1].split(s1L.high), s3L = xo[2].split(s2L.high)
            let s1R = xo[3].split(inR), s2R = xo[4].split(s1R.high), s3R = xo[5].split(s2R.high)
            let b0L = ap[1].process(ap[0].process(s1L.low)), b1L = ap[2].process(s2L.low)
            let b0R = ap[4].process(ap[3].process(s1R.low)), b1R = ap[5].process(s2R.low)
            var y: (Float, Float) = (0, 0)
            band(0, b0L, b0R, ratio.0, expand.0, bypass.0, solo.0, &y, &maxGR.0, &maxLv.0)
            band(1, b1L, b1R, ratio.1, expand.1, bypass.1, solo.1, &y, &maxGR.1, &maxLv.1)
            band(2, s3L.low, s3R.low, ratio.2, expand.2, bypass.2, solo.2, &y, &maxGR.2, &maxLv.2)
            band(3, s3L.high, s3R.high, ratio.3, expand.3, bypass.3, solo.3, &y, &maxGR.3, &maxLv.3)
            let mix = mixRamp.next(), out = outRamp.next()
            block.left[i] = (inL * (1 - mix) + y.0 * mix) * out
            block.right[i] = (inR * (1 - mix) + y.1 * mix) * out
        }
        // The meters hold the deepest reduction and give it back at 30 dB/s (the mixer's GR
        // meters' rate), so a reduction shorter than a screen frame is still shown.
        let back = KitGRMeter.release(frames: block.frames, sampleRate: rate)
        gr[0] = min(maxGR.0, gr[0] + back); gr[1] = min(maxGR.1, gr[1] + back)
        gr[2] = min(maxGR.2, gr[2] + back); gr[3] = min(maxGR.3, gr[3] + back)
        lv[0] = max(maxLv.0, lv[0] * 0.8); lv[1] = max(maxLv.1, lv[1] * 0.8); lv[2] = max(maxLv.2, lv[2] * 0.8); lv[3] = max(maxLv.3, lv[3] * 0.8)
    }

    var gainReductionDB: Float { min(min(gr[0], gr[1]), min(gr[2], gr[3])) }
    func meter(_ out: UnsafeMutablePointer<Float>) {
        for b in 0..<4 { out[b] = gr[b]; out[4 + b] = lv[b] }
    }
}

// MARK: MANGLE: drive, filter, squash and thump in one box

enum Mangle {
    static let drives = ["TUBE", "FUZZ", "FOLD", "RECTIFY", "BITS"]
    static let modes = ["LOW", "BAND", "HIGH", "NOTCH"]
    static let shapes = ["SINE", "TRI", "SQUARE", "SAW", "RANDOM"]
    static let divisions = ["4 BARS", "2 BARS", "1 BAR", "1/2", "1/4", "1/8", "1/16", "1/32"]
    static let divisionBeats: [Double] = [16, 8, 4, 2, 1, 0.5, 0.25, 0.125]
    static let stageNames = ["DRIVE", "FILTER", "SQUASH", "THUMP"]
    /// ORDER: every order of the four stages. 0 = DRIVE › FILTER › SQUASH › THUMP, 1 = FILTER first,
    /// then the other 22 in sequence.
    static let orderNames: [String] = (0..<24).map { k in
        let o = stageOrder(k)
        return [o.0, o.1, o.2, o.3].map { stageNames[$0] }.joined(separator: " › ")
    }
    /// The stages of ORDER `k` (0 DRIVE, 1 FILTER, 2 SQUASH, 3 THUMP), first to last. No arrays: the
    /// audio thread calls it once a block.
    @inline(__always) static func stageOrder(_ k: Int) -> (Int, Int, Int, Int) {
        let k = min(max(k, 0), 23)
        // Lexicographic rank: 0 → 0, 1 → 6 (FILTER › DRIVE › …), 2…6 → 1…5, the rest as they are.
        let r = k == 0 ? 0 : k == 1 ? 6 : k <= 6 ? k - 1 : k
        var used = 0
        let a = take(r / 6, &used), b = take(r % 6 / 2, &used), c = take(r % 2, &used), d = take(0, &used)
        return (a, b, c, d)
    }
    /// The `skip`-th stage not yet used.
    @inline(__always) private static func take(_ skip: Int, _ used: inout Int) -> Int {
        var skip = skip, s = 0
        while true {
            if used & (1 << s) == 0 { if skip == 0 { break }; skip -= 1 }
            s += 1
        }
        used |= 1 << s
        return s
    }
    static let params: [KitParam] = [
        .steps("mangle.order", "ORDER", orderNames, 0),
        .steps("mangle.drive", "DRIVE TYPE", drives, 0),
        .knob("mangle.amount", "DRIVE", 0, 100, 35, .percent),
        .knob("mangle.tone", "TONE", 1000, 20000, 9000, .hertz, log: true),
        .steps("mangle.mode", "FILTER", modes, 0),
        .knob("mangle.cutoff", "CUTOFF", 30, 18000, 4000, .hertz, log: true),
        .knob("mangle.reso", "RESONANCE", 0, 100, 25, .percent),
        .knob("mangle.envamt", "ENV AMOUNT", -100, 100, 0, .percent),
        .knob("mangle.envatk", "ENV ATTACK", 0.5, 200, 5, .milliseconds, log: true),
        .knob("mangle.envrel", "ENV RELEASE", 10, 2000, 200, .milliseconds, log: true),
        .knob("mangle.lfoamt", "LFO AMOUNT", 0, 100, 0, .percent),
        .knob("mangle.lforate", "LFO RATE", 0.05, 20, 1, .hertz, log: true),
        .toggle("mangle.lfosync", "SYNC", on: true),
        .steps("mangle.lfodiv", "DIVISION", divisions, 4),
        .steps("mangle.lfoshape", "SHAPE", shapes, 0),
        .knob("mangle.squash", "SQUASH", 0, 100, 20, .percent),
        .knob("mangle.thump", "THUMP", 0, 12, 0, .decibels),
        .knob("mangle.mix", "MIX", 0, 100, 100, .percent),
        .knob("mangle.output", "OUTPUT", -24, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let order = ix["mangle.order"], drive = ix["mangle.drive"], amount = ix["mangle.amount"], tone = ix["mangle.tone"]
    static let mode = ix["mangle.mode"], cutoff = ix["mangle.cutoff"], reso = ix["mangle.reso"]
    static let envAmt = ix["mangle.envamt"], envAtk = ix["mangle.envatk"], envRel = ix["mangle.envrel"]
    static let lfoAmt = ix["mangle.lfoamt"], lfoRate = ix["mangle.lforate"], lfoSync = ix["mangle.lfosync"]
    static let lfoDiv = ix["mangle.lfodiv"], lfoShape = ix["mangle.lfoshape"], squash = ix["mangle.squash"]
    static let thump = ix["mangle.thump"], mix = ix["mangle.mix"], output = ix["mangle.output"]

    /// The drive stage (one sample; `held` keeps the bit crusher's sample-and-hold).
    @inline(__always) static func shape(_ x: Float, type: Int, amount: Float, held: inout Float, count: inout Int) -> Float {
        let g = 1 + amount * amount * 40
        switch type {
        case 1: return Shaper.fuzz(x * g) * 0.8
        case 2:
            // Wavefolder: sin folding.
            return sinf(x * g * 0.5 * .pi) * 0.9
        case 3:
            let y = Shaper.tanhFast(x * g)
            return (abs(y) * 1.6 - 0.5) * 0.8 * (amount > 0 ? 1 : 0) + (amount > 0 ? 0 : x)
        case 4:
            // Bits: fewer levels and a lower sample rate as DRIVE rises.
            let bits = 16 - amount * 13
            let q = powf(2, bits)
            let hold = 1 + Int(amount * 24)
            count += 1
            if count >= hold { count = 0; held = (x * q).rounded() / q }
            return held
        default: return Shaper.tube(x * g, bias: 0.15) / max(1, Shaper.tanhFast(g * 0.5))
        }
    }
}

final class MangleDSP: KitEffectDSP, KitSidechainDSP {
    private var detector = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        detector.set(left: left, right: right, frames: frames)
    }
    private var svf = [KitSVF](repeating: KitSVF(), count: 2)
    private var tone = [DAWOnePole](repeating: DAWOnePole(), count: 2)
    private var toneHz: Double = -1
    private var thumpEQ = DAWStereoBiquad()
    private var thumpKey: Double = -100
    private var follower = DAWEnvelopeFollower()
    private var follow: (Double, Double) = (-1, -1)
    private var comp = KitCompressor()
    private var lfo = LFO()
    private var held: (Float, Float) = (0, 0)
    private var counts: (Int, Int) = (0, 0)
    private var rate: Double = 48_000
    private var dc = (DCBlocker(), DCBlocker())
    private var reduction: Float = 0
    private var cutoffNow: Float = 0
    /// Per sample, so a knob that moves never steps the sound (GainRamp).
    private var amountRamp = GainRamp(), squashRamp = GainRamp(), mixRamp = GainRamp(), outRamp = GainRamp()
    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        comp.set(attackMs: 3, releaseMs: 80, sampleRate: sampleRate)
        toneHz = -1; thumpKey = -100; follow = (-1, -1)
        reset()
    }
    func reset() {
        svf[0].reset(); svf[1].reset(); tone[0].reset(); tone[1].reset(); thumpEQ.reset(); follower.reset(); comp.reset()
        lfo.reset()
        amountRamp.snap(); squashRamp.snap(); mixRamp.snap(); outRamp.snap()
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let sr = Float(rate)
        if toneHz != v[Mangle.tone] { toneHz = v[Mangle.tone]; tone[0].setLowpass(frequency: toneHz, sampleRate: rate); tone[1].setLowpass(frequency: toneHz, sampleRate: rate) }
        if thumpKey != v[Mangle.thump] { thumpKey = v[Mangle.thump]; thumpEQ.set(.lowShelf, frequency: 90, q: 0.8, gainDB: thumpKey, sampleRate: rate) }
        if follow != (v[Mangle.envAtk], v[Mangle.envRel]) {
            follow = (v[Mangle.envAtk], v[Mangle.envRel])
            follower.set(attack: follow.0 / 1000, release: follow.1 / 1000, sampleRate: rate)
        }
        lfo.shape = LFO.Shape(rawValue: v.int(Mangle.lfoShape)) ?? .sine
        let hz = v.on(Mangle.lfoSync)
            ? TempoSync.hz(tempo: ModuleClock.tempo, beats: Mangle.divisionBeats[min(max(v.int(Mangle.lfoDiv), 0), Mangle.divisionBeats.count - 1)])
            : v[Mangle.lfoRate]
        lfo.set(rateHz: hz, sampleRate: rate)
        let order = Mangle.stageOrder(v.int(Mangle.order))
        let type = v.int(Mangle.drive)
        let n = block.frames
        amountRamp.set(v.f(Mangle.amount) / 100); amountRamp.begin(frames: n)
        let mode = KitSVF.mode(min(v.int(Mangle.mode), 3))
        let baseCut = v.f(Mangle.cutoff)
        let reso = v.f(Mangle.reso) / 100 * 0.97
        let envAmt = v.f(Mangle.envAmt) / 100
        let lfoAmt = v.f(Mangle.lfoAmt) / 100
        squashRamp.set(v.f(Mangle.squash) / 100); squashRamp.begin(frames: n)
        mixRamp.set(MixLaw.wet(v.f(Mangle.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(Mangle.output))); outRamp.begin(frames: n)
        var red: Float = 0
        // The loop runs on local copies of the per-sample state, written back after it: stored
        // `var`s of a class (and arrays) get a run-time exclusivity check on every mutating call,
        // about seven a sample here. Same maths, sample for sample.
        var svf0 = svf[0], svf1 = svf[1], tone0 = tone[0], tone1 = tone[1]
        var thumpEQ = self.thumpEQ, follower = self.follower, comp = self.comp, lfo = self.lfo
        var held = self.held, counts = self.counts, dc = self.dc, cutoffNow = self.cutoffNow
        var amountRamp = self.amountRamp, squashRamp = self.squashRamp, mixRamp = self.mixRamp, outRamp = self.outRamp
        defer {
            svf[0] = svf0; svf[1] = svf1; tone[0] = tone0; tone[1] = tone1
            self.thumpEQ = thumpEQ; self.follower = follower; self.comp = comp; self.lfo = lfo
            self.held = held; self.counts = counts; self.dc = dc; self.cutoffNow = cutoffNow
            self.amountRamp = amountRamp; self.squashRamp = squashRamp; self.mixRamp = mixRamp; self.outRamp = outRamp
            detector.clear()
        }
        for i in 0..<n {
            let dryL = block.left[i], dryR = block.right[i]
            let amount = amountRamp.next(), squash = squashRamp.next(), mix = mixRamp.next(), out = outRamp.next()
            let env = follower.process(detector.mono(i, (dryL + dryR) * 0.5))
            let l = lfo.next()
            // Cutoff moves in octaves: ±5 for the envelope, ±3 for the LFO.
            let oct = envAmt * min(env * 4, 1) * 5 + lfoAmt * l * 3
            let cut = max(20, min(baseCut * powf(2, oct), sr * 0.45))
            if i & 15 == 0 { svf0.set(cutoff: cut, resonance: reso, sampleRate: sr); svf1.set(cutoff: cut, resonance: reso, sampleRate: sr); cutoffNow = cut }
            var xl = dryL, xr = dryR
            // The four stages in ORDER: each one hears what the stages before it made.
            for step in 0..<4 {
                switch step == 0 ? order.0 : step == 1 ? order.1 : step == 2 ? order.2 : order.3 {
                case 0:
                    xl = tone0.process(Mangle.shape(xl, type: type, amount: amount, held: &held.0, count: &counts.0))
                    xr = tone1.process(Mangle.shape(xr, type: type, amount: amount, held: &held.1, count: &counts.1))
                    xl = dc.0.process(xl); xr = dc.1.process(xr)
                case 1:
                    xl = svf0.process(xl, mode); xr = svf1.process(xr, mode)
                case 2:
                    if squash > 0 {
                        let g = comp.gain(level: max(abs(xl), abs(xr)), thresholdDB: -6 - squash * 30, ratio: 1 + squash * 9, kneeDB: 4)
                        let makeup = KitMath.dbGain(squash * 12)
                        xl *= g * makeup; xr *= g * makeup
                        red = min(red, comp.reductionDB)
                    }
                default:
                    xl = thumpEQ.l.process(xl); xr = thumpEQ.r.process(xr)
                }
            }
            block.left[i] = (dryL * (1 - mix) + xl * mix) * out
            block.right[i] = (dryR * (1 - mix) + xr * mix) * out
        }
        reduction = min(red, reduction + KitGRMeter.release(frames: block.frames, sampleRate: rate))
    }

    var gainReductionDB: Float { reduction }
    var readout: Float { cutoffNow }
    func meter(_ out: UnsafeMutablePointer<Float>) { out[0] = cutoffNow }
}

// MARK: FINISHER: listen, then master

enum Finisher {
    static let eqHz: [Double] = [60, 150, 400, 2500, 6000, 12000]
    static let eqNames = ["SUB", "LOW", "LOW MID", "PRESENCE", "BITE", "AIR"]
    static let characters = ["CLEAN", "WARM", "PUNCH", "OPEN"]
    /// The last, REFERENCE, aims at a loaded reference's loudness, tone and dynamics (FinisherMatch.swift).
    static let targets = ["-16 LUFS", "-14 LUFS", "-11 LUFS", "-9 LUFS", "REFERENCE"]
    static let targetLUFS: [Double] = [-16, -14, -11, -9]
    static let referenceTarget = 4
    static let lookahead = 64

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .toggle("finisher.analyze", "LISTEN", auto: false),
            .steps("finisher.target", "LOUDNESS", targets, 1, auto: false),
            .steps("finisher.character", "CHARACTER", characters, 0),
            .knob("finisher.eqamount", "EQ AMOUNT", 0, 150, 100, .percent)
        ]
        for (i, n) in eqNames.enumerated() { p.append(.knob("finisher.eq\(i + 1)", n, -9, 9, 0, .decibels)) }
        p += [
            .knob("finisher.glue", "GLUE", 0, 100, 30, .percent),
            .knob("finisher.width", "WIDTH", 0, 200, 100, .percent),
            .knob("finisher.gain", "LOUDNESS GAIN", 0, 24, 0, .decibels),
            .knob("finisher.ceiling", "CEILING", -6, 0, -1, .decibels),
            .toggle("finisher.on", "POWER", on: true)
        ]
        // The mastering modules (Engine/Kit/FinisherSuiteDSP.swift).
        return p + FinisherSuite.params
    }()
    static let ix = KitIndex(params)
    static let analyze = ix["finisher.analyze"], target = ix["finisher.target"], character = ix["finisher.character"]
    static let eqAmount = ix["finisher.eqamount"], eq1 = ix["finisher.eq1"], glue = ix["finisher.glue"], width = ix["finisher.width"]
    static let gain = ix["finisher.gain"], ceiling = ix["finisher.ceiling"], power = ix["finisher.on"]

    /// The finished settings from what was heard: EQ moves toward a balanced tilt for the
    /// CHARACTER, and the gain into the limiter that reaches the LOUDNESS target.
    static func settings(spectrum: [Double], integratedLUFS: Double, character: Int, target: Int) -> (eq: [Double], gain: Double) {
        guard spectrum.count == MirrorEQ.bands, integratedLUFS > -70 else { return ([0, 0, 0, 0, 0, 0], 0) }
        let diffs = balanceDeviation(spectrum: spectrum, character: character)
        let eq = eqHz.map { f -> Double in
            // Average deviation over an octave around the band.
            var s = 0.0, n = 0.0
            for b in 0..<MirrorEQ.bands {
                let hz = MirrorEQ.bandHz(b)
                if abs(log2(hz / f)) <= 0.5 { s += diffs[b]; n += 1 }
            }
            let dev = n > 0 ? s / n : 0
            return max(-6, min(6, (-dev * 0.5 * 2).rounded() / 2))
        }
        // REFERENCE without a reference aims at −14 LUFS.
        let aim = target >= 0 && target < targetLUFS.count ? targetLUFS[target] : -14
        let gain = max(0, min(24, aim - integratedLUFS))
        return (eq, (gain * 2).rounded() / 2)
    }

    /// The balanced level (dB, relative) at `hz` for a CHARACTER: a balanced mix falls about
    /// 4.5 dB per octave per bin above ~120 Hz and holds below; each character leans it.
    static func balanceDB(_ hz: Double, character: Int) -> Double {
        var t = -4.5 * log2(max(hz, 120) / 1000)
        switch character {
        case 1: t += 1.5 * exp(-pow(log2(hz / 200), 2)) - 1.0 * (hz > 8000 ? 1 : 0)   // WARM: fuller low mids, softer top
        case 2: t += 1.5 * exp(-pow(log2(hz / 80), 2)) + 1.0 * exp(-pow(log2(hz / 3000), 2))  // PUNCH
        case 3: t += 2.0 * (hz > 8000 ? 1 : 0) + 0.8 * exp(-pow(log2(hz / 5000), 2))   // OPEN: air
        default: break
        }
        return t
    }

    /// How far each of the `MirrorEQ.bands` bands of a heard spectrum (power per band) sits over
    /// (+) or under (−) the CHARACTER's balance, in dB, the average deviation taken out (so
    /// loudness never reads as tone). Insta-Master's chain (Engine/InstaMasterChain.swift) and
    /// `settings` read the same numbers.
    static func balanceDeviation(spectrum: [Double], character: Int) -> [Double] {
        guard spectrum.count == MirrorEQ.bands else { return [Double](repeating: 0, count: MirrorEQ.bands) }
        let diffs = (0..<MirrorEQ.bands).map { b in
            10 * log10(max(spectrum[b], 1e-20)) - balanceDB(MirrorEQ.bandHz(b), character: character)
        }
        let mean = diffs.reduce(0, +) / Double(diffs.count)
        return diffs.map { $0 - mean }
    }

    /// Integrated loudness (BS.1770 style gating) from 400 ms block mean squares.
    static func integrated(_ blocks: [Double]) -> Double {
        let loud = blocks.map { -0.691 + 10 * log10(max($0, 1e-12)) }
        let abs = zip(blocks, loud).filter { $0.1 > -70 }
        guard !abs.isEmpty else { return -120 }
        let pre = -0.691 + 10 * log10(abs.map(\.0).reduce(0, +) / Double(abs.count))
        let rel = abs.filter { $0.1 > pre - 10 }
        guard !rel.isEmpty else { return pre }
        return -0.691 + 10 * log10(rel.map(\.0).reduce(0, +) / Double(rel.count))
    }
}

/// Gain-reduction meters on the kit dynamics: the deepest reduction (a negative dB figure) shows
/// at once and comes back toward 0 at 30 dB a second, block by block.
enum KitGRMeter {
    static let releaseDecibelsPerSecond: Float = 30
    @inline(__always) static func release(frames: Int, sampleRate: Double) -> Float {
        releaseDecibelsPerSecond * Float(Double(frames) / max(sampleRate, 1))
    }
}

/// K-weighting (BS.1770 pre-filter) for one channel: the standard's own two biquads
/// (`ImmersiveLoudnessMeter.kWeighting`, exact at 48 kHz), run in double precision.
struct KitKWeight {
    private var s = (0.0, 0.0, 0.0, 0.0, 0.0), h = (0.0, 0.0, 0.0, 0.0, 0.0)
    private var s1 = 0.0, s2 = 0.0, h1 = 0.0, h2 = 0.0
    mutating func set(sampleRate: Double) {
        let k = ImmersiveLoudnessMeter.kWeighting(sampleRate: sampleRate)
        s = (k.shelf[0], k.shelf[1], k.shelf[2], k.shelf[3], k.shelf[4])
        h = (k.highPass[0], k.highPass[1], k.highPass[2], k.highPass[3], k.highPass[4])
    }
    mutating func reset() { s1 = 0; s2 = 0; h1 = 0; h2 = 0 }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let xd = Double(x)
        let y = s.0 * xd + s1
        s1 = s.1 * xd - s.3 * y + s2
        s2 = s.2 * xd - s.4 * y
        let z = h.0 * y + h1
        h1 = h.1 * y - h.3 * z + h2
        h2 = h.2 * y - h.4 * z
        if abs(s1) < 1e-30 { s1 = 0 }; if abs(h1) < 1e-30 { h1 = 0 }
        return Float(z)
    }
}

/// Loudness in 100 ms steps (BS.1770): the mean square of each 100 ms, and the 400 ms block
/// made of the last four, so blocks overlap by 75 % as the standard gates them and momentary
/// loudness moves ten times a second.
struct KitLoudnessBlocks {
    private var subs = (0.0, 0.0, 0.0, 0.0)
    private(set) var filled = 0
    private var acc = 0.0, n = 0
    var subFrames = 4800

    mutating func clear() { subs = (0, 0, 0, 0); filled = 0; acc = 0; n = 0 }

    /// One frame's summed channel power in; the newest 400 ms block's mean square out when a
    /// 100 ms step completes (nil otherwise; the first three steps make a block of what there is).
    @inline(__always) mutating func add(_ power: Double) -> Double? {
        acc += power; n += 1
        guard n >= subFrames else { return nil }
        subs = (acc / Double(n), subs.0, subs.1, subs.2)
        acc = 0; n = 0
        filled = min(filled + 1, 4)
        let sum = subs.0 + subs.1 + subs.2 + subs.3
        return sum / Double(filled)
    }
}

final class FinisherDSP: KitEffectDSP {
    /// Gating blocks heard by LISTEN (one every 100 ms: 27 minutes).
    static let maxBlocks = 16_384
    /// ASSIST's six bands, left and right side by side (one SIMD2 a band), in fixed storage.
    private let eq = DAWBiquadChain(count: 6)
    /// The six band gains (× EQ AMOUNT) and CHARACTER the shelves were last set for (fixed
    /// storage: compared and refreshed without allocating on the audio thread).
    private var eqKey = [Double](repeating: .nan, count: 7)
    /// Per sample, so a knob that moves never steps the sound (GainRamp).
    private var glueRamp = GainRamp(), widthRamp = GainRamp(), inputRamp = GainRamp(), outputRamp = GainRamp(), matchRamp = GainRamp()
    private var glue = KitCompressor()
    private var rate: Double = 48_000
    private var kIn = (KitKWeight(), KitKWeight())
    // The modules (Engine/Kit/FinisherSuiteDSP.swift) and their fades.
    let dynamics = FinisherDynamics(), exciter = FinisherExciter(), imager = FinisherImager(), maximizer = FinisherMaximizer()
    private var assistFade = FinisherFade(), dynFade = FinisherFade(), excFade = FinisherFade(), imgFade = FinisherFade()
    /// The dry of a fading module (made in `prepare`).
    private var dryL = KitStore(repeating: Float(0), count: 1), dryR = KitStore(repeating: Float(0), count: 1)
    /// The output's loudness (momentary, short-term, integrated, range, true peak).
    let loudness = StereoLoudness()
    // Analysis (read by the main thread when LISTEN ends).
    private(set) var analyser = MirrorAnalyser(sampleRate: 48_000)
    /// Raw storage: the main thread reads it while the audio thread writes (never an Array,
    /// whose copy-on-write could allocate on the audio thread).
    private let blocks: UnsafeMutablePointer<Double> = {
        let p = UnsafeMutablePointer<Double>.allocate(capacity: FinisherDSP.maxBlocks)
        p.initialize(repeating: 0, count: FinisherDSP.maxBlocks)
        return p
    }()
    /// LISTEN's 10 ms steps for matching a reference: the loudest sample and the K-weighted power.
    private let envPeak: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Finisher.maxSteps); p.initialize(repeating: 0, count: Finisher.maxSteps); return p
    }()
    private let envPower: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Finisher.maxSteps); p.initialize(repeating: 0, count: Finisher.maxSteps); return p
    }()
    private let envLevel: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Finisher.maxSteps); p.initialize(repeating: 0, count: Finisher.maxSteps); return p
    }()
    private var envCount = 0, envStep = 480, envFrames = 0
    private var envMax: Float = 0, envSum = 0.0, envLevels = 0.0
    private var detector = Finisher.Detector()
    deinit { blocks.deallocate(); envPeak.deallocate(); envPower.deallocate(); envLevel.deallocate(); dryL.free(); dryR.free() }
    private(set) var blockCount = 0
    private var listenBlocks = KitLoudnessBlocks()
    private var heardFrames = 0
    private(set) var listening = false
    // Meters.
    private var outPeak: Float = 0, inPeak: Float = 0, inPower: Float = 0, outPower: Float = 0
    /// GAIN MATCH's 3 s powers, input and output (before the match).
    private var matchIn = 0.0, matchOut = 0.0
    private var correlation = (0.0, 0.0, 0.0)
    /// The peaks' fall per sample (about 4 dB a second at any rate).
    private var peakDecay: Float = 0.99999
    private var reduction: Float = 0
    /// TARGET LOCK's ride on LOUDNESS GAIN (dB): read by the main thread when the lock comes off.
    private(set) var lockOffset: Float = 0
    /// LOUDNESS GAIN when the lock came off (NaN while locked or nothing is held).
    private var heldBase: Float = .nan
    private var gainMatchDB: Float = 0
    var latencySamples: Int { maximizer.latency }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        if sampleRate != rate || analyser.frames == 0 { analyser = MirrorAnalyser(sampleRate: sampleRate) }
        rate = sampleRate
        kIn.0.set(sampleRate: sampleRate); kIn.1.set(sampleRate: sampleRate)
        glue.set(attackMs: Finisher.glueAttackMs, releaseMs: Finisher.glueReleaseMs, sampleRate: sampleRate)
        envStep = max(1, Int((Finisher.stepSeconds * sampleRate).rounded()))
        detector.set(sampleRate: sampleRate)
        listenBlocks.subFrames = max(1, Int((0.1 * sampleRate).rounded()))
        peakDecay = Float(exp(-1 / (2.08 * sampleRate)))
        for k in eqKey.indices { eqKey[k] = .nan }
        dryL.free(); dryR.free()
        let cap = max(maximumFrames, 4096)
        dryL = KitStore(repeating: Float(0), count: cap); dryR = KitStore(repeating: Float(0), count: cap)
        dynamics.prepare(sampleRate: sampleRate); exciter.prepare(sampleRate: sampleRate)
        imager.prepare(sampleRate: sampleRate); maximizer.prepare(sampleRate: sampleRate)
        loudness.prepare(sampleRate: sampleRate)
        reset()
    }

    func reset() {
        eq.reset()
        glue.reset()
        glueRamp.snap(); widthRamp.snap(); inputRamp.snap(); outputRamp.snap(); matchRamp.snap()
        dynamics.reset(); exciter.reset(); imager.reset(); maximizer.reset()
        assistFade.snap(); dynFade.snap(); excFade.snap(); imgFade.snap()
    }

    /// The face's RESET for the loudness readings.
    func take(_ object: AnyObject) { if object is LufsMeter.Reset { loudness.reset() } }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let l = block.left, r = block.right
        listen(block, v)
        // In: peak and power (≈ 300 ms) after INPUT.
        guard v.on(Finisher.power) else {
            // Bypassed: still the same latency (the maximizer's delay with nothing to do).
            maximizer.process(l, r, n, on: false, drive: 1, ceilingDB: 0, mode: 0, characterMs: 80, transient: 0, interSample: false)
            meterInput(block); meterOutput(block)
            reduction = 0; gainMatchDB = 0
            return
        }
        inputRamp.set(KitMath.dbGain(v.f(FinisherSuite.input))); inputRamp.begin(frames: n)
        for i in 0..<n { let g = inputRamp.next(); l[i] *= g; r[i] *= g }
        meterInput(block)
        var powerIn = 0.0
        for i in 0..<n { powerIn += Double(l[i] * l[i] + r[i] * r[i]) }

        // ASSIST: the six-band EQ, CHARACTER and GLUE (what LISTEN sets); then WIDTH.
        if assistFade.start(v.on(FinisherSuite.assistOn), frames: n) { runFaded(&assistFade, block) { assist($0, v) } }
        widthRamp.set(v.f(Finisher.width) / 100); widthRamp.begin(frames: n)
        for i in 0..<n {
            let w = widthRamp.next()
            let mid = (l[i] + r[i]) * 0.5, side = (l[i] - r[i]) * 0.5 * w
            l[i] = mid + side; r[i] = mid - side
        }
        // DYNAMICS → EXCITER → IMAGER.
        if dynFade.start(v.on(FinisherSuite.dynOn), frames: n) {
            if dynFade.waking { dynamics.reset() }
            runFaded(&dynFade, block) { self.dynamics.process($0.left, $0.right, $0.frames, v) }
        } else { dynamics.idle() }
        if excFade.start(v.on(FinisherSuite.excOn), frames: n) {
            if excFade.waking { exciter.reset() }
            runFaded(&excFade, block) { self.exciter.process($0.left, $0.right, $0.frames, v) }
        }
        if imgFade.start(v.on(FinisherSuite.imgOn), frames: n) {
            if imgFade.waking { imager.reset() }
            runFaded(&imgFade, block) { self.imager.process($0.left, $0.right, $0.frames, v) }
        } else { imager.measure(l, r, n, v) }

        // MAXIMIZER, with TARGET LOCK's ride on LOUDNESS GAIN.
        let locked = v.on(FinisherSuite.lock) && v.on(FinisherSuite.maxOn)
        let base = v.f(Finisher.gain)
        if locked {
            heldBase = .nan
            let st = loudness.shortTerm, aim = v.f(FinisherSuite.targetLUFS)
            if st > aim - 20 && loudness.measuredFrames > Int(rate) {
                // At most 1 dB a second; a quarter of the miss per second.
                let step = min(max((aim - st) * 0.25, -1), 1) * Float(Double(n) / rate)
                lockOffset = min(max(lockOffset + step, -base), 24 - base)
            }
        } else if lockOffset != 0 {
            // Unlocked: the ride stays until LOUDNESS GAIN moves (the face writes the ride into it),
            // so the level never dips in between.
            if heldBase.isNaN { heldBase = base } else if heldBase != base { lockOffset = 0; heldBase = .nan }
        }
        maximizer.process(l, r, n, on: v.on(FinisherSuite.maxOn), drive: KitMath.dbGain(base + lockOffset), ceilingDB: v.f(Finisher.ceiling),
                          mode: v.int(FinisherSuite.maxMode), characterMs: FinisherSuite.releaseMs(character: v[FinisherSuite.maxCharacter]),
                          transient: v.f(FinisherSuite.transient) / 100, interSample: v.on(FinisherSuite.truePeak),
                          independence: (v.f(FinisherSuite.transientIndependence) / 100, v.f(FinisherSuite.sustainIndependence) / 100))
        reduction = min(maximizer.deepest, reduction + KitGRMeter.release(frames: n, sampleRate: rate))

        // GAIN MATCH (only ever down), then OUTPUT.
        var powerOut = 0.0
        for i in 0..<n { powerOut += Double(l[i] * l[i] + r[i] * r[i]) }
        let k = 1 - exp(-Double(n) / (3 * rate))
        // The input is measured where the latency puts it level with the output: close enough over 3 s.
        matchIn += k * (powerIn / Double(max(n, 1)) - matchIn); matchOut += k * (powerOut / Double(max(n, 1)) - matchOut)
        gainMatchDB = matchIn > 1e-10 && matchOut > 1e-10 ? Float(min(0, max(-24, 10 * log10(matchIn / matchOut)))) : 0
        matchRamp.set(v.on(FinisherSuite.gainMatch) ? KitMath.dbGain(gainMatchDB) : 1); matchRamp.begin(frames: n)
        outputRamp.set(KitMath.dbGain(v.f(FinisherSuite.output))); outputRamp.begin(frames: n)
        for i in 0..<n {
            let g = matchRamp.next() * outputRamp.next()
            l[i] *= g; r[i] *= g
        }
        meterOutput(block)
    }

    /// Runs `stage` on the block; while `fade` moves, blends it against the block as it came.
    @inline(__always) private func runFaded(_ fade: inout FinisherFade, _ block: StereoBlock, _ stage: (StereoBlock) -> Void) {
        let n = block.frames
        let blend = fade.fading && n <= dryL.count
        if blend { for i in 0..<n { dryL[i] = block.left[i]; dryR[i] = block.right[i] } }
        stage(block)
        guard blend else { return }
        for i in 0..<n {
            let k = fade.next()
            block.left[i] = dryL[i] + k * (block.left[i] - dryL[i])
            block.right[i] = dryR[i] + k * (block.right[i] - dryR[i])
        }
    }

    /// ASSIST: EQ, GLUE and CHARACTER in place.
    private func assist(_ block: StereoBlock, _ v: KitValues) {
        let sr = rate
        let character = v.int(Finisher.character)
        let amount = v[Finisher.eqAmount] / 100
        for b in 0..<7 {
            let k = b < 6 ? v[Finisher.eq1 + b] * amount : Double(character)
            guard k != eqKey[b] else { continue }
            eqKey[b] = k
            guard b < 6 else { continue }
            let kind: DAWBiquad.Kind = b == 0 ? .lowShelf : (b == 5 ? .highShelf : .peak)
            eq[b].set(kind, frequency: Finisher.eqHz[b], q: b == 0 || b == 5 ? 0.7 : 0.9, gainDB: k, sampleRate: sr)
        }
        self.glueRamp.set(v.f(Finisher.glue) / 100); self.glueRamp.begin(frames: block.frames)
        // The per-sample state in locals (no exclusive-access check per write), written back after.
        var glueRamp = self.glueRamp, glue = self.glue
        defer { self.glueRamp = glueRamp; self.glue = glue }
        eq.run(block.left, block.right, block.frames)
        for i in 0..<block.frames {
            let glueAmt = glueRamp.next()
            var l = block.left[i], r = block.right[i]
            if glueAmt > 0 {
                let c = Finisher.glueCurve(glueAmt)
                let g = glue.gain(level: max(abs(l), abs(r)), thresholdDB: c.threshold, ratio: c.ratio, kneeDB: Finisher.glueKneeDB)
                l *= g; r *= g
            }
            switch character {
            case 1: l = Shaper.tape(l * 1.2) / 1.2; r = Shaper.tape(r * 1.2) / 1.2
            case 2: l = Shaper.tube(l, bias: 0.05); r = Shaper.tube(r, bias: 0.05)
            default: break
            }
            block.left[i] = l; block.right[i] = r
        }
    }

    /// LISTEN: measure the input (spectrum + loudness) while the key is on.
    private func listen(_ block: StereoBlock, _ v: KitValues) {
        let listen = v.on(Finisher.analyze)
        if listen && !listening {
            analyser.clear(); blockCount = 0; heardFrames = 0; listenBlocks.clear()
            envCount = 0; envFrames = 0; envMax = 0; envSum = 0; envLevels = 0; detector.reset()
            kIn.0.reset(); kIn.1.reset()
        }
        listening = listen
        guard listen else { return }
        heardFrames += block.frames
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            analyser.feed((l + r) * 0.5)
            let kl = Double(kIn.0.process(l)), kr = Double(kIn.1.process(r))
            let p = max(abs(l), abs(r))
            envMax = max(envMax, p); envSum += kl * kl + kr * kr; envLevels += Double(detector.next(p)); envFrames += 1
            if envFrames == envStep {
                if envCount < Finisher.maxSteps {
                    envPeak[envCount] = envMax; envPower[envCount] = Float(envSum / Double(envFrames))
                    envLevel[envCount] = Float(envLevels / Double(envFrames)); envCount += 1
                }
                envMax = 0; envSum = 0; envLevels = 0; envFrames = 0
            }
            // A gating block (400 ms) every 100 ms once four steps have passed.
            if let b = listenBlocks.add(kl * kl + kr * kr), listenBlocks.filled == 4, blockCount < FinisherDSP.maxBlocks {
                blocks[blockCount] = b; blockCount += 1
            }
        }
    }

    @inline(__always) private func meterInput(_ block: StereoBlock) {
        var p: Float = 0, s: Float = 0
        for i in 0..<block.frames {
            let a = block.left[i], b = block.right[i]
            p = max(p, abs(a), abs(b)); s += (a * a + b * b) * 0.5
        }
        inPeak = max(p, inPeak * powf(peakDecay, Float(block.frames)))
        let k = 1 - expf(-Float(block.frames) / (0.3 * Float(rate)))
        inPower += k * (s / Float(max(block.frames, 1)) - inPower)
    }

    /// The LOUDNESS and PEAK meters read what leaves, powered or not.
    @inline(__always) private func meterOutput(_ block: StereoBlock) {
        loudness.measure(block.left, block.right, frames: block.frames)
        var p: Float = 0, s: Float = 0
        var lr = 0.0, ll = 0.0, rr = 0.0
        for i in 0..<block.frames {
            let a = block.left[i], b = block.right[i]
            p = max(p, abs(a), abs(b)); s += (a * a + b * b) * 0.5
            lr += Double(a * b); ll += Double(a * a); rr += Double(b * b)
        }
        outPeak = max(p, outPeak * powf(peakDecay, Float(block.frames)))
        let k = 1 - expf(-Float(block.frames) / (0.3 * Float(rate)))
        outPower += k * (s / Float(max(block.frames, 1)) - outPower)
        let kd = Double(k)
        correlation.0 += kd * (lr - correlation.0); correlation.1 += kd * (ll - correlation.1); correlation.2 += kd * (rr - correlation.2)
    }

    var gainReductionDB: Float { reduction }
    var readout: Float { loudness.momentary }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        typealias M = FinisherSuite.Meter
        @inline(__always) func db(_ x: Float) -> Float { x > 1e-6 ? 20 * log10f(x) : -120 }
        out[0] = loudness.momentary
        out[1] = db(outPeak)
        out[2] = reduction
        out[3] = Float(Double(heardFrames) / max(rate, 1))
        out[4] = listening ? 1 : 0
        out[M.inPeak] = db(inPeak); out[M.inRMS] = db(inPower.squareRoot()); out[M.outRMS] = db(outPower.squareRoot())
        out[M.shortTerm] = loudness.shortTerm; out[M.integrated] = loudness.integrated; out[M.range] = loudness.range
        out[M.truePeakMax] = db(max(loudness.peakL, loudness.peakR))
        out[M.lockOffset] = lockOffset; out[M.releaseMs] = maximizer.releaseNowMs; out[M.gainMatch] = gainMatchDB
        let c = correlation, d = (c.1 * c.2).squareRoot()
        out[M.correlation] = d > 1e-12 ? Float(c.0 / d) : 0
        out[M.limitNow] = maximizer.deepest
        out[M.measured] = Float(Double(loudness.measuredFrames) / max(rate, 1))
        for b in 0..<4 {
            out[M.compGR + b] = dynamics.meterComp[b]; out[M.limitGR + b] = dynamics.meterLimit[b]
            out[M.bandLevel + b] = dynamics.meterLevel[b]
            out[M.harmonics + b] = exciter.harmonics(b) * 100
            out[M.sideLevel + b] = imager.sidePower[b] > 1e-12 ? 10 * log10f(imager.sidePower[b]) : -120
        }
    }

    /// Main thread, after LISTEN: what was heard.
    func heard() -> (spectrum: [Double], lufs: Double) {
        let n = min(blockCount, FinisherDSP.maxBlocks)
        return (analyser.average, Finisher.integrated(Array(UnsafeBufferPointer(start: blocks, count: n))))
    }

    /// Main thread, after LISTEN: its 10 ms steps (for matching a reference).
    func heardEnvelope() -> Finisher.Envelope {
        let n = min(envCount, Finisher.maxSteps)
        return Finisher.Envelope(peak: Array(UnsafeBufferPointer(start: envPeak, count: n)), power: Array(UnsafeBufferPointer(start: envPower, count: n)),
                                 level: Array(UnsafeBufferPointer(start: envLevel, count: n)))
    }
}
