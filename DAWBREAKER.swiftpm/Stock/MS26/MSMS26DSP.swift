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
    ///   1 = 0.7.7: ENV AMT opens the filter upward from the CUTOFF knob (like the MS-20), and a
    ///       cord in LP / HP CUTOFF adds to it. `PanelPresetMigration` converts older presets so
    ///       they sound exactly as they did.
    ///   2 = 0.7.9: no microphone. FOLLOW and EXT IN listen to the synth itself (like an MS-20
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
private enum MS26WavetableBank {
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

    /// The same tables as plain memory, so reading them is cheap in unoptimised builds.
    static let arcSamples = pointer(to: arc)
    static let edgeSamples = pointer(to: edge)

    private static func pointer(to table: [Double]) -> UnsafePointer<Double> {
        let memory = UnsafeMutablePointer<Double>.allocate(capacity: table.count)   // kept for the app's lifetime
        for index in 0..<table.count { memory[index] = table[index] }
        return UnsafePointer(memory)
    }

    @inline(__always)
    static func sample(_ table: UnsafePointer<Double>, phase: Double) -> Double {
        let position = phase * 256.0                 // phase is 0..<1: truncation is floor
        let whole = Int(position)
        let index0 = whole & 255
        let index1 = (index0 + 1) & 255
        let fraction = position - Double(whole)
        return table[index0] + (table[index1] - table[index0]) * fraction
    }
}

/// Force the tiny tables to initialize before the realtime audio callback starts.
func prewarmMS26Wavetables() {
    _ = MS26WavetableBank.arcSamples[0]
    _ = MS26WavetableBank.edgeSamples[0]
}

// MARK: - Speed in Swift Playgrounds
//
// Swift Playgrounds builds the app without optimisation. In that build every call to a generic
// standard-library function (min, max, abs, integer shifts, Array subscripts) is a slow
// out-of-line call, and the voice makes dozens of them per sample. The helpers below give
// exactly the same results as min / max / abs with plain comparisons, and the patch-bay path
// reads its tables through pointers fetched once per block. bench/ checks on every change that
// the voice still produces the same samples as 0.7.7, bit for bit.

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

/// Same result as `min(x, y)` for Int.
@inline(__always)
private func minI(_ x: Int, _ y: Int) -> Int { y < x ? y : x }

@inline(__always)
private func fastTanh(_ x: Double) -> Double {
    if x < -3.0 { return -1.0 }
    if x > 3.0 { return 1.0 }
    let x2 = x * x
    return x * (27.0 + x2) / (27.0 + 9.0 * x2)
}

/// sin(2π · phase) for a phase in 0..<1, within 4e-6 of `sin` (about -108 dB) at a fraction of
/// its cost: the phase is folded onto a quarter wave and an odd polynomial does the rest. The LFO
/// runs it for every voice on every sample.
@inline(__always)
private func sineOfCycle(_ phase: Double) -> Double {
    var u = 0.5 - phase                       // sin(2π·phase) = sin(2π·(0.5 - phase))
    if u > 0.25 { u = 0.5 - u } else if u < -0.25 { u = -0.5 - u }
    let x = 2.0 * Double.pi * u
    let x2 = x * x
    return x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 * (1.0 / 362_880.0)))))
}

@inline(__always)
private func polyBLEP(_ t: Double, _ dt: Double) -> Double {
    if t < dt {
        let x = t / dt
        return x + x - x * x - 1.0
    }
    if t > 1.0 - dt {
        let x = (t - 1.0) / dt
        return x * x + x + x + 1.0
    }
    return 0.0
}

/// Rounds a corner (a sudden change of slope) over the two samples around it, the way polyBLEP
/// rounds a jump. Without it the triangle's sharp corners fold high harmonics back down as a
/// faint hiss on high notes.
@inline(__always)
private func polyBLAMP(_ t: Double, _ dt: Double) -> Double {
    if t < dt {
        let x = t / dt - 1.0
        return -x * x * x / 3.0
    }
    if t > 1.0 - dt {
        let x = (t - 1.0) / dt + 1.0
        return x * x * x / 3.0
    }
    return 0.0
}

struct Oscillator {
    var phase = 0.0
    var sampleRate = 44_100.0
    /// PW also shapes the saw and the wavetables (parameter `pwShapesAllWaves`).
    var shapesEveryWave = false
    /// Phase step per sample: set by `tune(_:)` at the control rate, not worked out per sample.
    private var dt = 440.0 / 44_100.0
    /// The wavetables, held here so a sample never goes through the tables' one-time setup check.
    private let arcTable = MS26WavetableBank.arcSamples
    private let edgeTable = MS26WavetableBank.edgeSamples

    /// PW on a saw or wavetable: the first part of the cycle (up to PW) plays the first half of
    /// the wave, the rest plays the second half. PW 50% is the plain wave, exactly; moving PW
    /// (or PWM) squeezes one half and stretches the other, a pulse-width-style movement for
    /// waves that have no pulse. Costs one comparison and one division per sample.
    @inline(__always)
    private func warped(_ phase: Double, _ pulseWidth: Double) -> Double {
        if !shapesEveryWave || pulseWidth == 0.5 { return phase }
        let pw = pulseWidth < 0.05 ? 0.05 : (pulseWidth > 0.95 ? 0.95 : pulseWidth)
        return phase < pw ? phase * 0.5 / pw : 0.5 + (phase - pw) * 0.5 / (1.0 - pw)
    }

    /// Back to where a new oscillator starts (the sample rate stays).
    mutating func restart() {
        phase = 0
    }

    /// The pitch for the next samples (the voice calls this on each control tick).
    @inline(__always)
    mutating func tune(_ freqHz: Double) {
        dt = clamp(freqHz / sampleRate, 0.000001, 0.5)
    }

    @inline(__always)
    mutating func render(wave: OscWave, pulseWidth: Double) -> Double {
        let dt = self.dt
        phase += dt
        if phase >= 1.0 { phase -= 1.0 }

        switch wave {
        case .saw:
            var value = 2.0 * warped(phase, pulseWidth) - 1.0
            value -= polyBLEP(phase, dt)
            return value

        case .square:
            let pw = clamp(pulseWidth, 0.05, 0.95)
            var value = phase < pw ? 1.0 : -1.0
            value += polyBLEP(phase, dt)
            var shifted = phase - pw
            if shifted < 0.0 { shifted += 1.0 }
            value -= polyBLEP(shifted, dt)
            return value

        case .triangle:
            // Drawn directly: up from -1 to +1 over the first PW of the cycle, back down over the
            // rest. PW 50% is the plain triangle; lower PW leans it toward a falling ramp, higher
            // toward a rising ramp, always at the same level, and PWM moves it smoothly.
            //
            // (Before 0.8.4 it was a pulse wave run through a leaky integrator. Any PW away from
            // 50% made that drift onto its limit and stick there, which is silence, and every new
            // note started off-centre with a thump.)
            let pw = clamp(pulseWidth, 0.05, 0.95)
            let up = 1.0 / pw
            let down = 1.0 / (1.0 - pw)
            var value = phase < pw ? 2.0 * phase * up - 1.0 : 1.0 - 2.0 * (phase - pw) * down
            var shifted = phase - pw
            if shifted < 0.0 { shifted += 1.0 }
            // The slope turns by 2 / (PW x (1 - PW)) at each corner; polyBLAMP rounds both.
            value += up * down * dt * (polyBLAMP(phase, dt) - polyBLAMP(shifted, dt))
            return value

        case .arcTable:
            return MS26WavetableBank.sample(arcTable, phase: warped(phase, pulseWidth))

        case .edgeTable:
            return MS26WavetableBank.sample(edgeTable, phase: warped(phase, pulseWidth))
        }
    }
}

struct MS26FilterStage {
    var sampleRate = 44_100.0
    var ic1 = 0.0
    var ic2 = 0.0

    // Coefficients are cached. In older builds tan() and the SVF coefficient
    // math ran for every filter, voice and sample even when cutoff did not move.
    private var cachedCutoff = -1.0
    private var cachedResonance = -1.0
    private var cachedA1 = 1.0
    private var cachedA2 = 0.0
    private var cachedG = 0.0
    private var cachedK = 2.0
    private var cachedOutputGain = 1.0

    mutating func setSampleRate(_ value: Double) {
        sampleRate = value
        cachedCutoff = -1
        cachedResonance = -1
    }

    @inline(__always)
    mutating func prepareCoefficients(cutoffHz: Double, resonance: Double) {
        let cutoff = clamp(cutoffHz, 20.0, sampleRate * 0.45)
        let res = clamp(resonance, 0.0, 0.995)
        if (cutoff - cachedCutoff).magnitude < 0.0001 && (res - cachedResonance).magnitude < 0.000001 { return }
        cachedCutoff = cutoff
        cachedResonance = res
        cachedG = tan(Double.pi * cutoff / sampleRate)
        cachedK = 2.0 - 2.0 * res
        cachedOutputGain = 1.0 / (1.0 + res * 0.5)
        cachedA1 = 1.0 / (1.0 + cachedG * (cachedG + cachedK))
        cachedA2 = cachedG * cachedA1
    }

    @inline(__always)
    mutating func process(input: Double, cutoffHz: Double, resonance: Double, lowpass: Bool) -> Double {
        prepareCoefficients(cutoffHz: cutoffHz, resonance: resonance)
        return processPrepared(input: input, lowpass: lowpass)
    }

    @inline(__always)
    mutating func processPrepared(input: Double, lowpass: Bool) -> Double {
        let v1 = cachedA1 * ic1 + cachedA2 * (input - ic2)
        let v2 = ic2 + cachedG * v1
        let hp = input - cachedK * v1 - v2
        let lp = v2
        ic1 = v1
        ic2 = lp
        let output = lowpass ? lp : hp
        return fastTanh(output * (1.0 + cachedResonance * 1.5)) * cachedOutputGain
    }

    mutating func reset() {
        ic1 = 0.0
        ic2 = 0.0
    }

    /// Back to exactly how a new filter starts (the sample rate stays).
    mutating func restart() {
        ic1 = 0.0
        ic2 = 0.0
        cachedCutoff = -1.0
        cachedResonance = -1.0
        cachedA1 = 1.0
        cachedA2 = 0.0
        cachedG = 0.0
        cachedK = 2.0
        cachedOutputGain = 1.0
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
    /// Turning SUSTAIN while a note is held glides the level over ~5 ms instead of stepping
    /// (a step in the amp level is an audible click).
    private var sustainGlide = 1.0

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
        sustainGlide = 1.0 - exp(-1.0 / max(1.0, 0.005 * sampleRate))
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

    @inline(__always)
    mutating func render() -> Double {
        if holdRemaining >= 0 {
            holdRemaining -= 1
            if holdRemaining <= 0 { holdRemaining = -1; stage = .release }
        }

        switch stage {
        case .delay:
            delayRemaining -= 1
            level = 0
            if delayRemaining <= 0 { stage = .attack }
        case .attack:
            level += attackRate
            if level >= 1.0 { level = 1.0; stage = .decay }
        case .decay:
            level -= decayRate
            if level <= sustain {
                level = sustain
                if loopEnabled || triggerMode { stage = .release }
                else { stage = .sustain }
            }
        case .sustain:
            // SUS TIME: below HOLD the held level fades out, reaching 1% after that many seconds.
            if sustainFadeRate > 0 { level -= level * sustainFadeRate } else { level += (sustain - level) * sustainGlide }
            if loopEnabled { stage = .release }
        case .release:
            level -= releaseRate
            if level <= 0.0 {
                level = 0.0
                if loopEnabled && gateHeld { stage = .attack }
                else { stage = .idle }
            }
        case .idle:
            level = 0.0
        }
        return level
    }
}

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
    var hpf = MS26FilterStage()
    var lpf = MS26FilterStage()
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
    var masterVolume = 0.8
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
    private var oscBNeededByCord = false
    /// Bit n is 1 when input jack n has a cord in it. Checking one bit is much cheaper than
    /// looking the jack up in the routing table, and most inputs are empty most of the time.
    private var patchedInputs: UInt64 = 0
    /// Bit n is 1 when output jack n feeds at least one cord. Outputs nobody listens to are
    /// not computed or stored, which skips most of the per-sample patch-bay work.
    private var usedOutputs: UInt64 = 0
    // The same answers as the bits above, worked out once per cord change, so the per-sample
    // path reads a plain Bool instead of shifting bits (slow in unoptimised builds).
    private var anyOutputUsed = false
    private var usesAftertouchOut = false, usesEg1Out = false, usesEg1Reverse = false, usesEg2Out = false, usesEg2Reverse = false
    private var usesEspAmp = false, usesEspBand = false, usesEspCV = false, usesEspEnvelope = false, usesEspTrigger = false
    private var usesKeyboardCV = false, usesKeyboardTrigger = false, usesMgPulse = false, usesMgTriangle = false, usesOscAOut = false
    private var usesPhones = false, usesPinkNoise = false, usesRandomOut = false, usesSeqCV = false, usesShOut = false
    private var usesSignalOut = false, usesSwitch = false, usesVcaOut = false, usesVelocityOut = false, usesWheel = false
    private var usesWhiteNoise = false
    private var patchedPanIn = false, patchedVco12CV = false, patchedVco2CV = false
    var routingActive = false
    var outputs = Array(repeating: 0.0, count: MS26Jack.allCases.count)
    var mgShape = 0.5
    var fmMG = 0.0, fmEG = 0.0, hpfMG = 0.0, hpfEG = 0.0, lpfMG = 0.0, lpfEG = 0.0
    var vco1Noise = false, vco2Ring = false
    var legacyNoiseModActive = false
    var legacyPatchActive = false
    var physicalNoiseOutputNeeded = false
    var pinkNoiseOutputNeeded = false
    var keyboardGate = false
    var previousEG1Gate = false, previousEG2Gate = false
    var previousSHClock = false
    var sampleHeld = 0.0
    var pink1 = 0.0, pink2 = 0.0, pink3 = 0.0
    var controlWheel = 0.0
    var momentarySwitch = false
    var espGain = 1.0, espLow = 40.0, espHigh = 8000.0, espAdjust = 0.0, espThreshold = 0.15
    var espAttack = 0.006, espRelease = 0.18
    var espAttackCoeff = 0.003, espReleaseCoeff = 0.00012
    var espHPF = MS26FilterStage(), espLPF = MS26FilterStage()
    var espEnvelope = 0.0, espPitch = 0.0, espPrevious = 0.0
    var espPeriod = 0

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
    // FOLLOW listens to this voice's own sound, the way an MS-20 player patches the output back
    // into the ESP. It listens only while the note is held (`followListen` glides 0...1 over
    // ~5 ms), so nothing the follower drives can keep a note going after the key is let go.
    private var followListen = 0.0
    private var followListenGlide = 1.0 - exp(-1.0 / (0.005 * 44_100.0))
    /// Last EXT IN sample (the voice's own sound through INPUT GAIN), fed back into the filter by
    /// the EXT IN knob one sample later.
    private var followFeedback = 0.0
    /// GATE switch: 0 = waiting for the note's own first swell, 1 = above THRESHOLD,
    /// 2 = dipped below it (the next swell starts the envelopes again).
    private var restrikeStage = 0
    /// Loudest EXT IN sample since the meter last asked (INPUT LEVEL lamps).
    var followInputPeak = 0.0
    /// -1 (left) ... +1 (right). Read by the host after each sample when PAN is patched.
    var panPosition = 0.0

    // Expanded MS26 performance controls.
    var eg1Loop = false
    var eg1TriggerMode = false
    var eg2Snappy = false
    var sequencePitchSemis = 0.0
    var sequenceFilterMod = 0.0
    var sequenceMotion = 0.0
    /// FOLLOW is in use (a cord from EXT IN or FOLLOW, the GATE switch, or EXT IN turned up).
    var espProcessingEnabled = false

    // Expensive exponential pitch/filter transforms are updated at a reduced control rate.
    // Oscillators and filters still render every sample.
    private var controlCounter = 0
    private var cachedHPFCutoff = 40.0
    private var cachedLPFCutoff = 4_000.0
    private var cachedKeyTrackOctaves = 0.0
    /// 2^(tune / 12) for the last MASTER TUNE + bend + sequencer pitch: they rarely move, so the
    /// control tick reuses it instead of raising 2 to a power again.
    private var cachedTuneSemis = 0.0
    private var cachedTuneRatio = 1.0

    // De-zipper: levels, cutoffs and resonance glide to new values over a few milliseconds
    // at control rate. A preset change or a fast knob move no longer jumps the filter or
    // the VCA in one sample, which is what made switching presets crackle.
    private var smHPF = 40.0, smLPF = 4_000.0, smHPk = 0.0, smLPk = 0.0
    private var smV1 = 0.8, smV2 = 0.7, smMaster = 0.8, smNoise = 0.0, smRing = 0.0
    private var smInit = 0.0, smDrive = 0.0
    private var smoothK8 = 0.03, smoothK16 = 0.06

    // Performance MIDI state. These are intentionally not stored in presets.
    var midiVelocity = 1.0
    var midiPitchBendSemis = 0.0
    var midiModWheel = 0.0
    var midiAftertouch = 0.0
    var active = false
    /// The voice has sounded since it last started clean. A voice that never rendered a sample
    /// can be reused at once; one that has needs a short fade-out (see MS26VoiceBank).
    private(set) var sounded = false
    // What the noise source and VCO 2 need, apart from the gliding levels: worked out once per
    // block in `prepareForRenderBlock`, not per sample.
    private var noiseAlwaysNeeded = false
    private var oscillator2AlwaysNeeded = false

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
        usedOutputs = used
        oscBNeededByCord = used & ((1 as UInt64) << UInt64(MS26Jack.oscBOut.rawValue)) != 0
        anyOutputUsed = used != 0
        usesAftertouchOut = uses(.aftertouchOut)
        usesEg1Out = uses(.eg1Out)
        usesEg1Reverse = uses(.eg1Reverse)
        usesEg2Out = uses(.eg2Out)
        usesEg2Reverse = uses(.eg2Reverse)
        usesEspAmp = uses(.espAmp)
        usesEspBand = uses(.espBand)
        usesEspCV = uses(.espCV)
        usesEspEnvelope = uses(.espEnvelope)
        usesEspTrigger = uses(.espTrigger)
        usesKeyboardCV = uses(.keyboardCV)
        usesKeyboardTrigger = uses(.keyboardTrigger)
        usesMgPulse = uses(.mgPulse)
        usesMgTriangle = uses(.mgTriangle)
        usesOscAOut = uses(.oscAOut)
        usesPhones = uses(.phones)
        usesPinkNoise = uses(.pinkNoise)
        usesRandomOut = uses(.randomOut)
        usesSeqCV = uses(.seqCV)
        usesShOut = uses(.shOut)
        usesSignalOut = uses(.signalOut)
        usesSwitch = uses(.switch)
        usesVcaOut = uses(.vcaOut)
        usesVelocityOut = uses(.velocityOut)
        usesWheel = uses(.wheel)
        usesWhiteNoise = uses(.whiteNoise)
        patchedPanIn = isPatched(.panIn)
        patchedVco12CV = isPatched(.vco12CV)
        patchedVco2CV = isPatched(.vco2CV)
    }

    @inline(__always)
    private func uses(_ jack: MS26Jack) -> Bool {
        usedOutputs & ((1 as UInt64) << UInt64(jack.rawValue)) != 0
    }

    /// Puts every moving part back where a brand-new voice starts (oscillator phases, filter
    /// memory, envelopes, LFO, noise, glide, smoothing), keeping the sample rate, knob values and
    /// cords. Allocates nothing, so the audio thread can reuse a voice for a new note instead of
    /// the screen building one. Follow it with `apply(parameters:)` and `setRouting(_:)`, as for
    /// a new voice; the bench and self-test check the result is identical to a new voice.
    mutating func restartClean() {
        vco1.restart()
        vco2.restart()
        hpf.restart()
        lpf.restart()
        espHPF.restart()
        espLPF.restart()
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
        previousSHClock = false
        sampleHeld = 0
        pink1 = 0
        pink2 = 0
        pink3 = 0
        espEnvelope = 0
        espPitch = 0
        espPrevious = 0
        espPeriod = 0
        lfoFadeGain = 1
        randomHeld = 0
        followListen = 0
        followFeedback = 0
        restrikeStage = 0
        followInputPeak = 0
        panPosition = 0
        controlCounter = 0
        vco1.tune(440)
        vco2.tune(440)
        cachedHPFCutoff = 40
        cachedLPFCutoff = 4_000
        cachedKeyTrackOctaves = 0
        cachedTuneSemis = 0
        cachedTuneRatio = 1
        smHPF = 40; smLPF = 4_000; smHPk = 0; smLPk = 0
        smV1 = 0.8; smV2 = 0.7; smMaster = 0.8; smNoise = 0; smRing = 0
        smInit = 0; smDrive = 0
        midiVelocity = 1
        active = false
        sounded = false
    }

    mutating func setSampleRate(_ value: Double) {
        sampleRate = value
        vco1.sampleRate = value
        vco2.sampleRate = value
        hpf.setSampleRate(value)
        lpf.setSampleRate(value)
        eg1.setSampleRate(value)
        eg2.setSampleRate(value)
        espHPF.setSampleRate(value)
        espLPF.setSampleRate(value)
        controlCounter = 0
        lfoFadeStep = lfoFade > 0.001 ? 1.0 / (lfoFade * value) : 1.0
        // ~5 ms time constant.
        smoothK8 = 1.0 - exp(-8.0 / max(1.0, 0.005 * value))
        smoothK16 = 1.0 - exp(-16.0 / max(1.0, 0.005 * value))
        followListenGlide = 1.0 - exp(-1.0 / max(1.0, 0.005 * value))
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
        espGain = Double(parameters[53]); espLow = Double(parameters[54]); espHigh = Double(parameters[55])
        espAdjust = Double(parameters[56]); espThreshold = Double(parameters[57])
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
        noiseAlwaysNeeded = vco1Noise || noiseLevel > 0.0001 || legacyNoiseModActive || physicalNoiseOutputNeeded || pinkNoiseOutputNeeded
        oscillator2AlwaysNeeded = vco2Level > 0.0001 || ringModDepth > 0.0001 || vco2Ring || (routingActive && oscBNeededByCord)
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
        controlCounter = 0
        restrikeStage = 0
        startLFOCycleForNote()
        strikeEnvelopes()
        active = true
    }

    /// Starts ENV 1 and ENV 2 from where they are, unless a cord in their TRIG jack owns them.
    mutating private func strikeEnvelopes() {
        if !isPatched(.trigger) { eg2.noteOn(); previousEG2Gate = true }
        if !isPatched(.eg1Trigger) { eg1.noteOn(); previousEG1Gate = true }
    }

    mutating func retuneWithoutRetrigger(freqHz: Double, velocity: Double = 1.0) {
        targetFreqHz = freqHz
        midiVelocity = clamp(velocity, 0.0, 1.0)
        keyboardGate = true
        active = true
    }

    mutating func noteOff() {
        keyboardGate = false
        if !isPatched(.trigger) { eg2.noteOff(); previousEG2Gate = false }
        if !isPatched(.eg1Trigger) { eg1.noteOff(); previousEG1Gate = false }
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
    private func patchValue(source: Int, dest: Int) -> Double {
        patch[source * 4 + dest]
    }

    @inline(__always)
    private func pwmModulation(source: Int, lfo: Double, envelope: Double) -> Double {
        switch source {
        case 1: return lfo
        case 2: return envelope * 2.0 - 1.0
        default: return 0.0
        }
    }

    /// The control tick's pitch work shared by both render paths: the glided key frequency with
    /// MASTER TUNE, bend and sequencer pitch on it, and KB TRACK's filter offset for that key.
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

    @inline(__always)
    mutating private func glidedBaseFrequency() -> Double {
        if portamentoTime <= 0.001 {
            currentFreqHz = targetFreqHz
            return currentFreqHz
        }
        let amount = minD(1.0, 24.0 / maxD(1.0, portamentoTime * sampleRate))
        currentFreqHz += (targetFreqHz - currentFreqHz) * amount
        return currentFreqHz
    }

    /// LFO with the four printed shapes: sine, triangle (with the legacy skew), square, saw.
    /// Returns (faded value, raw pulse).
    @inline(__always)
    mutating private func advanceLFO() -> (Double, Double) {
        let skew = clamp(mgShape, 0.005, 0.995)
        let ph = lfoPhase
        var value: Double
        switch lfoWave {
        case 0: value = sineOfCycle(ph)
        case 2: value = ph < 0.5 ? 1.0 : -1.0
        case 3: value = 1.0 - 2.0 * ph
        default: value = ph < skew ? -1 + 2 * ph / skew : 1 - 2 * (ph - skew) / (1 - skew)
        }
        let pulse = ph < skew ? 1.0 : -1.0
        lfoPhase += lfoRateHz / sampleRate
        if lfoPhase >= 1 {
            lfoPhase -= floor(lfoPhase)
            randomHeld = nextNoise()
        }
        if lfoFadeGain < 1 { lfoFadeGain = minD(1, lfoFadeGain + lfoFadeStep) }
        return (value * lfoFadeGain, pulse)
    }

    @inline(__always)
    private func isPatched(_ jack: MS26Jack) -> Bool {
        patchedInputs & ((1 as UInt64) << UInt64(jack.rawValue)) != 0
    }

    @inline(__always)
    private func drive(_ signal: Double, amount: Double) -> Double {
        if amount <= 0.001 { return signal }
        return fastTanh(signal * (1.0 + amount * 6.0)) * (0.92 + 0.08 / (1.0 + amount))
    }

    @inline(__always)
    mutating private func renderUnpatchedSample() -> Double {
        let (lfo, _) = advanceLFO()

        let noiseRaw = noiseAlwaysNeeded || smNoise > 0.0001 ? nextNoise() : 0.0

        let gate = keyboardGate
        if gate != previousEG2Gate {
            if gate { eg2.noteOn() } else { eg2.noteOff() }
            previousEG2Gate = gate
        }
        if gate != previousEG1Gate {
            if gate { eg1.noteOn() } else { eg1.noteOff() }
            previousEG1Gate = gate
        }

        let eg1Value = eg1.render()
        let eg2Value = eg2.render()
        let performancePitch = midiPitchBendSemis
        let glidedFrequency = glidedBaseFrequency()
        let total = clamp(lfo + sequenceMotion, -1, 1)
        // MOD wheel: LFO vibrato, deeper as the wheel goes up.
        let wheelVibrato = lfo * midiModWheel * (Self.modWheelVibratoSemitones / Self.maxPitchModSemitones)
        let fm = total * fmMG + eg2Value * fmEG + wheelVibrato
        let updateControl = controlCounter <= 0
        if updateControl {
            advanceSmoothing(smoothK16)
            let tunedBase = tunedFrequency(glidedFrequency, bend: performancePitch)
            let pitch = clamp(fm * Self.maxPitchModSemitones, -96, 96)
            vco1.tune(tunedBase * pow(2, vco1Octave + pitch / 12))
            vco2.tune(tunedBase * pow(2, vco2Octave + (pitch + vco2DetuneSemis) / 12))
        }

        let pwmA = clamp(vco1PulseWidth + pwmModulation(source: vco1PWMSource, lfo: lfo, envelope: eg2Value) * vco1PWMAmount * pwmAmountDepth, 0.05, 0.95)
        let pwmBBase = vco2Wave.rawValue == 4 ? 0.15 : vco2PulseWidth
        let pwmB = clamp(pwmBBase + pwmModulation(source: vco2PWMSource, lfo: lfo, envelope: eg2Value) * vco2PWMAmount * pwmAmountDepth, 0.05, 0.95)
        let oscillator1 = vco1.render(wave: vco1Wave, pulseWidth: pwmA)
        let oscillator2 = oscillator2AlwaysNeeded || smV2 > 0.0001 || smRing > 0.0001 ? vco2.render(wave: vco2Wave, pulseWidth: pwmB) : 0.0
        let vco1Sample = vco1Noise ? noiseRaw : oscillator1
        let vco2Sample = vco2Ring ? (oscillator1 >= 0 ? 1.0 : -1.0) * (oscillator2 >= 0 ? 1.0 : -1.0) : oscillator2
        // (EXT IN feeds back only while FOLLOW runs, which always takes the patched path.)
        let mixed = drive(smV1 * vco1Sample + smV2 * vco2Sample + smRing * oscillator1 * oscillator2 + noiseRaw * smNoise, amount: smDrive)

        if updateControl {
            // ENV AMT: ENV 2 opens the filter upward from the CUTOFF knob, like the MS-20. At
            // rest (ENV 2 at 0) the filter sits exactly where the CUTOFF knob says.
            let envelopeOctaves = eg2Value * Self.envelopeFilterOctaves
            let hpMod = clamp(total * hpfMG * Self.maxFilterModOctaves + envelopeOctaves * hpfEG + cachedKeyTrackOctaves, -12, 12)
            let lpMod = clamp(total * lpfMG * Self.maxFilterModOctaves + envelopeOctaves * lpfEG + cachedKeyTrackOctaves + midiAftertouch * 1.25 + sequenceFilterMod * 4.0, -12, 12)
            cachedHPFCutoff = smHPF * pow(2, hpMod)
            cachedLPFCutoff = smLPF * pow(2, lpMod)
            hpf.prepareCoefficients(cutoffHz: cachedHPFCutoff, resonance: smHPk)
            lpf.prepareCoefficients(cutoffHz: cachedLPFCutoff, resonance: smLPk)
            controlCounter = 15
        } else {
            controlCounter -= 1
        }

        let afterHPF = hpf.processPrepared(input: mixed, lowpass: false)
        let afterLPF = lpf.processPrepared(input: afterHPF, lowpass: true)
        // ENV 1 is the amplifier contour, exactly as printed on the faceplate.
        let amp = clamp(maxD(smInit, eg1Value), 0, 1)
        let output = afterLPF * amp * smMaster * midiVelocity * 0.45
        panPosition = 0
        active = keyboardGate || amp > 0.0001
        return output.isFinite ? clamp(output, -1, 1) : 0
    }

    /// The patch-bay path: one sample, reading cords and jack outputs through `jacks`.
    @inline(__always)
    mutating private func renderPatchedSample(_ jacks: PatchTables) -> Double {
        let (lfo, pulse) = advanceLFO()
        let noiseRaw = noiseAlwaysNeeded || smNoise > 0.0001 ? nextNoise() : 0.0
        let keyGate = keyboardGate
        // Pitch, filter and slow CV work runs once every 8 samples (the control tick).
        let updateControl = controlCounter <= 0
        if updateControl { advanceSmoothing(smoothK8) }
        // Patch-bay outputs. Each one is only worked out when a cord actually uses it.
        if anyOutputUsed {
            if usesMgTriangle { jacks.outputs[MS26Jack.mgTriangle.rawValue] = lfo }
            if usesMgPulse { jacks.outputs[MS26Jack.mgPulse.rawValue] = pulse }
            if usesWhiteNoise { jacks.outputs[MS26Jack.whiteNoise.rawValue] = noiseRaw }
            if usesPinkNoise {
                pink1 = 0.99765 * pink1 + noiseRaw * 0.099046
                pink2 = 0.963 * pink2 + noiseRaw * 0.2965164
                pink3 = 0.57 * pink3 + noiseRaw * 1.0526913
                jacks.outputs[MS26Jack.pinkNoise.rawValue] = clamp((pink1 + pink2 + pink3 + noiseRaw * 0.1848) * 0.15, -1, 1)
            }
            if usesKeyboardTrigger { jacks.outputs[MS26Jack.keyboardTrigger.rawValue] = keyGate ? 1 : 0 }
            if updateControl {
                // Slow controls only change every 8 samples.
                if usesWheel { jacks.outputs[MS26Jack.wheel.rawValue] = controlWheel }
                if usesSwitch { jacks.outputs[MS26Jack.switch.rawValue] = momentarySwitch ? 1 : 0 }
                // KB: keyboard position, +/-1 = +/-2 octaves around middle C.
                if usesKeyboardCV { jacks.outputs[MS26Jack.keyboardCV.rawValue] = clamp(log2(maxD(1.0, currentFreqHz) / 261.625565) * 0.5, -2, 2) }
                if usesSeqCV { jacks.outputs[MS26Jack.seqCV.rawValue] = clamp(sequencePitchSemis / 12.0, -1, 1) }
                if usesVelocityOut { jacks.outputs[MS26Jack.velocityOut.rawValue] = midiVelocity }
                if usesAftertouchOut { jacks.outputs[MS26Jack.aftertouchOut.rawValue] = midiAftertouch }
                if usesRandomOut { jacks.outputs[MS26Jack.randomOut.rawValue] = randomHeld }
            }
        }

        // ENV 2 TRIG and ENV 1 TRIG override the keyboard gate for their own envelope only.
        let gate2 = jacks.input(MS26Jack.trigger.rawValue, keyGate ? 1 : 0) > 0.1
        let gate1 = jacks.input(MS26Jack.eg1Trigger.rawValue, keyGate ? 1 : 0) > 0.1
        if gate2 != previousEG2Gate {
            if gate2 { eg2.noteOn() } else { eg2.noteOff() }
            previousEG2Gate = gate2
        }
        if gate1 != previousEG1Gate {
            if gate1 { eg1.noteOn() } else { eg1.noteOff() }
            previousEG1Gate = gate1
        }
        let eg1Value = eg1.render()
        let eg2Value = eg2.render()
        if anyOutputUsed {
            if usesEg1Out { jacks.outputs[MS26Jack.eg1Out.rawValue] = eg1Value }
            if usesEg2Out { jacks.outputs[MS26Jack.eg2Out.rawValue] = eg2Value }
            // The physical REV OUT jacks are positive inverted envelopes (+5V -> 0V).
            if usesEg1Reverse { jacks.outputs[MS26Jack.eg1Reverse.rawValue] = 1.0 - eg1Value }
            if usesEg2Reverse { jacks.outputs[MS26Jack.eg2Reverse.rawValue] = 1.0 - eg2Value }
            if usesShOut {
                let clock = jacks.input(MS26Jack.shClock.rawValue, 0) > 0.1
                if clock && !previousSHClock { sampleHeld = jacks.input(MS26Jack.shIn.rawValue, 0) }
                previousSHClock = clock
                jacks.outputs[MS26Jack.shOut.rawValue] = sampleHeld
            }
            if usesVcaOut {
                jacks.outputs[MS26Jack.vcaOut.rawValue] = jacks.input(MS26Jack.vcaIn.rawValue, 0) * clamp(jacks.input(MS26Jack.vcaControl.rawValue, eg1Value), 0, 1)
            }
        }

        let performancePitch = midiPitchBendSemis
        let glidedFrequency = glidedBaseFrequency()
        @inline(__always) func legacyModulation(_ dest: Int) -> Double {
            if !legacyPatchActive { return 0.0 }
            return patchValue(source: 0, dest: dest) * eg1Value +
                patchValue(source: 1, dest: dest) * lfo +
                patchValue(source: 2, dest: dest) * noiseRaw +
                patchValue(source: 3, dest: dest) * eg2Value
        }
        let total = jacks.input(MS26Jack.total.rawValue, clamp(lfo + sequenceMotion, -1, 1))
        // MOD wheel vibrato, unless a cord takes the wheel somewhere else.
        let wheelVibrato = usesWheel ? 0 : lfo * midiModWheel * (Self.modWheelVibratoSemitones / Self.maxPitchModSemitones)
        let fm = total * fmMG + jacks.input(MS26Jack.frequency.rawValue, eg2Value) * fmEG + wheelVibrato
        if updateControl {
            let tunedBase = tunedFrequency(glidedFrequency, bend: performancePitch)
            let cvBase = patchedVco12CV ? maxD(0.00001, jacks.input(MS26Jack.vco12CV.rawValue, 0)) * 261.625565 : tunedBase
            let cv2 = patchedVco2CV ? maxD(0.00001, jacks.input(MS26Jack.vco2CV.rawValue, 0)) * 261.625565 : cvBase
            let pitch1 = clamp((legacyModulation(0) + fm + jacks.input(MS26Jack.pitchA.rawValue, 0)) * Self.maxPitchModSemitones, -96, 96)
            let pitch2 = clamp((legacyModulation(1) + fm + jacks.input(MS26Jack.pitchB.rawValue, 0)) * Self.maxPitchModSemitones + vco2DetuneSemis, -96, 96)
            vco1.tune(cvBase * pow(2, vco1Octave + pitch1 / 12))
            vco2.tune(cv2 * pow(2, vco2Octave + pitch2 / 12))
        }
        let cordPWM1 = jacks.input(MS26Jack.pwmA.rawValue, 0)
        let cordPWM2 = jacks.input(MS26Jack.pwmB.rawValue, 0)
        let pwmA = clamp(vco1PulseWidth + pwmModulation(source: vco1PWMSource, lfo: lfo, envelope: eg2Value) * vco1PWMAmount * pwmAmountDepth + cordPWM1 * 0.45, 0.05, 0.95)
        let pwmBBase = vco2Wave.rawValue == 4 ? 0.15 : vco2PulseWidth
        let pwmB = clamp(pwmBBase + pwmModulation(source: vco2PWMSource, lfo: lfo, envelope: eg2Value) * vco2PWMAmount * pwmAmountDepth + cordPWM2 * 0.45, 0.05, 0.95)
        let oscillator1 = vco1.render(wave: vco1Wave, pulseWidth: pwmA)
        let oscillator2 = oscillator2AlwaysNeeded || smV2 > 0.0001 || smRing > 0.0001 ? vco2.render(wave: vco2Wave, pulseWidth: pwmB) : 0.0
        let vco1Sample = vco1Noise ? noiseRaw : oscillator1
        let vco2Sample = vco2Ring ? (oscillator1 >= 0 ? 1.0 : -1.0) * (oscillator2 >= 0 ? 1.0 : -1.0) : oscillator2
        // Feedback-style routes read the previous sample of an oscillator.
        if usesOscAOut { jacks.outputs[MS26Jack.oscAOut.rawValue] = vco1Sample }
        if oscBNeededByCord { jacks.outputs[MS26Jack.oscBOut.rawValue] = vco2Sample }
        // EXT IN (mixer): the synth's own sound, through INPUT GAIN, back into the filter. It is
        // 0 unless FOLLOW is running, and it fades out with FOLLOW's listening at note-off.
        let external = jacks.input(MS26Jack.externalSignal.rawValue, followFeedback) * extLevel
        let driveAmount = clamp(smDrive + jacks.input(MS26Jack.driveIn.rawValue, 0), 0, 1.5)
        let mixed = drive(smV1 * vco1Sample + smV2 * vco2Sample + smRing * oscillator1 * oscillator2 + noiseRaw * smNoise + external, amount: driveAmount)
        // ENV AMT always works: ENV 2 opens the filter upward from the CUTOFF knob. A cord in
        // HP / LP CUTOFF adds its own movement on top (it used to switch ENV AMT off).
        if updateControl {
            let envelopeOctaves = eg2Value * Self.envelopeFilterOctaves
            let hpMod = clamp((legacyModulation(2) + total * hpfMG + jacks.input(MS26Jack.hpf.rawValue, 0)) * Self.maxFilterModOctaves + envelopeOctaves * hpfEG + cachedKeyTrackOctaves, -12, 12)
            let lpMod = clamp((legacyModulation(3) + total * lpfMG + jacks.input(MS26Jack.lpf.rawValue, 0)) * Self.maxFilterModOctaves + envelopeOctaves * lpfEG + cachedKeyTrackOctaves + midiAftertouch * 1.25 + sequenceFilterMod * 4.0, -12, 12)
            cachedHPFCutoff = smHPF * pow(2, hpMod)
            cachedLPFCutoff = smLPF * pow(2, lpMod)
            hpf.prepareCoefficients(cutoffHz: cachedHPFCutoff, resonance: smHPk + jacks.input(MS26Jack.hpRes.rawValue, 0))
            lpf.prepareCoefficients(cutoffHz: cachedLPFCutoff, resonance: smLPk + jacks.input(MS26Jack.lpRes.rawValue, 0))
            controlCounter = 7
        } else {
            controlCounter -= 1
        }
        let afterHPF = hpf.processPrepared(input: mixed, lowpass: false)
        let afterLPF = lpf.processPrepared(input: afterHPF, lowpass: true)
        // ENV 1 (AMP) drives the amplifier; AMP on the patch router adds to it.
        let amp = clamp(maxD(smInit, eg1Value) + jacks.input(MS26Jack.initialGain.rawValue, 0), 0, 1)
        let output = afterLPF * amp * smMaster * midiVelocity * 0.45
        panPosition = patchedPanIn ? clamp(jacks.input(MS26Jack.panIn.rawValue, 0), -1, 1) : 0
        // Feedback routes read the previous sample of the output they feed.
        if usesSignalOut { jacks.outputs[MS26Jack.signalOut.rawValue] = clamp(output, -1, 1) }
        if usesPhones { jacks.outputs[MS26Jack.phones.rawValue] = clamp(output, -1, 1) }
        if espProcessingEnabled {
            // FOLLOW / EXT IN hear this note: after the filter and amplifier, before the volume
            // knob. Only while the key (or pedal, or sequencer step) holds it: at note-off the
            // listening fades out over ~5 ms and never comes back for this note, so FOLLOW can
            // only let go. A cord from FOLLOW into AMP or ENV 1 TRIG, the GATE switch, or EXT IN
            // feedback therefore cannot keep a note sounding after the key is let go.
            followListen += ((keyboardGate ? 1.0 : 0.0) - followListen) * followListenGlide
            if !keyboardGate && followListen < 0.000_001 { followListen = 0 }
            let ownSound = afterLPF * amp * midiVelocity * followListen
            let heard = ownSound.isFinite ? ownSound : 0
            let espAmplified = fastTanh(jacks.input(MS26Jack.espIn.rawValue, heard) * espGain)
            followFeedback = espAmplified
            if espAmplified.magnitude > followInputPeak { followInputPeak = espAmplified.magnitude }
            if usesEspAmp { jacks.outputs[MS26Jack.espAmp.rawValue] = espAmplified }
            // SENSITIVITY scales how strongly the follower reacts to the input.
            let followerTarget = espAmplified.magnitude * (0.25 + followSensitivity * 3.75)
            let followerRate = followerTarget > espEnvelope ? espAttackCoeff : espReleaseCoeff
            espEnvelope += (followerTarget - espEnvelope) * followerRate
            // Settle exactly to 0 once the note has let go, so the voice can go quiet.
            if followListen == 0 && espEnvelope < 0.000_01 { espEnvelope = 0 }
            if usesEspEnvelope { jacks.outputs[MS26Jack.espEnvelope.rawValue] = clamp(espEnvelope, 0, 1.5) * followOutput }
            let gateOpen = espEnvelope > espThreshold
            if usesEspTrigger { jacks.outputs[MS26Jack.espTrigger.rawValue] = gateOpen ? 1 : 0 }
            // GATE switch: while the key is held, each time the sound swells back past THRESHOLD,
            // ENV 1 and ENV 2 start again (the MS-20's ESP trigger patched into the envelope
            // trigger). The note's own first swell doesn't count, and letting go stops it.
            if followGateOn && keyboardGate {
                if restrikeStage == 0 {
                    if gateOpen { restrikeStage = 1 }
                } else if restrikeStage == 1 {
                    if espEnvelope < espThreshold * 0.7 { restrikeStage = 2 }
                } else if gateOpen {
                    restrikeStage = 1
                    startLFOCycleForNote()
                    strikeEnvelopes()
                }
            } else {
                restrikeStage = 0
            }
            // The band-pass and pitch tracker only run for cords that read them.
            if usesEspBand || usesEspCV {
                let espHighPassed = espHPF.process(input: espAmplified, cutoffHz: espLow, resonance: 0, lowpass: false)
                let espFiltered = espLPF.process(input: espHighPassed, cutoffHz: maxD(espLow + 20, espHigh), resonance: 0, lowpass: true)
                if usesEspBand { jacks.outputs[MS26Jack.espBand.rawValue] = espFiltered }
                espPeriod = minI(espPeriod + 1, Int(sampleRate))
                if espPrevious <= 0 && espFiltered > 0 && espPeriod > 0 {
                    let hz = sampleRate / Double(espPeriod)
                    if hz >= 30 && hz <= 4000 && espEnvelope > maxD(0.01, espThreshold) {
                        espPitch += (hz / 261.625565 - espPitch) * 0.2
                    }
                    espPeriod = 0
                }
                espPrevious = espFiltered
                if updateControl && usesEspCV { jacks.outputs[MS26Jack.espCV.rawValue] = espPitch * pow(2, espAdjust / 12) }
            }
        } else {
            followListen = 0
            followFeedback = 0
            restrikeStage = 0
            if routingActive && updateControl {
                jacks.outputs[MS26Jack.espAmp.rawValue] = 0
                jacks.outputs[MS26Jack.espBand.rawValue] = 0
                jacks.outputs[MS26Jack.espEnvelope.rawValue] = 0
                jacks.outputs[MS26Jack.espTrigger.rawValue] = 0
                jacks.outputs[MS26Jack.espCV.rawValue] = 0
            }
        }
        active = keyboardGate || gate1 || gate2 || amp > 0.0001
        return output.isFinite ? clamp(output, -1, 1) : 0
    }

    /// Renders frames `start..<end` and adds them into `left` / `right`.
    ///
    /// The host calls this once per voice per audio block instead of calling `renderSample()`
    /// through a class property for every sample. That removes per-sample exclusivity checks
    /// and reference counting, which dominate in the unoptimised builds Swift Playgrounds makes.
    mutating func renderBlock(start: Int, end: Int, panPatched: Bool,
                              left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>) {
        if end > start { sounded = true }
        if !routingActive && !legacyPatchActive && !espProcessingEnabled {
            var i = start
            while i < end {
                let sample = renderUnpatchedSample()
                if panPatched {
                    let pan = panPosition
                    left[i] += sample * minD(1, 1 - pan)
                    right[i] += sample * minD(1, 1 + pan)
                } else {
                    left[i] += sample
                    right[i] += sample
                }
                i += 1
            }
            return
        }
        lendPatchTables { voice, jacks in
            var i = start
            while i < end {
                let sample = voice.renderPatchedSample(jacks)
                if panPatched {
                    let pan = voice.panPosition
                    left[i] += sample * minD(1, 1 - pan)
                    right[i] += sample * minD(1, 1 + pan)
                } else {
                    left[i] += sample
                    right[i] += sample
                }
                i += 1
            }
        }
    }

    /// One sample, for tests and tools. The engine renders whole blocks with `renderBlock`.
    mutating func renderSample() -> Double {
        if !routingActive && !legacyPatchActive && !espProcessingEnabled {
            return renderUnpatchedSample()
        }
        var sample = 0.0
        lendPatchTables { voice, jacks in sample = voice.renderPatchedSample(jacks) }
        return sample
    }

    /// Lends the cord tables (jack outputs, cord sources, cord depths) to plain pointers while
    /// `body` runs, then puts them back. Swapping arrays moves no memory and allocates nothing.
    private mutating func lendPatchTables(_ body: (inout MS26Voice, PatchTables) -> Void) {
        var outputTable: [Double] = []
        var sourceTable: [Int] = []
        var amountTable: [Double] = []
        swap(&outputTable, &outputs)
        swap(&sourceTable, &routing.sources)
        swap(&amountTable, &routing.amounts)
        outputTable.withUnsafeMutableBufferPointer { o in
            sourceTable.withUnsafeBufferPointer { s in
                amountTable.withUnsafeBufferPointer { a in
                    if let out = o.baseAddress, let src = s.baseAddress, let amt = a.baseAddress {
                        body(&self, PatchTables(outputs: out, sources: src, amounts: amt))
                    }
                }
            }
        }
        swap(&outputTable, &outputs)
        swap(&sourceTable, &routing.sources)
        swap(&amountTable, &routing.amounts)
    }
}

/// A voice's cord tables as plain pointers, valid while `MS26Voice.lendPatchTables` runs.
private struct PatchTables {
    let outputs: UnsafeMutablePointer<Double>
    let sources: UnsafePointer<Int>
    let amounts: UnsafePointer<Double>

    /// What arrives at an input jack: every cord in it, each times its own depth, added
    /// together, or `normal` (the hard-wired path) when no cord is plugged in.
    @inline(__always)
    func input(_ jack: Int, _ normal: Double) -> Double {
        let row = jack &* PanelRouting.cordsPerInput
        let first = sources[row]
        if first < 0 { return normal }
        var sum = outputs[first] * amounts[row]
        var slot = 1
        while slot < PanelRouting.cordsPerInput {
            let source = sources[row &+ slot]
            if source < 0 { break }
            sum += outputs[source] * amounts[row &+ slot]
            slot &+= 1
        }
        return sum
    }
}
