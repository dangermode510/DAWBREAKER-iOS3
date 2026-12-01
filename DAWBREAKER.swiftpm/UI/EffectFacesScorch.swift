// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SCORCH's face (ember)
//
// Header · the screen: the sound's spectrum split into its four bands by the three crossovers
// (dashed, dragged sideways), each band showing its curve (what goes in across, what comes out
// up, the straight line faint behind it) bent as far as its DRIVE takes it, lit by how much it
// adds now, and its TYPE · DRIVE · added harmonics under it · one plate per band (DRIVE, TYPE
// keys, LEVEL, SOLO) · SPLIT (the three crossovers, MIX, OUTPUT). Follows the shell's palette
// and theme; the screen is dark glass.

extension FaceAccent {
    /// Ember: a hot red-orange no other stock plug-in uses.
    static let scorch = FaceAccent(light: Color(red: 0.72, green: 0.20, blue: 0.08), dark: Color(red: 1.0, green: 0.48, blue: 0.30))
}

extension InstrumentFaces {
    @MainActor static func scorch(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .scorch) { ScorchFace(instance: i) })
    }
}

private struct ScorchFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<8, step: 0.2))
    }

    var body: some View {
        let soloed = (1...4).contains { face.on("scorch.solo\($0)") }
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SCORCH", "Multiband saturation", status: soloed ? "SOLO: ONLY THE LIT BANDS PLAY" : "A CURVE PER BAND") {
                EmptyView()
            }
            ScorchScreen(instance: instance, meters: meters.values)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                ForEach(1...4, id: \.self) { b in
                    FacePlate(Scorch.names[b - 1], titleSize: 15, padding: 9) {
                        VStack(spacing: 6) {
                            FaceKeys("scorch.type\(b)", height: 26, fontSize: 9.5, look: .solid)
                            HStack(alignment: .top, spacing: 6) {
                                KitFaceKnob("scorch.drive\(b)", size: 64, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                                KitFaceKnob("scorch.level\(b)", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            }
                            FaceLatch("scorch.solo\(b)", title: "SOLO", width: 84, height: 26)
                        }
                    }
                }
                FacePlate("SPLIT", titleSize: 15, padding: 9) {
                    VStack(spacing: 4) {
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("scorch.x1", size: 42, label: "1", top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("scorch.x2", size: 42, label: "2", top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("scorch.x3", size: 42, label: "3", top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("scorch.mix", size: 46, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("scorch.output", size: 46, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: 190)
            }
            .frame(height: 236)
        }
    }
}

private struct ScorchScreen: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let meters: [Float]
    @State private var dragging: String?

    var body: some View {
        let xs = Scorch.crossovers(face.value("scorch.x1"), face.value("scorch.x2"), face.value("scorch.x3"))
        let edges = [20.0, xs.0, xs.1, xs.2, 20_000]
        let color = accent
        FaceScreen(glow: 0.3) {
            GeometryReader { g in
                ZStack {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -72, strength: 0.3)
                        .padding(plotInsets(top: 30))
                    Canvas { ctx, size in
                        let r = EQPlot.rect(size, top: 30)
                        let ink = FaceGlass.ink
                        EQPlot.grid(ctx, r, hi: 0, lo: -72, marks: [], unit: "dB")
                        for b in 0..<4 {
                            let x0 = EQPlot.x(edges[b], r), x1 = EQPlot.x(edges[b + 1], r)
                            let type = min(max(face.index("scorch.type\(b + 1)"), 0), 3)
                            let drive = face.value("scorch.drive\(b + 1)")
                            let added = meters.count > b ? Double(meters[b]) : 0
                            let solo = face.on("scorch.solo\(b + 1)")
                            // The band's curve in a square centred in its slot.
                            let side = max(16, min((x1 - x0) - 16, r.height - 58))
                            let box = CGRect(x: (x0 + x1) / 2 - side / 2, y: r.minY + 26, width: side, height: side)
                            ctx.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(ink.opacity(solo ? 0.4 : 0.14)), lineWidth: 1)
                            var straight = Path()
                            straight.move(to: CGPoint(x: box.minX, y: box.maxY)); straight.addLine(to: CGPoint(x: box.maxX, y: box.minY))
                            ctx.stroke(straight, with: .color(ink.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            let g = pow(10, drive / 20), m = Scorch.makeUp(type, drive: g)
                            var curve = Path()
                            for k in 0...64 {
                                let x = -1 + 2 * Double(k) / 64                    // the box spans ±12 dBFS both ways
                                let y = max(-1, min(1, m * Scorch.curve(type, g * 0.25 * x) / 0.25))
                                let p = CGPoint(x: box.minX + CGFloat((x + 1) / 2) * box.width, y: box.maxY - CGFloat((y + 1) / 2) * box.height)
                                if k == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                            }
                            let lit = min(1, 0.45 + added / 40)
                            ctx.stroke(curve, with: .color(color.opacity(lit)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            ctx.draw(Text(Scorch.names[b]).font(.system(size: 11, weight: .heavy)).foregroundColor(color),
                                     at: CGPoint(x: (x0 + x1) / 2, y: r.minY + 6), anchor: .top)
                            let text = String(format: "%@ · %.0f dB · %.1f %%", Scorch.types[type], drive, added)
                            ctx.draw(Text(text).font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundColor(ink),
                                     at: CGPoint(x: (x0 + x1) / 2, y: r.maxY - 4), anchor: .bottom)
                        }
                        for (k, hz) in [xs.0, xs.1, xs.2].enumerated() {
                            let x = EQPlot.x(hz, r)
                            var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                            let held = dragging == "scorch.x\(k + 1)"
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

    /// Dragging near a crossover line moves it (one undo step per drag).
    private func drag(_ size: CGSize, _ xs: (Double, Double, Double)) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = EQPlot.rect(size, top: 30)
                if dragging == nil {
                    let d = [xs.0, xs.1, xs.2].map { abs(EQPlot.x($0, r) - g.startLocation.x) }
                    guard let best = d.indices.min(by: { d[$0] < d[$1] }), d[best] < 30 else { return }
                    dragging = "scorch.x\(best + 1)"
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
