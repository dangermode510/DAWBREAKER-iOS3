// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PULSE's face (electric coral)
//
// Header (TRIGGER keys; the status line gives the cycle and the lanes on) · the curve screen: lane
// tabs (VOLUME, PAN, FILTER, PITCH) along its top, the picked lane's curve large with its points
// and bend handles, the other lanes that are on as faint lines, and the cycle's place as a moving
// line. Drag a point to move it, drag a round handle to bend its segment, press anywhere else to
// add a point there (and drag it), double-tap a point to remove it; any edit makes the lane DRAWN.
// One drag is one undo step. Right of the screen: CYCLE (SYNC, RATE or HZ, MODE). Under it: one
// plate per lane (ON, SHAPE, its controls), then TRIGGER (THRESHOLD, SMOOTH) and OUTPUT (MIX,
// OUTPUT). Follows the shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Electric coral: no other stock plug-in uses it.
    static let pulse = FaceAccent(light: Color(red: 0.78, green: 0.20, blue: 0.30), dark: Color(red: 1.0, green: 0.48, blue: 0.56))
}

extension InstrumentFaces {
    @MainActor static func pulse(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .pulse) { PulseFace(instance: i) })
    }
}

private struct PulseFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @State private var lane = 0

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("PULSE", "Drawable rhythmic modulation", status: status()) {
                FaceKeys("pu.trigger", height: 30, fontSize: 10.5, look: .solid).frame(width: 380)
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                PulseCurveScreen(instance: instance, lane: $lane)
                FacePlate("CYCLE", titleSize: 15, padding: 8) {
                    VStack(spacing: 8) {
                        FaceLatch("pu.sync", title: "SYNC", width: 120, height: 30)
                        if face.on("pu.sync") {
                            FaceMenu("pu.rate", width: 120) { Pulse.rates[min(max($0, 0), Pulse.rates.count - 1)] }
                        } else {
                            KitFaceKnob("pu.hz", size: 58, top: true, labelSize: 10)
                        }
                        FaceKeys("pu.mode", height: 26, fontSize: 10, look: .solid)
                            .opacity(face.index("pu.trigger") == 0 ? 0.42 : 1)
                    }
                }
                .frame(width: 190)
            }
            .frame(height: 290)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                lanePlate(0) { KitFaceKnob("pu.volDepth", size: 58, label: "DEPTH", top: true, labelSize: 10) }
                lanePlate(1) { KitFaceKnob("pu.panDepth", size: 58, label: "DEPTH", top: true, labelSize: 10) }
                lanePlate(2) {
                    VStack(spacing: 4) {
                        FaceKeys("pu.filterType", names: ["LP", "HP", "BP"], height: 22, fontSize: 9.5, look: .solid)
                        HStack(alignment: .top, spacing: 2) {
                            KitFaceKnob("pu.filterLow", size: 44, top: true, labelSize: 9.5)
                            KitFaceKnob("pu.filterHigh", size: 44, top: true, labelSize: 9.5)
                            KitFaceKnob("pu.reso", size: 44, label: "RESO", top: true, labelSize: 9.5)
                        }
                    }
                }
                .frame(width: 250)
                lanePlate(3) { KitFaceKnob("pu.pitchDepth", size: 58, label: "DEPTH", top: true, labelSize: 10) }
            }
            .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("TRIGGER", titleSize: 15, padding: 8) {
                    HStack(alignment: .center, spacing: 6) {
                        if let slot = instance.slotInstanceID {
                            PulseKeyMenu(instance: instance, slot: slot)
                                .opacity(face.index("pu.trigger") == 3 ? 1 : 0.42)
                        }
                        KitFaceKnob("pu.threshold", size: 56, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            .opacity([1, 3].contains(face.index("pu.trigger")) ? 1 : 0.42)
                        KitFaceKnob("pu.smooth", size: 56, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("pu.mix", size: 60, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("pu.output", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 112)
        }
    }

    /// A lane's plate: its ON key and SHAPE menu, then its own controls (dimmed while off). Tapping
    /// the plate's title shows its curve on the screen.
    private func lanePlate<C: View>(_ k: Int, @ViewBuilder _ controls: @escaping () -> C) -> some View {
        FacePlate(Pulse.lanes[k], titleSize: 14, padding: 7) {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    FaceLatch(Pulse.laneOnIDs[k], title: "ON", width: 44, height: 24)
                    FaceMenu(Pulse.laneShapeIDs[k], width: 92) { Pulse.shapeNames[min(max($0, 0), Pulse.shapeNames.count - 1)] }
                }
                controls().opacity(face.on(Pulse.laneOnIDs[k]) ? 1 : 0.42)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { lane = k }
    }

    private func status() -> String {
        let trigger = Pulse.triggers[min(max(face.index("pu.trigger"), 0), Pulse.triggers.count - 1)]
        let cycle = face.on("pu.sync") ? Pulse.rates[min(max(face.index("pu.rate"), 0), Pulse.rates.count - 1)]
                                       : ParameterDisplay.hz(face.value("pu.hz"))
        let on = (0..<4).filter { face.on(Pulse.laneOnIDs[$0]) }.map { Pulse.lanes[$0] }
        return "\(trigger) · \(cycle)  ·  " + (on.isEmpty ? "NO LANE ON" : on.joined(separator: " · "))
    }
}

/// The picked lane's curve, editable, with the cycle's place.
private struct PulseCurveScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    @StateObject private var meters: FaceMeterRow
    let instance: KitInstance
    @Binding var lane: Int
    /// The drag in progress: what it holds and the curve it is editing.
    @State private var grabbed: PulseCurveEdit.Grab?
    @State private var editing: Pulse.Curve?
    /// A drag needs a real press: a two-finger trackpad scroll over the screen never grabs a point.
    @State private var pressGate = PressGate()

    init(instance: KitInstance, lane: Binding<Int>) {
        self.instance = instance
        _lane = lane
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<6, step: 0.02))
    }

    static let tabHeight: CGFloat = 30

    var body: some View {
        let model = face.model
        let curve = editing ?? PulseWork.curve(model, lane: lane)
        let m = meters.values
        let phase = m.count > Pulse.Meter.phase ? Double(m[Pulse.Meter.phase]) : 0
        let color = accent
        FaceScreen(glow: 0.12) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { k in
                        Button { lane = k } label: {
                            Text(Pulse.lanes[k]).font(.system(size: 11, weight: .heavy)).kerning(1.2)
                                .foregroundColor(lane == k ? color : FaceGlass.ink.opacity(face.on(Pulse.laneOnIDs[k]) ? 0.75 : 0.4))
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(Capsule().fill(lane == k ? color.opacity(0.16) : .clear))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(lane == k ? .isSelected : [])
                    }
                    Spacer()
                    Text(Pulse.shapeNames[min(max(face.index(Pulse.laneShapeIDs[lane]), 0), Pulse.shapeNames.count - 1)])
                        .font(.system(size: 10.5, weight: .bold)).foregroundColor(FaceGlass.ink.opacity(0.55))
                }
                .padding(.horizontal, 10)
                .frame(height: PulseCurveScreen.tabHeight)
                GeometryReader { geo in
                    let r = CGRect(origin: .zero, size: geo.size).insetBy(dx: 14, dy: 12)
                    Canvas { ctx, _ in
                        let ink = FaceGlass.ink
                        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + CGFloat(x) * r.width, y: r.maxY - CGFloat(y) * r.height) }
                        // Grid: quarters of the cycle, the middle line.
                        for k in 0...4 {
                            var g = Path(); g.move(to: pt(Double(k) / 4, 0)); g.addLine(to: pt(Double(k) / 4, 1))
                            ctx.stroke(g, with: .color(ink.opacity(k % 4 == 0 ? 0.3 : 0.12)), lineWidth: 1)
                        }
                        var midLine = Path(); midLine.move(to: pt(0, 0.5)); midLine.addLine(to: pt(1, 0.5))
                        ctx.stroke(midLine, with: .color(ink.opacity(0.12)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        // The other lanes that are on, faint.
                        for k in 0..<4 where k != lane && face.on(Pulse.laneOnIDs[k]) {
                            ctx.stroke(path(PulseWork.curve(model, lane: k), pt), with: .color(ink.opacity(0.22)), lineWidth: 1.2)
                        }
                        // The picked lane.
                        let line = path(curve, pt)
                        var fill = line; fill.addLine(to: pt(1, 0)); fill.addLine(to: pt(0, 0)); fill.closeSubpath()
                        ctx.fill(fill, with: .color(color.opacity(0.14)))
                        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                        // Bend handles (rings) and points (dots).
                        for k in 0..<(curve.count - 1) where curve.x[k + 1] > curve.x[k] {
                            let (hx, hy) = PulseCurveEdit.handle(curve, k)
                            let c = pt(hx, hy)
                            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)), with: .color(ink.opacity(0.55)), lineWidth: 1.4)
                        }
                        for k in 0..<curve.count {
                            let c = pt(curve.x[k], curve.y[k])
                            let held = grabbed == .point(k)
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - (held ? 7 : 5.5), y: c.y - (held ? 7 : 5.5), width: held ? 14 : 11, height: held ? 14 : 11)),
                                     with: .color(color))
                        }
                        // The cycle's place.
                        var play = Path(); play.move(to: pt(phase, 0)); play.addLine(to: pt(phase, 1))
                        ctx.stroke(play, with: .color(ink.opacity(0.7)), lineWidth: 1.5)
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(r))
                    .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { e in remove(at: e.location, r) })
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(Pulse.lanes[lane]) curve")
    }

    private func path(_ c: Pulse.Curve, _ pt: (Double, Double) -> CGPoint) -> Path {
        var p = Path()
        p.move(to: pt(c.x[0], c.y[0]))
        for k in 0..<(c.count - 1) {
            if c.x[k + 1] > c.x[k] {
                p.addQuadCurve(to: pt(c.x[k + 1], c.y[k + 1]), control: pt(c.cx[k], c.cy[k]))
            } else {
                p.addLine(to: pt(c.x[k + 1], c.y[k + 1]))
            }
        }
        return p
    }

    private func unit(_ p: CGPoint, _ r: CGRect) -> (Double, Double) {
        (Double((p.x - r.minX) / max(r.width, 1)), Double((r.maxY - p.y) / max(r.height, 1)))
    }

    /// Press: pick up a point or a bend, or add a point there; move with the finger 1:1; let go:
    /// one undo step.
    private func drag(_ r: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let model = face.model
                let at = unit(g.location, r)
                if editing == nil {
                    var c = PulseWork.curve(model, lane: lane)
                    let reach = (Double(22 / max(r.width, 1)), Double(22 / max(r.height, 1)))
                    let start = unit(g.startLocation, r)
                    var grab = PulseCurveEdit.grab(c, at: start, reach: reach)
                    if grab == nil, let k = PulseCurveEdit.add(&c, x: start.0) { grab = .point(k) }
                    guard let grab else { return }
                    model.beginGesture()
                    editing = c; grabbed = grab
                }
                guard var c = editing, let grab = grabbed else { return }
                PulseCurveEdit.move(&c, grab, to: at)
                editing = c
                PulseCurveEdit.save(model, lane: lane, c, label: "Draw \(Pulse.lanes[lane].capitalized) Curve")
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if editing != nil { face.model.endGesture() }
                editing = nil; grabbed = nil
            }
    }

    private func remove(at p: CGPoint, _ r: CGRect) {
        let model = face.model
        var c = PulseWork.curve(model, lane: lane)
        let reach = (Double(22 / max(r.width, 1)), Double(22 / max(r.height, 1)))
        guard case .point(let k)? = PulseCurveEdit.grab(c, at: unit(p, r), reach: reach), k > 0, k < c.count - 1 else { return }
        PulseCurveEdit.remove(&c, k)
        PulseCurveEdit.save(model, lane: lane, c, label: "Remove Curve Point")
    }
}

/// The sidechain key's source (SIDECHAIN trigger), with a lamp while the key sounds.
private struct PulseKeyMenu: View {
    @StateObject private var meters: FaceMeterRow
    let slot: UUID

    init(instance: KitInstance, slot: UUID) {
        self.slot = slot
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, Pulse.Meter.keyLive..<(Pulse.Meter.keyLive + 1), step: 0.5))
    }

    var body: some View {
        let m = meters.values
        SidechainKeyMenu(instanceID: slot, keyLive: (m.last ?? 0) > 0.5)
    }
}
