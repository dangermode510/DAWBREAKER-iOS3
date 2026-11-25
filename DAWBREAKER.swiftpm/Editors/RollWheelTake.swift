// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import UIKit

// MARK: - The mouse wheel over the piano roll's grid: note length and Stamp length
//
// The roll's scroll handler (RollGestures, Editors/TwoFingerGestures.swift) asks `take` first
// about every scroll. A mouse wheel notch over the grid with notes selected lengthens (up) or
// shortens (down) them one snap step; with ⌘ held and the Stamp picked it sets the Stamp's
// length instead (Model/RollWheel.swift has the rules). Notches that follow each other within
// `idle` seconds are one wheel turn: one undo step. Anything else returns false and scrolls.

enum RollWheelTake {
    /// Notches this close together are one turn (one undo step).
    static let idle: TimeInterval = 0.4

    private static var lastY: CGFloat = 0
    /// The note edit under way (region, track) and the timer that ends it.
    private static var editing: (region: UUID, track: UUID)? = nil
    private static var closer: DispatchWorkItem? = nil

    /// A scroll over the roll (`overGrid`: the pointer is on the notes, not the keyboard).
    /// True when this rule took it (the caller doesn't scroll).
    static func take(_ g: UIPanGestureRecognizer, overGrid: Bool, regionID: UUID, trackID: UUID, session: Session) -> Bool {
        guard Trackpad.isWheel(g), let v = g.view else { return false }
        let y = g.translation(in: v).y
        if g.state == .began { lastY = 0 }
        // A press held down (a drag under way) keeps the wheel a plain scroll.
        guard overGrid, !PressDown.isDown else { return false }
        let mods = g.modifierFlags
        // The wheel's own keys: ⌘ up here ends a hold the app never saw the key-up of, so a
        // turn after ⌘ is let go sets the selected notes, never the Stamp (Session.syncCmd).
        ToolCursor.shared.syncModifiers(mods)
        let selected = session.rollRegion(regionID, trackID: trackID)?.notes.contains { session.selectedNoteIDs.contains($0.id) } ?? false
        let job = RollWheel.job(command: mods.contains(.command) || session.cmdHeld,
                                option: mods.contains(.alternate) || session.optionHeld,
                                shift: mods.contains(.shift) || session.shiftHeld,
                                stampPicked: session.stampLengthKeysOn, notesSelected: selected)
        guard job != .scroll else { return false }
        let steps = RollWheel.steps(dy: Double(y - lastY))
        lastY = y
        guard steps != 0 else { return true }
        switch job {
        case .stampLength:
            finish(session)
            session.stepStampLength(steps)
        case .noteLength:
            if let e = editing, e.region != regionID || e.track != trackID { finish(session) }
            editing = (regionID, trackID)
            session.stepSelectedNoteLengths(regionID: regionID, trackID: trackID, steps: steps, commit: false)
            closer?.cancel()
            let item = DispatchWorkItem { RollWheelTake.finish(session) }
            closer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + idle, execute: item)
        case .scroll: break
        }
        return true
    }

    /// The wheel turn is over (or a press began): what it changed is one undo step.
    static func finish(_ session: Session) {
        closer?.cancel(); closer = nil
        guard let e = editing else { return }
        editing = nil
        session.updateNotes(regionID: e.region, trackID: e.track, commit: true, label: "Note Length") { _ in }
    }
}
