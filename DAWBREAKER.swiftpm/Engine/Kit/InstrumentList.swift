// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Every kit instrument's DSP, for the self-test: name, factory, parameters, and the note whose
/// pitch (A3, 220 Hz) is checked (nil: a drum kit, checked on its pieces instead).
enum KitInstrumentList {
    /// Three seconds of C3 (130.81 Hz) for the sample instruments, whose sounds sit on C3.
    static let testTone: KitSampleData = {
        let n = 48_000 * 3
        let x = (0..<n).map { Float(0.5 * sin(2 * Double.pi * 130.8128 * Double($0) / 48_000)) }
        return KitSampleData(left: x, right: x, name: "C3 tone")
    }()

    static var all: [(String, () -> KitSynthDSP, KitIndex, Int?)] {
        [("VOLT", { VoltSynth() }, Volt.ix, 57),
         ("VECTOR", { VectorSynth() }, Vector.ix, 57),
         ("SPECTRA", { SpectraSynth() }, Spectra.ix, 57),
         ("GRAIN", { let g = GrainSynth(); g.take(GrainSource(testTone)); return g }, Grain.ix, 57),
         ("VAULT", {
             let s = VaultSynth()
             s.take(VaultMap(zones: [VaultZone(file: "", name: "tone", root: NoteName.sampleRoot, low: 0, high: 127)], samples: [testTone]))
             return s
         }, Vault.ix, 57),
         ("KITROOM", { KitRoomSynth() }, KitRoomKit.ix, nil),
         ("PULSE", { PulseSynth() }, Pulse.ix, nil),
         ("SUBLINE", { SublineSynth() }, Subline.ix, 57),
         ("GRAND", { GrandSynth() }, Grand.ix, 57),
         ("CHAMBER", { ChamberSynth() }, Chamber.ix, 57),
         ("HORNLINE", { HornlineSynth() }, Hornline.ix, 57)]
    }
}
