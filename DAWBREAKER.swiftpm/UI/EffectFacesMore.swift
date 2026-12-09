// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - QUADPRESS, HALO, TAPGRID and MANGLE faces
//
// Laid out after their approved designs from the shared face pieces (UI/InstrumentFaceKit.swift,
// UI/EffectFaces.swift). Every screen is live: QUADPRESS draws each band's gain reduction over
// the moving spectrum, HALO's decay picture glows with the tail, TAPGRID's taps flash as each
// echo sounds, MANGLE's dot rides the drive curve with the input and its filter peak follows the
// envelope and LFO as they move it. The status badge says ACTIVE only while sound goes through.

extension FaceAccent {
    static let quadPress = FaceAccent(light: Color(red: 0.84, green: 0.40, blue: 0.32), dark: Color(red: 0.98, green: 0.56, blue: 0.46))
    static let halo = FaceAccent(light: Color(red: 0.76, green: 0.34, blue: 0.54), dark: Color(red: 0.95, green: 0.56, blue: 0.76))
    static let tapGrid = FaceAccent(light: Color(red: 0.08, green: 0.53, blue: 0.50), dark: Color(red: 0.30, green: 0.82, blue: 0.76))
    static let mangle = FaceAccent(light: Color(red: 0.86, green: 0.44, blue: 0.16), dark: Color(red: 0.98, green: 0.60, blue: 0.30))
}

extension InstrumentFaces {
    @MainActor static func quadPress(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .quadPress) { QuadPressFace(instance: i) })
    }
    @MainActor static func halo(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .halo) { HaloFace(instance: i) })
    }
    @MainActor static func tapGrid(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .tapGrid, design: CGSize(width: 1020, height: 574)) { TapGridFace(instance: i) })
    }
    @MainActor static func mangle(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .mangle) { MangleFace(instance: i) })
    }
}

/// A plug-in's meters as numbers, polled 60 times a second (publishes only on change). QUADPRESS,
/// TAPGRID and DEFUSE.
final class FaceMeterRow: ObservableObject {
    @Published private(set) var values: [Float]
    private weak var instance: KitInstance?
    private var subscription: AnyCancellable?
    private let range: Range<Int>
    private let step: Float

    init(_ instance: KitInstance, _ range: Range<Int>, step: Float) {
        self.instance = instance
        self.range = range
        self.step = step
        values = [Float](repeating: 0, count: range.count)
        subscription = FaceRefresh.meters.frames.sink { [weak self] in self?.tick() }
    }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        guard range.enumerated().contains(where: { offset, slot in (m[slot] / step).rounded() * step != values[offset] }) else { return }
        let v = range.map { (m[$0] / step).rounded() * step }
        values = v
    }
}

/// A row title with a value on the right (GAIN REDUCTION  −6.8 dB).
private struct FaceReadoutRow: View {
    @PaletteWatch() private var palette: ColorPalette
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textPrimary)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
        }
    }
}

// MARK: QUADPRESS

private struct QuadPressFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @StateObject private var activity: FaceActivity
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _activity = StateObject(wrappedValue: FaceActivity(instance))
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<4, step: 0.1))
    }

    var body: some View {
        let gr = meters.values
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("QUADPRESS", "Four-band compressor / expander", status: activity.active ? "PROCESSING" : "IDLE", lamp: activity.active)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("CROSSOVERS", titleSize: 15, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("quadpress.x1", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("quadpress.x2", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("quadpress.x3", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 400)
                QuadPressScreen(instance: instance, gr: gr)
            }
            .frame(height: 150)
            HStack(spacing: KitFaceLayout.gap) {
                ForEach(1...QuadPress.bands, id: \.self) { b in
                    QuadPressBand(band: b, gr: gr.indices.contains(b - 1) ? gr[b - 1] : 0)
                }
            }
            .frame(height: 355)
            FacePlate(padding: 10) {
                HStack(spacing: 18) {
                    FaceTitle("DETECT", size: 18)
                    FaceKeys("quadpress.detect", height: 34, fontSize: 13, look: .solid, lamp: false).frame(width: 230)
                    FaceDivider()
                    FaceLabel("MIX", size: 13)
                    KitFaceKnob("quadpress.mix", size: 56, label: "")
                    FaceDivider()
                    FaceLabel("OUTPUT", size: 13)
                    KitFaceKnob("quadpress.output", size: 56, label: "")
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// The spectrum split at the crossovers (drag a line to move it), each band's gain reduction
/// pulling down from the top as it happens.
private struct QuadPressScreen: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let gr: [Float]
    @State private var dragging: Int?

    var body: some View {
        let (f1, f2, f3) = QuadPress.crossovers(face.value("quadpress.x1"), face.value("quadpress.x2"), face.value("quadpress.x3"))
        let edges = [20.0, f1, f2, f3, 20_000]
        let color = accent
        let reduction = gr
        FaceScreen(glow: min(1, -(reduction.min() ?? 0) / 12)) {
            GeometryReader { g in
                ZStack {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -54, strength: 0.8)
                        .padding(EdgeInsets(top: 10, leading: 54, bottom: 26, trailing: 16))
                    Canvas { ctx, size in
                        let r = EQPlot.rect(size, top: 10)
                        let ink = FaceGlass.ink
                        var lines = Path()
                        for db in [0.0, -12, -24, -36, -48] {
                            let y = r.minY + CGFloat(-db / 48) * r.height
                            lines.move(to: CGPoint(x: r.minX, y: y)); lines.addLine(to: CGPoint(x: r.maxX, y: y))
                            ctx.draw(Text(db == 0 ? "0 dB" : "\(Int(db)) dB").font(.system(size: 9.5, weight: .semibold)).foregroundColor(ink.opacity(0.85)),
                                     at: CGPoint(x: r.minX - 6, y: y), anchor: .trailing)
                        }
                        ctx.stroke(lines, with: .color(ink.opacity(0.1)), lineWidth: 1)
                        // Each band's gain reduction, live.
                        for b in 0..<4 {
                            let x0 = EQPlot.x(edges[b], r), x1 = EQPlot.x(edges[b + 1], r)
                            let amount = CGFloat(min(max(-(reduction.indices.contains(b) ? reduction[b] : 0) / 24, 0), 1))
                            if amount > 0.004 {
                                let band = CGRect(x: x0 + 3, y: r.minY, width: max(x1 - x0 - 6, 2), height: amount * r.height)
                                ctx.fill(Path(roundedRect: band, cornerRadius: 3),
                                         with: .linearGradient(Gradient(colors: [color.opacity(0.55), color.opacity(0.1)]),
                                                               startPoint: CGPoint(x: band.midX, y: band.minY), endPoint: CGPoint(x: band.midX, y: band.maxY)))
                            }
                        }
                        // Crossover lines and the frequency labels.
                        let labels: [(Double, String)] = [(20, "20 Hz")] + [f1, f2, f3].map { ($0, faceHzText($0)) } + [(20000, "20 kHz")]
                        for (i, item) in labels.enumerated() {
                            let x = EQPlot.x(item.0, r)
                            if i > 0 && i < labels.count - 1 {
                                var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                                let held = dragging == i - 1
                                ctx.stroke(p, with: .color(Color.white.opacity(held ? 1 : 0.8)), style: StrokeStyle(lineWidth: held ? 2 : 1.2, dash: [5, 4]))
                            }
                            let anchor: UnitPoint = i == 0 ? .topLeading : (i == labels.count - 1 ? .topTrailing : .top)
                            ctx.draw(Text(item.1).font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.9)),
                                     at: CGPoint(x: x, y: r.maxY + 5), anchor: anchor)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size, edges: edges))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bands and gain reduction")
    }

    private func drag(_ size: CGSize, edges: [Double]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = EQPlot.rect(size, top: 10)
                if dragging == nil {
                    var best = -1, bestD = CGFloat(30)
                    for k in 0..<3 {
                        let d = abs(EQPlot.x(edges[k + 1], r) - g.startLocation.x)
                        if d < bestD { bestD = d; best = k }
                    }
                    guard best >= 0 else { return }
                    dragging = best
                    face.begin()
                }
                guard let k = dragging else { return }
                face.set("quadpress.x\(k + 1)", EQPlot.hz(g.location.x, r))
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                if dragging != nil { face.end() }
                dragging = nil
            }
    }
}

/// A frequency as the faces write it: "120 Hz", "1.20 kHz", "12.0 kHz".
func faceHzText(_ hz: Double) -> String {
    if hz < 1000 { return "\(Int(hz.rounded())) Hz" }
    return String(format: hz < 10_000 ? "%.2f kHz" : "%.1f kHz", hz / 1000)
}

/// One band: its name (lit by its gain reduction), the GR meter, six knobs, SOLO and BYPASS.
private struct QuadPressBand: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let band: Int
    let gr: Float
    @State private var hold: Float = 0
    @State private var holdUntil = Date.distantPast

    var body: some View {
        let name = ["LOW", "LO-MID", "HI-MID", "HIGH"][band - 1]
        let bypassed = face.on("quadpress.bypass\(band)")
        let heat = Double(min(max(-gr / 12, 0), 1))
        FacePlate(padding: 9) {
            VStack(spacing: 7) {
                Text(name)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(0.18 + 0.5 * heat)))
                    .animation(.easeOut(duration: 0.12), value: heat)
                FaceReadoutRow(title: "GAIN REDUCTION", value: String(format: "%.1f dB", gr))
                FaceSegmentMeter(value: gr, hold: hold, range: -12...0, fromRight: true, segments: 24)
                    .frame(height: 20)
                    .onChange(of: gr) { v in
                        let now = Date()
                        if v < hold || now > holdUntil { hold = v; holdUntil = now.addingTimeInterval(1) }
                    }
                HStack(alignment: .top, spacing: 2) {
                    KitFaceKnob("quadpress.thresh\(band)", size: 52, label: "THRESH", top: true, labelSize: 10).frame(maxWidth: .infinity)
                    KitFaceKnob("quadpress.ratio\(band)", size: 52, label: "RATIO", top: true, format: .plain(1), labelSize: 10).frame(maxWidth: .infinity)
                    KitFaceKnob("quadpress.attack\(band)", size: 52, label: "ATTACK", top: true, format: .units(1, "ms"), labelSize: 10).frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 2) {
                    KitFaceKnob("quadpress.release\(band)", size: 52, label: "RELEASE", top: true, format: .units(0, "ms"), labelSize: 10).frame(maxWidth: .infinity)
                    KitFaceKnob("quadpress.expand\(band)", size: 52, label: "EXPAND", top: true, labelSize: 10).frame(maxWidth: .infinity)
                    KitFaceKnob("quadpress.gain\(band)", size: 52, label: "GAIN", top: true, labelSize: 10).frame(maxWidth: .infinity)
                }
                HStack(spacing: 8) {
                    VStack(spacing: 4) {
                        FaceLabel("SOLO", size: 10)
                        FaceOnOff("quadpress.solo\(band)", look: .solid, height: 28, lamp: false)
                    }
                    FaceDivider()
                    VStack(spacing: 4) {
                        FaceLabel("BYPASS", size: 10)
                        FaceOnOff("quadpress.bypass\(band)", look: .solid, height: 28, lamp: false)
                    }
                }
            }
            .opacity(bypassed ? 0.55 : 1)
            .animation(.easeOut(duration: 0.2), value: bypassed)
        }
    }
}

// MARK: HALO

private struct HaloFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var activity: FaceActivity

    init(instance: KitInstance) {
        self.instance = instance
        _activity = StateObject(wrappedValue: FaceActivity(instance))
    }

    var body: some View {
        let frozen = face.on("halo.freeze")
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("HALO", "Algorithmic reverb", status: frozen ? "FROZEN" : (activity.active ? "ACTIVE" : "IDLE"), lamp: frozen || activity.active)
            HaloScreen(instance: instance)
                .frame(height: 170)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SPACE", line: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 6) {
                            FaceLabel("SPACE", size: 10.5)
                            roomKeys
                        }
                        .frame(width: 300)
                        FaceDivider()
                        KitFaceKnob("halo.predelay", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.decay", size: 70, top: true, format: .units(1, "s"), labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.size", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 580)
                FacePlate("CHARACTER", line: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("halo.attack", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.density", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.early", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.width", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 150)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("DECAY SHAPE", line: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("halo.lowmult", size: 70, top: true, format: .units(2, "×"), labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.lowfreq", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.highmult", size: 70, top: true, format: .units(2, "×"), labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.highfreq", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 620)
                FacePlate("MOTION", line: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("halo.moddepth", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("halo.modrate", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 150)
            FacePlate(padding: 10) {
                HStack(alignment: .center, spacing: 14) {
                    FaceTitle("OUTPUT", size: 17).frame(width: 90, alignment: .leading)
                    KitFaceKnob("halo.lowcut", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    FaceDivider()
                    KitFaceKnob("halo.highcut", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    FaceDivider()
                    VStack(spacing: 6) {
                        FaceLabel("FREEZE", size: 10.5)
                        FaceOnOff("halo.freeze", look: .solid, height: 32, lamp: false).frame(width: 170)
                    }
                    .frame(maxWidth: .infinity)
                    FaceDivider()
                    KitFaceKnob("halo.mix", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// The eight spaces as two rows of keys.
    private var roomKeys: some View {
        let current = face.index("halo.room")
        return VStack(spacing: 7) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 7) {
                    ForEach(0..<4, id: \.self) { col in
                        let i = row * 4 + col
                        Button { face.tap("halo.room", Double(i)) } label: {
                            Text(Halo.rooms[i])
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(i == current ? Color.white : palette.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .faceKey(on: i == current, accent: accent, look: .solid)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Halo.rooms[i])
                        .accessibilityAddTraits(i == current ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// How long the tail rings at each frequency (from DECAY and the DECAY SHAPE knobs), over the
/// tail's live spectrum; the picture glows with the tail.
private struct HaloScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var feed: FaceWaveFeed

    init(instance: KitInstance) {
        self.instance = instance
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: 1024)))
    }

    private static let marks: [(Double, String)] = [(50, "50 Hz"), (100, "100 Hz"), (250, "250 Hz"), (500, "500 Hz"), (1000, "1 kHz"),
                                                    (2500, "2.5 kHz"), (5000, "5 kHz"), (10000, "10 kHz"), (16000, "16 kHz")]

    var body: some View {
        let decay = face.value("halo.decay"), lowMult = face.value("halo.lowmult"), lowFreq = face.value("halo.lowfreq")
        let highMult = face.value("halo.highmult"), highFreq = face.value("halo.highfreq")
        let room = Halo.rooms[min(max(face.index("halo.room"), 0), Halo.rooms.count - 1)]
        let frozen = face.on("halo.freeze")
        let energy = feed.picture.energy
        let color = accent
        FaceScreen(glow: frozen ? 0.8 : energy) {
            ZStack {
                FaceSpectrumLayer(instance: instance, color: color, top: -6, bottom: -90, strength: 0.4)
                    .padding(EdgeInsets(top: 44, leading: 60, bottom: 30, trailing: 40))
                Canvas { ctx, size in
                    let r = CGRect(x: 60, y: 44, width: size.width - 100, height: size.height - 74)
                    func x(_ hz: Double) -> CGFloat { r.minX + CGFloat(log(hz / 50) / log(16000.0 / 50)) * r.width }
                    let ink = FaceGlass.ink
                    var grid = Path()
                    for (hz, name) in HaloScreen.marks {
                        grid.move(to: CGPoint(x: x(hz), y: r.minY)); grid.addLine(to: CGPoint(x: x(hz), y: r.maxY))
                        ctx.draw(Text(name).font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.85)),
                                 at: CGPoint(x: x(hz), y: r.maxY + 6), anchor: .top)
                    }
                    ctx.stroke(grid, with: .color(ink.opacity(0.08)), lineWidth: 1)
                    var axis = Path()
                    axis.move(to: CGPoint(x: r.minX, y: r.minY)); axis.addLine(to: CGPoint(x: r.minX, y: r.maxY)); axis.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                    ctx.stroke(axis, with: .color(ink.opacity(0.5)), lineWidth: 1)
                    ctx.draw(Text("Decay").font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.85)),
                             at: CGPoint(x: r.minX - 8, y: r.minY), anchor: .trailing)
                    let top = max(decay * max(lowMult, highMult, 1) * 1.15, 0.5)
                    var line = Path()
                    let n = 140
                    for i in 0..<n {
                        let f = Double(i) / Double(n - 1)
                        let hz = 50 * pow(16000.0 / 50, f)
                        let t = Halo.decayAt(hz, decay: decay, lowMult: lowMult, lowFreq: lowFreq, highMult: highMult, highFreq: highFreq)
                        let p = CGPoint(x: r.minX + CGFloat(f) * r.width, y: r.maxY - CGFloat(min(t / top, 1)) * r.height)
                        if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                    }
                    var area = line
                    area.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); area.addLine(to: CGPoint(x: r.minX, y: r.maxY)); area.closeSubpath()
                    let lift = Double(frozen ? 0.8 : energy)
                    ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.4 + 0.3 * lift), color.opacity(0.08)]),
                                                         startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
                    ctx.stroke(line, with: .color(color.opacity(0.25 + 0.35 * lift)), style: StrokeStyle(lineWidth: 5 + 6 * CGFloat(lift), lineJoin: .round))
                    ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                    ctx.draw(Text(String(format: "SPACE  ·  %@  ·  %.1f s", room, decay)).font(.system(size: 15, weight: .heavy)).foregroundColor(ink),
                             at: CGPoint(x: r.minX + 4, y: 22), anchor: .leading)
                }
                .allowsHitTesting(false)
                if frozen {
                    Text("FROZEN")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(Color(white: 0.12))
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .background(Capsule().fill(color))
                        .padding(.top, 10).padding(.trailing, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        .allowsHitTesting(false)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: frozen)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Decay across the frequencies, \(room), \(String(format: "%.1f", decay)) seconds")
    }
}

// MARK: TAPGRID

private struct TapGridFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<TapGrid.maxTaps, step: 0.02))
    }

    private var count: Int { min(max(face.index("tapgrid.taps"), 1), TapGrid.maxTaps) }
    private var selected: Int { min(max(face.index("tapgrid.selected"), 1), count) }

    var body: some View {
        let sel = selected
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader(instance.definition.name, "\(TapGrid.maxTaps)-tap delay",
                       status: "TAP \(sel) SELECTED   ·   DRAG SIDEWAYS = TIME, UP / DOWN = LEVEL, TAP = SELECT", lamp: true)
            FacePlate(padding: 10, fit: false) {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        FaceTitle("TIMELINE", size: 17).frame(width: 96, alignment: .leading)
                        FaceDivider().frame(height: 26)
                        FaceLabel("SELECT TAP", size: 10)
                        HStack(spacing: 3) {
                            ForEach(1...count, id: \.self) { t in tapKey(t, on: t == sel) }
                        }
                    }
                    .frame(height: 30)
                    TapGridChart(count: count, selected: sel, levels: meters.values)
                }
            }
            .frame(height: 234)
            FacePlate(padding: 10) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        FaceTitle("SELECTED TAP", size: 17)
                        Text("TAP \(sel)")
                            .font(.system(size: 13, weight: .heavy)).foregroundStyle(Color.white)
                            .padding(.horizontal, 16).padding(.vertical, 6)
                            .background(Capsule().fill(accent))
                            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: sel)
                    }
                    .frame(width: 150, alignment: .leading)
                    FaceDivider()
                    KitFaceKnob("tapgrid.time\(sel)", size: 66, label: "TIME", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob("tapgrid.level\(sel)", size: 66, label: "LEVEL", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob("tapgrid.pan\(sel)", size: 66, label: "PAN", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob("tapgrid.cutoff\(sel)", size: 66, label: "TONE", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob("tapgrid.pitch\(sel)", size: 66, label: "PITCH", top: true, format: .units(2, "st"), labelSize: 10.5).frame(maxWidth: .infinity)
                    FaceDivider()
                    VStack(spacing: 6) {
                        FaceLabel("MUTE", size: 10.5)
                        FaceOnOff("tapgrid.mute\(sel)", look: .solid, height: 32, lamp: false).frame(width: 130)
                    }
                }
            }
            .frame(height: 118)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("TAPS", titleSize: 16, padding: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("tapgrid.taps", size: 60, top: true, format: .count(""), labelSize: 10.5).frame(maxWidth: .infinity)
                        FaceDivider()
                        VStack(spacing: 6) {
                            FaceLabel("SYNC", size: 10.5)
                            FaceOnOff("tapgrid.sync", look: .solid, height: 30, lamp: false).frame(width: 110)
                        }
                        .frame(maxWidth: .infinity)
                        FaceDivider()
                        KitFaceKnob("tapgrid.grid", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            .opacity(face.on("tapgrid.sync") ? 1 : 0.5)
                    }
                }
                .frame(width: 370)
                FacePlate("FEEDBACK", titleSize: 16, padding: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("tapgrid.feedback", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        FaceDivider()
                        KitFaceKnob("tapgrid.fbtap", size: 60, top: true, format: .count(""), labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 250)
                FacePlate("OUTPUT", titleSize: 16, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("tapgrid.lowcut", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("tapgrid.highcut", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("tapgrid.mix", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func tapKey(_ t: Int, on: Bool) -> some View {
        Button { face.tap("tapgrid.selected", Double(t)) } label: {
            Text("\(t)")
                .font(.system(size: 10.5, weight: .bold)).monospacedDigit()
                .foregroundStyle(on ? Color.white : palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 26)
                .faceKey(on: on, accent: accent, corner: 6, look: .solid)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tap \(t)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The taps on the time line: a stem per tap at its time, as tall as its level. Each tap's
/// head flares as its echo sounds. Drag a tap: sideways = time, up / down = level.
private struct TapGridChart: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let count: Int
    let selected: Int
    let levels: [Float]
    @State private var dragging: Int?

    private static func plot(_ size: CGSize) -> CGRect { CGRect(x: 56, y: 12, width: size.width - 70, height: size.height - 34) }
    private static func y(_ db: Double, _ r: CGRect) -> CGFloat { r.maxY - CGFloat((db + 60) / 66) * r.height }

    var body: some View {
        let n = count, sel = selected, live = levels
        var times: [Double] = [], dbs: [Double] = [], muted: [Bool] = []
        for t in 1...n {
            times.append(face.value("tapgrid.time\(t)"))
            dbs.append(face.value("tapgrid.level\(t)"))
            muted.append(face.on("tapgrid.mute\(t)"))
        }
        let span = min(TapGrid.maxMs, max(500, (times.max() ?? 500) * 1.1))
        let sync = face.on("tapgrid.sync")
        let step = TapGrid.gridBeats[min(max(face.index("tapgrid.grid"), 0), TapGrid.gridBeats.count - 1)] * 60_000 / max(ModuleClock.tempo, 20)
        let color = accent, ink = palette.textPrimary
        return GeometryReader { g in
            Canvas { ctx, size in
                let r = TapGridChart.plot(size)
                var grid = Path()
                for db in [6.0, 0, -12, -24, -36, -60] {
                    let y = TapGridChart.y(db, r)
                    grid.move(to: CGPoint(x: r.minX, y: y)); grid.addLine(to: CGPoint(x: r.maxX, y: y))
                    ctx.draw(Text(db > 0 ? "+\(Int(db)) dB" : "\(Int(db)) dB").font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.8)),
                             at: CGPoint(x: r.minX - 6, y: y), anchor: .trailing)
                }
                if sync && step > 1 {
                    var t = step
                    while t < span {
                        let x = r.minX + CGFloat(t / span) * r.width
                        grid.move(to: CGPoint(x: x, y: r.minY)); grid.addLine(to: CGPoint(x: x, y: r.maxY))
                        t += step
                    }
                }
                ctx.stroke(grid, with: .color(ink.opacity(0.08)), lineWidth: 1)
                for i in 0..<n {
                    let x = r.minX + CGFloat(times[i] / span) * r.width
                    let top = TapGridChart.y(dbs[i], r)
                    let on = i + 1 == sel
                    let flare = CGFloat(min((live.indices.contains(i) ? live[i] : 0) * 3, 1))
                    let c = muted[i] ? palette.textDisabled : color
                    var stem = Path(); stem.move(to: CGPoint(x: x, y: r.maxY)); stem.addLine(to: CGPoint(x: x, y: top))
                    if on || flare > 0.05 { ctx.stroke(stem, with: .color(c.opacity(0.25 + 0.4 * Double(flare))), lineWidth: 6 + 6 * flare) }
                    ctx.stroke(stem, with: .color(c.opacity(on ? 1 : 0.7 + 0.3 * Double(flare))), lineWidth: on ? 3 : 2)
                    let rad: CGFloat = (on ? 8 : 5) + 5 * flare
                    if flare > 0.05 { ctx.fill(Path(ellipseIn: CGRect(x: x - rad * 1.8, y: top - rad * 1.8, width: rad * 3.6, height: rad * 3.6)), with: .color(c.opacity(0.25 * Double(flare)))) }
                    ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: top - rad, width: rad * 2, height: rad * 2)), with: .color(on ? Color.white : c))
                    if on { ctx.stroke(Path(ellipseIn: CGRect(x: x - rad, y: top - rad, width: rad * 2, height: rad * 2)), with: .color(c), lineWidth: 3) }
                    ctx.draw(Text("\(i + 1)").font(.system(size: 10.5, weight: on ? .heavy : .semibold)).foregroundColor(on ? c : ink.opacity(0.85)),
                             at: CGPoint(x: x, y: r.maxY + 10))
                }
                var axis = Path(); axis.move(to: CGPoint(x: r.minX, y: r.maxY)); axis.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                ctx.stroke(axis, with: .color(ink.opacity(0.4)), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    guard pressGate.admit(gs.startLocation) else { return }
                    let r = TapGridChart.plot(g.size)
                    if dragging == nil {
                        var best = 1, bestD = CGFloat.greatestFiniteMagnitude
                        for i in 0..<n {
                            let x = r.minX + CGFloat(times[i] / span) * r.width
                            let d = hypot(x - gs.startLocation.x, (TapGridChart.y(dbs[i], r) - gs.startLocation.y) * 0.3)
                            if d < bestD { bestD = d; best = i + 1 }
                        }
                        dragging = best
                        face.begin()
                        face.set("tapgrid.selected", Double(best))
                    }
                    guard let t = dragging, abs(gs.translation.width) + abs(gs.translation.height) > 3 else { return }
                    face.set("tapgrid.time\(t)", max(1, Double((gs.location.x - r.minX) / r.width) * span))
                    face.set("tapgrid.level\(t)", min(max(Double((r.maxY - gs.location.y) / r.height) * 66 - 60, -60), 6))
                }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if dragging != nil { face.end() }
                    dragging = nil
                })
        }
        .padding(4)
        .stockHybridWell(palette.well, corner: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Taps on the time line, tap \(sel) selected")
    }
}

// MARK: MANGLE

private struct MangleFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var activity: FaceActivity

    init(instance: KitInstance) {
        self.instance = instance
        _activity = StateObject(wrappedValue: FaceActivity(instance))
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("MANGLE", "Multi-effect", status: activity.active ? "ACTIVE" : "IDLE  ·  WAITING FOR SOUND", lamp: activity.active)
            MangleScreen(instance: instance)
                .frame(height: 166)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("DRIVE", titleSize: 17, padding: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            FaceLabel("TYPE", size: 10.5)
                            FaceKeys("mangle.drive", height: 32, fontSize: 10.5, look: .solid, lamp: false)
                        }
                        .frame(width: 300)
                        FaceDivider()
                        KitFaceKnob("mangle.amount", size: 72, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.tone", size: 72, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 556)
                FacePlate("FILTER", titleSize: 17, padding: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            FaceLabel("MODE", size: 10.5)
                            FaceKeys("mangle.mode", height: 32, fontSize: 10.5, look: .solid, lamp: false)
                        }
                        .frame(width: 210)
                        FaceDivider()
                        KitFaceKnob("mangle.cutoff", size: 72, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.reso", size: 72, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 146)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("ENVELOPE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("mangle.envamt", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.envatk", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.envrel", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 400)
                FacePlate("LFO", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("mangle.lfoamt", size: 64, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.lforate", size: 64, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            .opacity(face.on("mangle.lfosync") ? 0.5 : 1)
                        FaceDivider()
                        VStack(spacing: 6) {
                            FaceLabel("SYNC", size: 10.5)
                            FaceOnOff("mangle.lfosync", look: .solid, height: 30, lamp: false).frame(width: 110)
                        }
                        .padding(.top, 8)
                        FaceDivider()
                        KitFaceKnob("mangle.lfodiv", size: 64, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            .opacity(face.on("mangle.lfosync") ? 1 : 0.5)
                        FaceDivider()
                        KitFaceKnob("mangle.lfoshape", size: 64, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 146)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("WEIGHT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("mangle.squash", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.thump", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 330)
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            FaceLabel("ORDER", size: 10.5)
                            FaceKeys("mangle.order", height: 34, fontSize: 11.5, look: .solid, lamp: false)
                        }
                        .frame(width: 320)
                        FaceDivider()
                        KitFaceKnob("mangle.mix", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mangle.output", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// The drive's curve with the input riding it (left) and the filter where it is right now
/// (the envelope and LFO move it) over the live spectrum (right).
private struct MangleScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var feed: FaceWaveFeed
    @StateObject private var cutoff: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: 512)))
        _cutoff = StateObject(wrappedValue: FaceMeterRow(instance, 0..<1, step: 5))
    }

    var body: some View {
        let type = min(max(face.index("mangle.drive"), 0), Mangle.drives.count - 1)
        let amount = Float(face.value("mangle.amount") / 100)
        let mode = min(max(face.index("mangle.mode"), 0), 3)
        let reso = face.value("mangle.reso")
        let set = face.value("mangle.cutoff")
        let moving = Double(cutoff.values.first ?? 0)
        let live = feed.picture.live
        // Without sound the filter sits where CUTOFF puts it.
        let f = live && moving > 20 ? moving : set
        let energy = feed.picture.energy
        let input = live ? KitPreview.peak(feed.picture.scope, floor: 0) : 0
        let color = accent
        let caption = Mangle.drives[type] + "  ·  CUTOFF " + faceHzText(f)
        FaceScreen(glow: energy) {
            GeometryReader { g in
                let half = (g.size.width - 30) / 2
                ZStack(alignment: .topLeading) {
                    FaceSpectrumLayer(instance: instance, color: color, top: -6, bottom: -84, strength: 0.5)
                        .frame(width: half - 16, height: max(g.size.height - 56, 1))
                        .offset(x: half + 30 + 8, y: 38)
                    Canvas { ctx, size in
                        let ink = FaceGlass.ink
                        let left = CGRect(x: 16, y: 38, width: half - 24, height: size.height - 56)
                        let right = CGRect(x: half + 38, y: 38, width: half - 16, height: size.height - 56)
                        for r in [left, right] {
                            var grid = Path()
                            for k in 1..<8 { let x = r.minX + r.width * CGFloat(k) / 8; grid.move(to: CGPoint(x: x, y: r.minY)); grid.addLine(to: CGPoint(x: x, y: r.maxY)) }
                            for k in 1..<4 { let y = r.minY + r.height * CGFloat(k) / 4; grid.move(to: CGPoint(x: r.minX, y: y)); grid.addLine(to: CGPoint(x: r.maxX, y: y)) }
                            ctx.stroke(grid, with: .color(ink.opacity(0.07)), lineWidth: 1)
                        }
                        var divider = Path(); divider.move(to: CGPoint(x: half + 15, y: 30)); divider.addLine(to: CGPoint(x: half + 15, y: size.height - 12))
                        ctx.stroke(divider, with: .color(ink.opacity(0.25)), lineWidth: 1)
                        // Drive curve, −1…1 in to out.
                        var held: Float = 0, cnt = 0
                        var curve = Path()
                        func pt(_ x: Float, _ y: Float) -> CGPoint {
                            CGPoint(x: left.minX + CGFloat((x + 1) / 2) * left.width, y: left.midY - CGFloat(max(-1.1, min(1.1, y))) * left.height * 0.45)
                        }
                        for i in 0..<120 {
                            let x = Float(i) / 119 * 2 - 1
                            let y = Mangle.shape(x, type: type, amount: amount, held: &held, count: &cnt)
                            if i == 0 { curve.move(to: pt(x, y)) } else { curve.addLine(to: pt(x, y)) }
                        }
                        var axes = Path()
                        axes.move(to: CGPoint(x: left.midX, y: left.minY)); axes.addLine(to: CGPoint(x: left.midX, y: left.maxY))
                        axes.move(to: CGPoint(x: left.minX, y: left.midY)); axes.addLine(to: CGPoint(x: left.maxX, y: left.midY))
                        ctx.stroke(axes, with: .color(ink.opacity(0.35)), lineWidth: 1)
                        ctx.stroke(curve, with: .color(color.opacity(0.25 + 0.3 * Double(energy))), style: StrokeStyle(lineWidth: 6 + 6 * CGFloat(energy), lineJoin: .round))
                        ctx.stroke(curve, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        if input > 0.001 {
                            // The input's level riding the curve, both ways.
                            for sign: Float in [1, -1] {
                                let x = min(input, 1) * sign
                                var h: Float = 0, c = 0
                                let p = pt(x, Mangle.shape(x, type: type, amount: amount, held: &h, count: &c))
                                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(color.opacity(0.3)))
                                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(Color.white))
                            }
                        }
                        // Filter response where the filter is now.
                        let q = 0.5 + reso / 100 * 8
                        let kind: DAWBiquad.Kind = [.lowpass, .bandpass, .highpass, .notch][mode]
                        var resp = Path()
                        let n = 140
                        for i in 0..<n {
                            let fx = Double(i) / Double(n - 1)
                            let hz = 20 * pow(1000, fx)
                            let db = KitCurve.biquadDB(kind, frequency: f, q: q, gainDB: 0, hz: hz, sampleRate: 48_000)
                            let y = right.minY + CGFloat((18 - max(-30, min(18, db))) / 48) * right.height
                            let p = CGPoint(x: right.minX + CGFloat(fx) * right.width, y: y)
                            if i == 0 { resp.move(to: p) } else { resp.addLine(to: p) }
                        }
                        var area = resp
                        area.addLine(to: CGPoint(x: right.maxX, y: right.maxY)); area.addLine(to: CGPoint(x: right.minX, y: right.maxY)); area.closeSubpath()
                        ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.3), color.opacity(0.03)]),
                                                             startPoint: CGPoint(x: 0, y: right.minY), endPoint: CGPoint(x: 0, y: right.maxY)))
                        ctx.stroke(resp, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
                        ctx.stroke(resp, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        let fxPos = right.minX + CGFloat(log(max(f, 20) / 20) / log(1000)) * right.width
                        var marker = Path(); marker.move(to: CGPoint(x: fxPos, y: right.minY)); marker.addLine(to: CGPoint(x: fxPos, y: right.maxY))
                        ctx.stroke(marker, with: .color(Color.white.opacity(0.75)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        ctx.draw(Text(caption).font(.system(size: 13, weight: .heavy)).foregroundColor(ink), at: CGPoint(x: 18, y: 18), anchor: .leading)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }
}
