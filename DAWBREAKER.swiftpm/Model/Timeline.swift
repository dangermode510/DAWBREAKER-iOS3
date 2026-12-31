// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Draw-only overscan around the editing viewport. The same song points retain
/// their true screen positions; before bar one the extended area is actually blank.
enum ArrangementBackdropGeometry {
    static func leading(side: CGFloat, header: CGFloat) -> CGFloat {
        side > 0 ? max(0, side) + max(0, header) : 0
    }
    static func drawingMap(_ visible: BeatMap, leading: CGFloat) -> BeatMap {
        BeatMap(startBeat: visible.startBeat - Double(max(0, leading)) / max(visible.pointsPerBeat, 1e-9),
                pointsPerBeat: visible.pointsPerBeat)
    }
    static func pageX(_ laneX: CGFloat, drawingStart: Double, pageStart: Double, pointsPerBeat: Double) -> CGFloat {
        laneX + CGFloat((drawingStart - pageStart) * pointsPerBeat)
    }
}

// MARK: - The Tracks area's one beat ↔ x mapping
//
// The ruler, the grid, every region, the playhead, the cycle and punch bands and every drag
// read the same `BeatMap`, so at every zoom they all put a beat at the same x. Lines are made
// from whole multiples of their step (never by adding the step up), so a bar line can never
// creep off its bar however far along the song or however fine the zoom. Pure: the self-test
// (R TIMELINE) and tools/timeline/check.sh drive it on made-up numbers.

struct BeatMap: Equatable {
    /// The beat at the lanes' left edge. Never below 0: bar 1 is always at or left of the
    /// lanes' left edge (no empty space before it).
    var startBeat: Double
    /// Horizontal zoom.
    var pointsPerBeat: Double

    /// Points from the lanes' left edge to `beat`.
    func x(_ beat: Double) -> CGFloat { CGFloat((beat - startBeat) * pointsPerBeat) }
    /// The beat at `x` points from the lanes' left edge.
    func beat(at x: CGFloat) -> Double { startBeat + Double(x) / max(pointsPerBeat, 1e-9) }
    /// How wide `beats` beats are.
    func width(_ beats: Double) -> CGFloat { CGFloat(beats * pointsPerBeat) }
    /// How many beats fit in `width` points.
    func visibleBeats(width: CGFloat) -> Double { Double(width) / max(pointsPerBeat, 1e-9) }

    /// Keep the viewport inside the song at this map's scale.
    func boundedStart(songEnd: Double, width: Double) -> Double {
        min(max(0, startBeat), max(0, songEnd - visibleBeats(width: CGFloat(width))))
    }

    /// The beats of every line `step` beats apart that falls on screen (`width` points wide),
    /// from the song start on: k × step for whole k, so each line sits exactly on its beat.
    func lines(step: Double, width: CGFloat) -> [Double] {
        guard step > 0, pointsPerBeat > 0 else { return [] }
        let lo = max(0, startBeat), hi = startBeat + visibleBeats(width: width)
        guard hi >= lo else { return [] }
        let first = Int((lo / step - 1e-9).rounded(.up)), last = Int((hi / step + 1e-9).rounded(.down))
        guard last >= first, last - first < 20_000 else { return [] }
        return (first...last).map { Double($0) * step }
    }

    /// True when `beat` is a whole multiple of `unit` (a bar line, a beat line).
    static func lands(_ beat: Double, on unit: Double) -> Bool {
        guard unit > 0 else { return false }
        let q = beat / unit
        return abs(q - q.rounded()) < 1e-6
    }

    /// The scroll after a hand scroll of `beats` (positive: the content moves right, the view
    /// goes back in time). Never further back than the song start.
    static func scrollAfterPan(start: Double, by beats: Double) -> Double {
        max(0, start - beats)
    }
}

/// Zoom that keeps the beat under the fingers (or pointer, or zoom-key anchor) under them for the
/// whole pinch. The beat is taken when the pinch begins; every step after puts it back under the
/// fingers' current midpoint at the new zoom, so the clips move with the fingers and never slide
/// against them or against the grid and ruler. The view never shows space before bar 1: near
/// the song start, zooming out keeps bar 1 on the left edge (the grid is never pulled right).
struct ZoomLock {
    static let minPointsPerBeat = 2.0
    static let maxPointsPerBeat = 2000.0
    /// The beat held under the fingers while a pinch runs (nil between pinches).
    private(set) var anchorBeat: Double? = nil

    var active: Bool { anchorBeat != nil }

    /// The pinch is over: the next step takes a new anchor.
    mutating func end() { anchorBeat = nil }

    /// One zoom step by `scale` around `x` points from the lanes' left edge (`width` wide).
    mutating func step(_ map: BeatMap, scale: Double, at x: Double, width: Double,
                       minPPB: Double = ZoomLock.minPointsPerBeat, maxPPB: Double = ZoomLock.maxPointsPerBeat) -> BeatMap {
        let anchor = anchorBeat ?? map.beat(at: CGFloat(x))
        anchorBeat = anchor
        let ppb = min(max(map.pointsPerBeat * scale, minPPB), maxPPB)
        return BeatMap(startBeat: ZoomLock.start(keeping: anchor, at: x, pointsPerBeat: ppb, width: width), pointsPerBeat: ppb)
    }

    /// A single zoom step (a zoom key, one ⌥-scroll notch): the beat under `x` stays put.
    static func once(_ map: BeatMap, scale: Double, at x: Double, width: Double,
                     minPPB: Double = ZoomLock.minPointsPerBeat, maxPPB: Double = ZoomLock.maxPointsPerBeat) -> BeatMap {
        var lock = ZoomLock()
        return lock.step(map, scale: scale, at: x, width: width, minPPB: minPPB, maxPPB: maxPPB)
    }

    /// The left-edge beat that puts `beat` at `x` at this zoom.
    static func start(keeping beat: Double, at x: Double, pointsPerBeat ppb: Double, width: Double) -> Double {
        max(0, beat - x / ppb)
    }
}

/// Dragging the playhead (its head, its line, or the ruler's bar-number row): it is drawn exactly
/// where the finger / pointer is on every frame, never waiting for the engine, and after the
/// release it stays there until the engine's position has caught up (the display clock idles
/// at 10 Hz while stopped, which made the playhead jump back and then forwards).
enum ScrubRule {
    /// How long a released playhead waits for the engine before showing the engine's position.
    static let holdSeconds: TimeInterval = 0.6
    /// How close (beats) the engine has to be to count as caught up.
    static let tolerance = 1.0 / 240

    /// The beat the playhead is drawn at.
    static func shown(dragging: Double?, released: Double?, releasedAt: TimeInterval, now: TimeInterval, engine: Double) -> Double {
        if let d = dragging { return d }
        if let r = released, now - releasedAt < holdSeconds, abs(engine - r) > tolerance { return r }
        return engine
    }

    /// The beat a drag puts the playhead at: the finger's x, less where on the playhead it was
    /// grabbed (so grabbing the side of the head doesn't make it jump), never before the start.
    static func beat(fingerX: CGFloat, grabOffset: CGFloat, map: BeatMap) -> Double {
        max(0, map.beat(at: fingerX - grabOffset))
    }
}

/// A clip edit (move, copy, trim, stretch, loop, fade, cut, box) only stands while the view
/// stays where it was when the drag began. iPadOS hands a trackpad or mouse two-finger scroll
/// to the clips' drags as well as to the scroll: if the view was scrolled or zoomed by hand
/// during the drag, the drag was that scroll and nothing it did is kept. (Follow Playhead
/// paging doesn't count: only hand scrolls and zooms are counted.)
enum ScrollEditRule {
    static func editStands(handMovesAtStart: Int, now: Int) -> Bool { handMovesAtStart == now }
}

/// How a press may start a clip drag (move, copy, trim, stretch, loop, fade, cut, box) in the
/// Tracks area: with a trackpad or mouse only a click held down and dragged; with Apple Pencil a
/// press and drag; with a finger only a touch held still for a moment first (touch, hold, then
/// drag). A finger that slides off at once is a swipe, never a clip drag. A finger held still opens
/// no menu (a two-finger tap or right-click does, Model/ContextMenuTouch.swift).
enum EditDragRule {
    enum Kind { case finger, pencil, pointer }
    /// How long a finger must stay down (and still) before it can drag a clip.
    static let fingerHoldSeconds: Double = 0.25
    /// How far (points) a finger may wander while holding.
    static let fingerHoldSlop: Double = 10

    /// After a hand scroll step (two fingers, trackpad, mouse wheel, or the glide after a flick)
    /// no clip drag may start for this long.
    static let scrollQuietSeconds: Double = 0.35

    /// `kind`: what is pressed (nil: nothing, e.g. a trackpad two-finger scroll). `heldFor`:
    /// seconds since it went down. `swiped`: the finger moved past the slop before the hold.
    /// `multiTouched`: a second finger has been down at any time since the first went down (a
    /// two-finger scroll stays a scroll when one finger lifts first). `sinceHandScroll`: seconds
    /// since the view was last scrolled or zoomed by hand.
    static func mayStart(kind: Kind?, heldFor: Double, swiped: Bool,
                         multiTouched: Bool = false, sinceHandScroll: Double = .infinity) -> Bool {
        if multiTouched || sinceHandScroll < scrollQuietSeconds { return false }
        switch kind {
        case nil: return false
        case .pointer?, .pencil?: return true
        case .finger?: return !swiped && heldFor >= fingerHoldSeconds
        }
    }

    /// A clip drag already running is taken back (never kept) when a second finger joins or has
    /// joined during this touch.
    static func takeBack(multiTouched: Bool, touches: Int) -> Bool { multiTouched || touches >= 2 }

    /// While the finger is holding: has it moved far enough (before the hold ended) to be a swipe?
    static func isSwipe(heldFor: Double, moved: Double) -> Bool {
        heldFor < fingerHoldSeconds && moved > fingerHoldSlop
    }
}


/// The Tracks area's scroll in pages. The lanes are drawn from the page's start (`anchorBeat`,
/// `anchorY`), not from the exact scroll, and the whole stack is shifted by what is left over
/// (`shiftX`, `shiftY`, always 0 ≤ shift < `quantum`). A scroll step then only moves the drawn
/// lanes and headers as one piece; they are rebuilt when the scroll crosses into another page
/// (every `quantum` points) or the zoom changes. The lanes are drawn `quantum` wider than the
/// screen so the shift never shows an undrawn edge.
struct ArrangePage: Equatable {
    /// Page size, points.
    static let quantum = 512.0
    let anchorBeat: Double
    let anchorY: Double
    let pointsPerBeat: Double

    init(beats: Double, y: Double, pointsPerBeat: Double) {
        let ppb = max(pointsPerBeat, 1e-9)
        let x = max(0, beats) * ppb
        anchorBeat = (x / Self.quantum).rounded(.down) * Self.quantum / ppb
        anchorY = (max(0, y) / Self.quantum).rounded(.down) * Self.quantum
        self.pointsPerBeat = pointsPerBeat
    }

    /// The beat map the drawn lanes use (x from the page's start).
    var map: BeatMap { BeatMap(startBeat: anchorBeat, pointsPerBeat: pointsPerBeat) }
    /// How far the drawn lanes are moved left for the exact scroll `beats`.
    func shiftX(beats: Double) -> Double { max(0, (max(0, beats) - anchorBeat) * pointsPerBeat) }
    /// How far the drawn lanes and headers are moved up for the exact scroll `y`.
    func shiftY(y: Double) -> Double { max(0, max(0, y) - anchorY) }
    /// How wide each lane is drawn for a screen `width` wide.
    static func laneWidth(screen width: Double) -> Double { width + quantum }
}

/// The part of a clip that is drawn in the Tracks area: what is on screen plus a margin each
/// side, never the whole clip. Zoomed in close a clip can be many screens wide; drawn whole (a
/// rounded clip, an outline, a drawing) it went past the GPU's size limit and was drawn out of
/// place (clips seemed to slide with a zoom or scroll, then jump back).
enum ClipSlice {
    static let margin = 64.0
    /// `left`: the clip's left edge, points from the lane's left edge; `width`: the clip's width;
    /// `laneWidth`: the lane's. Returns the drawn part in points from the clip's left edge (empty,
    /// lo >= hi, when the clip is off screen).
    static func visible(left: Double, width: Double, laneWidth: Double) -> (lo: Double, hi: Double) {
        (max(0, -left - margin), min(width, laneWidth - left + margin))
    }
}

/// Track heights in the Tracks area: ONE height for every track (audio, software instrument,
/// stacks, sequencer lanes, master), kept on the project (`Project.laneHeight`). A vertical zoom
/// changes that one height, so every header and lane grows and shrinks together.
enum LaneHeights {
    static let minHeight = 32.0
    static let maxHeight = 200.0
    static let standard = 104.0

    /// The shared height after a vertical zoom by `factor`, kept within the limits.
    static func zoomed(_ height: Double, by factor: Double) -> Double {
        guard factor > 0, factor.isFinite else { return height }
        return min(max(height * factor, minHeight), maxHeight)
    }

    /// The shared height for a song saved when each track kept its own: the height most of its
    /// tracks had (the first such on a tie), else the standard height.
    static func shared(_ heights: [Double]) -> Double {
        var count: [Double: Int] = [:]
        for h in heights { count[h, default: 0] += 1 }
        let top = count.values.max() ?? 0
        guard let h = heights.first(where: { count[$0] == top }), h > 0 else { return standard }
        return min(max(h, minHeight), maxHeight)
    }
}

/// A track header in a row shorter than its controls need scales them down evenly to fit.
enum HeaderFit {
    /// 1 when the row is at least `design` tall, else the fraction that fits (never below 0.3).
    static func scale(rowHeight: Double, design: Double) -> Double {
        guard design > 0, rowHeight > 0 else { return 1 }
        return max(0.3, min(1, rowHeight / design))
    }
}

// MARK: - Meter pace (smooth scrolling while music plays)
//
// The display clock runs at the screen's rate (120 Hz on ProMotion), but a meter redrawn that
// often costs the main thread a SwiftUI update for every meter on screen, every frame: with the
// mixer open that was enough to make scrolls drop every other frame. Meters keep their ballistics
// every tick but are SHOWN at most 60 times a second, 30 while a scroll view other than the
// mixer moves (MeterPace.slows), and each meter takes its turn on a different frame (its
// phase), so the redraws are spread evenly instead of landing together. Pure, checked by the self-test (R METER PACE).
enum MeterPace {
    /// Redraws a second at most: resting and while a scroll moves.
    static let restingHz = 60
    static let scrollingHz = 30
    /// How long after the last scroll step the scroll still counts as moving.
    static let scrollQuietSeconds = 0.2

    /// Clock ticks between one meter's redraws (1 = every tick).
    static func every(clockHz: Int, scrolling: Bool) -> Int {
        max(1, clockHz / (scrolling ? scrollingHz : restingHz))
    }

    /// Whether the meter with `phase` may redraw on clock tick `frame`.
    static func due(frame: Int, phase: Int, every: Int) -> Bool {
        every <= 1 || (frame &+ phase) % every == 0
    }

    static func scrolling(now: Double, lastMove: Double) -> Bool {
        now - lastMove < scrollQuietSeconds && now >= lastMove
    }

    /// Smooth mixer scrolling keeps the full meter pace; a real stall signals temporary
    /// presentation pressure. Other moving areas keep their existing slower cadence.
    static func slows(_ moving: FrameArea?, mixerUnderPressure: Bool = false) -> Bool {
        moving != nil && (moving != .mixer || mixerUnderPressure)
    }
}

/// A stalled mixer gesture temporarily lowers ONLY presentation cadence. Peak/ballistics
/// and audio scheduling are still updated every tick. Keep FrameTally's original live
/// stall assertion intact; this policy is a recovery response, not a hidden counter.
struct MixerScrollPressure {
    static let recoverySeconds = 0.35
    private(set) var expiresAt: Double = -1

    mutating func observe(moving: FrameArea?, now: Double, gap: Double, frameSeconds: Double) {
        guard moving == .mixer, now.isFinite, gap.isFinite, frameSeconds.isFinite, frameSeconds > 0 else { return }
        if gap > max(FrameTally.stallMs / 1000, frameSeconds * 1.5) {
            expiresAt = now + Self.recoverySeconds
        }
    }

    func active(moving: FrameArea?, now: Double) -> Bool {
        moving == .mixer && now.isFinite && now >= 0 && now < expiresAt
    }
}

/// How often the song-position readouts people read (the LCD's bar/beat and time) redraw while
/// playing: 30 a second, whatever the screen's rate. Stopped, every tick (a locate shows at once;
/// an unchanged position publishes nothing). The playhead itself moves on every tick.
enum ReadoutPace {
    static let hz = 30

    static func due(frame: Int, clockHz: Int, playing: Bool) -> Bool {
        guard playing else { return true }
        let every = max(1, clockHz / hz)
        return frame % every == 0
    }
}

/// When any scroll view last moved (the Tracks area, the piano roll, the mixer, the Library) and
/// which one, and when a window last opened or closed. The display clock reads it to slow the
/// meters while something moves, to keep ticking at the screen's rate while it does (so the
/// moving picture and the playhead stay in step), and to count each area's dropped frames
/// (Settings › General › Smoothness).
enum ScrollMotion {
    private(set) static var lastMove: Double = -1_000
    private(set) static var area = FrameArea.tracks
    /// A window's open / close animation: which area and until when (uptime seconds).
    private(set) static var animating = FrameArea.windows
    private(set) static var animatingUntil: Double = -1_000
    /// Which kind of move it is (MotionSpec.Kind's raw value: "dock", "panel", "modal"…), so
    /// Smoothness can name the slowest kind of window. The latest move started wins.
    private(set) static var animatingKind = ""
    /// Called when motion starts after a rest (the display clock wakes from its idle rate).
    static var onStart: (() -> Void)?
    /// Called with every scroll step and window move as it starts (UI/FreezeWatch.swift keeps
    /// what was going on, to name it if the screen then freezes).
    static var onMark: ((FrameArea, String) -> Void)?

    static func moved(_ area: FrameArea) {
        let now = ProcessInfo.processInfo.systemUptime
        let resting = movingArea(now: now) == nil
        lastMove = now
        self.area = area
        onMark?(area, "")
        if resting { onStart?() }
    }

    /// A window opening or closing for `seconds` (its animation's length).
    static func animated(_ area: FrameArea = .windows, seconds: Double, kind: String = "") {
        let now = ProcessInfo.processInfo.systemUptime
        let resting = movingArea(now: now) == nil
        animating = area
        animatingKind = kind
        onMark?(area, kind)
        animatingUntil = max(animatingUntil, now + seconds)
        if resting { onStart?() }
    }

    static var isMoving: Bool { movingArea(now: ProcessInfo.processInfo.systemUptime) != nil }

    /// What is moving at `now`: a scroll first, else a window animation, else nothing.
    static func movingArea(now: Double) -> FrameArea? {
        if MeterPace.scrolling(now: now, lastMove: lastMove) { return area }
        if now < animatingUntil && now + 10 > animatingUntil { return animating }
        return nil
    }
}

// MARK: - A freeze: the screen stopped for seconds (main thread blocked)
//
// A watchdog thread (UI/FreezeWatch.swift) sees the display clock stop ticking. Past
// `FreezeRule.seconds` it writes down how long and what was going on, so the next launch can
// show it in Settings › General › Smoothness even if the app had to be closed.

struct FreezeRecord: Codable, Equatable {
    var seconds: Double
    /// What was moving or opening (a FrameArea title, a window kind), and whether it played.
    var doing: String
    var playing: Bool
    var at: Date
}

enum FreezeRule {
    /// No tick for this long is a freeze (a slow frame is a stall; this is the screen stopped).
    static let seconds = 2.0

    /// What was going on: the area that moved last (with the kind of window move) if it moved in
    /// the last two seconds before the freeze, else "nothing moving".
    static func doing(area: FrameArea?, kind: String, sinceMove: Double) -> String {
        guard let area, sinceMove < 2 else { return "nothing moving" }
        return area == .windows && !kind.isEmpty ? "\(area.title) (\(kind))" : area.title
    }

    /// Settings' line: "14.2 s while Mixer Scroll, playing".
    static func summary(_ r: FreezeRecord) -> String {
        String(format: "%.1f s while %@%@", r.seconds, r.doing, r.playing ? ", playing" : "")
    }
}

// MARK: - Smoothness per area (frames shown and dropped while each one moves)
//
// The display clock ticks once per screen refresh. A tick that comes late means the main
// thread missed frames (a slow view update, a heavy redraw): the number missed is the gap over
// one frame's time. While a scroll or a window animation is under way, every tick is counted
// against that area, so Settings can show, on the iPad itself, which part of the app keeps its
// frames and which drops them. Pure (R FRAME WATCH).

enum FrameArea: Int, CaseIterable {
    case tracks, pianoRoll, mixer, library, windows, sequencer

    var title: String {
        switch self {
        case .tracks: return "Tracks Area Scroll / Zoom"
        case .pianoRoll: return "Piano Roll Scroll / Zoom"
        case .mixer: return "Mixer Scroll"
        case .library: return "Library Scroll"
        case .windows: return "Windows Opening / Closing"
        case .sequencer: return "Step Sequencer Scroll"
        }
    }
}

struct FrameTally: Equatable {
    private(set) var shown = [Int](repeating: 0, count: FrameArea.allCases.count)
    private(set) var dropped = [Int](repeating: 0, count: FrameArea.allCases.count)
    /// Windows Opening / Closing split by the kind of move (shown, dropped), so the slowest kind
    /// can be named.
    private(set) var kinds: [String: [Int]] = [:]
    /// Each area's longest single frame (ms) and how many of its frames took over `stallMs`:
    /// a stall the eye sees as a hitch, not a dropped frame here and there.
    private(set) var longestMs = [Double](repeating: 0, count: FrameArea.allCases.count)
    private(set) var stalls = [Int](repeating: 0, count: FrameArea.allCases.count)
    static let stallMs = 50.0

    /// Frames missed between two ticks `gap` seconds apart at `frameSeconds` a frame (a gap of
    /// up to 1.5 frames is on time: the display's own jitter).
    static func missed(gap: Double, frameSeconds: Double) -> Int {
        guard frameSeconds > 0, gap > frameSeconds * 1.5 else { return 0 }
        return min(Int((gap / frameSeconds).rounded()) - 1, 120)
    }

    mutating func add(_ area: FrameArea, gap: Double, frameSeconds: Double, kind: String = "") {
        let missed = FrameTally.missed(gap: gap, frameSeconds: frameSeconds)
        shown[area.rawValue] += 1
        dropped[area.rawValue] += missed
        let ms = gap * 1000
        if ms > longestMs[area.rawValue] { longestMs[area.rawValue] = ms }
        if ms > FrameTally.stallMs { stalls[area.rawValue] += 1 }
        if area == .windows, !kind.isEmpty {
            var k = kinds[kind] ?? [0, 0]
            k[0] += 1; k[1] += missed
            kinds[kind] = k
        }
    }

    /// The kind of window move that drops the most (its share), among kinds with at least
    /// `minimumFrames` frames; nil before any.
    func worstKind(minimumFrames: Int = 20) -> (kind: String, share: Double)? {
        kinds.compactMap { (kind, k) -> (kind: String, share: Double)? in
            let total = k[0] + k[1]
            return total >= minimumFrames ? (kind, Double(k[1]) / Double(total)) : nil
        }
        .max { $0.share < $1.share || ($0.share == $1.share && $0.kind > $1.kind) }
    }

    /// Dropped frames as a share of all the frames the area should have had (0…1), nil before any.
    func dropShare(_ area: FrameArea) -> Double? {
        let total = shown[area.rawValue] + dropped[area.rawValue]
        return total > 0 ? Double(dropped[area.rawValue]) / Double(total) : nil
    }

    /// Areas with frames, worst first.
    var ranked: [FrameArea] {
        FrameArea.allCases.filter { dropShare($0) != nil }.sorted { (dropShare($0) ?? 0) > (dropShare($1) ?? 0) }
    }
}
