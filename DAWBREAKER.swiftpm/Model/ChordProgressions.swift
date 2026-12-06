// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Key-relative templates from common minor and major progressions. Each degree has its own
/// chord quality; the project key supplies the tonic, and the resulting events stay editable.
enum ChordProgression: String, CaseIterable, Identifiable {
    case minorSevenFour = "i – ♭VII – iv"
    case minorSevenRepeatFive = "(i – ♭VII) ×3 – v"
    case threeFour = "iii – IV"
    case minorSevenFiveSix = "i – VII – v – VI"
    case minorThreeSevenSix = "i – III – VII – VI"
    case minorSevenSix = "i – VII – VI"

    var id: String { rawValue }

    /// Semitones from the tonic, and an existing ChordShape ID.
    var steps: [(Int, String)] {
        switch self {
        case .minorSevenFour: return [(0, "min"), (10, "maj"), (5, "min")]
        case .minorSevenRepeatFive: return [(0, "min"), (10, "maj"), (0, "min"), (10, "maj"),
                                            (0, "min"), (10, "maj"), (7, "min")]
        case .threeFour: return [(4, "min"), (5, "maj")]
        case .minorSevenFiveSix: return [(0, "min"), (10, "maj"), (7, "min"), (8, "maj")]
        case .minorThreeSevenSix: return [(0, "min"), (3, "maj"), (10, "maj"), (8, "maj")]
        case .minorSevenSix: return [(0, "min"), (10, "maj"), (8, "maj")]
        }
    }

    func events(start: Double, barBeats: Double, tonic: Int, songEnd: Double) -> [ChordTrackEvent]? {
        guard start.isFinite, start >= 0, barBeats.isFinite, barBeats > 0,
              (0..<12).contains(tonic), songEnd.isFinite,
              start + Double(steps.count) * barBeats <= songEnd + 1e-9 else { return nil }
        return steps.enumerated().map { index, step in
            ChordTrackEvent(beat: start + Double(index) * barBeats,
                            root: (tonic + step.0) % 12, shapeID: step.1)
        }
    }
}
