// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SUBLINE, GRAND, CHAMBER and HORNLINE: modelled instruments (DSP)
//
// No recordings: each is a physical or spectral model of its instrument.
//   SUBLINE   bass: a plucked string (delay loop with a tuned loss filter), excited by a
//             finger, pick, slap or palm-muted pluck at a pluck position, read through a pickup,
//             into a small amp.
//   GRAND     piano: hammer-struck strings as 24 damped partials (stiff-string inharmonicity,
//             the felt's spectrum from its contact time, the strike point's missing partials,
//             unison strings either side of the note for beating and the two-stage decay,
//             partials falling faster the higher they are), dampers, the key's knock and the
//             felt's click, a soundboard (three body resonances) and a room.
//   CHAMBER   bowed string section: players with their own tuning, drift and vibrato, bow
//             noise, a body (formant resonances per section), articulations with keyswitches.
//   HORNLINE  brass and sax: lip / reed tone whose brightness follows the breath, attack
//             scoop, growl, articulations (stab, fall, doit, swell, sforzando) and a mute.

// MARK: SUBLINE

enum Subline {
    static let styles = ["FINGER", "PICK", "SLAP", "MUTED", "UPRIGHT"]
    static let params: [KitParam] = KitCommon.params("subline", voices: 6, maxVoices: 12, bend: 2) + [
        .steps("subline.style", "STYLE", styles, 0),
        .knob("subline.tone", "TONE", 0, 100, 55, .percent),
        .knob("subline.pickup", "PICKUP", 0, 100, 40, .percent),
        .knob("subline.position", "PLUCK POSITION", 5, 50, 18, .percent),
        .knob("subline.sustain", "SUSTAIN", 10, 400, 100, .percent),
        .knob("subline.noise", "FINGER NOISE", 0, 100, 25, .percent),
        .knob("subline.amp", "AMP", 0, 100, 25, .percent),
        .knob("subline.velocity", "VELOCITY", 0, 100, 70, .percent),
        .knob("subline.release", "RELEASE", 0.01, 1, 0.08, log: true)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "subline")
    static let style = ix["subline.style"], tone = ix["subline.tone"], pickup = ix["subline.pickup"], position = ix["subline.position"]
    static let sustain = ix["subline.sustain"], noise = ix["subline.noise"], amp = ix["subline.amp"], velocity = ix["subline.velocity"]
    static let release = ix["subline.release"]
}

struct SublineVoice: KitVoice {
    var loop = KitDelay(capacity: 4096)
    var excite = KitDelay(capacity: 4096)
    var prev: Float = 0
    var t: Float = 0
    var exciteLeft = 0
    var noise = KitNoise()
    var exLP = DAWOnePole()
    var toneLP = KitSVF()
    var body1 = KitSVF(), body2 = KitSVF()
    var glide = KitGlide()
    var vel: Float = 1
    var released = false
    var fade: Float = 1
    var level: Float = 0
    var on = false
    var style = 0

    init() {}
    var active: Bool { on }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: legato)
        if legato && on { released = false; fade = 1; return }     // slide: the string keeps ringing
        style = v.int(Subline.style)
        vel = kitVelocity(velocity, v.f(Subline.velocity) / 100)
        on = true
        released = false
        fade = 1
        t = 0
        prev = 0
        level = 0
        loop.reset(); excite.reset()
        let sr = c.sampleRate
        let period = sr / KitMath.midiHz(Float(n))
        exciteLeft = Int(period * (style == 2 ? 0.5 : 1))
        // The pluck's brightness: pick and slap bright, finger soft, muted dull.
        let hz: Float = KitMath.pick(style, 1800, 5000, 7000, 900, 1200) * (0.5 + velocity)
        exLP.setLowpass(frequency: Double(hz), sampleRate: Double(sr))
        exLP.reset()
        body1.set(cutoff: 95, resonance: 0.6, sampleRate: sr)
        body2.set(cutoff: 240, resonance: 0.5, sampleRate: sr)
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) { released = true }
    mutating func kill() { on = false }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        let toneV = v.f(Subline.tone) / 100
        let pickPos = v.f(Subline.position) / 100
        let pickup = 0.05 + v.f(Subline.pickup) / 100 * 0.4
        let sustainMul = v.f(Subline.sustain) / 100
        let noiseAmt = v.f(Subline.noise) / 100
        let amp = v.f(Subline.amp) / 100
        // Loss filter taps (s1 = its delay in samples): brighter strings lose less top.
        let s1: Float = style == 3 ? 0.5 : 0.5 - toneV * 0.35
        let s0 = 1 - s1
        toneLP.set(cutoff: 600 + toneV * toneV * 6000, resonance: 0.1, sampleRate: sr)
        let relCoef = expf(-1 / max(v.f(Subline.release) * sr, 1))
        for i in from..<to {
            let note = glide.next() + c.bend
            let f = KitMath.midiHz(note)
            let period = sr / f
            // T60 per note: low strings ring longer; muted and released strings stop fast.
            var t60 = (style == 3 ? 0.25 : (style == 4 ? 2.2 : 3.5)) * sustainMul * min(2, 110 / max(f, 30))
            if released { t60 = 0.07 }
            let g = powf(10, -3 * period / (t60 * sr))
            // Excitation for one period: shaped noise (finger / pick) or a hard edge (slap), with
            // the pluck position's comb.
            var e: Float = 0
            if exciteLeft > 0 {
                var x: Float
                switch style {
                case 2: x = exciteLeft > Int(period * 0.45) ? 1.5 : noise.white() * 0.3
                case 1: x = noise.white() * 0.8 + (exciteLeft > Int(period * 0.9) ? 0.6 : 0)
                default: x = noise.white() * 0.6
                }
                x = exLP.process(x)
                excite.push(x)
                e = (x - excite.read(max(1, pickPos * period))) * vel
                exciteLeft -= 1
            }
            let y = loop.read(max(2, period - s1))
            let filtered = g * (s0 * y + s1 * prev)
            prev = y
            loop.push(filtered + e)
            // Pickup: the string read at a point (a comb on what comes out).
            var out = y - loop.read(max(2, pickup * period)) * 0.6
            out = toneLP.process(out, .lowpass)
            if style == 4 { out = out * 0.6 + body1.process(out, .bandpass) * 1.2 + body2.process(out, .bandpass) * 0.6 }
            if style == 2 && t < 0.01 { out += noise.white() * 0.25 * vel * (1 - t / 0.01) }
            if noiseAmt > 0 && t < 0.03 { out += noise.white() * noiseAmt * 0.06 * (1 - t / 0.03) }
            if amp > 0 { out = Shaper.tanhFast(out * (1 + amp * 5)) / (1 + amp * 1.5) }
            if released { fade *= relCoef }
            let y2 = out * fade * 0.6
            level = max(abs(y2), level * 0.9995)
            l[i] += y2
            r[i] += y2
            t += 1 / sr
        }
        if (released && fade < 1e-4) || (t > 0.2 && level < 1e-5) { on = false }
    }
}

final class SublineSynth: KitPolySynth<SublineVoice> {
    init() { super.init(maxVoices: 12, common: Subline.common) }
}

// MARK: GRAND

enum Grand {
    /// Partials per string: six banks of four (2026-11-13: was 16; the bass and middle need the
    /// upper partials to sound struck rather than plucked).
    static let partials = 24
    static let params: [KitParam] = KitCommon.params("grand", voices: 32, maxVoices: 48, bend: 2, glides: false) + [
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

    // The string model (pure, so the checks can read it).

    /// Stiffness B of the string for MIDI note `n` (f_k = k f0 √(1 + B k²)): wound bass strings
    /// and the short treble strings are the stiff ones; STRETCH 50 % is a concert grand.
    static func stiffness(note n: Float, stretch: Float) -> Float {
        (1.0e-4 * powf(2, (n - 60) / 14) + 1.5e-4 * powf(2, -(n - 21) / 10)) * stretch / 50
    }

    /// The aftersound's 60 dB fall for the fundamental, in seconds (long in the bass, short at the top).
    static func sustainSeconds(note n: Float, sustain: Float) -> Float {
        36 * powf(2, -(n - 21) / 26) * sustain / 100
    }

    /// A partial at `hz` (the `k`th) falls faster than the fundamental: air and the string's own
    /// losses grow with frequency.
    static func partialSeconds(_ t60: Float, hz: Float, k: Float) -> Float {
        t60 / (1 + 4.5e-7 * hz * hz + 0.02 * (k - 1))
    }

    /// How long the felt touches the string (seconds): longer when soft and in the bass. TONE
    /// shortens it (brighter), HAMMER (felt hardness) steepens how fast the top falls away.
    static func contactSeconds(note n: Float, velocity: Float, tone: Float) -> Float {
        let soft = powf(max(0, 1 - velocity), 1.3)
        return (0.00045 + 0.0016 * soft) * powf(2, -(n - 60) / 30) * powf(2, -(tone - 50) / 50)
    }

    /// The hammer's spectrum at `hz` for a contact time: flat to 1 / (π T), then rolling off,
    /// steeper for a soft blow and a hard felt.
    static func hammerGain(hz: Float, contact: Float, velocity: Float, hammer: Float) -> Float {
        let fc = 1 / (Float.pi * max(contact, 1e-5))
        let slope = (0.55 + 0.45 * (1 - velocity)) * (1.25 - hammer / 100 * 0.5)
        let r = hz / fc
        return powf(1 + r * r, -slope)
    }

    /// Where the hammer strikes (fraction of the string): about an eighth, a little closer to
    /// the end in the treble. Partials with a node there are hardly excited.
    static func strikePoint(note n: Float) -> Float { 0.125 - (n - 21) / 87 * 0.02 }
}

struct GrandVoice: KitVoice {
    // 24 partials, two string groups each: the prompt sound (p, the quick first fall) and the
    // aftersound (q, detuned, slow), four partials per bank. Banks that have died away are skipped.
    var p0 = KitResonatorBank4(), p1 = KitResonatorBank4(), p2 = KitResonatorBank4()
    var p3 = KitResonatorBank4(), p4 = KitResonatorBank4(), p5 = KitResonatorBank4()
    var q0 = KitResonatorBank4(), q1 = KitResonatorBank4(), q2 = KitResonatorBank4()
    var q3 = KitResonatorBank4(), q4 = KitResonatorBank4(), q5 = KitResonatorBank4()
    var hz = (SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero)
    /// Which banks still sound: the prompt (p) and aftersound (q) of each, tracked apart because
    /// the prompt dies away about six times sooner.
    var liveP = (false, false, false, false, false, false)
    var liveQ = (false, false, false, false, false, false)
    var t: Float = 0
    var noise = KitNoise()
    /// The key bed and the hammer's knock (a low body thump) and the felt's contact click.
    var thump = KitSVF()
    var click = KitSVF()
    var clickLevel: Float = 0
    var note = 60
    var vel: Float = 1
    var on = false
    var damped = false
    var level: Float = 0
    var pan: (Float, Float) = (0.7, 0.7)
    var lidLP = KitSVF()

    init() {}
    var active: Bool { on }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        let sr = c.sampleRate
        let dyn = v.f(Grand.dynamics) / 100
        vel = (1 - dyn) * 0.6 + dyn * velocity * velocity + (1 - dyn) * 0.4 * velocity
        let nf = Float(n)
        let f0 = KitMath.midiHz(nf + c.bend)
        let bCoef = Grand.stiffness(note: nf, stretch: v.f(Grand.stretch))
        let t60 = Grand.sustainSeconds(note: nf, sustain: v.f(Grand.sustain))
        let contact = Grand.contactSeconds(note: nf, velocity: velocity, tone: v.f(Grand.tone))
        let hammer = v.f(Grand.hammer)
        let beta = Grand.strikePoint(note: nf)
        // The unison strings sit either side of the note, so the pitch stays true.
        let cents = v.f(Grand.unison)
        let lowString = powf(2, -cents / 2400), highString = powf(2, cents / 2400)
        // Nothing above 10 kHz: the felt puts next to no energy there and it would only cost CPU.
        let top = min(sr * 0.45, 10_000)
        // Every key equally loud at the same velocity: the blow's energy over the partials that
        // sound is scaled to one (a bass key has four times the partials of a treble key), then
        // the top octaves fall away a little, like the instrument.
        var energy: Float = 0
        for k in 1...Grand.partials {
            let nn = Float(k)
            let f = nn * f0 * sqrtf(1 + bCoef * nn * nn)
            if f >= top { break }
            let s = abs(sinf(Float.pi * nn * beta)) * Grand.hammerGain(hz: f, contact: contact, velocity: velocity, hammer: hammer)
            energy += s * s
        }
        let norm = 1 / max(sqrtf(energy), 0.05) * powf(2, -max(0, nf - 84) / 48)
        if !on {
            p0.reset(); p1.reset(); p2.reset(); p3.reset(); p4.reset(); p5.reset()
            q0.reset(); q1.reset(); q2.reset(); q3.reset(); q4.reset(); q5.reset()
        }
        // Four partials per bank (no arrays: this runs on the audio thread).
        func setup(_ g: Int, _ p: inout KitResonatorBank4, _ q: inout KitResonatorBank4) -> (SIMD4<Float>, Bool) {
            var f4 = SIMD4<Float>.zero, kickP = SIMD4<Float>.zero, kickQ = SIMD4<Float>.zero
            var any = false
            for lane in 0..<4 {
                let k = g * 4 + lane
                let nn = Float(k + 1)
                let f = nn * f0 * sqrtf(1 + bCoef * nn * nn)
                // The blow: where it lands on the string, then the felt's spectrum. A partial the
                // blow leaves 60 dB down is not worked out at all.
                let shape = f < top ? abs(sinf(Float.pi * nn * beta)) * Grand.hammerGain(hz: f, contact: contact, velocity: velocity, hammer: hammer) : 0
                guard shape * norm > 0.001 else { p.silence(lane); q.silence(lane); continue }
                // An impulse into a resonator rings at 1 / sin(w): the input carries sin(w).
                let a = shape * norm * sinf(2 * Float.pi * f / sr) * vel
                let tn = Grand.partialSeconds(t60, hz: f, k: nn)
                // Prompt sound: most of the energy, falling about six times faster.
                p.set(lane, hz: f * lowString, decaySeconds: tn * 0.16, sampleRate: sr)
                q.set(lane, hz: f * highString, decaySeconds: tn, sampleRate: sr)
                kickP[lane] = a * 0.72
                kickQ[lane] = a * 0.28
                f4[lane] = f
                any = true
            }
            p.strike(kickP); q.strike(kickQ)
            return (f4, any)
        }
        let s0 = setup(0, &p0, &q0), s1 = setup(1, &p1, &q1), s2 = setup(2, &p2, &q2)
        let s3 = setup(3, &p3, &q3), s4 = setup(4, &p4, &q4), s5 = setup(5, &p5, &q5)
        hz = (s0.0, s1.0, s2.0, s3.0, s4.0, s5.0)
        liveP = (s0.1, s1.1, s2.1, s3.1, s4.1, s5.1)
        liveQ = liveP
        t = 0
        on = true
        damped = false
        level = 1
        // The knock: the key and hammer hitting home, a short low thump in the case.
        thump.set(cutoff: 90 + nf * 1.5, resonance: 0.55, sampleRate: sr)
        // The felt's contact: a few milliseconds of bright noise, louder for a hard blow.
        click.set(cutoff: 2600 + nf * 30, resonance: 0.2, sampleRate: sr)
        clickLevel = velocity * velocity * (0.5 + hammer / 100)
        let lid = v.f(Grand.lid) / 100
        lidLP.set(cutoff: 3000 + lid * 15000, resonance: 0, sampleRate: sr)
        let p = (nf - 64) / 44 * v.f(Grand.width) / 100
        pan = KitMath.pan(p)
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        // Dampers (none on the top keys).
        guard note < 89, !damped else { return }
        damped = true
        let d = v.f(Grand.release), sr = c.sampleRate
        func damp(_ p: inout KitResonatorBank4, _ q: inout KitResonatorBank4, _ f: SIMD4<Float>) {
            for k in 0..<4 where f[k] > 0 {
                // The felt stops the top partials first.
                let dk = d / (1 + f[k] / 2500)
                p.set(k, hz: f[k], decaySeconds: dk * 0.7, sampleRate: sr)
                q.set(k, hz: f[k], decaySeconds: dk, sampleRate: sr)
            }
        }
        damp(&p0, &q0, hz.0); damp(&p1, &q1, hz.1); damp(&p2, &q2, hz.2)
        damp(&p3, &q3, hz.3); damp(&p4, &q4, hz.4); damp(&p5, &q5, hz.5)
    }

    mutating func kill() { on = false }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        guard let acc = c.scratch4 else { return }
        let n = to - from
        // The strings, a block at a time; a bank whose prompt has died rings its aftersound alone.
        var first = true
        func ring(_ p: inout KitResonatorBank4, _ q: inout KitResonatorBank4, _ lp: Bool, _ lq: Bool) {
            if lp && lq { KitResonatorBank4.run(&p, &q, into: acc, n, add: !first) }
            else if lq { KitResonatorBank4.run(&q, into: acc, n, add: !first) }
            else if lp { KitResonatorBank4.run(&p, into: acc, n, add: !first) }
            else { return }
            first = false
        }
        ring(&p0, &q0, liveP.0, liveQ.0); ring(&p1, &q1, liveP.1, liveQ.1); ring(&p2, &q2, liveP.2, liveQ.2)
        ring(&p3, &q3, liveP.3, liveQ.3); ring(&p4, &q4, liveP.4, liveQ.4); ring(&p5, &q5, liveP.5, liveQ.5)
        if first { on = false; return }
        let sr = c.sampleRate
        let mech = v.f(Grand.noise) / 100
        let gl = pan.0 * 1.41 * 0.17, gr = pan.1 * 1.41 * 0.17
        let dt = 1 / sr
        var peak: Float = 0
        // The knock and the felt's click: the first 40 ms only.
        let noisy = mech > 0 && t < 0.04 ? min(n, Int((0.04 - t) * sr) + 1) : 0
        for i in 0..<n {
            var y = acc[i][0] + acc[i][1] + acc[i][2] + acc[i][3]
            if i < noisy {
                let tt = t + Float(i) * dt
                let w = noise.fast()
                y += thump.process(w, .bandpass) * mech * vel * 2.4 * max(0, 1 - tt / 0.04)
                y += click.process(w, .highpass) * mech * clickLevel * 0.35 * max(0, 1 - tt / 0.004)
            }
            let o = lidLP.processFast(y, .lowpass)
            peak = max(peak, abs(o))
            l[from + i] += o * gl
            r[from + i] += o * gr
        }
        lidLP.settle()
        t += Float(n) * dt
        level = max(peak * 0.17, level * 0.999)
        if t > 0.05 && level < 1e-5 { on = false }
        // Strings that have died away stop being worked out. The prompt goes at −60 dB (by then
        // it is 40 dB under the aftersound), the aftersound at −80 dB, except the lowest bank's,
        // which rings down to −120 dB (the tail you hear last).
        if t > 0.05 {
            if liveP.0 && !p0.above(1e-6) { liveP.0 = false }
            if liveP.1 && !p1.above(1e-6) { liveP.1 = false }
            if liveP.2 && !p2.above(1e-6) { liveP.2 = false }
            if liveP.3 && !p3.above(1e-6) { liveP.3 = false }
            if liveP.4 && !p4.above(1e-6) { liveP.4 = false }
            if liveP.5 && !p5.above(1e-6) { liveP.5 = false }
            if liveQ.0 && !q0.ringing { liveQ.0 = false }
            if liveQ.1 && !q1.audible { liveQ.1 = false }
            if liveQ.2 && !q2.audible { liveQ.2 = false }
            if liveQ.3 && !q3.audible { liveQ.3 = false }
            if liveQ.4 && !q4.audible { liveQ.4 = false }
            if liveQ.5 && !q5.audible { liveQ.5 = false }
        }
    }
}

final class GrandSynth: KitPolySynth<GrandVoice> {
    private let roomFX = KitRoom()
    // The soundboard and case: three broad resonances per side (body, low mids, presence).
    private var bodyL = (KitSVF(), KitSVF(), KitSVF())
    private var bodyR = (KitSVF(), KitSVF(), KitSVF())
    private static let body: (hz: (Float, Float, Float), gain: (Float, Float, Float), res: (Float, Float, Float)) =
        ((105, 260, 3100), (0.35, 0.22, 0.18), (0.45, 0.35, 0.2))

    init() { super.init(maxVoices: 48, common: Grand.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) {
        roomFX.prepare(sampleRate: sampleRate)
        let sr = Float(sampleRate), b = GrandSynth.body
        bodyL.0.set(cutoff: b.hz.0, resonance: b.res.0, sampleRate: sr); bodyR.0.set(cutoff: b.hz.0 * 1.04, resonance: b.res.0, sampleRate: sr)
        bodyL.1.set(cutoff: b.hz.1, resonance: b.res.1, sampleRate: sr); bodyR.1.set(cutoff: b.hz.1 * 0.96, resonance: b.res.1, sampleRate: sr)
        bodyL.2.set(cutoff: b.hz.2, resonance: b.res.2, sampleRate: sr); bodyR.2.set(cutoff: b.hz.2 * 1.05, resonance: b.res.2, sampleRate: sr)
    }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        let g = GrandSynth.body.gain
        for i in from..<to {
            let x = l[i], y = r[i]
            l[i] = x + bodyL.0.processFast(x, .bandpass) * g.0 + bodyL.1.processFast(x, .bandpass) * g.1 + bodyL.2.processFast(x, .bandpass) * g.2
            r[i] = y + bodyR.0.processFast(y, .bandpass) * g.0 + bodyR.1.processFast(y, .bandpass) * g.1 + bodyR.2.processFast(y, .bandpass) * g.2
        }
        bodyL.0.settle(); bodyL.1.settle(); bodyL.2.settle(); bodyR.0.settle(); bodyR.1.settle(); bodyR.2.settle()
        roomFX.process(l, r, from: from, to: to, amount: v.f(Grand.room) / 100 * 0.5, size: 0.6)
    }
}

// MARK: Articulations shared by CHAMBER and HORNLINE

/// The articulation keyswitches: C1 (24) up, one per articulation, when KEYSWITCH is on.
enum KitKeyswitch {
    static let first = 24
}

// MARK: CHAMBER

enum Chamber {
    static let sections = ["VIOLINS", "VIOLAS", "CELLOS", "BASSES", "FULL"]
    static let articulations = ["SUSTAIN", "STACCATO", "PIZZICATO", "TREMOLO", "MARCATO", "SPICCATO"]
    static let dynamicsSources = ["VELOCITY", "MOD WHEEL"]
    static let maxPlayers = 8
    static let params: [KitParam] = KitCommon.params("chamber", voices: 16, maxVoices: 24, bend: 2) + [
        .steps("chamber.section", "SECTION", sections, 0),
        .steps("chamber.artic", "ARTICULATION", articulations, 0),
        .toggle("chamber.keyswitch", "KEYSWITCH C1", on: true, auto: false),
        .count("chamber.players", "PLAYERS", 1, maxPlayers, 6),
        .knob("chamber.spread", "TUNING SPREAD", 0, 30, 9),
        .knob("chamber.vibrato", "VIBRATO", 0, 100, 45, .percent),
        .knob("chamber.vibRate", "VIBRATO RATE", 3, 8, 5.4, .hertz),
        .steps("chamber.dynSource", "DYNAMICS", dynamicsSources, 1, auto: false),
        .knob("chamber.bow", "BOW NOISE", 0, 100, 30, .percent),
        .knob("chamber.body", "BODY", 0, 100, 60, .percent),
        .knob("chamber.attack", "ATTACK", 0.005, 2, 0.15, log: true),
        .knob("chamber.release", "RELEASE", 0.02, 4, 0.4, log: true),
        .knob("chamber.width", "WIDTH", 0, 100, 70, .percent),
        .knob("chamber.room", "ROOM", 0, 100, 35, .percent)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "chamber")
    static let section = ix["chamber.section"], artic = ix["chamber.artic"], keyswitch = ix["chamber.keyswitch"]
    static let players = ix["chamber.players"], spread = ix["chamber.spread"], vibrato = ix["chamber.vibrato"], vibRate = ix["chamber.vibRate"]
    static let dynSource = ix["chamber.dynSource"], bow = ix["chamber.bow"], body = ix["chamber.body"], attack = ix["chamber.attack"]
    static let release = ix["chamber.release"], width = ix["chamber.width"], room = ix["chamber.room"]

    /// Body resonances (Hz) and the top cut per section.
    static func formants(_ s: Int) -> (Float, Float, Float, Float) {
        switch s {
        case 1: return (230, 380, 2400, 7000)
        case 2: return (110, 250, 1500, 5000)
        case 3: return (60, 160, 900, 3000)
        default: return (290, 470, 3000, 9000)
        }
    }
}

struct ChamberVoice: KitVoice {
    // Up to eight players, one SIMD lane each.
    var saws = KitSawBank8(), subs = KitSawBank8()
    var detune = SIMD8<Float>(repeating: 0), drift = SIMD8<Float>(repeating: 0)
    var vibPhase = SIMD8<Float>(repeating: 0), vibRate = SIMD8<Float>(repeating: 1)
    var gainL = SIMD8<Float>(repeating: 0), gainR = SIMD8<Float>(repeating: 0)
    var env = KitADSR()
    var top = KitSVF(), topR = KitSVF(), bowBP = KitSVF()
    var pluck = KitDelay(capacity: 4096)
    var pluckPrev: Float = 0
    var pluckLeft = 0
    var noise = KitNoise()
    var glide = KitGlide()
    var vel: Float = 1
    var t: Float = 0
    var artic = 0
    var note = 60
    var trem: Float = 0
    var on = false
    /// Pitch, vibrato and drift move every `sub` samples.
    static let sub = 16

    init() {}
    var active: Bool { artic == 2 ? on : env.active }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: legato)
        if legato && env.active { return }
        let sr = c.sampleRate
        artic = c.articulation >= 0 ? c.articulation : v.int(Chamber.artic)
        vel = velocity
        t = 0
        let a = v[Chamber.attack], rel = v[Chamber.release]
        switch artic {
        case 1: env.set(attack: 0.008, decay: 0.12, sustain: 0, release: 0.08, sampleRate: Double(sr))
        case 5: env.set(attack: 0.004, decay: 0.06, sustain: 0, release: 0.05, sampleRate: Double(sr))
        case 4: env.set(attack: 0.01, decay: 0.25, sustain: 0.65, release: rel, sampleRate: Double(sr))
        default: env.set(attack: a, decay: 0.3, sustain: 1, release: rel, sampleRate: Double(sr))
        }
        env.start()
        let spread = v.f(Chamber.spread), width = v.f(Chamber.width) / 100
        let count = max(1, min(Chamber.maxPlayers, v.int(Chamber.players)))
        let norm = 1 / sqrtf(Float(count))
        for p in 0..<Chamber.maxPlayers {
            detune[p] = (noise.unit() * 2 - 1) * spread / 100
            drift[p] = 0
            vibPhase[p] = noise.unit()
            vibRate[p] = v.f(Chamber.vibRate) * (0.9 + noise.unit() * 0.2)
            let pan = count == 1 ? 0 : ((Float(p) / Float(max(count - 1, 1))) * 2 - 1) * width
            let (pl, pr) = KitMath.pan(pan)
            gainL[p] = p < count ? pl * norm : 0
            gainR[p] = p < count ? pr * norm : 0
            saws.phase[p] = noise.unit() * 0.99
            subs.phase[p] = noise.unit() * 0.99
        }
        let fm = Chamber.formants(v.int(Chamber.section))
        top.set(cutoff: fm.3, resonance: 0, sampleRate: sr)
        topR.set(cutoff: fm.3, resonance: 0, sampleRate: sr)
        bowBP.set(cutoff: min(KitMath.midiHz(Float(n)) * 3, sr * 0.4), resonance: 0.5, sampleRate: sr)
        if artic == 2 {
            pluck.reset()
            pluckPrev = 0
            pluckLeft = Int(sr / KitMath.midiHz(Float(n)))
            on = true
        }
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) { env.gate(false) }
    mutating func kill() { env.kill(); on = false }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        let dt = 1 / sr
        let vibDepth = v.f(Chamber.vibrato) / 100 * 0.35
        let dyn = v.int(Chamber.dynSource) == 1 ? max(c.mod, 0.05) : vel
        let bodyAmt = v.f(Chamber.body) / 100
        // Three times the bow noise it had (at 100 % it moved the sound by under 1 dB).
        let bowAmt = v.f(Chamber.bow) / 100 * 1.5
        // FULL: the odd players double an octave down on low notes.
        let low = v.int(Chamber.section) == 4 && note < 60
        let subMask = SIMD8<Float>(0, 1, 0, 1, 0, 1, 0, 1)
        let mainW = low ? 1 - subMask * 0.5 : SIMD8<Float>(repeating: 1)
        let subW = low ? subMask * 0.5 : SIMD8<Float>(repeating: 0)
        // Brightness follows the dynamics: soft = dark, loud = open.
        let brightness = 0.25 + dyn * 0.75
        let topHz = Chamber.formants(v.int(Chamber.section)).3 * brightness
        top.set(cutoff: topHz, resonance: 0, sampleRate: sr)
        topR.set(cutoff: topHz, resonance: 0, sampleRate: sr)
        let level = (0.3 + 0.7 * dyn) * c.expression
        var i = from
        while i < to {
            let n = min(ChamberVoice.sub, to - i)
            var pitch: Float = 0
            for _ in 0..<n { pitch = glide.next() }
            pitch += c.bend
            if artic == 2 {
                // Pizzicato: a plucked string into the body.
                let hz = KitMath.midiHz(pitch)
                let period = sr / hz
                let g = powf(10, -3 * period / (0.9 * sr * min(2, 300 / max(hz, 40)))) * 0.5
                let d = max(2, period - 0.5)
                for k in 0..<n {
                    var e: Float = 0
                    if pluckLeft > 0 { e = noise.fast() * vel; pluckLeft -= 1 }
                    let y = pluck.read(d)
                    pluck.push(g * (y + pluckPrev) + e)
                    pluckPrev = y
                    body(y * 0.5, y * 0.5, bodyAmt, l, r, i + k)
                }
                if t > 0.05 && abs(pluckPrev) < 1e-5 && pluckLeft == 0 { on = false }
            } else {
                // Each player's pitch: drift, vibrato (fades in after a quarter second), spread.
                let vibIn = min(1, max(0, (t - 0.25) / 0.4))
                for p in 0..<8 { drift[p] += (noise.fast() * 0.02 - drift[p]) * 0.0005 * Float(n) }
                vibPhase += vibRate * (Float(n) * dt)
                vibPhase.replace(with: vibPhase - 1, where: vibPhase .>= 1)
                var inc = SIMD8<Float>(repeating: 0), subInc = SIMD8<Float>(repeating: 0)
                for p in 0..<8 {
                    let vib = KitMath.fastSin(vibPhase[p]) * vibDepth * vibIn
                    inc[p] = min(0.49, KitMath.midiHz(pitch + detune[p] + drift[p] + vib) * dt)
                    subInc[p] = inc[p] * 0.5
                }
                let gl = gainL * mainW, gr = gainR * mainW, sl = gainL * subW, srr = gainR * subW
                let inv = 1 / inc, subInv = 1 / subInc
                for k in 0..<n {
                    let s = saws.next(inc, inv)
                    var outL = (s * gl).sum(), outR = (s * gr).sum()
                    if low {
                        let u = subs.next(subInc, subInv)
                        outL += (u * sl).sum(); outR += (u * srr).sum()
                    }
                    var amp = env.next() * level
                    if artic == 3 {
                        trem += 13 * dt
                        if trem >= 1 { trem -= 1 }
                        amp *= 0.55 + 0.45 * KitMath.fastSin(trem)
                    }
                    if artic == 4 && t < 0.08 { amp *= 1 + (1 - (t + Float(k) * dt) / 0.08) * 0.8 }
                    let bowN = bowBP.process(noise.fast(), .bandpass) * bowAmt
                    body((outL + bowN) * amp, (outR + bowN) * amp, bodyAmt, l, r, i + k)
                }
            }
            t += Float(n) * dt
            i += n
        }
    }

    /// The dynamics' top cut (the body's resonances are shared: `ChamberSynth.post`).
    @inline(__always) private mutating func body(_ inL: Float, _ inR: Float, _ bodyAmt: Float,
                                                 _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ i: Int) {
        l[i] += top.process(inL, .lowpass) * 0.4
        r[i] += topR.process(inR, .lowpass) * 0.4
    }
}

final class ChamberSynth: KitPolySynth<ChamberVoice> {
    private let roomFX = KitRoom()
    private var faceArtic = -1
    init() { super.init(maxVoices: 24, common: Chamber.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) { roomFX.prepare(sampleRate: sampleRate) }
    /// Keyswitches: C1 sustain, C#1 staccato, D1 pizzicato, D#1 tremolo, E1 marcato, F1 spiccato.
    override func keyswitch(_ note: Int, _ v: KitValues) -> Bool {
        guard v.on(Chamber.keyswitch), note >= KitKeyswitch.first, note < KitKeyswitch.first + Chamber.articulations.count else { return false }
        context.articulation = note - KitKeyswitch.first
        return true
    }
    /// Turning ARTICULATION on the face takes over from the last keyswitch.
    override func blockSetup(_ v: KitValues) {
        let a = v.int(Chamber.artic)
        if a != faceArtic { if faceArtic >= 0 { context.articulation = -1 }; faceArtic = a }
    }
    // The body: three resonances of the section over every voice's string (one set, shared).
    private var f1 = KitSVF(), f2 = KitSVF(), f3 = KitSVF(), bodyTop = KitSVF()
    private var bodyKey = -1
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        let section = v.int(Chamber.section)
        if section != bodyKey {
            bodyKey = section
            let fm = Chamber.formants(section), sr = Float(rate)
            f1.set(cutoff: fm.0, resonance: 0.5, sampleRate: sr)
            f2.set(cutoff: fm.1, resonance: 0.45, sampleRate: sr)
            f3.set(cutoff: fm.2, resonance: 0.3, sampleRate: sr)
            bodyTop.set(cutoff: fm.3, resonance: 0, sampleRate: sr)
        }
        let bodyAmt = v.f(Chamber.body) / 100 * 0.4
        if bodyAmt > 0 {
            for i in from..<to {
                let mid = (l[i] + r[i]) * 0.5
                let res = bodyTop.process(f1.process(mid, .bandpass) * 1.2 + f2.process(mid, .bandpass) + f3.process(mid, .bandpass) * 0.8, .lowpass) * bodyAmt
                l[i] += res; r[i] += res
            }
        }
        roomFX.process(l, r, from: from, to: to, amount: v.f(Chamber.room) / 100 * 0.6, size: 0.75)
    }
    override func meter(_ out: UnsafeMutablePointer<Float>) {
        super.meter(out)
        out[2] = Float(context.articulation >= 0 ? context.articulation : faceArtic)
    }
}

// MARK: HORNLINE

enum Hornline {
    static let instruments = ["TRUMPET", "TROMBONE", "FRENCH HORN", "TENOR SAX", "ALTO SAX", "SECTION"]
    static let articulations = ["SUSTAIN", "STAB", "FALL", "DOIT", "SWELL", "SFORZANDO"]
    static let maxPlayers = 6
    static let params: [KitParam] = KitCommon.params("hornline", voices: 12, maxVoices: 16, bend: 2) + [
        .steps("hornline.instrument", "INSTRUMENT", instruments, 0),
        .steps("hornline.artic", "ARTICULATION", articulations, 0),
        .toggle("hornline.keyswitch", "KEYSWITCH C1", on: true, auto: false),
        .count("hornline.players", "PLAYERS", 1, maxPlayers, 1),
        .knob("hornline.spread", "TUNING SPREAD", 0, 30, 8),
        .knob("hornline.brightness", "BRIGHTNESS", 0, 100, 60, .percent),
        .knob("hornline.breath", "BREATH", 0, 100, 25, .percent),
        .knob("hornline.scoop", "SCOOP", 0, 100, 35, .percent),
        .knob("hornline.growl", "GROWL", 0, 100, 0, .percent),
        .knob("hornline.vibrato", "VIBRATO", 0, 100, 25, .percent),
        .steps("hornline.dynSource", "DYNAMICS", ["VELOCITY", "MOD WHEEL"], 0, auto: false),
        .toggle("hornline.mute", "MUTE"),
        .knob("hornline.attack", "ATTACK", 0.003, 1, 0.03, log: true),
        .knob("hornline.release", "RELEASE", 0.02, 2, 0.15, log: true),
        .knob("hornline.room", "ROOM", 0, 100, 25, .percent)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "hornline")
    static let instrument = ix["hornline.instrument"], artic = ix["hornline.artic"], keyswitch = ix["hornline.keyswitch"]
    static let players = ix["hornline.players"], spread = ix["hornline.spread"], brightness = ix["hornline.brightness"]
    static let breath = ix["hornline.breath"], scoop = ix["hornline.scoop"], growl = ix["hornline.growl"], vibrato = ix["hornline.vibrato"]
    static let dynSource = ix["hornline.dynSource"], mute = ix["hornline.mute"], attack = ix["hornline.attack"]
    static let release = ix["hornline.release"], room = ix["hornline.room"]

    /// Formant (Hz), how many harmonics open at full breath, and whether it is a reed (sax).
    static func voice(_ i: Int) -> (formant: Float, harmonics: Float, reed: Bool) {
        switch i {
        case 1: return (520, 14, false)
        case 2: return (380, 8, false)
        case 3: return (900, 16, true)
        case 4: return (1200, 18, true)
        case 5: return (1100, 18, false)
        default: return (1300, 22, false)
        }
    }
}

struct HornVoice: KitVoice {
    // Players as SIMD lanes: two band-limited saw banks (a pulse is the difference of two saws
    // half a width apart). Pitch, vibrato, bends and the tone filter update every `sub` samples.
    static let sub = 16
    var sawA = KitSawBank8(), sawB = KitSawBank8()
    var detune = SIMD8<Float>(repeating: 0)
    var panP = SIMD8<Float>(repeating: 0)
    var env = KitADSR()
    var lp = KitSVF(), formant = KitSVF(), muteBP = KitSVF(), breathBP = KitSVF()
    var noise = KitNoise()
    var glide = KitGlide()
    var vel: Float = 1
    var t: Float = 0
    var tRel: Float = -1
    var artic = 0
    var vibPh: Float = 0
    var growlPh: Float = 0

    init() {}
    var active: Bool { env.active }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: legato)
        if legato && env.active { return }
        let sr = Double(c.sampleRate)
        artic = c.articulation >= 0 ? c.articulation : v.int(Hornline.artic)
        vel = velocity
        t = 0
        tRel = -1
        switch artic {
        case 1: env.set(attack: 0.01, decay: 0.18, sustain: 0, release: 0.08, sampleRate: sr)
        case 4: env.set(attack: 0.9, decay: 0.2, sustain: 1, release: v[Hornline.release], sampleRate: sr)
        default: env.set(attack: v[Hornline.attack], decay: 0.2, sustain: 0.85, release: v[Hornline.release], sampleRate: sr)
        }
        env.start()
        let count = max(1, v.int(Hornline.players))
        for p in 0..<Hornline.maxPlayers {
            detune[p] = p == 0 && count == 1 ? 0 : (noise.unit() * 2 - 1) * v.f(Hornline.spread) / 100
            panP[p] = count == 1 ? 0 : ((Float(p) / Float(max(count - 1, 1))) * 2 - 1) * 0.6
            let ph = noise.unit()
            sawA.phase[p] = ph
            sawB.phase[p] = ph + 0.62 < 1 ? ph + 0.62 : ph - 0.38
        }
        let voice = Hornline.voice(v.int(Hornline.instrument))
        formant.set(cutoff: voice.formant, resonance: 0.55, sampleRate: c.sampleRate)
        muteBP.set(cutoff: 1600, resonance: 0.75, sampleRate: c.sampleRate)
        breathBP.set(cutoff: voice.formant * 2.2, resonance: 0.3, sampleRate: c.sampleRate)
        lp.reset()
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        if artic == 2 || artic == 3 { tRel = t }
        env.gate(false)
    }
    mutating func kill() { env.kill() }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        let count = max(1, min(Hornline.maxPlayers, v.int(Hornline.players)))
        let voice = Hornline.voice(v.int(Hornline.instrument))
        let dyn = v.int(Hornline.dynSource) == 1 ? max(c.mod, 0.05) : vel
        let bright = v.f(Hornline.brightness) / 100
        let breath = v.f(Hornline.breath) / 100
        let scoop = v.f(Hornline.scoop) / 100
        let growl = v.f(Hornline.growl) / 100
        let vibDepth = v.f(Hornline.vibrato) / 100 * 0.3
        let mute = v.on(Hornline.mute)
        let norm = 1 / sqrtf(Float(count))
        // Per-player output gains (pan and the player count baked in; unused lanes silent).
        var gL = SIMD8<Float>(repeating: 0), gR = SIMD8<Float>(repeating: 0)
        for p in 0..<count {
            let (pl, pr) = KitMath.pan(panP[p])
            gL[p] = pl * norm; gR[p] = pr * norm
        }
        let reed = voice.reed
        let dt = 1 / sr
        var i = from
        while i < to {
            let n = min(HornVoice.sub, to - i)
            // Pitch: the attack scoop from below, falls / doits after the release (or after a beat).
            var bendNote = -scoop * 1.5 * expf(-t / 0.04)
            let fallStart = tRel >= 0 ? tRel : 0.35
            if (artic == 2 || artic == 3) && t > fallStart {
                let k = min(1, (t - fallStart) / 0.45)
                bendNote += (artic == 2 ? -9 : 7) * k * k
            }
            vibPh += 5.2 * dt * Float(n)
            if vibPh >= 1 { vibPh -= 1 }
            let vibIn = min(1, max(0, (t - 0.3) / 0.5))
            var gl: Float = 0
            for _ in 0..<n { gl = glide.next() }
            let note = gl + c.bend + bendNote + KitMath.fastSin(vibPh) * vibDepth * vibIn
            var inc = SIMD8<Float>(repeating: 0)
            for p in 0..<count { inc[p] = min(0.49, KitMath.midiHz(note + detune[p]) * dt) }
            for p in count..<8 { inc[p] = 0.001 }
            let inv = 1 / inc
            // Brightness follows the breath: more harmonics open the harder it is blown.
            let f0 = KitMath.midiHz(note)
            let level0 = env.value * (0.25 + 0.75 * dyn) * c.expression
            let open = 1 + (voice.harmonics - 1) * powf(max(level0, 0), 1.3) * (0.4 + bright * 0.8)
            lp.set(cutoff: min(f0 * open, sr * 0.45), resonance: 0.15, sampleRate: sr)
            for k in 0..<n {
                let e = env.next()
                var shape: Float = 1
                if artic == 5 {
                    // Sforzando: a hard front, a dip, then the swell back.
                    let tt = t + Float(k) * dt
                    shape = tt < 0.08 ? 1.3 : (tt < 0.5 ? 0.35 + (tt - 0.08) / 0.42 * 0.2 : min(1, 0.55 + (tt - 0.5) * 0.6))
                }
                let breathLevel = e * shape * (0.25 + 0.75 * dyn) * c.expression
                let a = sawA.next(inc, inv)
                let s: SIMD8<Float>
                if reed {
                    let b = sawB.next(inc, inv)
                    s = (b - a - 0.24) * 0.8 + (a + 1) * 0.1
                } else {
                    s = a
                }
                let outL = (s * gL).sum(), outR = (s * gR).sum()
                var mid = (outL + outR) * 0.5
                if growl > 0 {
                    growlPh += 31 * dt
                    if growlPh >= 1 { growlPh -= 1 }
                    mid *= 1 + growl * 0.6 * KitMath.fastSin(growlPh) * (0.75 + noise.fast() * 0.25)
                }
                var y = lp.processFast(mid, .lowpass)
                y = y * 0.7 + formant.processFast(y, .bandpass) * 0.6
                if breath > 0 { y += breathBP.processFast(noise.fast(), .bandpass) * breath * 0.15 * breathLevel }
                if mute { y = muteBP.processFast(y, .bandpass) * 1.6 }
                y *= breathLevel * 0.45
                let side = (outL - outR) * 0.5 * breathLevel * 0.2
                l[i + k] += y + side
                r[i + k] += y - side
            }
            lp.settle(); formant.settle(); breathBP.settle(); muteBP.settle()
            t += Float(n) * dt
            i += n
        }
    }
}

final class HornlineSynth: KitPolySynth<HornVoice> {
    private let roomFX = KitRoom()
    private var faceArtic = -1
    init() { super.init(maxVoices: 16, common: Hornline.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) { roomFX.prepare(sampleRate: sampleRate) }
    override func keyswitch(_ note: Int, _ v: KitValues) -> Bool {
        guard v.on(Hornline.keyswitch), note >= KitKeyswitch.first, note < KitKeyswitch.first + Hornline.articulations.count else { return false }
        context.articulation = note - KitKeyswitch.first
        return true
    }
    /// Turning ARTICULATION on the face takes over from the last keyswitch.
    override func blockSetup(_ v: KitValues) {
        let a = v.int(Hornline.artic)
        if a != faceArtic { if faceArtic >= 0 { context.articulation = -1 }; faceArtic = a }
    }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        roomFX.process(l, r, from: from, to: to, amount: v.f(Hornline.room) / 100 * 0.6, size: 0.6)
    }
    override func meter(_ out: UnsafeMutablePointer<Float>) {
        super.meter(out)
        out[2] = Float(context.articulation >= 0 ? context.articulation : faceArtic)
    }
}
