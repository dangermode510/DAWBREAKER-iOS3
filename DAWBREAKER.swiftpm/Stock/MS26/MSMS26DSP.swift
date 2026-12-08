// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

let ms26PatchSourceNames = ["EG1", "MG", "Noise", "EG2"]
let ms26PatchDestNames = ["VCO1 Pitch", "VCO2 Pitch", "HPF Cutoff", "LPF Cutoff"]

enum MS26ParamID: Int, CaseIterable {
    case vco1Wave = 0
    case vco2Wave
    case vco2Detune
    case ringModDepth
    case noiseLevel
    case hpfCutoff
    case hpfPeak
    case lpfCutoff
    case lpfPeak
    case eg1Attack
    case eg1Decay
    case eg1Sustain
    case eg1Release
    case eg2Attack
    case eg2Decay
    case eg2Sustain
    case eg2Release
    case lfoRate
    case vco1Level
    case vco2Level
    case masterTune
    case portamento
    case vco1Octave
    case vco2Octave
    case masterVolume
    case initialGain
    case vco1PulseWidth
    case vco2PulseWidth

    // 28...43 remain the original preset matrix for backward compatibility.
    case mgShape = 44
    case eg1Delay
    case eg2Hold
    case fmMG
    case fmEG
    case hpfMG
    case hpfEG
    case lpfMG
    case lpfEG
    case espGain
    case espLow
    case espHigh
    case espAdjust
    case espThreshold
    case vco1PWMAmount
    case vco1PWMSource
    case vco2PWMAmount
    case vco2PWMSource
    case espAttack
    case espRelease

    // 0.5.17 faceplate controls. Appended so every older preset index stays put.
    case extLevel = 64        // MIXER · EXT IN
    case keyTrack             // FILTER · KEY TRACK
    case filterDrive          // FILTER · DRIVE
    case lfoWave              // MODULATION · LFO SHAPE (sine, triangle, square, saw)
    case lfoFade              // MODULATION · FADE (seconds)
    case lfoRetrig            // MODULATION · RETRIG (0 / 1)
    case eg1SustainTime       // ENV 1 · SUS TIME (how long the sustain holds before fading; 30 = HOLD forever)
    case eg2SustainTime       // ENV 2 · SUS TIME
    case followSensitivity    // FOLLOW · SENSITIVITY
    case followOutput         // FOLLOW · ENV OUT
    case followGateOn         // FOLLOW · GATE switch

    // 0.7.7. Not a knob: which sound-engine rules a preset was made with (see MS26ParamDefaults).
    case soundEngineRevision = 75

    // 0.8.2. Not a knob: 1 = PW shapes every wave (saw and the wavetables too, not just the
    // square and triangle). Presets made before 0.8.2 get 0 only where turning it on would
    // change their sound (see PanelPresetMigration.pwShapesEveryWaveIsSafe).
    case pwShapesAllWaves = 76

    // 0.9.2. MODULATION · SYNC (0 / 1): LFO RATE picks a note length locked to the tempo.
    case lfoSync = 77

    // MOD AMOUNT (the utility under the PATCH ROUTER): how much of the cord in each of the 13
    // DESTINATIONS reaches it, -1 ... +1. One per destination, in faceplate order (see MS26ModAmount).
    case modAmountPitchA = 78
    case modAmountPitchB
    case modAmountPWMA
    case modAmountPWMB
    case modAmountHPF
    case modAmountLPF
    case modAmountHPRes
    case modAmountLPRes
    case modAmountDrive
    case modAmountAmp
    case modAmountPan
    case modAmountEnv1Trigger
    case modAmountEnv2Trigger

    static let patchBase = 28
    static let patchSourceCount = 4
    static let patchDestinationCount = 4
    static let patchPointCount = patchSourceCount * patchDestinationCount
    static let totalParameterCount = 91

    static func patchIndex(source: Int, dest: Int) -> Int {
        patchBase + source * patchDestinationCount + dest
    }
}

/// Default values for the controls added in 0.5.17, shared by INIT, factory patches and migration.
enum MS26ParamDefaults {
    static let sustainHoldForever: Float = 30

    /// The sound-engine rules every preset is converted to (parameter `soundEngineRevision`).
    ///   0 = up to 0.7.6: ENV 2 moved the filter around its SUSTAIN level, and a cord in
    ///       LP / HP CUTOFF switched the ENV AMT knob off.
    ///   1 = 0.7.7: ENV AMT opens the filter upward from the CUTOFF knob (like classic semi-modulars), and a
    ///       cord in LP / HP CUTOFF adds to it. `PanelPresetMigration` converts older presets so
    ///       they sound exactly as they did.
    ///   2 = 0.7.9: no microphone. FOLLOW and EXT IN listen to the synth itself (like a semi-modular
    ///       with its output patched back into the ESP), and EXT IN in the mixer feeds that sound
    ///       back into the filter. Before, EXT IN did nothing unless the microphone was switched
    ///       on, so older presets get EXT IN at 0 and sound exactly as they did.
    static let currentSoundEngineRevision: Float = 2

    static func applyFaceplateDefaults(to values: inout [Float]) {
        guard values.count >= MS26ParamID.totalParameterCount else { return }
        values[MS26ParamID.extLevel.rawValue] = 0
        values[MS26ParamID.keyTrack.rawValue] = 0
        values[MS26ParamID.filterDrive.rawValue] = 0
        values[MS26ParamID.lfoWave.rawValue] = 1
        values[MS26ParamID.lfoFade.rawValue] = 0
        values[MS26ParamID.lfoRetrig.rawValue] = 0
        values[MS26ParamID.eg1SustainTime.rawValue] = sustainHoldForever
        values[MS26ParamID.eg2SustainTime.rawValue] = sustainHoldForever
        values[MS26ParamID.followSensitivity.rawValue] = 0.5
        values[MS26ParamID.followOutput.rawValue] = 0.7
        values[MS26ParamID.followGateOn.rawValue] = 0
    }

    /// Older patches used ENV 2 as the amplifier contour. Copy it to ENV 1 (AMP).
    static func copyEnv2ContourToEnv1(_ values: inout [Float]) {
        guard values.count >= MS26ParamID.totalParameterCount else { return }
        values[MS26ParamID.eg1Attack.rawValue] = values[MS26ParamID.eg2Attack.rawValue]
        values[MS26ParamID.eg1Decay.rawValue] = values[MS26ParamID.eg2Decay.rawValue]
        values[MS26ParamID.eg1Sustain.rawValue] = values[MS26ParamID.eg2Sustain.rawValue]
        values[MS26ParamID.eg1Release.rawValue] = values[MS26ParamID.eg2Release.rawValue]
        values[MS26ParamID.eg1Delay.rawValue] = 0
    }
}

/// How fast a turned knob reaches the sound: the de-zipper's time constant (levels, cutoffs,
/// resonance, drive, SUSTAIN). The same 1.5 ms as every other DAWBREAKER knob
/// (`ControlGlide.seconds`), so a turn is heard within a few ms; the filters still glide their
/// coefficients sample by sample inside each control stretch, so a fast turn never clicks.
enum MS26ControlGlide {
    static let seconds = 0.0015
}

/// LFO SYNC: with the SYNC switch on, LFO RATE picks one of these note lengths instead of a
/// speed in Hz, and the LFO runs at the tempo: the DAW's in the plug-in (and on its beat while
/// the DAW plays), the sequencer's TEMPO in the app. The knob keeps its Hz value, so turning
/// SYNC off puts it back exactly where it was.
enum MS26LFOSync {
    /// Slowest to fastest, the way the knob turns. "." is dotted, "T" is a triplet.
    static let names = ["4/1", "2/1", "1/1", "1/2.", "1/1T", "1/2", "1/4.", "1/2T", "1/4", "1/8.",
                        "1/4T", "1/8", "1/16.", "1/8T", "1/16", "1/32.", "1/16T", "1/32", "1/32T"]
    static let count = 19

    // LFO RATE's range in MS26Layout.json (log law); the self-test checks they match.
    static let knobMinimumHz = 0.1
    static let knobMaximumHz = 20.0

    /// One LFO cycle, in beats (quarter notes), for each note length. A switch, not a table, so
    /// the audio thread reads it without touching any shared memory.
    @inline(__always)
    static func beats(_ index: Int) -> Double {
        switch index {
        case 0: return 16
        case 1: return 8
        case 2: return 4
        case 3: return 3
        case 4: return 8.0 / 3.0
        case 5: return 2
        case 6: return 1.5
        case 7: return 4.0 / 3.0
        case 8: return 1
        case 9: return 0.75
        case 10: return 2.0 / 3.0
        case 11: return 0.5
        case 12: return 0.375
        case 13: return 1.0 / 3.0
        case 14: return 0.25
        case 15: return 0.1875
        case 16: return 1.0 / 6.0
        case 17: return 0.125
        default: return 1.0 / 12.0
        }
    }

    /// The note length the knob points at: its travel split into equal steps.
    @inline(__always)
    static func index(knobHz: Double) -> Int {
        let hz = knobHz > knobMinimumHz ? (knobHz < knobMaximumHz ? knobHz : knobMaximumHz) : knobMinimumHz
        let position = log(hz / knobMinimumHz) / log(knobMaximumHz / knobMinimumHz)
        return Int((position * Double(count - 1)).rounded())
    }

    /// The knob value in the middle of a note length's step (the knob's clicks while synced).
    static func knobHz(index: Int) -> Double {
        let i = min(max(index, 0), count - 1)
        return knobMinimumHz * pow(knobMaximumHz / knobMinimumHz, Double(i) / Double(count - 1))
    }

    static func name(knobHz: Double) -> String { names[index(knobHz: knobHz)] }

    /// LFO speed for a note length at a tempo.
    @inline(__always)
    static func hz(index: Int, tempo: Double) -> Double { tempo / 60.0 / beats(index) }
}

enum OscWave: Int {
    case saw = 0
    case square = 1
    case triangle = 2
    case arcTable = 6
    case edgeTable = 7
}

/// Two small original wavetable shapes. They are generated once at launch and
/// sampled with linear interpolation, keeping the per-sample cost tiny.
enum MS26WavetableBank {
    static let size = 256

    static let arc: [Double] = (0..<size).map { index in
        let phase = Double(index) / Double(size)
        let x = 2.0 * Double.pi * phase
        return clamp(
            sin(x) * 0.72 + sin(x * 2.0 + 0.35) * 0.18 + sin(x * 3.0) * 0.10,
            -1.0, 1.0
        )
    }

    static let edge: [Double] = (0..<size).map { index in
        let phase = Double(index) / Double(size)
        let x = 2.0 * Double.pi * phase
        let value = sin(x) * 0.48 + sin(x * 3.0) * 0.25 + sin(x * 5.0) * 0.16 + sin(x * 7.0) * 0.08
        return clamp(fastTanh(value * 1.65), -1.0, 1.0)
    }

    /// The same tables as plain memory, read four voices at a time by `MS26WaveLanes`.
    static let arcFloats = pointer(to: arc)
    static let edgeFloats = pointer(to: edge)

    private static func pointer(to table: [Double]) -> UnsafePointer<Float> {
        let memory = UnsafeMutablePointer<Float>.allocate(capacity: table.count)   // kept for the app's lifetime
        for index in 0..<table.count { memory[index] = Float(table[index]) }
        return UnsafePointer(memory)
    }
}

/// Force the tiny tables to initialize before the realtime audio callback starts.
func prewarmMS26Wavetables() {
    _ = MS26WavetableBank.arcFloats[0]
    _ = MS26WavetableBank.edgeFloats[0]
}

// MARK: - Helpers
//
// The voice is split in two: `MS26Voice.controlTick` works out everything that moves slowly
// (envelopes, LFO, glide, pitch, cutoff, the patch cords between control signals) once every 16
// samples, and `MS26VoiceLanes` renders the audio four voices at a time from those values. The
// helpers below give exactly the same results as min / max with plain comparisons, which stay
// cheap in the unoptimised builds Swift Playgrounds makes.

/// How far PWM AMOUNT at full moves the pulse width, either side of the PW knob. 0.9 (it was
/// 0.45 up to 0.9.1): half the knob now sweeps PW 50% all the way to the 5% / 95% limits.
let pwmAmountDepth = 0.9

/// Same result as `min(max(value, low), high)`.
@inline(__always)
private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    let raised = low >= value ? low : value
    return high < raised ? high : raised
}

/// Same result as `min(x, y)` for Double.
@inline(__always)
private func minD(_ x: Double, _ y: Double) -> Double { y < x ? y : x }

/// Same result as `max(x, y)` for Double.
@inline(__always)
private func maxD(_ x: Double, _ y: Double) -> Double { y >= x ? y : x }

@inline(__always)
private func fastTanh(_ x: Double) -> Double {
    if x < -3.0 { return -1.0 }
    if x > 3.0 { return 1.0 }
    let x2 = x * x
    return x * (27.0 + x2) / (27.0 + 9.0 * x2)
}

/// sin(2π · phase) for a phase in 0..<1, within 4e-6 of `sin` (about -108 dB) at a fraction of
/// its cost: the phase is folded onto a quarter wave and an odd polynomial does the rest.
@inline(__always)
private func sineOfCycle(_ phase: Double) -> Double {
    var u = 0.5 - phase                       // sin(2π·phase) = sin(2π·(0.5 - phase))
    if u > 0.25 { u = 0.5 - u } else if u < -0.25 { u = -0.5 - u }
    let x = 2.0 * Double.pi * u
    let x2 = x * x
    return x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 * (1.0 / 362_880.0)))))
}

/// 2^x within about 1e-7 (a few millionths of a cent) for x in -60...60, several times cheaper
/// than `pow`: the control tick runs it for both oscillators and both cutoffs.
@inline(__always)
private func fastExp2(_ x: Double) -> Double {
    let clamped = clamp(x, -60, 60)
    var whole = Int(clamped)
    if Double(whole) > clamped { whole -= 1 }
    let f = (clamped - Double(whole)) * 0.693_147_180_559_945_3          // ln 2
    let p = 1 + f * (1 + f * (0.5 + f * (1.0 / 6 + f * (1.0 / 24 + f * (1.0 / 120 + f * (1.0 / 720 + f * (1.0 / 5040 + f / 40320)))))))
    return p * Double(bitPattern: UInt64(whole + 1023) << 52)
}

/// tan(x) for x in 0 ... 0.45π (a filter's cutoff up to 0.45 x the sample rate), within about
/// 1e-8 relative, as sine over cosine polynomials: the control tick runs it for both filters.
@inline(__always)
private func fastTan(_ x: Double) -> Double {
    let x2 = x * x
    let sine = x * (1 + x2 * (-1.0 / 6 + x2 * (1.0 / 120 + x2 * (-1.0 / 5040 + x2 * (1.0 / 362_880 + x2 * (-1.0 / 39_916_800 + x2 / 6_227_020_800))))))
    let cosine = 1 + x2 * (-0.5 + x2 * (1.0 / 24 + x2 * (-1.0 / 720 + x2 * (1.0 / 40320 + x2 * (-1.0 / 3_628_800 + x2 * (1.0 / 479_001_600 - x2 / 87_178_291_200))))))
    return sine / cosine
}

/// One oscillator on its own, sample by sample: the same wave shapes the voices play four at a
/// time (`MS26WaveLanes`), for the self-test and tools.
struct Oscillator {
    var phase = 0.0
    var sampleRate = 44_100.0
    /// PW also shapes the saw and the wavetables (parameter `pwShapesAllWaves`).
    var shapesEveryWave = false
    private var dt = 440.0 / 44_100.0

    mutating func restart() { phase = 0 }

    mutating func tune(_ freqHz: Double) { dt = clamp(freqHz / sampleRate, 0.000001, 0.5) }

    mutating func render(wave: OscWave, pulseWidth: Double) -> Double {
        phase += dt
        if phase >= 1.0 { phase -= 1.0 }
        let step = MS26Lanes(repeating: Float(dt))
        let value = MS26WaveLanes.sample(wave, t: MS26Lanes(repeating: Float(phase)), dt: step, inverseDt: 1 / step,
                                        pw: MS26PulseLanes(MS26Lanes(repeating: Float(clamp(pulseWidth, 0.05, 0.95)))),
                                        everyWave: shapesEveryWave)
        return Double(value[0])
    }
}

/// A filter's coefficients for the four-at-a-time state-variable filter, worked out again only
/// when the cutoff or resonance moves.
struct MS26FilterCoefficients {
    private var cutoff = -1.0
    private var resonance = -1.0
    private(set) var g: Float = 0
    private(set) var k: Float = 2
    private(set) var a1: Float = 1
    private(set) var a2: Float = 0
    /// Into the filter's saturation, and back out of it.
    private(set) var drive: Float = 1
    private(set) var outputGain: Float = 1

    mutating func restart() { self = MS26FilterCoefficients() }

    @inline(__always)
    mutating func update(cutoffHz: Double, resonance res: Double, sampleRate: Double) {
        let hz = clamp(cutoffHz, 20.0, sampleRate * 0.45)
        let r = clamp(res, 0.0, 0.995)
        if (hz - cutoff).magnitude < 0.0001 && (r - resonance).magnitude < 0.000001 { return }
        cutoff = hz
        resonance = r
        let gd = fastTan(Double.pi * hz / sampleRate)
        let kd = 2.0 - 2.0 * r
        let a1d = 1.0 / (1.0 + gd * (gd + kd))
        g = Float(gd)
        k = Float(kd)
        a1 = Float(a1d)
        a2 = Float(gd * a1d)
        drive = Float(1.0 + r * 1.5)
        outputGain = Float(1.0 / (1.0 + r * 0.5))
    }
}

struct EnvelopeGenerator {
    enum Stage {
        case idle
        case delay
        case attack
        case decay
        case sustain
        case release
    }

    var stage: Stage = .idle
    var level = 0.0
    var sampleRate = 44_100.0
    var delay = 0.0
    var hold = 0.0
    var delayRemaining = 0.0
    var holdRemaining = -1.0
    var attack = 0.01
    var decay = 0.1
    var sustain = 0.7
    var release = 0.2
    var sustainTime = 30.0          // seconds; 30 or more holds the sustain level forever
    var loopEnabled = false
    var triggerMode = false
    var snappy = false
    var gateHeld = false

    private var cachedAttack = -1.0
    private var cachedDecay = -1.0
    private var cachedRelease = -1.0
    private var cachedRate = -1.0
    private var cachedSnappy = false
    private var attackRate = 1.0
    private var decayRate = 1.0
    private var releaseRate = 1.0
    private var cachedSustainTime = -1.0
    private var sustainFadeRate = 0.0
    /// Turning SUSTAIN while a note is held glides the level (`MS26ControlGlide`) instead of stepping
    /// (a step in the amp level is an audible click).
    private var sustainGlide = 1.0
    /// What's left of the sustain fade / glide after one control stretch of `stretchFrames`.
    private var stretchFrames = 0
    private var sustainFadeStretch = 1.0
    private var sustainGlideStretch = 0.0

    mutating func setSampleRate(_ value: Double) {
        sampleRate = value
        cachedRate = -1
        cachedSustainTime = -1
    }

    @inline(__always)
    mutating private func refreshRatesIfNeeded() {
        if cachedAttack == attack && cachedDecay == decay && cachedRelease == release && cachedRate == sampleRate && cachedSnappy == snappy { return }
        cachedAttack = attack
        cachedDecay = decay
        cachedRelease = release
        cachedRate = sampleRate
        cachedSnappy = snappy
        let snapAttack = snappy ? 4.5 : 1.0
        let snapDecay = snappy ? 2.8 : 1.0
        let snapRelease = snappy ? 2.1 : 1.0
        attackRate = snapAttack / max(0.001, attack * sampleRate)
        decayRate = snapDecay / max(0.001, decay * sampleRate)
        releaseRate = snapRelease / max(0.001, release * sampleRate)
    }

    @inline(__always)
    mutating private func refreshSustainFadeIfNeeded() {
        if cachedSustainTime == sustainTime && cachedRate == sampleRate { return }
        cachedSustainTime = sustainTime
        sustainFadeRate = sustainTime >= 29.5 ? 0 : 1.0 - exp(-4.6 / max(1.0, sustainTime * sampleRate))
        sustainGlide = 1.0 - exp(-1.0 / max(1.0, MS26ControlGlide.seconds * sampleRate))
        stretchFrames = 0
    }

    /// Back to exactly how a new envelope starts. Its times and levels stay; the voice sets them
    /// again from the knobs anyway.
    mutating func restart() {
        stage = .idle
        level = 0
        delayRemaining = 0
        holdRemaining = -1
        gateHeld = false
        cachedAttack = -1
        cachedDecay = -1
        cachedRelease = -1
        cachedRate = -1
        cachedSnappy = false
        attackRate = 1
        decayRate = 1
        releaseRate = 1
        cachedSustainTime = -1
        sustainFadeRate = 0
        sustainGlide = 1
        stretchFrames = 0
    }

    mutating func noteOn() {
        gateHeld = true
        holdRemaining = -1
        delayRemaining = delay * sampleRate
        stage = delayRemaining > 0 ? .delay : .attack
    }

    mutating func noteOff() {
        gateHeld = false
        if triggerMode { return }
        if hold > 0 { holdRemaining = hold * sampleRate }
        else { stage = .release }
    }

    @inline(__always)
    mutating func prepareRates() {
        refreshRatesIfNeeded()
        refreshSustainFadeIfNeeded()
    }

    /// Samples until something `distance` away is reached at `rate` per sample: at least 1, and
    /// `limit + 1` when it is not reached within `limit`.
    @inline(__always)
    private static func samples(_ distance: Double, _ rate: Double, _ limit: Int) -> Int {
        let need = distance / rate
        if need <= 1 { return 1 }
        if need >= Double(limit) { return need > Double(limit) ? limit + 1 : limit }
        return Int(need.rounded(.up))
    }

    /// Moves the envelope on by `frames` samples, a stage at a time (the same steps that many
    /// single samples take), and returns the level at the end.
    mutating func advance(_ frames: Int) -> Double {
        var left = frames
        while left > 0 {
            if holdRemaining >= 0 {
                // The sample the hold runs out on already plays the release.
                let until = holdRemaining <= 1 ? 1 : (holdRemaining >= Double(left + 1) ? left + 1 : Int(holdRemaining.rounded(.up)))
                if until == 1 {
                    holdRemaining = -1
                    stage = .release
                } else {
                    let used = run(minI(left, until - 1))
                    holdRemaining -= Double(used)
                    left -= used
                    continue
                }
            }
            left -= run(left)
        }
        return level
    }

    /// Up to `frames` samples of the current stage; returns how many it took (fewer when the
    /// stage ends sooner).
    @inline(__always)
    private mutating func run(_ frames: Int) -> Int {
        switch stage {
        case .delay:
            level = 0
            let k = delayRemaining <= 1 ? 1 : (delayRemaining >= Double(frames + 1) ? frames + 1 : Int(delayRemaining.rounded(.up)))
            if k <= frames {
                delayRemaining -= Double(k)
                stage = .attack
                return k
            }
            delayRemaining -= Double(frames)
            return frames
        case .attack:
            let k = Self.samples(1.0 - level, attackRate, frames)
            if k <= frames {
                level = 1.0
                stage = .decay
                return k
            }
            level += attackRate * Double(frames)
            return frames
        case .decay:
            let k = Self.samples(level - sustain, decayRate, frames)
            if k <= frames {
                level = sustain
                stage = loopEnabled || triggerMode ? .release : .sustain
                return k
            }
            level -= decayRate * Double(frames)
            return frames
        case .sustain:
            // SUS TIME: below HOLD the held level fades out, reaching 1% after that many seconds.
            let count = loopEnabled ? 1 : frames
            if count != stretchFrames {
                stretchFrames = count
                sustainFadeStretch = pow(1.0 - sustainFadeRate, Double(count))
                sustainGlideStretch = pow(1.0 - sustainGlide, Double(count))
            }
            if sustainFadeRate > 0 {
                level *= sustainFadeStretch
            } else {
                level = sustain + (level - sustain) * sustainGlideStretch
            }
            if loopEnabled { stage = .release }
            return count
        case .release:
            let k = level <= 0 ? 1 : Self.samples(level, releaseRate, frames)
            if k <= frames {
                level = 0.0
                stage = loopEnabled && gateHeld ? .attack : .idle
                return k
            }
            level -= releaseRate * Double(frames)
            return frames
        case .idle:
            level = 0.0
            return frames
        }
    }
}

/// Same result as `min(x, y)` for Int.
@inline(__always)
private func minI(_ x: Int, _ y: Int) -> Int { y < x ? y : x }

struct MS26Voice {
    static let maxPitchModSemitones = 24.0
    /// A full-depth cord into a CUTOFF jack (or MOD AMT at 10) moves the cutoff this many octaves.
    static let maxFilterModOctaves = 4.0
    /// ENV AMT at 10 opens the low-pass this many octaves above the CUTOFF knob at ENV 2's peak.
    static let envelopeFilterOctaves = 6.0
    /// MOD wheel all the way up: LFO vibrato this deep, in semitones (unless a cord uses the wheel).
    static let modWheelVibratoSemitones = 1.0

    var sampleRate = 44_100.0
    var vco1 = Oscillator()
    var vco2 = Oscillator()
    var eg1 = EnvelopeGenerator()      // ENV 1 (AMP)
    var eg2 = EnvelopeGenerator()      // ENV 2 (MOD)
    var lfoPhase = 0.0
    var noiseState: UInt64 = 0x9E3779B97F4A7C15

    var targetFreqHz = 440.0
    var currentFreqHz = 440.0
    var vco1Wave: OscWave = .saw
    var vco2Wave: OscWave = .square
    var vco2DetuneSemis = 7.0
    var ringModDepth = 0.0
    var noiseLevel = 0.0
    var hpfCutoff = 40.0
    var hpfPeak = 0.0
    var lpfCutoff = 4_000.0
    var lpfPeak = 0.4
    var lfoRateHz = 4.0
    var vco1Level = 0.7
    var vco2Level = 0.7
    var masterTuneSemis = 0.0
    var portamentoTime = 0.0
    var vco1Octave = 0.0
    var vco2Octave = 0.0
    var masterVolume = 1.0
    var initialGain = 0.0
    var vco1PulseWidth = 0.5
    var vco2PulseWidth = 0.5
    var vco1PWMAmount = 0.0
    var vco2PWMAmount = 0.0
    var vco1PWMSource = 1
    var vco2PWMSource = 1
    var patch = Array(repeating: 0.0, count: 16)
    /// The patch cords this voice follows. Change it with `setRouting(_:)`.
    private(set) var routing = PanelRouting()
    /// Bit n is 1 when input jack n has a cord in it.
    private var patchedInputs: UInt64 = 0
    /// The cords from OSC A, OSC B, NOISE and ESP OUT into PWM, DRIVE, AMP and PAN, which act on
    /// every sample (`MS26VoiceLanes`). Every other cord acts on each control tick.
    private var audioCords = MS26AudioCords()
    private var anyOutputUsed = false
    private var usesKeyboardCV = false, usesWheel = false, controlNoiseNeeded = false
    private var patchedTrigger = false, patchedEg1Trigger = false, patchedPanIn = false
    /// A cord takes OSC A, OSC B or NOISE into pitch, cutoff or resonance (or the old matrix takes
    /// NOISE there): those sample the sound on every control tick, so this voice ticks every 8
    /// samples and steps its filters there, the way the per-sample engine did.
    private(set) var fineControl = false
    var routingActive = false
    /// The control-rate value of every output jack, as of the last control tick.
    var outputs = Array(repeating: 0.0, count: MS26Jack.allCases.count)
    var mgShape = 0.5
    var fmMG = 0.0, fmEG = 0.0, hpfMG = 0.0, hpfEG = 0.0, lpfMG = 0.0, lpfEG = 0.0
    var vco1Noise = false, vco2Ring = false
    var legacyNoiseModActive = false
    var legacyPatchActive = false
    var keyboardGate = false
    var previousEG1Gate = false, previousEG2Gate = false
    var controlWheel = 0.0
    var espGain = 1.0, espThreshold = 0.15
    var espAttack = 0.006, espRelease = 0.18
    var espAttackCoeff = 0.003, espReleaseCoeff = 0.00012
    var espEnvelope = 0.0

    // 0.5.17 faceplate controls
    var extLevel = 0.0
    var keyTrack = 0.0
    var filterDrive = 0.0
    var lfoWave = 1
    var lfoFade = 0.0
    var lfoRetrig = false
    /// LFO RATE as set (Hz). `lfoRateHz` is what the LFO runs at: this, or the synced speed.
    var lfoKnobHz = 4.0
    var lfoSync = false
    private var lfoSyncIndex = 0
    /// The tempo SYNC follows (BPM, 0 = none yet).
    private var lfoClockTempo = 0.0
    var followSensitivity = 0.5
    var followOutput = 0.7
    var followGateOn = false
    private var lfoFadeGain = 1.0
    private var lfoFadeStep = 1.0
    private var randomHeld = 0.0
    // FOLLOW listens to this voice's own sound, the way a semi-modular player patches the output back
    // into the ESP. It listens only while the note is held (`followListen` glides 0...1 over
    // ~5 ms), so nothing the follower drives can keep a note going after the key is let go.
    private var followListen: Float = 0
    private var followListenGlide = 1.0 - exp(-1.0 / (0.005 * 44_100.0))
    /// Last EXT IN sample (the voice's own sound through INPUT GAIN), fed back into the filter by
    /// the EXT IN knob one sample later.
    private var followFeedback: Float = 0
    /// GATE switch: 0 = waiting for the note's own first swell, 1 = above THRESHOLD,
    /// 2 = dipped below it (the next swell starts the envelopes again).
    private var restrikeStage = 0
    /// Loudest EXT IN sample since the meter last asked (INPUT LEVEL lamps).
    var followInputPeak = 0.0

    // Expanded MS26 performance controls.
    var eg1Loop = false
    var eg1TriggerMode = false
    var eg2Snappy = false
    var sequencePitchSemis = 0.0
    var sequenceFilterMod = 0.0
    var sequenceMotion = 0.0
    /// FOLLOW is in use (a cord from EXT IN or FOLLOW, the GATE switch, or EXT IN turned up).
    var espProcessingEnabled = false

    private var cachedKeyTrackOctaves = 0.0
    /// 2^(tune / 12) for the last MASTER TUNE + bend + sequencer pitch: they rarely move, so the
    /// control tick reuses it instead of raising 2 to a power again.
    private var cachedTuneSemis = 0.0
    private var cachedTuneRatio = 1.0
    /// GLIDE over one control stretch, for the PORTAMENTO time and stretch it was worked out for.
    private var cachedGlideTime = -1.0
    private var cachedGlideFrames = 0
    private var cachedGlideStretch = 1.0

    // De-zipper: levels, cutoffs and resonance glide to new values over a few milliseconds
    // at control rate. A preset change or a fast knob move no longer jumps the filter or
    // the VCA in one sample, which is what made switching presets crackle.
    private var smHPF = 40.0, smLPF = 4_000.0, smHPk = 0.0, smLPk = 0.0
    private var smV1 = 0.8, smV2 = 0.7, smMaster = 0.8, smNoise = 0.0, smRing = 0.0
    private var smInit = 0.0, smDrive = 0.0
    /// The smoothing step for one control stretch of `smoothFrames` (`MS26ControlGlide`).
    private var smoothFrames = 0
    private var smoothStretch = 0.06

    // The audio-rate state `MS26VoiceLanes` runs (lent to its lanes for each render call).
    private var phase1: Float = 0, phase2: Float = 0
    private var highState1: Float = 0, highState2: Float = 0, lowState1: Float = 0, lowState2: Float = 0
    private var lastA: Float = 0, lastB: Float = 0
    private var laneNoise: UInt32 = 0x9E37_79B9
    // The controls as of the end of the last stretch: the next stretch glides on from them.
    private var hpCoefficients = MS26FilterCoefficients(), lpCoefficients = MS26FilterCoefficients()
    private var nowPWA: Float = 0.5, nowPWB: Float = 0.5, nowDrive: Float = 0, nowAmp: Float = 0, nowPan: Float = 0
    private var nowHPG: Float = 0, nowHPA1: Float = 1, nowHPA2: Float = 0
    private var nowLPG: Float = 0, nowLPA1: Float = 1, nowLPA2: Float = 0
    /// False until the first stretch after a clean start: that one starts its controls where
    /// they are (except AMP, which rises from silence).
    private var primed = false
    /// Steal fade (MS26VoiceBank): frames left of it and its length; -1 = not fading.
    private(set) var fadeFrames = -1
    private var fadeLength = 1

    // Performance MIDI state. These are intentionally not stored in presets.
    var midiVelocity = 1.0
    var midiPitchBendSemis = 0.0
    var midiModWheel = 0.0
    var midiAftertouch = 0.0
    var active = false
    /// The voice has sounded since it last started clean. A voice that never rendered a sample
    /// can be reused at once; one that has needs a short fade-out (see MS26VoiceBank).
    private(set) var sounded = false
    /// The noise source plays (as VCO 1's wave, in the mixer, or through a cord): worked out
    /// once per block in `prepareForRenderBlock`.
    private var noiseAlwaysNeeded = false

    /// Voices render four at a time only with others of the same shape (waves, PW mode and
    /// control rate).
    var laneShape: Int {
        vco1Wave.rawValue | vco2Wave.rawValue << 4 | (vco1Noise ? 1 << 8 : 0) | (vco2Ring ? 1 << 9 : 0)
            | (vco1.shapesEveryWave ? 1 << 10 : 0) | (controlStretch == MS26VoiceLanes.subBlock ? 0 : 1 << 11)
    }

    /// Samples per control tick: 8 when sampled sound moves pitch or a filter, else 16.
    var controlStretch: Int {
        (routingActive && fineControl) || legacyNoiseModActive ? MS26VoiceLanes.fineStretch : MS26VoiceLanes.subBlock
    }

    /// Follow a new set of patch cords. Safe to call on the audio thread: it copies numbers into
    /// tables this voice already owns, so nothing is allocated or freed.
    mutating func setRouting(_ newRouting: PanelRouting) {
        routing.copyValues(from: newRouting)
        var inputs: UInt64 = 0
        var used: UInt64 = 0
        for index in 0..<routing.sources.count {
            let source = routing.sources[index]
            if source >= 0 {
                inputs |= (1 as UInt64) << UInt64(index / PanelRouting.cordsPerInput)
                used |= (1 as UInt64) << UInt64(source)
            }
        }
        patchedInputs = inputs
        anyOutputUsed = used != 0
        func uses(_ jack: MS26Jack) -> Bool { used & ((1 as UInt64) << UInt64(jack.rawValue)) != 0 }
        usesKeyboardCV = uses(.keyboardCV)
        usesWheel = uses(.wheel)
        controlNoiseNeeded = uses(.whiteNoise)
        patchedTrigger = isPatched(.trigger)
        patchedEg1Trigger = isPatched(.eg1Trigger)
        patchedPanIn = isPatched(.panIn)
        audioCords.update(from: routing)
        fineControl = false
        for jack in [MS26Jack.pitchA, .pitchB, .hpf, .lpf, .hpRes, .lpRes] {
            var slot = 0
            while slot < PanelRouting.cordsPerInput {
                let source = routing.sources[jack.rawValue * PanelRouting.cordsPerInput + slot]
                if source < 0 { break }
                if MS26AudioCords.isAudioSource(source) { fineControl = true }
                slot += 1
            }
        }
    }

    /// Puts every moving part back where a brand-new voice starts (oscillator phases, filter
    /// memory, envelopes, LFO, noise, glide, smoothing), keeping the sample rate, knob values and
    /// cords. Allocates nothing, so the audio thread can reuse a voice for a new note instead of
    /// the screen building one. Follow it with `apply(parameters:)` and `setRouting(_:)`, as for
    /// a new voice; the self-test checks the result is identical to a new voice.
    mutating func restartClean() {
        vco1.restart()
        vco2.restart()
        eg1.restart()
        eg2.restart()
        lfoPhase = 0
        noiseState = 0x9E3779B97F4A7C15
        targetFreqHz = 440
        currentFreqHz = 440
        var index = 0
        while index < outputs.count {
            outputs[index] = 0
            index += 1
        }
        keyboardGate = false
        previousEG1Gate = false
        previousEG2Gate = false
        espEnvelope = 0
        lfoFadeGain = 1
        randomHeld = 0
        followListen = 0
        followFeedback = 0
        restrikeStage = 0
        followInputPeak = 0
        cachedKeyTrackOctaves = 0
        cachedTuneSemis = 0
        cachedTuneRatio = 1
        cachedGlideTime = -1
        cachedGlideFrames = 0
        cachedGlideStretch = 1
        smHPF = 40; smLPF = 4_000; smHPk = 0; smLPk = 0
        smV1 = 0.8; smV2 = 0.7; smMaster = 0.8; smNoise = 0; smRing = 0
        smInit = 0; smDrive = 0
        phase1 = 0; phase2 = 0
        highState1 = 0; highState2 = 0; lowState1 = 0; lowState2 = 0
        lastA = 0; lastB = 0
        laneNoise = 0x9E37_79B9
        hpCoefficients.restart()
        lpCoefficients.restart()
        nowPWA = 0.5; nowPWB = 0.5; nowDrive = 0; nowAmp = 0; nowPan = 0
        nowHPG = 0; nowHPA1 = 1; nowHPA2 = 0
        nowLPG = 0; nowLPA1 = 1; nowLPA2 = 0
        primed = false
        fadeFrames = -1
        fadeLength = 1
        midiVelocity = 1
        active = false
        sounded = false
    }

    mutating func setSampleRate(_ value: Double) {
        sampleRate = value
        vco1.sampleRate = value
        vco2.sampleRate = value
        eg1.setSampleRate(value)
        eg2.setSampleRate(value)
        lfoFadeStep = lfoFade > 0.001 ? 1.0 / (lfoFade * value) : 1.0
        smoothFrames = 0
        followListenGlide = 1.0 - exp(-1.0 / max(1.0, 0.005 * value))
        cachedGlideTime = -1
        hpCoefficients.restart()
        lpCoefficients.restart()
    }

    /// Jump every smoothed value to its target (used while the voice is silent).
    mutating func snapSmoothing() {
        smHPF = hpfCutoff; smLPF = lpfCutoff; smHPk = hpfPeak; smLPk = lpfPeak
        smV1 = vco1Level; smV2 = vco2Level; smMaster = masterVolume; smNoise = noiseLevel
        smRing = ringModDepth; smInit = initialGain; smDrive = filterDrive
    }

    @inline(__always)
    mutating private func advanceSmoothing(_ k: Double) {
        smHPF += (hpfCutoff - smHPF) * k
        smLPF += (lpfCutoff - smLPF) * k
        smHPk += (hpfPeak - smHPk) * k
        smLPk += (lpfPeak - smLPk) * k
        smV1 += (vco1Level - smV1) * k
        smV2 += (vco2Level - smV2) * k
        smMaster += (masterVolume - smMaster) * k
        smNoise += (noiseLevel - smNoise) * k
        smRing += (ringModDepth - smRing) * k
        smInit += (initialGain - smInit) * k
        smDrive += (filterDrive - smDrive) * k
    }

    mutating func apply(parameters: [Float]) {
        guard parameters.count >= MS26ParamID.totalParameterCount else { return }

        vco1Wave = OscWave(rawValue: Int(parameters[MS26ParamID.vco1Wave.rawValue])) ?? .saw
        vco2Wave = OscWave(rawValue: Int(parameters[MS26ParamID.vco2Wave.rawValue])) ?? .square
        vco1Noise = Int(parameters[MS26ParamID.vco1Wave.rawValue]) == 3
        vco2Ring = Int(parameters[MS26ParamID.vco2Wave.rawValue]) == 5
        vco2DetuneSemis = Double(parameters[MS26ParamID.vco2Detune.rawValue])
        ringModDepth = Double(parameters[MS26ParamID.ringModDepth.rawValue])
        noiseLevel = Double(parameters[MS26ParamID.noiseLevel.rawValue])
        hpfCutoff = Double(parameters[MS26ParamID.hpfCutoff.rawValue])
        hpfPeak = Double(parameters[MS26ParamID.hpfPeak.rawValue])
        lpfCutoff = Double(parameters[MS26ParamID.lpfCutoff.rawValue])
        lpfPeak = Double(parameters[MS26ParamID.lpfPeak.rawValue])

        eg1.attack = Double(parameters[MS26ParamID.eg1Attack.rawValue])
        eg1.decay = Double(parameters[MS26ParamID.eg1Decay.rawValue])
        eg1.sustain = Double(parameters[MS26ParamID.eg1Sustain.rawValue])
        eg1.release = Double(parameters[MS26ParamID.eg1Release.rawValue])
        eg1.sustainTime = Double(parameters[MS26ParamID.eg1SustainTime.rawValue])

        eg2.attack = Double(parameters[MS26ParamID.eg2Attack.rawValue])
        eg2.decay = Double(parameters[MS26ParamID.eg2Decay.rawValue])
        eg2.sustain = Double(parameters[MS26ParamID.eg2Sustain.rawValue])
        eg2.release = Double(parameters[MS26ParamID.eg2Release.rawValue])
        eg2.sustainTime = Double(parameters[MS26ParamID.eg2SustainTime.rawValue])

        lfoKnobHz = Double(parameters[MS26ParamID.lfoRate.rawValue])
        vco1Level = Double(parameters[MS26ParamID.vco1Level.rawValue])
        vco2Level = Double(parameters[MS26ParamID.vco2Level.rawValue])
        masterTuneSemis = Double(parameters[MS26ParamID.masterTune.rawValue])
        portamentoTime = Double(parameters[MS26ParamID.portamento.rawValue])
        vco1Octave = Double(parameters[MS26ParamID.vco1Octave.rawValue])
        vco2Octave = Double(parameters[MS26ParamID.vco2Octave.rawValue])
        masterVolume = Double(parameters[MS26ParamID.masterVolume.rawValue])
        initialGain = Double(parameters[MS26ParamID.initialGain.rawValue])
        vco1PulseWidth = Double(parameters[MS26ParamID.vco1PulseWidth.rawValue])
        vco2PulseWidth = Double(parameters[MS26ParamID.vco2PulseWidth.rawValue])
        vco1PWMAmount = Double(parameters[MS26ParamID.vco1PWMAmount.rawValue])
        vco1PWMSource = Int(parameters[MS26ParamID.vco1PWMSource.rawValue].rounded())
        vco2PWMAmount = Double(parameters[MS26ParamID.vco2PWMAmount.rawValue])
        vco2PWMSource = Int(parameters[MS26ParamID.vco2PWMSource.rawValue].rounded())
        mgShape = Double(parameters[44])
        eg1.delay = Double(parameters[45])
        eg2.hold = Double(parameters[46])
        fmMG = Double(parameters[47]); fmEG = Double(parameters[48])
        hpfMG = Double(parameters[49]); hpfEG = Double(parameters[50])
        lpfMG = Double(parameters[51]); lpfEG = Double(parameters[52])
        espGain = Double(parameters[53])
        espThreshold = Double(parameters[57])
        espAttack = max(0.001, Double(parameters[MS26ParamID.espAttack.rawValue]))
        espRelease = max(0.005, Double(parameters[MS26ParamID.espRelease.rawValue]))
        // Update smoothing coefficients outside the per-sample hot path.
        espAttackCoeff = 1.0 - exp(-1.0 / max(1.0, espAttack * sampleRate))
        espReleaseCoeff = 1.0 - exp(-1.0 / max(1.0, espRelease * sampleRate))

        extLevel = Double(parameters[MS26ParamID.extLevel.rawValue])
        keyTrack = Double(parameters[MS26ParamID.keyTrack.rawValue])
        filterDrive = Double(parameters[MS26ParamID.filterDrive.rawValue])
        lfoWave = min(max(Int(parameters[MS26ParamID.lfoWave.rawValue].rounded()), 0), 3)
        lfoFade = Double(parameters[MS26ParamID.lfoFade.rawValue])
        lfoFadeStep = lfoFade > 0.001 ? 1.0 / (lfoFade * sampleRate) : 1.0
        if lfoFade <= 0.001 { lfoFadeGain = 1 }
        lfoRetrig = parameters[MS26ParamID.lfoRetrig.rawValue] > 0.5
        lfoSync = parameters[MS26ParamID.lfoSync.rawValue] > 0.5
        lfoSyncIndex = MS26LFOSync.index(knobHz: lfoKnobHz)
        updateLFORate()
        followSensitivity = Double(parameters[MS26ParamID.followSensitivity.rawValue])
        followOutput = Double(parameters[MS26ParamID.followOutput.rawValue])
        followGateOn = parameters[MS26ParamID.followGateOn.rawValue] > 0.5
        let everyWave = parameters[MS26ParamID.pwShapesAllWaves.rawValue] > 0.5
        vco1.shapesEveryWave = everyWave
        vco2.shapesEveryWave = everyWave

        for source in 0..<MS26ParamID.patchSourceCount {
            for dest in 0..<MS26ParamID.patchDestinationCount {
                patch[source * 4 + dest] = Double(parameters[MS26ParamID.patchIndex(source: source, dest: dest)])
            }
        }
        legacyNoiseModActive = patch[8..<12].contains { abs($0) > 0.0001 }
        legacyPatchActive = patch.contains { abs($0) > 0.0001 }
        if !active { snapSmoothing() }
    }

    mutating func prepareForRenderBlock() {
        noiseAlwaysNeeded = vco1Noise || noiseLevel > 0.0001 || (routingActive && audioCords.usesNoise)
        eg1.loopEnabled = eg1Loop
        eg1.triggerMode = eg1TriggerMode
        eg2.snappy = eg2Snappy
        eg1.prepareRates()
        eg2.prepareRates()
    }

    /// SYNC: the tempo to follow (BPM, 0 = none) and, while the DAW plays, the song position in
    /// beats at the start of this block (nan otherwise). Set before every block.
    mutating func setLFOClock(tempo: Double, beat: Double) {
        if tempo != lfoClockTempo {
            lfoClockTempo = tempo
            updateLFORate()
        }
        // On the DAW's beat: a cycle starts on the grid. Only a real jump (start, loop, locate)
        // moves the phase; RETRIG still restarts it at each note instead.
        guard lfoSync, !lfoRetrig, tempo > 0, beat.isFinite else { return }
        let cycle = beat / MS26LFOSync.beats(lfoSyncIndex)
        let target = cycle - floor(cycle)
        var drift = target - lfoPhase
        drift -= (drift + 0.5).rounded(.down)
        if drift > 0.01 || drift < -0.01 { lfoPhase = target }
    }

    mutating private func updateLFORate() {
        lfoRateHz = lfoSync && lfoClockTempo > 0 ? MS26LFOSync.hz(index: lfoSyncIndex, tempo: lfoClockTempo) : lfoKnobHz
    }

    /// Note-on side effects shared by keys, the sequencer and the FOLLOW GATE re-strike.
    mutating private func startLFOCycleForNote() {
        if lfoRetrig { lfoPhase = 0 }
        lfoFadeGain = lfoFade > 0.001 ? 0 : 1
        randomHeld = nextNoise()
    }

    mutating func noteOn(freqHz: Double, velocity: Double = 1.0) {
        targetFreqHz = freqHz
        midiVelocity = clamp(velocity, 0.0, 1.0)
        if !active {
            currentFreqHz = freqHz
            snapSmoothing()
            // A note out of silence: FOLLOW starts from nothing, as if it had fully let go.
            espEnvelope = 0
            followListen = 0
            followFeedback = 0
        }
        keyboardGate = true
        restrikeStage = 0
        startLFOCycleForNote()
        strikeEnvelopes()
        active = true
    }

    /// Starts ENV 1 and ENV 2 from where they are, unless a cord in their TRIG jack owns them.
    mutating private func strikeEnvelopes() {
        if !patchedTrigger { eg2.noteOn(); previousEG2Gate = true }
        if !patchedEg1Trigger { eg1.noteOn(); previousEG1Gate = true }
    }

    mutating func retuneWithoutRetrigger(freqHz: Double, velocity: Double = 1.0) {
        targetFreqHz = freqHz
        midiVelocity = clamp(velocity, 0.0, 1.0)
        keyboardGate = true
        active = true
    }

    mutating func noteOff() {
        keyboardGate = false
        if !patchedTrigger { eg2.noteOff(); previousEG2Gate = false }
        if !patchedEg1Trigger { eg1.noteOff(); previousEG1Gate = false }
    }

    /// Hands the voice to a steal fade of `frames` samples (MS26VoiceBank).
    mutating func beginFade(frames: Int) {
        fadeFrames = frames
        fadeLength = frames > 0 ? frames : 1
    }

    @inline(__always)
    mutating private func nextNoise() -> Double {
        var x = noiseState
        // &<< / &>> are the same shifts as << / >> for these fixed amounts, without the
        // generic "smart shift" call.
        x ^= x &<< 13
        x ^= x &>> 7
        x ^= x &<< 17
        noiseState = x
        let normalized = Double(x & 0x000F_FFFF) / Double(0x000F_FFFF)
        return normalized * 2.0 - 1.0
    }

    @inline(__always)
    private func pwmModulation(source: Int, lfo: Double, envelope: Double) -> Double {
        switch source {
        case 1: return lfo
        case 2: return envelope * 2.0 - 1.0
        default: return 0.0
        }
    }

    /// The glided key frequency with MASTER TUNE, bend and sequencer pitch on it, and KB TRACK's
    /// filter offset for that key.
    @inline(__always)
    mutating private func tunedFrequency(_ glidedFrequency: Double, bend: Double) -> Double {
        let semis = masterTuneSemis + bend + sequencePitchSemis
        if semis != cachedTuneSemis {
            cachedTuneSemis = semis
            cachedTuneRatio = pow(2, semis / 12)
        }
        cachedKeyTrackOctaves = keyTrack == 0 ? 0 : keyTrack * log2(maxD(20.0, glidedFrequency) / 261.625565)
        return glidedFrequency * cachedTuneRatio
    }

    /// GLIDE over `frames` samples: each sample moves 24 / (time x rate) of the way to the key.
    @inline(__always)
    mutating private func glidedBaseFrequency(_ frames: Int) -> Double {
        if portamentoTime <= 0.001 {
            currentFreqHz = targetFreqHz
            return currentFreqHz
        }
        let amount = minD(1.0, 24.0 / maxD(1.0, portamentoTime * sampleRate))
        if cachedGlideTime != portamentoTime || cachedGlideFrames != frames {
            cachedGlideTime = portamentoTime
            cachedGlideFrames = frames
            cachedGlideStretch = 1 - pow(1 - amount, Double(frames))
        }
        currentFreqHz += (targetFreqHz - currentFreqHz) * cachedGlideStretch
        return currentFreqHz
    }

    /// The LFO `frames` samples on, with the four printed shapes: sine, triangle (with the legacy
    /// skew), square, saw. Returns its value there, faded in by FADE.
    @inline(__always)
    mutating private func advanceLFO(_ frames: Int) -> Double {
        lfoPhase += lfoRateHz / sampleRate * Double(frames)
        if lfoPhase >= 1 {
            lfoPhase -= floor(lfoPhase)
            randomHeld = nextNoise()
        }
        if lfoFadeGain < 1 { lfoFadeGain = minD(1, lfoFadeGain + lfoFadeStep * Double(frames)) }
        let skew = clamp(mgShape, 0.005, 0.995)
        let ph = lfoPhase
        let value: Double
        switch lfoWave {
        case 0: value = sineOfCycle(ph)
        case 2: value = ph < 0.5 ? 1.0 : -1.0
        case 3: value = 1.0 - 2.0 * ph
        default: value = ph < skew ? -1 + 2 * ph / skew : 1 - 2 * (ph - skew) / (1 - skew)
        }
        return value * lfoFadeGain
    }

    @inline(__always)
    private func isPatched(_ jack: MS26Jack) -> Bool {
        patchedInputs & ((1 as UInt64) << UInt64(jack.rawValue)) != 0
    }

    /// What the cords in an input jack add up to at control rate: each source's latest value
    /// times the cord's depth. Into an audio-rate destination (PWM, DRIVE, AMP, PAN) the cords
    /// from audio-rate sources are left out: `MS26VoiceLanes` adds those on every sample.
    @inline(__always)
    private func cords(_ jack: MS26Jack) -> Double {
        if patchedInputs & ((1 as UInt64) << UInt64(jack.rawValue)) == 0 { return 0 }
        let row = jack.rawValue &* PanelRouting.cordsPerInput
        let audioDestination = MS26AudioCords.isAudioDestination(jack.rawValue)
        var sum = 0.0
        var slot = 0
        while slot < PanelRouting.cordsPerInput {
            let source = routing.sources[row &+ slot]
            if source < 0 { break }
            if !audioDestination || !MS26AudioCords.isAudioSource(source) {
                sum += outputs[source] * routing.amounts[row &+ slot]
            }
            slot &+= 1
        }
        return sum
    }

    @inline(__always)
    private static func ramp(_ value: inout MS26Lanes, _ step: inout MS26Lanes, _ lane: Int,
                             _ now: inout Float, _ target: Float, _ perSample: Float) {
        value[lane] = now
        step[lane] = (target - now) * perSample
        now = target
    }

    /// One control stretch of `frames` samples (normally `MS26VoiceLanes.subBlock`): envelopes,
    /// LFO, glide, patch cords, pitch and filters move on, and lane `lane` of `group` gets this
    /// stretch's controls.
    mutating func controlTick(_ frames: Int, _ group: inout MS26LaneGroup, _ lane: Int) {
        let n = Double(frames)
        if frames != smoothFrames {
            smoothFrames = frames
            smoothStretch = 1.0 - exp(-n / max(1.0, MS26ControlGlide.seconds * sampleRate))
        }
        advanceSmoothing(smoothStretch)
        let keyGate = keyboardGate

        // FOLLOW's GATE switch: while the key is held, each time the sound swells back past
        // THRESHOLD, ENV 1 and ENV 2 start again. The note's own first swell doesn't count.
        if espProcessingEnabled {
            var listen = group.listen[lane]
            var follow = group.follow[lane]
            if !keyGate && listen < 0.000_001 { listen = 0 }
            if listen == 0 && follow < 0.000_01 { follow = 0 }      // settle, so the voice can go quiet
            group.listen[lane] = listen
            group.follow[lane] = follow
            let envelope = Double(follow)
            let gateOpen = envelope > espThreshold
            if followGateOn && keyGate {
                if restrikeStage == 0 {
                    if gateOpen { restrikeStage = 1 }
                } else if restrikeStage == 1 {
                    if envelope < espThreshold * 0.7 { restrikeStage = 2 }
                } else if gateOpen {
                    restrikeStage = 1
                    startLFOCycleForNote()
                    strikeEnvelopes()
                }
            } else {
                restrikeStage = 0
            }
        } else {
            group.listen[lane] = 0
            group.feedback[lane] = 0
            restrikeStage = 0
        }

        // ENV 2 TRIG and ENV 1 TRIG override the keyboard gate for their own envelope only.
        let gate2 = patchedTrigger ? cords(.trigger) > 0.1 : keyGate
        let gate1 = patchedEg1Trigger ? cords(.eg1Trigger) > 0.1 : keyGate
        if gate2 != previousEG2Gate {
            if gate2 { eg2.noteOn() } else { eg2.noteOff() }
            previousEG2Gate = gate2
        }
        if gate1 != previousEG1Gate {
            if gate1 { eg1.noteOn() } else { eg1.noteOff() }
            previousEG1Gate = gate1
        }
        let eg1Value = eg1.advance(frames)
        let eg2Value = eg2.advance(frames)
        let lfo = advanceLFO(frames)
        let controlNoise = controlNoiseNeeded || legacyNoiseModActive ? nextNoise() : 0
        let glidedFrequency = glidedBaseFrequency(frames)

        // Patch-bay sources, as of the end of this stretch (written through one pointer, so the
        // table is checked for shared memory once, not at every write).
        if anyOutputUsed {
            // KB: keyboard position, +/-1 = +/-2 octaves around middle C.
            let keyboardCV = usesKeyboardCV ? clamp(log2(maxD(1.0, currentFreqHz) / 261.625565) * 0.5, -2, 2) : 0
            let lastA = Double(group.lastA[lane]), lastB = Double(group.lastB[lane]), feedback = Double(group.feedback[lane])
            let follow = espProcessingEnabled ? clamp(Double(group.follow[lane]), 0, 1.5) * followOutput : 0
            let wheel = controlWheel, sequence = clamp(sequencePitchSemis / 12.0, -1, 1)
            let velocity = midiVelocity, aftertouch = midiAftertouch, random = randomHeld
            outputs.withUnsafeMutableBufferPointer { o in
                o[MS26Jack.mgTriangle.rawValue] = lfo
                o[MS26Jack.eg1Out.rawValue] = eg1Value
                o[MS26Jack.eg2Out.rawValue] = eg2Value
                o[MS26Jack.keyboardTrigger.rawValue] = keyGate ? 1 : 0
                o[MS26Jack.wheel.rawValue] = wheel
                o[MS26Jack.keyboardCV.rawValue] = keyboardCV
                o[MS26Jack.seqCV.rawValue] = sequence
                o[MS26Jack.velocityOut.rawValue] = velocity
                o[MS26Jack.aftertouchOut.rawValue] = aftertouch
                o[MS26Jack.randomOut.rawValue] = random
                o[MS26Jack.whiteNoise.rawValue] = controlNoise
                o[MS26Jack.oscAOut.rawValue] = lastA
                o[MS26Jack.oscBOut.rawValue] = lastB
                o[MS26Jack.espAmp.rawValue] = feedback
                o[MS26Jack.espEnvelope.rawValue] = follow
            }
        }

        @inline(__always) func legacyModulation(_ dest: Int) -> Double {
            if !legacyPatchActive { return 0.0 }
            return patch[dest] * eg1Value + patch[4 + dest] * lfo + patch[8 + dest] * controlNoise + patch[12 + dest] * eg2Value
        }
        let total = clamp(lfo + sequenceMotion, -1, 1)
        // MOD wheel vibrato, unless a cord takes the wheel somewhere else.
        let wheelVibrato = usesWheel ? 0 : lfo * midiModWheel * (Self.modWheelVibratoSemitones / Self.maxPitchModSemitones)
        let fm = total * fmMG + eg2Value * fmEG + wheelVibrato

        // Pitch.
        let tunedBase = tunedFrequency(glidedFrequency, bend: midiPitchBendSemis)
        let pitch1 = clamp((legacyModulation(0) + fm + cords(.pitchA)) * Self.maxPitchModSemitones, -96, 96)
        let pitch2 = clamp((legacyModulation(1) + fm + cords(.pitchB)) * Self.maxPitchModSemitones + vco2DetuneSemis, -96, 96)
        let dt1 = Float(clamp(tunedBase * fastExp2(vco1Octave + pitch1 / 12) / sampleRate, 0.000001, 0.5))
        let dt2 = Float(clamp(tunedBase * fastExp2(vco2Octave + pitch2 / 12) / sampleRate, 0.000001, 0.5))
        group.dt1[lane] = dt1
        group.dt2[lane] = dt2
        group.inverseDt1[lane] = 1 / dt1
        group.inverseDt2[lane] = 1 / dt2

        // Filters. ENV AMT always works: ENV 2 opens the filter upward from the CUTOFF knob, like
        // a semi-modular; a cord in HP / LP CUTOFF adds its own movement on top.
        let envelopeOctaves = eg2Value * Self.envelopeFilterOctaves
        let hpMod = clamp((legacyModulation(2) + total * hpfMG + cords(.hpf)) * Self.maxFilterModOctaves + envelopeOctaves * hpfEG + cachedKeyTrackOctaves, -12, 12)
        let lpMod = clamp((legacyModulation(3) + total * lpfMG + cords(.lpf)) * Self.maxFilterModOctaves + envelopeOctaves * lpfEG + cachedKeyTrackOctaves + midiAftertouch * 1.25 + sequenceFilterMod * 4.0, -12, 12)
        hpCoefficients.update(cutoffHz: smHPF * fastExp2(hpMod), resonance: smHPk + cords(.hpRes), sampleRate: sampleRate)
        lpCoefficients.update(cutoffHz: smLPF * fastExp2(lpMod), resonance: smLPk + cords(.lpRes), sampleRate: sampleRate)

        // PWM, DRIVE, AMP (ENV 1 drives the amplifier; AMP on the patch router adds to it), PAN.
        let pwA = vco1PulseWidth + pwmModulation(source: vco1PWMSource, lfo: lfo, envelope: eg2Value) * vco1PWMAmount * pwmAmountDepth + cords(.pwmA) * 0.45
        let pwmBBase = vco2Wave.rawValue == 4 ? 0.15 : vco2PulseWidth
        let pwB = pwmBBase + pwmModulation(source: vco2PWMSource, lfo: lfo, envelope: eg2Value) * vco2PWMAmount * pwmAmountDepth + cords(.pwmB) * 0.45
        let drive = smDrive + cords(.driveIn)
        let amp = maxD(smInit, eg1Value) + cords(.initialGain)
        let pan = patchedPanIn ? cords(.panIn) : 0

        if !primed {
            // A clean start: begin every control where it is, except AMP, which rises from 0.
            primed = true
            nowPWA = Float(pwA); nowPWB = Float(pwB); nowDrive = Float(drive); nowPan = Float(pan)
            nowHPG = hpCoefficients.g; nowHPA1 = hpCoefficients.a1; nowHPA2 = hpCoefficients.a2
            nowLPG = lpCoefficients.g; nowLPA1 = lpCoefficients.a1; nowLPA2 = lpCoefficients.a2
        }
        if fineControl || legacyNoiseModActive {
            // Sampled sound in the cutoff: step there, as the per-sample engine did.
            nowHPG = hpCoefficients.g; nowHPA1 = hpCoefficients.a1; nowHPA2 = hpCoefficients.a2
            nowLPG = lpCoefficients.g; nowLPA1 = lpCoefficients.a1; nowLPA2 = lpCoefficients.a2
        }
        let perSample = 1 / Float(frames)
        let driveWas = nowDrive
        Self.ramp(&group.pwA, &group.pwAStep, lane, &nowPWA, Float(pwA), perSample)
        Self.ramp(&group.pwB, &group.pwBStep, lane, &nowPWB, Float(pwB), perSample)
        Self.ramp(&group.drive, &group.driveStep, lane, &nowDrive, Float(drive), perSample)
        Self.ramp(&group.amp, &group.ampStep, lane, &nowAmp, Float(amp), perSample)
        Self.ramp(&group.pan, &group.panStep, lane, &nowPan, Float(pan), perSample)
        Self.ramp(&group.hpG, &group.hpGStep, lane, &nowHPG, hpCoefficients.g, perSample)
        Self.ramp(&group.hpA1, &group.hpA1Step, lane, &nowHPA1, hpCoefficients.a1, perSample)
        Self.ramp(&group.hpA2, &group.hpA2Step, lane, &nowHPA2, hpCoefficients.a2, perSample)
        Self.ramp(&group.lpG, &group.lpGStep, lane, &nowLPG, lpCoefficients.g, perSample)
        Self.ramp(&group.lpA1, &group.lpA1Step, lane, &nowLPA1, lpCoefficients.a1, perSample)
        Self.ramp(&group.lpA2, &group.lpA2Step, lane, &nowLPA2, lpCoefficients.a2, perSample)
        group.hpK[lane] = hpCoefficients.k
        group.hpDrive[lane] = hpCoefficients.drive
        group.hpOut[lane] = hpCoefficients.outputGain
        group.lpK[lane] = lpCoefficients.k
        group.lpDrive[lane] = lpCoefficients.drive
        group.lpOut[lane] = lpCoefficients.outputGain
        group.level1[lane] = Float(smV1)
        group.level2[lane] = Float(smV2)
        group.ringLevel[lane] = Float(smRing)
        group.noiseLevel[lane] = Float(smNoise)
        group.gain[lane] = Float(smMaster * midiVelocity * 0.45)
        if driveWas > 0.001 || nowDrive > 0.001 || audioCords.amounts[8] != 0 || audioCords.amounts[9] != 0
            || audioCords.amounts[10] != 0 || audioCords.amounts[11] != 0 { group.driveOn = true }
        if noiseAlwaysNeeded || smNoise > 0.0001 { group.noiseOn = true }

        // FOLLOW / EXT IN: this note's own sound, after the filter and amplifier.
        if espProcessingEnabled {
            group.espOn = true
            group.extLevel[lane] = Float(extLevel)
            group.velocity[lane] = Float(midiVelocity)
            group.listenTarget[lane] = keyGate ? 1 : 0
            group.listenGlide[lane] = Float(followListenGlide)
            group.espGain[lane] = Float(espGain)
            // SENSITIVITY scales how strongly the follower reacts to the input.
            group.followScale[lane] = Float(0.25 + followSensitivity * 3.75)
            group.followAttack[lane] = Float(espAttackCoeff)
            group.followRelease[lane] = Float(espReleaseCoeff)
        } else {
            group.extLevel[lane] = 0
            group.listenTarget[lane] = 0
        }

        // Steal fade: a straight line down to silence over `fadeLength` samples.
        if fadeFrames >= 0 {
            group.fadeOn = true
            let length = Float(fadeLength)
            let was = Float(fadeFrames) / length
            fadeFrames = fadeFrames > frames ? fadeFrames - frames : 0
            group.fade[lane] = was
            group.fadeStep[lane] = (Float(fadeFrames) / length - was) * perSample
        } else {
            group.fade[lane] = 1
            group.fadeStep[lane] = 0
        }
        active = keyGate || gate1 || gate2 || clamp(amp, 0, 1) > 0.0001
    }

    /// Lends this voice's audio-rate state and audio-rate cords to lane `lane` of `group`.
    mutating func gather(into group: inout MS26LaneGroup, lane: Int) {
        sounded = true
        group.phase1[lane] = phase1
        group.phase2[lane] = phase2
        group.hp1[lane] = highState1
        group.hp2[lane] = highState2
        group.lp1[lane] = lowState1
        group.lp2[lane] = lowState2
        group.lastA[lane] = lastA
        group.lastB[lane] = lastB
        group.noise[lane] = laneNoise
        group.feedback[lane] = followFeedback
        group.listen[lane] = followListen
        group.follow[lane] = Float(espEnvelope)
        group.peak[lane] = Float(followInputPeak)
        let a = audioCords.amounts
        if routingActive && audioCords.any {
            group.cordsOn = true
            group.cords.pwmA.0[lane] = a[0]; group.cords.pwmA.1[lane] = a[1]; group.cords.pwmA.2[lane] = a[2]; group.cords.pwmA.3[lane] = a[3]
            group.cords.pwmB.0[lane] = a[4]; group.cords.pwmB.1[lane] = a[5]; group.cords.pwmB.2[lane] = a[6]; group.cords.pwmB.3[lane] = a[7]
            group.cords.drive.0[lane] = a[8]; group.cords.drive.1[lane] = a[9]; group.cords.drive.2[lane] = a[10]; group.cords.drive.3[lane] = a[11]
            group.cords.amp.0[lane] = a[12]; group.cords.amp.1[lane] = a[13]; group.cords.amp.2[lane] = a[14]; group.cords.amp.3[lane] = a[15]
            group.cords.pan.0[lane] = a[16]; group.cords.pan.1[lane] = a[17]; group.cords.pan.2[lane] = a[18]; group.cords.pan.3[lane] = a[19]
        }
    }

    /// Takes this voice's audio-rate state back from lane `lane` of `group`.
    mutating func scatter(from group: MS26LaneGroup, lane: Int) {
        phase1 = group.phase1[lane]
        phase2 = group.phase2[lane]
        highState1 = group.hp1[lane]
        highState2 = group.hp2[lane]
        lowState1 = group.lp1[lane]
        lowState2 = group.lp2[lane]
        if !(highState1 + highState2 + lowState1 + lowState2).isFinite {
            highState1 = 0; highState2 = 0; lowState1 = 0; lowState2 = 0
        }
        lastA = group.lastA[lane]
        lastB = group.lastB[lane]
        laneNoise = group.noise[lane]
        followFeedback = group.feedback[lane]
        followListen = group.listen[lane]
        espEnvelope = Double(group.follow[lane])
        followInputPeak = Double(group.peak[lane])
    }

    /// Renders frames `start..<end` of this voice alone and adds them into `left` / `right`.
    /// (MS26VoiceBank renders its voices four at a time.)
    mutating func renderBlock(start: Int, end: Int, panPatched: Bool,
                              left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>) {
        withUnsafeMutablePointer(to: &self) { me in
            var list = me
            withUnsafePointer(to: &list) { voices in
                MS26VoiceLanes.render(voices, count: 1, start: start, end: end, panPatched: panPatched, left: left, right: right)
            }
        }
    }
}
