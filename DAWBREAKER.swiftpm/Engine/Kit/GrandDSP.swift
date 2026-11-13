// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - GRAND: a modelled concert grand piano (DSP)
//
// No recordings. Each key is one, two or three strings, each a delay loop (a digital waveguide)
// with everything a real piano string does in its loop:
//   • stiffness: a cascade of first-order allpasses spreads the partials sharp (f_k = k f0 √(1 + B k²)),
//     designed per key and sample rate so the partials land where a concert grand's do;
//   • losses: a one-pole loop filter tuned to the key's decay time at the fundamental and at
//     3 kHz, so low notes ring long and dark, high notes short and bright, and the top dies first;
//   • tuning: a Thiran allpass for the fraction of a sample, the octave stretch a tuner gives a
//     piano (bass flat, treble sharp) and slightly detuned unison strings that beat; the strings
//     of a key decay at two rates (the quick "prompt" sound and the long aftersound).
// The hammer is a felt pulse: its contact time shortens and its peak sharpens with velocity
// (soft = round and dark, hard = bright and percussive), struck at about an eighth of the string
// (the comb that takes out every eighth partial or so). Bass keys A0–A#1 have one wound string,
// up to C#3 two, the rest three. Dampers stop the strings on release (less in the bass, none on
// the top keys), with a felt and key noise. After the keys: the soundboard (weak bass
// fundamentals, body resonances), sympathetic resonance of the open strings while the sustain
// pedal is down, the undamped duplex strings' shimmer, the lid and the room.

enum Grand {
    static let maxVoices = 48
    static let params: [KitParam] = KitCommon.params("grand", voices: 32, maxVoices: maxVoices, bend: 2, glides: false) + [
        .knob("grand.tone", "TONE", 0, 100, 50, .percent),
        .knob("grand.hammer", "HAMMER", 0, 100, 50, .percent),
        .knob("grand.dynamics", "DYNAMICS", 0, 100, 70, .percent),
        .knob("grand.sustain", "SUSTAIN", 25, 200, 100, .percent),
        .knob("grand.unison", "STRING DETUNE", 0, 6, 1.2),
        .knob("grand.stretch", "STRETCH", 0, 100, 50, .percent),
        .knob("grand.noise", "MECHANICS", 0, 100, 30, .percent),
        .knob("grand.lid", "LID", 0, 100, 70, .percent),
        .knob("grand.width", "WIDTH", 0, 100, 60, .percent),
        .knob("grand.room", "ROOM", 0, 100, 25, .percent),
        .knob("grand.release", "RELEASE", 0.03, 1, 0.12, log: true)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "grand")
    static let tone = ix["grand.tone"], hammer = ix["grand.hammer"], dynamics = ix["grand.dynamics"], sustain = ix["grand.sustain"]
    static let unison = ix["grand.unison"], stretch = ix["grand.stretch"], noise = ix["grand.noise"], lid = ix["grand.lid"]
    static let width = ix["grand.width"], room = ix["grand.room"], release = ix["grand.release"]
}

// MARK: The piano's measurements

/// A concert grand's string and hammer data by MIDI key (A0 = 21 … C8 = 108), from the published
/// curves (stiffness, decay, hammer contact, strike point, tuning stretch). Keys outside the
/// keyboard use the nearest key's values.
enum GrandPiano {
    static let lowest = 21, highest = 108
    @inline(__always) static func key(_ n: Int) -> Float { Float(min(max(n, lowest), highest)) }

    /// Inharmonicity B: about 2e-4 at A0 (wound strings), lowest near E2 (1.2e-4), then doubling
    /// every 9.5 semitones up to about 1.7e-2 at C8.
    static func inharmonicity(_ n: Int) -> Float {
        let k = key(n)
        if k <= 40 { return 1.2e-4 * powf(2, (40 - k) / 26) }
        return 1.2e-4 * powf(2, (k - 40) / 9.5)
    }

    /// The tuner's octave stretch in cents: about −22 at A0, 0 from A3 to A4, about +28 at C8.
    static func stretchCents(_ n: Int) -> Float {
        let k = key(n)
        if k < 57 { let x = (57 - k) / 36; return -22 * x * x }
        if k > 69 { let x = (k - 69) / 39; return 28 * x * x }
        return 0
    }

    /// The aftersound's 60 dB decay at the fundamental (seconds): ~30 s at A0, ~10 s at C4,
    /// ~5 s at C6, under a second at C8.
    static func decay(_ n: Int) -> Float {
        let k = key(n)
        let t = 30 * powf(2, -(k - 21) / 24)
        return k <= 84 ? t : t * powf(2, -(k - 84) / 10)
    }

    /// Hammer contact time (seconds) at a medium blow: ~4 ms in the low bass, ~1.4 ms at C4,
    /// ~0.25 ms at the top.
    static func contact(_ n: Int) -> Float { max(0.00025, 0.004 * powf(2, -(key(n) - 21) / 26)) }

    /// Where the hammer strikes, as a fraction of the speaking length: ~1/8 in the bass and
    /// middle, nearer the end (~1/15) at the top.
    static func strikePoint(_ n: Int) -> Float { 0.125 - 0.058 * KitMath.clamp((key(n) - 60) / 48, 0, 1) }

    /// Strings per key: one wound string A0–A#1, two up to C#3, three above.
    static func strings(_ n: Int) -> Int { n < 34 ? 1 : (n < 50 ? 2 : 3) }

    /// Allpass sections for the stiffness: six for the long bass strings, four above (fitted
    /// over the first 15 partials, more sections bought nothing).
    static func sections(_ n: Int) -> Int { n < 36 ? 6 : 4 }
    static let maxSections = 6
}

// MARK: Loop filter design

enum GrandFilters {
    /// Phase delay (samples) of the first-order allpass (a + z⁻¹) / (1 + a z⁻¹) at `w` rad/sample.
    @inline(__always) static func allpassDelay(_ a: Float, _ w: Float) -> Float {
        1 - 2 * atan2f(a * sinf(w), 1 + a * cosf(w)) / w
    }
    /// Phase delay (samples) of the loop filter g(1 + a) / (1 + a z⁻¹) at `w`.
    @inline(__always) static func onePoleDelay(_ a: Float, _ w: Float) -> Float {
        -atan2f(a * sinf(w), 1 + a * cosf(w)) / w
    }
    /// The loop filter for a string `period` samples long that falls 60 dB in `t0` seconds at
    /// its fundamental and in `t1` at `f1` Hz: (g, a).
    static func loss(period: Float, t0: Float, f1: Float, t1: Float, sampleRate sr: Float) -> (Float, Float) {
        let pass = period / sr                      // seconds per trip round the loop
        let g0 = powf(10, -3 * pass / max(t0, 0.005))
        let g1 = powf(10, -3 * pass / max(min(t1, t0), 0.003))
        let r = g1 / g0
        let r2 = r * r
        let c = cosf(2 * Float.pi * min(f1, sr * 0.45) / sr)
        // (1 + a)² = r² (1 + 2ac + a²): the root inside (−1, 0].
        let qa = 1 - r2, qb = 2 * (1 - r2 * c)
        guard qa > 1e-7 else { return (g0, 0) }
        let disc = max(0, qb * qb - 4 * qa * qa)
        let a = max(-0.95, min(0, (-qb + sqrtf(disc)) / (2 * qa)))
        return (gain(period: period, t0: t0, a: a, sampleRate: sr), a)
    }
    /// The loop gain g for a loop filter of shape `a` that falls 60 dB in `t0` seconds at the
    /// fundamental itself (the lowpass already takes a little there).
    static func gain(period: Float, t0: Float, a: Float, sampleRate sr: Float) -> Float {
        let g0 = powf(10, -3 * period / sr / max(t0, 0.005))
        let w0 = 2 * Float.pi / max(period, 2)
        let at0 = (1 + a) / sqrtf(1 + 2 * a * cosf(w0) + a * a)
        return g0 / at0
    }
}

// MARK: The stiffness table (per sample rate)

/// The dispersion allpass coefficient for every key (A0…C8) at nine STRETCH amounts (×0, ×0.25 …
/// ×2 of the piano's own inharmonicity), fitted so the first 15 partials below 6 kHz (the low ones weighted most) land on
/// k f0 √(1 + B k²). Worked out once per sample rate off the audio thread and shared.
final class GrandStringTable: @unchecked Sendable {
    static let steps = 9
    static let keys = GrandPiano.highest - GrandPiano.lowest + 1
    let sampleRate: Float
    private let coef: UnsafeMutablePointer<Float>

    private init(sampleRate: Float) {
        self.sampleRate = sampleRate
        coef = .allocate(capacity: Self.keys * Self.steps)
        for i in 0..<Self.keys {
            let n = GrandPiano.lowest + i
            for s in 0..<Self.steps {
                let mult = Float(s) / Float(Self.steps - 1) * 2
                coef[i * Self.steps + s] = Self.fit(note: n, b: GrandPiano.inharmonicity(n) * mult, sampleRate: sampleRate)
            }
        }
    }
    deinit { coef.deallocate() }

    /// The coefficient for key `n` at STRETCH multiplier `mult` (0…2), interpolated. Audio-thread safe.
    @inline(__always) func coefficient(note n: Int, stretch mult: Float) -> Float {
        let i = min(max(n, GrandPiano.lowest), GrandPiano.highest) - GrandPiano.lowest
        let x = KitMath.clamp(mult, 0, 2) / 2 * Float(Self.steps - 1)
        let s0 = min(Int(x), Self.steps - 2)
        let f = x - Float(s0)
        return coef[i * Self.steps + s0] * (1 - f) + coef[i * Self.steps + s0 + 1] * f
    }

    /// Least squares over the partials' loop phase, a coarse scan then a golden-section search.
    static func fit(note n: Int, b: Float, sampleRate sr: Float) -> Float {
        guard b > 1e-7 else { return 0 }
        let m = Float(GrandPiano.sections(n))
        let f0 = KitMath.midiHz(Float(n))
        let w0 = 2 * Float.pi * f0 / sr
        let period = sr / f0
        let top = min(sr * 0.45, 6000)
        var count = 0
        while count < 14 {
            let k = Float(count + 2)
            if k * f0 * sqrtf(1 + b * k * k) / sqrtf(1 + b) > top { break }
            count += 1
        }
        guard count > 0 else { return 0 }
        // The loop filter's own phase (a lowpass also pulls the upper partials sharp) at the
        // default TONE and SUSTAIN, so the stiffness makes up only the rest.
        let f1 = GrandVoice.lossFrequency(f0, sr)
        let t0 = GrandPiano.decay(n)
        let (_, la) = GrandFilters.loss(period: period, t0: t0, f1: f1, t1: GrandVoice.topDecay(t0, f1, tone: 0.5), sampleRate: sr)
        func cost(_ a: Float) -> Float {
            let rest = period - m * GrandFilters.allpassDelay(a, w0) - GrandFilters.onePoleDelay(la, w0)
            if rest < 2.5 { return .infinity }
            var e: Float = 0
            for j in 0..<count {
                let k = Float(j + 2)
                let wk = w0 * k * sqrtf(1 + b * k * k) / sqrtf(1 + b)
                guard wk < Float.pi * 0.95 else { break }
                let lag = wk * (rest + GrandFilters.onePoleDelay(la, wk)) + m * (wk - 2 * atan2f(a * sinf(wk), 1 + a * cosf(wk)))
                let err = (lag - 2 * Float.pi * k) / (2 * Float.pi * k)
                e += err * err / (k * k)
            }
            return e
        }
        var best: Float = 0, bestCost = cost(0)
        for i in 1...48 {
            let a = -Float(i) / 49 * 0.97
            let c = cost(a)
            if c < bestCost { bestCost = c; best = a }
        }
        var lo = max(-0.97, best - 0.03), hi = min(0, best + 0.03)
        let ratio: Float = 0.618034
        for _ in 0..<30 {
            let a1 = hi - (hi - lo) * ratio, a2 = lo + (hi - lo) * ratio
            if cost(a1) < cost(a2) { hi = a2 } else { lo = a1 }
        }
        let a = (lo + hi) / 2
        return cost(a) <= bestCost ? a : best
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [GrandStringTable] = []
    /// The table for a sample rate (made once, kept for the app's life). Never on the audio thread.
    static func shared(sampleRate: Float) -> GrandStringTable {
        lock.lock(); defer { lock.unlock() }
        if let t = cache.first(where: { $0.sampleRate == sampleRate }) { return t }
        let t = GrandStringTable(sampleRate: sampleRate)
        cache.append(t)
        return t
    }
}

// MARK: One key

/// The memory one key's strings use, handed out by `GrandSynth` (sized for the sample rate).
struct GrandStrings {
    var lines: UnsafeMutablePointer<Float>? = nil     // three loops, `capacity` each
    var state: UnsafeMutablePointer<SIMD4<Float>>? = nil   // allpass states (maxSections + 1)
    var capacity = 0
}

struct GrandVoice: KitVoice {
    var mem = GrandStrings()
    var table: GrandStringTable? = nil
    // The loops: three strings in SIMD lanes 0…2 (lane 3 unused).
    var delay = (0, 0, 0)
    var w = 0
    var thiranC = SIMD4<Float>.zero, thiranX = SIMD4<Float>.zero, thiranY = SIMD4<Float>.zero
    var disp: Float = 0
    var sections = 4
    var lossB = SIMD4<Float>.zero, lossA = SIMD4<Float>.zero, lossY = SIMD4<Float>.zero
    var exAmp = SIMD4<Float>.zero
    var period: Float = 100
    // The hammer.
    var exFrames = 0, exPos = 0
    var contactFrames: Float = 50, strikeFrames: Float = 10, sharpness: Float = 1
    var noise = KitNoise()
    var thump = KitSVF(), damperNoise = KitSVF()
    var relFrames = 0, relPos = 0
    var note = 60
    var vel: Float = 1
    var gain: Float = 1
    var on = false
    var damped = false
    var t: Float = 0
    var level: Float = 0
    var pan: (Float, Float) = (0.7, 0.7)
    var f0: Float = 261

    init() {}
    var active: Bool { on }

    /// Where the loop filter's top decay is set: 3 kHz, or 2.5 × the fundamental for the top keys.
    @inline(__always) static func lossFrequency(_ f0: Float, _ sr: Float) -> Float { min(max(3000, f0 * 2.5), sr * 0.4) }
    /// The 60 dB decay at `f1` for a string ringing `t0` at its fundamental: the top dies faster
    /// (TONE 0 about 2.5 × faster, TONE 1 about 2.5 × slower than the middle).
    @inline(__always) static func topDecay(_ t0: Float, _ f1: Float, tone: Float) -> Float {
        let ratio = min(f1 / 3000, 1.4)
        return 1 / (1 / t0 + 1.8 * 2.5 * powf(0.16, tone) * ratio * ratio)
    }

    /// The level each key comes out at for the same blow (evens the keyboard out).
    /// Measured on the dry model at velocity 100 (equal level over the first half second, the
    /// bass 2 dB up as on a real instrument, the top up to 7 dB down for its peaks); dB as a curve over x = (key − C4) / 48.
    @inline(__always) static func keyGain(_ n: Int) -> Float {
        let x = (GrandPiano.key(n) - 60) / 48
        var db: Float = -2.98 * x - 1.419
        db = db * x + 17.60
        db = db * x + 3.742
        db = db * x + 0.3
        // The top's attacks are spiky: up to 7 dB less there keeps their peaks with the rest.
        if x > 0 { db -= 7 * x * x }
        return KitMath.dbGain(db)
    }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        guard let lines = mem.lines, let st = mem.state, let table else { on = false; return }
        let sr = c.sampleRate
        let restrike = on && n == note
        note = n
        let dyn = v.f(Grand.dynamics) / 100
        // Timbre follows the blow; DYNAMICS sets how much the level does (6 … 36 dB of range).
        let hit = (1 - dyn) * 0.72 + dyn * velocity
        // Loudness eases off towards the top (mf to ff about 12 dB, as on the instrument).
        let rangeDB = 6 + 30 * dyn
        vel = powf(10, -powf(1 - velocity, 1.4) * rangeDB / 20)
        let mult = v.f(Grand.stretch) / 50
        f0 = KitMath.midiHz(Float(n) + c.bend + GrandPiano.stretchCents(n) * mult / 100)
        disp = table.coefficient(note: n, stretch: mult)
        sections = GrandPiano.sections(n)
        // The strings: count, detune (cents), level into each, and how long each rings.
        let strings = GrandPiano.strings(n)
        let d = v.f(Grand.unison)
        let sustainMul = v.f(Grand.sustain) / 100
        let t0 = GrandPiano.decay(n) * sustainMul
        let tone = v.f(Grand.tone) / 100
        var cents = SIMD4<Float>.zero, amp = SIMD4<Float>.zero, life = SIMD4<Float>(repeating: 1)
        switch strings {
        case 1:   // one wound string, its two planes of motion
            cents = SIMD4(0, d * 0.12, 0, 0); amp = SIMD4(0.8, 0.2, 0, 0); life = SIMD4(1, 1.6, 1, 1)
        case 2:
            cents = SIMD4(-d * 0.5, d * 0.5, 0, 0); amp = SIMD4(0.55, 0.45, 0, 0); life = SIMD4(0.25, 1, 1, 1)
        default:
            cents = SIMD4(0, d, -d * 0.7, 0); amp = SIMD4(0.5, 0.28, 0.22, 0); life = SIMD4(0.2, 1, 0.8, 1)
        }
        exAmp = amp
        let f1 = Self.lossFrequency(f0, sr)
        if !restrike {
            lines.update(repeating: 0, count: mem.capacity * 3)
            st.update(repeating: .zero, count: GrandPiano.maxSections + 1)
            thiranX = .zero; thiranY = .zero; lossY = .zero
            w = 0
        }
        var lanes = (0, 0, 0)
        // One loop-filter shape for every string of the key (the aftersound's), each string's own
        // loss at the fundamental: the partials of all three line up.
        let (_, a) = GrandFilters.loss(period: sr / f0, t0: t0, f1: f1, t1: Self.topDecay(t0, f1, tone: tone), sampleRate: sr)
        for lane in 0..<3 {
            let f = f0 * powf(2, cents[lane] / 1200)
            let p = sr / f
            let wl = 2 * Float.pi * f / sr
            let g = GrandFilters.gain(period: p, t0: t0 * life[lane], a: a, sampleRate: sr)
            lossB[lane] = g * (1 + a)
            lossA[lane] = a
            // Whole samples in the line, the rest (about 0.5…1.5 samples, refined twice for its
            // exact delay at this pitch) in the Thiran allpass.
            let rest = p - Float(sections) * GrandFilters.allpassDelay(disp, wl) - GrandFilters.onePoleDelay(a, wl)
            var whole = Int(rest - 0.5)
            whole = max(1, min(whole, mem.capacity - 2))
            var frac = rest - Float(whole)
            for _ in 0..<2 {
                let cf = (1 - frac) / (1 + frac)
                frac += (rest - Float(whole)) - GrandFilters.allpassDelay(cf, wl)
                frac = KitMath.clamp(frac, 0.3, 2.5)
            }
            thiranC[lane] = (1 - frac) / (1 + frac)
            if lane == 0 { lanes.0 = whole } else if lane == 1 { lanes.1 = whole } else { lanes.2 = whole }
        }
        delay = lanes
        period = sr / f0
        // The hammer: contact time (shorter for harder blows, harder felt, brighter TONE) and
        // how peaked the force is (felt compresses non-linearly: loud blows peak sharply).
        let felt = v.f(Grand.hammer) / 100
        let contact = GrandPiano.contact(n) * (1.7 - 1.1 * hit) * powf(1.7, (0.5 - felt) * 2) * powf(1.2, (0.5 - tone) * 2)
        contactFrames = max(2, contact * sr)
        sharpness = 1 + 4 * hit * hit * (0.4 + 1.2 * felt)
        strikeFrames = GrandPiano.strikePoint(n) * period
        exFrames = Int(contactFrames + strikeFrames) + 1
        exPos = 0
        gain = Self.keyGain(n) * vel / max(1, sqrtf(contactFrames) * 0.35)
        on = true
        damped = false
        relFrames = 0
        t = 0
        level = 1
        thump.set(cutoff: 90 + Float(n) * 3, resonance: 0.35, sampleRate: sr)
        damperNoise.set(cutoff: 250 + Float(n) * 3, resonance: 0.1, sampleRate: sr)
        let p = (Float(n) - 64) / 44 * v.f(Grand.width) / 100
        pan = KitMath.pan(p)
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        // No dampers on the top keys (they ring until they die).
        guard note < 89, !damped, on else { return }
        damped = true
        let sr = c.sampleRate
        // Dampers stop the treble at once and the long bass strings more slowly.
        let bass = KitMath.clamp((60 - Float(note)) / 39, 0, 1)
        let td = v.f(Grand.release) * (1 + 2.5 * bass)
        let f1 = Self.lossFrequency(f0, sr)
        let (g, a) = GrandFilters.loss(period: period, t0: td, f1: f1, t1: td * 0.35, sampleRate: sr)
        lossB = SIMD4(repeating: g * (1 + a))
        lossA = SIMD4(repeating: a)
        relFrames = Int(0.07 * sr)
        relPos = 0
    }

    mutating func kill() { on = false }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        guard let lines = mem.lines, let st = mem.state, let out = c.scratchA else { on = false; return }
        let n = to - from
        let cap = mem.capacity
        let b0 = lines, b1 = lines + cap, b2 = lines + 2 * cap
        let d0 = delay.0, d1 = delay.1, d2 = delay.2
        var wi = w
        var tx = thiranX, ty = thiranY, ly = lossY
        let tc = thiranC, lb = lossB, la = lossA
        let a = SIMD4<Float>(repeating: disp)
        let m = sections
        let exGain = exAmp * gain
        // The hammer's force for this block (zero once it has left the string).
        let exNow = min(n, max(0, exFrames - exPos))
        if exNow > 0 {
            let inv = 1 / contactFrames
            for i in 0..<exNow {
                let s = Float(exPos + i)
                // Force now minus the wave reflected back from the near end of the string.
                var e = Self.pulse(s * inv, sharpness) - Self.pulse((s - strikeFrames) * inv, sharpness)
                e *= 1 + 0.08 * noise.fast()
                out[i] = e
            }
            exPos += exNow
        }
        // The stiffness cascade's states in registers (4 or 6 sections; z_k is both section
        // k−1's last output and section k's last input).
        var z0 = st[0], z1 = st[1], z2 = st[2], z3 = st[3], z4 = st[4], z5 = st[5], z6 = st[6]
        for i in 0..<n {
            let r0 = wi - d0, r1 = wi - d1, r2 = wi - d2
            let xin = SIMD4<Float>(b0[r0 < 0 ? r0 + cap : r0], b1[r1 < 0 ? r1 + cap : r1], b2[r2 < 0 ? r2 + cap : r2], 0)
            // Fraction of a sample (Thiran), then the stiffness.
            let yt = tc * (xin - ty) + tx
            tx = xin; ty = yt
            var y = yt
            var o = a * (y - z1) + z0; z0 = y; y = o
            o = a * (y - z2) + z1; z1 = y; y = o
            o = a * (y - z3) + z2; z2 = y; y = o
            o = a * (y - z4) + z3; z3 = y; y = o
            if m > 4 {
                o = a * (y - z5) + z4; z4 = y; y = o
                o = a * (y - z6) + z5; z5 = y; y = o
                z6 = y
            } else { z4 = y }
            // Losses, then the hammer's push.
            ly = lb * y - la * ly
            var vNew = ly
            if i < exNow { vNew += exGain * out[i] }
            b0[wi] = vNew[0]; b1[wi] = vNew[1]; b2[wi] = vNew[2]
            wi += 1
            if wi == cap { wi = 0 }
            out[i] = vNew[0] + vNew[1] + vNew[2]
        }
        st[0] = z0; st[1] = z1; st[2] = z2; st[3] = z3; st[4] = z4; st[5] = z5; st[6] = z6
        w = wi
        thiranX = tx; thiranY = ty; lossY = ly
        if !(ly[0] + ly[1] + ly[2]).isFinite { kill(); return }
        // Mechanics: the key and hammer knock at the start, the dampers' felt on release.
        let sr = c.sampleRate
        let mech = v.f(Grand.noise) / 100
        let dt = 1 / sr
        if mech > 0 && t < 0.035 {
            let frames = min(n, Int((0.035 - t) * sr) + 1)
            let g = mech * vel * Self.keyGain(note) * 0.2
            for i in 0..<frames {
                let tt = t + Float(i) * dt
                out[i] += thump.processFast(noise.fast(), .bandpass) * g * (1 - tt / 0.035) * (1 - tt / 0.035)
            }
            thump.settle()
        }
        if relFrames > 0 && relPos < relFrames {
            let frames = min(n, relFrames - relPos)
            let g = (0.15 + mech) * Self.keyGain(note) * 0.03 * (0.3 + 0.7 * vel)
            let len = Float(relFrames)
            for i in 0..<frames {
                let e = 1 - Float(relPos + i) / len
                out[i] += damperNoise.processFast(noise.fast(), .lowpass) * g * e * e
            }
            relPos += frames
            damperNoise.settle()
        }
        var peak: Float = 0
        let gl = pan.0, gr = pan.1
        for i in 0..<n {
            let o = out[i]
            peak = max(peak, abs(o))
            l[from + i] += o * gl
            r[from + i] += o * gr
        }
        t += Float(n) * dt
        level = max(peak, level * 0.9)
        if t > 0.1 && level < 2e-5 { on = false }
    }

    /// The hammer's force over its contact (x = 0…1 of the contact time): a sine arch raised to
    /// `p` (felt that hardens as it squeezes).
    @inline(__always) static func pulse(_ x: Float, _ p: Float) -> Float {
        guard x > 0, x < 1 else { return 0 }
        let s = sinf(Float.pi * x)
        return expf(p * logf(max(s, 1e-6)))
    }
}

// MARK: The instrument

final class GrandSynth: KitPolySynth<GrandVoice> {
    private let roomFX = KitRoom()
    private let board = GrandSoundboard()
    private var memory: UnsafeMutablePointer<Float>? = nil
    private var states: UnsafeMutablePointer<SIMD4<Float>>? = nil

    init() { super.init(maxVoices: Grand.maxVoices, common: Grand.common) }
    deinit { memory?.deallocate(); states?.deallocate() }

    override func prepareShared(sampleRate: Double, maximumFrames: Int) {
        roomFX.prepare(sampleRate: sampleRate)
        board.prepare(sampleRate: Float(sampleRate))
        let table = GrandStringTable.shared(sampleRate: Float(sampleRate))
        // Every key's loops, long enough for A0 a little flat (power of two not needed).
        let cap = Int(sampleRate / 25) + 16
        memory?.deallocate(); states?.deallocate()
        let mem = UnsafeMutablePointer<Float>.allocate(capacity: cap * 3 * Grand.maxVoices)
        mem.initialize(repeating: 0, count: cap * 3 * Grand.maxVoices)
        let stateCount = GrandPiano.maxSections + 1
        let st = UnsafeMutablePointer<SIMD4<Float>>.allocate(capacity: stateCount * Grand.maxVoices)
        st.initialize(repeating: .zero, count: stateCount * Grand.maxVoices)
        memory = mem; states = st
        for i in voices.indices {
            voices[i].mem = GrandStrings(lines: mem + i * cap * 3, state: st + i * stateCount, capacity: cap)
            voices[i].table = table
        }
    }

    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        board.process(l, r, from: from, to: to, pedal: alloc.sustainPedal, lid: v.f(Grand.lid) / 100)
        roomFX.process(l, r, from: from, to: to, amount: v.f(Grand.room) / 100 * 0.5, size: 0.6)
        for i in from..<to {
            l[i] = GrandSoundboard.soften(l[i])
            r[i] = GrandSoundboard.soften(r[i])
        }
    }
}

// MARK: Soundboard, open strings, lid

/// After the keys: the soundboard (it radiates the lowest fundamentals weakly and colours the
/// tone with its body resonances), the open strings ringing in sympathy while the sustain pedal
/// is down, the undamped duplex lengths' shimmer, then the lid (closed = darker and quieter).
final class GrandSoundboard {
    private var lowL = KitSVF(), lowR = KitSVF()
    private var body = (KitSVF(), KitSVF(), KitSVF(), KitSVF(), KitSVF())
    private var lidL: Float = 0, lidR: Float = 0, lidA: Float = 0.2
    private var duplexHP = KitSVF()
    // Sixteen loops in four SIMD groups: 0…2 the open strings C2…B2 (their harmonics cover every
    // key), 3 the duplex lengths (high, short). Group g, lane k is loop 4g + k.
    private var buf: UnsafeMutablePointer<Float>? = nil
    private var cap = 0
    private var w = 0
    private var len = (SIMD4<Int32>.zero, SIMD4<Int32>.zero, SIMD4<Int32>.zero, SIMD4<Int32>.zero)
    private var fb = (SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero)
    private var damp = (SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero)
    private var dampA: Float = 0.3, duplexA: Float = 0.6
    private var pedal: Float = 0
    /// Frames since the input was last above −140 dB, and since the pedal was last down.
    private var quiet = Int.max / 2
    private var pedalUp = Int.max / 2
    private var rate: Float = 48_000

    deinit { buf?.deallocate() }

    func prepare(sampleRate sr: Float) {
        rate = sr
        lowL.set(cutoff: 80, resonance: 0.1, sampleRate: sr); lowR = lowL
        // Body resonances (Hz, resonance) of a large soundboard and its rim.
        func mode(_ f: Float, _ q: Float) -> KitSVF { var s = KitSVF(); s.set(cutoff: f, resonance: q, sampleRate: sr); return s }
        body = (mode(112, 0.55), mode(210, 0.6), mode(400, 0.55), mode(740, 0.5), mode(2700, 0.35))
        lidA = 1 - expf(-2 * Float.pi * 1400 / sr)
        duplexHP.set(cutoff: 1800, resonance: 0.1, sampleRate: sr)
        cap = Int(sr / 60) + 4
        buf?.deallocate()
        buf = .allocate(capacity: cap * 16)
        buf!.initialize(repeating: 0, count: cap * 16)
        w = 0
        func group(_ g: Int) -> (SIMD4<Int32>, SIMD4<Float>) {
            var l = SIMD4<Int32>.zero, f = SIMD4<Float>.zero
            for k in 0..<4 {
                let loop = g * 4 + k
                let hz: Float = loop < 12 ? KitMath.midiHz(Float(36 + loop)) : KitMath.midiHz(Float(97 + (loop - 12) * 3))
                let n = max(2, min(cap - 1, Int((sr / hz).rounded())))
                l[k] = Int32(n)
                // Open strings ring ~3 s, duplex lengths ~0.5 s.
                let t60: Float = loop < 12 ? 3.0 : 0.5
                f[k] = powf(10, -3 * Float(n) / (sr * t60))
            }
            return (l, f)
        }
        let g0 = group(0), g1 = group(1), g2 = group(2), g3 = group(3)
        len = (g0.0, g1.0, g2.0, g3.0)
        fb = (g0.1, g1.1, g2.1, g3.1)
        damp = (.zero, .zero, .zero, .zero)
        dampA = 1 - expf(-2 * Float.pi * 4500 / sr)
        duplexA = 1 - expf(-2 * Float.pi * 9000 / sr)
        pedal = 0
        quiet = Int.max / 2
        pedalUp = Int.max / 2
    }

    /// One group of four loops for one frame: reads, damps, writes `input` back in; returns the
    /// four outputs.
    @inline(__always) private static func loops(_ base: UnsafeMutablePointer<Float>, _ cap: Int, _ wi: Int, _ len: SIMD4<Int32>,
                                                _ fb: SIMD4<Float>, _ damp: inout SIMD4<Float>, _ a: Float, _ input: Float) -> SIMD4<Float> {
        var r0 = wi - Int(len[0]); if r0 < 0 { r0 += cap }
        var r1 = wi - Int(len[1]); if r1 < 0 { r1 += cap }
        var r2 = wi - Int(len[2]); if r2 < 0 { r2 += cap }
        var r3 = wi - Int(len[3]); if r3 < 0 { r3 += cap }
        let y = SIMD4<Float>(base[r0], base[cap + r1], base[2 * cap + r2], base[3 * cap + r3])
        damp += a * (y - damp)
        let back = damp * fb + input
        base[wi] = back[0]; base[cap + wi] = back[1]; base[2 * cap + wi] = back[2]; base[3 * cap + wi] = back[3]
        return y
    }

    /// Hammer peaks: untouched below 0.7, eased into 1.0 above (a full-force chord's first
    /// milliseconds, where the hammers all land together).
    @inline(__always) static func soften(_ x: Float) -> Float {
        let m = abs(x)
        guard m > 0.7 else { return x }
        let y = 0.7 + 0.3 * Shaper.tanhFast((m - 0.7) / 0.3)
        return x < 0 ? -y : y
    }

    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, pedal down: Bool, lid: Float) {
        guard let buf else { return }
        let n = to - from
        var loud = false
        for i in from..<to where abs(l[i]) + abs(r[i]) > 1e-7 { loud = true; break }
        if loud { quiet = 0 } else { quiet += n }
        if down { pedalUp = 0 } else { pedalUp += n }
        // The loops run while sound arrives or still rings; the open strings only while the
        // pedal is down and for their ring after it lifts.
        let ringing = quiet < Int(rate * 3.5)
        let open = ringing && pedalUp < Int(rate * 3.5)
        let pedalTarget: Float = down ? 1 : 0
        let pedalCoef = 1 / (0.03 * rate)                  // 30 ms glide in and out
        // Default LID (70 %) is flat; closed is dark and quieter, fully open lifts the top.
        let tilt = 0.15 + lid * 1.25
        let lidGain = 0.7 + 0.3 * lid
        var lp1 = lidL, lp2 = lidR
        let la = lidA, cap = self.cap, dampA = self.dampA, duplexA = self.duplexA
        var wi = w
        var lowL = self.lowL, lowR = self.lowR, body = self.body, duplexHP = self.duplexHP
        var pedal = self.pedal
        var d0 = damp.0, d1 = damp.1, d2 = damp.2, d3 = damp.3
        let len = self.len, fb = self.fb
        let b0 = buf, b1 = buf + 4 * cap, b2 = buf + 8 * cap, b3 = buf + 12 * cap
        for i in from..<to {
            // The soundboard radiates the lowest fundamentals weakly (−12 dB/oct below ~80 Hz)
            // and adds its body resonances (one board: from the mono sum, into both sides).
            var xl = lowL.processFast(l[i], .highpass)
            var xr = lowR.processFast(r[i], .highpass)
            let mono = (xl + xr) * 0.5
            var b = body.0.processFast(mono, .bandpass) * 0.22
            b += body.1.processFast(mono, .bandpass) * 0.18
            b += body.2.processFast(mono, .bandpass) * 0.14
            b += body.3.processFast(mono, .bandpass) * 0.1
            b += body.4.processFast(mono, .bandpass) * 0.08
            xl += b; xr += b
            if ringing {
                // Duplex lengths: always free, a faint high shimmer.
                let hi = duplexHP.processFast(mono, .highpass) * 0.03
                let dx = Self.loops(b3, cap, wi, len.3, fb.3, &d3, duplexA, hi)
                xl += (dx[0] + dx[2]) * 0.6; xr += (dx[1] + dx[3]) * 0.6
                if open {
                    // Open strings (pedal down): each loop rings at its string's harmonics.
                    pedal += (pedalTarget - pedal) * pedalCoef
                    let input = mono * pedal * 0.008
                    let o0 = Self.loops(b0, cap, wi, len.0, fb.0, &d0, dampA, input)
                    let o1 = Self.loops(b1, cap, wi, len.1, fb.1, &d1, dampA, input)
                    let o2 = Self.loops(b2, cap, wi, len.2, fb.2, &d2, dampA, input)
                    let s = o0 + o1 + o2
                    xl += s[0] + s[2]; xr += s[1] + s[3]
                }
                wi += 1; if wi == cap { wi = 0 }
            }
            // The lid: open passes the top, closed takes it down.
            lp1 += la * (xl - lp1); lp2 += la * (xr - lp2)
            l[i] = (lp1 + tilt * (xl - lp1)) * lidGain
            r[i] = (lp2 + tilt * (xr - lp2)) * lidGain
        }
        if !open { pedal = pedalTarget }
        if !open && pedalUp >= Int(rate * 3.5) && pedalUp - n < Int(rate * 3.5) {
            // The open strings have rung out: start them clean next time.
            buf.update(repeating: 0, count: cap * 12)
            d0 = .zero; d1 = .zero; d2 = .zero
        }
        self.pedal = pedal
        damp = (d0, d1, d2, d3)
        w = wi
        lidL = lp1; lidR = lp2
        lowL.settle(); lowR.settle(); duplexHP.settle()
        body.0.settle(); body.1.settle(); body.2.settle(); body.3.settle(); body.4.settle()
        self.lowL = lowL; self.lowR = lowR; self.body = body; self.duplexHP = duplexHP
    }
}
