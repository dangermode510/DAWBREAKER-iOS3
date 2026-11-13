// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The effect catalog
//
// One entry per rack effect the app can load. The browser lists these; a project saves the
// `typeID`; the engine calls `make()` to get a fresh, independent DSP instance. Only entries
// that have real DSP are registered here. The full requested catalog (66 original concepts +
// the 74 reference names) lives in docs/STATUS.md as the implementation matrix; an entry
// moves from that document into this file the day its DSP exists, never before.

/// Audio-effect folders. Pickers list them A to Z (Model/PluginFolders.swift); a folder with no
/// listed module (AMPS AND PEDALS) is left out.
enum EffectCategory: String, CaseIterable, Codable {
    case amps = "AMPS"
    case ampsAndPedals = "AMPS AND PEDALS"
    case channelStrip = "CHANNEL STRIP"
    case delay = "DELAY"
    case distortion = "DISTORTION"
    case dynamics = "DYNAMICS"
    case eq = "EQ"
    case filter = "FILTER"
    case imaging = "IMAGING"
    case metering = "METERING"
    case modulation = "MODULATION"
    case pitch = "PITCH"
    case reverb = "REVERB"
    case saturation = "SATURATION"
    case utility = "UTILITY"
}

/// MIDI-effect folders: one specialised menu for altering performances and MIDI data.
enum MidiEffectCategory: String, CaseIterable, Codable {
    case arpeggiator = "ARPEGGIATOR"
    case chordTrigger = "CHORD TRIGGER"
    case modifier = "MODIFIER"
    case modulator = "MODULATOR"
    case noteRepeater = "NOTE REPEATER"
    case randomizer = "RANDOMIZER"
    case scripter = "SCRIPTER"
    case transposer = "TRANSPOSER"
    case velocityProcessor = "VELOCITY PROCESSOR"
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
    /// True when this module's output is in phase with its dry input: gain, EQ, saturation, and
    /// every module whose output already carries the dry (its own MIX knob, and the new-lineup
    /// reverbs, delays and chorus / flanger family, which add their wet to the dry). Dry/Wet then
    /// keeps dry + wet = 1 with the wet share from `MixLaw`. Only effects with no dry in their
    /// output and little in common with it (the amps, PHONOGRAPH, TEST) use equal-power.
    /// Before 2026-11-13 the reverbs and delays used equal-power too: their own dry was added
    /// again (up to +3 dB at 50 %), and some got quieter between 50 and 75 %.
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
    /// Every effect the module list offers, in browser order: the 500 RACK app's lineup.
    static let all: [ProcessorDescriptor] = newLineup + original

    /// Modules that left the list but still load, so saved songs and factory chains that use
    /// them keep working: the new-lineup units the DAWBREAKER face was picked over (TAPE ECHO
    /// unit → TAPE ECHO, OVERSCREAM → OVER, CRUSHER → CRUSH, CHANNEL STRIP → SCULPT, STUDIO →
    /// SPACE, DIGITAL REVERB → PLATE, SPRING REVERB → SPRING), and the first-generation modules
    /// the app's lineup no longer lists.
    static let retired: [ProcessorDescriptor] = [
        TapeEchoUnitModule.descriptor, OverscreamModule.descriptor, CrusherModule.descriptor, ChannelStripModule.descriptor,
        StudioReverbModule.descriptor, DigitalReverbModule.descriptor, SpringReverbModule.descriptor,
        AmpRoomModule.descriptor, EchoModule.descriptor, HeatModule.descriptor, HeritageModule.descriptor, FollowModule.descriptor,
        VowelModule.descriptor, FieldModule.descriptor, EnsembleModule.descriptor, MotionModule.descriptor, SweepModule.descriptor,
        FlangeModule.descriptor, PulseModule.descriptor, IRRoomModule.descriptor,
    ]

    /// Every loadable effect: the list plus `retired`.
    static let loadable: [ProcessorDescriptor] = all + retired

    /// The new lineup (the new faces), folder by folder.
    static let newLineup: [ProcessorDescriptor] = [
        // DYNAMICS
        Black76Module.descriptor,
        // AMPS
        BritishTubeLeadModule.descriptor, CabinetModule.descriptor, FlexiAmpModule.descriptor, JazzAmpModule.descriptor,
        PreAmpModule.descriptor, SVTClassicModule.descriptor, ToneControlModule.descriptor,
        // CHANNEL STRIP
        EQCompModule.descriptor, ProgramEQModule.descriptor, SoundImprovedModule.descriptor,
        // SATURATION
        DigitalDistortionModule.descriptor, PhonographModule.descriptor, TapeCassetteModule.descriptor,
        // DISTORTION
        DistortionModule.descriptor, LoFiModule.descriptor, SatXModule.descriptor,
        // MODULATION
        AMModulationModule.descriptor, AutoPanModule.descriptor, ChorusModule.descriptor, Chorus1Module.descriptor, StringEnsembleModule.descriptor,
        FlangerModule.descriptor, FMModulationModule.descriptor, MultiChorusModule.descriptor, OptoTremoloModule.descriptor,
        PhazerModule.descriptor90, PhazerModule.descriptor10, RotarySpeakerModule.descriptor, PhazerModule.descriptorSmall,
        SlicerModule.descriptor, TremoloModule.descriptor,
        // DELAY
        DigitalDelayModule.descriptor, ReverseModule.descriptor,
        // FILTERS
        AutoWahModule.descriptor, EnvFilterModule.descriptor, FilterCModule.descriptor, FilterFormantModule.descriptor, FilterMModule.descriptor,
        FilterPhazerModule.descriptor, FilterRModule.descriptor, LFOFilterModule.descriptor, WahModule.descriptor,
        // REVERB
        AmbienceModule.descriptor, ConveroomModule.descriptor, DirectModule.descriptor, GatedReverbModule.descriptor,
        HallReverbModule.descriptor, InverseModule.descriptor, RoomReverbModule.descriptor,
        // IMAGING
        StereoImagerModule.descriptor,
    ]

    /// The original DAWBREAKER 500-series modules kept in the lineup: every dynamics module,
    /// PITCH, METERING and UTILITY, plus the ones whose DAWBREAKER face was picked over the new
    /// lineup's (EDGE next to RED CLIP; OVER, CRUSH, SCULPT, TAPE ECHO, SPACE, PLATE and SPRING
    /// in place of their `retired` counterparts).
    static let original: [ProcessorDescriptor] = [
        // DYNAMICS
        PressModule.descriptor, GlueModule.descriptor, FastModule.descriptor, GlowModule.descriptor, BandPressModule.descriptor,
        BrickModule.descriptor, TransientModule.descriptor, SilenceModule.descriptor, SibilModule.descriptor, DeskModule.descriptor, MasterModule.descriptor,
        // EQ
        SculptModule.descriptor,
        // DISTORTION
        EdgeModule.descriptor, OverModule.descriptor, CrushModule.descriptor,
        // DELAY
        TapeEchoModule.descriptor,
        // REVERB
        SpaceModule.descriptor, PlateModule.descriptor, SpringModule.descriptor,
        // PITCH
        TuneModule.descriptor, NoteModule.descriptor, ShiftModule.descriptor, VoxformModule.descriptor,
        // METERING
        TunerModule.descriptor, ScopeModule.descriptor,
        // UTILITY
        TrimProcessor.descriptor, SplitModule.descriptor, TestModule.descriptor, ReelModule.descriptor, RestoreModule.descriptor
    ]

    static let byType: [String: ProcessorDescriptor] = {
        var map = [String: ProcessorDescriptor]()
        for d in loadable { map[d.typeID] = d }
        return map
    }()

    static func descriptor(for typeID: String) -> ProcessorDescriptor? {
        byType[typeID]
    }

    /// Modules that also show in a second folder: the strips with a compressor are listed
    /// under DYNAMICS too.
    static let alsoIn: [String: [EffectCategory]] = [
        "danger.eqcomp": [.dynamics],
    ]

    static func search(_ text: String, category: EffectCategory?) -> [ProcessorDescriptor] {
        let needle = text.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { d in
            if let category, d.category != category, !(alsoIn[d.typeID]?.contains(category) ?? false) { return false }
            if needle.isEmpty { return true }
            if d.displayName.lowercased().contains(needle) { return true }
            if d.subtitle.lowercased().contains(needle) { return true }
            return d.searchTags.contains { $0.lowercased().contains(needle) }
        }
    }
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
