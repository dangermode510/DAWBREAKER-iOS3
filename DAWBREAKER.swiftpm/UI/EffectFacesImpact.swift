// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - IMPACT's face (acid yellow)
//
// Header (the status line gives the crossovers and AUTO GAIN's correction) · the screen: one
// column per band (LOW, MID, HIGH, their ranges under them) with the gain it is giving now, from
// −18 to +18 dB around a centre line, and AUTO GAIN's correction beside them · CROSSOVER (LOW X,
// HIGH X, LENGTH) right of the screen · a plate per band with its ATTACK and SUSTAIN · PUNCH,
// SATURATE (amount, DRIVE) and OUTPUT (AUTO GAIN key, MIX, OUTPUT). Follows the shell's palette
// and theme; the screen is dark glass.

extension FaceAccent {
    /// Acid yellow: no other stock plug-in uses it.
    static let impact = FaceAccent(light: Color(red: 0.46, green: 0.50, blue: 0.0), dark: Color(red: 0.92, green: 1.0, blue: 0.30))
}

extension InstrumentFaces {
    @MainActor static func impact(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .impact) { ImpactFace(instance: i) })
    }
}

private struct ImpactFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("IMPACT", "Three-band transient shaper", status: status())
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                ImpactScreen(instance: instance)
                plate("CROSSOVER", [("im.xlow", nil), ("im.xhigh", nil), ("im.length", nil)]).frame(width: 300)
            }
            .frame(height: 210)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                ForEach(0..<3, id: \.self) { b in
                    plate(Impact.bands[b], [(ImpactFace.attackIDs[b], "ATTACK"), (ImpactFace.sustainIDs[b], "SUSTAIN")], size: 78)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                plate("PUNCH", [("im.punch", nil)]).frame(width: 170)
                plate("SATURATE", [("im.sat", "AMOUNT"), ("im.drive", nil)])
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .center, spacing: 6) {
                        FaceLatch("im.auto", title: "AUTO GAIN", width: 110, height: 44)
                        KitFaceKnob("im.mix", size: 62, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("im.output", size: 56, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
    }

    static let attackIDs = ["im.lowAtk", "im.midAtk", "im.highAtk"]
    static let sustainIDs = ["im.lowSus", "im.midSus", "im.highSus"]

    private func plate(_ title: String, _ knobs: [(String, String?)], size: CGFloat = 62) -> some View {
        FacePlate(title, titleSize: 15, padding: 8) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(knobs, id: \.0) { k in
                    KitFaceKnob(k.0, size: size, label: k.1, top: true, labelSize: 10).frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The crossovers as they sound (HIGH X held an octave above LOW X), then AUTO GAIN.
    private func status() -> String {
        let (lo, hi) = Impact.crossovers(low: face.value("im.xlow"), high: face.value("im.xhigh"))
        let x = "\(ParameterDisplay.hz(lo)) · \(ParameterDisplay.hz(hi))"
        return x + "  ·  " + (face.on("im.auto") ? "AUTO GAIN ON" : "AUTO GAIN OFF")
    }
}

/// Each band's gain now and AUTO GAIN's correction.
private struct ImpactScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    /// Held here: only the screen redraws as the hits come.
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<4, step: 0.1))
    }

    var body: some View {
        let m = meters.values
        let (lo, hi) = Impact.crossovers(low: face.value("im.xlow"), high: face.value("im.xhigh"))
        let ranges = ["< " + ParameterDisplay.hz(lo), ParameterDisplay.hz(lo) + " – " + ParameterDisplay.hz(hi), "> " + ParameterDisplay.hz(hi)]
        let auto = m.count > Impact.Meter.auto ? Double(m[Impact.Meter.auto]) : 0
        let autoOn = face.on("im.auto")
        let color = accent
        FaceScreen(glow: 0.12) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let range = Double(Impact.range)
                let top: CGFloat = 26, bottom = size.height - 34
                let mid = (top + bottom) / 2
                let columns = size.width - 110
                func y(_ db: Double) -> CGFloat { mid - CGFloat(min(max(db / range, -1), 1)) * (bottom - top) / 2 }
                // Grid: 0, ±9, ±18 dB.
                for db in [-18.0, -9, 0, 9, 18] {
                    var g = Path(); g.move(to: CGPoint(x: 16, y: y(db))); g.addLine(to: CGPoint(x: columns, y: y(db)))
                    ctx.stroke(g, with: .color(ink.opacity(db == 0 ? 0.45 : 0.12)), lineWidth: 1)
                    ctx.draw(Text(String(format: "%+.0f", db)).font(.system(size: 9, weight: .semibold)).monospacedDigit().foregroundColor(ink.opacity(0.45)),
                             at: CGPoint(x: columns + 6, y: y(db)), anchor: .leading)
                }
                // One column per band.
                let w = (columns - 16) / 3
                for b in 0..<3 {
                    let db = m.count > Impact.Meter.bands + b ? Double(m[Impact.Meter.bands + b]) : 0
                    let cx = 16 + w * (CGFloat(b) + 0.5)
                    let rect = CGRect(x: cx - w * 0.28, y: min(y(db), mid), width: w * 0.56, height: max(2, abs(y(db) - mid)))
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color.opacity(db >= 0 ? 0.95 : 0.55)))
                    ctx.draw(Text(Impact.bands[b]).font(.system(size: 11, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.8)),
                             at: CGPoint(x: cx, y: 12), anchor: .center)
                    ctx.draw(Text(ranges[b]).font(.system(size: 9.5, weight: .semibold)).monospacedDigit().foregroundColor(ink.opacity(0.5)),
                             at: CGPoint(x: cx, y: bottom + 12), anchor: .center)
                    ctx.draw(Text(String(format: "%+.1f", db)).font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundColor(ink),
                             at: CGPoint(x: cx, y: bottom + 24), anchor: .center)
                }
                // AUTO GAIN's correction.
                let ax = size.width - 40
                ctx.draw(Text("AUTO").font(.system(size: 10, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(autoOn ? 0.8 : 0.4)),
                         at: CGPoint(x: ax, y: 12), anchor: .center)
                let autoY = mid - CGFloat(min(max(auto / 12, -1), 1)) * (bottom - top) / 2
                ctx.fill(Path(roundedRect: CGRect(x: ax - 5, y: min(autoY, mid), width: 10, height: max(2, abs(autoY - mid))), cornerRadius: 3),
                         with: .color(autoOn ? color.opacity(0.8) : ink.opacity(0.2)))
                ctx.draw(Text(autoOn ? String(format: "%+.1f", auto) : "OFF").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundColor(ink.opacity(autoOn ? 1 : 0.45)),
                         at: CGPoint(x: ax, y: bottom + 24), anchor: .center)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Band gains")
    }
}
