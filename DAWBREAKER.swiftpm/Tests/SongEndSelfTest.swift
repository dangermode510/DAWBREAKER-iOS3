// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Song End marker (Model/SongEnd.swift), R SONG END
//
// Pure: no Session, no views. Also run on Linux by tools/songend/check.sh.

enum SongEndSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // A new song ends on bar 129.
        check(SongEnd.defaultBars == 128 && SongEnd.beats(bars: SongEnd.defaultBars, beatsPerBar: 4) == 512,
              "R SONG END: a new song's marker sits on bar 129 (128 bars)")
        // The drag lands on the nearest bar line, never before bar 2, never past the longest song.
        check(SongEnd.dragged(toBeat: 129, beatsPerBar: 4) == 32 && SongEnd.dragged(toBeat: 131, beatsPerBar: 4) == 33
              && SongEnd.dragged(toBeat: 30, beatsPerBar: 3) == 10,
              "R SONG END: the dragged marker lands on the nearest bar line")
        check(SongEnd.dragged(toBeat: -40, beatsPerBar: 4) == 1 && SongEnd.dragged(toBeat: 0.5, beatsPerBar: 4) == 1
              && SongEnd.dragged(toBeat: 1e9, beatsPerBar: 4) == SongEnd.maximumBars,
              "R SONG END: the marker stays between bar 2 and the longest song")
        // Clips past the end move it out to the bar they end in; never in.
        check(SongEnd.grown(bars: 128, toCover: 600, beatsPerBar: 4) == 150 && SongEnd.grown(bars: 128, toCover: 512, beatsPerBar: 4) == 128
              && SongEnd.grown(bars: 16, toCover: 40, beatsPerBar: 4) == 16 && SongEnd.grown(bars: 16, toCover: 64.01, beatsPerBar: 4) == 17,
              "R SONG END: clips past the end move it out to their last bar, never in")
        // The flag is grabbed on it or just beside it, not far away.
        check(SongEnd.grabs(x: 500, endX: 500) && SongEnd.grabs(x: 500 - SongEnd.flagWidth, endX: 500) && SongEnd.grabs(x: 515, endX: 500)
              && !SongEnd.grabs(x: 400, endX: 500) && !SongEnd.grabs(x: 560, endX: 500),
              "R SONG END: a press on or beside the flag grabs it, one further away does not")
        // Play at or past the end (Cycle off) starts from bar 1; before it, or with Cycle on, where it is.
        check(SongEnd.playStart(position: 512, end: 512, cycleOn: false) == 0 && SongEnd.playStart(position: 600, end: 512, cycleOn: false) == 0
              && SongEnd.playStart(position: 100, end: 512, cycleOn: false) == nil && SongEnd.playStart(position: 600, end: 512, cycleOn: true) == nil,
              "R SONG END: Play at or past the end starts from bar 1 (not with Cycle on)")
        // Export: bar 1 to the end plus the tail; an empty song exports nothing.
        check(SongEnd.exportSeconds(end: 512, tempo: 120, hasRegions: true) == 256 + SongEnd.exportTailSeconds
              && SongEnd.exportSeconds(end: 512, tempo: 120, hasRegions: false) == nil,
              "R SONG END: an export runs from bar 1 to the end plus the effects' tail")
        // Audio thread: the block is cut on the end, then the transport stops there.
        check(SongEnd.framesToEnd(256, position: 1000, playing: true, stops: true, end: 1100) == 100
              && SongEnd.framesToEnd(256, position: 1000, playing: true, stops: true, end: 2000) == 256
              && SongEnd.framesToEnd(256, position: 1000, playing: true, stops: false, end: 1100) == 256
              && SongEnd.framesToEnd(256, position: 1000, playing: false, stops: true, end: 1100) == 256,
              "R SONG END: the block is cut exactly on the end (never past it)")
        check(SongEnd.reached(position: 1100, playing: true, stops: true, end: 1100, recording: false, cycling: false)
              && !SongEnd.reached(position: 1099, playing: true, stops: true, end: 1100, recording: false, cycling: false),
              "R SONG END: playback stops on the end")
        check(!SongEnd.reached(position: 1200, playing: true, stops: true, end: 1100, recording: true, cycling: false)
              && !SongEnd.reached(position: 1200, playing: true, stops: true, end: 1100, recording: false, cycling: true)
              && !SongEnd.reached(position: 1200, playing: true, stops: false, end: 1100, recording: false, cycling: false),
              "R SONG END: a take records on, the cycle keeps looping and a track render plays past the end")
    }
}
