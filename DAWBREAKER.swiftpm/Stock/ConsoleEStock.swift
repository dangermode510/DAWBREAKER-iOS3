// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Console E's DSP on every channel strip
//
// Console E is not a plug-in: every track, bus and the master has its own Console E strip
// (the Alternate mixer's channel section, UI/AltConsoleE.swift). This processor runs that
// strip: ChannelStripDSP behind a parameter mailbox, so knob moves reach the DSP between blocks.

final class ConsoleEProcessor: AudioProcessor {
    let typeID = ConsoleEStock.typeID
    let latencySamples = 0
    private let dsp = ChannelStripDSP(sampleRate: 48_000)
    private let parameters: CEParameterMailbox
    /// The compressor's and gate's deepest gain reduction (dB) in the block just processed, for
    /// the strip's GR lamps. Read here: the DSP clears its own figures at the end of every block.
    private(set) var compressorReductionDB: Float = 0
    private(set) var gateReductionDB: Float = 0

    init(parameters: CEParameterMailbox) {
        self.parameters = parameters
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        dsp.prepare(sampleRate: sampleRate)
        dsp.reset()
    }

    func reset() { dsp.reset(); clearReduction() }

    /// The channel's "consolee.<index>" values, mirrored into Console E's own map by raw index.
    func setParameter(_ id: ParameterID, value: Double) {
        guard let p = ConsoleEStock.stripParameter(id) else { return }
        parameters.publish(parameter: p, value: Float(value))
    }

    func process(_ block: StereoBlock) {
        parameters.apply(to: dsp)
        let l = block.left, r = block.right
        for i in 0..<block.frames {
            let out = dsp.process(left: l[i], right: r[i])
            l[i] = out.0
            r[i] = out.1
        }
        compressorReductionDB = dsp.compressorReductionDB
        gateReductionDB = dsp.gateReductionDB
        dsp.resetMeters()
    }

    /// Skipped blocks (every control at its default) reduce nothing.
    func clearReduction() { compressorReductionDB = 0; gateReductionDB = 0 }

    /// The strip has no plug-in slot to report to: its GR lamps read the figures above.
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

enum ConsoleEStock {
    /// The id the Console E plug-in had before it left the 500 RACK. Songs that still carry one
    /// open with that bay empty (ProjectStore.repair).
    static let typeID = "danger.consolee"

    /// The control's value as every readout shows it (the panel's value tag, the control bar,
    /// Quick Track, automation): Console E's own text, with its unit (`CEParameterSpec.formatted`).
    static func text(_ p: StripParameter, _ v: Float) -> String {
        let s = p.spec
        if s.discrete && !(s.minValue == 0 && s.maxValue == 1) && p != .hpfSlope { return "\(Int(v.rounded()))" }
        return s.formatted(v)
    }

    // MARK: The channel's built-in Console E strip (2026-11-04)
    //
    // Every track, bus and the master has a Console E strip of its own, the same DSP as the
    // plug-in (ChannelStripDSP through its parameter mailbox). Its values are kept in the
    // channel's `console` values under the plug-in's own ids ("consolee.<index>"), next to the
    // DESK console's "desk.*" ones, so saving, undo, Copy / Paste Channel Strip Setting and the
    // parameter path all work unchanged. The DSP is skipped until a control moves off its default.

    static func isChannelID(_ id: ParameterID) -> Bool { id.rawValue.hasPrefix("consolee.") }
    static func channelID(_ p: StripParameter) -> ParameterID { ParameterID("consolee.\(p.rawValue)") }
    static func stripParameter(_ id: ParameterID) -> StripParameter? {
        guard isChannelID(id), let i = Int(id.rawValue.dropFirst("consolee.".count)) else { return nil }
        return StripParameter(rawValue: i)
    }
    static func channelSpec(_ id: ParameterID) -> ParameterSpec? {
        guard isChannelID(id), let i = Int(id.rawValue.dropFirst("consolee.".count)), parameters.indices.contains(i) else { return nil }
        return parameters[i]
    }
    /// True when any Console E control of the channel is away from its default, and the
    /// strip's console ON key is on (Model/ChannelConsole.swift).
    static func channelIsActive(_ values: ParameterValues) -> Bool {
        if ChannelConsole.isOff(values) { return false }
        for p in StripParameter.allCases {
            if let v = values[channelID(p)], abs(Float(v) - p.spec.defaultValue) > 1e-5 { return true }
        }
        return false
    }

    static let parameters: [ParameterSpec] = StripParameter.allCases.map { p in
        // Switches and selectors are steps (Quick Track shows them as keys, each named as the panel names it).
        if p.spec.discrete {
            let values = Array(Int(p.spec.minValue)...Int(p.spec.maxValue))
            return ParameterSpec.steps(ParameterID("consolee.\(p.rawValue)"), label: p.spec.name.uppercased(),
                                       names: values.map { text(p, Float($0)) }, defaultIndex: Int(p.spec.defaultValue) - values[0])
        }
        return ParameterSpec(id: ParameterID("consolee.\(p.rawValue)"), label: p.spec.name.uppercased(),
                             minimum: Double(p.spec.minValue), maximum: Double(p.spec.maxValue),
                             defaultValue: Double(p.spec.defaultValue), unit: .none,
                             // A filter that runs OUT, then up from 16 Hz (HPF) or 3 kHz (LPF), as on the panel.
                             taper: p.spec.logarithmic ? (p.spec.minValue == 0 ? .offThenLog : .logarithmic) : .linear, smoothingSeconds: 0,
                             logFloor: p.spec.logarithmic && p.spec.minValue == 0 ? Double(p.spec.denormalized(ParameterTaper.offStretch)) : 0)
    }
}
