// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: key focus and the arrow keys (Model/KeyFocus.swift), R KEY FOCUS
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/keyfocus/check.sh. The session checks
// (each window's arrows through a real Session) are in `keyFocusRegressions` below.

enum KeyFocusSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias K = KeyFocusArea
        let all = K.open(editor: true, mixer: true)
        check(all == [.tracks, .editor, .mixer] && K.open(editor: false, mixer: true) == [.tracks, .mixer],
              "R KEY FOCUS: the Tracks area, then the editor and the mixer when open, top to bottom")
        check(K.cycled(from: .tracks, open: all) == .editor && K.cycled(from: .mixer, open: all) == .tracks
              && K.cycled(from: .tracks, open: all, back: true) == .mixer,
              "R KEY FOCUS: Tab goes round the open windows, Shift-Tab the other way")
        check(K.effective(.mixer, open: [.tracks, .editor]) == .tracks && K.effective(.editor, open: all) == .editor,
              "R KEY FOCUS: a closed window hands the focus back to the Tracks area")
        let frames: [K: CGRect] = [.tracks: CGRect(x: 0, y: 0, width: 1000, height: 400),
                                   .editor: CGRect(x: 0, y: 400, width: 1000, height: 300),
                                   .mixer: CGRect(x: 0, y: 700, width: 1000, height: 300)]
        check(K.touched(CGPoint(x: 10, y: 500), frames: frames, open: all) == .editor
              && K.touched(CGPoint(x: 10, y: 800), frames: frames, open: [.tracks]) == nil
              && K.touched(CGPoint(x: 10, y: 10), frames: frames, open: all) == .tracks,
              "R KEY FOCUS: a touch gives the focus to the open window it lands in")

        let a = UUID(), b = UUID(), c = UUID()
        check(ArrowStep.neighbour(of: b, in: [a, b, c], by: 1) == c && ArrowStep.neighbour(of: b, in: [a, b, c], by: -1) == a
              && ArrowStep.neighbour(of: c, in: [a, b, c], by: 1) == nil && ArrowStep.neighbour(of: nil, in: [a, b, c], by: -1) == c,
              "R KEY FOCUS: ↑ / ↓ (and the mixer's ← / →) step to the neighbour, stopping at the ends")
        check(ArrowStep.neighbour(of: a, in: [a, b, c], by: 5) == c && ArrowStep.neighbour(of: c, in: [a, b, c], by: -2) == a
              && ArrowStep.neighbour(of: a, in: [a, b, c], by: -1) == nil && ArrowStep.neighbour(of: b, in: [a, b, c], by: 0) == nil,
              "R KEY FOCUS: several steps at once stop at the first or last track")
        let regions = [(id: c, start: 16.0), (id: a, start: 0.0), (id: b, start: 8.0)]
        check(ArrowStep.onTimeline(regions, picked: [a], at: 0, forward: true) == b
              && ArrowStep.onTimeline(regions, picked: [b], at: 0, forward: false) == a
              && ArrowStep.onTimeline(regions, picked: [c], at: 0, forward: true) == nil,
              "R KEY FOCUS: ← / → step to the region (note) before / after the picked one")
        check(ArrowStep.onTimeline(regions, picked: [], at: 5, forward: true) == b && ArrowStep.onTimeline(regions, picked: [], at: 5, forward: false) == a,
              "R KEY FOCUS: with none picked, → takes the next from the playhead, ← the one before it")
        check(ArrowStep.onTimeline(regions, picked: [a, c], at: 0, forward: false) == nil && ArrowStep.onTimeline(regions, picked: [a, b], at: 0, forward: true) == c,
              "R KEY FOCUS: from several picked notes, → goes past the last and ← before the first")

        // ⌥↑ / ⌥↓: top / bottom note of each chord.
        let low = UUID(), mid = UUID(), top = UUID(), lone = UUID()
        let chord = [(id: low, start: 0.0, pitch: 48), (id: top, start: 0.0005, pitch: 67), (id: mid, start: 0.0, pitch: 60),
                     (id: lone, start: 1.0, pitch: 55)]
        check(ArrowStep.extremes(chord, highest: true) == [top, lone] && ArrowStep.extremes(chord, highest: false) == [low, lone],
              "R KEY FOCUS: Option-↑ / ↓ select the highest / lowest note of each chord")

        // Delete follows the key focus (DeleteScope).
        check(DeleteScope.of(.editor, editorShowsAudio: false) == .notes && DeleteScope.of(.editor, editorShowsAudio: true) == .audioEditor
              && DeleteScope.of(.tracks, editorShowsAudio: true) == .tracksArea && DeleteScope.of(.mixer, editorShowsAudio: false) == .strips,
              "R KEY FOCUS: Delete acts on the focused window only (piano roll notes, audio editor, Tracks area clips, mixer strips)")
        check(K.open(editor: true, mixer: true, full: .editor) == [.editor] && K.effective(.tracks, open: [.editor]) == .editor
              && K.open(editor: false, mixer: true, full: .editor) == [.tracks, .mixer],
              "R KEY FOCUS: a full-screen window is the only one with the focus")

        // Set Nudge Value.
        check(NudgeValue.snap.beats(snap: 0.25, beatsPerBar: 4) == 0.25 && NudgeValue.tick.beats(snap: 1, beatsPerBar: 4) == 1.0 / 960
              && NudgeValue.bar.beats(snap: 1, beatsPerBar: 3) == 3 && NudgeValue.sixteenth.beats(snap: 1, beatsPerBar: 4) == 0.25,
              "R KEY FOCUS: Nudge Value steps (Snap follows the roll's snap, Tick is 1/960 beat, Bar follows the meter)")
        check(Set(NudgeValue.allCases.map(\.rawValue)).count == NudgeValue.allCases.count, "R KEY FOCUS: every Nudge Value is saved under its own name")
    }
}

#if canImport(UIKit)
@MainActor extension SelfTest {
    static func keyFocusRegressions(_ check: (Bool, String) -> Void) {
        KeyFocusSelfTest.run(check)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-KF-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.newProject()
        let one = s.addTrack(kind: .midi), two = s.addTrack(kind: .midi)
        s.addMidiRegion(trackID: two, atBeat: 0)
        s.addMidiRegion(trackID: two, atBeat: 16)
        let regions = s.project.track(two)?.sortedRegions.map(\.id) ?? []

        // Tracks area.
        check(s.keyFocus == .tracks && !s.showsKeyFocusBorder, "R KEY FOCUS: alone, the Tracks area has the focus and no border")
        s.arrowKey(.up, atBeat: 0)
        check(s.selectedChannelID == one, "R KEY FOCUS: ↑ in the Tracks area selects the track above")
        s.arrowKey(.down, atBeat: 0)
        check(s.selectedChannelID == two, "R KEY FOCUS: ↓ selects the track below")
        s.selectedRegionIDs = []; s.selectedRegionID = nil
        s.arrowKey(.right, atBeat: 0)
        let firstRight = s.selectedRegionID
        s.arrowKey(.right, atBeat: 0)
        check(regions.count == 2 && firstRight == regions[0] && s.selectedRegionID == regions[1],
              "R KEY FOCUS: → selects the next region on the track")
        s.arrowKey(.left, atBeat: 0)
        check(s.selectedRegionID == regions[0], "R KEY FOCUS: ← selects the region before")

        // Piano roll.
        s.editorOpen = true
        check(s.keyFocus == .editor && s.showsKeyFocusBorder, "R KEY FOCUS: opening the editor gives it the focus, with the border")
        let rid = regions[0]
        s.edit("KF notes") { p in p.update(two) { $0.update(region: rid) { r in
            r.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1), MidiNote(pitch: 64, startBeats: 0, lengthBeats: 1),
                       MidiNote(pitch: 62, startBeats: 1, lengthBeats: 1)]
        } } }
        let notes = s.project.track(two)?.region(rid)?.notes ?? []
        // Command-A with the roll open must still follow the active window.
        s.setKeyFocus(.tracks)
        s.selectedNoteIDs = []
        s.selectAllInKeyFocus(atBeat: 0)
        check(s.selectedRegionIDs == Set(s.project.tracks.flatMap { $0.regions.map(\.id) })
              && s.selectedNoteIDs.isEmpty,
              "R KEY FOCUS: Command-A in arrangement selects all clips, not notes, even with the roll open")
        // Restore a single edited clip to check the note-only selection.
        s.selectedRegionIDs = []; s.selectedRegionID = rid
        s.setKeyFocus(.editor)
        s.selectAllInKeyFocus(atBeat: 0)
        check(s.selectedNoteIDs == Set(notes.map(\.id)) && s.selectedRegionIDs.isEmpty && s.selectedRegionID == rid,
              "R KEY FOCUS: Command-A in piano roll selects notes without expanding clip selection")
        s.selectedNoteIDs = []
        s.arrowKey(.right, atBeat: 0)
        check(s.selectedNoteIDs == [notes[0].id], "R KEY FOCUS: → in the piano roll selects the first note")
        s.arrowKey(.right, atBeat: 0); s.arrowKey(.right, atBeat: 0)
        check(s.selectedNoteIDs == [notes[2].id], "R KEY FOCUS: → walks the notes in time order")
        s.arrowKey(.up, atBeat: 0)
        check(s.project.track(two)?.region(rid)?.notes.first { $0.id == notes[2].id }?.pitch == 63, "R KEY FOCUS: ↑ transposes the note a semitone")
        s.arrowKey(.down, shift: true, atBeat: 0)
        check(s.project.track(two)?.region(rid)?.notes.first { $0.id == notes[2].id }?.pitch == 51, "R KEY FOCUS: Shift-↓ transposes it an octave")
        let before = s.project.track(two)?.region(rid)?.notes.first { $0.id == notes[2].id }?.startBeats ?? 0
        s.arrowKey(.right, shift: true, atBeat: 0)
        let after = s.project.track(two)?.region(rid)?.notes.first { $0.id == notes[2].id }?.startBeats ?? 0
        check(abs(after - before - s.rollNudgeStep) < 1e-9, "R KEY FOCUS: Shift-→ nudges the note by the Nudge Value")
        s.selectedNoteIDs = []
        s.arrowKey(.up, option: true, atBeat: 0)
        check(s.selectedNoteIDs == [notes[1].id, notes[2].id], "R KEY FOCUS: Option-↑ selects the top note of each chord")
        let picked = s.selectedChannelID
        s.arrowKey(.down, atBeat: 0)
        check(s.selectedChannelID == picked, "R KEY FOCUS: ↓ in the piano roll never changes the track")

        let saved = s.project.track(two)?.region(rid)?.notes ?? []

        // \ Trim Note End to Remove Overlaps and Shift-I inverting the selected notes (R ROLL KEYS).
        RollKeysSelfTest.run(check)
        let legato = [MidiNote(pitch: 60, startBeats: 8, lengthBeats: 1.5), MidiNote(pitch: 62, startBeats: 9, lengthBeats: 1)]
        s.edit("KF legato") { p in p.update(two) { $0.update(region: rid) { r in r.notes += legato } } }
        s.selectedNoteIDs = [legato[0].id]
        s.trimNoteEndsToRemoveOverlaps(regionID: rid, trackID: two)
        check(s.project.track(two)?.region(rid)?.notes.first { $0.id == legato[0].id }?.lengthBeats == 1,
              "R ROLL KEYS: \\ in the piano roll trims the selected note to the next note")
        s.undo()
        check(s.project.track(two)?.region(rid)?.notes.first { $0.id == legato[0].id }?.lengthBeats == 1.5,
              "R ROLL KEYS: one undo puts the note end back")
        let others = (s.project.track(two)?.region(rid)?.notes ?? []).filter { !legato.map(\.id).contains($0.id) }
        s.selectedNoteIDs = Set(legato.map(\.id))
        s.invertSelectedNotes(regionID: rid, trackID: two)
        let now = s.project.track(two)?.region(rid)?.notes ?? []
        check(now.first { $0.id == legato[0].id }?.pitch == 62 && now.first { $0.id == legato[1].id }?.pitch == 60
              && others.allSatisfy { o in now.contains(o) },
              "R ROLL KEYS: Shift-I inverts the selected notes and leaves every other note alone")
        s.undo()

        // ⌘T ⌘J ⌃M ⌘R ⌥⇧\ through the session, each one undo step (R ROLL KEYS).
        func notesNow() -> [MidiNote] { s.project.track(two)?.region(rid)?.notes ?? [] }
        let start = s.project.track(two)?.region(rid)?.startBeats ?? 0
        let count0 = notesNow().count
        s.selectedNoteIDs = [legato[0].id]
        s.splitNotesAtPlayhead(regionID: rid, trackID: two, atBeat: start + 8.5)
        check(notesNow().count == count0 + 1 && notesNow().first { $0.id == legato[0].id }?.lengthBeats == 0.5
              && s.selectedNoteIDs.count == 2,
              "R ROLL KEYS: ⌘T splits the selected note at the playhead and selects both halves")
        s.joinSelectedNotes(regionID: rid, trackID: two)
        check(notesNow().count == count0 && notesNow().first { $0.id == legato[0].id }?.lengthBeats == 1.5,
              "R ROLL KEYS: ⌘J joins the two halves back into one note")
        s.undo(); s.undo()
        check(notesNow().count == count0 && notesNow().first { $0.id == legato[0].id }?.lengthBeats == 1.5,
              "R ROLL KEYS: one undo each for join and split")
        s.selectedNoteIDs = [legato[1].id]
        s.toggleMuteSelectedNotes(regionID: rid, trackID: two)
        check(notesNow().first { $0.id == legato[1].id }?.isMuted == true, "R ROLL KEYS: ⌃M mutes the selected note")
        s.toggleMuteSelectedNotes(regionID: rid, trackID: two)
        check(notesNow().first { $0.id == legato[1].id }?.isMuted == false, "R ROLL KEYS: ⌃M again unmutes it")
        s.undo(); s.undo()
        s.selectedNoteIDs = Set(legato.map(\.id))
        s.repeatSelectedNotes(regionID: rid, trackID: two)
        check(notesNow().count == count0 + 2 && s.selectedNoteIDs.count == 2
              && notesNow().filter { s.selectedNoteIDs.contains($0.id) }.allSatisfy { $0.startBeats >= 10 - 1e-9 },
              "R ROLL KEYS: ⌘R repeats the selection right after itself and selects the copies")
        s.undo()
        check(notesNow().count == count0, "R ROLL KEYS: one undo takes the repeat out")
        s.selectedNoteIDs = [legato[0].id]
        s.extendNoteEndsToNextChord(regionID: rid, trackID: two)
        check(notesNow().first { $0.id == legato[0].id }?.lengthBeats == 1, "R ROLL KEYS: ⌥⇧\\ extends the note end to the next chord")
        s.undo()
        // The two inward edge commands must preserve every other note and undo as one edit.
        let chordTrim = [MidiNote(pitch: 65, startBeats: 1, lengthBeats: 2),
                         MidiNote(pitch: 67, startBeats: 1.25, lengthBeats: 1.25),
                         MidiNote(pitch: 69, startBeats: 1.5, lengthBeats: 1.75)]
        s.edit("KF inward trim fixture") { p in p.update(two) { $0.update(region: rid) { r in r.notes += chordTrim } } }
        let trimIDs = Set(chordTrim.map(\.id)), beforeTrim = notesNow()
        s.selectedNoteIDs = trimIDs
        s.trimSelectedNoteEdge(regionID: rid, trackID: two, edge: .start)
        let inwardStarts = notesNow()
        check(inwardStarts.filter { trimIDs.contains($0.id) }.allSatisfy { $0.startBeats == 1.5 }
              && inwardStarts.filter { !trimIDs.contains($0.id) } == beforeTrim.filter { !trimIDs.contains($0.id) },
              "R ROLL KEYS: Shift-/ aligns selected starts inward and leaves other notes unchanged")
        s.undo(); check(notesNow() == beforeTrim, "R ROLL KEYS: one undo restores inward starts")
        s.redo(); check(notesNow() == inwardStarts, "R ROLL KEYS: redo restores inward starts")
        s.undo()
        s.selectedNoteIDs = trimIDs
        s.trimSelectedNoteEdge(regionID: rid, trackID: two, edge: .end)
        let inwardEnds = notesNow()
        check(inwardEnds.filter { trimIDs.contains($0.id) }.allSatisfy { $0.endBeats == 2.5 }
              && inwardEnds.filter { !trimIDs.contains($0.id) } == beforeTrim.filter { !trimIDs.contains($0.id) },
              "R ROLL KEYS: Shift-backslash aligns selected ends inward and leaves other notes unchanged")
        s.undo(); check(notesNow() == beforeTrim, "R ROLL KEYS: one undo restores inward ends")
        s.redo(); check(notesNow() == inwardEnds, "R ROLL KEYS: redo restores inward ends")
        s.undo()
        s.edit("KF legato off") { p in p.update(two) { $0.update(region: rid) { r in r.notes = saved } } }
        s.selectedNoteIDs = []

        // Mixer and Tab.
        s.mixerPaneOpen = true
        check(s.keyFocus == .mixer, "R KEY FOCUS: opening the mixer gives it the focus")
        s.arrowKey(.left, atBeat: 0)
        check(s.selectedChannelID == one, "R KEY FOCUS: ← in the mixer selects the strip to the left")
        let fader = s.project.track(one)?.faderDecibels
        s.arrowKey(.up, atBeat: 0)
        check(s.project.track(one)?.faderDecibels == fader && s.selectedChannelID == one, "R KEY FOCUS: ↑ in the mixer moves nothing")
        s.cycleKeyFocus()
        check(s.keyFocus == .tracks, "R KEY FOCUS: Tab from the mixer goes round to the Tracks area")
        s.cycleKeyFocus(back: true)
        check(s.keyFocus == .mixer, "R KEY FOCUS: Shift-Tab goes back")
        s.mixerPaneOpen = false
        check(s.keyFocus == .tracks, "R KEY FOCUS: closing the focused window hands the focus to the Tracks area")
        s.editorOpen = false

        // Delete follows the key focus: the piano roll takes notes and never the clip; a click
        // back in the Tracks area takes the clip; the mixer takes its strip, never a clip.
        s.select(two)
        s.editorOpen = true
        s.selectedRegionID = rid; s.selectedRegionIDs = [rid]
        let held = s.project.track(two)?.region(rid)?.notes ?? []
        let trackCount = s.project.tracks.count
        s.selectedNoteIDs = Set(held.prefix(2).map(\.id))
        s.deleteSelection(atBeat: 0)
        check(held.count == 3 && s.project.track(two)?.region(rid)?.notes.map(\.id) == [held[2].id],
              "R KEY FOCUS: Delete in the piano roll removes the selected notes (a chord) and keeps the clip")
        s.selectedNoteIDs = []
        s.deleteSelection(atBeat: 0)
        check(s.project.track(two)?.region(rid) != nil && s.project.tracks.count == trackCount,
              "R KEY FOCUS: Delete in the piano roll with no notes picked never removes a clip or a track")
        s.setKeyFocus(.tracks)
        s.deleteSelection(atBeat: 0)
        check(s.project.track(two)?.region(rid) == nil && s.project.tracks.count == trackCount,
              "R KEY FOCUS: after a click back in the Tracks area, Delete removes the picked clip")
        s.setKeyFocus(.editor)
        check(s.keyFocus == .editor, "R KEY FOCUS: a click back in the piano roll gives it the focus again")
        s.editorOpen = false
        s.mixerPaneOpen = true
        s.select(one)
        s.selectedRegionIDs = Set(regions.dropFirst())
        s.deleteSelection(atBeat: 0)
        check(s.project.track(one) == nil && s.project.track(two)?.regions.count == 1,
              "R KEY FOCUS: Delete in the mixer removes the selected strip's track, never a clip")
        s.selectedRegionIDs = []
        s.mixerPaneOpen = false

        let keys = ShortcutTable.all.filter { KeyHost.input(for: $0.key) == "\t" || KeyHost.repeatable($0) }
        check(keys.contains { $0.name.hasPrefix("Next key focus") } && keys.contains { $0.name.hasPrefix("Left:") } && keys.contains { $0.name.hasPrefix("Right:") },
              "R KEY FOCUS: Tab and every arrow are in the shortcut table")
    }
}
#endif
