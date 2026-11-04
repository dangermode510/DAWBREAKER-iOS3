// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The effect catalog
//
// One entry per rack effect the app can load. The browser lists these; a project saves the
// `typeID`; the engine calls `make()` to get a fresh, independent DSP instance. Only entries
// that have real DSP are registered here. The full requested catalog (66 original concepts +
// the 74 reference names) lives in docs/STATUS.md as the implementation matrix; an entry
// moves from that document into this file the day its DSP exists, never before.

/// Audio-effect folders, in browser order (the standard functional grouping).
enum EffectCategory: String, CaseIterable, Codable {
    case ampsAndPedals = "AMPS AND PEDALS"
    case delay = "DELAY"
    case distortion = "DISTORTION"
    case dynamics = "DYNAMICS"
    case eq = "EQ"
    case filter = "FILTER"
    case imaging = "IMAGING"
    case modulation = "MODULATION"
    case pitch = "PITCH"
    case reverb = "REVERB"
    case utility = "UTILITY"
}

/// MIDI-effect folders: one specialised menu for altering performances and MIDI data.
enum MidiEffectCategory: String, CaseIterable, Codable {
    case arpeggiator = "ARPEGGIATOR"
    case chordTrigger = "CHORD TRIGGER"
    case modulator = "MODULATOR"
    case noteRepeater = "NOTE REPEATER"
    case randomizer = "RANDOMIZER"
    case scripter = "SCRIPTER"
    case transposer = "TRANSPOSER"
    case velocityProcessor = "VELOCITY PROCESSOR"
    case stepSequencer = "STEP SEQUENCER"
}

struct ProcessorDescriptor {
    /// Stable ID saved in projects, e.g. "danger.trim". Never changes once shipped.
    let typeID: String
    /// Engraved name on the module, e.g. "TRIM".
    let displayName: String
    let subtitle: String
    let category: EffectCategory
    let searchTags: [String]
    /// The module's parameters, in face order.
    let parameters: [ParameterSpec]
    /// True when this module's wet output is phase-coherent with its dry input at low settings
    /// (gain, EQ, saturation). Dry/Wet then uses a linear law, which is the right one for
    /// correlated signals. Decorrelated effects (reverb, long delay) use equal-power.
    let dryWetIsCorrelated: Bool
    let make: () -> AudioProcessor

    func spec(_ id: ParameterID) -> ParameterSpec? {
        parameters.first { $0.id == id }
    }

    var defaults: ParameterValues {
        var values = ParameterValues()
        for p in parameters { values[p.id] = p.defaultValue }
        return values
    }
}

enum EffectCatalog {
    /// Every loadable effect, in browser order.
    static let all: [ProcessorDescriptor] = [
        // AMPS AND PEDALS
        AmpRoomModule.descriptor,
        // DELAY
        EchoModule.descriptor, TapeEchoModule.descriptor,
        // DISTORTION
        EdgeModule.descriptor, HeatModule.descriptor, OverModule.descriptor, CrushModule.descriptor,
        // DYNAMICS
        PressModule.descriptor, GlueModule.descriptor, FastModule.descriptor, GlowModule.descriptor, BandPressModule.descriptor,
        BrickModule.descriptor, TransientModule.descriptor, SilenceModule.descriptor, SibilModule.descriptor, DeskModule.descriptor, MasterModule.descriptor,
        // EQ
        SculptModule.descriptor, HeritageModule.descriptor,
        // FILTER
        FollowModule.descriptor, VowelModule.descriptor,
        // IMAGING
        FieldModule.descriptor,
        // MODULATION
        EnsembleModule.descriptor, MotionModule.descriptor, SweepModule.descriptor, FlangeModule.descriptor, PulseModule.descriptor,
        // PITCH
        TuneModule.descriptor, NoteModule.descriptor, ShiftModule.descriptor, VoxformModule.descriptor,
        // REVERB
        SpaceModule.descriptor, PlateModule.descriptor, SpringModule.descriptor, IRRoomModule.descriptor,
        // UTILITY
        TrimProcessor.descriptor, SplitModule.descriptor, TestModule.descriptor, TunerModule.descriptor, ReelModule.descriptor, ScopeModule.descriptor, RestoreModule.descriptor
    ]

    static let byType: [String: ProcessorDescriptor] = {
        var map = [String: ProcessorDescriptor]()
        for d in all { map[d.typeID] = d }
        return map
    }()

    static func descriptor(for typeID: String) -> ProcessorDescriptor? {
        byType[typeID]
    }

    static func search(_ text: String, category: EffectCategory?) -> [ProcessorDescriptor] {
        let needle = text.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { d in
            if let category, d.category != category { return false }
            if needle.isEmpty { return true }
            if d.displayName.lowercased().contains(needle) { return true }
            if d.subtitle.lowercased().contains(needle) { return true }
            return d.searchTags.contains { $0.lowercased().contains(needle) }
        }
    }

    /// Catalog entries that are spec'd but not yet loadable, shown greyed in the browser so
    /// the user can see what is coming without being able to load a pass-through. The names
    /// come from the handoff brief; the list shrinks as DSP lands.
    static let planned: [(name: String, category: EffectCategory)] = []

    /// Internal MIDI effects, all planned (Milestone 3). The user's MIDI FX browser shows
    /// these greyed under their category alongside the installed AUv3 MIDI processors.
    static let plannedMidi: [(name: String, category: MidiEffectCategory)] = [
        ("SCRIPT", .scripter)      // no scripting engine in the realtime path yet
    ]
}

// MARK: - TRIM: gain, phase and metering
//
// The first real module, and the one every rack test runs through. INPUT and OUTPUT gain,
// PAN, MONO sum, channel SWAP, per-channel PHASE flip, with real L/R peak meters.
// Latency: 0 samples.

final class TrimProcessor: AudioProcessor {
    enum P {
        static let input: ParameterID = "trim.input"
        static let output: ParameterID = "trim.output"
        static let pan: ParameterID = "trim.pan"
        static let mono: ParameterID = "trim.mono"
        static let swap: ParameterID = "trim.swap"
        static let phaseL: ParameterID = "trim.phaseL"
        static let phaseR: ParameterID = "trim.phaseR"
    }

    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.trim",
        displayName: "TRIM",
        subtitle: "Gain, phase & metering",
        category: .utility,
        searchTags: ["gain", "level", "phase", "polarity", "pan", "mono", "meter", "utility"],
        parameters: [
            ParameterSpec(id: P.input, label: "INPUT", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels),
            ParameterSpec(id: P.output, label: "OUTPUT", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels),
            ParameterSpec(id: P.pan, label: "PAN", minimum: -1, maximum: 1, defaultValue: 0, unit: .pan),
            .toggle(P.mono, label: "MONO"),
            .toggle(P.swap, label: "SWAP"),
            .toggle(P.phaseL, label: "PHASE L"),
            .toggle(P.phaseR, label: "PHASE R")
        ],
        dryWetIsCorrelated: true,
        make: { TrimProcessor() }
    )

    let typeID = TrimProcessor.descriptor.typeID
    let latencySamples = 0

    private var inputGain = SmoothedValue(1)
    private var outputGain = SmoothedValue(1)
    private var pan = SmoothedValue(0)
    private var mono = false
    private var swap = false
    private var phaseL: Float = 1
    private var phaseR: Float = 1

    // Meter accumulators (audio thread only). Peak since last publish, hold the maximum.
    private var peakL: Float = 0
    private var peakR: Float = 0
    private var sumSquares: Float = 0
    private var sumCount: Int = 0

    func prepare(sampleRate: Double, maximumFrames: Int) {
        let smoothing = TrimProcessor.descriptor.spec(P.input)?.smoothingSeconds ?? 0.02
        inputGain.configure(smoothingSeconds: smoothing, sampleRate: sampleRate)
        outputGain.configure(smoothingSeconds: smoothing, sampleRate: sampleRate)
        pan.configure(smoothingSeconds: smoothing, sampleRate: sampleRate)
    }

    func reset() {
        inputGain.snap()
        outputGain.snap()
        pan.snap()
        peakL = 0; peakR = 0; sumSquares = 0; sumCount = 0
    }

    func setParameter(_ id: ParameterID, value: Double) {
        switch id {
        case P.input: inputGain.set(Gain.linear(fromDecibels: value))
        case P.output: outputGain.set(Gain.linear(fromDecibels: value))
        case P.pan: pan.set(min(max(value, -1), 1))
        case P.mono: mono = value >= 0.5
        case P.swap: swap = value >= 0.5
        case P.phaseL: phaseL = value >= 0.5 ? -1 : 1
        case P.phaseR: phaseR = value >= 0.5 ? -1 : 1
        default: break
        }
    }

    func process(_ block: StereoBlock) {
        let l = block.left, r = block.right
        let n = block.frames
        var pl = peakL, pr = peakR, ss = sumSquares
        for i in 0..<n {
            let gIn = inputGain.step()
            let gOut = outputGain.step()
            let p = pan.step()
            // Constant-power pan: -3 dB in the centre, full level hard left/right.
            let angle = (p + 1) * 0.25 * Float.pi
            let gL = cosf(angle) * 1.41421356
            let gR = sinf(angle) * 1.41421356

            var a = l[i] * gIn
            var b = r[i] * gIn
            if swap { let t = a; a = b; b = t }
            a *= phaseL
            b *= phaseR
            if mono { let m = (a + b) * 0.5; a = m; b = m }
            a *= gL * gOut
            b *= gR * gOut
            l[i] = a
            r[i] = b
            let aa = abs(a), ab = abs(b)
            if aa > pl { pl = aa }
            if ab > pr { pr = ab }
            ss += a * a + b * b
        }
        peakL = pl; peakR = pr; sumSquares = ss; sumCount += n * 2
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        slot.sumSquares = sumSquares
        slot.sampleCount = sumCount
        slot.gainReductionDecibels = 0
        peakL = 0; peakR = 0; sumSquares = 0; sumCount = 0
    }
}
