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
