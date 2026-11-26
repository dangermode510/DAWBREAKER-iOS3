// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The mouse wheel sets note and Stamp length (piano roll)
//
// Over the piano roll's grid a mouse wheel turn does one of three jobs (RollWheel.job):
//   • ⌘ held with the Stamp picked (as the ⌘ tool or the main tool): each notch makes the Stamp
//     one snap step longer (up) or shorter (down). The outline under the pointer shows it, and a
//     click puts the chord down at that length. ⌘↑ / ⌘↓ do the same from the keyboard (trackpad).
//   • Notes selected (nothing held): each notch makes every selected note one snap step longer
//     (up) or shorter (down); a note never gets shorter than one step (or than it already is).
//     One undo step per wheel turn. ⌘↑ / ⌘↓ do the same while the Stamp isn't picked.
//   • Anything else (nothing selected, ⇧ or ⌥ held, ⌘ without the Stamp): it scrolls as before.
// A trackpad swipe or Magic Mouse scroll always scrolls; only a wheel's notches are taken.
// The snap step is the roll's (Session.rollCommandStep: the snap, or one grid line with no snap).
// Pure rules only; the wheel itself is read in Editors/RollWheelTake.swift.

enum RollWheel {
    enum Job: Equatable { case scroll, stampLength, noteLength }

    /// What a wheel notch over the grid does, from the keys held and the roll's state.
    static func job(command: Bool, option: Bool, shift: Bool, stampPicked: Bool, notesSelected: Bool) -> Job {
        if option || shift { return .scroll }            // ⌥ zooms, ⇧ keeps its scroll
        if command { return stampPicked ? .stampLength : .scroll }   // ⌘ without the Stamp swaps the scroll's axes
        return notesSelected ? .noteLength : .scroll
    }

    /// One wheel step of travel: up (+1) lengthens, down (−1) shortens, no travel nothing.
    static func steps(dy: Double) -> Int { dy == 0 ? 0 : (dy > 0 ? 1 : -1) }

    /// The longest Stamp: 16 bars.
    static let maxStampBars = 16.0

    /// The Stamp's length after `steps` snap steps: first put on the snap grid (a length set
    /// at another snap lands on the nearest step), then moved; never under one step or over
    /// 16 bars.
    static func stampLength(_ current: Double, steps: Int, step: Double, beatsPerBar: Double) -> Double {
        guard step > 0 else { return current }
        let longest = max(step, (maxStampBars * beatsPerBar / step).rounded(.down) * step)
        let onGrid = max(1, (current / step).rounded()) * step
        return min(longest, max(step, onGrid + Double(steps) * step))
    }

    /// A selected note's length after `steps` snap steps: the same amount on every note (a chord
    /// keeps its shape); shortening stops at one step, and a note already that short stays.
    static func noteLength(_ length: Double, steps: Int, step: Double) -> Double {
        guard step > 0, steps != 0 else { return length }
        return max(min(length, step), length + Double(steps) * step)
    }

    /// The Stamp's length as the flash shows it: "1 BAR", "2 BARS 1 BEAT", "3 BEATS", "1/8".
    static func label(_ beats: Double, beatsPerBar: Double) -> String {
        let bpb = max(1, beatsPerBar)
        let bars = (beats / bpb + 1e-9).rounded(.down)
        let rest = beats - bars * bpb
        var parts: [String] = []
        if bars >= 1 { parts.append("\(Int(bars)) BAR" + (bars == 1 ? "" : "S")) }
        let wholeBeats = (rest + 1e-9).rounded(.down)
        if wholeBeats >= 1 { parts.append("\(Int(wholeBeats)) BEAT" + (wholeBeats == 1 ? "" : "S")) }
        let frac = rest - wholeBeats
        if frac > 1e-6 { parts.append(fraction(frac / 4)) }       // a part of a beat, as a note value
        return parts.isEmpty ? "0" : parts.joined(separator: " ")
    }

    /// `whole` (a part of a whole note) as n/d, d a power of two or a triplet value up to 1/384.
    private static func fraction(_ whole: Double) -> String {
        let d = 384
        var n = Int((whole * Double(d)).rounded()), den = d
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(max(n, 1), den)
        n /= g; den /= g
        return "\(n)/\(den)"
    }
}

// MARK: - Placed notes are not selected (piano roll)
//
// Notes the Stamp, the Pencil or Paint put down are left unselected once the click or stroke
// ends, so the mouse wheel turned next scrolls (RollWheel.job finds nothing selected) instead
// of lengthening what was just placed, and the next click or box selects afresh. Selecting
// (a tap, a box, ⌘A, the arrow keys) is what gives the wheel notes to lengthen.
enum RollPlacement {
    static let selectionAfterPlacing: Set<UUID> = []
}
