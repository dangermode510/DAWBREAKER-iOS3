// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SPECTRA, VECTOR and VOLT faces
//
// Laid out after their approved face designs on the 1020 × 680 face canvas, every control on
// its real parameter (Engine/Kit/SpectraDSP.swift, VectorDSP.swift, VoltDSP.swift). Shared
// pieces: UI/InstrumentFaceKit.swift; waveform screens: UI/InstrumentFaceScreens.swift.

extension FaceAccent {
    static let spectra = FaceAccent(light: Color(red: 0.13, green: 0.45, blue: 0.90), dark: Color(red: 0.45, green: 0.66, blue: 1.0))
    static let vector = FaceAccent(light: Color(red: 0.15, green: 0.62, blue: 0.45), dark: Color(red: 0.35, green: 0.88, blue: 0.66))
    static let volt = FaceAccent(light: Color(red: 0.90, green: 0.45, blue: 0.12), dark: Color(red: 0.98, green: 0.58, blue: 0.28))
    static let grain = FaceAccent(light: Color(red: 0.80, green: 0.55, blue: 0.15), dark: Color(red: 0.97, green: 0.72, blue: 0.32))
    static let vault = FaceAccent(light: Color(red: 0.55, green: 0.35, blue: 0.80), dark: Color(red: 0.78, green: 0.62, blue: 0.98))
    static let kitRoom = FaceAccent(light: Color(red: 0.74, green: 0.58, blue: 0.20), dark: Color(red: 0.92, green: 0.76, blue: 0.38))
    static let pulse = FaceAccent(light: Color(red: 0.86, green: 0.30, blue: 0.45), dark: Color(red: 0.98, green: 0.45, blue: 0.58))
    static let subline = FaceAccent(light: Color(red: 0.76, green: 0.45, blue: 0.25), dark: Color(red: 0.92, green: 0.62, blue: 0.42))
    static let grand = FaceAccent(light: Color(red: 0.72, green: 0.57, blue: 0.24), dark: Color(red: 0.90, green: 0.76, blue: 0.45))
    static let hornline = FaceAccent(light: Color(red: 0.75, green: 0.55, blue: 0.18), dark: Color(red: 0.95, green: 0.75, blue: 0.35))
}

/// The instruments' own faces, by plug-in (Stock/Kit/KitInstruments.swift sets `face`).
enum InstrumentFaces {
    @MainActor static func spectra(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .spectra) { SpectraFace(instance: i) })
    }
    @MainActor static func vector(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .vector) { VectorFace(instance: i) })
    }
    @MainActor static func volt(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .volt) { VoltFace(instance: i) })
    }
}

// MARK: SPECTRA

private struct SpectraFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    /// Held, not watched: only the envelope and LFO pictures redraw as it ticks.
    @StateObject private var clockHold: FaceHold<FaceNoteClock>
    private var clock: FaceNoteClock { clockHold.value }

    init(instance: KitInstance) {
        self.instance = instance
        _clockHold = StateObject(wrappedValue: FaceHold(FaceNoteClock(instance)))
    }

    private var status: String {
        let a = Spectra.engines[min(max(face.index("spectra.engineA"), 0), 3)]
        let b = Spectra.engines[min(max(face.index("spectra.engineB"), 0), 3)]
        let mode = face.on("spectra.mono") ? "LEGATO" : "POLY"
        return "\(mode)  ·  \(face.index("spectra.voices")) VOICES  ·  \(a) / \(b)"
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SPECTRA", "Morphing hybrid synth", status: status)
            HStack(spacing: KitFaceLayout.gap) {
                SpectraSourcePanel(source: "A")
                SpectraPad(instance: instance)
                    .frame(width: 262)
                SpectraSourcePanel(source: "B")
            }
            .frame(height: 196)
            HStack(spacing: KitFaceLayout.gap) {
                morph.frame(width: 512)
                filter
            }
            .frame(height: 150)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(padding: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        FaceSyncTitle("MOD ENVELOPE", sync: "spectra.mSync")
                        FaceEnvBlock(nil, clock: clock, ids: ["spectra.mA", "spectra.mD", "spectra.mS", "spectra.mR"],
                                     extra: [("spectra.envMotion", "› MOTION")], knob: 32, curve: 26,
                                     sync: FaceEnvSync(toggle: "spectra.mSync", attack: "spectra.mAdiv", decay: "spectra.mDdiv", release: "spectra.mRdiv"))
                    }
                }
                .frame(width: 236)
                FacePlate("AMP ENVELOPE", titleSize: 14, padding: 8) {
                    FaceEnvBlock(nil, clock: clock, ids: ["spectra.aA", "spectra.aD", "spectra.aS", "spectra.aR"], knob: 34, curve: 26)
                }
                .frame(width: 214)
                FacePlate(padding: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        FaceSyncTitle("LFO", sync: "spectra.lfoSync")
                        HStack(alignment: .top, spacing: 6) {
                            // One slot: the rate in Hz, or the note value while SYNC is on.
                            if face.on("spectra.lfoSync") {
                                KitFaceKnob("spectra.lfoDiv", size: 42, label: "LFO RATE", caption: "4 BARS – 1/64", labelSize: 9.5)
                            } else {
                                KitFaceKnob("spectra.lfoRate", size: 42, label: "LFO RATE", caption: "0.02 – 20 Hz", labelSize: 9.5)
                            }
                            KitFaceKnob("spectra.vibrato", size: 42, label: "VIBRATO", labelSize: 9.5)
                        }
                    }
                }
                .frame(width: 128)
                FacePlate("EFFECTS", titleSize: 14, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("spectra.chorus", size: 42, label: "CHORUS", labelSize: 9.5)
                        KitFaceKnob("spectra.space", size: 42, label: "SPACE", labelSize: 9.5)
                    }
                }
                .frame(width: 122)
                FacePlate("VOICE", titleSize: 14, padding: 8) {
                    FaceVoiceControls("spectra", knob: 34, volume: 58, voicesUnit: "", spacing: 6)
                }
            }
            .frame(height: 134)
            FacePiano(instance: instance, lowest: 36, whites: 36)
        }
    }

    private var morph: some View {
        FacePlate(padding: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    FaceTitle("MORPH", size: 15)
                    KitFaceKnob("spectra.morph", size: 74, label: "MORPH", labelSize: 11)
                        .frame(maxWidth: .infinity)
                }
                .frame(width: 92)
                FaceDivider()
                VStack(alignment: .leading, spacing: 2) {
                    FaceTitle("MORPH ENV", size: 14)
                    FaceEnvBlock(nil, clock: clock, ids: ["spectra.pA", "spectra.pD", "spectra.pS", "spectra.pR"],
                                 labels: ["A", "D", "S", "R"], extra: [("spectra.morphEnv", "DEPTH")], knob: 32, curve: 30)
                }
                FaceDivider()
                VStack(alignment: .leading, spacing: 2) {
                    FaceSyncTitle("MORPH LFO", sync: "spectra.morphSync")
                    FaceLFOCurve(clock: clock, rate: "spectra.morphRate", depth: "spectra.morphLFO",
                                 sync: (toggle: "spectra.morphSync", division: "spectra.morphDiv"))
                        .frame(height: 30)
                    HStack(alignment: .top, spacing: 4) {
                        // One slot: the rate in Hz, or the note value while SYNC is on.
                        KitFaceKnob(face.on("spectra.morphSync") ? "spectra.morphDiv" : "spectra.morphRate", size: 36, label: "RATE", labelSize: 9.5)
                            .frame(maxWidth: .infinity)
                        KitFaceKnob("spectra.morphLFO", size: 36, label: "AMOUNT", labelSize: 9.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 140)
            }
        }
    }

    private var filter: some View {
        FacePlate(padding: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        FaceTitle("FILTER", size: 15)
                        FaceKeys("spectra.mode", height: 24, fontSize: 10)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("spectra.cutoff", size: 62, label: "CUTOFF", caption: "30 Hz – 18 kHz")
                        KitFaceKnob("spectra.reso", size: 52, label: "RESONANCE")
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(width: 200)
                FaceDivider()
                VStack(alignment: .leading, spacing: 2) {
                    FaceTitle("FILTER ENV", size: 14)
                    FaceEnvBlock(nil, clock: clock, ids: ["spectra.fA", "spectra.fD", "spectra.fS", "spectra.fR"],
                                 labels: ["A", "D", "S", "R"], extra: [("spectra.fEnv", "DEPTH")], knob: 32, curve: 30)
                }
            }
        }
    }
}

/// One of SPECTRA's two sources.
private struct SpectraSourcePanel: View {
    let source: String

    var body: some View {
        FacePlate("SOURCE \(source)", titleSize: 19, padding: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    FaceLabel("ENGINE", size: 11.5)
                    FaceKeys("spectra.engine\(source)", height: 28, fontSize: 10)
                }
                HStack(alignment: .top, spacing: 2) {
                    KitFaceKnob("spectra.tune\(source)", size: 50, label: "TUNE", caption: "±24 st", format: .semitones)
                        .frame(maxWidth: .infinity)
                    KitFaceKnob("spectra.shape\(source)", size: 50, label: "SHAPE").frame(maxWidth: .infinity)
                    KitFaceKnob("spectra.color\(source)", size: 50, label: "COLOR").frame(maxWidth: .infinity)
                    KitFaceKnob("spectra.motion\(source)", size: 50, label: "MOTION").frame(maxWidth: .infinity)
                    KitFaceKnob("spectra.level\(source)", size: 50, label: "LEVEL").frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// SPECTRA's perform pad: X moves the morph from A to B, Y the brightness. The live wave
/// (or the patch's own) runs faintly under the grid.
private struct SpectraPad: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var feed: FaceWaveFeed
    @State private var dragging = false

    init(instance: KitInstance) {
        self.instance = instance
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: 1024)))
    }

    var body: some View {
        let x = face.value("spectra.perfX") / 100, y = face.value("spectra.perfY") / 100
        let a = Spectra.engines[min(max(face.index("spectra.engineA"), 0), 3)]
        let b = Spectra.engines[min(max(face.index("spectra.engineB"), 0), 3)]
        FacePlate(padding: 8, fit: false) {
            VStack(spacing: 6) {
                Text("A  ‹  MORPH  ›  B")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
                HStack(spacing: 6) {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.up").font(.system(size: 9, weight: .bold))
                        Text("BRIGHT").font(.system(size: 10, weight: .heavy)).fixedSize().rotationEffect(.degrees(-90)).frame(width: 14, height: 56)
                        Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    pad(x: x, y: y, a: a, b: b)
                }
                HStack(spacing: 8) {
                    readout("PERFORM X", Int((x * 100).rounded()))
                    readout("PERFORM Y", Int((y * 100).rounded()))
                }
            }
        }
    }

    private func pad(x: Double, y: Double, a: String, b: String) -> some View {
        let wave = feed.picture
        let color = accent
        let ink = palette.textPrimary
        return GeometryReader { g in
            Canvas { ctx, size in
                let r = CGRect(origin: .zero, size: size)
                if wave.live {
                    FaceWaveDraw.line(ctx, wave.scope, in: r.insetBy(dx: 6, dy: size.height * 0.22), color: color.opacity(0.35), glow: false, width: 1.2)
                }
                var grid = Path()
                grid.move(to: CGPoint(x: size.width / 2, y: 0)); grid.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                grid.move(to: CGPoint(x: 0, y: size.height / 2)); grid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(grid, with: .color(ink.opacity(0.18)), lineWidth: 1)
                ctx.draw(Text(a).font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.8)), at: CGPoint(x: 8, y: 8), anchor: .topLeading)
                ctx.draw(Text(b).font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.8)), at: CGPoint(x: size.width - 8, y: 8), anchor: .topTrailing)
                ctx.draw(Text("A").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.55)), at: CGPoint(x: 8, y: size.height - 8), anchor: .bottomLeading)
                ctx.draw(Text("B").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.55)), at: CGPoint(x: size.width - 8, y: size.height - 8), anchor: .bottomTrailing)
                let c = CGPoint(x: x * size.width, y: (1 - y) * size.height)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 17, y: c.y - 17, width: 34, height: 34)), with: .color(color.opacity(0.2)))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)), with: .color(color))
            }
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(palette.isLight ? 0.12 : 0.16)))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    guard pressGate.admit(gs.startLocation) else { return }
                    if !dragging { dragging = true; face.begin() }
                    let nx = Double(min(max(gs.location.x / max(g.size.width, 1), 0), 1))
                    let ny = Double(1 - min(max(gs.location.y / max(g.size.height, 1), 0), 1))
                    face.set("spectra.perfX", nx * 100)
                    face.set("spectra.perfY", ny * 100)
                }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if dragging { face.end() }
                    dragging = false
                })
            .accessibilityElement()
            .accessibilityLabel("Perform pad")
            .accessibilityValue("X \(Int(x * 100)) percent, Y \(Int(y * 100)) percent")
        }
        .padding(3)
        .neuInset(palette.well, corner: 11, depth: 1.5)
    }

    private func readout(_ title: String, _ value: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(palette.textPrimary)
            Text("\(value)%").font(.system(size: 12, weight: .heavy)).monospacedDigit().foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .neuRaised(palette.control, corner: 12, depth: 1.5)
    }
}

// MARK: VECTOR

private struct VectorFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    /// Held, not watched: only the envelope and LFO pictures redraw as it ticks.
    @StateObject private var clockHold: FaceHold<FaceNoteClock>
    private var clock: FaceNoteClock { clockHold.value }

    init(instance: KitInstance) {
        self.instance = instance
        _clockHold = StateObject(wrappedValue: FaceHold(FaceNoteClock(instance)))
    }

    private var status: String {
        let x = face.value("vector.x"), y = face.value("vector.y")
        let s = Vector.shares(x: Float(x), y: Float(y))
        let p = { (v: Float) in "\(Int((v * 100).rounded()))%" }
        return "LIVE:  OSC1 \(p(s.0))   OSC2 \(p(s.1))   OSC3 \(p(s.2))     |     VECTOR  X \(String(format: "%+.2f", x))   Y \(String(format: "%+.2f", y))"
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("VECTOR", "Three-oscillator vector synth", status: status)
            HStack(spacing: KitFaceLayout.gap) {
                VStack(spacing: KitFaceLayout.gap) {
                    ForEach(1...3, id: \.self) { o in VectorOsc(index: o) }
                }
                .frame(width: 338)
                VectorPad(instance: instance)
                VStack(spacing: KitFaceLayout.gap) {
                    FacePlate("MIX", rule: true, titleSize: 15, padding: 8) {
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("vector.ring", size: 40, label: "RING 1×2", top: true).frame(maxWidth: .infinity)
                            KitFaceKnob("vector.width", size: 40, label: "PULSE WIDTH", top: true).frame(maxWidth: .infinity)
                            KitFaceKnob("vector.drive", size: 40, label: "DRIVE", top: true).frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 82)
                    FacePlate("VECTOR MOTION", rule: true, titleSize: 15, padding: 8) {
                        VStack(spacing: 6) {
                            FaceKeys("vector.motion", height: 26, fontSize: 10)
                            HStack(spacing: 10) {
                                FaceLabel("MOTION\nRATE", size: 9.5)
                                KitFaceKnob("vector.motionRate", size: 40, label: "")
                                FaceLabel("MOTION\nDEPTH", size: 9.5)
                                KitFaceKnob("vector.motionDepth", size: 40, label: "")
                            }
                        }
                    }
                }
                .frame(width: 318)
            }
            .frame(height: 186)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(padding: 8) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            FaceTitle("FILTER 1", size: 15, rule: true)
                            FaceKeys("vector.routing", height: 26, fontSize: 10)
                        }
                        .frame(width: 170)
                        KitFaceKnob("vector.cut1", size: 44, label: "CUTOFF 1", top: true, labelSize: 9.5)
                        KitFaceKnob("vector.res1", size: 44, label: "RESO 1", top: true, labelSize: 9.5)
                    }
                }
                .frame(width: 338)
                FacePlate(padding: 8) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            FaceTitle("FILTER 2", size: 15, rule: true)
                            FaceKeys("vector.mode2", height: 26, fontSize: 10)
                        }
                        .frame(width: 300)
                        KitFaceKnob("vector.cut2", size: 44, label: "CUTOFF 2", top: true, labelSize: 9.5)
                        KitFaceKnob("vector.res2", size: 44, label: "RESO 2", top: true, labelSize: 9.5)
                        KitFaceKnob("vector.blend", size: 44, label: "FILTER BLEND", top: true, labelSize: 9.5)
                        KitFaceKnob("vector.fEnv", size: 44, label: "FILTER ENV", top: true, labelSize: 9.5)
                    }
                }
            }
            .frame(height: 72)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("FILTER ENVELOPE", rule: true, titleSize: 14, padding: 8) {
                    FaceEnvBlock(nil, clock: clock, ids: ["vector.fA", "vector.fD", "vector.fS", "vector.fR"], knob: 36, curve: 16, times: .time)
                }
                FacePlate("AMP ENVELOPE", rule: true, titleSize: 14, padding: 8) {
                    FaceEnvBlock(nil, clock: clock, ids: ["vector.aA", "vector.aD", "vector.aS", "vector.aR"], knob: 36, curve: 16, times: .time)
                }
                FacePlate("LFOS", rule: true, titleSize: 14, padding: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        KitFaceKnob("vector.lfo1", size: 46, label: "LFO 1 RATE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("vector.lfo2", size: 46, label: "LFO 2 RATE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 230)
            }
            .frame(height: 104)
            HStack(spacing: KitFaceLayout.gap) {
                VectorMatrix()
                    .frame(width: 520)
                FacePlate("VOICE", rule: true, titleSize: 15, padding: 8) {
                    FaceVoiceControls("vector", knob: 40, volume: 62, top: true, spacing: 8)
                }
            }
            .frame(height: 130)
            FacePiano(instance: instance, lowest: 36, whites: 36)
        }
    }
}

/// One of VECTOR's three oscillators.
private struct VectorOsc: View {
    let index: Int

    var body: some View {
        FacePlate(padding: 6) {
            HStack(spacing: 10) {
                FaceTitle("OSC \(index)", size: 16, rule: true)
                    .frame(width: 78, alignment: .leading)
                VStack(spacing: 1) {
                    FaceLabel("SHAPE", size: 9)
                    FaceSelector("vector.shape\(index)", width: 88, height: 32, fontSize: 10)
                }
                KitFaceKnob("vector.coarse\(index)", size: 34, label: "TUNE", top: true, format: .semitones, labelSize: 9)
                KitFaceKnob("vector.fine\(index)", size: 34, label: "FINE", top: true, format: .cents, labelSize: 9)
            }
        }
    }
}

/// VECTOR's pad: the triangle of the three oscillators, the dot that mixes them (drag it), the
/// live wave faintly inside, and the X / Y readouts.
private struct VectorPad: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var feed: FaceWaveFeed
    @State private var dragging = false

    init(instance: KitInstance) {
        self.instance = instance
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: 1024)))
    }

    var body: some View {
        let x = face.value("vector.x"), y = face.value("vector.y")
        let shares = Vector.shares(x: Float(x), y: Float(y))
        FacePlate(padding: 8, fit: false) {
            ZStack(alignment: .topTrailing) {
                triangle(x: x, y: y, shares: shares)
                VStack(spacing: 8) {
                    readout("VECTOR X", x)
                    readout("VECTOR Y", y)
                }
                .padding(.top, 14)
            }
        }
    }

    private func readout(_ title: String, _ v: Double) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.textPrimary)
            Text(String(format: "%+.2f", v)).font(.system(size: 14, weight: .heavy)).monospacedDigit().foregroundStyle(palette.textPrimary)
        }
        .frame(width: 74, height: 40)
        .neuRaised(palette.control, corner: 8, depth: 2)
    }

    /// Corners: 1 top, 2 bottom left, 3 bottom right (the DSP's own map: Vector.shares).
    private func triangle(x: Double, y: Double, shares: (Float, Float, Float)) -> some View {
        let wave = feed.picture
        let color = accent
        let ink = palette.textPrimary
        return GeometryReader { g in
            let side = min(g.size.width - 90, g.size.height - 36)
            let origin = CGPoint(x: 10 + (g.size.width - 90 - side) / 2, y: 18)
            Canvas { ctx, _ in
                let pt = { (vx: Double, vy: Double) -> CGPoint in
                    CGPoint(x: origin.x + CGFloat((vx + 1) / 2) * side, y: origin.y + CGFloat(1 - (vy + 1) / 2) * side)
                }
                let top = pt(0, 1), left = pt(-1, -1), right = pt(1, -1)
                var tri = Path()
                tri.move(to: top); tri.addLine(to: left); tri.addLine(to: right); tri.closeSubpath()
                ctx.fill(tri, with: .linearGradient(Gradient(colors: [FaceGlass.top, FaceGlass.bottom]),
                                                     startPoint: top, endPoint: CGPoint(x: top.x, y: left.y)))
                var spokes = Path()
                let mid = CGPoint(x: (top.x + left.x + right.x) / 3, y: (top.y + left.y + right.y) / 3)
                for c in [top, left, right] { spokes.move(to: mid); spokes.addLine(to: c) }
                spokes.move(to: CGPoint(x: (top.x + left.x) / 2, y: (top.y + left.y) / 2)); spokes.addLine(to: right)
                spokes.move(to: CGPoint(x: (top.x + right.x) / 2, y: (top.y + right.y) / 2)); spokes.addLine(to: left)
                ctx.stroke(spokes, with: .color(Color.white.opacity(0.12)), lineWidth: 0.8)
                if wave.live {
                    let band = CGRect(x: left.x + side * 0.18, y: left.y - side * 0.42, width: side * 0.64, height: side * 0.3)
                    FaceWaveDraw.line(ctx, wave.scope, in: band, color: color.opacity(0.5), glow: false, width: 1.1)
                }
                ctx.stroke(tri, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
                ctx.stroke(tri, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                for c in [top, left, right] {
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(Color.white))
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(color), lineWidth: 1.5)
                }
                let pen = ctx
                let label = { (name: String, share: Float, at: CGPoint, anchor: UnitPoint) in
                    let t = Text("\(name)\n\(Int((share * 100).rounded())) %").font(.system(size: 11, weight: .heavy)).foregroundColor(ink)
                    pen.draw(t, at: at, anchor: anchor)
                }
                label("OSC 1", shares.0, CGPoint(x: top.x, y: top.y - 4), .bottom)
                label("OSC 2", shares.1, CGPoint(x: left.x - 2, y: left.y + 4), .topLeading)
                label("OSC 3", shares.2, CGPoint(x: right.x + 2, y: right.y + 4), .topTrailing)
                let dot = pt(x, y)
                ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 14, y: dot.y - 14, width: 28, height: 28)), with: .color(color.opacity(0.3)))
                ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 8, y: dot.y - 8, width: 16, height: 16)), with: .color(Color.white))
                ctx.stroke(Path(ellipseIn: CGRect(x: dot.x - 8, y: dot.y - 8, width: 16, height: 16)), with: .color(color), lineWidth: 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    guard pressGate.admit(gs.startLocation) else { return }
                    if !dragging { dragging = true; face.begin() }
                    let nx = Double((gs.location.x - origin.x) / max(side, 1)) * 2 - 1
                    let ny = 1 - Double((gs.location.y - origin.y) / max(side, 1)) * 2
                    face.set("vector.x", min(max(nx, -1), 1))
                    face.set("vector.y", min(max(ny, -1), 1))
                }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if dragging { face.end() }
                    dragging = false
                })
            .accessibilityElement()
            .accessibilityLabel("Vector pad")
            .accessibilityValue("X \(String(format: "%+.2f", x)), Y \(String(format: "%+.2f", y))")
        }
    }
}

/// VECTOR's four mod slots: FROM, TO, AMOUNT.
private struct VectorMatrix: View {
    var body: some View {
        FacePlate(padding: 8) {
            VStack(spacing: 2) {
                HStack(spacing: 8) {
                    Color.clear.frame(width: 76, height: 1)
                    FaceLabel("FROM", size: 10.5).frame(maxWidth: .infinity)
                    FaceLabel("TO", size: 10.5).frame(maxWidth: .infinity)
                    FaceLabel("AMOUNT", size: 10.5).frame(width: 90)
                }
                ForEach(1...4, id: \.self) { s in
                    HStack(spacing: 8) {
                        FaceTitle("MOD \(s)", size: 13, rule: true).frame(width: 76, alignment: .leading)
                        FaceSelector("vector.src\(s)", width: 150, height: 26, fontSize: 9.5).frame(maxWidth: .infinity)
                        FaceSelector("vector.dst\(s)", width: 150, height: 26, fontSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("vector.amt\(s)", size: 26, label: "").frame(width: 90)
                    }
                    .frame(height: 27)
                }
            }
        }
    }
}

// MARK: VOLT

private struct VoltFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FaceMeterPoll

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    private var engine: String { Volt.engines[min(max(face.index("volt.engine"), 0), Volt.engines.count - 1)] }

    /// "ANALOG · CUTOFF 2.40 kHz" on the screen.
    private var caption: String {
        let parts = FaceFormat.auto.parts(face.value("volt.cutoff"), face.spec("volt.cutoff"))
        let unit: String = parts.unit ?? ""
        return engine + "  ·  CUTOFF " + parts.value + " " + unit
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            top.frame(height: 82)
            HStack(spacing: 12) {
                Text("ENGINE").font(.system(size: 15, weight: .heavy)).foregroundStyle(palette.textPrimary)
                FaceKeys("volt.engine", height: 28, fontSize: 11.5, lamp: false)
                    .frame(width: 470)
            }
            .frame(height: 30)
            HStack(spacing: KitFaceLayout.gap) {
                oscillators.frame(width: 408)
                filter.frame(width: 228)
                VStack(spacing: KitFaceLayout.gap) {
                    FacePlate("FILTER ENVELOPE", titleSize: 15, padding: 8) {
                        HStack(alignment: .top, spacing: 4) {
                            ForEach(Array(["volt.fA", "volt.fD", "volt.fS", "volt.fR"].enumerated()), id: \.offset) { k, id in
                                KitFaceKnob(id, size: 50, label: ["ATTACK", "DECAY", "SUSTAIN", "RELEASE"][k], top: true,
                                         format: k == 2 ? .auto : .time).frame(maxWidth: .infinity)
                            }
                        }
                    }
                    FacePlate("AMP ENVELOPE", titleSize: 15, padding: 8) {
                        HStack(alignment: .top, spacing: 2) {
                            ForEach(Array(["volt.aA", "volt.aD", "volt.aS", "volt.aR", "volt.velocity"].enumerated()), id: \.offset) { k, id in
                                KitFaceKnob(id, size: 46, label: ["ATTACK", "DECAY", "SUSTAIN", "RELEASE", "VELOCITY"][k], top: true,
                                         format: k == 2 || k == 4 ? .auto : .time).frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }
            .frame(height: 300)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("LFO", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 2) {
                        KitFaceKnob("volt.lfoShape", size: 46, label: "LFO SHAPE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("volt.lfoRate", size: 42, label: "LFO RATE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("volt.vibrato", size: 42, label: "VIBRATO", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("volt.lfoFilter", size: 42, label: "LFO › FILTER", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("volt.lfoShape2", size: 42, label: "LFO › SHAPE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob("volt.wheel", size: 42, label: "WHEEL › VIBRATO", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 452)
                FacePlate("EFFECTS", titleSize: 15, padding: 8) {
                    KitFaceKnob("volt.chorus", size: 46, label: "CHORUS", top: true)
                }
                .frame(width: 112)
                FacePlate("VOICE", titleSize: 15, padding: 8) {
                    FaceVoiceControls("volt", knob: 40, volume: 56, top: true, spacing: 6)
                }
            }
            .frame(height: 118)
            FacePiano(instance: instance, lowest: 36, whites: 36)
        }
    }

    private var top: some View {
        HStack(spacing: KitFaceLayout.gap) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 4, height: 44)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("VOLT").font(.system(size: 36, weight: .black)).foregroundStyle(palette.textPrimary)
                        Text("CLASSIC SUBTRACTIVE SYNTH").font(.system(size: 11, weight: .semibold)).kerning(1.2)
                            .foregroundStyle(palette.textPrimary.opacity(0.85))
                    }
                }
                HStack(spacing: 6) {
                    KitFaceLamp(on: meters.voices > 0, size: 7)
                    Text("LIVE  |  ENGINE: \(engine)  |  VOICES: \(face.index("volt.voices"))  |  OUTPUT: \(String(format: "%.1f", face.value("volt.volume"))) dB")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(width: 270, alignment: .leading)
            FaceScopeScreen(instance: instance, caption: caption, note: 48)
        }
    }

    private var oscillators: some View {
        FacePlate("OSCILLATORS", titleSize: 16, padding: 8) {
            VStack(spacing: 6) {
                HStack(alignment: .top, spacing: 4) {
                    KitFaceKnob("volt.shapeA", size: 54, label: "OSC A", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.shapeB", size: 54, label: "OSC B", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.detune", size: 48, label: "B TUNE", top: true, format: .semitones).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.fine", size: 48, label: "B FINE", top: true, format: .cents).frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 4) {
                    KitFaceKnob("volt.mix", size: 70, label: "OSC MIX", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.width", size: 50, label: "PULSE WIDTH", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.noise", size: 50, label: "NOISE", top: true).frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 6) {
                    group("SYNC") {
                        KitFaceKnob("volt.syncPitch", size: 34, label: "SYNC PITCH", top: true, format: .semitones, labelSize: 8)
                        KitFaceKnob("volt.syncEnv", size: 34, label: "SYNC ENV", top: true, format: .semitones, labelSize: 8)
                    }
                    FaceDivider()
                    group("TABLE") {
                        KitFaceKnob("volt.table", size: 34, label: "TABLE POS", top: true, format: .plain(1), labelSize: 8)
                        KitFaceKnob("volt.tableEnv", size: 34, label: "TABLE ENV", top: true, format: .signed(1), labelSize: 8)
                    }
                    FaceDivider()
                    group("FM") {
                        KitFaceKnob("volt.fmRatio", size: 34, label: "FM RATIO", top: true, format: .plain(2), labelSize: 8)
                        KitFaceKnob("volt.fmDepth", size: 34, label: "FM DEPTH", top: true, format: .plain(1), labelSize: 8)
                        KitFaceKnob("volt.fmEnv", size: 34, label: "FM ENV", top: true, format: .signed(1), labelSize: 8)
                    }
                }
                .padding(6)
                .neuInset(palette.well, corner: 10, depth: 1.5)
            }
        }
    }

    private func group<V: View>(_ title: String, @ViewBuilder _ knobs: () -> V) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 11.5, weight: .heavy)).foregroundStyle(palette.textPrimary)
            HStack(alignment: .top, spacing: 2) { knobs() }
        }
        .frame(maxWidth: .infinity)
    }

    private var filter: some View {
        FacePlate("FILTER", titleSize: 16, padding: 8) {
            VStack(spacing: 8) {
                FaceKeys("volt.mode", height: 26, fontSize: 10.5)
                HStack(alignment: .center, spacing: 4) {
                    KitFaceKnob("volt.cutoff", size: 82, label: "CUTOFF", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.reso", size: 56, label: "RESONANCE", top: true).frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 4) {
                    KitFaceKnob("volt.envAmt", size: 56, label: "FILTER ENV", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob("volt.keyTrack", size: 56, label: "KEY TRACK", top: true).frame(maxWidth: .infinity)
                }
            }
        }
    }
}
