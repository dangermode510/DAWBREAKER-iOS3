// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import Foundation

enum ClipPlacement {
    enum Field: String { case spot = "Spot Position", slip = "Slip Content" }

    struct Request: Equatable {
        let field: Field
        let track: UUID
        let region: UUID
        /// Spot after a drag (Model/DragEditMode.swift): the other selected clips, moved the
        /// same distance, and the dropped place to fill in.
        var group: [UUID] = []
        var suggested: Double? = nil
    }

    /// Beats from the song or source start. A frame suffix enters an exact sample position
    /// at the project rate. Validate before passing the result to integer timeline math.
    static func beats(_ text: String, limit: Double, frameToBeat: (Double) -> Double) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let frames = input.hasSuffix("f")
        guard let amount = Double(frames ? String(input.dropLast()) : input),
              amount.isFinite, amount >= 0 else { return nil }
        if frames, amount.rounded() != amount { return nil }
        let result = frames ? frameToBeat(amount) : amount
        return result.isFinite && result <= limit ? result : nil
    }

    /// Swap two neighbouring clips, keeping their outside boundaries and the intervening gap.
    static func swapped(left: Region, right: Region) -> (leftStart: Double, rightStart: Double)? {
        let gap = right.startBeats - left.endBeats
        guard gap >= 0 else { return nil }
        return (left.startBeats + right.lengthBeats + gap, left.startBeats)
    }
}

extension Region {
    /// Merge song-timed capture into the existing MIDI content. Each cycle pass maps back
    /// into the same loop. Reject an out-of-region performance without consuming its history.
    mutating func overdub(notes incoming: [MidiNote], controls moves: [MidiControl]) -> Bool {
        guard kind == .midi, !incoming.isEmpty,
              incoming.allSatisfy({ $0.startBeats >= startBeats && $0.startBeats < endBeats }) else { return false }
        let period = looped ? max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Self.minimumLengthBeats) : lengthBeats
        let start = startBeats, end = endBeats, offset = offsetBeats
        func local(_ beat: Double) -> Double { (beat - start).truncatingRemainder(dividingBy: period) }
        for var note in incoming {
            let phase = local(note.startBeats)
            note.lengthBeats = min(note.lengthBeats, period - phase, end - note.startBeats)
            note.startBeats = offset + phase
            notes.append(note)
        }
        for var move in moves where move.beat >= start && move.beat < end {
            move.beat = offset + local(move.beat)
            controls.append(move)
        }
        // Stable ordering retains arrival order for controllers at the same beat.
        controls.sort { $0.beat < $1.beat }
        return true
    }
}
