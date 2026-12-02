// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SUPER SAMPLER's face (deep cyan)
//
// Header: ORDER (which of RATE, BITS and DRIVE comes first), QUALITY, GAIN MATCH; the status line
// gives the effective rate, the bit depth and the latency at the session's rate.
// The screen: the live output spectrum; the PRE and POST filter curves exactly as the DSP runs
// them (SuperSampler.filterResponseDB, measured against the DSP by tools/supersampler); the
// effective rate's Nyquist line (everything right of it is what the rate can no longer hold)
// and the anti-alias corner. Drag the RATE line to set the rate.
// Below, one plate per stage, each with its own on/off latch: RATE, BITS, FILTERS (pre and
// post), DRIVE, and OUTPUT (input, noise, mix, output). A stage that is off is drawn dimmed and
// costs no CPU. Follows the shell's palette and theme; the screen is dark glass in every theme.

extension FaceAccent {
    /// Deep cyan: no other stock plug-in uses it.
    static let superSampler = FaceAccent(light: Color(red: 0.00, green: 0.47, blue: 0.62), dark: Color(red: 0.10, green: 0.80, blue: 0.95))
}

extension InstrumentFaces {
    @MainActor static func superSampler(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .superSampler, design: CGSize(width: 1020, height: 760)) { SuperSamplerFace(instance: i) })
    }
}

private struct SuperSamplerFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SUPER SAMPLER", "Resampler · bitcrusher · filters · drive", status: status, lamp: face.on("ss.rs.on") || face.on("ss.bc.on") || face.on("ss.drv.on")) {
                HStack(spacing: 10) {
                    FaceSelector("ss.order", width: 200, height: 40, arrows: true, fontSize: 10.5)
                    FaceKeys("ss.quality", height: 30, fontSize: 10.5, look: .solid).frame(width: 210)
                    FaceLatch("ss.match", title: "GAIN MATCH", width: 112)
                }
            }
            SuperSamplerScreen(instance: instance)
                .frame(height: 210)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                stage("RATE", on: "ss.rs.on", width: 360) {
                    VStack(spacing: 6) {
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("ss.rate", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                            KitFaceKnob("ss.jitter", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            VStack(spacing: 4) {
                                FaceLatch("ss.aa", title: "ANTI-ALIAS", width: 104, height: 26)
                                KitFaceKnob("ss.aastr", size: 46, label: "STRENGTH", top: true, labelSize: 10).dimmed(!face.on("ss.aa"))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        FaceKeys("ss.interp", height: 26, fontSize: 10.5)
                        HStack(spacing: 6) {
                            FaceLatch("ss.recon", title: "RECONSTRUCT", width: 118, height: 26)
                            FaceKeys("ss.clock", height: 26, fontSize: 10)
                        }
                    }
                }
                stage("BITS", on: "ss.bc.on", width: 260) {
                    VStack(spacing: 6) {
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("ss.bits", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                            KitFaceKnob("ss.shape", size: 60, label: "SHAPING", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        }
                        FaceKeys("ss.quant", height: 26, fontSize: 10.5)
                        FaceKeys("ss.dither", height: 26, fontSize: 10.5)
                        FaceKeys("ss.bclink", height: 26, fontSize: 10)
                    }
                }
                stage("DRIVE", on: "ss.drv.on", width: 0) {
                    VStack(spacing: 6) {
                        FaceSelector("ss.drv.mode", width: 170, height: 40, arrows: true, fontSize: 11)
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("ss.drv.drive", size: 70, top: true, labelSize: 11).frame(maxWidth: .infinity)
                            KitFaceKnob("ss.drv.tone", size: 54, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            KitFaceKnob("ss.drv.bias", size: 54, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        }
                        FaceLatch("ss.drv.comp", title: "COMPENSATE", width: 120, height: 26)
                    }
                }
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                filter("PRE FILTER", "ss.pre")
                filter("POST FILTER", "ss.post")
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("ss.input", size: 56, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        VStack(spacing: 4) {
                            FaceLatch("ss.noise.on", title: "NOISE", width: 84, height: 26)
                            KitFaceKnob("ss.noise", size: 44, label: "LEVEL", top: true, labelSize: 10).dimmed(!face.on("ss.noise.on"))
                        }
                        .frame(maxWidth: .infinity)
                        KitFaceKnob("ss.mix", size: 56, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ss.output", size: 56, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                    FaceKeys("ss.noise.color", height: 24, fontSize: 10).dimmed(!face.on("ss.noise.on"))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// One stage's plate: its latch in the title row; dimmed (still adjustable) while off.
    @ViewBuilder private func stage<C: View>(_ title: String, on id: String, width: CGFloat, @ViewBuilder _ content: @escaping () -> C) -> some View {
        let plate = FacePlate(nil, titleSize: 15, padding: 8) {
            VStack(spacing: 6) {
                HStack {
                    FaceLatch(id, title: title, width: 110, height: 28)
                    Spacer(minLength: 0)
                }
                content().dimmed(!face.on(id))
            }
        }
        if width > 0 { plate.frame(width: width) } else { plate }
    }

    private func filter(_ title: String, _ prefix: String) -> some View {
        FacePlate(nil, titleSize: 15, padding: 8) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    FaceLatch(prefix + ".on", title: title, width: 130, height: 28)
                    FaceKeys(prefix + ".mode", names: ["LP", "HP", "BP"], height: 28, fontSize: 10.5)
                }
                HStack(alignment: .top, spacing: 6) {
                    KitFaceKnob(prefix + ".freq", size: 56, label: "FREQ", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob(prefix + ".res", size: 48, label: "RES", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    FaceSelector(prefix + ".slope", width: 86, height: 40, arrows: true, fontSize: 11)
                }
                .dimmed(!face.on(prefix + ".on"))
            }
        }
    }

    /// Effective rate · bits · latency at the session's rate.
    private var status: String {
        let rate = instance.sampleRate
        let ms = String(format: "%.2f ms", Double(SuperSampler.latency) / max(rate, 1) * 1000)
        var parts: [String] = []
        if face.on("ss.rs.on") {
            let hz = min(face.value("ss.rate"), face.index("ss.quality") == 0 ? rate : 2 * rate)
            parts.append(hz >= 1000 ? String(format: "%.1f kHz", hz / 1000) : String(format: "%.0f Hz", hz))
        }
        if face.on("ss.bc.on") { parts.append(String(format: "%.1f BITS", face.value("ss.bits"))) }
        if face.on("ss.drv.on") { parts.append(SuperSampler.driveModes[min(max(face.index("ss.drv.mode"), 0), SuperSampler.driveModes.count - 1)]) }
        parts.append(ms)
        return parts.joined(separator: "  ·  ")
    }
}

private extension View {
    /// A stage that is off: still there to set up, clearly not in the sound.
    func dimmed(_ off: Bool) -> some View { opacity(off ? 0.42 : 1) }
}

/// Spectrum, the two filter curves, the rate's Nyquist line (drag it) and the anti-alias corner.
private struct SuperSamplerScreen: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @State private var dragging = false

    var body: some View {
        let color = accent
        let rate = instance.sampleRate
        FaceScreen(glow: face.on("ss.rs.on") ? 0.4 : 0.1) {
            GeometryReader { g in
                ZStack {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -72, strength: 0.5)
                        .padding(plotInsets(top: 24))
                    Canvas { ctx, size in
                        let r = EQPlot.rect(size, top: 24)
                        let ink = FaceGlass.ink
                        EQPlot.grid(ctx, r, hi: 12, lo: -48, marks: [12, 0, -12, -24, -36, -48], unit: "dB")
                        func y(_ db: Double) -> CGFloat { r.minY + CGFloat((12 - min(12, max(-48, db))) / 60) * r.height }
                        // PRE and POST curves, exactly as the DSP filters.
                        for (prefix, dash) in [("ss.pre", []), ("ss.post", [6, 4])] as [(String, [CGFloat])] where face.on(prefix + ".on") {
                            var p = Path()
                            for k in 0...160 {
                                let hz = 20 * pow(1000, Double(k) / 160)
                                let db = SuperSampler.filterResponseDB(mode: face.index(prefix + ".mode"), cutoff: face.value(prefix + ".freq"),
                                                                       resonance: face.value(prefix + ".res") / 100, slope: face.index(prefix + ".slope"),
                                                                       at: hz, sampleRate: rate)
                                let pt = CGPoint(x: EQPlot.x(hz, r), y: y(db))
                                if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                            }
                            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: dash))
                        }
                        // The rate: Nyquist (half the effective rate) and the anti-alias corner.
                        if face.on("ss.rs.on") {
                            let effective = min(face.value("ss.rate"), face.index("ss.quality") == 0 ? rate : 2 * rate)
                            let nyquist = effective / 2
                            if nyquist < 20_000 {
                                let x = EQPlot.x(nyquist, r)
                                ctx.fill(Path(CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height)), with: .color(Color.black.opacity(0.32)))
                                var line = Path(); line.move(to: CGPoint(x: x, y: r.minY)); line.addLine(to: CGPoint(x: x, y: r.maxY))
                                ctx.stroke(line, with: .color(color.opacity(dragging ? 1 : 0.85)), style: StrokeStyle(lineWidth: dragging ? 2.4 : 1.6))
                                ctx.draw(Text(String(format: "RATE %@", faceHzText(effective))).font(.system(size: 10.5, weight: .bold)).foregroundColor(ink),
                                         at: CGPoint(x: x - 5, y: r.minY + 4), anchor: .topTrailing)
                            }
                            if face.on("ss.aa") {
                                let aa = SuperSampler.antiAliasHz(rate: effective, strength: face.value("ss.aastr") / 100)
                                if aa < 20_000 {
                                    let x = EQPlot.x(aa, r)
                                    var line = Path(); line.move(to: CGPoint(x: x, y: r.minY)); line.addLine(to: CGPoint(x: x, y: r.maxY))
                                    ctx.stroke(line, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                    ctx.draw(Text("AA").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.85)),
                                             at: CGPoint(x: x + 4, y: r.maxY - 6), anchor: .bottomLeading)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Output spectrum with the filter curves and the sample rate line")
    }

    /// Drag the RATE line (the Nyquist line sits at half the rate).
    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation), face.on("ss.rs.on") else { return }
                let r = EQPlot.rect(size, top: 24)
                if !dragging {
                    let nyquist = face.value("ss.rate") / 2
                    guard abs(EQPlot.x(min(nyquist, 20_000), r) - g.startLocation.x) < 30 else { return }
                    dragging = true
                    face.begin()
                }
                face.set("ss.rate", min(SuperSampler.maxRate, max(SuperSampler.minRate, 2 * EQPlot.hz(g.location.x, r))))
            }
            .onEnded { step in
                guard pressGate.end(step.startLocation) else { return }
                if dragging { face.end() }
                dragging = false
            }
    }
}
