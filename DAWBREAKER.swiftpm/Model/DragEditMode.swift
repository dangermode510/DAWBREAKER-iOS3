// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Drag edit modes (Tracks area Snap menu › Drag)
//
// GRID (the default): a dragged clip, a trimmed edge and a dragged copy land on the snap.
// SLIP: they land exactly where the finger lets go, whatever the snap (the grid still shows).
// SPOT: a dragged clip doesn't land where it is dropped: it goes back, and Spot Position… opens
// with the dropped place (on the snap) filled in, to type the exact beat or sample frame; Apply
// moves it (and every selected clip with it, the same distance) as one undo step. Trims and
// copies in Spot work as in Grid. Saved with the song's view.

enum DragEditMode: String, Codable, CaseIterable, Identifiable {
    case grid = "Grid", slip = "Slip", spot = "Spot"
    var id: String { rawValue }

    /// Where a dragged position lands: `snap` applied unless Slip.
    func land(_ beat: Double, snap: (Double) -> Double) -> Double {
        self == .slip ? max(0, beat) : snap(beat)
    }
}

extension Session {
    /// A dragged clip position or edge, as the drag edit mode lands it.
    func dragBeat(_ beat: Double) -> Double { dragEditMode.land(beat, snap: snapBeat) }

    /// Spot: a move drag ended at `beat`: the clips go back where they were and Spot Position…
    /// opens with the dropped place filled in.
    func spotAfterDrag(anchor: UUID, trackID: UUID, group: [UUID], droppedAt beat: Double) {
        cancelLiveEdit()
        regionGroupDrag = nil
        clipPlacementRequest = ClipPlacement.Request(field: .spot, track: trackID, region: anchor,
                                                     group: group.filter { $0 != anchor }, suggested: snapBeat(beat))
    }
}
