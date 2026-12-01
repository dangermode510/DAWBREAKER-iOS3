// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SPECTRAL PRESS's face (pale mint)
//
// Header (DIRECTION keys; the status line says how much it moves the sound now) · the screen:
// twenty bands from 40 Hz to 16 kHz, the sound in each as a faint column, the threshold (with
// TILT) as a dashed line, FOCUS's range lit, and each band's change in the accent (hanging from
// the top when pressed down, rising from the bottom when lifted up) · PRESS (THRESHOLD, TILT,
// RATIO, RANGE) · TIME (ATTACK, RELEASE, SMOOTHING) · FOCUS (LOW, HIGH, STEREO keys) · OUTPUT
// (DELTA, MIX, OUTPUT). Follows the shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Pale mint: a light spring green no other stock plug-in uses.
    static let spectralPress = FaceAccent(light: Color(red: 0.24, green: 0.52, blue: 0.20), dark: Color(red: 0.72, green: 1.0, blue: 0.65))
}

extension InstrumentFaces {
    @MainActor static func spectralPress(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .spectralPress) { SpectralPressFace(instance: i) })
    }
}

private struct SpectralPressFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<41, step: 0.5))
    }

    var body: some View {
        let m = meters.values
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SPECTRAL PRESS", "A compressor for every frequency", status: status(m)) {
                FaceKeys("sp.mode", height: 30, fontSize: 10.5, look: .solid).frame(width: 180)
            }
            SpectralPressScreen(meters: m, threshold: face.value("sp.threshold"), tilt: face.value("sp.tilt"),
                                low: face.value("sp.low"), high: face.value("sp.high"), up: face.index("sp.mode") == 1)
                .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("PRESS", titleSize: 15, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("sp.threshold", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("sp.ratio", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("sp.range", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("sp.tilt", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                FacePlate("TIME", titleSize: 15, padding: 9) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("sp.attack", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("sp.release", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("sp.smooth", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                FacePlate("FOCUS", titleSize: 15, padding: 9) {
                    VStack(spacing: 6) {
                        FaceKeys("sp.stereo", height: 26, fontSize: 9.5, look: .solid)
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("sp.low", size: 50, label: "LOW", top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("sp.high", size: 50, label: "HIGH", top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: 230)
                FacePlate("OUTPUT", titleSize: 15, padding: 9) {
                    VStack(spacing: 6) {
                        FaceLatch("sp.delta", width: 150, height: 26)
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("sp.mix", size: 50, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("sp.output", size: 50, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: 180)
            }
            .frame(height: 190)
        }
    }

    private func status(_ m: [Float]) -> String {
        let change = m.count > SpectralPress.Meter.overall ? m[SpectralPress.Meter.overall] : 0
        let up = face.index("sp.mode") == 1
        let what = up ? "LIFTING THE QUIET FREQUENCIES" : "PRESSING THE LOUD FREQUENCIES"
        return what + String(format: "  ·  %+.1f dB NOW", change)
    }
}

/// Twenty bands: the sound (faint), the threshold (dashed, tilted), FOCUS lit, and each band's change.
private struct SpectralPressScreen: View {
    @Environment(\.faceAccent) private var accent
    let meters: [Float]
    let threshold: Double, tilt: Double, low: Double, high: Double
    let up: Bool

    var body: some View {
        let color = accent
        let m = meters
        FaceScreen(glow: 0.2) {
            Canvas { ctx, size in
                let r = EQPlot.rect(size, top: 30)
                let ink = FaceGlass.ink
                EQPlot.grid(ctx, r, hi: 0, lo: -96, marks: [], unit: "dB")
                func y(_ db: Double) -> CGFloat { r.minY + CGFloat(min(max(-db / 96, 0), 1)) * r.height }
                // FOCUS: the pressed range, lit.
                let fx0 = EQPlot.x(min(low, high), r), fx1 = EQPlot.x(max(low, high), r)
                ctx.fill(Path(CGRect(x: fx0, y: r.minY, width: max(0, fx1 - fx0), height: r.height)), with: .color(color.opacity(0.06)))
                let bands = SpectralPress.displayBands
                for d in 0..<bands {
                    let lo = 40 * pow(400, Double(d) / Double(bands)), hi = 40 * pow(400, Double(d + 1) / Double(bands))
                    let x0 = EQPlot.x(lo, r) + 1, x1 = EQPlot.x(hi, r) - 1
                    let input = m.count > SpectralPress.Meter.input + d ? Double(m[SpectralPress.Meter.input + d]) : -120
                    let change = m.count > SpectralPress.Meter.change + d ? Double(m[SpectralPress.Meter.change + d]) : 0
                    let top = y(input)
                    if top < r.maxY { ctx.fill(Path(CGRect(x: x0, y: top, width: x1 - x0, height: r.maxY - top)), with: .color(ink.opacity(0.12))) }
                    // The change: 1 dB per 2 % of the height (to 30 dB); cuts hang, lifts rise.
                    let depth = CGFloat(min(abs(change) / 30, 1)) * r.height * 0.6
                    guard depth > 0.5 else { continue }
                    let bar = change < 0 ? CGRect(x: x0, y: r.minY, width: x1 - x0, height: depth)
                                         : CGRect(x: x0, y: r.maxY - depth, width: x1 - x0, height: depth)
                    ctx.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(color.opacity(0.75)))
                }
                // The threshold across the range.
                var line = Path()
                for i in 0...48 {
                    let hz = 20 * pow(1000, Double(i) / 48)
                    let pt = CGPoint(x: EQPlot.x(hz, r), y: y(SpectralPress.threshold(threshold, tilt: tilt, hz: hz)))
                    if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                ctx.stroke(line, with: .color(ink.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, dash: [5, 4]))
                ctx.draw(Text(up ? "LIFTED" : "PRESSED").font(.system(size: 11, weight: .heavy)).kerning(1.2).foregroundColor(color),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
                ctx.draw(Text("- - THRESHOLD").font(.system(size: 11, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.8)),
                         at: CGPoint(x: size.width - 14, y: 14), anchor: .trailing)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Changing the sound by %.1f dB now", meters.count > SpectralPress.Meter.overall ? meters[SpectralPress.Meter.overall] : 0))
    }
}
