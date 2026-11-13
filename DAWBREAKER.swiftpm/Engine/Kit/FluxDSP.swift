// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DANGER FLUX: the DSP
//
// One rack processor holding eight stereo pedals. Each block is cut into chunks of at most 64
// frames; per chunk the macros and the CHAOS random walks are read, every pedal's targets are
// worked out (its own knobs plus what the macros add, never written back into its knobs) and
// glided, then the pedals run one after another in the SLOT order, each over the whole chunk.
// A pedal's ON switch and MIX ramp its wet gain sample by sample (15 ms), so switching never
// clicks; a pedal that is off (or at MIX 0) costs nothing, and is cleared before it comes back
// so it never replays old audio. A new pedal order fades the effect out over 8 ms, swaps, and
// fades it back in (the pedals start clean). BYPASS crossfades to the untouched input in 20 ms
// and then skips the work.
//
// Noise (RESAMPLER NOISE, TAPE HISS) rides the signal: it fades out a few tenths of a second after the
// input stops, so an idle track stays silent and the slot can sleep. Every random number comes
// from a generator seeded from SEED at prepare / reset, so a saved song plays back the same.
// Nothing here allocates, locks or waits on the audio thread; buffers are made in `prepare`.

// MARK: Small parts

/// A cheap bounded tanh (rational fit, exact at ±3, flat beyond).
@inline(__always) func fluxTanh(_ x: Float) -> Float {
    let c = min(max(x, -3), 3)
    let c2 = c * c
    return c * (27 + c2) / (27 + 9 * c2)
}

/// A one-pole coefficient for `hz` at `sampleRate` (0…1).
@inline(__always) func fluxPole(_ hz: Float, _ sampleRate: Float) -> Float {
    let f = min(max(hz, 1), sampleRate * 0.45)
    return 1 - expf(-2 * Float.pi * f / sampleRate)
}

/// A per-instance random source (xorshift32): deterministic from its seed.
struct FluxRandom {
    private var s: UInt32 = 0x1234_5678
    init(seed: UInt32) { reseed(seed) }
    mutating func reseed(_ seed: UInt32) { s = seed &* 2_654_435_761 | 1 }
    /// 0…1.
    @inline(__always) mutating func unit() -> Float {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5
        return Float(s >> 8) * (1 / 16_777_216)
    }
    /// −1…1.
    @inline(__always) mutating func bipolar() -> Float { unit() * 2 - 1 }
}

/// A value that glides toward its target once per chunk (the first look jumps).
struct FluxGlide {
    private(set) var value: Float = 0
    private var started = false
    @inline(__always) mutating func to(_ target: Float, _ a: Float) -> Float {
        if started { value = target + a * (value - target) } else { value = target; started = true }
        return value
    }
    /// The chunk's start and end value (per-sample ramps between them); the first look holds still.
    @inline(__always) mutating func ramp(_ target: Float, _ a: Float) -> (Float, Float) {
        let from = started ? value : target
        return (from, to(target, a))
    }
    mutating func forget() { started = false }
}

/// A pedal's wet gain (ON × MIX), ramped per sample. `next` gives the chunk's start and end
/// gain; nil when the pedal is silent for the whole chunk (skip it).
struct FluxWet {
    private(set) var gain: Float = 0
    /// True after the pedal has been fully out: clear its state before it plays again.
    private(set) var stale = true

    @inline(__always) mutating func next(_ target: Float, frames: Int, sampleRate: Float) -> (Float, Float)? {
        let maxStep = Float(frames) / (0.015 * sampleRate)
        let from = gain
        var to = target
        if to > from + maxStep { to = from + maxStep } else if to < from - maxStep { to = from - maxStep }
        gain = to
        if from <= 0 && to <= 0 { stale = true; return nil }
        return (from, to)
    }
    mutating func cleared() { stale = false }
    mutating func reset() { gain = 0; stale = true }
}

/// A power-of-two delay line. The write index lives with its owner (several lines share one).
struct FluxLine {
    let buf: UnsafeMutablePointer<Float>
    let mask: Int
    let capacity: Int

    init(minimum: Int) {
        var c = 64
        while c < minimum { c <<= 1 }
        capacity = c
        mask = c - 1
        buf = .allocate(capacity: c)
        buf.initialize(repeating: 0, count: c)
    }
    func free() { buf.deallocate() }
    func clear() { buf.update(repeating: 0, count: capacity) }

    @inline(__always) func write(_ w: Int, _ x: Float) { buf[w & mask] = x }
    /// `d` samples behind write index `w` (d ≥ 1), linear.
    @inline(__always) func read(_ w: Int, _ d: Float) -> Float {
        let dd = max(1, min(d, Float(capacity - 2)))
        let i = Int(dd)
        let f = dd - Float(i)
        let a = buf[(w - i) & mask], b = buf[(w - i - 1) & mask]
        return a + (b - a) * f
    }
    @inline(__always) func at(_ i: Int) -> Float { buf[i & mask] }
}

/// TDF-II biquad (peaking / shelf) with Float state.
struct FluxBiquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var zL1: Float = 0, zL2: Float = 0, zR1: Float = 0, zR2: Float = 0

    mutating func peak(hz: Double, q: Double, db: Double, sampleRate: Double) {
        let a = pow(10, db / 40), w = 2 * Double.pi * min(hz, sampleRate * 0.45) / sampleRate
        let alpha = sin(w) / (2 * q), c = cos(w)
        let a0 = 1 + alpha / a
        b0 = Float((1 + alpha * a) / a0); b1 = Float(-2 * c / a0); b2 = Float((1 - alpha * a) / a0)
        a1 = Float(-2 * c / a0); a2 = Float((1 - alpha / a) / a0)
    }
    mutating func clear() { zL1 = 0; zL2 = 0; zR1 = 0; zR2 = 0 }
    @inline(__always) mutating func left(_ x: Float) -> Float {
        let y = b0 * x + zL1
        zL1 = b1 * x - a1 * y + zL2
        zL2 = b2 * x - a2 * y
        return y
    }
    @inline(__always) mutating func right(_ x: Float) -> Float {
        let y = b0 * x + zR1
        zR1 = b1 * x - a1 * y + zR2
        zR2 = b2 * x - a2 * y
        return y
    }
    mutating func settle() { if !(zL1 + zL2 + zR1 + zR2).isFinite { clear() } }
}

/// What every pedal reads for one chunk.
struct FluxChunk {
    var sampleRate: Float = 48_000
    /// The glide coefficient for this chunk (30 ms).
    var glide: Float = 0
    var tempo: Double = 120
    /// Quarter notes from song start at the chunk's first frame; nil when the song is stopped.
    var beat: Double? = nil
    // Macros 0…1.
    var warmth: Float = 0, movement: Float = 0, age: Float = 0, space: Float = 0, chaos: Float = 0
    /// CHAOS random walks (−1…1, smooth). Already scaled by CHAOS.
    var walk0: Float = 0, walk1: Float = 0, walk2: Float = 0, walk3: Float = 0
}

/// A pedal as the chain runs it.
protocol FluxPedal: AnyObject {
    /// Main thread: buffers for this rate.
    func prepare(sampleRate: Double, seed: UInt32)
    /// Clears every delay line, filter and envelope (audio thread safe: no allocation).
    func clear(seed: UInt32)
    /// The wet gain the pedal wants now (ON × MixLaw of MIX, with its macros).
    func target(_ v: KitValues, _ c: FluxChunk) -> Float
    /// In place over `n` frames, wet gain ramping g0 → g1.
    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk)
    var wet: FluxWet { get set }
}

@inline(__always) private func on(_ v: KitValues, _ i: Int) -> Float { v.on(i) ? 1 : 0 }
@inline(__always) private func pct(_ v: KitValues, _ i: Int) -> Float { v.f(i) * 0.01 }
@inline(__always) private func unitClamp(_ x: Float) -> Float { min(max(x, 0), 1) }

// MARK: SATURATION

final class FluxSaturation: FluxPedal {
    var wet = FluxWet()
    private var drive = FluxGlide(), tone = FluxGlide(), bias = FluxGlide(), trim = FluxGlide()
    private var lpL: Float = 0, lpR: Float = 0
    private var dxL: Float = 0, dyL: Float = 0, dxR: Float = 0, dyR: Float = 0
    private var x1L: Float = 0, x1R: Float = 0
    private var toneK: Float = 0.1, dcR: Float = 0.999

    func prepare(sampleRate: Double, seed: UInt32) {
        toneK = fluxPole(1000, Float(sampleRate))
        dcR = 1 - 2 * Float.pi * 10 / Float(sampleRate)
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        lpL = 0; lpR = 0; dxL = 0; dyL = 0; dxR = 0; dyR = 0; x1L = 0; x1R = 0
        drive.forget(); tone.forget(); bias.forget(); trim.forget()
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float { on(v, Flux.satOn) * MixLaw.wet(pct(v, Flux.satMix)) }

    /// The four curves around a bias point (`b` shifts the curve: even harmonics).
    @inline(__always) private static func shape(_ x: Float, _ b: Float, _ type: Int, _ x1: inout Float) -> Float {
        let u = x + b
        switch type {
        case 0:                                     // TUBE: asymmetric soft knee
            return fluxTanh(u) - fluxTanh(b)
        case 1:                                     // TAPE: rounded cubic, compresses early
            @inline(__always) func cubic(_ z: Float) -> Float { abs(z) < 1 ? 1.5 * z - 0.5 * z * z * z : (z > 0 ? 1 : -1) }
            return cubic(u * 0.8) - cubic(b * 0.8)
        case 2:                                     // SOFT: gentle, never flat-tops
            return 1.4 * (u / (1 + abs(u)) - b / (1 + abs(b)))
        default:                                    // HARD: clip with first-order antialiasing
            @inline(__always) func big(_ z: Float) -> Float { abs(z) <= 1 ? 0.5 * z * z : abs(z) - 0.5 }
            let d = u - x1
            let y: Float = abs(d) > 1e-4 ? (big(u) - big(x1)) / d : min(max(0.5 * (u + x1), -1), 1)
            x1 = u
            return y - min(max(b, -1), 1)
        }
    }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let db = drive.to(v.f(Flux.satDrive) + 12 * c.warmth + 3 * c.walk0, c.glide)
        let g = KitMath.dbGain(db)
        let comp = powf(max(g, 1), -0.35)
        let t = tone.to(min(max(pct(v, Flux.satTone) - 0.4 * c.warmth, -1), 1), c.glide)
        let gh = KitMath.dbGain(9 * t), gl = KitMath.dbGain(-9 * t)
        let b = bias.to(min(pct(v, Flux.satBias) + 0.25 * c.warmth, 1) * 0.6, c.glide)
        let out = trim.to(v.f(Flux.satOut), c.glide)
        let post = comp * KitMath.dbGain(out)
        let type = v.int(Flux.satType)
        let k = toneK, R = dcR
        var lpL = self.lpL, lpR = self.lpR, dxL = self.dxL, dyL = self.dyL, dxR = self.dxR, dyR = self.dyR
        var x1L = self.x1L, x1R = self.x1R
        let step = (g1 - g0) / Float(max(n, 1))
        var w = g0
        for i in 0..<n {
            w += step
            let xl = l[i], xr = r[i]
            let sl = FluxSaturation.shape(xl * g, b, type, &x1L)
            let sr = FluxSaturation.shape(xr * g, b, type, &x1R)
            lpL += k * (sl - lpL); lpR += k * (sr - lpR)
            let tl = lpL * gl + (sl - lpL) * gh, tr = lpR * gl + (sr - lpR) * gh
            let ol = tl - dxL + R * dyL; dxL = tl; dyL = ol
            let orr = tr - dxR + R * dyR; dxR = tr; dyR = orr
            l[i] = xl + (ol * post - xl) * w
            r[i] = xr + (orr * post - xr) * w
        }
        if !(lpL + lpR + dyL + dyR).isFinite { lpL = 0; lpR = 0; dxL = 0; dyL = 0; dxR = 0; dyR = 0; x1L = 0; x1R = 0 }
        self.lpL = lpL; self.lpR = lpR; self.dxL = dxL; self.dyL = dyL; self.dxR = dxR; self.dyR = dyR
        self.x1L = x1L; self.x1R = x1R
    }
}

// MARK: RESAMPLER

final class FluxResampler: FluxPedal {
    var wet = FluxWet()
    private var rate = FluxGlide()
    private var phase: Float = 1, inc: Float = 0.5
    private var heldL: Float = 0, heldR: Float = 0
    private var a1L: Float = 0, a2L: Float = 0, a1R: Float = 0, a2R: Float = 0       // anti-alias
    private var b1L: Float = 0, b2L: Float = 0, b1R: Float = 0, b2R: Float = 0       // reconstruction
    private var env: Float = 0, envFall: Float = 0.9999
    private var rng = FluxRandom(seed: 1)

    func prepare(sampleRate: Double, seed: UInt32) {
        envFall = expf(-1 / (0.12 * Float(sampleRate)))
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        phase = 1; heldL = 0; heldR = 0; env = 0
        a1L = 0; a2L = 0; a1R = 0; a2R = 0; b1L = 0; b2L = 0; b1R = 0; b2R = 0
        rate.forget()
        rng.reseed(seed &+ 101)
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float { on(v, Flux.lofiOn) * MixLaw.wet(pct(v, Flux.lofiMix)) }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let sr = c.sampleRate
        let hz = rate.to(min(max(v.f(Flux.lofiRate) * (1 - 0.7 * c.age), 500), sr), c.glide)
        let bits = min(max(v.f(Flux.lofiBits) - 6 * c.age, 2), 16)
        let q = powf(2, 1 - bits), invQ = 1 / q
        let filt = pct(v, Flux.lofiFilter)
        let character = v.int(Flux.lofiChar)
        let noise = unitClamp(pct(v, Flux.lofiNoise) + 0.3 * c.age) * 0.05
        let jitter = unitClamp(pct(v, Flux.lofiJitter) + 0.4 * c.chaos) * 0.6
        let k = fluxPole(hz * 0.45, sr)
        let base = hz / sr
        let mu: Float = 255, logMu = logf(1 + 255)
        @inline(__always) func quantize(_ x: Float, _ rng: inout FluxRandom) -> Float {
            switch character {
            case 1:
                let s: Float = x < 0 ? -1 : 1
                let y = logf(1 + mu * min(abs(x), 1)) / logMu
                let yq = (y * invQ).rounded() * q
                return s * (expf(yq * logMu) - 1) / mu
            case 2:
                let d = (rng.unit() + rng.unit() - 1) * q
                return ((x + d) * invQ).rounded() * q
            default:
                return (x * invQ).rounded() * q
            }
        }
        var phase = self.phase, inc = self.inc, heldL = self.heldL, heldR = self.heldR, env = self.env
        var a1L = self.a1L, a2L = self.a2L, a1R = self.a1R, a2R = self.a2R
        var b1L = self.b1L, b2L = self.b2L, b1R = self.b1R, b2R = self.b2R
        var rng = self.rng
        let fall = envFall
        let step = (g1 - g0) / Float(max(n, 1))
        var w = g0
        for i in 0..<n {
            w += step
            let xl = l[i], xr = r[i]
            a1L += k * (xl - a1L); a2L += k * (a1L - a2L)
            a1R += k * (xr - a1R); a2R += k * (a1R - a2R)
            phase += inc
            if phase >= 1 {
                phase -= 1
                if phase >= 1 { phase = 0 }
                heldL = quantize(xl + (a2L - xl) * filt, &rng)
                heldR = quantize(xr + (a2R - xr) * filt, &rng)
                inc = base * (1 + jitter * rng.bipolar())
            }
            b1L += k * (heldL - b1L); b2L += k * (b1L - b2L)
            b1R += k * (heldR - b1R); b2R += k * (b1R - b2R)
            env = max(abs(xl) + abs(xr), env * fall)
            let hiss = noise * min(1, max(env - 2e-4, 0) * 20)
            let yl = heldL + (b2L - heldL) * filt + hiss * rng.bipolar()
            let yr = heldR + (b2R - heldR) * filt + hiss * rng.bipolar()
            l[i] = xl + (yl - xl) * w
            r[i] = xr + (yr - xr) * w
        }
        if !(a2L + a2R + b2L + b2R).isFinite { a1L = 0; a2L = 0; a1R = 0; a2R = 0; b1L = 0; b2L = 0; b1R = 0; b2R = 0 }
        self.phase = phase; self.inc = inc; self.heldL = heldL; self.heldR = heldR; self.env = env
        self.a1L = a1L; self.a2L = a2L; self.a1R = a1R; self.a2R = a2R
        self.b1L = b1L; self.b2L = b2L; self.b1R = b1R; self.b2R = b2R
        self.rng = rng
    }
}

// MARK: TAPE

final class FluxTape: FluxPedal {
    var wet = FluxWet()
    private var lineL = FluxLine(minimum: 64), lineR = FluxLine(minimum: 64)
    private var w = 0
    private var drive = FluxGlide(), sat = FluxGlide(), center = FluxGlide(), wowD = FluxGlide(), flD = FluxGlide(), chaosD = FluxGlide()
    private var hf = FluxGlide()
    private var bump = FluxBiquad()
    private var bumpKey: Float = -1
    private var wowPhase: Float = 0, flPhase: Float = 0
    /// The read delay at the end of the last chunk (NaN = start fresh): wow and flutter are worked
    /// out per chunk and ramped between.
    private var lastD: Float = .nan
    private var h1L: Float = 0, h2L: Float = 0, h1R: Float = 0, h2R: Float = 0
    private var hissLP: Float = 0
    private var env: Float = 0, envFall: Float = 0.9999
    private var dropLeft = 0, dropDepth: Float = 0, dropGain: Float = 1, dropK: Float = 0.01
    private var rng = FluxRandom(seed: 2)
    private var sampleRate = 48_000.0

    deinit { lineL.free(); lineR.free() }

    func prepare(sampleRate: Double, seed: UInt32) {
        self.sampleRate = sampleRate
        lineL.free(); lineR.free()
        lineL = FluxLine(minimum: Int(0.012 * sampleRate) + 8)
        lineR = FluxLine(minimum: Int(0.012 * sampleRate) + 8)
        envFall = expf(-1 / (0.12 * Float(sampleRate)))
        dropK = fluxPole(60, Float(sampleRate))
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        lineL.clear(); lineR.clear(); w = 0
        wowPhase = 0; flPhase = 0.37; lastD = .nan
        h1L = 0; h2L = 0; h1R = 0; h2R = 0; hissLP = 0; env = 0
        dropLeft = 0; dropDepth = 0; dropGain = 1
        bump.clear(); bumpKey = -1
        drive.forget(); sat.forget(); center.forget(); wowD.forget(); flD.forget(); chaosD.forget(); hf.forget()
        rng.reseed(seed &+ 202)
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float { on(v, Flux.tapeOn) * MixLaw.wet(pct(v, Flux.tapeMix)) }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let sr = c.sampleRate
        let g = KitMath.dbGain(drive.to(v.f(Flux.tapeDrive) + 8 * c.warmth, c.glide))
        let s = sat.to(unitClamp(pct(v, Flux.tapeSat) + 0.4 * c.warmth), c.glide)
        let ds = 1 + 3 * s
        let norm = powf(ds, -0.6)
        let speed = v.int(Flux.tapeSpeed)
        let speedHF = KitMath.pick(speed, 9000, 15_000, 19_000, 19_000, 19_000)
        let k = fluxPole(hf.to(speedHF * (1 - 0.6 * c.age), c.glide), sr)
        let bumpHz = KitMath.pick(speed, 45, 70, 105, 105, 105)
        let bumpDB = (unitClamp(pct(v, Flux.tapeBump) + 0.5 * c.warmth)) * 7
        let key = bumpHz * 100 + bumpDB
        if abs(key - bumpKey) > 0.01 {
            bumpKey = key
            bump.peak(hz: Double(bumpHz), q: 1.0, db: Double(bumpDB), sampleRate: sampleRate)
        }
        let wow = unitClamp(pct(v, Flux.tapeWow) + 0.4 * c.movement + 0.2 * c.age)
        let flutter = unitClamp(pct(v, Flux.tapeFlutter) + 0.3 * c.movement)
        let msToS = sr / 1000
        let wd = wowD.to(wow * 2.5 * msToS, c.glide)
        let fd = flD.to(flutter * 0.12 * msToS, c.glide)
        let cd = chaosD.to(c.walk1 * 1.5 * msToS, c.glide)
        let mid = center.to((wow * 2.5 + flutter * 0.12 + c.chaos * 1.5) * msToS + 2, c.glide)
        let wowInc = 0.55 * (1 + 0.3 * c.walk2) / sr, flInc = 6.5 / sr
        let fn = Float(n)
        if lastD.isNaN { lastD = mid + wd * KitMath.fastSin(wowPhase) + fd * KitMath.fastSin(flPhase) + cd }
        wowPhase += wowInc * fn; wowPhase -= wowPhase.rounded(.down)
        flPhase += flInc * fn; flPhase -= flPhase.rounded(.down)
        let endD = mid + wd * KitMath.fastSin(wowPhase) + fd * KitMath.fastSin(flPhase) + cd
        let dStep = (endD - lastD) / fn
        var d = lastD
        let hiss = unitClamp(pct(v, Flux.tapeHiss) + 0.4 * c.age) * 0.05
        let drops = unitClamp(pct(v, Flux.tapeDropouts) + 0.4 * c.age)
        // Dropouts: a chance per chunk, 30–150 ms long, deeper with more DROPOUTS.
        if dropLeft <= 0 && drops > 0 && rng.unit() < drops * 2 * Float(n) / sr {
            dropLeft = Int((0.03 + 0.12 * rng.unit()) * sr)
            dropDepth = (0.3 + 0.6 * drops * rng.unit())
        }
        let hissK = fluxPole(2500, sr)
        var w = self.w
        var h1L = self.h1L, h2L = self.h2L, h1R = self.h1R, h2R = self.h2R
        var hissLP = self.hissLP, env = self.env, dropLeft = self.dropLeft, dropGain = self.dropGain
        var rng = self.rng
        let lineL = self.lineL, lineR = self.lineR, fall = envFall, dk = dropK, depth = dropDepth
        let step = (g1 - g0) / Float(max(n, 1))
        var wg = g0
        for i in 0..<n {
            wg += step
            let xl = l[i], xr = r[i]
            lineL.write(w, fluxTanh(xl * g * ds) * norm)
            lineR.write(w, fluxTanh(xr * g * ds) * norm)
            d += dStep
            var yl = lineL.read(w, d), yr = lineR.read(w, d)
            w &+= 1
            yl = bump.left(yl); yr = bump.right(yr)
            h1L += k * (yl - h1L); h2L += k * (h1L - h2L)
            h1R += k * (yr - h1R); h2R += k * (h1R - h2R)
            var dropTarget: Float = 1
            if dropLeft > 0 { dropLeft -= 1; dropTarget = 1 - depth }
            dropGain += dk * (dropTarget - dropGain)
            env = max(abs(xl) + abs(xr), env * fall)
            let wn = rng.bipolar()
            hissLP += hissK * (wn - hissLP)
            let h = (wn - hissLP) * hiss * min(1, max(env - 2e-4, 0) * 20)
            let ol = h2L * dropGain + h, orr = h2R * dropGain + h * 0.9
            l[i] = xl + (ol - xl) * wg
            r[i] = xr + (orr - xr) * wg
        }
        bump.settle()
        if !(h2L + h2R).isFinite { h1L = 0; h2L = 0; h1R = 0; h2R = 0 }
        self.w = w & lineL.mask; lastD = endD
        self.h1L = h1L; self.h2L = h2L; self.h1R = h1R; self.h2R = h2R
        self.hissLP = hissLP; self.env = env; self.dropLeft = dropLeft; self.dropGain = dropGain
        self.rng = rng
    }
}

// MARK: CHORUS

final class FluxChorus: FluxPedal {
    var wet = FluxWet()
    /// What enters its lines fades in after a clear (10 ms), so the first echo never starts on a step.
    private var feed: Float = 1
    private var lineL = FluxLine(minimum: 64), lineR = FluxLine(minimum: 64)
    private var w = 0
    private var phase: Float = 0
    private var center = FluxGlide(), amp = FluxGlide()
    private var fbL: Float = 0, fbR: Float = 0, lpL: Float = 0, lpR: Float = 0
    /// Each voice's read delay at the end of the last chunk (L 0…3, R 4…7; NaN = start fresh) and
    /// its per-sample step in this chunk: the LFO is worked out per chunk and ramped between.
    private let delay: UnsafeMutablePointer<Float> = .allocate(capacity: 8)
    private let step: UnsafeMutablePointer<Float> = .allocate(capacity: 8)

    init() {
        delay.initialize(repeating: .nan, count: 8)
        step.initialize(repeating: 0, count: 8)
    }

    deinit { lineL.free(); lineR.free(); delay.deallocate(); step.deallocate() }

    func prepare(sampleRate: Double, seed: UInt32) {
        lineL.free(); lineR.free()
        lineL = FluxLine(minimum: Int(0.045 * sampleRate))
        lineR = FluxLine(minimum: Int(0.045 * sampleRate))
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        lineL.clear(); lineR.clear(); w = 0; phase = 0
        fbL = 0; fbR = 0; lpL = 0; lpR = 0
        feed = 0
        for k in 0..<8 { delay[k] = .nan }
        center.forget(); amp.forget()
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float { on(v, Flux.chorusOn) * MixLaw.wet(pct(v, Flux.chorusMix)) }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let sr = c.sampleRate
        let hz = v.f(Flux.chorusRate) * (1 + 1.5 * c.movement) * (1 + 0.3 * c.walk3)
        let depth = unitClamp(pct(v, Flux.chorusDepth) + 0.5 * c.movement)
        let voices = min(max(v.int(Flux.chorusVoices), 1), 4)
        let spread = pct(v, Flux.chorusSpread) * 0.25
        let ms = sr / 1000
        let mid = center.to(v.f(Flux.chorusDelay) * ms, c.glide)
        let a = amp.to(depth * min(v.f(Flux.chorusDelay) * 0.85, 6) * ms, c.glide)
        let fb = min(max(pct(v, Flux.chorusFeedback), -0.9), 0.9)
        let k = fluxPole(v.f(Flux.chorusTone) * (1 - 0.5 * c.warmth), sr)
        let vScale = 1 / sqrtf(Float(voices))
        let vStep = 1 / Float(voices)
        let fn = Float(n)
        // The voices' delays at the chunk's end; each ramps there from where it was.
        let start = phase
        phase += hz / sr * fn
        phase -= phase.rounded(.down)
        for vo in 0..<voices {
            var p = phase + Float(vo) * vStep; if p >= 1 { p -= 1 }
            var pr = p + spread; if pr >= 1 { pr -= 1 }
            let endL = mid + a * KitMath.fastSin(p), endR = mid + a * KitMath.fastSin(pr)
            if delay[vo].isNaN || delay[4 + vo].isNaN {
                var p0 = start + Float(vo) * vStep; if p0 >= 1 { p0 -= 1 }
                var p0r = p0 + spread; if p0r >= 1 { p0r -= 1 }
                delay[vo] = mid + a * KitMath.fastSin(p0)
                delay[4 + vo] = mid + a * KitMath.fastSin(p0r)
            }
            step[vo] = (endL - delay[vo]) / fn
            step[4 + vo] = (endR - delay[4 + vo]) / fn
        }
        for vo in voices..<4 { delay[vo] = .nan; delay[4 + vo] = .nan }
        var w = self.w, fbL = self.fbL, fbR = self.fbR, lpL = self.lpL, lpR = self.lpR
        let lineL = self.lineL, lineR = self.lineR, d = delay, st = step
        var feed = self.feed
        let feedStep = 100 / c.sampleRate
        let gStep = (g1 - g0) / Float(max(n, 1))
        var wg = g0
        for i in 0..<n {
            wg += gStep
            let xl = l[i], xr = r[i]
            feed = min(1, feed + feedStep)
            lineL.write(w, xl * feed + fbL * fb)
            lineR.write(w, xr * feed + fbR * fb)
            var sl: Float = 0, sr2: Float = 0
            for vo in 0..<voices {
                d[vo] += st[vo]; d[4 + vo] += st[4 + vo]
                sl += lineL.read(w, d[vo])
                sr2 += lineR.read(w, d[4 + vo])
            }
            w &+= 1
            sl *= vScale; sr2 *= vScale
            fbL = fluxTanh(sl); fbR = fluxTanh(sr2)
            lpL += k * (sl - lpL); lpR += k * (sr2 - lpR)
            l[i] = xl + (lpL - xl) * wg
            r[i] = xr + (lpR - xr) * wg
        }
        if !(lpL + lpR + fbL + fbR).isFinite { lpL = 0; lpR = 0; fbL = 0; fbR = 0; lineL.clear(); lineR.clear() }
        self.w = w & lineL.mask; self.fbL = fbL; self.fbR = fbR; self.lpL = lpL; self.lpR = lpR
        self.feed = feed
    }
}

// MARK: TREMOLO

final class FluxTremolo: FluxPedal {
    var wet = FluxWet()
    private var phase: Double = 0
    private var mL: Float = 0, mR: Float = 0
    private var heldL: Float = 0.5, heldR: Float = 0.5
    private var lastL: Double = 0, lastR: Double = 0
    private var slew: Float = 0.01
    private var rng = FluxRandom(seed: 3)

    func prepare(sampleRate: Double, seed: UInt32) {
        slew = fluxPole(90, Float(sampleRate))
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        phase = 0; mL = 0; mR = 0; heldL = 0.5; heldR = 0.5; lastL = 0; lastR = 0
        rng.reseed(seed &+ 303)
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float { on(v, Flux.tremOn) * MixLaw.wet(pct(v, Flux.tremMix)) }

    /// The modulator 0…1 at phase `p` (RANDOM reads its held value).
    @inline(__always) private static func shape(_ wave: Int, _ p: Float, _ held: Float) -> Float {
        switch wave {
        case 0: return 0.5 + 0.5 * KitMath.fastSin(p)
        case 1: return 1 - abs(2 * p - 1)
        case 2: return p < 0.5 ? 1 : 0
        case 3: return 1 - p
        default: return held
        }
    }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let sr = Double(c.sampleRate)
        let depth = unitClamp(pct(v, Flux.tremDepth) + 0.4 * c.movement)
        let wave = v.int(Flux.tremWave)
        let offset = Double(v.f(Flux.tremPhase) / 360)
        let pan = pct(v, Flux.tremPan)
        let sync = v.on(Flux.tremSync)
        let beats = Flux.divisionBeats(v.int(Flux.tremDiv))
        let hz = sync ? c.tempo / 60 / beats : Double(v.f(Flux.tremRate)) * (1 + 0.25 * Double(c.walk2))
        let inc = hz / sr
        // Synced and playing: locked to the song's grid.
        if sync, let beat = c.beat {
            let p = beat / beats
            phase = p - p.rounded(.down)
        }
        var phase = self.phase, mL = self.mL, mR = self.mR, heldL = self.heldL, heldR = self.heldR
        var lastL = self.lastL, lastR = self.lastR
        var rng = self.rng
        let k = slew
        let step = (g1 - g0) / Float(max(n, 1))
        var wg = g0
        for i in 0..<n {
            wg += step
            phase += inc
            if phase >= 1 { phase -= phase.rounded(.down) }
            var pr = phase + offset; if pr >= 1 { pr -= 1 }
            if phase < lastL { heldL = rng.unit() }
            if pr < lastR { heldR = rng.unit() }
            lastL = phase; lastR = pr
            mL += k * (FluxTremolo.shape(wave, Float(phase), heldL) - mL)
            mR += k * (FluxTremolo.shape(wave, Float(pr), heldR) - mR)
            let tl = 1 - depth * mL, tr = 1 - depth * mR
            // Auto-pan: a constant-power position swinging with the left modulator.
            var gl = tl, gr = tr
            if pan > 0 {
                let u = 0.5 + (mL - 0.5) * depth
                let pl = KitMath.fastSin(0.25 + u * 0.25) * 1.4142, pr2 = KitMath.fastSin(u * 0.25) * 1.4142
                gl += (pl - tl) * pan; gr += (pr2 - tr) * pan
            }
            let xl = l[i], xr = r[i]
            l[i] = xl + (xl * gl - xl) * wg
            r[i] = xr + (xr * gr - xr) * wg
        }
        self.phase = phase; self.mL = mL; self.mR = mR; self.heldL = heldL; self.heldR = heldR
        self.lastL = lastL; self.lastR = lastR; self.rng = rng
    }
}

// MARK: REVERSE

final class FluxReverse: FluxPedal {
    var wet = FluxWet()
    /// What enters its lines fades in after a clear (10 ms), so the first echo never starts on a step.
    private var feed: Float = 1
    private struct Head {
        var count = 0
        var length = 1
        var start = 0
        var forward = false
    }
    private var bufL = FluxLine(minimum: 64), bufR = FluxLine(minimum: 64)
    private var w = 0
    private var a = Head(), b = Head()
    private var outL: Float = 0, outR: Float = 0, lpL: Float = 0, lpR: Float = 0
    private var rng = FluxRandom(seed: 4)
    private var maxLength = 96_000

    deinit { bufL.free(); bufR.free() }

    func prepare(sampleRate: Double, seed: UInt32) {
        bufL.free(); bufR.free()
        maxLength = Int(Flux.maxReverseMs / 1000 * sampleRate)
        bufL = FluxLine(minimum: Int(Double(maxLength) * 2.6) + 64)
        bufR = FluxLine(minimum: Int(Double(maxLength) * 2.6) + 64)
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        bufL.clear(); bufR.clear(); w = 0
        a = Head(); b = Head()
        outL = 0; outR = 0; lpL = 0; lpR = 0
        feed = 0
        rng.reseed(seed &+ 404)
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float { on(v, Flux.revOn) * MixLaw.wet(pct(v, Flux.revMix)) }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let sr = Double(c.sampleRate)
        let seconds = v.on(Flux.revSync) ? Flux.divisionBeats(v.int(Flux.revDiv)) * 60 / c.tempo : Double(v.f(Flux.revLength)) / 1000
        let length = min(max(Int(seconds * sr), 256), maxLength)
        let alternate = v.int(Flux.revPlay) == 1
        let xfade = pct(v, Flux.revXfade)
        let fb = min(pct(v, Flux.revFeedback), 0.9)
        let texture = pct(v, Flux.revTexture)
        let k = fluxPole(18_000 * powf(2000.0 / 18_000, texture), c.sampleRate)
        let scatter = texture * 0.25 + 0.15 * c.chaos
        var w = self.w, a = self.a, b = self.b
        var outL = self.outL, outR = self.outR, lpL = self.lpL, lpR = self.lpR
        var rng = self.rng
        let bufL = self.bufL, bufR = self.bufR
        if a.length <= 1 {          // first run: B starts half a grain later
            a = Head(count: 0, length: length, start: w, forward: false)
            b = Head(count: length / 2, length: length, start: w - length / 2, forward: false)
        }
        @inline(__always) func renew(_ h: inout Head) {
            let jitter = 1 + 0.2 * c.chaos * rng.bipolar()
            h.length = min(max(Int(Float(length) * jitter), 256), maxLength)
            h.count = 0
            h.start = w - Int(scatter * rng.unit() * Float(h.length))
            h.forward = alternate ? !h.forward : false
        }
        @inline(__always) func index(_ h: Head) -> Int { h.forward ? h.start - h.length + h.count : h.start - 1 - h.count }
        @inline(__always) func window(_ h: Head) -> Float {
            let ramp = max(Float(h.length) * xfade * 0.5, 32)
            return min(1, Float(h.count) / ramp, Float(h.length - h.count) / ramp)
        }
        var feed = self.feed
        let feedStep = 100 / c.sampleRate
        let step = (g1 - g0) / Float(max(n, 1))
        var wg = g0
        for i in 0..<n {
            wg += step
            let xl = l[i], xr = r[i]
            feed = min(1, feed + feedStep)
            bufL.write(w, xl * feed + fluxTanh(outL * fb))
            bufR.write(w, xr * feed + fluxTanh(outR * fb))
            w &+= 1
            if a.count >= a.length { renew(&a) }
            if b.count >= b.length { renew(&b) }
            let wa = window(a), wb = window(b)
            let ia = index(a), ib = index(b)
            let norm = 1 / max(wa + wb, 1e-3)
            outL = (bufL.at(ia) * wa + bufL.at(ib) * wb) * norm
            outR = (bufR.at(ia) * wa + bufR.at(ib) * wb) * norm
            a.count += 1; b.count += 1
            lpL += k * (outL - lpL); lpR += k * (outR - lpR)
            l[i] = xl + (lpL - xl) * wg
            r[i] = xr + (lpR - xr) * wg
        }
        if !(lpL + lpR + outL + outR).isFinite { lpL = 0; lpR = 0; outL = 0; outR = 0; bufL.clear(); bufR.clear() }
        // Keep the indices small (they only matter modulo the buffer).
        let wrap = (w / bufL.capacity) * bufL.capacity
        if wrap > 0 { w -= wrap; a.start -= wrap; b.start -= wrap }
        self.w = w; self.a = a; self.b = b
        self.outL = outL; self.outR = outR; self.lpL = lpL; self.lpR = lpR; self.rng = rng
        self.feed = feed
    }
}

// MARK: DELAY

final class FluxDelay: FluxPedal {
    var wet = FluxWet()
    /// What enters its lines fades in after a clear (10 ms), so the first echo never starts on a step.
    private var feed: Float = 1
    private var lineL = FluxLine(minimum: 64), lineR = FluxLine(minimum: 64)
    private var w = 0
    private var dL: Float = 0, dR: Float = 0, started = false
    /// The read positions at the end of the last chunk (time glide and MOD ramped per chunk).
    private var readL: Float = 0, readR: Float = 0
    private var lfo: Float = 0
    private var outL: Float = 0, outR: Float = 0
    private var loL: Float = 0, loR: Float = 0, hiL: Float = 0, hiR: Float = 0
    private var glideK: Float = 0.0003

    deinit { lineL.free(); lineR.free() }

    func prepare(sampleRate: Double, seed: UInt32) {
        lineL.free(); lineR.free()
        lineL = FluxLine(minimum: Int((Flux.maxDelayMs / 1000 * 1.1 + 0.02) * sampleRate))
        lineR = FluxLine(minimum: Int((Flux.maxDelayMs / 1000 * 1.1 + 0.02) * sampleRate))
        glideK = fluxPole(2.5, Float(sampleRate))
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        lineL.clear(); lineR.clear(); w = 0; started = false; lfo = 0
        outL = 0; outR = 0; loL = 0; loR = 0; hiL = 0; hiR = 0
        feed = 0
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float {
        on(v, Flux.delayOn) * MixLaw.wet(pct(v, Flux.delayMix) + 0.4 * c.space)
    }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        let sr = c.sampleRate
        let ms = sr / 1000
        let sync = v.on(Flux.delaySync)
        let msL = sync ? Float(Flux.divisionBeats(v.int(Flux.delayDivL)) * 60_000 / c.tempo) : v.f(Flux.delayTimeL)
        let msR = sync ? Float(Flux.divisionBeats(v.int(Flux.delayDivR)) * 60_000 / c.tempo) : v.f(Flux.delayTimeR)
        let jitter = 1 + 0.03 * c.walk0
        let tL = min(max(msL * jitter, 1), Float(Flux.maxDelayMs)) * ms
        let tR = min(max(msR * jitter, 1), Float(Flux.maxDelayMs)) * ms
        let fn = Float(n)
        let fb = min(pct(v, Flux.delayFeedback) + 0.2 * c.space, 0.97)
        let ping = v.on(Flux.delayPingPong)
        let kLo = fluxPole(v.f(Flux.delayLowCut), sr)
        let kHi = fluxPole(max(v.f(Flux.delayHighCut) * (1 - 0.6 * c.warmth), 500), sr)
        let modAmt = unitClamp(pct(v, Flux.delayMod) + 0.6 * c.movement) * 2 * ms
        let width = pct(v, Flux.delayWidth)
        let inc = 0.35 / sr
        // Time glides (about 60 ms) and MOD swings: both worked out per chunk, ramped per sample.
        lfo += inc * fn; lfo -= lfo.rounded(.down)
        var lr = lfo + 0.25; if lr >= 1 { lr -= 1 }
        if !started { dL = tL; dR = tR }
        let keep = powf(1 - glideK, fn)
        dL = tL + (dL - tL) * keep; dR = tR + (dR - tR) * keep
        let endL = dL + modAmt * (1 + KitMath.fastSin(lfo)), endR = dR + modAmt * (1 + KitMath.fastSin(lr))
        if !started { readL = endL; readR = endR; started = true }
        let stepL = (endL - readL) / fn, stepR = (endR - readR) / fn
        var w = self.w, rl = readL, rr = readR
        var outL = self.outL, outR = self.outR, loL = self.loL, loR = self.loR, hiL = self.hiL, hiR = self.hiR
        let lineL = self.lineL, lineR = self.lineR
        var feed = self.feed
        let feedStep = 100 / c.sampleRate
        let step = (g1 - g0) / Float(max(n, 1))
        var wg = g0
        for i in 0..<n {
            wg += step
            let xl = l[i], xr = r[i]
            feed = min(1, feed + feedStep)
            let il = xl * feed, ir = xr * feed
            if ping {
                lineL.write(w, fluxTanh((il + ir) * 0.5 + outR * fb))
                lineR.write(w, fluxTanh(outL * fb))
            } else {
                lineL.write(w, fluxTanh(il + outL * fb))
                lineR.write(w, fluxTanh(ir + outR * fb))
            }
            rl += stepL; rr += stepR
            let yl = lineL.read(w, rl)
            let yr = lineR.read(w, rr)
            w &+= 1
            loL += kLo * (yl - loL); loR += kLo * (yr - loR)
            let hpL = yl - loL, hpR = yr - loR
            hiL += kHi * (hpL - hiL); hiR += kHi * (hpR - hiR)
            outL = hiL; outR = hiR
            let m = (outL + outR) * 0.5, s = (outL - outR) * 0.5 * width
            l[i] = xl + (m + s - xl) * wg
            r[i] = xr + (m - s - xr) * wg
        }
        if !(outL + outR + loL + loR).isFinite { outL = 0; outR = 0; loL = 0; loR = 0; hiL = 0; hiR = 0; lineL.clear(); lineR.clear() }
        self.w = w & lineL.mask; readL = endL; readR = endR
        self.feed = feed
        self.outL = outL; self.outR = outR; self.loL = loL; self.loR = loR; self.hiL = hiL; self.hiR = hiR
    }
}

// MARK: REVERB

/// An eight-line feedback delay network: pre-delay, four input diffusers, eight damped lines
/// mixed by a Hadamard matrix, two of them modulated. MODE picks the line lengths and colour.
final class FluxReverb: FluxPedal {
    var wet = FluxWet()
    /// What enters its lines fades in after a clear (10 ms), so the first echo never starts on a step.
    private var feed: Float = 1
    private static let lineCount = 8
    private var lines: [FluxLine] = []
    private var pre = FluxLine(minimum: 64)
    private var aps: [FluxLine] = []
    private var w = 0
    /// Mode tables (ms): 4 modes × 8 lines, then 4 diffusers.
    private let table: UnsafeMutablePointer<Float> = .allocate(capacity: 36)
    private let length: UnsafeMutablePointer<Float> = .allocate(capacity: 8)
    private let damp: UnsafeMutablePointer<Float> = .allocate(capacity: 8)
    private let gain: UnsafeMutablePointer<Float> = .allocate(capacity: 8)
    private let pos: UnsafeMutablePointer<Float> = .allocate(capacity: 8)
    private let step: UnsafeMutablePointer<Float> = .allocate(capacity: 8)
    private var linePtr: UnsafeMutablePointer<UnsafeMutablePointer<Float>> = .allocate(capacity: 8)
    private var apPtr: UnsafeMutablePointer<UnsafeMutablePointer<Float>> = .allocate(capacity: 4)
    private var lineMask = 63, apMask = 63
    private var apLen: [Float] = [0, 0, 0, 0]
    private var started = false
    private var lfoA: Float = 0, lfoB: Float = 0.3

    init() {
        let modes: [[Float]] = [
            [11.3, 13.7, 17.9, 19.1, 23.3, 26.9, 29.7, 31.3],     // ROOM
            [17.1, 21.3, 24.7, 28.9, 33.7, 37.1, 41.9, 45.3],     // PLATE
            [29.3, 37.9, 43.1, 51.7, 59.3, 67.1, 73.9, 83.3],     // HALL
            [47.9, 59.1, 71.3, 83.7, 97.1, 109.3, 121.9, 137.3],  // ATMOS
        ]
        for m in 0..<4 { for k in 0..<8 { table[m * 8 + k] = modes[m][k] } }
        let diffusers: [Float] = [4.77, 3.59, 12.73, 9.31]
        for k in 0..<4 { table[32 + k] = diffusers[k] }
        length.initialize(repeating: 1, count: 8)
        damp.initialize(repeating: 0, count: 8)
        gain.initialize(repeating: 0, count: 8)
        pos.initialize(repeating: .nan, count: 8)
        step.initialize(repeating: 0, count: 8)
    }

    deinit {
        for l in lines { l.free() }
        for a in aps { a.free() }
        pre.free()
        table.deallocate(); length.deallocate(); damp.deallocate(); gain.deallocate(); pos.deallocate(); step.deallocate()
        linePtr.deallocate(); apPtr.deallocate()
    }

    func prepare(sampleRate: Double, seed: UInt32) {
        for l in lines { l.free() }
        for a in aps { a.free() }
        pre.free()
        // The longest line: ATMOS at the largest SIZE (with SPACE), plus modulation.
        let longest = Int((137.3 * 1.95 + 4) / 1000 * sampleRate) + 8
        lines = (0..<FluxReverb.lineCount).map { _ in FluxLine(minimum: longest) }
        aps = (0..<4).map { _ in FluxLine(minimum: Int(0.012 * 1.3 * sampleRate) + 8) }
        pre = FluxLine(minimum: Int((Flux.maxPredelayMs + 40) / 1000 * sampleRate) + 8)
        for k in 0..<8 { linePtr[k] = lines[k].buf }
        for k in 0..<4 { apPtr[k] = aps[k].buf }
        lineMask = lines[0].mask
        apMask = aps[0].mask
        clear(seed: seed)
    }
    func clear(seed: UInt32) {
        for l in lines { l.clear() }
        for a in aps { a.clear() }
        pre.clear()
        w = 0; started = false; lfoA = 0; lfoB = 0.3
        feed = 0
        for k in 0..<8 { damp[k] = 0; pos[k] = .nan }
    }
    func target(_ v: KitValues, _ c: FluxChunk) -> Float {
        on(v, Flux.verbOn) * MixLaw.wet(pct(v, Flux.verbMix) + 0.45 * c.space)
    }

    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ g0: Float, _ g1: Float,
             _ v: KitValues, _ c: FluxChunk) {
        guard !lines.isEmpty else { return }
        let sr = c.sampleRate
        let ms = sr / 1000
        let mode = min(max(v.int(Flux.verbMode), 0), 3)
        let size = min(pct(v, Flux.verbSize) + 0.3 * c.space, 1.3)
        let scale = 0.45 + 1.1 * size
        let t60 = min(max(v.f(Flux.verbDecay) * (1 + 2 * c.space), 0.2), 40)
        let dampAmt = unitClamp(pct(v, Flux.verbDamping) + 0.3 * c.warmth + KitMath.pick(mode, -0.1, -0.15, 0, 0.1, 0))
        let kDamp = fluxPole(18_000 * powf(1200.0 / 18_000, dampAmt), sr)
        let diffusion = pct(v, Flux.verbDiffusion)
        let apG = 0.35 + 0.35 * diffusion + (mode == 1 ? 0.05 : 0)
        let modDepth = unitClamp(pct(v, Flux.verbMod) + 0.5 * c.movement) * (mode == 3 ? 2.4 : 1.2) * ms
        let width = pct(v, Flux.verbWidth)
        let preD = min(max(v.f(Flux.verbPredelay) + 30 * c.space, 0), Float(Flux.maxPredelayMs)) * ms + 1
        // Line lengths glide (no clicks when SIZE or MODE move); gains follow the lengths.
        let a = started ? c.glide : 0
        started = true
        for k in 0..<8 {
            let target = table[mode * 8 + k] * scale * ms
            length[k] = target + a * (length[k] - target)
            gain[k] = powf(10, -3 * length[k] / (t60 * sr)) * 0.35355339       // includes the Hadamard's 1/√8
        }
        let apScale = (0.6 + 0.6 * size) * ms
        for k in 0..<4 { apLen[k] = table[32 + k] * apScale }
        let ap0 = apLen[0], ap1 = apLen[1], ap2 = apLen[2], ap3 = apLen[3]
        // Read positions: lengths glide per chunk, lines 2 and 7 swing with MOD; each line ramps
        // from where it was to where it goes over the chunk.
        let fn = Float(n)
        lfoA += 0.31 / sr * fn; lfoA -= lfoA.rounded(.down)
        lfoB += 0.47 / sr * fn; lfoB -= lfoB.rounded(.down)
        for k in 0..<8 {
            var end = length[k]
            if k == 1 { end += modDepth * (1 + KitMath.fastSin(lfoA)) }
            if k == 6 { end += modDepth * (1 + KitMath.fastSin(lfoB)) }
            end = max(end, 2)
            if pos[k].isNaN { pos[k] = end }
            step[k] = (end - pos[k]) / fn
        }
        var w = self.w
        let pre = self.pre, mask = lineMask, apm = apMask, app = apPtr
        let p0 = linePtr[0], p1 = linePtr[1], p2 = linePtr[2], p3 = linePtr[3]
        let p4 = linePtr[4], p5 = linePtr[5], p6 = linePtr[6], p7 = linePtr[7]
        var q0 = pos[0], q1 = pos[1], q2 = pos[2], q3 = pos[3], q4 = pos[4], q5 = pos[5], q6 = pos[6], q7 = pos[7]
        let s0 = step[0], s1 = step[1], s2 = step[2], s3 = step[3], s4 = step[4], s5 = step[5], s6 = step[6], s7 = step[7]
        var d0 = damp[0], d1 = damp[1], d2 = damp[2], d3 = damp[3], d4 = damp[4], d5 = damp[5], d6 = damp[6], d7 = damp[7]
        let e0 = gain[0], e1 = gain[1], e2 = gain[2], e3 = gain[3], e4 = gain[4], e5 = gain[5], e6 = gain[6], e7 = gain[7]
        @inline(__always) func tap(_ p: UnsafeMutablePointer<Float>, _ d: Float) -> Float {
            let i = Int(d), f = d - Float(i)
            let x0 = p[(w - i) & mask], x1 = p[(w - i - 1) & mask]
            return x0 + (x1 - x0) * f
        }
        @inline(__always) func allpass(_ k: Int, _ x: Float, _ d: Float) -> Float {
            let p = app[k]
            let delayed = p[(w - Int(d)) & apm]
            let v = x + apG * delayed
            p[w & apm] = v
            return delayed - apG * v
        }
        let k = kDamp
        var feed = self.feed
        let feedStep = 100 / c.sampleRate
        let gStep = (g1 - g0) / Float(max(n, 1))
        var wg = g0
        for i in 0..<n {
            wg += gStep
            let xl = l[i], xr = r[i]
            feed = min(1, feed + feedStep)
            pre.write(w, (xl + xr) * 0.5 * feed)
            var x = pre.read(w, preD)
            x = allpass(0, x, ap0); x = allpass(1, x, ap1); x = allpass(2, x, ap2); x = allpass(3, x, ap3)
            q0 += s0; q1 += s1; q2 += s2; q3 += s3; q4 += s4; q5 += s5; q6 += s6; q7 += s7
            d0 += k * (tap(p0, q0) - d0); d1 += k * (tap(p1, q1) - d1)
            d2 += k * (tap(p2, q2) - d2); d3 += k * (tap(p3, q3) - d3)
            d4 += k * (tap(p4, q4) - d4); d5 += k * (tap(p5, q5) - d5)
            d6 += k * (tap(p6, q6) - d6); d7 += k * (tap(p7, q7) - d7)
            let u0 = d0 * e0, u1 = d1 * e1, u2 = d2 * e2, u3 = d3 * e3, u4 = d4 * e4, u5 = d5 * e5, u6 = d6 * e6, u7 = d7 * e7
            // Hadamard 8 (its 1/√8 is folded into the gains).
            let a0 = u0 + u1, a1 = u0 - u1, a2 = u2 + u3, a3 = u2 - u3
            let a4 = u4 + u5, a5 = u4 - u5, a6 = u6 + u7, a7 = u6 - u7
            let b0 = a0 + a2, b2 = a0 - a2, b1 = a1 + a3, b3 = a1 - a3
            let b4 = a4 + a6, b6 = a4 - a6, b5 = a5 + a7, b7 = a5 - a7
            let inj = x * 0.6
            let at = w & mask
            p0[at] = b0 + b4 + inj
            p1[at] = b1 + b5 - inj
            p2[at] = b2 + b6 + inj
            p3[at] = b3 + b7 - inj
            p4[at] = b0 - b4 + inj
            p5[at] = b1 - b5 - inj
            p6[at] = b2 - b6 + inj
            p7[at] = b3 - b7 - inj
            w &+= 1
            let ol = (d0 - d2 + d4 - d6) * 0.5
            let orr = (d1 - d3 + d5 - d7) * 0.5
            let m = (ol + orr) * 0.5, s = (ol - orr) * 0.5 * width
            l[i] = xl + (m + s - xl) * wg
            r[i] = xr + (m - s - xr) * wg
        }
        pos[0] = q0; pos[1] = q1; pos[2] = q2; pos[3] = q3; pos[4] = q4; pos[5] = q5; pos[6] = q6; pos[7] = q7
        damp[0] = d0; damp[1] = d1; damp[2] = d2; damp[3] = d3; damp[4] = d4; damp[5] = d5; damp[6] = d6; damp[7] = d7
        if !(d0 + d1 + d2 + d3 + d4 + d5 + d6 + d7).isFinite { clear(seed: 0); return }
        self.w = w & mask
        self.feed = feed
    }
}

// MARK: The chain

final class FluxDSP: KitEffectDSP {
    let pedals: [FluxPedal] = [FluxSaturation(), FluxResampler(), FluxTape(), FluxChorus(), FluxTremolo(),
                               FluxReverse(), FluxDelay(), FluxReverb()]
    private var sampleRate: Float = 48_000
    private var dryL: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var dryR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var capacity = 1
    private let active: UnsafeMutablePointer<Int> = .allocate(capacity: Flux.pedalCount)
    private let wanted: UnsafeMutablePointer<Int> = .allocate(capacity: Flux.pedalCount)
    private var duck: Float = 1
    private var bypassMix: Float = 0
    private var inGain = FluxGlide(), outGain = FluxGlide(), mixGain = FluxGlide()
    private var ageLoL: Float = 0, ageLoR: Float = 0, ageHiL: Float = 0, ageHiR: Float = 0
    private var age = FluxGlide()
    private var dcxL: Float = 0, dcyL: Float = 0, dcxR: Float = 0, dcyR: Float = 0
    private var walks: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var smooth: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var rng = FluxRandom(seed: 9)
    private var seed: UInt32 = 0
    private var seedSeen = -1
    private var peaks = (inL: Float(0), inR: Float(0), outL: Float(0), outR: Float(0))
    private let pedalPeak: UnsafeMutablePointer<Float> = .allocate(capacity: Flux.pedalCount)
    private var resetPending = false

    /// Meter slots the face reads (KitMailbox.meters).
    enum Meter {
        static let inL = 0, inR = 1, outL = 2, outR = 3
        /// 4 … 11: each pedal's output level, by pedal number.
        static let pedal = 4
        /// 12 … 19: each pedal's wet gain now (lights its lamp, dims when bypassed).
        static let wet = 12
        static let bypass = 20
    }

    init() {
        for i in 0..<Flux.pedalCount { active[i] = i; wanted[i] = i; pedalPeak[i] = 0 }
    }

    deinit {
        dryL.deallocate(); dryR.deallocate(); active.deallocate(); wanted.deallocate(); pedalPeak.deallocate()
    }

    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { Flux.tailSeconds }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = Float(sampleRate)
        let need = max(maximumFrames, 64)
        if need > capacity {
            dryL.deallocate(); dryR.deallocate()
            dryL = .allocate(capacity: need); dryR = .allocate(capacity: need)
            capacity = need
        }
        for p in pedals { p.prepare(sampleRate: sampleRate, seed: seed) }
        reset()
    }

    func reset() {
        for p in pedals { p.clear(seed: seed); p.wet.reset() }
        duck = 1
        ageLoL = 0; ageLoR = 0; ageHiL = 0; ageHiR = 0; dcxL = 0; dcyL = 0; dcxR = 0; dcyR = 0
        walks = (0, 0, 0, 0); smooth = (0, 0, 0, 0)
        rng.reseed(seed &+ 9)
        inGain.forget(); outGain.forget(); mixGain.forget(); age.forget()
    }

    /// Reads SLOT 1 … 8 into `wanted`; false (and the default order) when they are not a permutation.
    private func readOrder(_ v: KitValues) {
        var seen = 0
        for s in 0..<Flux.pedalCount {
            let p = v.int(Flux.slot1 + s)
            if p < 0 || p >= Flux.pedalCount || seen & (1 << p) != 0 {
                for i in 0..<Flux.pedalCount { wanted[i] = i }
                return
            }
            seen |= 1 << p
            wanted[s] = p
        }
    }

    private var orderDiffers: Bool {
        for i in 0..<Flux.pedalCount where active[i] != wanted[i] { return true }
        return false
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0, n <= capacity else { return }
        let l = block.left, r = block.right
        let sr = sampleRate
        // SEED (GENERATE moves it): every random source starts from it at its next clear.
        let s = v.int(Flux.seed)
        if s != seedSeen {
            seedSeen = s
            seed = UInt32(truncatingIfNeeded: s)
        }
        var inPeakL: Float = 0, inPeakR: Float = 0
        for i in 0..<n { inPeakL = max(inPeakL, abs(l[i])); inPeakR = max(inPeakR, abs(r[i])) }
        let bypassTarget: Float = v.on(Flux.bypass) ? 1 : 0
        let bypassStep = Float(n) / (0.02 * sr)
        let bypassFrom = bypassMix
        bypassMix = bypassTarget > bypassMix ? min(bypassTarget, bypassMix + bypassStep) : max(bypassTarget, bypassMix - bypassStep)
        if bypassFrom >= 1 && bypassMix >= 1 {
            // Bypassed: the input passes untouched and nothing runs. Everything starts clean after.
            resetPending = true
            meters(inPeakL, inPeakR, inPeakL, inPeakR, n)
            return
        }
        if resetPending { resetPending = false; reset() }
        readOrder(v)
        for i in 0..<n { dryL[i] = l[i]; dryR[i] = r[i] }

        var c = FluxChunk()
        c.sampleRate = sr
        c.tempo = ModuleClock.tempo
        let host = ModuleClock.host
        let playing = host?.playing ?? false
        let startBeat = host?.beat ?? 0
        c.warmth = pct(v, Flux.warmth); c.movement = pct(v, Flux.movement)
        c.space = pct(v, Flux.space); c.chaos = pct(v, Flux.chaos)
        let duckStep = 1 / (0.008 * sr)
        var done = 0
        while done < n {
            let m = min(64, n - done)
            let cl = l + done, cr = r + done
            c.glide = expf(-Float(m) / (0.03 * sr))
            c.beat = playing ? startBeat + Double(done) / Double(sr) * c.tempo / 60 : nil
            c.age = age.to(pct(v, Flux.age), c.glide)
            stepWalks(Float(m) / sr, chaos: c.chaos, into: &c)
            // The reorder duck for this chunk: the effect's input and output fade together, so
            // nothing abrupt is written into a delay line either.
            let differs = orderDiffers
            let duck0 = duck
            let duck1 = differs ? max(0, duck0 - duckStep * Float(m)) : min(1, duck0 + duckStep * Float(m))
            let ds = (duck1 - duck0) / Float(m)
            // Input gain (wet path), with the duck.
            let (gi0, gi1) = inGain.ramp(KitMath.dbGain(v.f(Flux.input)), c.glide)
            let gis = (gi1 - gi0) / Float(m)
            var gi = gi0, dk = duck0
            for i in 0..<m { gi += gis; dk += ds; cl[i] *= gi * dk; cr[i] *= gi * dk }
            // The pedals, in SLOT order.
            for slot in 0..<Flux.pedalCount {
                let p = pedals[active[slot]]
                guard let (g0, g1) = p.wet.next(p.target(v, c), frames: m, sampleRate: sr) else { continue }
                if p.wet.stale { p.clear(seed: seed); p.wet.cleared() }
                p.run(cl, cr, m, g0, g1, v, c)
                var pk: Float = 0
                var i = 0
                while i < m { pk = max(pk, abs(cl[i]) + abs(cr[i])); i += 4 }
                pedalPeak[active[slot]] = max(pedalPeak[active[slot]], pk * 0.5)
            }
            // AGE: the whole chain loses bandwidth (lows and highs) as it ages.
            if c.age > 0.001 {
                let kLo = fluxPole(20 + 160 * c.age, sr), kHi = fluxPole(20_000 * powf(0.22, c.age), sr)
                var loL = ageLoL, loR = ageLoR, hiL = ageHiL, hiR = ageHiR
                for i in 0..<m {
                    loL += kLo * (cl[i] - loL); loR += kLo * (cr[i] - loR)
                    hiL += kHi * ((cl[i] - loL) - hiL); hiR += kHi * ((cr[i] - loR) - hiR)
                    cl[i] = hiL; cr[i] = hiR
                }
                ageLoL = loL; ageLoR = loR; ageHiL = hiL; ageHiR = hiR
            }
            // DC blocker on the wet chain, the reorder duck, Dry/Wet, output.
            let R = 1 - 2 * Float.pi * 8 / sr
            let (mx0, mix1) = mixGain.ramp(MixLaw.wet(pct(v, Flux.mix)), c.glide)
            let (o0, out1) = outGain.ramp(KitMath.dbGain(v.f(Flux.output)), c.glide)
            let ms = (mix1 - mx0) / Float(m), os = (out1 - o0) / Float(m)
            var mx = mx0, og = o0
            var dk2 = duck0
            var xL = dcxL, yL = dcyL, xR = dcxR, yR = dcyR
            for i in 0..<m {
                mx += ms; og += os
                let a = cl[i] - xL + R * yL; xL = cl[i]; yL = a
                let b = cr[i] - xR + R * yR; xR = cr[i]; yR = b
                dk2 += ds
                let wl = a * dk2, wr = b * dk2
                let dl = dryL[done + i], dr = dryR[done + i]
                cl[i] = (dl + (wl - dl) * mx) * og
                cr[i] = (dr + (wr - dr) * mx) * og
            }
            if !(yL + yR).isFinite { xL = 0; yL = 0; xR = 0; yR = 0 }
            dcxL = xL; dcyL = yL; dcxR = xR; dcyR = yR
            // The new order takes over once the effect has faded out.
            // Its pedals start clean: what their lines hold was fed by the old order and would replay
            // the change as a click.
            if differs && duck1 <= 0 {
                for i in 0..<Flux.pedalCount { active[i] = wanted[i] }
                for p in pedals where p.wet.gain > 0 { p.clear(seed: seed) }
            }
            duck = duck1
            done += m
        }
        // Bypass crossfade toward the untouched input.
        if bypassMix > 0 || bypassFrom > 0 {
            let bs = (bypassMix - bypassFrom) / Float(n)
            var b = bypassFrom
            for i in 0..<n { b += bs; l[i] += (dryL[i] - l[i]) * b; r[i] += (dryR[i] - r[i]) * b }
        }
        var outPeakL: Float = 0, outPeakR: Float = 0
        for i in 0..<n {
            if !l[i].isFinite { l[i] = 0 }
            if !r[i].isFinite { r[i] = 0 }
            outPeakL = max(outPeakL, abs(l[i])); outPeakR = max(outPeakR, abs(r[i]))
        }
        meters(inPeakL, inPeakR, outPeakL, outPeakR, n)
    }

    /// CHAOS: four bounded random walks, smoothed; scaled by CHAOS into the chunk.
    private func stepWalks(_ dt: Float, chaos: Float, into c: inout FluxChunk) {
        let drift = 1.6 * sqrtf(dt), keep = expf(-dt * 0.4), k = 1 - expf(-dt * 6)
        walks.0 = min(max(walks.0 * keep + drift * rng.bipolar(), -1), 1)
        walks.1 = min(max(walks.1 * keep + drift * rng.bipolar(), -1), 1)
        walks.2 = min(max(walks.2 * keep + drift * rng.bipolar(), -1), 1)
        walks.3 = min(max(walks.3 * keep + drift * rng.bipolar(), -1), 1)
        smooth.0 += k * (walks.0 - smooth.0); smooth.1 += k * (walks.1 - smooth.1)
        smooth.2 += k * (walks.2 - smooth.2); smooth.3 += k * (walks.3 - smooth.3)
        c.walk0 = smooth.0 * chaos; c.walk1 = smooth.1 * chaos; c.walk2 = smooth.2 * chaos; c.walk3 = smooth.3 * chaos
    }

    /// Peaks held with a fall (so a one-block hit is never missed by the face's poll).
    private func meters(_ il: Float, _ ir: Float, _ ol: Float, _ orr: Float, _ n: Int) {
        let fall = expf(-Float(n) / (0.25 * sampleRate))
        peaks.inL = max(il, peaks.inL * fall); peaks.inR = max(ir, peaks.inR * fall)
        peaks.outL = max(ol, peaks.outL * fall); peaks.outR = max(orr, peaks.outR * fall)
        for i in 0..<Flux.pedalCount { pedalPeak[i] *= fall }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Meter.inL] = peaks.inL; out[Meter.inR] = peaks.inR
        out[Meter.outL] = peaks.outL; out[Meter.outR] = peaks.outR
        for i in 0..<Flux.pedalCount {
            out[Meter.pedal + i] = pedalPeak[i]
            out[Meter.wet + i] = pedals[i].wet.gain
        }
        out[Meter.bypass] = bypassMix
    }
}
