// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the undo history (Model/ProjectStore.swift › UndoHistory)
//
// Pure: runs on the iPad at launch (R UNDO HISTORY) and on Linux (tools/undohistory/check.sh,
// with a stand-in Project that has only a name). No step limit; names newest first; taking
// several steps back at once lands on the song before the oldest of them, and Redo brings
// them back one at a time in order.

enum UndoHistorySelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        func song(_ n: Int) -> Project { var p = Project(); p.name = "S\(n)"; return p }
        let h = UndoHistory()
        // Ten thousand edits, S0 → S10000: every one is kept (no step limit).
        let edits = 10_000
        for i in 0..<edits { h.push(song(i), label: "Edit \(i + 1)") }
        var now = song(edits)
        check(h.undoCount == edits, "R UNDO HISTORY: every step must be kept (\(h.undoCount) of \(edits))")
        check(h.undoLabel(at: 0) == "Edit \(edits)" && h.undoLabel == "Edit \(edits)", "R UNDO HISTORY: row 0 must be the step Undo takes back next")
        check(h.undoLabel(at: edits - 1) == "Edit 1", "R UNDO HISTORY: the last row must be the first edit")
        check(h.undoLabel(at: edits) == "" && h.undoLabel(at: -1) == "", "R UNDO HISTORY: a row outside the history must read empty")

        // Picking row 2 (three steps back) lands before Edit 9998, as one move.
        guard let back = h.undo(steps: 3, current: now) else { check(false, "R UNDO HISTORY: three steps back must undo"); return }
        now = back.project
        check(now.name == "S\(edits - 3)", "R UNDO HISTORY: three steps back must land on the song before the oldest of them (got \(now.name))")
        check(back.labels == ["Edit \(edits)", "Edit \(edits - 1)", "Edit \(edits - 2)"], "R UNDO HISTORY: the steps taken back must be named newest first")
        check(h.undoCount == edits - 3 && h.canRedo && h.redoLabel == "Edit \(edits - 2)", "R UNDO HISTORY: after three back, Redo must offer the oldest of them first")

        // Redo brings them back one at a time, in order.
        for expect in [edits - 2, edits - 1, edits] {
            guard let p = h.redo(current: now) else { check(false, "R UNDO HISTORY: redo \(expect) missing"); return }
            now = p
            check(now.name == "S\(expect)", "R UNDO HISTORY: redo must step forward one at a time (expected S\(expect), got \(now.name))")
        }
        check(!h.canRedo && h.undoCount == edits, "R UNDO HISTORY: after redoing all three the history must be whole again")

        // More steps than there are: clamped to the whole history, back to the start.
        guard let all = h.undo(steps: edits + 50, current: now) else { check(false, "R UNDO HISTORY: undo all must undo"); return }
        check(all.project.name == "S0" && h.undoCount == 0 && !h.canUndo, "R UNDO HISTORY: asking for more steps than there are must go back to the start")
        check(h.undo(steps: 1, current: all.project) == nil && h.undo(steps: 0, current: all.project) == nil, "R UNDO HISTORY: nothing to undo must change nothing")

        // A new edit after undoing clears redo (the usual rule) and starts the list again.
        h.push(all.project, label: "New")
        check(!h.canRedo && h.undoCount == 1 && h.undoLabel(at: 0) == "New", "R UNDO HISTORY: a new edit must clear redo")
        // Plain Undo is one step.
        check(h.undo(current: song(99))?.name == "S0" && h.undoCount == 0, "R UNDO HISTORY: plain Undo must take one step back")
    }
}
