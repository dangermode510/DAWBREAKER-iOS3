// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Snap values
//
// The full snap list, shared by the arrangement and the piano roll.
// A "step" is a sixteenth note (¼ beat in 4/4), as in a step sequencer.
//   Main   piano roll only: follow the arrangement's snap
//   Line   the grid line the current zoom draws (adaptive, the Smart snap: pinch or
//          trackpad-spread and it walks Bar → 1/2 → 1/4 → 1/8 → 1/16 → … → 1/128 beat;
//          zoomed further out than one bar per line it stays on Bar)
//   Cell   half of that line (adaptive, finer)
//   None   free placement (1/960-beat ticks)
//   1/6 step … Bar, plus 2 and 4 bars for long arrangement moves.

/// The grid that follows the zoom: the finest division whose lines are still at
/// least `minimumSpacing` points apart, from 4 bars down to 1/128 of a BEAT (user's call:
/// four times finer than the 1/128 note).
enum ZoomGrid {
    /// Initial Tracks zoom: Line (Smart) resolves to 1/16 note; Cell (Fine) to 1/32.
    /// Both continue to follow the visible zoom after the user changes it.
    static let initialPointsPerBeat = 56.0
    static let finest = 1.0 / 128         // beats
    static let minimumSpacing = 14.0      // points between grid lines
    static func lineBeats(pointsPerBeat ppb: Double, beatsPerBar: Double) -> Double {
        let candidates = [4 * beatsPerBar, 2 * beatsPerBar, beatsPerBar, 2, 1, 0.5, 0.25, 0.125, 1.0 / 16, 1.0 / 32, 1.0 / 64, finest]
        var best = candidates[0]
        for c in candidates where c * ppb >= minimumSpacing { best = c }
        return best
    }
    /// The note value a line size equals (shown in the snap readout): "1/16", "1/128", "Bar"…
    static func label(_ beats: Double, beatsPerBar: Double) -> String {
        if beats >= beatsPerBar { let bars = Int((beats / beatsPerBar).rounded()); return bars == 1 ? "Bar" : "\(bars) Bars" }
        // Note values down to 1/128 note; finer than that, say it in beats ("1/128 beat").
        if beats < 1.0 / 32 - 1e-9 { return "1/\(Int((1 / beats).rounded())) beat" }
        return "1/\(Int((4 / beats).rounded()))"
    }
}

/// The grid lines each window draws follow its own Snap: pick 1/4 step and the lines close up
/// to a sixteenth of a beat, 1/3 beat and they fall on the triplets, Beat or Bar and the finer
/// lines go. Line (Smart) and Cell keep the zoom's grid. A snap finer than can be drawn at the
/// zoom (lines under `minimumSpacing` apart), or None, falls back to the zoom's own grid; a snap
/// coarser than a bar (2 or 4 bars) still draws every bar. Pure; checked by tools/snapzoom.
enum SnapGrid {
    static let minimumSpacing = 6.0       // points between drawn snap lines
    /// Beats between drawn grid lines. `snapBeats` is the window's snap in beats (Main already
    /// resolved), `lineBeats` the zoom's own grid line.
    static func drawStep(snapBeats: Double, lineBeats: Double, pointsPerBeat ppb: Double, beatsPerBar: Double) -> Double {
        let step = min(snapBeats, beatsPerBar)
        // Zoomed out past one bar per line, a bar-sized snap keeps the zoom's 2- or 4-bar lines.
        if step >= beatsPerBar && lineBeats > beatsPerBar { return lineBeats }
        return step > SnapValue.tick && step * ppb >= minimumSpacing ? step : lineBeats
    }
    /// The same for a snap setting at a zoom (the Tracks area's grid and ruler, the audio editor).
    static func drawStep(_ snap: SnapValue, pointsPerBeat ppb: Double, beatsPerBar: Double) -> Double {
        let line = ZoomGrid.lineBeats(pointsPerBeat: ppb, beatsPerBar: beatsPerBar)
        return drawStep(snapBeats: snap.beats(beatsPerBar: beatsPerBar, lineBeats: line), lineBeats: line,
                        pointsPerBeat: ppb, beatsPerBar: beatsPerBar)
    }
}

/// Pinch zoom around a point (Tracks area, piano roll, audio editor): the scroll that keeps the
/// beat under `anchor` (points from the view's left edge) where it is after the zoom.
enum ZoomAnchor {
    static func scroll(scroll: Double, anchor: Double, oldScale: Double, newScale: Double) -> Double {
        guard oldScale > 0, newScale > 0 else { return scroll }
        return max(0, scroll + anchor / oldScale - anchor / newScale)
    }
}

/// The zoom keys (the magnifiers in the Tracks toolbar and the piano roll): they zoom
/// around the playhead when it is on screen, else around the middle of the view, so what you are
/// looking at stays put. A pinch or ⌥-scroll zooms around the fingers / pointer instead
/// (`ZoomAnchor`), and nothing slides the view afterwards: every region and note stays locked to
/// its bar and beat at every zoom (2026-11-06, replacing PlayheadKeep, which slid the
/// view to keep the playhead in and so moved the clips out from under the fingers).
/// Pure; checked by the self-test (R ZOOM ANCHOR).
enum ZoomKeyAnchor {
    /// Points from the view's left edge to zoom around.
    static func x(scroll: Double, pointsPerBeat: Double, width: Double, playhead: Double) -> Double {
        let px = (playhead - scroll) * pointsPerBeat
        return px >= 0 && px <= width ? px : width / 2
    }

    /// The scroll after a zoom-key step from `old` to `new` points per beat.
    static func scroll(_ scroll: Double, old: Double, new: Double, width: Double, playhead: Double) -> Double {
        ZoomAnchor.scroll(scroll: scroll, anchor: x(scroll: scroll, pointsPerBeat: old, width: width, playhead: playhead),
                          oldScale: old, newScale: new)
    }
}

/// A hand scroll during playback holds Follow off for `hold` seconds after the last scroll step;
/// then the view catches the playhead again. Not observed (a scroll step must not redraw anything).
final class FollowPause {
    static let hold: TimeInterval = 1.2
    private(set) var until: TimeInterval = 0
    func scrolled(now: TimeInterval = ProcessInfo.processInfo.systemUptime) { until = now + Self.hold }
    func following(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool { now >= until }
}

/// Catch Playhead (the →| key in the Tracks toolbar, the piano roll and the audio editor), like
/// While playing the view keeps the playhead in sight; stopped, it brings the playhead into
/// view whenever the playhead is moved (Go to Start, rewind, a tap on the ruler), but a hand
/// scroll while stopped is never pulled back; turning the key on catches the playhead at once.
/// Each follower keeps one of these (not observed: a position tick must not redraw anything).
final class PlayheadCatch {
    private var lastFrames: Int64? = nil

    /// Pure rule, checked by the self-test (R CATCH).
    static func shouldFollow(on: Bool, playing: Bool, moved: Bool, paused: Bool) -> Bool {
        on && !paused && (playing || moved)
    }

    /// A position update arrived: where the view should scroll to (nil: leave it).
    func scroll(for t: TransportTelemetry, on: Bool, paused: Bool, scroll: Double, visible: Double) -> Double? {
        let moved = lastFrames.map { $0 != t.positionFrames } ?? false
        lastFrames = t.positionFrames
        guard Self.shouldFollow(on: on, playing: t.playing, moved: moved, paused: paused) else { return nil }
        return Session.followScroll(scroll: scroll, visible: visible, playhead: t.positionBeats)
    }
}

enum SnapValue: String, CaseIterable, Codable, Identifiable {
    case main, line, cell, none
    case sixthStep, quarterStep, thirdStep, halfStep, step
    case sixthBeat, quarterBeat, thirdBeat, halfBeat, beat
    case bar, twoBars, fourBars

    var id: String { rawValue }

    var label: String {
        switch self {
        case .main: return "Main"
        case .line: return "Line"
        case .cell: return "Cell"
        case .none: return "(none)"
        case .sixthStep: return "1/6 step"
        case .quarterStep: return "1/4 step"
        case .thirdStep: return "1/3 step"
        case .halfStep: return "1/2 step"
        case .step: return "Step"
        case .sixthBeat: return "1/6 beat"
        case .quarterBeat: return "1/4 beat"
        case .thirdBeat: return "1/3 beat"
        case .halfBeat: return "1/2 beat"
        case .beat: return "Beat"
        case .bar: return "Bar"
        case .twoBars: return "2 bars"
        case .fourBars: return "4 bars"
        }
    }

    /// The note value each fixed snap equals in 4/4, shown beside it in the menu.
    var noteValue: String? {
        switch self {
        case .sixthStep: return "1/96"
        case .quarterStep: return "1/64"
        case .thirdStep: return "1/48"
        case .halfStep: return "1/32"
        case .step: return "1/16"
        case .sixthBeat: return "1/24"
        case .quarterBeat: return "1/16"
        case .thirdBeat: return "1/12"
        case .halfBeat: return "1/8"
        case .beat: return "1/4"
        default: return nil
        }
    }

    /// Menu groups, FL order.
    static let adaptive: [SnapValue] = [.line, .cell, .none]
    static let steps: [SnapValue] = [.sixthStep, .quarterStep, .thirdStep, .halfStep, .step]
    static let beats: [SnapValue] = [.sixthBeat, .quarterBeat, .thirdBeat, .halfBeat, .beat]
    static let bars: [SnapValue] = [.bar, .twoBars, .fourBars]

    static let tick = 1.0 / 960

    /// Line and Cell follow the zoom; the rest are fixed sizes.
    var followsZoom: Bool { self == .line || self == .cell }
    /// Where every snap menu starts (Tracks area, piano roll, audio editor; new songs too):
    /// Smart, the grid line the zoom draws.
    static let smartDefault: SnapValue = .line

    /// What the Snap readout shows: the value the zoom has made an adaptive snap ("Bar", "1/4",
    /// "1/16", "1/128 beat"…), or a fixed snap's own name.
    func readout(beatsPerBar: Double, lineBeats: Double) -> String {
        followsZoom ? ZoomGrid.label(beats(beatsPerBar: beatsPerBar, lineBeats: lineBeats), beatsPerBar: beatsPerBar) : label
    }

    /// Grid size in beats. `lineBeats` is the grid line the view currently draws; `main`
    /// resolves to the arrangement's snap before calling this.
    func beats(beatsPerBar: Double, lineBeats: Double) -> Double {
        // The adaptive snaps never go coarser than one bar, even when the grid draws 2 or 4 bars.
        let line = min(lineBeats, beatsPerBar)
        switch self {
        case .main, .line: return line
        case .cell: return line / 2
        case .none: return SnapValue.tick
        case .sixthStep: return 0.25 / 6
        case .quarterStep: return 0.25 / 4
        case .thirdStep: return 0.25 / 3
        case .halfStep: return 0.125
        case .step: return 0.25
        case .sixthBeat: return 1.0 / 6
        case .quarterBeat: return 0.25
        case .thirdBeat: return 1.0 / 3
        case .halfBeat: return 0.5
        case .beat: return 1
        case .bar: return beatsPerBar
        case .twoBars: return beatsPerBar * 2
        case .fourBars: return beatsPerBar * 4
        }
    }
}
