// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation
import SwiftUI

// MARK: - Console E as a built-in audio effect
//
// The same ChannelStripDSP, parameter mailbox, meter mailbox and StripModel the Console E
// app and its AUv3 use. The strip face opens in the plug-in window; knob moves go through
// the mailbox to the DSP between blocks, meters come back the other way at 30 Hz.

final class ConsoleEInstance: StockInstance {
    let model: StripModel
    let processor: ConsoleEProcessor
    private let parameters = CEParameterMailbox()
    private var nameSubscription: AnyCancellable?
    private let readout = StockReadoutCoalescer()
    /// Learn MIDI: the control moved by hand (Stock/StockHostControl.swift).
    let touches = StockTouchCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    @MainActor init() {
        model = StripModel()
        processor = ConsoleEProcessor(parameters: parameters)
        let mailbox = parameters, readout = self.readout, touches = self.touches
        model.parameterChanged = { parameter, value in
            mailbox.publish(parameter: parameter, value: value)
            readout.report(parameter.spec.name.uppercased(), ConsoleEStock.text(parameter, value))
            touches.report(ConsoleEStock.channelID(parameter))           // Learn MIDI
        }
        for p in StripParameter.allCases { mailbox.publish(parameter: p, value: model.values[p.rawValue]) }
    }

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }

    func stateData() -> Data? {
        MainActor.assumeIsolated { try? JSONEncoder().encode(model.currentPreset) }
    }

    func restore(_ data: Data) {
        guard let preset = try? JSONDecoder().decode(StripPreset.self, from: data) else { return }
        MainActor.assumeIsolated {
            model.replaceValues(preset.values, name: preset.name)
            for p in StripParameter.allCases { parameters.publish(parameter: p, value: model.values[p.rawValue]) }
        }
    }

    @MainActor func makeFace() -> AnyView {
        // DAWBREAKER's own 500-series Console E panel (the app and its AUv3 keep their face).
        AnyView(ConsoleEPanelFace(model: model, meters: processor.meters))
    }
}

final class ConsoleEProcessor: AudioProcessor {
    let typeID = ConsoleEStock.descriptor.typeID
    let latencySamples = 0
    let meters = MeterMailbox()
    private let dsp = ChannelStripDSP(sampleRate: 48_000)
    private let parameters: CEParameterMailbox
    private var peakL: Float = 0, peakR: Float = 0
    /// The compressor's and gate's deepest gain reduction (dB) in the block just processed. The
    /// DSP's own figures are cleared at the end of every block (after the meter mailbox has them),
    /// so they read 0 by the time the channel asked for them: the mixer's GR lamps never lit.
    private(set) var compressorReductionDB: Float = 0
    private(set) var gateReductionDB: Float = 0
    /// The deepest compressor reduction since the plug-in slot last published.
    private var slotReductionDB: Float = 0

    init(parameters: CEParameterMailbox) {
        self.parameters = parameters
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        dsp.prepare(sampleRate: sampleRate)
        dsp.reset()
    }

    func reset() { dsp.reset(); clearReduction(); slotReductionDB = 0 }

    /// The DAW's generic path mirrors into Console E's own map by raw index.
    func setParameter(_ id: ParameterID, value: Double) {
        guard id.rawValue.hasPrefix("consolee."), let index = Int(id.rawValue.dropFirst("consolee.".count)),
              let p = StripParameter(rawValue: index) else { return }
        parameters.publish(parameter: p, value: Float(value))
    }

    func process(_ block: StereoBlock) {
        parameters.apply(to: dsp)
        let l = block.left, r = block.right
        var pl = peakL, pr = peakR
        for i in 0..<block.frames {
            let out = dsp.process(left: l[i], right: r[i])
            l[i] = out.0
            r[i] = out.1
            let a = abs(out.0), b = abs(out.1)
            if a > pl { pl = a }
            if b > pr { pr = b }
        }
        peakL = pl; peakR = pr
        compressorReductionDB = dsp.compressorReductionDB
        gateReductionDB = dsp.gateReductionDB
        slotReductionDB = max(slotReductionDB, compressorReductionDB)
        meters.write(dsp: dsp)
        dsp.resetMeters()
    }

    /// Skipped blocks (every control at its default) reduce nothing.
    func clearReduction() { compressorReductionDB = 0; gateReductionDB = 0 }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        slot.gainReductionDecibels = slotReductionDB
        peakL = 0; peakR = 0; slotReductionDB = 0
    }
}

enum ConsoleEStock {
    static let descriptor = StockDescriptor(
        typeID: "danger.consolee",
        displayName: "CONSOLE E",
        subtitle: "British console channel strip · EQ, gate, compressor",
        kind: .audioEffect,
        category: .dynamics,
        searchTags: ["british", "channel strip", "console", "eq", "compressor", "gate", "strip", "e series"],
        make: { MainActor.assumeIsolated { ConsoleEInstance() } }
    )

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

/// Console E's strip in the plug-in window, with its meters refreshed at 30 Hz.
struct ConsoleEFaceView: View {
    @ObservedObject var model: StripModel
    let meters: MeterMailbox
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        CEChannelStripView(model: model)
            .background(Color(red: 0.035, green: 0.065, blue: 0.075))
            .onReceive(tick) { _ in
                if let m = meters.read() {
                    model.updateMeters(inputL: m.inputL, inputR: m.inputR, outputL: m.outputL, outputR: m.outputR,
                                       comp: m.comp, gate: m.gate, headroom: m.headroom)
                }
            }
    }
}
