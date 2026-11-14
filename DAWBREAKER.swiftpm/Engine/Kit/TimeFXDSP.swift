// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OFFSET, TAPGRID and HALO (DSP)

// MARK: OFFSET: per-channel sample delay

/// Delays each side by a whole number of samples (0…9600, 200 ms at 48 kHz) to line up
/// microphones or to widen; phase flips and channel swap. The delay is the effect, so the
/// processor reports no latency.
enum Offset {
    static let maxSamples = 9600
    static let params: [KitParam] = [
        .count("offset.left", "LEFT", 0, maxSamples, 0),
        .count("offset.right", "RIGHT", 0, maxSamples, 0),
        .toggle("offset.link", "LINK", auto: false),
        .toggle("offset.flipL", "Ø LEFT"),
        .toggle("offset.flipR", "Ø RIGHT"),
        .toggle("offset.swap", "SWAP"),
        .knob("offset.output", "OUTPUT", -24, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let left = ix["offset.left"], right = ix["offset.right"], flipL = ix["offset.flipL"], flipR = ix["offset.flipR"]
    static let swap = ix["offset.swap"], output = ix["offset.output"]
}

final class OffsetDSP: KitEffectDSP {
    private var l = KitDelay(capacity: Offset.maxSamples + 8)
    private var r = KitDelay(capacity: Offset.maxSamples + 8)
    /// OUTPUT, per sample (a knob that moves never steps the level).
    private var level = GainRamp()
    var latencySamples: Int { 0 }
    func prepare(sampleRate: Double, maximumFrames: Int) { reset() }
    func reset() { l.reset(); r.reset(); level.snap() }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let dl = v.int(Offset.left), dr = v.int(Offset.right)
        level.set(KitMath.dbGain(v.f(Offset.output))); level.begin(frames: block.frames)
        let signL: Float = v.on(Offset.flipL) ? -1 : 1, signR: Float = v.on(Offset.flipR) ? -1 : 1
        let swap = v.on(Offset.swap)
        for i in 0..<block.frames {
            let g = level.next(), gl = signL * g, gr = signR * g
            let inL = swap ? block.right[i] : block.left[i]
            let inR = swap ? block.left[i] : block.right[i]
            l.push(inL); r.push(inR)
            block.left[i] = (dl == 0 ? inL : l.readInt(dl + 1)) * gl
            block.right[i] = (dr == 0 ? inR : r.readInt(dr + 1)) * gr
        }
    }
}

// MARK: TAPGRID: up to 26 taps

enum TapGrid {
    static let maxTaps = 26
    static let maxMs = TapGridTiming.maxMs
    static let grids = TapGridTiming.grids
    static let gridBeats = TapGridTiming.beats

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .count("tapgrid.taps", "TAPS", 1, maxTaps, 4),
            .toggle("tapgrid.sync", "SYNC", on: true),
            .steps("tapgrid.grid", "GRID", grids, 5),
            .knob("tapgrid.feedback", "FEEDBACK", 0, 95, 20, .percent),
            .count("tapgrid.fbtap", "FB TAP", 1, maxTaps, 4),
            .knob("tapgrid.mix", "MIX", 0, 100, 35, .percent),
            .knob("tapgrid.lowcut", "LOW CUT", 20, 2000, 80, .hertz, log: true),
            .knob("tapgrid.highcut", "HIGH CUT", 1000, 20000, 12000, .hertz, log: true),
            .count("tapgrid.selected", "TAP", 1, maxTaps, 1, auto: false)
        ]
        for t in 1...maxTaps {
            let d = defaultTap(t)
            p.append(.knob("tapgrid.time\(t)", "T\(t) TIME", 1, maxMs, d.ms, .milliseconds, log: true, auto: t <= 8))
            p.append(.knob("tapgrid.level\(t)", "T\(t) LEVEL", -60, 6, d.level, .decibels, auto: t <= 8))
            p.append(.knob("tapgrid.pan\(t)", "T\(t) PAN", -1, 1, d.pan, .pan, auto: t <= 8))
            p.append(.knob("tapgrid.cutoff\(t)", "T\(t) TONE", 200, 20000, 20000, .hertz, log: true, auto: t <= 8))
            p.append(.knob("tapgrid.pitch\(t)", "T\(t) PITCH", -12, 12, 0, auto: t <= 8))
            p.append(.toggle("tapgrid.mute\(t)", "T\(t) MUTE", auto: false))
        }
        return p
    }()

    static func defaultTap(_ t: Int) -> (ms: Double, level: Double, pan: Double) {
        (Double(t) * 250, -3 - Double(t - 1) * 3, t % 2 == 1 ? -0.5 : 0.5)
    }

    static let ix = KitIndex(params)
    static let taps = ix["tapgrid.taps"], sync = ix["tapgrid.sync"], grid = ix["tapgrid.grid"], feedback = ix["tapgrid.feedback"]
    static let fbTap = ix["tapgrid.fbtap"], mix = ix["tapgrid.mix"], lowCut = ix["tapgrid.lowcut"], highCut = ix["tapgrid.highcut"]
    static let firstTap = ix["tapgrid.time1"]
    /// Per-tap fields, after `firstTap`: time, level, pan, cutoff, pitch, mute.
    static let fields = 6

    /// A tap's time in ms as it plays (snapped to the grid when synced).
    static func playedMs(_ ms: Double, sync: Bool, grid: Int, tempo: Double) -> Double {
        TapGridTiming.playedMs(ms, sync: sync, grid: grid, tempo: tempo)
    }
}

/// One tap: a reader on the shared line with its own pitch (two crossfading heads), tone and pan.
private struct TapVoice {
    var phase: Float = 0
    var tone = DAWOnePole()
    var toneHz: Float = -1
}

final class TapGridDSP: KitEffectDSP {
    private var line = KitDelay(capacity: 8)
    private var voices = [TapVoice](repeating: TapVoice(), count: TapGrid.maxTaps)
    private var low = DAWStereoBiquad(), high = DAWStereoBiquad()
    private var filterKey: (Float, Float) = (-1, -1)
    private var rate: Double = 48_000
    private var fbSample: Float = 0
    private var dcL = DCBlocker()
    private var levels = [Float](repeating: 0, count: TapGrid.maxTaps)
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { TapGrid.maxMs / 1000 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        line = KitDelay(capacity: Int((TapGrid.maxMs / 1000 + 0.2) * sampleRate))
        reset()
    }

    func reset() {
        line.reset()
        for i in voices.indices { voices[i].phase = 0; voices[i].tone.reset() }
        low.reset(); high.reset()
        fbSample = 0
        filterKey = (-1, -1)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let sr = Float(rate)
        let count = v.int(TapGrid.taps)
        let sync = v.on(TapGrid.sync), grid = v.int(TapGrid.grid)
        let tempo = ModuleClock.tempo
        let fb = v.f(TapGrid.feedback) / 100
        let fbIndex = min(max(v.int(TapGrid.fbTap), 1), count) - 1
        let mix = MixLaw.wet(v.f(TapGrid.mix) / 100)
        let lc = v.f(TapGrid.lowCut), hc = v.f(TapGrid.highCut)
        if filterKey.0 != lc || filterKey.1 != hc {
            filterKey = (lc, hc)
            low.set(.highpass, frequency: Double(lc), q: 0.71, sampleRate: rate)
            high.set(.lowpass, frequency: Double(hc), q: 0.71, sampleRate: rate)
        }
        // Per tap, once per block.
        withUnsafeTemporaryAllocation(of: Float.self, capacity: TapGrid.maxTaps * 5) { tmp in
            for t in 0..<count {
                let b = TapGrid.firstTap + t * TapGrid.fields
                let ms = TapGrid.playedMs(v[b], sync: sync, grid: grid, tempo: tempo)
                tmp[t * 5] = Float(ms / 1000) * sr
                tmp[t * 5 + 1] = v[b + 5] >= 0.5 ? 0 : KitMath.dbGain(v.f(b + 1))
                tmp[t * 5 + 2] = v.f(b + 2)
                let cut = v.f(b + 3)
                if voices[t].toneHz != cut { voices[t].toneHz = cut; voices[t].tone.setLowpass(frequency: Double(cut), sampleRate: rate) }
                tmp[t * 5 + 3] = powf(2, v.f(b + 4) / 12)
            }
            // Pitch heads: a 60 ms window that sweeps for the ratio.
            let window = 0.06 * sr
            for i in 0..<block.frames {
                let dryL = block.left[i], dryR = block.right[i]
                var input = (dryL + dryR) * 0.5
                input = dcL.process(input + fbSample * fb)
                line.push(Shaper.tanhFast(input))
                var wetL: Float = 0, wetR: Float = 0
                var fbNext: Float = 0
                for t in 0..<count {
                    let d = tmp[t * 5], g = tmp[t * 5 + 1]
                    let ratio = tmp[t * 5 + 3]
                    var s: Float
                    if abs(ratio - 1) < 0.0005 {
                        s = line.read(d)
                    } else {
                        // Two heads half a window apart; each fades in and out (triangle).
                        var ph = voices[t].phase + (1 - ratio) / window
                        if ph >= 1 { ph -= 1 }
                        if ph < 0 { ph += 1 }
                        voices[t].phase = ph
                        var ph2 = ph + 0.5
                        if ph2 >= 1 { ph2 -= 1 }
                        let a = line.read(d + ph * window), bb = line.read(d + ph2 * window)
                        let wa = 1 - abs(2 * ph - 1), wb = 1 - abs(2 * ph2 - 1)
                        s = a * wa + bb * wb
                    }
                    s = voices[t].tone.process(s)
                    if t == fbIndex { fbNext = s }
                    let (pl, pr) = KitMath.pan(tmp[t * 5 + 2])
                    wetL += s * g * pl
                    wetR += s * g * pr
                    levels[t] = max(levels[t] * 0.9995, abs(s * g))
                }
                fbSample = fbNext
                wetL = high.l.process(low.l.process(wetL))
                wetR = high.r.process(low.r.process(wetR))
                block.left[i] = dryL * (1 - mix) + wetL * mix * 1.41
                block.right[i] = dryR * (1 - mix) + wetR * mix * 1.41
            }
        }
        for t in count..<TapGrid.maxTaps { levels[t] = 0 }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for t in 0..<min(TapGrid.maxTaps, KitMailbox.meterCount) { out[t] = levels[t] }
    }
}

// MARK: HALO: algorithmic reverb

enum Halo {
    static let rooms = ["ROOM", "HALL", "CHAMBER", "PLATE", "CATHEDRAL", "BLOOM", "SMOOTH", "DARK"]
    static let params: [KitParam] = [
        .steps("halo.room", "SPACE", rooms, 1),
        .knob("halo.predelay", "PRE-DELAY", 0, 250, 20, .milliseconds),
        .knob("halo.decay", "DECAY", 0.2, 30, 2.4, log: true),
        .knob("halo.size", "SIZE", 0, 100, 60, .percent),
        .knob("halo.density", "DENSITY", 0, 100, 70, .percent),
        .knob("halo.attack", "ATTACK", 0, 100, 10, .percent),
        .knob("halo.early", "EARLY", 0, 100, 40, .percent),
        .knob("halo.lowmult", "LOW DECAY", 0.25, 4, 1.2, log: true),
        .knob("halo.lowfreq", "LOW FREQ", 50, 1000, 250, .hertz, log: true),
        .knob("halo.highmult", "HIGH DECAY", 0.1, 2, 0.6, log: true),
        .knob("halo.highfreq", "HIGH FREQ", 1000, 16000, 5000, .hertz, log: true),
        .knob("halo.moddepth", "MOD DEPTH", 0, 100, 25, .percent),
        .knob("halo.modrate", "MOD RATE", 0.05, 5, 0.6, log: true),
        .knob("halo.width", "WIDTH", 0, 150, 100, .percent),
        .knob("halo.lowcut", "LOW CUT", 20, 1000, 60, .hertz, log: true),
        .knob("halo.highcut", "HIGH CUT", 1000, 20000, 14000, .hertz, log: true),
        .toggle("halo.freeze", "FREEZE"),
        .knob("halo.mix", "MIX", 0, 100, 30, .percent)
    ]
    static let ix = KitIndex(params)
    static let room = ix["halo.room"], predelay = ix["halo.predelay"], decay = ix["halo.decay"], size = ix["halo.size"]
    static let density = ix["halo.density"], attack = ix["halo.attack"], early = ix["halo.early"]
    static let lowMult = ix["halo.lowmult"], lowFreq = ix["halo.lowfreq"], highMult = ix["halo.highmult"], highFreq = ix["halo.highfreq"]
    static let modDepth = ix["halo.moddepth"], modRate = ix["halo.modrate"], width = ix["halo.width"]
    static let lowCut = ix["halo.lowcut"], highCut = ix["halo.highcut"], freeze = ix["halo.freeze"], mix = ix["halo.mix"]

    /// Base line lengths (ms) per space, scaled by SIZE. Mutually prime-ish so modes don't stack.
    static func lineMs(_ room: Int) -> [Double] {
        switch room {
        case 0: return [11.3, 13.7, 17.1, 19.9, 23.3, 27.1, 29.9, 33.7]          // ROOM
        case 2: return [17.9, 21.1, 25.3, 28.9, 33.1, 37.3, 41.9, 45.7]          // CHAMBER
        case 3: return [7.1, 9.7, 12.1, 14.3, 16.9, 19.1, 22.3, 24.7]            // PLATE (dense, bright)
        case 4: return [41.3, 49.7, 57.1, 63.9, 71.3, 79.1, 87.7, 97.3]          // CATHEDRAL
        case 5: return [29.1, 35.3, 41.7, 47.9, 53.3, 61.1, 67.9, 73.3]          // BLOOM (slow build)
        case 6: return [23.9, 27.7, 31.3, 36.1, 39.7, 44.3, 49.1, 53.9]          // SMOOTH
        case 7: return [26.3, 31.9, 37.3, 43.1, 47.9, 55.7, 61.3, 66.7]          // DARK
        default: return [29.7, 37.1, 41.1, 43.7, 53.3, 59.9, 67.3, 71.9]         // HALL
        }
    }

    /// Decay (seconds) at `hz` for the three-band decay shaping (the face's curve).
    static func decayAt(_ hz: Double, decay: Double, lowMult: Double, lowFreq: Double, highMult: Double, highFreq: Double) -> Double {
        let lo = 1 / (1 + pow(hz / lowFreq, 2))
        let hi = 1 / (1 + pow(highFreq / max(hz, 1), 2))
        let mid = max(0, 1 - lo - hi)
        return decay * (lo * lowMult + mid + hi * highMult)
    }
}

final class HaloDSP: KitEffectDSP {
    private static let lines = 8
    /// The tank's lines and the diffusers (made in `prepare`; `process` takes each list once per
    /// block). Per line: length, damping filters, band gains, last read, edited in place.
    private var delays: [KitDelay] = []
    private let lineLen = KitStore(repeating: Float(1), count: HaloDSP.lines)
    /// Where SIZE puts each line and diffuser; the read lengths follow at most a quarter sample
    /// per sample (as the 500-series reverbs' LengthSlew), so turning SIZE bends the tail instead
    /// of jumping or scrubbing (no click).
    private let lineAim = KitStore(repeating: Float(1), count: HaloDSP.lines)
    private let diffAim = KitStore(repeating: Float(1), count: 4)
    /// PRE-DELAY: the read point now and the one being faded in (5 ms crossfade, as CrossfadeTap).
    private var preNow: Float = -1, preNext: Float = -1, preFade: Float = 1
    private var mixRamp = GainRamp(), widthRamp = GainRamp(), earlyRamp = GainRamp()
    private let lp = KitStore(repeating: DAWOnePole(), count: HaloDSP.lines)
    private let hp = KitStore(repeating: DAWOnePole(), count: HaloDSP.lines)
    private let gLow = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let gMid = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let gHigh = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let state = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private var pre = KitDelay(capacity: 8)
    private var diffusers: [KitDelay] = []
    private let diffMs: [Double] = [4.77, 3.59, 12.73, 9.31]
    private let diffLen = KitStore(repeating: Float(1), count: 4)
    private var lfoPhase: Float = 0
    private var outLow = DAWStereoBiquad(), outHigh = DAWStereoBiquad()
    private var attackEnv: Float = 0
    private var rate: Double = 48_000
    private let watch = KitWatch([Halo.room, Halo.decay, Halo.size, Halo.lowMult, Halo.lowFreq, Halo.highMult, Halo.highFreq,
                                  Halo.lowCut, Halo.highCut, Halo.density, Halo.freeze])
    private var currentDecay: Float = 0
    /// The first settings are taken at once (no bend when HALO starts).
    private var primed = false
    var latencySamples: Int { 0 }

    deinit {
        watch.free()
        for s in [lineLen, gLow, gMid, gHigh, state, diffLen, lineAim, diffAim] { s.free() }
        lp.free(); hp.free()
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        delays = (0..<HaloDSP.lines).map { _ in KitDelay(capacity: Int(0.25 * sampleRate)) }
        diffusers = diffMs.map { _ in KitDelay(capacity: Int(0.05 * sampleRate)) }
        pre = KitDelay(capacity: Int(0.3 * sampleRate))
        watch.forget(); primed = false
        reset()
    }

    func reset() {
        for d in delays { d.reset() }
        for d in diffusers { d.reset() }
        pre.reset()
        for i in 0..<HaloDSP.lines { lp[i].reset(); hp[i].reset(); state[i] = 0 }
        outLow.reset(); outHigh.reset()
        attackEnv = 0
        for i in 0..<HaloDSP.lines { lineLen[i] = lineAim[i] }
        for i in 0..<4 { diffLen[i] = diffAim[i] }
        preNow = -1; preNext = -1; preFade = 1
        mixRamp.snap(); widthRamp.snap(); earlyRamp.snap()
    }

    private func configure(_ v: KitValues) {
        guard watch.changed(v) else { return }
        let sr = rate
        let size = 0.35 + v[Halo.size] / 100 * 1.3
        let ms = Halo.lineMs(v.int(Halo.room))
        let decay = v[Halo.decay]
        let freeze = v.on(Halo.freeze)
        for i in 0..<HaloDSP.lines {
            let len = ms[i] * size * 0.001 * sr
            lineAim[i] = Float(min(len, Double(delays[i].capacity - 8)))
            // Gain per pass for a −60 dB decay of `t` seconds: 10^(−3·len / (t·sr)).
            func g(_ t: Double) -> Float { freeze ? 1 : Float(pow(10, -3 * len / (max(t, 0.05) * sr))) }
            gMid[i] = g(decay)
            gLow[i] = g(decay * v[Halo.lowMult])
            gHigh[i] = g(decay * v[Halo.highMult])
            lp[i].setLowpass(frequency: v[Halo.lowFreq], sampleRate: sr)
            hp[i].setLowpass(frequency: v[Halo.highFreq], sampleRate: sr)
        }
        for (i, m) in diffMs.enumerated() { diffAim[i] = Float(m * (0.5 + size * 0.5) * 0.001 * sr) }
        if !primed { primed = true; for i in 0..<HaloDSP.lines { lineLen[i] = lineAim[i] }; for i in 0..<4 { diffLen[i] = diffAim[i] } }
        outLow.set(.highpass, frequency: v[Halo.lowCut], q: 0.71, sampleRate: sr)
        outHigh.set(.lowpass, frequency: v[Halo.highCut], q: 0.71, sampleRate: sr)
        currentDecay = Float(decay)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        configure(v)
        let sr = Float(rate)
        let preAim = max(1, v.f(Halo.predelay) * 0.001 * sr)
        if preNow < 0 { preNow = preAim; preNext = preAim }
        let fadeStep: Float = 1 / (0.005 * sr)
        let density = v.f(Halo.density) / 100
        let diffG = 0.35 + density * 0.4
        earlyRamp.set(v.f(Halo.early) / 100); earlyRamp.begin(frames: block.frames)
        let attack = v.f(Halo.attack) / 100
        let attackCoef = expf(-1 / max(0.002 + attack * attack * 0.6, 0.001) / sr)
        let depth = v.f(Halo.modDepth) / 100 * 0.0025 * sr
        let lfoInc = v.f(Halo.modRate) / sr
        widthRamp.set(v.f(Halo.width) / 100); widthRamp.begin(frames: block.frames)
        mixRamp.set(MixLaw.wet(v.f(Halo.mix) / 100)); mixRamp.begin(frames: block.frames)
        let freeze = v.on(Halo.freeze)
        let room = v.int(Halo.room)
        let n = HaloDSP.lines
        let tank = delays, diffusion = diffusers
        guard tank.count == n, diffusion.count == 4 else { return }
        tank.withUnsafeBufferPointer { delays in diffusion.withUnsafeBufferPointer { diffusers in
        for i in 0..<block.frames {
            let dryL = block.left[i], dryR = block.right[i]
            let early = earlyRamp.next(), width = widthRamp.next(), mix = mixRamp.next()
            // A new PRE-DELAY fades in from the old read point once the last fade is done.
            if preFade >= 1 && abs(preAim - preNow) > 0.5 { preNext = preAim; preFade = 0 }
            for k in 0..<n { lineLen[k] += max(-0.25, min(0.25, lineAim[k] - lineLen[k])) }
            for d in 0..<4 { diffLen[d] += max(-0.25, min(0.25, diffAim[d] - diffLen[d])) }
            pre.push(freeze ? 0 : (dryL + dryR) * 0.5)
            // The pre-delayed input and four early reflections off it, spread.
            @inline(__always) func tap(_ at: Float) -> Float {
                preFade >= 1 ? pre.read(preNow + at) : pre.read(preNow + at) * (1 - preFade) + pre.read(preNext + at) * preFade
            }
            var x = tap(0)
            let e1 = tap(0.007 * sr), e2 = tap(0.013 * sr), e3 = tap(0.019 * sr), e4 = tap(0.029 * sr)
            if preFade < 1 { preFade += fadeStep; if preFade >= 1 { preFade = 1; preNow = preNext } }
            let earlyL = (e1 * 0.6 + e3 * 0.4) * early, earlyR = (e2 * 0.6 + e4 * 0.4) * early
            // Diffusion: Schroeder allpasses.
            for d in 0..<4 {
                let delayed = diffusers[d].read(diffLen[d])
                let v0 = x + diffG * delayed
                diffusers[d].push(v0)
                x = delayed - diffG * v0
            }
            // Slow build (ATTACK): the input into the tank swells.
            attackEnv = abs(x) + attackCoef * (attackEnv - abs(x))
            let fed = attack > 0.01 ? x * min(1, attackEnv * 4 + (1 - attack)) : x
            // FDN: read, Householder mix, damp per band, write.
            lfoPhase += lfoInc
            if lfoPhase >= 1 { lfoPhase -= 1 }
            let mod = sinf(lfoPhase * 2 * .pi) * depth
            var sum: Float = 0
            for k in 0..<n {
                let m: Float = k == 0 ? mod : (k == 3 ? -mod : (k == 5 ? mod * 0.7 : 0))
                state[k] = delays[k].read(lineLen[k] + m)
                sum += state[k]
            }
            let h = sum * (2 / Float(n))
            var outL: Float = 0, outR: Float = 0
            for k in 0..<n {
                let y = state[k] - h
                let low = lp[k].process(y)
                let notHigh = hp[k].process(y)
                let high = y - notHigh
                let mid = notHigh - low
                var fbv = low * gLow[k] + mid * gMid[k] + high * gHigh[k]
                if room == 7 { fbv = lp[k].process(fbv) * 0.15 + fbv * 0.85 }    // DARK: extra dulling
                delays[k].push(fbv + (freeze ? 0 : fed * (k % 2 == 0 ? 0.5 : -0.5)))
                if k % 2 == 0 { outL += state[k] } else { outR += state[k] }
            }
            outL *= 0.5; outR *= 0.5
            let midW = (outL + outR) * 0.5, side = (outL - outR) * 0.5 * width
            var wl = midW + side + earlyL, wr = midW - side + earlyR
            wl = outHigh.l.process(outLow.l.process(wl))
            wr = outHigh.r.process(outLow.r.process(wr))
            block.left[i] = dryL * (1 - mix) + wl * mix
            block.right[i] = dryR * (1 - mix) + wr * mix
        }
        } }
    }

    var readout: Float { currentDecay }
}
