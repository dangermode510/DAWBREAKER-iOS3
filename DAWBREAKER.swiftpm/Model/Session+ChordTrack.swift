// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

extension Session {
    func setChord(at beat: Double, root: Int, shapeID: String) {
        guard beat.isFinite, beat >= 0, beat < project.songEndBeats,
              (0..<12).contains(root), ChordShape.all.contains(where: { $0.id == shapeID }) else { return }
        // Replacing a chord at this beat preserves its identity. Each choice is one undo step.
        let at = snapBeat(beat)
        guard at < project.songEndBeats else { return }
        guard project.chordTrack.contains(where: { $0.beat == at }) ||
                project.chordTrack.count < ChordTrackEvent.maximumCount else { return }
        edit("Set Chord") { project in
            if let index = project.chordTrack.firstIndex(where: { $0.beat == at }) {
                project.chordTrack[index].root = root
                project.chordTrack[index].shapeID = shapeID
            } else {
                project.chordTrack.append(ChordTrackEvent(beat: at, root: root, shapeID: shapeID))
                project.chordTrack.sort { $0.beat < $1.beat }
            }
        }
    }

    func changeChord(_ id: UUID, root: Int, shapeID: String) {
        guard (0..<12).contains(root), ChordShape.all.contains(where: { $0.id == shapeID }),
              project.chordTrack.contains(where: { $0.id == id }) else { return }
        edit("Change Chord") { project in
            guard let index = project.chordTrack.firstIndex(where: { $0.id == id }) else { return }
            project.chordTrack[index].root = root
            project.chordTrack[index].shapeID = shapeID
        }
    }

    func removeChord(_ id: UUID) {
        guard project.chordTrack.contains(where: { $0.id == id }) else { return }
        edit("Remove Chord") { $0.chordTrack.removeAll { $0.id == id } }
    }
}
