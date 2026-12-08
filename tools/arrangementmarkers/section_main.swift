import Foundation

let marks = [ArrangementMarker(beat: 0, name: "INTRO"), ArrangementMarker(beat: 4, name: "VERSE"),
             ArrangementMarker(beat: 8, name: "BRIDGE"), ArrangementMarker(beat: 12, name: "OUTRO")]
guard let swap = ArrangementSectionSwap(source: marks[0].id, destination: marks[3].id,
                                         markers: marks, songEnd: 16) else { fatalError("valid equal sections refused") }
var track = Track(regions: [Region(name: "CROSS", startBeats: 2, lengthBeats: 4),
                            Region(name: "LAST", startBeats: 12, lengthBeats: 4)],
                  automation: [AutomationLane(points: [AutomationPoint(beat: 0, value: -12),
                                                      AutomationPoint(beat: 2, value: -6),
                                                      AutomationPoint(beat: 4, value: -3),
                                                      AutomationPoint(beat: 12, value: 0),
                                                      AutomationPoint(beat: 14, value: 3),
                                                      AutomationPoint(beat: 16, value: 6)])])
precondition(swap.canIsolate(track))
swap.apply(to: &track)
precondition(track.regions.count == 3)
precondition(track.regions.contains { $0.name == "CROSS" && $0.startBeats == 14 && $0.offsetBeats == 0 && $0.lengthBeats == 2 })
precondition(track.regions.contains { $0.name == "CROSS" && $0.startBeats == 4 && $0.offsetBeats == 2 && $0.lengthBeats == 2 })
precondition(track.regions.contains { $0.name == "LAST" && $0.startBeats == 0 && $0.lengthBeats == 4 })
precondition(track.automation[0].points.contains { $0.beat == 14 && $0.value == -6 })
precondition(track.automation[0].points.contains { $0.beat == 2 && $0.value == 3 })
precondition(track.automation[0].points.contains { $0.beat == 4 && $0.value == -3 })
var edge = Track(regions: [Region(name: "EDGE", startBeats: 3.999, lengthBeats: 1)])
precondition(!swap.canIsolate(edge))
edge = Track(regions: [Region(name: "OVER", startBeats: 2, lengthBeats: 12)])
precondition(swap.canIsolate(edge))
swap.apply(to: &edge)
precondition(edge.regions.count == 3 && edge.regions.map(\.lengthBeats).reduce(0, +) == 12)
print("arrangement sections: clips, offsets, automation, boundaries and refusal passed")

// Move Section To: any lengths, either direction, to the end; refusals.
let m2 = [ArrangementMarker(beat: 0, name: "INTRO"), ArrangementMarker(beat: 4, name: "VERSE"),
          ArrangementMarker(beat: 12, name: "HOOK"), ArrangementMarker(beat: 14, name: "OUTRO")]
precondition(ArrangementSectionMove(source: m2[0].id, before: m2[1].id, markers: m2, songEnd: 16) == nil, "before its own next section is no move")
precondition(ArrangementSectionMove(source: m2[0].id, before: m2[0].id, markers: m2, songEnd: 16) == nil, "before itself is no move")
precondition(ArrangementSectionMove(source: m2[3].id, before: nil, markers: m2, songEnd: 16) == nil, "the last section is already at the end")
guard let later = ArrangementSectionMove(source: m2[0].id, before: m2[3].id, markers: m2, songEnd: 16) else { fatalError("later move refused") }
var t2 = Track(regions: [Region(name: "I", startBeats: 1, lengthBeats: 2),
                         Region(name: "V", startBeats: 4, lengthBeats: 8),
                         Region(name: "X", startBeats: 2, lengthBeats: 4),
                         Region(name: "O", startBeats: 14, lengthBeats: 2)],
               automation: [AutomationLane(points: [AutomationPoint(beat: 5, value: 1), AutomationPoint(beat: 15, value: 9)])])
precondition(later.canIsolate(t2))
later.apply(to: &t2)
precondition(t2.regions.contains { $0.name == "I" && $0.startBeats == 11 }, "INTRO clip should land at 11")
precondition(t2.regions.contains { $0.name == "V" && $0.startBeats == 0 }, "VERSE should slide to 0")
precondition(t2.regions.contains { $0.name == "X" && $0.startBeats == 12 && $0.offsetBeats == 0 && $0.lengthBeats == 2 }, "crossing clip's INTRO piece")
precondition(t2.regions.contains { $0.name == "X" && $0.startBeats == 0 && $0.offsetBeats == 2 && $0.lengthBeats == 2 }, "crossing clip's VERSE piece")
precondition(t2.regions.contains { $0.name == "O" && $0.startBeats == 14 }, "OUTRO must not move")
precondition(t2.automation[0].points.contains { $0.beat == 1 && $0.value == 1 }, "VERSE automation slides with it")
precondition(t2.automation[0].points.contains { $0.beat == 15 && $0.value == 9 }, "OUTRO automation stays")
precondition(later.moved(0) == 10 && later.moved(4) == 0 && later.moved(12) == 8 && later.moved(14) == 14, "marker positions")
guard let earlier = ArrangementSectionMove(source: m2[2].id, before: m2[0].id, markers: m2, songEnd: 16) else { fatalError("earlier move refused") }
precondition(earlier.moved(12) == 0 && earlier.moved(13.5) == 1.5 && earlier.moved(0) == 2 && earlier.moved(4) == 6 && earlier.moved(14) == 14, "earlier move positions")
guard let toEnd = ArrangementSectionMove(source: m2[1].id, before: nil, markers: m2, songEnd: 16) else { fatalError("move to end refused") }
precondition(toEnd.moved(4) == 8 && toEnd.moved(12) == 4 && toEnd.moved(14) == 6 && toEnd.moved(0) == 0, "move to end positions")
// Every beat of the span lands somewhere once: the move is a rotation, nothing doubled or lost.
for plan in [later, earlier, toEnd] {
    var landed = (0..<64).map { plan.moved(Double($0) / 4) }
    landed.sort()
    precondition(landed == (0..<64).map { Double($0) / 4 }, "a move must be a rearrangement of the same beats")
}
print("arrangement section moves: later, earlier, to the end, crossing clips, automation and refusals passed")
