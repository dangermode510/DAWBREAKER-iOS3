// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Standalone stock Audio FX faces
//
// The original Danger Audio soft-neumorphic shell and dark-glass live displays.
// Unlike the 500 RACK modules, these are full-size stock plug-in windows.
// Every moving meter is read from that specific effect's own KitMailbox.

extension FaceAccent {
    static let levelMeter = FaceAccent(light: Color(red: 0.06, green: 0.56, blue: 0.40),
                                       dark: Color(red: 0.28, green: 0.91, blue: 0.70))
    static let stockExciter = FaceAccent(light: Color(red: 0.06, green: 0.46, blue: 0.73),
                                         dark: Color(red: 0.38, green: 0.81, blue: 1.0))
    static let stockChorus = FaceAccent(light: Color(red: 0.43, green: 0.24, blue: 0.78),
                                        dark: Color(red: 0.72, green: 0.55, blue: 1.0))
}

extension InstrumentFaces {
    @MainActor static func levelMeter(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .levelMeter,
                                   design: CGSize(width: 1020, height: 580)) {
            LevelMeterFace(instance: i)
        })
    }
    @MainActor static func stockExciter(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .stockExciter,
                                   design: CGSize(width: 1020, height: 580)) {
            StockExciterFace(instance: i)
        })
    }
    @MainActor static func stockChorus(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .stockChorus,
                                   design: CGSize(width: 1020, height: 580)) {
            StockChorusFace(instance: i)
        })
    }
}

// MARK: Reusable live display pieces (not shared with the 500-series faceplates)

private enum EverydayMeter {
    static func value(_ values: [Float], _ i: Int, default fallback: Float = -120) -> Float {
        values.indices.contains(i) ? values[i] : fallback
    }
    static func text(_ db: Float) -> String {
        db <= -115 || !db.isFinite ? "−∞" : String(format: "%.1f", db).replacingOccurrences(of: "-", with: "−")
    }
    static func width(_ db: Float, floor: Float, ceiling: Float = 12) -> CGFloat {
        CGFloat(min(1, max(0, (db - floor) / (ceiling - floor))))
    }
}

private struct EverydayLevelBar: View {
    @Environment(\.faceAccent) private var accent
    let label: String
    let db: Float
    let floor: Float
    var lineAtZero = true
    var height: CGFloat = 20

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 11, weight: .heavy))
                .kerning(1).foregroundStyle(FaceGlass.ink.opacity(0.8))
                .frame(width: 46, alignment: .leading)
            GeometryReader { g in
                let w = g.size.width
                let fraction = EverydayMeter.width(db, floor: floor)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.07))
                    Rectangle().fill(LinearGradient(colors: [accent.opacity(0.65), accent, Hardware.ledRed],
                                                     startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(0, w * fraction), height: height)
                    if lineAtZero {
                        Rectangle().fill(FaceGlass.ink.opacity(0.75)).frame(width: 1, height: height + 6)
                            .offset(x: w * EverydayMeter.width(0, floor: floor))
                    }
                }
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: height)
            Text(EverydayMeter.text(db)).font(.system(size: 17, weight: .bold, design: .monospaced))
                .monospacedDigit().foregroundStyle(db >= 0 ? Hardware.ledRed : FaceGlass.ink)
                .frame(width: 62, alignment: .trailing)
        }
        .frame(height: height + 10)
    }
}

// MARK: Stereo level meter: peak / true peak, 300 ms RMS, hold and clip

private struct LevelMeterFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<8, step: 0.1))
    }

    var body: some View {
        let values = meters.values
        let clipL = EverydayMeter.value(values, LevelMeter.Meter.clipL, default: 0) > 0.5
        let clipR = EverydayMeter.value(values, LevelMeter.Meter.clipR, default: 0) > 0.5
        let floor: Float = face.index("levelmeter.range") == 0 ? -60 : -72
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("LEVEL METER", "Stereo level and clipping", status: clipL || clipR ? "CLIP DETECTED" : "SIGNAL MONITORING",
                       lamp: !clipL && !clipR) {
                FaceActionKey(title: "RESET PEAK / CLIP", symbol: "arrow.counterclockwise", width: 172) {
                    instance.hand(LevelMeter.Reset())
                }
            }
            FaceScreen(glow: max(0, min(1, (EverydayMeter.value(values, 0) + 60) / 60))) {
                VStack(spacing: 16) {
                    FaceScreenCaption(left: face.index("levelmeter.mode") == 1 ? "TRUE PEAK & RMS  ·  dBFS" : "SAMPLE PEAK & RMS  ·  dBFS",
                                      right: "STEREO L / R")
                    HStack(spacing: 24) {
                        channel("LEFT", peak: EverydayMeter.value(values, 0),
                                rms: EverydayMeter.value(values, 2),
                                held: EverydayMeter.value(values, 4), clipping: clipL, floor: floor)
                        channel("RIGHT", peak: EverydayMeter.value(values, 1),
                                rms: EverydayMeter.value(values, 3),
                                held: EverydayMeter.value(values, 5), clipping: clipR, floor: floor)
                    }
                    HStack {
                        Text("\(Int(floor)) dB").frame(maxWidth: .infinity, alignment: .leading)
                        Text("−24").frame(maxWidth: .infinity)
                        Text("−12").frame(maxWidth: .infinity)
                        Text("−6").frame(maxWidth: .infinity)
                        Text("0").frame(maxWidth: .infinity)
                        Text("+12").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(FaceGlass.ink.opacity(0.55))
                    Spacer(minLength: 0)
                    HStack(spacing: 24) {
                        Text("Peak captures fast transients. RMS shows the average signal level.")
                        Spacer()
                        Text("0 dBFS = digital full scale")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(FaceGlass.ink.opacity(0.65))
                }
                .padding(24)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("METER MODE", titleSize: 16, padding: 12) {
                    FaceKeys("levelmeter.mode", height: 42, fontSize: 12, look: .solid)
                }
                FacePlate("SCALE", titleSize: 16, padding: 12) {
                    FaceKeys("levelmeter.range", height: 42, fontSize: 12, look: .solid)
                }
            }
            .frame(height: 124)
        }
    }

    private func channel(_ name: String, peak: Float, rms: Float, held: Float, clipping: Bool, floor: Float) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(name).font(.system(size: 15, weight: .heavy))
                    .kerning(1.5).foregroundStyle(FaceGlass.ink)
                Spacer()
                Circle().fill(clipping ? Hardware.ledRed : Color.white.opacity(0.14)).frame(width: 9, height: 9)
                Text(clipping ? "CLIP" : "SAFE")
                    .foregroundStyle(clipping ? Hardware.ledRed : FaceGlass.ink.opacity(0.55))
                    .font(.system(size: 11, weight: .heavy))
            }
            EverydayLevelBar(label: "PEAK", db: peak, floor: floor)
            EverydayLevelBar(label: "RMS", db: rms, floor: floor)
            HStack {
                Text("HELD PEAK").font(.system(size: 11, weight: .heavy))
                Spacer()
                Text(EverydayMeter.text(held) + " dBFS")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(clipping ? Hardware.ledRed : FaceGlass.ink)
            }
            .foregroundStyle(FaceGlass.ink.opacity(0.82))
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.045)))
        .frame(maxWidth: .infinity)
    }
}

// MARK: Exciter: genuine harmonic content with original frequency/colour display

private struct StockExciterFace: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 0.02))
    }

    var body: some View {
        let energy = EverydayMeter.value(meters.values, 0, default: 0)
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("EXCITER", "Parallel harmonic enhancement",
                       status: face.index("exciter.color") == 0 ? "WARM / EVEN HARMONICS" : "AIR / ODD HARMONICS",
                       lamp: energy > 0.001) {
                FaceKeys("exciter.color", height: 38, fontSize: 12, look: .solid)
                    .frame(width: 240)
            }
            FaceScreen(glow: min(1, energy * 2)) {
                VStack(spacing: 20) {
                    FaceScreenCaption(left: "HARMONIC ENERGY", right: "PARALLEL / STEREO")
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(format: "%.0f", face.value("exciter.frequency")))
                            .font(.system(size: 52, weight: .bold, design: .monospaced))
                            .foregroundStyle(accent).monospacedDigit()
                        Text("Hz crossover")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(FaceGlass.ink)
                        Spacer()
                        Text(face.index("exciter.color") == 0 ? "EVEN" : "ODD")
                            .font(.system(size: 16, weight: .heavy)).kerning(2)
                            .foregroundStyle(FaceGlass.ink)
                    }
                    EverydayLevelBar(label: "LEFT", db: LevelMeter.db(max(0, EverydayMeter.value(meters.values, 1, default: 0))),
                                     floor: -60, height: 23)
                    EverydayLevelBar(label: "RIGHT", db: LevelMeter.db(max(0, EverydayMeter.value(meters.values, 2, default: 0))),
                                     floor: -60, height: 23)
                    Spacer(minLength: 0)
                    Text("Only generated overtones are added to the original audio. Zero harmonics = clean passthrough.")
                        .font(.system(size: 11.5)).foregroundStyle(FaceGlass.ink.opacity(0.72))
                }
                .padding(24)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("HARMONIC GENERATOR", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 14) {
                        KitFaceKnob("exciter.frequency", size: 92, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("exciter.drive", size: 92, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("exciter.harmonics", size: 92, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        KitFaceKnob("exciter.mix", size: 92, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("exciter.output", size: 92, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 350)
            }
            .frame(height: 220)
        }
    }
}

// MARK: Chorus: independent wet delay modulation and a live stereo sweep

private struct StockChorusFace: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<4, step: 0.02))
    }

    var body: some View {
        let m = meters.values
        let active = max(EverydayMeter.value(m, 2, default: 0), EverydayMeter.value(m, 3, default: 0)) > 0.002
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("CHORUS", "Stereo modulated delay",
                       status: face.index("chorus.mode") == 0 ? "CLASSIC CHORUS" : "DIMENSION MODE",
                       lamp: active) {
                FaceKeys("chorus.mode", height: 38, fontSize: 12, look: .solid).frame(width: 280)
            }
            FaceScreen(glow: active ? 0.25 : 0) {
                VStack(spacing: 22) {
                    FaceScreenCaption(left: "STEREO MODULATION", right: "REAL-TIME LFO")
                    sweepRow("LEFT", phase: EverydayMeter.value(m, 0, default: 0), level: EverydayMeter.value(m, 2, default: 0))
                    sweepRow("RIGHT", phase: EverydayMeter.value(m, 1, default: 0), level: EverydayMeter.value(m, 3, default: 0))
                    Spacer(minLength: 0)
                    HStack {
                        Text("RATE  \(String(format: "%.2f", face.value("chorus.rate"))) Hz")
                        Spacer()
                        Text("STEREO WIDTH  \(Int(face.value("chorus.width"))) %")
                    }
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundStyle(FaceGlass.ink.opacity(0.75))
                }
                .padding(24)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("MOVEMENT", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        KitFaceKnob("chorus.rate", size: 94, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("chorus.depth", size: 94, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("chorus.width", size: 94, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("BLEND", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        KitFaceKnob("chorus.feedback", size: 94, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("chorus.mix", size: 94, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 350)
            }
            .frame(height: 220)
        }
    }

    private func sweepRow(_ label: String, phase: Float, level: Float) -> some View {
        HStack(spacing: 20) {
            Text(label).font(.system(size: 13, weight: .heavy)).kerning(1)
                .foregroundStyle(FaceGlass.ink).frame(width: 60, alignment: .leading)
            GeometryReader { g in
                let x = CGFloat(max(0, min(1, (phase + 1) * 0.5))) * max(g.size.width - 14, 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 10)
                    Capsule().fill(accent.opacity(0.45)).frame(width: max(12, g.size.width * CGFloat(min(1, level))), height: 10)
                    Circle().fill(accent).frame(width: 14, height: 14)
                        .shadow(color: accent.opacity(0.35), radius: 7)
                        .offset(x: x)
                }
                .frame(height: 38)
            }
            .frame(height: 38)
            Text(String(format: "%.0f %%", level * 100))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(FaceGlass.ink.opacity(0.7))
                .frame(width: 64, alignment: .trailing)
        }
        .frame(height: 58)
    }
}
