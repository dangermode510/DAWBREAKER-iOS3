// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: a track stack opening and closing (Model/StackFold.swift)

extension Session {
    /// The fold key on a stack main's header, the mixer's folder key and Expand / Collapse Stack:
    /// open or close the stack. The model changes at once; the subtracks drop down from behind
    /// the main (or slide back up behind it) while their rows stay drawn for the move. A press
    /// during the move turns it round from where it is.
    func foldStack(_ mainID: UUID) {
        guard let main = project.track(mainID), main.isStackMain else { return }
        let box = stackFold
        box.moving.insert(mainID)
        let serial = (box.serial[mainID] ?? 0) + 1
        box.serial[mainID] = serial
        StackFoldBox.pressedAt = ProcessInfo.processInfo.systemUptime
        toggleStackCollapsed(mainID)
        ScrollMotion.animated(seconds: MotionSpec.stackFoldSettle, kind: MotionSpec.Kind.folder.rawValue)
        // Once the last press's move has settled, closed rows stop being drawn.
        DispatchQueue.main.asyncAfter(deadline: .now() + MotionSpec.stackFoldSettle) { [weak self] in
            guard let self, self.stackFold.serial[mainID] == serial else { return }
            self.stackFold.moving.remove(mainID)
            self.stackFold.serial[mainID] = nil
            self.objectWillChange.send()
        }
    }

    /// The Tracks area's rows as drawn now: `drawnArrangeTracks`, plus the rows of a stack that
    /// is still opening or closing, each moving row's place in its stack's block. Hit testing,
    /// scrolling and selection keep using `drawnArrangeTracks`.
    func foldArrangeRows(_ fit: TracksAreaFit) -> (rows: [Track], places: [UUID: StackFoldPlace]) {
        let drawn = drawnArrangeTracks(fit)
        let moving = stackFold.moving
        guard !moving.isEmpty else { return (drawn, [:]) }
        let fitted = Dictionary(drawn.map { ($0.id, $0.laneHeight) }, uniquingKeysWith: { a, _ in a })
        let lineage = project.foldLineage(moving: moving)
        let rows = project.foldRows(moving: moving, lineage: lineage).map { t in
            var t = t
            if let h = fitted[t.id] { t.laneHeight = h }
            return t
        }
        let auto = automationView ? automationLaneHeight + 2 : 0
        let places = project.foldPlaces(rows: rows, moving: moving, lineage: lineage) { $0.laneHeight + 2 + auto }
        return (rows, places)
    }
}
