// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A harmonic guide at an absolute song beat. The next event starts the next chord; the last
/// extends to Song End. It does not silently re-pitch existing MIDI or process audio.
struct ChordTrackEvent: Codable, Equatable, Identifiable {
    var id = UUID()
    var beat: Double
    var root: Int
    var shapeID: String

    static let maximumCount = 256

    var shape: ChordShape? { ChordShape.all.first { $0.id == shapeID } }

    func name(in key: MusicalKey) -> String {
        guard let shape else { return "?" }
        return ChordSpelling.name(root, flats: ChordSpelling.usesFlats(root: key.root, minor: key.minor)) + shape.symbol
    }

    static func recalled(_ saved: [ChordTrackEvent], songEnd: Double) -> [ChordTrackEvent] {
        guard songEnd.isFinite, songEnd > 0 else { return [] }
        var ids = Set<UUID>()
        var beats = Set<Double>()
        var clean: [ChordTrackEvent] = []
        let valid = saved.filter { $0.beat.isFinite && $0.beat >= 0 && $0.beat < songEnd
            && (0..<12).contains($0.root) && $0.shape != nil }
        for event in valid.sorted(by: { $0.beat == $1.beat ? $0.id.uuidString < $1.id.uuidString : $0.beat < $1.beat }) {
            guard clean.count < maximumCount, !ids.contains(event.id), !beats.contains(event.beat) else { continue }
            ids.insert(event.id)
            beats.insert(event.beat)
            clean.append(event)
        }
        return clean
    }

    /// Locate the chord sounding at this beat with a binary search; nil before the first chord.
    static func active(at beat: Double, in ordered: [ChordTrackEvent]) -> ChordTrackEvent? {
        guard beat.isFinite, beat >= 0 else { return nil }
        var low = 0, high = ordered.count
        while low < high {
            let middle = low + (high - low) / 2
            if ordered[middle].beat <= beat { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? ordered[low - 1] : nil
    }

    /// Turn the guide into an editable MIDI region. Every chord lasts until the next event
    /// (or Song End); the region remains independent after creation, like Bounce in Place.
    static func midiRegion(from saved: [ChordTrackEvent], songEnd: Double, octave: Int) -> Region? {
        guard (0...7).contains(octave) else { return nil }
        let events = recalled(saved, songEnd: songEnd)
        guard let first = events.first, songEnd - first.beat >= Region.minimumLengthBeats else { return nil }
        let base = 12 * (octave + 1)
        var notes: [MidiNote] = []
        for i in events.indices {
            let event = events[i]
            guard let shape = event.shape else { continue }
            let end = i + 1 < events.count ? events[i + 1].beat : songEnd
            let length = min(songEnd - event.beat, max(MidiNote.minimumLengthBeats, end - event.beat))
            for tone in shape.tones {
                let pitch = base + event.root + tone
                guard (0...127).contains(pitch) else { continue }
                notes.append(MidiNote(pitch: pitch, startBeats: event.beat - first.beat,
                                      lengthBeats: length, velocity: 96))
            }
        }
        guard !notes.isEmpty else { return nil }
        return Region(kind: .midi, name: "CHORD TRACK", startBeats: first.beat,
                      lengthBeats: songEnd - first.beat, notes: notes)
    }
}
