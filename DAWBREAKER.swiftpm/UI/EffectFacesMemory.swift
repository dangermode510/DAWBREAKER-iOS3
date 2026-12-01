// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - MEMORY's face (faded rose)
//
// Header (the status line lists the modules on) · the screen: the tape's speed now as a needle
// (cents, ±50), the dropout's level as a bar, and one lamp per module, lit while it sounds ·
// eight module plates in the signal's order, each with its ON key and its controls: TAPE (DRIVE,
// TONE), WOW (DEPTH, RATE), FLUTTER (DEPTH, RATE), DRIFT (DEPTH) on the top row; STEREO (WEAR),
// DROPOUTS (RATE, DEPTH), DUST (CRACKLE, HISS), RADIO (TUNE, BAND) under them · OUTPUT (MIX,
// OUTPUT) beside the screen. A module switched off dims its knobs. Follows the shell's palette
// and theme; the screen is dark glass.

extension FaceAccent {
    /// Faded rose: no other stock plug-in uses it.
    static let memory = FaceAccent(light: Color(red: 0.66, green: 0.30, blue: 0.36), dark: Color(red: 0.96, green: 0.66, blue: 0.70))
}

extension InstrumentFaces {
    @MainActor static func memory(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .memory, design: CGSize(width: 1020, height: 660)) { MemoryFace(instance: i) })
    }
}

private struct MemoryFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    /// The modules in the signal's order: ON key, title, knobs (id, label).
    static let modules: [(on: String, title: String, knobs: [(String, String)])] = [
        ("mem.tapeOn", "TAPE", [("mem.drive", "DRIVE"), ("mem.tone", "TONE")]),
        ("mem.wowOn", "WOW", [("mem.wow", "DEPTH"), ("mem.wowRate", "RATE")]),
        ("mem.flutterOn", "FLUTTER", [("mem.flutter", "DEPTH"), ("mem.flutterRate", "RATE")]),
        ("mem.driftOn", "DRIFT", [("mem.drift", "DEPTH")]),
        ("mem.stereoOn", "STEREO", [("mem.stereo", "WEAR")]),
        ("mem.dropOn", "DROPOUTS", [("mem.dropRate", "RATE"), ("mem.dropDepth", "DEPTH")]),
        ("mem.dustOn", "DUST", [("mem.crackle", "CRACKLE"), ("mem.hiss", "HISS")]),
        ("mem.radioOn", "RADIO", [("mem.tune", "TUNE"), ("mem.band", "BAND")]),
    ]

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("MEMORY", "Tape and old-media wear", status: status())
            HStack(spacing: KitFaceLayout.gap) {
                MemoryScreen(instance: instance)
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("mem.mix", size: 64, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mem.output", size: 54, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 220)
            }
            .frame(height: 150)
            ForEach(0..<2, id: \.self) { row in
                HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                    ForEach(0..<4, id: \.self) { col in
                        module(MemoryFace.modules[row * 4 + col])
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func module(_ m: (on: String, title: String, knobs: [(String, String)])) -> some View {
        FacePlate(m.title, titleSize: 15, padding: 8) {
            VStack(spacing: 8) {
                FaceLatch(m.on, title: "ON", width: 64, height: 26)
                HStack(alignment: .top, spacing: 4) {
                    ForEach(m.knobs, id: \.0) { k in
                        KitFaceKnob(k.0, size: 62, label: k.1, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .opacity(face.on(m.on) ? 1 : 0.42)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func status() -> String {
        let on = MemoryFace.modules.filter { face.on($0.on) }.map(\.title)
        return on.isEmpty ? "EVERY MODULE OFF" : on.joined(separator: " · ")
    }
}

/// The tape's speed now, the dropout's level, and the modules sounding.
private struct MemoryScreen: View {
    @Environment(\.faceAccent) private var accent
    /// Held here: only the screen redraws as the tape moves.
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 0.05))
    }

    var body: some View {
        let m = meters.values
        let bits = m.count > Memory.Meter.modules ? Int(m[Memory.Meter.modules].rounded()) : 0
        let cents = m.count > Memory.Meter.cents ? Double(m[Memory.Meter.cents]) : 0
        let drop = m.count > Memory.Meter.drop ? Double(m[Memory.Meter.drop]) : 1
        let color = accent
        FaceScreen(glow: bits == 0 ? 0.05 : 0.3) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                // Speed: a scale of ±50 cents with the needle.
                let scale = CGRect(x: 20, y: 30, width: size.width * 0.62 - 30, height: 22)
                var base = Path(); base.move(to: CGPoint(x: scale.minX, y: scale.maxY)); base.addLine(to: CGPoint(x: scale.maxX, y: scale.maxY))
                ctx.stroke(base, with: .color(ink.opacity(0.35)), lineWidth: 1)
                for c in stride(from: -50, through: 50, by: 10) {
                    let x = scale.minX + CGFloat(Double(c + 50) / 100) * scale.width
                    var t = Path(); t.move(to: CGPoint(x: x, y: scale.maxY)); t.addLine(to: CGPoint(x: x, y: scale.maxY - (c == 0 ? 14 : c % 50 == 0 ? 10 : 6)))
                    ctx.stroke(t, with: .color(ink.opacity(c == 0 ? 0.7 : 0.35)), lineWidth: 1)
                }
                let x = scale.minX + CGFloat((min(max(cents, -50), 50) + 50) / 100) * scale.width
                var needle = Path(); needle.move(to: CGPoint(x: x, y: scale.minY - 6)); needle.addLine(to: CGPoint(x: x, y: scale.maxY + 4))
                ctx.stroke(needle, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                ctx.draw(Text("SPEED").font(.system(size: 10.5, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.6)),
                         at: CGPoint(x: scale.minX, y: 14), anchor: .leading)
                ctx.draw(Text(String(format: "%+.1f ct", cents)).font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundColor(ink),
                         at: CGPoint(x: scale.maxX, y: 14), anchor: .trailing)
                // Dropout level.
                let bar = CGRect(x: scale.minX, y: scale.maxY + 26, width: scale.width, height: 8)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(ink.opacity(0.12)))
                ctx.fill(Path(roundedRect: CGRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat(min(max(drop, 0), 1)), height: bar.height), cornerRadius: 4),
                         with: .color(color.opacity(drop < 0.98 ? 1 : 0.6)))
                ctx.draw(Text("LEVEL").font(.system(size: 9.5, weight: .bold)).foregroundColor(ink.opacity(0.55)),
                         at: CGPoint(x: bar.minX, y: bar.maxY + 10), anchor: .leading)
                // Module lamps (two rows of four).
                let left = size.width * 0.62 + 10
                for (k, module) in MemoryFace.lampNames.enumerated() {
                    let cx = left + CGFloat(k % 4) * ((size.width - left - 10) / 4)
                    let cy = 34 + CGFloat(k / 4) * 40
                    let lit = bits & (1 << k) != 0
                    ctx.fill(Path(ellipseIn: CGRect(x: cx, y: cy - 4.5, width: 9, height: 9)), with: .color(lit ? color : ink.opacity(0.18)))
                    ctx.draw(Text(module).font(.system(size: 9.5, weight: .bold)).foregroundColor(ink.opacity(lit ? 0.9 : 0.45)),
                             at: CGPoint(x: cx + 14, y: cy), anchor: .leading)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Tape speed %+.0f cents", cents))
    }
}

private extension MemoryFace {
    static let lampNames = modules.map(\.title)
}
