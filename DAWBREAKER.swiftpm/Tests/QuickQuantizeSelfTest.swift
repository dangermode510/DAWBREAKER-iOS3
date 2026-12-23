// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Self-test: Quick Quantize (Model/QuickQuantize.swift), R QUICK QUANTIZE
//
// The grid picked from the roll's Snap, the grid list, that only the target notes move and only
// in timing / length / velocity (same notes, IDs, order and pitches, however often a control
// moves), Strength / Swing / Range / Flam / Velocity / Length / Smart through the window, and the
// window's size rules. Pure: run on Linux by tools/quickquantize/check.sh.

enum QuickQuantizeSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        grids(check)
        notes(check)
        window(check)
    }

    private static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    private static func grids(_ check: (Bool, String) -> Void) {
        check(QuickQuantize.grid(forStep: 0.25) == .note16 && QuickQuantize.grid(forStep: 1) == .note4
              && QuickQuantize.grid(forStep: 4) == .note1 && QuickQuantize.grid(forStep: 1.0 / 3) == .triplet8
              && QuickQuantize.grid(forStep: 0.125) == .note32 && QuickQuantize.grid(forStep: 1.0 / 128) == .note64,
              "R QUICK QUANTIZE: Quick Quantize's grid follows the roll's Snap (1/16, 1/4, bar, 1/8 triplet, 1/32; finer than 1/64 = 1/64)")
        let listed = QuickQuantize.grids.flatMap { $0 }
        check(!listed.contains(.off) && listed.count == QuantizeGrid.allCases.count - 1 && Set(listed).count == listed.count,
              "R QUICK QUANTIZE: the window lists every Quantize grid but Off, each once")
        var kept = RegionParameters()
        kept.qStrength = 60; kept.transpose = 12; kept.gateTime = 50; kept.delayTicks = 120
        let s = QuickQuantize.settings(kept, grid: .off)
        check(s.quantize == .note16 && s.qStrength == 60 && s.transpose == 0 && s.gateTime == 100 && s.delayTicks == 0,
              "R QUICK QUANTIZE: the window keeps the Q- values, never Off, and never transposes, gates or delays")
    }

    private static func notes(_ check: (Bool, String) -> Void) {
        let a = MidiNote(pitch: 60, startBeats: 0.1, lengthBeats: 0.3, velocity: 40)
        let b = MidiNote(pitch: 64, startBeats: 1.2, lengthBeats: 0.4, velocity: 120)
        let c = MidiNote(pitch: 67, startBeats: 2.4, lengthBeats: 0.5, velocity: 90)
        let all = [a, b, c]
        var p = QuickQuantize.settings(RegionParameters(), grid: .note4)
        let full = QuickQuantize.apply(p, to: all, targets: Set(all.map(\.id)), base: 0)
        check(full.map(\.id) == all.map(\.id) && full.map(\.pitch) == all.map(\.pitch)
              && near(full[0].startBeats, 0) && near(full[1].startBeats, 1) && near(full[2].startBeats, 2)
              && full.map(\.lengthBeats) == all.map(\.lengthBeats) && full.map(\.velocity) == all.map(\.velocity),
              "R QUICK QUANTIZE: Strength 100 puts every target note on its line; same notes, pitches, lengths and velocities")
        let one = QuickQuantize.apply(p, to: all, targets: [b.id], base: 0)
        check(one[0] == a && one[2] == c && near(one[1].startBeats, 1),
              "R QUICK QUANTIZE: only the selected notes move")
        let offset = QuickQuantize.apply(p, to: all, targets: [a.id], base: 0.5)
        check(near(offset[0].startBeats, 0.5),
              "R QUICK QUANTIZE: lines count from the song's start (a region starting off the beat lands on song beats)")
        p.qStrength = 50
        let half = QuickQuantize.apply(p, to: all, targets: Set(all.map(\.id)), base: 0)
        check(near(half[1].startBeats, 1.1) && near(half[2].startBeats, 2.2), "R QUICK QUANTIZE: Strength 50 moves halfway")
        p.qStrength = 100; p.qRange = 120                       // only notes within 1/8 beat move
        let ranged = QuickQuantize.apply(p, to: all, targets: Set(all.map(\.id)), base: 0)
        check(near(ranged[0].startBeats, 0) && near(ranged[1].startBeats, 1.2) && near(ranged[2].startBeats, 2.4),
              "R QUICK QUANTIZE: a positive Range moves only the notes already near the grid")
        p.qRange = 0; p.qVelocity = 100
        let even = QuickQuantize.apply(p, to: all, targets: Set(all.map(\.id)), base: 0)
        check(Set(even.map(\.velocity)).count == 1, "R QUICK QUANTIZE: Velocity 100 evens every velocity")
        p.qVelocity = 0; p.qLength = 100
        let long = QuickQuantize.apply(p, to: all, targets: Set(all.map(\.id)), base: 0)
        check(near(long[1].endBeats, 2) && near(long[2].endBeats, 3), "R QUICK QUANTIZE: Length 100 ends each note on the grid")
        p.qLength = 0
        var swing = QuickQuantize.settings(p, grid: .note8)
        swing.qSwing = 75
        let off = MidiNote(pitch: 62, startBeats: 0.5, lengthBeats: 0.25)
        let sw = QuickQuantize.apply(swing, to: [off], targets: [off.id], base: 0)
        check(near(sw[0].startBeats, 0.75), "R QUICK QUANTIZE: Swing 75 % puts the off-beat 1/8 half a step later")
        let chord = [MidiNote(pitch: 60, startBeats: 1.02, lengthBeats: 1), MidiNote(pitch: 64, startBeats: 1.04, lengthBeats: 1)]
        var flam = QuickQuantize.settings(RegionParameters(), grid: .note4)
        flam.qFlam = 48
        let fl = QuickQuantize.apply(flam, to: chord, targets: Set(chord.map(\.id)), base: 0)
        check(near(fl[0].startBeats, 1) && near(fl[1].startBeats, 1.05), "R QUICK QUANTIZE: Flam spreads a chord low to high")
        var smart = QuickQuantize.settings(RegionParameters(), grid: .note4)
        smart.qAlgorithm = .smart
        let sm = QuickQuantize.apply(smart, to: chord, targets: Set(chord.map(\.id)), base: 0)
        check(near(sm[0].startBeats, 1.02) && near(sm[1].startBeats, 1.04),
              "R QUICK QUANTIZE: Smart leaves a chord already within a tenth of a step as played")
        // Every control, again and again: the same notes every time.
        var moving = all
        for v in [0, 25, 100, 50, 100, 0, 75] {
            var k = QuickQuantize.settings(RegionParameters(), grid: v.isMultiple(of: 2) ? .note16 : .triplet8)
            k.qStrength = v; k.qSwing = v; k.qFlam = v * 4; k.qVelocity = v - 50; k.qLength = v
            moving = QuickQuantize.apply(k, to: all, targets: Set(all.map(\.id)), base: 0)
        }
        check(moving.count == all.count && moving.map(\.id) == all.map(\.id) && moving.map(\.pitch) == all.map(\.pitch),
              "R QUICK QUANTIZE: repeated moves never add, drop, reorder or re-pitch a note")
    }

    private static func window(_ check: (Bool, String) -> Void) {
        typealias G = QuickQuantizeGeometry
        let screen = CGSize(width: 1180, height: 700)
        let d = G.defaultFrame(in: screen)
        check(d.width >= G.gridColumn + G.sliderColumn + G.gap && CGRect(origin: .zero, size: screen).contains(d)
              && G.flow(for: d.width - 2 * G.edge) == .two,
              "R QUICK QUANTIZE: the window opens on screen with its two columns side by side")
        check(G.flow(for: G.minimumSize.width - 2 * G.edge) == .one, "R QUICK QUANTIZE: at its narrowest it reflows to one column")
        let small = G.clamp(CGRect(x: 2000, y: -50, width: 10, height: 10), in: screen)
        check(small.width >= G.minimumSize.width && small.height >= G.minimumSize.height
              && CGRect(origin: .zero, size: screen).contains(small),
              "R QUICK QUANTIZE: a frame off screen or too small comes back inside, at least the minimum size")
        let c = G.columns(900)
        check(near(c.grid + c.sliders + G.gap, 900), "R QUICK QUANTIZE: the two columns fill the window's width")
    }
}
