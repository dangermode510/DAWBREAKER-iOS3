// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - FLANGER, PHASER, ENSEMBLE: stock modulation Audio FX (2026-12-08)
//
// Three full-window stock plug-ins under Audio FX › MODULATION, each with its own engine (never
// a 500-series module's DSP or a reskin of CHORUS / SCANNER). Shared here: the LFO (`ModLFO`,
// free or locked to a TempoSync note value), the dry/wet law (MixLaw: MIX 100 % = dry and wet in
// equal parts, the deepest comb or notches) and OUTPUT. No latency, no allocation, no locks;
// every knob glides over one block. Faces: their approved faces (UI/PluginWebFace.swift), checked by
// tools/modfx/check.sh (tools/modfx/audit.swift).
//
//   FLANGER   one short swept delay per side (0.1–10 ms centre, swept up to three octaves
//             either way, exponentially, so the comb's teeth move evenly), feedback ±95 %
//             through a soft clip and a HIGH CUT, INVERT flips the wet for the hollow flange,
//             STEREO PHASE offsets the right side's LFO (0° = mono-like, 180° = opposed).
//   PHASER    2–12 first-order all-pass stages swept together (stages ÷ 2 notches) around
//             CENTRE (100 Hz–4 kHz) up to three octaves either way, feedback ±90 % for the
//             resonant peaks; the all-pass coefficient is updated every 8 samples and glides
//             between, so the sweep never zippers.
//   ENSEMBLE  2–6 bucket-brigade style voices off the mono sum: each a delay of 6–14 ms moved
//             by a slow LFO (RATE, DEPTH) and a fast one (SHIMMER RATE, SHIMMER), the voices
//             spaced evenly round both LFOs' cycles and spread across the stereo field
//             (SPREAD); the wet is band-limited (TONE) and, in BBD, gently saturated and darker,
//             like the chip.

/// A free-running or tempo-locked LFO (0 ..< 1 phase), read per sample.
struct ModLFO {
    private(set) var phase = 0.0

    mutating func reset() { phase = 0 }

    /// Cycles per sample for a free rate or a synced note value.
    @inline(__always) static func increment(rateHz: Double, sync: Bool, division: Int, sampleRate: Double) -> Double {
        let hz = sync ? TempoSync.hz(tempo: ModuleClock.tempo, division: division) : rateHz
        return max(0, hz) / max(sampleRate, 1)
    }

    @inline(__always) mutating func advance(_ inc: Double) {
        phase += inc
        if phase >= 1 { phase -= floor(phase) }
    }

    /// −1…1 at `phase + offset` cycles: sine or triangle.
    @inline(__always) static func wave(_ p: Double, triangle: Bool) -> Double {
        let x = p - floor(p)
        if triangle { return x < 0.5 ? 4 * x - 1 : 3 - 4 * x }
        return sin(2 * Double.pi * x)
    }
}

/// MIX on the shared law: dry and wet gains for a MIX of 0…100 % (100 % = equal parts).
@inline(__always) func modMixGains(_ mixPercent: Float) -> (dry: Float, wet: Float) {
    let w = MixLaw.wet(mixPercent / 100)
    return (1 - 0.5 * w, 0.5 * w)
}

// MARK: FLANGER

enum StockFlanger {
    static let typeID = "danger.stockflanger"
    static let shapes = ["SINE", "TRIANGLE"]
    static let params: [KitParam] = [
        .knob("flanger.rate", "RATE", 0.02, 10, 0.3, .hertz, log: true),
        .toggle("flanger.sync", "SYNC"),
        .steps("flanger.division", "NOTE", TempoSync.names, 2),
        .knob("flanger.depth", "DEPTH", 0, 100, 70, .percent),
        .knob("flanger.delay", "DELAY", 0.1, 10, 1.5, .milliseconds, log: true),
        .knob("flanger.feedback", "FEEDBACK", -95, 95, 50, .percent),
        .knob("flanger.stereo", "STEREO PHASE", 0, 180, 90),
        .steps("flanger.shape", "SHAPE", shapes, 1),
        .knob("flanger.highcut", "HIGH CUT", 1000, 20000, 12000, .hertz, log: true),
        .toggle("flanger.invert", "INVERT"),
        .knob("flanger.mix", "MIX", 0, 100, 100, .percent),
        .knob("flanger.output", "OUTPUT", -12, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let rate = ix["flanger.rate"], sync = ix["flanger.sync"], division = ix["flanger.division"]
    static let depth = ix["flanger.depth"], delay = ix["flanger.delay"], feedback = ix["flanger.feedback"]
    static let stereo = ix["flanger.stereo"], shape = ix["flanger.shape"], highCut = ix["flanger.highcut"]
    static let invert = ix["flanger.invert"], mix = ix["flanger.mix"], output = ix["flanger.output"]

    /// How far DEPTH 100 % sweeps the delay either way, in octaves (×8 … ÷8).
    static let sweepOctaves = 3.0
    static let minDelayMs = 0.05, maxDelayMs = 20.0
    /// The delay (ms) at LFO value `lfo` (−1…1).
    @inline(__always) static func delayMs(centre: Double, depth: Double, lfo: Double) -> Double {
        min(max(centre * exp2(sweepOctaves * depth * lfo), minDelayMs), maxDelayMs)
    }
    /// Meters: 0 / 1 the left / right delay now (ms), 2 the wet level.
    enum Meter { static let left = 0, right = 1, level = 2 }
}

final class StockFlangerDSP: KitEffectDSP {
    private var sampleRate = 48_000.0
    private var lineL = KitDelay(capacity: 2048), lineR = KitDelay(capacity: 2048)
    private var lfo = ModLFO()
    private var fbL: Float = 0, fbR: Float = 0, lpL: Float = 0, lpR: Float = 0
    private var dryRamp = GainRamp(), wetRamp = GainRamp(), outRamp = GainRamp(), fbRamp = GainRamp()
    private var centreRamp = GainRamp(), depthRamp = GainRamp()
    private var nowL: Float = 0, nowR: Float = 0, level: Float = 0
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { 1.5 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = max(sampleRate, 8000)
        let capacity = Int(self.sampleRate * StockFlanger.maxDelayMs / 1000) + 16
        lineL = KitDelay(capacity: capacity); lineR = KitDelay(capacity: capacity)
        reset()
    }
    func reset() {
        lineL.reset(); lineR.reset(); lfo.reset()
        fbL = 0; fbR = 0; lpL = 0; lpR = 0
        dryRamp.snap(); wetRamp.snap(); outRamp.snap(); fbRamp.snap(); centreRamp.snap(); depthRamp.snap()
        level = 0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let inc = ModLFO.increment(rateHz: v[StockFlanger.rate], sync: v.on(StockFlanger.sync),
                                   division: v.int(StockFlanger.division), sampleRate: sampleRate)
        let (dry, wet) = modMixGains(v.f(StockFlanger.mix))
        let sign: Float = v.on(StockFlanger.invert) ? -1 : 1
        dryRamp.set(dry); dryRamp.begin(frames: n)
        wetRamp.set(wet * sign); wetRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(StockFlanger.output))); outRamp.begin(frames: n)
        fbRamp.set(v.f(StockFlanger.feedback) / 100); fbRamp.begin(frames: n)
        centreRamp.set(v.f(StockFlanger.delay)); centreRamp.begin(frames: n)
        depthRamp.set(v.f(StockFlanger.depth) / 100); depthRamp.begin(frames: n)
        let triangle = v.int(StockFlanger.shape) == 1
        let offset = v[StockFlanger.stereo] / 360
        let coef = 1 - expf(-2 * Float.pi * v.f(StockFlanger.highCut) / Float(sampleRate))
        let perMs = sampleRate / 1000
        var peak: Float = 0
        // The LFO runs as a local copy (written back after the loop): a stored `var` of the class
        // that a mutating call changes once a sample costs a run-time exclusivity check. Same maths.
        var lfo = self.lfo
        for i in 0..<n {
            let l = block.left[i], r = block.right[i]
            let centre = Double(centreRamp.next()), depth = Double(depthRamp.next()), fb = fbRamp.next()
            lineL.push(l + fb * Shaper.tanhFast(fbL))
            lineR.push(r + fb * Shaper.tanhFast(fbR))
            let dl = StockFlanger.delayMs(centre: centre, depth: depth, lfo: ModLFO.wave(lfo.phase, triangle: triangle))
            let dr = StockFlanger.delayMs(centre: centre, depth: depth, lfo: ModLFO.wave(lfo.phase + offset, triangle: triangle))
            // KitDelay.read(1) is the sample just pushed: a delay of d samples reads d + 1.
            let yl = lineL.read(Float(dl * perMs) + 1), yr = lineR.read(Float(dr * perMs) + 1)
            lpL += coef * (yl - lpL); lpR += coef * (yr - lpR)
            fbL = lpL; fbR = lpR
            let d = dryRamp.next(), w = wetRamp.next(), o = outRamp.next()
            block.left[i] = (l * d + lpL * w) * o
            block.right[i] = (r * d + lpR * w) * o
            peak = max(peak, abs(lpL), abs(lpR))
            lfo.advance(inc)
            if i == n - 1 { nowL = Float(dl); nowR = Float(dr) }
        }
        self.lfo = lfo
        if !(lpL + lpR + fbL + fbR).isFinite { lpL = 0; lpR = 0; fbL = 0; fbR = 0; lineL.reset(); lineR.reset() }
        level = peak
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[StockFlanger.Meter.left] = nowL
        out[StockFlanger.Meter.right] = nowR
        out[StockFlanger.Meter.level] = level
    }
}

// MARK: PHASER

enum StockPhaser {
    static let typeID = "danger.stockphaser"
    static let stageNames = ["2", "4", "6", "8", "10", "12"]
    static let maxStages = 12
    static let params: [KitParam] = [
        .knob("phaser.rate", "RATE", 0.02, 10, 0.4, .hertz, log: true),
        .toggle("phaser.sync", "SYNC"),
        .steps("phaser.division", "NOTE", TempoSync.names, 1),
        .steps("phaser.stages", "STAGES", stageNames, 1),
        .knob("phaser.depth", "DEPTH", 0, 100, 70, .percent),
        .knob("phaser.centre", "CENTRE", 100, 4000, 700, .hertz, log: true),
        .knob("phaser.feedback", "FEEDBACK", -90, 90, 40, .percent),
        .knob("phaser.stereo", "STEREO PHASE", 0, 180, 90),
        .steps("phaser.shape", "SHAPE", StockFlanger.shapes, 0),
        .knob("phaser.mix", "MIX", 0, 100, 100, .percent),
        .knob("phaser.output", "OUTPUT", -12, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let rate = ix["phaser.rate"], sync = ix["phaser.sync"], division = ix["phaser.division"]
    static let stages = ix["phaser.stages"], depth = ix["phaser.depth"], centre = ix["phaser.centre"]
    static let feedback = ix["phaser.feedback"], stereo = ix["phaser.stereo"], shape = ix["phaser.shape"]
    static let mix = ix["phaser.mix"], output = ix["phaser.output"]

    static let sweepOctaves = 3.0
    /// The all-pass corner (Hz) at LFO value `lfo` (−1…1).
    @inline(__always) static func cornerHz(centre: Double, depth: Double, lfo: Double, sampleRate: Double) -> Double {
        min(max(centre * exp2(sweepOctaves * depth * lfo), 20), sampleRate * 0.45)
    }
    /// The first-order all-pass coefficient for a corner.
    @inline(__always) static func coefficient(_ hz: Double, sampleRate: Double) -> Float {
        let t = tan(Double.pi * hz / sampleRate)
        return Float((t - 1) / (t + 1))
    }
    /// How many stages a STAGES setting runs.
    @inline(__always) static func stageCount(_ setting: Int) -> Int { 2 * (min(max(setting, 0), stageNames.count - 1) + 1) }
    /// Meters: 0 / 1 the left / right corner now (Hz), 2 the wet level.
    enum Meter { static let left = 0, right = 1, level = 2 }
}

final class StockPhaserDSP: KitEffectDSP {
    private static let controlStep = 8
    private var sampleRate = 48_000.0
    private let xL = KitStore(repeating: Float(0), count: StockPhaser.maxStages), yL = KitStore(repeating: Float(0), count: StockPhaser.maxStages)
    private let xR = KitStore(repeating: Float(0), count: StockPhaser.maxStages), yR = KitStore(repeating: Float(0), count: StockPhaser.maxStages)
    private var lfo = ModLFO()
    private var aL: Float = 0, aR: Float = 0, stepL: Float = 0, stepR: Float = 0, countdown = 0
    private var fbL: Float = 0, fbR: Float = 0
    private var dryRamp = GainRamp(), wetRamp = GainRamp(), outRamp = GainRamp(), fbRamp = GainRamp()
    private var nowL: Float = 0, nowR: Float = 0, level: Float = 0
    private var primed = false
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { 0.5 }

    deinit { xL.free(); yL.free(); xR.free(); yR.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) { self.sampleRate = max(sampleRate, 8000); reset() }
    func reset() {
        for k in 0..<StockPhaser.maxStages { xL[k] = 0; yL[k] = 0; xR[k] = 0; yR[k] = 0 }
        lfo.reset(); countdown = 0; primed = false
        fbL = 0; fbR = 0; stepL = 0; stepR = 0
        dryRamp.snap(); wetRamp.snap(); outRamp.snap(); fbRamp.snap()
        level = 0
    }

    @inline(__always) private func chain(_ input: Float, _ a: Float, _ x: KitStore<Float>, _ y: KitStore<Float>, _ count: Int) -> Float {
        var s = input
        for k in 0..<count {
            // y[n] = a·x[n] + x[n−1] − a·y[n−1]
            let out = a * s + x[k] - a * y[k]
            x[k] = s; y[k] = out
            s = out
        }
        return s
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let inc = ModLFO.increment(rateHz: v[StockPhaser.rate], sync: v.on(StockPhaser.sync),
                                   division: v.int(StockPhaser.division), sampleRate: sampleRate)
        let (dry, wet) = modMixGains(v.f(StockPhaser.mix))
        dryRamp.set(dry); dryRamp.begin(frames: n)
        wetRamp.set(wet); wetRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(StockPhaser.output))); outRamp.begin(frames: n)
        fbRamp.set(v.f(StockPhaser.feedback) / 100); fbRamp.begin(frames: n)
        let count = StockPhaser.stageCount(v.int(StockPhaser.stages))
        let triangle = v.int(StockPhaser.shape) == 1
        let offset = v[StockPhaser.stereo] / 360
        let centre = v[StockPhaser.centre], depth = v[StockPhaser.depth] / 100
        let step = StockPhaserDSP.controlStep
        var hzL = 0.0, hzR = 0.0
        var peak: Float = 0
        // The LFO runs as a local copy (written back after the loop): a stored `var` of the class
        // that a mutating call changes once a sample costs a run-time exclusivity check. Same maths.
        var lfo = self.lfo
        for i in 0..<n {
            if countdown == 0 {
                // The coefficient where the LFO will be `step` samples from now; glide to it.
                let ahead = lfo.phase + inc * Double(step)
                hzL = StockPhaser.cornerHz(centre: centre, depth: depth, lfo: ModLFO.wave(ahead, triangle: triangle), sampleRate: sampleRate)
                hzR = StockPhaser.cornerHz(centre: centre, depth: depth, lfo: ModLFO.wave(ahead + offset, triangle: triangle), sampleRate: sampleRate)
                let tl = StockPhaser.coefficient(hzL, sampleRate: sampleRate), tr = StockPhaser.coefficient(hzR, sampleRate: sampleRate)
                if !primed { aL = tl; aR = tr; primed = true }
                stepL = (tl - aL) / Float(step); stepR = (tr - aR) / Float(step)
                countdown = step
                nowL = Float(hzL); nowR = Float(hzR)
            }
            aL += stepL; aR += stepR
            countdown -= 1
            let l = block.left[i], r = block.right[i], fb = fbRamp.next()
            let wl = chain(l + fb * fbL, aL, xL, yL, count)
            let wr = chain(r + fb * fbR, aR, xR, yR, count)
            fbL = Shaper.tanhFast(wl); fbR = Shaper.tanhFast(wr)
            let d = dryRamp.next(), w = wetRamp.next(), o = outRamp.next()
            block.left[i] = (l * d + wl * w) * o
            block.right[i] = (r * d + wr * w) * o
            peak = max(peak, abs(wl), abs(wr))
            lfo.advance(inc)
        }
        self.lfo = lfo
        if !(fbL + fbR).isFinite { reset() }
        level = peak
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[StockPhaser.Meter.left] = nowL
        out[StockPhaser.Meter.right] = nowR
        out[StockPhaser.Meter.level] = level
    }
}

// MARK: ENSEMBLE

enum StockEnsemble {
    static let typeID = "danger.stockensemble"
    static let characters = ["CLEAN", "BBD"]
    static let maxVoices = 6
    static let params: [KitParam] = [
        .count("ensemble.voices", "VOICES", 2, maxVoices, 3),
        .knob("ensemble.rate", "RATE", 0.05, 5, 0.6, .hertz, log: true),
        .knob("ensemble.depth", "DEPTH", 0, 100, 55, .percent),
        .knob("ensemble.shimmerrate", "SHIMMER RATE", 2, 12, 6, .hertz),
        .knob("ensemble.shimmer", "SHIMMER", 0, 100, 30, .percent),
        .knob("ensemble.spread", "SPREAD", 0, 100, 80, .percent),
        .knob("ensemble.tone", "TONE", 2000, 16000, 9000, .hertz, log: true),
        .steps("ensemble.character", "CHARACTER", characters, 1),
        .knob("ensemble.mix", "MIX", 0, 100, 60, .percent),
        .knob("ensemble.output", "OUTPUT", -12, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let voices = ix["ensemble.voices"], rate = ix["ensemble.rate"], depth = ix["ensemble.depth"]
    static let shimmerRate = ix["ensemble.shimmerrate"], shimmer = ix["ensemble.shimmer"], spread = ix["ensemble.spread"]
    static let tone = ix["ensemble.tone"], character = ix["ensemble.character"], mix = ix["ensemble.mix"], output = ix["ensemble.output"]

    /// A voice's resting delay (ms): 6 ms for the first, then 1.6 ms apart.
    @inline(__always) static func baseMs(_ voice: Int) -> Double { 6 + 1.6 * Double(voice) }
    /// The slow sweep (ms either way) at DEPTH 100 %, and the fast one at SHIMMER 100 %.
    static let slowMs = 3.2, fastMs = 0.45
    /// A voice's place in the stereo field (−1 left … 1 right) at SPREAD 100 %.
    @inline(__always) static func pan(_ voice: Int, of count: Int) -> Float {
        count < 2 ? 0 : Float(voice) / Float(count - 1) * 2 - 1
    }
    /// Meters 0 ..< 6: each voice's delay now (ms), 0 for a voice not playing.
    enum Meter { static let firstVoice = 0 }
}

final class StockEnsembleDSP: KitEffectDSP {
    private var sampleRate = 48_000.0
    private var line = KitDelay(capacity: 2048)
    private var slow = ModLFO(), fast = ModLFO()
    private var lpL: Float = 0, lpR: Float = 0, lp2L: Float = 0, lp2R: Float = 0
    private var hpL: Float = 0, hpR: Float = 0
    private var dryRamp = GainRamp(), wetRamp = GainRamp(), outRamp = GainRamp()
    private var depthRamp = GainRamp(), shimmerRamp = GainRamp(), spreadRamp = GainRamp()
    private let now = KitStore(repeating: Float(0), count: StockEnsemble.maxVoices)
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { 0.1 }

    deinit { now.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = max(sampleRate, 8000)
        let longest = StockEnsemble.baseMs(StockEnsemble.maxVoices - 1) + StockEnsemble.slowMs + StockEnsemble.fastMs + 2
        line = KitDelay(capacity: Int(self.sampleRate * longest / 1000) + 16)
        reset()
    }
    func reset() {
        line.reset(); slow.reset(); fast.reset()
        lpL = 0; lpR = 0; lp2L = 0; lp2R = 0; hpL = 0; hpR = 0
        dryRamp.snap(); wetRamp.snap(); outRamp.snap(); depthRamp.snap(); shimmerRamp.snap(); spreadRamp.snap()
        for k in 0..<StockEnsemble.maxVoices { now[k] = 0 }
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let count = min(max(v.int(StockEnsemble.voices), 2), StockEnsemble.maxVoices)
        let (dry, wet) = modMixGains(v.f(StockEnsemble.mix))
        dryRamp.set(dry); dryRamp.begin(frames: n)
        // The voices sum to the level of one (equal power): more voices never get louder.
        wetRamp.set(wet * 2 / sqrtf(Float(count))); wetRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(StockEnsemble.output))); outRamp.begin(frames: n)
        depthRamp.set(v.f(StockEnsemble.depth) / 100); depthRamp.begin(frames: n)
        shimmerRamp.set(v.f(StockEnsemble.shimmer) / 100); shimmerRamp.begin(frames: n)
        spreadRamp.set(v.f(StockEnsemble.spread) / 100); spreadRamp.begin(frames: n)
        let slowInc = v[StockEnsemble.rate] / sampleRate, fastInc = v[StockEnsemble.shimmerRate] / sampleRate
        let bbd = v.int(StockEnsemble.character) == 1
        // TONE sets the band limit (BBD: a second pole, darker, like the chip's filters).
        let toneHz = v.f(StockEnsemble.tone) * (bbd ? 0.8 : 1)
        let coef = 1 - expf(-2 * Float.pi * toneHz / Float(sampleRate))
        let hpCoef = 1 - expf(-2 * Float.pi * 90 / Float(sampleRate))
        let perMs = sampleRate / 1000
        let phaseStep = 1.0 / Double(count)
        // Both LFOs run as local copies (written back after the loop): a stored `var` of the class
        // that a mutating call changes once a sample costs a run-time exclusivity check. Same maths.
        var slow = self.slow, fast = self.fast
        for i in 0..<n {
            let l = block.left[i], r = block.right[i]
            line.push(0.5 * (l + r))
            let depth = Double(depthRamp.next()), shimmer = Double(shimmerRamp.next()), spread = spreadRamp.next()
            var sl: Float = 0, sr: Float = 0
            for k in 0..<count {
                let p = Double(k) * phaseStep
                let ms = StockEnsemble.baseMs(k)
                    + StockEnsemble.slowMs * depth * ModLFO.wave(slow.phase + p, triangle: false)
                    + StockEnsemble.fastMs * shimmer * ModLFO.wave(fast.phase + p, triangle: false)
                let y = line.read(Float(ms * perMs) + 1)
                // Equal-power pan across the field.
                let pan = StockEnsemble.pan(k, of: count) * spread
                let angle = (pan + 1) * Float.pi / 4
                sl += y * cosf(angle); sr += y * sinf(angle)
                if i == n - 1 { now[k] = Float(ms) }
            }
            if bbd { sl = Shaper.tanhFast(sl * 1.4) / 1.4; sr = Shaper.tanhFast(sr * 1.4) / 1.4 }
            lpL += coef * (sl - lpL); lpR += coef * (sr - lpR)
            var wl = lpL, wr = lpR
            if bbd { lp2L += coef * (lpL - lp2L); lp2R += coef * (lpR - lp2R); wl = lp2L; wr = lp2R }
            // A gentle high-pass keeps the wet from thickening the low end.
            hpL += hpCoef * (wl - hpL); hpR += hpCoef * (wr - hpR)
            wl -= hpL; wr -= hpR
            let d = dryRamp.next(), w = wetRamp.next(), o = outRamp.next()
            block.left[i] = (l * d + wl * w) * o
            block.right[i] = (r * d + wr * w) * o
            slow.advance(slowInc); fast.advance(fastInc)
        }
        self.slow = slow; self.fast = fast
        for k in count..<StockEnsemble.maxVoices { now[k] = 0 }
        if !(lpL + lpR + lp2L + lp2R + hpL + hpR).isFinite { reset() }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for k in 0..<StockEnsemble.maxVoices { out[StockEnsemble.Meter.firstVoice + k] = now[k] }
    }
}
