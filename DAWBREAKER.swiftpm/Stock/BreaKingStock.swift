// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - BreaKing as a built-in instrument
//
// BreaKing's own code (Stock/BreakBoss/, owned here) with its whole stock sample library: the
// same KnockEngine, KnockController (plug-in mode) and faceplate its AUv3 shows in a host. The
// DAW feeds it MIDI with sample offsets and its clock (tempo, beat, playing) exactly as a host
// does; every knob and switch is an automation lane, like the AUv3's parameters. No BreaKing
// app is needed: an old song's BreaKing AUv3 opens as this (Stock/BuiltInApps.swift).

final class BreaKingInstance: StockInstance {
    let engine: KnockEngine
    let controller: KnockController
    let drums: BreaKingDrums
    private let readout = StockReadoutCoalescer()
    /// Learn MIDI and the Quick Track card: the control moved on the face (Stock/StockHostControl.swift).
    let touches = StockTouchCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    init() {
        engine = KnockEngine()
        controller = KnockController(engine: engine, isPlugin: true)
        drums = BreaKingDrums(engine: engine, controller: controller)
        let readout = self.readout
        let touches = self.touches
        controller.onParameterChanged = { p, v in
            readout.report(p.name.uppercased(), p.text(v))
            touches.report(BreaKingStock.parameterID(p))
        }
        controller.outputsChanged = { [weak self] in self?.outputRoutesChanged?() }
    }

    /// The pads the engine was last told play into their own output (bit per pad).
    private var sentOutputs: Int32 = 0
    var outputRoutesChanged: (() -> Void)?

    var audioProcessor: AudioProcessor? { nil }
    var instrument: StockInstrument? { drums }

    func stateData() -> Data? { controller.stateData() }
    func restore(_ data: Data) { controller.restore(data) }

    @MainActor func makeFace() -> AnyView {
        AnyView(BBFaceplateView(controller: controller).preferredColorScheme(.dark).stockPointer())
    }
}

/// The engine-side driver: MIDI in with sample offsets, the DAW's clock, BreaKing's render out.
/// Automation lanes reach the engine the way a host's parameter events do.
final class BreaKingDrums: StockInstrument, StockAutomatedInstrument, StockMultiOutput {
    private let engine: KnockEngine
    private let controller: KnockController
    private var clock: HostClockBox?

    init(engine: KnockEngine, controller: KnockController) {
        self.engine = engine
        self.controller = controller
    }

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        self.clock = clock
        let changed = abs(engine.sampleRate - sampleRate) > 1
        engine.prepare(sampleRate: sampleRate, maxFrames: maximumFrames)
        if changed {
            let controller = self.controller
            if Thread.isMainThread { controller.rebuildKit() } else { DispatchQueue.main.async { controller.rebuildKit() } }
        }
    }

    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int) {
        for i in 0..<midiCount {
            let e = midi[i]
            engine.hostMIDI(offset: max(0, Int(e.sampleOffset)), status: e.b0, data1: e.b1, data2: e.b2,
                            fromTrack: e.port == MidiTrackPlayer.regionPort, nativeVelocity: e.ump != nil ? e.velocityUnit : nil)
        }
        var host = BBHostTiming()
        if let clock {
            host.tempo = clock.tempo
            host.beat = clock.beat
            host.playing = clock.playing
        }
        engine.render(frames: block.frames, left: block.left, right: block.right, host: host)
    }

    func allNotesOff() {}

    /// Each pad's own output (its Output set to an aux): OUT 1 … 12 = pads 1 … 12.
    var auxOutputCount: Int { Pad.count }
    func auxOutput(_ i: Int) -> (left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        engine.padOutput(i)
    }

    /// LOOP mode: the loop's hits are what the track records (Model/Session+BreaKingPads.swift).
    var playsOwnNotes: Bool { engine.loopPlaysHits }

    func forEachOwnNote(_ visit: (Int, UInt8, UInt8, UInt8) -> Void) {
        for i in 0..<engine.loopNoteCount {
            let n = engine.loopNotes[i]
            visit(Int(n.frame), n.velocity > 0 ? 0x90 : 0x80, n.note, n.velocity)
        }
    }

    /// Audio thread, before the block renders.
    func setAutomatedValue(_ id: String, _ value: Double) {
        guard value.isFinite, let p = BreaKingStock.param(ParameterID(id)) else { return }
        engine.hostParameter(p, Float(value))
    }
}

enum BreaKingStock {
    static let typeID = "danger.breakboss"
    private static let prefix = "breaking."

    static func parameterID(_ p: KParam) -> ParameterID { ParameterID(prefix + p.id) }
    static func param(_ id: ParameterID) -> KParam? {
        guard id.rawValue.hasPrefix(prefix) else { return nil }
        let key = String(id.rawValue.dropFirst(prefix.count))
        return KParam.allCases.first { $0.id == key }
    }

    /// Each control as an automation lane, with BreaKing's own 0…1 values (switches by position).
    static func spec(_ p: KParam) -> ParameterSpec {
        let label = p.name.uppercased()
        if let steps = p.steps, steps > 1 {
            return .steps(parameterID(p), label: label, names: (0..<steps).map { p.text(Float($0)) },
                          defaultIndex: min(max(Int(p.defaultValue.rounded()), 0), steps - 1))
        }
        return ParameterSpec(id: parameterID(p), label: label, minimum: 0, maximum: 1,
                             defaultValue: Double(p.defaultValue), unit: .none, taper: .linear)
    }

    static let specs: [ParameterSpec] = KParam.allCases.map(spec)

    /// The value a saved state holds (an empty lane's flat line).
    static func value(_ id: ParameterID, _ data: Data?) -> Double? {
        guard let p = param(id), let data, let state = try? JSONDecoder().decode(KnockState.self, from: data) else { return nil }
        return state.values[p.id].map(Double.init)
    }

    static let descriptor = StockDescriptor(
        typeID: typeID,
        displayName: "BREAKING",
        subtitle: "Drum machine · kits, patterns, sampler, 808",
        kind: .instrument,
        category: nil,
        searchTags: ["breaking", "breakboss", "drums", "drum machine", "beat", "beats", "kit", "pattern", "sampler", "808", "pads", "sequencer"],
        make: { BreaKingInstance() },
        automation: StockAutomation(
            specs: { _ in BreaKingStock.specs },
            spec: { id in BreaKingStock.param(id).map(BreaKingStock.spec) },
            value: { id, data in BreaKingStock.value(id, data) }
        ),
        instrumentCategory: .drums
    )
}

// MARK: Learn MIDI and Quick Track cards (BreaKing's face keeps its own state)

extension BreaKingInstance: StockHostControl {
    var controlTouched: ((ParameterID) -> Void)? {
        get { touches.output }
        set { touches.output = newValue }
    }

    var hostSpecs: [ParameterSpec] { BreaKingStock.specs }
    func hostSpec(_ id: ParameterID) -> ParameterSpec? { BreaKingStock.param(id).map(BreaKingStock.spec) }

    @MainActor func hostValue(_ id: ParameterID) -> Double? {
        BreaKingStock.param(id).map { Double(controller.value($0)) }
    }

    @MainActor func hostSet(_ id: ParameterID, _ value: Double) {
        guard let p = BreaKingStock.param(id), value.isFinite else { return }
        controller.set(p, Float(value), fromHost: true)      // the face, the saved state and the sound follow
    }
}

// MARK: Pad outputs (a pad's Output menu: an aux, or Main)

extension BreaKingInstance: StockLiveOutputs {
    var outputRoutes: [String] { controller.state.pads.map { $0.outputBus ?? "" } }

    /// Only pads whose aux exists leave the mix: a pad routed to an aux that has gone plays
    /// through BreaKing's main output again.
    func outputsRouted(_ outputs: Set<Int>, auxes: [(id: String, name: String)]) {
        let offered = auxes.map { PadOutputs.Aux(id: $0.id, name: $0.name) }
        if controller.hostAuxes != offered { controller.hostAuxes = offered }
        let mask = outputs.filter { (0..<Pad.count).contains($0) }.reduce(Int32(0)) { $0 | (1 << Int32($1)) }
        guard mask != sentOutputs else { return }
        sentOutputs = mask
        engine.send(KEvent(kind: .padOutputs, a: mask))
    }
}
