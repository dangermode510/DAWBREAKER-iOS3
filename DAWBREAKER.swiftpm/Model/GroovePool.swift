// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Project groove templates

/// One cycle of MIDI timing and accents. Capturing and applying is an edit on the model thread;
/// playback sees only the resulting notes and has no extra render-thread work.
struct GrooveTemplate: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable {
        var offsetBeats: Double
        var level: Double
    }

    var id = UUID()
    var name: String
    var stepBeats: Double
    var steps: [Step]

    static let maximumCount = 64
    static let maximumSteps = 64

    /// Take the mean timing deviation and accent of each sixteenth slot across the clip.
    /// The clip's content start is the phase origin, so a template works at any song position.
    static func capture(name: String, notes: [MidiNote], origin: Double, length: Double,
                        beatsPerBar: Double) -> GrooveTemplate? {
        let step = 0.25
        guard origin.isFinite, length.isFinite, length > 0, beatsPerBar.isFinite,
              beatsPerBar > 0, beatsPerBar / step <= Double(maximumSteps) else { return nil }
        let count = max(1, Int((beatsPerBar / step).rounded()))
        var timing = [Double](repeating: 0, count: count)
        var levels = [Double](repeating: 0, count: count)
        var hits = [Int](repeating: 0, count: count)
        var totalVelocity = 0.0, totalHits = 0
        for n in notes where n.muted != true && n.startBeats.isFinite && n.startBeats >= origin && n.startBeats < origin + length {
            let relative = n.startBeats - origin
            guard relative / step < Double(Int.max) / 4 else { continue }
            let nearest = Int((relative / step).rounded())
            let slot = (nearest % count + count) % count
            let offset = max(-step * 0.45, min(step * 0.45, relative - Double(nearest) * step))
            timing[slot] += offset
            levels[slot] += Double(n.velocity)
            hits[slot] += 1
            totalVelocity += Double(n.velocity)
            totalHits += 1
        }
        guard totalHits > 0 else { return nil }
        let meanVelocity = max(1, totalVelocity / Double(totalHits))
        let steps = (0..<count).map { i in
            Step(offsetBeats: hits[i] == 0 ? 0 : timing[i] / Double(hits[i]),
                 level: hits[i] == 0 ? 1 : max(0.5, min(1.5, levels[i] / Double(hits[i]) / meanVelocity)))
        }
        return GrooveTemplate(name: name, stepBeats: step, steps: steps)
    }

    /// Audio transient onsets are already mapped to content beats and measured off the audio
    /// thread. Normalize their peaks before sharing the MIDI template extraction rules.
    static func captureOnsets(name: String, onsets: [(beat: Double, peak: Double)],
                              origin: Double, length: Double, beatsPerBar: Double) -> GrooveTemplate? {
        let highest = onsets.reduce(0.0) { max($0, $1.peak.isFinite ? max(0, $1.peak) : 0) }
        guard highest > 0 else { return nil }
        let notes = onsets.compactMap { onset -> MidiNote? in
            guard onset.beat.isFinite, onset.peak.isFinite, onset.peak > 0 else { return nil }
            return MidiNote(pitch: 60, startBeats: onset.beat, lengthBeats: 0.125,
                            velocity: max(1, min(127, Int((onset.peak / highest * 120).rounded()))))
        }
        return capture(name: name, notes: notes, origin: origin, length: length, beatsPerBar: beatsPerBar)
    }

    /// Keep a damaged or older saved template bounded before a clip uses it.
    var sanitized: GrooveTemplate? {
        guard stepBeats.isFinite, stepBeats >= 1.0 / 64, stepBeats <= 4,
              !steps.isEmpty, steps.count <= Self.maximumSteps else { return nil }
        var copy = self
        let title = String(name.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        copy.name = title.isEmpty ? "Groove" : title
        copy.steps = steps.map {
            Step(offsetBeats: $0.offsetBeats.isFinite ? max(-stepBeats * 0.45, min(stepBeats * 0.45, $0.offsetBeats)) : 0,
                 level: $0.level.isFinite ? max(0.5, min(1.5, $0.level)) : 1)
        }
        return copy
    }

    /// Older or damaged project data must not give SwiftUI duplicate row identities or
    /// indistinguishable names. Keep the first template for a repeated ID.
    static func recalled(_ saved: [GrooveTemplate]) -> [GrooveTemplate] {
        var ids = Set<UUID>(), names = Set<String>(), result: [GrooveTemplate] = []
        result.reserveCapacity(min(saved.count, maximumCount))
        for raw in saved.prefix(maximumCount) {
            guard var groove = raw.sanitized, ids.insert(groove.id).inserted else { continue }
            let base = groove.name
            var number = 2
            while names.contains(groove.name) {
                groove.name = "\(String(base.prefix(74))) \(number)"
                number += 1
            }
            names.insert(groove.name)
            result.append(groove)
        }
        return result
    }

    /// Apply the deviations to the notes while retaining their own microtiming and strums.
    /// `end` is the clip's content end: no shifted note disappears beyond it.
    func applying(to notes: [MidiNote], origin: Double, end: Double, strength: Double = 1) -> [MidiNote] {
        guard let groove = sanitized, origin.isFinite, end.isFinite, end > origin else { return notes }
        let amount = max(0, min(1, strength.isFinite ? strength : 0))
        guard amount > 0 else { return notes }
        return notes.map { note in
            guard note.startBeats.isFinite, note.startBeats >= origin, note.startBeats < end else { return note }
            guard (note.startBeats - origin) / groove.stepBeats < Double(Int.max) / 4 else { return note }
            var moved = note
            let nearest = Int(((note.startBeats - origin) / groove.stepBeats).rounded())
            let slot = (nearest % groove.steps.count + groove.steps.count) % groove.steps.count
            let shape = groove.steps[slot]
            moved.startBeats = max(origin, min(end - MidiNote.minimumLengthBeats / 4,
                                              note.startBeats + shape.offsetBeats * amount))
            moved.velocity = max(1, min(127, Int((Double(note.velocity) * (1 + (shape.level - 1) * amount)).rounded())))
            return moved
        }
    }
}
