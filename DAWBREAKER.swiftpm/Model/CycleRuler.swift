// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The cycle (the yellow band in the bar ruler), the pure rules
//
// Works like the cycle area:
//
//   Move        drag the band: both locators move together, the length stays exactly the same,
//               the start lands on the arrangement's snap
//   Resize      drag either end: that locator follows the finger / pointer on the snap; the band
//               never gets shorter than one snap step (and never shorter than a sixteenth)
//   Draw        drag along an empty stretch of the cycle row: a new cycle from where the drag
//               began to where it is, in either direction
//   Tap         a tap (or click) anywhere in the cycle row turns Cycle on or off; a drag never
//               toggles it, and a drag always leaves Cycle on
//   Grab        the end nearest the press wins when both ends are in reach (a narrow band); the
//               grab point is kept, so an end never jumps to the finger
//   Laps        a take with Cycle on writes each lap as its own pass: the audio is cut on the
//               lap's exact frame (in the take's own time, latency included), and the session
//               packs every lap into one take folder, newest take playing
//
//   Tape        the band on screen follows the finger exactly, every frame, like pulling out a
//               measuring tape (no jumps from one grid line to the next); where it lands is the
//               snapped range (the locator lines through the lanes, the engine, the undo step),
//               and on release the band settles onto it
//   Punch       Label Punch's red band (UI/PunchRuler.swift) is the same band with the same
//               press (LocatorPress below): move, both ends, draw, snap, tape, scroll guard; only
//               its colour differs, and a tap there changes nothing (Label Punch stays on)
//
// Everything here is pure numbers so the ruler, the audio thread and the Linux check
// (tools/cycle/check.sh) share one set of rules.

/// A locator range in beats (the cycle or the punch band).
struct LocatorSpan: Equatable {
    var start: Double
    var end: Double
}

enum CycleRange {
    /// The shortest cycle, whatever the snap (a sixteenth note).
    static let minimumBeats = 0.25
    /// How far (points) from an end a press still grabs that end (50 % wider than the first
    /// 14 pt: the ends were hard to catch with a finger).
    static let grabSlop = 21.0
    /// The grip drawn at each end of the band (points wide).
    static let gripWidth = 15.0
    /// The locator lines through the lanes while dragging (points thick).
    static let lineWidth = 1.4
    /// How far (points) a press may move and still be a tap.
    static let tapSlop = 4.0

    /// The shortest cycle with this snap step (beats; 0 or less = snap off).
    static func minimumLength(snapBeats: Double) -> Double { max(minimumBeats, snapBeats.isFinite ? snapBeats : 0) }

    /// What a press in the cycle row grabs.
    enum Grab: Equatable {
        /// The start locator; `offset` = press beat − locator beat.
        case start(offset: Double)
        /// The end locator; `offset` = press beat − locator beat.
        case end(offset: Double)
        /// The whole band; `offset` = press beat − cycle start.
        case body(offset: Double)
        /// An empty stretch: a tap toggles Cycle, a drag draws a new cycle from `anchor`.
        case empty(anchor: Double)
    }

    /// What a press at `x` grabs. `x0` / `x1`: the band's ends on screen; `beatAt` maps x to a beat.
    static func grab(x: Double, x0: Double, x1: Double, beatAt: (Double) -> Double, start: Double, end: Double) -> Grab {
        let b = beatAt(x)
        let dl = abs(x - x0), dr = abs(x - x1)
        // The generous outside slop is unchanged. Inside a short band reserve its
        // middle third for moving the whole cycle; otherwise the edge slop swallowed
        // the entire body at low zoom. Each end still owns its outer third.
        let insideSlop = min(grabSlop, max(0, (x1 - x0) / 3))
        if x > x0 && x < x1 && min(dl, dr) >= insideSlop { return .body(offset: b - start) }
        if min(dl, dr) < grabSlop {
            // Outside, or near an end inside: the nearer locator wins.
            if dl < dr || (dl == dr && x <= (x0 + x1) / 2) { return .start(offset: b - start) }
            return .end(offset: b - end)
        }
        if x > x0 && x < x1 { return .body(offset: b - start) }
        return .empty(anchor: max(0, b))
    }

    /// The cycle after one drag step. `beat` = the beat under the finger now; `snap` puts a beat on
    /// the arrangement's snap; `minLength` from `minimumLength(snapBeats:)`.
    static func dragged(_ grab: Grab, beat: Double, start: Double, end: Double, minLength: Double,
                        snap: (Double) -> Double) -> (start: Double, end: Double) {
        let len = max(minLength, end - start)
        switch grab {
        case .start(let off):
            let s = max(0, min(snap(beat - off), end - minLength))
            return (s, max(end, s + minLength))
        case .end(let off):
            return (start, max(snap(beat - off), start + minLength))
        case .body(let off):
            let s = max(0, snap(beat - off))
            return (s, s + len)
        case .empty(let anchor):
            let a = max(0, snap(anchor)), b = max(0, snap(beat))
            let lo = min(a, b), hi = max(a, b)
            return (lo, max(hi, lo + minLength))
        }
    }

    /// The band on screen for one drag step: the same move as `dragged`, but following the finger
    /// exactly (no snap), so the band stretches and slides smoothly like a measuring tape. Same
    /// limits: never before the song start, never shorter than `minLength`.
    static func glided(_ grab: Grab, beat: Double, start: Double, end: Double, minLength: Double) -> (start: Double, end: Double) {
        dragged(grab, beat: beat, start: start, end: end, minLength: minLength, snap: { max(0, $0.isFinite ? $0 : 0) })
    }

    /// True when a press that moved `distance` points is a tap (no drag ever started).
    static func isTap(distance: Double) -> Bool { distance < tapSlop }

    /// The locator lines through the lanes: shown while the cycle is dragged, not
    /// otherwise, so they never sit over the clips.
    static func linesShown(dragging: Bool, cycleOn: Bool) -> Bool { dragging && cycleOn }
}

/// One press on a locator row: the cycle row of the bar ruler and the punch ruler run the very
/// same press, so the two bands drag, snap, glide and refuse scrolls identically.
struct LocatorPress: Equatable {
    /// What the press grabbed (start / end / band / empty stretch).
    let grab: CycleRange.Grab
    /// The range when the press began: every step is measured from it, so moving the band keeps
    /// its length exactly and an end never drifts.
    let before: LocatorSpan
    /// The hand-scroll count when the press began (the view scrolled under it = a scroll).
    let handMovesAtStart: Int
    /// What pressed (finger, or a click / Pencil); nil = nothing seen pressed yet.
    var kind: RulerPress.Kind?
    /// A trackpad / mouse-wheel or two-finger scroll ran during the press.
    var scrollSeen: Bool
    /// The press moved past the tap slop (it is a drag).
    var moved = false
    /// The press turned out to be a scroll: taken back once, nothing more after that.
    var scroll = false

    init(x: Double, x0: Double, x1: Double, beatAt: (Double) -> Double, span: LocatorSpan,
         handMoves: Int, kind: RulerPress.Kind?, scrollSeen: Bool) {
        grab = CycleRange.grab(x: x, x0: x0, x1: x1, beatAt: beatAt, start: span.start, end: span.end)
        before = span
        handMovesAtStart = handMoves
        self.kind = kind
        self.scrollSeen = scrollSeen
    }

    /// True while an end (not the band or an empty stretch) is held: the resize pointer shows.
    var holdsEnd: Bool {
        switch grab { case .start, .end: return true; default: return false }
    }

    /// Takes in one drag step. True when this step found the press to be a scroll (the caller
    /// puts the range back, once). `watchBeforeMove`: check for a scroll before the press has
    /// moved (the bar-number row scrubs from the first touch).
    mutating func track(distance: Double, pressed: RulerPress.Kind?, multiTouched: Bool, scrollActive: Bool,
                        handMoves: Int, watchBeforeMove: Bool = false) -> Bool {
        // A click seen at any step makes the whole press a click (it never turns back).
        if let k = pressed, kind != .pointer { kind = k }
        if scrollActive { scrollSeen = true }
        if !moved && !CycleRange.isTap(distance: distance) { moved = true }
        guard !scroll, moved || watchBeforeMove else { return false }
        if RulerPress.isScroll(pressed: kind, multiTouched: multiTouched, scrollSeen: scrollSeen,
                               viewMoved: handMoves != handMovesAtStart) {
            scroll = true
            return true
        }
        return false
    }

    /// The range for the finger at `beat`: `snapped` lands on the arrangement's snap (the engine,
    /// the locator lines, the release), `shown` follows the finger exactly (the band on screen).
    func spans(beat: Double, minLength: Double, snap: (Double) -> Double) -> (shown: LocatorSpan, snapped: LocatorSpan) {
        let s = CycleRange.dragged(grab, beat: beat, start: before.start, end: before.end, minLength: minLength, snap: snap)
        let g = CycleRange.glided(grab, beat: beat, start: before.start, end: before.end, minLength: minLength)
        return (LocatorSpan(start: g.start, end: g.end), LocatorSpan(start: s.start, end: s.end))
    }
}

/// Audio thread. Cycle takes cut into laps: one pass per lap, so each lap becomes its own take.
enum CycleLaps {
    /// How many of `count` input frames still belong to the lap that `next` (the take's time of
    /// the next frame to write) is in. Fewer than `count`: the lap ends inside this buffer, the
    /// rest starts the next lap at the cycle start. 0: the lap is already over.
    @inline(__always)
    static func framesInLap(next: Int64, count: Int, cycleStart: Int64, cycleEnd: Int64) -> Int {
        guard cycleEnd > cycleStart, count > 0 else { return max(0, count) }
        return Int(max(0, min(Int64(count), cycleEnd - next)))
    }

    /// The take's frames for `count` input frames written from `next`, cut into laps: each piece
    /// is (take frame it starts at, frames, starts a new lap). Pure form of what the engine does
    /// per device buffer (the self-test checks it).
    static func pieces(next: Int64, count: Int, cycleStart: Int64, cycleEnd: Int64) -> [(at: Int64, frames: Int, newLap: Bool)] {
        var out: [(at: Int64, frames: Int, newLap: Bool)] = []
        var at = next, left = count, newLap = false, guardSteps = 0
        while left > 0 && guardSteps < 64 {
            guardSteps += 1
            let n = framesInLap(next: at, count: left, cycleStart: cycleStart, cycleEnd: cycleEnd)
            if n > 0 { out.append((at, n, newLap)); at += Int64(n); left -= n; newLap = false }
            if left > 0 { at = cycleStart; newLap = true }
        }
        return out
    }
}

/// Is a press on the rulers (cycle row, bar numbers, punch ruler) a scroll? A scroll is taken
/// back: the cycle, the punch locators and the playhead stay put.
///
///   Click        a trackpad or mouse click held down and dragged (or Apple Pencil) is ALWAYS an
///                edit: nothing that scrolls or zooms the view at the same time (a glide still
///                running, a resting finger read as a pinch) can take it back
///   Finger       an edit, unless a second finger joined, a scroll ran, or the view was scrolled
///                or zoomed by hand while it ran
///   Nothing      nothing seen pressed: a scroll only while a trackpad / mouse-wheel scroll is
///                running (iPadOS hands those to the ruler's drag too); otherwise an edit, so a
///                click the press tracker did not see still drags
enum RulerPress {
    enum Kind: Equatable { case finger, pointer }

    static func isScroll(pressed: Kind?, multiTouched: Bool, scrollSeen: Bool, viewMoved: Bool) -> Bool {
        switch pressed {
        case .pointer?: return false
        case .finger?: return multiTouched || scrollSeen || viewMoved
        case nil: return scrollSeen || multiTouched
        }
    }
}
