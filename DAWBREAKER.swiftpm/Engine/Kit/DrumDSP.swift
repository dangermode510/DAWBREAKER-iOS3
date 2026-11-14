// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KITROOM (modelled acoustic kit) and PULSE (drum synth): DSP
//
// Both play one-shot drum voices built from the same parts: a pitched body (a sine with a
// pitch drop) plus membrane modes (two-pole resonators at the circular-membrane ratios), a
// beater / stick transient, filtered noise (snare wires, claps), and a metal bank (six
// square oscillators at inharmonic ratios, band-limited by filters) for hats, cymbals and
// cowbells. KITROOM tunes and damps them like a recorded acoustic kit (styles, a room,
// overheads); PULSE exposes them as an electronic drum synth.

/// Every kind of drum sound the voice can make.
enum KitDrumKind: Int {
    case kick, snare, sidestick, hatClosed, hatPedal, hatOpen, tom, crash, ride, rideBell, china
    case synthKick, synthSnare, clap, rim, synthHatClosed, synthHatOpen, synthTom, cymbal, cowbell, perc
}

/// One hit's settings (from the instrument's per-piece knobs).
struct KitDrumHit {
    var kind: KitDrumKind = .kick
    var tune: Float = 1          // pitch ratio
    var decay: Float = 1         // length ratio
    var tone: Float = 0.5        // 0…1 colour
    var snap: Float = 0.5        // 0…1 transient / noise
    var level: Float = 1
    var pan: Float = 0
    var velocity: Float = 1
    var style: Int = 0           // KITROOM style
    var wires: Float = 0.7       // snare wires
    var beater: Float = 0.5
}

struct KitDrumCore {
    var hit = KitDrumHit()
    var t: Float = 0                  // seconds since the hit
    var on = false
    var phase: Float = 0
    var phase2: Float = 0
    // Up to six modes in two four-lane banks (output gains per lane), six square "metal"
    // oscillators in eight lanes (unused lanes at 0 Hz).
    var m0 = KitResonatorBank4(), m1 = KitResonatorBank4()
    var mg0 = SIMD4<Float>(repeating: 0), mg1 = SIMD4<Float>(repeating: 0)
    var modeCount = 0
    // Metal phases are 32-bit fixed point (wrap for free; the top bit is the square), so the
    // per-sample loop has no float compares or lane masks.
    var metal = SIMD8<UInt32>(repeating: 0)
    var metalHz = SIMD8<Float>(repeating: 0)
    var metalInc = SIMD8<UInt32>(repeating: 0)
    var metalOn = SIMD8<Int32>(repeating: 0)
    var metalCount: Int32 = 0
    // Envelopes as per-sample multipliers (no exp per sample).
    var envBody: Float = 1, envSweep: Float = 1, envNoise: Float = 1, envMetal: Float = 1, envFM: Float = 1
    var kBody: Float = 1, kSweep: Float = 1, kNoise: Float = 1, kMetal: Float = 1, kFM: Float = 1
    var longest: Float = 0.05
    var noise = KitNoise()
    var bp = KitSVF(), hp = KitSVF(), lp = KitSVF()
    var bodyHz: Float = 60
    var bodyDecay: Float = 0.3
    var noiseDecay: Float = 0.1
    var metalDecay: Float = 0.1
    var sweep: Float = 1
    var sweepTime: Float = 0.03
    var ampBody: Float = 1, ampNoise: Float = 0, ampMetal: Float = 0, ampModes: Float = 0, ampClick: Float = 0
    var choked: Float = 1
    var chokeRate: Float = 1
    var gainL: Float = 0.7, gainR: Float = 0.7
    /// Samples in a row the hit has been below -80 dB; a long quiet run ends the voice early
    /// (a hit usually fades out well before its worst-case length).
    var quiet = 0

    mutating func trigger(_ h: KitDrumHit, sampleRate sr: Float) {
        hit = h
        hitRate = sr
        t = 0
        quiet = 0
        on = true
        phase = 0; phase2 = 0.25
        choked = 1; chokeRate = 1
        m0 = KitResonatorBank4(); m1 = KitResonatorBank4(); mg0 = .zero; mg1 = .zero
        metal = SIMD8(0, 730_144_440, 1_460_288_881, 2_190_433_321, 2_920_577_761, 3_650_722_202, 0, 0); metalHz = .zero
        modeCount = 0
        ampBody = 0; ampNoise = 0; ampMetal = 0; ampModes = 0; ampClick = 0
        sweep = 1; sweepTime = 0.03
        let v = h.velocity
        let bright = 0.4 + 0.6 * v
        let styleDark: Float = h.style == 1 ? 0.6 : (h.style == 4 ? 0.5 : 1)
        func setModes(_ base: Float, _ count: Int, decay: Float, falloff: Float) {
            modeCount = count
            for k in 0..<count {
                mode(k, hz: base * KitDrumCore.membrane(k), decay: decay / (1 + Float(k) * falloff), gain: 1 / Float(k + 1))
            }
        }
        func setMetal(_ base: Float, decay: Float, band: Float, high: Float) {
            for k in 0..<6 { metalHz[k] = base * KitDrumCore.metalRatio(k) }
            metalDecay = decay
            bp.set(cutoff: band, resonance: 0.35, sampleRate: sr)
            hp.set(cutoff: high, resonance: 0.1, sampleRate: sr)
        }
        let (pl, pr) = KitMath.pan(h.pan)
        gainL = pl * 1.41 * h.level * (0.15 + 0.85 * v)
        gainR = pr * 1.41 * h.level * (0.15 + 0.85 * v)
        switch h.kind {
        case .kick:
            let base: Float = KitMath.pick(h.style, 52, 48, 44, 62, 55) * h.tune
            bodyHz = base; bodyDecay = KitMath.pick(h.style, 0.45, 0.35, 0.55, 0.30, 0.30) * h.decay
            sweep = 2.2; sweepTime = 0.035
            ampBody = 1; ampModes = 0.35; ampClick = 0.25 + h.beater * 0.6 * bright
            setModes(base * 1.6, 4, decay: bodyDecay * 0.5, falloff: 1.5)
            lp.set(cutoff: 3500 * styleDark, resonance: 0, sampleRate: sr)
        case .snare:
            let base: Float = KitMath.pick(h.style, 185, 175, 200, 220, 190) * h.tune
            bodyHz = base; bodyDecay = 0.16 * h.decay
            sweep = 1.3; sweepTime = 0.012
            ampBody = 0.7; ampModes = 0.5; ampClick = 0.3 * bright
            setModes(base, 6, decay: 0.22 * h.decay, falloff: 0.6)
            ampNoise = 0.35 + h.wires * 0.8
            noiseDecay = (h.style == 4 ? 0.35 : 0.2) * h.decay
            bp.set(cutoff: 5200 * styleDark * (0.7 + 0.6 * h.tone), resonance: 0.2, sampleRate: sr)
            hp.set(cutoff: 1400, resonance: 0, sampleRate: sr)
        case .sidestick:
            bodyHz = 480 * h.tune; bodyDecay = 0.05 * h.decay
            ampBody = 0.3; ampModes = 1; ampClick = 0.8
            modeCount = 3
            mode(0, hz: 480 * h.tune, decay: 0.05 * h.decay, gain: 1)
            mode(1, hz: 1650 * h.tune, decay: 0.03 * h.decay, gain: 1)
            mode(2, hz: 3200 * h.tune, decay: 0.02 * h.decay, gain: 1)
        case .hatClosed, .hatPedal, .hatOpen:
            ampMetal = 1; ampNoise = 0.3; ampClick = h.kind == .hatPedal ? 0.1 : 0.25
            let d: Float = h.kind == .hatClosed ? 0.06 : (h.kind == .hatPedal ? 0.09 : 0.65)
            setMetal(420 * h.tune, decay: d * h.decay, band: 9500 * styleDark, high: 6500 * styleDark)
            noiseDecay = metalDecay * 0.8
        case .tom:
            bodyHz = 90 * h.tune; bodyDecay = 0.5 * h.decay * (h.style == 3 ? 1.4 : 1)
            sweep = 1.5; sweepTime = 0.05
            ampBody = 1; ampModes = 0.45; ampClick = 0.2 * bright
            setModes(bodyHz, 5, decay: bodyDecay * 0.7, falloff: 0.8)
            lp.set(cutoff: 4000 * styleDark, resonance: 0, sampleRate: sr)
        case .crash, .china:
            ampMetal = 0.7; ampNoise = 0.6; ampClick = 0.2
            setMetal(380 * h.tune, decay: (h.kind == .china ? 1.5 : 2.6) * h.decay, band: h.kind == .china ? 4200 : 7000 * styleDark, high: 3500)
            noiseDecay = metalDecay * 0.7
        case .ride:
            ampMetal = 0.6; ampNoise = 0.15; ampClick = 0.5; ampModes = 0.4
            setMetal(520 * h.tune, decay: 2.2 * h.decay, band: 6000 * styleDark, high: 3000)
            noiseDecay = 0.25 * h.decay
            modeCount = 2
            mode(0, hz: 4100 * h.tune, decay: 0.9 * h.decay, gain: 0.5)
            mode(1, hz: 6300 * h.tune, decay: 0.6 * h.decay, gain: 0.35)
        case .rideBell:
            ampMetal = 0.25; ampModes = 1; ampClick = 0.3
            setMetal(700 * h.tune, decay: 1.2 * h.decay, band: 5000, high: 2500)
            modeCount = 3
            mode(0, hz: 880 * h.tune, decay: 2.2 * h.decay, gain: 1)
            mode(1, hz: 2120 * h.tune, decay: 1.4 * h.decay, gain: 0.6)
            mode(2, hz: 3350 * h.tune, decay: 0.9 * h.decay, gain: 0.4)
        // Electronic.
        case .synthKick:
            bodyHz = 48 * h.tune; bodyDecay = (0.08 + h.decay * 0.6)
            sweep = 1 + h.tone * 7; sweepTime = 0.012 + (1 - h.tone) * 0.03
            ampBody = 1; ampClick = h.snap * 0.8
            lp.set(cutoff: 6000, resonance: 0, sampleRate: sr)
        case .synthSnare:
            bodyHz = 180 * h.tune; bodyDecay = 0.05 + h.decay * 0.25
            sweep = 1.4; sweepTime = 0.01
            ampBody = 0.6; ampNoise = 0.3 + h.snap * 0.9; noiseDecay = 0.06 + h.decay * 0.35
            phase2 = 0
            bp.set(cutoff: 2500 + h.tone * 7000, resonance: 0.1, sampleRate: sr)
            hp.set(cutoff: 900, resonance: 0, sampleRate: sr)
        case .clap:
            // SNAP adds the hands' crack on the attack evenly from its first per cent.
            ampNoise = 1; noiseDecay = 0.08 + h.decay * 0.5; ampClick = h.snap * 0.72
            bp.set(cutoff: (900 + h.tone * 1800) * h.tune, resonance: 0.45, sampleRate: sr)
            hp.set(cutoff: 500, resonance: 0, sampleRate: sr)
        case .rim:
            ampModes = 1; ampClick = 0.6 * h.snap + 0.2
            modeCount = 2
            // TONE: the ring of the rim (high mode) against the shell (low mode); 50 % is the classic balance.
            mode(0, hz: 1700 * h.tune, decay: 0.02 + h.decay * 0.06, gain: 0.5 + h.tone)
            mode(1, hz: 480 * h.tune, decay: 0.02 + h.decay * 0.04, gain: 0.6 * (1.5 - h.tone))
        case .synthHatClosed, .synthHatOpen:
            ampMetal = 1 - h.snap * 0.6; ampNoise = 0.2 + h.snap * 0.8
            let d: Float = h.kind == .synthHatClosed ? 0.02 + h.decay * 0.12 : 0.15 + h.decay * 1.2
            setMetal(400 * h.tune, decay: d, band: 8000 + h.tone * 4000, high: 5000 + h.tone * 4000)
            noiseDecay = d
        case .synthTom:
            bodyHz = 110 * h.tune; bodyDecay = 0.08 + h.decay * 0.6
            sweep = 1 + h.tone * 2; sweepTime = 0.06
            ampBody = 1; ampNoise = h.snap * 0.2; noiseDecay = 0.03
            bp.set(cutoff: 2000, resonance: 0, sampleRate: sr); hp.set(cutoff: 300, resonance: 0, sampleRate: sr)
        case .cymbal:
            ampMetal = 0.7; ampNoise = 0.3 + h.snap * 0.5
            setMetal(390 * h.tune, decay: 0.4 + h.decay * 3, band: 6000 + h.tone * 5000, high: 3500)
            noiseDecay = metalDecay * 0.7
        case .cowbell:
            ampMetal = 1; ampClick = h.snap * 0.48     // SNAP: a stick click, evenly from its first per cent
            metalHz[0] = 540 * h.tune; metalHz[1] = 800 * h.tune
            for k in 2..<8 { metalHz[k] = 0 }
            metalDecay = 0.05 + h.decay * 0.5
            bp.set(cutoff: 2600 * (0.7 + h.tone * 0.6), resonance: 0.4, sampleRate: sr)
            hp.set(cutoff: 400, resonance: 0, sampleRate: sr)
        case .perc:
            bodyHz = 600 * h.tune; bodyDecay = 0.03 + h.decay * 0.4
            sweep = 1 + h.snap * 2; sweepTime = 0.01
            ampBody = 1
            phase2 = 0
        }
        finishTrigger(sr)
    }

    /// One mode (lane `k` of the two banks).
    private mutating func mode(_ k: Int, hz: Float, decay: Float, gain: Float) {
        if k < 4 { m0.set(k, hz: hz, decaySeconds: decay, sampleRate: hitRate); mg0[k] = gain }
        else { m1.set(k - 4, hz: hz, decaySeconds: decay, sampleRate: hitRate); mg1[k - 4] = gain }
    }
    private var hitRate: Float = 48_000

    static func membrane(_ k: Int) -> Float {
        switch k { case 0: return 1; case 1: return 1.594; case 2: return 2.136; case 3: return 2.296; case 4: return 2.653; default: return 2.918 }
    }
    static func metalRatio(_ k: Int) -> Float {
        switch k { case 0: return 1; case 1: return 1.4826; case 2: return 1.8003; case 3: return 2.5461; case 4: return 2.6303; default: return 3.8970 }
    }

    /// Per-sample multipliers for the envelopes and how long the hit lasts (after `trigger`).
    private mutating func finishTrigger(_ sr: Float) {
        let dt = 1 / sr
        @inline(__always) func k(_ tau: Float) -> Float { expf(-dt / max(tau, 0.001)) }
        kBody = k(bodyDecay * 0.36); kSweep = k(sweepTime); kNoise = k(noiseDecay * 0.36); kMetal = k(metalDecay * 0.36); kFM = k(0.02)
        envBody = 1; envSweep = 1; envNoise = 1; envMetal = 1; envFM = 1
        metalCount = 0
        for k in 0..<8 {
            let on = metalHz[k] > 0 && metalHz[k] < sr * 0.5
            metalInc[k] = on ? UInt32(metalHz[k] * dt * 4_294_967_296) : 0
            metalOn[k] = on ? -1 : 0
            if on { metalCount += 1 }
        }
        longest = max(bodyDecay, noiseDecay, metalDecay, modeCount > 0 ? 2.5 * hit.decay : 0, 0.05)
    }

    /// Hi-hat choke: the open hat closes fast.
    mutating func choke() { chokeRate = 0.995 }

    /// Renders `n` frames of the hit into `out` (overwrites), one part at a time so each loop
    /// stays tight: body, click, modes, then noise + metal through one shared filter pair.
    mutating func render(into out: UnsafeMutablePointer<Float>, _ n: Int, sr: Float) {
        guard on, n > 0 else { return }
        let dt = 1 / sr
        let k = hit.kind
        let t0 = t
        // Body.
        if ampBody > 0 {
            var ph = phase, ph2 = phase2, eS = envSweep, eB = envBody, eF = envFM
            let base = bodyHz * dt, depth = sweep - 1, kS = kSweep, kB = kBody, amp = ampBody
            switch k {
            case .perc:
                let ratio = 1 + hit.tone * 4, kF = kFM
                for i in 0..<n {
                    let inc = base * (1 + depth * eS); eS *= kS
                    ph += inc; if ph >= 1 { ph -= 1 }
                    ph2 += inc * ratio; if ph2 >= 1 { ph2 -= 1 }
                    var p = ph + KitMath.fastSin(ph2) * 0.3 * eF
                    eF *= kF
                    p -= p.rounded(.down)
                    out[i] = KitMath.fastSin(p) * amp * eB; eB *= kB
                }
            case .synthSnare:
                for i in 0..<n {
                    let inc = base * (1 + depth * eS); eS *= kS
                    ph += inc; if ph >= 1 { ph -= 1 }
                    ph2 += inc * 1.8; if ph2 >= 1 { ph2 -= 1 }
                    out[i] = (KitMath.fastSin(ph) * 0.6 + KitMath.fastSin(ph2) * 0.4) * amp * eB; eB *= kB
                }
            default:
                for i in 0..<n {
                    let inc = base * (1 + depth * eS); eS *= kS
                    ph += inc; if ph >= 1 { ph -= 1 }
                    out[i] = KitMath.fastSin(ph) * amp * eB; eB *= kB
                }
            }
            phase = ph; phase2 = ph2; envSweep = eS; envBody = eB; envFM = eF
        } else {
            out.update(repeating: 0, count: n)
        }
        // Click (first 6 ms) and mode excitation (first 2 ms) share one noise source. The click
        // draws its noise even at 0, so the noise that follows never depends on SNAP: turning SNAP
        // up from 0 adds only the click, it doesn't reshuffle the clap's or snare's noise.
        if t0 < 0.006 {
            let m = min(n, Int(((0.006 - t0) * sr).rounded(.up)))
            let a = ampClick * (1 + hit.velocity)
            for i in 0..<m {
                let tt = t0 + Float(i) * dt
                out[i] += noise.fast() * a * max(0, 1 - tt / 0.006)
            }
        }
        if modeCount > 0 && ampModes > 0 {
            let am = ampModes, g0 = mg0 * am, g1 = mg1 * am, two = modeCount > 4
            let ex = t0 < 0.002 ? min(n, Int(((0.002 - t0) * sr).rounded(.up))) : 0
            for i in 0..<n {
                var e: Float = 0
                if i < ex { e = noise.fast() * max(0, 1 - (t0 + Float(i) * dt) / 0.002) * 0.08 }
                let x = SIMD4<Float>(repeating: e)
                var m = m0.processIn(x) * g0
                if two { m += m1.processIn(x) * g1 }
                out[i] += m.sum()
            }
        }
        // Noise and metal: both go through the same band + high pass (one filter pass).
        let useNoise = ampNoise > 0, useMetal = ampMetal > 0
        if useNoise || useMetal {
            var eN = envNoise, eM = envMetal
            let kN = kNoise, kM = kMetal
            let aN = useNoise ? ampNoise * 2.5 : 0, aM = useMetal ? ampMetal * 1.8 : 0
            let clap = k == .clap, brush = hit.style == 4 && k == .snare
            let cow = k == .cowbell
            let xs: Float = cow ? 0.4 : 0.25, ns: Float = cow ? 0 : 0.1
            var mph = metal
            let minc = metalInc, mon = metalOn, count = metalCount
            for i in 0..<n {
                let w = noise.fast()
                var env = eN
                if clap || brush {
                    let tt = t0 + Float(i) * dt
                    if clap && tt < 0.03 { env *= fmodf(tt, 0.01) < 0.004 ? 1 : 0.15 }
                    if brush { env *= min(1, tt / 0.03) }
                }
                var x = w * aN * env
                eN *= kN
                if useMetal {
                    mph &+= minc
                    // Each sounding lane: +1 in the first half of its cycle, −1 in the second.
                    let low = (SIMD8<Int32>(truncatingIfNeeded: mph) &>> 31) & mon
                    let sq = Float(count &+ 2 &* low.wrappedSum())
                    x += (sq * xs + w * ns) * aM * eM
                    eM *= kM
                }
                out[i] += hp.processFast(bp.processFast(x, .bandpass), .highpass)
            }
            bp.settle(); hp.settle()
            envNoise = eN; envMetal = eM; metal = mph
        }
        if k == .kick || k == .tom || k == .synthKick {
            for i in 0..<n { out[i] = lp.processFast(out[i], .lowpass) }
            lp.settle()
        }
        if chokeRate < 1 {
            var c = choked
            for i in 0..<n { out[i] *= c; c *= chokeRate }
            choked = c
        }
        t = t0 + Float(n) * dt
        // A long run under -80 dB ends the hit early.
        var peak: Float = 0
        for i in 0..<n { peak = max(peak, abs(out[i])) }
        if peak > 1e-4 { quiet = 0 } else { quiet += n }
        if t > longest * 1.6 + 0.05 || choked < 1e-4 || (quiet > 2400 && t > 0.05) { on = false }
    }
}

/// A drum voice: one hit at a time.
protocol KitDrumMap {
    /// The hit for a note, or nil when the note plays nothing.
    static func hit(note: Int, velocity: Float, _ v: KitValues) -> KitDrumHit?
}

struct KitDrumVoice<Map: KitDrumMap>: KitVoice {
    var core = KitDrumCore()
    var note = -1
    init() {}
    var active: Bool { core.on }
    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        guard let h = Map.hit(note: n, velocity: velocity, v) else { core.on = false; return }
        core.trigger(h, sampleRate: c.sampleRate)
    }
    mutating func release(_ c: KitSynthContext, _ v: KitValues) {}
    mutating func kill() { core.on = false }
    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        guard let buf = c.scratchA else { return }
        let n = to - from
        core.render(into: buf, n, sr: c.sampleRate)
        let gl = core.gainL * 0.5, gr = core.gainR * 0.5
        for i in 0..<n {
            l[from + i] += buf[i] * gl
            r[from + i] += buf[i] * gr
        }
    }
}

// MARK: KITROOM

enum KitRoomKit {
    static let styles = ["STUDIO", "VINTAGE", "ROCK", "JAZZ", "BRUSHES"]
    /// Name, GM notes, kind, default pan, tom pitch.
    static let pieces: [(name: String, notes: [Int], kind: KitDrumKind, pan: Double, tune: Float)] = [
        ("KICK", [35, 36], .kick, 0, 1),
        ("SNARE", [38, 40], .snare, -0.05, 1),
        ("SIDE STICK", [37], .sidestick, -0.05, 1),
        ("HAT CLOSED", [42], .hatClosed, -0.35, 1),
        ("HAT PEDAL", [44], .hatPedal, -0.35, 1),
        ("HAT OPEN", [46], .hatOpen, -0.35, 1),
        ("TOM LOW", [41, 43], .tom, 0.35, 0.9),
        ("TOM MID", [45, 47], .tom, 0.12, 1.25),
        ("TOM HIGH", [48, 50], .tom, -0.12, 1.6),
        ("CRASH", [49, 57], .crash, -0.45, 1),
        ("RIDE", [51, 59], .ride, 0.45, 1),
        ("RIDE BELL", [53], .rideBell, 0.45, 1),
        ("CHINA", [52, 55], .china, 0.55, 1)
    ]

    static let params: [KitParam] = {
        var p = KitCommon.params("kitroom", voices: 24, maxVoices: 32, bends: false, glides: false)
        p += [
            .steps("kitroom.style", "STYLE", styles, 0),
            .knob("kitroom.snares", "SNARE WIRES", 0, 100, 70, .percent),
            .knob("kitroom.beater", "BEATER", 0, 100, 50, .percent),
            .knob("kitroom.overheads", "OVERHEADS", 0, 100, 60, .percent),
            .knob("kitroom.room", "ROOM", 0, 100, 25, .percent),
            .knob("kitroom.drive", "DRIVE", 0, 100, 10, .percent),
            .count("kitroom.selected", "PIECE", 1, pieces.count, 1, auto: false)
        ]
        for (i, piece) in pieces.enumerated() {
            let n = i + 1
            p.append(.knob("kitroom.tune\(n)", "\(piece.name) TUNE", -12, 12, 0))
            p.append(.knob("kitroom.decay\(n)", "\(piece.name) DECAY", 25, 300, 100, .percent))
            p.append(.knob("kitroom.level\(n)", "\(piece.name) LEVEL", -40, 6, 0, .decibels))
            p.append(.knob("kitroom.pan\(n)", "\(piece.name) PAN", -1, 1, piece.pan, .pan))
        }
        return p
    }()
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "kitroom")
    static let style = ix["kitroom.style"], snares = ix["kitroom.snares"], beater = ix["kitroom.beater"]
    static let overheads = ix["kitroom.overheads"], room = ix["kitroom.room"], drive = ix["kitroom.drive"], firstPiece = ix["kitroom.tune1"]

    /// The piece a note plays.
    static let pieceForNote: [Int] = {
        var m = [Int](repeating: -1, count: 128)
        for (i, p) in pieces.enumerated() { for n in p.notes { m[n] = i } }
        return m
    }()
}

enum KitRoomMap: KitDrumMap {
    static func hit(note: Int, velocity: Float, _ v: KitValues) -> KitDrumHit? {
        guard note >= 0, note < 128 else { return nil }
        let i = KitRoomKit.pieceForNote[note]
        guard i >= 0 else { return nil }
        let piece = KitRoomKit.pieces[i]
        let b = KitRoomKit.firstPiece + i * 4
        var h = KitDrumHit()
        h.kind = piece.kind
        h.tune = piece.tune * powf(2, v.f(b) / 12)
        h.decay = v.f(b + 1) / 100
        h.level = KitMath.dbGain(v.f(b + 2))
        // Cymbals and hats spread by OVERHEADS; drums stay nearer the middle.
        let metal: Bool
        switch piece.kind {
        case .hatClosed, .hatPedal, .hatOpen, .crash, .ride, .rideBell, .china: metal = true
        default: metal = false
        }
        let spread: Float = metal ? v.f(KitRoomKit.overheads) / 100 * 1.4 : 1
        h.pan = KitMath.clamp(v.f(b + 3) * spread, -1, 1)
        h.velocity = velocity
        h.style = v.int(KitRoomKit.style)
        h.wires = v.f(KitRoomKit.snares) / 100
        h.beater = v.f(KitRoomKit.beater) / 100
        return h
    }
}

final class KitRoomSynth: KitPolySynth<KitDrumVoice<KitRoomMap>> {
    private let roomFX = KitRoom()
    init() { super.init(maxVoices: 32, common: KitRoomKit.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) { roomFX.prepare(sampleRate: sampleRate) }
    override func keyswitch(_ note: Int, _ v: KitValues) -> Bool {
        // Closing the hats chokes the open hat.
        if note == 42 || note == 44 {
            for i in voices.indices where voices[i].active && voices[i].core.hit.kind == .hatOpen { voices[i].core.choke() }
        }
        return false
    }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        let drive = v.f(KitRoomKit.drive) / 100
        if drive > 0 {
            // The first 1 % fades the 1 % drive in (no step from clean); above it, as always.
            let g = 1 + max(drive, 0.01) * 4, w = min(1, drive / 0.01), norm = 0.5 / Shaper.tanhFast(g * 0.5)
            for i in from..<to {
                let a = Shaper.tanhFast(l[i] * g) * norm, b = Shaper.tanhFast(r[i] * g) * norm
                l[i] += (a - l[i]) * w; r[i] += (b - r[i]) * w
            }
        }
        roomFX.process(l, r, from: from, to: to, amount: v.f(KitRoomKit.room) / 100 * 0.6, size: 0.35)
    }
}

// MARK: PULSE

enum Pulse {
    static let pads: [(name: String, notes: [Int], kind: KitDrumKind)] = [
        ("KICK", [35, 36], .synthKick),
        ("RIM", [37], .rim),
        ("SNARE", [38, 40], .synthSnare),
        ("CLAP", [39], .clap),
        ("LOW TOM", [41, 43, 45], .synthTom),
        ("CLOSED HAT", [42, 44], .synthHatClosed),
        ("OPEN HAT", [46], .synthHatOpen),
        ("HIGH TOM", [47, 48, 50], .synthTom),
        ("CYMBAL", [49, 51, 52, 55, 57, 59], .cymbal),
        ("COWBELL", [56], .cowbell),
        ("PERC", [54, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 75, 76], .perc)
    ]
    static let params: [KitParam] = {
        var p = KitCommon.params("pulse", voices: 24, maxVoices: 32, bends: false, glides: false)
        p += [
            .knob("pulse.drive", "DRIVE", 0, 100, 15, .percent),
            .knob("pulse.crush", "CRUSH", 0, 100, 0, .percent),
            .count("pulse.selected", "PAD", 1, pads.count, 1, auto: false)
        ]
        let tones: [Double] = [45, 50, 50, 50, 40, 50, 50, 40, 50, 50, 40]
        for (i, pad) in pads.enumerated() {
            let n = i + 1
            p.append(.knob("pulse.tune\(n)", "\(pad.name) TUNE", -24, 24, i == 7 ? 7 : 0))
            p.append(.knob("pulse.decay\(n)", "\(pad.name) DECAY", 0, 100, 40, .percent))
            p.append(.knob("pulse.tone\(n)", "\(pad.name) TONE", 0, 100, tones[i], .percent))
            p.append(.knob("pulse.snap\(n)", "\(pad.name) SNAP", 0, 100, 40, .percent))
            p.append(.knob("pulse.level\(n)", "\(pad.name) LEVEL", -40, 6, 0, .decibels))
            p.append(.knob("pulse.pan\(n)", "\(pad.name) PAN", -1, 1, 0, .pan))
        }
        return p
    }()
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "pulse")
    static let drive = ix["pulse.drive"], crush = ix["pulse.crush"], firstPad = ix["pulse.tune1"]
    static let fields = 6
    static let padForNote: [Int] = {
        var m = [Int](repeating: -1, count: 128)
        for (i, p) in pads.enumerated() { for n in p.notes { m[n] = i } }
        return m
    }()
}

enum PulseMap: KitDrumMap {
    static func hit(note: Int, velocity: Float, _ v: KitValues) -> KitDrumHit? {
        guard note >= 0, note < 128 else { return nil }
        let i = Pulse.padForNote[note]
        guard i >= 0 else { return nil }
        let b = Pulse.firstPad + i * Pulse.fields
        var h = KitDrumHit()
        h.kind = Pulse.pads[i].kind
        // Extra notes on the tom and perc pads step up in pitch.
        let step = Float(Pulse.pads[i].notes.firstIndex(of: note) ?? 0) * (h.kind == .perc ? 2 : 3)
        h.tune = powf(2, (v.f(b) + step) / 12)
        h.decay = v.f(b + 1) / 100
        h.tone = v.f(b + 2) / 100
        h.snap = v.f(b + 3) / 100
        h.level = KitMath.dbGain(v.f(b + 4))
        h.pan = v.f(b + 5)
        h.velocity = velocity
        return h
    }
}

final class PulseSynth: KitPolySynth<KitDrumVoice<PulseMap>> {
    private var held: (Float, Float) = (0, 0)
    private var count = 0
    init() { super.init(maxVoices: 32, common: Pulse.common) }
    override func keyswitch(_ note: Int, _ v: KitValues) -> Bool {
        if Pulse.padForNote[max(0, min(127, note))] == 5 {
            for i in voices.indices where voices[i].active && voices[i].core.hit.kind == .synthHatOpen { voices[i].core.choke() }
        }
        return false
    }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        let drive = v.f(Pulse.drive) / 100, crush = v.f(Pulse.crush) / 100
        // The first 1 % of DRIVE fades the 1 % drive in (no step from clean); above it, as always.
        let g = 1 + max(drive, 0.01) * 6, w = min(1, drive / 0.01), lift = 1 + max(drive, 0.01)
        // Below 1/12 the sample hold would stay at 1 (only 16-bit rounding, unheard): fade the
        // first held step (hold 2) in instead, so the first per cent already crushes; from 1/12
        // up the same as always.
        let step = max(crush, 1 / 12)
        let q = powf(2, 16 - step * 12)
        let hold = 1 + Int(step * 12), wc = min(1, crush * 12)
        for i in from..<to {
            var a = l[i], b = r[i]
            if drive > 0 { a += (Shaper.tanhFast(a * g) / g * lift - a) * w; b += (Shaper.tanhFast(b * g) / g * lift - b) * w }
            if crush > 0 {
                count += 1
                if count >= hold { count = 0; held = ((a * q).rounded() / q, (b * q).rounded() / q) }
                a += (held.0 - a) * wc; b += (held.1 - b) * wc
            }
            l[i] = a; r[i] = b
        }
    }
}
