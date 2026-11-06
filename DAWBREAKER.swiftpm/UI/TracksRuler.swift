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
    let startBeat: Double
    let visibleBeats: Double
    let beatsPerBar: Double
    let width: CGFloat
    let loop: TransportState
    let height: CGFloat
    let locate: (Double) -> Void
    @EnvironmentObject var session: Session
    private enum CycleDrag { case none, left, right, body(offset: Double) }
    @State private var cycleDrag: CycleDrag = .none
    @State private var punchDrag: CycleDrag = .none

    /// Label Punch's strip: its own row between the cycle band and the bar numbers (the ruler
    /// grows by this much while Label Punch is on, so nothing sits on top of anything else).
    static let punchStripHeight: CGFloat = 14
    /// The ruler's height without the punch strip.
    static let baseHeight: CGFloat = 36
    static func height(punch: Bool) -> CGFloat { baseHeight + (punch ? punchStripHeight : 0) }

    var body: some View {
        let ppb = width / CGFloat(max(visibleBeats, 0.001))
        let punchH: CGFloat = loop.punchEnabled ? RulerView.punchStripHeight : 0
        let cycleH = (height - punchH) * 0.5
        let numbersY = cycleH + punchH
        let x0 = CGFloat(loop.loopStartBeats - startBeat) * ppb
        let x1 = CGFloat(loop.loopEndBeats - startBeat) * ppb
        let px0 = CGFloat(loop.punchInBeats - startBeat) * ppb
        let px1 = CGFloat(loop.punchOutBeats - startBeat) * ppb
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.rail)
            // Ticks at the zoom's grid (the same lines the lanes draw and Line snap uses):
            // beats taller, finer divisions short, so the ruler subdivides as you zoom in.
            let lineStep = ZoomGrid.lineBeats(pointsPerBeat: Double(ppb), beatsPerBar: beatsPerBar)
            if lineStep < beatsPerBar {
                Canvas { context, size in
                    var b = (startBeat / lineStep).rounded(.down) * lineStep
                    let end = startBeat + visibleBeats
                    while b <= end {
                        let onBar = abs(b / beatsPerBar - (b / beatsPerBar).rounded()) < 1e-6
                        if !onBar {
                            let onBeat = abs(b - b.rounded()) < 1e-6
                            let x = CGFloat(b - startBeat) * ppb
                            let h: CGFloat = onBeat ? 7 : 4
                            context.fill(Path(CGRect(x: x, y: size.height - h, width: 1, height: h)),
                                         with: .color(Hardware.textSecondary.opacity(onBeat ? 0.45 : 0.3)))
                        }
                        b += lineStep
                    }
                }
                .frame(width: width, height: height)
                .allowsHitTesting(false)
            }
            // Bar numbers and lines in the lower half, every 1, 2, 4, 8, 16… bars (Logic's
            // steps when zoomed out: 1, 17, 33…), counted from bar 1 so they never jump as
            // the area scrolls.
            let barStep = RulerBars.step(pointsPerBar: Double(ppb) * beatsPerBar)
            let firstBar = Int(floor(startBeat / beatsPerBar)) / barStep * barStep
            let lastBar = Int(ceil((startBeat + visibleBeats) / beatsPerBar))
            ForEach(Array(stride(from: firstBar, through: lastBar, by: barStep)), id: \.self) { bar in
                let x = CGFloat(Double(bar) * beatsPerBar - startBeat) * ppb
                Text("\(bar + 1)").font(.system(size: 11, weight: .medium)).foregroundStyle(Hardware.textPrimary).offset(x: x + 4, y: numbersY + 2)
                Rectangle().fill(Hardware.textSecondary).frame(width: 1, height: height - numbersY).offset(x: x, y: numbersY)
            }
            // Label Punch: the red punch band in its own strip (drag the ends to set punch in /
            // punch out, the body to move both, outside it to draw a new range).
            if loop.punchEnabled {
                Rectangle().fill(Hardware.ledRed.opacity(0.12))
                    .frame(width: width, height: punchH)
                    .offset(y: cycleH)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    Rectangle().fill(Hardware.shade(0.3)).frame(width: 6)
                    Spacer(minLength: 0)
                    Rectangle().fill(Hardware.shade(0.3)).frame(width: 6)
                }
                .frame(width: max(12, px1 - px0), height: punchH - 4)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.ledRed))
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .offset(x: px0, y: cycleH + 2)
                .allowsHitTesting(false)
            }
            // Cycle bar (Logic's yellow band): drag the body to move, the ends to resize.
            RoundedRectangle(cornerRadius: 3)
                .fill(loop.loopEnabled ? Hardware.capAmber : Hardware.capAmber.opacity(0.28))
                .frame(width: max(8, x1 - x0), height: cycleH - 4)
                .offset(x: x0, y: 2)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        Rectangle().fill(Hardware.shade(0.25)).frame(width: 10)
                        Spacer(minLength: 0)
                        Rectangle().fill(Hardware.shade(0.25)).frame(width: 10)
                    }
                    .frame(width: max(8, x1 - x0), height: cycleH - 4)
                    .offset(x: x0, y: 2)
                }
                .onTapGesture { session.toggleLoop() }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                let beat = startBeat + Double(g.location.x / ppb)
                if loop.punchEnabled && g.startLocation.y >= cycleH && g.startLocation.y < numbersY {
                    dragPunch(g, beat: beat, ppb: ppb, px0: px0, px1: px1)
                } else if g.startLocation.y < cycleH {
                    switch cycleDrag {
                    case .none:
                        let sx = g.startLocation.x
                        if abs(sx - x0) < 14 { cycleDrag = .left }
                        else if abs(sx - x1) < 14 { cycleDrag = .right }
                        else if sx > x0 && sx < x1 { cycleDrag = .body(offset: startBeat + Double(sx / ppb) - loop.loopStartBeats) }
                        else { cycleDrag = .right; session.setLoopRange(start: startBeat + Double(sx / ppb), end: beat, commit: false) }
                    case .left: session.setLoopRange(start: min(beat, loop.loopEndBeats - beatsPerBar), end: loop.loopEndBeats, commit: false)
                    case .right: session.setLoopRange(start: loop.loopStartBeats, end: max(beat, loop.loopStartBeats + beatsPerBar), commit: false)
                    case .body(let off):
                        let len = loop.loopEndBeats - loop.loopStartBeats
                        let ns = max(0, beat - off)
                        session.setLoopRange(start: ns, end: ns + len, commit: false)
                    }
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
                    locate(max(0, startBeat + Double(g.location.x / ppb)))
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
            else if sx > px0 && sx < px1 { punchDrag = .body(offset: startBeat + Double(sx / ppb) - loop.punchInBeats) }
            else {
                let from = startBeat + Double(sx / ppb)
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

struct GridView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let visibleBeats: Double
    let beatsPerBar: Double
    let pointsPerBeat: Double

    var body: some View {
        Canvas { context, size in
            // Lines at the zoom's grid (Logic-style: finer as you zoom in, down to 1/128 note);
            // bars strongest, beats medium, finer lines faint.
            let ppb = CGFloat(pointsPerBeat)
            let step = ZoomGrid.lineBeats(pointsPerBeat: pointsPerBeat, beatsPerBar: beatsPerBar)
            var b = (startBeat / step).rounded(.down) * step
            let end = startBeat + visibleBeats
            while b <= end {
                let isBar = abs(b / beatsPerBar - (b / beatsPerBar).rounded()) < 1e-6
                let isBeat = abs(b - b.rounded()) < 1e-6
                let x = CGFloat(b - startBeat) * ppb
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                let c = isBar ? Hardware.textSecondary.opacity(0.6) : (isBeat ? Hardware.textSecondary.opacity(0.28) : Hardware.textSecondary.opacity(0.13))
                context.stroke(path, with: .color(c), lineWidth: isBar ? 1 : 0.6)
                b += step
            }
        }
    }
}

/// The playhead. Grab its head in the ruler (or the line itself) and drag to move it; it snaps
/// to the arrangement snap and follows your finger while playing too.
struct PlayheadView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let pointsPerBeat: Double
    let height: CGFloat
    @EnvironmentObject var clock: DisplayClock
    @EnvironmentObject var session: Session
    @State private var dragBeat: Double? = nil
    @State private var grabBeat: Double = 0

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { TransportReader(clock.position) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let beat = dragBeat ?? clock.transport.positionBeats
        let x = CGFloat(beat - startBeat) * CGFloat(pointsPerBeat)
        ZStack(alignment: .top) {
            Rectangle().fill(Hardware.amber).frame(width: 2, height: height)
            // Head: a grab handle sitting in the ruler.
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 18, y: 0))
                p.addLine(to: CGPoint(x: 18, y: 12)); p.addLine(to: CGPoint(x: 9, y: 20)); p.addLine(to: CGPoint(x: 0, y: 12))
                p.closeSubpath()
            }
            .fill(Hardware.amber)
            .frame(width: 18, height: 20)
            .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
        }
        .frame(width: 28, height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { g in
                if dragBeat == nil { grabBeat = clock.transport.positionBeats }
                let raw = max(0, grabBeat + Double(g.translation.width) / pointsPerBeat)
                let b = session.snapBeat(raw)
                dragBeat = b
                session.locate(beats: b)
            }
            .onEnded { _ in dragBeat = nil })
        .offset(x: x - 14)
        .opacity(x < -1 ? 0 : 1)
        .allowsHitTesting(x >= -1)
    }
}
