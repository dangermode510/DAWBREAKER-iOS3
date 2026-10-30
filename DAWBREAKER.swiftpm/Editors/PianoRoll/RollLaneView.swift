// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI

// MARK: - The bottom lanes
//
// Velocity and MPE are one stem per note (drag Draw across them to set, Ramp to slope).
// Pitch Bend, Sustain and Mod are curves: Draw puts points under the finger, Ramp draws a
// straight slope between where the finger went down and where it let go.

struct LaneView: View {
    @ObservedObject var c: RollController

    static let laneX: CGFloat = 78, laneY: CGFloat = 855, laneW: CGFloat = 1042, laneH: CGFloat = 140

    @State private var rampStart: CGPoint? = nil
    @State private var rampNow: CGPoint? = nil
    @State private var originalLanes: Lanes? = nil
    @State private var lastDrawTick: Int? = nil

    private var state: RollState { c.state }
    private var ticksVisible: Double { state.barsVisible * Double(c.barTicks) }
    private var kind: LaneKind { state.laneKind }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Text("127").frame(maxHeight: .infinity, alignment: .top)
                Text("64").frame(maxHeight: .infinity, alignment: .center)
                Text("0").frame(maxHeight: .infinity, alignment: .bottom)
            }
            .font(Face.font(13)).foregroundColor(Face.textDim)
            .at(22, Self.laneY, 40, Self.laneH)
            lane.at(Self.laneX, Self.laneY, Self.laneW, Self.laneH)
        }
    }

    private func x(forTick tick: Double) -> CGFloat { CGFloat((tick - state.scrollTick) / ticksVisible) * Self.laneW }
    private func tick(forX x: CGFloat) -> Int { Int((Double(x / Self.laneW) * ticksVisible + state.scrollTick).rounded(.down)) }
    private func value(forY y: CGFloat) -> Float { Float(max(0, min(1, 1 - (y - 6) / (Self.laneH - 12)))) }
    private func y(forValue v: Float) -> CGFloat { 6 + CGFloat(1 - max(0, min(1, v))) * (Self.laneH - 12) }

    private var lane: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Face.background))
            // Grid lines: beats and bars, and the 64 line.
            var t = (state.scrollTick / Double(Ticks.quarter)).rounded(.down) * Double(Ticks.quarter)
            while t <= state.scrollTick + ticksVisible {
                let xx = x(forTick: t)
                let bar = Int(t.rounded()) % c.barTicks == 0
                ctx.fill(Path(CGRect(x: xx, y: 0, width: 1, height: size.height)), with: .color(bar ? Face.barLine : Face.beatLine))
                t += Double(Ticks.quarter)
            }
            ctx.fill(Path(CGRect(x: 0, y: y(forValue: 0.5), width: size.width, height: 1)), with: .color(Face.fineLine))
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Face.barLine))

            if kind.perNote {
                for n in state.clip.notes {
                    let xx = x(forTick: Double(n.start))
                    guard xx >= -4, xx <= size.width + 4 else { continue }
                    let v = Float(kind == .velocity ? n.velocity : n.mpe) / 127
                    let top = y(forValue: v)
                    let selected = c.selection.contains(n.id)
                    let color = n.muted ? Face.redMuted : (selected ? Color.white : Face.red)
                    ctx.fill(Path(CGRect(x: xx - 1, y: top, width: 2, height: size.height - 1 - top)), with: .color(color))
                    ctx.fill(Path(ellipseIn: CGRect(x: xx - 5, y: top - 5, width: 10, height: 10)), with: .color(color))
                }
            } else {
                let points = state.clip.lanes[kind]
                var path = Path()
                let start = kind == .pitchBend ? Float(0.5) : 0
                var last = start
                path.move(to: CGPoint(x: 0, y: y(forValue: points.first.map { $0.tick <= Int(state.scrollTick) ? $0.value : start } ?? start)))
                for p in points {
                    let xx = x(forTick: Double(p.tick))
                    if kind == .sustain {
                        path.addLine(to: CGPoint(x: xx, y: y(forValue: last)))
                        path.addLine(to: CGPoint(x: xx, y: y(forValue: p.value)))
                    } else {
                        path.addLine(to: CGPoint(x: xx, y: y(forValue: p.value)))
                    }
                    last = p.value
                }
                path.addLine(to: CGPoint(x: size.width, y: y(forValue: last)))
                ctx.stroke(path, with: .color(Face.red), lineWidth: 2)
                for p in points {
                    let xx = x(forTick: Double(p.tick))
                    guard xx >= -4, xx <= size.width + 4 else { continue }
                    ctx.fill(Path(ellipseIn: CGRect(x: xx - 3.5, y: y(forValue: p.value) - 3.5, width: 7, height: 7)), with: .color(Face.red))
                }
            }
            if let a = rampStart, let b = rampNow {
                var p = Path()
                p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
            let px = x(forTick: c.playheadTick)
            if px >= 0 && px <= size.width {
                ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(Face.playhead.opacity(0.7)))
            }
        }
        .clipShape(Rectangle())
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if state.laneTool == .ramp {
                    if rampStart == nil { rampStart = v.startLocation }
                    rampNow = v.location
                } else {
                    if originalLanes == nil { originalLanes = state.clip.lanes; c.beginStroke() }   // one undo entry per stroke
                    draw(at: v.location)
                }
            }
            .onEnded { v in
                if state.laneTool == .ramp, let a = rampStart {
                    finishRamp(from: a, to: v.location)
                } else if originalLanes == nil {
                    // A tap without any movement.
                    c.beginStroke()
                    draw(at: v.location)
                }
                rampStart = nil; rampNow = nil; originalLanes = nil; lastDrawTick = nil
            })
    }

    private func draw(at p: CGPoint) {
        let t = max(0, tick(forX: p.x))
        let v = value(forY: p.y)
        if kind.perNote {
            let ids = c.laneNotes(near: t)
            guard !ids.isEmpty else { return }
            let value = Int((v * 127).rounded())
            if kind == .velocity { c.setVelocity(ids, value: value, commit: false) } else { c.setMPE(ids, value: value, commit: false) }
        } else {
            let cell = SnapValue.halfStep.snapped(t, barsVisible: 4, barTicks: c.barTicks)
            if lastDrawTick == cell { return }
            lastDrawTick = cell
            c.laneDraw(kind, tick: cell, value: v, commit: false)
        }
    }

    private func finishRamp(from a: CGPoint, to b: CGPoint) {
        let ta = max(0, tick(forX: a.x)), tb = max(0, tick(forX: b.x))
        if kind.perNote {
            c.rampPerNote(kind, fromTick: ta, fromValue: Int((value(forY: a.y) * 127).rounded()),
                          toTick: tb, toValue: Int((value(forY: b.y) * 127).rounded()), commit: true)
        } else {
            c.laneRamp(kind, fromTick: ta, fromValue: value(forY: a.y), toTick: tb, toValue: value(forY: b.y), commit: true, from: state.clip.lanes)
        }
    }
}
