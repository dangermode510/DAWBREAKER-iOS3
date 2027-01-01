// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Snap values
//
// The full snap list, shared by the Tracks area, the piano roll and the audio editor.
// A "step" is a sixteenth note (¼ beat in 4/4), as in a step sequencer.
//   Main    piano roll and audio editor: follow the Tracks area's snap (the main snap). A fixed
//           Main (a step, beat or bar value) also sets Input Quantize for recorded MIDI.
//   Smart   the nearest grid line the current zoom draws (adaptive: pinch or trackpad-spread and
//           it walks Bar → 1/2 → 1/4 → 1/8 → 1/16 → … → 1/128 beat; zoomed further out than one
//           bar per line it stays on Bar)
//   Fine    half the current Smart grid step, snapped to the nearest of those lines
//   Cell    the same zoom grid, but an event goes to the START of the cell it falls in (never
//           the next line to the right)
//   (none)  free placement (1/960-beat ticks)
//   Steps, step triplets, beats, beat triplets, then Bar and 2 / 4 bars for long moves.

/// The grid that follows the zoom: the finest division whose lines are still at
/// least `minimumSpacing` points apart, from 4 bars down to 1/128 of a BEAT (user's call:
/// four times finer than the 1/128 note).
enum ZoomGrid {
    /// Initial Tracks zoom: Smart and Cell resolve to a 1/16 note; Smart Fine to 1/32.
    /// All adaptive modes continue to follow the visible zoom after the user changes it.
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
/// lines go. Smart and Cell keep the zoom's grid; Smart Fine draws half steps when visible. A snap finer than can be drawn at the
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

/// A one-shot request from the sequencer's Make Clips / Roll / Update commands. Identity is
/// per opening (even Update of the same clip), not saved or part of project undo.
struct SequencerRollFit: Equatable {
    let trackID: UUID
    let clipID: UUID
    let token = UUID()

    func matches(trackID: UUID, clipID: UUID) -> Bool {
        self.trackID == trackID && self.clipID == clipID
    }

    struct Viewport: Equatable {
        let scrollBeats: Double
        let pointsPerBeat: Double
    }

    /// Fit the whole *actual clip*, including silent steps at either end. Use measured grid
    /// width, not a screen size or a fixed bar count. Leave the vertical slider unobscured.
    /// The ordinary zoom-out floor must not clip unusually long/dotted patterns.
    static func viewport(start: Double, length: Double, gridWidth: Double, rightInset: Double,
                         maxPointsPerBeat: Double) -> Viewport? {
        guard start.isFinite, start >= 0, length.isFinite, length > 0,
              gridWidth.isFinite, rightInset.isFinite, rightInset >= 0,
              gridWidth > rightInset, maxPointsPerBeat.isFinite, maxPointsPerBeat > 0 else { return nil }
        let scale = min(maxPointsPerBeat, (gridWidth - rightInset) / length)
        guard scale.isFinite, scale > 0 else { return nil }
        return Viewport(scrollBeats: start, pointsPerBeat: scale)
    }

    /// If fitting a long clip takes us below the normal zoom floor, a manual zoom can still
    /// step in smoothly instead of jumping to that floor. Once above it the normal rule resumes.
    static func manualZoom(_ old: Double, factor: Double, minimum: Double, maximum: Double) -> Double {
        min(maximum, max(min(minimum, old), old * factor))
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
    case main, line, smartFine, cell, none
    case quarterStep, halfStep, step, sixthStep, thirdStep
    case halfBeat, beat, sixthBeat, thirdBeat
    case bar, twoBars, fourBars

    var id: String { rawValue }

    var label: String {
        switch self {
        case .main: return "Main"
        case .line: return "Smart"
        case .smartFine: return "Fine"
        case .cell: return "Cell"
        case .none: return "(none)"
        case .quarterStep: return "1/4 step"
        case .halfStep: return "1/2 step"
        case .step: return "Step"
        case .sixthStep: return "1/6 step"
        case .thirdStep: return "1/3 step"
        case .halfBeat: return "1/2 beat"
        case .beat: return "Beat"
        case .sixthBeat: return "1/6 beat"
        case .thirdBeat: return "1/3 beat"
        case .bar: return "Bar"
        case .twoBars: return "2 bars"
        case .fourBars: return "4 bars"
        }
    }

    /// Full names in the shared menu; compact labels keep the toolbar readouts legible.
    /// Preserve the existing Codable raw values ("line", "cell") for saved projects.
    var menuLabel: String {
        switch self {
        case .line: return "Smart (Zoom)"
        case .smartFine: return "Smart Fine (Zoom)"
        default: return label
        }
    }

    /// The note value each fixed snap equals in 4/4, shown beside it in the menu.
    var noteValue: String? {
        switch self {
        case .quarterStep: return "1/64"
        case .halfStep: return "1/32"
        case .step: return "1/16"
        case .sixthStep: return "1/96"
        case .thirdStep: return "1/48"
        case .halfBeat: return "1/8"
        case .beat: return "1/4"
        case .sixthBeat: return "1/24"
        case .thirdBeat: return "1/12"
        default: return nil
        }
    }

    /// One section of a snap menu: its title and its values, fine to coarse. Every length
    /// appears once (a quarter beat IS a step, so only Step is listed).
    struct MenuGroup: Identifiable {
        let title: String
        let values: [SnapValue]
        var id: String { title }
    }
    static let adaptive: [SnapValue] = [.line, .smartFine, .cell, .none]
    static let menuGroups: [MenuGroup] = [
        MenuGroup(title: "Steps", values: [.quarterStep, .halfStep, .step]),
        MenuGroup(title: "Step Triplets", values: [.sixthStep, .thirdStep]),
        MenuGroup(title: "Beats", values: [.halfBeat, .beat]),
        MenuGroup(title: "Beat Triplets", values: [.sixthBeat, .thirdBeat]),
        MenuGroup(title: "Bars", values: [.bar, .twoBars, .fourBars]),
    ]

    static let tick = 1.0 / 960

    /// Smart, Smart Fine and Cell follow the zoom; the rest are fixed sizes.
    var followsZoom: Bool { self == .line || self == .smartFine || self == .cell }
    /// A fixed length (a step, beat or bar value): the only snaps Input Quantize follows.
    var isFixed: Bool { !followsZoom && self != .main && self != .none }
    /// Where every snap menu starts (Tracks area, piano roll, audio editor; new songs too):
    /// Smart (stored as Line), the grid line the zoom draws.
    static let smartDefault: SnapValue = .line

    /// The setting a window really uses: Main stands for the Tracks area's snap.
    func resolved(main: SnapValue) -> SnapValue { self == .main ? (main == .main ? .line : main) : self }

    /// Puts `beat` on a grid of `grid` beats: Cell takes the start of the cell the beat falls in,
    /// every other snap the nearest line. Never before 0.
    func place(_ beat: Double, grid: Double) -> Double {
        guard grid > 0 else { return max(0, beat) }
        let cells = beat / grid
        // A beat already on a line (to float error) stays on it, also for Cell.
        let n = self == .cell ? (cells + 1e-9).rounded(.down) : cells.rounded()
        return max(0, n * grid)
    }

    /// A move of `drag` beats for something grabbed at `grab` (song beats), in whole grid
    /// steps: Line and the fixed snaps round the drag to the nearest step; Cell moves by the
    /// cells the finger has crossed (the cell under the finger now minus the one it began in).
    func shift(drag: Double, grab: Double, grid: Double) -> Double {
        guard grid > 0 else { return drag }
        guard self == .cell else { return (drag / grid).rounded() * grid }
        let from = (grab / grid + 1e-9).rounded(.down), to = ((grab + drag) / grid + 1e-9).rounded(.down)
        return (to - from) * grid
    }

    /// What the Snap readout shows: the name and, for adaptive snaps, the current zoom value
    /// ("Smart 1/16", "Fine 1/32", "Cell Bar"); a fixed snap shows its own name.
    func readout(beatsPerBar: Double, lineBeats: Double) -> String {
        followsZoom ? label + " " + ZoomGrid.label(beats(beatsPerBar: beatsPerBar, lineBeats: lineBeats), beatsPerBar: beatsPerBar) : label
    }

    /// The chip for an editor whose own setting is `self` and resolves to `shown`: Main says
    /// "Main" and the value it follows ("Main 1/16", "Main Beat"); anything else is its readout.
    func chip(resolved shown: SnapValue, beatsPerBar: Double, lineBeats: Double) -> String {
        guard self == .main else { return shown.readout(beatsPerBar: beatsPerBar, lineBeats: lineBeats) }
        let value = shown.followsZoom ? ZoomGrid.label(shown.beats(beatsPerBar: beatsPerBar, lineBeats: lineBeats), beatsPerBar: beatsPerBar) : shown.label
        return "Main " + value
    }

    /// Input Quantize grid for recorded MIDI: the main snap's length when it is a fixed value,
    /// nil (played timing kept) for Smart, Smart Fine, Cell and (none).
    func inputQuantizeBeats(beatsPerBar: Double) -> Double? {
        isFixed ? beats(beatsPerBar: beatsPerBar, lineBeats: beatsPerBar) : nil
    }

    /// Grid size in beats. `lineBeats` is the grid line the view currently draws; `main`
    /// resolves to the Tracks area's snap before calling this. Smart and Cell share size;
    /// Smart Fine halves it, retaining nearest-line placement (not Cell's floor).
    func beats(beatsPerBar: Double, lineBeats: Double) -> Double {
        // The adaptive snaps never go coarser than one bar, even when the grid draws 2 or 4 bars.
        let line = min(lineBeats, beatsPerBar)
        switch self {
        case .main, .line, .cell: return line
        case .smartFine: return line / 2
        case .none: return SnapValue.tick
        case .quarterStep: return 0.25 / 4
        case .halfStep: return 0.125
        case .step: return 0.25
        case .sixthStep: return 0.25 / 6
        case .thirdStep: return 0.25 / 3
        case .halfBeat: return 0.5
        case .beat: return 1
        case .sixthBeat: return 1.0 / 6
        case .thirdBeat: return 1.0 / 3
        case .bar: return beatsPerBar
        case .twoBars: return beatsPerBar * 2
        case .fourBars: return beatsPerBar * 4
        }
    }
}

/// Input Quantize (Settings › App › Recording): a recorded MIDI note's start goes to the nearest
/// line of the main snap's grid, its length kept. Pure; checked by tools/snapzoom.
enum InputQuantize {
    static func start(_ beat: Double, grid: Double?) -> Double {
        guard let grid, grid > 0 else { return beat }
        return max(0, (beat / grid).rounded() * grid)
    }
}
