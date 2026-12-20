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
    let instance: KitInstance

    private static func source(_ s: String) -> FaceHUDSection {
        FaceHUDSection("Source \(s)", [
            .choice("spectra.engine\(s)", "Engine"),
            .ring("spectra.tune\(s)", "Tune", .semitones), .ring("spectra.shape\(s)", "Shape"),
            .ring("spectra.color\(s)", "Color"), .ring("spectra.motion\(s)", "Motion"), .slider("spectra.level\(s)", "Level")])
    }

    private static let sections: [FaceHUDSection] = [
        source("A"),
        source("B"),
        FaceHUDSection("Morph", [
            .ring("spectra.morph", "Morph"),
            .either("spectra.morphSync", .ring("spectra.morphDiv", "LFO rate"), .ring("spectra.morphRate", "LFO rate")),
            .ring("spectra.morphLFO", "LFO amount"), .ring("spectra.morphEnv", "Env depth"),
            .ring("spectra.pA", "Env attack", .seconds), .ring("spectra.pD", "Env decay", .seconds),
            .ring("spectra.pS", "Env sustain"), .ring("spectra.pR", "Env release", .seconds),
            .toggle("spectra.morphSync", "LFO sync")]),
        FaceHUDSection("Filter", [
            .choice("spectra.mode", "Type"),
            .ring("spectra.cutoff", "Cutoff"), .ring("spectra.reso", "Resonance"), .ring("spectra.fEnv", "Env depth"),
            .ring("spectra.fA", "Env attack", .seconds), .ring("spectra.fD", "Env decay", .seconds),
            .ring("spectra.fS", "Env sustain"), .ring("spectra.fR", "Env release", .seconds)]),
        .envelope("Mod envelope", ["spectra.mA", "spectra.mD", "spectra.mS", "spectra.mR"], times: .seconds,
                  sync: FaceEnvSync(toggle: "spectra.mSync", attack: "spectra.mAdiv", decay: "spectra.mDdiv", release: "spectra.mRdiv"),
                  extra: [.ring("spectra.envMotion", "› Motion")]),
        .envelope("Amp envelope", ["spectra.aA", "spectra.aD", "spectra.aS", "spectra.aR"], times: .seconds),
        FaceHUDSection("LFO", [
            .either("spectra.lfoSync", .ring("spectra.lfoDiv", "Rate"), .ring("spectra.lfoRate", "Rate")),
            .ring("spectra.vibrato", "Vibrato"), .toggle("spectra.lfoSync", "Sync")]),
        FaceHUDSection("Effects", [.ring("spectra.chorus", "Chorus"), .ring("spectra.space", "Space")]),
        .voice("spectra"),
    ]

    var body: some View {
        FaceHUDLayout(sections: Self.sections) {
            SpectraPad(instance: instance)
        } below: {
            FacePiano(instance: instance, lowest: 36, whites: 36).frame(height: 116)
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
        .stockHybridWell(palette.well, corner: 11)
    }

    private func readout(_ title: String, _ value: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(palette.textPrimary)
            Text("\(value)%").font(.system(size: 12, weight: .heavy)).monospacedDigit().foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .stockHybridPlate(palette.control, corner: 12)
    }
}

// MARK: VECTOR

private struct VectorFace: View {
    let instance: KitInstance

    private static func osc(_ i: Int) -> FaceHUDSection {
        FaceHUDSection("Osc \(i)", [.choice("vector.shape\(i)", "Shape"),
                                    .ring("vector.coarse\(i)", "Tune", .semitones), .ring("vector.fine\(i)", "Fine", .cents)])
    }

    private static let matrix: [FaceHUDItem] = (1...4).map { m -> FaceHUDItem in .ring("vector.amt\(m)", "Mod \(m)") }
        + (1...4).flatMap { m -> [FaceHUDItem] in [.choice("vector.src\(m)", "From \(m)"), .choice("vector.dst\(m)", "To \(m)")] }

    private static let sections: [FaceHUDSection] = [
        osc(1), osc(2), osc(3),
        FaceHUDSection("Mix", [.ring("vector.ring", "Ring 1×2"), .ring("vector.width", "Pulse width"), .ring("vector.drive", "Drive")]),
        FaceHUDSection("Motion", [.choice("vector.motion", "Motion"), .ring("vector.motionRate", "Rate"), .ring("vector.motionDepth", "Depth")]),
        FaceHUDSection("Filters", [
            .choice("vector.routing", "Filter 1"), .choice("vector.mode2", "Filter 2"),
            .ring("vector.cut1", "Cutoff 1"), .ring("vector.res1", "Reso 1"), .ring("vector.cut2", "Cutoff 2"), .ring("vector.res2", "Reso 2"),
            .ring("vector.blend", "Blend"), .ring("vector.fEnv", "Env amount")]),
        .envelope("Filter envelope", ["vector.fA", "vector.fD", "vector.fS", "vector.fR"], times: .time),
        .envelope("Amp envelope", ["vector.aA", "vector.aD", "vector.aS", "vector.aR"], times: .time),
        FaceHUDSection("LFOs", [.ring("vector.lfo1", "LFO 1 rate"), .ring("vector.lfo2", "LFO 2 rate")]),
        FaceHUDSection("Matrix", matrix),
        .voice("vector"),
    ]

    var body: some View {
        FaceHUDLayout(sections: Self.sections) {
            VectorPad(instance: instance)
        } below: {
            FacePiano(instance: instance, lowest: 36, whites: 36).frame(height: 116)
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
        .stockHybridPlate(palette.control, corner: 8)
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

// MARK: VOLT

private struct VoltFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    private var engine: String { Volt.engines[min(max(face.index("volt.engine"), 0), Volt.engines.count - 1)] }

    /// "ANALOG · CUTOFF 2.40 kHz" on the screen.
    private var caption: String {
        let parts = FaceFormat.auto.parts(face.value("volt.cutoff"), face.spec("volt.cutoff"))
        let unit: String = parts.unit ?? ""
        return engine + "  ·  CUTOFF " + parts.value + " " + unit
    }

    private static let sections: [FaceHUDSection] = [
        FaceHUDSection("Oscillators", [
            .choice("volt.engine", "Engine"),
            .ring("volt.shapeA", "Osc A"), .ring("volt.shapeB", "Osc B"),
            .ring("volt.detune", "Detune", .semitones), .ring("volt.fine", "Fine", .cents),
            .slider("volt.mix", "Mix"), .ring("volt.width", "Width"), .ring("volt.noise", "Noise")]),
        FaceHUDSection("Sync, table, FM", [
            .ring("volt.syncPitch", "Sync pitch", .semitones), .ring("volt.syncEnv", "Sync env", .semitones),
            .ring("volt.table", "Table pos"), .ring("volt.tableEnv", "Table env"),
            .ring("volt.fmRatio", "FM ratio"), .ring("volt.fmDepth", "FM depth"), .ring("volt.fmEnv", "FM env")]),
        FaceHUDSection("Filter", [
            .choice("volt.mode", "Type"),
            .ring("volt.cutoff", "Cutoff"), .ring("volt.reso", "Resonance"), .ring("volt.envAmt", "Env amount"), .ring("volt.keyTrack", "Key track")]),
        .envelope("Filter envelope", ["volt.fA", "volt.fD", "volt.fS", "volt.fR"], times: .time),
        .envelope("Amp envelope", ["volt.aA", "volt.aD", "volt.aS", "volt.aR"], times: .time, extra: [.ring("volt.velocity", "Velocity")]),
        FaceHUDSection("LFO", [
            .ring("volt.lfoShape", "Shape"), .ring("volt.lfoRate", "Rate"), .ring("volt.vibrato", "Vibrato"),
            .ring("volt.lfoFilter", "› Filter"), .ring("volt.lfoShape2", "› Shape"), .ring("volt.wheel", "Wheel › vibrato")]),
        FaceHUDSection("Effects", [.ring("volt.chorus", "Chorus")]),
        .voice("volt"),
    ]

    var body: some View {
        FaceHUDLayout(sections: Self.sections) {
            FaceScopeScreen(instance: instance, caption: caption, note: 48)
        } below: {
            FacePiano(instance: instance, lowest: 36, whites: 36).frame(height: 116)
        }
    }
}
