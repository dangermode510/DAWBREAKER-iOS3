// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The song's end (the Song End marker in the bar ruler)
//
// A flag at the right of the bar ruler marks where the song ends. A new song ends at bar 129
// (128 whole bars). Drag the flag sideways to make the song shorter or longer: it lands on a bar
// line, never before bar 2, and dragged past the edge of the Tracks area the lanes scroll that
// way (Model/EdgeScroll.swift). Everything past it is out of bounds: shaded in the ruler and the
// lanes, never played, never exported.
//
//   Playback   stops at the end (Cycle on: the cycle wins and keeps looping). A take keeps
//              recording past it, and the end moves out to the bar after the take.
//   Play       pressed at or past the end, starts from bar 1.
//   Export     Export Mix, the Projects deck's tape and the immersive export render from bar 1 to
//              the end, plus a tail for the effects to ring out (regions past the end are silent).
//   Clips      placed, pasted, recorded or imported past the end move it out to the bar after them.
//
// Pure: no SwiftUI, no Session. Also run on Linux by tools/songend/check.sh.

enum SongEnd {
    /// A new song's length: 128 bars, so the marker sits on bar 129.
    static let defaultBars = 128
    /// The shortest song (the marker never goes before bar 2) and the longest.
    static let minimumBars = 1
    static let maximumBars = 9999
    /// How far (points) either side of the flag a press grabs it.
    static let grabSlop = 22.0
    /// The flag's width (points) in the ruler, drawn to the left of the end line.
    static let flagWidth = 14.0
    /// The effects' tail rendered after the end in an export (seconds).
    static let exportTailSeconds = 2.0

    /// The song's end in beats.
    static func beats(bars: Int, beatsPerBar: Int) -> Double { Double(clamped(bars)) * Double(max(1, min(16, beatsPerBar))) }

    /// Bars a beat falls in, held inside the allowed lengths.
    static func clamped(_ bars: Int) -> Int { min(maximumBars, max(minimumBars, bars)) }

    /// The marker dragged to `beat`: the nearest bar line (a whole number of bars).
    static func dragged(toBeat beat: Double, beatsPerBar: Int) -> Int {
        let bpb = Double(max(1, min(16, beatsPerBar)))
        guard beat.isFinite else { return minimumBars }
        return Int(min(Double(maximumBars), max(Double(minimumBars), (max(0, beat) / bpb).rounded())))
    }

    /// Clips reaching `contentEnd` (beats): the song's length so they are inside it. The end only
    /// ever moves out (a shorter song is the user's choice), to the bar the clips end in.
    static func grown(bars: Int, toCover contentEnd: Double, beatsPerBar: Int) -> Int {
        let bpb = Double(max(1, min(16, beatsPerBar)))
        guard contentEnd.isFinite else { return clamped(bars) }
        let needed = Int(min(Double(maximumBars), max(0, (max(0, contentEnd) / bpb - 1e-9).rounded(.up))))
        return clamped(max(bars, needed))
    }

    /// A press at `x` (points) grabs the marker drawn at `endX`: on the flag or within the slop.
    static func grabs(x: Double, endX: Double) -> Bool {
        x >= endX - flagWidth - grabSlop / 2 && x <= endX + grabSlop
    }

    /// Play pressed with the playhead at `position` (beats): where playback starts. At or past
    /// the end with Cycle off it starts again from bar 1; otherwise where it is.
    static func playStart(position: Double, end: Double, cycleOn: Bool) -> Double? {
        guard !cycleOn, end > 0, position >= end - 1e-9 else { return nil }
        return 0
    }

    /// How long a whole-song export runs (seconds): bar 1 to the end, plus the tail. Nil for a
    /// song with nothing in it.
    static func exportSeconds(end: Double, tempo: Double, hasRegions: Bool) -> Double? {
        guard hasRegions, end > 0, tempo > 0 else { return nil }
        return end * 60 / tempo + exportTailSeconds
    }

    // MARK: Audio thread (pure: the engine calls these, the self-test checks them)

    /// How much of a sub-block of `frames` to play before the end: the block is cut on the end,
    /// so nothing past it sounds (a device buffer almost never ends exactly there).
    @inline(__always) static func framesToEnd(_ frames: Int, position: Int64, playing: Bool, stops: Bool, end: Int64) -> Int {
        guard playing, stops, end > 0, position < end, position + Int64(frames) > end else { return frames }
        return Int(end - position)
    }

    /// Whether the transport stops here: playing, the end set and reached, not recording, the
    /// cycle not looping.
    @inline(__always) static func reached(position: Int64, playing: Bool, stops: Bool, end: Int64, recording: Bool, cycling: Bool) -> Bool {
        playing && stops && end > 0 && !recording && !cycling && position >= end
    }
}
