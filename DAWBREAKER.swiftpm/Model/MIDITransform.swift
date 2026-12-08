// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Absolute velocities across the selected notes' onset span. Notes starting together share
/// a value; a single note takes `start`. The curve is applied before any velocity offset.
struct MIDIVelocityCurve: Equatable {
    enum Shape: String, CaseIterable {
        case linear = "Linear"
        case easeIn = "Ease In"
        case easeOut = "Ease Out"
        case sCurve = "S Curve"

        func position(_ t: Double) -> Double {
            let x = min(1, max(0, t))
            switch self {
            case .linear: return x
            case .easeIn: return x * x
            case .easeOut: return x * (2 - x)
            case .sCurve: return x * x * (3 - 2 * x)
            }
        }
    }

    var start: Int
    var end: Int
    var shape: Shape = .linear

    func velocity(at position: Double) -> Int {
        let a = min(127, max(1, start))
        let b = min(127, max(1, end))
        return min(127, max(1, Int((Double(a) + Double(b - a) * shape.position(position)).rounded())))
    }
}

/// Pitch folding, after the transpose: every note into a scale, then into a range of keys.
enum MIDIPitchFold {
    /// The nearest scale note (`mask`: bit i = pitch class i; ties go down, as Scale Lock).
    static func toScale(_ pitch: Int, mask: UInt16) -> Int { MusicScale.snap(pitch, mask: mask) }

    /// A note outside `range` moves by whole octaves to the nearest octave inside it, so its
    /// note name stays. A range under an octave wide has no room for every note name: what
    /// doesn't fit goes to the nearest edge.
    static func intoRange(_ pitch: Int, _ range: ClosedRange<Int>) -> Int {
        var p = pitch
        while p < range.lowerBound { p += 12 }
        while p > range.upperBound { p -= 12 }
        if range.contains(p) { return p }
        // Stepped over the range (narrower than an octave): p is under it, p + 12 over it.
        return range.lowerBound - p <= p + 12 - range.upperBound ? range.lowerBound : range.upperBound
    }
}

/// One batch edit of MIDI notes. Timing is in 960 PPQ ticks so triplet offsets stay exact;
/// the project keeps its existing beat positions and note identities.
struct MIDITransform: Equatable {
    var semitones = 0
    var timingTicks = 0
    var durationPercent = 100
    var velocityOffset = 0
    var velocityCurve: MIDIVelocityCurve?
    /// Scale fold: the scale's notes (bit i = pitch class i); 0 = off.
    var scaleMask: UInt16 = 0
    /// Range fold: notes outside it move by octaves into it; nil = off.
    var foldRange: ClosedRange<Int>?

    var isIdentity: Bool {
        semitones == 0 && timingTicks == 0 && durationPercent == 100
            && velocityOffset == 0 && velocityCurve == nil && scaleMask == 0 && foldRange == nil
    }

    /// Transpose, then the scale, then the range (an octave move keeps a note in the scale).
    func pitch(_ p: Int) -> Int {
        var x = min(127, max(0, p + semitones))
        if scaleMask != 0 { x = MIDIPitchFold.toScale(x, mask: scaleMask) }
        if let r = foldRange { x = MIDIPitchFold.intoRange(x, r) }
        return min(127, max(0, x))
    }

    func applying(to note: MidiNote, curvePosition: Double = 0) -> MidiNote {
        var result = note
        result.pitch = pitch(note.pitch)
        result.startBeats = max(0, note.startBeats + Double(timingTicks) / 960)
        result.lengthBeats = max(1.0 / 960, note.lengthBeats * Double(durationPercent) / 100)
        let baseVelocity = velocityCurve?.velocity(at: curvePosition) ?? note.velocity
        result.velocity = min(127, max(1, baseVelocity + velocityOffset))
        return result
    }

    /// An empty selection means all notes in the editing region. This is an offline model edit;
    /// note playback and its real-time buffers see only the committed project.
    func applying(to notes: [MidiNote], selected: Set<UUID>) -> [MidiNote] {
        guard !isIdentity else { return notes }
        guard velocityCurve != nil else {
            return notes.map { selected.isEmpty || selected.contains($0.id) ? applying(to: $0) : $0 }
        }
        var first = Double.infinity, last = -Double.infinity
        for note in notes where selected.isEmpty || selected.contains(note.id) {
            first = min(first, note.startBeats)
            last = max(last, note.startBeats)
        }
        guard first.isFinite, last.isFinite else { return notes }
        let span = last - first
        return notes.map { note in
            guard selected.isEmpty || selected.contains(note.id) else { return note }
            let position = span > 0 ? (note.startBeats - first) / span : 0
            return applying(to: note, curvePosition: position)
        }
    }
}
