// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Automation lanes (Tracks Area, automation view on)
//
// Under each track: a header cell with the lane's target (VOLUME, PAN, SEND A, any module
// knob…) and the track's mode (OFF / READ / LATCH), and a lane drawing the curve over the
// timeline. Click empty space to add a point (or deselect), drag on empty space to draw, click /
// Shift-click points to select, drag to move (Shift-drag or ⌥-drag copies: Shift still down when
// the drag ends), double-click to delete, right-click for the lane's menu (Model/Automation.swift,
// UI/Trackpad.swift). Shift-click another parameter in the lane's parameter menu copies the curve
// onto it (Model/CopyDrag.swift). LATCH writes whatever you
// touch on the mixer or a module while the transport plays.
//
// Bezier curves: every segment between two points has a small diamond handle on the curve,
// halfway along it. Drag the handle up or down to bend the segment (convex or concave, a
// quadratic bezier, Engine/AudioGraph.swift › AutomationCurve); double-click it to make the
// segment straight again. Playback follows the curve exactly as drawn.

let automationLaneHeight: Double = 64

struct AutomationHeaderCell: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let target = session.shownAutomationTarget(track.id)
        HStack(spacing: 6) {
            Rectangle().fill(track.color.color.opacity(0.5)).frame(width: 34)
            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    // Shift-click (or ⌥-click) another parameter: the curve shown is copied onto it.
                    // The 3D panner's lanes only in an immersive project, on a channel placed in the room.
                    let placed = session.project.isImmersivePlaced(track.id)
                    ForEach(Array(session.automationTargets(track).filter { placed || !$0.isImmersive }.enumerated()), id: \.offset) { _, t in
                        Button(session.automationLabel(t, in: track) + (track.lane(for: t) != nil ? "  •" : "")) { session.pickAutomationTarget(trackID: track.id, t) }
                    }
                    Divider()
                    AutomationCopyMenu(track: track, from: target)
                    Button("Clear this lane", role: .destructive) { session.clearAutomation(trackID: track.id, target: target) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform.path").font(.system(size: 9, weight: .semibold))
                        Text(session.automationLabel(target, in: track)).font(.system(size: 10, weight: .medium)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 7))
                    }
                    .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 6).frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.rail))
                }
                HStack(spacing: 2) {
                    ForEach(AutomationMode.allCases, id: \.self) { m in
                        Button { session.setAutomationMode(track.id, m) } label: {
                            Text(m.rawValue).font(Hardware.label(8)).kerning(1)
                                .foregroundStyle(track.automationMode == m ? Hardware.onAccent : Hardware.textSecondary)
                                .padding(.horizontal, 6).frame(height: 18)
                                .background(RoundedRectangle(cornerRadius: 3).fill(track.automationMode == m ? (m == .latch ? Hardware.ledRed : Hardware.accent) : Hardware.rail))
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.leading, 6)
            Spacer(minLength: 0)
        }
        .background(Hardware.panel.opacity(0.7))
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }
}

struct AutomationLaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let width: CGFloat
    let startBeat: Double
    let pointsPerBeat: Double
    @EnvironmentObject var session: Session

    /// What the one pointer / finger is doing in the lane (UI/Trackpad.swift has the rules).
    private enum LaneDrag {
        case none
        /// Down on a point: `originals` are the points it carries (the lane's selection when the
        /// point is in it); `copy` = the copy key (Shift / ⌥) is down now, so the drawing shows
        /// outlines instead of moving the points; `wasSelected` = the point was already picked.
        case point(grab: AutomationPoint, originals: [AutomationPoint], copy: Bool, wasSelected: Bool)
        /// Down on a segment's curve handle: the drag bends the segment that starts at `from`.
        case bend(from: AutomationPoint, rising: Bool)
        /// Down on empty lane: a click adds a point, a drag draws.
        case empty
        /// Drawing: the last beat written.
        case draw(last: Double)
        /// Taken over by a two-finger scroll / zoom: nothing more until the touch ends.
        case done
    }
    @State private var drag: LaneDrag = .none
    @State private var lastTap: (UUID, TimeInterval)? = nil
    /// The last click on a curve handle (a second one within 0.35 s straightens the segment).
    @State private var lastHandleTap: (UUID, TimeInterval)? = nil
    /// Shift-drag: where the copies will land (beats, value), drawn as outlines until release.
    @State private var copyOffset: (beat: Double, value: Double)? = nil
    /// The last step of a point drag (the drawing follows Shift going down or up mid-drag).
    @State private var lastPointDrag: (h: CGFloat, translation: CGSize)? = nil

    private var target: AutomationTarget { session.shownAutomationTarget(track.id) }
    private var range: ClosedRange<Double> { target.range(in: track) }
    private var lane: AutomationLane? { track.lane(for: target) }
    private let pad: CGFloat = 6

    private func x(_ beat: Double) -> CGFloat { CGFloat((beat - startBeat) * pointsPerBeat) }
    private func y(_ value: Double, _ h: CGFloat) -> CGFloat {
        let t = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        return h - pad - CGFloat(t) * (h - 2 * pad)
    }
    private func value(forY yy: CGFloat, _ h: CGFloat) -> Double {
        let t = Double((h - pad - yy) / max(h - 2 * pad, 1))
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + t * (range.upperBound - range.lowerBound)))
    }
    private func beat(forX xx: CGFloat) -> Double { max(0, BeatMap(startBeat: startBeat, pointsPerBeat: pointsPerBeat).beat(at: xx)) }
    /// The current (un-automated) value, for the flat line when there are no points.
    private var baseValue: Double {
        switch target {
        case .volume: return track.faderDecibels
        case .pan: return track.pan
        case .send(let k): return track.sendLevels.indices.contains(k) ? track.sendLevels[k] : 0
        case .dryWet(let i): return track.rack.slot(withInstance: i)?.slot.dryWet ?? 1
        case .immersive(let a): return track.immersive.value(a)
        case .parameter(let i, let id):
            if let f = track.rack.slot(withInstance: i) { return f.slot.baseValue(id) ?? 0 }
            if let f = track.midiRack.slot(withInstance: i) { return f.slot.parameters[id] ?? (f.slot.midiDescriptor?.spec(id)?.defaultValue ?? 0) }
            if let inst = track.instrument, inst.instanceID == i { return inst.baseValue(id) ?? 0 }
            return 0
        }
    }

    private func point(at p: CGPoint, _ pts: [AutomationPoint], _ h: CGFloat) -> AutomationPoint? {
        pts.last { abs(x($0.beat) - p.x) < 10 && abs(y($0.value, h) - p.y) < 10 }
    }

    /// Where the handle of the segment from `a` to `b` sits on screen (on the curve, halfway).
    private func handlePoint(_ a: AutomationPoint, _ b: AutomationPoint, _ h: CGFloat) -> CGPoint {
        let f = AutomationCurve.handle(a.curve)
        let x0 = x(a.beat), x1 = x(b.beat), y0 = y(a.value, h), y1 = y(b.value, h)
        return CGPoint(x: x0 + CGFloat(f.x) * (x1 - x0), y: y0 + CGFloat(f.y) * (y1 - y0))
    }

    /// The segment whose handle is under `p` (its first point), if the segment is wide enough to bend.
    private func handle(at p: CGPoint, _ pts: [AutomationPoint], _ h: CGFloat) -> AutomationPoint? {
        guard pts.count > 1 else { return nil }
        for i in 0..<(pts.count - 1) where x(pts[i + 1].beat) - x(pts[i].beat) >= 24 {
            let c = handlePoint(pts[i], pts[i + 1], h)
            if abs(c.x - p.x) < 9 && abs(c.y - p.y) < 9 { return pts[i] }
        }
        return nil
    }

    /// Two fingers are on the screen (a scroll or zoom), so the pointer edit stands aside.
    private var twoFingers: Bool {
        session.touchScrollActive || session.touchPinchActive || session.audioEditor.twoFingers
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let pts = lane?.sorted ?? []
            let picked = session.selectedAutomationPoints
            let hud = PrecisionHUD.isOn
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.25)))
                let color = track.automationMode == .off ? Hardware.textSecondary : track.color.color
                if pts.isEmpty {
                    let yy = y(baseValue, h)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: yy)); $0.addLine(to: CGPoint(x: size.width, y: yy)) },
                               with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                } else {
                    // Each segment is a quadratic bezier (straight when its curve is 0), the same
                    // curve playback follows (AutomationCurve).
                    var path = Path()
                    var handles = Path()
                    path.move(to: CGPoint(x: 0, y: y(pts[0].value, h)))
                    path.addLine(to: CGPoint(x: x(pts[0].beat), y: y(pts[0].value, h)))
                    for i in 1..<pts.count {
                        let a = pts[i - 1], b = pts[i]
                        let end = CGPoint(x: x(b.beat), y: y(b.value, h))
                        if a.curve == 0 {
                            path.addLine(to: end)
                        } else {
                            let c = AutomationCurve.control(a.curve)
                            let x0 = x(a.beat), y0 = y(a.value, h)
                            path.addQuadCurve(to: end, control: CGPoint(x: x0 + CGFloat(c.x) * (end.x - x0), y: y0 + CGFloat(c.y) * (end.y - y0)))
                        }
                        if end.x - x(a.beat) >= 24 {
                            let m = handlePoint(a, b, h)
                            handles.move(to: CGPoint(x: m.x, y: m.y - 4))
                            handles.addLine(to: CGPoint(x: m.x + 4, y: m.y))
                            handles.addLine(to: CGPoint(x: m.x, y: m.y + 4))
                            handles.addLine(to: CGPoint(x: m.x - 4, y: m.y))
                            handles.closeSubpath()
                        }
                    }
                    path.addLine(to: CGPoint(x: size.width, y: y(pts[pts.count - 1].value, h)))
                    var fill = path
                    fill.addLine(to: CGPoint(x: size.width, y: h)); fill.addLine(to: CGPoint(x: 0, y: h)); fill.closeSubpath()
                    ctx.fill(fill, with: .color(color.opacity(hud ? 0.10 : 0.18)))
                    // Precision Dark: the curve glows like a vector graph.
                    if hud { PrecisionHUD.glow(ctx, path, color, width: 1.5) } else { ctx.stroke(path, with: .color(color), lineWidth: 1.5) }
                    // The curve handles: hollow diamonds on each segment.
                    ctx.fill(handles, with: .color(Color.black.opacity(0.45)))
                    ctx.stroke(handles, with: .color(color), lineWidth: 1.2)
                    for p in pts {
                        let r = CGRect(x: x(p.beat) - 5, y: y(p.value, h) - 5, width: 10, height: 10)
                        let on = picked.contains(p.id)
                        ctx.fill(Path(ellipseIn: r), with: .color(on ? Hardware.capAmber : Hardware.textPrimary))
                        ctx.stroke(Path(ellipseIn: r), with: .color(on ? Hardware.textPrimary : .black.opacity(0.6)), lineWidth: on ? 1.5 : 1)
                    }
                }
                // Shift-drag: outlines where the copies will land (the originals stay put).
                if let off = copyOffset, case let .point(_, originals, _, _) = drag {
                    for p in AutomationEdit.moved(originals, dBeat: off.beat, dValue: off.value, range: range) {
                        let r = CGRect(x: x(p.beat) - 5, y: y(p.value, h) - 5, width: 10, height: 10)
                        ctx.stroke(Path(ellipseIn: r), with: .color(Hardware.textPrimary), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    }
                }
                ctx.draw(Text(target.shortLabel).font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundColor(Hardware.textSecondary),
                         at: CGPoint(x: 30, y: 8))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in changed(g, pts, h) }
                .onEnded { g in ended(g, pts, h) })
            .onReceive(session.copyKey.$held) { _ in
                if let last = lastPointDrag { stepPoints(translation: last.translation, h: last.h) }
            }
            // Right-click / Control-click / two-finger click: the lane's menu; the point under
            // the pointer is selected first when it isn't already.
            .dawContextMenu { AutomationLaneMenu(track: track, target: target) }
            .onDAWContextMenuOpen { p in
                if let hit = point(at: p, pts, h), !session.selectedAutomationPoints.contains(hit.id) {
                    session.selectAutomationPoint(hit.id, extend: false)
                }
            }
        }
        .frame(width: width)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }

    private func changed(_ g: DragGesture.Value, _ pts: [AutomationPoint], _ h: CGFloat) {
        let moved = abs(g.translation.width) > 3 || abs(g.translation.height) > 3
        // Nothing pressed = a trackpad / mouse scroll reaching this drag (PressDown): no edit.
        if twoFingers || !PressDown.isDown || PressDown.multiTouched {
            // A scroll or zoom took over: put back whatever the pointer had started.
            if case .draw = drag { session.cancelLiveEdit() }
            if case .point(_, _, let copy, _) = drag, !copy { session.cancelLiveEdit() }
            if case .bend = drag { session.cancelLiveEdit() }
            copyOffset = nil
            lastPointDrag = nil
            drag = .done
            return
        }
        switch drag {
        case .none:
            if let hit = point(at: g.startLocation, pts, h) {
                let wasSelected = session.selectedAutomationPoints.contains(hit.id)
                // Shift: the point joins the selection; a plain press on an unpicked point picks it alone.
                if !wasSelected { session.selectAutomationPoint(hit.id, extend: session.shiftHeld) }
                let sel = session.selectedAutomationPoints
                let group = pts.filter { sel.contains($0.id) }
                drag = .point(grab: hit, originals: group.isEmpty ? [hit] : group, copy: false, wasSelected: wasSelected)
            } else if let seg = handle(at: g.startLocation, pts, h), let i = pts.firstIndex(where: { $0.id == seg.id }), i + 1 < pts.count {
                drag = .bend(from: seg, rising: pts[i + 1].value >= seg.value)
            } else {
                drag = .empty
            }
        case .point:
            guard moved else { return }
            lastPointDrag = (h, g.translation)
            stepPoints(translation: g.translation, h: h)
        case let .bend(from, rising):
            guard moved else { return }
            let up = Double(-g.translation.height / max(h - 2 * pad, 1))
            session.setAutomationCurve(trackID: track.id, target: target, pointID: from.id,
                                       curve: AutomationCurve.bent(start: from.curve, up: up, rising: rising), commit: false)
        case .empty:
            guard moved else { return }
            // Drag on empty lane: draw. The first point goes where the drag began.
            session.select(track.id)
            if !session.selectedAutomationPoints.isEmpty { session.selectedAutomationPoints = [] }
            let a = session.snapBeat(beat(forX: g.startLocation.x))
            session.drawAutomation(trackID: track.id, target: target, from: a, to: a, value: value(forY: g.startLocation.y, h), commit: false)
            let b = session.snapBeat(beat(forX: g.location.x))
            session.drawAutomation(trackID: track.id, target: target, from: a, to: b, value: value(forY: g.location.y, h), commit: false)
            drag = .draw(last: b)
        case let .draw(last):
            let b = session.snapBeat(beat(forX: g.location.x))
            session.drawAutomation(trackID: track.id, target: target, from: last, to: b, value: value(forY: g.location.y, h), commit: false)
            drag = .draw(last: b)
        case .done:
            break
        }
    }

    /// Where a point drag's grabbed point lands (on the snap) and how far the value moved.
    private func pointDelta(_ grab: AutomationPoint, _ t: CGSize, _ h: CGFloat) -> (beat: Double, value: Double) {
        let dBeat = session.snapBeat(grab.beat + Double(t.width) / pointsPerBeat) - grab.beat
        let dValue = value(forY: y(grab.value, h) + t.height, h) - grab.value
        return (dBeat, dValue)
    }

    /// One step of a point drag, following the copy key: with Shift (or ⌥) down the points go
    /// back where they were and outlines show where the copies land; with it up they move.
    private func stepPoints(translation t: CGSize, h: CGFloat) {
        guard case let .point(grab, originals, wasCopy, wasSelected) = drag else { return }
        let d = pointDelta(grab, t, h)
        let copy = session.copyHeld
        if copy {
            if !wasCopy { session.cancelLiveEdit() }   // the live move is taken back
            copyOffset = d
        } else {
            copyOffset = nil
            session.moveAutomationPoints(trackID: track.id, target: target, originals: originals, dBeat: d.beat, dValue: d.value, commit: false)
        }
        if copy != wasCopy { drag = .point(grab: grab, originals: originals, copy: copy, wasSelected: wasSelected) }
    }

    private func ended(_ g: DragGesture.Value, _ pts: [AutomationPoint], _ h: CGFloat) {
        defer { drag = .none; copyOffset = nil; lastPointDrag = nil }
        let moved = abs(g.translation.width) > 3 || abs(g.translation.height) > 3
        switch drag {
        case let .point(grab, originals, wasCopy, wasSelected):
            if moved {
                // Release order: Shift still down = copies; let go of first = a move.
                let d = pointDelta(grab, g.translation, h)
                if session.copyHeld {
                    if !wasCopy { session.cancelLiveEdit() }
                    session.copyAutomationPoints(trackID: track.id, target: target, originals: originals, dBeat: d.beat, dValue: d.value)
                } else {
                    session.moveAutomationPoints(trackID: track.id, target: target, originals: originals, dBeat: d.beat, dValue: d.value, commit: true)
                }
                return
            }
            // A click. Shift-click on a point that was already picked takes it out; a plain click
            // picks it alone; a second click within 0.35 s deletes it.
            if session.shiftHeld {
                if wasSelected { session.selectAutomationPoint(grab.id, extend: true) }
                return
            }
            session.selectAutomationPoint(grab.id, extend: false)
            let now = Date().timeIntervalSinceReferenceDate
            if let (lastID, t) = lastTap, lastID == grab.id, now - t < 0.35 {
                session.deleteAutomationPoint(trackID: track.id, target: target, pointID: grab.id)
                session.selectedAutomationPoints.remove(grab.id)
                lastTap = nil
            } else { lastTap = (grab.id, now) }
        case let .bend(from, rising):
            if moved {
                let up = Double(-g.translation.height / max(h - 2 * pad, 1))
                session.setAutomationCurve(trackID: track.id, target: target, pointID: from.id,
                                           curve: AutomationCurve.bent(start: from.curve, up: up, rising: rising), commit: true)
                return
            }
            // A double-click on a handle makes the segment straight again.
            let now = Date().timeIntervalSinceReferenceDate
            if let (lastID, t) = lastHandleTap, lastID == from.id, now - t < 0.35 {
                session.setAutomationCurve(trackID: track.id, target: target, pointID: from.id, curve: 0, commit: true)
                lastHandleTap = nil
            } else { lastHandleTap = (from.id, now) }
        case .empty:
            // A click on empty lane: with points picked it deselects them; otherwise it adds a point.
            if !session.selectedAutomationPoints.isEmpty, !session.shiftHeld { session.selectedAutomationPoints = []; return }
            session.select(track.id)
            session.addAutomationPoint(trackID: track.id, target: target,
                                       beat: session.snapBeat(beat(forX: g.startLocation.x)), value: value(forY: g.startLocation.y, h))
        case let .draw(last):
            let b = session.snapBeat(beat(forX: g.location.x))
            session.drawAutomation(trackID: track.id, target: target, from: last, to: b, value: value(forY: g.location.y, h), commit: true)
        case .none, .done:
            break
        }
    }
}

/// The automation lane's menu (right-click, Control-click, two-finger click, touch-and-hold).
struct AutomationLaneMenu: View {
    let track: Track
    let target: AutomationTarget
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let lanePoints = Set(track.lane(for: target)?.points.map(\.id) ?? [])
        let picked = session.selectedAutomationPoints
        Button(role: .destructive) { session.deleteSelectedAutomationPoints() } label: {
            Label(picked.count > 1 ? "Delete \(picked.count) Points" : "Delete Point", systemImage: "trash")
        }
        .disabled(picked.isEmpty)
        Button { session.selectAllAutomationPoints(trackID: track.id, target: target) } label: {
            Label("Select All Points", systemImage: "checkmark.circle")
        }
        .disabled(lanePoints.isEmpty)
        Button { session.selectedAutomationPoints = [] } label: { Label("Deselect All", systemImage: "circle") }
            .disabled(picked.isEmpty)
        Divider()
        AutomationCopyMenu(track: track, from: target)
        Divider()
        Button(role: .destructive) { session.clearAutomation(trackID: track.id, target: target) } label: {
            Label("Clear this lane", systemImage: "xmark.circle")
        }
        .disabled(lanePoints.isEmpty)
    }
}

/// Copy Curve To ›: the lane's curve onto another parameter of the track (scaled to its range),
/// the same as Shift-clicking that parameter in the lane's parameter menu.
struct AutomationCopyMenu: View {
    let track: Track
    let from: AutomationTarget
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let placed = session.project.isImmersivePlaced(track.id)
        let others = session.automationTargets(track).filter { $0 != from && (placed || !$0.isImmersive) }
        Menu {
            ForEach(Array(others.enumerated()), id: \.offset) { _, t in
                Button(session.automationLabel(t, in: track) + (track.lane(for: t) != nil ? "  •" : "")) {
                    session.copyAutomation(trackID: track.id, from: from, to: t)
                }
            }
        } label: {
            Label("Copy Curve To", systemImage: "plus.square.on.square")
        }
        .disabled(track.lane(for: from)?.points.isEmpty ?? true)
    }
}
