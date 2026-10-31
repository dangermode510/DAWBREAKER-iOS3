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

    init() {
        engine = AudioEngineHost(hosting: .plugin)
        midi = MIDIManager(engine: engine, listensToHardware: false)   // the DAW routes MIDI
        presets = PresetStore(engine: engine)
        synth = MS26Synth(engine: engine)
    }

    var audioProcessor: AudioProcessor? { nil }
    var instrument: StockInstrument? { synth }

    func stateData() -> Data? { engine.pluginStateData() }
    func restore(_ data: Data) { _ = engine.restorePluginState(data) }

    @MainActor func makeFace() -> AnyView {
        AnyView(HardwareSynthScreen(engine: engine, midi: midi, presets: presets))
    }
}

/// The engine-side driver: MIDI events in, MS26's render out.
final class MS26Synth: StockInstrument {
    private let engine: AudioEngineHost
    private let events: UnsafeMutablePointer<AURenderEvent>
    private let eventCapacity = 512
    private let outputList: UnsafeMutableAudioBufferListPointer
    private var clock: HostClockBox?
    private var sampleTime: Double = 0

    init(engine: AudioEngineHost) {
        self.engine = engine
        events = .allocate(capacity: eventCapacity)
        events.initialize(repeating: AURenderEvent(), count: eventCapacity)
        outputList = AudioBufferList.allocate(maximumBuffers: 2)
    }

    deinit {
        events.deallocate()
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
        // Build the AURenderEvent chain the host path expects, in preallocated storage.
        let count = min(midiCount, eventCapacity)
        for i in 0..<count {
            let e = midi[i]
            var ev = AURenderEvent()
            ev.MIDI.eventType = .MIDI
            ev.MIDI.eventSampleTime = AUEventSampleTime(sampleTime) + AUEventSampleTime(max(0, Int(e.sampleOffset)))
            ev.MIDI.cable = 0
            ev.MIDI.length = UInt16(e.length)
            ev.MIDI.data = (e.b0, e.b1, e.b2)
            ev.MIDI.next = nil
            events[i] = ev
        }
        if count > 1 {
            for i in 0..<(count - 1) { events[i].MIDI.next = events + i + 1 }
        }
        outputList[0].mData = UnsafeMutableRawPointer(block.left)
        outputList[0].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
        outputList[0].mNumberChannels = 1
        outputList[1].mData = UnsafeMutableRawPointer(block.right)
        outputList[1].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
        outputList[1].mNumberChannels = 1
        _ = engine.renderForHost(frameCount: n, output: outputList.unsafeMutablePointer, sampleTime: sampleTime,
                                 events: count > 0 ? UnsafePointer(events) : nil)
        sampleTime += Double(n)
    }

    func allNotesOff() { engine.releaseHeldNotes() }
}

enum MS26Stock {
    static let descriptor = StockDescriptor(
        typeID: "danger.ms26",
        displayName: "MS26",
        subtitle: "MS-20-style analog synthesizer",
        kind: .instrument,
        category: nil,
        searchTags: ["synth", "analog", "ms-20", "ms20", "bass", "lead", "patch", "sequencer"],
        make: { MS26Instance() }
    )
}
