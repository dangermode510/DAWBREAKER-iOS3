// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Flex Pitch: note-based pitch editing of audio regions in the audio editor
//
// The audio editor (E on an audio track) has a Flex key and a mode menu beside it. With Flex on
// and the mode on Flex Pitch, the editor shows the track's audio as notes (the same note
// editor as TUNE's and PITCHLINE's NOTES page, Editors/TuneNoteEditorView.swift): a pitch block
// per sung note, dragged up or down a semitone at a time, and each note's own Fine pitch, Drift
// (with its start and end amounts: the scoop in and the fall out), Vibrato, Formant and Level.
// Zoomed in, a picked or pointed-at note shows six hot spots on its block for those controls.
// The Flex Time modes keep the waveform and set how the track's regions stretch.
//
// Everything here is pure (Foundation only) so tools/notespage/check.sh runs it on Linux:
//   FlexEditorMode    the mode menu's choices
//   NoteReset         what the right-click menu's Reset items take off the picked notes
//   FlexHotSpot       the six hot spots on a note block, where they sit and what each edits
//   FlexPitchMIDI     Create MIDI Track from Flex Pitch Data: each note as a MIDI note

/// The audio editor's Flex mode menu: Flex Pitch, or one of the Flex Time stretch modes (which
/// keep the waveform view and set the track's regions' Stretch Mode).
enum FlexEditorMode: String, CaseIterable, Identifiable, Codable {
    case pitch, slice, monophonic, polyphonic, varispeed
    var id: String { rawValue }

    var label: String {
        switch self {
        case .pitch: return "Flex Pitch"
        case .slice: return "Slice (Rhythmic)"
        case .monophonic: return "Monophonic (Tones)"
        case .polyphonic: return "Polyphonic (Complex)"
        case .varispeed: return "Speed (Varispeed)"
        }
    }

    /// The short name on the mode key.
    var short: String {
        switch self {
        case .pitch: return "Flex Pitch"
        case .slice: return "Slice"
        case .monophonic: return "Monophonic"
        case .polyphonic: return "Polyphonic"
        case .varispeed: return "Speed"
        }
    }

    /// Shows notes (Flex Pitch) rather than the waveform.
    var showsNotes: Bool { self == .pitch }

    /// The Flex Time modes, in the menu's order.
    static let timeModes: [FlexEditorMode] = [.slice, .monophonic, .polyphonic, .varispeed]
}

/// What a Reset item of the notes' right-click menu takes off.
enum NoteReset: String, CaseIterable, Identifiable {
    case pitch = "Revert to Original Pitch", drift = "Reset Pitch Drift", vibrato = "Reset Vibrato",
         formant = "Reset Formant", gain = "Reset Gain", time = "Reset Timing", all = "Reset All Edits"
    var id: String { rawValue }

    func apply(to n: inout TunedNote) {
        switch self {
        case .pitch: n.pitchShift = 0
        case .drift: n.drift = 1; n.driftIn = 1; n.driftOut = 1
        case .vibrato: n.vibrato = 1
        case .formant: n.formant = 0
        case .gain: n.gain = 0
        case .time: n.move = 0; n.stretch = 1
        case .all: n.resetEdits()
        }
    }

    /// The note has something this item would take off.
    func applies(to n: TunedNote) -> Bool {
        var m = n
        apply(to: &m)
        return m != n
    }
}

extension NoteTuneDoc {
    /// A Reset item on the listed notes.
    mutating func reset(_ ids: Set<UUID>, _ what: NoteReset) {
        for i in notes.indices where ids.contains(notes[i].id) { what.apply(to: &notes[i]) }
    }
}

/// The six hot spots on a note block when it is big enough on screen (zoomed in): drift in and
/// out at the top corners, Fine pitch top middle, Level bottom left, Vibrato bottom middle,
/// Formant bottom right. Each is dragged up or down.
enum FlexHotSpot: CaseIterable {
    case driftIn, fine, driftOut, level, vibrato, formant

    /// The note block must be at least this big for its hot spots to show.
    static let minWidth: CGFloat = 72
    static let minHeight: CGFloat = 12
    /// The touch area round each spot.
    static let reach: CGFloat = 11

    var param: NoteParam {
        switch self {
        case .driftIn: return .driftIn
        case .fine: return .fine
        case .driftOut: return .driftOut
        case .level: return .level
        case .vibrato: return .vibrato
        case .formant: return .formant
        }
    }

    /// The spot's centre on a block drawn at `r`.
    func point(in r: CGRect) -> CGPoint {
        let inset = min(10, r.width / 8)
        switch self {
        case .driftIn: return CGPoint(x: r.minX + inset, y: r.minY)
        case .fine: return CGPoint(x: r.midX, y: r.minY)
        case .driftOut: return CGPoint(x: r.maxX - inset, y: r.minY)
        case .level: return CGPoint(x: r.minX + inset, y: r.maxY)
        case .vibrato: return CGPoint(x: r.midX, y: r.maxY)
        case .formant: return CGPoint(x: r.maxX - inset, y: r.maxY)
        }
    }

    /// The block shows its spots.
    static func shown(on r: CGRect) -> Bool { r.width >= minWidth && r.height >= minHeight }

    /// The spot under `p` on a block drawn at `r` (nil: none, or the block is too small).
    static func at(_ p: CGPoint, in r: CGRect) -> FlexHotSpot? {
        guard shown(on: r) else { return nil }
        // The block's middle band is the block's own (drag it for pitch and time).
        guard abs(p.y - r.midY) >= max(3, r.height * 0.25) else { return nil }
        var best: (FlexHotSpot, CGFloat)? = nil
        for s in allCases {
            let c = s.point(in: r)
            // CGFloat throughout (hypot took the Double overload on the iPad build).
            let dx = p.x - c.x, dy = p.y - c.y
            let d = (dx * dx + dy * dy).squareRoot()
            if d <= reach, d < (best?.1 ?? .greatestFiniteMagnitude) { best = (s, d) }
        }
        return best?.0
    }

    /// How much one point of vertical drag moves the spot's value (up = more).
    var perPoint: Double {
        switch self {
        case .fine: return 1           // cents
        case .driftIn, .driftOut: return 1.0 / 80
        case .level: return 1.0 / 6    // dB
        case .vibrato: return 1.0 / 100
        case .formant: return 1.0 / 12 // semitones
        }
    }
}

/// One note for the MIDI track Create MIDI Track from Flex Pitch Data makes (song beats).
struct FlexPitchMIDINote: Equatable {
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int
}

enum FlexPitchMIDI {
    /// Shortest MIDI note written (a 1/64 note); shorter blips are left out.
    static let minimumBeats = 1.0 / 16

    /// A note's velocity from its loudest moment and its own gain: −48 dBFS → 1, 0 dBFS → 127.
    static func velocity(levelDB: Float, gainDB: Double) -> Int {
        let db = Double(levelDB) + gainDB
        let v = Int(((db + 48) / 48 * 126 + 1).rounded())
        return min(max(v, 1), 127)
    }

    /// The notes of one region as MIDI: each note as edited (pitch on its nearest semitone, time
    /// and length as moved), once per pass the region plays (`shifts`), cut to the region
    /// (`lo` … `hi`, song beats). `beat` maps a file second to the first pass's song beat.
    static func notes(_ doc: NoteTuneDoc, beat: (Double) -> Double, shifts: [Double], lo: Double, hi: Double) -> [FlexPitchMIDINote] {
        var out: [FlexPitchMIDINote] = []
        for n in doc.notes where n.cents.contains(where: { $0 != 0 }) {
            let pitch = min(max(Int(n.targetPitch.rounded()), 0), 127)
            let vel = velocity(levelDB: n.level, gainDB: n.gain)
            for s in shifts {
                let b0 = max(beat(n.targetStart) + s, lo), b1 = min(beat(n.targetEnd) + s, hi)
                guard b1 - b0 >= minimumBeats else { continue }
                out.append(FlexPitchMIDINote(pitch: pitch, startBeats: b0, lengthBeats: b1 - b0, velocity: vel))
            }
        }
        return out.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
    }
}
