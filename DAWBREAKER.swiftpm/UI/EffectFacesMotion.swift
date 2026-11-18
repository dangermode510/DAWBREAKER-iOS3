// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Faces: BLAST RADIUS (gold), SHRAPNEL (steel blue), DETONATOR (blast orange)
//
// BLAST RADIUS: the screen: 20 Hz–20 kHz split at the three crossovers (drag a line to move it);
// each band draws its stereo field as a fan that opens with WIDTH (a line at 0 %, a quarter
// circle at 100 %, a half circle at 200 %) over the live spectrum, with its correlation and
// level written under it (red when the correlation goes under 0) · one plate per band (WIDTH,
// GAIN, SOLO) and the crossovers and OUTPUT.
// SHRAPNEL: the screen: the level of every frequency now (56 bands) over the live spectrum, the
// band (lit, following the sweep) and THRESHOLD as a line (drag it up and down; drag sideways to
// move CENTER) · BAND, GATE, MOTION and MIX plates.
// DETONATOR: four lanes of 16 steps (FILTER, DRIVE, PAN, GATE): draw the steps by dragging across
// them (one undo per stroke); the step playing is lit; each lane has ON, LENGTH, RATE and GLIDE
// beside it · FILTER TYPE, RESONANCE, FILTER DEPTH, DRIVE MAX, MIX, OUTPUT under them.

extension FaceAccent {
    static let blastRadius = FaceAccent(light: Color(red: 0.62, green: 0.48, blue: 0.0), dark: Color(red: 1.0, green: 0.86, blue: 0.24))
    static let shrapnel = FaceAccent(light: Color(red: 0.24, green: 0.36, blue: 0.62), dark: Color(red: 0.68, green: 0.78, blue: 1.0))
    static let detonator = FaceAccent(light: Color(red: 0.78, green: 0.22, blue: 0.04), dark: Color(red: 1.0, green: 0.38, blue: 0.14))
}

extension InstrumentFaces {
    @MainActor static func blastRadius(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .blastRadius) { BlastRadiusFace(instance: i) })
    }
    @MainActor static func shrapnel(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .shrapnel) { ShrapnelFace(instance: i) })
    }
    @MainActor static func detonator(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .detonator) { DetonatorFace(instance: i) })
    }
}

// MARK: BLAST RADIUS

private struct BlastRadiusFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<12, step: 0.01))
    }

    var body: some View {
        let soloed = (1...4).contains { face.on("blast.solo\($0)") }
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("BLAST RADIUS", "Multiband stereo imager", status: soloed ? "SOLO: ONLY THE LIT BANDS PLAY" : "WIDTH SET PER BAND") {
                EmptyView()
            }
            BlastRadiusScreen(instance: instance, meters: meters.values)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                ForEach(1...4, id: \.self) { b in
                    FacePlate(BlastRadius.names[b - 1], titleSize: 15, padding: 9) {
                        VStack(spacing: 6) {
                            HStack(alignment: .top, spacing: 6) {
                                KitFaceKnob("blast.width\(b)", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                                KitFaceKnob("blast.gain\(b)", size: 52, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            }
                            FaceLatch("blast.solo\(b)", title: "SOLO", width: 84, height: 28)
                        }
                    }
                }
                FacePlate("SPLIT", titleSize: 15, padding: 9) {
                    VStack(spacing: 4) {
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("blast.x1", size: 44, label: "1", top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("blast.x2", size: 44, label: "2", top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("blast.x3", size: 44, label: "3", top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                        KitFaceKnob("blast.output", size: 44, top: true, labelSize: 10)
                    }
                }
                .frame(width: 190)
            }
            .frame(height: 210)
        }
    }
}

private struct BlastRadiusScreen: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let meters: [Float]
    @State private var dragging: String?

    var body: some View {
        let xs = BlastRadius.crossovers(face.value("blast.x1"), face.value("blast.x2"), face.value("blast.x3"))
        let edges = [20.0, xs.0, xs.1, xs.2, 20_000]
        let color = accent
        FaceScreen(glow: 0.3) {
            GeometryReader { g in
                ZStack {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -72, strength: 0.35)
                        .padding(plotInsets(top: 30))
                    Canvas { ctx, size in
                        let r = EQPlot.rect(size, top: 30)
                        let ink = FaceGlass.ink
                        EQPlot.grid(ctx, r, hi: 0, lo: -72, marks: [], unit: "dB")
                        for b in 0..<4 {
                            let x0 = EQPlot.x(edges[b], r), x1 = EQPlot.x(edges[b + 1], r)
                            let mid = (x0 + x1) / 2
                            let width = face.value("blast.width\(b + 1)") / 100
                            let solo = face.on("blast.solo\(b + 1)")
                            // The fan: half its opening each side of straight up (0 % a line, 200 % flat).
                            let base = CGPoint(x: mid, y: r.maxY - 14)
                            let reach = min((x1 - x0) * 0.46, r.height * 0.62)
                            let half = 45 * width
                            var fan = Path()
                            fan.move(to: base)
                            fan.addArc(center: base, radius: reach, startAngle: .degrees(-90 - half), endAngle: .degrees(-90 + half), clockwise: false)
                            fan.closeSubpath()
                            let shade = solo ? 0.55 : 0.32
                            ctx.fill(fan, with: .color(color.opacity(width < 0.01 ? 0 : shade)))
                            ctx.stroke(fan, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                            let corr = meters.count > b ? meters[b] : 1
                            let level = meters.count > 4 + b ? meters[4 + b] : -120
                            let text = String(format: "%d %%  ·  %@%.2f", Int((width * 100).rounded()), corr < 0 ? "−" : "+", abs(corr))
                            ctx.draw(Text(text).font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundColor(corr < 0 ? Hardware.ledRed : ink),
                                     at: CGPoint(x: mid, y: r.maxY - 2), anchor: .bottom)
                            ctx.draw(Text(BlastRadius.names[b]).font(.system(size: 11, weight: .heavy)).foregroundColor(color),
                                     at: CGPoint(x: mid, y: r.minY + 4), anchor: .top)
                            if level > -119 {
                                ctx.draw(Text(String(format: "%.0f dB", level).replacingOccurrences(of: "-", with: "−")).font(.system(size: 10, weight: .semibold))
                                            .monospacedDigit().foregroundColor(ink.opacity(0.7)), at: CGPoint(x: mid, y: r.minY + 20), anchor: .top)
                            }
                        }
                        for (k, hz) in [xs.0, xs.1, xs.2].enumerated() {
                            let x = EQPlot.x(hz, r)
                            var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                            let held = dragging == "blast.x\(k + 1)"
                            ctx.stroke(p, with: .color(color.opacity(held ? 1 : 0.7)), style: StrokeStyle(lineWidth: held ? 2.4 : 1.4, dash: [5, 4]))
                            ctx.draw(Text(faceHzText(hz)).font(.system(size: 10.5, weight: .bold)).foregroundColor(ink),
                                     at: CGPoint(x: x, y: 14), anchor: .center)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size, xs))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Four bands, crossovers at \(faceHzText(xs.0)), \(faceHzText(xs.1)) and \(faceHzText(xs.2))")
    }

    private func drag(_ size: CGSize, _ xs: (Double, Double, Double)) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = EQPlot.rect(size, top: 30)
                if dragging == nil {
                    let d = [xs.0, xs.1, xs.2].map { abs(EQPlot.x($0, r) - g.startLocation.x) }
                    guard let best = d.indices.min(by: { d[$0] < d[$1] }), d[best] < 30 else { return }
                    dragging = "blast.x\(best + 1)"
                    face.begin()
                }
                guard let id = dragging else { return }
                face.set(id, EQPlot.hz(g.location.x, r))
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if dragging != nil { face.end() }
                dragging = nil
            }
    }
}

// MARK: SHRAPNEL

private struct ShrapnelFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(2 + Shrapnel.displayBands), step: 0.5))
    }

    var body: some View {
        let open = meters.values.count > 1 ? meters.values[1] : 0
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SHRAPNEL", "Spectral gate", status: String(format: "%.0f %% OF THE BAND OVER THRESHOLD", open * 100), lamp: open > 0.01) {
                EmptyView()
            }
            ShrapnelScreen(instance: instance, meters: meters.values)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("BAND", titleSize: 16, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("shrapnel.center", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("shrapnel.width", size: 58, top: true, format: .units(1, "oct"), labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 200)
                FacePlate("GATE", titleSize: 16, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("shrapnel.threshold", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("shrapnel.super", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shrapnel.sub", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shrapnel.outside", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("MOTION", titleSize: 16, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("shrapnel.smooth", size: 58, top: true, format: .time, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shrapnel.rate", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shrapnel.depth", size: 58, top: true, format: .units(1, "oct"), labelSize: 10).frame(maxWidth: .infinity)
                            .opacity(face.value("shrapnel.rate") > 0 ? 1 : 0.4)
                    }
                }
                .frame(width: 260)
                FacePlate("OUTPUT", titleSize: 16, padding: 9) {
                    KitFaceKnob("shrapnel.mix", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                }
                .frame(width: 110)
            }
            .frame(height: 170)
        }
    }
}

private struct ShrapnelScreen: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let meters: [Float]
    @State private var startValues: (center: Double, threshold: Double)?

    static let top = 0.0, bottom = -90.0

    var body: some View {
        let color = accent
        let centerNow = Double(meters.first ?? Float(face.value("shrapnel.center")))
        let width = face.value("shrapnel.width"), threshold = face.value("shrapnel.threshold")
        FaceScreen(glow: Float(meters.count > 1 ? meters[1] : 0)) {
            GeometryReader { g in
                ZStack {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -90, strength: 0.4)
                        .padding(plotInsets(top: 30))
                    Canvas { ctx, size in
                        let r = EQPlot.rect(size, top: 30)
                        let ink = FaceGlass.ink
                        EQPlot.grid(ctx, r, hi: Self.top, lo: Self.bottom, marks: [0, -30, -60, -90], unit: "dB")
                        func y(_ db: Double) -> CGFloat { r.minY + CGFloat((Self.top - min(max(db, Self.bottom), Self.top)) / (Self.top - Self.bottom)) * r.height }
                        // The band, following the sweep.
                        let lo = centerNow / pow(2, width / 2), hi = centerNow * pow(2, width / 2)
                        let x0 = EQPlot.x(lo, r), x1 = EQPlot.x(hi, r)
                        ctx.fill(Path(CGRect(x: x0, y: r.minY, width: max(x1 - x0, 1), height: r.height)), with: .color(color.opacity(0.12)))
                        // The level of every frequency now: over THRESHOLD in the accent, under it dim.
                        let levels = meters.count >= 2 + Shrapnel.displayBands ? Array(meters[2...]) : []
                        for (b, level) in levels.enumerated() {
                            let hz = Defuse.displayHz(b)
                            let x = EQPlot.x(hz, r)
                            let w = r.width / CGFloat(Shrapnel.displayBands) - 2
                            let top = y(Double(level))
                            guard top < r.maxY - 1 else { continue }
                            let inside = hz >= lo && hz <= hi
                            let over = Double(level) > threshold
                            ctx.fill(Path(roundedRect: CGRect(x: x - w / 2, y: top, width: w, height: r.maxY - top), cornerRadius: 2),
                                     with: .color(inside && over ? color : ink.opacity(inside ? 0.35 : 0.18)))
                        }
                        var t = Path(); t.move(to: CGPoint(x: x0, y: y(threshold))); t.addLine(to: CGPoint(x: x1, y: y(threshold)))
                        ctx.stroke(t, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        ctx.stroke(t, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        ctx.draw(Text("THRESHOLD \(Int(threshold.rounded())) dB".replacingOccurrences(of: "-", with: "−")).font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(ink), at: CGPoint(x: min(x1 + 6, r.maxX - 4), y: y(threshold)), anchor: x1 + 140 < r.maxX ? .leading : .trailing)
                        ctx.draw(Text("BAND  \(faceHzText(centerNow))").font(.system(size: 11, weight: .heavy)).foregroundColor(color),
                                 at: CGPoint(x: r.minX + 4, y: 14), anchor: .leading)
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Band around \(faceHzText(centerNow)), threshold \(Int(threshold)) decibels")
    }

    /// Up and down moves THRESHOLD, sideways moves CENTER; one undo step.
    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = EQPlot.rect(size, top: 30)
                if startValues == nil {
                    startValues = (face.value("shrapnel.center"), face.value("shrapnel.threshold"))
                    face.begin()
                }
                guard let s = startValues else { return }
                let dB = -Double(g.translation.height / r.height) * (Self.top - Self.bottom)
                face.set("shrapnel.threshold", s.threshold + dB)
                let startX = EQPlot.x(s.center, r)
                face.set("shrapnel.center", EQPlot.hz(startX + g.translation.width, r))
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if startValues != nil { face.end() }
                startValues = nil
            }
    }
}

// MARK: DETONATOR

private struct DetonatorFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<8, step: 1))
    }

    var body: some View {
        let lanes = (0..<4).filter { face.on("det.\(Detonator.laneIDs[$0]).on") }.map { Detonator.lanes[$0] }
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("DETONATOR", "Step effects", status: lanes.isEmpty ? "EVERY LANE OFF" : lanes.joined(separator: " · ")) {
                EmptyView()
            }
            VStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { lane in
                    DetonatorLane(lane: lane, playing: meters.values.count > lane ? Int(meters.values[lane]) : -1)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("FILTER", titleSize: 15, padding: 9) {
                    HStack(alignment: .center, spacing: 8) {
                        FaceKeys("det.filtertype", height: 30, fontSize: 11, look: .solid).frame(width: 190)
                        KitFaceKnob("det.resonance", size: 50, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("det.depth", size: 50, label: "DEPTH", top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("DRIVE", titleSize: 15, padding: 9) {
                    KitFaceKnob("det.drivemax", size: 50, label: "MAX", top: true, labelSize: 10).frame(maxWidth: .infinity)
                }
                .frame(width: 110)
                FacePlate("OUTPUT", titleSize: 15, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("det.mix", size: 50, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("det.output", size: 50, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 190)
            }
            .frame(height: 118)
        }
    }
}

/// One lane: its controls, then its 16 steps (drag across them to draw).
private struct DetonatorLane: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let lane: Int
    let playing: Int

    var body: some View {
        let id = Detonator.laneIDs[lane]
        let on = face.on("det.\(id).on")
        FacePlate(nil, padding: 8, fit: false) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    FaceLatch("det.\(id).on", title: Detonator.lanes[lane], width: 92, height: 28)
                    HStack(spacing: 4) {
                        FaceMenu("det.\(id).length", width: 44) { "\($0)" }
                        FaceMenu("det.\(id).rate", width: 70) { Detonator.rates[min(max($0, 0), Detonator.rates.count - 1)] }
                    }
                }
                .frame(width: 128)
                KitFaceKnob("det.\(id).glide", size: 40, top: true, labelSize: 9)
                    .frame(width: 58)
                DetonatorSteps(lane: lane, playing: on ? playing : -1)
                    .opacity(on ? 1 : 0.45)
            }
        }
    }
}

private struct DetonatorSteps: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let lane: Int
    let playing: Int
    @State private var drawing = false

    private var bipolar: Bool { lane == 2 }

    var body: some View {
        let length = min(max(face.index(Detonator.ixLength(lane)), 1), Detonator.steps)
        let values = (0..<Detonator.steps).map { face.value(Detonator.stepID(lane, $0)) / 100 }
        let color = accent
        FaceScreen(corner: 8, glow: 0) {
            GeometryReader { g in
                Canvas { ctx, size in
                    let ink = FaceGlass.ink
                    let w = size.width / CGFloat(Detonator.steps)
                    let mid = size.height / 2
                    for s in 0..<Detonator.steps {
                        let x = CGFloat(s) * w
                        let inUse = s < length
                        let v = values[s]
                        let rect: CGRect
                        if bipolar {
                            let h = CGFloat(abs(v)) * (size.height / 2 - 4)
                            rect = CGRect(x: x + 2, y: v >= 0 ? mid - h : mid, width: w - 4, height: max(h, 1.5))
                        } else {
                            let h = CGFloat(v) * (size.height - 8)
                            rect = CGRect(x: x + 2, y: size.height - 4 - h, width: w - 4, height: max(h, 1.5))
                        }
                        let lit = s == playing
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3),
                                 with: .color(inUse ? (lit ? color : color.opacity(0.55)) : ink.opacity(0.14)))
                        if lit { ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 4), with: .color(color.opacity(0.5)), lineWidth: 3) }
                        if s % 4 == 0 && s > 0 {
                            var p = Path(); p.move(to: CGPoint(x: x, y: 2)); p.addLine(to: CGPoint(x: x, y: size.height - 2))
                            ctx.stroke(p, with: .color(ink.opacity(0.16)), lineWidth: 1)
                        }
                    }
                    if bipolar {
                        var p = Path(); p.move(to: CGPoint(x: 0, y: mid)); p.addLine(to: CGPoint(x: size.width, y: mid))
                        ctx.stroke(p, with: .color(ink.opacity(0.25)), lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .gesture(draw(g.size))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Detonator.lanes[lane]) steps")
        .accessibilityValue(values.prefix(length).map { "\(Int(($0 * 100).rounded()))" }.joined(separator: ", "))
    }

    /// Each point the drag passes sets the step under it (one undo step for the stroke).
    private func draw(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                if !drawing { drawing = true; face.begin() }
                let s = min(max(Int(g.location.x / max(size.width, 1) * CGFloat(Detonator.steps)), 0), Detonator.steps - 1)
                let y = min(max(g.location.y / max(size.height, 1), 0), 1)
                let v = bipolar ? (0.5 - Double(y)) * 200 : (1 - Double(y)) * 100
                face.set(Detonator.stepID(lane, s), v)
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if drawing { face.end() }
                drawing = false
            }
    }
}

extension Detonator {
    /// A lane's LENGTH id (the face reads it by name).
    static func ixLength(_ lane: Int) -> String { "det.\(laneIDs[lane]).length" }
}
