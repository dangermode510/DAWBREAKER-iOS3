// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - AMPS: the guitar and bass amp modules, the cabinet, the preamp and the tone control
//
// The tube amps share one engine (TubeAmpCore, both channels side by side), run at 2× so the drive doesn't alias:
//   input high-pass → bright cap → 1 to 4 triode stages (coupling high-pass, the triode's
//   asymmetric curve, Miller low-pass, bias shift when driven) → the passive TMB tone stack,
//   solved exactly for that amp's parts → master → push-pull power stage with supply sag →
//   presence / resonance (the negative-feedback loop's shelves) → output transformer band.
// Each amp is that engine with its own stage count, gains, parts and voicing.

struct AmpVoice {
    var stages = 2
    /// Linear gain of each stage at full GAIN (stage 1 is fixed, the GAIN pot sits after it).
    var stageGain: (Float, Float, Float, Float) = (12, 20, 10, 6)
    var couplingHz: (Double, Double, Double, Double) = (30, 60, 120, 200)
    var millerHz: (Double, Double, Double, Double) = (12000, 9000, 7000, 6500)
    var stack = ToneStack.american
    /// Bright cap across the GAIN pot: treble lift that fades as GAIN comes up (dB at 0).
    var brightDB: Double = 6
    /// Power-stage drive at full MASTER.
    var powerDrive: Float = 3
    /// 0…1: how far the supply sags under load (tube rectifier ≈ 0.6, silicon ≈ 0.15).
    var sag: Float = 0.25
    var presenceHz: Double = 3500
    var resonanceDB: Double = 0
    var transformerLowHz: Double = 60
    var transformerHighHz: Double = 9000
    var inputHPHz: Double = 25
}

/// The tube-amp engine, both channels of the stereo pair side by side. Coefficients are set from
/// the module's update(). The linear filters before the first tube and after the power stage run
/// at the base rate (`pre`, `post`: native biquad chains); the tubes, the stack, the power stage
/// and the transformer's top end at 2x (`amp`, the native engine in Native/Amps.cpp: the
/// transformer's low-pass near the base rate's top would lose up to 7 dB above 16 kHz at 1x).
struct TubeAmpCore {
    /// Input high-pass, then the bright cap.
    let pre = DAWBiquadChain(count: 2)
    /// Presence, resonance and the transformer's low end (linear, so their order against the 2x
    /// low-pass does not matter).
    let post = DAWBiquadChain(count: 3)
    /// GAIN and MASTER play through `gainNow` / `topNow`: they follow the knobs per 2x sample
    /// (about 0.5 ms), so the 16-frame steps of a turn never reach the tubes as a step.
    var amp = DAWTubeAmp(s1: TriodeStage(), s2: TriodeStage(), s3: TriodeStage(), s4: TriodeStage(), stack: ToneStack(),
                         xLP: DAWBiquadLanes(), sagEnv: .zero, stages: 2, gainPot: 0.5, topTarget: 1.5, sagDepth: 0.125,
                         sagAttack: 0, sagRelease: 0, glide: TubeAmpCore.potGlide, gainNow: -1, topNow: -1)
    static let potGlide: Float = 0.02

    mutating func reset() {
        pre.reset(); post.reset()
        amp.s1.reset(); amp.s2.reset(); amp.s3.reset(); amp.s4.reset(); amp.stack.reset(); amp.xLP.reset()
        amp.sagEnv = .zero; amp.gainNow = -1; amp.topNow = -1
    }

    /// `gain`, `master` 0…1; tone 0…1; presence 0…1.
    mutating func set(_ v: AmpVoice, gain: Float, bass: Float, mid: Float, treble: Float, presenceKnob: Float, master: Float, sampleRate base: Double) {
        let fs = base * 2
        amp.stages = v.stages
        pre[0].set(.highpass, frequency: v.inputHPHz, q: 0.707, sampleRate: base)
        // Bright cap: full lift at GAIN 0, none at full.
        pre[1].set(.highShelf, frequency: 2200, q: 0.6, gainDB: v.brightDB * Double(1 - gain), sampleRate: base)
        amp.s1.set(gain: v.stageGain.0, couplingHz: v.couplingHz.0, millerHz: v.millerHz.0, sampleRate: fs)
        amp.s2.set(gain: v.stageGain.1, couplingHz: v.couplingHz.1, millerHz: v.millerHz.1, sampleRate: fs)
        amp.s3.set(gain: v.stageGain.2, couplingHz: v.couplingHz.2, millerHz: v.millerHz.2, sampleRate: fs)
        amp.s4.set(gain: v.stageGain.3, couplingHz: v.couplingHz.3, millerHz: v.millerHz.3, sampleRate: fs)
        amp.stack.set(v.stack, bass: Double(bass), mid: Double(mid), treble: Double(treble), sampleRate: fs)
        post[0].set(.highShelf, frequency: v.presenceHz, q: 0.7, gainDB: Double(presenceKnob) * 10 - 3, sampleRate: base)
        post[1].set(.lowShelf, frequency: 110, q: 0.8, gainDB: v.resonanceDB, sampleRate: base)
        post[2].set(.highpass, frequency: v.transformerLowHz, q: 0.6, sampleRate: base)
        amp.xLP.set(.lowpass, frequency: v.transformerHighHz, q: 0.6, sampleRate: fs)
        // Audio-taper GAIN: most of the action in the top half, like the pot. The power stage is
        // driven by MASTER × the voice's drive; the supply sags with the load.
        amp.gainPot = Float(DialLaw.ampGainPot(Double(gain)))
        amp.topTarget = Float(DialLaw.ampMasterPot(Double(master))) * v.powerDrive
        amp.sagDepth = v.sag * 0.5
        amp.sagAttack = Float(1 - exp(-1 / (0.012 * fs)))
        amp.sagRelease = Float(1 - exp(-1 / (0.18 * fs)))
    }

    /// A stereo block in place: `pre` at the base rate, the amp at 2x through the two
    /// oversamplers, `post` at the base rate.
    mutating func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int,
                          oversamplers osL: Oversampler2x, _ osR: Oversampler2x) {
        pre.run(l, r, count)
        Oversampler2x.oversampled(osL, l, osR, r, count) { wl, wr, n in daw_tube_amp_run(&amp, wl, wr, n) }
        post.run(l, r, count)
    }
}

/// Shared shape of the three tube heads.
class TubeAmpModule: FXModule {
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private var core = TubeAmpCore()
    var outTrim = Glide(1)
    override var latencySamples: Int { Oversampler2x.latency }
    override func reset() { super.reset(); osL.reset(); osR.reset(); core.reset() }
    func apply(_ v: AmpVoice, inputDB: Float, gain: Float, bass: Float, mid: Float, treble: Float, presence: Float, master: Float, outputDB: Float) {
        core.set(v, gain: gain, bass: bass, mid: mid, treble: treble, presenceKnob: presence, master: master, sampleRate: sampleRate)
        inGain = dbToLin(inputDB)
        outTrim.target = dbToLin(outputDB)
    }
    var inGain: Float = 1
    var standby = false
    private var standbyGain = Glide(1)
    override func renderFX(_ b: StereoBlock) {
        standbyGain.target = standby ? 0 : 1
        let gi = inGain
        for i in 0..<b.frames { b.left[i] *= gi; b.right[i] *= gi }
        var c = core
        c.process(b.left, b.right, count: b.frames, oversamplers: osL, osR)
        core = c
        var pk: Float = 0, trim = outTrim, sb = standbyGain
        for i in 0..<b.frames {
            let g = trim.next() * sb.next(0.002)
            let l = b.left[i] * g, r = b.right[i] * g
            b.left[i] = l; b.right[i] = r
            pk = max(pk, abs(l), abs(r))
        }
        outTrim = trim; standbyGain = sb
        readoutValue = pk
    }
}

// MARK: BRITISH TUBE LEAD — British 100 W lead head (high gain)
//
// Three cascaded preamp stages (the second cold-biased so it clips hard and bright), the
// British TMB stack after them, EL34-style push-pull power with a silicon supply.
// LOW / HIGH is the input jack: HIGH is the hot input (+6 dB). STANDBY mutes, with a fade.

final class BritishTubeLeadModule: TubeAmpModule {
    enum I { static let gain = 0, treble = 1, middle = 2, bass = 3, presence = 4, master = 5, input = 6, standby = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.britishlead", displayName: "BRITISH TUBE LEAD", subtitle: "British lead head",
        category: .amps, searchTags: ["amp", "guitar", "british", "lead", "high gain", "el34", "tube", "british-style"],
        parameters: [.dial("btl.gain", "GAIN", 6), .dial("btl.treble", "TREBLE", 6), .dial("btl.middle", "MIDDLE", 5),
                     .dial("btl.bass", "BASS", 5), .dial("btl.presence", "PRESENCE", 5), .dial("btl.master", "MASTER", 5),
                     .steps("btl.input", label: "INPUT", names: ["LOW", "HIGH"], defaultIndex: 1),
                     .toggle("btl.standby", label: "STANDBY"), .bypass("btl.bypass")],
        dryWetIsCorrelated: false, make: { BritishTubeLeadModule(descriptor: BritishTubeLeadModule.descriptor) })
    static let voice: AmpVoice = {
        var v = AmpVoice()
        v.stages = 3; v.stageGain = (14, 28, 9, 1); v.couplingHz = (20, 110, 160, 200)
        v.millerHz = (14000, 10000, 8000, 8000); v.stack = ToneStack.british; v.brightDB = 7
        v.powerDrive = 2.4; v.sag = 0.15; v.presenceHz = 3800; v.resonanceDB = 1; v.transformerLowHz = 70
        return v
    }()
    override func update() {
        standby = on(I.standby)
        apply(Self.voice, inputDB: step(I.input) == 1 ? 6 : 0, gain: tenths(p(I.gain)), bass: tenths(p(I.bass)), mid: tenths(p(I.middle)),
              treble: tenths(p(I.treble)), presence: tenths(p(I.presence)), master: tenths(p(I.master)), outputDB: -17)
    }
}

// MARK: FLEXI AMP — a multi-voiced custom amp (CLEAN / CRUNCH / LEAD)
//
// One amp, three preamp voicings on the VOICE keys: CLEAN is one stage into the American
// stack with lots of headroom, CRUNCH two stages into the British stack, LEAD four stages into
// the modern stack. Ends in a 1×12 combo speaker, as the grille on the face says.

final class FlexiAmpModule: TubeAmpModule {
    enum I { static let voice = 0, gain = 1, bass = 2, mid = 3, treble = 4, presence = 5, master = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.flexiamp", displayName: "FLEXI AMP", subtitle: "Multi-voiced custom guitar amp",
        category: .amps, searchTags: ["amp", "guitar", "clean", "crunch", "lead", "combo", "tube"],
        parameters: [.steps("flexi.voice", label: "VOICE", names: ["CLEAN", "CRUNCH", "LEAD"], defaultIndex: 1),
                     .dial("flexi.gain", "GAIN", 5), .dial("flexi.bass", "BASS", 5), .dial("flexi.mid", "MID", 5),
                     .dial("flexi.treble", "TREBLE", 5), .dial("flexi.presence", "PRESENCE", 5), .dial("flexi.master", "MASTER", 5),
                     .bypass("flexi.bypass")],
        dryWetIsCorrelated: false, make: { FlexiAmpModule(descriptor: FlexiAmpModule.descriptor) })
    private let cab = SpeakerModel()
    override func prepareFX() { cab.set(.combo112, sampleRate: sampleRate) }
    override func reset() { super.reset(); cab.reset() }
    override func update() {
        var v = AmpVoice()
        switch step(I.voice) {
        case 0: v.stages = 1; v.stageGain = (8, 1, 1, 1); v.stack = ToneStack.american; v.brightDB = 6; v.powerDrive = 1.6; v.sag = 0.3
        case 1: v.stages = 2; v.stageGain = (14, 24, 1, 1); v.stack = ToneStack.british; v.brightDB = 5; v.powerDrive = 2.2; v.sag = 0.35
                v.couplingHz = (25, 100, 150, 150)
        default: v.stages = 4; v.stageGain = (16, 30, 12, 5); v.stack = ToneStack.modern; v.brightDB = 3; v.powerDrive = 2.4; v.sag = 0.2
                 v.couplingHz = (30, 160, 220, 260); v.resonanceDB = 2
        }
        apply(v, inputDB: 0, gain: tenths(p(I.gain)), bass: tenths(p(I.bass)), mid: tenths(p(I.mid)), treble: tenths(p(I.treble)),
              presence: tenths(p(I.presence)), master: tenths(p(I.master)), outputDB: -17)
    }
    override func renderFX(_ b: StereoBlock) {
        super.renderFX(b)
        cab.run(b.left, b.right, b.frames)
    }
}

// MARK: Speaker / cabinet models (shared by CABINET and the combo amps)
//
// A cabinet is a band-limited, resonant thing: the box's low resonance, the cone break-up
// peaks, the steep roll-off above about 5 kHz. Built from biquads per model.

final class SpeakerModel {
    enum Kind { case open112, open212, closed412, bass115, combo112, jazz212, bass810 }
    /// High-pass, box resonance, mid dip, cone peak, two low-passes: both channels, run a block at
    /// a time in the native core.
    private let chain = DAWBiquadChain(count: 6)
    func reset() { chain.reset() }
    func set(_ k: Kind, sampleRate fs: Double) {
        // (hp Hz, res Hz, res dB, mid Hz, mid dB, peak Hz, peak dB, lp Hz)
        let m: (Double, Double, Double, Double, Double, Double, Double, Double)
        switch k {
        case .open112:   m = (85, 120, 3, 700, -2, 2300, 3, 5600)
        case .open212:   m = (75, 105, 3.5, 900, -2.5, 2700, 3.5, 5200)
        case .closed412: m = (70, 105, 5, 420, -3.5, 2500, 5, 4800)
        case .bass115:   m = (45, 70, 4, 600, -2, 1800, 2, 3600)
        case .combo112:  m = (80, 115, 3, 650, -2, 2400, 3, 5400)
        case .jazz212:   m = (70, 100, 2.5, 800, -1.5, 3000, 2, 6500)
        case .bass810:   m = (40, 80, 3, 500, -2, 1500, 2, 4500)
        }
        chain[0].set(.highpass, frequency: m.0, q: 0.8, sampleRate: fs)
        chain[1].set(.peak, frequency: m.1, q: 1.4, gainDB: m.2, sampleRate: fs)
        chain[2].set(.peak, frequency: m.3, q: 0.9, gainDB: m.4, sampleRate: fs)
        chain[3].set(.peak, frequency: m.5, q: 1.3, gainDB: m.6, sampleRate: fs)
        chain[4].set(.lowpass, frequency: m.7, q: 0.9, sampleRate: fs)
        chain[5].set(.lowpass, frequency: m.7 * 1.25, q: 0.6, sampleRate: fs)
    }
    /// `n` samples of both channels in place.
    @inline(__always) func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) { chain.run(l, r, n) }
}

// MARK: CABINET — a universal guitar cabinet / speaker emulator
//
// CAB picks the box (1: 1×12 open back, 2: 2×12 open back, 3: 4×12 closed back, 4: 1×15 bass).
// MIC: DYN (presence peak, rolled-off lows), COND (flat and open), RIB (dark and smooth,
// strong proximity). POSITION moves the mic from the cone's centre (bright) to its edge (dark).
// DISTANCE 0.5–5 m: proximity bass up close, air loss and the first reflections further back.
// ROOM mixes in the room's early reflections. PHASE flips polarity. STEREO puts a second mic,
// a little off-axis and further back, on the right channel.

final class CabinetModule: FXModule {
    enum I { static let cab = 0, mic = 1, position = 2, distance = 3, lowCut = 4, highCut = 5, room = 6, level = 7, phase = 8, stereo = 9, bypass = 10 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.cabinet", displayName: "CABINET", subtitle: "Guitar cabinet and microphone",
        category: .amps, searchTags: ["cab", "cabinet", "speaker", "mic", "ir", "guitar", "4x12", "2x12", "1x12"],
        parameters: [.steps("cab.cab", label: "CAB", names: ["1×12 OPEN", "2×12 OPEN", "4×12 CLOSED", "1×15 BASS"], defaultIndex: 2),
                     .steps("cab.mic", label: "MIC", names: ["DYN", "COND", "RIB"], defaultIndex: 0),
                     .pct("cab.position", "POSITION", 30), .num("cab.distance", "DISTANCE", 0.5, 5, 1),
                     .hz("cab.lowcut", "LOW CUT", 20, 200, 20), .hz("cab.highcut", "HIGH CUT", 5000, 20000, 20000),
                     .pct("cab.room", "ROOM", 15), .db("cab.level", "LEVEL", -12, 12, 0),
                     .toggle("cab.phase", label: "PHASE"), .toggle("cab.stereo", label: "STEREO"), .bypass("cab.bypass")],
        dryWetIsCorrelated: true, make: { CabinetModule(descriptor: CabinetModule.descriptor) })

    // Two speaker slots per side: a CAB change loads the idle slot and crossfades to it.
    private let spkA = SpeakerModel(), spkB = SpeakerModel()
    /// Each slot's output for the current stretch of the block (both slots always play).
    private static let stretch = 256
    private let slots = UnsafeMutablePointer<Float>.allocate(capacity: 4 * CabinetModule.stretch)
    deinit { slots.deallocate() }
    private var slotB = false, cabFade = Glide(0)
    // All three mics run all the time; MIC crossfades between them.
    private var micDyn = DAWStereoBiquad(), micCond = DAWStereoBiquad(), micRib = DAWStereoBiquad(), mic2 = DAWStereoBiquad()
    private var wDyn = Glide(1), wCond = Glide(0), wRib = Glide(0)
    private var pos = DAWStereoBiquad(), prox = DAWStereoBiquad(), lc = DAWStereoBiquad(), hc = DAWStereoBiquad(), air = DAWStereoBiquad()
    private let roomL = DelayLine(), roomR = DelayLine(), offAxis = DelayLine()
    private var roomLP = DAWStereoBiquad()
    private var level = Glide(1), roomMix = Glide(0), polarity = Glide(1), stereoMix = Glide(0), tapScale = Glide(1)
    private var lastCab = -1
    // Early reflections: (ms, gain) for the floor, walls, ceiling; scaled by distance.
    private static let tapsL: [(Float, Float)] = [(3.1, 0.62), (7.3, 0.45), (11.9, 0.36), (17.2, 0.28), (23.5, 0.21), (31.0, 0.15)]
    private static let tapsR: [(Float, Float)] = [(3.7, 0.58), (8.4, 0.47), (13.3, 0.33), (19.0, 0.26), (25.1, 0.2), (33.4, 0.14)]
    private static let kinds: [SpeakerModel.Kind] = [.open112, .open212, .closed412, .bass115]

    override func prepareFX() {
        roomL.prepare(maxSeconds: 0.12, sampleRate: sampleRate); roomR.prepare(maxSeconds: 0.12, sampleRate: sampleRate)
        offAxis.prepare(maxSeconds: 0.02, sampleRate: sampleRate)
        let fs = sampleRate
        micDyn.set(.peak, frequency: 5500, q: 1.2, gainDB: 4, sampleRate: fs)          // dynamic: presence peak
        micCond.set(.highShelf, frequency: 9000, q: 0.7, gainDB: 2, sampleRate: fs)    // condenser: open top
        micRib.set(.highShelf, frequency: 4500, q: 0.6, gainDB: -6, sampleRate: fs)    // ribbon: dark, smooth
        mic2.set(.highShelf, frequency: 3000, q: 0.7, gainDB: -3, sampleRate: fs)      // off-axis second mic
        roomLP.set(.lowpass, frequency: 5000, q: 0.6, sampleRate: fs)
        lastCab = -1
    }
    override func reset() {
        super.reset(); spkA.reset(); spkB.reset()
        micDyn.reset(); micCond.reset(); micRib.reset(); mic2.reset(); pos.reset(); prox.reset(); lc.reset(); hc.reset(); air.reset()
        roomL.reset(); roomR.reset(); offAxis.reset(); roomLP.reset(); cabFade.snap()
    }
    override func update() {
        let fs = sampleRate
        let cab = min(step(I.cab), 3)
        if lastCab < 0 {
            spkA.set(Self.kinds[cab], sampleRate: fs); slotB = false; cabFade.target = 0; cabFade.snap()
        } else if cab != lastCab {
            // Load the idle slot fresh and fade over to it.
            let idle = slotB ? spkA : spkB
            idle.set(Self.kinds[cab], sampleRate: fs); idle.reset()
            slotB.toggle()
            cabFade.target = slotB ? 1 : 0
        }
        lastCab = cab
        let dist = Double(p(I.distance)), position = Double(p(I.position)) / 100
        let mic = step(I.mic)
        wDyn.target = mic == 0 ? 1 : 0; wCond.target = mic == 1 ? 1 : 0; wRib.target = mic == 2 ? 1 : 0
        // Cone centre → edge.
        pos.set(.highShelf, frequency: 2500, q: 0.7, gainDB: 2 - position * 10, sampleRate: fs)
        // Proximity: directional mics gain bass up close (little for the condenser).
        let proxMax: Double = mic == 1 ? 1.5 : (mic == 2 ? 9 : 6)
        prox.set(.lowShelf, frequency: 180, q: 0.7, gainDB: proxMax * max(0, 1 - (dist - 0.5) / 1.5), sampleRate: fs)
        // Air: a little HF loss with distance.
        air.set(.highShelf, frequency: 7000, q: 0.7, gainDB: -(dist - 0.5) * 1.2, sampleRate: fs)
        lc.set(.highpass, frequency: Double(p(I.lowCut)), q: 0.707, sampleRate: fs)
        hc.set(.lowpass, frequency: Double(p(I.highCut)), q: 0.707, sampleRate: fs)
        tapScale.target = Float(0.6 + dist * 0.35) * Float(fs / 1000)
        if lastCab >= 0 && tapScale.value == 1 { tapScale.snap() }
        // Further away, more of the room is heard.
        roomMix.target = p(I.room) / 100 * Float(0.5 + dist / 5 * 0.5)
        level.target = dbToLin(p(I.level))
        polarity.target = on(I.phase) ? -1 : 1
        stereoMix.target = on(I.stereo) ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        let offD = Float(sampleRate) * 0.0003 + 1
        let aL = slots, aR = slots + Self.stretch, bL = slots + 2 * Self.stretch, bR = slots + 3 * Self.stretch
        var done = 0
        while done < b.frames {
            let len = min(Self.stretch, b.frames - done)
            // Both speaker slots over the stretch in the native core, then the mic chain per sample.
            aL.update(from: b.left + done, count: len); aR.update(from: b.right + done, count: len)
            bL.update(from: b.left + done, count: len); bR.update(from: b.right + done, count: len)
            spkA.run(aL, aR, len); spkB.run(bL, bR, len)
            for j in 0..<len {
                let i = done + j
                let f = cabFade.next(0.002)
                var l = aL[j] * (1 - f) + bL[j] * f
                var r = aR[j] * (1 - f) + bR[j] * f
                l = prox.l.process(l); r = prox.r.process(r)
                let a = wDyn.next(0.002), c = wCond.next(0.002), d = wRib.next(0.002)
                l = micDyn.l.process(l) * a + micCond.l.process(l) * c + micRib.l.process(l) * d
                r = micDyn.r.process(r) * a + micCond.r.process(r) * c + micRib.r.process(r) * d
                l = pos.l.process(l); r = pos.r.process(r)
                // STEREO: the right side from a second mic, off-axis and ~0.3 ms further back.
                offAxis.push(r)
                let second = mic2.r.process(offAxis.read(offD))
                let sm = stereoMix.next(Glide.switchRate)
                r += (second - r) * sm
                l = air.l.process(l); r = air.r.process(r)
                roomL.push(l); roomR.push(r)
                let ts = tapScale.next(0.0005)
                var el: Float = 0, er: Float = 0
                for t in Self.tapsL { el += roomL.read(t.0 * ts) * t.1 }
                for t in Self.tapsR { er += roomR.read(t.0 * ts) * t.1 }
                el = roomLP.l.process(el); er = roomLP.r.process(er)
                let m = roomMix.next()
                l = l + (el - l * 0.3) * m; r = r + (er - r * 0.3) * m
                let g = level.next() * polarity.next(0.002) * 1.4
                b.left[i] = hc.l.process(lc.l.process(l)) * g
                b.right[i] = hc.r.process(lc.r.process(r)) * g
            }
            done += len
        }
    }
}

// MARK: JAZZ AMP 120 — 2×12 solid-state stereo chorus combo
//
// Clean transistor preamp and power (very late, hard-ish clipping only at the top of VOLUME),
// active three-band EQ, BRIGHT switch, the famous stereo chorus: one speaker dry and the other
// through a bucket-brigade delay, so the chorus happens in the air between them. CHORUS / VIB
// switches to vibrato (both sides, fully wet, pitch wobble). Spring reverb, 2×12 open back.

final class JazzAmpModule: FXModule {
    enum I { static let volume = 0, treble = 1, middle = 2, bass = 3, rate = 4, depth = 5, reverb = 6, bright = 7, mode = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.jazzamp", displayName: "JAZZ AMP 120", subtitle: "2×12 solid-state chorus combo",
        category: .amps, searchTags: ["amp", "guitar", "clean", "chorus", "jazz", "solid state", "stereo", "vibrato"],
        parameters: [.dial("jazz.volume", "VOLUME", 5), .dial("jazz.treble", "TREBLE", 5), .dial("jazz.middle", "MIDDLE", 5),
                     .dial("jazz.bass", "BASS", 5), .dial("jazz.rate", "CHORUS RATE", 3), .dial("jazz.depth", "CHORUS DEPTH", 5),
                     .dial("jazz.reverb", "REVERB", 2), .toggle("jazz.bright", label: "BRIGHT"),
                     .steps("jazz.mode", label: "CHORUS/VIB", names: ["CHORUS", "VIBRATO"], defaultIndex: 0), .bypass("jazz.bypass")],
        dryWetIsCorrelated: false, make: { JazzAmpModule(descriptor: JazzAmpModule.descriptor) })

    /// The active EQ in signal order (bass, mid, treble, BRIGHT), both channels, in the native core.
    private let eq = DAWBiquadChain(count: 4)
    private let bbdL = BBDLine(), bbdR = BBDLine()
    private var lfo = LFO()
    private var spring = SpringTank()
    private let cab = SpeakerModel()
    private var volume = Glide(1), depthMs = Glide(0), verb = Glide(0)
    private var vibMix = Glide(0), drive: Float = 1

    override func prepareFX() {
        bbdL.prepare(maxMs: 20, bandwidthHz: 9000, sampleRate: sampleRate); bbdR.prepare(maxMs: 20, bandwidthHz: 9000, sampleRate: sampleRate)
        lfo.shape = .triangle
        spring.prepare(sampleRate: sampleRate)
        cab.set(.jazz212, sampleRate: sampleRate)
    }
    override func reset() {
        super.reset(); eq.reset()
        bbdL.reset(); bbdR.reset(); lfo.reset(); spring.reset(); cab.reset()
    }
    override func update() {
        let fs = sampleRate
        eq[0].set(.lowShelf, frequency: 120, q: 0.6, gainDB: Double(tenths(p(I.bass)) * 30 - 15), sampleRate: fs)
        eq[1].set(.peak, frequency: 700, q: 0.7, gainDB: Double(tenths(p(I.middle)) * 24 - 12), sampleRate: fs)
        eq[2].set(.highShelf, frequency: 3200, q: 0.6, gainDB: Double(tenths(p(I.treble)) * 30 - 15), sampleRate: fs)
        eq[3].set(.highShelf, frequency: 2500, q: 0.7, gainDB: on(I.bright) ? 6 : 0, sampleRate: fs)
        lfo.set(rateHz: 0.1 * pow(80, Double(tenths(p(I.rate)))), sampleRate: fs)   // 0.1 … 8 Hz
        depthMs.target = tenths(p(I.depth)) * 3.2
        verb.target = tenths(p(I.reverb)) * 0.6
        let v = tenths(p(I.volume))
        volume.target = dbToLin(v * 30 - 18)
        drive = 1 + v * v * 1.5
        vibMix.target = step(I.mode) == 1 ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        let fs = Float(sampleRate)
        for i in 0..<b.frames {
            let g = volume.next()
            // Transistor preamp: clean until it hits the rails.
            b.left[i] = Shaper.tanhFast(b.left[i] * g * drive * 0.7) / 0.7; b.right[i] = Shaper.tanhFast(b.right[i] * g * drive * 0.7) / 0.7
        }
        eq.run(b.left, b.right, b.frames)
        for i in 0..<b.frames {
            var l = b.left[i], r = b.right[i]
            // Reverb sits before the chorus in the circuit.
            let (vl, vr) = spring.process(l + r, mix: verb.next())
            l += vl; r += vr
            let mod = lfo.next()
            let d = depthMs.next()
            let base: Float = 5.5
            // CHORUS: left speaker dry, right through the BBD (they mix in the room).
            // VIBRATO: both through it. The switch crossfades.
            let wl = bbdL.process(l, delay: (base + mod * d) * fs / 1000)
            let wr = bbdR.process(r, delay: (base + mod * d) * fs / 1000)
            let vm = vibMix.next(0.002)
            l += (wl - l) * vm
            b.left[i] = l; b.right[i] = wr
        }
        cab.run(b.left, b.right, b.frames)
        for i in 0..<b.frames { b.left[i] *= 0.8; b.right[i] *= 0.8 }
    }
}

/// A small three-spring amp tank: dispersion (a chain of first-order allpasses, outside the
/// loop) into two damped feedback delays of different lengths, for the boing and the drip.
struct SpringTank {
    var disp: (Allpass1, Allpass1, Allpass1, Allpass1, Allpass1, Allpass1) = (Allpass1(), Allpass1(), Allpass1(), Allpass1(), Allpass1(), Allpass1())
    let a = DelayLine(), b = DelayLine()
    var lpA = DAWOnePole(), lpB = DAWOnePole(), inHP = DAWBiquad(), outHP = DAWBiquad()
    var lenA: Float = 1, lenB: Float = 1
    var fbA: Float = 0, fbB: Float = 0
    mutating func prepare(sampleRate fs: Double) {
        a.prepare(maxSeconds: 0.08, sampleRate: fs); b.prepare(maxSeconds: 0.08, sampleRate: fs)
        disp.0.set(frequency: 900, sampleRate: fs); disp.1.set(frequency: 1100, sampleRate: fs); disp.2.set(frequency: 1400, sampleRate: fs)
        disp.3.set(frequency: 1700, sampleRate: fs); disp.4.set(frequency: 2100, sampleRate: fs); disp.5.set(frequency: 2600, sampleRate: fs)
        lpA.setLowpass(frequency: 3800, sampleRate: fs); lpB.setLowpass(frequency: 3200, sampleRate: fs)
        inHP.set(.highpass, frequency: 280, q: 0.7, sampleRate: fs); outHP.set(.highpass, frequency: 200, q: 0.7, sampleRate: fs)
        lenA = Float(0.0337 * fs); lenB = Float(0.0413 * fs)
        fbA = 0.72; fbB = 0.68
    }
    mutating func reset() {
        a.reset(); b.reset(); lpA.reset(); lpB.reset(); inHP.reset(); outHP.reset()
        disp.0.reset(); disp.1.reset(); disp.2.reset(); disp.3.reset(); disp.4.reset(); disp.5.reset()
    }
    @inline(__always) mutating func process(_ x: Float, mix: Float) -> (Float, Float) {
        var v = inHP.process(x * 0.5)
        v = disp.0.process(v); v = disp.1.process(v); v = disp.2.process(v)
        v = disp.3.process(v); v = disp.4.process(v); v = disp.5.process(v)
        let oa = a.read(lenA), ob = b.read(lenB)
        a.push(Shaper.tanhFast(v + lpA.process(oa) * fbA))
        b.push(Shaper.tanhFast(v + lpB.process(ob) * fbB))
        let wetA = outHP.process(oa - ob * 0.3)
        return (wetA * mix, (ob - oa * 0.3) * mix)
    }
}

// MARK: SVT CLASSIC — 300 W all-tube bass head and its 8×10 cabinet
//
// Two-stage tube preamp, the head's bass / treble shelves and the five-position MID with its
// level, ULTRA LO (+2 dB at 40 Hz with the 500 Hz scoop) and ULTRA HI (+9 dB at 8 kHz),
// a 6550-style push-pull power section with a big transformer, into an 8×10.

final class SVTClassicModule: FXModule {
    enum I { static let gain = 0, bass = 1, midFreq = 2, midLevel = 3, treble = 4, master = 5, ultraLo = 6, ultraHi = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    override var latencySamples: Int { Oversampler2x.latency }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.svt", displayName: "SVT CLASSIC", subtitle: "All-tube bass head and 8×10",
        category: .amps, searchTags: ["bass", "amp", "tube", "8x10"],
        parameters: [.dial("svt.gain", "GAIN", 4), .dial("svt.bass", "BASS", 5),
                     .steps("svt.midfreq", label: "MID FREQ", names: ["220", "450", "800", "1.6k", "3k"], defaultIndex: 1),
                     .db("svt.midlevel", "MID LEVEL", -10, 10, 0), .dial("svt.treble", "TREBLE", 5), .dial("svt.master", "MASTER", 5),
                     .toggle("svt.ultralo", label: "ULTRA LO"), .toggle("svt.ultrahi", label: "ULTRA HI"), .bypass("svt.bypass")],
        dryWetIsCorrelated: false, make: { SVTClassicModule(descriptor: SVTClassicModule.descriptor) })

    /// The amp at 2x, both channels of the stereo pair side by side: the native engine
    /// (Native/Amps.cpp). GAIN and MASTER play through `gainNow` / `driveNow` (per 2x sample, as
    /// in TubeAmpCore; negative: at once).
    private var core = DAWBassAmp(inHP: DAWBiquadLanes(), s1: TriodeStage(), s2: TriodeStage(),
                                  eq: (DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes()),
                                  xLP: DAWBiquadLanes(), sag: .zero, gainPot: 0.5, drive: 1, glide: TubeAmpCore.potGlide, gainNow: -1, driveNow: -1)
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private let cab = SpeakerModel()
    private var out = Glide(0.5)
    override func prepareFX() { cab.set(.bass810, sampleRate: sampleRate) }
    override func reset() {
        super.reset(); osL.reset(); osR.reset(); cab.reset()
        core.inHP.reset(); core.s1.reset(); core.s2.reset(); core.xLP.reset()
        core.eq.0.reset(); core.eq.1.reset(); core.eq.2.reset(); core.eq.3.reset(); core.eq.4.reset(); core.eq.5.reset()
        core.sag = .zero; core.gainNow = -1; core.driveNow = -1
    }
    override func update() {
        let fs = sampleRate * 2
        let mids: [Double] = [220, 450, 800, 1600, 3000]
        core.inHP.set(.highpass, frequency: 20, q: 0.7, sampleRate: fs)
        core.s1.set(gain: 10, couplingHz: 15, millerHz: 12000, sampleRate: fs)
        core.s2.set(gain: 6, couplingHz: 20, millerHz: 9000, sampleRate: fs)
        // The head's EQ in signal order: bass, mid, treble, then the two switches.
        core.eq.0.set(.lowShelf, frequency: 40, q: 0.6, gainDB: Double(tenths(p(I.bass)) * 30 - 15), sampleRate: fs)
        core.eq.1.set(.peak, frequency: mids[min(step(I.midFreq), 4)], q: 0.8, gainDB: Double(p(I.midLevel)), sampleRate: fs)
        core.eq.2.set(.highShelf, frequency: 5000, q: 0.6, gainDB: Double(tenths(p(I.treble)) * 30 - 15), sampleRate: fs)
        // ULTRA LO: +2 dB at 40 Hz and −10 dB at 500 Hz; ULTRA HI: +9 dB at 8 kHz (the switch's
        // published curves, measured at those frequencies).
        core.eq.3.set(.peak, frequency: 40, q: 0.7, gainDB: on(I.ultraLo) ? 2 : 0, sampleRate: fs)
        core.eq.4.set(.peak, frequency: 500, q: 0.9, gainDB: on(I.ultraLo) ? -10 : 0, sampleRate: fs)
        core.eq.5.set(.highShelf, frequency: 3500, q: 0.7, gainDB: on(I.ultraHi) ? 9 : 0, sampleRate: fs)
        core.xLP.set(.lowpass, frequency: 9000, q: 0.6, sampleRate: fs)
        let g = tenths(p(I.gain))
        core.gainPot = Float(DialLaw.svtGainPot(Double(g)))
        core.drive = Float(DialLaw.svtDrive(Double(tenths(p(I.master)))))
        // Output trim: the full low end (the tube stages pass the bass their coupling caps allow)
        // sits about 4.5 dB hotter than the thinned one these levels were set against.
        out.target = 0.108
    }
    override func renderFX(_ b: StereoBlock) {
        Oversampler2x.oversampled(osL, b.left, osR, b.right, b.frames) { wl, wr, n in daw_bass_amp_run(&core, wl, wr, n) }
        cab.run(b.left, b.right, b.frames)
        var pk: Float = 0, o = out
        for i in 0..<b.frames {
            let g = o.next()
            b.left[i] *= g; b.right[i] *= g
            pk = max(pk, abs(b.left[i]), abs(b.right[i]))
        }
        out = o
        readoutValue = pk
    }
}

// MARK: PRE AMP — a universal instrument / mic / line preamp
//
// Input transformer and one tube stage. INPUT GAIN sets the level into the tube (−10 … +30 dB),
// DRIVE how hard the stage itself is pushed (the output is levelled so DRIVE changes colour,
// not volume). MIC: transformer input (low-end weight and saturation), LINE: flatter, INST: the
// high-impedance input (bright, a little hotter). IMPEDANCE loads the source like a real input:
// 150 Ω dark and soft-topped, 5 kΩ open and airy. HIGH PASS 20 (off) … 250 Hz, 12 dB/octave.
// PAD −20 dB, PHASE flips polarity.

final class PreAmpModule: FXModule {
    enum I { static let inputGain = 0, output = 1, highPass = 2, impedance = 3, drive = 4, source = 5, pad = 6, phase = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    override var latencySamples: Int { Oversampler2x.latency }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.preamp", displayName: "PRE AMP", subtitle: "Tube mic / line / instrument preamp",
        category: .amps, searchTags: ["preamp", "mic", "line", "di", "instrument", "tube", "transformer", "impedance"],
        parameters: [.db("pre.gain", "INPUT GAIN", -10, 30, 0), .db("pre.output", "OUTPUT", -30, 10, 0),
                     .steps("pre.hpf", label: "HIGH PASS", names: ["20", "40", "80", "160", "250"], defaultIndex: 0),
                     .steps("pre.impedance", label: "IMPEDANCE", names: ["150", "600", "1.2k", "2.4k", "5k"], defaultIndex: 2),
                     .dial("pre.drive", "DRIVE", 3), .steps("pre.source", label: "SOURCE", names: ["MIC", "LINE", "INST"], defaultIndex: 1),
                     .toggle("pre.pad", label: "PAD"), .toggle("pre.phase", label: "PHASE"), .bypass("pre.bypass")],
        dryWetIsCorrelated: true, make: { PreAmpModule(descriptor: PreAmpModule.descriptor) })

    /// The preamp at 2x, both channels of the stereo pair side by side: the native engine
    /// (Native/Amps.cpp). DRIVE plays through `driveNow`: it follows the knob per 2x sample
    /// (about 0.5 ms). Negative: at once.
    private var core = DAWPreAmp(hp1: DAWBiquadLanes(), hp2: DAWBiquadLanes(), imp: DAWBiquadLanes(), impLow: DAWBiquadLanes(),
                                 src: DAWBiquadLanes(), xfmrLow: DAWBiquadLanes(), stage: TriodeStage(), xfmrAmount: 0,
                                 idleSlope: PreAmpModule.idleSlope, drive: 1, glide: TubeAmpCore.potGlide, driveNow: -1, hpOn: false)
    /// The stage idles nearer grid conduction than the amp stages, so it stays second-harmonic
    /// however hard DRIVE pushes it; its gain there is the curve's slope.
    static let operatingPoint: Float = 0.6
    static let idleSlope: Float = { let t = Shaper.tanhFast(operatingPoint); return 1 - t * t }()
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private var inG = Glide(1), outG = Glide(1)
    override func reset() {
        super.reset(); osL.reset(); osR.reset()
        core.hp1.reset(); core.hp2.reset(); core.imp.reset(); core.impLow.reset(); core.src.reset(); core.xfmrLow.reset()
        core.stage.reset(); core.driveNow = -1
    }
    override func update() {
        let fs = sampleRate * 2
        let hpHz: [Double] = [20, 40, 80, 160, 250]
        // (HF loss corner, LF shelf dB) per impedance
        // 150 Ω is dark; from 1.2 kΩ up the line stays flat within 1 dB to 16 kHz, as a tube
        // preamp's does.
        let imps: [(Double, Double)] = [(9000, -1.5), (16000, -0.5), (26000, 0), (32000, 0.5), (40000, 1)]
        let src = step(I.source), ip = imps[min(step(I.impedance), 4)]
        core.hpOn = step(I.highPass) > 0
        core.hp1.set(.highpass, frequency: hpHz[min(step(I.highPass), 4)], q: 0.707, sampleRate: fs)
        core.hp2.set(.highpass, frequency: 15, q: 0.5, sampleRate: fs)
        core.imp.set(.lowpass, frequency: ip.0, q: 0.707, sampleRate: fs)
        core.impLow.set(.lowShelf, frequency: 120, q: 0.7, gainDB: ip.1, sampleRate: fs)
        switch src {
        case 0: core.src.set(.lowShelf, frequency: 90, q: 0.7, gainDB: 1.5, sampleRate: fs); core.xfmrAmount = 1
        case 1: core.src.set(.peak, frequency: 1000, q: 0.5, gainDB: 0, sampleRate: fs); core.xfmrAmount = 0.4
        default: core.src.set(.highShelf, frequency: 3500, q: 0.7, gainDB: 2.5, sampleRate: fs); core.xfmrAmount = 0.2
        }
        core.xfmrLow.set(.lowpass, frequency: 200, q: 0.7, sampleRate: fs)
        core.stage.set(gain: 1, couplingHz: 8, millerHz: 40000, sampleRate: fs, operatingPoint: Self.operatingPoint)
        // DRIVE on a log scale, 0.05 … 4.3 into the stage: around 3 a line preamp's few tenths of a
        // percent at the operating level, 10 well into the tube's curve.
        core.drive = 0.054 * powf(80, tenths(p(I.drive)))
        let srcGain: Float = src == 2 ? 4 : 0
        inG.target = dbToLin(p(I.inputGain) + srcGain - (on(I.pad) ? 20 : 0)) * (on(I.phase) ? -1 : 1)
        outG.target = dbToLin(p(I.output))
    }
    override func renderFX(_ b: StereoBlock) {
        var pk: Float = 0, gIn = inG
        for i in 0..<b.frames {
            let gi = gIn.next()
            b.left[i] *= gi; b.right[i] *= gi
            pk = max(pk, abs(b.left[i]), abs(b.right[i]))
        }
        inG = gIn
        Oversampler2x.oversampled(osL, b.left, osR, b.right, b.frames) { wl, wr, n in daw_pre_amp_run(&core, wl, wr, n) }
        var gOut = outG
        for i in 0..<b.frames { let go = gOut.next(); b.left[i] *= go; b.right[i] *= go }
        outG = gOut
        readoutValue = pk   // the INPUT VU reads what reaches the tube
    }
}

// MARK: TONE CONTROL — a clean three-band amp-style tone sculptor
//
// Baxandall-style shelves for BASS and TREBLE, a broad MID bell, ±12 dB, no colour of its own.
// OUTPUT 0…10 with 5 at unity. TONE IN switches the EQ in (crossfaded).

final class ToneControlModule: FXModule {
    enum I { static let bass = 0, mid = 1, treble = 2, output = 3, toneIn = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tonecontrol", displayName: "TONE CONTROL", subtitle: "Clean three-band tone sculptor",
        category: .amps, searchTags: ["tone", "eq", "bass", "treble", "mid", "baxandall"],
        parameters: [.db("tone.bass", "BASS", -12, 12, 0), .db("tone.mid", "MID", -12, 12, 0), .db("tone.treble", "TREBLE", -12, 12, 0),
                     .db("tone.output", "OUTPUT", -18, 12, 0), .toggle("tone.in", label: "TONE IN", defaultOn: true)],
        dryWetIsCorrelated: true, make: { ToneControlModule(descriptor: ToneControlModule.descriptor) })
    /// BASS, MID, TREBLE in signal order, both channels, in the native core.
    private let eq = DAWBiquadChain(count: 3)
    private var out = Glide(1), eqMix = Glide(1)
    /// The EQ'd signal for the current stretch of the block (TONE IN crossfades to it).
    private static let stretch = 256
    private let wet = UnsafeMutablePointer<Float>.allocate(capacity: 2 * ToneControlModule.stretch)
    deinit { wet.deallocate() }
    override func reset() { super.reset(); eq.reset() }
    override func update() {
        eq[0].set(.lowShelf, frequency: 120, q: 0.5, gainDB: Double(p(I.bass)), sampleRate: sampleRate)
        eq[1].set(.peak, frequency: 900, q: 0.6, gainDB: Double(p(I.mid)), sampleRate: sampleRate)
        eq[2].set(.highShelf, frequency: 4500, q: 0.5, gainDB: Double(p(I.treble)), sampleRate: sampleRate)
        out.target = dbToLin(p(I.output))
        eqMix.target = on(I.toneIn) ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        let wl = wet, wr = wet + Self.stretch
        var done = 0
        while done < b.frames {
            let len = min(Self.stretch, b.frames - done)
            wl.update(from: b.left + done, count: len); wr.update(from: b.right + done, count: len)
            eq.run(wl, wr, len)
            for j in 0..<len {
                let i = done + j
                let g = out.next(), m = eqMix.next(Glide.switchRate)
                let l = b.left[i], r = b.right[i]
                b.left[i] = (l + (wl[j] - l) * m) * g
                b.right[i] = (r + (wr[j] - r) * m) * g
            }
            done += len
        }
    }
}
