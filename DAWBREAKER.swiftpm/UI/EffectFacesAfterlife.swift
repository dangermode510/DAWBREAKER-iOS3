// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - AFTERLIFE's face (ivory gold)
//
// Header (DECAY SHAPE keys; the status line gives the decay time and what is working) · the
// screen: the tail's outline over time (PRE-DELAY's gap, then the fall DECAY sets, bent by DECAY
// SHAPE and SHAPE TIME), SHIMMER's climb as rising steps, the wet's level now as a bar, and a
// held line while FREEZE holds. Right of the screen: a large FREEZE key with SHAPE TIME under it.
// Under it: SPACE (PRE-DELAY, SIZE, DECAY, DIFFUSION), SHIMMER (amount, PITCH keys), REVERSE
// (amount, LENGTH) · MOTION (MODULATION, RATE), TONE (LOW CUT, HIGH CUT), OUTPUT (WIDTH, MIX,
// OUTPUT). Follows the shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Ivory gold: no other stock plug-in uses it.
    static let afterlife = FaceAccent(light: Color(red: 0.56, green: 0.46, blue: 0.10), dark: Color(red: 1.0, green: 0.92, blue: 0.66))
}

extension InstrumentFaces {
    @MainActor static func afterlife(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .afterlife) { AfterlifeFace(instance: i) })
    }
}

private struct AfterlifeFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("AFTERLIFE", "Shimmer · reverse · freeze · decay shaping", status: status(), lamp: face.on("al.freeze")) {
                FaceKeys("al.shape", height: 30, fontSize: 10.5, look: .solid).frame(width: 340)
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                AfterlifeScreen(instance: instance)
                VStack(spacing: KitFaceLayout.gap) {
                    FaceLatch("al.freeze", title: "FREEZE", width: 150, height: 96)
                    KitFaceKnob("al.shapeTime", size: 66, top: true, labelSize: 10.5)
                        .opacity(face.index("al.shape") == 0 ? 0.42 : 1)
                }
                .frame(width: 160)
            }
            .frame(height: 250)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                plate("SPACE", ["al.predelay", "al.size", "al.decay", "al.diffusion"])
                FacePlate("SHIMMER", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        KitFaceKnob("al.shimmer", size: 62, top: true, labelSize: 10)
                        FaceKeys("al.shimmerPitch", height: 24, fontSize: 9.5, look: .solid)
                            .opacity(face.value("al.shimmer") > 0 ? 1 : 0.42)
                    }
                }
                .frame(width: 300)
                plate("REVERSE", ["al.reverse", "al.reverseLen"]).frame(width: 190)
            }
            .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                plate("MOTION", ["al.mod", "al.modRate"])
                plate("TONE", ["al.lowcut", "al.highcut"])
                plate("OUTPUT", ["al.width", "al.mix", "al.output"])
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func plate(_ title: String, _ ids: [String]) -> some View {
        FacePlate(title, titleSize: 15, padding: 8) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(ids, id: \.self) { id in
                    KitFaceKnob(id, size: 62, top: true, labelSize: 10).frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The decay, then what is working.
    private func status() -> String {
        var what: [String] = []
        if face.on("al.freeze") { what.append("FROZEN") }
        if face.value("al.shimmer") > 0 {
            let names = Afterlife.shimmerSteps
            what.append("SHIMMER " + names[min(max(face.index("al.shimmerPitch"), 0), names.count - 1)])
        }
        if face.value("al.reverse") > 0 { what.append("REVERSE") }
        let shape = Afterlife.shapes[min(max(face.index("al.shape"), 0), Afterlife.shapes.count - 1)]
        if shape != Afterlife.shapes[0] { what.append(shape) }
        let decay = ParameterDisplay.seconds(face.value("al.decay"))
        return "DECAY \(decay)  ·  " + (what.isEmpty ? "NATURAL" : what.joined(separator: " · "))
    }
}

/// The tail's outline, SHIMMER's climb, the wet's level and FREEZE.
private struct AfterlifeScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    /// Held here: only the screen redraws as the tail moves.
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 0.05))
    }

    var body: some View {
        let m = meters.values
        let level = m.count > Afterlife.Meter.level ? Double(m[Afterlife.Meter.level]) : -120
        let frozen = m.count > Afterlife.Meter.frozen ? Double(m[Afterlife.Meter.frozen]) : 0
        let pre = face.value("al.predelay") / 1000, decay = max(face.value("al.decay"), 0.05)
        let shape = face.index("al.shape"), shapeTime = face.value("al.shapeTime") / 1000
        let shimmer = face.value("al.shimmer") / 100
        let up = Afterlife.shimmerSemitones[min(max(face.index("al.shimmerPitch"), 0), Afterlife.shimmerSemitones.count - 1)] > 0
        let color = accent
        FaceScreen(glow: Float(0.08 + 0.4 * frozen)) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let r = CGRect(x: 18, y: 30, width: size.width - 70, height: size.height - 52)
                // The time axis spans PRE-DELAY plus 1.2× DECAY (at least a second).
                let span = max(1, pre + decay * 1.2)
                func x(_ t: Double) -> CGFloat { r.minX + CGFloat(min(max(t / span, 0), 1)) * r.width }
                func y(_ db: Double) -> CGFloat { r.minY + CGFloat(min(max(-db / 72, 0), 1)) * r.height }
                for db in stride(from: 0.0, through: -72, by: -24) {
                    var g = Path(); g.move(to: CGPoint(x: r.minX, y: y(db))); g.addLine(to: CGPoint(x: r.maxX, y: y(db)))
                    ctx.stroke(g, with: .color(ink.opacity(0.12)), lineWidth: 1)
                    ctx.draw(Text(String(format: "%.0f", db)).font(.system(size: 9, weight: .semibold)).monospacedDigit().foregroundColor(ink.opacity(0.45)),
                             at: CGPoint(x: r.maxX + 6, y: y(db)), anchor: .leading)
                }
                // The tail: silent until PRE-DELAY, then 60 dB over DECAY, bent by the shape.
                var tail = Path()
                tail.move(to: CGPoint(x: r.minX, y: r.maxY))
                tail.addLine(to: CGPoint(x: x(pre), y: r.maxY))
                let steps = 120
                for k in 0...steps {
                    let t = Double(k) / Double(steps) * (span - pre)
                    var db = frozen > 0.5 ? 0 : -60 * t / decay
                    switch shape {
                    case 1: if t > shapeTime { db -= min(72, (t - shapeTime) / 0.03 * 12) }        // GATED
                    case 2: db += 20 * log10(max(min(t / max(shapeTime, 0.01), 1), 0.0002))       // SWELL
                    case 3: if t < shapeTime { db -= 18 * (1 - t / max(shapeTime, 0.01)) }        // DUCKED
                    default: break
                    }
                    tail.addLine(to: CGPoint(x: x(pre + t), y: y(db)))
                }
                tail.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                tail.closeSubpath()
                ctx.fill(tail, with: .color(color.opacity(0.18)))
                ctx.stroke(tail, with: .color(color.opacity(0.9)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                // SHIMMER: steps climbing (or falling) along the tail, one per pass.
                if shimmer > 0 {
                    let count = 6
                    for k in 1...count {
                        let t = pre + Double(k) / Double(count + 1) * decay
                        let cy = y(-60 * (t - pre) / decay) - 10
                        var a = Path()
                        a.move(to: CGPoint(x: x(t) - 5, y: cy + (up ? 3 : -3)))
                        a.addLine(to: CGPoint(x: x(t), y: cy + (up ? -3 : 3)))
                        a.addLine(to: CGPoint(x: x(t) + 5, y: cy + (up ? 3 : -3)))
                        ctx.stroke(a, with: .color(ink.opacity(0.35 + 0.6 * shimmer)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    }
                }
                // The wet's level now.
                let bar = CGRect(x: r.maxX + 34, y: r.minY, width: 8, height: r.height)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(ink.opacity(0.12)))
                let top = y(min(max(level, -72), 0))
                ctx.fill(Path(roundedRect: CGRect(x: bar.minX, y: top, width: bar.width, height: bar.maxY - top), cornerRadius: 4), with: .color(color))
                ctx.draw(Text(frozen > 0.5 ? "FROZEN" : "TAIL").font(.system(size: 11, weight: .heavy)).kerning(1.4)
                            .foregroundColor(frozen > 0.5 ? color : ink.opacity(0.6)),
                         at: CGPoint(x: r.minX, y: 14), anchor: .leading)
                ctx.draw(Text(ParameterDisplay.seconds(span)).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundColor(ink.opacity(0.5)),
                         at: CGPoint(x: r.maxX, y: 14), anchor: .trailing)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(frozen > 0.5 ? "Reverb tail, frozen" : String(format: "Reverb tail, level %.0f dB", level))
    }
}
