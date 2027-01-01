// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - The sixteen modules with approved faceplate art (locked 1:1)
//
// DESK · GLUE · FAST · GLOW (dynamics sheet) · SCULPT · PRESS · SIBIL · SPACE (vocal sheet)
// FOLLOW · VOWEL · CRUSH · OVER (filter/drive sheet) · SPRING · PLATE · SWEEP · FLANGE (space sheet).
// Every parameter here is a printed control on the approved panel, in the panel's units and
// order; UI/ApprovedFaces.swift places the live controls over the printed ones.

// MARK: DESK — channel strip (trim · HPF · LPF · 4-band EQ with Q · gate · compressor · output · level)
//
// HIGH PASS is the console's 18 dB/octave filter (third-order: one pole and a Q 1 biquad), LOW
// PASS its 12 dB/octave one.

final class DeskModule: ModuleBase {
    enum I { static let trim = 0, hpf = 1, lpf = 2, hfG = 3, hfF = 4, hfQ = 5, hmfG = 6, hmfF = 7, hmfQ = 8, lmfG = 9, lmfF = 10, lmfQ = 11,
             lfG = 12, lfF = 13, lfQ = 14, gateT = 15, gateR = 16, gateIn = 17, compT = 18, compRatio = 19, compA = 20, compR = 21, compIn = 22,
             output = 23, level = 24 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.desk", displayName: "DESK", subtitle: "Channel strip", category: .channelStrip,
        searchTags: ["console", "channel", "desk", "strip", "eq", "gate", "compressor", "hpf"],
        parameters: [.db("desk.trim", "INPUT TRIM", -24, 24, 0), .hz("desk.hpf", "HIGH PASS", 20, 200, 20), .hz("desk.lpf", "LOW PASS", 3000, 20000, 20000),
                     .db("desk.hf.gain", "HF", -15, 15, 0), .hz("desk.hf.freq", "HF HZ", 6000, 16000, 10000), .toggle("desk.hf.q", label: "Q"),
                     .db("desk.hmf.gain", "HMF", -15, 15, 0), .hz("desk.hmf.freq", "HMF HZ", 600, 6000, 1500), .toggle("desk.hmf.q", label: "Q"),
                     .db("desk.lmf.gain", "LMF", -15, 15, 0), .hz("desk.lmf.freq", "LMF HZ", 100, 1200, 250), .toggle("desk.lmf.q", label: "Q"),
                     .db("desk.lf.gain", "LF", -15, 15, 0), .hz("desk.lf.freq", "LF HZ", 20, 200, 60), .toggle("desk.lf.q", label: "Q"),
                     .db("desk.gate.thresh", "GATE THRESH", -60, 0, -60), .db("desk.gate.range", "RANGE", 0, 60, 30), .toggle("desk.gate.in", label: "IN"),
                     .db("desk.comp.thresh", "COMP THRESH", -40, 0, 0), .num("desk.comp.ratio", "RATIO", 1.5, 10, 3), .ms("desk.comp.attack", "ATTACK", 0.1, 30, 3),
                     .ms("desk.comp.release", "RELEASE", 100, 3000, 300), .toggle("desk.comp.in", label: "IN"),
                     .db("desk.output", "OUTPUT", -24, 24, 0), .db("desk.level", "LEVEL", -24, 12, 0)],
        dryWetIsCorrelated: true, make: { DeskModule(descriptor: DeskModule.descriptor) })
    /// HIGH PASS (after its one-pole), LOW PASS, then HF, HMF, LMF, LF: run a block at a time in
    /// the native core, before the gate and compressor.
    private let eq = DAWBiquadChain(count: 6)
    private enum EQ { static let hp = 0, lp = 1, hf = 2, hmf = 3, lmf = 4, lf = 5 }
    private var hpPoleL = DAWOnePole(), hpPoleR = DAWOnePole()
    private var gateEnv = DAWEnvelopeFollower(), compEnv = DAWEnvelopeFollower()
    private var gateG: Float = 1, gateA: Float = 0, gateR: Float = 0
    /// The console gate opens at THRESH, closes 4 dB under it and holds 20 ms first, so it
    /// doesn't chatter on a decaying note (as the channel gates on a large-format desk).
    private var gateOpen = false, gateHold = 0, gateHoldFrames = 0
    private var gc = GainComputer()
    private var trim = GainRamp(), out = GainRamp()
    override func update() {
        eq[EQ.hp].set(.highpass, frequency: Double(p(I.hpf)), q: 1.0, sampleRate: sampleRate)
        hpPoleL.setLowpass(frequency: Double(p(I.hpf)), sampleRate: sampleRate); hpPoleR.setLowpass(frequency: Double(p(I.hpf)), sampleRate: sampleRate)
        eq[EQ.lp].set(.lowpass, frequency: Double(p(I.lpf)), q: 0.707, sampleRate: sampleRate)
        eq[EQ.hf].set(.highShelf, frequency: Double(p(I.hfF)), q: on(I.hfQ) ? 1.2 : 0.7, gainDB: Double(p(I.hfG)), sampleRate: sampleRate)
        eq[EQ.hmf].set(.peak, frequency: Double(p(I.hmfF)), q: on(I.hmfQ) ? 2.5 : 0.9, gainDB: Double(p(I.hmfG)), sampleRate: sampleRate)
        eq[EQ.lmf].set(.peak, frequency: Double(p(I.lmfF)), q: on(I.lmfQ) ? 2.5 : 0.9, gainDB: Double(p(I.lmfG)), sampleRate: sampleRate)
        eq[EQ.lf].set(.lowShelf, frequency: Double(p(I.lfF)), q: on(I.lfQ) ? 1.2 : 0.7, gainDB: Double(p(I.lfG)), sampleRate: sampleRate)
        gateEnv.set(attack: 0.0003, release: 0.01, sampleRate: sampleRate)
        gateA = Float(exp(-1 / (0.001 * sampleRate))); gateR = Float(exp(-1 / (0.08 * sampleRate)))
        gateHoldFrames = Int(0.02 * sampleRate)
        compEnv.set(attack: Double(p(I.compA)) / 1000, release: Double(p(I.compR)) / 1000, sampleRate: sampleRate)
        gc.thresholdDB = p(I.compT); gc.ratio = p(I.compRatio); gc.kneeDB = 6
        trim.set(dbToLin(p(I.trim))); out.set(dbToLin(p(I.output)) * dbToLin(p(I.level)))
    }
    override func reset() { super.reset(); trim.snap(); out.snap(); eq.reset(); hpPoleL.reset(); hpPoleR.reset(); gateEnv.reset(); compEnv.reset(); gateG = 1; gateOpen = false; gateHold = 0 }
    override func render(_ b: StereoBlock) {
        let useHP = p(I.hpf) > 21, useLP = p(I.lpf) < 19900, gateOn = on(I.gateIn), compOn = on(I.compIn)
        let thr = dbToLin(p(I.gateT)), closeThr = dbToLin(p(I.gateT) - 4), floorG = dbToLin(-p(I.gateR))
        var worst: Float = 0
        trim.begin(frames: b.frames); out.begin(frames: b.frames)
        for i in 0..<b.frames {
            let tg = trim.next()
            var l = b.left[i] * tg, r = b.right[i] * tg
            if useHP { l = hpPoleL.highpass(l); r = hpPoleR.highpass(r) }
            b.left[i] = l; b.right[i] = r
        }
        var mask = eq.all
        if !useHP { mask &= ~(1 << UInt(EQ.hp)) }
        if !useLP { mask &= ~(1 << UInt(EQ.lp)) }
        eq.run(b.left, b.right, b.frames, mask: mask)
        for i in 0..<b.frames {
            var l = b.left[i], r = b.right[i]
            if gateOn {
                let level = gateEnv.process(max(abs(l), abs(r)))
                if level > thr { gateOpen = true; gateHold = gateHoldFrames } else if level < closeThr { gateOpen = false }
                if gateHold > 0 { gateHold -= 1 }
                let target: Float = (gateOpen || gateHold > 0) ? 1 : floorG
                gateG = target > gateG ? target + gateA * (gateG - target) : target + gateR * (gateG - target)
                l *= gateG; r *= gateG
                worst = max(worst, -linToDb(gateG))
            }
            if compOn {
                let level = compEnv.process(max(abs(l), abs(r)))
                let g = gc.gainDB(forLevelDB: linToDb(level))
                worst = max(worst, -g)
                let lin = dbToLin(g); l *= lin; r *= lin
            }
            let og = out.next()
            b.left[i] = l * og; b.right[i] = r * og
        }
        gainReductionDB = min(worst, 60)
    }
}

// MARK: GLUE — bus compressor (British console bus compressor style)
//
// VCA bus compressor. A fast mean-square level detector (0.5 ms) feeds the gain-control
// voltage, which carries ATTACK and RELEASE (in dB, so the labelled times are the measured 63 %
// times). AUTO is the console's program-dependent release: short (~0.1 s) after a transient,
// stretching toward ~1.2 s while the mix is held down for a while, so drums breathe and
// sustained passages don't pump.

final class GlueModule: ModuleBase {
    enum I { static let threshold = 0, ratio = 1, attack = 2, release = 3, scHPF = 4, makeup = 5, mix = 6, inSw = 7, auto = 8 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.glue", displayName: "GLUE", subtitle: "Bus compressor", category: .dynamics,
        searchTags: ["bus", "compressor", "glue", "mix", "master"],
        parameters: [.db("glue.threshold", "THRESHOLD", -20, 10, -5), .num("glue.ratio", "RATIO", 1.5, 10, 4),
                     .ms("glue.attack", "ATTACK", 0.1, 30, 10), .num("glue.release", "RELEASE", 0.1, 3, 0.6),
                     .hz("glue.schpf", "SC HPF", 20, 250, 20), .db("glue.makeup", "MAKEUP", -12, 24, 0), .pct("glue.mix", "MIX", 100),
                     .toggle("glue.in", label: "IN", defaultOn: true), .toggle("glue.auto", label: "AUTO", defaultOn: true)],
        dryWetIsCorrelated: true, make: { GlueModule(descriptor: GlueModule.descriptor) })
    private var detector = DAWEnvelopeFollower()
    private var gr = GainSmoother()
    private var autoMemory: Float = 0, memCharge: Float = 0, memRest: Float = 0
    private var sc = DAWStereoBiquad()
    private var gc = GainComputer()
    private var makeup = GainRamp(), mixRamp = GainRamp()
    override func update() {
        detector.set(attack: 0.0005, release: 0.0005, sampleRate: sampleRate)
        gr.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)), sampleRate: sampleRate)
        memCharge = Float(exp(-1 / (1.5 * sampleRate))); memRest = Float(exp(-1 / (3.0 * sampleRate)))
        sc.set(.highpass, frequency: Double(p(I.scHPF)), q: 0.707, sampleRate: sampleRate)
        gc.thresholdDB = p(I.threshold); gc.ratio = max(1, p(I.ratio)); gc.kneeDB = 8
        makeup.set(dbToLin(p(I.makeup))); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
    }
    override func reset() { super.reset(); detector.reset(); gr.reset(); sc.reset(); autoMemory = 0; makeup.snap(); mixRamp.snap() }
    override func render(_ b: StereoBlock) {
        guard on(I.inSw) else { gainReductionDB = 0; return }
        var worst: Float = 0
        let auto = on(I.auto), useSC = p(I.scHPF) > 21
        makeup.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        // RELEASE, or AUTO's: 0.1 s fresh, up to 1.2 s after sustained reduction (as a slowdown
        // of the RELEASE time constant, held for this block).
        let slowdown: Float = auto ? (0.1 + 1.1 * autoMemory) / max(0.1, p(I.release)) : 1
        // The loop works on local copies of its state (written back after): a stored `var` of
        // the class gets a run-time exclusivity check on every mutating call. Same maths.
        var sc = self.sc, detector = self.detector, gr = self.gr, makeup = self.makeup, mixRamp = self.mixRamp
        var autoMemory = self.autoMemory
        let gc = self.gc, memCharge = self.memCharge, memRest = self.memRest
        for i in 0..<b.frames {
            var dl = b.left[i], dr = b.right[i]
            if useSC { dl = sc.l.process(dl); dr = sc.r.process(dr) }
            let level = detector.processSquared(max(abs(dl), abs(dr)))   // RMS of the linked pair
            let reduction = gr.process(-gc.gainDB(forLevelDB: linToDb(level)), slowdown: slowdown)
            if auto {
                let drive = min(1, reduction / 4)
                autoMemory = drive > autoMemory ? drive + memCharge * (autoMemory - drive) : memRest * autoMemory
            }
            if reduction > worst { worst = reduction }
            let lin = dbToLin(-reduction) * makeup.next(), mix = mixRamp.next()
            b.left[i] = lerp(b.left[i], b.left[i] * lin, mix); b.right[i] = lerp(b.right[i], b.right[i] * lin, mix)
        }
        self.sc = sc; self.detector = detector; self.gr = gr; self.makeup = makeup; self.mixRamp = mixRamp
        self.autoMemory = autoMemory
        gainReductionDB = worst
    }
}

// MARK: FAST — FET compressor
//
// The FET and its class-A make-up stage add mostly second harmonic, more as the reduction
// deepens, then the line stage rounds the peaks.

final class FastModule: ModuleBase {
    enum I { static let input = 0, output = 1, attack = 2, release = 3, ratio = 4, inSw = 5, hpf = 6, mix = 7 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.fast", displayName: "FAST", subtitle: "FET compressor", category: .dynamics,
        searchTags: ["fet", "compressor", "fast", "drums", "vocal"],
        parameters: [.db("fast.input", "INPUT", -24, 24, 0), .db("fast.output", "OUTPUT", -24, 24, 0),
                     .ms("fast.attack", "ATTACK", 0.1, 10, 1), .num("fast.release", "RELEASE", 0.3, 10, 1),
                     .steps("fast.ratio", label: "RATIO", names: ["4", "8", "12", "20"], defaultIndex: 0),
                     .toggle("fast.in", label: "IN", defaultOn: true), .hz("fast.hpf", "HPF", 60, 250, 60), .pct("fast.mix", "MIX", 100)],
        dryWetIsCorrelated: true, make: { FastModule(descriptor: FastModule.descriptor) })
    private var env = DAWEnvelopeFollower()
    private var sc = DAWStereoBiquad()
    private var gc = GainComputer()
    private var dcL = DCBlocker(), dcR = DCBlocker(), evenL = EvenHarmonic(), evenR = EvenHarmonic()
    private var inGain = GainRamp(), outGain = GainRamp(), mixRamp = GainRamp()
    override func update() {
        env.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 10, sampleRate: sampleRate)
        dcL.set(cornerHz: DCBlocker.lineHz, sampleRate: sampleRate); dcR.set(cornerHz: DCBlocker.lineHz, sampleRate: sampleRate)
        evenL.set(sampleRate: sampleRate); evenR.set(sampleRate: sampleRate)
        sc.set(.highpass, frequency: Double(p(I.hpf)), q: 0.707, sampleRate: sampleRate)
        gc.thresholdDB = -12; gc.ratio = [4, 8, 12, 20][step(I.ratio)]; gc.kneeDB = 3
        inGain.set(dbToLin(p(I.input))); outGain.set(dbToLin(p(I.output))); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
    }
    override func reset() { super.reset(); env.reset(); sc.reset(); dcL.reset(); dcR.reset(); evenL.reset(); evenR.reset(); inGain.snap(); outGain.snap(); mixRamp.snap() }
    override func render(_ b: StereoBlock) {
        guard on(I.inSw) else { gainReductionDB = 0; return }
        var worst: Float = 0
        let useSC = p(I.hpf) > 61
        inGain.begin(frames: b.frames); outGain.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let ig = inGain.next(), og = outGain.next(), mix = mixRamp.next()
            let l = b.left[i] * ig, r = b.right[i] * ig
            var dl = l, dr = r
            if useSC { dl = sc.l.process(dl); dr = sc.r.process(dr) }
            let level = env.process(max(abs(dl), abs(dr)))
            let g = gc.gainDB(forLevelDB: linToDb(level))
            if -g > worst { worst = -g }
            let lin = dbToLin(g)
            let colour = min(-g, 20) * 0.012 + 0.02
            let vl = l * lin, vr = r * lin
            let wl = dcL.process(Shaper.tanhFast(evenL.process(vl, amount: colour) * 0.9)) * 1.1 * og
            let wr = dcR.process(Shaper.tanhFast(evenR.process(vr, amount: colour) * 0.9)) * 1.1 * og
            b.left[i] = lerp(b.left[i], wl, mix); b.right[i] = lerp(b.right[i], wr, mix)
        }
        gainReductionDB = worst
    }
}

// MARK: GLOW — optical compressor
//
// Modelled on a classic optical leveller's behaviour, not its schematic:
//   • The light panel follows the program arriving at the cell at once; everything slow is the
//     photocell. (Reading the output back through a 12 ms detector lagged the cell, and the
//     slow half held the overshoot for seconds: in LIMIT, louder input came out quieter.)
//   • MODE COMP: about 3:1 with a wide soft knee. MODE LIMIT: about 12:1 with a tight knee.
//   • Optical cell: about 10 ms attack; release in two stages: the first half lets go in
//     about 60 ms, the rest over 1 to 15 s. The slow stage gets slower the longer and harder
//     the cell has been driven (the phosphor "remembers"), and recovers when it rests.
//   • Tube make-up stage: GAIN drives a two-stage tube amplifier. It adds mostly second
//     harmonic, about 0.3 % at line level, more when GAIN is pushed, and rounds peaks that
//     run into it. DC from the asymmetry is blocked (5 Hz).
//   • PEAK REDUCTION sets how hard the cell is driven (threshold 0 to -40 dBFS), GAIN is the
//     make-up (10 = unity), MIX blends dry under it.

final class GlowModule: ModuleBase {
    enum I { static let peak = 0, gain = 1, mode = 2, mix = 3, inSw = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.glow", displayName: "GLOW", subtitle: "Optical compressor", category: .dynamics,
        searchTags: ["opto", "optical", "leveller", "vocal", "bass", "smooth", "limiter"],
        parameters: [.num("glow.peak", "PEAK REDUCTION", 0, 40, 15), .db("glow.gain", "GAIN", -10, 40, 10),
                     .steps("glow.mode", label: "MODE", names: ["COMP", "LIMIT"], defaultIndex: 0), .pct("glow.mix", "MIX", 100),
                     .toggle("glow.in", label: "IN", defaultOn: true),
                     // METER GR / OUT: picks what the face's VU shows. The audio never reads it.
                     .steps("glow.meter", label: "METER", names: ["GR", "OUT"], defaultIndex: 1)],
        dryWetIsCorrelated: true, make: { GlowModule(descriptor: GlowModule.descriptor) })

    /// Static curve for each MODE position: slope above the knee (1 − 1/ratio: 3:1 and 12:1)
    /// and knee width (dB).
    static func curve(mode: Int) -> (slope: Float, kneeDB: Float) { mode == 0 ? (2.0 / 3, 10) : (11.0 / 12, 3) }
    /// Gain reduction (dB, positive) the cell aims for at this input level.
    @inline(__always) static func target(levelDB: Float, thresholdDB: Float, slope: Float, kneeDB: Float) -> Float {
        let over = levelDB - thresholdDB
        if over <= -kneeDB / 2 { return 0 }
        if over >= kneeDB / 2 { return slope * over }
        let t = over + kneeDB / 2
        return slope * t * t / (2 * kneeDB)
    }

    // Detector (rectified output level) and the two halves of the T4 cell, in dB of reduction.
    private var level: Float = 0
    private var fastGR: Float = 0, slowGR: Float = 0
    /// 0…1: how long and hard the cell has been lit; slows the second release stage.
    private var memory: Float = 0
    private var thresholdDB: Float = -15, slope: Float = 2.0 / 3, kneeDB: Float = 10
    private var makeup = GainRamp(), mixRamp = GainRamp()
    private var detAttack: Float = 0, detRelease: Float = 0, cellAttack: Float = 0, fastRelease: Float = 0
    private var memCharge: Float = 0, memRest: Float = 0
    private var minSlowTau: Float = 1.0, maxSlowTau: Float = 15
    /// Tube stage: second-harmonic amount (grows with GAIN) and the DC blocker's state.
    private var tubeEven: Float = 0.015, dcCoef: Float = 0, dcInL: Float = 0, dcOutL: Float = 0, dcInR: Float = 0, dcOutR: Float = 0

    override func update() {
        let sr = sampleRate
        func coef(_ seconds: Double) -> Float { Float(exp(-1 / (seconds * sr))) }
        detAttack = coef(0.0005); detRelease = coef(0.012)
        cellAttack = coef(0.010); fastRelease = coef(0.020)   // the fast half is gone by ~60 ms
        memCharge = coef(4.0); memRest = coef(12.0)
        thresholdDB = -p(I.peak)
        let c = GlowModule.curve(mode: step(I.mode))
        slope = c.slope; kneeDB = c.kneeDB
        let gain = dbToLin(p(I.gain) - 10)
        makeup.set(gain); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
        // Even harmonic grows with level and as GAIN drives the tubes harder.
        tubeEven = 0.012 * powf(gain, 0.75)
        dcCoef = coef(1 / (2 * Double.pi * 5))
    }
    /// The tube make-up stage for one sample: second harmonic, then a soft rounding of peaks.
    @inline(__always) private func tube(_ x: Float) -> Float {
        let y = x + tubeEven * x * x
        let a = abs(y)
        return a < 0.8 ? y : (y > 0 ? 1 : -1) * (0.8 + 0.2 * tanhf((a - 0.8) / 0.2))
    }
    override func reset() {
        super.reset(); level = 0; fastGR = 0; slowGR = 0; memory = 0; makeup.snap(); mixRamp.snap()
        dcInL = 0; dcOutL = 0; dcInR = 0; dcOutR = 0
    }
    override func render(_ b: StereoBlock) {
        guard on(I.inSw) else { gainReductionDB = 0; fastGR = 0; slowGR = 0; level = 0; return }
        var worst: Float = 0
        makeup.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        let perSample = Float(1 / sampleRate)
        for i in 0..<b.frames {
            let x = max(abs(b.left[i]), abs(b.right[i]))          // the light panel
            level = x > level ? x + detAttack * (level - x) : x + detRelease * (level - x)
            let want = GlowModule.target(levelDB: linToDb(level), thresholdDB: thresholdDB, slope: slope, kneeDB: kneeDB)
            // Fast half: 10 ms on; off in ~60 ms (time constant 20 ms).
            fastGR = want > fastGR ? want + cellAttack * (fastGR - want) : want + fastRelease * (fastGR - want)
            // Slow half: same attack; lets go over 1–15 s depending on the cell's memory.
            if want > slowGR {
                slowGR = want + cellAttack * (slowGR - want)
            } else {
                let tau = minSlowTau + (maxSlowTau - minSlowTau) * memory
                slowGR = want + expf(-perSample / tau) * (slowGR - want)
            }
            let gr = 0.5 * (fastGR + slowGR)
            // Memory charges while the cell is working hard, and fades while it rests.
            let drive = min(1, gr / 6)
            memory = drive > memory ? drive + memCharge * (memory - drive) : memRest * memory
            if gr > worst { worst = gr }
            let lin = dbToLin(-gr) * makeup.next(), mix = mixRamp.next()
            // Tube stage on the wet path, DC from its asymmetry blocked.
            let tl = tube(b.left[i] * lin), tr = tube(b.right[i] * lin)
            dcOutL = tl - dcInL + dcCoef * dcOutL; dcInL = tl
            dcOutR = tr - dcInR + dcCoef * dcOutR; dcInR = tr
            b.left[i] = lerp(b.left[i], dcOutL, mix); b.right[i] = lerp(b.right[i], dcOutR, mix)
        }
        gainReductionDB = worst
    }
}

// MARK: SCULPT — 4-band equaliser

final class SculptModule: ModuleBase {
    enum I { static let input = 0, output = 1, hfF = 2, hfG = 3, hfShelf = 4, hmF = 5, hmG = 6, hmBell = 7, lmF = 8, lmG = 9, lmBell = 10, lfF = 11, lfG = 12, lfShelf = 13 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.sculpt", displayName: "SCULPT", subtitle: "4 band equaliser", category: .eq,
        searchTags: ["eq", "equalizer", "4 band", "shelf", "bell", "parametric"],
        parameters: [.db("sculpt.input", "INPUT", -24, 24, 0), .db("sculpt.output", "OUTPUT", -24, 24, 0),
                     .hz("sculpt.hf.freq", "HF HZ", 3000, 12000, 6000), .db("sculpt.hf.gain", "HF", -15, 15, 0), .toggle("sculpt.hf.shelf", label: "SHELF", defaultOn: true),
                     .hz("sculpt.hm.freq", "HM HZ", 800, 3000, 1500), .db("sculpt.hm.gain", "HM", -15, 15, 0), .toggle("sculpt.hm.bell", label: "BELL", defaultOn: true),
                     .hz("sculpt.lm.freq", "LM HZ", 200, 800, 400), .db("sculpt.lm.gain", "LM", -15, 15, 0), .toggle("sculpt.lm.bell", label: "BELL", defaultOn: true),
                     .hz("sculpt.lf.freq", "LF HZ", 30, 120, 60), .db("sculpt.lf.gain", "LF", -15, 15, 0), .toggle("sculpt.lf.shelf", label: "SHELF", defaultOn: true)],
        dryWetIsCorrelated: true, make: { SculptModule(descriptor: SculptModule.descriptor) })
    /// The four bands HF, HM, LM, LF, both channels side by side, run a block at a time in the
    /// native core. A band at exactly 0 dB is left out of the run (`on`), so an EQ with flat
    /// bands costs only what its moved bands cost.
    private let bands = DAWBiquadChain(count: 4)
    private var on: UInt = 0
    private var gain = GainRamp()
    override func update() {
        // Proportional Q, as on the classic 4-band 500-series EQs: a bell is broad and gentle
        // for small moves and narrows as the boost or cut grows (Q 0.5 at 0 dB → 2.0 at ±15 dB).
        let pq: (Float) -> Double = { g in 0.5 + Double(abs(g)) / 15 * 1.5 }
        bands[0].set(on(I.hfShelf) ? .highShelf : .peak, frequency: Double(p(I.hfF)), q: on(I.hfShelf) ? 0.7 : pq(p(I.hfG)), gainDB: Double(p(I.hfG)), sampleRate: sampleRate)
        bands[1].set(on(I.hmBell) ? .peak : .highShelf, frequency: Double(p(I.hmF)), q: on(I.hmBell) ? pq(p(I.hmG)) : 0.7, gainDB: Double(p(I.hmG)), sampleRate: sampleRate)
        bands[2].set(on(I.lmBell) ? .peak : .lowShelf, frequency: Double(p(I.lmF)), q: on(I.lmBell) ? pq(p(I.lmG)) : 0.7, gainDB: Double(p(I.lmG)), sampleRate: sampleRate)
        bands[3].set(on(I.lfShelf) ? .lowShelf : .peak, frequency: Double(p(I.lfF)), q: on(I.lfShelf) ? 0.7 : pq(p(I.lfG)), gainDB: Double(p(I.lfG)), sampleRate: sampleRate)
        gain.set(dbToLin(p(I.input)) * dbToLin(p(I.output)))
        // A band that goes flat starts from rest when it is turned up again.
        flatten(0, I.hfG); flatten(1, I.hmG); flatten(2, I.lmG); flatten(3, I.lfG)
    }
    private func flatten(_ band: Int, _ gainIndex: Int) {
        let bit: UInt = 1 << UInt(band)
        if p(gainIndex) == 0 { if on & bit != 0 { bands[band].reset() }; on &= ~bit } else { on |= bit }
    }
    override func reset() { super.reset(); bands.reset(); gain.snap() }
    override func render(_ b: StereoBlock) {
        bands.run(b.left, b.right, b.frames, mask: on)
        gain.begin(frames: b.frames)
        for i in 0..<b.frames {
            let g = gain.next()
            b.left[i] *= g; b.right[i] *= g
        }
    }
}

// MARK: PRESS — VCA compressor (classic RMS VCA style)
//
// A VCA compressor of the 160 school: a true-RMS detector (it reacts to loudness, not
// peaks, so it pumps less and grabs bass evenly), a wide "over-easy" soft knee, and fast,
// clean VCA gain. ATTACK / RELEASE set the RMS detector's times.

final class PressModule: ModuleBase, SidechainReceiver {
    enum I { static let input = 0, output = 1, attack = 2, release = 3, ratio = 4, mix = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.press", displayName: "PRESS", subtitle: "VCA compressor", category: .dynamics,
        searchTags: ["compressor", "vca", "channel", "dynamics"],
        parameters: [.db("press.input", "INPUT", -24, 24, 0), .db("press.output", "OUTPUT", -24, 24, 0),
                     .ms("press.attack", "ATTACK", 0.1, 10, 3), .ms("press.release", "RELEASE", 50, 1000, 150),
                     .steps("press.ratio", label: "RATIO", names: ["2:1", "4:1", "8:1", "12:1"], defaultIndex: 1), .pct("press.mix", "MIX", 100)],
        dryWetIsCorrelated: true, make: { PressModule(descriptor: PressModule.descriptor) })
    private var env = DAWEnvelopeFollower()
    private var gr = GainSmoother()
    private var gc = GainComputer()
    private var inG = GainRamp(), outG = GainRamp(), mixRamp = GainRamp()
    /// The detector's mean square below which the gain computer asks for no reduction (the
    /// knee's foot), so a quiet passage skips the logarithm.
    private var quietMeanSquare: Float = 0
    /// +3 dB so a sine's RMS reads like its peak on the threshold scale (20·log10 1.414).
    private static let rmsToPeakDB: Float = 20 * log10f(1.414)
    /// 10·log10(x) = dbPerLog2Power·log2(x), and 10^(dB/20) = 2^(dB·log2PerDB): log2 / exp2 are
    /// the cheapest exact forms on the audio thread (log10f / powf cost more).
    private static let dbPerLog2Power: Float = 10 * log10f(2)
    private static let log2PerDB: Float = log2f(10) / 20
    override func update() {
        // Integrate mean square over a musical waveform, including bass. A 0.5 ms detector
        // followed individual 200 Hz sine peaks and behaved like a peak detector; the 5 ms
        // window restores the square-versus-sine RMS distinction. ATTACK and RELEASE still
        // control the separate gain voltage below.
        env.set(attack: 0.005, release: 0.005, sampleRate: sampleRate)
        gr.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 1000, sampleRate: sampleRate)
        gc.thresholdDB = -18; gc.ratio = [2, 4, 8, 12][step(I.ratio)]; gc.kneeDB = 10
        inG.set(dbToLin(p(I.input))); outG.set(dbToLin(p(I.output))); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
        quietMeanSquare = powf(10, (gc.thresholdDB - gc.kneeDB / 2 - Self.rmsToPeakDB) / 10)
    }
    override func reset() { super.reset(); env.reset(); gr.reset(); inG.snap(); outG.snap(); mixRamp.snap() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        inG.begin(frames: b.frames); outG.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let ig = inG.next(), mix = mixRamp.next()
            let l = b.left[i] * ig, r = b.right[i] * ig
            // True RMS of the stereo pair, in dB straight from its mean square (10·log10, no
            // square roots), +3 dB so a sine's RMS reads like its peak on the threshold scale.
            // Below the knee's foot the computer asks for 0 dB: no logarithm needed.
            let key = detectorPair(i, b.left[i], b.right[i])
            let dl = key.0 * ig, dr = key.1 * ig
            let ms = env.processMeanSquare((dl * dl + dr * dr) * 0.5)
            let target: Float = ms < quietMeanSquare ? 0 : gc.gainDB(forLevelDB: Self.dbPerLog2Power * log2f(max(ms, 1e-14)) + Self.rmsToPeakDB)
            let g = -gr.process(-target)
            if -g > worst { worst = -g }
            // Within 0.00001 dB of no reduction the gain is 1 (under −118 dB of difference).
            let lin = (g > -0.00001 ? 1 : exp2f(g * Self.log2PerDB)) * outG.next()
            b.left[i] = lerp(b.left[i], l * lin, mix); b.right[i] = lerp(b.right[i], r * lin, mix)
        }
        gainReductionDB = worst
    }
}

// MARK: SIBIL — de-esser

final class SibilModule: ModuleBase, SidechainReceiver {
    enum I { static let frequency = 0, threshold = 1, range = 2, listen = 3, split = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.sibil", displayName: "SIBIL", subtitle: "De-esser", category: .dynamics,
        searchTags: ["de-esser", "deesser", "sibilance", "vocal", "ess"],
        parameters: [.hz("sibil.frequency", "FREQUENCY", 2000, 12000, 6500), .db("sibil.threshold", "THRESHOLD", -40, 0, -20),
                     .db("sibil.range", "RANGE", 0, 24, 12), .toggle("sibil.listen", label: "LISTEN"), .toggle("sibil.split", label: "SPLIT")],
        dryWetIsCorrelated: true, make: { SibilModule(descriptor: SibilModule.descriptor) })
    private var detect = DAWStereoBiquad(), band = DAWStereoBiquad()
    private var env = DAWEnvelopeFollower()
    override func update() {
        detect.set(.bandpass, frequency: Double(p(I.frequency)), q: 1.2, sampleRate: sampleRate)
        band.set(.highpass, frequency: Double(p(I.frequency)) * 0.7, q: 0.707, sampleRate: sampleRate)
        env.set(attack: 0.0005, release: 0.04, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); detect.reset(); band.reset(); env.reset() }
    override func render(_ b: StereoBlock) {
        var worst: Float = 0
        let listen = on(I.listen), split = on(I.split), thr = p(I.threshold), range = p(I.range)
        for i in 0..<b.frames {
            let (keyL, keyR) = detectorPair(i, b.left[i], b.right[i])
            let dl = detect.l.process(keyL), dr = detect.r.process(keyR)
            let level = linToDb(env.process(max(abs(dl), abs(dr))) + 1e-7)
            let cut = -min(range, max(0, level - thr) * 2)          // dB
            if -cut > worst { worst = -cut }
            let k = 1 - dbToLin(cut)
            if listen { b.left[i] = dl * k; b.right[i] = dr * k; continue }
            if split {
                // Split band: only the band above the frequency is reduced.
                let hl = band.l.process(b.left[i]), hr = band.r.process(b.right[i])
                b.left[i] -= hl * k; b.right[i] -= hr * k
            } else {
                // Wideband: the whole signal ducks by the cut.
                let g = 1 - k
                b.left[i] *= g; b.right[i] *= g
            }
        }
        gainReductionDB = worst
    }
}

// MARK: SPACE — studio reverb

final class SpaceModule: ModuleBase, SidechainReceiver {
    override var silentTailSeconds: Double { ReverbTiming.maxSeconds + 1.5 + 0.25 }
    enum I { static let size = 0, decay = 1, predelay = 2, damp = 3, width = 4, mix = 5, type = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.space", displayName: "SPACE", subtitle: "Studio reverb", category: .reverb,
        searchTags: ["reverb", "hall", "room", "plate", "space", "ambience"],
        parameters: [.num("space.size", "SIZE", 0, 10, 5), .num("space.decay", "DECAY", 0, 10, 5), .ms("space.predelay", "PRE-DELAY", 0, 250, 20, log: false).instant,
                     .num("space.damp", "DAMP", 0, 10, 4), .num("space.width", "WIDTH", 0, 10, 10), .pct("space.mix", "MIX", 30),
                     .steps("space.type", label: "TYPE", names: ["ROOM", "HALL", "PLATE"], defaultIndex: 1)] + ModuleReverbReturn.parameters("space"),
        dryWetIsCorrelated: true, make: { SpaceModule(descriptor: SpaceModule.descriptor) })
    private let tanks = [ReverbTank(), ReverbTank(), ReverbTank()]
    private let pre = ReverbPreDelay(), preR = ReverbPreDelay()
    private var sizeLP = DAWStereoBiquad()
    private var tapL = CrossfadeTap(), tapR = CrossfadeTap(), width = GainRamp(), mixRamp = GainRamp()
    /// Decay time the readout shows (seconds), from DECAY and SIZE.
    private(set) var decaySeconds: Float = 2
    override func setup() {
        pre.prepare(freeSeconds: 0.25, sampleRate: sampleRate); preR.prepare(freeSeconds: 0.25, sampleRate: sampleRate)
        tanks[0].prepare(sampleRate: sampleRate, sizeScale: 0.7, maxSize: SpaceModule.maxRoom)
        tanks[1].prepare(sampleRate: sampleRate, sizeScale: 1.4, maxSize: SpaceModule.maxRoom)
        tanks[2].prepare(sampleRate: sampleRate, sizeScale: 0.55, maxSize: SpaceModule.maxRoom)
        lastRoom = -1
    }
    /// SIZE moves the walls: every delay in the tank scales from 0.4× to 1.6× (a hardware
    /// reverb's room-size control), so a bigger room has sparser, later reflections and a
    /// longer tail at the same DECAY. DECAY sets the feedback; DAMP the high-frequency loss.
    static let maxRoom = 1.6
    private var lastRoom: Double = -1
    override func update() {
        let room = DialLaw.spaceRoom(Double(p(I.size)))
        if abs(room - lastRoom) > 0.004 { for t in tanks { t.setSize(room) }; lastRoom = room }
        let fb = 0.62 + p(I.decay) / 10 * 0.36
        for t in tanks { t.set(feedback: min(0.985, fb), damp: p(I.damp) / 10 * 0.8) }
        sizeLP.set(.lowpass, frequency: 20000 - Double(p(I.size)) * 800, q: 0.6, sampleRate: sampleRate)
        // RT60 of the comb bank: −60 dB after ln(1000)/ln(1/fb) trips round a ~36 ms loop × room.
        let loop = 0.036 * Float(room) * [0.7, 1.4, 0.55][min(2, max(0, step(I.type)))]
        decaySeconds = min(10, max(0.2, loop * logf(1000) / max(0.0005, -logf(min(0.985, fb)))))
        let pd = reverbReturn!.preDelaySamples(free: Float(Double(p(I.predelay)) / 1000 * sampleRate))
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        pre.use(tapL); preR.use(tapR)
        width.set(p(I.width) / 10); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
    }
    override func reset() { super.reset(); tanks.forEach { $0.reset() }; pre.reset(); preR.reset(); sizeLP.reset(); tapL.snap(); tapR.snap(); width.snap(); mixRamp.snap() }
    private let work = ReverbWork()
    override func render(_ b: StereoBlock) {
        let pd = reverbReturn!.preDelaySamples(free: Float(Double(p(I.predelay)) / 1000 * sampleRate))
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        pre.use(tapL); preR.use(tapR)
        let tank = tanks[step(I.type)]
        width.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        let k = work
        var done = 0
        while done < b.frames {
            let n = min(ReverbTank.blockLimit, b.frames - done)
            let bl = b.left + done, br = b.right + done
            for i in 0..<n {
                pre.push(bl[i]); preR.push(br[i])
                k.inL[i] = tapL.read(pre, sampleRate: sampleRate); k.inR[i] = tapR.read(preR, sampleRate: sampleRate)
            }
            tank.process(k.inL, k.inR, k.outL, k.outR, n)
            for i in 0..<n {
                let wl = sizeLP.l.process(k.outL[i]), wr = sizeLP.r.process(k.outR[i])
                let mix = mixRamp.next()
                let m = (wl + wr) * 0.5, s = (wl - wr) * 0.5 * width.next()
                let (wetL, wetR) = reverbWet(m + s, m - s, dryL: bl[i], dryR: br[i], frame: i)
                bl[i] = lerp(bl[i], wetL, mix); br[i] = lerp(br[i], wetR, mix)
            }
            done += n
        }
    }
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.readout = decaySeconds }
}

// MARK: FOLLOW — envelope filter

final class FollowModule: ModuleBase {
    enum I { static let cutoff = 0, resonance = 1, depth = 2, attack = 3, release = 4, type = 5, input = 6, output = 7 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.follow", displayName: "FOLLOW", subtitle: "Envelope filter", category: .filter,
        searchTags: ["envelope", "filter", "auto wah", "funk", "touch"],
        parameters: [.hz("follow.cutoff", "CUTOFF", 20, 20000, 300), .num("follow.resonance", "RESONANCE", 0, 10, 4), .num("follow.depth", "ENV DEPTH", 0, 10, 5),
                     .ms("follow.attack", "ATTACK", 0.1, 100, 10), .ms("follow.release", "RELEASE", 10, 1000, 150),
                     .steps("follow.type", label: "FILTER TYPE", names: ["LP", "BP", "HP"], defaultIndex: 1),
                     .db("follow.input", "INPUT", -12, 12, 0), .db("follow.output", "OUTPUT", -12, 12, 0)],
        dryWetIsCorrelated: true, make: { FollowModule(descriptor: FollowModule.descriptor) })
    private var filt = DAWStereoBiquad()
    private var env = DAWEnvelopeFollower()
    private var lastF: Double = 0
    private var inG = GainRamp(), outG = GainRamp()
    override func update() { env.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 1000, sampleRate: sampleRate); inG.set(dbToLin(p(I.input))); outG.set(dbToLin(p(I.output))) }
    override func reset() { super.reset(); filt.reset(); env.reset(); inG.snap(); outG.snap() }
    override func render(_ b: StereoBlock) {
        let kind: DAWBiquad.Kind = [.lowpass, .bandpass, .highpass][step(I.type)]
        let base = Double(p(I.cutoff)), depth = DialLaw.followOctaves(Double(p(I.depth))), q = DialLaw.followQ(Double(p(I.resonance)))
        var i = 0
        inG.begin(frames: b.frames); outG.begin(frames: b.frames)
        while i < b.frames {
            let n = min(16, b.frames - i)
            var pk: Float = 0
            for k in i..<(i + n) { let g = inG.next(); b.left[k] *= g; b.right[k] *= g; pk = max(pk, abs(b.left[k]), abs(b.right[k])) }
            let e = Double(env.process(pk))
            let f = min(sampleRate * 0.45, base * pow(2, depth * min(1, e * 3)))
            if abs(f - lastF) > 1 { filt.set(kind, frequency: f, q: q, sampleRate: sampleRate); lastF = f }
            for k in i..<(i + n) { let og = outG.next(); b.left[k] = filt.l.process(b.left[k]) * og; b.right[k] = filt.r.process(b.right[k]) * og }
            i += n
        }
    }
}

// MARK: VOWEL — formant filter

final class VowelModule: ModuleBase {
    enum I { static let morph = 0, resonance = 1, shift = 2, envAmount = 3, attack = 4, mix = 5, input = 6, output = 7 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.vowel", displayName: "VOWEL", subtitle: "Formant filter", category: .filter,
        searchTags: ["formant", "vowel", "talk", "filter", "vocal"],
        parameters: [.num("vowel.morph", "VOWEL MORPH", 0, 4, 2), .num("vowel.resonance", "RESONANCE", 0, 10, 6), .num("vowel.shift", "FORMANT SHIFT", -12, 12, 0),
                     .num("vowel.env", "ENV AMOUNT", 0, 10, 0), .ms("vowel.attack", "ATTACK", 1, 100, 10), .pct("vowel.mix", "DRY / WET", 100),
                     .db("vowel.input", "INPUT", -12, 12, 0), .db("vowel.output", "OUTPUT", -12, 12, 0)],
        dryWetIsCorrelated: true, make: { VowelModule(descriptor: VowelModule.descriptor) })
    // Dial order clockwise around the printed knob: U, E, A (top, the centre), I, O.
    private static let table: [[Double]] = [[440, 1020, 2240], [530, 1840, 2480], [730, 1090, 2440], [390, 1990, 2550], [570, 840, 2410]]
    private var f1 = DAWStereoBiquad(), f2 = DAWStereoBiquad(), f3 = DAWStereoBiquad()
    private var env = DAWEnvelopeFollower()
    private var inG = GainRamp(), outG = GainRamp(), mixRamp = GainRamp()
    private var lastMorph: Float = -1
    private func retune(morph v: Float) {
        let a = Int(floor(v)), bIdx = min(4, a + 1), t = Double(v - Float(a))
        let shift = pow(2, Double(p(I.shift)) / 12)
        func f(_ k: Int) -> Double { (VowelModule.table[a][k] + (VowelModule.table[bIdx][k] - VowelModule.table[a][k]) * t) * shift }
        let q = DialLaw.vowelQ(Double(p(I.resonance)))
        f1.set(.bandpass, frequency: f(0), q: q, sampleRate: sampleRate); f2.set(.bandpass, frequency: f(1), q: q, sampleRate: sampleRate); f3.set(.bandpass, frequency: f(2), q: q, sampleRate: sampleRate)
    }
    override func update() {
        env.set(attack: Double(p(I.attack)) / 1000, release: 0.15, sampleRate: sampleRate)
        inG.set(dbToLin(p(I.input))); outG.set(dbToLin(p(I.output))); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
        retune(morph: p(I.morph)); lastMorph = p(I.morph)
    }
    override func reset() { super.reset(); f1.reset(); f2.reset(); f3.reset(); env.reset(); inG.snap(); outG.snap(); mixRamp.snap() }
    override func render(_ b: StereoBlock) {
        let envAmt = p(I.envAmount) / 10
        inG.begin(frames: b.frames); outG.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        var i = 0
        while i < b.frames {
            let n = min(32, b.frames - i)
            if envAmt > 0.001 {
                var pk: Float = 0
                for k in i..<(i + n) { pk = max(pk, abs(b.left[k]), abs(b.right[k])) }
                let m = min(4, max(0, p(I.morph) + env.process(pk) * envAmt * 4))
                if abs(m - lastMorph) > 0.002 { retune(morph: m); lastMorph = m }
            }
            for k in i..<(i + n) {
                let g = inG.next(), og = outG.next(), mix = mixRamp.next()
                let l = b.left[k] * g, r = b.right[k] * g
                let wl = (f1.l.process(l) + f2.l.process(l) * 0.7 + f3.l.process(l) * 0.4) * 2
                let wr = (f1.r.process(r) + f2.r.process(r) * 0.7 + f3.r.process(r) * 0.4) * 2
                b.left[k] = lerp(l, wl, mix) * og; b.right[k] = lerp(r, wr, mix) * og
            }
            i += n
        }
    }
}

// MARK: CRUSH — bitcrusher

final class CrushModule: ModuleBase {
    enum I { static let bits = 0, rate = 1, drive = 2, mix = 3, lowpass = 4, mode = 5, antiAlias = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.crush", displayName: "CRUSH", subtitle: "Bitcrusher", category: .distortion,
        searchTags: ["bitcrusher", "lofi", "crush", "sample rate", "8 bit"],
        parameters: [.num("crush.bits", "BITS", 1, 16, 12), .hz("crush.rate", "RATE", 100, 44000, 11000), .num("crush.drive", "DRIVE", 0, 10, 2), .pct("crush.mix", "MIX", 100),
                     .hz("crush.lowpass", "LOW PASS", 20, 20000, 20000), .steps("crush.mode", label: "MODE", names: ["CLEAN", "DIRTY"], defaultIndex: 1),
                     .toggle("crush.antialias", label: "ANTI-ALIAS", defaultOn: true)],
        dryWetIsCorrelated: true, make: { CrushModule(descriptor: CrushModule.descriptor) })
    private var phase: Double = 0
    private var holdL: Float = 0, holdR: Float = 0
    private var lp = DAWStereoBiquad(), aa = DAWStereoBiquad()
    private var mixRamp = GainRamp()
    override func update() {
        mixRamp.set(MixLaw.wet(p(I.mix) / 100))
        lp.set(.lowpass, frequency: Double(p(I.lowpass)), q: 0.7, sampleRate: sampleRate)
        aa.set(.lowpass, frequency: min(sampleRate * 0.45, Double(p(I.rate)) * 0.45), q: 0.7, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); lp.reset(); aa.reset(); mixRamp.snap() }
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.readout = p(I.rate) / 1000 }
    /// One held sample: rounded to `steps` levels a side, then the soft edge in DIRTY.
    @inline(__always) static func crush(_ x: Float, steps: Float, dirty: Bool) -> Float {
        let q = (x * steps).rounded() / steps
        return dirty ? Shaper.fuzz(q) : q
    }
    override func render(_ b: StereoBlock) {
        let steps = powf(2, p(I.bits) - 1), inc = Double(p(I.rate)) / sampleRate
        mixRamp.begin(frames: b.frames)
        let drive = Float(DialLaw.crushDrive(Double(p(I.drive)))), dirty = step(I.mode) == 1, antiAlias = on(I.antiAlias), useLP = p(I.lowpass) < 19900
        for i in 0..<b.frames {
            var l = b.left[i] * drive, r = b.right[i] * drive
            if antiAlias { l = aa.l.process(l); r = aa.r.process(r) }
            phase += inc
            if phase >= 1 {
                phase -= 1
                holdL = Self.crush(l, steps: steps, dirty: dirty); holdR = Self.crush(r, steps: steps, dirty: dirty)
            }
            var wl = holdL / drive, wr = holdR / drive
            if useLP { wl = lp.l.process(wl); wr = lp.r.process(wr) }
            let mix = mixRamp.next()
            b.left[i] = lerp(b.left[i], wl, mix); b.right[i] = lerp(b.right[i], wr, mix)
        }
    }
}

// MARK: OVER — overdrive

final class OverModule: ModuleBase {
    enum I { static let drive = 0, tone = 1, level = 2, circuit = 3, mix = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.over", displayName: "OVER", subtitle: "Overdrive", category: .distortion,
        searchTags: ["overdrive", "tube", "diode", "distortion", "guitar"],
        parameters: [.num("over.drive", "DRIVE", 0, 10, 4), .num("over.tone", "TONE", 0, 10, 5), .num("over.level", "LEVEL", 0, 10, 5),
                     .steps("over.circuit", label: "CIRCUIT", names: ["TUBE", "DIODE"], defaultIndex: 0), .pct("over.mix", "DRY / WET", 100)],
        dryWetIsCorrelated: true, make: { OverModule(descriptor: OverModule.descriptor) })
    private var tone = DAWStereoBiquad(), pre = DAWStereoBiquad(), hump = DAWStereoBiquad()
    private var dc = DCBlocker(), dc2 = DCBlocker()
    private var driveEnv = DAWEnvelopeFollower()
    private(set) var driveLevel: Float = 0
    private var driveRamp = GainRamp(), levelRamp = GainRamp(), mixRamp = GainRamp()
    private let osL = Oversampler2x(), osR = Oversampler2x(), lanes = ChunkLanes(4)
    private let dryL = DelayLine(), dryR = DelayLine(), cleanL = DelayLine(), cleanR = DelayLine()
    override var latencySamples: Int { Oversampler2x.latency }
    override func setup() {
        dryL.prepare(maxSeconds: 0.01, sampleRate: sampleRate); dryR.prepare(maxSeconds: 0.01, sampleRate: sampleRate)
        cleanL.prepare(maxSeconds: 0.01, sampleRate: sampleRate); cleanR.prepare(maxSeconds: 0.01, sampleRate: sampleRate)
    }
    override func update() {
        driveRamp.set(Float(DialLaw.overDrive(Double(p(I.drive))))); levelRamp.set(Float(DialLaw.overLevel(Double(p(I.level))))); mixRamp.set(MixLaw.wet(p(I.mix) / 100))
        tone.set(.lowpass, frequency: DialLaw.overToneHz(Double(p(I.tone))), q: 0.7, sampleRate: sampleRate)
        pre.set(.highpass, frequency: 80, q: 0.7, sampleRate: sampleRate)
        // DIODE is the classic green overdrive pedal: the clipping diodes sit in the op-amp's
        // feedback loop behind a ~720 Hz high-pass, so only the mids and highs are driven
        // into the diodes while the lows pass clean underneath (the famous mid hump).
        hump.set(.highpass, frequency: 720, q: 0.6, sampleRate: sampleRate)
        driveEnv.set(attack: 0.005, release: 0.3, sampleRate: sampleRate)
    }
    override func reset() {
        super.reset(); tone.reset(); pre.reset(); hump.reset(); dc.reset(); dc2.reset(); driveEnv.reset()
        driveRamp.snap(); levelRamp.snap(); mixRamp.snap(); osL.reset(); osR.reset()
        dryL.reset(); dryR.reset(); cleanL.reset(); cleanR.reset()
    }
    override func render(_ b: StereoBlock) {
        let diode = step(I.circuit) == 1
        driveRamp.begin(frames: b.frames); levelRamp.begin(frames: b.frames); mixRamp.begin(frames: b.frames)
        var pk: Float = 0, done = 0
        let delay = Oversampler2x.latency + 1 // readInt after push
        while done < b.frames {
            let n = min(Oversampler2x.chunk, b.frames - done), l = b.left + done, r = b.right + done
            let dl = lanes[0], dr = lanes[1], cl = lanes[2], cr = lanes[3]
            for i in 0..<n {
                dryL.push(l[i]); dryR.push(r[i]); dl[i] = dryL.readInt(delay); dr[i] = dryR.readInt(delay)
                var x = pre.l.process(l[i]), y = pre.r.process(r[i])
                if diode {
                    let hl = hump.l.process(x), hr = hump.r.process(y)
                    cleanL.push((x - hl) * 0.6); cleanR.push((y - hr) * 0.6)
                    x = hl; y = hr
                } else {
                    cleanL.push(0); cleanR.push(0)
                }
                cl[i] = cleanL.readInt(delay); cr[i] = cleanR.readInt(delay)
                let d = driveRamp.next()
                l[i] = x * d; r[i] = y * d
                pk = max(pk, driveEnv.process(max(abs(l[i]), abs(r[i]))))
            }
            Oversampler2x.oversampled(osL, l, osR, r, n) { wl, wr, _ in
                daw_over_2x(diode ? 1 : 0, wl, n); daw_over_2x(diode ? 1 : 0, wr, n)
            }
            for i in 0..<n {
                let o = levelRamp.next(), mix = mixRamp.next()
                let wl = tone.l.process(dc.process(l[i] + cl[i])) * o
                let wr = tone.r.process(dc2.process(r[i] + cr[i])) * o
                l[i] = lerp(dl[i], wl, mix); r[i] = lerp(dr[i], wr, mix)
            }
            done += n
        }
        driveLevel = pk
    }
    /// The face's DRIVE meter reads how hard the stage is driven (dB, 0 = clipping starts).
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.readout = linToDb(driveLevel + 1e-6) }
}

// MARK: SPRING — spring reverb

final class SpringModule: ModuleBase, SidechainReceiver {
    override var silentTailSeconds: Double { ReverbTiming.maxSeconds + 1.5 + 0.25 }
    enum I { static let tension = 0, decay = 1, tone = 2, mix = 3, predelay = 4, input = 5, tank = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.spring", displayName: "SPRING", subtitle: "Spring reverb", category: .reverb,
        searchTags: ["spring", "reverb", "guitar", "surf", "drip", "tank"],
        parameters: [.num("spring.tension", "TENSION", 0, 10, 5).gliding(0.02), .num("spring.decay", "DECAY", 0, 10, 5), .num("spring.tone", "TONE", 0, 10, 5),
                     .num("spring.mix", "MIX", 0, 10, 3), .ms("spring.predelay", "PRE-DELAY", 0, 250, 0, log: false).instant, .db("spring.input", "INPUT", -12, 12, 0),
                     .toggle("spring.tank", label: "TANK")] + ModuleReverbReturn.parameters("spring"),
        dryWetIsCorrelated: true, make: { SpringModule(descriptor: SpringModule.descriptor) })
    private let springs = (0..<3).map { _ in DelayLine() }
    private var ap = (0..<6).map { _ in AllpassFilter() }
    private var band = DAWBiquad(), lp = DAWBiquad(), thin = DAWBiquad()
    private var rng = AudioRandom()
    private let pre = ReverbPreDelay()
    private var fbL: Float = 0
    private var lfo = LFO()
    private var kick: Float = 0
    private var tankWas = false
    private var tap = CrossfadeTap(), base = GainRamp(), mixRamp = GainRamp(), inG = GainRamp()
    override func setup() {
        for s in springs { s.prepare(maxSeconds: 0.1, sampleRate: sampleRate) }
        pre.prepare(freeSeconds: 0.25, sampleRate: sampleRate)
        for (i, a) in ap.enumerated() { a.prepare(length: Int(sampleRate * (0.0017 + Double(i) * 0.0011))); a.feedback = 0.6 }   // true allpasses: the loop stays below unity
        band.set(.bandpass, frequency: 2200, q: 0.5, sampleRate: sampleRate)
        thin.set(.highpass, frequency: 140, q: 0.7, sampleRate: sampleRate)   // the transducers pass little bass
        lfo.set(rateHz: 0.3, sampleRate: sampleRate)
    }
    override func update() {
        // TONE: the tank's top, 1 … 6 kHz (springs carry little above a few kHz).
        lp.set(.lowpass, frequency: DialLaw.springToneHz(Double(p(I.tone))), q: 0.7, sampleRate: sampleRate)
        tap.set(reverbReturn!.preDelaySamples(free: Float(Double(p(I.predelay)) / 1000 * sampleRate)), sampleRate: sampleRate)
        pre.use(tap)
        base.set(Float(sampleRate) * (0.028 + (1 - p(I.tension) / 10) * 0.03))
        mixRamp.set(MixLaw.wet(p(I.mix) / 10)); inG.set(dbToLin(p(I.input)))
        let t = on(I.tank)
        if t && !tankWas { kick = 1 }          // a rising TANK = a kick to the springs
        tankWas = t
    }
    override func reset() { super.reset(); springs.forEach { $0.reset() }; ap.forEach { $0.reset() }; band.reset(); lp.reset(); thin.reset(); pre.reset(); fbL = 0; kick = 0; tap.snap(); base.snap(); mixRamp.snap(); inG.snap() }
    override func render(_ b: StereoBlock) {
        tap.set(reverbReturn!.preDelaySamples(free: Float(Double(p(I.predelay)) / 1000 * sampleRate)), sampleRate: sampleRate)
        pre.use(tap)
        // DECAY: about 1 s … 4.5 s, 2 s in the middle (a tank's two to three seconds).
        let decay = 1 - 0.32 * powf(0.12, p(I.decay) / 10)
        base.begin(frames: b.frames); mixRamp.begin(frames: b.frames); inG.begin(frames: b.frames)
        for i in 0..<b.frames {
            let delayBase = base.next(), mix = mixRamp.next()
            pre.push((b.left[i] + b.right[i]) * 0.5 * inG.next())
            var x = tap.read(pre, sampleRate: sampleRate) + fbL * decay
            if kick > 0.001 { x += Float.random(in: -1...1, using: &rng) * kick; kick *= 0.9995 }
            for k in 0..<6 { x = ap[k].processUnity(x) }
            let wobble = lfo.next() * 2
            springs[0].push(x); springs[1].push(x); springs[2].push(x)
            let sum = (springs[0].read(delayBase + wobble) + springs[1].read(delayBase * 1.13 - wobble) + springs[2].read(delayBase * 1.27)) / 3
            fbL = lp.process(sum)
            let wet = thin.process(lerp(fbL, band.process(fbL) * 2, 0.4))
            let (wetL, wetR) = reverbWet(wet, wet, dryL: b.left[i], dryR: b.right[i], frame: i)
            b.left[i] = lerp(b.left[i], wetL, mix); b.right[i] = lerp(b.right[i], wetR, mix)
        }
    }
}

// MARK: PLATE — plate reverb

final class PlateModule: ModuleBase, SidechainReceiver {
    override var silentTailSeconds: Double { ReverbTiming.maxSeconds + 1.5 + 0.25 }
    enum I { static let decay = 0, predelay = 1, damp = 2, width = 3, mix = 4, input = 5, output = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.plate", displayName: "PLATE", subtitle: "Plate reverb", category: .reverb,
        searchTags: ["plate", "reverb", "vocal", "bright"],
        parameters: [.num("plate.decay", "DECAY", 0, 10, 5), .num("plate.predelay", "PRE-DELAY", 0, 10, 1).instant, .num("plate.damp", "DAMP", 0, 10, 3),
                     .num("plate.width", "WIDTH", 0, 10, 10), .num("plate.mix", "MIX", 0, 10, 3), .db("plate.input", "INPUT", -12, 12, 0), .db("plate.output", "OUTPUT", -12, 12, 0)] + ModuleReverbReturn.parameters("plate"),
        dryWetIsCorrelated: true, make: { PlateModule(descriptor: PlateModule.descriptor) })
    private let tank = ReverbTank()
    private let pre = ReverbPreDelay(), preR = ReverbPreDelay()
    private var bright = DAWStereoBiquad()
    private var diffuse = [AllpassFilter(), AllpassFilter()]
    private var tapL = CrossfadeTap(), tapR = CrossfadeTap(), width = GainRamp(), mixRamp = GainRamp(), inG = GainRamp(), outG = GainRamp()
    private(set) var decaySeconds: Float = 2
    override func setup() {
        tank.prepare(sampleRate: sampleRate, sizeScale: 0.55)
        pre.prepare(freeSeconds: 0.12, sampleRate: sampleRate); preR.prepare(freeSeconds: 0.12, sampleRate: sampleRate)
        diffuse[0].prepare(length: Int(sampleRate * 0.0043)); diffuse[1].prepare(length: Int(sampleRate * 0.0071)); diffuse[0].feedback = 0.62; diffuse[1].feedback = 0.62
        bright.set(.highShelf, frequency: 3000, q: 0.7, gainDB: 2, sampleRate: sampleRate)
    }
    override func update() {
        // DECAY is the damper: 0.5 s (pressed onto the plate) … 6 s (backed right off), on a log
        // scale. The tank's feedback is worked out from that time, so the reverb decays in the
        // time the readout shows (at the default DAMP).
        decaySeconds = Float(DialLaw.plateDecaySeconds(Double(p(I.decay))))
        tank.set(feedback: expf(-PlateModule.loopSeconds / decaySeconds), damp: p(I.damp) / 10 * 0.6)
        let pd = reverbReturn!.preDelaySamples(free: Float(DialLaw.platePredelayMs(Double(p(I.predelay))) / 1000 * sampleRate))
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        pre.use(tapL); preR.use(tapR)
        width.set(p(I.width) / 10); mixRamp.set(MixLaw.wet(p(I.mix) / 10)); inG.set(dbToLin(p(I.input))); outG.set(dbToLin(p(I.output)))
    }

    /// The tank's measured time constant per unit of −ln(feedback) at this size (RT60 ≈
    /// 0.09 s / −ln g across the range).
    private static let loopSeconds: Float = 0.09
    override func reset() { super.reset(); tank.reset(); pre.reset(); preR.reset(); bright.reset(); diffuse[0].reset(); diffuse[1].reset(); tapL.snap(); tapR.snap(); width.snap(); mixRamp.snap(); inG.snap(); outG.snap() }
    private let work = ReverbWork()
    override func render(_ b: StereoBlock) {
        let pd = reverbReturn!.preDelaySamples(free: Float(DialLaw.platePredelayMs(Double(p(I.predelay))) / 1000 * sampleRate))
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        pre.use(tapL); preR.use(tapR)
        width.begin(frames: b.frames); mixRamp.begin(frames: b.frames); inG.begin(frames: b.frames); outG.begin(frames: b.frames)
        var inGain = inG     // the tank's copy of the input ramp (the dry path reads `inG` below)
        let k = work
        var done = 0
        while done < b.frames {
            let n = min(ReverbTank.blockLimit, b.frames - done)
            let bl = b.left + done, br = b.right + done
            for i in 0..<n {
                let g = inGain.next()
                pre.push(bl[i] * g); preR.push(br[i] * g)
                k.inL[i] = tapL.read(pre, sampleRate: sampleRate); k.inR[i] = tapR.read(preR, sampleRate: sampleRate)
            }
            diffuse[0].process(inPlace: k.inL, n)
            diffuse[1].process(inPlace: k.inL, n)
            tank.process(k.inL, k.inR, k.outL, k.outR, n)
            for i in 0..<n {
                let g = inG.next(), mix = mixRamp.next(), og = outG.next()
                let l = bl[i] * g, r = br[i] * g
                let wl = bright.l.process(k.outL[i]), wr = bright.r.process(k.outR[i])
                let m = (wl + wr) * 0.5, s = (wl - wr) * 0.5 * width.next()
                let (wetL, wetR) = reverbWet(m + s, m - s, dryL: bl[i], dryR: br[i], frame: i)
                bl[i] = lerp(l, wetL, mix) * og; br[i] = lerp(r, wetR, mix) * og
            }
            done += n
        }
    }
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.readout = decaySeconds }
}

/// Work space for a reverb module's block passes (`ReverbTank.blockLimit` frames each).
final class ReverbWork {
    let inL = UnsafeMutablePointer<Float>.allocate(capacity: ReverbTank.blockLimit)
    let inR = UnsafeMutablePointer<Float>.allocate(capacity: ReverbTank.blockLimit)
    let outL = UnsafeMutablePointer<Float>.allocate(capacity: ReverbTank.blockLimit)
    let outR = UnsafeMutablePointer<Float>.allocate(capacity: ReverbTank.blockLimit)
    init() { for p in [inL, inR, outL, outR] { p.initialize(repeating: 0, count: ReverbTank.blockLimit) } }
    deinit { inL.deallocate(); inR.deallocate(); outL.deallocate(); outR.deallocate() }
}

// MARK: SWEEP — phaser

final class SweepModule: ModuleBase {
    enum I { static let rate = 0, depth = 1, feedback = 2, stages = 3, mix = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.sweep", displayName: "SWEEP", subtitle: "Phaser", category: .modulation,
        searchTags: ["phaser", "phase", "sweep", "stages"],
        parameters: [.num("sweep.rate", "RATE", 0.1, 10, 0.5), .num("sweep.depth", "DEPTH", 0, 10, 7), .num("sweep.feedback", "FEEDBACK", 0, 10, 3),
                     .steps("sweep.stages", label: "STAGES", names: ["4", "8", "12"], defaultIndex: 1), .num("sweep.mix", "MIX", 0, 10, 5)],
        dryWetIsCorrelated: true, make: { SweepModule(descriptor: SweepModule.descriptor) })
    // First-order all-pass stages, as in the classic stomp-box and studio phasers: every two
    // stages make one notch (4 stages = 2 notches, 8 = 4, 12 = 6). The LFO sweeps the
    // stages' corner exponentially, like a phaser's JFET / LDR control.
    private var zL = [Float](repeating: 0, count: 12), zR = [Float](repeating: 0, count: 12)
    private var apCoef: Float = 0
    private var lfo = LFO()
    private var fbL: Float = 0, fbR: Float = 0
    private var counter = 0
    private(set) var lfoValue: Float = 0
    private var mixRamp = GainRamp()
    override func update() { lfo.set(rateHz: Double(p(I.rate)), sampleRate: sampleRate); mixRamp.set(MixLaw.wet(p(I.mix) / 10)) }
    override func reset() { super.reset(); for i in 0..<12 { zL[i] = 0; zR[i] = 0 }; fbL = 0; fbR = 0; mixRamp.snap() }
    /// First-order all-pass coefficient for a corner at `hz`.
    @inline(__always) static func allpassCoef(hz: Double, sampleRate: Double) -> Float {
        let t = tan(Double.pi * min(hz, sampleRate * 0.45) / sampleRate)
        return Float((t - 1) / (t + 1))
    }
    override func render(_ b: StereoBlock) {
        let stages = [4, 8, 12][step(I.stages)], fb = p(I.feedback) / 10 * 0.9, depth = Double(p(I.depth)) / 10
        mixRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let mix = mixRamp.next()
            let m = Double(lfo.next())
            counter += 1
            if counter >= 8 || i == 0 {
                counter = 0
                // Sweep 200 Hz … 3.2 kHz at full depth, centred on 800 Hz.
                apCoef = SweepModule.allpassCoef(hz: 800 * pow(4, m * depth), sampleRate: sampleRate)
                lfoValue = Float(m)
            }
            var l = b.left[i] + fbL * fb, r = b.right[i] + fbR * fb
            let a = apCoef
            for k in 0..<stages {
                // y = a·x + z;  z = x − a·y   (first-order all-pass, transposed form)
                let yl = a * l + zL[k]; zL[k] = l - a * yl; l = yl
                let yr = a * r + zR[k]; zR[k] = r - a * yr; r = yr
            }
            fbL = l; fbR = r
            b.left[i] = lerp(b.left[i], (b.left[i] + l) * 0.5, mix); b.right[i] = lerp(b.right[i], (b.right[i] + r) * 0.5, mix)
        }
    }
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.readout = lfoValue }
}

// MARK: FLANGE — flanger

final class FlangeModule: ModuleBase {
    enum I { static let rate = 0, depth = 1, delay = 2, feedback = 3, mix = 4, polarity = 5, sync = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.flange", displayName: "FLANGE", subtitle: "Flanger", category: .modulation,
        searchTags: ["flanger", "flange", "jet", "modulation"],
        parameters: [.num("flange.rate", "RATE", 0.01, 5, 0.3), .num("flange.depth", "DEPTH", 0, 10, 6), .num("flange.delay", "DELAY", 0, 10, 2).gliding(0.01),
                     .num("flange.feedback", "FEEDBACK", 0, 10, 4), .num("flange.mix", "MIX", 0, 10, 5),
                     .steps("flange.polarity", label: "POLARITY", names: ["NORM", "INV"], defaultIndex: 0), .toggle("flange.sync", label: "SYNC")],
        dryWetIsCorrelated: true, make: { FlangeModule(descriptor: FlangeModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var lfo = LFO()
    private var fbL: Float = 0, fbR: Float = 0
    private var mixRamp = GainRamp(), depthRamp = GainRamp(), baseRamp = GainRamp()
    override func setup() { dl.prepare(maxSeconds: 0.03, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.03, sampleRate: sampleRate) }
    override func update() {
        mixRamp.set(MixLaw.wet(p(I.mix) / 10)); depthRamp.set(p(I.depth) / 10)
        baseRamp.set(Float(DialLaw.flangeDelayMs(Double(p(I.delay))) / 1000 * sampleRate))
        // SYNC locks the sweep to the song: RATE then picks a note value along its travel.
        let hz = on(I.sync) ? ModuleClock.tempo / 60 / FlangeModule.syncBeats(rate: p(I.rate)) : Double(p(I.rate))
        lfo.set(rateHz: hz, sampleRate: sampleRate)
    }
    /// SYNC: one sweep per note value of `FlangeSync`, chosen by where RATE sits on its travel.
    static func syncIndex(rate: Float) -> Int { FlangeSync.index(normalized: FlangeModule.descriptor.parameters[I.rate].normalized(Double(rate))) }
    static func syncBeats(rate: Float) -> Double { FlangeSync.beats[syncIndex(rate: rate)] }
    override func reset() { super.reset(); dl.reset(); dr.reset(); fbL = 0; fbR = 0; mixRamp.snap(); depthRamp.snap(); baseRamp.snap() }
    override func render(_ b: StereoBlock) {
        let fb = p(I.feedback) / 10 * 0.9 * (step(I.polarity) == 1 ? -1 : 1)
        mixRamp.begin(frames: b.frames); depthRamp.begin(frames: b.frames); baseRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let mix = mixRamp.next(), depth = depthRamp.next(), base = baseRamp.next()
            let m = (lfo.next() + 1) * 0.5
            let d = max(1, base + base * 4 * depth * m)
            dl.push(b.left[i] + fbL * fb); dr.push(b.right[i] + fbR * fb)
            fbL = dl.read(d); fbR = dr.read(d * 1.02)
            b.left[i] = lerp(b.left[i], (b.left[i] + fbL) * 0.6, mix); b.right[i] = lerp(b.right[i], (b.right[i] + fbR) * 0.6, mix)
        }
    }
}
