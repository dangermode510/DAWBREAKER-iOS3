// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Punch recording (Label Punch), the pure rules
//
// Label Punch (2026-11-06): right-click the control bar's Cycle key › Label Punch. Two red punch
// locators appear in the ruler, separate from the yellow cycle. While Label Punch is on, the
// transport plays as always (the cycle keeps looping), but a take only writes between punch in
// and punch out, on every armed track, audio and MIDI. Everything here is pure numbers so the
// audio thread, the session and the Linux check (tools/punch/check.sh) share one set of rules.
//
//   Range        punch in < punch out, never before the song start, at least `minimumBeats`
//   Audio        per sub-block: the frames of [position, position + n) inside [in, out)
//   MIDI         a note-on is kept when it lands in [in, out); a held note ends at punch out
//   Take start   Cycle on: the cycle start (the wider loop is the run-up on every lap).
//                Cycle off: the punch ruler's Run-Up (1, 2, 4 or 8 bars before punch in, never
//                before the song start); Run-Up From Playhead: the playhead when it sits before
//                punch in, else one bar before punch in, so there is always a lead-in.
//   Phase        what the punch ruler shows while a take runs: run-up (before punch in), punch
//                (recording), released (past punch out, playback carries on)

enum PunchRange {
    /// Shortest punch range (a sixteenth note), so one pass always lasts longer than one
    /// screen tick even at 400 BPM.
    static let minimumBeats = 0.25
    /// Where the locators go the first time Label Punch is turned on in a project.
    static let defaultIn = 4.0
    static let defaultOut = 12.0

    /// A valid range from any two beats (order fixed, clamped at 0, minimum length kept).
    static func normalized(_ a: Double, _ b: Double) -> (punchIn: Double, punchOut: Double) {
        var lo = max(0, min(a, b)), hi = max(0, max(a, b))
        if !lo.isFinite { lo = 0 }
        if !hi.isFinite || hi - lo < minimumBeats { hi = lo + minimumBeats }
        return (lo, hi)
    }

    /// True when `beat` is inside the punch range (punch in counts, punch out does not).
    @inline(__always) static func contains(_ beat: Double, punchIn: Double, punchOut: Double) -> Bool {
        beat >= punchIn && beat < punchOut
    }

    /// Audio thread. The part of a sub-block (`frames` frames from `position`) that a punch take
    /// keeps, as song frames [lower, upper), or nil when none of it is inside the range.
    /// `recordFrom` is the take's first frame (nothing of the count-in is ever kept).
    @inline(__always)
    static func keptFrames(position: Int64, frames: Int, punchIn: Int64, punchOut: Int64, recordFrom: Int64) -> (lower: Int64, upper: Int64)? {
        let lower = max(position, punchIn, recordFrom, 0)
        let upper = min(position + Int64(max(0, frames)), punchOut)
        return upper > lower ? (lower, upper) : nil
    }

    /// Where the transport starts a take with Label Punch on (beats). `runUpBars` 0 = From
    /// Playhead.
    static func takeStart(cycleOn: Bool, cycleStart: Double, playhead: Double, punchIn: Double, beatsPerBar: Double,
                          runUpBars: Int = PunchRunUp.defaultBars) -> Double {
        if cycleOn { return max(0, cycleStart) }
        let bar = max(1, beatsPerBar)
        if runUpBars > 0 { return max(0, punchIn - Double(runUpBars) * bar) }
        if playhead < punchIn { return max(0, playhead) }
        return max(0, punchIn - bar)
    }

    /// The run-up the punch ruler shades before punch in (beats, `from` ..< punch in), or nil
    /// when there is none to show. Cycle on: from the cycle start (the wider loop); Cycle off:
    /// the Run-Up setting (From Playhead: from the playhead, when it sits before punch in).
    static func runUpZone(cycleOn: Bool, cycleStart: Double, playhead: Double, punchIn: Double, beatsPerBar: Double,
                          runUpBars: Int) -> (from: Double, to: Double)? {
        let from = takeStart(cycleOn: cycleOn, cycleStart: cycleStart, playhead: playhead, punchIn: punchIn,
                             beatsPerBar: beatsPerBar, runUpBars: runUpBars)
        return from < punchIn ? (from, punchIn) : nil
    }

    /// True when a cycling transport ever reaches the punch range (Cycle off: always).
    static func reachable(cycleOn: Bool, cycleStart: Double, cycleEnd: Double, punchIn: Double, punchOut: Double) -> Bool {
        guard cycleOn, cycleEnd > cycleStart else { return true }
        return punchIn < cycleEnd && punchOut > cycleStart
    }

    /// A recorded note clipped to the punch range: its end never runs past punch out.
    static func clippedEnd(start: Double, end: Double, punchOut: Double, minimumLength: Double) -> Double {
        let e = min(end, punchOut)
        return max(e, start + minimumLength)
    }
}

/// Where each audio punch pass sits in the record ring. The audio thread counts every frame it
/// writes to the ring; a pass remembers the count when it started, and the screen publishes the
/// count it had reached. The session drains a pass up to the next pass's start (or up to the
/// published count), so two passes never share a file, however the 30 Hz drain lines up.
enum PunchPasses {
    /// How many ring frames belong to the writer of pass `writerPass`, given what is published now.
    /// `drained` = frames already taken from the ring.
    static func framesToDrain(writerPass: UInt32, publishedPass: UInt32, passStartTotal: Int64,
                              pushedTotal: Int64, drained: Int64) -> (frames: Int64, passEnded: Bool) {
        if writerPass != publishedPass { return (max(0, passStartTotal - drained), true) }
        return (max(0, pushedTotal - drained), false)
    }
}

/// The punch ruler's Run-Up setting: how many bars the transport plays before punch in when a
/// Label Punch take starts with Cycle off. 0 = From Playhead.
enum PunchRunUp {
    static let choices = [1, 2, 4, 8, 0]
    static let defaultBars = 2
    static func valid(_ bars: Int) -> Int { choices.contains(bars) ? bars : defaultBars }
    static func label(_ bars: Int) -> String {
        bars == 0 ? "From Playhead" : (bars == 1 ? "1 Bar" : "\(bars) Bars")
    }
    static func shortLabel(_ bars: Int) -> String { bars == 0 ? "RUN-UP ▸ PLAYHEAD" : "RUN-UP \(bars) BAR\(bars == 1 ? "" : "S")" }
}

/// Where a Label Punch take is, for the punch ruler's lamp and band.
enum PunchPhase: Equatable {
    /// No take running (or Label Punch off).
    case idle
    /// Playing towards punch in: nothing is written yet.
    case runUp
    /// Between the locators: the armed tracks are recording.
    case punching
    /// Past punch out: recording stopped, playback carries on.
    case released

    static func of(recording: Bool, playing: Bool, position: Double, punchIn: Double, punchOut: Double) -> PunchPhase {
        guard recording && playing else { return .idle }
        if position < punchIn { return .runUp }
        if position < punchOut { return .punching }
        return .released
    }

    var label: String {
        switch self {
        case .idle: return "READY"
        case .runUp: return "RUN-UP"
        case .punching: return "● REC"
        case .released: return "PLAYING ON"
        }
    }
}

/// Where the punch ruler puts its two locator tabs. A tab sits inside the punch band next to its
/// line; when the band is too narrow for both, they move outside it (punch in's to the left of
/// its line, punch out's to the right), so the two never sit on each other.
enum PunchTabs {
    static func layout(inX: Double, outX: Double, inWidth: Double, outWidth: Double, gap: Double = 4)
        -> (inTab: Double, outTab: Double, outside: Bool) {
        let inside = outX - inX >= inWidth + outWidth + gap * 3
        if inside { return (inX + gap, outX - gap - outWidth, false) }
        return (inX - gap - inWidth, outX + gap, true)
    }
}
