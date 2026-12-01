// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - LOCKSTEP's face (signal green)
//
// Header (the KEY menu: the track to line up with; the status line says what to do next and how
// well the two sum now) · the screen: how alike the two are at every DELAY across ±10 ms (after
// ANALYZE), the found DELAY marked, where DELAY sits now as a line, and the live SUM bar along the
// bottom (−1 cancels, +1 sums fully) · ALIGN (DELAY, ROTATE, INVERT) · ANALYZE (the key, and how
// alike the two were found once lined up). Follows the shell's palette and theme; the screen is
// dark glass.

extension FaceAccent {
    /// Signal green: in step. No other stock plug-in uses it.
    static let lockstep = FaceAccent(light: Color(red: 0.08, green: 0.50, blue: 0.14), dark: Color(red: 0.30, green: 0.96, blue: 0.36))
}

extension InstrumentFaces {
    @MainActor static func lockstep(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .lockstep) { LockstepFace(instance: i) })
    }
}

/// The capture handed to the processor (the last 1.4 s of this track and the key), and what
/// ANALYZE found. Main thread.
private final class LockstepAnalyzer: ObservableObject {
    let capture = LockstepCapture()
    @Published var found: Lockstep.Found?
    @Published var busy = false
    @Published var note: String?

    init(_ instance: KitInstance) { instance.hand(capture) }

    func analyse(_ face: FaceState, rate: Double) {
        guard !busy else { return }
        let (track, key) = capture.read(LockstepCapture.size)
        guard track.count >= Int(rate) else { note = "PLAY BOTH TRACKS A SECOND OR MORE, THEN ANALYZE"; return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let f = Lockstep.analyse(track: track, key: key, rate: rate)
            DispatchQueue.main.async {
                self.busy = false
                guard let f else { self.note = "NOTHING IN COMMON FOUND: PLAY BOTH TRACKS, THEN ANALYZE"; return }
                self.found = f
                self.note = nil
                let d = face.definition
                face.model.setMany("Analyze Alignment") { values, _ in
                    values[d.i("ls.delay")] = f.delayMs
                    values[d.i("ls.invert")] = f.invert ? 1 : 0
                    values[d.i("ls.rotate")] = f.rotateDegrees
                }
            }
        }
    }
}

private struct LockstepFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow
    @StateObject private var analyzer: LockstepAnalyzer

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<4, step: 0.02))
        _analyzer = StateObject(wrappedValue: LockstepAnalyzer(instance))
    }

    var body: some View {
        let m = meters.values
        let keyLive = m.count > Lockstep.Meter.keyLive && m[Lockstep.Meter.keyLive] > 0.5
        let sum = m.count > Lockstep.Meter.correlation ? m[Lockstep.Meter.correlation] : 0
        let rate = m.count > Lockstep.Meter.rate && m[Lockstep.Meter.rate] > 0 ? Double(m[Lockstep.Meter.rate]) : 48_000
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("LOCKSTEP", "Phase and timing alignment", status: status(keyLive, sum), lamp: keyLive) {
                if let slot = instance.slotInstanceID {
                    SidechainKeyMenu(instanceID: slot, keyLive: keyLive)
                }
            }
            LockstepScreen(found: analyzer.found, delayMs: face.value("ls.delay"), sum: keyLive ? sum : nil)
                .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("ALIGN", titleSize: 15, padding: 9) {
                    HStack(alignment: .center, spacing: 10) {
                        KitFaceKnob("ls.delay", size: 74, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ls.rotate", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        FaceLatch("ls.invert", width: 96, height: 32)
                    }
                    .frame(maxHeight: .infinity)
                }
                FacePlate("ANALYZE", titleSize: 15, padding: 9) {
                    VStack(spacing: 8) {
                        FaceActionKey(title: analyzer.busy ? "LISTENING…" : "ANALYZE", symbol: "waveform.path.ecg", width: 180) {
                            analyzer.analyse(face, rate: rate)
                        }
                        .disabled(analyzer.busy)
                        Text(foundLine)
                            .font(.system(size: 10.5, weight: .bold)).kerning(0.6)
                            .monospacedDigit()
                            .lineLimit(2).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(width: 260)
            }
            .frame(height: 170)
        }
    }

    private var foundLine: String {
        if let note = analyzer.note { return note }
        guard let f = analyzer.found else { return "FINDS DELAY, INVERT AND ROTATE FROM THE LAST SECONDS PLAYED" }
        let delay = String(format: "FOUND %+.3f MS", f.delayMs), turn = String(format: "%+.0f°", f.rotateDegrees)
        let alike = String(format: "%.0f %% ALIKE", f.match * 100)
        return [delay, f.invert ? "INVERT" : nil, turn, alike].compactMap { $0 }.joined(separator: " · ")
    }

    private func status(_ keyLive: Bool, _ sum: Float) -> String {
        guard instance.slotInstanceID != nil else { return "PICK THE TRACK TO LINE UP WITH" }
        guard keyLive else { return "PICK THE KEY TRACK, PLAY BOTH, PRESS ANALYZE" }
        return String(format: "KEY SOUNDING  ·  SUM %+.2f", sum)
    }
}

/// How alike the two are at every DELAY (after ANALYZE), DELAY now, and the live SUM bar.
private struct LockstepScreen: View {
    @Environment(\.faceAccent) private var accent
    let found: Lockstep.Found?
    let delayMs: Double
    let sum: Float?

    var body: some View {
        let color = accent
        FaceScreen(glow: 0.2) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let r = CGRect(x: 16, y: 30, width: size.width - 32, height: size.height - 64)
                func x(_ ms: Double) -> CGFloat { r.minX + CGFloat((ms + Lockstep.maxMs) / (2 * Lockstep.maxMs)) * r.width }
                // Grid: every 2 ms, 0 brighter.
                for ms in stride(from: -10.0, through: 10, by: 2) {
                    var p = Path(); p.move(to: CGPoint(x: x(ms), y: r.minY)); p.addLine(to: CGPoint(x: x(ms), y: r.maxY))
                    ctx.stroke(p, with: .color(ink.opacity(ms == 0 ? 0.35 : 0.12)), lineWidth: 1)
                    ctx.draw(Text(ms == 0 ? "0" : String(format: "%+.0f", ms)).font(.system(size: 9.5, weight: .semibold)).foregroundColor(ink.opacity(0.55)),
                             at: CGPoint(x: x(ms), y: r.maxY + 9), anchor: .center)
                }
                if let f = found {
                    var curve = Path()
                    for (i, v) in f.curve.enumerated() {
                        let ms = (Double(i) - 100) / 100 * Lockstep.maxMs
                        let pt = CGPoint(x: x(ms), y: r.maxY - CGFloat(v) * r.height)
                        if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
                    }
                    var fill = curve
                    fill.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); fill.addLine(to: CGPoint(x: r.minX, y: r.maxY)); fill.closeSubpath()
                    ctx.fill(fill, with: .color(color.opacity(0.16)))
                    ctx.stroke(curve, with: .color(color.opacity(0.9)), lineWidth: 1.6)
                    let fx = x(f.delayMs)
                    ctx.fill(Path(ellipseIn: CGRect(x: fx - 4, y: r.minY - 4, width: 8, height: 8)), with: .color(color))
                    ctx.draw(Text("FOUND").font(.system(size: 9.5, weight: .heavy)).kerning(1).foregroundColor(color),
                             at: CGPoint(x: fx, y: r.minY - 12), anchor: .center)
                } else {
                    ctx.draw(Text("PLAY BOTH TRACKS, THEN ANALYZE").font(.system(size: 12, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.5)),
                             at: CGPoint(x: r.midX, y: r.midY), anchor: .center)
                }
                // DELAY now.
                var now = Path(); now.move(to: CGPoint(x: x(delayMs), y: r.minY)); now.addLine(to: CGPoint(x: x(delayMs), y: r.maxY))
                ctx.stroke(now, with: .color(ink.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                ctx.draw(Text("ALIKE AT EACH DELAY (MS)").font(.system(size: 11, weight: .heavy)).kerning(1.2).foregroundColor(color),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
                // The live SUM bar: −1 (cancel) … +1 (sum), centred.
                let bar = CGRect(x: size.width - 214, y: 8, width: 200, height: 12)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(ink.opacity(0.1)))
                if let sum {
                    let v = CGFloat(max(-1, min(1, sum)))
                    let w = abs(v) * bar.width / 2
                    let seg = CGRect(x: v >= 0 ? bar.midX : bar.midX - w, y: bar.minY, width: w, height: bar.height)
                    ctx.fill(Path(roundedRect: seg, cornerRadius: 3), with: .color(v >= 0 ? color : Analog.recordRed))
                }
                ctx.draw(Text("SUM").font(.system(size: 9.5, weight: .heavy)).kerning(1).foregroundColor(ink.opacity(0.7)),
                         at: CGPoint(x: bar.minX - 6, y: bar.midY), anchor: .trailing)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(found.map { String(format: "Found %.2f milliseconds, %.0f percent alike", $0.delayMs, $0.match * 100) } ?? "Not analysed yet")
    }
}
