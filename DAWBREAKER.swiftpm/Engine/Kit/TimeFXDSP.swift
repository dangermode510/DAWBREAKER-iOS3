// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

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
    /// Both rings (KitDelay's), OUTPUT per sample (a knob that moves never steps the level), the
    /// delays, flips and swap: the sample loop runs in the native core (Native/KitTime.cpp).
    private var o = DAWOffset(left: DAWDelay(kit: Offset.maxSamples + 8), right: DAWDelay(kit: Offset.maxSamples + 8), level: GainRamp(),
                              delayLeft: 0, delayRight: 0, signLeft: 1, signRight: 1, swap: false)
    deinit { o.left.free(); o.right.free() }
    var latencySamples: Int { 0 }
    func prepare(sampleRate: Double, maximumFrames: Int) { reset() }
    func reset() { o.left.clear(); o.right.clear(); o.level.snap() }

    func process(_ block: StereoBlock, _ v: KitValues) {
        o.delayLeft = v.int(Offset.left); o.delayRight = v.int(Offset.right)
        o.level.set(KitMath.dbGain(v.f(Offset.output))); o.level.begin(frames: block.frames)
        o.signLeft = v.on(Offset.flipL) ? -1 : 1; o.signRight = v.on(Offset.flipR) ? -1 : 1
        o.swap = v.on(Offset.swap)
        daw_offset_run(&o, block.left, block.right, block.frames)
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

final class TapGridDSP: KitEffectDSP {
    /// The line (a KitDelay ring), each tap's pitch-head phase, tone and meter, the cuts and the
    /// feedback: the sample loop runs in the native core (Native/KitTime.cpp).
    private var g = DAWTapGrid(line: DAWDelay(kit: 8), tone: nil, phase: nil, level: nil, low: daw_stereo_biquad(), high: daw_stereo_biquad(),
                               dc: daw_dcblock(x1: 0, y1: 0, r: DCBlocker.pole), feedbackSample: 0, feedback: 0, mix: 0, window: 0,
                               count: 0, feedbackTap: 0)
    private let tone = KitStore(repeating: daw_onepole(), count: TapGrid.maxTaps)
    private let phase = KitStore(repeating: Float(0), count: TapGrid.maxTaps)
    private let levels = KitStore(repeating: Float(0), count: TapGrid.maxTaps)
    private let toneHz = KitStore(repeating: Float(-1), count: TapGrid.maxTaps)
    /// Each tap's settings for the block.
    private let taps = KitStore(repeating: daw_tap(), count: TapGrid.maxTaps)
    private var filterKey: (Float, Float) = (-1, -1)
    private var rate: Double = 48_000
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { TapGrid.maxMs / 1000 }

    init() { g.tone = tone.base; g.phase = phase.base; g.level = levels.base }
    deinit { g.line.free(); tone.free(); phase.free(); levels.free(); toneHz.free(); taps.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        g.line.free()
        g.line = DAWDelay(kit: Int((TapGrid.maxMs / 1000 + 0.2) * sampleRate))
        reset()
    }

    func reset() {
        g.line.clear()
        for i in 0..<TapGrid.maxTaps { phase[i] = 0; tone[i].reset() }
        g.low.reset(); g.high.reset()
        g.feedbackSample = 0
        filterKey = (-1, -1)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let sr = Float(rate)
        let count = v.int(TapGrid.taps)
        let sync = v.on(TapGrid.sync), grid = v.int(TapGrid.grid)
        let tempo = ModuleClock.tempo
        g.feedback = v.f(TapGrid.feedback) / 100
        g.feedbackTap = min(max(v.int(TapGrid.fbTap), 1), count) - 1
        g.mix = MixLaw.wet(v.f(TapGrid.mix) / 100)
        let lc = v.f(TapGrid.lowCut), hc = v.f(TapGrid.highCut)
        if filterKey.0 != lc || filterKey.1 != hc {
            filterKey = (lc, hc)
            g.low.set(.highpass, frequency: Double(lc), q: 0.71, sampleRate: rate)
            g.high.set(.lowpass, frequency: Double(hc), q: 0.71, sampleRate: rate)
        }
        // Per tap, once per block.
        for t in 0..<count {
            let b = TapGrid.firstTap + t * TapGrid.fields
            let ms = TapGrid.playedMs(v[b], sync: sync, grid: grid, tempo: tempo)
            let (pl, pr) = KitMath.pan(v.f(b + 2))
            let cut = v.f(b + 3)
            if toneHz[t] != cut { toneHz[t] = cut; tone[t].setLowpass(frequency: Double(cut), sampleRate: rate) }
            taps[t] = daw_tap(delay: Float(ms / 1000) * sr, gain: v[b + 5] >= 0.5 ? 0 : KitMath.dbGain(v.f(b + 1)),
                              panL: pl, panR: pr, ratio: powf(2, v.f(b + 4) / 12))
        }
        g.count = count
        // Pitch heads: a 60 ms window that sweeps for the ratio.
        g.window = 0.06 * sr
        daw_tapgrid_run(&g, taps.base, block.left, block.right, block.frames)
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
        .knob("halo.mix", "MIX", 0, 100, 30, .percent),
        .steps("halo.sync", "PRE-DELAY SYNC", ReverbTiming.names),
        .knob("halo.duck", "DUCK", 0, 24, 0, .decibels),
        .knob("halo.duckThreshold", "DUCK THRESHOLD", -60, 0, -24, .decibels),
        .knob("halo.duckRelease", "DUCK RELEASE", 30, 1500, 250, .milliseconds, log: true)
    ]
    static let ix = KitIndex(params)
    static let room = ix["halo.room"], predelay = ix["halo.predelay"], decay = ix["halo.decay"], size = ix["halo.size"]
    static let density = ix["halo.density"], attack = ix["halo.attack"], early = ix["halo.early"]
    static let lowMult = ix["halo.lowmult"], lowFreq = ix["halo.lowfreq"], highMult = ix["halo.highmult"], highFreq = ix["halo.highfreq"]
    static let modDepth = ix["halo.moddepth"], modRate = ix["halo.modrate"], width = ix["halo.width"]
    static let lowCut = ix["halo.lowcut"], highCut = ix["halo.highcut"], freeze = ix["halo.freeze"], mix = ix["halo.mix"]
    static let sync = ix["halo.sync"], duck = ix["halo.duck"], duckThreshold = ix["halo.duckThreshold"], duckRelease = ix["halo.duckRelease"]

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
}

final class HaloDSP: KitEffectDSP, KitClockedEffect, KitSidechainDSP {
    // Borrowed exactly for the coming slice; the renderer owns the storage.
    private var keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?
    private var keyFrames = 0
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyL = left; keyR = right; keyFrames = max(0, frames)
    }
    var transportClock: HostClockBox?
    var silentTailSeconds: Double { tailSeconds }
    private var tailSeconds: Double = ReverbTiming.maxSeconds + 1.5 + 0.1
    private static let lines = 8
    /// The tank's lines and the diffusers (KitDelay rings, made in `prepare`). Per line: length,
    /// damping filters, band gains, last read.
    private let delays = KitStore(repeating: DAWDelay(), count: HaloDSP.lines)
    private let diffusers = KitStore(repeating: DAWDelay(), count: 4)
    private let lineLen = KitStore(repeating: Float(1), count: HaloDSP.lines)
    /// Where SIZE puts each line and diffuser; the read lengths follow at most a quarter sample
    /// per sample (as the 500-series reverbs' LengthSlew), so turning SIZE bends the tail instead
    /// of jumping or scrubbing (no click).
    private let lineAim = KitStore(repeating: Float(1), count: HaloDSP.lines)
    private let diffAim = KitStore(repeating: Float(1), count: 4)
    private let lp = KitStore(repeating: daw_onepole(), count: HaloDSP.lines)
    private let hp = KitStore(repeating: daw_onepole(), count: HaloDSP.lines)
    private let gLow = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let gMid = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let gHigh = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let state = KitStore(repeating: Float(0), count: HaloDSP.lines)
    private let diffMs: [Double] = [4.77, 3.59, 12.73, 9.31]
    private let diffLen = KitStore(repeating: Float(1), count: 4)
    /// The sample loop's state, run in the native core (Native/KitTime.cpp): the pre-delay ring and
    /// its crossfade (PRE-DELAY: the read point now and the one being faded in, 5 ms, as
    /// CrossfadeTap), the ramps, the output cuts, ATTACK's envelope and the modulation's phase.
    private var h = DAWHalo(lines: nil, diffusers: nil, pre: DAWDelay(kit: 8), lineLen: nil, lineAim: nil, diffLen: nil, diffAim: nil,
                            gLow: nil, gMid: nil, gHigh: nil, state: nil, lp: nil, hp: nil,
                            outLow: daw_stereo_biquad(), outHigh: daw_stereo_biquad(), early: GainRamp(), width: GainRamp(), mix: GainRamp(),
                            preNow: -1, preNext: -1, preFade: 1, preAim: 1, fadeStep: 0, diffGain: 0, attack: 0, attackCoef: 0, attackEnv: 0,
                            depth: 0, lfoPhase: 0, lfoStep: 0, sampleRate: 48_000, freeze: false, dark: false,
                            duckEnvelope: 0, duckDepth: 0, duckThreshold: 1, duckAttack: 0, duckRelease: 0)
    private var rate: Double = 48_000
    private let watch = KitWatch([Halo.room, Halo.decay, Halo.size, Halo.lowMult, Halo.lowFreq, Halo.highMult, Halo.highFreq,
                                  Halo.lowCut, Halo.highCut, Halo.density, Halo.freeze])
    private var currentDecay: Float = 0
    /// The first settings are taken at once (no bend when HALO starts).
    private var primed = false
    var latencySamples: Int { 0 }

    init() {
        h.lines = delays.base; h.diffusers = diffusers.base
        h.lineLen = lineLen.base; h.lineAim = lineAim.base; h.diffLen = diffLen.base; h.diffAim = diffAim.base
        h.gLow = gLow.base; h.gMid = gMid.base; h.gHigh = gHigh.base; h.state = state.base; h.lp = lp.base; h.hp = hp.base
    }

    deinit {
        watch.free()
        for i in 0..<HaloDSP.lines { delays[i].free() }
        for i in 0..<4 { diffusers[i].free() }
        h.pre.free()
        for s in [lineLen, gLow, gMid, gHigh, state, diffLen, lineAim, diffAim] { s.free() }
        lp.free(); hp.free(); delays.free(); diffusers.free()
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        transportClock = ModuleClock.host; _ = ReverbTiming.beats.count
        for i in 0..<HaloDSP.lines { delays[i].free(); delays[i] = DAWDelay(kit: Int(0.25 * sampleRate)) }
        for i in 0..<4 { diffusers[i].free(); diffusers[i] = DAWDelay(kit: Int(0.05 * sampleRate)) }
        h.pre.free(); h.pre = DAWDelay(kit: Int((ReverbTiming.maxSeconds + 0.06) * sampleRate))
        watch.forget(); primed = false
        reset()
    }

    func reset() {
        for i in 0..<HaloDSP.lines { delays[i].clear() }
        for i in 0..<4 { diffusers[i].clear() }
        h.pre.clear()
        for i in 0..<HaloDSP.lines { lp[i].reset(); hp[i].reset(); state[i] = 0 }
        h.outLow.reset(); h.outHigh.reset()
        h.attackEnv = 0; h.duckEnvelope = 0
        setSidechain(left: nil, right: nil, frames: 0)
        for i in 0..<HaloDSP.lines { lineLen[i] = lineAim[i] }
        for i in 0..<4 { diffLen[i] = diffAim[i] }
        h.preNow = -1; h.preNext = -1; h.preFade = 1
        h.mix.snap(); h.width.snap(); h.early.snap()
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
        h.outLow.set(.highpass, frequency: v[Halo.lowCut], q: 0.71, sampleRate: sr)
        h.outHigh.set(.lowpass, frequency: v[Halo.highCut], q: 0.71, sampleRate: sr)
        currentDecay = Float(decay)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { setSidechain(left: nil, right: nil, frames: 0) }
        configure(v)
        let sr = Float(rate)
        h.sampleRate = sr
        let division = v.int(Halo.sync)
        h.preAim = division == 0 ? max(1, v.f(Halo.predelay) * 0.001 * sr) : max(1, Float(ReverbTiming.seconds(division, tempo: transportClock?.tempo ?? ModuleClock.tempo)) * sr)
        h.duckDepth = 1 - Float(pow(10, -v[Halo.duck] / 20))
        h.duckThreshold = Float(pow(10, v[Halo.duckThreshold] / 20))
        h.duckAttack = Float(exp(-1 / (0.005 * rate)))
        h.duckRelease = Float(exp(-1 / (max(0.01, v[Halo.duckRelease] * 0.001) * rate)))
        if h.preNow < 0 { h.preNow = h.preAim; h.preNext = h.preAim }
        h.fadeStep = 1 / (0.005 * sr)
        let density = v.f(Halo.density) / 100
        h.diffGain = 0.35 + density * 0.4
        h.early.set(v.f(Halo.early) / 100); h.early.begin(frames: block.frames)
        let attack = v.f(Halo.attack) / 100
        h.attack = attack
        h.attackCoef = expf(-1 / max(0.002 + attack * attack * 0.6, 0.001) / sr)
        h.depth = v.f(Halo.modDepth) / 100 * 0.0025 * sr
        h.lfoStep = v.f(Halo.modRate) / sr
        h.width.set(v.f(Halo.width) / 100); h.width.begin(frames: block.frames)
        h.mix.set(MixLaw.wet(v.f(Halo.mix) / 100)); h.mix.begin(frames: block.frames)
        h.freeze = v.on(Halo.freeze)
        tailSeconds = h.freeze ? 3600 : max(ReverbTiming.maxSeconds + 1.6, Double(currentDecay) * max(1, v[Halo.lowMult], v[Halo.highMult]) + Double(h.preAim / sr) + 0.1)
        h.dark = v.int(Halo.room) == 7     // DARK: extra dulling in the loop
        guard h.pre.buffer != nil else { return }      // not prepared yet
        if keyL != nil || keyR != nil {
            daw_halo_run_keyed(&h, block.left, block.right, block.frames, keyL, keyR, keyFrames)
        } else {
            daw_halo_run(&h, block.left, block.right, block.frames)
        }
    }

    var readout: Float { currentDecay }
}
