// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

enum ArrangementMarkerSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let a = ArrangementMarker(beat: 8.5, name: "VERSE")
        let b = ArrangementMarker(beat: 0, name: "INTRO")
        let sorted = ArrangementMarker.recalled([a, b], songEnd: 32)
        check(sorted.map(\.name) == ["INTRO", "VERSE"] && sorted.map(\.beat) == [0, 8.5],
              "R MARKERS: recall keeps fractional beats and sorts by position")
        let invalid = [ArrangementMarker(beat: .nan, name: "BAD"),
                       ArrangementMarker(beat: -1, name: "BEFORE"),
                       ArrangementMarker(beat: 32, name: "END"), b, b]
        check(ArrangementMarker.recalled(invalid, songEnd: 32).map(\.id) == [b.id],
              "R MARKERS: damaged, out-of-song and duplicate IDs are removed")
        let empty = ArrangementMarker(beat: 3, name: "  ")
        let long = ArrangementMarker(beat: 4, name: String(repeating: "🎵", count: 100))
        let cleaned = ArrangementMarker.recalled([empty, long], songEnd: 32)
        check(cleaned.first?.name == "MARKER" && cleaned.last?.name.count == 64,
              "R MARKERS: empty and long Unicode names are bounded")
        let many = (0..<300).map { ArrangementMarker(beat: Double($0), name: "M\($0)") }
        check(ArrangementMarker.recalled(many, songEnd: 400).count == ArrangementMarker.maximumCount,
              "R MARKERS: recall bounds the marker count")
        if let bytes = try? JSONEncoder().encode(sorted), let copy = try? JSONDecoder().decode([ArrangementMarker].self, from: bytes) {
            check(copy == sorted, "R MARKERS: identities and names survive save and recall")
        } else { check(false, "R MARKERS: markers encode and decode") }
    }
}
