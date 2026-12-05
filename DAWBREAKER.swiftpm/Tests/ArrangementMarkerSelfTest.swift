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

        let intro = ArrangementMarker(beat: 0, name: "INTRO")
        let verse = ArrangementMarker(beat: 4, name: "VERSE")
        let bridge = ArrangementMarker(beat: 8, name: "BRIDGE")
        let outro = ArrangementMarker(beat: 12, name: "OUTRO")
        let sections = [intro, verse, bridge, outro]
        if let swap = ArrangementSectionSwap(source: intro.id, destination: outro.id, markers: sections, songEnd: 16) {
            check(swap.first == 0..<4 && swap.second == 12..<16 && swap.moved(0) == 12
                  && swap.moved(3.5) == 15.5 && swap.moved(12) == 0 && swap.moved(16) == 16
                  && swap.moved(6) == 6,
                  "R SECTIONS: equal non-adjacent sections exchange positions without moving the gap or song end")
            check(swap.edges == [0, 4, 12, 16], "R SECTIONS: both clip boundaries are known before the edit")
        } else { check(false, "R SECTIONS: equal marker sections can be exchanged") }
        let short = ArrangementMarker(beat: 13, name: "SHORT")
        check(ArrangementSectionSwap(source: intro.id, destination: outro.id, markers: sections + [short], songEnd: 16) == nil,
              "R SECTIONS: unequal sections cannot silently stretch or overwrite clips")
        check(ArrangementSectionSwap(source: intro.id, destination: intro.id, markers: sections, songEnd: 16) == nil,
              "R SECTIONS: a section cannot exchange with itself")
    }
}
