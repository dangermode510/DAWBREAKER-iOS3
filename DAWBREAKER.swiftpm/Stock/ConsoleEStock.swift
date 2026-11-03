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
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    @MainActor init() {
        model = StripModel()
        processor = ConsoleEProcessor(parameters: parameters)
        let mailbox = parameters, readout = self.readout
        model.parameterChanged = { parameter, value in
            mailbox.publish(parameter: parameter, value: value)
            readout.report(parameter.spec.name.uppercased(), ConsoleEStock.text(parameter, value))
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

    init(parameters: CEParameterMailbox) {
        self.parameters = parameters
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        dsp.prepare(sampleRate: sampleRate)
        dsp.reset()
    }

    func reset() { dsp.reset() }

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
        meters.write(dsp: dsp)
        dsp.resetMeters()
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        slot.gainReductionDecibels = dsp.compressorReductionDB
        peakL = 0; peakR = 0
    }
}

enum ConsoleEStock {
    static let descriptor = StockDescriptor(
        typeID: "danger.consolee",
        displayName: "CONSOLE E",
        subtitle: "SSL E-style channel strip · EQ, gate, compressor",
        kind: .audioEffect,
        category: .dynamics,
        searchTags: ["ssl", "channel strip", "console", "eq", "compressor", "gate", "strip", "e series"],
        make: { MainActor.assumeIsolated { ConsoleEInstance() } }
    )

    /// The control's value as the control bar's readout shows it.
    static func text(_ p: StripParameter, _ v: Float) -> String {
        let s = p.spec
        if s.discrete && s.minValue == 0 && s.maxValue == 1 { return v > 0.5 ? "ON" : "OFF" }
        if s.discrete { return "\(Int(v.rounded()))" }
        if (p == .hpf || p == .lpf) && v <= 0 { return "OFF" }
        if s.unit == "dB" { return String(format: "%+.1f dB", v) }
        if s.unit == ":1" { return String(format: "%.1f:1", v) }
        if s.unit == "Hz" && v >= 1000 { return String(format: "%.2f kHz", v / 1000) }
        return StockReadoutCoalescer.number(Double(v), s.unit)
    }

    static let parameters: [ParameterSpec] = StripParameter.allCases.map { p in
        ParameterSpec(id: ParameterID("consolee.\(p.rawValue)"), label: p.spec.name.uppercased(),
                      minimum: Double(p.spec.minValue), maximum: Double(p.spec.maxValue),
                      defaultValue: Double(p.spec.defaultValue), unit: .none,
                      taper: p.spec.logarithmic ? .logarithmic : .linear, smoothingSeconds: 0)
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
