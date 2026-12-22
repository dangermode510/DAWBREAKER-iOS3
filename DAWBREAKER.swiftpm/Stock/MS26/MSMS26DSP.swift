// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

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
// The voice is split in two, and both halves run in the native core: once every 16 samples the
// control code (envelopes, LFO, glide, pitch, cutoff, the patch cords between control signals;
// Native/MS26Control.cpp) works out where every control is heading, and the audio loop
// (Native/MS26Voices.cpp) renders four voices at a time from those values. `MS26Voice` below
// owns each voice's memory (`DAWMS26Voice`) and sets its knobs and cords.

/// Same result as `min(max(value, low), high)`.
@inline(__always)
private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    let raised = low >= value ? low : value
    return high < raised ? high : raised
}

@inline(__always)
private func fastTanh(_ x: Double) -> Double {
    if x < -3.0 { return -1.0 }
    if x > 3.0 { return 1.0 }
    let x2 = x * x
    return x * (27.0 + x2) / (27.0 + 9.0 * x2)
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

/// One MS26 voice. Its state is a `DAWMS26Voice` (Native/DAWNative.h) that the native core moves
/// on; this struct sets the knobs and cords, and starts and stops notes.
struct MS26Voice {
    static let maxPitchModSemitones = Double(DAW_MS26_MAX_PITCH_MOD_SEMITONES)
    /// A full-depth cord into a CUTOFF jack (or MOD AMT at 10) moves the cutoff this many octaves.
    static let maxFilterModOctaves = Double(DAW_MS26_MAX_FILTER_MOD_OCTAVES)
    /// ENV AMT at 10 opens the low-pass this many octaves above the CUTOFF knob at ENV 2's peak.
    static let envelopeFilterOctaves = Double(DAW_MS26_ENVELOPE_FILTER_OCTAVES)

    /// Where `core` sits inside the struct, for handing voices in the bank's pool to the core.
    static let coreOffset = MemoryLayout<MS26Voice>.offset(of: \MS26Voice.core)!

    private(set) var core = DAWMS26Voice()
    // LFO SYNC: the knob as set (Hz), the note length it picks, and the tempo it follows (BPM,
    // 0 = none yet). `lfoRateHz` is what the LFO runs at: the knob, or the synced speed.
    private var lfoKnobHz = 4.0
    private var lfoSync = false
    private var lfoSyncIndex = 0
    private var lfoClockTempo = 0.0

    init() {
        daw_ms26_voice_init(&core)
        _ = Self.coreOffset
    }

    // What the bank and the tests read and set.
    var sampleRate: Double { core.sampleRate }
    var active: Bool { core.active }
    /// The voice has sounded since it last started clean. A voice that never rendered a sample
    /// can be reused at once; one that has needs a short fade-out (see MS26VoiceBank).
    var sounded: Bool { core.sounded }
    /// Steal fade (MS26VoiceBank): frames left of it; -1 = not fading.
    var fadeFrames: Int { core.fadeFrames }
    var lfoRateHz: Double { core.lfoRateHz }
    var lfoPhase: Double { core.lfoPhase }
    var espEnvelope: Double { core.espEnvelope }
    /// Loudest EXT IN sample since the meter last asked (INPUT LEVEL lamps).
    var followInputPeak: Double {
        get { core.followInputPeak }
        set { core.followInputPeak = newValue }
    }
    var vco1Wave: OscWave { OscWave(rawValue: core.wave1) ?? .saw }
    var vco2Wave: OscWave { OscWave(rawValue: core.wave2) ?? .square }
    var routingActive: Bool {
        get { core.routingActive }
        set { core.routingActive = newValue }
    }
    /// FOLLOW is in use (a cord from EXT IN or FOLLOW, the GATE switch, or EXT IN turned up).
    var espProcessingEnabled: Bool {
        get { core.espProcessingEnabled }
        set { core.espProcessingEnabled = newValue }
    }
    // Performance MIDI state and the expanded performance controls (not stored in presets).
    var midiPitchBendSemis: Double { get { core.midiPitchBendSemis } set { core.midiPitchBendSemis = newValue } }
    var midiModWheel: Double { get { core.midiModWheel } set { core.midiModWheel = newValue } }
    var midiAftertouch: Double { get { core.midiAftertouch } set { core.midiAftertouch = newValue } }
    var controlWheel: Double { get { core.controlWheel } set { core.controlWheel = newValue } }
    var eg1Loop: Bool { get { core.eg1Loop } set { core.eg1Loop = newValue } }
    var eg1TriggerMode: Bool { get { core.eg1TriggerMode } set { core.eg1TriggerMode = newValue } }
    var eg2Snappy: Bool { get { core.eg2Snappy } set { core.eg2Snappy = newValue } }
    var sequencePitchSemis: Double { get { core.sequencePitchSemis } set { core.sequencePitchSemis = newValue } }
    var sequenceFilterMod: Double { get { core.sequenceFilterMod } set { core.sequenceFilterMod = newValue } }
    var sequenceMotion: Double { get { core.sequenceMotion } set { core.sequenceMotion = newValue } }

    /// Voices render four at a time only with others of the same shape (waves, PW mode and
    /// control rate).
    var laneShape: Int {
        core.wave1 | core.wave2 << 4 | (core.noiseWave1 ? 1 << 8 : 0) | (core.ring2 ? 1 << 9 : 0)
            | (core.everyWave ? 1 << 10 : 0) | (controlStretch == MS26VoiceLanes.subBlock ? 0 : 1 << 11)
    }

    /// Samples per control tick: 8 when sampled sound moves pitch or a filter, else 16.
    var controlStretch: Int {
        (core.routingActive && core.fineControl) || core.legacyNoiseModActive ? MS26VoiceLanes.fineStretch : MS26VoiceLanes.subBlock
    }

    /// Follow a new set of patch cords. Safe to call on the audio thread: it copies numbers into
    /// tables this voice already owns, so nothing is allocated or freed.
    mutating func setRouting(_ routing: PanelRouting) {
        let count = Int(DAW_MS26_JACKS) * PanelRouting.cordsPerInput
        let copied = min(count, routing.sources.count, routing.amounts.count)
        withUnsafeMutablePointer(to: &core.cordSource) { table in
            table.withMemoryRebound(to: Int.self, capacity: count) { sources in
                var index = 0
                while index < copied { sources[index] = routing.sources[index]; index += 1 }
            }
        }
        withUnsafeMutablePointer(to: &core.cordAmount) { table in
            table.withMemoryRebound(to: Double.self, capacity: count) { amounts in
                var index = 0
                while index < copied { amounts[index] = routing.amounts[index]; index += 1 }
            }
        }
        daw_ms26_cords_changed(&core)
    }

    /// Puts every moving part back where a brand-new voice starts (oscillator phases, filter
    /// memory, envelopes, LFO, noise, glide, smoothing), keeping the sample rate, knob values and
    /// cords. Allocates nothing, so the audio thread can reuse a voice for a new note instead of
    /// the screen building one. Follow it with `apply(parameters:)` and `setRouting(_:)`, as for
    /// a new voice; the sound check proves the result plays exactly as a new voice.
    mutating func restartClean() { daw_ms26_voice_restart(&core) }

    mutating func setSampleRate(_ value: Double) { daw_ms26_set_sample_rate(&core, value) }

    /// Jump every smoothed value to its target (used while the voice is silent).
    mutating func snapSmoothing() { daw_ms26_snap_smoothing(&core) }

    mutating func apply(parameters: [Float]) {
        guard parameters.count >= MS26ParamID.totalParameterCount else { return }
        func value(_ id: MS26ParamID) -> Double { Double(parameters[id.rawValue]) }

        core.wave1 = (OscWave(rawValue: Int(parameters[MS26ParamID.vco1Wave.rawValue])) ?? .saw).rawValue
        core.wave2 = (OscWave(rawValue: Int(parameters[MS26ParamID.vco2Wave.rawValue])) ?? .square).rawValue
        core.noiseWave1 = Int(parameters[MS26ParamID.vco1Wave.rawValue]) == 3
        core.ring2 = Int(parameters[MS26ParamID.vco2Wave.rawValue]) == 5
        core.vco2DetuneSemis = value(.vco2Detune)
        core.ringModDepth = value(.ringModDepth)
        core.noiseLevel = value(.noiseLevel)
        core.hpfCutoff = value(.hpfCutoff)
        core.hpfPeak = value(.hpfPeak)
        core.lpfCutoff = value(.lpfCutoff)
        core.lpfPeak = value(.lpfPeak)

        core.eg1.attack = value(.eg1Attack)
        core.eg1.decay = value(.eg1Decay)
        core.eg1.sustain = value(.eg1Sustain)
        core.eg1.release = value(.eg1Release)
        core.eg1.sustainTime = value(.eg1SustainTime)

        core.eg2.attack = value(.eg2Attack)
        core.eg2.decay = value(.eg2Decay)
        core.eg2.sustain = value(.eg2Sustain)
        core.eg2.release = value(.eg2Release)
        core.eg2.sustainTime = value(.eg2SustainTime)

        lfoKnobHz = value(.lfoRate)
        core.vco1Level = value(.vco1Level)
        core.vco2Level = value(.vco2Level)
        core.masterTuneSemis = value(.masterTune)
        core.portamentoTime = value(.portamento)
        core.vco1Octave = value(.vco1Octave)
        core.vco2Octave = value(.vco2Octave)
        core.masterVolume = value(.masterVolume)
        core.initialGain = value(.initialGain)
        core.vco1PulseWidth = value(.vco1PulseWidth)
        core.vco2PulseWidth = value(.vco2PulseWidth)
        core.vco1PWMAmount = value(.vco1PWMAmount)
        core.vco1PWMSource = Int(parameters[MS26ParamID.vco1PWMSource.rawValue].rounded())
        core.vco2PWMAmount = value(.vco2PWMAmount)
        core.vco2PWMSource = Int(parameters[MS26ParamID.vco2PWMSource.rawValue].rounded())
        core.mgShape = value(.mgShape)
        core.eg1.delay = value(.eg1Delay)
        core.eg2.hold = value(.eg2Hold)
        core.fmMG = value(.fmMG); core.fmEG = value(.fmEG)
        core.hpfMG = value(.hpfMG); core.hpfEG = value(.hpfEG)
        core.lpfMG = value(.lpfMG); core.lpfEG = value(.lpfEG)
        core.espGain = value(.espGain)
        core.espThreshold = value(.espThreshold)
        let espAttack = max(0.001, value(.espAttack))
        let espRelease = max(0.005, value(.espRelease))
        // The follower's smoothing coefficients, worked out here rather than per sample.
        core.espAttackCoeff = 1.0 - exp(-1.0 / max(1.0, espAttack * core.sampleRate))
        core.espReleaseCoeff = 1.0 - exp(-1.0 / max(1.0, espRelease * core.sampleRate))

        core.extLevel = value(.extLevel)
        core.keyTrack = value(.keyTrack)
        core.filterDrive = value(.filterDrive)
        core.lfoWave = min(max(Int(parameters[MS26ParamID.lfoWave.rawValue].rounded()), 0), 3)
        core.lfoFade = value(.lfoFade)
        core.lfoFadeStep = core.lfoFade > 0.001 ? 1.0 / (core.lfoFade * core.sampleRate) : 1.0
        if core.lfoFade <= 0.001 { core.lfoFadeGain = 1 }
        core.lfoRetrig = parameters[MS26ParamID.lfoRetrig.rawValue] > 0.5
        lfoSync = parameters[MS26ParamID.lfoSync.rawValue] > 0.5
        lfoSyncIndex = MS26LFOSync.index(knobHz: lfoKnobHz)
        updateLFORate()
        core.followSensitivity = value(.followSensitivity)
        core.followOutput = value(.followOutput)
        core.followGateOn = parameters[MS26ParamID.followGateOn.rawValue] > 0.5
        core.everyWave = parameters[MS26ParamID.pwShapesAllWaves.rawValue] > 0.5

        var legacyNoise = false, legacyAny = false
        withUnsafeMutablePointer(to: &core.patch) { table in
            table.withMemoryRebound(to: Double.self, capacity: 16) { patch in
                for source in 0..<MS26ParamID.patchSourceCount {
                    for dest in 0..<MS26ParamID.patchDestinationCount {
                        let amount = Double(parameters[MS26ParamID.patchIndex(source: source, dest: dest)])
                        patch[source * 4 + dest] = amount
                        if abs(amount) > 0.0001 {
                            legacyAny = true
                            if source == 2 { legacyNoise = true }
                        }
                    }
                }
            }
        }
        core.legacyNoiseModActive = legacyNoise
        core.legacyPatchActive = legacyAny
        if !core.active { snapSmoothing() }
    }

    mutating func prepareForRenderBlock() { daw_ms26_prepare_block(&core) }

    /// SYNC: the tempo to follow (BPM, 0 = none) and, while the DAW plays, the song position in
    /// beats at the start of this block (nan otherwise). Set before every block.
    mutating func setLFOClock(tempo: Double, beat: Double) {
        if tempo != lfoClockTempo {
            lfoClockTempo = tempo
            updateLFORate()
        }
        // On the DAW's beat: a cycle starts on the grid. Only a real jump (start, loop, locate)
        // moves the phase; RETRIG still restarts it at each note instead.
        guard lfoSync, !core.lfoRetrig, tempo > 0, beat.isFinite else { return }
        let cycle = beat / MS26LFOSync.beats(lfoSyncIndex)
        let target = cycle - floor(cycle)
        var drift = target - core.lfoPhase
        drift -= (drift + 0.5).rounded(.down)
        if drift > 0.01 || drift < -0.01 { core.lfoPhase = target }
    }

    mutating private func updateLFORate() {
        core.lfoRateHz = lfoSync && lfoClockTempo > 0 ? MS26LFOSync.hz(index: lfoSyncIndex, tempo: lfoClockTempo) : lfoKnobHz
    }

    mutating func noteOn(freqHz: Double, velocity: Double = 1.0) { daw_ms26_note_on(&core, freqHz, velocity) }

    /// A new key in legato: the pitch moves, the envelopes don't start again.
    mutating func retuneWithoutRetrigger(freqHz: Double, velocity: Double = 1.0) { daw_ms26_retune(&core, freqHz, velocity) }

    mutating func noteOff() { daw_ms26_note_off(&core) }

    /// Hands the voice to a steal fade of `frames` samples (MS26VoiceBank).
    mutating func beginFade(frames: Int) {
        core.fadeFrames = frames
        core.fadeLength = frames > 0 ? frames : 1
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
