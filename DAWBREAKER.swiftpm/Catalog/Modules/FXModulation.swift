// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MODULATION modules of the new lineup

/// Note values a SYNC key gives a RATE knob, slowest first (beats per LFO cycle).
enum FXSync {
    static let names = ["4 BARS", "2 BARS", "1 BAR", "1/2", "1/4", "1/8", "1/16", "1/32"]
    static let beats: [Double] = [16, 8, 4, 2, 1, 0.5, 0.25, 0.125]
    /// The note value where a 0…1 knob sits.
    @inline(__always) static func hz(knob: Float) -> Double {
        let i = min(beats.count - 1, max(0, Int(knob * Float(beats.count))))
        return ModuleClock.tempo / 60 / beats[i]
    }
}

/// An LFO whose shape morphs sine → triangle → square as `shape` goes 0 → 1, with a phase offset
/// read for the second channel. Phase is 0…1.
struct MorphLFO {
    var phase: Double = 0
    var inc: Double = 0
    mutating func set(hz: Double, sampleRate: Double) { inc = hz / sampleRate }
    @inline(__always) mutating func advance() { phase += inc; if phase >= 1 { phase -= 1 } }
    @inline(__always) static func value(_ p: Double, shape: Float) -> Float {
        let ph = Float(p - floor(p))
        let sine = sinf(ph * 2 * .pi)
        let tri: Float = ph < 0.25 ? ph * 4 : (ph < 0.75 ? 2 - ph * 4 : ph * 4 - 4)
        let sq = Shaper.tanhFast(sine * 8)          // a square with soft edges: no clicks
        if shape < 0.5 { return sine + (tri - sine) * (shape * 2) }
        return tri + (sq - tri) * ((shape - 0.5) * 2)
    }
}

// MARK: AM MODULATION — amplitude modulation and ring modulation
//
// A carrier oscillator (CARRIER 0.5 Hz … 2 kHz) multiplies the audio. AM: the carrier rides on a
// DC offset (BIAS sets how much), so the audio is tremoloed or, at audio rates, gains sidebands
// while keeping its pitch underneath; RING: no offset, only the sum and difference tones (the
// metallic, bell-like sound). DEPTH sets how much modulation. RATE sweeps the carrier frequency
// with an LFO (SYNC locks it to the tempo); SPREAD offsets the right channel's carrier phase
// for stereo movement. The screen shows the carrier.

final class AMModulationModule: FXModule {
    enum I { static let rate = 0, depth = 1, carrier = 2, bias = 3, spread = 4, output = 5, mode = 6, sync = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.ammod", displayName: "AM MODULATION", subtitle: "Amplitude and ring modulator",
        category: .modulation, searchTags: ["ring mod", "am", "amplitude", "tremolo", "metallic", "bell", "modulation"],
        parameters: [.dial("am.rate", "RATE", 2), .pct("am.depth", "DEPTH", 60), .hz("am.carrier", "CARRIER", 0.5, 2000, 220),
                     .pct("am.bias", "BIAS", 50), .pct("am.spread", "SPREAD", 0), .db("am.output", "OUTPUT", -24, 12, 0),
                     .steps("am.mode", label: "AM/RING", names: ["AM", "RING"], defaultIndex: 0),
                     .toggle("am.sync", label: "SYNC"), .bypass("am.bypass")],
        dryWetIsCorrelated: true, make: { AMModulationModule(descriptor: AMModulationModule.descriptor) })
    private var carrierPhase: Double = 0, sweep = MorphLFO()
    private var carrierHz = Glide(220), depth = Glide(0.6), bias = Glide(0.5), spread = Glide(0), outG = Glide(1), ringMix = Glide(0)
    private var rateKnob: Float = 0.2, sync = false
    override func reset() { super.reset(); carrierPhase = 0; sweep.phase = 0 }
    override func update() {
        carrierHz.target = p(I.carrier)
        depth.target = p(I.depth) / 100
        bias.target = p(I.bias) / 100
        spread.target = p(I.spread) / 100 * 0.5
        outG.target = dbToLin(p(I.output))
        ringMix.target = step(I.mode) == 1 ? 1 : 0
        rateKnob = tenths(p(I.rate)); sync = on(I.sync)
    }
    override func renderFX(_ b: StereoBlock) {
        let hz = sync ? FXSync.hz(knob: rateKnob) : 0.05 * pow(200, Double(rateKnob))   // 0.05 … 10 Hz
        sweep.set(hz: hz, sampleRate: sampleRate)
        let sr = Float(sampleRate)
        var shown: Float = 0
        for i in 0..<b.frames {
            // RATE sweeps the carrier ±1 octave around CARRIER, as deep as the knob is turned.
            let sw = MorphLFO.value(sweep.phase, shape: 0); sweep.advance()
            let f = carrierHz.next() * powf(2, sw * rateKnob)
            carrierPhase += Double(f / sr); if carrierPhase >= 1 { carrierPhase -= 1 }
            let sp = spread.next()
            let cL = sinf(Float(carrierPhase) * 2 * .pi), cR = sinf(Float(carrierPhase + Double(sp)) * 2 * .pi)
            let d = depth.next(), bi = bias.next(), rm = ringMix.next(), g = outG.next()
            // AM: the carrier, lifted by BIAS toward a steady 1, swings the gain down by DEPTH.
            // RING: the plain product (sum and difference tones), blended in by DEPTH.
            let uL = bi + (1 - bi) * (cL * 0.5 + 0.5), uR = bi + (1 - bi) * (cR * 0.5 + 0.5)
            let amL = 1 - d * (1 - uL), amR = 1 - d * (1 - uR)
            let gl = amL + ((1 - d) + d * cL - amL) * rm
            let gr = amR + ((1 - d) + d * cR - amR) * rm
            b.left[i] *= gl * g; b.right[i] *= gr * g
            shown = cL
        }
        readoutValue = shown
    }
}

// MARK: AUTO PAN — stereo panning and LFO modulation
//
// An LFO moves the sound between the speakers with an equal-power pan law. PHASE is the offset
// between the two sides' gains: 180° pans, 0° turns it into a stereo tremolo, between them is a
// mix of the two. SHAPE morphs the LFO sine → triangle → square (soft-edged). OFFSET moves the
// centre of the swing left or right; DEPTH sets how wide. SYNC locks RATE to the tempo; MONO
// sums the input first so a stereo source swings as one. The LEFT / RIGHT meters read each side.

final class AutoPanModule: FXModule {
    enum I { static let rate = 0, depth = 1, phase = 2, shape = 3, offset = 4, output = 5, sync = 6, mono = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.autopan", displayName: "AUTO PAN", subtitle: "Stereo auto-panner",
        category: .modulation, searchTags: ["pan", "autopan", "tremolo", "stereo", "lfo", "movement"],
        parameters: [.hz("ap.rate", "RATE", 0.05, 20, 1), .pct("ap.depth", "DEPTH", 70), .num("ap.phase", "PHASE", 0, 180, 180),
                     .pct("ap.shape", "SHAPE", 0), .num("ap.offset", "OFFSET", -1, 1, 0), .db("ap.output", "OUTPUT", -24, 12, 0),
                     .toggle("ap.sync", label: "SYNC"), .toggle("ap.mono", label: "MONO"), .bypass("ap.bypass")],
        dryWetIsCorrelated: true, make: { AutoPanModule(descriptor: AutoPanModule.descriptor) })
    private var lfo = MorphLFO()
    private var depth = Glide(0.7), phaseOff = Glide(0.5), shape = Glide(0), offset = Glide(0), outG = Glide(1), mono = Glide(0)
    private var rate: Double = 1, sync = false, rateKnob: Float = 0.5
    override func reset() { super.reset(); lfo.phase = 0 }
    override func update() {
        rate = Double(p(I.rate)); sync = on(I.sync)
        rateKnob = Float(log(rate / 0.05) / log(400))
        depth.target = p(I.depth) / 100
        phaseOff.target = p(I.phase) / 360
        shape.target = p(I.shape) / 100
        offset.target = p(I.offset)
        outG.target = dbToLin(p(I.output))
        mono.target = on(I.mono) ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        lfo.set(hz: sync ? FXSync.hz(knob: rateKnob) : rate, sampleRate: sampleRate)
        var pos: Float = 0
        for i in 0..<b.frames {
            let sh = shape.next(), d = depth.next(), po = Double(phaseOff.next()), off = offset.next(), g = outG.next()
            let a = MorphLFO.value(lfo.phase, shape: sh), c = MorphLFO.value(lfo.phase + po, shape: sh)
            lfo.advance()
            // Each side's position −1 … 1 (−1 = fully up); equal-power law, unity at the centre.
            let pl = clampF(off + a * d, -1, 1), pr = clampF(-off + c * d, -1, 1)
            let gl = cosf((pl + 1) * 0.25 * .pi) * 1.41421356
            let gr = cosf((pr + 1) * 0.25 * .pi) * 1.41421356
            let mo = mono.next(Glide.switchRate)
            var l = b.left[i], r = b.right[i]
            let m = (l + r) * 0.5
            l += (m - l) * mo; r += (m - r) * mo
            b.left[i] = l * gl * g
            b.right[i] = r * gr * g
            pos = pl
        }
        readoutValue = pos
    }
}

// MARK: CHORUS — standard linear digital stereo chorus
//
// Two modulated delay voices (one per side, LFOs 90° apart), DELAY 1 … 30 ms centre, DEPTH up to
// ±8 ms of sweep, FEEDBACK (kept under unity, with a high-cut in the loop), WIDTH from mono to
// full stereo. STEREO off makes both voices the same (mono chorus). SYNC locks RATE to the tempo.
// The wet voices sit on the dry signal inside the module, like the hardware; OUTPUT sets level.

final class ChorusModule: FXModule {
    enum I { static let rate = 0, depth = 1, delay = 2, feedback = 3, width = 4, output = 5, sync = 6, stereo = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.chorus", displayName: "CHORUS", subtitle: "Stereo digital chorus",
        category: .modulation, searchTags: ["chorus", "stereo", "width", "doubling", "modulation"],
        parameters: [.hz("ch.rate", "RATE", 0.05, 8, 0.8), .pct("ch.depth", "DEPTH", 40), .ms("ch.delay", "DELAY", 1, 30, 8),
                     .pct("ch.feedback", "FEEDBACK", 0, 0, 90), .pct("ch.width", "WIDTH", 100), .db("ch.output", "OUTPUT", -24, 12, 0),
                     .toggle("ch.sync", label: "SYNC"), .toggle("ch.stereo", label: "STEREO", defaultOn: true), .bypass("ch.bypass")],
        dryWetIsCorrelated: true, make: { ChorusModule(descriptor: ChorusModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var lfo = MorphLFO()
    private var fbLP = DAWStereoBiquad()
    private var center = Glide(0), depth = Glide(0), fb = Glide(0), width = Glide(1), outG = Glide(1), stereoOff = Glide(0.25)
    private var fbl: Float = 0, fbr: Float = 0
    private var rate: Double = 0.8, sync = false
    override func prepareFX() { dl.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.05, sampleRate: sampleRate) }
    override func reset() { super.reset(); dl.reset(); dr.reset(); fbLP.reset(); fbl = 0; fbr = 0; lfo.phase = 0 }
    override func update() {
        let fs = Float(sampleRate)
        center.target = p(I.delay) / 1000 * fs
        depth.target = p(I.depth) / 100 * 0.008 * fs
        fb.target = p(I.feedback) / 100 * 0.85
        width.target = p(I.width) / 100
        outG.target = dbToLin(p(I.output))
        stereoOff.target = on(I.stereo) ? 0.25 : 0
        fbLP.set(.lowpass, frequency: 6000, q: 0.6, sampleRate: sampleRate)
        rate = Double(p(I.rate)); sync = on(I.sync)
    }
    override func renderFX(_ b: StereoBlock) {
        lfo.set(hz: sync ? FXSync.hz(knob: Float(log(rate / 0.05) / log(160))) : rate, sampleRate: sampleRate)
        for i in 0..<b.frames {
            let c = center.next(Glide.delayRate), d = depth.next(), f = fb.next(), w = width.next(), g = outG.next(), so = Double(stereoOff.next(Glide.switchRate))
            let ml = MorphLFO.value(lfo.phase, shape: 0), mr = MorphLFO.value(lfo.phase + so, shape: 0)
            lfo.advance()
            let xl = b.left[i], xr = b.right[i]
            let dly = max(1, c + ml * min(d, c * 0.95)), dry2 = max(1, c + mr * min(d, c * 0.95))
            let wl = dl.read(dly), wr = dr.read(dry2)
            fbl = fbLP.l.process(wl) * f; fbr = fbLP.r.process(wr) * f
            dl.push(xl + fbl); dr.push(xr + fbr)
            // Width: the two voices from mono (centre) to fully split.
            let mid = (wl + wr) * 0.5
            let vl = mid + (wl - mid) * w, vr = mid + (wr - mid) * w
            b.left[i] = (xl + vl) * 0.7 * g
            b.right[i] = (xr + vr) * 0.7 * g
        }
    }
}

// MARK: CHORUS-1 — 1970s chorus ensemble (bucket-brigade)
//
// The original is a preamp with a big, soft input stage (the warmth many people bought it for)
// and one bucket-brigade line. CHORUS mode: a fixed slow sweep whose depth INTENSITY sets; the
// left output is dry + delayed (the classic mono chorus), the right the delayed signal alone,
// so in stereo it spreads. VIBRATO mode: the delayed signal alone on both sides, at VIB RATE and
// VIB DEPTH, a true pitch vibrato. INPUT LEVEL drives the preamp (LOW / HIGH is the input
// sensitivity switch); the OVERLOAD lamp lights when the preamp clips.

final class Chorus1Module: FXModule {
    enum I { static let inputLevel = 0, intensity = 1, vibRate = 2, vibDepth = 3, mode = 4, sensitivity = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.chorus1", displayName: "CHORUS-1", subtitle: "70s chorus ensemble",
        category: .modulation, searchTags: ["chorus", "vibrato", "bbd", "analog", "ensemble", "warm"],
        parameters: [.dial("c1.input", "INPUT LEVEL", 5), .dial("c1.intensity", "INTENSITY", 5), .dial("c1.vibrate", "VIB RATE", 4),
                     .dial("c1.vibdepth", "VIB DEPTH", 4), .steps("c1.mode", label: "MODE", names: ["CHORUS", "VIBRATO"], defaultIndex: 0),
                     .steps("c1.level", label: "LEVEL", names: ["LOW", "HIGH"], defaultIndex: 0), .bypass("c1.bypass")],
        dryWetIsCorrelated: true, make: { Chorus1Module(descriptor: Chorus1Module.descriptor) })
    private let bbdL = BBDLine(), bbdR = BBDLine()
    private var lfo = MorphLFO()
    private var inG = Glide(1), depth = Glide(0), vib = Glide(0), dryAmt = Glide(1)
    private var rate: Double = 0.7
    private var over: Float = 0
    /// The bucket-brigade lines' own hiss (about −85 dBFS once the line's filters have it),
    /// one generator per line so the two sides hiss independently.
    private var hissL = AudioRandom(seed: 0xB0B0_C401), hissR = AudioRandom(seed: 0xB0B0_C402)
    private static let hiss: Float = 2.5e-4
    override func prepareFX() {
        bbdL.prepare(maxMs: 20, bandwidthHz: 8000, sampleRate: sampleRate); bbdR.prepare(maxMs: 20, bandwidthHz: 8000, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); bbdL.reset(); bbdR.reset(); lfo.phase = 0; over = 0 }
    override func update() {
        let vibrato = step(I.mode) == 1
        inG.target = dbToLin(-12 + tenths(p(I.inputLevel)) * 24 + (step(I.sensitivity) == 1 ? 10 : 0))
        rate = vibrato ? 0.5 * pow(16, Double(tenths(p(I.vibRate)))) : 0.65 + Double(tenths(p(I.intensity))) * 0.35
        depth.target = (vibrato ? tenths(p(I.vibDepth)) * 2.5 : tenths(p(I.intensity)) * 2.2) * Float(sampleRate) / 1000
        dryAmt.target = vibrato ? 0 : 1
        vib.target = vibrato ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        lfo.set(hz: rate, sampleRate: sampleRate)
        let base = Float(sampleRate) * 0.0045
        var clip: Float = 0
        for i in 0..<b.frames {
            let gi = inG.next()
            // The preamp: soft, and it squashes when hit (that's the OVERLOAD lamp).
            let ul = b.left[i] * gi, ur = b.right[i] * gi
            let l = Shaper.tanhFast(ul * 0.8) / 0.8, r = Shaper.tanhFast(ur * 0.8) / 0.8
            clip = max(clip, abs(ul), abs(ur))
            let m = MorphLFO.value(lfo.phase, shape: 0.5)    // the original's triangle sweep
            lfo.advance()
            let d = depth.next()
            let h = Chorus1Module.hiss
            let wl = bbdL.process(l + hissL.bipolar() * h, delay: base + m * d), wr = bbdR.process(r + hissR.bipolar() * h, delay: base + m * d)
            let dry = dryAmt.next(Glide.switchRate), v = vib.next(Glide.switchRate)
            // CHORUS: left = dry + effect (mono chorus), right = effect alone. VIBRATO: effect both sides.
            let comp = 1 / gi.squareRoot()
            b.left[i] = (l * dry + wl) * (0.6 + 0.4 * v) * comp
            b.right[i] = wr * comp
        }
        // Overload: the preamp is past its clean range.
        over = clip > 0.9 ? 1 : max(0, over - 0.25)
        readoutValue = over > 0 ? 1 : -1
    }
}

// MARK: ENSEMBLE — string-machine ensemble chorus
//
// The string machine's secret: three bucket-brigade lines read 120° apart, each swept by the sum
// of a slow chorus LFO (~0.6 Hz) and a fast vibrato LFO (~6 Hz), which gives that lush, endlessly
// moving string sound. RATE scales both LFOs, DEPTH their sweep, VOICE spreads the three lines
// (one voice … all three across the stereo field), DRIVE the input stage, PRESENCE a top-end lift.
// The ENSEMBLE / CHORUS switch: CHORUS uses only the slow LFO and two lines (a plainer chorus).
// The needle reads the modulation depth.

final class StringEnsembleModule: FXModule {
    enum I { static let rate = 0, depth = 1, voice = 2, drive = 3, presence = 4, output = 5, mode = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.stringensemble", displayName: "ENSEMBLE", subtitle: "String-machine ensemble",
        category: .modulation, searchTags: ["ensemble", "chorus", "strings", "bbd", "lush", "synth"],
        parameters: [.dial("ens.rate", "RATE", 5), .dial("ens.depth", "DEPTH", 5), .dial("ens.voice", "VOICE", 7),
                     .dial("ens.drive", "DRIVE", 2), .dial("ens.presence", "PRESENCE", 5), .db("ens.output", "OUTPUT", -24, 12, 0),
                     .steps("ens.mode", label: "MODE", names: ["ENSEMBLE", "CHORUS"], defaultIndex: 0), .bypass("ens.bypass")],
        dryWetIsCorrelated: true, make: { StringEnsembleModule(descriptor: StringEnsembleModule.descriptor) })
    private let l1 = BBDLine(), l2 = BBDLine(), l3 = BBDLine()
    private var slow = MorphLFO(), fast = MorphLFO()
    private var depth = Glide(0), spread = Glide(1), drive = Glide(1), outG = Glide(1), fastAmt = Glide(1), third = Glide(1)
    private var pres = DAWStereoBiquad()
    private var rateScale: Double = 1
    override func prepareFX() {
        for l in [l1, l2, l3] { l.prepare(maxMs: 25, bandwidthHz: 7500, sampleRate: sampleRate) }
    }
    override func reset() { super.reset(); l1.reset(); l2.reset(); l3.reset(); pres.reset(); slow.phase = 0; fast.phase = 0 }
    override func update() {
        rateScale = 0.4 + Double(tenths(p(I.rate))) * 1.2
        depth.target = tenths(p(I.depth))
        spread.target = tenths(p(I.voice))
        drive.target = 1 + tenths(p(I.drive)) * 4
        pres.set(.highShelf, frequency: 3500, q: 0.7, gainDB: Double(tenths(p(I.presence)) * 12 - 6), sampleRate: sampleRate)
        outG.target = dbToLin(p(I.output))
        let ens = step(I.mode) == 0
        fastAmt.target = ens ? 1 : 0
        third.target = ens ? 1 : 0
        readoutValue = tenths(p(I.depth))
    }
    override func renderFX(_ b: StereoBlock) {
        slow.set(hz: 0.6 * rateScale, sampleRate: sampleRate); fast.set(hz: 6.0 * rateScale, sampleRate: sampleRate)
        let ms = Float(sampleRate) / 1000
        for i in 0..<b.frames {
            let dr = drive.next()
            let x = Shaper.tanhFast((b.left[i] + b.right[i]) * 0.5 * dr) / Shaper.tanhFast(min(dr, 3))
            let d = depth.next(), fa = fastAmt.next(0.002), th = third.next(0.002), sp = spread.next()
            // Three taps 120° apart: slow chorus sweep plus the fast vibrato shimmer.
            var mods: (Float, Float, Float) = (0, 0, 0)
            mods.0 = MorphLFO.value(slow.phase, shape: 0) * 1.6 + MorphLFO.value(fast.phase, shape: 0) * 0.25 * fa
            mods.1 = MorphLFO.value(slow.phase + 1.0 / 3, shape: 0) * 1.6 + MorphLFO.value(fast.phase + 1.0 / 3, shape: 0) * 0.25 * fa
            mods.2 = MorphLFO.value(slow.phase + 2.0 / 3, shape: 0) * 1.6 + MorphLFO.value(fast.phase + 2.0 / 3, shape: 0) * 0.25 * fa
            slow.advance(); fast.advance()
            let v1 = l1.process(x, delay: (5 + mods.0 * d * 1.4) * ms)
            let v2 = l2.process(x, delay: (5 + mods.1 * d * 1.4) * ms)
            let v3 = l3.process(x, delay: (5 + mods.2 * d * 1.4) * ms) * th
            // VOICE: from all three in the centre to 1 left, 2 right, 3 centre-ish.
            let c = (v1 + v2 + v3) / (2 + th)
            var l = c + ((v1 + v3 * 0.5) / (1 + th * 0.5) - c) * sp
            var r = c + ((v2 + v3 * 0.5) / (1 + th * 0.5) - c) * sp
            let g = outG.next()
            l = pres.l.process(l) * g; r = pres.r.process(r) * g
            // The ensemble is mixed with the direct sound inside the module, as on the instrument.
            b.left[i] = (x + l) * 0.7; b.right[i] = (x + r) * 0.7
        }
    }
}
