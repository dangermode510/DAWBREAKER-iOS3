// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the piano roll on several picked clips, through the session
//
// R ROLL JOIN SESSION: with clips picked (Select then tap) the roll's region is all of them;
// a drag, a transpose, Quantize, Nudge and a paste each land in the right clip as one undo step;
// a tap that changes nothing adds no undo step; ghosts leave out every picked clip; one picked
// clip edits alone as before. Runs in the app's self-test (needs the session).

@MainActor extension SelfTest {
    // Not optimised: the Release compiler (Xcode 26.3) crashes in its closure capture pass on this
    // test's nested helpers. It is a launch self-test, never on the audio path.
    @_optimize(none)
    static func rollJoinSessionRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-RJ-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var t = Track(name: "Hats", kind: .midi)
        var a = Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 8)
        a.notes = [MidiNote(pitch: 60, startBeats: 1, lengthBeats: 0.5)]
        var b = Region(kind: .midi, name: "B", startBeats: 8, lengthBeats: 8)
        b.notes = [MidiNote(pitch: 62, startBeats: 2, lengthBeats: 0.5)]
        t.regions = [a, b]
        s.edit("Roll join test track") { $0.tracks.append(t) }
        func clip(_ id: UUID) -> Region? { s.project.track(t.id)?.region(id) }

        s.selectedRegionIDs = [a.id, b.id]
        s.selectedRegionID = a.id
        guard let joined = s.editingRegion(for: t.id, atBeat: 0), joined.id == RollJoin.id else {
            check(false, "R ROLL JOIN SESSION: two picked clips are the roll's region"); return
        }
        check(joined.notes.map(\.startBeats) == [1, 10], "R ROLL JOIN SESSION: both clips' notes show at their song places")
        check(s.editingRegionID(for: t.id, atBeat: 0) == RollJoin.id, "R ROLL JOIN SESSION: the per-frame id check agrees")

        // A drag: B's note to beat 3 (inside A), live then committed.
        let bNote = b.notes[0].id
        s.beginGesture()
        s.updateNotes(regionID: RollJoin.id, trackID: t.id, commit: false) { notes in
            if let i = notes.firstIndex(where: { $0.id == bNote }) { notes[i].startBeats = 3 }
        }
        s.updateNotes(regionID: RollJoin.id, trackID: t.id, commit: true) { _ in }
        check(clip(a.id)?.notes.contains { $0.id == bNote && $0.startBeats == 3 } == true && clip(b.id)?.notes.isEmpty == true,
              "R ROLL JOIN SESSION: a note dragged into another picked clip moves to it")
        check(s.history.undoLabel == "Edit notes", "R ROLL JOIN SESSION: the drag is one undo step")
        s.undo()
        check(clip(a.id)?.notes == a.notes && clip(b.id)?.notes == b.notes, "R ROLL JOIN SESSION: Undo puts both clips back")

        // A tap that changes nothing.
        let label = s.history.undoLabel
        s.beginGesture()
        s.updateNotes(regionID: RollJoin.id, trackID: t.id, commit: true) { _ in }
        check(s.history.undoLabel == label && clip(a.id) == a && clip(b.id) == b, "R ROLL JOIN SESSION: a tap that changes nothing adds no undo step")

        // Transpose across clips.
        s.selectedNoteIDs = [a.notes[0].id, bNote]
        s.transposeSelectedNotes(regionID: RollJoin.id, trackID: t.id, by: 12)
        check(clip(a.id)?.notes.first?.pitch == 72 && clip(b.id)?.notes.first?.pitch == 74, "R ROLL JOIN SESSION: a transpose reaches the selected notes in every clip")
        s.undo()

        // One MIDI Transform changes all four dimensions across the joined clips, and Undo
        // restores both clips together. The pure model's boundary cases run on Linux.
        s.applyMIDITransform(MIDITransform(semitones: 7, timingTicks: 120, durationPercent: 200, velocityOffset: -20),
                             regionID: RollJoin.id, trackID: t.id, selected: [a.notes[0].id, bNote])
        let changedA = clip(a.id)?.notes.first, changedB = clip(b.id)?.notes.first
        check(changedA?.pitch == 67 && changedB?.pitch == 69
              && changedA?.startBeats == 1.125 && changedB?.startBeats == 2.125
              && changedA?.lengthBeats == 1 && changedB?.lengthBeats == 1
              && changedA?.velocity == 80 && changedB?.velocity == 80
              && s.history.undoLabel == "MIDI Transform",
              "R MIDI TRANSFORM: joined clips change pitch, timing, length and velocity in one edit")
        s.undo()
        check(clip(a.id)?.notes == a.notes && clip(b.id)?.notes == b.notes,
              "R MIDI TRANSFORM: Undo restores both clips")

        // The same joined edit routes a velocity curve to each source clip and remains one
        // undo step, rather than storing only the joined display's temporary note values.
        s.applyMIDITransform(MIDITransform(velocityCurve: MIDIVelocityCurve(start: 40, end: 110)),
                             regionID: RollJoin.id, trackID: t.id, selected: [a.notes[0].id, bNote])
        check(clip(a.id)?.notes.first?.velocity == 40 && clip(b.id)?.notes.first?.velocity == 110
              && s.history.undoLabel == "MIDI Transform",
              "R MIDI TRANSFORM: velocity curve spans joined clips in one edit")
        s.undo()
        check(clip(a.id)?.notes == a.notes && clip(b.id)?.notes == b.notes,
              "R MIDI TRANSFORM: velocity curve Undo restores both clips")

        // Nudge keeps each note in its clip.
        s.nudgeNotes(regionID: RollJoin.id, trackID: t.id, by: 0.5)
        check(clip(a.id)?.notes.first?.startBeats == 1.5 && clip(b.id)?.notes.first?.startBeats == 2.5, "R ROLL JOIN SESSION: Nudge moves notes inside their own clips")
        s.undo()

        // Paste at song beat 12 (joined content beat 12) lands in B.
        s.noteClipboard = [MidiNote(pitch: 48, startBeats: 0, lengthBeats: 1)]
        s.pasteNotes(regionID: RollJoin.id, trackID: t.id, atBeat: 12)
        check(clip(b.id)?.notes.contains { $0.pitch == 48 && $0.startBeats == 4 } == true, "R ROLL JOIN SESSION: a pasted note goes into the clip under it")
        s.undo()

        // Ghosts leave out both picked clips.
        let ghosts = GhostNotes.notes(in: s.project, editing: Set([a.id, b.id]))
        check(!ghosts.contains { $0.trackID == t.id }, "R ROLL JOIN SESSION: no picked clip ghosts behind its own notes")

        // Collapse the explicit group before focusing a single clip.
        s.selectedRegionIDs = []
        s.selectedRegionID = b.id
        check(s.editingRegion(for: t.id, atBeat: 0)?.id == b.id, "R ROLL JOIN SESSION: one picked clip is edited alone, as before")
    }
}
