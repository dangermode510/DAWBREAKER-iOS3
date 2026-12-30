// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// Original full-window stock effects, not Efx Rack / Series500 modules.
// Each is a separately saved, automatable KitInstance with its own source ID,
// parameter state and full-size Danger Audio face. Mature existing DSP kernels
// are reused when the requested function matches; their 500-series UIs are NOT.
struct StudioFXEntry {
    let slug: String
    let name: String
    let subtitle: String
    let category: EffectCategory
    let source: ProcessorDescriptor
    let tags: [String]
    /// The face draws the output's stereo field (half-circle, L / R / MID / SIDE, correlation).
    var stereoField = false
    var typeID: String { "danger.studio" + slug }
}

enum StudioFXSuite {
    // Effects known elsewhere by branded or product names
    // get original Danger Audio names, not copied trademarks or hardware artwork.
    static let entries: [StudioFXEntry] = [
        .init(slug: "tuner", name: "TUNER", subtitle: "Precision chromatic tuning", category: .metering,
              source: TunerModule.descriptor, tags: ["pitch", "frequency", "chromatic", "tuning"]),
        .init(slug: "directionmixer", name: "DIRECTION MIXER", subtitle: "Stereo direction and center balance", category: .imaging,
              source: StereoImagerModule.descriptor, tags: ["stereo", "direction", "balance", "center", "imaging"]),
        .init(slug: "stereospread", name: "STEREO SPREAD", subtitle: "Width and spatial image", category: .imaging,
              source: StereoImagerModule.descriptor, tags: ["stereo", "spread", "width", "imaging"], stereoField: true),
        .init(slug: "gain", name: "GAIN", subtitle: "Gain, pan and channel utilities", category: .utility,
              source: TrimProcessor.descriptor, tags: ["gain", "trim", "mono", "phase", "pan", "swap"]),
        .init(slug: "testoscillator", name: "TEST OSCILLATOR", subtitle: "Signal generator and system calibration", category: .utility,
              source: TestModule.descriptor, tags: ["test", "tone", "oscillator", "sine", "calibration"]),
        .init(slug: "adaptivelimiter", name: "ADAPTIVE LIMITER", subtitle: "Automatic mastering dynamics", category: .dynamics,
              source: MasterModule.descriptor, tags: ["adaptive", "limiter", "mastering", "dynamics"]),
        .init(slug: "compressor", name: "COMPRESSOR", subtitle: "Flexible dynamics control", category: .dynamics,
              source: PressModule.descriptor, tags: ["compression", "compressor", "attack", "release"]),
        .init(slug: "deesser", name: "DE-ESSER", subtitle: "Vocal sibilance control", category: .dynamics,
              source: SibilModule.descriptor, tags: ["deesser", "sibilance", "vocal", "dynamics"]),
        .init(slug: "enveloper", name: "ENVELOPER", subtitle: "Transient and sustain shaping", category: .dynamics,
              source: TransientModule.descriptor, tags: ["enveloper", "attack", "release", "transient", "sustain"]),
        .init(slug: "expander", name: "EXPANDER", subtitle: "Level-dependent downward dynamics", category: .dynamics,
              source: SilenceModule.descriptor, tags: ["expander", "expansion", "threshold", "release"]),
        .init(slug: "limiter", name: "LIMITER", subtitle: "Peak limiting and output ceiling", category: .dynamics,
              source: BrickModule.descriptor, tags: ["limiter", "peak", "ceiling", "dynamics"]),
        .init(slug: "multipressor", name: "MULTIPRESSOR", subtitle: "Multiband dynamics and tonal balance", category: .dynamics,
              source: BandPressModule.descriptor, tags: ["multiband", "compressor", "multipressor", "dynamics"]),
        .init(slug: "noisegate", name: "NOISE GATE", subtitle: "Noise reduction by level", category: .dynamics,
              source: SilenceModule.descriptor, tags: ["gate", "noise gate", "expander", "threshold"]),
        .init(slug: "bitcrusher", name: "BITCRUSHER", subtitle: "Digital bit and sample-rate reduction", category: .distortion,
              source: CrushModule.descriptor, tags: ["crush", "bits", "bitcrusher", "lofi"]),
        .init(slug: "colorglow", name: "COLOR GLOW", subtitle: "Analog-style tonal saturation", category: .distortion,
              source: SatXModule.descriptor, tags: ["analog", "saturation", "warmth", "harmonics", "color"]),
        .init(slug: "clipdistortion", name: "CLIP DISTORTION", subtitle: "Hard and soft signal clipping", category: .distortion,
              source: EdgeModule.descriptor, tags: ["clipping", "distortion", "drive", "clip"]),
        .init(slug: "distortion", name: "DISTORTION", subtitle: "Classic driven character", category: .distortion,
              source: DistortionModule.descriptor, tags: ["distortion", "drive", "saturation", "fuzz"]),
        .init(slug: "distortionplus", name: "DISTORTION PLUS", subtitle: "Modern digital distortion textures", category: .distortion,
              source: DigitalDistortionModule.descriptor, tags: ["distortion", "digital", "drive", "aggressive"]),
        .init(slug: "overdrive", name: "OVERDRIVE", subtitle: "Warm nonlinear drive", category: .distortion,
              source: OverModule.descriptor, tags: ["drive", "overdrive", "warm", "distortion"]),
        .init(slug: "echo", name: "ECHO", subtitle: "Musical feedback repeats", category: .delay,
              source: EchoModule.descriptor, tags: ["echo", "delay", "feedback", "repeat"]),
        .init(slug: "stereodelay", name: "STEREO DELAY", subtitle: "Independent left and right delay timing", category: .delay,
              source: DigitalDelayModule.descriptor, tags: ["delay", "stereo", "ping pong", "feedback"]),
        .init(slug: "tapedelay", name: "TAPE DELAY", subtitle: "Characterful tape-style repeats", category: .delay,
              source: TapeEchoModule.descriptor, tags: ["tape", "delay", "echo", "wow", "flutter"])
    ]

    static let all: [KitDefinition] = entries.map(make)
        + [bpmCounter, correlationMeter, io, phaseDistortion, delayDesigner, sampleDelay]

    private static func controls(_ specs: [ParameterSpec]) -> [KitControl] {
        specs.map { p in
            let id = p.id.rawValue
            if p.unit == .toggle { return .toggle(id) }
            if !p.stepNames.isEmpty { return .keys(id) }
            return .knob(id)
        }
    }

    /// Parameters a studio effect adds after its module's own (its face's alone; the module never
    /// sees them: StudioFXBridge passes on only the module's).
    private static func faceParams(_ slug: String) -> [KitParam] {
        switch slug {
        case "tuner": return [.toggle("tuner.hold", "HOLD")]      // the face keeps the last note shown
        case "noisegate", "expander":
            return [.steps("studio.gate.response", "RESPONSE", ["GATE", "DUCK", "DOWNWARD", "UPWARD"], 0),
                    .steps("studio.gate.ratio", "RATIO", ["1.5:1", "2:1", "3:1", "4:1"], 1)]
        default: return []
        }
    }

    private static func make(_ entry: StudioFXEntry) -> KitDefinition {
        let desc = entry.source
        let extra = faceParams(entry.slug)
        let params = desc.parameters.map { KitParam(spec: $0) } + extra
        let all = controls(desc.parameters + (entry.slug == "noisegate" || entry.slug == "expander" ? [] : extra.map(\.spec)))
        // Every original parameter is available on its new full-window stock face.
        // At most six controls per titled plate, so long effects scroll naturally.
        var sections: [KitSection] = []
        for start in stride(from: 0, to: all.count, by: 6) {
            sections.append(KitSection("CONTROLS " + String(sections.count + 1),
                                       Array(all[start..<min(start + 6, all.count)])))
        }
        let d = KitDefinition(typeID: entry.typeID, name: entry.name, subtitle: entry.subtitle,
                              kind: .audioEffect, category: entry.category, tags: entry.tags,
                              params: params, sections: sections,
                              effect: { StudioFXBridge(source: desc, gateResponse: entry.slug == "noisegate" || entry.slug == "expander") })
        d.accent = StudioFXAccent.of( entry.category).dark
        d.stereoField = entry.stereoField
        return d
    }

    private static func built(_ slug: String, _ name: String, _ subtitle: String, _ category: EffectCategory,
                              _ tags: [String], _ params: [KitParam], _ sections: [KitSection],
                              _ makeDSP: @escaping () -> KitEffectDSP) -> KitDefinition {
        let d = KitDefinition(typeID: "danger.studio" + slug, name: name, subtitle: subtitle,
                              kind: .audioEffect, category: category, tags: tags,
                              params: params, sections: sections, effect: makeDSP)
        d.accent = StudioFXAccent.of( category).dark
        return d
    }

    static let bpmCounter = built("bpmcounter", "BPM COUNTER", "Audio transient tempo estimator", .metering,
                                  ["tempo", "bpm", "beat", "meter"],
                                  StudioAnalyzers.bpmParams,
                                  [KitSection("DETECTION", [.knob("studiobpm.sensitivity"), .knob("studiobpm.lowbpm"), .knob("studiobpm.highbpm")])],
                                  { StudioBPMDSP() })

    static let correlationMeter = built("correlation", "CORRELATION METER", "Left/right phase correlation", .metering,
                                        ["correlation", "phase", "mono", "stereo", "meter"],
                                        StudioAnalyzers.correlationParams,
                                        [KitSection("READOUT", [.knob("studiocorr.smooth"), .keys("studiocorr.history"), .keys("studiocorr.scope")])],
                                        { StudioCorrelationDSP() })

    static let io = built("io", "I/O", "Hardware audio insert with latency ping", .utility,
                          ["hardware", "routing", "send", "return", "outboard", "latency", "ping"],
                          Outpost.params,
                          [KitSection("ROUTING", [.keys("outpost.send"), .keys("outpost.return"), .toggle("outpost.invert")]),
                           KitSection("LEVEL", [.knob("outpost.sendlevel"), .knob("outpost.returnlevel"), .knob("outpost.mix")]),
                           KitSection("LATENCY", [.knob("outpost.latency")])],
                          { OutpostDSP(io: OutboardIO()) })

    static let phaseDistortion = built("phasedistortion", "PHASE DISTORTION", "Phase-warped harmonic drive", .distortion,
                                       ["phase", "distortion", "waveshape", "phase distortion"],
                                       StudioPhaseDistortion.params,
                                       [KitSection("DRIVE", [.knob("studiophase.drive"), .knob("studiophase.warp"),
                                                              .knob("studiophase.mix"), .knob("studiophase.output")])],
                                       { StudioPhaseDistortionDSP() })

    static let delayDesigner = built("delaydesigner", "MULTI-TAP DESIGNER", "Editable multi-tap delay, up to 26 taps", .delay,
                                     ["multitap", "delay", "designer", "rhythm", "repeats", "taps"],
                                     TapGrid.params,
                                     [KitSection("PATTERN", [.knob("tapgrid.taps"), .toggle("tapgrid.sync"), .keys("tapgrid.grid")]),
                                      KitSection("REPEATS", [.knob("tapgrid.feedback"), .knob("tapgrid.fbtap"), .knob("tapgrid.mix")]),
                                      KitSection("TONE", [.knob("tapgrid.lowcut"), .knob("tapgrid.highcut"), .knob("tapgrid.selected")])],
                                     { TapGridDSP() })

    static let sampleDelay = built("sampledelay", "SAMPLE DELAY", "Stereo sample-accurate offset", .delay,
                                   ["sample delay", "time alignment", "stereo offset", "phase"],
                                   Offset.params,
                                   [KitSection("SAMPLES", [.knob("offset.left"), .knob("offset.right"), .toggle("offset.link")]),
                                    KitSection("CHANNELS", [.toggle("offset.flipL"), .toggle("offset.flipR"), .toggle("offset.swap"), .knob("offset.output")])],
                                   { OffsetDSP() })
}

// Real existing modules wrapped as independent stock plug-ins. Parameter IDs remain
// native to the processor, but the source ID, face, state and automation are standalone.
final class StudioFXBridge: KitEffectDSP, KitSidechainDSP {
    private let processor: AudioProcessor
    private let specs: [ParameterSpec]
    private let previous: KitStore<Double>
    private var reading = ModuleTelemetry()
    private let gateResponse: Bool

    init(source: ProcessorDescriptor, gateResponse: Bool = false) {
        self.gateResponse = gateResponse
        processor = source.make()
        specs = source.parameters
        previous = KitStore(repeating: .nan, count: source.parameters.count)
    }

    deinit { previous.free() }

    var latencySamples: Int { processor.latencySamples }
    var silentTailSeconds: Double { processor.silentTailSeconds }
    // KitEffectProcessor expects negative GR; module telemetry stores positive GR.
    var gainReductionDB: Float { -reading.gainReductionDecibels }
    var readout: Float { reading.readout }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        processor.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames)
        for i in previous.indices { previous[i] = .nan }
        reading = ModuleTelemetry()
    }

    func reset() {
        processor.reset()
        reading = ModuleTelemetry()
    }

    var acceptsSidechain: Bool { (processor as? SidechainReceiver)?.acceptsSidechain == true }

    /// Forward the DAW's existing external sidechain to processors that support
    /// one. The other modules simply ignore it without adding DSP work.
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        (processor as? SidechainReceiver)?.setSidechain(left: left, right: right, frames: frames)
    }

    func process(_ block: StereoBlock, _ values: KitValues) {
        // No allocation or locking: only changed params are forwarded between
        // audio blocks, then the mature module's existing DSP renders the signal.
        for i in previous.indices {
            let value = values[i]
            if value != previous[i] {
                previous[i] = value
                processor.setParameter(specs[i].id, value: value)
            }
        }
        if gateResponse, let gate = processor as? SilenceModule {
            gate.response = SilenceModule.Response(rawValue: values.int(specs.count)) ?? .gate
            let ratio = values.int(specs.count + 1)
            gate.expansionRatio = ratio == 0 ? 1.5 : ratio == 2 ? 3 : ratio == 3 ? 4 : 2
        }
        processor.process(block)
        // Each telemetry snapshot must begin empty. Some modules merge peaks
        // into the supplied slot; retaining it would make the stock face's
        // level bars stick at a past maximum forever.
        reading = ModuleTelemetry()
        processor.publishTelemetry(into: &reading)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = reading.peakLeft
        out[1] = reading.peakRight
        out[2] = reading.gainReductionDecibels
        out[3] = reading.detectedHz
        out[4] = reading.referenceHz
        out[5] = reading.readout
        out[6] = reading.effectiveWet
    }
}

/// Each studio effect's accent, by category (the Library tile and the slot).
enum StudioFXAccent {
    static func of(_ category: EffectCategory) -> FaceAccent {
        switch category {
        case .metering: return FaceAccent(light: Color(red: 0.07, green: 0.60, blue: 0.43),
                                          dark: Color(red: 0.32, green: 0.97, blue: 0.72))
        case .imaging: return FaceAccent(light: Color(red: 0.19, green: 0.46, blue: 0.82),
                                         dark: Color(red: 0.40, green: 0.79, blue: 1.0))
        case .utility: return FaceAccent(light: Color(red: 0.47, green: 0.40, blue: 0.12),
                                         dark: Color(red: 0.99, green: 0.79, blue: 0.30))
        case .eq: return FaceAccent(light: Color(red: 0.47, green: 0.27, blue: 0.77),
                                    dark: Color(red: 0.77, green: 0.56, blue: 1.0))
        case .dynamics: return FaceAccent(light: Color(red: 0.09, green: 0.45, blue: 0.73),
                                          dark: Color(red: 0.38, green: 0.77, blue: 1.0))
        case .distortion: return FaceAccent(light: Color(red: 0.67, green: 0.28, blue: 0.16),
                                            dark: Color(red: 1.0, green: 0.54, blue: 0.38))
        case .delay: return FaceAccent(light: Color(red: 0.18, green: 0.48, blue: 0.63),
                                       dark: Color(red: 0.33, green: 0.87, blue: 0.96))
        default: return FaceAccent(light: Color(red: 0.48, green: 0.31, blue: 0.69),
                                    dark: Color(red: 0.72, green: 0.58, blue: 0.94))
        }
    }
}
