// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DYNAMICS and CHANNEL STRIP modules of the new lineup

// MARK: BLACK 76 — FET limiting amplifier (black-face, LN revision)
//
// How the original behaves, and what is modelled:
//   • No threshold knob: INPUT drives the signal into a fixed threshold (about −18 dBFS here),
//     OUTPUT sets the level after. More INPUT = more compression and more of the FET's colour.
//   • RATIO 4 / 8 / 12 / 20. The knee softens and the threshold sits a little lower at the low
//     ratios, as on the hardware; at 20:1 it is a hard limiter.
//   • ATTACK 20 … 800 µs, RELEASE 50 ms … 1.1 s, on the gain-control voltage (dB), so the
//     labelled times are the measured ones. The release slows by up to 1.6× on sustained
//     reduction (program dependence), so the pumping is musical, not mechanical.
//   • The FET and the class-A line amplifier add mostly second harmonic that grows with gain
//     reduction, and the output transformer thickens the lows when driven.
// METER GR / OUT picks what the needle shows (the DSP doesn't change).

final class Black76Module: FXModule {
    enum I { static let input = 0, output = 1, attack = 2, release = 3, ratio = 4, meter = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.black76", displayName: "BLACK 76", subtitle: "FET limiting amplifier",
        category: .dynamics, searchTags: ["compressor", "limiter", "fet", "vocal", "drums", "bass", "fast"],
        parameters: [.db("b76.input", "INPUT", -12, 36, 0), .db("b76.output", "OUTPUT", -24, 12, 0),
                     .ms("b76.attack", "ATTACK", 0.02, 0.8, 0.12), .ms("b76.release", "RELEASE", 50, 1100, 250),
                     .steps("b76.ratio", label: "RATIO", names: ["4", "8", "12", "20"], defaultIndex: 0),
                     .steps("b76.meter", label: "METER", names: ["GR", "OUT"], defaultIndex: 0), .bypass("b76.bypass")],
        dryWetIsCorrelated: true, make: { Black76Module(descriptor: Black76Module.descriptor) })

    private var inG = Glide(1), outG = Glide(1)
    private var gr = GainSmoother()     // gain reduction (dB, positive) with ATTACK / RELEASE
    private var hold: Float = 0         // program-dependent release memory
    private var threshDB: Float = -18, ratio: Float = 4, knee: Float = 6
    private var xfL = DAWBiquad(), xfR = DAWBiquad()
    private var dcL = DCBlocker(), dcR = DCBlocker(), evenL = EvenHarmonic(), evenR = EvenHarmonic()

    override func reset() { super.reset(); gr.reset(); hold = 0; xfL.reset(); xfR.reset(); dcL.reset(); dcR.reset(); evenL.reset(); evenR.reset() }
    override func update() {
        gr.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 1000, sampleRate: sampleRate)
        dcL.set(cornerHz: DCBlocker.lineHz, sampleRate: sampleRate); dcR.set(cornerHz: DCBlocker.lineHz, sampleRate: sampleRate)
        evenL.set(sampleRate: sampleRate); evenR.set(sampleRate: sampleRate)
        switch step(I.ratio) {
        case 0: ratio = 4; threshDB = -20; knee = 8
        case 1: ratio = 8; threshDB = -18; knee = 5
        case 2: ratio = 12; threshDB = -17; knee = 3
        default: ratio = 20; threshDB = -16; knee = 1
        }
        inG.target = dbToLin(p(I.input))
        outG.target = dbToLin(p(I.output))
        xfL.set(.lowpass, frequency: 200, q: 0.7, sampleRate: sampleRate); xfR.set(.lowpass, frequency: 200, q: 0.7, sampleRate: sampleRate)
    }
    override func renderFX(_ b: StereoBlock) {
        var worst: Float = 0
        for i in 0..<b.frames {
            let gi = inG.next(), go = outG.next()
            let l = b.left[i] * gi, r = b.right[i] * gi
            // Feed-forward peak detector (linked stereo) into the timing network.
            let over = linToDb(max(abs(l), abs(r))) - threshDB
            var target: Float = 0
            if over > knee / 2 { target = over * (1 - 1 / ratio) }
            else if over > -knee / 2 { let t = over + knee / 2; target = (1 - 1 / ratio) * t * t / (2 * knee) }
            let grDB = gr.process(target, slowdown: 1 + hold * 0.6)
            hold += ((grDB > 3 ? 1 : 0) - hold) * 0.00002
            let g = dbToLin(-grDB)
            // FET colour: even harmonics that grow with the gain reduction.
            let colour = min(grDB, 20) * 0.006 + 0.01
            var ol = l * g, or = r * g
            ol = evenL.process(ol, amount: colour * 2) - colour * ol * ol * ol
            or = evenR.process(or, amount: colour * 2) - colour * or * or * or
            // Output transformer: the lows saturate first when driven.
            let lowL = xfL.process(ol), lowR = xfR.process(or)
            ol += (Shaper.tanhFast(lowL * 1.2) / 1.2 - lowL) * 0.6
            or += (Shaper.tanhFast(lowR * 1.2) / 1.2 - lowR) * 0.6
            b.left[i] = dcL.process(ol) * go
            b.right[i] = dcR.process(or) * go
            if grDB > worst { worst = grDB }
        }
        gainReductionDB = worst
    }
}

// MARK: CHANNEL STRIP — an all-in-one console channel: filter, EQ, gate, compressor
//
// INPUT trim, an 18 dB/octave HIGH PASS (20–300 Hz), a three-band EQ (LOW shelf 100 Hz,
// MID bell 400 Hz – 6.4 kHz, HIGH shelf 10 kHz, ±15 dB) switched by EQ IN, an expander GATE
// (fixed −50 dBFS threshold, 1 ms open, 100 ms close, 30 dB range), and a feed-forward
// RMS compressor (COMP THRESH −30 … 0 dB, COMP RATIO 2:1 … 8:1, program-dependent timing).
// The LEVEL and GR LED ladders read the real output and gain reduction.

final class ChannelStripModule: FXModule {
    enum I { static let input = 0, highPass = 1, high = 2, mid = 3, midFreq = 4, low = 5, thresh = 6, ratio = 7, output = 8, gate = 9, eqIn = 10, bypass = 11 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.channelstrip", displayName: "CHANNEL STRIP", subtitle: "Filter, EQ, gate and compressor",
        category: .channelStrip, searchTags: ["channel", "strip", "eq", "compressor", "gate", "console", "high pass"],
        parameters: [.db("cs.input", "INPUT", -12, 12, 0), .hz("cs.hpf", "HIGH PASS", 20, 300, 20),
                     .db("cs.high", "HIGH", -15, 15, 0), .db("cs.mid", "MID", -15, 15, 0), .hz("cs.midfreq", "MID FREQ", 400, 6400, 1600),
                     .db("cs.low", "LOW", -15, 15, 0), .db("cs.thresh", "COMP THRESH", -30, 0, 0),
                     .num("cs.ratio", "COMP RATIO", 2, 8, 4), .db("cs.output", "OUTPUT", -12, 12, 0),
                     .toggle("cs.gate", label: "GATE"), .toggle("cs.eqin", label: "EQ IN", defaultOn: true), .bypass("cs.bypass")],
        dryWetIsCorrelated: true, make: { ChannelStripModule(descriptor: ChannelStripModule.descriptor) })

    private var hp1 = DAWStereoBiquad(), hp2 = DAWStereoBiquad()
    private var lo = DAWStereoBiquad(), mid = DAWStereoBiquad(), hi = DAWStereoBiquad()
    private var inG = Glide(1), outG = Glide(1), eqMix = Glide(1), gateMix = Glide(0)
    private var rms: Float = 0, gr: Float = 0, gateEnv: Float = 0, gateGain: Float = 1
    private var thresh: Float = 0, ratio: Float = 4
    private var hpOn = false

    override func reset() { super.reset(); hp1.reset(); hp2.reset(); lo.reset(); mid.reset(); hi.reset(); rms = 0; gr = 0; gateEnv = 0; gateGain = 1 }
    override func update() {
        let fs = sampleRate, hz = Double(p(I.highPass))
        hpOn = hz > 21
        hp1.set(.highpass, frequency: hz, q: 1.0, sampleRate: fs)        // 2nd order …
        hp2.set(.highpass, frequency: hz, q: 0.5, sampleRate: fs)        // … plus ~1st: 18 dB/oct feel
        lo.set(.lowShelf, frequency: 100, q: 0.7, gainDB: Double(p(I.low)), sampleRate: fs)
        mid.set(.peak, frequency: Double(p(I.midFreq)), q: 0.9, gainDB: Double(p(I.mid)), sampleRate: fs)
        hi.set(.highShelf, frequency: 10000, q: 0.7, gainDB: Double(p(I.high)), sampleRate: fs)
        inG.target = dbToLin(p(I.input)); outG.target = dbToLin(p(I.output))
        eqMix.target = on(I.eqIn) ? 1 : 0
        gateMix.target = on(I.gate) ? 1 : 0
        thresh = p(I.thresh); ratio = p(I.ratio)
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        let rmsK = 1 - expf(-1 / (0.012 * fs))
        let gOpen = 1 - expf(-1 / (0.001 * fs)), gClose = 1 - expf(-1 / (0.1 * fs))
        var worst: Float = 0
        for i in 0..<b.frames {
            let gi = inG.next()
            var l = b.left[i] * gi, r = b.right[i] * gi
            if hpOn { l = hp2.l.process(hp1.l.process(l)); r = hp2.r.process(hp1.r.process(r)) }
            let m = eqMix.next(Glide.switchRate)
            let el = hi.l.process(mid.l.process(lo.l.process(l))), er = hi.r.process(mid.r.process(lo.r.process(r)))
            l += (el - l) * m; r += (er - r) * m
            // Gate (expander, 30 dB range).
            let x = max(abs(l), abs(r))
            gateEnv += (x - gateEnv) * (x > gateEnv ? 0.3 : 0.0008)
            let open: Float = linToDb(gateEnv) > -50 ? 1 : 0.0316
            gateGain += (open - gateGain) * (open > gateGain ? gOpen : gClose)
            let gm = gateMix.next(Glide.switchRate)
            let gg = 1 + (gateGain - 1) * gm
            l *= gg; r *= gg
            // Compressor: RMS detector, soft knee, attack/release that follow the program.
            rms += ((l * l + r * r) * 0.5 - rms) * rmsK
            let lvl = linToDb(sqrtf(max(rms, 1e-12)))
            let over = lvl - thresh
            let target: Float = over > 3 ? over * (1 - 1 / ratio) : (over > -3 ? (1 - 1 / ratio) * (over + 3) * (over + 3) / 12 : 0)
            gr += (target - gr) * (target > gr ? 0.004 : 0.0004)
            let cg = dbToLin(-gr)
            if gr > worst { worst = gr }
            let go = outG.next()
            // Console output stage: clean to about +12 dBFS, then it rounds off like the line amp.
            b.left[i] = Shaper.tanhFast(l * cg * go * 0.25) * 4; b.right[i] = Shaper.tanhFast(r * cg * go * 0.25) * 4
        }
        gainReductionDB = worst
    }
}

// MARK: EQ COMP — a vintage-style EQ into a soft optical-style compressor
//
// EQ: broad LOW and HIGH shelves (±12 dB) and a MID bell (250 Hz – 4 kHz, ±12 dB) with the gentle
// slopes of an old passive-style console EQ. COMP: an optical-style cell (10 ms attack) with a
// soft knee, THRESHOLD −30 … 0 dB, RATIO 2:1 … 10:1, RELEASE 0.1 … 2 s that lengthens after long,
// deep reduction. EQ IN and COMP IN switch each half in (crossfaded); the EQ feeds
// the compressor. The needle reads the gain reduction.

final class EQCompModule: FXModule {
    enum I { static let low = 0, high = 1, midFreq = 2, midGain = 3, threshold = 4, ratio = 5, release = 6, output = 7, eqIn = 8, compIn = 9, bypass = 10 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.eqcomp", displayName: "EQ COMP", subtitle: "Vintage EQ into a soft compressor",
        category: .channelStrip, searchTags: ["eq", "compressor", "vintage", "opto", "channel", "vocal", "bus"],
        parameters: [.db("eqc.low", "LOW", -12, 12, 0), .db("eqc.high", "HIGH", -12, 12, 0),
                     .hz("eqc.midfreq", "MID FREQ", 250, 4000, 1000), .db("eqc.midgain", "MID GAIN", -12, 12, 0),
                     .db("eqc.threshold", "THRESHOLD", -30, 0, -12), .num("eqc.ratio", "RATIO", 2, 10, 3),
                     .num("eqc.release", "RELEASE", 0.1, 2.0, 0.5), .db("eqc.output", "OUTPUT", -12, 12, 0),
                     .toggle("eqc.eqin", label: "EQ IN", defaultOn: true), .toggle("eqc.compin", label: "COMP IN", defaultOn: true),
                     .bypass("eqc.bypass")],
        dryWetIsCorrelated: true, make: { EQCompModule(descriptor: EQCompModule.descriptor) })

    private var lo = DAWStereoBiquad(), mid = DAWStereoBiquad(), hi = DAWStereoBiquad()
    private var eqMix = Glide(1), compMix = Glide(1), outG = Glide(1)
    private var gr: Float = 0, cellGain: Float = 1, level: Float = 0, memory: Float = 0
    private var thresh: Float = -12, ratio: Float = 3, relK: Float = 0.0001, makeup: Float = 1

    override func reset() { super.reset(); lo.reset(); mid.reset(); hi.reset(); gr = 0; cellGain = 1; level = 0; memory = 0 }
    override func update() {
        let fs = sampleRate
        lo.set(.lowShelf, frequency: 90, q: 0.5, gainDB: Double(p(I.low)), sampleRate: fs)
        mid.set(.peak, frequency: Double(p(I.midFreq)), q: 0.7, gainDB: Double(p(I.midGain)), sampleRate: fs)
        hi.set(.highShelf, frequency: 9000, q: 0.5, gainDB: Double(p(I.high)), sampleRate: fs)
        eqMix.target = on(I.eqIn) ? 1 : 0
        compMix.target = on(I.compIn) ? 1 : 0
        outG.target = dbToLin(p(I.output))
        thresh = p(I.threshold); ratio = p(I.ratio)
        relK = 1 - expf(-1 / (p(I.release) * Float(fs)))
        // Auto make-up for half the static reduction at −12 dBFS program.
        let over = max(0, -12 - thresh)
        makeup = dbToLin(over * (1 - 1 / ratio) * 0.5)
    }
    override func renderFX(_ b: StereoBlock) {
        let atkK = 1 - expf(-1 / (0.01 * Float(sampleRate)))
        var worst: Float = 0
        for i in 0..<b.frames {
            var l = b.left[i], r = b.right[i]
            let em = eqMix.next(Glide.switchRate)
            let el = hi.l.process(mid.l.process(lo.l.process(l))), er = hi.r.process(mid.r.process(lo.r.process(r)))
            l += (el - l) * em; r += (er - r) * em
            // The cell's light follows the program arriving at it (a peak detector, 12 ms
            // release); the cell itself carries the attack and the memory-dependent release, so
            // RATIO is the static ratio at every setting.
            let x = max(abs(l), abs(r))
            level += (x - level) * (x > level ? 0.01 : 0.0017)
            let over = linToDb(level) - thresh
            let target: Float = over > 5 ? over * (1 - 1 / ratio) : (over > -5 ? (1 - 1 / ratio) * (over + 5) * (over + 5) / 20 : 0)
            let release = relK / (1 + memory * 0.6)    // long, deep reduction: up to 1.6× slower
            gr += (target - gr) * (target > gr ? atkK : release)
            memory += ((gr > 4 ? 1 : 0) - memory) * 0.00001
            cellGain = dbToLin(-gr)
            let cm = compMix.next(Glide.switchRate)
            let g = 1 + (cellGain * makeup - 1) * cm
            let go = outG.next()
            b.left[i] = l * g * go; b.right[i] = r * g * go
            if gr * cm > worst { worst = gr * cm }
        }
        gainReductionDB = worst
    }
}

// MARK: PROGRAM EQ — passive tube program equalizer
//
// The passive network's curves, with the famous low-end trick: LOW BOOST and LOW ATTEN at the
// same LOW FREQ don't cancel; the attenuation shelf sits a little higher, so together they make
// a deep bass lift with a dip just above it. HIGH BOOST is a bell at HIGH FREQ whose width is
// BANDWIDTH (sharp … broad); HIGH ATTEN is a shelf at ATTEN FREQ. Then the tube make-up amp
// and transformers: gentle, mostly second-harmonic warmth. EQ IN switches the curves in.

final class ProgramEQModule: FXModule {
    enum I { static let lowFreq = 0, lowBoost = 1, lowAtten = 2, highFreq = 3, highBoost = 4, bandwidth = 5, attenFreq = 6, highAtten = 7, eqIn = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.programeq", displayName: "PROGRAM EQ", subtitle: "Passive tube program EQ",
        category: .channelStrip, searchTags: ["eq", "passive", "tube", "low end", "air", "mastering"],
        parameters: [.steps("peq.lowfreq", label: "LOW FREQ", names: ["20", "30", "60", "100"], defaultIndex: 2),
                     .dial("peq.lowboost", "LOW BOOST", 0), .dial("peq.lowatten", "LOW ATTEN", 0),
                     .steps("peq.highfreq", label: "HIGH FREQ", names: ["5k", "10k", "20k"], defaultIndex: 1),
                     .dial("peq.highboost", "HIGH BOOST", 0), .num("peq.bandwidth", "BANDWIDTH", 1, 4, 2.5),
                     .steps("peq.attenfreq", label: "ATTEN FREQ", names: ["5k", "10k", "20k"], defaultIndex: 1),
                     .dial("peq.highatten", "HIGH ATTEN", 0), .toggle("peq.eqin", label: "EQ IN", defaultOn: true), .bypass("peq.bypass")],
        dryWetIsCorrelated: true, make: { ProgramEQModule(descriptor: ProgramEQModule.descriptor) })

    private var lb = DAWStereoBiquad(), la = DAWStereoBiquad(), hb = DAWStereoBiquad(), ha = DAWStereoBiquad()
    private var eqMix = Glide(1)
    private var tubeL = DCBlocker(), tubeR = DCBlocker()
    override func reset() { super.reset(); lb.reset(); la.reset(); hb.reset(); ha.reset(); tubeL.reset(); tubeR.reset() }
    override func update() {
        let fs = sampleRate
        let lf: [Double] = [20, 30, 60, 100], hf: [Double] = [5000, 10000, 20000], af: [Double] = [5000, 10000, 20000]
        let f = lf[min(step(I.lowFreq), 3)]
        // Boost: the LC network's resonant shelf at LOW FREQ (about +14 dB peak at 10, with the
        // dip just above it that a resonant shelf has); atten: a broad RC shelf lower down (toward
        // −17.5 dB at 10). Together they give the deep-bass lift with the low-mid dip.
        lb.set(.lowShelf, frequency: f, q: 1.4, gainDB: Double(tenths(p(I.lowBoost))) * 12, sampleRate: fs)
        la.set(.lowShelf, frequency: f * 0.6, q: 0.6, gainDB: -Double(tenths(p(I.lowAtten))) * 17.5, sampleRate: fs)
        let bw = Double(p(I.bandwidth))                           // 1 sharp … 4 broad
        hb.set(.peak, frequency: min(hf[min(step(I.highFreq), 2)], fs * 0.45), q: 2.2 / bw, gainDB: Double(tenths(p(I.highBoost))) * 16, sampleRate: fs)
        ha.set(.highShelf, frequency: af[min(step(I.attenFreq), 2)], q: 0.6, gainDB: -Double(tenths(p(I.highAtten))) * 16, sampleRate: fs)
        eqMix.target = on(I.eqIn) ? 1 : 0
        tubeL.set(cornerHz: DCBlocker.lineHz, sampleRate: fs); tubeR.set(cornerHz: DCBlocker.lineHz, sampleRate: fs)
    }
    override func renderFX(_ b: StereoBlock) {
        var pk: Float = 0
        for i in 0..<b.frames {
            let m = eqMix.next(Glide.switchRate)
            var l = b.left[i], r = b.right[i]
            let el = ha.l.process(hb.l.process(la.l.process(lb.l.process(l))))
            let er = ha.r.process(hb.r.process(la.r.process(lb.r.process(r))))
            l += (el - l) * m; r += (er - r) * m
            // Tube make-up stage and transformers: a little second harmonic, soft top.
            l = tubeL.process(l + 0.04 * l * l - 0.02 * l * l * l)
            r = tubeR.process(r + 0.04 * r * r - 0.02 * r * r * r)
            b.left[i] = l; b.right[i] = r
            pk = max(pk, abs(l), abs(r))
        }
        readoutValue = pk
    }
}

// MARK: SOUND IMPROVED — a sonic-maximizer / exciter style clarity processor
//
// The process the hardware made famous: the signal is split into three bands; the low band is
// delayed about 2.5 ms and the mid band about 0.5 ms behind the highs, so the highs (which a
// speaker smears late) arrive in line with the rest. PROCESS sets a dynamic high-band lift that
// opens on transients; LO CONTOUR a tuned low-band lift. TUNE moves the high band's corner
// (1.2 … 6 kHz). MODE ON adds generated upper harmonics from the high band (the exciter half).
// The CLARITY needle reads how much the high band is being lifted.

final class SoundImprovedModule: FXModule {
    enum I { static let process = 0, loContour = 1, tune = 2, output = 3, mode = 4, processIn = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.soundimproved", displayName: "SOUND IMPROVED", subtitle: "Sonic maximizer and exciter",
        category: .channelStrip, searchTags: ["exciter", "enhancer", "maximizer", "clarity", "presence"],
        parameters: [.dial("si.process", "PROCESS", 4), .dial("si.locontour", "LO CONTOUR", 3), .dial("si.tune", "TUNE", 5),
                     .db("si.output", "OUTPUT", -12, 12, 0), .steps("si.mode", label: "MODE", names: ["OFF", "ON"], defaultIndex: 0),
                     .toggle("si.in", label: "PROCESS IN", defaultOn: true), .bypass("si.bypass")],
        dryWetIsCorrelated: true, make: { SoundImprovedModule(descriptor: SoundImprovedModule.descriptor) })

    private var x1L = LR4(), x1R = LR4(), x2L = LR4(), x2R = LR4()
    private var apL = LR4Allpass(), apR = LR4Allpass()
    private let dLowL = DelayLine(), dLowR = DelayLine(), dMidL = DelayLine(), dMidR = DelayLine()
    private var loBoost = DAWStereoBiquad(), excHP = DAWStereoBiquad()
    private var env: Float = 0, slow: Float = 0
    private var procMix = Glide(1), outG = Glide(1), loAmt = Glide(0), hiAmt = Glide(0), excite = Glide(0)
    override func prepareFX() {
        for d in [dLowL, dLowR, dMidL, dMidR] { d.prepare(maxSeconds: 0.01, sampleRate: sampleRate) }
    }
    override func reset() {
        super.reset(); x1L.reset(); x1R.reset(); x2L.reset(); x2R.reset(); apL.reset(); apR.reset()
        dLowL.reset(); dLowR.reset(); dMidL.reset(); dMidR.reset(); loBoost.reset(); excHP.reset(); env = 0; slow = 0
    }
    override func update() {
        let fs = sampleRate
        x1L.set(frequency: 150, sampleRate: fs); x1R.set(frequency: 150, sampleRate: fs)
        let hiHz = 1200 * pow(5, Double(tenths(p(I.tune))))
        x2L.set(frequency: hiHz, sampleRate: fs); x2R.set(frequency: hiHz, sampleRate: fs)
        apL.set(frequency: hiHz, sampleRate: fs); apR.set(frequency: hiHz, sampleRate: fs)
        loBoost.set(.peak, frequency: 70, q: 0.8, gainDB: 0, sampleRate: fs)
        excHP.set(.highpass, frequency: hiHz * 1.5, q: 0.7, sampleRate: fs)
        loAmt.target = dbToLin(tenths(p(I.loContour)) * 12) - 1
        hiAmt.target = tenths(p(I.process))
        excite.target = step(I.mode) == 1 ? tenths(p(I.process)) * 0.6 + 0.1 : 0
        procMix.target = on(I.processIn) ? 1 : 0
        outG.target = dbToLin(p(I.output))
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        let dLow = 0.0025 * fs, dMid = 0.0005 * fs
        var lift: Float = 0
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            // Three bands: low | (mid | high). The low band also passes the high crossover's allpass.
            let (lowL, restL) = x1L.split(l), (lowR, restR) = x1R.split(r)
            let (midL, hiL) = x2L.split(restL), (midR, hiR) = x2R.split(restR)
            let aLowL = apL.process(lowL), aLowR = apR.process(lowR)
            dLowL.push(aLowL); dLowR.push(aLowR); dMidL.push(midL); dMidR.push(midR)
            let lo2L = dLowL.read(dLow), lo2R = dLowR.read(dLow)
            let mi2L = dMidL.read(dMid), mi2R = dMidR.read(dMid)
            // Dynamic high lift: opens on transients (fast envelope over slow).
            let h = max(abs(hiL), abs(hiR))
            env += (h - env) * (h > env ? 0.05 : 0.002)
            slow += (h - slow) * 0.0002
            let transient = clampF(env / max(slow * 1.5, 1e-5) - 1, 0, 2)
            let hiGain = 1 + hiAmt.next() * (1.2 + transient * 0.9)
            lift = max(lift, hiGain)
            let la = loAmt.next()
            // Exciter: rectified high band, re-filtered, makes new upper harmonics.
            let ex = excite.next()
            // Five times the harmonics it made before (MODE ON at full PROCESS changed the top by 0.3 dB).
            let gL = excHP.l.process(abs(hiL) * 7.5), gR = excHP.r.process(abs(hiR) * 7.5)
            let pl = lo2L * (1 + la * 0.6) + mi2L + hiL * hiGain + gL * ex
            let pr = lo2R * (1 + la * 0.6) + mi2R + hiR * hiGain + gR * ex
            let m = procMix.next(Glide.switchRate), go = outG.next()
            // The dry path is the band sum without the time alignment, so PROCESS IN is click-free.
            let flatL = aLowL + midL + hiL, flatR = aLowR + midR + hiR
            b.left[i] = (flatL + (pl - flatL) * m) * go
            b.right[i] = (flatR + (pr - flatR) * m) * go
        }
        readoutValue = linToDb(lift)    // dB of high-band lift
    }
}
