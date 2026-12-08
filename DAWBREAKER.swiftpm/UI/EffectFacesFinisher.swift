// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

/// The meter slots FINISHER publishes. Kept at file scope: a `typealias` inside a `body` that has
/// no `return` is a declaration in a ViewBuilder, which the iPad compiler refuses.
private typealias M = FinisherSuite.Meter

// MARK: - FINISHER's face: a mastering suite in five pages
//
// Header: name, the five module keys (ASSIST · DYNAMICS · EXCITER · IMAGER · MAXIMIZER; each
// key's lamp is that module's power, a tap shows its page), IMPORT REFERENCE. Right: IN / OUT
// (peak and RMS each way, stereo meters, INPUT and OUTPUT, GAIN MATCH, POWER), on every page.
//   ASSIST     LISTEN and the LOUDNESS TARGET, CHARACTER, the six-band TONE, GLUE and WIDTH.
//   DYNAMICS   the crossover screen (the sound's spectrum, three crossovers dragged sideways,
//              each band's ON and SOLO on the glass, each band's gain reduction hanging from
//              the top: compressor amber, limiter red; a tap on a band picks it), then the picked
//              band: its curve (compressor and limiter together), PARALLEL, BAND GAIN, ADAPTIVE,
//              AUTO, the LIMITER and COMPRESSOR rows, every band's gain change and DETECT.
//   EXCITER    the crossover screen, then a plate per band: AMOUNT, MIX, TYPE, what it adds.
//   IMAGER     a screen with three views (the crossovers with each band's width, CORRELATION
//              over the last 8 s, WIDTH SPECTRUM: the output's width at each frequency, mirrored
//              about a mono centre line), the output's stereo image live (POLAR SAMPLE, POLAR
//              LEVEL, LISSAJOUS: STEREO SPREAD's scope, with its correlation meter), beside it
//              the picked band's WIDTH and STEREOIZE (on, DELAY in ms, MODE I / II) as upright
//              sliders, then a WIDTH per band, overall WIDTH, LINK BANDS.
//   MAXIMIZER  a screen with three views (GAIN REDUCTION over the last 8 s, LOUDNESS over the
//              last 8 s against TARGET, SPECTRUM), THRESHOLD and CEILING as handles on a tall
//              IN / OUT meter, CHARACTER, TRANSIENT, TRUE PEAK, STEREO INDEPENDENCE
//              (TRANSIENT, SUSTAIN, LINK), MODE, the loudness readings
//              (integrated, short term, momentary, range, true peak) with TARGET and TARGET LOCK.
// Meters are polled 30 times a second and only the views that draw them redraw. Follows the
// shell's palette and theme; screens are dark glass.

extension FaceAccent {
    /// The vectorscope's cyan (`StereoScopeStyle.trace`) on dark, a deeper cut of it on light, so
    /// the face and its scope read as one.
    static let finisher = FaceAccent(light: Color(red: 0.0, green: 0.50, blue: 0.68),
                                     dark: Color(red: Double(StereoScopeStyle.trace.x), green: Double(StereoScopeStyle.trace.y),
                                                 blue: Double(StereoScopeStyle.trace.z)))
}

extension InstrumentFaces {
    @MainActor static func finisher(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .finisher) { FinisherFace(instance: i) })
    }
}

/// FINISHER's meters, polled 30 times a second, and the last 8 s of limiting and loudness.
final class FinisherSuiteMeters: ObservableObject {
    static let historyCount = 240
    @Published private(set) var m = [Float](repeating: -120, count: 40)
    @Published private(set) var limiting = [Float](repeating: 0, count: FinisherSuiteMeters.historyCount)
    @Published private(set) var loudness = [Float](repeating: -120, count: FinisherSuiteMeters.historyCount)
    /// The output peak (dB), the waveform behind the traces.
    @Published private(set) var peaks = [Float](repeating: -120, count: FinisherSuiteMeters.historyCount)
    /// The output's correlation (−1…+1).
    @Published private(set) var correlation = [Float](repeating: 0, count: FinisherSuiteMeters.historyCount)
    /// Per DYNAMICS band: gain change (compressor + limiter, dB ≤ 0) and the band's level (dB).
    @Published private(set) var bandReduction = [[Float]](repeating: [Float](repeating: 0, count: FinisherSuiteMeters.historyCount), count: 4)
    @Published private(set) var bandLevel = [[Float]](repeating: [Float](repeating: -120, count: FinisherSuiteMeters.historyCount), count: 4)
    private weak var instance: KitInstance?
    private var timer: Timer?

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let src = instance?.mailbox.meters else { return }
        let next = (0..<40).map { (src[$0] * 10).rounded() / 10 }
        if next != m { m = next }
        limiting.removeFirst(); limiting.append(src[M.limitNow])
        loudness.removeFirst(); loudness.append(src[0])
        peaks.removeFirst(); peaks.append(src[1])
        correlation.removeFirst(); correlation.append(src[M.correlation])
        var reduction = bandReduction, level = bandLevel
        for b in 0..<4 {
            reduction[b].removeFirst(); reduction[b].append(src[M.compGR + b] + src[M.limitGR + b])
            level[b].removeFirst(); level[b].append(src[M.bandLevel + b])
        }
        bandReduction = reduction; bandLevel = level
    }

    subscript(_ i: Int) -> Float { m[i] }
}

/// The page on show.
private enum FinisherPage: Int, CaseIterable {
    case assist, dynamics, exciter, imager, maximizer
    var title: String { FinisherSuite.modules[rawValue] }
    /// The module's power.
    var power: String {
        switch self {
        case .assist: return "finisher.assist.on"
        case .dynamics: return "finisher.dyn.on"
        case .exciter: return "finisher.exc.on"
        case .imager: return "finisher.img.on"
        case .maximizer: return "finisher.max.on"
        }
    }
}

private struct FinisherFace: View {
    let instance: KitInstance
    @StateObject private var meters: FinisherSuiteMeters
    @State private var page = FinisherPage.maximizer
    @State private var importing = false

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FinisherSuiteMeters(instance))
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FinisherHeader(page: $page, importing: $importing)
            HStack(spacing: KitFaceLayout.gap) {
                Group {
                    switch page {
                    case .assist: FinisherAssistPage(meters: meters)
                    case .dynamics: FinisherDynamicsPage(instance: instance, meters: meters)
                    case .exciter: FinisherExciterPage(instance: instance, meters: meters)
                    case .imager: FinisherImagerPage(instance: instance, meters: meters)
                    case .maximizer: FinisherMaximizerPage(instance: instance, meters: meters)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                FinisherInOut(meters: meters)
                    .frame(width: 176)
            }
            .frame(maxHeight: .infinity)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
        .modifier(SampleDrop(instance: instance))
        // Insta-Master shows ASSIST, where its settings are, whether the window opens with it or
        // was already open (its status line changes with the result).
        .onAppear(perform: showRequestedPage)
        .onReceive(instance.model.$status) { _ in showRequestedPage() }
    }

    private func showRequestedPage() {
        guard instance.cache[Session.finisherOpenPageKey] as? String == "assist" else { return }
        instance.cache[Session.finisherOpenPageKey] = nil
        page = .assist
    }
}

// MARK: Header

private struct FinisherHeader: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @Binding var page: FinisherPage
    @Binding var importing: Bool

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("FINISHER").font(.system(size: 28, weight: .black)).foregroundStyle(palette.textPrimary)
                Text("MASTERING SUITE").font(.system(size: 10.5, weight: .semibold)).kerning(1.6)
                    .foregroundStyle(palette.textPrimary.opacity(0.8))
            }
            .fixedSize()
            Rectangle().fill(palette.textPrimary.opacity(0.18)).frame(width: 1, height: 34)
            HStack(spacing: 6) {
                ForEach(FinisherPage.allCases, id: \.rawValue) { p in tab(p) }
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .trailing, spacing: 3) {
                FaceActionKey(title: "IMPORT REFERENCE", symbol: "square.and.arrow.down", width: 196) { importing = true }
                Text(face.model.extras.strings["referenceName"].map { "REF: \($0)" } ?? "NO REFERENCE")
                    .font(.system(size: 10, weight: .bold)).kerning(0.6)
                    .foregroundStyle(palette.textPrimary.opacity(0.7))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(width: 196, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .frame(maxWidth: .infinity)
        .stockHybridPlate(palette.panel, corner: KitFaceLayout.plateCorner)
    }

    /// A module key: a tap shows its page; the lamp (a tap on it) is the module's power.
    private func tab(_ p: FinisherPage) -> some View {
        let shown = page == p, on = face.on(p.power)
        return HStack(spacing: 0) {
            Button { face.tap(p.power, on ? 0 : 1) } label: {
                Circle().fill(on ? (shown ? Color.white : accent) : palette.textDisabled)
                    .frame(width: 8, height: 8)
                    .frame(width: 24, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(p.title) power")
            .accessibilityValue(on ? "On" : "Off")
            Button { page = p } label: {
                Text(p.title)
                    .font(.system(size: 11.5, weight: .bold)).kerning(0.6)
                    .foregroundStyle(shown ? Color.white : palette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .padding(.trailing, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show \(p.title)")
            .accessibilityAddTraits(shown ? .isSelected : [])
        }
        .faceKey(on: shown, accent: accent, look: .solid)
    }
}

// MARK: IN / OUT

private struct FinisherInOut: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var meters: FinisherSuiteMeters

    var body: some View {
        return FacePlate("IN / OUT", titleSize: 14, padding: 9, fit: false) {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    readings(meters[M.inPeak], meters[M.inRMS])
                    VStack(spacing: 2) {
                        Text("PEAK").font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.textSecondary)
                        Text("RMS").font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.textSecondary)
                    }
                    readings(meters[1], meters[M.outRMS])
                }
                HStack(spacing: 10) {
                    FinisherStereoBar(peak: meters[M.inPeak], rms: meters[M.inRMS])
                    FinisherStereoBar(peak: meters[1], rms: meters[M.outRMS])
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 4) {
                    KitFaceKnob("finisher.input", size: 40, label: "IN", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                    KitFaceKnob("finisher.output", size: 40, label: "OUT", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                }
                FaceLatch("finisher.gainmatch", title: "GAIN MATCH", width: 150, height: 28)
                Text(String(format: "MATCH %.1f dB", meters[M.gainMatch]))
                    .font(.system(size: 9.5, weight: .bold)).monospacedDigit().foregroundStyle(palette.textSecondary)
                FaceLatch("finisher.on", title: "POWER", width: 150, height: 28)
            }
        }
    }

    private func readings(_ peak: Float, _ rms: Float) -> some View {
        VStack(spacing: 2) {
            Text(peak > -100 ? String(format: "%.1f", peak) : "–")
            Text(rms > -100 ? String(format: "%.1f", rms) : "–")
        }
        .font(.system(size: 11.5, weight: .bold)).monospacedDigit()
        .foregroundStyle(palette.textPrimary)
        .frame(maxWidth: .infinity)
    }
}

/// A level bar on −60…0 dB: RMS filled, the peak a bright line.
private struct FinisherStereoBar: View {
    @Environment(\.faceAccent) private var accent
    let peak: Float
    let rms: Float

    var body: some View {
        let color = accent, p = peak, r = rms
        Canvas { ctx, size in
            let well = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5)
            ctx.fill(well, with: .linearGradient(Gradient(colors: [FaceGlass.top, FaceGlass.bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            func y(_ db: Float) -> CGFloat { size.height * (1 - CGFloat(min(max((db + 60) / 60, 0), 1))) }
            let fill = CGRect(x: 4, y: y(r), width: size.width - 8, height: size.height - y(r))
            ctx.fill(Path(roundedRect: fill, cornerRadius: 2), with: .color(color.opacity(0.85)))
            var line = Path(); line.move(to: CGPoint(x: 3, y: y(p))); line.addLine(to: CGPoint(x: size.width - 3, y: y(p)))
            ctx.stroke(line, with: .color(FaceGlass.ink), lineWidth: 2)
            for db in stride(from: -50, through: -10, by: 10) {
                var t = Path(); t.move(to: CGPoint(x: 0, y: y(Float(db)))); t.addLine(to: CGPoint(x: 3, y: y(Float(db))))
                ctx.stroke(t, with: .color(FaceGlass.ink.opacity(0.4)), lineWidth: 1)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(String(format: "peak %.1f dB, RMS %.1f dB", peak, rms))
    }
}

// MARK: ASSIST

private struct FinisherAssistPage: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var meters: FinisherSuiteMeters

    var body: some View {
        let listening = meters[4] > 0.5, heard = meters[3]
        VStack(spacing: KitFaceLayout.gap) {
            FacePlate(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        KitFaceLamp(on: listening, size: 8)
                        Text(status(listening, heard)).font(.system(size: 12.5, weight: .bold)).foregroundStyle(palette.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    HStack(spacing: 12) {
                        FaceOnOff("finisher.analyze", look: .solid, height: 32, lamp: false).frame(width: 150)
                        FaceDivider()
                        FaceKeys("finisher.target", height: 32, fontSize: 11.5, look: .solid, lamp: false)
                    }
                }
            }
            .frame(height: 96)
            FacePlate("CHARACTER", titleSize: 14, padding: 10) {
                FaceKeys("finisher.character", height: 30, fontSize: 11.5, look: .solid, lamp: false)
            }
            .frame(height: 76)
            FacePlate("TONE", titleSize: 14, padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    KitFaceKnob("finisher.eqamount", size: 84, label: "EQ AMOUNT", top: true, labelSize: 10.5).frame(width: 120)
                    FaceDivider()
                    ForEach(1...6, id: \.self) { i in
                        KitFaceKnob("finisher.eq\(i)", size: 62, top: true, labelSize: 10.5).frame(maxWidth: .infinity).padding(.top, 12)
                    }
                }
            }
            .frame(height: 168)
            FacePlate("GLUE  ·  WIDTH", titleSize: 14, padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    KitFaceKnob("finisher.glue", size: 72, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    FaceDivider()
                    KitFaceKnob("finisher.width", size: 72, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func status(_ listening: Bool, _ heard: Float) -> String {
        if listening { return "LISTENING  ·  \(Int(heard)) s heard" }
        if let s = face.model.status { return s.uppercased() }
        return "PRESS LISTEN AND PLAY THE SONG'S LOUDEST PART, THEN PRESS IT AGAIN"
    }
}

// MARK: Crossover screen (DYNAMICS, EXCITER, IMAGER)

/// Where the crossover screens plot: log frequency 20 Hz … 20 kHz across, Hz labels under.
private enum BandPlot {
    static func rect(_ size: CGSize) -> CGRect { CGRect(x: 10, y: 8, width: max(size.width - 20, 1), height: max(size.height - 30, 1)) }
    static func x(_ hz: Double, _ r: CGRect) -> CGFloat { r.minX + CGFloat(log(max(hz, 20) / 20) / log(1000)) * r.width }
    static func hz(_ x: CGFloat, _ r: CGRect) -> Double { 20 * pow(1000, Double(min(max((x - r.minX) / r.width, 0), 1))) }
    static let marks: [(Double, String)] = [(60, "60"), (100, "100"), (300, "300"), (600, "600"), (1000, "1k"), (3000, "3k"), (6000, "6k"), (10000, "10k")]
}

/// The sound's spectrum split at three crossovers (dragged sideways), each band with ON and
/// SOLO on the glass. A tap in a band picks it (`selected`). `paint` draws a module's own marks
/// in each band (band index, its rect).
private struct FinisherBandScreen: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    /// "finisher.dyn", "finisher.exc", "finisher.img".
    let prefix: String
    @Binding var selected: Int
    var paint: ((inout GraphicsContext, Int, CGRect) -> Void)?
    @State private var dragging: Int?

    var body: some View {
        let xs = FinisherSuite.crossovers(face.value("\(prefix).x1"), face.value("\(prefix).x2"), face.value("\(prefix).x3"))
        let edges = [20.0, xs.0, xs.1, xs.2, 20_000]
        let color = accent, pick = selected, held = dragging, paint = self.paint
        let ons = (1...4).map { face.on("\(prefix).on\($0)") }
        FaceScreen(glow: 0.2) {
            GeometryReader { g in
                let r = BandPlot.rect(g.size)
                ZStack(alignment: .topLeading) {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -84, strength: 0.45)
                        .padding(EdgeInsets(top: r.minY, leading: r.minX, bottom: g.size.height - r.maxY, trailing: g.size.width - r.maxX))
                    Canvas { ctx, size in
                        let r = BandPlot.rect(size)
                        let ink = FaceGlass.ink
                        for b in 0..<4 {
                            let x0 = BandPlot.x(edges[b], r), x1 = BandPlot.x(edges[b + 1], r)
                            let band = CGRect(x: x0, y: r.minY, width: x1 - x0, height: r.height)
                            ctx.fill(Path(band), with: .color(color.opacity(b == pick ? 0.16 : (ons[b] ? 0.04 : 0))))
                            if b == pick {
                                var top = Path(); top.move(to: CGPoint(x: x0, y: r.minY + 1)); top.addLine(to: CGPoint(x: x1, y: r.minY + 1))
                                ctx.stroke(top, with: .color(color), lineWidth: 2)
                            }
                            paint?(&ctx, b, band)
                            ctx.draw(Text(FinisherSuite.bandNames[b]).font(.system(size: 10, weight: .heavy)).foregroundColor(b == pick ? color : ink.opacity(0.75)),
                                     at: CGPoint(x: (x0 + x1) / 2, y: r.minY + 8), anchor: .top)
                        }
                        for (hz, name) in BandPlot.marks {
                            let x = BandPlot.x(hz, r)
                            var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                            ctx.stroke(p, with: .color(ink.opacity(0.08)), lineWidth: 1)
                            ctx.draw(Text(name).font(.system(size: 9.5, weight: .semibold)).foregroundColor(ink.opacity(0.8)),
                                     at: CGPoint(x: x, y: r.maxY + 4), anchor: .top)
                        }
                        for (k, hz) in [xs.0, xs.1, xs.2].enumerated() {
                            let x = BandPlot.x(hz, r)
                            var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                            ctx.stroke(p, with: .color(ink.opacity(held == k ? 1 : 0.7)), lineWidth: held == k ? 2.4 : 1.4)
                            ctx.fill(Path(roundedRect: CGRect(x: x - 4, y: r.minY, width: 8, height: 12), cornerRadius: 2), with: .color(ink))
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size, xs, edges))
                    ForEach(0..<4, id: \.self) { b in
                        let x0 = BandPlot.x(edges[b], r), x1 = BandPlot.x(edges[b + 1], r)
                        HStack(spacing: 4) {
                            FinisherGlassKey(id: "\(prefix).on\(b + 1)", title: "ON")
                            FinisherGlassKey(id: "\(prefix).solo\(b + 1)", title: "SOLO")
                        }
                        .scaleEffect(x1 - x0 < 104 ? max(0.6, (x1 - x0) / 104) : 1)
                        .position(x: (x0 + x1) / 2, y: r.maxY - 18)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Four bands, crossovers at \(faceHzText(xs.0)), \(faceHzText(xs.1)) and \(faceHzText(xs.2))")
    }

    /// Near a crossover a drag moves it (one undo step); a tap elsewhere picks the band.
    private func drag(_ size: CGSize, _ xs: (Double, Double, Double), _ edges: [Double]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = BandPlot.rect(size)
                if dragging == nil {
                    let d = [xs.0, xs.1, xs.2].map { abs(BandPlot.x($0, r) - g.startLocation.x) }
                    guard let best = d.indices.min(by: { d[$0] < d[$1] }), d[best] < 22 else { return }
                    dragging = best
                    face.begin()
                }
                guard let k = dragging else { return }
                face.set("\(prefix).x\(k + 1)", BandPlot.hz(g.location.x, r))
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if dragging != nil {
                    face.end()
                } else {
                    let r = BandPlot.rect(size), hz = BandPlot.hz(g.location.x, r)
                    if let b = (0..<4).first(where: { hz >= edges[$0] && hz < edges[$0 + 1] }) { selected = b } else { selected = 3 }
                }
                dragging = nil
            }
    }
}

/// A small key on a screen's glass (a band's ON / SOLO).
private struct FinisherGlassKey: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let id: String
    let title: String

    var body: some View {
        let on = face.on(id)
        Button { face.tap(id, on ? 0 : 1) } label: {
            Text(title)
                .font(.system(size: 10, weight: .heavy)).kerning(0.5)
                .foregroundStyle(on ? accent : FaceGlass.ink.opacity(0.7))
                .frame(width: 46, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? accent.opacity(0.18) : Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? accent : FaceGlass.ink.opacity(0.3), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(face.spec(id).label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The three crossovers as numbers, and a module's power and MODE.
private struct FinisherCrossoverRow: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let prefix: String
    var mode: String?

    var body: some View {
        let xs = FinisherSuite.crossovers(face.value("\(prefix).x1"), face.value("\(prefix).x2"), face.value("\(prefix).x3"))
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { k in
                HStack {
                    Text("XOVER \(k + 1)").font(.system(size: 10, weight: .bold)).kerning(0.6).foregroundStyle(palette.textSecondary)
                    Spacer(minLength: 4)
                    Text(faceHzText([xs.0, xs.1, xs.2][k])).font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30)
                .stockHybridPlate(palette.panel, corner: 8)
            }
            if let mode {
                FaceKeys(mode, height: 30, fontSize: 10.5, look: .solid, lamp: false).frame(width: 236)
            }
        }
        .frame(height: 30)
    }
}

// MARK: DYNAMICS

private struct FinisherDynamicsPage: View {
    let instance: KitInstance
    @ObservedObject var meters: FinisherSuiteMeters
    @State private var band = 2
    /// CROSSOVER (every band's reduction now) or GAIN REDUCTION (the picked band over time).
    @State private var screen = 0

    var body: some View {
        let b = band + 1
        let comp = (0..<4).map { meters[M.compGR + $0] }, limit = (0..<4).map { meters[M.limitGR + $0] }
        VStack(spacing: KitFaceLayout.gap) {
            Group {
                if screen == 1 { FinisherBandReductionTrace(meters: meters, band: band) } else { crossover(comp, limit) }
            }
            .frame(height: 226)
            HStack(spacing: 8) {
                FinisherCrossoverRow(prefix: "finisher.dyn", mode: "finisher.dyn.mode")
                FinisherViewKeys(titles: ["CROSSOVER", "GAIN REDUCTION"], selected: $screen)
            }
            .frame(height: 30)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(FinisherSuite.bandNames[band], titleSize: 14, padding: 9) {
                    VStack(spacing: 6) {
                        FinisherDynamicsCurve(band: b).frame(height: 118)
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("finisher.dyn.par\(b)", size: 44, label: "PARALLEL", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("finisher.dyn.gain\(b)", size: 44, label: "BAND GAIN", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        }
                        HStack(spacing: 6) {
                            FaceLatch("finisher.dyn.adaptive", title: "ADAPTIVE", width: 96, height: 26)
                            FaceLatch("finisher.dyn.auto", title: "AUTO", width: 72, height: 26)
                        }
                    }
                }
                .frame(width: 220)
                FacePlate(padding: 9) {
                    VStack(alignment: .leading, spacing: 4) {
                        row("LIMITER", ["lthr", "lratio", "latt", "lrel", "lknee"], b)
                        FaceDivider(vertical: false)
                        row("COMPRESSOR", ["cthr", "cratio", "catt", "crel", "cknee"], b)
                    }
                }
                FinisherDynamicsMeters(meters: meters, band: band)
                    .frame(width: 168)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func row(_ title: String, _ fields: [String], _ b: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            FaceTitle(title, size: 12.5, rule: true)
            HStack(alignment: .top, spacing: 2) {
                ForEach(Array(zip(fields, ["THRESH", "RATIO", "ATTACK", "RELEASE", "KNEE"])), id: \.0) { f, label in
                    KitFaceKnob("finisher.dyn.\(f)\(b)", size: 42, label: label, top: true, labelSize: 9).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func crossover(_ comp: [Float], _ limit: [Float]) -> some View {
        FinisherBandScreen(instance: instance, prefix: "finisher.dyn", selected: $band) { ctx, i, rect in
            // Each band's gain reduction now, hanging from the top (0 to −24 dB down to 60 %
            // of the screen): compressor, then the limiter's share below it, the total in dB.
            let total = comp[i] + limit[i]
            guard total < -0.05 else { return }
            let scale = rect.height * 0.6 / 24, inset = min(10, rect.width * 0.12)
            let top = rect.minY + 22
            let c = CGFloat(min(-comp[i], 24)) * scale, all = CGFloat(min(-total, 24)) * scale
            let x = rect.minX + inset, w = rect.width - 2 * inset
            ctx.fill(Path(roundedRect: CGRect(x: x, y: top, width: w, height: c), cornerRadius: 3), with: .color(Hardware.amber.opacity(0.55)))
            if all > c {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: top + c, width: w, height: all - c), cornerRadius: 3), with: .color(Hardware.ledRed.opacity(0.7)))
            }
            var edge = Path(); edge.move(to: CGPoint(x: x, y: top + all)); edge.addLine(to: CGPoint(x: x + w, y: top + all))
            ctx.stroke(edge, with: .color(FaceGlass.ink), lineWidth: 1.6)
            ctx.draw(Text(String(format: "%.1f dB", total)).font(.system(size: 10.5, weight: .heavy)).monospacedDigit().foregroundColor(FaceGlass.ink),
                     at: CGPoint(x: rect.midX, y: top + all + 3), anchor: .top)
        }
    }
}

/// The picked band's curve: level in across (−60…0 dB), level out up, the compressor then the
/// limiter, the thresholds dashed.
private struct FinisherDynamicsCurve: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let band: Int

    var body: some View {
        let p = "finisher.dyn."
        let ct = Float(face.value("\(p)cthr\(band)")), cr = Float(face.value("\(p)cratio\(band)")), ck = Float(face.value("\(p)cknee\(band)"))
        let lt = Float(face.value("\(p)lthr\(band)")), lr = Float(face.value("\(p)lratio\(band)")), lk = Float(face.value("\(p)lknee\(band)"))
        let color = accent
        FaceScreen(corner: 8) {
            Canvas { ctx, size in
                let r = CGRect(x: 6, y: 6, width: size.width - 12, height: size.height - 12)
                func pt(_ i: Float, _ o: Float) -> CGPoint {
                    CGPoint(x: r.minX + CGFloat((i + 60) / 60) * r.width, y: r.maxY - CGFloat(min(max((o + 60) / 60, 0), 1)) * r.height)
                }
                var diag = Path(); diag.move(to: pt(-60, -60)); diag.addLine(to: pt(0, 0))
                ctx.stroke(diag, with: .color(FaceGlass.ink.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                for t in [ct, lt] where t < 0 {
                    var v = Path(); v.move(to: pt(t, -60)); v.addLine(to: pt(t, 0))
                    ctx.stroke(v, with: .color(FaceGlass.ink.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                var curve = Path()
                for k in 0...120 {
                    let i = -60 + Float(k) / 2
                    let c = FinisherSuite.curve(i, threshold: ct, ratio: cr, knee: ck)
                    let l = FinisherSuite.curve(i + c, threshold: lt, ratio: lr, knee: lk)
                    let q = pt(i, i + c + l)
                    if k == 0 { curve.move(to: q) } else { curve.addLine(to: q) }
                }
                ctx.stroke(curve, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Band curve")
        .accessibilityValue(String(format: "compressor %.1f dB, %.1f to 1; limiter %.1f dB, %.1f to 1", ct, cr, lt, lr))
    }
}

/// Every band's gain change now (compressor and limiter), the picked band's numbers and DETECT.
private struct FinisherDynamicsMeters: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: FinisherSuiteMeters
    let band: Int

    var body: some View {
        let comp = (0..<4).map { meters[M.compGR + $0] }, limit = (0..<4).map { meters[M.limitGR + $0] }
        let color = accent, pick = band
        return FacePlate(padding: 9) {
            VStack(spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("LIMITER").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
                        Text(String(format: "%.1f dB", limit[band])).font(.system(size: 12, weight: .bold)).monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("COMPRESSOR").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
                        Text(String(format: "%.1f dB", comp[band])).font(.system(size: 12, weight: .bold)).monospacedDigit()
                    }
                }
                .foregroundStyle(palette.textPrimary)
                FaceScreen(corner: 8) {
                    Canvas { ctx, size in
                        let w = size.width / 4
                        for b in 0..<4 {
                            for (k, v) in [comp[b], limit[b]].enumerated() {
                                let h = size.height * CGFloat(min(-v / 24, 1))
                                let x = CGFloat(b) * w + 5 + CGFloat(k) * (w - 10) / 2
                                let rect = CGRect(x: x, y: 4, width: (w - 14) / 2, height: max(h - 4, 0))
                                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(b == pick ? (k == 0 ? 0.6 : 1) : 0.35)))
                            }
                            ctx.draw(Text("\(b + 1)").font(.system(size: 9, weight: .bold)).foregroundColor(FaceGlass.ink.opacity(0.8)),
                                     at: CGPoint(x: CGFloat(b) * w + w / 2, y: size.height - 3), anchor: .bottom)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .accessibilityElement()
                .accessibilityLabel("Gain reduction per band")
                FaceKeys("finisher.dyn.detect", height: 26, fontSize: 9.5, look: .solid, lamp: false)
            }
        }
    }
}

// MARK: EXCITER

private struct FinisherExciterPage: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject var meters: FinisherSuiteMeters
    @State private var band = 3

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FinisherBandScreen(instance: instance, prefix: "finisher.exc", selected: $band)
                .frame(height: 250)
            FinisherCrossoverRow(prefix: "finisher.exc", mode: "finisher.exc.mode")
            HStack(spacing: KitFaceLayout.gap) {
                ForEach(1...4, id: \.self) { b in
                    FacePlate(FinisherSuite.bandNames[b - 1], rule: b - 1 == band, titleSize: 13.5, padding: 9) {
                        VStack(spacing: 8) {
                            HStack(alignment: .top, spacing: 4) {
                                KitFaceKnob("finisher.exc.amount\(b)", size: 52, label: "AMOUNT", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                                KitFaceKnob("finisher.exc.mix\(b)", size: 52, label: "MIX", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            }
                            FaceKeys("finisher.exc.type\(b)", names: ["TAPE", "TUBE", "TRI", "HARD"], height: 26, fontSize: 9.5, look: .solid, lamp: false)
                            Text(String(format: "ADDS %.1f %%", meters[FinisherSuite.Meter.harmonics + b - 1]))
                                .font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(palette.textSecondary)
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: IMAGER

private struct FinisherImagerPage: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var meters: FinisherSuiteMeters
    @State private var band = 0
    /// CROSSOVER (the bands and their widths), CORRELATION (over time) or WIDTH SPECTRUM.
    @State private var screen = 0
    /// The widths as last seen, for LINK BANDS (one band moved = the others by the same).
    @State private var lastWidths: [Double] = []

    var body: some View {
        let widths = (1...4).map { face.value("finisher.img.width\($0)") }
        VStack(spacing: KitFaceLayout.gap) {
            Group {
                if screen == 1 {
                    FinisherCorrelationTrace(meters: meters)
                } else if screen == 2, let ring = instance.processor?.stereoField {
                    FinisherWidthSpectrumScreen(instance: instance, ring: ring)
                } else {
                    bandScreen(widths)
                }
            }
            .frame(height: 196)
            HStack(spacing: 8) {
                FinisherCrossoverRow(prefix: "finisher.img")
                FinisherViewKeys(titles: ["CROSSOVER", "CORRELATION", "WIDTH SPECTRUM"], selected: $screen)
            }
            .frame(height: 30)
            HStack(spacing: KitFaceLayout.gap) {
                // The output's stereo image, live: POLAR SAMPLE, POLAR LEVEL or LISSAJOUS (the
                // same scope and styles as STEREO SPREAD, UI/StereoFieldScope.swift).
                FaceScreen(glow: 0.15) {
                    if let ring = instance.processor?.stereoField {
                        GeometryReader { g in
                            StereoFieldScope(ring: ring)
                                .frame(width: g.size.width, height: g.size.height)
                        }
                        .padding(8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                stereoColumns(widths)
                VStack(spacing: KitFaceLayout.gap) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: KitFaceLayout.gap) {
                            ForEach(1...2, id: \.self) { col in bandPlate(row * 2 + col) }
                        }
                    }
                    HStack(spacing: KitFaceLayout.gap) {
                        FacePlate("OVERALL", titleSize: 12.5, padding: 8, fit: false) {
                            VStack(spacing: 4) {
                                KitFaceKnob("finisher.width", size: 46, label: "WIDTH", top: true, labelSize: 9)
                                FaceLatch("finisher.img.link", title: "LINK BANDS", width: 104, height: 24)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .frame(width: 272)
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear { lastWidths = widths }
        .onChange(of: widths) { now in link(now) }
    }

    /// LINK BANDS: when one band's WIDTH moves, the others move by the same amount (held to
    /// 0…200 %), inside the same undo step as the move.
    private func link(_ now: [Double]) {
        defer { lastWidths = (1...4).map { face.value("finisher.img.width\($0)") } }
        guard face.on("finisher.img.link"), lastWidths.count == 4 else { return }
        let moved = (0..<4).filter { now[$0] != lastWidths[$0] }
        guard moved.count == 1, let b = moved.first else { return }
        let delta = now[b] - lastWidths[b]
        for o in 0..<4 where o != b {
            face.set("finisher.img.width\(o + 1)", min(200, max(0, lastWidths[o] + delta)))
        }
    }

    /// Beside the scope: the picked band's WIDTH, and STEREOIZE (on, DELAY, MODE I / II).
    private func stereoColumns(_ widths: [Double]) -> some View {
        let id = "finisher.img.width\(band + 1)"
        let st = face.on("finisher.img.st.on")
        return HStack(spacing: KitFaceLayout.gap) {
            FacePlate("WIDTH", titleSize: 12.5, padding: 8, fit: false) {
                VStack(spacing: 6) {
                    Text(FinisherSuite.bandNames[band]).font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    FinisherVerticalSlider(id: id).id(id)
                    Text(String(format: "%.0f %%", widths[band])).font(.system(size: 13, weight: .bold)).monospacedDigit()
                        .foregroundStyle(palette.textPrimary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: 78)
            FacePlate("STEREOIZE", titleSize: 12.5, padding: 8, fit: false) {
                VStack(spacing: 6) {
                    FaceLatch("finisher.img.st.on", title: st ? "ON" : "OFF", width: 76, height: 24)
                    FinisherVerticalSlider(id: "finisher.img.st.delay", dim: !st)
                    Text(String(format: "%.1f ms", face.value("finisher.img.st.delay"))).font(.system(size: 13, weight: .bold)).monospacedDigit()
                        .foregroundStyle(st ? palette.textPrimary : palette.textSecondary).lineLimit(1)
                    Text("MODE").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
                    FaceKeys("finisher.img.st.mode", height: 24, fontSize: 11, lamp: false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: 96)
        }
    }

    private func bandScreen(_ widths: [Double]) -> some View {
        FinisherBandScreen(instance: instance, prefix: "finisher.img", selected: $band) { ctx, b, rect in
            // The band's width: a bar from the middle, 100 % = half the band's height.
            let w = CGFloat(widths[b] / 200), mid = rect.midY
            let h = rect.height * 0.62 * w
            let bar = CGRect(x: rect.midX - min(26, rect.width * 0.3), y: mid - h / 2, width: min(52, rect.width * 0.6), height: h)
            ctx.stroke(Path(roundedRect: bar, cornerRadius: 4), with: .color(FaceGlass.ink.opacity(0.65)), lineWidth: 1.4)
            ctx.draw(Text(String(format: "%.0f %%", widths[b])).font(.system(size: 11, weight: .bold)).foregroundColor(FaceGlass.ink),
                     at: CGPoint(x: rect.midX, y: mid), anchor: .center)
        }
    }

    private func bandPlate(_ b: Int) -> some View {
        FacePlate(FinisherSuite.bandNames[b - 1], rule: b - 1 == band, titleSize: 12.5, padding: 8, fit: false) {
            VStack(spacing: 4) {
                KitFaceKnob("finisher.img.width\(b)", size: 46, label: "WIDTH", top: true, labelSize: 9)
                let side = meters[FinisherSuite.Meter.sideLevel + b - 1]
                Text(side > -100 ? String(format: "SIDES %.1f dB", side) : "SIDES –")
                    .font(.system(size: 9.5, weight: .bold)).monospacedDigit().foregroundStyle(palette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A parameter as an upright slider: a well filled from the bottom, a round cap. Drags move it
/// by how far the finger goes (not to where it lands), one undo step a drag; double tap resets.
private struct FinisherVerticalSlider: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    var dim = false
    @State private var start: Double?
    @State private var pressGate = PressGate()

    var body: some View {
        let spec = face.spec(id)
        let span = max(spec.maximum - spec.minimum, 1e-9)
        let at = CGFloat(min(max((face.value(id) - spec.minimum) / span, 0), 1))
        GeometryReader { g in
            let cap: CGFloat = 20, travel = max(g.size.height - cap, 1)
            let y = cap / 2 + travel * (1 - at)
            ZStack(alignment: .top) {
                Capsule().fill(palette.well).frame(width: 6)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
                    .padding(.vertical, cap / 2)
                Capsule().fill(accent.opacity(dim ? 0.3 : 0.9)).frame(width: 6, height: max(g.size.height - cap / 2 - y, 0))
                    .offset(y: y)
                Circle().fill(Color.clear).frame(width: cap, height: cap)
                    .background(StockHybridDialCap(active: !dim, accent: accent))
                    .offset(y: y - cap / 2)
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        guard pressGate.admit(d.startLocation) else { return }
                        if start == nil { start = face.value(id); face.begin() }
                        let moved = -Double(d.translation.height / travel) * span
                        face.set(id, min(spec.maximum, max(spec.minimum, (start ?? 0) + moved)))
                    }
                    .onEnded { d in
                        guard pressGate.end(d.startLocation) else { return }
                        if start != nil { face.end() }
                        start = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { face.tap(id, spec.defaultValue) })
        }
        .frame(minHeight: 60, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.label)
        .accessibilityValue(String(format: "%.1f", face.value(id)))
        .accessibilityAdjustableAction { dir in
            face.tap(id, min(spec.maximum, max(spec.minimum, face.value(id) + (dir == .increment ? 1 : -1) * span / 50)))
        }
    }
}

// MARK: MAXIMIZER

/// The view keys over a FINISHER screen: one lit at a time.
private struct FinisherViewKeys: View {
    @Environment(\.faceAccent) private var accent
    let titles: [String]
    @Binding var selected: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(titles.indices, id: \.self) { i in
                Button { selected = i } label: {
                    Text(titles[i]).font(.system(size: 10.5, weight: .heavy)).kerning(0.6)
                        .foregroundStyle(i == selected ? FaceGlass.top : FaceGlass.ink.opacity(0.8))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 5).fill(i == selected ? accent : Color.black.opacity(0.35)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
    }
}

/// Scrolling traces (the last 8 s, newest at the right), drawn into a Canvas.
private enum FinisherTrace {
    /// dB lines with their numbers left of `r`, from `hi` down to `lo` every `step`.
    static func scale(_ ctx: inout GraphicsContext, lo: Float, hi: Float, step: Float, in r: CGRect, unit: String = " dB") {
        let ink = FaceGlass.ink
        for v in stride(from: hi, through: lo, by: -step) {
            let y = self.y(v, lo: lo, hi: hi, r)
            var p = Path(); p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
            ctx.stroke(p, with: .color(ink.opacity(0.08)), lineWidth: 1)
            let text = unit.isEmpty ? String(format: v > 0 ? "+%.1f" : "%.1f", v).replacingOccurrences(of: "-", with: "−") : "\(Int(v))\(unit)"
            ctx.draw(Text(text).font(.system(size: 9.5, weight: .semibold)).foregroundColor(ink.opacity(0.8)),
                     at: CGPoint(x: r.minX - 6, y: y), anchor: .trailing)
        }
    }

    @inline(__always) static func y(_ v: Float, lo: Float, hi: Float, _ r: CGRect) -> CGFloat {
        r.minY + CGFloat((hi - min(max(v, lo), hi)) / (hi - lo)) * r.height
    }
    @inline(__always) static func x(_ i: Int, _ n: Int, _ r: CGRect) -> CGFloat {
        r.minX + CGFloat(i) / CGFloat(max(n - 1, 1)) * r.width
    }

    /// The level behind a trace: each moment's peak as a bar mirrored about the middle, −48 dB
    /// at the middle, 0 dB filling the height.
    static func waveform(_ ctx: inout GraphicsContext, _ peaks: [Float], in r: CGRect, color: Color) {
        var p = Path()
        let n = peaks.count, w = max(1, r.width / CGFloat(max(n, 1)))
        for (i, db) in peaks.enumerated() where db > -48 {
            let h = r.height * CGFloat((db + 48) / 48) * 0.5
            p.addRect(CGRect(x: x(i, n, r) - w / 2, y: r.midY - h, width: w, height: 2 * h))
        }
        ctx.fill(p, with: .color(color))
    }

    /// `values` on lo…hi as a line, filled toward `base`.
    static func line(_ ctx: inout GraphicsContext, _ values: [Float], lo: Float, hi: Float, base: Float, in r: CGRect, stroke: Color, fill: Color) {
        let n = values.count, yb = y(base, lo: lo, hi: hi, r)
        var line = Path(), area = Path()
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: x(i, n, r), y: y(v, lo: lo, hi: hi, r))
            if i == 0 { line.move(to: pt); area.move(to: CGPoint(x: pt.x, y: yb)) } else { line.addLine(to: pt) }
            area.addLine(to: pt)
        }
        area.addLine(to: CGPoint(x: r.maxX, y: yb)); area.closeSubpath()
        ctx.fill(area, with: .color(fill))
        ctx.stroke(line, with: .color(stroke), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }
}

/// IMAGER's CORRELATION view: the output's correlation over the last 8 s, +1 (the same both
/// sides) at the top, −1 (opposed) at the bottom; in phase light, out of phase red.
private struct FinisherCorrelationTrace: View {
    @ObservedObject var meters: FinisherSuiteMeters

    var body: some View {
        let values = meters.correlation, now = values.last ?? 0
        FaceScreen(glow: 0.15) {
            Canvas { ctx, size in
                let r = CGRect(x: 44, y: 40, width: size.width - 54, height: size.height - 50)
                FinisherTrace.scale(&ctx, lo: -1, hi: 1, step: 0.5, in: r, unit: "")
                let upper = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)
                let lower = CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)
                for (clip, colour) in [(upper, FaceGlass.ink), (lower, Hardware.ledRed)] {
                    ctx.drawLayer { layer in
                        layer.clip(to: Path(clip))
                        FinisherTrace.line(&layer, values, lo: -1, hi: 1, base: 0, in: r, stroke: colour, fill: colour.opacity(0.28))
                    }
                }
                ctx.draw(Text(String(format: "%+.2f", now).replacingOccurrences(of: "-", with: "−"))
                            .font(.system(size: 13, weight: .heavy)).monospacedDigit()
                            .foregroundColor(now < 0 ? Hardware.ledRed : FaceGlass.ink),
                         at: CGPoint(x: r.maxX - 4, y: r.minY - 6), anchor: .bottomTrailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Correlation over time")
        .accessibilityValue(String(format: "%+.2f now", now))
    }
}

/// IMAGER's WIDTH SPECTRUM, read from the output (StereoFieldRing) on the main thread 30 times
/// a second while the view is on screen. With no new sound it hears silence, so the picture
/// empties instead of freezing on the last reading.
final class FinisherWidthModel: ObservableObject {
    @Published private(set) var width = [Float](repeating: 0, count: FinisherWidthSpectrum.bandCount)
    @Published private(set) var level = [Float](repeating: -120, count: FinisherWidthSpectrum.bandCount)
    private let analyser = FinisherWidthSpectrum()
    private let pairs = UnsafeMutablePointer<Float>.allocate(capacity: 2 * StereoFieldRing.capacity)
    private var ring: StereoFieldRing?
    private var mark = -1
    private var timer: Timer?
    private var last = 0.0
    private var sampleRate: () -> Double = { 48_000 }

    deinit { timer?.invalidate(); ring?.stopWatching(); pairs.deallocate() }

    func start(_ ring: StereoFieldRing, sampleRate: @escaping () -> Double) {
        guard self.ring !== ring || timer == nil else { return }
        stop()
        self.ring = ring
        self.sampleRate = sampleRate
        ring.startWatching()
        mark = -1
        _ = ring.copyNew(since: &mark, into: pairs, maxPairs: StereoFieldRing.capacity)
        analyser.clear()
        last = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate(); timer = nil
        ring?.stopWatching(); ring = nil
    }

    private func tick() {
        guard let ring else { return }
        let now = ProcessInfo.processInfo.systemUptime, seconds = min(max(now - last, 0), 0.25)
        last = now
        let rate = sampleRate()
        let n = ring.copyNew(since: &mark, into: pairs, maxPairs: StereoFieldRing.capacity)
        if n > 0 {
            analyser.feed(pairs, count: n)
        } else {
            // Nothing new (stopped, or the track silent): that much silence.
            let quiet = min(Int(seconds * rate), StereoFieldRing.capacity)
            for i in 0..<(2 * quiet) { pairs[i] = 0 }
            analyser.feed(pairs, count: quiet)
        }
        analyser.analyse(sampleRate: rate, seconds: seconds)
        if analyser.width != width { width = analyser.width }
        if analyser.level != level { level = analyser.level }
    }
}

/// The output's width at each frequency, mirrored about a centre line: mono sound is the line
/// alone; the shape opens with the side's share of each band, to the dashed WIDE lines at as
/// much side as mid and red past them (more side than mid: the two sides out of phase). A band
/// is as bright as it is loud. The crossovers are drawn where the CROSSOVER view has them.
private struct FinisherWidthSpectrumScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let ring: StereoFieldRing
    @StateObject private var model = FinisherWidthModel()

    var body: some View {
        let width = model.width, level = model.level, color = accent
        let xs = FinisherSuite.crossovers(face.value("finisher.img.x1"), face.value("finisher.img.x2"), face.value("finisher.img.x3"))
        let heard = level.contains { $0 > -90 }
        let loud = level.indices.filter { level[$0] > -60 }
        let overall = loud.isEmpty ? 0 : loud.reduce(Float(0)) { $0 + width[$1] } / Float(loud.count)
        FaceScreen(glow: 0.15) {
            Canvas { ctx, size in
                let r = BandPlot.rect(size), ink = FaceGlass.ink
                let mid = r.midY, half = r.height / 2 - 2
                for (hz, label) in BandPlot.marks {
                    let x = BandPlot.x(hz, r)
                    var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    ctx.stroke(p, with: .color(ink.opacity(0.06)), lineWidth: 1)
                    ctx.draw(Text(label).font(.system(size: 9.5, weight: .semibold)).foregroundColor(ink.opacity(0.7)),
                             at: CGPoint(x: x, y: r.maxY + 12), anchor: .center)
                }
                for hz in [xs.0, xs.1, xs.2] {
                    let x = BandPlot.x(hz, r)
                    var p = Path(); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    ctx.stroke(p, with: .color(ink.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                // WIDE (as much side as mid) above and below the centre.
                for sign in [CGFloat(-1), 1] {
                    let y = mid + sign * half * 0.5
                    var p = Path(); p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                    ctx.stroke(p, with: .color(ink.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                ctx.draw(Text("WIDE").font(.system(size: 9, weight: .bold)).foregroundColor(ink.opacity(0.6)),
                         at: CGPoint(x: r.maxX - 4, y: mid - half * 0.5 - 2), anchor: .bottomTrailing)
                ctx.draw(Text("OUT OF PHASE").font(.system(size: 9, weight: .bold)).foregroundColor(Hardware.ledRed.opacity(0.8)),
                         at: CGPoint(x: r.maxX - 4, y: r.minY + 2), anchor: .topTrailing)
                // Each band: a bar from the centre, as bright as the band is loud.
                var outline = Path()
                for b in 0..<FinisherWidthSpectrum.bandCount {
                    let x0 = BandPlot.x(FinisherWidthSpectrum.edgeHz(b), r), x1 = BandPlot.x(FinisherWidthSpectrum.edgeHz(b + 1), r)
                    let w = CGFloat(width[b]), h = half * w
                    let bright = Double(min(max((level[b] + 72) / 60, 0), 1))
                    if bright > 0 && h > 0.5 {
                        let inPhase = min(h, half * 0.5)
                        ctx.fill(Path(CGRect(x: x0, y: mid - inPhase, width: max(x1 - x0 - 0.5, 0.5), height: 2 * inPhase)),
                                 with: .color(color.opacity(0.18 + 0.62 * bright)))
                        if h > half * 0.5 {
                            let over = h - half * 0.5, barWidth = max(x1 - x0 - 0.5, 0.5)
                            let red = GraphicsContext.Shading.color(Hardware.ledRed.opacity(0.25 + 0.6 * bright))
                            ctx.fill(Path(CGRect(x: x0, y: mid - h, width: barWidth, height: over)), with: red)
                            ctx.fill(Path(CGRect(x: x0, y: mid + half * 0.5, width: barWidth, height: over)), with: red)
                        }
                    }
                    let top = CGPoint(x: (x0 + x1) / 2, y: mid - (bright > 0 ? h : 0))
                    if b == 0 { outline.move(to: top) } else { outline.addLine(to: top) }
                }
                ctx.stroke(outline, with: .color(color), lineWidth: 1.2)
                ctx.stroke(outline.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * mid)), with: .color(color), lineWidth: 1.2)
                // Mono: the centre line.
                var centre = Path(); centre.move(to: CGPoint(x: r.minX, y: mid)); centre.addLine(to: CGPoint(x: r.maxX, y: mid))
                ctx.stroke(centre, with: .color(ink.opacity(0.7)), lineWidth: 1)
                ctx.draw(Text(heard ? String(format: "WIDTH SPECTRUM  SIDE %.0f %%", overall * 100) : "WIDTH SPECTRUM  NO SOUND")
                            .font(.system(size: 11, weight: .heavy)).monospacedDigit().foregroundColor(ink),
                         at: CGPoint(x: r.minX + 4, y: r.minY + 2), anchor: .topLeading)
            }
        }
        .onAppear { start() }
        .onChange(of: ObjectIdentifier(ring)) { _ in start() }
        .onDisappear { model.stop() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stereo width by frequency")
        .accessibilityValue(heard ? String(format: "Side %.0f percent of the sound", overall * 100) : "No sound")
    }

    private func start() {
        let instance = instance
        model.start(ring) { instance.sampleRate }
    }
}

/// DYNAMICS' GAIN REDUCTION view: the picked band's gain change over the last 8 s (0 at the
/// top to −24 dB), over the band's own level.
private struct FinisherBandReductionTrace: View {
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: FinisherSuiteMeters
    let band: Int

    var body: some View {
        let reduction = meters.bandReduction[band], level = meters.bandLevel[band], color = accent
        let now = reduction.last ?? 0
        FaceScreen(glow: 0.15) {
            Canvas { ctx, size in
                let r = CGRect(x: 44, y: 40, width: size.width - 54, height: size.height - 50)
                FinisherTrace.waveform(&ctx, level, in: r, color: FaceGlass.ink.opacity(0.16))
                FinisherTrace.scale(&ctx, lo: -24, hi: 0, step: 6, in: r)
                FinisherTrace.line(&ctx, reduction, lo: -24, hi: 0, base: 0, in: r, stroke: color, fill: color.opacity(0.28))
                ctx.draw(Text("\(FinisherSuite.bandNames[band])  " + String(format: "%.1f dB", now).replacingOccurrences(of: "-", with: "−"))
                            .font(.system(size: 12, weight: .heavy)).monospacedDigit().foregroundColor(FaceGlass.ink),
                         at: CGPoint(x: r.maxX - 4, y: r.minY - 6), anchor: .bottomTrailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(FinisherSuite.bandNames[band]) gain reduction over time")
        .accessibilityValue(String(format: "%.1f dB now", now))
    }
}

private enum FinisherGraph: Int, CaseIterable {
    case limiting, loudness, spectrum
    var title: String { ["GAIN REDUCTION", "LOUDNESS", "SPECTRUM"][rawValue] }
}

private struct FinisherMaximizerPage: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var meters: FinisherSuiteMeters
    @State private var graph = FinisherGraph.limiting
    /// STEREO INDEPENDENCE's two amounts as last seen, for LINK (one moved = the other by the same).
    @State private var lastIndependence: [Double] = []
    private static let independence = ["finisher.max.ind.transient", "finisher.max.ind.sustain"]

    var body: some View {
        let amounts = Self.independence.map { face.value($0) }
        VStack(spacing: KitFaceLayout.gap) {
            FinisherMaxGraph(instance: instance, meters: meters, graph: $graph)
                .frame(height: 232)
            HStack(spacing: KitFaceLayout.gap) {
                FinisherThresholdMeter(meters: meters)
                    .frame(width: 176)
                VStack(spacing: KitFaceLayout.gap) {
                    FacePlate(padding: 9) {
                        VStack(spacing: 7) {
                            HStack(spacing: 6) {
                                KitFaceKnob("finisher.max.char", size: 46, label: "CHARACTER", top: true, labelSize: 9)
                                KitFaceKnob("finisher.max.transient", size: 46, label: "TRANSIENT", top: true, labelSize: 9)
                            }
                            FaceLatch("finisher.max.tp", title: "TRUE PEAK", width: 124, height: 26)
                        }
                    }
                    // Each side limited by its own peaks instead of the louder side's: for
                    // attacks (TRANSIENT) and for held sound (SUSTAIN).
                    FacePlate("STEREO INDEPENDENCE", titleSize: 10.5, padding: 9) {
                        VStack(spacing: 7) {
                            HStack(spacing: 6) {
                                KitFaceKnob(Self.independence[0], size: 46, label: "TRANSIENT", top: true, labelSize: 9)
                                KitFaceKnob(Self.independence[1], size: 46, label: "SUSTAIN", top: true, labelSize: 9)
                            }
                            FaceLatch("finisher.max.ind.link", title: "LINK", width: 124, height: 26)
                        }
                    }
                }
                .frame(width: 150)
                FinisherLoudnessPanel(instance: instance, meters: meters)
                FacePlate("MODE", titleSize: 13, padding: 9) {
                    VStack(spacing: 8) {
                        FaceKeys("finisher.max.mode", height: 26, fontSize: 10, vertical: true, look: .solid, lamp: false)
                        FinisherMaxNumbers(meters: meters)
                    }
                }
                .frame(width: 132)
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear { lastIndependence = amounts }
        .onChange(of: amounts) { now in link(now) }
    }

    /// LINK: when one amount moves, the other moves by the same (held to 0…100 %), inside the
    /// same undo step as the move.
    private func link(_ now: [Double]) {
        defer { lastIndependence = Self.independence.map { face.value($0) } }
        guard face.on("finisher.max.ind.link"), lastIndependence.count == 2 else { return }
        let moved = (0..<2).filter { now[$0] != lastIndependence[$0] }
        guard moved.count == 1, let b = moved.first else { return }
        let o = 1 - b
        face.set(Self.independence[o], min(100, max(0, lastIndependence[o] + now[b] - lastIndependence[b])))
    }
}

/// GAIN REDUCTION (the last 8 s, 0 to −24 dB from the top), LOUDNESS (momentary over the last
/// 8 s against TARGET) or the SPECTRUM.
private struct FinisherMaxGraph: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var meters: FinisherSuiteMeters
    @Binding var graph: FinisherGraph

    var body: some View {
        let color = accent
        let target = Float(face.value("finisher.lufs"))
        let limiting = meters.limiting, loudness = meters.loudness, peaks = meters.peaks, which = graph
        FaceScreen(glow: 0.15) {
            ZStack(alignment: .topLeading) {
                if which == .spectrum {
                    FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -84, strength: 0.8)
                        .padding(EdgeInsets(top: 40, leading: 10, bottom: 10, trailing: 10))
                } else {
                    Canvas { ctx, size in
                        let r = CGRect(x: 44, y: 40, width: size.width - 54, height: size.height - 50)
                        let ink = FaceGlass.ink
                        let lo: Float = which == .limiting ? -24 : -40, hi: Float = 0
                        func y(_ db: Float) -> CGFloat { r.minY + CGFloat((hi - min(max(db, lo), hi)) / (hi - lo)) * r.height }
                        for db in stride(from: hi, through: lo, by: which == .limiting ? -6 : -10) {
                            var p = Path(); p.move(to: CGPoint(x: r.minX, y: y(db))); p.addLine(to: CGPoint(x: r.maxX, y: y(db)))
                            ctx.stroke(p, with: .color(ink.opacity(0.08)), lineWidth: 1)
                            ctx.draw(Text("\(Int(db)) dB").font(.system(size: 9.5, weight: .semibold)).foregroundColor(ink.opacity(0.8)),
                                     at: CGPoint(x: r.minX - 6, y: y(db)), anchor: .trailing)
                        }
                        if which == .limiting { FinisherTrace.waveform(&ctx, peaks, in: r, color: ink.opacity(0.16)) }
                        let values = which == .limiting ? limiting : loudness
                        let n = values.count
                        var line = Path(), fill = Path()
                        for (i, v) in values.enumerated() {
                            let x = r.minX + CGFloat(i) / CGFloat(max(n - 1, 1)) * r.width
                            let p = CGPoint(x: x, y: y(v))
                            if i == 0 { line.move(to: p); fill.move(to: CGPoint(x: x, y: which == .limiting ? r.minY : r.maxY)) }
                            else { line.addLine(to: p) }
                            fill.addLine(to: p)
                        }
                        fill.addLine(to: CGPoint(x: r.maxX, y: which == .limiting ? r.minY : r.maxY)); fill.closeSubpath()
                        ctx.fill(fill, with: .color(color.opacity(0.28)))
                        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        if which == .loudness {
                            var t = Path(); t.move(to: CGPoint(x: r.minX, y: y(target))); t.addLine(to: CGPoint(x: r.maxX, y: y(target)))
                            ctx.stroke(t, with: .color(ink.opacity(0.8)), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
                            ctx.draw(Text(String(format: "TARGET %.1f", target)).font(.system(size: 9.5, weight: .bold)).foregroundColor(ink),
                                     at: CGPoint(x: r.maxX - 4, y: y(target) - 3), anchor: .bottomTrailing)
                        }
                    }
                }
                FinisherViewKeys(titles: FinisherGraph.allCases.map(\.title),
                                 selected: Binding(get: { graph.rawValue }, set: { graph = FinisherGraph(rawValue: $0) ?? .limiting }))
                    .padding(10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(graph.title)
    }
}

/// THRESHOLD (−LOUDNESS GAIN) and CEILING as handles on a tall −30…0 dB meter of what goes in
/// (IN, with the gain reduction now hanging inside it from 0 dB) and what leaves (OUT), with a
/// dB scale; the numbers (and the gain reduction's) sit above it. Drag a handle up or
/// down (the nearer one moves).
private struct FinisherThresholdMeter: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: FinisherSuiteMeters
    @State private var dragging: String?
    /// The meter's range (dB below full scale at the bottom).
    private static let floorDB = 30.0
    /// The scale's marks.
    private static let marks: [Double] = [0, -3, -6, -9, -12, -15, -18, -21, -24, -27, -30]

    var body: some View {
        let threshold = -face.value("finisher.gain") - Double(meters[FinisherSuite.Meter.lockOffset])
        let ceiling = face.value("finisher.ceiling")
        let inPeak = meters[FinisherSuite.Meter.inPeak], outPeak = meters[1]
        let reduction = Double(min(0, meters[FinisherSuite.Meter.limitNow]))
        let color = accent, held = dragging
        FacePlate(padding: 9, fit: false) {
            VStack(spacing: 6) {
                HStack(alignment: .top, spacing: 4) {
                    number("THRESHOLD", threshold).frame(maxWidth: .infinity, alignment: .leading)
                    number("GAIN RED.", reduction).frame(maxWidth: .infinity)
                    number("CEILING", ceiling).frame(maxWidth: .infinity, alignment: .trailing)
                }
                GeometryReader { g in
                    Canvas { ctx, size in
                        let scaleWidth: CGFloat = 26
                        let well = CGRect(x: scaleWidth, y: 0, width: size.width - scaleWidth, height: size.height)
                        func y(_ db: Double) -> CGFloat { Self.y(db, height: size.height) }
                        ctx.fill(Path(roundedRect: well, cornerRadius: 6),
                                 with: .linearGradient(Gradient(colors: [FaceGlass.top, FaceGlass.bottom]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                        // Scale: a tick and a number every 3 dB.
                        for db in Self.marks {
                            var t = Path(); t.move(to: CGPoint(x: well.minX, y: y(db))); t.addLine(to: CGPoint(x: well.maxX, y: y(db)))
                            ctx.stroke(t, with: .color(FaceGlass.ink.opacity(0.07)), lineWidth: 1)
                            ctx.draw(Text(db == 0 ? "0" : String(format: "%.0f", db)).font(.system(size: 9, weight: .semibold)).monospacedDigit()
                                        .foregroundColor(palette.textSecondary),
                                     at: CGPoint(x: scaleWidth - 4, y: y(db)), anchor: .trailing)
                        }
                        // IN and OUT peaks, side by side.
                        let barWidth = (well.width - 30) / 2
                        for (k, v) in [Double(inPeak), Double(outPeak)].enumerated() {
                            let top = y(min(v, 0))
                            let bar = CGRect(x: well.minX + 10 + CGFloat(k) * (barWidth + 10), y: top, width: barWidth, height: max(size.height - top, 0))
                            ctx.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(color.opacity(k == 0 ? 0.45 : 0.9)))
                            // Inside IN: the gain reduction now, hanging from 0 dB.
                            if k == 0 && reduction < -0.05 {
                                let gr = CGRect(x: bar.midX - barWidth * 0.2, y: y(0), width: barWidth * 0.4, height: y(reduction) - y(0))
                                ctx.fill(Path(roundedRect: gr, cornerRadius: 2), with: .color(Hardware.ledRed.opacity(0.9)))
                            }
                            ctx.draw(Text(k == 0 ? "IN" : "OUT").font(.system(size: 8.5, weight: .heavy)).foregroundColor(FaceGlass.ink.opacity(0.75)),
                                     at: CGPoint(x: bar.midX, y: size.height - 4), anchor: .bottom)
                        }
                        // THRESHOLD (left handle) and CEILING (right handle) across the meter.
                        for (id, db) in [("finisher.gain", threshold), ("finisher.ceiling", ceiling)] {
                            let left = id == "finisher.gain"
                            var p = Path(); p.move(to: CGPoint(x: well.minX, y: y(db))); p.addLine(to: CGPoint(x: well.maxX, y: y(db)))
                            ctx.stroke(p, with: .color(FaceGlass.ink.opacity(held == id ? 1 : 0.85)), lineWidth: held == id ? 2.6 : 1.6)
                            var tab = Path()
                            let x0 = left ? well.minX : well.maxX, dir: CGFloat = left ? 1 : -1, yy = y(db)
                            tab.move(to: CGPoint(x: x0, y: yy - 7)); tab.addLine(to: CGPoint(x: x0 + dir * 11, y: yy))
                            tab.addLine(to: CGPoint(x: x0, y: yy + 7)); tab.closeSubpath()
                            ctx.fill(tab, with: .color(FaceGlass.ink))
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(g.size, threshold: threshold, ceiling: ceiling))
                }
                .frame(maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Threshold and ceiling")
        .accessibilityValue(String(format: "threshold %.1f dB, gain reduction %.1f dB, ceiling %.1f dB", threshold, reduction, ceiling))
        .accessibilityAdjustableAction { dir in
            let g = face.value("finisher.gain")
            face.tap("finisher.gain", min(24, max(0, g + (dir == .increment ? 0.5 : -0.5))))
        }
    }

    private static func y(_ db: Double, height: CGFloat) -> CGFloat {
        let inset: CGFloat = 6
        return inset + (height - 2 * inset) * CGFloat(min(max(-db / floorDB, 0), 1))
    }

    private func number(_ title: String, _ db: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
            Text(String(format: "%.1f dB", db)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    /// The handle nearest the press moves (THRESHOLD sets LOUDNESS GAIN); one undo step a drag.
    private func drag(_ size: CGSize, threshold: Double, ceiling: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                if dragging == nil {
                    let dt = abs(Self.y(threshold, height: size.height) - g.startLocation.y)
                    let dc = abs(Self.y(ceiling, height: size.height) - g.startLocation.y)
                    dragging = dt <= dc ? "finisher.gain" : "finisher.ceiling"
                    face.begin()
                }
                let inset: CGFloat = 6
                let db = -Double((g.location.y - inset) / max(size.height - 2 * inset, 1)) * Self.floorDB
                if dragging == "finisher.gain" {
                    face.set("finisher.gain", min(24, max(0, -db - Double(meters[FinisherSuite.Meter.lockOffset]))))
                } else {
                    face.set("finisher.ceiling", min(0, max(-6, db)))
                }
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if dragging != nil { face.end() }
                dragging = nil
            }
    }
}

/// The loudness readings with TARGET and TARGET LOCK.
private struct FinisherLoudnessPanel: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var meters: FinisherSuiteMeters

    var body: some View {
        let integrated = meters[M.integrated], target = Float(face.value("finisher.lufs"))
        let locked = face.on("finisher.lock")
        let miss = integrated > -70 ? integrated - target : 0
        return FacePlate("LOUDNESS", titleSize: 13, padding: 9) {
            VStack(spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("INTEGRATED").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
                        Text(integrated > -70 ? String(format: "%.1f LUFS", integrated) : "– LUFS")
                            .font(.system(size: 19, weight: .heavy)).monospacedDigit().foregroundStyle(palette.textPrimary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(integrated <= -70 ? "TARGET" : (abs(miss) < 0.5 ? "ON TARGET" : (miss < 0 ? "BELOW TARGET" : "ABOVE TARGET")))
                            .font(.system(size: 9, weight: .bold)).foregroundStyle(accent)
                        Text(integrated > -70 ? String(format: "%+.1f LU", miss) : "–")
                            .font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
                    }
                }
                HStack(spacing: 5) {
                    cell("MOM", meters[0]); cell("ST", meters[M.shortTerm])
                    cell("LRA", meters[M.range], lu: true); cell("TP", meters[M.truePeakMax])
                }
                HStack(spacing: 6) {
                    Text("TARGET").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.textSecondary)
                    stepKey("minus", -0.5)
                    Text(String(format: "%.1f", target)).font(.system(size: 15, weight: .heavy)).monospacedDigit()
                        .foregroundStyle(palette.textPrimary).frame(width: 52)
                    stepKey("plus", 0.5)
                    Spacer(minLength: 0)
                    Button { instance.hand(LufsMeter.Reset()) } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.textPrimary).frame(width: 30, height: 26)
                            .faceKey(on: false, accent: accent).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reset loudness")
                }
                Button { face.tap("finisher.lock", locked ? 0 : 1) } label: {
                    Text(locked ? String(format: "TARGET LOCKED  %+.1f dB", meters[M.lockOffset]) : "LOCK TO TARGET")
                        .font(.system(size: 11.5, weight: .heavy)).kerning(0.6).monospacedDigit()
                        .foregroundStyle(locked ? Color.white : palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .faceKey(on: locked, accent: accent, look: .solid)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Target lock")
                .accessibilityValue(locked ? "On" : "Off")
            }
        }
    }

    private func cell(_ title: String, _ v: Float, lu: Bool = false) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.textSecondary)
            Text(lu ? String(format: "%.1f", v) : (v > -70 ? String(format: "%.1f", v) : "–"))
                .font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
        }
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.well.opacity(0.6)))
    }

    private func stepKey(_ symbol: String, _ by: Double) -> some View {
        Button {
            let spec = face.spec("finisher.lufs")
            face.tap("finisher.lufs", min(spec.maximum, max(spec.minimum, ((face.value("finisher.lufs") + by) * 2).rounded() / 2)))
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textPrimary)
                .frame(width: 26, height: 26).faceKey(on: false, accent: accent).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(by > 0 ? "Raise target" : "Lower target")
    }
}

/// CREST Δ (how much the peak-to-average shrank), the release in use and the highest true peak.
private struct FinisherMaxNumbers: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var meters: FinisherSuiteMeters

    var body: some View {
        let crestIn = meters[M.inPeak] - meters[M.inRMS], crestOut = meters[1] - meters[M.outRMS]
        let live = meters[M.inRMS] > -100 && meters[M.outRMS] > -100
        return VStack(alignment: .leading, spacing: 3) {
            number("CREST Δ", live ? String(format: "%+.1f dB", crestOut - crestIn) : "–")
            number("RELEASE", String(format: "%.0f ms", meters[M.releaseMs]))
            number("TP MAX", meters[M.truePeakMax] > -100 ? String(format: "%.1f", meters[M.truePeakMax]) : "–")
        }
    }

    private func number(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
            Spacer(minLength: 2)
            Text(value).font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
        }
    }
}
