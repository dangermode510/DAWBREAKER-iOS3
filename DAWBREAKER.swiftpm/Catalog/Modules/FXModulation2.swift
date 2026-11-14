// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MODULATION, part two: flangers, phasers, tremolos, rotary, FM, slicer

/// LFO rate for a knob that either runs free (Hz) or, with SYNC, picks a note value.
@inline(__always) private func lfoHz(free hz: Double, sync: Bool, knob01: Float) -> Double {
    sync ? FXSync.hz(knob: knob01) : hz
}

// MARK: FLANGER — studio / pedal flangers
//
// A short modulated delay (DELAY 0.1 … 20 ms swept by DEPTH at RATE) mixed back with the
// input, with FEEDBACK (±) for the jet-plane resonance. POLARITY flips the delayed voice (the
// hollow "negative" flange); SYNC locks RATE to the tempo. The L / R lamps follow each side's
// sweep (the right side runs a quarter cycle behind), and the PHASE meter shows the sweep.

final class FlangerModule: FXModule {
    enum I { static let rate = 0, depth = 1, delay = 2, feedback = 3, polarity = 4, sync = 5, output = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.flanger", displayName: "FLANGER", subtitle: "Stereo through-zero style flanger",
        category: .modulation, searchTags: ["flanger", "jet", "sweep", "modulation"],
        parameters: [.hz("fl.rate", "RATE", 0.1, 10, 0.5), .pct("fl.depth", "DEPTH", 50), .ms("fl.delay", "DELAY", 0.1, 20, 2),
                     .pct("fl.feedback", "FEEDBACK", 40, -100, 100), .steps("fl.polarity", label: "POLARITY", names: ["−", "+"], defaultIndex: 1),
                     .toggle("fl.sync", label: "SYNC"), .db("fl.output", "OUTPUT", -60, 12, 0), .bypass("fl.bypass")],
        dryWetIsCorrelated: true, make: { FlangerModule(descriptor: FlangerModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var phase: Double = 0, hz: Double = 0.5
    private var center = Glide(96), depth = Glide(0), fb = Glide(0), pol = Glide(1), outG = Glide(1)
    private var fl: Float = 0, fr: Float = 0
    private var sync = false, rateKnob: Float = 0.5
    override func prepareFX() { dl.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.05, sampleRate: sampleRate) }
    override func reset() { super.reset(); dl.reset(); dr.reset(); fl = 0; fr = 0 }
    override func update() {
        let fs = Float(sampleRate)
        center.target = max(2, p(I.delay) / 1000 * fs)
        depth.target = p(I.depth) / 100
        fb.target = p(I.feedback) / 100 * 0.92
        pol.target = step(I.polarity) == 0 ? -1 : 1
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        sync = on(I.sync); hz = Double(p(I.rate)); rateKnob = Float(log(hz / 0.1) / log(100))
    }
    override func renderFX(_ b: StereoBlock) {
        let inc = lfoHz(free: hz, sync: sync, knob01: rateKnob) / sampleRate
        for i in 0..<b.frames {
            let c = center.next(), d = depth.next(), f = fb.next(), s = pol.next(), g = outG.next()
            // Triangle sweep (the classic flanger's smooth jet), both sides a quarter apart.
            let ml = LFOShape.triangle(phase), mr = LFOShape.triangle(phase + 0.25)
            phase += inc; if phase >= 1 { phase -= 1 }
            let swing = c * 0.9 * d
            let tl = max(1.2, c + ml * swing), tr = max(1.2, c + mr * swing)
            let wl = dl.read(tl), wr = dr.read(tr)
            let xl = b.left[i], xr = b.right[i]
            dl.push(Shaper.tanhFast(xl + wl * f)); dr.push(Shaper.tanhFast(xr + wr * f))
            b.left[i] = (xl + wl * s) * 0.6 * g
            b.right[i] = (xr + wr * s) * 0.6 * g
        }
        readoutValue = LFOShape.triangle(phase)   // −1 … 1: the PHASE needle and the L / R lamps
    }
}

// MARK: OPTO TREMOLO — photocell tremolo of tube amps
//
// The LFO lights a lamp and a photocell follows it, so the gain rises quickly and falls with the
// cell's slower decay (the soft, throbbing opto feel), not a plain sine. SHAPE morphs the LFO
// from sine through square to ramp, BIAS leans the swing toward loud (+) or quiet (−). The lamp
// on the panel is the bulb: it glows with the LFO.

final class OptoTremoloModule: FXModule {
    enum I { static let rate = 0, depth = 1, shape = 2, bias = 3, sync = 4, output = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.optotremolo", displayName: "OPTO TREMOLO", subtitle: "Photocell amp tremolo",
        category: .modulation, searchTags: ["tremolo", "opto", "amp", "vintage", "pulse"],
        parameters: [.num("ot.rate", "RATE", 0, 20, 5), .pct("ot.depth", "DEPTH", 50), .dial("ot.shape", "SHAPE", 0),
                     .num("ot.bias", "BIAS", -1, 1, 0), .toggle("ot.sync", label: "SYNC"), .db("ot.output", "OUTPUT", -18, 12, 0), .bypass("ot.bypass")],
        dryWetIsCorrelated: true, make: { OptoTremoloModule(descriptor: OptoTremoloModule.descriptor) })
    private var phase: Double = 0, hz: Double = 5, sync = false, shape: Float = 0
    private var depth = Glide(0.5), bias = Glide(0), outG = Glide(1)
    private var cell: Float = 1, up: Float = 0.01, down: Float = 0.002
    override func update() {
        hz = Double(max(0.05, p(I.rate))); sync = on(I.sync); shape = tenths(p(I.shape))
        depth.target = p(I.depth) / 100; bias.target = p(I.bias); outG.target = dbToLin(p(I.output))
        let fs = Float(sampleRate)
        up = 1 - expf(-1 / (0.004 * fs)); down = 1 - expf(-1 / (0.025 * fs))
    }
    override func renderFX(_ b: StereoBlock) {
        let inc = lfoHz(free: hz, sync: sync, knob01: Float(hz / 20)) / sampleRate
        for i in 0..<b.frames {
            let s = shape
            let sine = LFOShape.sine(phase), sq = LFOShape.square(phase), ramp = LFOShape.saw(phase)
            let l = s < 0.5 ? sine + (sq - sine) * s * 2 : sq + (ramp - sq) * (s - 0.5) * 2
            phase += inc; if phase >= 1 { phase -= 1 }
            let bi = bias.next(), d = depth.next(), g = outG.next()
            // Lamp brightness 0…1, leaned by BIAS; the cell follows (fast up, slow down).
            let lamp = clampF(l * 0.5 + 0.5 + bi * 0.35, 0, 1)
            cell += (lamp - cell) * (lamp > cell ? up : down)
            // The cell's resistance goes with the log of the light, so the swing is even in dB:
            // DEPTH 100 dips 30 dB with the lamp out, 50 dips 15.
            let gain = dbToLin(-30 * d * (1 - cell))
            b.left[i] *= gain * g; b.right[i] *= gain * g
        }
        readoutValue = cell * 2 - 1
    }
}

// MARK: PHAZER 90 / SMALL PHAZER / PHAZER 10 — phase shifter pedals
//
// One engine: allpass stages swept by an LFO, mixed with the dry signal so notches move through
// the sound. PHAZER 90: four stages, SPEED, SCRIPT (smooth, gentle) or BLOCK (feedback for the
// more vocal later version). SMALL PHAZER: the two-knob little brother; COLOR I / II is the same
// gentle / resonant choice. PHAZER 10: two to ten stages, INTENSITY (sweep width and feedback)
// and MODE: CLASSIC, VINTAGE (narrower, warmer), WIDE (both sides opposite) and RESONANT.

final class PhazerModule: FXModule {
    enum Model { case p90, small, p10 }
    private let model: Model
    // Index map per model (filled in init).
    private let iSpeed: Int, iOut: Int, iColor: Int, iIntensity: Int, iStages: Int, iMode: Int, iBypass: Int, iEffect: Int
    override var bypassIndex: Int? { iBypass }

    static let descriptor90: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.phazer90", displayName: "PHAZER 90", subtitle: "Orange phaser",
        category: .modulation, searchTags: ["phaser", "orange", "swirl", "modulation"],
        parameters: [.dial("p90.speed", "SPEED", 4), .steps("p90.script", label: "SCRIPT", names: ["SCRIPT", "BLOCK"], defaultIndex: 0),
                     .toggle("p90.in", label: "EFFECT IN", defaultOn: true), .dial("p90.output", "OUTPUT", 5), .bypass("p90.bypass")],
        dryWetIsCorrelated: true, make: { PhazerModule(model: .p90, descriptor: PhazerModule.descriptor90) })
    static let descriptorSmall: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.smallphazer", displayName: "SMALL PHAZER", subtitle: "Little two-knob phaser",
        category: .modulation, searchTags: ["phaser", "swirl", "modulation"],
        parameters: [.hz("sp.rate", "RATE", 0.1, 10, 0.8), .db("sp.output", "OUTPUT", -60, 12, 0),
                     .steps("sp.color", label: "COLOR", names: ["I", "II"], defaultIndex: 0), .toggle("sp.in", label: "EFFECT IN", defaultOn: true),
                     .bypass("sp.bypass")],
        dryWetIsCorrelated: true, make: { PhazerModule(model: .small, descriptor: PhazerModule.descriptorSmall) })
    static let descriptor10: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.phazer10", displayName: "PHAZER 10", subtitle: "Two to ten stage phaser",
        category: .modulation, searchTags: ["phaser", "stages", "resonant", "swirl", "modulation"],
        parameters: [.dial("p10.speed", "SPEED", 4), .dial("p10.intensity", "INTENSITY", 5), .num("p10.stages", "STAGES", 2, 10, 4),
                     .steps("p10.mode", label: "MODE", names: ["WIDE", "CLASSIC", "VINTAGE", "RESONANT"], defaultIndex: 1),
                     .dial("p10.output", "OUTPUT", 5), .toggle("p10.in", label: "EFFECT", defaultOn: true), .bypass("p10.bypass")],
        dryWetIsCorrelated: true, make: { PhazerModule(model: .p10, descriptor: PhazerModule.descriptor10) })

    private var stL = PhaserStages(), stR = PhaserStages()
    private var phase: Double = 0, hz: Double = 0.5
    private var fbAmt: Float = 0, lo: Float = 200, hi: Float = 2000, stagesN = 4, opposite = false
    private var fb = Glide(0), wet = Glide(1), outG = Glide(1), stagesMix = Glide(4)
    private var yl: Float = 0, yr: Float = 0, ctl = 0

    init(model: Model, descriptor: ProcessorDescriptor) {
        self.model = model
        switch model {
        case .p90: iSpeed = 0; iColor = 1; iEffect = 2; iOut = 3; iBypass = 4; iIntensity = -1; iStages = -1; iMode = -1
        case .small: iSpeed = 0; iOut = 1; iColor = 2; iEffect = 3; iBypass = 4; iIntensity = -1; iStages = -1; iMode = -1
        case .p10: iSpeed = 0; iIntensity = 1; iStages = 2; iMode = 3; iOut = 4; iEffect = 5; iBypass = 6; iColor = -1
        }
        super.init(descriptor: descriptor)
    }

    override func reset() { super.reset(); stL.reset(); stR.reset(); yl = 0; yr = 0 }
    override func update() {
        wet.target = on(iEffect) ? 1 : 0
        switch model {
        case .p90:
            hz = 0.08 * pow(100, Double(tenths(p(iSpeed))))       // 0.08 … 8 Hz
            fbAmt = step(iColor) == 1 ? 0.45 : 0
            stagesN = 4; lo = 180; hi = 1800; opposite = false
            outG.target = tenths(p(iOut)) * 2
        case .small:
            hz = Double(p(iSpeed))
            fbAmt = step(iColor) == 1 ? 0.55 : 0.1
            stagesN = 4; lo = 150; hi = 2500; opposite = false
            outG.target = p(iOut) <= -59.5 ? 0 : dbToLin(p(iOut))
        case .p10:
            hz = 0.05 * pow(160, Double(tenths(p(iSpeed))))       // 0.05 … 8 Hz
            let inten = tenths(p(iIntensity))
            stagesN = max(2, min(10, Int((p(iStages) / 2).rounded()) * 2))
            let mode = step(iMode)
            opposite = mode == 0
            fbAmt = (mode == 3 ? 0.8 : mode == 2 ? 0.25 : 0.4) * inten
            lo = mode == 2 ? 300 : 120; hi = (mode == 2 ? 1500 : 4000) * (0.4 + 0.6 * inten)
            outG.target = tenths(p(iOut)) * 2
        }
        fb.target = fbAmt
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate), inc = hz / sampleRate
        let n = stagesN
        for i in 0..<b.frames {
            if ctl == 0 {
                // Sweep exponentially between lo and hi (equal time per octave, like the pedals).
                let ml = LFOShape.triangle(phase) * 0.5 + 0.5
                let mr = opposite ? 1 - ml : ml
                stL.set(frequency: lo * powf(hi / lo, ml), sampleRate: fs)
                stR.set(frequency: lo * powf(hi / lo, mr), sampleRate: fs)
            }
            ctl += 1; if ctl >= controlEvery { ctl = 0 }
            phase += inc; if phase >= 1 { phase -= 1 }
            let f = fb.next(), w = wet.next(Glide.switchRate), g = outG.next()
            let xl = b.left[i], xr = b.right[i]
            yl = stL.process(xl + yl * f, count: n); yr = stR.process(xr + yr * f, count: n)
            yl = Shaper.tanhFast(yl); yr = Shaper.tanhFast(yr)
            b.left[i] = (xl + (xl + yl) * 0.5 * w - xl * w) * g
            b.right[i] = (xr + (xr + yr) * 0.5 * w - xr * w) * g
        }
        readoutValue = LFOShape.triangle(phase)
    }
}

// MARK: FM MODULATION — audio-rate pitch modulation
//
// A carrier oscillator (CARRIER 20 Hz … 5 kHz, WAVE sine / triangle / square / ramp) moves a
// very short delay, which is frequency modulation of the audio itself: INDEX sets how far
// (sidebands appear as it rises), FEEDBACK feeds the carrier back into its own phase (brighter,
// noisier carrier), MOD RATE slowly sweeps the carrier pitch, SPREAD puts the right side's
// carrier out of phase. The window shows the carrier; the red lamp blinks with it, the amber
// lamp with the MOD RATE sweep.

final class FMModulationModule: FXModule {
    enum I { static let carrier = 0, modRate = 1, index = 2, feedback = 3, spread = 4, output = 5, wave = 6, sync = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.fmmod", displayName: "FM MODULATION", subtitle: "Audio-rate frequency modulator",
        category: .modulation, searchTags: ["fm", "frequency modulation", "metallic", "sidebands", "vibrato"],
        parameters: [.hz("fm.carrier", "CARRIER", 20, 5000, 250), .hz("fm.modrate", "MOD RATE", 0.1, 50, 2), .dial("fm.index", "INDEX", 3),
                     .num("fm.feedback", "FEEDBACK", -1, 1, 0), .pct("fm.spread", "SPREAD", 30), .db("fm.output", "OUTPUT", -60, 6, 0),
                     .steps("fm.wave", label: "WAVE", names: ["SINE", "TRIANGLE", "SQUARE", "RAMP"], defaultIndex: 0),
                     .toggle("fm.sync", label: "SYNC"), .bypass("fm.bypass")],
        dryWetIsCorrelated: true, make: { FMModulationModule(descriptor: FMModulationModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var cPhase: Double = 0, mPhase: Double = 0, lastC: Float = 0
    private var carrier = Glide(250), index = Glide(0.3), fbG = Glide(0), spread = Glide(0.15), outG = Glide(1)
    private var wave = 0, modHz: Double = 2, sync = false
    override func prepareFX() { dl.prepare(maxSeconds: 0.03, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.03, sampleRate: sampleRate) }
    override func reset() { super.reset(); dl.reset(); dr.reset(); lastC = 0 }
    override func update() {
        carrier.target = p(I.carrier); index.target = tenths(p(I.index)); fbG.target = p(I.feedback) * 0.6
        spread.target = p(I.spread) / 100 * 0.5; outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        wave = step(I.wave); modHz = Double(p(I.modRate)); sync = on(I.sync)
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        let mInc = lfoHz(free: modHz, sync: sync, knob01: Float(log(modHz / 0.1) / log(500))) / sampleRate
        for i in 0..<b.frames {
            let sweep = LFOShape.sine(mPhase); mPhase += mInc; if mPhase >= 1 { mPhase -= 1 }
            let fc = carrier.next(Glide.delayRate) * powf(2, sweep * 0.5)
            let fbk = fbG.next()
            cPhase += Double(fc / fs); if cPhase >= 1 { cPhase -= 1 }
            let pc = cPhase + Double(lastC * fbk * 0.25)
            let cl = LFOShape.value(pc, wave), cr = LFOShape.value(pc + Double(spread.next()), wave)
            lastC = cl
            // Index → peak delay swing: β = 2π·fc·A, up to β ≈ 6 (capped at 5 ms).
            let ampS = min(index.next() * 6 / (2 * Float.pi * max(fc, 20)), 0.005) * fs
            let xl = b.left[i], xr = b.right[i]
            dl.push(xl); dr.push(xr)
            let g = outG.next()
            // The swing rides just above zero delay (one sample of headroom), so the module adds
            // no fixed latency: at INDEX 0 the output is the input, a sample late.
            let base = ampS + 1
            b.left[i] = dl.read(base + cl * ampS) * g
            b.right[i] = dr.read(base + cr * ampS) * g
        }
        readoutValue = sinf(Float(mPhase) * 2 * .pi)
    }
}

// MARK: ROTARY SPEAKER — rotating-speaker cabinet
//
// A tube preamp (DRIVE) into a crossover at 800 Hz: the treble horn and the bass drum each spin
// at their own speed, with Doppler (a moving delay) and the level swing as they face toward and
// away from the two mics (left / right). SLOW / FAST / STOP pick the speed; the rotors take
// ACCEL to get there (the horn is lighter and arrives first). BALANCE trades horn against drum.
// The DRIVE needle reads the preamp, the DISTANCE needle the horn's speed.

final class RotarySpeakerModule: FXModule {
    enum I { static let slow = 0, fast = 1, accel = 2, balance = 3, speed = 4, drive = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.rotary", displayName: "ROTARY SPEAKER", subtitle: "Rotating speaker cabinet",
        category: .modulation, searchTags: ["rotary", "organ", "chorale", "tremolo", "doppler"],
        parameters: [.dial("rot.slow", "SLOW SPEED", 4), .dial("rot.fast", "FAST SPEED", 6), .dial("rot.accel", "ACCEL", 5),
                     .num("rot.balance", "BALANCE", -1, 1, 0), .steps("rot.speed", label: "SPEED", names: ["SLOW", "FAST", "STOP"], defaultIndex: 0),
                     .toggle("rot.drive", label: "DRIVE"), .bypass("rot.bypass")],
        dryWetIsCorrelated: true, make: { RotarySpeakerModule(descriptor: RotarySpeakerModule.descriptor) })
    private var xo = LR4()
    private let hornL = DelayLine(), hornR = DelayLine(), drumL = DelayLine(), drumR = DelayLine()
    private var hornHz: Float = 0.8, drumHz: Float = 0.7, hornTarget: Float = 0.8, drumTarget: Float = 0.7
    private var hornPh: Float = 0, drumPh: Float = 0
    private var hornK: Float = 0.0001, drumK: Float = 0.00005
    private var balance = Glide(0), driveAmt = Glide(1)
    private var level: Float = 0
    /// After a load or reset the rotors are already at the set speed: they only spin up or down
    /// over ACCEL when SPEED changes while playing.
    private var atSpeed = false
    override func prepareFX() {
        for d in [hornL, hornR, drumL, drumR] { d.prepare(maxSeconds: 0.01, sampleRate: sampleRate) }
        xo.set(frequency: 800, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); xo.reset(); hornL.reset(); hornR.reset(); drumL.reset(); drumR.reset(); atSpeed = false }
    override func update() {
        let sp = step(I.speed)
        let slow = 0.3 + tenths(p(I.slow)) * 1.2       // 0.3 … 1.5 Hz (chorale)
        let fast = 4.5 + tenths(p(I.fast)) * 3.0       // 4.5 … 7.5 Hz (tremolo)
        hornTarget = sp == 2 ? 0 : (sp == 1 ? fast : slow)
        drumTarget = sp == 2 ? 0 : (sp == 1 ? fast * 0.88 : slow * 0.85)
        // ACCEL: ~0.3 s … 3 s for the horn, the drum about three times slower.
        let t = 0.3 + (1 - tenths(p(I.accel))) * 2.7
        let fs = Float(sampleRate)
        hornK = 1 - expf(-1 / (t * fs)); drumK = 1 - expf(-1 / (t * 3 * fs))
        if !atSpeed { hornHz = hornTarget; drumHz = drumTarget; atSpeed = true }
        balance.target = p(I.balance)
        driveAmt.target = on(I.drive) ? 4 : 1.2
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        let hornDepth = 0.00035 * fs, drumDepth = 0.00025 * fs, base = hornDepth + 2   // Doppler swing only: no fixed delay
        var pk: Float = 0
        for i in 0..<b.frames {
            hornHz += (hornTarget - hornHz) * hornK; drumHz += (drumTarget - drumHz) * drumK
            hornPh += hornHz / fs; if hornPh >= 1 { hornPh -= 1 }
            drumPh += drumHz / fs; if drumPh >= 1 { drumPh -= 1 }
            let d = driveAmt.next(Glide.switchRate)
            let m = Shaper.tanhFast((b.left[i] + b.right[i]) * 0.5 * d) / Shaper.tanhFast(d) * 1.1
            pk = max(pk, abs(m))
            let (lo, hi) = xo.split(m)
            let hs = sinf(hornPh * 2 * .pi), hc = cosf(hornPh * 2 * .pi)
            let ds = sinf(drumPh * 2 * .pi), dc = cosf(drumPh * 2 * .pi)
            hornL.push(hi); hornR.push(hi); drumL.push(lo); drumR.push(lo)
            // Mics at ±90°: the horn comes toward one as it leaves the other.
            let hl = hornL.read(base + hs * hornDepth) * (0.72 + 0.28 * hc)
            let hr = hornR.read(base - hs * hornDepth) * (0.72 - 0.28 * hc)
            let dl = drumL.read(base + ds * drumDepth) * (0.85 + 0.15 * dc)
            let dr = drumR.read(base - ds * drumDepth) * (0.85 - 0.15 * dc)
            let bal = balance.next()
            let hg = min(1, 1 + bal), dg = min(1, 1 - bal)
            b.left[i] = hl * hg + dl * dg
            b.right[i] = hr * hg + dr * dg
        }
        level = pk
        readoutValue = hornHz      // Hz: the DISTANCE needle and the face's rotor speed
    }
    var preampPeak: Float { level }
}

// MARK: MULTI CHORUS — up to sixteen voices
//
// One delay line per side read by up to 16 voices, each with its own LFO phase and a slightly
// different rate (DETUNE), spread across the stereo field by WIDTH. VOICES, RATE, DEPTH and
// DELAY as printed; the three lamps light as the voice count passes 1, 6 and 11.

final class MultiChorusModule: FXModule {
    enum I { static let voices = 0, rate = 1, depth = 2, delay = 3, detune = 4, width = 5, sync = 6, output = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.multichorus", displayName: "MULTI CHORUS", subtitle: "Up to sixteen chorus voices",
        category: .modulation, searchTags: ["chorus", "ensemble", "voices", "wide", "detune", "modulation"],
        parameters: [.num("mc.voices", "VOICES", 1, 16, 4), .hz("mc.rate", "RATE", 0.05, 10, 0.6), .pct("mc.depth", "DEPTH", 40),
                     .ms("mc.delay", "DELAY", 0.5, 50, 12), .num("mc.detune", "DETUNE", 0, 50, 15), .pct("mc.width", "WIDTH", 80),
                     .toggle("mc.sync", label: "SYNC"), .db("mc.output", "OUTPUT", -60, 12, 0), .bypass("mc.bypass")],
        dryWetIsCorrelated: true, make: { MultiChorusModule(descriptor: MultiChorusModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var phases = [Double](repeating: 0, count: 16)
    private var pans = [Float](repeating: 0, count: 16)
    private var voices = 4, hz: Double = 0.6, detune: Double = 0.15, sync = false
    private var center = Glide(576), depth = Glide(0), width = Glide(0.8), outG = Glide(1), count = Glide(4)
    override func prepareFX() {
        dl.prepare(maxSeconds: 0.08, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.08, sampleRate: sampleRate)
        for v in 0..<16 { phases[v] = Double(v) / 16 * 0.618; pans[v] = v % 2 == 0 ? -1 + Float(v) / 16 : 1 - Float(v) / 16 }
    }
    override func reset() { super.reset(); dl.reset(); dr.reset() }
    override func update() {
        voices = max(1, min(16, Int(p(I.voices).rounded())))
        count.target = Float(voices)
        hz = Double(p(I.rate)); detune = Double(p(I.detune)) / 100; sync = on(I.sync)
        center.target = p(I.delay) / 1000 * Float(sampleRate)
        depth.target = p(I.depth) / 100 * 0.004 * Float(sampleRate)
        width.target = p(I.width) / 100
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
    }
    override func renderFX(_ b: StereoBlock) {
        let base = lfoHz(free: hz, sync: sync, knob01: Float(log(hz / 0.05) / log(200))) / sampleRate
        let n = voices
        for i in 0..<b.frames {
            let c = center.next(Glide.delayRate), d = min(depth.next(), c * 0.9), w = width.next(), g = outG.next()
            let cnt = count.next(0.002)
            let xl = b.left[i], xr = b.right[i]
            dl.push(xl); dr.push(xr)
            var sl: Float = 0, sr: Float = 0
            for v in 0..<min(16, n + 1) {
                // The voice being added or removed fades in / out with the gliding count.
                let wv = clampF(cnt - Float(v), 0, 1)
                if wv <= 0 { continue }
                let m = LFOShape.sine(phases[v])
                phases[v] += base * (1 + detune * (Double(v % 5) - 2) * 0.25); if phases[v] >= 1 { phases[v] -= 1 }
                let t = max(1, c + m * d)
                let pan = pans[v] * w
                let a = dl.read(t), bb = dr.read(t)
                sl += a * (0.5 - pan * 0.5) * wv
                sr += bb * (0.5 + pan * 0.5) * wv
            }
            let norm = 1 / sqrtf(max(cnt, 1))
            b.left[i] = (xl + sl * norm * 1.4) * 0.7 * g
            b.right[i] = (xr + sr * norm * 1.4) * 0.7 * g
        }
        readoutValue = Float(n)
    }
}

// MARK: TREMOLO — stereo tremolo with SHAPE and PHASE
//
// RATE 0.1 … 10 Hz (SYNC: note values), DEPTH, SHAPE from sine to a soft square, PHASE puts
// the right side 0 … 180° away (STEREO on: a ping-pong pan at 180°). The PULSE lamp beats.

final class TremoloModule: FXModule {
    enum I { static let rate = 0, depth = 1, shape = 2, phase = 3, sync = 4, stereo = 5, output = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tremolo", displayName: "TREMOLO", subtitle: "Stereo tremolo",
        category: .modulation, searchTags: ["tremolo", "pulse", "stereo", "pan", "amplitude"],
        parameters: [.hz("tr.rate", "RATE", 0.1, 10, 4), .pct("tr.depth", "DEPTH", 50), .dial("tr.shape", "SHAPE", 0),
                     .num("tr.phase", "PHASE", 0, 180, 0), .toggle("tr.sync", label: "SYNC"), .toggle("tr.stereo", label: "STEREO"),
                     .db("tr.output", "OUTPUT", -12, 12, 0), .bypass("tr.bypass")],
        dryWetIsCorrelated: true, make: { TremoloModule(descriptor: TremoloModule.descriptor) })
    private var phase: Double = 0, hz: Double = 4, sync = false
    private var depth = Glide(0.5), shape = Glide(0), off = Glide(0), outG = Glide(1)
    override func update() {
        hz = Double(p(I.rate)); sync = on(I.sync)
        depth.target = p(I.depth) / 100; shape.target = tenths(p(I.shape))
        off.target = on(I.stereo) ? p(I.phase) / 360 : 0
        outG.target = dbToLin(p(I.output))
    }
    override func renderFX(_ b: StereoBlock) {
        let inc = lfoHz(free: hz, sync: sync, knob01: Float(log(hz / 0.1) / log(100))) / sampleRate
        for i in 0..<b.frames {
            let s = shape.next(), d = depth.next(), o = Double(off.next()), g = outG.next()
            func lfo(_ p: Double) -> Float {
                let sn = LFOShape.sine(p)
                return sn + (Shaper.tanhFast(sn * 6) - sn) * s
            }
            let gl = 1 - d * (0.5 - 0.5 * lfo(phase)), gr = 1 - d * (0.5 - 0.5 * lfo(phase + o))
            phase += inc; if phase >= 1 { phase -= 1 }
            b.left[i] *= gl * g; b.right[i] *= gr * g
        }
        readoutValue = LFOShape.sine(phase)
    }
}

// MARK: SLICER — rhythmic gate
//
// Eight patterns of sixteen steps gate the audio at RATE (note values at the host tempo). DUTY
// is how long each open step stays open, ATTACK softens the edges, DEPTH how far closed steps
// close. HOLD stops the pattern on the current step. The LED row shows the step; the meter the
// gate.

final class SlicerModule: FXModule {
    enum I { static let pattern = 0, rate = 1, depth = 2, duty = 3, sync = 4, hold = 5, attack = 6, output = 7, power = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.slicer", displayName: "SLICER", subtitle: "Rhythmic pattern gate",
        category: .modulation, searchTags: ["slicer", "gate", "trance gate", "chop", "rhythm", "stutter"],
        parameters: [.steps("sl.pattern", label: "PATTERN", names: ["1", "2", "3", "4", "5", "6", "7", "8"], defaultIndex: 0),
                     .steps("sl.rate", label: "RATE", names: NoteValues.names, defaultIndex: 4), .pct("sl.depth", "DEPTH", 100),
                     .pct("sl.duty", "DUTY", 50), .toggle("sl.sync", label: "SYNC", defaultOn: true), .toggle("sl.hold", label: "HOLD"),
                     .ms("sl.attack", "ATTACK", 0.5, 500, 3), .db("sl.output", "OUTPUT", -60, 12, 0), .toggle("sl.on", label: "ON", defaultOn: true),
                     .bypass("sl.bypass")],
        dryWetIsCorrelated: true, make: { SlicerModule(descriptor: SlicerModule.descriptor) })
    static let patterns: [UInt16] = [0b1111_1111_1111_1111, 0b1010_1010_1010_1010, 0b1011_1011_1011_1011, 0b1001_0010_0100_1001,
                                     0b1110_1110_1010_1110, 0b1100_1100_1100_1100, 0b1011_0110_1101_1010, 0b1000_1000_1010_1001]
    private var pos: Double = 0, stepNow = 0
    private var gate: Float = 1, atk: Float = 0.01
    private var depth = Glide(1), outG = Glide(1), active = Glide(1)
    private var duty: Double = 0.5, pattern: UInt16 = 0xFFFF, stepSec: Double = 0.125, hold = false
    override func update() {
        pattern = SlicerModule.patterns[step(I.pattern)]
        // Unsynced, the note values run at 120 BPM.
        stepSec = NoteValues.beats[step(I.rate)] * 60 / (on(I.sync) ? ModuleClock.tempo : 120)
        duty = Double(p(I.duty)) / 100
        hold = on(I.hold)
        atk = 1 - expf(-1 / (p(I.attack) / 1000 * Float(sampleRate)))
        depth.target = p(I.depth) / 100
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        active.target = on(I.power) ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        let inc = 1 / (stepSec * sampleRate)
        for i in 0..<b.frames {
            if !hold { pos += inc; if pos >= 1 { pos -= 1; stepNow = (stepNow + 1) & 15 } }
            let openStep = (pattern >> (15 - stepNow)) & 1 == 1
            let target: Float = openStep && pos < max(0.05, duty) ? 1 : 0
            gate += (target - gate) * atk
            let a = active.next(Glide.switchRate), d = depth.next(), g = outG.next()
            let gain = 1 - a * d * (1 - gate)
            b.left[i] *= gain * g; b.right[i] *= gain * g
        }
        readoutValue = Float(stepNow) + 0.5 * gate   // step 0…15 (whole part), gate in the fraction
    }
}
