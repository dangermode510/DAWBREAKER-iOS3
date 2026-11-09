// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// How many bars apart the ruler numbers its bars: the smallest power of two that keeps the
/// numbers at least 44 points apart.
enum RulerBars {
    static func step(pointsPerBar: Double) -> Int {
        var step = 1
        while Double(step) * pointsPerBar < 44 && step < 1 << 20 { step *= 2 }
        return step
    }
}

struct RulerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The Tracks area's beat ↔ x mapping (Model/Timeline.swift): the grid, the regions and the
    /// playhead use the same one, so every bar number sits on its bar line at every zoom.
    let map: BeatMap
    let beatsPerBar: Double
    let width: CGFloat
    let loop: TransportState
    let height: CGFloat
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// The press running on the ruler: which row it began in, what it grabbed, and the cycle as
    /// it was before it (a press that turns out to be a scroll puts that back).
    private struct Press: Equatable {
        var inCycleRow: Bool
        var grab: CycleRange.Grab
        var before: TransportState
        var handMovesAtStart: Int
        /// What pressed (finger, or a click / Pencil); nil = nothing seen pressed yet.
        var kind: RulerPress.Kind?
        /// A trackpad / mouse-wheel or two-finger scroll ran during the press.
        var scrollSeen: Bool
        var moved = false
        var scroll = false
    }
    @State private var press: Press? = nil
    /// True while the ruler's drag runs; when the system cancels a drag (no onEnded), its
    /// reset still ends the press (`cancelled`).
    @GestureState private var pressing = false
    /// The trackpad / mouse pointer is over one of the cycle's ends (resize pointer, grips lit).
    @State private var hoverEnd = false

    /// The bar ruler's own height (cycle band over bar numbers).
    static let baseHeight: CGFloat = 36
    /// The cycle row at the top of the bar ruler (the band's row; the bar numbers sit under it).
    static var cycleRowHeight: CGFloat { baseHeight * 0.5 }
    /// The ruler column's height: the bar ruler, plus Label Punch's own punch ruler under it
    /// while Label Punch is on (UI/PunchRuler.swift, its own row: nothing drawn over anything).
    static func height(punch: Bool) -> CGFloat { baseHeight + (punch ? PunchRulerView.height : 0) }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let ppb = CGFloat(map.pointsPerBeat)
        let startBeat = map.startBeat
        let cycleH = height * 0.5
        let numbersY = cycleH
        let x0 = map.x(loop.loopStartBeats)
        let x1 = map.x(loop.loopEndBeats)
        // Bar numbers every 1, 2, 4, 8, 16… bars (Logic's steps when zoomed out: 1, 17, 33…),
        // counted from bar 1 so they never jump as the area scrolls.
        let barStep = RulerBars.step(pointsPerBar: Double(ppb) * beatsPerBar)
        let numbered = map.lines(step: beatsPerBar * Double(barStep), width: width + 40)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.rail)
            // Before bar 1 (only after a zoom near the song start): shaded, no numbers.
            if startBeat < 0 {
                Rectangle().fill(Color.black.opacity(0.22))
                    .frame(width: max(0, min(width, map.x(0))), height: height)
                    .allowsHitTesting(false)
            }
            // Ticks at the zoom's grid (the same lines the lanes draw and Line snap uses), bars
            // full height in the number row, beats taller than finer divisions. Every line is
            // centred on its exact x, as the grid's are.
            Canvas { context, size in
                let lineStep = ZoomGrid.lineBeats(pointsPerBeat: Double(ppb), beatsPerBar: beatsPerBar)
                let numberedBars = Set(numbered.map { Int(($0 / beatsPerBar).rounded()) })
                for b in map.lines(step: lineStep, width: size.width) {
                    let x = map.x(b)
                    let h: CGFloat, opacity: Double
                    if BeatMap.lands(b, on: beatsPerBar) {
                        if numberedBars.contains(Int((b / beatsPerBar).rounded())) { continue }
                        h = 9; opacity = 0.6
                    } else if BeatMap.lands(b, on: 1) {
                        h = 7; opacity = 0.45
                    } else {
                        h = 4; opacity = 0.3
                    }
                    context.fill(Path(CGRect(x: x - 0.5, y: size.height - h, width: 1, height: h)),
                                 with: .color(Hardware.textSecondary.opacity(opacity)))
                }
                for b in numbered {
                    let x = map.x(b)
                    context.fill(Path(CGRect(x: x - 0.5, y: numbersY, width: 1, height: size.height - numbersY)),
                                 with: .color(Hardware.textSecondary))
                }
            }
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            ForEach(numbered, id: \.self) { b in
                Text("\(Int((b / beatsPerBar).rounded()) + 1)").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Hardware.textPrimary).fixedSize()
                    .offset(x: map.x(b) + 4, y: numbersY + 2)
                    .allowsHitTesting(false)
            }
            // Cycle bar (Logic's yellow band): drag the body to move it, an end to move that
            // locator, an empty stretch to draw a new one; a tap turns Cycle on or off
            // (Model/CycleRuler.swift). One gesture for the whole ruler (below), none on the band.
            // Its own small view watching the drag box: a drag step redraws the band alone.
            CycleBandLayer(drag: session.loopDrag, map: map, width: width, height: cycleH - 4, loop: loop,
                           lit: (press?.inCycleRow == true && press?.moved == true) || hoverEnd)
                .offset(y: 2)
                .allowsHitTesting(false)
        }
        // Exactly the lanes' width, drawn from the left edge. Without the fixed width a cycle or
        // punch band wider than the screen (zoomed in) made the ruler wider than the lanes, and
        // the column centred it: the bar numbers slid half a band off the grid and the clips.
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressing) { _, live, _ in live = true }
            .onChanged { g in step(g, cycleH: cycleH, x0: x0, x1: x1) }
            .onEnded { g in ended(g) })
        .onChange(of: pressing) { on in if !on { cancelled() } }
        // Trackpad / mouse: over a loop point the pointer turns into the resize pointer and the
        // grips light, so it is clear a click and drag there moves that end (as in Logic).
        .onDisappear { ToolCursor.setRulerResize(false) }
        .onContinuousHover { phase in
            var over = false
            if case .active(let p) = phase, p.y < cycleH {
                let g = CycleRange.grab(x: Double(p.x), x0: Double(x0), x1: Double(x1), beatAt: { map.beat(at: CGFloat($0)) },
                                        start: loop.loopStartBeats, end: loop.loopEndBeats)
                switch g { case .start, .end: over = true; default: over = false }
            }
            if over != hoverEnd { hoverEnd = over }
            if press == nil { ToolCursor.setRulerResize(over) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bar ruler")
        .accessibilityValue(loop.loopEnabled ? "Cycle on, bars \(Int(loop.loopStartBeats / beatsPerBar) + 1) to \(Int(loop.loopEndBeats / beatsPerBar) + 1)" : "Cycle off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { session.toggleLoop() }
    }

    /// One step of a press on the bar ruler: the cycle row edits the cycle, the bar-number row
    /// scrubs the playhead. A trackpad scroll that reaches this drag edits nothing (RulerPress).
    private func step(_ g: DragGesture.Value, cycleH: CGFloat, x0: CGFloat, x1: CGFloat) {
        let beat = map.beat(at: g.location.x)
        if press == nil {
            let inCycle = g.startLocation.y < cycleH
            let grab = CycleRange.grab(x: Double(g.startLocation.x), x0: Double(x0), x1: Double(x1),
                                       beatAt: { map.beat(at: CGFloat($0)) },
                                       start: loop.loopStartBeats, end: loop.loopEndBeats)
            press = Press(inCycleRow: inCycle, grab: grab, before: loop,
                          handMovesAtStart: session.arrangeScroll.handMoves, kind: PressDown.rulerKind,
                          scrollSeen: session.touchScrollActive)
        }
        guard var p = press else { return }
        // A click seen at any step makes the whole press a click (it never turns back).
        if let k = PressDown.rulerKind, p.kind != .pointer { p.kind = k }
        if session.touchScrollActive { p.scrollSeen = true }
        let distance = Double(hypot(g.translation.width, g.translation.height))
        if !p.moved && !CycleRange.isTap(distance: distance) { p.moved = true }
        // A scroll (nothing pressed, two fingers, or the view scrolled under it): taken back once,
        // then nothing more for the rest of this press.
        if !p.scroll && (p.moved || !p.inCycleRow)
            && RulerPress.isScroll(pressed: p.kind, multiTouched: PressDown.multiTouched, scrollSeen: p.scrollSeen,
                                   viewMoved: p.handMovesAtStart != session.arrangeScroll.handMoves) {
            p.scroll = true
            if p.inCycleRow { session.restoreLoop(p.before) } else { session.endScrub() }
        }
        if p != press { press = p }
        if p.scroll { return }
        if p.inCycleRow {
            // Nothing changes until the press moves: a tap only turns Cycle on or off.
            guard p.moved else { return }
            switch p.grab { case .start, .end: ToolCursor.setRulerResize(true); default: break }
            // Measured from the cycle as it was when the press began: moving the band keeps its
            // length exactly, an end moves only that end.
            let r = CycleRange.dragged(p.grab, beat: beat, start: p.before.loopStartBeats, end: p.before.loopEndBeats,
                                       minLength: session.cycleMinimumBeats, snap: { session.snapBeat($0) })
            session.setLoopRange(start: r.start, end: r.end, commit: false, snapped: true)
        } else {
            // The bar-number row: the playhead follows the finger / pointer on every frame (a
            // scrub), from the first touch. A press nothing was seen pressing waits until it moves
            // (by then a trackpad scroll has shown itself and is never a scrub).
            guard p.kind != nil || p.moved else { return }
            clock.wake()
            session.scrubPlayhead(to: beat)
        }
    }

    /// The system took the drag away (no onEnded): what it did so far stands as one undo step
    /// (a scroll is put back), the scrub ends and the locator lines go.
    private func cancelled() {
        guard let p = press else { return }
        press = nil
        ToolCursor.setRulerResize(hoverEnd)
        if p.inCycleRow {
            if p.scroll { session.restoreLoop(p.before, commit: true) }
            else if p.moved { commitDrag() }
        } else {
            session.endScrub()
        }
    }

    /// The drag's last step: the live cycle (the drag box) becomes the project's, one undo step.
    private func commitDrag() {
        if let c = session.loopDrag.cycle {
            session.setLoopRange(start: c.start, end: c.end, commit: true, snapped: true)
        } else {
            session.loopDrag.setCycle(nil)
        }
    }

    private func ended(_ g: DragGesture.Value) {
        defer {
            press = nil
            ToolCursor.setRulerResize(hoverEnd)
        }
        guard let p = press else { return }
        if p.inCycleRow {
            if p.scroll {
                session.restoreLoop(p.before, commit: true)
            } else if p.moved {
                commitDrag()
            } else if !p.scrollSeen {
                session.toggleLoop()            // a tap or click in the cycle row
            }
        } else {
            if !p.scroll { session.scrubPlayhead(to: map.beat(at: g.location.x)) }
            session.endScrub()
        }
    }
}

/// The cycle band, drawn from the live drag box while a drag runs (else from the project).
/// Only this view follows a drag step, so the band moves on every frame without the ruler's
/// ticks and numbers, or anything in the lanes, being rebuilt.
struct CycleBandLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let loop: TransportState
    let lit: Bool

    var body: some View {
        let t = drag.applied(to: loop)
        RulerBand(x0: map.x(t.loopStartBeats), x1: map.x(t.loopEndBeats), width: width, minWidth: 8,
                  grip: CGFloat(CycleRange.gripWidth), gripShade: lit ? 0.4 : 0.25, corner: 3,
                  height: height, fill: t.loopEnabled ? Hardware.capAmber : Hardware.capAmber.opacity(0.28))
    }
}

/// The cycle's locators through the lanes while the band is dragged: a thin line at each end,
/// on the same x as the band's ends (the shared beat ↔ x map). Draws nothing otherwise.
struct CycleLocatorLines: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let map: BeatMap

    var body: some View {
        Canvas { context, size in
            guard let c = drag.cycle else { return }
            for b in [c.start, c.end] {
                let x = map.x(b)
                guard x >= -1 && x <= size.width + 1 else { continue }
                let w = CGFloat(CycleRange.lineWidth)
                context.fill(Path(CGRect(x: x - w / 2, y: 0, width: w, height: size.height)),
                             with: .color(Hardware.capAmber.opacity(0.9)))
            }
        }
    }
}

/// The cycle / punch band in the ruler, drawn only over the part that is on screen (zoomed in
/// close a band can be many screens wide), with its grips at the ends that are in view.
struct RulerBand: View {
    let x0: CGFloat
    let x1: CGFloat
    let width: CGFloat
    let minWidth: CGFloat
    let grip: CGFloat
    let gripShade: Double
    let corner: CGFloat
    let height: CGFloat
    let fill: Color

    var body: some View {
        let right = max(x1, x0 + minWidth)
        let from = max(x0, -corner - 2), to = min(right, width + corner + 2)
        if to > from {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: corner).fill(fill)
                if from == x0 {
                    Rectangle().fill(Hardware.shade(gripShade)).frame(width: min(grip, to - from), height: height)
                }
                if to == right {
                    Rectangle().fill(Hardware.shade(gripShade)).frame(width: min(grip, to - from), height: height)
                        .offset(x: max(0, to - from - grip))
                }
            }
            .frame(width: to - from, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .offset(x: from)
        }
    }
}

struct GridView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The same mapping as the ruler, the regions and the playhead (Model/Timeline.swift).
    let map: BeatMap
    let beatsPerBar: Double

    var body: some View {
        Canvas { context, size in
            // Before bar 1 (only after a zoom near the song start): shaded, no lines.
            if map.startBeat < 0 {
                context.fill(Path(CGRect(x: 0, y: 0, width: max(0, min(size.width, map.x(0))), height: size.height)),
                             with: .color(Color.black.opacity(0.12)))
            }
            // Lines at the zoom's grid (Logic-style: finer as you zoom in, down to 1/128 beat);
            // bars strongest, beats medium, finer lines faint. Each line is a whole multiple of
            // the step, centred on its exact x, the same x the ruler's tick has.
            let step = ZoomGrid.lineBeats(pointsPerBeat: map.pointsPerBeat, beatsPerBar: beatsPerBar)
            for b in map.lines(step: step, width: size.width) {
                let isBar = BeatMap.lands(b, on: beatsPerBar)
                let isBeat = BeatMap.lands(b, on: 1)
                let x = map.x(b)
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                let c = isBar ? Hardware.textSecondary.opacity(0.6) : (isBeat ? Hardware.textSecondary.opacity(0.28) : Hardware.textSecondary.opacity(0.13))
                context.stroke(path, with: .color(c), lineWidth: isBar ? 1 : 0.6)
            }
        }
    }
}

/// The playhead. Grab its head in the ruler (or the line itself) and drag: it follows the finger,
/// mouse or trackpad pointer exactly, every frame, with no snapping (a scrub, as in Logic); the
/// ruler's bar-number row scrubs it too. While dragging it is drawn from the drag itself, not
/// from the engine, so it never lags or jumps.
struct PlayheadView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let map: BeatMap
    let height: CGFloat
    @EnvironmentObject var clock: DisplayClock
    @EnvironmentObject var session: Session
    /// Where on the playhead the drag grabbed it (points from the line), so it doesn't jump.
    @State private var grabOffset: CGFloat? = nil

    /// The coordinate space of the Tracks area's lanes (x from the lanes' left edge). The drag
    /// reads it, not the playhead's own space: the playhead moves with the finger, and reading its
    /// own moving space made every step measure against the last one (the drag skipped about).
    static let space = "tracksTimeline"

    // Watches the display clock's small box and the scrub box only, so only this view redraws.
    var body: some View {
        Watching(session.playheadScrub) { TransportReader(clock.position) { t in clockedBody(engine: t.positionBeats) } }
    }

    @ViewBuilder private func clockedBody(engine: Double) -> some View {
        let beat = session.playheadScrub.shown(engine: engine)
        let x = map.x(beat)
        ZStack(alignment: .top) {
            Rectangle().fill(Hardware.amber).frame(width: 2, height: height)
            // Head: a grab handle sitting in the ruler.
            // The head's shadow is a darker copy drawn 1 pt lower in the same shape (a blurred
            // shadow on a view that moves every frame cost an extra render pass per frame).
            ZStack(alignment: .topLeading) {
                PlayheadHead().fill(Color.black.opacity(0.35)).offset(y: 1)
                PlayheadHead().fill(Hardware.amber)
            }
            .frame(width: 18, height: 21, alignment: .top)
        }
        .frame(width: 28, height: height)
        // Takes presses everywhere but the cycle row: a loop point sitting under the playhead (the
        // cycle start after Return, say) is still grabbed by its own drag, never the playhead's.
        .contentShape(PlayheadGrabArea(skipPunchRow: session.project.transport.punchEnabled))
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(PlayheadView.space))
            .onChanged { g in
                let grab = grabOffset ?? (g.startLocation.x - x)
                if grabOffset == nil { grabOffset = grab }
                clock.wake()   // the counter and LCDs follow at full rate while scrubbing
                session.scrubPlayhead(to: ScrubRule.beat(fingerX: g.location.x, grabOffset: grab, map: map))
            }
            .onEnded { _ in
                grabOffset = nil
                session.endScrub()
            })
        .offset(x: x - 14)
        .opacity(x < -1 ? 0 : 1)
        .allowsHitTesting(x >= -1)
    }
}

/// Where the playhead takes presses: the bar-number row (its head) and the lanes, never the
/// cycle row or the punch ruler, so a loop point under the playhead is still grabbed by its own
/// ruler's drag.
struct PlayheadGrabArea: Shape {
    let skipPunchRow: Bool
    func path(in rect: CGRect) -> Path {
        let top = RulerView.cycleRowHeight, numbersEnd = RulerView.baseHeight
        let lanes = RulerView.height(punch: skipPunchRow)
        var p = Path()
        p.addRect(CGRect(x: rect.minX, y: top, width: rect.width, height: max(0, numbersEnd - top)))
        p.addRect(CGRect(x: rect.minX, y: lanes, width: rect.width, height: max(0, rect.height - lanes)))
        return p
    }
}

/// The playhead's grab handle: a pentagon pointing down at the line.
struct PlayheadHead: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 18, y: 0))
        p.addLine(to: CGPoint(x: 18, y: 12)); p.addLine(to: CGPoint(x: 9, y: 20)); p.addLine(to: CGPoint(x: 0, y: 12))
        p.closeSubpath()
        return p
    }
}
