// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation
import SwiftUI

// MARK: - BreakBoss as a built-in instrument
//
// The same KnockEngine and KnockController (plug-in mode) the BreakBoss app and its AUv3 use,
// with the whole stock sample library bundled. The DAW feeds it MIDI with sample offsets and
// its clock (tempo, beat, playing) exactly as a host does; the full BreakBoss face opens in
// the plug-in window.

final class BreakBossInstance: StockInstance {
    let engine: KnockEngine
    let controller: KnockController
    let drums: BreakBossDrums
    /// BreakBoss already writes its own screen readout for every knob, switch and mode; the
    /// control bar shows the same title and value.
    var parameterReadout: ((String, String) -> Void)?
    private var readoutSubscription: AnyCancellable?

    init() {
        engine = KnockEngine()
        controller = KnockController(engine: engine, isPlugin: true)
        drums = BreakBossDrums(engine: engine, controller: controller)
        readoutSubscription = controller.$readout.dropFirst().compactMap { $0 }.removeDuplicates()
            .sink { [weak self] r in self?.parameterReadout?(r.title, r.value) }
    }

    var audioProcessor: AudioProcessor? { nil }
    var instrument: StockInstrument? { drums }

    func stateData() -> Data? { controller.stateData() }
    func restore(_ data: Data) { controller.restore(data) }

    @MainActor func makeFace() -> AnyView {
        AnyView(BBFaceplateView(controller: controller).preferredColorScheme(.dark))
    }
}

final class BreakBossDrums: StockInstrument {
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
            engine.hostMIDI(offset: max(0, Int(e.sampleOffset)), status: e.b0, data1: e.b1, data2: e.b2)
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
}

enum BreakBossStock {
    static let descriptor = StockDescriptor(
        typeID: "danger.breakboss",
        displayName: "BREAKBOSS",
        subtitle: "Drum machine · pads, sequencer, stock kits",
        kind: .instrument,
        category: nil,
        searchTags: ["drums", "drum machine", "pads", "beats", "kit", "sampler", "sequencer", "knock"],
        make: { BreakBossInstance() }
    )
}
