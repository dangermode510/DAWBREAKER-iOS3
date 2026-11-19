// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: piano roll key names and the \ / Shift-I keys, R ROLL KEYS
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/rollkeys/check.sh. The session lines
// (the keys through a real Session, one undo) are in `keyFocusRegressions`.
//   • Every key on the roll's keyboard is named (RollKeyLabel, Editors/RollKeyboard.swift) and the
//     name fits its key at every row height the roll zooms to.
//   • \ = Trim Note End to Remove Overlaps (Model/NoteOverlaps.swift).
//   • Shift-I = invert the selected notes upside down (NoteFlip), every other note left alone.
//   • ⌘T split at the playhead, ⌘J join, ⌃M mute, ⌘R repeat, ⇧\ trim to the next note
//     (Model/RollNoteKeys.swift).

enum RollKeysSelfTest {
    /// The keyboard column's width in the piano roll (PianoRollView.keyWidth) less the key's 2 pt edge.
    static let keyWidth = 64.0 - 2

    static func run(_ check: (Bool, String) -> Void) {
        // Key names: all 128, unique, in the app's naming (60 = C4, 48 = C3).
        let names = (0...127).map(RollKeyLabel.text)
        check(Set(names).count == 128, "R ROLL KEYS: every one of the 128 keys has its own name")
        check(RollKeyLabel.text(48) == "C3" && RollKeyLabel.text(49) == "C#3" && RollKeyLabel.text(50) == "D3"
              && RollKeyLabel.text(60) == "C4" && RollKeyLabel.text(71) == "B4",
              "R ROLL KEYS: names follow C3 = 48, C4 = 60, sharps for the black keys")
        check(RollKeyLabel.text(0) == "C-1" && RollKeyLabel.text(127) == "G9", "R ROLL KEYS: the lowest and highest keys are named")

        // Fit: at every row height from the closest zoom-out to the closest zoom-in, every name's
        // line fits inside its row and its width inside the key.
        var heightOK = true, widthOK = true, readable = true
        var h = RollKeyLabel.rowHeights.lowerBound
        while h <= RollKeyLabel.rowHeights.upperBound + 1e-9 {
            let size = RollKeyLabel.fontSize(rowHeight: h)
            if size * RollKeyLabel.lineFactor > h - 1 + 1e-9 { heightOK = false }
            if size <= 0 { readable = false }
            for p in 0...127 where RollKeyLabel.width(p, rowHeight: h) + RollKeyLabel.inset > keyWidth { widthOK = false }
            h += 0.25
        }
        check(heightOK, "R ROLL KEYS: every name fits its row height at every vertical zoom (6 – 40 pt)")
        check(widthOK, "R ROLL KEYS: the longest name (C#-1) fits the key's width at every zoom")
        check(readable && RollKeyLabel.fontSize(rowHeight: 16) >= 9.5,
              "R ROLL KEYS: at the default row height the names are full size")
        check(RollKeyLabel.fontSize(rowHeight: 40) == RollKeyLabel.maxFont, "R ROLL KEYS: zoomed in, the names stop growing")

        // \ Trim Note End to Remove Overlaps.
        func n(_ p: Int, _ s: Double, _ l: Double, v: Int = 100) -> MidiNote { MidiNote(pitch: p, startBeats: s, lengthBeats: l, velocity: v) }
        let line = [n(60, 0, 1.5, v: 90), n(62, 1, 1.5, v: 80), n(64, 2, 0.5), n(65, 3, 1)]
        let all = Set(line.map(\.id))
        let t = NoteOverlaps.trimmed(line, targets: all)
        check(t.count == 2 && t.notes.map(\.lengthBeats) == [1, 1, 0.5, 1],
              "R ROLL KEYS: \\ cuts each overlapping note back to where the next note starts")
        check(zip(t.notes, line).allSatisfy { $0.id == $1.id && $0.pitch == $1.pitch && $0.startBeats == $1.startBeats && $0.velocity == $1.velocity },
              "R ROLL KEYS: \\ moves only note ends (pitch, start, velocity and id stay)")
        check(NoteOverlaps.trimmed(t.notes, targets: all).count == 0, "R ROLL KEYS: pressed again, nothing more changes")
        let one = NoteOverlaps.trimmed(line, targets: [line[1].id])
        check(one.notes.map(\.lengthBeats) == [1.5, 1, 0.5, 1], "R ROLL KEYS: \\ trims only the selected notes")
        check(NoteOverlaps.trimmed(line, targets: [line[0].id]).notes[0].lengthBeats == 1,
              "R ROLL KEYS: an unselected later note still marks where a selected note ends")
        let chord = [n(60, 0, 2), n(64, 0, 2), n(67, 0.02, 2), n(72, 1, 1)]
        let ct = NoteOverlaps.trimmed(chord, targets: Set(chord.map(\.id)))
        check(ct.notes.map(\.lengthBeats) == [1, 1, 0.98, 1],
              "R ROLL KEYS: a chord (even loosely struck) keeps its notes whole and ends where the next note starts")
        let apart = [n(60, 0, 1), n(62, 1, 1), n(64, 2, 1)]
        check(NoteOverlaps.trimmed(apart, targets: Set(apart.map(\.id))).count == 0, "R ROLL KEYS: notes that already touch are left alone")
        check(NoteOverlaps.trimmed(line, targets: []).count == 0, "R ROLL KEYS: no selection changes nothing")

        // Shift-I inverts the selected notes only.
        let dMinor: UInt16 = (1 << 2) | (1 << 4) | (1 << 5) | (1 << 7) | (1 << 9) | (1 << 10) | (1 << 0)
        let rise = [n(62, 0, 1), n(64, 1, 1), n(65, 2, 1), n(69, 3, 1), n(50, 4, 1)]
        let sel: Set<UUID> = Set(rise.prefix(4).map(\.id))
        let flip = NoteFlip.pitches(rise, selected: sel, mask: dMinor)
        func flipped(_ notes: [MidiNote], _ m: [UUID: Int]) -> [Int] { notes.map { m[$0.id] ?? $0.pitch } }
        check(flipped(rise, flip) == [69, 67, 65, 62, 50],
              "R ROLL KEYS: Shift-I turns the selected notes upside down in scale steps (D E F A → A G F D), staying in key")
        check(flip[rise[4].id] == nil, "R ROLL KEYS: Shift-I leaves every unselected note alone")
        var once = rise; for i in once.indices { if let t = flip[once[i].id] { once[i].pitch = t } }
        let back = NoteFlip.pitches(once, selected: sel, mask: dMinor)
        check(flipped(once, back) == rise.map(\.pitch), "R ROLL KEYS: Shift-I twice puts the notes back")
        let chromatic = [n(60, 0, 1), n(61, 1, 1), n(67, 2, 1)]
        check(flipped(chromatic, NoteFlip.pitches(chromatic, selected: Set(chromatic.map(\.id)), mask: dMinor)) == [67, 66, 60],
              "R ROLL KEYS: notes out of the key mirror by semitones, keeping the exact shape")
        check(NoteFlip.pitches(rise, selected: [rise[0].id], mask: dMinor).isEmpty, "R ROLL KEYS: a single selected note never moves")

        noteKeys(check) { p, s, l, v in n(p, s, l, v: v) }
    }

    /// ⌘T ⌘J ⌃M ⌘R ⇧\ (Model/RollNoteKeys.swift).
    static func noteKeys(_ check: (Bool, String) -> Void, _ n: (Int, Double, Double, Int) -> MidiNote) {
        func note(_ p: Int, _ s: Double, _ l: Double, v: Int = 100) -> MidiNote { n(p, s, l, v) }
        func byStart(_ notes: [MidiNote]) -> [MidiNote] { notes.sorted { ($0.startBeats, $0.pitch) < ($1.startBeats, $1.pitch) } }

        // ⌘T split at the playhead.
        var held = note(60, 0, 2, v: 77); held.muted = true
        let line = [held, note(64, 1, 2), note(67, 2.5, 1)]
        check(RollNoteKeys.splitTargets(line, selected: [], atContentBeat: 1.5) == [line[0].id, line[1].id],
              "R ROLL KEYS: ⌘T with nothing selected cuts every note under the playhead")
        check(RollNoteKeys.splitTargets(line, selected: [line[1].id, line[2].id], atContentBeat: 1.5) == [line[1].id],
              "R ROLL KEYS: ⌘T with a selection cuts only the selected notes the playhead crosses")
        check(RollNoteKeys.splitTargets(line, selected: [], atContentBeat: 2.5).isEmpty == false
              && !RollNoteKeys.splitTargets(line, selected: [], atContentBeat: 2.5).contains(line[2].id),
              "R ROLL KEYS: ⌘T never cuts a note that only starts on the playhead")
        let cut = RollNoteKeys.split(line, targets: [line[0].id], atContentBeat: 1.5)
        let right = cut.notes.first { $0.id == cut.right.first }
        check(cut.notes.count == 4 && cut.notes[0].id == line[0].id && cut.notes[0].lengthBeats == 1.5
              && right?.startBeats == 1.5 && right?.lengthBeats == 0.5,
              "R ROLL KEYS: ⌘T leaves the left piece in place and starts a new note at the playhead")
        check(right?.pitch == 60 && right?.velocity == 77 && right?.isMuted == true && right?.id != line[0].id,
              "R ROLL KEYS: the right piece keeps pitch, velocity and mute, with its own id (its own note-on)")

        // ⌘J join.
        let row = [note(60, 0, 1, v: 90), note(60, 1, 1), note(60, 3, 0.5), note(62, 0, 1), note(62, 2, 1)]
        let j = RollNoteKeys.join(row, selected: Set(row.map(\.id)))
        check(j.joined == 3 && j.notes.count == 2, "R ROLL KEYS: ⌘J makes one note per pitch from the selected notes")
        check(j.notes.first { $0.pitch == 60 }.map { $0.id == row[0].id && $0.startBeats == 0 && $0.lengthBeats == 3.5 && $0.velocity == 90 } == true,
              "R ROLL KEYS: the joined note runs first start to last end, gaps included, with the first note's id and velocity")
        check(j.notes.first { $0.pitch == 62 }?.lengthBeats == 3, "R ROLL KEYS: every selected pitch joins on its own row")
        let split = RollNoteKeys.join(row, selected: [row[0].id, row[2].id])
        check(split.joined == 0, "R ROLL KEYS: an unselected note of that pitch in between keeps the two sides apart")
        check(RollNoteKeys.join(row, selected: [row[0].id, row[3].id]).joined == 0, "R ROLL KEYS: notes of different pitches never join")
        let again = RollNoteKeys.join(j.notes, selected: Set(j.notes.map(\.id)))
        check(again.joined == 0, "R ROLL KEYS: ⌘J again changes nothing")

        // ⌃M mute.
        var muteSet = [note(60, 0, 1), note(62, 1, 1), note(64, 2, 1)]
        let two: Set<UUID> = [muteSet[0].id, muteSet[1].id]
        check(RollNoteKeys.muting(muteSet, selected: two), "R ROLL KEYS: ⌃M on playing notes mutes")
        RollNoteKeys.setMuted(&muteSet, selected: two, true)
        check(muteSet[0].isMuted && muteSet[1].isMuted && !muteSet[2].isMuted, "R ROLL KEYS: ⌃M mutes only the selected notes")
        check(!RollNoteKeys.muting(muteSet, selected: two), "R ROLL KEYS: ⌃M on all-muted notes unmutes")
        check(RollNoteKeys.muting(muteSet, selected: [muteSet[1].id, muteSet[2].id]), "R ROLL KEYS: a mixed selection mutes")
        RollNoteKeys.setMuted(&muteSet, selected: two, false)
        check(muteSet.allSatisfy { $0.muted == nil }, "R ROLL KEYS: unmuted notes are exactly as before (nothing extra saved)")

        // ⌘R repeat.
        let bar = [note(36, 0, 0.5), note(38, 1, 0.5), note(42, 3, 0.75)]
        let ids = Set(bar.map(\.id))
        check(RollNoteKeys.repeatSpan(bar, selected: ids, step: 0) == 3.75, "R ROLL KEYS: ⌘R with no Snap repeats the exact selection length")
        check(RollNoteKeys.repeatSpan(bar, selected: ids, step: 1) == 4, "R ROLL KEYS: ⌘R rounds up to the Snap step, so the groove stays on the grid")
        check(RollNoteKeys.repeatSpan(bar, selected: ids, step: 0.25) == 3.75, "R ROLL KEYS: a length already on the grid is kept")
        let copies = RollNoteKeys.repeated(bar, selected: ids, span: 4)
        check(copies.map(\.startBeats) == [4, 5, 7] && copies.map(\.pitch) == [36, 38, 42] && Set(copies.map(\.id)).isDisjoint(with: ids),
              "R ROLL KEYS: ⌘R copies the selection right after itself as new notes")
        check(RollNoteKeys.repeated(bar, selected: [bar[1].id], span: 1).map(\.startBeats) == [2], "R ROLL KEYS: ⌘R copies only the selected notes")

        // ⇧\ trim to the next note.
        let gappy = [note(60, 0, 0.5), note(62, 1, 1.5), note(64, 2, 0.25), note(65, 3, 1)]
        let all = Set(gappy.map(\.id))
        let lg = RollNoteKeys.legato(gappy, targets: all)
        check(lg.notes.map(\.lengthBeats) == [1, 1, 1, 1] && lg.count == 3,
              "R ROLL KEYS: ⇧\\ stretches short notes and cuts long ones to end where the next note starts")
        check(zip(lg.notes, gappy).allSatisfy { $0.id == $1.id && $0.startBeats == $1.startBeats && $0.pitch == $1.pitch },
              "R ROLL KEYS: ⇧\\ moves only note ends")
        check(lg.notes[3].lengthBeats == 1, "R ROLL KEYS: the last note, with nothing after it, stays")
        check(RollNoteKeys.legato(lg.notes, targets: all).count == 0, "R ROLL KEYS: ⇧\\ again changes nothing")
        let chord = [note(60, 0, 0.5), note(64, 0.01, 0.5), note(67, 2, 1)]
        check(RollNoteKeys.legato(chord, targets: Set(chord.map(\.id))).notes.prefix(2).map(\.lengthBeats) == [2, 1.99],
              "R ROLL KEYS: a chord's notes all reach the next note, never each other")
        check(RollNoteKeys.legato(gappy, targets: [gappy[0].id]).notes.map(\.lengthBeats) == [1, 1.5, 0.25, 1],
              "R ROLL KEYS: ⇧\\ changes only the selected notes")
        // ⇧\\ Extend Ends to Next Chord: a strummed chord (each note a little later than the one
        // before, all inside a 64th of the first) ends as one on the next chord's start.
        let strum = [note(60, 0, 0.5), note(64, 0.03, 0.5), note(67, 0.06, 3), note(62, 2, 1), note(65, 2.03, 1), note(69, 4, 1)]
        let sl = RollNoteKeys.legato(strum, targets: Set(strum.map(\.id))).notes
        check(sl.prefix(3).allSatisfy { abs($0.endBeats - 2) < 1e-9 } && sl[3...4].allSatisfy { abs($0.endBeats - 4) < 1e-9 },
              "R ROLL KEYS: ⇧\\ ends every note of a chord, strummed too, exactly where the next chord starts")
        check(sl[5].lengthBeats == 1, "R ROLL KEYS: ⇧\\ leaves the last chord as it is")

        // Note trims (Model/NoteTrim.swift): after \ or ⇧\ a note can be shorter than one grid
        // step or end off the grid. Pressing or dragging its ends must never make it jump.
        check(!NoteTrim.live(dragX: 3, started: false) && NoteTrim.live(dragX: -5, started: false) && NoteTrim.live(dragX: 0, started: true),
              "R ROLL TRIM: a press that has not moved 4 pt trims nothing")
        // A 1/32 note (0.125) with a 1/16 grid (0.25), dragged a hair: it stays 0.125 long, never a whole step.
        check(NoteTrim.length(start: 1, end: 1.125, grid: 0.25, original: 0.125) == 0.125
              && NoteTrim.length(start: 1, end: 1.1, grid: 0.25, original: 0.125) == 0.125,
              "R ROLL TRIM: a note shorter than one grid step never grows when its end is grabbed")
        check(NoteTrim.length(start: 1, end: 1.2, grid: 0.25, original: 0.125) == 0.25,
              "R ROLL TRIM: dragging a short note's end past a grid line lands it there")
        // An end off the grid (1.2) dragged a little left never jumps right to the 1.25 line.
        check(NoteTrim.length(start: 1, end: 1.18, grid: 0.25, original: 0.2) == 0.2 && NoteTrim.length(start: 1, end: 1.22, grid: 0.25, original: 0.2) == 0.25,
              "R ROLL TRIM: an off-grid end only lands on a grid line in the way it is dragged")
        // Its start trim never pulls the start a step earlier than where it was.
        check(NoteTrim.start(wanted: 1.02, end: 1.125, grid: 0.25, original: 0.125) == 1,
              "R ROLL TRIM: a short note's start stays put when grabbed (it used to jump a whole step earlier)")
        check(NoteTrim.start(wanted: 1.3, end: 2, grid: 0.25, original: 1) == 1.25 && NoteTrim.start(wanted: 1.9, end: 2, grid: 0.25, original: 1) == 1.75,
              "R ROLL TRIM: a start trim lands on the grid and keeps at least one step")
        // Song beats: a clip that starts off the grid (offset 0.1) still trims onto the bar lines.
        let off = 0.1
        check(abs(NoteTrim.length(start: 0.5 + off, end: 1.62 + off, grid: 0.25, original: 1) + 0.5 + off - 1.75) < 1e-9,
              "R ROLL TRIM: an end lands on the song's grid line, not one shifted by the clip's offset")
        // ⌥⇧ Align Ends: every selected note ends on the dragged note's grid line.
        let group = [note(60, 0, 1), note(64, 0.5, 0.25), note(67, 1, 3), note(72, 3, 1)]
        let line2 = NoteTrim.alignLine(start: 0, end: 2.1, grid: 0.25, original: 1)
        let al = NoteTrim.alignedLengths(group, line: line2)
        check(line2 == 2 && al[group[0].id] == 2 && al[group[1].id] == 1.5 && al[group[2].id] == 1 && al[group[3].id] == 1,
              "R ROLL TRIM: ⌥⇧-drag ends every selected note on the same grid line; a note starting past it keeps its length")
        check(NoteTrim.alignLine(start: 0, end: 1.1, grid: 0.25, original: 1.1) == 1,
              "R ROLL TRIM: ⌥⇧-drag puts an off-grid end on the nearest grid line at once")
        check(NoteTrim.alignLine(start: 0, end: -1, grid: 0.25, original: 1) == 0.25,
              "R ROLL TRIM: the align line never goes before the dragged note's own start")
    }
}
