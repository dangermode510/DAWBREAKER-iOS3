// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: piano roll key names and the \ / Shift-I keys, R ROLL KEYS
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/rollkeys/check.sh. The session lines
// (the keys through a real Session, one undo) are in `keyFocusRegressions`.
//   • Every key on the roll's keyboard is named (RollKeyLabel, Editors/RollKeyboard.swift) and the
//     name fits its key at every row height the roll zooms to.
//   • \ = Trim Note End to Remove Overlaps (Model/NoteOverlaps.swift).
//   • Shift-I = Invert Selection (NoteSelection.inverted).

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

        // Shift-I Invert Selection.
        let picked: Set<UUID> = [line[0].id, line[2].id]
        let inv = NoteSelection.inverted(picked, in: line)
        check(inv == [line[1].id, line[3].id], "R ROLL KEYS: Shift-I selects the unselected notes and lets go of the rest")
        check(NoteSelection.inverted(inv, in: line) == picked, "R ROLL KEYS: Shift-I twice gives the first selection back")
        check(NoteSelection.inverted([], in: line) == all && NoteSelection.inverted(all, in: line).isEmpty,
              "R ROLL KEYS: nothing selected selects every note; everything selected clears")
    }
}
