// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Automation lanes (Tracks Area, automation view on)
//
// Under each track: a header cell with the lane's target (VOLUME, PAN, SEND A, any module
// knob…) and the track's mode (OFF / READ / TOUCH / LATCH / WRITE / TRIM), and a lane drawing the curve over the
// timeline. The tools follow the piano roll (Model/Automation.swift › AutomationLaneTool):
// - Pointer: click / Shift-click points to select; drag on empty space for a drag-select box
//   (Shift-drag adds to the selection; past the edge the view scrolls); click on empty space
//   clears the selection. A click never adds or deletes a point.
// - Pencil (picked in the Tracks area's pie, or ⌘ held): click on empty space adds a point,
//   drag draws, click on a point removes it.
// With either, drag a point to move the selection with it (Shift-drag or ⌥-drag copies: Shift
// still down when the drag ends); Delete removes the selection; right-click for the lane's menu
// (UI/Trackpad.swift). The editor's lane uses the Tracks area's tool: it is the same track's
// automation, and the editor's own pie has no Pencil. Shift-click another parameter in the lane's parameter menu copies the curve
// onto it (Model/CopyDrag.swift). TOUCH, LATCH, WRITE and TRIM write whatever you touch on the
// mixer or a module while the transport plays (Model/Session+AutomationWrite.swift).
//
// Bezier curves: every segment between two points has a small diamond handle on the curve,
// halfway along it. Drag the handle up or down to bend the segment (convex or concave, a
// quadratic bezier, Engine/AudioGraph.swift › AutomationCurve); double-click it to make the
// segment straight again. The lane menu's Shape › makes the selected points' segments Straight,
// Exponential, Logarithmic or an S-Curve (an S's handle sets how steep it is). Playback follows
// the curve exactly as drawn.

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
                // The track's mode: OFF, READ, or one of the four that write (lit red).
                let mode = track.automationMode
                Menu {
                    ForEach(AutomationMode.allCases, id: \.self) { m in
                        Button { session.setAutomationMode(track.id, m) } label: {
                            if mode == m { MenuCheckedLabel(m.rawValue) } else { Text(m.rawValue) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(mode.rawValue).font(Hardware.label(8)).kerning(1)
                        Image(systemName: "chevron.down").font(.system(size: 6, weight: .bold))
                    }
                    .foregroundStyle(mode == .off ? Hardware.textSecondary : Hardware.onAccent)
                    .padding(.horizontal, 6).frame(minWidth: 64, minHeight: 18)
                    .background(RoundedRectangle(cornerRadius: 3).fill(mode.records ? Hardware.ledRed : (mode == .read ? Hardware.accent : Hardware.rail)))
                }
                .accessibilityLabel("Automation mode, \(mode.rawValue)")
            }
            .padding(.leading, 6)
            Spacer(minLength: 0)
        }
        .background(Hardware.panel.opacity(0.7))
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }
}

/// What an automation lane's drag-select needs from the view it scrolls with (the Tracks area,
/// the audio editor): the song beat at the visible left edge, how wide the view is on screen,
/// and how to scroll it `dx` points sideways.
struct AutomationLaneScroll {
    var visibleBeat: () -> Double
    var visibleWidth: () -> Double
    var scroll: (Double) -> Void
}

struct AutomationLaneView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let width: CGFloat
    /// The beat at the lane's x 0 (the Tracks area draws a page wider than the screen).
    let startBeat: Double
    let pointsPerBeat: Double
    let edge: AutomationLaneScroll
    @EnvironmentObject var session: Session
    @Environment(\.gestureShieldLayer) private var shieldLayer
    /// This lane's name in the Intelligent Cursor's claims.
    @State private var cursorSource = "automation." + UUID().uuidString

    /// What the one pointer / finger is doing in the lane (UI/Trackpad.swift has the rules).
    private enum LaneDrag {
        case none
        /// Down on a point: `originals` are the points it carries (the lane's selection when the
        /// point is in it); `copy` = the copy key (Shift / ⌥) is down now, so the drawing shows
        /// outlines instead of moving the points; `wasSelected` = the point was already picked.
        case point(grab: AutomationPoint, originals: [AutomationPoint], copy: Bool, wasSelected: Bool)
        /// Down on a segment's curve handle: the drag bends the segment that starts at `from`.
        case bend(from: AutomationPoint, rising: Bool)
        /// Down on empty lane: what a click or a drag does depends on the tool.
        case empty(AutomationLaneTool)
        /// Pencil drawing: the last beat written.
        case draw(last: Double)
        /// Pointer drag-select box (the box itself is `band`).
        case band
        /// Taken over by a two-finger scroll / zoom: nothing more until the touch ends.
        case done
    }
    @State private var drag: LaneDrag = .none
    /// The Pointer's drag-select box while it is out.
    @State private var band: AutomationBand? = nil
    /// The last click on a curve handle (a second one within 0.35 s straightens the segment).
    @State private var lastHandleTap: (UUID, TimeInterval)? = nil
    /// Shift-drag: where the copies will land (beats, value), drawn as outlines until release.
    @State private var copyOffset: (beat: Double, value: Double)? = nil
    /// The last step of a point drag (the drawing follows Shift going down or up mid-drag).
    @State private var lastPointDrag: (h: CGFloat, translation: CGSize)? = nil
    /// Pencil hover over empty lane: the point a tap would add (snapped beat, value).
    @State private var pencilGhost: AutomationGhost? = nil

    private var target: AutomationTarget { session.shownAutomationTarget(track.id) }
    private var range: ClosedRange<Double> { target.range(in: track) }
    private var lane: AutomationLane? { track.lane(for: target) }
    /// The tool a click or touch uses here now: the Tracks area's (⌘ held = its alternate).
    private var tool: AutomationLaneTool { AutomationLaneTool(session.activeTool(.tracks)) }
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
        case .vca(let g): return session.project.mixGroups.first { $0.id == g }?.vcaDecibels ?? 0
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

    /// One bent stretch of the line (a quadratic bezier, AutomationCurve.control).
    private static func addBend(_ path: inout Path, from start: CGPoint, to end: CGPoint, curve: Double) {
        let c = AutomationCurve.control(curve)
        path.addQuadCurve(to: end, control: CGPoint(x: start.x + CGFloat(c.x) * (end.x - start.x), y: start.y + CGFloat(c.y) * (end.y - start.y)))
    }

    /// Where the handle of the segment from `a` to `b` sits on screen (on the curve, halfway).
    private func handlePoint(_ a: AutomationPoint, _ b: AutomationPoint, _ h: CGFloat) -> CGPoint {
        let f = AutomationCurve.handle(a.playCurve)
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
                        let start = CGPoint(x: x(a.beat), y: y(a.value, h))
                        if a.curve == 0 {
                            path.addLine(to: end)
                        } else if a.sCurve {
                            // An S: two mirrored half-bends meeting in the segment's middle.
                            let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                            Self.addBend(&path, from: start, to: mid, curve: -abs(a.curve))
                            Self.addBend(&path, from: mid, to: end, curve: abs(a.curve))
                        } else {
                            Self.addBend(&path, from: start, to: end, curve: a.curve)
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
                // Pencil hover: where a tap would add its point, outlined until the tap.
                if let g = pencilGhost, case .none = drag {
                    let r = CGRect(x: x(g.beat) - 5, y: y(g.value, h) - 5, width: 10, height: 10)
                    ctx.stroke(Path(ellipseIn: r), with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                }
                // The Pointer's drag-select box.
                if let b = band {
                    let x0 = x(b.startBeat), x1 = x(b.endBeat(pointsPerBeat: pointsPerBeat))
                    let y0 = y(b.startValue, h), y1 = y(b.fingerValue, h)
                    let r = CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: max(1, abs(y1 - y0)))
                    ctx.fill(Path(r), with: .color(Hardware.textPrimary.opacity(0.08)))
                    ctx.stroke(Path(r), with: .color(Hardware.textPrimary.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                ctx.draw(Text(target.shortLabel).font(.system(size: ShellType.floor, weight: .semibold, design: .monospaced)).foregroundColor(Hardware.textSecondary),
                         at: CGPoint(x: 30, y: 8))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in guard pressGate.admit(g.startLocation) else { return }; changed(g, pts, h) }
                .onEnded { g in guard pressGate.end(g.startLocation) else { return }; ended(g, pts, h) })
            .onReceive(session.copyKey.$held) { _ in
                if let last = lastPointDrag { stepPoints(translation: last.translation, h: last.h) }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                cursorHover(phase, pts, h)
                let next: AutomationGhost? = {
                    guard tool == .pencil, case .active(let p) = phase, case .none = drag,
                          point(at: p, pts, h) == nil, handle(at: p, pts, h) == nil else { return nil }
                    return AutomationGhost(beat: session.snapBeat(beat(forX: p.x)), value: value(forY: p.y, h))
                }()
                if next != pencilGhost { pencilGhost = next }
            }
            .onDisappear { CursorEngine.shared.leave(cursorSource) }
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

    /// What a press at `p` does: a point, then a curve handle, then empty lane (the tool).
    private func pressAction(at p: CGPoint, _ pts: [AutomationPoint], _ h: CGFloat) -> AutomationPointerAction {
        let onPoint = point(at: p, pts, h) != nil
        return AutomationPointerRule.action(onPoint: onPoint, onHandle: !onPoint && handle(at: p, pts, h) != nil, pencil: tool == .pencil)
    }

    /// Trackpad / mouse over the lane: the pointer shows the action a press here takes
    /// (Intelligent Cursor): a hand over a point, ↕ over a curve handle, the automation pencil
    /// over empty lane with the Pencil.
    private func cursorHover(_ phase: HoverPhase, _ pts: [AutomationPoint], _ h: CGFloat) {
        let engine = CursorEngine.shared
        let source = cursorSource
        guard !engine.quiet, case .active(let p) = phase, case .none = drag else { engine.leave(source); return }
        let view = self
        let resolve: () -> CursorKind = {
            AutomationPointerRule.cursor(view.pressAction(at: p, pts, h), copyHeld: view.session.copyHeld)
        }
        engine.claim(source, CursorClaim(kind: resolve(), level: CursorLevel.surface, layer: shieldLayer), again: resolve, live: true)
    }

    private func changed(_ g: DragGesture.Value, _ pts: [AutomationPoint], _ h: CGFloat) {
        let moved = abs(g.translation.width) > 3 || abs(g.translation.height) > 3
        // Nothing pressed = a trackpad / mouse scroll reaching this drag (PressDown): no edit.
        if twoFingers || !PressDown.isDown || PressDown.multiTouched {
            // A scroll or zoom took over: put back whatever the pointer had started.
            if case .draw = drag { session.cancelLiveEdit() }
            if case .point(_, _, let copy, _) = drag, !copy { session.cancelLiveEdit() }
            if case .bend = drag { session.cancelLiveEdit() }
            if case .band = drag { cancelBand() }
            copyOffset = nil
            lastPointDrag = nil
            drag = .done
            return
        }
        switch drag {
        case .none:
            // The action is the one the pointer shows here (AutomationPointerRule, Model/CursorRules.swift).
            switch pressAction(at: g.startLocation, pts, h) {
            case .point:
                guard let hit = point(at: g.startLocation, pts, h) else { drag = .done; return }
                let wasSelected = session.selectedAutomationPoints.contains(hit.id)
                // Shift: the point joins the selection; a plain press on an unpicked point picks it alone.
                if !wasSelected { session.selectAutomationPoint(hit.id, extend: session.shiftHeld) }
                let sel = session.selectedAutomationPoints
                let group = pts.filter { sel.contains($0.id) }
                drag = .point(grab: hit, originals: group.isEmpty ? [hit] : group, copy: false, wasSelected: wasSelected)
            case .bend:
                guard let seg = handle(at: g.startLocation, pts, h), let i = pts.firstIndex(where: { $0.id == seg.id }), i + 1 < pts.count
                else { drag = .empty(tool); return }
                drag = .bend(from: seg, rising: pts[i + 1].value >= seg.value)
            case .draw, .select:
                drag = .empty(tool)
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
        case let .empty(t):
            guard moved else { return }
            guard t.emptyDrag == .draw else { startBand(g, h); return }
            // Pencil drag on empty lane: draw. The first point goes where the drag began.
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
        case .band:
            followBand(g, h)
        case .done:
            break
        }
    }

    // MARK: Drag-select box (Pointer)

    /// Where the lane's x 0 sits from the visible left edge (the Tracks area's lanes are drawn
    /// a page wider than the screen and moved under it).
    private func screenX(_ laneX: CGFloat) -> Double {
        Double(laneX) - (edge.visibleBeat() - startBeat) * pointsPerBeat
    }

    private func startBand(_ g: DragGesture.Value, _ h: CGFloat) {
        session.select(track.id)
        band = AutomationBand(startBeat: beat(forX: g.startLocation.x), startValue: value(forY: g.startLocation.y, h),
                              fingerX: screenX(g.location.x), fingerValue: value(forY: g.location.y, h),
                              viewBeat: edge.visibleBeat(),
                              base: session.shiftHeld ? session.selectedAutomationPoints : [], pressAt: PressDown.downAt)
        drag = .band
        followBand(g, h)
    }

    /// A box step: the finger at `g.location`. At the left or right edge of what is on screen
    /// the view scrolls that way and the box keeps growing (EdgeScroller).
    private func followBand(_ g: DragGesture.Value, _ h: CGFloat) {
        guard var b = band, b.pressAt == PressDown.downAt else { cancelBand(); drag = .done; return }
        b.viewBeat = edge.visibleBeat()
        b.fingerX = screenX(g.location.x)
        b.fingerValue = value(forY: g.location.y, h)
        band = b
        applyBand()
        let edge = self.edge, ppb = pointsPerBeat
        EdgeScroller.shared.follow(finger: CGPoint(x: b.fingerX, y: Double(h) / 2), heading: b.heading(pointsPerBeat: ppb),
                                   view: CGRect(x: 0, y: 0, width: edge.visibleWidth(), height: Double(h))) { dx, _ in
            guard var b = band else { EdgeScroller.shared.stop(); return }
            edge.scroll(dx)
            b.viewBeat = edge.visibleBeat()
            band = b
            applyBand()
        }
    }

    /// Selects what the box holds (on the lane as it is now).
    private func applyBand() {
        guard let b = band else { return }
        let pts = session.project.track(track.id)?.lane(for: target)?.points ?? []
        session.setAutomationSelection(b.selection(pts, pointsPerBeat: pointsPerBeat))
    }

    /// Two fingers took over: no box, the selection as it was.
    private func cancelBand() {
        EdgeScroller.shared.stop()
        if let b = band { session.setAutomationSelection(b.base) }
        band = nil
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
            // A click. The Pencil removes the point. The Pointer: Shift-click on a point that was
            // already picked takes it out; a plain click picks it alone (never deletes it).
            if tool.pointClick == .delete {
                session.deleteAutomationPoint(trackID: track.id, target: target, pointID: grab.id)
                session.selectedAutomationPoints.remove(grab.id)
                return
            }
            if session.shiftHeld {
                if wasSelected { session.selectAutomationPoint(grab.id, extend: true) }
                return
            }
            session.selectAutomationPoint(grab.id, extend: false)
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
        case let .empty(t):
            // A click on empty lane: the Pencil adds a point; the Pointer clears the selection.
            switch t.emptyClick(hasSelection: !session.selectedAutomationPoints.isEmpty, shift: session.shiftHeld) {
            case .clearSelection:
                session.selectedAutomationPoints = []
            case .addPoint:
                if !session.selectedAutomationPoints.isEmpty { session.selectedAutomationPoints = [] }
                session.select(track.id)
                session.addAutomationPoint(trackID: track.id, target: target,
                                           beat: session.snapBeat(beat(forX: g.startLocation.x)), value: value(forY: g.startLocation.y, h))
            case .nothing:
                break
            }
        case let .draw(last):
            let b = session.snapBeat(beat(forX: g.location.x))
            session.drawAutomation(trackID: track.id, target: target, from: last, to: b, value: value(forY: g.location.y, h), commit: true)
        case .band:
            EdgeScroller.shared.stop()
            band = nil
        case .none, .done:
            break
        }
    }
}

/// The automation lane's menu (right-click, Control-click, two-finger click / tap).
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
        AutomationShapeMenu(track: track, target: target)
        Divider()
        AutomationCopyMenu(track: track, from: target)
        Divider()
        Button(role: .destructive) { session.clearAutomation(trackID: track.id, target: target) } label: {
            Label("Clear this lane", systemImage: "xmark.circle")
        }
        .disabled(lanePoints.isEmpty)
    }
}

/// Shape ›: the segments that start at the selected points become Straight, Exponential,
/// Logarithmic or an S-Curve (ticked when every selected segment already has that shape).
struct AutomationShapeMenu: View {
    let track: Track
    let target: AutomationTarget
    @EnvironmentObject var session: Session

    var body: some View {
        let picked = session.selectedAutomationPoints
        let pts = track.lane(for: target)?.sorted ?? []
        // The last point starts no segment.
        let segments = pts.dropLast().filter { picked.contains($0.id) }
        let shapes = Set(segments.map { AutomationShape.of($0) })
        Menu {
            ForEach(AutomationShape.allCases, id: \.self) { shape in
                Button { session.setAutomationShape(trackID: track.id, target: target, shape) } label: {
                    if shapes.count == 1 && shapes.first == .some(shape) { MenuCheckedLabel(shape.title) } else { Text(shape.title) }
                }
            }
        } label: {
            Label("Shape", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        }
        .disabled(segments.isEmpty)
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

/// Where a Pencil tap on an automation lane would add its point (shown while hovering).
struct AutomationGhost: Equatable {
    let beat: Double
    let value: Double
}
