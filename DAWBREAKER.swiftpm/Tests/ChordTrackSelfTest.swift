// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

@MainActor extension SelfTest {
    static func chordTrackRegressions(_ check: (Bool, String) -> Void) {
        let c = ChordTrackEvent(beat: 2.5, root: 0, shapeID: ChordShape.major7.id)
        let g = ChordTrackEvent(beat: 7, root: 7, shapeID: ChordShape.dominant7.id)
        let malformed = [ChordTrackEvent(beat: .nan, root: 0, shapeID: "maj"),
                         ChordTrackEvent(beat: -1, root: 0, shapeID: "maj"),
                         ChordTrackEvent(beat: 16, root: 0, shapeID: "maj"),
                         ChordTrackEvent(beat: 4, root: 12, shapeID: "maj"),
                         ChordTrackEvent(beat: 4, root: 0, shapeID: "unknown"), g, c, c]
        let clean = ChordTrackEvent.recalled(malformed, songEnd: 16)
        check(clean == [c, g], "R CHORD TRACK: recall sorts fractional beats and removes corrupt or duplicate events")
        check(ChordTrackEvent.active(at: 2.49, in: clean) == nil
              && ChordTrackEvent.active(at: 2.5, in: clean) == c
              && ChordTrackEvent.active(at: 6.99, in: clean) == c
              && ChordTrackEvent.active(at: 7, in: clean) == g,
              "R CHORD TRACK: a chord lasts until the next event at its exact beat")
        let many = (0..<300).map { ChordTrackEvent(beat: Double($0), root: 0, shapeID: "maj") }
        check(ChordTrackEvent.recalled(many, songEnd: 400).count == ChordTrackEvent.maximumCount,
              "R CHORD TRACK: saved events are bounded")
        let patterns = ChordProgression.allCases
        check(patterns.count == 6 && patterns.allSatisfy { pattern in
            pattern.events(start: 0, barBeats: 4, tonic: 2, songEnd: 64)?.count == pattern.steps.count
        }, "R CHORD TRACK: every supplied progression fits as editable chord events")
        let minor = ChordProgression.minorSevenFour.events(start: 8, barBeats: 4, tonic: 2, songEnd: 32)
        check(minor?.map(\.root) == [2, 0, 7] && minor?.map(\.shapeID) == ["min", "maj", "min"]
              && minor?.map(\.beat) == [8, 12, 16],
              "R CHORD TRACK: i–♭VII–iv transposes to the project key on exact bars")
        check(ChordProgression.minorSevenRepeatFive.events(start: 8, barBeats: 4, tonic: 2, songEnd: 32) == nil,
              "R CHORD TRACK: a progression cannot cross Song End")
        if let region = ChordTrackEvent.midiRegion(from: clean, songEnd: 16, octave: 3) {
            check(region.startBeats == 2.5 && region.lengthBeats == 13.5
                  && region.notes.count == 8 && region.notes.prefix(4).map(\.pitch) == [48, 52, 55, 59]
                  && region.notes.prefix(4).allSatisfy { $0.lengthBeats == 4.5 }
                  && region.notes.suffix(4).allSatisfy { $0.startBeats == 4.5 && $0.lengthBeats == 9 },
                  "R CHORD TRACK: MIDI export preserves fractional starts, voicings and chord boundaries")
        } else { check(false, "R CHORD TRACK: valid guide creates editable MIDI") }
        var project = Project.new()
        project.lengthBars = 4
        project.chordTrack = clean
        if let bytes = try? JSONEncoder().encode(project), let recalled = try? JSONDecoder().decode(Project.self, from: bytes) {
            check(recalled.chordTrack == clean, "R CHORD TRACK: project save and recall preserve chords and identities")
        } else { check(false, "R CHORD TRACK: project save and recall encode") }
        if let bytes = try? JSONEncoder().encode(project),
           var legacy = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] {
            legacy.removeValue(forKey: "chordTrack")
            legacy["formatVersion"] = 1
            if let oldBytes = try? JSONSerialization.data(withJSONObject: legacy),
               let recalled = try? JSONDecoder().decode(Project.self, from: oldBytes) {
                check(recalled.chordTrack.isEmpty, "R CHORD TRACK: version 1 songs open without a chord guide")
            } else { check(false, "R CHORD TRACK: version 1 project decodes") }
        } else { check(false, "R CHORD TRACK: version 1 fixture encodes") }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-CHORD-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = Session(engine: AudioEngine(), store: ProjectStore(root: root))
        session.setChord(at: 4, root: 0, shapeID: "min")
        guard let first = session.project.chordTrack.first else {
            check(false, "R CHORD TRACK: ruler action creates a chord"); return
        }
        session.changeChord(first.id, root: 7, shapeID: "7")
        check(session.project.chordTrack.count == 1 && session.project.chordTrack[0].id == first.id
              && session.project.chordTrack[0].root == 7,
              "R CHORD TRACK: changing the harmony keeps the event identity")
        session.undo()
        check(session.project.chordTrack == [first], "R CHORD TRACK: chord change undoes")
        session.redo()
        check(session.project.chordTrack.first?.root == 7, "R CHORD TRACK: chord change redoes")
        session.removeChord(first.id)
        check(session.project.chordTrack.isEmpty, "R CHORD TRACK: removal is applied")
        session.undo()
        check(session.project.chordTrack.first?.id == first.id, "R CHORD TRACK: removal undoes")
        let beforeMIDI = session.project
        session.createMIDIFromChordTrack(octave: 3)
        check(session.project.tracks.count == beforeMIDI.tracks.count + 1
              && session.project.tracks.last?.regions.first?.notes.count == 4,
              "R CHORD TRACK: MIDI creation adds a playable instrument track in one edit")
        session.undo()
        check(session.project == beforeMIDI, "R CHORD TRACK: one undo removes the generated MIDI and track")
        session.insertChordProgression(.minorSevenFour, at: 16.5)
        check(session.project.chordTrack.count == 4
              && session.project.chordTrack.suffix(3).map(\.beat) == [16, 20, 24],
              "R CHORD TRACK: inserting a pattern adds one chord per bar at the ruler location")
        session.undo()
        check(session.project == beforeMIDI, "R CHORD TRACK: one undo removes the whole progression")
    }
}
