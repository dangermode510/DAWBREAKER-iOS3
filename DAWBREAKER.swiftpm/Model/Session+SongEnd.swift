// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the Song End marker (rules in Model/SongEnd.swift, the flag in UI/SongEndMarker.swift)

extension Session {
    /// A drag step on the Song End flag: the marker lands on the bar line nearest `beat`. Live:
    /// only the small drag box changes (the flag, the shade and its line redraw; the lanes don't).
    func dragSongEnd(toBeat beat: Double) {
        loopDrag.setSongEnd(SongEnd.dragged(toBeat: beat, beatsPerBar: project.timeSignature.beatsPerBar))
    }

    /// The drag is over: the marker stays where it was dropped, one undo step.
    func commitSongEnd() {
        guard let bars = loopDrag.songEnd else { return }
        if bars != project.lengthBars { edit("Song End") { $0.lengthBars = bars } }
        loopDrag.setSongEnd(nil)        // after the edit: the flag never shows the old place for a frame
        flash("SONG END · BAR \(bars + 1)")
    }

    /// The drag was taken back (a scroll, a second finger): the marker goes back to where it was.
    func cancelSongEnd() { loopDrag.setSongEnd(nil) }
}
