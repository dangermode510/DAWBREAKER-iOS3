// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - Built-in stock plug-ins
//
// Danger Audio's own apps compiled into DAWBREAKER: Red Clip, Console E, MS26 and BreakBoss.
// Each keeps its own code under Stock/<Name>/ (ported by tools/port_app.py, which renames the
// few top-level names that collide) and its own parameter map, presets and faceplate. The DAW
// sees each one through `StockPlugin`: a factory for the DSP, the face to show in the
// plug-in window, and a state blob to save with the project.
//
// The DSP objects are the same ones the apps and their AUv3s run; nothing is re-implemented.

/// A stock plug-in instance: the DSP processor plus the objects its face needs.
protocol StockInstance: AnyObject {
    /// Audio effects: the rack processor. nil for instruments (which render MIDI instead).
    var audioProcessor: AudioProcessor? { get }
    /// Instruments: the synth renderer. nil for effects.
    var instrument: StockInstrument? { get }
    /// Saved with the project, restored on load (the app's own preset format).
    func stateData() -> Data?
    func restore(_ data: Data)
    /// The plug-in's own face, shown in the plug-in window.
    @MainActor func makeFace() -> AnyView
}

/// A built-in instrument as the engine drives it: MIDI in with sample offsets, audio out.
protocol StockInstrument: AnyObject {
    /// Main thread, before the first render and after a sample-rate change.
    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox)
    /// Audio thread. Writes `frames` of stereo into the block.
    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int)
    /// Audio thread. Every voice off (track removed, transport panic).
    func allNotesOff()
}

/// The DAW's clock as a built-in instrument reads it on the audio thread (written by the
/// engine just before each render; whole-word fields, no lock).
final class HostClockBox {
    var tempo: Double = 120
    var beat: Double = 0           // quarter notes from song start at the block's first frame
    var playing = false
    var beatsPerBar: Double = 4
    var sampleRate: Double = 48000
}

struct StockDescriptor {
    let typeID: String
    let displayName: String
    let subtitle: String
    let kind: PluginKind
    /// Audio effects only (instruments carry no rack category).
    let category: EffectCategory?
    let searchTags: [String]
    /// Makes a fresh, independent instance (DSP + face model). Main thread.
    let make: () -> StockInstance
}

enum StockCatalog {
    static let all: [StockDescriptor] = [
        RedClipStock.descriptor,
        ConsoleEStock.descriptor,
        MS26Stock.descriptor,
        BreakBossStock.descriptor
    ]

    static func descriptor(for typeID: String) -> StockDescriptor? { all.first { $0.typeID == typeID } }
    static func stock(of kind: PluginKind) -> [StockDescriptor] { all.filter { $0.kind == kind } }
}
