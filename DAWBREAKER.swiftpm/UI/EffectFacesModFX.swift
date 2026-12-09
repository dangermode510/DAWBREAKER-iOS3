// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Faces: FLANGER (violet), PHASER (lime), ENSEMBLE (aqua)
//
// FLANGER: header (SHAPE keys, INVERT) · the screen: the comb the flanger makes right now, 20 Hz to
// 20 kHz, left side bright, right side faint, its teeth sliding as the delay sweeps; the delay of
// each side in ms · SWEEP (RATE, NOTE, SYNC), COMB (DELAY, DEPTH, FEEDBACK), OUTPUT (STEREO
// PHASE, HIGH CUT, MIX, OUTPUT).
// PHASER: header (SHAPE keys, SYNC) · the screen: the notches the stages cut right now, left bright,
// right faint, each side's corner in Hz · STAGES keys, SWEEP (RATE, NOTE), TONE (CENTRE, DEPTH,
// FEEDBACK), OUTPUT (STEREO PHASE, MIX, OUTPUT).
// ENSEMBLE: header (CHARACTER keys) · the screen: each voice as a light across the stereo field
// (left to right by SPREAD) at its delay (top 6 ms, bottom 17 ms), moving as the LFOs turn ·
// VOICES (VOICES, SPREAD), MOTION (RATE, DEPTH, SHIMMER RATE, SHIMMER), OUTPUT (TONE, MIX, OUTPUT).
// Each follows the shell's palette and theme like every stock face; screens stay dark glass. The
// curves are the DSP's own sums (Engine/Kit/ModFXDSP.swift), drawn from its meters at the face
// refresh rate; nothing is drawn while the meters hold still.

extension FaceAccent {
    static let flanger = FaceAccent(light: Color(red: 0.55, green: 0.12, blue: 0.75), dark: Color(red: 0.88, green: 0.36, blue: 1.0))
    static let phaser = FaceAccent(light: Color(red: 0.36, green: 0.52, blue: 0.02), dark: Color(red: 0.80, green: 0.95, blue: 0.20))
    static let ensemble = FaceAccent(light: Color(red: 0.02, green: 0.46, blue: 0.60), dark: Color(red: 0.20, green: 0.86, blue: 0.98))
}

extension InstrumentFaces {
    @MainActor static func stockFlanger(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .flanger) { FlangerFace(instance: i) })
    }
    @MainActor static func stockPhaser(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .phaser) { PhaserFace(instance: i) })
    }
    @MainActor static func stockEnsemble(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .ensemble) { EnsembleFace(instance: i) })
    }
}

/// x (0…1) of a frequency on the screens' 20 Hz – 20 kHz log axis, and back.
private enum ModAxis {
    static func x(_ hz: Double) -> Double { log10(max(hz, 20) / 20) / 3 }
    static func hz(_ x: Double) -> Double { 20 * pow(1000, x) }
    static let marks: [(Double, String)] = [(100, "100"), (1000, "1k"), (10000, "10k")]
}

/// The screens' frame: the frequency grid and its labels.
private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
    let ink = FaceGlass.ink
    for (hz, name) in ModAxis.marks {
        let x = size.width * ModAxis.x(hz)
        var p = Path(); p.move(to: CGPoint(x: x, y: 26)); p.addLine(to: CGPoint(x: x, y: size.height - 18))
        ctx.stroke(p, with: .color(ink.opacity(0.12)), lineWidth: 1)
        ctx.draw(Text(name).font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.55)),
                 at: CGPoint(x: x, y: size.height - 8))
    }
}

/// A response curve (dB from −24 to +12) across the screen.
private func responsePath(_ size: CGSize, top: CGFloat = 30, _ db: (Double) -> Double) -> Path {
    let steps = 220
    let bottom = size.height - 20
    var p = Path()
    for s in 0...steps {
        let x = Double(s) / Double(steps)
        let d = min(max(db(ModAxis.hz(x)), -24), 12)
        let y = top + (bottom - top) * CGFloat((12 - d) / 36)
        let pt = CGPoint(x: size.width * x, y: y)
        if s == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    return p
}

// MARK: FLANGER

private struct FlangerFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 0.01))
    }

    var body: some View {
        let sync = face.on("flanger.sync")
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("FLANGER", "Swept comb flanger", status: face.on("flanger.invert") ? "INVERTED: HOLLOW FLANGE" : "IN PHASE: JET FLANGE",
                       lamp: (meters.values.count > 2 ? meters.values[2] : 0) > 0.001) {
                HStack(spacing: 10) {
                    FaceKeys("flanger.shape", height: 32, fontSize: 12, look: .solid).frame(width: 230)
                    FaceLatch("flanger.invert", title: "INVERT", width: 104, height: 32)
                }
            }
            HStack(spacing: KitFaceLayout.gap) {
                FlangerTurbine(rate: sync ? TempoSync.hz(tempo: ModuleClock.tempo, division: face.index("flanger.division")) : face.value("flanger.rate"),
                               depth: face.value("flanger.depth") / 100,
                               delay: face.spec("flanger.delay").normalized(face.value("flanger.delay")),
                               feedback: face.value("flanger.feedback") / 100)
                    .aspectRatio(1, contentMode: .fit)
                FlangerScreen(left: meters.values.first ?? 1, right: meters.values.count > 1 ? meters.values[1] : 1,
                              feedback: face.value("flanger.feedback") / 100, invert: face.on("flanger.invert"))
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SWEEP", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("flanger.rate", size: 82, top: true, labelSize: 11).frame(maxWidth: .infinity)
                            .opacity(sync ? 0.45 : 1)
                        VStack(spacing: 6) {
                            KitFaceKnob("flanger.division", size: 56, top: true, labelSize: 10.5)
                                .opacity(sync ? 1 : 0.45)
                            FaceLatch("flanger.sync", title: "SYNC", width: 86, height: 28)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 280)
                FacePlate("COMB", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("flanger.delay", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("flanger.depth", size: 82, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("flanger.feedback", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("flanger.stereo", size: 56, top: true, format: .units(0, "°"), labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("flanger.highcut", size: 56, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("flanger.mix", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("flanger.output", size: 56, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 360)
            }
            .frame(height: 190)
        }
    }
}

/// The comb right now: |dry + wet| for a delay of `ms` with the feedback, both sides.
private struct FlangerScreen: View {
    @Environment(\.faceAccent) private var accent
    let left: Float
    let right: Float
    let feedback: Double
    let invert: Bool

    /// The comb's level (dB) at `hz`: equal parts dry and the fed-back delay.
    static func comb(_ hz: Double, ms: Double, feedback: Double, invert: Bool) -> Double {
        let w = 2 * Double.pi * hz * ms / 1000
        // Wet = e^{-jw} / (1 − g e^{-jw}); out = ½ (1 ± wet).
        let dr = 1 - feedback * cos(w), di = feedback * sin(w)
        let den = dr * dr + di * di
        let wr = (cos(w) * dr - sin(w) * di) / den, wi = (-sin(w) * dr - cos(w) * di) / den
        let s: Double = invert ? -1 : 1
        let re = 0.5 * (1 + s * wr), im = 0.5 * s * wi
        return 10 * log10(max(re * re + im * im, 1e-9))
    }

    var body: some View {
        FaceScreen(glow: 0.3) {
            Canvas { ctx, size in
                drawGrid(ctx, size)
                let r = responsePath(size) { FlangerScreen.comb($0, ms: Double(right), feedback: feedback, invert: invert) }
                ctx.stroke(r, with: .color(accent.opacity(0.35)), lineWidth: 1.5)
                let l = responsePath(size) { FlangerScreen.comb($0, ms: Double(left), feedback: feedback, invert: invert) }
                ctx.stroke(l, with: .color(accent), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                ctx.draw(Text("COMB  ·  L \(String(format: "%.2f", left)) ms   R \(String(format: "%.2f", right)) ms")
                            .font(.system(size: 11, weight: .heavy)).foregroundColor(accent),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Flanger comb, delay \(String(format: "%.2f", left)) milliseconds")
    }
}

// MARK: PHASER

private struct PhaserFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 1))
    }

    var body: some View {
        let sync = face.on("phaser.sync")
        let stages = StockPhaser.stageCount(face.index("phaser.stages"))
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("PHASER", "Swept all-pass phaser", status: "\(stages) STAGES: \(stages / 2) NOTCH\(stages == 2 ? "" : "ES")") {
                HStack(spacing: 10) {
                    FaceKeys("phaser.shape", height: 32, fontSize: 12, look: .solid).frame(width: 230)
                    FaceLatch("phaser.sync", title: "SYNC", width: 92, height: 32)
                }
            }
            PhaserScreen(left: Double(meters.values.first ?? 700), right: Double(meters.values.count > 1 ? meters.values[1] : 700),
                         stages: stages, feedback: face.value("phaser.feedback") / 100)
                .frame(maxHeight: .infinity)
            FacePlate("STAGES", titleSize: 15, padding: 8) {
                FaceKeys("phaser.stages", height: 30, fontSize: 12, look: .solid)
            }
            .frame(height: 74)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SWEEP", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("phaser.rate", size: 76, top: true, labelSize: 11).frame(maxWidth: .infinity)
                            .opacity(sync ? 0.45 : 1)
                        KitFaceKnob("phaser.division", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            .opacity(sync ? 1 : 0.45)
                    }
                }
                .frame(width: 250)
                FacePlate("TONE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("phaser.centre", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("phaser.depth", size: 76, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("phaser.feedback", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("phaser.stereo", size: 56, top: true, format: .units(0, "°"), labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("phaser.mix", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("phaser.output", size: 56, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 300)
            }
            .frame(height: 170)
        }
    }
}

/// The notches right now: ½ |1 + A(f)| where A is `stages` all-passes at the corner (feedback
/// lifts the peaks between them), both sides.
private struct PhaserScreen: View {
    @Environment(\.faceAccent) private var accent
    let left: Double
    let right: Double
    let stages: Int
    let feedback: Double

    static func response(_ hz: Double, corner: Double, stages: Int, feedback: Double) -> Double {
        // A first-order all-pass turns −2·atan(f / corner); k of them in a row.
        let phase = -2 * atan(hz / max(corner, 1)) * Double(stages)
        let ar = cos(phase), ai = sin(phase)
        // Wet with feedback g: A / (1 − g·A).
        let dr = 1 - feedback * ar, di = -feedback * ai
        let den = dr * dr + di * di
        let wr = (ar * dr + ai * di) / den, wi = (ai * dr - ar * di) / den
        let re = 0.5 * (1 + wr), im = 0.5 * wi
        return 10 * log10(max(re * re + im * im, 1e-9))
    }

    var body: some View {
        FaceScreen(glow: 0.3) {
            Canvas { ctx, size in
                drawGrid(ctx, size)
                let r = responsePath(size) { PhaserScreen.response($0, corner: right, stages: stages, feedback: feedback) }
                ctx.stroke(r, with: .color(accent.opacity(0.35)), lineWidth: 1.5)
                let l = responsePath(size) { PhaserScreen.response($0, corner: left, stages: stages, feedback: feedback) }
                ctx.stroke(l, with: .color(accent), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                let x = size.width * ModAxis.x(left)
                var mark = Path(); mark.move(to: CGPoint(x: x, y: 28)); mark.addLine(to: CGPoint(x: x, y: size.height - 20))
                ctx.stroke(mark, with: .color(accent.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                ctx.draw(Text("NOTCHES  ·  L \(Int(left)) Hz   R \(Int(right)) Hz").font(.system(size: 11, weight: .heavy)).foregroundColor(accent),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Phaser notches, corner \(Int(left)) hertz")
    }
}

// MARK: ENSEMBLE

private struct EnsembleFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<StockEnsemble.maxVoices, step: 0.02))
    }

    var body: some View {
        let voices = min(max(Int(face.value("ensemble.voices").rounded()), 2), StockEnsemble.maxVoices)
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("ENSEMBLE", "Multi-voice chorus", status: "\(voices) VOICES · \(face.index("ensemble.character") == 1 ? "BUCKET BRIGADE" : "CLEAN")") {
                FaceKeys("ensemble.character", height: 32, fontSize: 12, look: .solid).frame(width: 230)
            }
            EnsembleScreen(delays: meters.values, voices: voices, spread: face.value("ensemble.spread") / 100)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("VOICES", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("ensemble.voices", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ensemble.spread", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 230)
                FacePlate("MOTION", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("ensemble.rate", size: 76, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("ensemble.depth", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ensemble.shimmerrate", size: 60, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("ensemble.shimmer", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("ensemble.tone", size: 60, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("ensemble.mix", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("ensemble.output", size: 60, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 290)
            }
            .frame(height: 190)
        }
    }
}

/// Each voice as a light: across the stereo field by SPREAD, down by its delay now.
private struct EnsembleScreen: View {
    @Environment(\.faceAccent) private var accent
    let delays: [Float]
    let voices: Int
    let spread: Double

    var body: some View {
        FaceScreen(glow: 0.35) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let top: CGFloat = 34, bottom = size.height - 22
                let lo = 5.0, hi = StockEnsemble.baseMs(StockEnsemble.maxVoices - 1) + StockEnsemble.slowMs + StockEnsemble.fastMs
                var centre = Path(); centre.move(to: CGPoint(x: size.width / 2, y: top)); centre.addLine(to: CGPoint(x: size.width / 2, y: bottom))
                ctx.stroke(centre, with: .color(ink.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ctx.draw(Text("L").font(.system(size: 11, weight: .heavy)).foregroundColor(ink.opacity(0.55)), at: CGPoint(x: 16, y: bottom + 10))
                ctx.draw(Text("R").font(.system(size: 11, weight: .heavy)).foregroundColor(ink.opacity(0.55)), at: CGPoint(x: size.width - 16, y: bottom + 10))
                for k in 0..<voices {
                    let ms = k < delays.count && delays[k] > 0 ? Double(delays[k]) : StockEnsemble.baseMs(k)
                    let pan = Double(StockEnsemble.pan(k, of: voices)) * spread
                    let x = size.width / 2 + CGFloat(pan) * (size.width / 2 - 40)
                    let y = top + (bottom - top) * CGFloat((ms - lo) / (hi - lo))
                    let d: CGFloat = 22
                    ctx.fill(Path(ellipseIn: CGRect(x: x - d, y: y - d, width: 2 * d, height: 2 * d)), with: .color(accent.opacity(0.14)))
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)), with: .color(accent))
                    ctx.draw(Text("\(k + 1)").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.7)), at: CGPoint(x: x, y: y + 18))
                }
                ctx.draw(Text("VOICES  ·  DELAY 6 – 17 ms").font(.system(size: 11, weight: .heavy)).foregroundColor(accent),
                         at: CGPoint(x: 14, y: 14), anchor: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(voices) ensemble voices")
    }
}
