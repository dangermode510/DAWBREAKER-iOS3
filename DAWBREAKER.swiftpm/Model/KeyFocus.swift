// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Key focus: which window the arrow keys work in (Logic style, 2026-11-10)
//
// The Tracks area, the Editors pane and the Mixer can each have the key focus; the one that has
// it wears a thin grey border (only while two or more are open, so there is a choice). A touch in
// a window gives it the focus, opening the editor or the mixer gives it to that window, Tab moves
// it to the next open window (Shift-Tab to the one before), and a window that closes hands it back
// to the Tracks area. The arrow keys do that window's job:
//
//   Tracks area   ↑ / ↓  previous / next track          ← / →  previous / next region on the track
//   Piano roll    ← / →  previous / next note           ↑ / ↓  notes up / down a semitone
//                 ⇧↑ / ⇧↓ notes up / down an octave     ⇧← / ⇧→ nudge notes by the Nudge Value
//                 ⌥↑ / ⌥↓ the highest / lowest notes of the selection (of the region with none)
//   Mixer         ← / →  previous / next channel strip  ↑ / ↓  nothing (faders never jump)
//
// Pure: no SwiftUI, no Session. Also run on Linux by tools/keyfocus/check.sh.

enum KeyFocusArea: String, CaseIterable, Equatable {
    case tracks, editor, mixer

    var label: String {
        switch self {
        case .tracks: return "TRACKS"
        case .editor: return "EDITOR"
        case .mixer: return "MIXER"
        }
    }

    /// The windows that can take the focus now, top to bottom on screen (Tab's order).
    static func open(editor: Bool, mixer: Bool) -> [KeyFocusArea] {
        [.tracks] + (editor ? [.editor] : []) + (mixer ? [.mixer] : [])
    }

    /// The window that has the focus: the picked one while it is open, else the Tracks area.
    static func effective(_ picked: KeyFocusArea, open: [KeyFocusArea]) -> KeyFocusArea {
        open.contains(picked) ? picked : .tracks
    }

    /// The window a touch at `p` lands in (screen points; `frames` is where each window sits).
    /// Docks never overlap; the later (lower) window wins at a shared edge.
    static func touched(_ p: CGPoint, frames: [KeyFocusArea: CGRect], open: [KeyFocusArea]) -> KeyFocusArea? {
        open.reversed().first { frames[$0]?.contains(p) == true }
    }

    /// Tab (or Shift-Tab, `back`): the next open window, round and round.
    static func cycled(from current: KeyFocusArea, open: [KeyFocusArea], back: Bool = false) -> KeyFocusArea {
        guard let i = open.firstIndex(of: current), open.count > 1 else { return open.first ?? .tracks }
        return open[(i + (back ? open.count - 1 : 1)) % open.count]
    }
}

/// What the arrow keys (and two fingers over the track headers) move between: the item `steps`
/// along a list (tracks, mixer strips) from the current one, stopping at the ends; the first
/// (forward) or last when nothing is current; nil when it would stay where it is.
enum ArrowStep {
    static func neighbour<T: Equatable>(of current: T?, in items: [T], by steps: Int) -> T? {
        guard !items.isEmpty, steps != 0 else { return nil }
        guard let current, let i = items.firstIndex(of: current) else { return steps > 0 ? items.first : items.last }
        let j = min(max(i + steps, 0), items.count - 1)
        return j == i ? nil : items[j]
    }

    /// A region (or note) on the timeline: `(id, start)` in any order. From the picked ones, the
    /// next after the last picked (→) or the one before the first picked (←); with none picked,
    /// the first starting at or after `at` (→) or the last starting before it (←). Ties in start
    /// keep the given order (for notes: lowest first).
    static func onTimeline(_ items: [(id: UUID, start: Double)], picked: Set<UUID>, at: Double, forward: Bool) -> UUID? {
        let sorted = items.enumerated().sorted { a, b in
            a.element.start != b.element.start ? a.element.start < b.element.start : a.offset < b.offset
        }.map(\.element)
        guard !sorted.isEmpty else { return nil }
        let marks = sorted.indices.filter { picked.contains(sorted[$0].id) }
        if let first = marks.first, let last = marks.last {
            let j = forward ? last + 1 : first - 1
            return sorted.indices.contains(j) ? sorted[j].id : nil
        }
        if forward { return sorted.first { $0.start >= at - 1e-9 }?.id ?? sorted.last?.id }
        return sorted.last { $0.start < at - 1e-9 }?.id ?? sorted.first?.id
    }

    /// ⌥↑ / ⌥↓: of `notes` (id, start, pitch), the highest (or lowest) note of each chord: notes
    /// starting together (within a 480th of a beat) are one chord.
    static func extremes(_ notes: [(id: UUID, start: Double, pitch: Int)], highest: Bool) -> Set<UUID> {
        let sorted = notes.sorted { $0.start < $1.start }
        var out: Set<UUID> = []
        var i = 0
        while i < sorted.count {
            var j = i + 1
            while j < sorted.count && sorted[j].start - sorted[i].start < 1.0 / 480 { j += 1 }
            let chord = sorted[i..<j]
            if let pick = highest ? chord.max(by: { $0.pitch < $1.pitch }) : chord.min(by: { $0.pitch < $1.pitch }) {
                out.insert(pick.id)
            }
            i = j
        }
        return out
    }
}

/// Set Nudge Value (the piano roll's note menu › Nudge): how far ⇧← / ⇧→ and Nudge move notes.
enum NudgeValue: String, CaseIterable, Equatable {
    case snap, tick, sixtyFourth, thirtySecond, sixteenth, eighth, beat, bar

    var label: String {
        switch self {
        case .snap: return "Snap"
        case .tick: return "Tick"
        case .sixtyFourth: return "1/64 Note"
        case .thirtySecond: return "1/32 Note"
        case .sixteenth: return "1/16 Note"
        case .eighth: return "1/8 Note"
        case .beat: return "Beat"
        case .bar: return "Bar"
        }
    }

    /// One tick: Logic's 960 per quarter note.
    static let tickBeats = 1.0 / 960

    /// The step in beats; `snap` is the roll's Snap (or grid line with Snap off).
    func beats(snap: Double, beatsPerBar: Double) -> Double {
        switch self {
        case .snap: return snap
        case .tick: return NudgeValue.tickBeats
        case .sixtyFourth: return 1.0 / 16
        case .thirtySecond: return 1.0 / 8
        case .sixteenth: return 1.0 / 4
        case .eighth: return 1.0 / 2
        case .beat: return 1
        case .bar: return beatsPerBar
        }
    }
}
