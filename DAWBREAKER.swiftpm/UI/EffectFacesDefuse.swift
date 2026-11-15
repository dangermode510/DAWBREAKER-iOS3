// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - DEFUSE's face (acid lime)
//
// Header (CHANNELS keys: STEREO, L / R, MID / SIDE, MID ONLY, SIDE ONLY; DELTA; the status line
// gives the delay at the session's sample rate and the deepest cut right now) · the screen: the
// live spectrum of what comes out, with what DEFUSE is taking out hanging from the top on 56 bands
// (0 to 20 dB, 60 times a second, each band held and given back at 30 dB/s), the FOCUS range lit
// (outside it dimmed; drag either edge to move FOCUS LOW / HIGH), the LOW and HIGH WEIGHT written
// at its ends · DETECT (DEPTH, SHARPNESS, SELECTIVITY), TIMING (ATTACK, RELEASE), FOCUS (LOW,
// HIGH, LOW WEIGHT, HIGH WEIGHT) and MIX. Follows the shell's palette and theme like every stock
// face (Classic, Spatial, Precision Dark); the screen is dark glass in every theme.

extension FaceAccent {
    /// Acid lime: no other stock plug-in uses it.
    static let defuse = FaceAccent(light: Color(red: 0.38, green: 0.62, blue: 0.04), dark: Color(red: 0.70, green: 0.95, blue: 0.25))
}

extension InstrumentFaces {
    @MainActor static func defuse(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .defuse) { DefuseFace(instance: i) })
    }
}

private struct DefuseFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(Defuse.displayBands + 1), step: 0.1))
    }

    var body: some View {
        let cuts = meters.values
        let deepest = cuts.indices.contains(Defuse.Meter.deepest) ? cuts[Defuse.Meter.deepest] : 0
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("DEFUSE", "Resonance suppressor", status: status(deepest), lamp: deepest > 0.2) {
                HStack(spacing: 10) {
                    FaceKeys("defuse.mode", height: 30, fontSize: 10.5, look: .solid).frame(width: 420)
                    FaceLatch("defuse.delta", title: "DELTA", width: 92)
                }
            }
            DefuseScreen(instance: instance, cuts: cuts)
                .frame(height: 300)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("DETECT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("defuse.depth", size: 92, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("defuse.sharp", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("defuse.select", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 330)
                FacePlate("TIMING", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("defuse.attack", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("defuse.release", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 200)
                FacePlate("FOCUS", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("defuse.low", size: 62, label: "LOW", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("defuse.high", size: 62, label: "HIGH", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("defuse.lowweight", size: 62, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("defuse.highweight", size: 62, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    KitFaceKnob("defuse.mix", size: 80, top: true, labelSize: 11).frame(maxWidth: .infinity)
                }
                .frame(width: 130)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// The delay at the session's rate, then what it is doing.
    private func status(_ deepest: Float) -> String {
        let rate = instance.sampleRate
        let delay = String(format: "%.0f ms", Double(Defuse.latency(sampleRate: rate)) / rate * 1000)
        let what = face.on("defuse.delta") ? "DELTA: HEARING WHAT IS TAKEN OUT" : (deepest > 0.2 ? String(format: "CUTTING %.1f dB", deepest) : "LISTENING")
        return "\(delay)  ·  \(what)"
    }
}

/// The output spectrum, the cut hanging from the top, the FOCUS range (drag its edges).
private struct DefuseScreen: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let cuts: [Float]
    @State private var dragging: String?

    /// The cut's scale: 0 dB at the top of the glass to 20 dB (DEPTH's whole range).
    static let cutRange: Double = 20

    var body: some View {
        let low = face.value("defuse.low"), high = face.value("defuse.high")
        let lowWeight = face.value("defuse.lowweight"), highWeight = face.value("defuse.highweight")
        let color = accent
        let bands = Array(cuts.prefix(Defuse.displayBands))
        let deepest = bands.max() ?? 0
        FaceScreen(glow: min(1, deepest / 12)) {
            GeometryReader { g in
                ZStack {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -72, strength: 0.55)
                        .padding(plotInsets(top: 30))
                    Canvas { ctx, size in
                        let r = EQPlot.rect(size, top: 30)
                        let ink = FaceGlass.ink
                        EQPlot.grid(ctx, r, hi: 0, lo: -DefuseScreen.cutRange, marks: [0, -5, -10, -15, -20], unit: "dB")
                        // Outside FOCUS: dimmed.
                        let xLo = EQPlot.x(min(low, high), r), xHi = EQPlot.x(max(low, high), r)
                        let shade = Color.black.opacity(0.38)
                        if xLo > r.minX { ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: xLo - r.minX, height: r.height)), with: .color(shade)) }
                        if xHi < r.maxX { ctx.fill(Path(CGRect(x: xHi, y: r.minY, width: r.maxX - xHi, height: r.height)), with: .color(shade)) }
                        // What is taken out: a filled curve hanging from the top.
                        if bands.count == Defuse.displayBands {
                            var area = Path(), line = Path()
                            area.move(to: CGPoint(x: r.minX, y: r.minY))
                            for b in 0..<Defuse.displayBands {
                                let x = EQPlot.x(Defuse.displayHz(b), r)
                                let y = r.minY + CGFloat(min(Double(bands[b]) / DefuseScreen.cutRange, 1)) * r.height
                                area.addLine(to: CGPoint(x: x, y: y))
                                if b == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                            }
                            area.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                            area.closeSubpath()
                            ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.7), color.opacity(0.18)]),
                                                                 startPoint: CGPoint(x: 0, y: r.minY),
                                                                 endPoint: CGPoint(x: 0, y: r.minY + r.height * 0.6)))
                            ctx.stroke(line, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
                            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        }
                        // FOCUS edges (drag them) with the weights written beside them.
                        let edges: [(id: String, x: CGFloat, weight: Double, leading: Bool)] = [("defuse.low", xLo, lowWeight, true), ("defuse.high", xHi, highWeight, false)]
                        for (id, x, weight, leading) in edges {
                            var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                            let held = dragging == id
                            ctx.stroke(p, with: .color(color.opacity(held ? 1 : 0.75)), style: StrokeStyle(lineWidth: held ? 2.2 : 1.4, dash: [5, 4]))
                            let label = "\(faceHzText(face.value(id)))  ·  \(Int(weight.rounded())) %"
                            ctx.draw(Text(label).font(.system(size: 10.5, weight: .bold)).foregroundColor(ink),
                                     at: CGPoint(x: x + (leading ? 5 : -5), y: r.maxY - 8), anchor: leading ? .bottomLeading : .bottomTrailing)
                        }
                        ctx.draw(Text("TAKEN OUT").font(.system(size: 11, weight: .heavy)).foregroundColor(color),
                                 at: CGPoint(x: r.minX + 4, y: 14), anchor: .leading)
                        ctx.draw(Text(String(format: "DEEPEST %.1f dB", deepest)).font(.system(size: 11, weight: .bold)).monospacedDigit()
                                    .foregroundColor(ink), at: CGPoint(x: r.maxX - 4, y: 14), anchor: .trailing)
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size, low: low, high: high))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Spectrum and the cut, deepest %.1f decibels", deepest))
    }

    private func drag(_ size: CGSize, low: Double, high: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = EQPlot.rect(size, top: 30)
                if dragging == nil {
                    let dLo = abs(EQPlot.x(low, r) - g.startLocation.x), dHi = abs(EQPlot.x(high, r) - g.startLocation.x)
                    guard min(dLo, dHi) < 30 else { return }
                    dragging = dLo <= dHi ? "defuse.low" : "defuse.high"
                    face.begin()
                }
                guard let id = dragging else { return }
                face.set(id, EQPlot.hz(g.location.x, r))
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                if dragging != nil { face.end() }
                dragging = nil
            }
    }
}
