// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - What changes on every step of a drag
//
// The session is an environment object nearly every view holds, so anything it publishes
// redraws all of them: mixer strips, track headers, plug-in faces, the control bar. A drag
// (a clip, a note, an automation point, the cycle, a drag-select box) changes the screen up to
// 120 times a second, and publishing each step from the session redrew the whole app that
// often, which is what made dragging stutter with many tracks.
//
// Every drag step now lands here instead. Only the views that draw what is being dragged watch
// this box (the Tracks area and its ruler, the piano roll, the audio editor, the step
// sequencer, the Inspector, the tool pie); everything else redraws once, when the drag ends
// and the edit is committed (`structureVersion`).
//
// Rule: a value that changes on every step of a gesture lives here (or in its own box), never
// as an `@Published` on Session. A live edit of the project calls `Session.liveEdit`, which
// bumps `live` here; the final step goes through `edit` / `commit` as before.

final class GestureBox: ObservableObject {
    /// Bumped on each live (uncommitted) change of the project during a drag.
    @Published var live = 0
    /// Marquee range in the Tracks area.
    @Published var tracksMarquee: MarqueeRange? = nil
    /// Pointer drag on empty lanes: the drag-select box (Model/RegionSelection.swift).
    @Published var rubberBand: RubberBand? = nil
    /// Dragging one region of a multi-selection: how far the others follow on screen.
    @Published var regionGroupDrag: RegionGroupDrag? = nil
    /// Lanes a clip is being dragged (moved or Shift-copied) out of: drawn over the other lanes
    /// and their automation lanes, so the clip stays in sight dragged up or down onto any track.
    @Published var liftedLanes: Set<UUID> = []
    /// Marquee range in the piano roll.
    @Published var rollMarquee: MarqueeRange? = nil
    /// The cycle band is being dragged: its locator lines run down through the lanes (Logic).
    @Published var cycleDragging = false
    /// The slice the pointer (or finger) is pointing at in the tool pie.
    @Published var toolPieHover: EditTool? = nil

    func touched() { live &+= 1 }
}
