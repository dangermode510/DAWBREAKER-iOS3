// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import Foundation

/// Shift-[ / Shift-]: move one edge of a selected note/chord to the next
/// outward snap line. Common collision limits preserve alignment and note IDs.
enum RollNoteEdge {
    enum Edge { case start, end }
    static let eps = 1e-7

    /// Shift-/ and Shift-\\ align inward to the selection's actual edges, not the snap grid.
    /// Keep opposite edges and every note's identity/expression. A selection with no common
    /// playable span is left untouched (never move, extend or delete a note to align it).
    static func trimmed(_ notes: [MidiNote], selected: Set<UUID>, edge: Edge) -> [MidiNote] {
        let picked = notes.filter { selected.contains($0.id) }
        guard picked.count > 1, picked.allSatisfy({ $0.startBeats.isFinite && $0.endBeats.isFinite
            && $0.lengthBeats.isFinite && $0.lengthBeats > 0 }),
              let latestStart = picked.map(\.startBeats).max(),
              let earliestEnd = picked.map(\.endBeats).min() else { return notes }
        let target = edge == .start ? latestStart : earliestEnd
        guard picked.allSatisfy({ n in
            let length = edge == .start ? n.endBeats - target : target - n.startBeats
            // Preserve already-short imported notes; do not create zero or subminimum notes.
            return length > 0 && length >= min(n.lengthBeats, MidiNote.minimumLengthBeats) - eps
        }) else { return notes }
        return notes.map { n in
            guard selected.contains(n.id) else { return n }
            var out = n
            switch edge {
            case .start:
                guard target > n.startBeats + eps else { return n }
                out.startBeats = target
                out.lengthBeats = n.endBeats - target
            case .end:
                guard target < n.endBeats - eps else { return n }
                out.lengthBeats = target - n.startBeats
            }
            return out
        }
    }

    static func aligned(_ notes: [MidiNote], selected: Set<UUID>, edge: Edge,
                        step: Double, songOffset: Double, lower: Double, upper: Double) -> [MidiNote] {
        guard step.isFinite, step > eps, songOffset.isFinite, lower.isFinite,
              upper.isFinite, upper >= lower else { return notes }
        let picked = notes.filter { selected.contains($0.id) }
        guard !picked.isEmpty else { return notes }

        // Two notes of the same pitch cannot share an edge without overlapping.
        // Reject the entire selection instead of silently joining or deleting notes.
        var byPitch: [Int: MidiNote] = [:]
        for n in picked {
            guard n.startBeats.isFinite, n.endBeats.isFinite,
                  byPitch.updateValue(n, forKey: n.pitch) == nil else { return notes }
        }

        if edge == .start {
            let anchor = picked.map(\.startBeats).min()!
            let target = (ceil((anchor + songOffset) / step - eps) - 1) * step - songOffset
            var limit = lower
            for n in notes where !selected.contains(n.id) {
                guard let own = byPitch[n.pitch], n.startBeats <= own.startBeats + eps else { continue }
                limit = max(limit, n.endBeats)
            }
            let start = max(target, limit)
            // If the common edge would require shortening a note, do nothing.
            guard start <= anchor + eps, picked.allSatisfy({ $0.endBeats - start >= MidiNote.minimumLengthBeats - eps }) else { return notes }
            return notes.map { n in
                guard selected.contains(n.id), abs(n.startBeats - start) > eps else { return n }
                var out = n
                out.startBeats = start
                out.lengthBeats = n.endBeats - start
                return out
            }
        } else {
            let anchor = picked.map(\.endBeats).max()!
            let target = (floor((anchor + songOffset) / step + eps) + 1) * step - songOffset
            var limit = upper
            for n in notes where !selected.contains(n.id) {
                guard let own = byPitch[n.pitch], n.startBeats >= own.startBeats - eps else { continue }
                limit = min(limit, n.startBeats)
            }
            let end = min(target, limit)
            guard end >= anchor - eps, picked.allSatisfy({ end - $0.startBeats >= MidiNote.minimumLengthBeats - eps }) else { return notes }
            return notes.map { n in
                guard selected.contains(n.id), abs(n.endBeats - end) > eps else { return n }
                var out = n
                out.lengthBeats = end - n.startBeats
                return out
            }
        }
    }
}
