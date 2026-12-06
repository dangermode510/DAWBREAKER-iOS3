// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

@MainActor extension SelfTest {
    static func arrangementSectionRegressions(_ check: (Bool, String) -> Void) {
        let marks = [ArrangementMarker(beat: 0, name: "INTRO"),
                     ArrangementMarker(beat: 4, name: "VERSE"),
                     ArrangementMarker(beat: 8, name: "BRIDGE"),
                     ArrangementMarker(beat: 12, name: "OUTRO")]
        guard let swap = ArrangementSectionSwap(source: marks[0].id, destination: marks[3].id,
                                                markers: marks, songEnd: 16) else {
            check(false, "R SECTIONS: valid markers must build a swap"); return
        }
        var track = Track(name: "SECTION TEST", kind: .midi)
        track.regions = [Region(kind: .midi, name: "CROSS", startBeats: 2, lengthBeats: 4,
                                notes: [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 4)]),
                         Region(kind: .midi, name: "LAST", startBeats: 12, lengthBeats: 4,
                                notes: [MidiNote(pitch: 64, startBeats: 0, lengthBeats: 4)])]
        track.automation = [AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: -12),
                                                                      AutomationPoint(beat: 2, value: -6),
                                                                      AutomationPoint(beat: 4, value: -3),
                                                                      AutomationPoint(beat: 12, value: 0),
                                                                      AutomationPoint(beat: 14, value: 3),
                                                                      AutomationPoint(beat: 16, value: 6)])]
        check(swap.canIsolate(track), "R SECTIONS: valid crossing clips may be split before swapping")
        swap.apply(to: &track)
        check(track.regions.count == 3 && track.regions.contains { $0.name == "CROSS" && $0.startBeats == 14 && $0.offsetBeats == 0 && $0.lengthBeats == 2 }
              && track.regions.contains { $0.name == "CROSS" && $0.startBeats == 4 && $0.offsetBeats == 2 && $0.lengthBeats == 2 }
              && track.regions.contains { $0.name == "LAST" && $0.startBeats == 0 && $0.lengthBeats == 4 },
              "R SECTIONS: only the selected pieces move; crossing MIDI content keeps its offset")
        let pts = track.automation[0].points
        check(pts.contains { $0.beat == 14 && $0.value == -6 } && pts.contains { $0.beat == 2 && $0.value == 3 }
              && pts.contains { $0.beat == 4 && $0.value == -3 } && pts.contains { $0.beat == 16 && $0.value == 6 },
              "R SECTIONS: interior automation follows the section while outside boundary points stay")
        var tooShort = Track(name: "SHORT", kind: .audio)
        tooShort.regions = [Region(kind: .audio, name: "EDGE", startBeats: 3.999, lengthBeats: 1)]
        check(!swap.canIsolate(tooShort), "R SECTIONS: a cut too close to a clip edge refuses the edit")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SECTIONS-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = Session(engine: AudioEngine(), store: ProjectStore(root: root))
        session.addTrack(kind: .midi)
        guard let id = session.project.tracks.first?.id else { check(false, "R SECTIONS: test track exists"); return }
        session.edit("Seed Sections") { project in
            project.lengthBars = 4
            project.arrangementMarkers = marks
            project.chordTrack = [ChordTrackEvent(beat: 0, root: 0, shapeID: "maj"),
                                  ChordTrackEvent(beat: 12, root: 7, shapeID: "7")]
            project.update(id) { $0.regions = [Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 4),
                                                  Region(kind: .midi, name: "B", startBeats: 12, lengthBeats: 4)] }
        }
        let before = session.project
        session.swapArrangementSections(marks[0].id, with: marks[3].id)
        let after = session.project
        check(after.track(id)?.regions.first(where: { $0.name == "A" })?.startBeats == 12
              && after.track(id)?.regions.first(where: { $0.name == "B" })?.startBeats == 0
              && after.arrangementMarkers.first(where: { $0.id == marks[0].id })?.beat == 12
              && after.chordTrack.first(where: { $0.root == 0 })?.beat == 12
              && after.chordTrack.first(where: { $0.root == 7 })?.beat == 0
              && after.songEndBeats == before.songEndBeats,
              "R SECTIONS: one project edit swaps clips, markers and chords without changing Song End")
        session.undo()
        check(session.project == before, "R SECTIONS: undo restores the entire arrangement")
        session.redo()
        check(session.project == after, "R SECTIONS: redo restores the section swap")
    }
}
