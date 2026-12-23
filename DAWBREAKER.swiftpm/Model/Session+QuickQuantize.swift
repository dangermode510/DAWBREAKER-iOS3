// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Quick Quantize (Model/QuickQuantize.swift, Editors/QuickQuantizeWindow.swift)
//
// Quick Quantize… (the piano roll's menu) quantizes the selected notes (all when none is
// selected) to the roll's Snap at once and opens the Quick Quantize window on them. Every change
// previews from the notes as they were when it opened; Accept keeps them as one undo step; ✕ or
// ⌘W puts them back. It has no key: ⌘Q and Control-Q do nothing.

extension Session {
    /// Quick Quantize… in the piano roll. Open already: shows it when Shift-V hid it, else accepts and closes.
    func openQuickQuantize(regionID: UUID, trackID: UUID) {
        guard !quickQuantizeOpen else { if popUpsHidden { popUpsHidden = false } else { acceptQuickQuantize() }; return }
        guard let r = rollRegion(regionID, trackID: trackID), !r.notes.isEmpty else { flash("NO NOTES TO QUANTIZE"); return }
        if expressionOpen { acceptExpression() }        // one previewing window at a time
        popUpsHidden = false
        let targets = rollTargets(r)
        quickQuantizeBase = ExpressionBase(regionID: regionID, trackID: trackID, notes: r.notes, targets: targets,
                                           swingGrid: rollCommandStep, songOffset: r.startBeats - r.offsetBeats)
        let settings = QuickQuantize.settings(quickQuantizeSettings, grid: QuickQuantize.grid(forStep: rollCommandStep))
        quickQuantizeOpen = true
        raiseFloatingWindow(.quantize)
        setQuickQuantize(settings)
        let n = targets.count
        flash("QUANTIZED \(n) NOTE\(n == 1 ? "" : "S") TO \(settings.quantize.label.uppercased()) · ACCEPT KEEPS · ⌘W PUTS BACK")
    }

    /// A control moved: the notes become the kept ones quantized with `settings` (live, no undo yet).
    func setQuickQuantize(_ settings: RegionParameters) {
        quickQuantizeSettings = settings
        guard let b = quickQuantizeBase else { return }
        let out = QuickQuantize.apply(settings, to: b.notes, targets: b.targets, base: b.songOffset)
        // In place by ID: notes drawn or deleted while the window is open stay as they are.
        updateNotes(regionID: b.regionID, trackID: b.trackID, commit: false) { $0 = NoteExpression.inPlace(out, onto: $0) }
    }

    /// Accept: the quantized notes stay, as one undo step ("Quantize").
    func acceptQuickQuantize() {
        if let b = quickQuantizeBase, gestureBefore != nil {
            updateNotes(regionID: b.regionID, trackID: b.trackID, commit: true, label: "Quantize") { _ in }
        }
        quickQuantizeBase = nil
        quickQuantizeOpen = false
    }

    /// ✕ without Accept: the notes go back to how they were, nothing lands in Undo.
    func cancelQuickQuantize() {
        if let b = quickQuantizeBase, gestureBefore != nil {
            updateNotes(regionID: b.regionID, trackID: b.trackID, commit: false) { $0 = NoteExpression.inPlace(b.notes, onto: $0) }
            updateNotes(regionID: b.regionID, trackID: b.trackID, commit: true) { _ in }
        }
        quickQuantizeBase = nil
        quickQuantizeOpen = false
    }
}
