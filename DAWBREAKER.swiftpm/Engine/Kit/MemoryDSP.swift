// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MEMORY: tape and old-media degradation (stock Audio FX)
//
// Eight modules, each with its own ON key and controls, always in this order (a tape's own
// order: what is recorded, then how it is played, then what the room and the receiver add):
//   TAPE      cassette-style saturation: DRIVE into SUPER SAMPLER's TAPE curve (the shared
//             `SuperSampler.shape`, level matched for small signals), then TONE's high loss.
//   WOW       a slow pitch sway (DEPTH up to ±6 ms of travel, RATE 0.1–4 Hz, a little uneven).
//   FLUTTER   a fast shimmer of pitch (DEPTH up to ±0.15 ms, RATE 4–24 Hz).
//   DRIFT     pitch instability: the speed wanders at random (up to ±5 ms, a new aim every
//             0.8 s: up to about ±25 cents).
//   STEREO    stereo degradation: the sides fold toward mono, each side's head drifts in time on
//             its own (up to ±0.4 ms) and the balance wanders (±1.5 dB).
//   DROPOUTS  the level falls away for 30–250 ms now and then (RATE up to 2 a second, DEPTH how
//             far), dull while it is gone, as worn tape does.
//   DUST      CRACKLE (random clicks) and HISS (a high-passed noise floor) on top.
//   RADIO     the band of a small receiver: SUPER SAMPLER's filter cascade as a band-pass around
//             TUNE (BAND narrows it), driven slightly.
// WOW, FLUTTER, DRIFT and STEREO move one delay per side read at a fixed centre of 12 ms; that
// centre is MEMORY's latency at every setting (the app compensates it) and the dry path for MIX
// is delayed by the same, so MIX never comb-filters. A module switched on or off fades over
// 10 ms. With every module off the output is the input, 12 ms later. Nothing allocates in
// `process`; the delay lines are made in `prepare`.

enum Memory {
    static let typeID = "danger.memory"
    /// The centre the moving read points swing around (seconds): MEMORY's latency.
    static let centreSeconds = 0.012
    static let wowSeconds = 0.006, flutterSeconds = 0.000_15, driftSeconds = 0.005, azimuthSeconds = 0.000_4

    static let params: [KitParam] = [
        .toggle("mem.tapeOn", "TAPE", on: true),
        .knob("mem.drive", "DRIVE", 0, 24, 6, .decibels),
        .knob("mem.tone", "TONE", 0, 100, 35, .percent),
        .toggle("mem.wowOn", "WOW", on: true),
        .knob("mem.wow", "WOW DEPTH", 0, 100, 30, .percent),
        .knob("mem.wowRate", "WOW RATE", 0.1, 4, 0.6, .hertz, log: true),
        .toggle("mem.flutterOn", "FLUTTER", on: true),
        .knob("mem.flutter", "FLUTTER DEPTH", 0, 100, 25, .percent),
        .knob("mem.flutterRate", "FLUTTER RATE", 4, 24, 11, .hertz, log: true),
        .toggle("mem.driftOn", "DRIFT"),
        .knob("mem.drift", "DRIFT DEPTH", 0, 100, 30, .percent),
        .toggle("mem.stereoOn", "STEREO"),
        .knob("mem.stereo", "STEREO WEAR", 0, 100, 40, .percent),
        .toggle("mem.dropOn", "DROPOUTS"),
        .knob("mem.dropRate", "DROP RATE", 0, 100, 30, .percent),
        .knob("mem.dropDepth", "DROP DEPTH", 0, 100, 60, .percent),
        .toggle("mem.dustOn", "DUST"),
        .knob("mem.crackle", "CRACKLE", 0, 100, 30, .percent),
        .knob("mem.hiss", "HISS", 0, 100, 20, .percent),
        .toggle("mem.radioOn", "RADIO"),
        .knob("mem.tune", "TUNE", 300, 3000, 1200, .hertz, log: true),
        .knob("mem.band", "BAND", 0, 100, 50, .percent),
        .knob("mem.mix", "MIX", 0, 100, 100, .percent),
        .knob("mem.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let tapeOn = ix["mem.tapeOn"], drive = ix["mem.drive"], tone = ix["mem.tone"]
    static let wowOn = ix["mem.wowOn"], wow = ix["mem.wow"], wowRate = ix["mem.wowRate"]
    static let flutterOn = ix["mem.flutterOn"], flutter = ix["mem.flutter"], flutterRate = ix["mem.flutterRate"]
    static let driftOn = ix["mem.driftOn"], drift = ix["mem.drift"]
    static let stereoOn = ix["mem.stereoOn"], stereo = ix["mem.stereo"]
    static let dropOn = ix["mem.dropOn"], dropRate = ix["mem.dropRate"], dropDepth = ix["mem.dropDepth"]
    static let dustOn = ix["mem.dustOn"], crackle = ix["mem.crackle"], hiss = ix["mem.hiss"]
    static let radioOn = ix["mem.radioOn"], tune = ix["mem.tune"], band = ix["mem.band"]
    static let mix = ix["mem.mix"], output = ix["mem.output"]

    static func latency(sampleRate: Double) -> Int { Int((centreSeconds * sampleRate).rounded()) }
    /// TONE → the high-loss corner: 18 kHz at 0 % down to 2.5 kHz at 100 %.
    static func toneHz(_ tone: Double) -> Double { 18_000 * pow(2500.0 / 18_000, min(max(tone, 0), 100) / 100) }
    /// DROP RATE → dropouts per second (0 … 2).
    static func dropsPerSecond(_ rate: Double) -> Double { 2 * pow(min(max(rate, 0), 100) / 100, 2) }
    /// HISS → the noise floor's level (dBFS RMS): −78 at 1 %, −30 at 100 %.
    static func hissDB(_ hiss: Double) -> Double { -78 + 48 * min(max(hiss, 0), 100) / 100 }
    /// BAND → the radio band's resonance (0 % wide, 100 % narrow).
    static func radioResonance(_ band: Double) -> Double { 0.1 + 0.5 * min(max(band, 0), 100) / 100 }

    /// What the face reads: the modules sounding (bits in module order), the pitch's sway now
    /// (cents), the dropout's level now (0…1).
    enum Meter { static let modules = 0, cents = 1, drop = 2, wow = 3, flutter = 4 }
}

/// A value that wanders: a new random target every `period`, reached along a smooth S curve
/// (3t² − 2t³: no corners, and no trig per sample).
struct WanderingValue {
    private var from: Float = 0, to: Float = 0, t: Float = 1
    var value: Float = 0
    @inline(__always) mutating func next(step: Float, _ random: inout AudioRandom) -> Float {
        t += step
        if t >= 1 { t -= 1; from = to; to = random.bipolar() }
        let s = t * t * (3 - 2 * t)
        value = from + (to - from) * s
        return value
    }
    mutating func reset() { from = 0; to = 0; t = 1; value = 0 }
}

final class MemoryDSP: KitEffectDSP {
    var latencySamples: Int { Memory.latency(sampleRate: sampleRate) }

    private var sampleRate = 48_000.0
    private let lineL = DelayLine(), lineR = DelayLine()
    /// MIX's dry path: the input, delayed by the centre.
    private let dryL = DelayLine(), dryR = DelayLine()
    private var lastMove: Float = 0
    private var centre: Float = 576
    // On/off fades per module (module order) and their coefficient.
    private var fades = (Glide1(), Glide1(), Glide1(), Glide1(), Glide1(), Glide1(), Glide1(), Glide1())
    private var fadeCoef: Float = 0.002
    // TAPE.
    private var toneL = DAWOnePole(), toneR = DAWOnePole(), madeTone = -1.0
    // WOW, FLUTTER, DRIFT, STEREO.
    private var wowPhase = 0.0, flutterPhase = 0.0
    // Slice-rate mailbox controls drive the delay taps and the wet output;
    // interpolate the actual sample-domain values to avoid zipper sidebands.
    private var wowRamp = GainRamp(), flutterRamp = GainRamp(), driftRamp = GainRamp()
    private var wetRamp = GainRamp(), outputRamp = GainRamp()
    private var wowWander = WanderingValue(), driftWander = WanderingValue()
    private var azimuthL = WanderingValue(), azimuthR = WanderingValue(), balance = WanderingValue()
    // DROPOUTS.
    private var dropLevel: Float = 1, dropTarget: Float = 1, dropLeft = 0
    private var dullL = DAWOnePole(), dullR = DAWOnePole()
    // DUST.
    private var clickL: Float = 0, clickR: Float = 0, clickDecay: Float = 0.9
    private var hissL = DAWOnePole(), hissR = DAWOnePole()
    // RADIO.
    private var radioL = SVFCascade(), radioR = SVFCascade(), madeRadio = (-1.0, -1.0), radioGain: Float = 1
    private var random = AudioRandom()
    // Face.
    private var sounding = 0
    private var centsNow: Float = 0
    private var wowNow: Float = 0, flutterNow: Float = 0

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        let span = Memory.centreSeconds * 2 + 0.002
        lineL.prepare(maxSeconds: span, sampleRate: sampleRate)
        lineR.prepare(maxSeconds: span, sampleRate: sampleRate)
        dryL.prepare(maxSeconds: span, sampleRate: sampleRate)
        dryR.prepare(maxSeconds: span, sampleRate: sampleRate)
        centre = Float(Memory.latency(sampleRate: sampleRate))
        fadeCoef = Float(1 - exp(-1 / (0.010 / 4.6 * sampleRate)))
        dullL.setLowpass(frequency: 1800, sampleRate: sampleRate); dullR.setLowpass(frequency: 1800, sampleRate: sampleRate)
        hissL.setLowpass(frequency: 2500, sampleRate: sampleRate); hissR.setLowpass(frequency: 2500, sampleRate: sampleRate)
        clickDecay = Float(exp(-1 / (0.0004 * sampleRate)))
        madeTone = -1; madeRadio = (-1, -1)
        reset()
    }

    func reset() {
        lineL.reset(); lineR.reset(); dryL.reset(); dryR.reset()
        lastMove = 0
        toneL.reset(); toneR.reset(); dullL.reset(); dullR.reset(); hissL.reset(); hissR.reset()
        radioL.reset(); radioR.reset()
        wowPhase = 0; flutterPhase = 0; wowNow = 0; flutterNow = 0
        wowRamp = GainRamp(); flutterRamp = GainRamp(); driftRamp = GainRamp()
        wetRamp = GainRamp(); outputRamp = GainRamp()
        wowWander.reset(); driftWander.reset(); azimuthL.reset(); azimuthR.reset(); balance.reset()
        dropLevel = 1; dropTarget = 1; dropLeft = 0
        clickL = 0; clickR = 0
        withFades { f in for k in 0..<8 { f[k].snap() } }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Memory.Meter.modules] = Float(sounding)
        out[Memory.Meter.cents] = centsNow
        out[Memory.Meter.drop] = dropLevel
        out[Memory.Meter.wow] = wowNow
        out[Memory.Meter.flutter] = flutterNow
    }

    @inline(__always) private func withFades<R>(_ body: (UnsafeMutablePointer<Glide1>) -> R) -> R {
        withUnsafeMutableBytes(of: &fades) { body($0.baseAddress!.assumingMemoryBound(to: Glide1.self)) }
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let rate = sampleRate
        let frames = block.frames
        // Settings for the block.
        let onBits = (v.on(Memory.tapeOn) ? 1 : 0) | (v.on(Memory.wowOn) ? 2 : 0) | (v.on(Memory.flutterOn) ? 4 : 0)
            | (v.on(Memory.driftOn) ? 8 : 0) | (v.on(Memory.stereoOn) ? 16 : 0) | (v.on(Memory.dropOn) ? 32 : 0)
            | (v.on(Memory.dustOn) ? 64 : 0) | (v.on(Memory.radioOn) ? 128 : 0)
        let coef = fadeCoef
        withFades { f in for k in 0..<8 { f[k].target = onBits & (1 << k) != 0 ? 1 : 0; f[k].coef = coef } }

        let driveDB = v[Memory.drive]
        let driveGain = Float(pow(10, driveDB / 20))
        // The TAPE curve's slope at zero is 1, so small signals come out at DRIVE's gain: take it back.
        let makeUp = 1 / driveGain
        if v[Memory.tone] != madeTone {
            madeTone = v[Memory.tone]
            let hz = Memory.toneHz(madeTone)
            toneL.setLowpass(frequency: hz, sampleRate: rate); toneR.setLowpass(frequency: hz, sampleRate: rate)
        }
        wowRamp.set(Float(v[Memory.wow] / 100 * Memory.wowSeconds * rate)); wowRamp.begin(frames: frames)
        let wowStep = v[Memory.wowRate] / rate
        flutterRamp.set(Float(v[Memory.flutter] / 100 * Memory.flutterSeconds * rate)); flutterRamp.begin(frames: frames)
        let flutterStep = v[Memory.flutterRate] / rate
        driftRamp.set(Float(v[Memory.drift] / 100 * Memory.driftSeconds * rate)); driftRamp.begin(frames: frames)
        let wear = Float(v[Memory.stereo] / 100)
        let azimuthDepth = wear * Float(Memory.azimuthSeconds * rate)
        let dropChance = Memory.dropsPerSecond(v[Memory.dropRate]) / rate
        let dropFloor = Float(1 - v[Memory.dropDepth] / 100)
        let crackle = Float(v[Memory.crackle] / 100)
        let clickChance = crackle * crackle * 40 / Float(rate)          // up to 40 clicks a second
        let hissAmp = v[Memory.hiss] <= 0 ? Float(0) : Float(pow(10, Memory.hissDB(v[Memory.hiss]) / 20)) * 1.9
        let radio = (v[Memory.tune], v[Memory.band])
        if radio != madeRadio {
            madeRadio = radio
            let q = Memory.radioResonance(radio.1)
            radioL.configure(mode: 2, sections: 4, cutoff: radio.0, resonance: q, sampleRate: rate, limit: rate * 0.45)
            radioR.configure(mode: 2, sections: 4, cutoff: radio.0, resonance: q, sampleRate: rate, limit: rate * 0.45)
            // The band's own lift at TUNE is taken back, so switching RADIO keeps the level.
            let lift = SuperSampler.filterResponseDB(mode: 2, cutoff: radio.0, resonance: q, slope: 3, at: radio.0, sampleRate: rate)
            radioGain = Float(pow(10, -lift / 20))
        }
        wetRamp.set(MixLaw.wet(Float(v[Memory.mix] / 100))); wetRamp.begin(frames: frames)
        outputRamp.set(Float(pow(10, v[Memory.output] / 20))); outputRamp.begin(frames: frames)
        let dropFade = Float(1 - exp(-1 / (0.005 * rate)))
        let wanderSlow = Float(1.5 / rate), wanderDrift = Float(1.25 / rate), wanderAz = Float(0.8 / rate), wanderWow = Float(0.25 / rate)
        let lineCentre = centre
        var sway: Float = 0

        for i in 0..<frames {
            let inL = block.left[i], inR = block.right[i]
            let g = withFades { f -> (Float, Float, Float, Float, Float, Float, Float, Float) in
                (f[0].next(), f[1].next(), f[2].next(), f[3].next(), f[4].next(), f[5].next(), f[6].next(), f[7].next())
            }
            var l = inL, r = inR
            // TAPE.
            if g.0 > 0 {
                let sl = toneL.process(SuperSampler.shape(l * driveGain, mode: 3) * makeUp)
                let sr = toneR.process(SuperSampler.shape(r * driveGain, mode: 3) * makeUp)
                l += (sl - l) * g.0; r += (sr - r) * g.0
            }
            // WOW, FLUTTER, DRIFT, STEREO: where each side's head reads.
            // (each only while its module is heard; the phases run on so a module comes back in step).
            wowPhase += wowStep; if wowPhase >= 1 { wowPhase -= 1 }
            flutterPhase += flutterStep; if flutterPhase >= 1 { flutterPhase -= 1 }
            var move: Float = 0
            let wowDepth = wowRamp.next(), flutterDepth = flutterRamp.next(), driftDepth = driftRamp.next()
            var wowMove: Float = 0, flutterMove: Float = 0
            if g.1 > 0 {
                let uneven = wowWander.next(step: wanderWow, &random)
                wowMove = g.1 * wowDepth * (sinf(Float(2 * Double.pi * wowPhase)) * (0.8 + 0.2 * uneven))
                move += wowMove
            }
            if g.2 > 0 { flutterMove = g.2 * flutterDepth * sinf(Float(2 * Double.pi * flutterPhase)); move += flutterMove }
            if i == block.frames - 1 {
                wowNow = wowMove / Float(Memory.wowSeconds * rate)
                flutterNow = flutterMove / Float(Memory.flutterSeconds * rate)
            }
            if g.3 > 0 { move += g.3 * driftDepth * driftWander.next(step: wanderDrift, &random) }
            var azL: Float = 0, azR: Float = 0
            if g.4 > 0 {
                azL = g.4 * azimuthDepth * azimuthL.next(step: wanderAz, &random)
                azR = g.4 * azimuthDepth * azimuthR.next(step: wanderAz, &random)
            }
            // Read after the push: `read(d)` is d − 1 samples back, so centre + 1 is the centre.
            lineL.push(l); lineR.push(r)
            l = lineL.read(lineCentre + 1 + move + azL)
            r = lineR.read(lineCentre + 1 + move + azR)
            sway = move - lastMove
            lastMove = move
            // STEREO: fold toward mono, the balance wanders.
            if g.4 > 0 {
                let m = 0.5 * (l + r), s = 0.5 * (l - r) * (1 - 0.75 * wear * g.4)
                let tilt = 1 + 0.19 * wear * g.4 * balance.next(step: wanderSlow, &random)   // ±1.5 dB at full wear
                l = (m + s) * tilt; r = (m - s) / tilt
            }
            // DROPOUTS.
            if g.5 > 0 {
                if dropLeft > 0 {
                    dropLeft -= 1
                    if dropLeft == 0 { dropTarget = 1 }
                } else if Double(random.unit()) < dropChance {
                    dropLeft = Int((0.03 + 0.22 * Double(random.unit())) * rate)
                    dropTarget = dropFloor
                }
            } else { dropTarget = 1; dropLeft = 0 }
            dropLevel += (dropTarget - dropLevel) * dropFade
            if dropLevel < 0.9999 {
                let dull = 1 - dropLevel
                let dl = dullL.process(l), dr = dullR.process(r)
                l = (l + (dl - l) * dull) * dropLevel
                r = (r + (dr - r) * dull) * dropLevel
            } else { _ = dullL.process(l); _ = dullR.process(r) }
            // DUST.
            if g.6 > 0 {
                if random.unit() < clickChance { clickL += 0.5 * crackle * random.bipolar() }
                if random.unit() < clickChance { clickR += 0.5 * crackle * random.bipolar() }
                let nl = hissL.highpass(random.bipolar()), nr = hissR.highpass(random.bipolar())
                l += g.6 * (clickL + hissAmp * nl); r += g.6 * (clickR + hissAmp * nr)
            }
            clickL *= clickDecay; clickR *= clickDecay
            // RADIO.
            if g.7 > 0 {
                // Driven slightly: level kept for small signals (the curve's slope at zero is 1).
                let bl = SuperSampler.fastTanh(1.6 * radioGain * radioL.process(l)) * 0.625
                let br = SuperSampler.fastTanh(1.6 * radioGain * radioR.process(r)) * 0.625
                l += (bl - l) * g.7; r += (br - r) * g.7
            }
            // MIX: the input delayed by the same centre.
            dryL.push(inL); dryR.push(inR)
            let centreInt = Int(lineCentre) + 1
            let wet = wetRamp.next(), dry = 1 - wet, out = outputRamp.next()
            block.left[i] = (l * wet + dryL.readInt(centreInt) * dry) * out
            block.right[i] = (r * wet + dryR.readInt(centreInt) * dry) * out
        }
        sounding = onBits
        // The pitch's sway now, in cents: the read point moves at 1 − d(delay)/dt of the speed.
        centsNow = 1200 * log2f(max(1 - sway, 0.01))
    }
}
