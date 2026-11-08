// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SUBLINE, GRAND, CHAMBER and HORNLINE: modelled instruments (DSP)
//
// No recordings: each is a physical or spectral model of its instrument.
//   SUBLINE   bass: a plucked string (delay loop with a tuned loss filter), excited by a
//             finger, pick, slap or palm-muted pluck at a pluck position, read through a pickup,
//             into a small amp.
//   GRAND     piano: hammer-struck strings as damped partials (stiff-string inharmonicity, two
//             detuned strings per partial for beating and the two-stage decay), dampers,
//             hammer and key noise, a soundboard room.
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
    static let partials = 16
    static let params: [KitParam] = KitCommon.params("grand", voices: 32, maxVoices: 48, bend: 2) + [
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

struct GrandVoice: KitVoice {
    var a = [KitResonator](repeating: KitResonator(), count: Grand.partials)
    var b = [KitResonator](repeating: KitResonator(), count: Grand.partials)
    var hz = [Float](repeating: 0, count: Grand.partials)
    var count = 0
    var t: Float = 0
    var noise = KitNoise()
    var thump = KitSVF()
    var note = 60
    var vel: Float = 1
    var on = false
    var damped = false
    var level: Float = 0
    var pan: (Float, Float) = (0.7, 0.7)
    var kick: Float = 0          // hammer impulse pending (applied on the first sample)
    var amps = [Float](repeating: 0, count: Grand.partials)
    var lidLP = KitSVF()

    init() {}
    var active: Bool { on }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        let sr = c.sampleRate
        let dyn = v.f(Grand.dynamics) / 100
        vel = (1 - dyn) * 0.6 + dyn * velocity * velocity + (1 - dyn) * 0.4 * velocity
        let f0 = KitMath.midiHz(Float(n) + c.bend)
        // Stiff strings: f_n = n f0 √(1 + B n²); STRETCH scales B.
        let bCoef = 1.1e-4 * powf(2, (Float(n) - 48) / 18) * (v.f(Grand.stretch) / 50)
        let t0 = 16 * expf(-(Float(n) - 21) / 30) * v.f(Grand.sustain) / 100
        let hardness = 1.9 - velocity * 0.9 - v.f(Grand.tone) / 100 * 0.6 - v.f(Grand.hammer) / 100 * 0.4
        let detune = powf(2, v.f(Grand.unison) / 1200)
        count = 0
        for k in 0..<Grand.partials {
            let nn = Float(k + 1)
            let f = nn * f0 * sqrtf(1 + bCoef * nn * nn)
            guard f < sr * 0.45 else { break }
            hz[k] = f
            let strike = abs(sinf(Float.pi * nn / 7.3))
            amps[k] = strike * powf(nn, -max(hardness, 0.4))
            let tn = t0 / (1 + 0.45 * (nn - 1))
            a[k].set(hz: f, decaySeconds: tn * 0.35, sampleRate: sr)          // prompt sound
            b[k].set(hz: f * detune, decaySeconds: tn, sampleRate: sr)         // aftersound
            if !on { a[k].reset(); b[k].reset() }
            count = k + 1
        }
        kick = vel
        t = 0
        on = true
        damped = false
        level = 1
        thump.set(cutoff: 120 + Float(n) * 4, resonance: 0.3, sampleRate: sr)
        let lid = v.f(Grand.lid) / 100
        lidLP.set(cutoff: 2500 + lid * 14000, resonance: 0, sampleRate: sr)
        let p = (Float(n) - 64) / 44 * v.f(Grand.width) / 100
        pan = KitMath.pan(p)
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        // Dampers (none on the top keys).
        guard note < 89, !damped else { return }
        damped = true
        let d = v.f(Grand.release)
        for k in 0..<count {
            a[k].set(hz: hz[k], decaySeconds: d * 0.7, sampleRate: c.sampleRate)
            b[k].set(hz: hz[k], decaySeconds: d, sampleRate: c.sampleRate)
        }
    }

    mutating func kill() { on = false }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        let mech = v.f(Grand.noise) / 100
        var peak: Float = 0
        for i in from..<to {
            var y: Float = 0
            if kick > 0 {
                // The hammer: one impulse, scaled per partial (an impulse into a resonator rings
                // at 1 / sin(w), so the input carries sin(w) to land on the partial's amplitude).
                for k in 0..<count {
                    let w = 2 * Float.pi * hz[k] / sr
                    let x = amps[k] * kick * sinf(w)
                    y += a[k].process(x * 0.6) + b[k].process(x * 0.4)
                }
                kick = 0
            } else {
                for k in 0..<count { y += a[k].process(0) + b[k].process(0) }
            }
            if mech > 0 && t < 0.02 {
                y += thump.process(noise.white(), .bandpass) * mech * vel * 0.4 * (1 - t / 0.02)
            }
            y = lidLP.process(y, .lowpass) * 0.32
            peak = max(peak, abs(y))
            l[i] += y * pan.0 * 1.41
            r[i] += y * pan.1 * 1.41
            t += 1 / sr
        }
        level = max(peak, level * 0.999)
        if t > 0.05 && level < 1e-5 { on = false }
    }
}

final class GrandSynth: KitPolySynth<GrandVoice> {
    private let roomFX = KitRoom()
    init() { super.init(maxVoices: 48, common: Grand.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) { roomFX.prepare(sampleRate: sampleRate) }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        roomFX.process(l, r, from: from, to: to, amount: v.f(Grand.room) / 100 * 0.5, size: 0.6)
    }
}

// MARK: Articulations shared by CHAMBER and HORNLINE

/// The articulation keyswitches: C0 (24) up, one per articulation, when KEYSWITCH is on.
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
        .toggle("chamber.keyswitch", "KEYSWITCH C0", on: true, auto: false),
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
    var saw = [KitOsc](repeating: KitOsc(), count: Chamber.maxPlayers)
    var detune = [Float](repeating: 0, count: Chamber.maxPlayers)
    var drift = [Float](repeating: 0, count: Chamber.maxPlayers)
    var vibPhase = [Float](repeating: 0, count: Chamber.maxPlayers)
    var vibRate = [Float](repeating: 1, count: Chamber.maxPlayers)
    var panP = [Float](repeating: 0, count: Chamber.maxPlayers)
    var env = KitADSR()
    var f1 = KitSVF(), f2 = KitSVF(), f3 = KitSVF(), top = KitSVF(), topR = KitSVF(), bowBP = KitSVF()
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
        let count = max(1, v.int(Chamber.players))
        for p in 0..<Chamber.maxPlayers {
            detune[p] = (noise.unit() * 2 - 1) * spread / 100
            drift[p] = 0
            vibPhase[p] = noise.unit()
            vibRate[p] = v.f(Chamber.vibRate) * (0.9 + noise.unit() * 0.2)
            panP[p] = count == 1 ? 0 : ((Float(p) / Float(max(count - 1, 1))) * 2 - 1) * width
            saw[p].reset(phase: noise.unit())
        }
        let fm = Chamber.formants(v.int(Chamber.section))
        f1.set(cutoff: fm.0, resonance: 0.5, sampleRate: sr)
        f2.set(cutoff: fm.1, resonance: 0.45, sampleRate: sr)
        f3.set(cutoff: fm.2, resonance: 0.3, sampleRate: sr)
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
        let count = max(1, min(Chamber.maxPlayers, v.int(Chamber.players)))
        let vibDepth = v.f(Chamber.vibrato) / 100 * 0.35
        let dyn = v.int(Chamber.dynSource) == 1 ? max(c.mod, 0.05) : vel
        let bodyAmt = v.f(Chamber.body) / 100
        let bowAmt = v.f(Chamber.bow) / 100
        let full = v.int(Chamber.section) == 4
        // Brightness follows the dynamics: soft = dark, loud = open.
        let brightness = 0.25 + dyn * 0.75
        let topHz = Chamber.formants(v.int(Chamber.section)).3 * brightness
        top.set(cutoff: topHz, resonance: 0, sampleRate: sr)
        topR.set(cutoff: topHz, resonance: 0, sampleRate: sr)
        let norm = 1 / sqrtf(Float(count))
        for i in from..<to {
            let n = glide.next() + c.bend
            var outL: Float = 0, outR: Float = 0
            var mono: Float = 0
            if artic == 2 {
                // Pizzicato: a plucked string into the body.
                let period = sr / KitMath.midiHz(n)
                var e: Float = 0
                if pluckLeft > 0 { e = noise.white() * vel; pluckLeft -= 1 }
                let y = pluck.read(max(2, period - 0.5))
                let g = powf(10, -3 * period / (0.9 * sr * min(2, 300 / max(KitMath.midiHz(n), 40))))
                pluck.push(g * 0.5 * (y + pluckPrev) + e)
                pluckPrev = y
                mono = y * 0.5
                outL = mono; outR = mono
                if t > 0.05 && abs(y) < 1e-5 && pluckLeft == 0 { on = false }
            } else {
                let e = env.next()
                // Vibrato fades in after a quarter of a second.
                let vibIn = min(1, max(0, (t - 0.25) / 0.4))
                for p in 0..<count {
                    drift[p] += (noise.white() * 0.02 - drift[p]) * 0.0005
                    vibPhase[p] += vibRate[p] / sr
                    if vibPhase[p] >= 1 { vibPhase[p] -= 1 }
                    let vib = KitMath.fastSin(vibPhase[p]) * vibDepth * vibIn
                    var s = saw[p].next(.saw, inc: KitMath.midiHz(n + detune[p] + drift[p] + vib) / sr)
                    if full && p % 2 == 1 && note < 60 { s = s * 0.5 + saw[p].next(.saw, inc: KitMath.midiHz(n - 12 + detune[p]) / sr) * 0.5 }
                    let (pl, pr) = KitMath.pan(panP[p])
                    outL += s * pl
                    outR += s * pr
                }
                outL *= norm; outR *= norm
                var amp = e * (0.3 + 0.7 * dyn) * c.expression
                if artic == 3 {
                    trem += 13 / sr
                    if trem >= 1 { trem -= 1 }
                    amp *= 0.55 + 0.45 * KitMath.fastSin(trem)
                }
                if artic == 4 && t < 0.08 { amp *= 1 + (1 - t / 0.08) * 0.8 }
                let bowN = bowBP.process(noise.white(), .bandpass) * bowAmt * 0.5
                outL = (outL + bowN) * amp
                outR = (outR + bowN) * amp
            }
            // Body: the three resonances over the dry string, then the dynamics' top cut.
            let mid = (outL + outR) * 0.5
            let res = (f1.process(mid, .bandpass) * 1.2 + f2.process(mid, .bandpass) + f3.process(mid, .bandpass) * 0.8) * bodyAmt
            outL = top.process(outL + res, .lowpass) * 0.4
            outR = topR.process(outR + res, .lowpass) * 0.4
            l[i] += outL
            r[i] += outR
            t += 1 / sr
        }
    }
}

final class ChamberSynth: KitPolySynth<ChamberVoice> {
    private let roomFX = KitRoom()
    private var faceArtic = -1
    init() { super.init(maxVoices: 24, common: Chamber.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) { roomFX.prepare(sampleRate: sampleRate) }
    /// Keyswitches: C0 sustain, C#0 staccato, D0 pizzicato, D#0 tremolo, E0 marcato, F0 spiccato.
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
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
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
        .toggle("hornline.keyswitch", "KEYSWITCH C0", on: true, auto: false),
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
    var osc = [KitOsc](repeating: KitOsc(), count: Hornline.maxPlayers)
    var detune = [Float](repeating: 0, count: Hornline.maxPlayers)
    var panP = [Float](repeating: 0, count: Hornline.maxPlayers)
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
            osc[p].reset(phase: noise.unit())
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
        for i in from..<to {
            let e = env.next()
            var shape: Float = 1
            if artic == 5 {
                // Sforzando: a hard front, a dip, then the swell back.
                shape = t < 0.08 ? 1.3 : (t < 0.5 ? 0.35 + (t - 0.08) / 0.42 * 0.2 : min(1, 0.55 + (t - 0.5) * 0.6))
            }
            let breathLevel = e * shape * (0.25 + 0.75 * dyn) * c.expression
            // Pitch: the attack scoop from below, falls / doits after the release (or after a beat).
            var bendNote = -scoop * 1.5 * expf(-t / 0.04)
            let fallStart = tRel >= 0 ? tRel : 0.35
            if (artic == 2 || artic == 3) && t > fallStart {
                let k = min(1, (t - fallStart) / 0.45)
                bendNote += (artic == 2 ? -9 : 7) * k * k
            }
            vibPh += 5.2 / sr
            if vibPh >= 1 { vibPh -= 1 }
            let vibIn = min(1, max(0, (t - 0.3) / 0.5))
            let n = glide.next() + c.bend + bendNote + KitMath.fastSin(vibPh) * vibDepth * vibIn
            var outL: Float = 0, outR: Float = 0
            for p in 0..<count {
                let inc = KitMath.midiHz(n + detune[p]) / sr
                let s = voice.reed ? osc[p].next(.pulse, inc: inc, width: 0.38) * 0.8 + osc[p].phase * 0.2 : osc[p].next(.saw, inc: inc)
                let (pl, pr) = KitMath.pan(panP[p])
                outL += s * pl; outR += s * pr
            }
            outL *= norm; outR *= norm
            // Brightness follows the breath: more harmonics open the harder it is blown.
            let f0 = KitMath.midiHz(n)
            let open = 1 + (voice.harmonics - 1) * powf(breathLevel, 1.3) * (0.4 + bright * 0.8)
            if i & 7 == 0 || i == from { lp.set(cutoff: min(f0 * open, sr * 0.45), resonance: 0.15, sampleRate: sr) }
            var mid = (outL + outR) * 0.5
            if growl > 0 {
                growlPh += 31 / sr
                if growlPh >= 1 { growlPh -= 1 }
                mid *= 1 + growl * 0.6 * KitMath.fastSin(growlPh) * (0.5 + noise.unit() * 0.5)
            }
            var y = lp.process(mid, .lowpass)
            y = y * 0.7 + formant.process(y, .bandpass) * 0.6
            y += breathBP.process(noise.white(), .bandpass) * breath * 0.15 * breathLevel
            if mute { y = muteBP.process(y, .bandpass) * 1.6 }
            y *= breathLevel * 0.45
            let side = (outL - outR) * 0.5 * breathLevel * 0.2
            l[i] += y + side
            r[i] += y - side
            t += 1 / sr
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
