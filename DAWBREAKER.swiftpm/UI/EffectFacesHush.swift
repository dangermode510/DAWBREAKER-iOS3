// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - HUSH's face (sea glass)
//
// Header (LISTEN keys; the status line says what the noise level comes from and how much is taken
// out now) · the screen: twenty bands from 40 Hz to 16 kHz, the sound in each as a faint column,
// the noise level HUSH works against as a dashed line, and what it takes out hanging from the top
// in the accent · DENOISE (DENOISE, SENSITIVITY, the NOISE keys, ADAPT) · DEREVERB (DEREVERB,
// ROOM DECAY, EARLY) · OUTPUT (SMOOTHING, OUTPUT). Follows the shell's palette and theme; the
// screen is dark glass.

extension FaceAccent {
    /// Sea glass: a pale blue-green no other stock plug-in uses.
    static let hush = FaceAccent(light: Color(red: 0.10, green: 0.50, blue: 0.48), dark: Color(red: 0.48, green: 0.92, blue: 0.84))
}

extension InstrumentFaces {
    @MainActor static func hush(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .hush) { HushFace(instance: i) })
    }
}

private struct HushFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<62, step: 0.5))
    }

    var body: some View {
        let m = meters.values
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("HUSH", "Voice clean-up · noise and room", status: status(m), lamp: m.count > 61 && m[61] > 0.5) {
                FaceKeys("hush.listen", height: 30, fontSize: 10.5, look: .solid).frame(width: 220)
            }
            HushScreen(meters: m)
                .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("DENOISE", titleSize: 15, padding: 9) {
                    VStack(spacing: 6) {
                        FaceKeys("hush.mode", height: 26, fontSize: 9.5, look: .solid)
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("hush.noise", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            KitFaceKnob("hush.sense", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("hush.adapt", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                    }
                }
                FacePlate("DEREVERB", titleSize: 15, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("hush.verb", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("hush.decay", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("hush.early", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                FacePlate("OUTPUT", titleSize: 15, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("hush.smooth", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("hush.output", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(width: 200)
            }
            .frame(height: 200)
        }
    }

    private func status(_ m: [Float]) -> String {
        let mode = face.index("hush.mode")
        let source = m.count > 61 && m[61] > 0.5 ? "LEARNING THE NOISE: PLAY IT ALONE" : mode == 0 ? "FOLLOWING THE NOISE" : "USING THE LEARNED NOISE"
        let cut = m.count > 60 ? -m[60] : 0
        return source + String(format: "  ·  %.1f dB TAKEN OUT", max(0, cut))
    }
}

/// Twenty bands: the sound (faint), the noise level (dashed), and the reduction hanging from the top.
private struct HushScreen: View {
    @Environment(\.faceAccent) private var accent
    let meters: [Float]

    var body: some View {
        let color = accent
        let m = meters
        FaceScreen(glow: 0.2) {
            Canvas { ctx, size in
                let r = EQPlot.rect(size, top: 30)
                let ink = FaceGlass.ink
                EQPlot.grid(ctx, r, hi: 0, lo: -96, marks: [], unit: "dB")
                func y(_ db: Float) -> CGFloat { r.minY + CGFloat(min(max(-Double(db) / 96, 0), 1)) * r.height }
                var noise = Path()
                for d in 0..<Hush.displayBands {
                    let lo = 40 * pow(400, Double(d) / Double(Hush.displayBands)), hi = 40 * pow(400, Double(d + 1) / Double(Hush.displayBands))
                    let x0 = EQPlot.x(lo, r) + 1, x1 = EQPlot.x(hi, r) - 1
                    let input = m.count > d ? m[Hush.Meter.input + d] : -120
                    let level = m.count > 20 + d ? m[Hush.Meter.noise + d] : -120
                    let cut = m.count > 40 + d ? m[Hush.Meter.reduction + d] : 0
                    // The sound in the band.
                    let top = y(input)
                    if top < r.maxY { ctx.fill(Path(CGRect(x: x0, y: top, width: x1 - x0, height: r.maxY - top)), with: .color(ink.opacity(0.12))) }
                    // What is taken out: hanging from the top, 1 dB per 2 % of the height (to 30 dB).
                    let depth = CGFloat(min(max(-Double(cut) / 30, 0), 1)) * r.height * 0.6
                    if depth > 0.5 {
                        ctx.fill(Path(roundedRect: CGRect(x: x0, y: r.minY, width: x1 - x0, height: depth), cornerRadius: 2), with: .color(color.opacity(0.75)))
                    }
                    let ny = y(level), mid = (x0 + x1) / 2
                    if d == 0 { noise.move(to: CGPoint(x: x0, y: ny)) }
                    noise.addLine(to: CGPoint(x: mid, y: ny))
                    if d == Hush.displayBands - 1 { noise.addLine(to: CGPoint(x: x1, y: ny)) }
                }
                ctx.stroke(noise, with: .color(ink.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, dash: [5, 4]))
                ctx.draw(Text("TAKEN OUT").font(.system(size: 11, weight: .heavy)).kerning(1.2).foregroundColor(color),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
                ctx.draw(Text("- - NOISE LEVEL").font(.system(size: 11, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.8)),
                         at: CGPoint(x: size.width - 14, y: 14), anchor: .trailing)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Taking out %.1f dB now", max(0, meters.count > 60 ? -meters[60] : 0)))
    }
}
