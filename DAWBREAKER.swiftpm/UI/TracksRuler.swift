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
    private enum CycleDrag { case none, left, right, body(offset: Double) }
    @State private var cycleDrag: CycleDrag = .none
    @State private var punchDrag: CycleDrag = .none

    /// Label Punch's strip: its own row between the cycle band and the bar numbers (the ruler
    /// grows by this much while Label Punch is on, so nothing sits on top of anything else).
    static let punchStripHeight: CGFloat = 14
    /// The ruler's height without the punch strip.
    static let baseHeight: CGFloat = 36
    static func height(punch: Bool) -> CGFloat { baseHeight + (punch ? punchStripHeight : 0) }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let ppb = CGFloat(map.pointsPerBeat)
        let startBeat = map.startBeat
        let punchH: CGFloat = loop.punchEnabled ? RulerView.punchStripHeight : 0
        let cycleH = (height - punchH) * 0.5
        let numbersY = cycleH + punchH
        let x0 = map.x(loop.loopStartBeats)
        let x1 = map.x(loop.loopEndBeats)
        let px0 = map.x(loop.punchInBeats)
        let px1 = map.x(loop.punchOutBeats)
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
            // Label Punch: the red punch band in its own strip (drag the ends to set punch in /
            // punch out, the body to move both, outside it to draw a new range).
            if loop.punchEnabled {
                Rectangle().fill(Hardware.ledRed.opacity(0.12))
                    .frame(width: width, height: punchH)
                    .offset(y: cycleH)
                    .allowsHitTesting(false)
                RulerBand(x0: px0, x1: px1, width: width, minWidth: 12, grip: 6, gripShade: 0.3, corner: 2,
                          height: punchH - 4, fill: Hardware.ledRed)
                    .offset(y: cycleH + 2)
                    .allowsHitTesting(false)
            }
            // Cycle bar (Logic's yellow band): drag the body to move, the ends to resize.
            RulerBand(x0: x0, x1: x1, width: width, minWidth: 8, grip: 10, gripShade: 0.25, corner: 3,
                      height: cycleH - 4, fill: loop.loopEnabled ? Hardware.capAmber : Hardware.capAmber.opacity(0.28))
                .offset(y: 2)
                .onTapGesture { session.toggleLoop() }
        }
        // Exactly the lanes' width, drawn from the left edge. Without the fixed width a cycle or
        // punch band wider than the screen (zoomed in) made the ruler wider than the lanes, and
        // the column centred it: the bar numbers slid half a band off the grid and the clips.
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                let beat = map.beat(at: g.location.x)
                if loop.punchEnabled && g.startLocation.y >= cycleH && g.startLocation.y < numbersY {
                    dragPunch(g, beat: beat, ppb: ppb, px0: px0, px1: px1)
                } else if g.startLocation.y < cycleH {
                    switch cycleDrag {
                    case .none:
                        let sx = g.startLocation.x
                        if abs(sx - x0) < 14 { cycleDrag = .left }
                        else if abs(sx - x1) < 14 { cycleDrag = .right }
                        else if sx > x0 && sx < x1 { cycleDrag = .body(offset: map.beat(at: sx) - loop.loopStartBeats) }
                        else { cycleDrag = .right; session.setLoopRange(start: max(0, map.beat(at: sx)), end: beat, commit: false) }
                    case .left: session.setLoopRange(start: max(0, min(beat, loop.loopEndBeats - beatsPerBar)), end: loop.loopEndBeats, commit: false)
                    case .right: session.setLoopRange(start: loop.loopStartBeats, end: max(beat, loop.loopStartBeats + beatsPerBar), commit: false)
                    case .body(let off):
                        let len = loop.loopEndBeats - loop.loopStartBeats
                        let ns = max(0, beat - off)
                        session.setLoopRange(start: ns, end: ns + len, commit: false)
                    }
                } else {
                    // The bar-number row: the playhead follows the finger / pointer on every
                    // frame (a scrub), from the first touch.
                    clock.wake()
                    session.scrubPlayhead(to: beat)
                }
            }
            .onEnded { g in
                if loop.punchEnabled && g.startLocation.y >= cycleH && g.startLocation.y < numbersY {
                    if case .none = punchDrag {} else {
                        session.setPunchRange(punchIn: loop.punchInBeats, punchOut: loop.punchOutBeats, commit: true)
                    }
                    punchDrag = .none
                } else if g.startLocation.y < cycleH {
                    if case .none = cycleDrag {} else { session.setLoopRange(start: loop.loopStartBeats, end: loop.loopEndBeats, commit: true) }
                    cycleDrag = .none
                } else {
                    session.scrubPlayhead(to: map.beat(at: g.location.x))
                    session.endScrub()
                }
            })
    }

    /// One step of a drag in the punch strip (the same handles as the cycle band; the shortest
    /// range is `PunchRange.minimumBeats`, snapped to the arrangement's snap).
    private func dragPunch(_ g: DragGesture.Value, beat: Double, ppb: CGFloat, px0: CGFloat, px1: CGFloat) {
        let minLen = max(PunchRange.minimumBeats, session.arrangementSnapBeats)
        switch punchDrag {
        case .none:
            let sx = g.startLocation.x
            let dl = abs(sx - px0), dr = abs(sx - px1)
            if min(dl, dr) < 12 { punchDrag = dl <= dr ? .left : .right }
            else if sx > px0 && sx < px1 { punchDrag = .body(offset: map.beat(at: sx) - loop.punchInBeats) }
            else {
                let from = max(0, map.beat(at: sx))
                punchDrag = .right
                session.setPunchRange(punchIn: from, punchOut: max(beat, from + minLen), commit: false)
            }
        case .left:
            session.setPunchRange(punchIn: min(beat, loop.punchOutBeats - minLen), punchOut: loop.punchOutBeats, commit: false)
        case .right:
            session.setPunchRange(punchIn: loop.punchInBeats, punchOut: max(beat, loop.punchInBeats + minLen), commit: false)
        case .body(let off):
            let len = loop.punchOutBeats - loop.punchInBeats
            let ns = max(0, beat - off)
            session.setPunchRange(punchIn: ns, punchOut: ns + len, commit: false)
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
        .contentShape(Rectangle())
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
