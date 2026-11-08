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
// MORPH crossfades A → B (moved by its envelope and the LFO); the PERFORM pad adds to MORPH
// (x) and the filter (y). Then a filter, envelopes, chorus and a room.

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
            .knob("spectra.space", "SPACE", 0, 100, 25, .percent)
        ]
        return p
    }()
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "spectra")
    static let engineA = ix["spectra.engineA"], engineB = ix["spectra.engineB"]
    static let morph = ix["spectra.morph"], morphEnv = ix["spectra.morphEnv"], morphLFO = ix["spectra.morphLFO"]
    static let perfX = ix["spectra.perfX"], perfY = ix["spectra.perfY"], mode = ix["spectra.mode"], cutoff = ix["spectra.cutoff"]
    static let reso = ix["spectra.reso"], fEnv = ix["spectra.fEnv"]
    static let mA = ix["spectra.mA"], mD = ix["spectra.mD"], mS = ix["spectra.mS"], mR = ix["spectra.mR"]
    static let aA = ix["spectra.aA"], aD = ix["spectra.aD"], aS = ix["spectra.aS"], aR = ix["spectra.aR"]
    static let lfoRate = ix["spectra.lfoRate"], vibrato = ix["spectra.vibrato"], chorus = ix["spectra.chorus"], space = ix["spectra.space"]

    static let bank = KitWavetable.bank(tableNames)
}

/// One source's state inside a voice.
struct SpectraSource {
    var tablePhase: Float = 0
    var partialPhase = [Float](repeating: 0, count: Spectra.partials)
    /// Partial frequency ratios and amplitudes for the current SHAPE / COLOR / MOTION (worked
    /// out only when those move, not per sample).
    var partialRatio = [Float](repeating: 1, count: Spectra.partials)
    var partialAmp = [Float](repeating: 0, count: Spectra.partials)
    var additiveKey: (Float, Float, Float) = (-1, -1, -1)
    var bandTilt = [Float](repeating: 1, count: Spectra.bands)
    var tiltKey: Float = -1
    var bands = [KitResonator](repeating: KitResonator(), count: Spectra.bands)
    var bandLevel = [Float](repeating: 1, count: Spectra.bands)
    var bandKey: (Float, Float) = (-1, -1)
    var grainPhase = [Float](repeating: 0, count: Spectra.grains)
    var grainPos = [Float](repeating: 0, count: Spectra.grains)
    var grainAge = [Float](repeating: 1, count: Spectra.grains)
    var grainLen = [Float](repeating: 1, count: Spectra.grains)
    var grainDetune = [Float](repeating: 1, count: Spectra.grains)
    var grainClock: Float = 0
    var noise = KitNoise()

    mutating func reset() {
        tablePhase = 0
        for k in 0..<Spectra.partials { partialPhase[k] = Float(k) * 0.137 }
        for k in 0..<Spectra.bands { bands[k].reset(); bandLevel[k] = 1 }
        bandKey = (-1, -1)
        for k in 0..<Spectra.grains { grainAge[k] = 1 }
    }

    /// One sample of this source at `hz`.
    @inline(__always) mutating func next(engine: Int, hz: Float, sr: Float, shape: Float, color: Float, motion: Float, lfo: Float) -> Float {
        let inc = hz / sr
        switch engine {
        case 1:
            // Additive: a_n = n^-p, odd / even balance, stretched partials.
            if additiveKey.0 != shape || additiveKey.1 != color || additiveKey.2 != motion {
                additiveKey = (shape, color, motion)
                let p = 2.2 - shape * 1.9
                let even = min(1, color * 2), odd = min(1, (1 - color) * 2)
                let stretch = motion * 0.06
                for k in 0..<Spectra.partials {
                    let n = Float(k + 1)
                    partialRatio[k] = n * powf(n, stretch)
                    var a = powf(n, -p)
                    if k > 0 { a *= (k % 2 == 1) ? even : odd }
                    partialAmp[k] = a
                }
            }
            var s: Float = 0, norm: Float = 0
            for k in 0..<Spectra.partials {
                let pinc = inc * partialRatio[k]
                if pinc >= 0.48 { break }
                let a = partialAmp[k]
                var ph = partialPhase[k] + pinc
                if ph >= 1 { ph -= floorf(ph) }
                partialPhase[k] = ph
                s += a * KitMath.fastSin(ph)
                norm += a
            }
            return s / max(norm, 0.5)
        case 2:
            // Spectral: noise through resonators on the harmonics.
            let bw = 0.0005 + shape * shape * 0.06
            if bandKey.0 != hz || bandKey.1 != bw {
                bandKey = (hz, bw)
                for k in 0..<Spectra.bands {
                    let f = hz * Float(k + 1)
                    let decay = 1 / max(bw * f * 6.9, 0.5)
                    bands[k].set(hz: min(f, sr * 0.45), decaySeconds: decay, sampleRate: sr)
                }
            }
            if tiltKey != color {
                tiltKey = color
                for k in 0..<Spectra.bands { bandTilt[k] = powf(Float(k + 1), -1.5 + color * 1.4) }
            }
            let x = noise.white()
            var s: Float = 0
            for k in 0..<Spectra.bands {
                if hz * Float(k + 1) > sr * 0.45 { break }
                if motion > 0 {
                    bandLevel[k] += (noise.unit() * 2 - bandLevel[k]) * motion * 0.0008
                }
                s += bands[k].process(x) * bandTilt[k] * (motion > 0 ? bandLevel[k] : 1)
            }
            return s * (0.02 + bw * 0.6)
        case 3:
            // Cloud: grains of the table at scattered positions and pitches.
            let rate = 6 + color * 60          // grains per second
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
            let lvl = KitWavetable.level(inc)
            for k in 0..<Spectra.grains where grainAge[k] < grainLen[k] {
                let t = grainAge[k] / grainLen[k]
                let w = 0.5 - 0.5 * cosf(t * 2 * .pi)
                s += Spectra.bank.read(pos: grainPos[k], phase: grainPhase[k], level: lvl) * w
                grainPhase[k] += inc * grainDetune[k]
                if grainPhase[k] >= 1 { grainPhase[k] -= 1 }
                grainAge[k] += 1
            }
            return s * 0.45
        default:
            // Table with phase warp.
            let pos = max(0, min(15, shape * 15 + lfo * motion * 6))
            let d = 0.5 - color * 0.45
            let ph = tablePhase < d ? tablePhase * 0.5 / d : 0.5 + (tablePhase - d) * 0.5 / (1 - d)
            let s = Spectra.bank.read(pos: pos, phase: ph, level: KitWavetable.level(inc * (1 + color * 3)))
            tablePhase += inc
            if tablePhase >= 1 { tablePhase -= 1 }
            return s
        }
    }
}

struct SpectraVoice: KitVoice {
    var a = SpectraSource(), b = SpectraSource()
    var filter = KitSVF()
    var mEnv = KitADSR(), aEnv = KitADSR()
    var glide = KitGlide()
    var lfo = LFO()
    var vel: Float = 1
    var note = 60

    init() {}
    var active: Bool { aEnv.active }

    mutating func envs(_ c: KitSynthContext, _ v: KitValues) {
        let sr = Double(c.sampleRate)
        mEnv.set(attack: v[Spectra.mA], decay: v[Spectra.mD], sustain: v[Spectra.mS] / 100, release: v[Spectra.mR], sampleRate: sr)
        aEnv.set(attack: v[Spectra.aA], decay: v[Spectra.aD], sustain: v[Spectra.aS] / 100, release: v[Spectra.aR], sampleRate: sr)
    }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: c.glide > 0 && aEnv.active)
        envs(c, v)
        if !legato {
            vel = velocity
            mEnv.start(); aEnv.start()
            a.reset(); b.reset(); filter.reset()
        }
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) { envs(c, v); mEnv.gate(false); aEnv.gate(false) }
    mutating func kill() { aEnv.kill(); mEnv.kill() }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        lfo.set(rateHz: v[Spectra.lfoRate], sampleRate: Double(sr))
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
        for i in from..<to {
            let lf = lfo.next()
            let me = mEnv.next(), ae = aEnv.next()
            let n = glide.next() + c.bend + lf * vib
            let m = KitMath.clamp(morph0 + me * mEnvAmt + lf * mLfo * 0.5, 0, 1)
            var s: Float = 0
            if m < 0.999 { s += a.next(engine: ea, hz: KitMath.midiHz(n + tuneA), sr: sr, shape: shA, color: coA, motion: moA, lfo: lf) * lvA * (1 - m) }
            if m > 0.001 { s += b.next(engine: eb, hz: KitMath.midiHz(n + tuneB), sr: sr, shape: shB, color: coB, motion: moB, lfo: lf) * lvB * m }
            if i & 7 == 0 || i == from {
                filter.set(cutoff: cut * powf(2, fAmt * me * 5 + Float(note - 60) / 24), resonance: res, sampleRate: sr)
            }
            let y = filter.process(s, mode) * ae * g
            l[i] += y
            r[i] += y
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
