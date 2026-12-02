// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PHANTOM's face (pale ice-mint)
//
// Header (RESOLUTION keys; the status line gives the delay at the session's sample rate and what
// is happening) · the screen: the live spectrum of what comes out and, while FREEZE holds, the
// frozen moment's outline over it (it fades with FREEZE FADE); PITCH's move written as an arrow
// and SMEAR's spread as a band under the plot. Right of the screen: a large FREEZE key with
// FREEZE FADE under it. Bottom: SPECTRUM (SMEAR, DECAY, HARMONICS), PITCH, SPACE (ATMOSPHERE)
// and OUTPUT (MIX, OUTPUT). Follows the shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Pale ice-mint: no other stock plug-in uses it.
    static let phantom = FaceAccent(light: Color(red: 0.0, green: 0.46, blue: 0.42), dark: Color(red: 0.66, green: 1.0, blue: 0.92))
}

extension InstrumentFaces {
    @MainActor static func phantom(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .phantom) { PhantomFace(instance: i) })
    }
}

private struct PhantomFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("PHANTOM", "Spectral freeze · smear · decay · pitch", status: status(), lamp: face.on("ph.freeze")) {
                FaceKeys("ph.res", height: 30, fontSize: 10.5, look: .solid).frame(width: 300)
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                PhantomScreen(instance: instance)
                VStack(spacing: KitFaceLayout.gap) {
                    FaceLatch("ph.freeze", title: "FREEZE", width: 150, height: 96)
                    KitFaceKnob("ph.fade", size: 70, top: true, labelSize: 10.5)
                }
                .frame(width: 160)
            }
            .frame(height: 300)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SPECTRUM", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("ph.smear", size: 76, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ph.decay", size: 76, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ph.harm", size: 76, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("PITCH", titleSize: 17, padding: 10) {
                    KitFaceKnob("ph.pitch", size: 86, top: true, labelSize: 11).frame(maxWidth: .infinity)
                }
                .frame(width: 150)
                FacePlate("SPACE", titleSize: 17, padding: 10) {
                    KitFaceKnob("ph.atmos", size: 86, top: true, labelSize: 11).frame(maxWidth: .infinity)
                }
                .frame(width: 150)
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("ph.mix", size: 76, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ph.output", size: 62, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 230)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// The delay at the session's rate, then what it is doing.
    private func status() -> String {
        let rate = instance.sampleRate
        let res = min(max(face.index("ph.res"), 0), Phantom.resolutions.count - 1)
        let delay = String(format: "%.0f ms", Double(Phantom.latency(resolution: res, sampleRate: rate)) / rate * 1000)
        var what: [String] = []
        if face.on("ph.freeze") { what.append("FROZEN") }
        if face.value("ph.decay") >= 1 { what.append("DECAY") }
        if abs(face.value("ph.pitch")) > 0.005 { what.append(String(format: "PITCH %+.1f st", face.value("ph.pitch"))) }
        if face.value("ph.atmos") > 0 { what.append("ATMOSPHERE") }
        return "\(delay)  ·  " + (what.isEmpty ? "LISTENING" : what.joined(separator: " · "))
    }
}

/// The live output spectrum, the frozen moment over it, PITCH's move and SMEAR's spread.
private struct PhantomScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    /// Held here: only the screen redraws as FREEZE fades.
    @StateObject private var meters: FaceMeterRow
    let instance: KitInstance

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(Phantom.displayBands + 1), step: 0.02))
    }

    static let top: Double = 0, bottom: Double = -84

    var body: some View {
        let m = meters.values
        let frozen = m.count > Phantom.Meter.frozen ? Double(m[Phantom.Meter.frozen]) : 0
        let pitch = face.value("ph.pitch"), smear = face.value("ph.smear") / 100
        let color = accent
        FaceScreen(glow: Float(0.1 + 0.4 * frozen)) {
            ZStack {
                FaceSpectrumLayer(instance: instance, color: color, top: Float(PhantomScreen.top), bottom: Float(PhantomScreen.bottom), strength: 0.6)
                    .padding(plotInsets(top: 30))
                Canvas { ctx, size in
                    let r = EQPlot.rect(size, top: 30)
                    let ink = FaceGlass.ink
                    EQPlot.grid(ctx, r, hi: PhantomScreen.top, lo: PhantomScreen.bottom, marks: [0, -24, -48, -72], unit: "dB")
                    // The frozen moment, as an outline that fades with FREEZE.
                    if frozen > 0.01, m.count >= Phantom.displayBands {
                        var line = Path()
                        var started = false
                        for b in 0..<Phantom.displayBands {
                            let x = EQPlot.x(Phantom.displayHz(b), r)
                            let t = (Double(m[b]) - PhantomScreen.bottom) / (PhantomScreen.top - PhantomScreen.bottom)
                            let y = r.maxY - CGFloat(min(max(t, 0), 1)) * r.height
                            if started { line.addLine(to: CGPoint(x: x, y: y)) } else { line.move(to: CGPoint(x: x, y: y)); started = true }
                        }
                        ctx.stroke(line, with: .color(color.opacity(0.3 * frozen)), style: StrokeStyle(lineWidth: 7, lineJoin: .round))
                        ctx.stroke(line, with: .color(color.opacity(frozen)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        ctx.draw(Text("FROZEN").font(.system(size: 11, weight: .heavy)).kerning(1.4).foregroundColor(color.opacity(frozen)),
                                 at: CGPoint(x: r.minX + 4, y: 14), anchor: .leading)
                    }
                    // PITCH: an arrow from 1 kHz to where it moves.
                    if abs(pitch) > 0.005 {
                        let from = EQPlot.x(1000, r), to = EQPlot.x(1000 * pow(2, pitch / 12), r)
                        let y = r.minY + 12
                        var p = Path(); p.move(to: CGPoint(x: from, y: y)); p.addLine(to: CGPoint(x: to, y: y))
                        let dir: CGFloat = to >= from ? 1 : -1
                        p.move(to: CGPoint(x: to - 7 * dir, y: y - 5)); p.addLine(to: CGPoint(x: to, y: y)); p.addLine(to: CGPoint(x: to - 7 * dir, y: y + 5))
                        ctx.stroke(p, with: .color(ink.opacity(0.85)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        ctx.draw(Text(String(format: "%+.1f st", pitch)).font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundColor(ink),
                                 at: CGPoint(x: to + 6 * dir, y: y), anchor: dir > 0 ? .leading : .trailing)
                    }
                    // SMEAR: how wide one tone spreads, drawn at 1 kHz under the plot.
                    if smear > 0 {
                        let res = min(max(face.index("ph.res"), 0), Phantom.resolutions.count - 1)
                        let binHz = instance.sampleRate / Double(Phantom.frameSize(resolution: res, sampleRate: instance.sampleRate))
                        let half = Double(Phantom.smearBins(smear, bin: Int(1000 / binHz)))
                        let lo = EQPlot.x(max(20, 1000 - half * binHz), r), hi = EQPlot.x(1000 + half * binHz, r)
                        ctx.fill(Path(roundedRect: CGRect(x: lo, y: r.maxY - 6, width: max(2, hi - lo), height: 4), cornerRadius: 2),
                                 with: .color(color.opacity(0.8)))
                    }
                    ctx.draw(Text("OUT").font(.system(size: 11, weight: .bold)).foregroundColor(ink.opacity(0.6)),
                             at: CGPoint(x: r.maxX - 4, y: 14), anchor: .trailing)
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(frozen > 0.5 ? "Spectrum, frozen" : "Spectrum")
    }
}
