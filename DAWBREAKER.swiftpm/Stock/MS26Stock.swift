// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AudioToolbox
import AVFoundation
import Foundation
import SwiftUI

// MARK: - MS26 as a built-in instrument
//
// The same AudioEngineHost (in its plug-in mode), MIDIManager and PresetStore the MS26 app
// and its AUv3 use. The DAW feeds it MIDI with sample offsets through the same
// `renderForHost` path a DAW host uses, built as a chain of AURenderEvents from preallocated
// storage, and gives it the DAW's clock through the musical-context and transport blocks
// (so HOST SYNC and LFO SYNC follow the DAW). The full MS26 screen opens in the plug-in window.

final class MS26Instance: StockInstance {
    let engine: AudioEngineHost
    let midi: MIDIManager
    let presets: PresetStore
    let synth: MS26Synth
    private let readout = StockReadoutCoalescer()
    /// Learn MIDI and the Quick Track card: the control moved on the panel (Stock/StockHostControl.swift).
    let touches = StockTouchCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    init() {
        engine = AudioEngineHost(hosting: .plugin)
        midi = MIDIManager(engine: engine, listensToHardware: false)   // the DAW routes MIDI
        presets = PresetStore(engine: engine)
        synth = MS26Synth(engine: engine)
        let readout = self.readout
        let touches = self.touches
        engine.onParameterChangedForHost = { index, value in
            guard let spec = MS26Stock.spec(index) else { return }
            readout.report(spec.label.uppercased(), MS26Stock.text(spec, value))
            touches.report(MS26Stock.parameterID(index))
        }
    }

    var audioProcessor: AudioProcessor? { nil }
    var instrument: StockInstrument? { synth }

    func stateData() -> Data? { engine.pluginStateData() }
    func restore(_ data: Data) { _ = engine.restorePluginState(data) }

    @MainActor func makeFace() -> AnyView {
        AnyView(HardwareSynthScreen(engine: engine, midi: midi, presets: presets))
    }
}

/// The engine-side driver: MIDI events in, MS26's render out. Automation lanes reach it as
/// parameter events at the head of the next render, the way a DAW automates its AUv3.
final class MS26Synth: StockInstrument, StockAutomatedInstrument {
    private let engine: AudioEngineHost
    private let events: UnsafeMutablePointer<AURenderEvent>
    private let eventCapacity = 512
    /// Audio thread: lane values waiting for the next render (index, host value).
    private let automation: UnsafeMutablePointer<(index: Int, value: AUValue)>
    private let automationCapacity = 64
    private var automationCount = 0
    private let outputList: UnsafeMutableAudioBufferListPointer
    private var clock: HostClockBox?
    private var sampleTime: Double = 0

    init(engine: AudioEngineHost) {
        self.engine = engine
        events = .allocate(capacity: eventCapacity)
        events.initialize(repeating: AURenderEvent(), count: eventCapacity)
        automation = .allocate(capacity: automationCapacity)
        automation.initialize(repeating: (0, 0), count: automationCapacity)
        outputList = AudioBufferList.allocate(maximumBuffers: 2)
    }

    deinit {
        events.deallocate()
        automation.deallocate()
        free(outputList.unsafeMutablePointer)
    }

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        self.clock = clock
        // The same two blocks a DAW host hands an AUv3, answered from the DAW's own clock.
        let musical: AUHostMusicalContextBlock = { [weak clock] tempo, beatsPerBar, beatUnit, beat, samplesToNextBeat, barStart in
            guard let clock else { return false }
            tempo?.pointee = clock.tempo
            beatsPerBar?.pointee = clock.beatsPerBar
            beatUnit?.pointee = 4
            beat?.pointee = clock.beat
            let framesPerBeat = clock.sampleRate * 60 / max(clock.tempo, 1)
            samplesToNextBeat?.pointee = Int((ceil(clock.beat) - clock.beat) * framesPerBeat)
            barStart?.pointee = floor(clock.beat / max(clock.beatsPerBar, 1)) * clock.beatsPerBar
            return true
        }
        let transport: AUHostTransportStateBlock = { [weak clock] flags, position, cycleStart, cycleEnd in
            guard let clock else { return false }
            flags?.pointee = clock.playing ? [.moving] : []
            position?.pointee = clock.beat * clock.sampleRate * 60 / max(clock.tempo, 1)
            cycleStart?.pointee = 0
            cycleEnd?.pointee = 0
            return true
        }
        engine.prepareForHost(sampleRate: sampleRate, musicalContext: musical, transportState: transport)
    }

    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int) {
        let n = block.frames
        // Build the AURenderEvent chain the host path expects, in preallocated storage:
        // automation first (it sets the knobs this block plays with), then the MIDI.
        let lanes = min(automationCount, eventCapacity)
        for i in 0..<lanes {
            var ev = AURenderEvent()
            ev.parameter.eventType = .parameter
            ev.parameter.eventSampleTime = AUEventSampleTime(sampleTime)
            ev.parameter.rampDurationSampleFrames = 0
            ev.parameter.parameterAddress = AUParameterAddress(automation[i].index)
            ev.parameter.value = automation[i].value
            ev.parameter.next = nil
            events[i] = ev
        }
        automationCount = 0
        let count = min(midiCount, eventCapacity - lanes)
        for i in 0..<count {
            let e = midi[i]
            var ev = AURenderEvent()
            ev.MIDI.eventType = .MIDI
            ev.MIDI.eventSampleTime = AUEventSampleTime(sampleTime) + AUEventSampleTime(max(0, Int(e.sampleOffset)))
            ev.MIDI.cable = 0
            ev.MIDI.length = UInt16(e.length)
            ev.MIDI.data = (e.b0, e.b1, e.b2)
            ev.MIDI.next = nil
            events[lanes + i] = ev
        }
        let total = lanes + count
        if total > 1 {
            for i in 0..<(total - 1) { events[i].head.next = events + i + 1 }
        }
        outputList[0].mData = UnsafeMutableRawPointer(block.left)
        outputList[0].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
        outputList[0].mNumberChannels = 1
        outputList[1].mData = UnsafeMutableRawPointer(block.right)
        outputList[1].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
        outputList[1].mNumberChannels = 1
        _ = engine.renderForHost(frameCount: n, output: outputList.unsafeMutablePointer, sampleTime: sampleTime,
                                 events: total > 0 ? UnsafePointer(events) : nil)
        sampleTime += Double(n)
    }

    func allNotesOff() { engine.releaseHeldNotes() }

    /// Audio thread, before `render`: a lane's value ("ms26.N", in host values). The panel's
    /// knob follows on the main thread.
    func setAutomatedValue(_ id: String, _ value: Double) {
        guard value.isFinite, automationCount < automationCapacity, let i = MS26Stock.index(of: ParameterID(id)) else { return }
        automation[automationCount] = (i, AUValue(value))
        automationCount += 1
    }
}

enum MS26Stock {
    /// The panel control behind a parameter index (knobs, switches, OUTPUT).
    static func spec(_ index: Int) -> PanelKnobSpec? {
        AudioEngineHost.hostParameterSpecs.first { $0.parameter == index }
    }

    /// The host's ID for a panel control ("ms26.12") and back.
    static func parameterID(_ index: Int) -> ParameterID { ParameterID("ms26.\(index)") }
    static func index(of id: ParameterID) -> Int? {
        guard id.rawValue.hasPrefix("ms26."), let i = Int(id.rawValue.dropFirst("ms26.".count)), spec(i) != nil else { return nil }
        return i
    }

    /// A panel control as the parameter map's spec, in host values: a selector counts its
    /// positions (shown 1, 2, 3…), a knob keeps its own range and law.
    static func parameterSpec(_ k: PanelKnobSpec) -> ParameterSpec {
        let label = k.label.uppercased()
        if let values = k.values, values.count > 1 {
            return .steps(parameterID(k.parameter), label: label, names: (1...values.count).map { "\($0)" },
                          defaultIndex: values.indices.min { abs(values[$0] - k.defaultValue) < abs(values[$1] - k.defaultValue) } ?? 0)
        }
        return ParameterSpec(id: parameterID(k.parameter), label: label, minimum: k.minimum, maximum: max(k.maximum, k.minimum + 1e-6),
                             defaultValue: k.defaultValue, unit: .none, taper: k.law == "log" && k.minimum > 0 ? .logarithmic : .linear)
    }

    /// Every panel control, in parameter order (OUTPUT included).
    static let specs: [ParameterSpec] = AudioEngineHost.hostParameterSpecs.map(parameterSpec)

    /// The control's value as the control bar's readout shows it: a selector's position
    /// (1, 2, 3…), otherwise the knob's own number.
    static func text(_ spec: PanelKnobSpec, _ v: Float) -> String {
        if let values = spec.values, let i = values.firstIndex(where: { abs($0 - Double(v)) < 1e-4 }) { return "\(i + 1)" }
        return StockReadoutCoalescer.number(Double(v), "")
    }

    static let descriptor = StockDescriptor(
        typeID: "danger.ms26",
        displayName: "MS26",
        subtitle: "MS-20-style analog synthesizer",
        kind: .instrument,
        category: nil,
        searchTags: ["synth", "analog", "ms-20", "ms20", "bass", "lead", "patch", "sequencer"],
        make: { MS26Instance() },
        instrumentCategory: .synthesizer
    )
}

// MARK: - No dependency on the separate MS26 app
//
// MS26 is compiled into DAWBREAKER. The MS26 app's own AUv3 (if that app is also on the iPad)
// is never listed or loaded: a project, patch or recent pick that used it gets the built-in
// MS26 instead, with the sound it had when its state can be read.

extension MS26Stock {
    /// The MS26 app's AUv3 (Danger Audio, subtype 'ms26'), by code or by name.
    static func isAppAUv3(_ c: AUv3Component) -> Bool {
        guard PluginRegistry.isDangerAudio(c) else { return false }
        if AUv3Component.fourCC(c.subType).lowercased() == "ms26" { return true }
        return c.name.lowercased().replacingOccurrences(of: " ", with: "") == "ms26"
    }

    /// The built-in MS26 for a source that named the app's AUv3; anything else unchanged.
    static func builtIn(_ source: PluginSource) -> PluginSource {
        if let c = source.auv3Component, isAppAUv3(c) { return .internalModule(typeID: descriptor.typeID) }
        return source
    }

    /// An instrument slot that held the app's AUv3 becomes the built-in MS26: same slot id,
    /// volume and (when the AUv3's saved state carries an MS26 patch) the same sound.
    static func builtIn(_ slot: InstrumentSlot) -> InstrumentSlot {
        guard let c = slot.source.auv3Component, isAppAUv3(c) else { return slot }
        var s = slot
        s.source = .internalModule(typeID: descriptor.typeID)
        s.auState = stateFromAUFullState(slot.auState)
        return s
    }

    static func builtIn(_ track: inout Track) {
        if let i = track.instrument { track.instrument = builtIn(i) }
    }

    /// The MS26 state inside an AUv3 `fullState` property list (wherever the plug-in kept it:
    /// as data, as JSON text, or as the dictionary itself). Nil when there is none.
    static func stateFromAUFullState(_ data: Data?) -> Data? {
        guard let data else { return nil }
        if isState(data) { return data }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        return findState(plist, depth: 0)
    }

    static func isState(_ data: Data) -> Bool {
        guard let state = try? JSONDecoder().decode(AudioEngineHost.PluginState.self, from: data) else { return false }
        return PresetStore.acceptedValueCounts.contains(state.values.count)
    }

    private static func findState(_ value: Any, depth: Int) -> Data? {
        guard depth < 6 else { return nil }
        if let d = value as? Data {
            if isState(d) { return d }
            if let inner = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil), !(inner is Data) {
                return findState(inner, depth: depth + 1)
            }
            return nil
        }
        if let s = value as? String, let d = s.data(using: .utf8) { return isState(d) ? d : nil }
        if let dict = value as? [String: Any] {
            if JSONSerialization.isValidJSONObject(dict), let d = try? JSONSerialization.data(withJSONObject: dict), isState(d) { return d }
            for key in dict.keys.sorted() { if let found = findState(dict[key]!, depth: depth + 1) { return found } }
            return nil
        }
        if let list = value as? [Any] {
            for item in list { if let found = findState(item, depth: depth + 1) { return found } }
        }
        return nil
    }
}
