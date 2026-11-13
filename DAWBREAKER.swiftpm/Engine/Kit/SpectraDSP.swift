// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SPECTRA: two-source morphing synthesizer (DSP)
//
// Two sources, A and B, each in one of four engines:
//   TABLE     a 16-frame morphing wavetable. SHAPE = table position, COLOR = phase warp
//             (brighter as it rises), MOTION = the LFO's sweep through the table.
//   ADDITIVE  up to 32 sine partials. SHAPE = brightness (how slowly the partials fall),
//             COLOR = odd / even balance, MOTION = stretch (inharmonic, bell-like as it rises).
//   SPECTRAL  noise through twelve resonators on the harmonics. SHAPE = bandwidth (breath →
//             tone), COLOR = brightness, MOTION = shimmer (each band's level wanders).
//   CLOUD     eight overlapping grains read from the table. SHAPE = position, COLOR = density,
//             MOTION = pitch and position scatter.
// MORPH crossfades A → B, moved by its own envelope (MORPH ENV) and its own LFO (MORPH LFO);
// the PERFORM pad adds to MORPH (x) and the filter (y). The filter has its own envelope
// (FILTER ENV); the MOD ENVELOPE moves both sources' MOTION. Then chorus and a room.
// SYNC keys lock the LFO, the MORPH LFO and the MOD ENVELOPE's times to note values at the song
// tempo (4 bars … 1/64, dotted and triplet); the LFOs' phase follows the song position, so the
// wave lines up with the bars and starts over on Play and every locate.
// Projects saved before the morph and filter envelopes had their own knobs load with both
// set from the MOD ENVELOPE and the morph LFO at the LFO's rate (`migrate`), so they sound
// as they did.

enum Spectra {
    static let engines = ["TABLE", "ADDITIVE", "SPECTRAL", "CLOUD"]
    static let modes = ["LOW", "BAND", "HIGH"]
    static let tableNames = ["SINE", "TRIANGLE", "HOLLOW", "SAW", "BRIGHT", "SQUARE", "PULSE25", "PULSE10",
                             "ORGAN", "VOX", "FORMANT", "GLASS", "BELL", "METAL", "SUB", "SINE"]
    static let partials = 32
    static let bands = 12
    static let grains = 8

    static let params: [KitParam] = {
        var p = KitCommon.params("spectra", voices: 8, maxVoices: 16)
        for s in ["A", "B"] {
            let a = s == "A"
            p += [
                .steps("spectra.engine\(s)", "\(s) ENGINE", engines, a ? 0 : 1),
                .knob("spectra.tune\(s)", "\(s) TUNE", -24, 24, a ? 0 : 12),
                .knob("spectra.shape\(s)", "\(s) SHAPE", 0, 100, a ? 30 : 55, .percent),
                .knob("spectra.color\(s)", "\(s) COLOR", 0, 100, a ? 20 : 50, .percent),
                .knob("spectra.motion\(s)", "\(s) MOTION", 0, 100, a ? 25 : 10, .percent),
                .knob("spectra.level\(s)", "\(s) LEVEL", 0, 100, 80, .percent)
            ]
        }
        p += [
            .knob("spectra.morph", "MORPH", 0, 100, 30, .percent),
            .knob("spectra.morphEnv", "MORPH ENV", -100, 100, 30, .percent),
            .knob("spectra.morphLFO", "MORPH LFO", 0, 100, 15, .percent),
            .knob("spectra.perfX", "PERFORM X", 0, 100, 50, .percent),
            .knob("spectra.perfY", "PERFORM Y", 0, 100, 50, .percent),
            .steps("spectra.mode", "FILTER", modes, 0),
            .knob("spectra.cutoff", "CUTOFF", 30, 18000, 5000, .hertz, log: true),
            .knob("spectra.reso", "RESONANCE", 0, 100, 15, .percent),
            .knob("spectra.fEnv", "FILTER ENV", -100, 100, 25, .percent),
            .knob("spectra.mA", "MOD ATTACK", 0.001, 10, 0.4, log: true),
            .knob("spectra.mD", "MOD DECAY", 0.005, 10, 1.5, log: true),
            .knob("spectra.mS", "MOD SUSTAIN", 0, 100, 40, .percent),
            .knob("spectra.mR", "MOD RELEASE", 0.005, 10, 1, log: true),
            .knob("spectra.aA", "ATTACK", 0.001, 10, 0.02, log: true),
            .knob("spectra.aD", "DECAY", 0.005, 10, 1, log: true),
            .knob("spectra.aS", "SUSTAIN", 0, 100, 80, .percent),
            .knob("spectra.aR", "RELEASE", 0.005, 10, 0.8, log: true),
            .knob("spectra.lfoRate", "LFO RATE", 0.02, 20, 0.4, .hertz, log: true),
            .knob("spectra.vibrato", "VIBRATO", 0, 100, 0, .percent),
            .knob("spectra.chorus", "CHORUS", 0, 100, 30, .percent),
            .knob("spectra.space", "SPACE", 0, 100, 25, .percent),
            // Added after the first release: appended so saved indexes never move.
            .knob("spectra.pA", "MORPH ATTACK", 0.001, 10, 0.4, log: true),
            .knob("spectra.pD", "MORPH DECAY", 0.005, 10, 1.5, log: true),
            .knob("spectra.pS", "MORPH SUSTAIN", 0, 100, 40, .percent),
            .knob("spectra.pR", "MORPH RELEASE", 0.005, 10, 1, log: true),
            .knob("spectra.fA", "F ATTACK", 0.001, 10, 0.4, log: true),
            .knob("spectra.fD", "F DECAY", 0.005, 10, 1.5, log: true),
            .knob("spectra.fS", "F SUSTAIN", 0, 100, 40, .percent),
            .knob("spectra.fR", "F RELEASE", 0.005, 10, 1, log: true),
            .knob("spectra.morphRate", "MORPH LFO RATE", 0.02, 20, 0.4, .hertz, log: true),
            .knob("spectra.envMotion", "ENV › MOTION", -100, 100, 0, .percent),
            // Tempo sync (SYNC keys): off in every state saved before them, so those sound as they did.
            .toggle("spectra.lfoSync", "LFO SYNC"),
            .steps("spectra.lfoDiv", "LFO DIVISION", TempoSync.names, TempoSync.index("1/4")),
            .toggle("spectra.morphSync", "MORPH LFO SYNC"),
            .steps("spectra.morphDiv", "MORPH LFO DIVISION", TempoSync.names, TempoSync.index("1 BAR")),
            .toggle("spectra.mSync", "MOD ENV SYNC"),
            .steps("spectra.mAdiv", "MOD ATTACK DIVISION", TempoSync.names, TempoSync.index("1/16")),
            .steps("spectra.mDdiv", "MOD DECAY DIVISION", TempoSync.names, TempoSync.index("1/4")),
            .steps("spectra.mRdiv", "MOD RELEASE DIVISION", TempoSync.names, TempoSync.index("1/8"))
        ]
        return p
    }()

    /// A state saved before MORPH ENV, FILTER ENV and the MORPH LFO had their own knobs: both
    /// envelopes take the MOD ENVELOPE's values and the morph LFO the LFO's rate (the sound
    /// those projects were made with).
    static func migrate(_ v: inout [String: Double]) {
        guard !v.isEmpty, v["spectra.pA"] == nil else { return }
        for (to, from) in [("pA", "mA"), ("pD", "mD"), ("pS", "mS"), ("pR", "mR"), ("fA", "mA"), ("fD", "mD"), ("fS", "mS"), ("fR", "mR"),
                           ("morphRate", "lfoRate")] {
            if let x = v["spectra." + from] { v["spectra." + to] = x }
        }
    }
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "spectra")
    static let engineA = ix["spectra.engineA"], engineB = ix["spectra.engineB"]
    static let morph = ix["spectra.morph"], morphEnv = ix["spectra.morphEnv"], morphLFO = ix["spectra.morphLFO"]
    static let perfX = ix["spectra.perfX"], perfY = ix["spectra.perfY"], mode = ix["spectra.mode"], cutoff = ix["spectra.cutoff"]
    static let reso = ix["spectra.reso"], fEnv = ix["spectra.fEnv"]
    static let mA = ix["spectra.mA"], mD = ix["spectra.mD"], mS = ix["spectra.mS"], mR = ix["spectra.mR"]
    static let aA = ix["spectra.aA"], aD = ix["spectra.aD"], aS = ix["spectra.aS"], aR = ix["spectra.aR"]
    static let lfoRate = ix["spectra.lfoRate"], vibrato = ix["spectra.vibrato"], chorus = ix["spectra.chorus"], space = ix["spectra.space"]
    static let pA = ix["spectra.pA"], pD = ix["spectra.pD"], pS = ix["spectra.pS"], pR = ix["spectra.pR"]
    static let fA = ix["spectra.fA"], fD = ix["spectra.fD"], fS = ix["spectra.fS"], fR = ix["spectra.fR"]
    static let morphRate = ix["spectra.morphRate"], envMotion = ix["spectra.envMotion"]
    static let lfoSync = ix["spectra.lfoSync"], lfoDiv = ix["spectra.lfoDiv"]
    static let morphSync = ix["spectra.morphSync"], morphDiv = ix["spectra.morphDiv"]
    static let mSync = ix["spectra.mSync"], mAdiv = ix["spectra.mAdiv"], mDdiv = ix["spectra.mDdiv"], mRdiv = ix["spectra.mRdiv"]

    /// A MOD ENVELOPE time in seconds: the knob, or its note value at the tempo while SYNC is on.
    @inline(__always) static func modTime(_ v: KitValues, _ knob: Int, _ division: Int, tempo: Double) -> Double {
        v.on(mSync) ? TempoSync.seconds(tempo: tempo, division: v.int(division)) : v[knob]
    }

    static let bank = KitWavetable.bank(tableNames)
}

/// One source's state inside a voice. Sources render a sub-block at a time at one pitch
/// (`render`), each engine in its own tight loop.
struct SpectraSource {
    var tablePhase: Float = 0
    // ADDITIVE: 32 partials in 8 four-lane groups, each a rotating phasor (re, im) turned by
    // (cos, sin) of its step: ratios, amplitudes (normalised), re, im, cos, sin.
    let mem = KitVoiceMemory(simd4: 48)
    var additiveInc: Float = -1
    var additiveKey: (Float, Float, Float) = (-1, -1, -1)
    var additiveGroups = 8
    // SPECTRAL: 12 resonators in three banks, their tilt and wander.
    var r0 = KitResonatorBank4(), r1 = KitResonatorBank4(), r2 = KitResonatorBank4()
    var tilt0 = SIMD4<Float>(repeating: 1), tilt1 = SIMD4<Float>(repeating: 1), tilt2 = SIMD4<Float>(repeating: 1)
    var wander0 = SIMD4<Float>(repeating: 1), wander1 = SIMD4<Float>(repeating: 1), wander2 = SIMD4<Float>(repeating: 1)
    var tiltKey: Float = -1
    var bandKey: (Float, Float) = (-1, -1)
    // CLOUD: 8 grains.
    var grainPhase = SIMD8<Float>(repeating: 0), grainPos = SIMD8<Float>(repeating: 0)
    var grainAge = SIMD8<Float>(repeating: 1), grainLen = SIMD8<Float>(repeating: 1)
    var grainDetune = SIMD8<Float>(repeating: 1)
    var grainClock: Float = 0
    var noise = KitNoise()

    mutating func reset() {
        tablePhase = 0
        let re = mem.p4 + 16, im = mem.p4 + 24
        for k in 0..<Spectra.partials {
            let ph = Float(k) * 0.137 * 2 * Float.pi
            re[k >> 2][k & 3] = cosf(ph); im[k >> 2][k & 3] = sinf(ph)
        }
        additiveInc = -1
        r0.reset(); r1.reset(); r2.reset()
        wander0 = .one; wander1 = .one; wander2 = .one
        bandKey = (-1, -1)
        grainAge = .one; grainLen = .one
    }

    /// `n` samples (≤ 16 is typical) of this source at `hz` into `out`.
    mutating func render(engine: Int, hz: Float, sr: Float, shape: Float, color: Float, motion: Float, lfo: Float,
                         into out: UnsafeMutablePointer<Float>, _ n: Int, work: UnsafeMutablePointer<SIMD4<Float>>) {
        let inc = hz / sr
        switch engine {
        case 1: additive(inc, shape, color, motion, out, n, work)
        case 2: spectral(hz, sr, shape, color, motion, out, n)
        case 3: cloud(inc, sr, shape, color, motion, out, n)
        default:
            // Table with phase warp.
            let pos = max(0, min(15, shape * 15 + lfo * motion * 6))
            let d = 0.5 - color * 0.45
            let lo = 0.5 / d, hi = 0.5 / (1 - d)
            let level = KitWavetable.level(inc * (1 + color * 3))
            let bank = Spectra.bank
            var ph = tablePhase
            for i in 0..<n {
                let w = ph < d ? ph * lo : 0.5 + (ph - d) * hi
                out[i] = bank.read(pos: pos, phase: w, level: level)
                ph += inc
                if ph >= 1 { ph -= 1 }
            }
            tablePhase = ph
        }
    }

    private mutating func additive(_ inc: Float, _ shape: Float, _ color: Float, _ motion: Float, _ out: UnsafeMutablePointer<Float>, _ n: Int,
                                   _ acc: UnsafeMutablePointer<SIMD4<Float>>) {
        let ratio = mem.p4, amp = mem.p4 + 8, re = mem.p4 + 16, im = mem.p4 + 24, cs = mem.p4 + 32, sn = mem.p4 + 40
        // a_n = n^-p, odd / even balance, stretched partials: worked out when SHAPE / COLOR / MOTION move.
        if additiveKey.0 != shape || additiveKey.1 != color || additiveKey.2 != motion {
            additiveKey = (shape, color, motion)
            let p = 2.2 - shape * 1.9
            let even = min(1, color * 2), odd = min(1, (1 - color) * 2)
            let stretch = motion * 0.06
            var norm: Float = 0
            for k in 0..<Spectra.partials {
                let nn = Float(k + 1)
                ratio[k >> 2][k & 3] = nn * powf(nn, stretch)
                var a = powf(nn, -p)
                if k > 0 { a *= (k % 2 == 1) ? even : odd }
                amp[k >> 2][k & 3] = a
                norm += a
            }
            // Groups too quiet to hear are skipped.
            additiveGroups = 8
            while additiveGroups > 1 && (amp[additiveGroups - 1].max()) < norm * 0.002 { additiveGroups -= 1 }
            let g = 1 / max(norm, 0.5)
            for k in 0..<8 { amp[k] *= g }
            additiveInc = -1
        }
        // The phasors' steps follow the pitch (per sub-block); partials at or above 0.48 cycles
        // per sample are left out (aliasing).
        if inc != additiveInc {
            additiveInc = inc
            for gidx in 0..<additiveGroups {
                let w = pointwiseMin(ratio[gidx] * inc, SIMD4(repeating: 0.49)) * (2 * Float.pi)
                let (sw, cw) = KitSIMD.sinCos4(w)
                cs[gidx] = cw; sn[gidx] = sw
            }
        }
        let groups = additiveGroups
        for i in 0..<n { acc[i] = .zero }
        for gidx in 0..<groups {
            var a = amp[gidx]
            a.replace(with: 0, where: ratio[gidx] * inc .>= 0.48)
            if a.max() <= 0 { continue }
            var x = re[gidx], y = im[gidx]
            let c = cs[gidx], s = sn[gidx]
            for i in 0..<n {
                let nx = x * c - y * s
                y = x * s + y * c
                x = nx
                acc[i] += a * y
            }
            // Keep each phasor on the unit circle.
            let fix = 1.5 - 0.5 * (x * x + y * y)
            re[gidx] = x * fix; im[gidx] = y * fix
        }
        for i in 0..<n { out[i] = acc[i].sum() }
    }

    private mutating func spectral(_ hz: Float, _ sr: Float, _ shape: Float, _ color: Float, _ motion: Float, _ out: UnsafeMutablePointer<Float>, _ n: Int) {
        // Noise through resonators on the harmonics (retuned when the pitch moves 0.2 %).
        let bw = 0.0005 + shape * shape * 0.06
        if abs(bandKey.0 - hz) > hz * 0.002 || bandKey.1 != bw {
            bandKey = (hz, bw)
            for k in 0..<Spectra.bands {
                let f = hz * Float(k + 1)
                let decay = 1 / max(bw * f * 6.9, 0.5)
                switch k >> 2 {
                case 0: r0.set(k & 3, hz: f, decaySeconds: decay, sampleRate: sr)
                case 1: r1.set(k & 3, hz: f, decaySeconds: decay, sampleRate: sr)
                default: r2.set(k & 3, hz: f, decaySeconds: decay, sampleRate: sr)
                }
            }
        }
        if tiltKey != color {
            tiltKey = color
            for k in 0..<Spectra.bands {
                let t = powf(Float(k + 1), -1.5 + color * 1.4)
                switch k >> 2 { case 0: tilt0[k & 3] = t; case 1: tilt1[k & 3] = t; default: tilt2[k & 3] = t }
            }
        }
        if motion > 0 {
            // The bands wander (per sub-block).
            let step = motion * 0.0008 * Float(n)
            wander0 += (SIMD4(noise.fast(), noise.fast(), noise.fast(), noise.fast()) + 1 - wander0) * step
            wander1 += (SIMD4(noise.fast(), noise.fast(), noise.fast(), noise.fast()) + 1 - wander1) * step
            wander2 += (SIMD4(noise.fast(), noise.fast(), noise.fast(), noise.fast()) + 1 - wander2) * step
        }
        let g = 0.02 + bw * 0.6
        let w0 = tilt0 * (motion > 0 ? wander0 : .one) * g, w1 = tilt1 * (motion > 0 ? wander1 : .one) * g
        let w2 = tilt2 * (motion > 0 ? wander2 : .one) * g
        for i in 0..<n {
            let x = SIMD4<Float>(repeating: noise.fast())
            let y = r0.processIn(x) * w0 + r1.processIn(x) * w1 + r2.processIn(x) * w2
            out[i] = y.sum()
        }
    }

    private mutating func cloud(_ inc: Float, _ sr: Float, _ shape: Float, _ color: Float, _ motion: Float, _ out: UnsafeMutablePointer<Float>, _ n: Int) {
        // Grains of the table at scattered positions and pitches.
        let rate = 6 + color * 60          // grains per second
        let lvl = KitWavetable.level(inc)
        let bank = Spectra.bank
        for i in 0..<n {
            grainClock += rate / sr
            if grainClock >= 1 {
                grainClock -= 1
                var oldest = 0
                for k in 1..<Spectra.grains where grainAge[k] > grainAge[oldest] { oldest = k }
                grainAge[oldest] = 0
                grainLen[oldest] = (0.04 + noise.unit() * 0.12) * sr
                grainPos[oldest] = max(0, min(15, shape * 15 + (noise.unit() - 0.5) * motion * 8))
                grainDetune[oldest] = powf(2, (noise.unit() - 0.5) * motion * 0.5 / 12 * 2)
                grainPhase[oldest] = noise.unit()
            }
            var s: Float = 0
            for k in 0..<Spectra.grains where grainAge[k] < grainLen[k] {
                let t = grainAge[k] / grainLen[k]
                let w = 4 * t * (1 - t)
                s += bank.read(pos: grainPos[k], phase: grainPhase[k], level: lvl) * w
                var p = grainPhase[k] + inc * grainDetune[k]
                if p >= 1 { p -= 1 }
                grainPhase[k] = p
                grainAge[k] += 1
            }
            out[i] = s * 0.45
        }
    }
}

struct SpectraVoice: KitVoice {
    var a = SpectraSource(), b = SpectraSource()
    var filter = KitSVF()
    var mEnv = KitADSR(), aEnv = KitADSR(), pEnv = KitADSR(), fEnv = KitADSR()
    var glide = KitGlide()
    var lfo = LFO(), morphLFO = LFO()
    var vel: Float = 1
    var note = 60
    /// Controls (pitch, morph, filter) move every `sub` samples; the amp envelope every sample.
    static let sub = 16

    init() {}
    var active: Bool { aEnv.active }

    mutating func envs(_ c: KitSynthContext, _ v: KitValues) {
        let sr = Double(c.sampleRate)
        mEnv.set(attack: Spectra.modTime(v, Spectra.mA, Spectra.mAdiv, tempo: c.tempo),
                 decay: Spectra.modTime(v, Spectra.mD, Spectra.mDdiv, tempo: c.tempo),
                 sustain: v[Spectra.mS] / 100,
                 release: Spectra.modTime(v, Spectra.mR, Spectra.mRdiv, tempo: c.tempo), sampleRate: sr)
        aEnv.set(attack: v[Spectra.aA], decay: v[Spectra.aD], sustain: v[Spectra.aS] / 100, release: v[Spectra.aR], sampleRate: sr)
        pEnv.set(attack: v[Spectra.pA], decay: v[Spectra.pD], sustain: v[Spectra.pS] / 100, release: v[Spectra.pR], sampleRate: sr)
        fEnv.set(attack: v[Spectra.fA], decay: v[Spectra.fD], sustain: v[Spectra.fS] / 100, release: v[Spectra.fR], sampleRate: sr)
    }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: c.glide > 0 && aEnv.active)
        envs(c, v)
        if !legato {
            vel = velocity
            mEnv.start(); aEnv.start(); pEnv.start(); fEnv.start()
            a.reset(); b.reset(); filter.reset()
        }
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        envs(c, v)
        mEnv.gate(false); aEnv.gate(false); pEnv.gate(false); fEnv.gate(false)
    }
    mutating func kill() { aEnv.kill(); mEnv.kill(); pEnv.kill(); fEnv.kill() }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        guard let bufA = c.scratchA, let bufB = c.scratchB, let work = c.scratch4 else { return }
        let sr = c.sampleRate
        // Free LFOs step once a sub-block; synced ones read the song position (`TempoSync`).
        let lfoSync = v.on(Spectra.lfoSync), morphSync = v.on(Spectra.morphSync)
        let lfoDiv = v.int(Spectra.lfoDiv), morphDiv = v.int(Spectra.morphDiv)
        if !lfoSync { lfo.set(rateHz: v[Spectra.lfoRate] * Double(SpectraVoice.sub), sampleRate: Double(sr)) }
        if !morphSync { morphLFO.set(rateHz: v[Spectra.morphRate] * Double(SpectraVoice.sub), sampleRate: Double(sr)) }
        let envMotion = v.f(Spectra.envMotion) / 100
        let ea = v.int(Spectra.engineA), eb = v.int(Spectra.engineB)
        let base = Spectra.engineA
        let tuneA = v.f(base + 1), shA = v.f(base + 2) / 100, coA = v.f(base + 3) / 100, moA = v.f(base + 4) / 100, lvA = v.f(base + 5) / 100
        let tuneB = v.f(base + 7), shB = v.f(base + 8) / 100, coB = v.f(base + 9) / 100, moB = v.f(base + 10) / 100, lvB = v.f(base + 11) / 100
        let morph0 = v.f(Spectra.morph) / 100 + (v.f(Spectra.perfX) / 100 - 0.5)
        let mEnvAmt = v.f(Spectra.morphEnv) / 100, mLfo = v.f(Spectra.morphLFO) / 100
        let mode: KitSVF.Mode = KitSVF.mode(min(v.int(Spectra.mode), 2))
        let cut = v.f(Spectra.cutoff) * powf(2, (v.f(Spectra.perfY) / 100 - 0.5) * 4)
        let res = v.f(Spectra.reso) / 100 * 0.95
        let fAmt = v.f(Spectra.fEnv) / 100
        let vib = v.f(Spectra.vibrato) / 100 * 0.5 + c.mod * 0.3
        let g = kitVelocity(vel, 0.5) * 0.3
        let keyOct = Float(note - 60) / 24
        var i = from
        while i < to {
            let n = min(SpectraVoice.sub, to - i)
            if lfoSync { lfo.reset(phase: TempoSync.phase(beat: c.sync.beat(at: i), division: lfoDiv)) }
            if morphSync { morphLFO.reset(phase: TempoSync.phase(beat: c.sync.beat(at: i), division: morphDiv)) }
            let lf = lfo.next(), ml = morphLFO.next()
            var me: Float = 0, pe: Float = 0, fe: Float = 0
            for _ in 0..<n { me = mEnv.next(); pe = pEnv.next(); fe = fEnv.next() }
            // MOD ENVELOPE › MOTION, in 64 steps (the ADDITIVE partials are only recomputed
            // when the motion they were made for changes).
            let mm = envMotion == 0 ? 0 : (me * envMotion * 64).rounded() / 64
            let motA = mm == 0 ? moA : KitMath.clamp(moA + mm, 0, 1), motB = mm == 0 ? moB : KitMath.clamp(moB + mm, 0, 1)
            var nn: Float = 0
            for _ in 0..<n { nn = glide.next() }
            nn += c.bend + lf * vib
            let m = KitMath.clamp(morph0 + pe * mEnvAmt + ml * mLfo * 0.5, 0, 1)
            let ga = m < 0.999 ? lvA * (1 - m) : 0, gb = m > 0.001 ? lvB * m : 0
            if ga > 0 { a.render(engine: ea, hz: KitMath.midiHz(nn + tuneA), sr: sr, shape: shA, color: coA, motion: motA, lfo: lf, into: bufA, n, work: work) }
            if gb > 0 { b.render(engine: eb, hz: KitMath.midiHz(nn + tuneB), sr: sr, shape: shB, color: coB, motion: motB, lfo: lf, into: bufB, n, work: work) }
            filter.set(cutoff: cut * powf(2, fAmt * fe * 5 + keyOct), resonance: res, sampleRate: sr)
            for k in 0..<n {
                let s = (ga > 0 ? bufA[k] * ga : 0) + (gb > 0 ? bufB[k] * gb : 0)
                let y = filter.process(s, mode) * aEnv.next() * g
                l[i + k] += y
                r[i + k] += y
            }
            i += n
        }
    }
}

final class SpectraSynth: KitPolySynth<SpectraVoice> {
    private let chorus = KitChorus()
    private let room = KitRoom()
    init() { super.init(maxVoices: 16, common: Spectra.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) {
        _ = Spectra.bank
        chorus.prepare(sampleRate: sampleRate)
        room.prepare(sampleRate: sampleRate)
    }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        chorus.process(l, r, from: from, to: to, amount: v.f(Spectra.chorus) / 100)
        room.process(l, r, from: from, to: to, amount: v.f(Spectra.space) / 100, size: 0.8)
    }
}
