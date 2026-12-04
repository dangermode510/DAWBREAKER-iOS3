// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - RESONANCE's face (rose gold)
//
// Header (MODE keys; the status line names the notes' source and the voices) · the screen: a
// keyboard across the bank's range with one bar per resonator at its pitch, as tall as it rings
// now, its note named under it · NOTES right of it (ROOT, OCTAVE, then SCALE, CHORD or STRETCH
// by MODE, VOICES) · RING (DECAY, DAMPING), EXCITE (AMOUNT, TONE, TRANSIENTS), SPACE (WIDTH),
// OUTPUT (MIX, OUTPUT). Follows the shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Rose gold: no other stock plug-in uses it.
    static let resonance = FaceAccent(light: Color(red: 0.66, green: 0.36, blue: 0.24), dark: Color(red: 1.0, green: 0.76, blue: 0.62))
}

extension InstrumentFaces {
    @MainActor static func resonance(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .resonance) { ResonanceFace(instance: i) })
    }
}

private struct ResonanceFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    var body: some View {
        let mode = face.index("rs.mode")
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("RESONANCE", "Tuned resonator bank", status: status()) {
                FaceKeys("rs.mode", height: 30, fontSize: 10.5, look: .solid).frame(width: 400)
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                ResonanceScreen(instance: instance)
                FacePlate("NOTES", titleSize: 15, padding: 8) {
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            FaceMenu("rs.root", width: 64) { Resonance.roots[min(max($0, 0), 11)] }
                            FaceKeys("rs.octave", height: 26, fontSize: 10, look: .solid)
                        }
                        switch mode {
                        case 0: FaceMenu("rs.scale", width: 200) { Resonance.scaleNames[min(max($0, 0), Resonance.scaleNames.count - 1)] }
                        case 1: FaceMenu("rs.chord", width: 200) { Resonance.chords[min(max($0, 0), Resonance.chords.count - 1)] }
                        case 3: KitFaceKnob("rs.stretch", size: 52, top: true, labelSize: 10)
                        default: Text("ROOT AND ITS OVERTONES").font(.system(size: 10, weight: .bold)).foregroundColor(FaceGlass.ink.opacity(0.5))
                                .frame(height: 30)
                        }
                        FaceLatch("rs.songkey", title: "FOLLOW PROJECT KEY", width: 220)
                        KitFaceKnob("rs.voices", size: 58, top: true, labelSize: 10)
                    }
                }
                .frame(width: 250)
            }
            .frame(height: 300)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                plate("RING", ["rs.decay", "rs.damp"])
                plate("EXCITE", ["rs.amount", "rs.tone", "rs.transient"])
                plate("SPACE", ["rs.width"]).frame(width: 140)
                plate("OUTPUT", ["rs.mix", "rs.output"])
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func plate(_ title: String, _ ids: [String]) -> some View {
        FacePlate(title, titleSize: 15, padding: 8) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(ids, id: \.self) { id in
                    KitFaceKnob(id, size: 64, top: true, labelSize: 10).frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func status() -> String {
        let mode = face.index("rs.mode")
        let root = Resonance.roots[min(max(face.index("rs.root"), 0), 11)] + Resonance.octaves[min(max(face.index("rs.octave"), 0), 4)]
        let what: String
        switch mode {
        case 0: what = Resonance.scaleNames[min(max(face.index("rs.scale"), 0), Resonance.scaleNames.count - 1)]
        case 1: what = Resonance.chords[min(max(face.index("rs.chord"), 0), Resonance.chords.count - 1)]
        case 2: what = "OVERTONES"
        default: what = String(format: "STRETCHED %.0f %%", face.value("rs.stretch"))
        }
        return "\(root) \(what)  ·  \(Int(face.value("rs.voices").rounded())) VOICES"
    }
}

/// One bar per resonator on a keyboard across the bank's range.
private struct ResonanceScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<32, step: 0.02))
    }

    var body: some View {
        let m = meters.values
        let pitches = Resonance.pitches { face.value(Resonance.params[$0].spec.id.rawValue) }
        let color = accent
        FaceScreen(glow: 0.1) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let lo = floor(((pitches.min() ?? 48) - 1) / 12) * 12, hi = max(lo + 24, ceil(((pitches.max() ?? 72) + 1) / 12) * 12)
                let keys = CGRect(x: 12, y: size.height - 46, width: size.width - 24, height: 26)
                func x(_ p: Double) -> CGFloat { keys.minX + CGFloat((p - lo + 0.5) / (hi - lo + 1)) * keys.width }
                let keyW = keys.width / CGFloat(hi - lo + 1)
                // The keyboard: a strip with the black keys darker.
                for p in Int(lo)...Int(hi) {
                    let black = RollGeometry.isBlackKey(p)
                    let r = CGRect(x: x(Double(p)) - keyW / 2 + 0.5, y: keys.minY, width: keyW - 1, height: keys.height)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(ink.opacity(black ? 0.1 : 0.22)))
                    if p % 12 == 0 {
                        ctx.draw(Text(NoteName.of(p)).font(.system(size: 9, weight: .semibold)).foregroundColor(ink.opacity(0.5)),
                                 at: CGPoint(x: x(Double(p)), y: keys.maxY + 10), anchor: .center)
                    }
                }
                // One bar per resonator: as tall as it rings (−60…0 dB).
                let top: CGFloat = 26, floorY = keys.minY - 6
                for (k, p) in pitches.enumerated() where k < 16 {
                    let power = m.count > k ? Double(m[k]) : 0
                    let dB = 10 * log10(max(power, 1e-12))
                    let t = CGFloat(min(max((dB + 60) / 60, 0), 1))
                    let bx = x(p)
                    var stem = Path(); stem.move(to: CGPoint(x: bx, y: floorY)); stem.addLine(to: CGPoint(x: bx, y: top))
                    ctx.stroke(stem, with: .color(ink.opacity(0.12)), lineWidth: 1)
                    let y = floorY - t * (floorY - top)
                    var bar = Path(); bar.move(to: CGPoint(x: bx, y: floorY)); bar.addLine(to: CGPoint(x: bx, y: y))
                    ctx.stroke(bar, with: .color(color), style: StrokeStyle(lineWidth: max(3, min(8, keyW * 0.6)), lineCap: .round))
                    ctx.fill(Path(ellipseIn: CGRect(x: bx - 3, y: floorY - 3, width: 6, height: 6)), with: .color(color.opacity(0.8)))
                }
                ctx.draw(Text("RINGING").font(.system(size: 11, weight: .heavy)).kerning(1.4).foregroundColor(ink.opacity(0.6)),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
                let names = pitches.prefix(8).map { NoteName.of(Int($0.rounded())) }.joined(separator: " ")
                ctx.draw(Text(names + (pitches.count > 8 ? " …" : "")).font(.system(size: 10.5, weight: .bold)).foregroundColor(ink),
                         at: CGPoint(x: size.width - 14, y: 14), anchor: .trailing)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resonators: " + pitches.map { NoteName.of(Int($0.rounded())) }.joined(separator: ", "))
    }
}
