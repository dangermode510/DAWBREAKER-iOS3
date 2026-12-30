// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - FILTERS of the new lineup
//
// Every filter here is zero-latency. Cutoffs that move (envelopes, LFOs, the wah pedal) refresh
// their coefficients every `controlEvery` samples from glided values, which keeps CPU low and the
// sweeps smooth; while a knob's frequency glides they refresh every sample (no zipper).
// Envelopes listen to the input (left + right), so both sides sweep together.

/// A cheap pitch guess for KEY TRACK: rising zero crossings of the low-passed input, counted over
/// 1024 samples and smoothed. 0 while the input is quiet.
struct PitchGuess {
    private var lp = DAWOnePole()
    private var prev: Float = 0, count = 0, n = 0, fs: Float = 48000
    private(set) var hz: Float = 0
    private var level: Float = 0
    mutating func prepare(sampleRate: Double) { fs = Float(sampleRate); lp.setLowpass(frequency: 900, sampleRate: sampleRate) }
    mutating func reset() { lp.reset(); prev = 0; count = 0; n = 0; hz = 0; level = 0 }
    @inline(__always) mutating func process(_ x: Float) {
        let v = lp.process(x)
        level = max(abs(v), level * 0.9995)
        if prev <= 0 && v > 0 { count += 1 }
        prev = v
        n += 1
        if n >= 1024 {
            let est = level > 0.003 ? Float(count) * fs / 1024 : 0
            if est > 30 && est < 2000 { hz = hz <= 0 ? est : hz + (est - hz) * 0.3 }
            n = 0; count = 0
        }
    }
    /// Cutoff multiplier for KEY TRACK amount 0…1 (middle C = 1).
    @inline(__always) func factor(_ amount: Float) -> Float { hz > 0 && amount > 0 ? powf(hz / 261.6, amount) : 1 }
}

/// Map −1…1 around a centre on a log scale of `octaves` either way.
@inline(__always) private func sweep(_ centre: Float, _ amount: Float, octaves: Float) -> Float { centre * powf(2, amount * octaves) }

// MARK: AUTO WAH — envelope-controlled wah pedals
//
// An envelope follower moves a resonant band-pass filter: play harder, the "wah" opens further.
// SENSITIVITY sets how hard you have to play, RANGE how far it sweeps, Q how vocal it is, DECAY
// how slowly it falls back. ATTACK picks a fast or a soft rise; UP / DOWN which way it sweeps.
// The ENVELOPE needle and the lamp follow the envelope; OUTPUT puts the effect in.

final class AutoWahModule: FXModule, SidechainReceiver {
    enum I { static let sens = 0, range = 1, q = 2, decay = 3, attack = 4, dir = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.autowah", displayName: "AUTO WAH", subtitle: "Envelope wah pedals",
        category: .filter, searchTags: ["auto wah", "envelope", "funk", "touch wah", "quack"],
        parameters: [.dial("aw.sens", "SENSITIVITY", 6), .dial("aw.range", "RANGE", 7), .dial("aw.q", "Q", 6), .dial("aw.decay", "DECAY", 8),
                     .steps("aw.attack", label: "ATTACK", names: ["SOFT", "FAST"], defaultIndex: 1),
                     .steps("aw.dir", label: "DIRECTION", names: ["DOWN", "UP"], defaultIndex: 1), .bypass("aw.bypass")],
        dryWetIsCorrelated: true, make: { AutoWahModule(descriptor: AutoWahModule.descriptor) })
    private var fl = SVF(), fr = SVF(), env = DAWEnvelopeFollower()
    private var sens: Float = 1, range: Float = 3, q: Float = 4, upG = Glide(1), ctl = 0, e: Float = 0
    override func prepareFX() { ctl = 0 }
    override func reset() { super.reset(); fl.reset(); fr.reset(); env.reset(); e = 0 }
    override func update() {
        sens = 2 * powf(30, tenths(p(I.sens)))
        range = 1 + tenths(p(I.range)) * 4                       // octaves of sweep
        q = 1 + tenths(p(I.q)) * 9
        env.set(attack: step(I.attack) == 1 ? 0.002 : 0.025, release: 0.05 + Double(tenths(p(I.decay))) * 0.75, sampleRate: sampleRate)
        upG.target = step(I.dir) == 1 ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let xl = b.left[i], xr = b.right[i]
            e = min(1, env.process(detectorMono(i, (xl + xr) * 0.5)) * sens)
            let u = upG.next(0.003)
            if ctl == 0 {
                let t = 1 - e + (2 * e - 1) * u          // UP: e, DOWN: 1 − e (the lever glides)
                let f = 250 * powf(2, t * range)
                fl.set(cutoff: f, q: q, sampleRate: fs); fr.set(cutoff: f, q: q, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let (ll, bl, _) = fl.process(xl), (lr, br, _) = fr.process(xr)
            // The band-pass sings; a little low-pass keeps the body of the note.
            let g = 1.6 / sqrtf(q)
            b.left[i] = bl * g * 1.4 + ll * 0.25
            b.right[i] = br * g * 1.4 + lr * 0.25
        }
        readoutValue = e      // 0 … 1: the ENVELOPE needle and the lamp
    }
}

// MARK: ENV FILTER — envelope filters
//
// A resonant state-variable filter (LP / BP / HP) whose cutoff the envelope pushes UP or DOWN
// from CUTOFF by DEPTH (up to five octaves). SENSITIVITY, ATTACK and RELEASE shape the envelope;
// the ENVELOPE needle shows it and the green lamp lights while it is open.

final class EnvFilterModule: FXModule, SidechainReceiver {
    enum I { static let sens = 0, attack = 1, release = 2, cutoff = 3, res = 4, depth = 5, mode = 6, dir = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.envfilter", displayName: "ENV FILTER", subtitle: "Envelope filters",
        category: .filter, searchTags: ["envelope filter", "auto filter", "funk", "synth"],
        parameters: [.dial("ef.sens", "SENSITIVITY", 5), .ms("ef.attack", "ATTACK", 0.1, 30, 3), .ms("ef.release", "RELEASE", 10, 3000, 200),
                     .hz("ef.cutoff", "CUTOFF", 20, 20000, 300), .dial("ef.res", "RESONANCE", 5), .dial("ef.depth", "DEPTH", 6),
                     .steps("ef.mode", label: "MODE", names: ["LP", "BP", "HP"], defaultIndex: 0),
                     .steps("ef.dir", label: "DIRECTION", names: ["DOWN", "UP"], defaultIndex: 1), .bypass("ef.bypass")],
        dryWetIsCorrelated: true, make: { EnvFilterModule(descriptor: EnvFilterModule.descriptor) })
    private var fl = SVF(), fr = SVF(), env = DAWEnvelopeFollower()
    private var cutoff = Glide(300), depth = Glide(3), q = Glide(2)
    private var lpG = Glide(1), bpG = Glide(0), hpG = Glide(0)
    private var sens: Float = 1, sign: Float = 1, ctl = 0, e: Float = 0
    override func reset() { super.reset(); fl.reset(); fr.reset(); env.reset(); e = 0 }
    override func update() {
        sens = 2 * powf(30, tenths(p(I.sens)))
        env.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 1000, sampleRate: sampleRate)
        cutoff.target = p(I.cutoff); depth.target = tenths(p(I.depth)) * 5
        q.target = 0.6 + tenths(p(I.res)) * 11
        let m = step(I.mode)
        lpG.target = m == 0 ? 1 : 0; bpG.target = m == 1 ? 1 : 0; hpG.target = m == 2 ? 1 : 0
        sign = step(I.dir) == 1 ? 1 : -1
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let xl = b.left[i], xr = b.right[i]
            e = min(1, env.process(detectorMono(i, (xl + xr) * 0.5)) * sens)
            let c = cutoff.next(), d = depth.next(), qq = q.next()
            if ctl == 0 || cutoff.settling {
                let f = sweep(c, e * sign, octaves: d)
                fl.set(cutoff: f, q: qq, sampleRate: fs); fr.set(cutoff: f, q: qq, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let a = lpG.next(Glide.switchRate), bb = bpG.next(Glide.switchRate) / sqrtf(qq) * 1.5, h = hpG.next(Glide.switchRate)
            let (l1, b1, h1) = fl.process(xl), (l2, b2, h2) = fr.process(xr)
            b.left[i] = l1 * a + b1 * bb + h1 * h
            b.right[i] = l2 * a + b2 * bb + h2 * h
        }
        readoutValue = e
    }
}

// MARK: FILTER C — two-pole synth filters
//
// A resonant low-pass, 12 dB (one state-variable stage, the creamy two-pole sound) or 24 dB (two
// in series), with DRIVE before it, ENV AMOUNT (± five octaves from an envelope of the input) and
// KEY TRACK (the cutoff follows the pitch being played). FILTER IN puts it in; the meter reads
// the output.

final class FilterCModule: FXModule, SidechainReceiver {
    enum I { static let cutoff = 0, res = 1, drive = 2, keyTrack = 3, env = 4, output = 5, slope = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.filterc", displayName: "FILTER C", subtitle: "Two-pole synth filters",
        category: .filter, searchTags: ["filter", "lowpass", "synth", "resonance", "12 db", "24 db"],
        parameters: [.hz("fc.cutoff", "CUTOFF", 20, 20000, 2000), .dial("fc.res", "RESONANCE", 3), .dial("fc.drive", "DRIVE", 2),
                     .pct("fc.keytrack", "KEY TRACK", 0), .num("fc.env", "ENV AMOUNT", -10, 10, 0), .db("fc.output", "OUTPUT", -10, 10, 0),
                     .steps("fc.slope", label: "SLOPE", names: ["12 dB", "24 dB"], defaultIndex: 0), .bypass("fc.bypass")],
        dryWetIsCorrelated: true, make: { FilterCModule(descriptor: FilterCModule.descriptor) })
    private var a1 = SVF(), a2 = SVF(), b1 = SVF(), b2 = SVF()
    private var env = DAWEnvelopeFollower(), pitch = PitchGuess()
    private var cutoff = Glide(2000), q = Glide(1), drive = Glide(1), envAmt = Glide(0), outG = Glide(1), second = Glide(0)
    private var track: Float = 0, ctl = 0
    override func prepareFX() { env.set(attack: 0.004, release: 0.2, sampleRate: sampleRate); pitch.prepare(sampleRate: sampleRate) }
    override func reset() { super.reset(); a1.reset(); a2.reset(); b1.reset(); b2.reset(); env.reset(); pitch.reset() }
    override func update() {
        cutoff.target = p(I.cutoff); q.target = 0.55 + tenths(p(I.res)) * 14
        drive.target = 1 + tenths(p(I.drive)) * 5; envAmt.target = p(I.env) / 10 * 5
        outG.target = dbToLin(p(I.output)); track = p(I.keyTrack) / 100
        second.target = step(I.slope) == 1 ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let d = drive.next(), g = outG.next(), s2 = second.next(), qq = q.next()
            let xl = Shaper.tanhFast(b.left[i] * d) / d, xr = Shaper.tanhFast(b.right[i] * d) / d
            let m = (xl + xr) * 0.5
            let e = env.process(detectorMono(i, m)); pitch.process(m)
            let c = cutoff.next(Glide.sweepRate), ea = envAmt.next()
            if ctl == 0 || cutoff.settling {
                let f = sweep(c * pitch.factor(track), min(1, e * 3), octaves: ea)
                a1.set(cutoff: f, q: qq, sampleRate: fs); a2.set(cutoff: f, q: qq, sampleRate: fs)
                b1.set(cutoff: f, q: 0.707, sampleRate: fs); b2.set(cutoff: f, q: 0.707, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let yl = a1.process(xl).0, yr = a2.process(xr).0
            // 24 dB: a second, unresonant stage after the first (crossfaded in by the switch).
            let zl = b1.process(yl).0, zr = b2.process(yr).0
            b.left[i] = (yl + (zl - yl) * s2) * g
            b.right[i] = (yr + (zr - yr) * s2) * g
        }
    }
}

// MARK: FILTER FORMANT — vowel filter
//
// Three resonant band-passes set to the formants of a sung vowel. VOWEL A and VOWEL B each pick a
// point along A · E · I · O · U, MORPH glides between them, RESONANCE sharpens the formants. The
// A E I O U keys and the letter window show which vowel is sounding; the meter reads the output.

final class FilterFormantModule: FXModule {
    enum I { static let vowelA = 0, vowelB = 1, morph = 2, res = 3, output = 4, bypass = 5 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.formant", displayName: "FILTER FORMANT", subtitle: "Vowel formant filter with morph",
        category: .filter, searchTags: ["formant", "vowel", "talk box", "aeiou", "voice"],
        parameters: [.dial("ff.vowela", "VOWEL A", 0), .dial("ff.vowelb", "VOWEL B", 10), .dial("ff.morph", "MORPH", 0),
                     .dial("ff.res", "RESONANCE", 5), .dial("ff.output", "OUTPUT", 7), .bypass("ff.bypass")],
        dryWetIsCorrelated: true, make: { FilterFormantModule(descriptor: FilterFormantModule.descriptor) })
    // Formants (Hz) and their levels for A E I O U (a sung male voice).
    private static let f1: [Float] = [730, 530, 270, 570, 300], f2: [Float] = [1090, 1840, 2290, 840, 870], f3: [Float] = [2440, 2480, 3010, 2410, 2240]
    private static let g2: [Float] = [0.5, 0.45, 0.3, 0.45, 0.25], g3: [Float] = [0.25, 0.3, 0.25, 0.15, 0.1]
    private var l1 = SVF(), l2 = SVF(), l3 = SVF(), r1 = SVF(), r2 = SVF(), r3 = SVF()
    private var pos = Glide(0), q = Glide(8), outG = Glide(1)
    private var ctl = 0, k2: Float = 0.45, k3: Float = 0.25
    override func reset() { super.reset(); l1.reset(); l2.reset(); l3.reset(); r1.reset(); r2.reset(); r3.reset(); pos.snap() }
    override func update() {
        let a = tenths(p(I.vowelA)) * 4, bv = tenths(p(I.vowelB)) * 4
        pos.target = a + (bv - a) * tenths(p(I.morph))
        q.target = 3 + tenths(p(I.res)) * 17
        outG.target = tenths(p(I.output)) * 1.4
    }
    @inline(__always) private static func at(_ t: [Float], _ x: Float) -> Float {
        let i = min(3, Int(x)), f = x - Float(i)
        return t[i] + (t[i + 1] - t[i]) * f
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let x = pos.next(), qq = q.next()
            if ctl == 0 || pos.settling {
                let a = Self.at(Self.f1, x), c = Self.at(Self.f2, x), d = Self.at(Self.f3, x)
                l1.set(cutoff: a, q: qq, sampleRate: fs); r1.set(cutoff: a, q: qq, sampleRate: fs)
                l2.set(cutoff: c, q: qq, sampleRate: fs); r2.set(cutoff: c, q: qq, sampleRate: fs)
                l3.set(cutoff: d, q: qq * 1.3, sampleRate: fs); r3.set(cutoff: d, q: qq * 1.3, sampleRate: fs)
                k2 = Self.at(Self.g2, x); k3 = Self.at(Self.g3, x)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let g = outG.next() * 2.2 / sqrtf(qq) * 1.6
            let xl = b.left[i], xr = b.right[i]
            b.left[i] = (l1.process(xl).1 + l2.process(xl).1 * k2 + l3.process(xl).1 * k3) * g
            b.right[i] = (r1.process(xr).1 + r2.process(xr).1 * k2 + r3.process(xr).1 * k3) * g
        }
        readoutValue = pos.value      // 0 … 4: A E I O U (the keys and the letter window)
    }
}

// MARK: FILTER M — transistor-ladder filter
//
// The four-stage ladder: CUTOFF, EMPHASIS (resonance, singing into self-oscillation at the top),
// CONTOUR (how far an envelope of the input opens it), DRIVE into the ladder, KEY TRACK, and
// POLES (6 / 12 / 18 / 24 dB). FILTER IN puts it in; the lamp lights with it.

final class FilterMModule: FXModule, SidechainReceiver {
    enum I { static let cutoff = 0, emphasis = 1, contour = 2, drive = 3, keyTrack = 4, output = 5, poles = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.filterm", displayName: "FILTER M", subtitle: "Transistor-ladder filter",
        category: .filter, searchTags: ["ladder", "lowpass", "synth", "filter", "24 db"],
        parameters: [.hz("fm2.cutoff", "CUTOFF", 20, 20000, 1500), .dial("fm2.emphasis", "EMPHASIS", 3), .dial("fm2.contour", "CONTOUR", 0),
                     .dial("fm2.drive", "DRIVE", 2), .pct("fm2.keytrack", "KEY TRACK", 0), .db("fm2.output", "OUTPUT", -60, 6, 0),
                     .steps("fm2.poles", label: "POLES", names: ["6", "12", "18", "24"], defaultIndex: 3), .bypass("fm2.bypass")],
        dryWetIsCorrelated: true, make: { FilterMModule(descriptor: FilterMModule.descriptor) })
    private var ll = Ladder(), lr = Ladder(), env = DAWEnvelopeFollower(), pitch = PitchGuess()
    private var cutoff = Glide(1500), res = Glide(0.3), contour = Glide(0), drive = Glide(1), outG = Glide(1)
    private var poleMix = Glide(4)
    private var track: Float = 0, ctl = 0
    override func prepareFX() { env.set(attack: 0.003, release: 0.25, sampleRate: sampleRate); pitch.prepare(sampleRate: sampleRate) }
    override func reset() { super.reset(); ll.reset(); lr.reset(); env.reset(); pitch.reset() }
    override func update() {
        cutoff.target = p(I.cutoff); res.target = tenths(p(I.emphasis)) * 1.02
        contour.target = tenths(p(I.contour)) * 5; drive.target = 1 + tenths(p(I.drive)) * 6
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output)); track = p(I.keyTrack) / 100
        poleMix.target = Float(step(I.poles) + 1)
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let xl = b.left[i], xr = b.right[i], m = (xl + xr) * 0.5
            let e = env.process(detectorMono(i, m)); pitch.process(m)
            let c = cutoff.next(), ct = contour.next()
            if ctl == 0 || cutoff.settling {
                let f = sweep(c * pitch.factor(track), min(1, e * 3), octaves: ct)
                ll.set(cutoff: f, sampleRate: fs); lr.set(cutoff: f, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let r = res.next(), d = drive.next(), g = outG.next()
            // POLES: the switch glides between the taps so turning it never clicks.
            let pm = poleMix.next(0.01)
            let lo = Int(pm), f = pm - Float(lo)
            let yl = ll.process(xl, res: r, poles: lo, drive: d), yr = lr.process(xr, res: r, poles: lo, drive: d)
            if f > 0.001 && lo < 4 {
                // The ladder's states are shared, so the next tap costs one more read, not a filter.
                let zl = ll.tap(lo + 1, res: r, drive: d), zr = lr.tap(lo + 1, res: r, drive: d)
                b.left[i] = (yl + (zl - yl) * f) * g
                b.right[i] = (yr + (zr - yr) * f) * g
            } else {
                b.left[i] = yl * g; b.right[i] = yr * g
            }
        }
    }
}

// MARK: FILTER PHAZER — a resonant filter or a phaser, swept by one LFO
//
// FILTER: a resonant low-pass swept around CUTOFF. PHASER: eight allpass stages swept around
// CUTOFF with FEEDBACK. PHASE is the sweep speed (with SYNC a note value at the host tempo),
// DEPTH how far it sweeps. The PHASE needle and the lamp follow the sweep.

final class FilterPhazerModule: FXModule {
    enum I { static let cutoff = 0, res = 1, rate = 2, feedback = 3, depth = 4, output = 5, mode = 6, sync = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.filterphazer", displayName: "FILTER PHAZER", subtitle: "Swept resonant filter or eight-stage phaser",
        category: .filter, searchTags: ["phaser", "filter", "sweep", "lfo", "modulation"],
        parameters: [.dial("fp.cutoff", "CUTOFF", 5), .dial("fp.res", "RESONANCE", 4), .dial("fp.rate", "PHASE", 3),
                     .dial("fp.feedback", "FEEDBACK", 5), .dial("fp.depth", "DEPTH", 6), .dial("fp.output", "OUTPUT", 7),
                     .steps("fp.mode", label: "FILTER / PHASER", names: ["FILTER", "PHASER"], defaultIndex: 1),
                     .toggle("fp.sync", label: "SYNC"), .bypass("fp.bypass")],
        dryWetIsCorrelated: true, make: { FilterPhazerModule(descriptor: FilterPhazerModule.descriptor) })
    private var svl = SVF(), svr = SVF(), phl = PhaserStages(), phr = PhaserStages()
    private var centre = Glide(5), depth = Glide(0.6), q = Glide(2), fb = Glide(0.4), outG = Glide(1), phaser = Glide(1)
    private var phase: Double = 0, hz: Double = 0.5, sync = false, rateKnob: Float = 0.3
    private var yl: Float = 0, yr: Float = 0, ctl = 0
    override func reset() { super.reset(); svl.reset(); svr.reset(); phl.reset(); phr.reset(); yl = 0; yr = 0 }
    override func update() {
        centre.target = tenths(p(I.cutoff)); depth.target = tenths(p(I.depth))
        q.target = 0.6 + tenths(p(I.res)) * 9; fb.target = tenths(p(I.feedback)) * 0.85
        outG.target = tenths(p(I.output)) * 1.4
        phaser.target = step(I.mode) == 1 ? 1 : 0
        rateKnob = tenths(p(I.rate)); hz = 0.05 * pow(200, Double(rateKnob))     // 0.05 … 10 Hz
        sync = on(I.sync)
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        let inc = (sync ? FXSync.hz(knob: rateKnob) : hz) / sampleRate
        for i in 0..<b.frames {
            let lfo = LFOShape.triangle(phase)
            phase += inc; if phase >= 1 { phase -= 1 }
            let c = centre.next(), d = depth.next(), qq = q.next()
            if ctl == 0 || centre.settling {
                // CUTOFF 0…10 → 60 Hz … 12 kHz, swept ± DEPTH × 3 octaves.
                let f = 60 * powf(200, c) * powf(2, lfo * d * 3)
                svl.set(cutoff: f, q: qq, sampleRate: fs); svr.set(cutoff: f, q: qq, sampleRate: fs)
                let pf = min(f, 9000)
                phl.set(frequency: pf, sampleRate: fs); phr.set(frequency: pf * 1.1, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let xl = b.left[i], xr = b.right[i], f = fb.next(), g = outG.next(), m = phaser.next()
            let fl = svl.process(xl).0, fr = svr.process(xr).0
            yl = phl.process(xl + yl * f, count: 8); yr = phr.process(xr + yr * f, count: 8)
            let pl = (xl + yl) * 0.5, pr = (xr + yr) * 0.5
            b.left[i] = (fl + (pl - fl) * m) * g
            b.right[i] = (fr + (pr - fr) * m) * g
        }
        readoutValue = (LFOShape.triangle(phase) + 1) * 0.5    // 0 … 1: the PHASE needle
    }
}

// MARK: FILTER R — four-pole synth filters with a separate high-pass
//
// A resonant low-pass (12 or 24 dB) after a non-resonant HIGH PASS, with ENV AMOUNT (POLARITY
// picks whether the envelope opens or closes it) and KEY TRACK. The lamp lights at 24 dB.

final class FilterRModule: FXModule, SidechainReceiver {
    enum I { static let cutoff = 0, res = 1, env = 2, keyTrack = 3, highPass = 4, output = 5, slope = 6, polarity = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.filterr", displayName: "FILTER R", subtitle: "Four-pole synth filters",
        category: .filter, searchTags: ["filter", "lowpass", "highpass", "synth", "resonance", "poly-synth"],
        parameters: [.hz("fr.cutoff", "CUTOFF", 20, 20000, 2000), .dial("fr.res", "RESONANCE", 3), .num("fr.env", "ENV AMOUNT", -10, 10, 0),
                     .pct("fr.keytrack", "KEY TRACK", 0), .hz("fr.highpass", "HIGH PASS", 20, 1000, 20), .db("fr.output", "OUTPUT", -60, 6, 0),
                     .steps("fr.slope", label: "12 / 24 dB", names: ["12 dB", "24 dB"], defaultIndex: 1),
                     .steps("fr.polarity", label: "POLARITY", names: ["−", "+"], defaultIndex: 1), .bypass("fr.bypass")],
        dryWetIsCorrelated: true, make: { FilterRModule(descriptor: FilterRModule.descriptor) })
    private var ll = Ladder(), lr = Ladder(), hp = DAWStereoBiquad(), env = DAWEnvelopeFollower(), pitch = PitchGuess()
    private var cutoff = Glide(2000), res = Glide(0.3), envAmt = Glide(0), outG = Glide(1), four = Glide(1)
    private var track: Float = 0, ctl = 0, lastHP: Float = 0
    override func prepareFX() { env.set(attack: 0.003, release: 0.2, sampleRate: sampleRate); pitch.prepare(sampleRate: sampleRate); lastHP = 0 }
    override func reset() { super.reset(); ll.reset(); lr.reset(); hp.reset(); env.reset(); pitch.reset() }
    override func update() {
        cutoff.target = p(I.cutoff); res.target = tenths(p(I.res)) * 0.98
        envAmt.target = p(I.env) / 10 * 5 * (step(I.polarity) == 1 ? 1 : -1)
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output)); track = p(I.keyTrack) / 100
        four.target = step(I.slope) == 1 ? 1 : 0
        if p(I.highPass) != lastHP { lastHP = p(I.highPass); hp.set(.highpass, frequency: Double(lastHP), q: 0.6, sampleRate: sampleRate) }
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let xl = hp.l.process(b.left[i]), xr = hp.r.process(b.right[i]), m = (xl + xr) * 0.5
            let e = env.process(detectorMono(i, m)); pitch.process(m)
            let c = cutoff.next(), ea = envAmt.next()
            if ctl == 0 || cutoff.settling {
                let f = sweep(c * pitch.factor(track), min(1, e * 3), octaves: ea)
                ll.set(cutoff: f, sampleRate: fs); lr.set(cutoff: f, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let r = res.next(), g = outG.next(), s = four.next()
            let yl = ll.process(xl, res: r, poles: 4, drive: 1.2), yr = lr.process(xr, res: r, poles: 4, drive: 1.2)
            let zl = ll.tap(2, res: r, drive: 1.2), zr = lr.tap(2, res: r, drive: 1.2)
            b.left[i] = (zl + (yl - zl) * s) * g
            b.right[i] = (zr + (yr - zr) * s) * g
        }
    }
}

// MARK: LFO FILTER — a resonant low-pass swept by an LFO
//
// CUTOFF, RESONANCE, and an LFO (RATE, DEPTH up to ± three octaves, WAVE: triangle, sine,
// square or saw) that sweeps the cutoff; PHASE offsets the right side's LFO for a stereo sweep;
// SYNC locks the rate to the tempo. The LFO needle and the lamp follow the left LFO.

final class LFOFilterModule: FXModule {
    enum I { static let cutoff = 0, res = 1, rate = 2, depth = 3, phase = 4, output = 5, wave = 6, sync = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.lfofilter", displayName: "LFO FILTER", subtitle: "Resonant filter swept by an LFO",
        category: .filter, searchTags: ["lfo", "filter", "sweep", "wobble", "auto filter"],
        parameters: [.hz("lf.cutoff", "CUTOFF", 50, 10000, 800), .dial("lf.res", "RESONANCE", 5), .hz("lf.rate", "RATE", 0.05, 10, 1),
                     .pct("lf.depth", "DEPTH", 50), .num("lf.phase", "PHASE", 0, 360, 0), .db("lf.output", "OUTPUT", -60, 6, 0),
                     .steps("lf.wave", label: "WAVE", names: ["TRIANGLE", "SINE", "SQUARE", "SAW"], defaultIndex: 1),
                     .toggle("lf.sync", label: "SYNC"), .bypass("lf.bypass")],
        dryWetIsCorrelated: true, make: { LFOFilterModule(descriptor: LFOFilterModule.descriptor) })
    private var fl = SVF(), fr = SVF()
    private var cutoff = Glide(800), depth = Glide(0.5), q = Glide(2), offset = Glide(0), outG = Glide(1)
    private var phase: Double = 0, hz: Double = 1, sync = false, wave = 1, ctl = 0, lfoL: Float = 0, lfoR: Float = 0
    override func reset() { super.reset(); fl.reset(); fr.reset() }
    override func update() {
        cutoff.target = p(I.cutoff); depth.target = p(I.depth) / 100 * 3
        q.target = 0.6 + tenths(p(I.res)) * 11; offset.target = p(I.phase) / 360
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        hz = Double(p(I.rate)); sync = on(I.sync)
        wave = [1, 0, 2, 3][min(3, max(0, step(I.wave)))]     // panel order → LFOShape order (sine, tri, square, saw)
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        let inc = (sync ? FXSync.hz(knob: Float(log(hz / 0.05) / log(200))) : hz) / sampleRate
        for i in 0..<b.frames {
            phase += inc; if phase >= 1 { phase -= 1 }
            let c = cutoff.next(Glide.sweepRate), d = depth.next(), qq = q.next(), off = offset.next()
            if ctl == 0 {
                // A touch of slew (about 1 ms): a new WAVE or a square's edge never jumps.
                lfoL += (LFOShape.value(phase, wave) - lfoL) * 0.2
                lfoR += (LFOShape.value(phase + Double(off), wave) - lfoR) * 0.2
            }
            if ctl == 0 || cutoff.settling || depth.settling {
                fl.set(cutoff: c * powf(2, lfoL * d), q: qq, sampleRate: fs)
                fr.set(cutoff: c * powf(2, lfoR * d), q: qq, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let g = outG.next()
            b.left[i] = fl.process(b.left[i]).0 * g
            b.right[i] = fr.process(b.right[i]).0 * g
        }
        readoutValue = lfoL       // −1 … 1: the LFO needle and the lamp
    }
}

// MARK: WAH — inductor wah pedals
//
// A resonant band-pass with the pedal's sweep (about 350 Hz heel down to 2.2 kHz toe down; RANGE
// widens or narrows it, Q sets how vocal). POSITION is the pedal; AUTO lets an envelope of the
// input rock it instead (the slider then shows where the pedal is). EFFECT IN puts it in.

final class WahModule: FXModule, SidechainReceiver {
    enum I { static let range = 0, q = 1, position = 2, auto = 3, output = 4, bypass = 5 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.wah", displayName: "WAH", subtitle: "Inductor wah pedals",
        category: .filter, searchTags: ["wah", "pedal", "cry", "funk", "guitar"],
        parameters: [.dial("wah.range", "RANGE", 5), .dial("wah.q", "Q", 5), .dial("wah.position", "POSITION", 5),
                     .steps("wah.auto", label: "MODE", names: ["MANUAL", "AUTO"], defaultIndex: 0), .dial("wah.output", "OUTPUT", 6),
                     .bypass("wah.bypass")],
        dryWetIsCorrelated: true, make: { WahModule(descriptor: WahModule.descriptor) })
    private var fl = SVF(), fr = SVF(), env = DAWEnvelopeFollower(), hp = DAWStereoBiquad()
    private var pos = Glide(0.5), q = Glide(4), outG = Glide(1)
    private var lo: Float = 350, hi: Float = 2200, auto = false, ctl = 0, pedal: Float = 0.5
    override func prepareFX() {
        env.set(attack: 0.006, release: 0.18, sampleRate: sampleRate)
        hp.set(.highpass, frequency: 120, q: 0.6, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); fl.reset(); fr.reset(); env.reset(); hp.reset() }
    override func update() {
        let r = tenths(p(I.range))
        lo = 450 / (1 + r * 0.8); hi = 1500 * (1 + r * 0.9)          // 450–1.5k narrow … 250–2.85k wide
        q.target = 1.5 + tenths(p(I.q)) * 8
        pos.target = tenths(p(I.position)); auto = step(I.auto) == 1
        outG.target = tenths(p(I.output)) * 1.6
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let xl = b.left[i], xr = b.right[i]
            let e = env.process(detectorMono(i, (xl + xr) * 0.5))
            let manual = pos.next(), qq = q.next()
            if ctl == 0 || pos.settling {
                pedal = auto ? min(1, e * 6) : manual
                let f = lo * powf(hi / lo, pedal)
                fl.set(cutoff: f, q: qq, sampleRate: fs); fr.set(cutoff: f, q: qq, sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            let g = outG.next() * 2 / sqrtf(qq)
            // The inductor wah keeps some low end under the peak.
            let (l1, b1, _) = fl.process(xl), (l2, b2, _) = fr.process(xr)
            b.left[i] = hp.l.process(b1 * g * 1.5 + l1 * 0.12)
            b.right[i] = hp.r.process(b2 * g * 1.5 + l2 * 0.12)
        }
        readoutValue = pedal      // 0 … 1: where the pedal is (the slider in AUTO)
    }
}
