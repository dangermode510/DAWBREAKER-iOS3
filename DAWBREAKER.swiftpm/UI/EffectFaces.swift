// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - FINISHER, TRUEPHASE EQ and MIRROR EQ faces
//
// The three stock Audio FX with their own face, laid out after their approved designs and built
// from the instrument faces' pieces (UI/InstrumentFaceKit.swift): every control is the real
// parameter, the surfaces follow the shell's tone and theme, each keeps its colour. The screens
// are live: TRUEPHASE and MIRROR draw the output's spectrum 60 times a second under their
// curves (UI/FaceSpectrum.swift); FINISHER's meters jump with every peak and hold it.

extension FaceAccent {
    static let finisher = FaceAccent(light: Color(red: 0.76, green: 0.58, blue: 0.12), dark: Color(red: 0.95, green: 0.80, blue: 0.35))
    static let truePhase = FaceAccent(light: Color(red: 0.13, green: 0.52, blue: 0.82), dark: Color(red: 0.45, green: 0.80, blue: 0.95))
    static let mirror = FaceAccent(light: Color(red: 0.55, green: 0.33, blue: 0.85), dark: Color(red: 0.78, green: 0.62, blue: 0.98))
}

extension InstrumentFaces {
    @MainActor static func finisher(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .finisher) { FinisherFace(instance: i) })
    }
    @MainActor static func truePhase(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .truePhase) { TruePhaseFace(instance: i) })
    }
    @MainActor static func mirror(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .mirror, design: CGSize(width: 1020, height: 574)) { MirrorFace(instance: i) })
    }
}

// MARK: Shared: frequency screen

/// Where a frequency screen plots (dB labels on the left, Hz labels under it).
enum EQPlot {
    static let hzMarks: [(Double, String)] = [(20, "20 Hz"), (50, "50 Hz"), (100, "100 Hz"), (200, "200 Hz"), (500, "500 Hz"),
                                              (1000, "1 kHz"), (2000, "2 kHz"), (5000, "5 kHz"), (10000, "10 kHz"), (20000, "20 kHz")]
    static func rect(_ size: CGSize, top: CGFloat) -> CGRect {
        CGRect(x: 54, y: top, width: max(size.width - 70, 1), height: max(size.height - top - 26, 1))
    }
    static func x(_ hz: Double, _ r: CGRect) -> CGFloat { r.minX + CGFloat(log(max(hz, 20) / 20) / log(1000)) * r.width }
    static func hz(_ x: CGFloat, _ r: CGRect) -> Double { 20 * pow(1000, Double(min(max((x - r.minX) / r.width, 0), 1))) }

    /// The grid: dB lines with labels (`marks`, top to bottom = `hi`…`lo`), Hz lines with labels.
    static func grid(_ ctx: GraphicsContext, _ r: CGRect, hi: Double, lo: Double, marks: [Double], unit: String) {
        let ink = FaceGlass.ink
        var lines = Path()
        for db in marks {
            let y = r.minY + CGFloat((hi - db) / (hi - lo)) * r.height
            lines.move(to: CGPoint(x: r.minX, y: y)); lines.addLine(to: CGPoint(x: r.maxX, y: y))
            let text = db > 0 ? "+\(Int(db)) \(unit)" : "\(Int(db)) \(unit)"
            ctx.draw(Text(db == 0 ? "0 \(unit)" : text).font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.85)),
                     at: CGPoint(x: r.minX - 6, y: y), anchor: .trailing)
        }
        for (hz, name) in hzMarks {
            let x = self.x(hz, r)
            lines.move(to: CGPoint(x: x, y: r.minY)); lines.addLine(to: CGPoint(x: x, y: r.maxY))
            let anchor: UnitPoint = hz <= 20 ? .topLeading : (hz >= 20000 ? .topTrailing : .top)
            ctx.draw(Text(name).font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.85)),
                     at: CGPoint(x: x, y: r.maxY + 5), anchor: anchor)
        }
        ctx.stroke(lines, with: .color(ink.opacity(0.1)), lineWidth: 1)
    }

    /// A curve with a glow: `db(hz)` mapped onto `hi`…`lo`.
    static func curve(_ r: CGRect, hi: Double, lo: Double, steps: Int = 220, _ db: (Double) -> Double) -> Path {
        var p = Path()
        for i in 0..<steps {
            let x = r.minX + CGFloat(i) / CGFloat(steps - 1) * r.width
            let v = min(max(db(hz(x, r)), lo - 6), hi + 6)
            let y = r.minY + CGFloat((hi - v) / (hi - lo)) * r.height
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }
}

/// The plot's area inside a screen, as padding (the live spectrum sits exactly in it).
func plotInsets(top: CGFloat) -> EdgeInsets { EdgeInsets(top: top, leading: 54, bottom: 26, trailing: 16) }

// MARK: FINISHER

/// FINISHER's meters with peak hold: loudness, peak, limiting, and how long it has listened.
private final class FinisherMeters: ObservableObject {
    struct Reading: Equatable {
        var lufs: Float = -120, peak: Float = -120, limit: Float = 0
        var lufsHold: Float = -120, peakHold: Float = -120, limitHold: Float = 0
        var heard: Float = 0
        var listening = false
    }

    @Published private(set) var reading = Reading()
    private weak var instance: KitInstance?
    private var timer: Timer?
    private var holds: (Int, Int, Int) = (0, 0, 0)
    private var held = Reading()

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        var r = Reading(lufs: m[0], peak: m[1], limit: m[2], heard: m[3], listening: m[4] > 0.5)
        // Peaks hold for a second, then fall 20 dB a second.
        func hold(_ now: Float, _ was: Float, _ count: inout Int, up: Bool) -> Float {
            let higher = up ? now >= was : now <= was
            if higher { count = 60; return now }
            if count > 0 { count -= 1; return was }
            return up ? max(now, was - 0.33) : min(now, was + 0.33)
        }
        held.lufsHold = hold(r.lufs, held.lufsHold, &holds.0, up: true)
        held.peakHold = hold(r.peak, held.peakHold, &holds.1, up: true)
        held.limitHold = hold(r.limit, held.limitHold, &holds.2, up: false)
        r.lufsHold = held.lufsHold; r.peakHold = held.peakHold; r.limitHold = held.limitHold
        let q = { (v: Float) in (v * 10).rounded() / 10 }
        r.lufs = q(r.lufs); r.peak = q(r.peak); r.limit = q(r.limit)
        r.lufsHold = q(r.lufsHold); r.peakHold = q(r.peakHold); r.limitHold = q(r.limitHold)
        r.heard = r.heard.rounded()
        if r != reading { reading = r }
    }
}

/// A row of lamp segments (LED meter) in a dark well, filled from the left (or, for gain
/// reduction, from the right), with a held peak.
struct FaceSegmentMeter: View {
    @Environment(\.faceAccent) private var accent
    let value: Float
    let hold: Float
    let range: ClosedRange<Float>
    var fromRight = false
    var segments = 44

    var body: some View {
        let color = accent
        let v = value, h = hold, lo = range.lowerBound, hi = range.upperBound, right = fromRight, count = segments
        Canvas { ctx, size in
            let well = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7)
            ctx.fill(well, with: .linearGradient(Gradient(colors: [FaceGlass.top, FaceGlass.bottom]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            let inner = CGRect(x: 6, y: 5, width: size.width - 12, height: size.height - 10)
            let w = inner.width / CGFloat(count)
            func position(_ db: Float) -> CGFloat { CGFloat(min(max((db - lo) / (hi - lo), 0), 1)) * CGFloat(count) }
            let lit = position(v), peak = position(h)
            for i in 0..<count {
                let r = CGRect(x: inner.minX + CGFloat(i) * w + 1, y: inner.minY, width: w - 2, height: inner.height)
                let on = right ? CGFloat(i) >= lit : CGFloat(i) < lit
                let isPeak = right ? (i == Int(peak) && peak < CGFloat(count)) : (i == Int(peak) - 1 && peak > 0)
                let fill: Color = on ? color : (isPeak ? color.opacity(0.85) : Color.white.opacity(0.07))
                ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(fill))
                if on { ctx.fill(Path(roundedRect: r.insetBy(dx: 0, dy: r.height * 0.15), cornerRadius: 1), with: .color(Color.white.opacity(0.18))) }
            }
        }
    }
}

private struct FinisherFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FinisherMeters
    @State private var importing = false

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FinisherMeters(instance))
    }

    var body: some View {
        let m = meters.reading
        VStack(spacing: KitFaceLayout.gap) {
            header(m).frame(height: 70)
            HStack(spacing: KitFaceLayout.gap) {
                meter("LOUDNESS", text: m.lufs > -70 ? String(format: "%.1f LUFS", m.lufs) : "– LUFS", value: m.lufs, hold: m.lufsHold,
                      range: -40...0, marks: [-40, -30, -20, -10, 0], unit: "LUFS")
                meter("PEAK", text: m.peak > -100 ? String(format: "%.1f dB", m.peak) : "– dB", value: m.peak, hold: m.peakHold,
                      range: -40...0, marks: [-40, -30, -20, -10, 0], unit: "dB")
                meter("LIMITING", text: String(format: "%.1f dB", m.limit), value: m.limit, hold: m.limitHold,
                      range: -12...0, marks: [-12, -9, -6, -3, 0], unit: "dB", fromRight: true)
            }
            .frame(height: 128)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(padding: 10) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            FaceTitle("LISTEN", size: 15)
                            FaceOnOff("finisher.analyze", look: .solid, height: 32, lamp: false).frame(width: 156)
                        }
                        FaceDivider()
                        VStack(alignment: .leading, spacing: 8) {
                            FaceTitle("LOUDNESS TARGET", size: 15)
                            FaceKeys("finisher.target", height: 32, fontSize: 12, look: .solid, lamp: false)
                        }
                    }
                }
                .frame(width: 584)
                FacePlate(padding: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        FaceTitle("CHARACTER", size: 15)
                        FaceKeys("finisher.character", height: 32, fontSize: 12, look: .solid, lamp: false)
                    }
                }
            }
            .frame(height: 84)
            FacePlate("TONE", titleSize: 16, padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    KitFaceKnob("finisher.eqamount", size: 100, label: "EQ AMOUNT", top: true, labelSize: 11)
                        .frame(width: 150)
                    FaceDivider()
                    ForEach(1...6, id: \.self) { i in
                        KitFaceKnob("finisher.eq\(i)", size: 76, top: true, labelSize: 11)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 14)
                    }
                }
            }
            .frame(height: 182)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("DYNAMICS  ·  SPACE", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("finisher.glue", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        FaceDivider()
                        KitFaceKnob("finisher.width", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 386)
                FacePlate("OUTPUT", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("finisher.gain", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        FaceDivider()
                        KitFaceKnob("finisher.ceiling", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        FaceDivider()
                        VStack(spacing: 10) {
                            FaceLabel("POWER", size: 11)
                            FaceOnOff("finisher.on", look: .solid, height: 34, lamp: false).frame(width: 160)
                        }
                        .padding(.top, 24)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
        .modifier(SampleDrop(instance: instance))
    }

    /// NAME, then what it is doing and how long it has listened.
    private func header(_ m: FinisherMeters.Reading) -> some View {
        let status: String = {
            if m.listening { return "LISTENING  ·  \(Int(m.heard)) s heard" }
            if let s = face.model.status { return s.uppercased() }
            return "PRESS LISTEN AND PLAY THE SONG'S LOUDEST PART, THEN PRESS IT AGAIN"
        }()
        // A minute of listening fills the bar (it can stop sooner).
        let progress = CGFloat(min(max(m.heard / 60, 0), 1))
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text("FINISHER").font(.system(size: 32, weight: .black)).foregroundStyle(palette.textPrimary)
                Text("Mastering assistant").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary.opacity(0.75))
            }
            .fixedSize()
            Rectangle().fill(palette.textPrimary.opacity(0.18)).frame(width: 1, height: 42)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    KitFaceLamp(on: m.listening, size: 8)
                    Text(status).font(.system(size: 13.5, weight: .bold)).foregroundStyle(palette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                GeometryReader { g in
                    Capsule()
                        .fill(m.heard > 0 ? accent : Color.clear)
                        .frame(width: max(12, g.size.width * progress), height: 12)
                        .frame(width: g.size.width, height: 12, alignment: .leading)
                        .background(NeuCapsule(style: .inset, fill: palette.well, depth: 1.5))
                }
                .frame(height: 12)
                .frame(maxWidth: 520)
            }
            Spacer(minLength: 0)
            // A reference to match (LOUDNESS TARGET › REFERENCE); a sound dropped on the face does the same.
            VStack(alignment: .trailing, spacing: 4) {
                FaceActionKey(title: "IMPORT REFERENCE", symbol: "square.and.arrow.down", width: 210) { importing = true }
                Text(face.model.extras.strings["referenceName"].map { "REF: \($0)" } ?? "NO REFERENCE")
                    .font(.system(size: 10.5, weight: .bold)).kerning(0.6)
                    .foregroundStyle(palette.textPrimary.opacity(0.7))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(width: 210, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .stockHybridPlate(palette.panel, corner: KitFaceLayout.plateCorner)
    }

    private func meter(_ title: String, text: String, value: Float, hold: Float, range: ClosedRange<Float>, marks: [Int], unit: String,
                       fromRight: Bool = false) -> some View {
        FacePlate(padding: 12, fit: false) {
            VStack(spacing: 6) {
                HStack {
                    FaceTitle(title, size: 15)
                    Spacer()
                    Text(text).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
                }
                FaceSegmentMeter(value: value, hold: hold, range: range, fromRight: fromRight)
                    .frame(height: 34)
                HStack(spacing: 0) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { i, mark in
                        Text(mark == 0 ? "0" : "\(mark)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(palette.textPrimary.opacity(0.85))
                        if i < marks.count - 1 { Spacer(minLength: 0) }
                    }
                }
                Text(unit).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(palette.textSecondary)
            }
        }
    }
}

// MARK: TRUEPHASE EQ

private struct TruePhaseFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("TRUEPHASE EQ", "Linear-phase 8-band EQ", status: "ACTIVE  ·  LINEAR-PHASE PROCESSING",
                       lamp: face.on("truephase.on1") || (2...8).contains { face.on("truephase.on\($0)") })
            TruePhaseScreen(instance: instance)
                .frame(height: 196)
            HStack(spacing: 7) {
                ForEach(1...TruePhaseEQ.bandCount, id: \.self) { n in TruePhaseBand(band: n) }
            }
            .frame(height: 305)
            FacePlate(padding: 10) {
                HStack(spacing: 18) {
                    FaceTitle("OUTPUT", size: 22).frame(width: 190, alignment: .leading)
                    FaceDivider()
                    FaceLabel("ANALYZER", size: 12)
                    FaceKeys("truephase.view", height: 34, fontSize: 12.5, look: .solid, lamp: false).frame(width: 180)
                    FaceDivider()
                    FaceLabel("OUTPUT", size: 12)
                    KitFaceKnob("truephase.output", size: 56, label: "")
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// The curve over the live spectrum; drag a band's point to move it.
private struct TruePhaseScreen: View {
    let instance: KitInstance
    @State private var dragging: Int?

    var body: some View {
        TruePhaseCurve(instance: instance, model: instance.model, dragging: $dragging)
    }
}

/// TRUEPHASE's plot: the bands' curve plus the designed FIR's own error, so what is drawn is
/// what the audio gets (a steep low cut is as gentle on screen as 8,191 taps make it).
private struct TruePhaseCurve: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var model: KitModel
    @Binding var dragging: Int?

    var body: some View {
        let values = (0..<face.definition.count).map { face.value(face.definition.params[$0].spec.id.rawValue) }
        let deviation = model.designDeviation
        let rate = instance.sampleRate
        let color = accent
        let analyzer = face.index("truephase.view") == 1
        let picked = dragging
        FaceScreen {
            GeometryReader { g in
            ZStack {
                if analyzer {
                    FaceSpectrumLayer(instance: instance, color: color, top: -6, bottom: -84, strength: 0.7)
                        .padding(plotInsets(top: 12))
                }
                Canvas { ctx, size in
                    let r = EQPlot.rect(size, top: 12)
                    EQPlot.grid(ctx, r, hi: 24, lo: -24, marks: [24, 18, 12, 6, 0, -6, -12, -18, -24], unit: "dB")
                    let path = EQPlot.curve(r, hi: 24, lo: -24) { hz in
                        TruePhaseEQ.db(at: hz, values, sampleRate: rate) + (deviation.count > 1 ? KitEQGrid.lookup(deviation, hz: hz) : 0)
                    }
                    ctx.stroke(path, with: .color(color.opacity(0.25)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    for b in 0..<TruePhaseEQ.bandCount {
                        let p = TruePhaseCurve.point(b, values, r)
                        let on = values[TruePhaseEQ.ix["truephase.on\(b + 1)"]] >= 0.5
                        let rad: CGFloat = picked == b ? 12 : 10
                        let dot = CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)
                        if picked == b { ctx.fill(Path(ellipseIn: dot.insetBy(dx: -6, dy: -6)), with: .color(color.opacity(0.3))) }
                        ctx.fill(Path(ellipseIn: dot), with: .color(on ? Color(white: 0.93) : Color(white: 0.45)))
                        ctx.stroke(Path(ellipseIn: dot), with: .color(on ? color : Color(white: 0.6)), lineWidth: 2)
                        ctx.draw(Text("\(b + 1)").font(.system(size: 11, weight: .heavy)).foregroundColor(Color(white: 0.15)), at: p)
                    }
                }
                .contentShape(Rectangle())
                .gesture(drag(g.size))
            }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("EQ curve")
    }

    /// Band `b`'s point: its frequency and gain (the cut bands sit on 0 dB).
    static func point(_ b: Int, _ v: [Double], _ r: CGRect) -> CGPoint {
        let n = b + 1
        let f = v[TruePhaseEQ.ix["truephase.freq\(n)"]]
        let g = (b == 0 || b == 7) ? 0 : v[TruePhaseEQ.ix["truephase.gain\(n)"]]
        return CGPoint(x: EQPlot.x(f, r), y: r.minY + CGFloat((24 - g) / 48) * r.height)
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let r = EQPlot.rect(size, top: 12)
                let values = (0..<face.definition.count).map { face.model.values[$0] }
                if dragging == nil {
                    var best = -1, bestD = CGFloat.greatestFiniteMagnitude
                    for b in 0..<TruePhaseEQ.bandCount {
                        let p = TruePhaseCurve.point(b, values, r)
                        let d = hypot(p.x - g.startLocation.x, p.y - g.startLocation.y)
                        if d < bestD { bestD = d; best = b }
                    }
                    guard best >= 0, bestD < 40 else { return }
                    dragging = best
                    face.begin()
                    if !face.on("truephase.on\(best + 1)") { face.set("truephase.on\(best + 1)", 1) }
                }
                guard let b = dragging else { return }
                face.set("truephase.freq\(b + 1)", EQPlot.hz(g.location.x, r))
                if b != 0 && b != 7 {
                    let db = 24 - Double((g.location.y - r.minY) / r.height) * 48
                    face.set("truephase.gain\(b + 1)", min(max(db, -24), 24))
                }
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                if dragging != nil { face.end() }
                dragging = nil
            }
    }
}

/// One band's column: number and kind, ON, FREQ, GAIN, Q (and SLOPE on the cut bands).
private struct TruePhaseBand: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let band: Int

    private var cut: Bool { band == 1 || band == 8 }

    var body: some View {
        let kind = TruePhaseEQ.kinds[band - 1]
        let on = face.on("truephase.on\(band)")
        FacePlate(padding: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("\(band)").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.white)
                        .frame(width: 20, height: 20).background(Circle().fill(on ? accent : palette.textDisabled))
                    Text("BAND \(band) · \(kind)").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(palette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                HStack(spacing: 6) {
                    FaceLabel("ON", size: 10)
                    FaceOnOff("truephase.on\(band)", height: 24, lamp: false)
                }
                row("FREQ") { KitFaceKnob("truephase.freq\(band)", size: 46, label: "") }
                row("GAIN") {
                    if cut {
                        // A cut filter has no gain: the dial shows that, it does not turn.
                        FaceDial(normalized: 0.5, origin: 0.5, size: 46, value: "–", unit: "dB", accent: palette.textDisabled, turning: false)
                            .opacity(0.5)
                    } else {
                        KitFaceKnob("truephase.gain\(band)", size: 46, label: "")
                    }
                }
                row("Q") { KitFaceKnob("truephase.q\(band)", size: 46, label: "", format: .plain(2)) }
                if cut {
                    row("SLOPE") { KitFaceKnob("truephase.gain\(band)", size: 46, label: "", format: .stepUnit("dB/oct")) }
                } else {
                    Color.clear.frame(height: 50)
                }
            }
            .opacity(on ? 1 : 0.6)
        }
    }

    private func row<V: View>(_ name: String, @ViewBuilder _ knob: () -> V) -> some View {
        HStack(spacing: 2) {
            FaceLabel(name, size: 9.5).frame(width: 36, alignment: .leading)
            knob().frame(maxWidth: .infinity)
        }
        .frame(height: 50)
    }
}

// MARK: MIRROR EQ

private struct MirrorFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @State private var importing = false

    private var status: String {
        let learn = face.index("mirror.learn")
        if learn == 1 { return "LEARNING REFERENCE…  PLAY IT" }
        if learn == 2 { return "LEARNING CURRENT SOUND…  PLAY IT" }
        if let s = face.model.status { return s.uppercased() }
        return face.model.extras.numbers["reference"] == nil ? "NO REFERENCE YET" : "REFERENCE LEARNED"
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("MIRROR EQ", "Match EQ", status: status, lamp: face.index("mirror.learn") != 0) {
                FaceActionKey(title: "IMPORT AUDIO", symbol: "square.and.arrow.up", width: 178) { importing = true }
            }
            MirrorScreen(instance: instance)
                .frame(height: 214)
                .modifier(SampleDrop(instance: instance))
            FacePlate(padding: 10) {
                HStack(spacing: 16) {
                    FaceTitle("LEARN", size: 22).frame(width: 110, alignment: .leading)
                    FaceDivider()
                    FaceLabel("LEARN", size: 12)
                    FaceKeys("mirror.learn", height: 34, fontSize: 12.5, look: .solid, lamp: false).frame(width: 420)
                    FaceDivider()
                    FaceLabel("MATCH", size: 12)
                    FaceOnOff("mirror.on", look: .solid, height: 34, lamp: false).frame(width: 200)
                }
            }
            .frame(height: 62)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("CURVE", titleSize: 19, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("mirror.amount", size: 96, top: true, labelSize: 11.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mirror.smooth", size: 96, top: true, labelSize: 11.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mirror.range", size: 96, top: true, labelSize: 11.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 446)
                FacePlate("LIMITS", titleSize: 19, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("mirror.lowcut", size: 96, top: true, labelSize: 11.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mirror.highcut", size: 96, top: true, labelSize: 11.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 320)
                FacePlate("OUTPUT", titleSize: 19, padding: 10) {
                    KitFaceKnob("mirror.output", size: 96, top: true, labelSize: 11.5).frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }
}

/// Reference, current and the matched sound (current through the match curve) over the live
/// output spectrum.
private struct MirrorScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance

    var body: some View {
        let x = face.model.extras.numbers
        let ref = MirrorScreen.db(x["reference"]), cur = MirrorScreen.db(x["current"])
        let curve: [Double]? = {
            guard let r = x["reference"], let c = x["current"], face.on("mirror.on") else { return nil }
            return MirrorEQ.curve(reference: r, current: c, amount: face.value("mirror.amount"), smoothing: face.value("mirror.smooth"),
                                  range: face.value("mirror.range"), low: face.value("mirror.lowcut"), high: face.value("mirror.highcut"))
        }()
        let match: [Double]? = cur.flatMap { c in curve.map { k in zip(c, k).map { $0 + $1 } } }
        // Both learned spectra on one scale: the loudest band near −10 dB.
        let loudest = max(ref?.max() ?? -200, cur?.max() ?? -200)
        let shift = loudest > -199 ? -10 - loudest : 0
        let name = face.model.extras.strings["referenceName"]
        let color = accent
        FaceScreen {
            ZStack {
                FaceSpectrumLayer(instance: instance, color: color, top: 0, bottom: -66, strength: 0.45)
                    .padding(plotInsets(top: 40))
                Canvas { ctx, size in
                    let r = EQPlot.rect(size, top: 40)
                    EQPlot.grid(ctx, r, hi: 0, lo: -60, marks: [0, -12, -24, -36, -48, -60], unit: "dB")
                    func draw(_ s: [Double]?, _ c: Color, width: CGFloat, fill: Double) {
                        guard let s, s.count == MirrorEQ.bands else { return }
                        let path = EQPlot.curve(r, hi: 0, lo: -60) { KitEQGrid.lookup(s, hz: $0) + shift }
                        if fill > 0 {
                            var area = path
                            area.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); area.addLine(to: CGPoint(x: r.minX, y: r.maxY)); area.closeSubpath()
                            ctx.fill(area, with: .linearGradient(Gradient(colors: [c.opacity(fill), c.opacity(0.02)]),
                                                                 startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
                        }
                        ctx.stroke(path, with: .color(c.opacity(0.25)), style: StrokeStyle(lineWidth: width * 3, lineJoin: .round))
                        ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: width, lineJoin: .round))
                    }
                    draw(cur, Color(white: 0.72), width: 1.4, fill: 0.12)
                    draw(ref, color, width: 2.2, fill: 0.22)
                    draw(match, MirrorScreen.matchInk, width: 1.8, fill: 0)
                    // Caption and legend, written on the glass.
                    let caption = name.map { "REFERENCE:  \($0)" } ?? "NO REFERENCE  ·  LEARN REFERENCE, IMPORT AUDIO OR DROP A SOUND HERE"
                    ctx.draw(Text(caption).font(.system(size: 12, weight: .bold)).foregroundColor(FaceGlass.ink), at: CGPoint(x: r.minX + 4, y: 18), anchor: .leading)
                    let legend: [(String, Color, Bool)] = [("Reference", color, ref != nil), ("Current", Color(white: 0.72), cur != nil),
                                                           ("Match", MirrorScreen.matchInk, match != nil)]
                    for (i, item) in legend.enumerated() {
                        let y = 12 + CGFloat(i) * 15
                        let x0 = size.width - 120
                        var swatch = Path()
                        swatch.move(to: CGPoint(x: x0, y: y)); swatch.addLine(to: CGPoint(x: x0 + 22, y: y))
                        ctx.stroke(swatch, with: .color(item.1.opacity(item.2 ? 1 : 0.3)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        ctx.draw(Text(item.0).font(.system(size: 11, weight: .semibold)).foregroundColor(FaceGlass.ink.opacity(item.2 ? 1 : 0.45)),
                                 at: CGPoint(x: x0 + 30, y: y), anchor: .leading)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reference, current and match spectra")
    }

    /// The matched sound's line: a pale lavender that reads next to the reference on the glass.
    static let matchInk = Color(red: 0.90, green: 0.82, blue: 1.0)

    /// Power per band as dB (nil when not learned).
    static func db(_ s: [Double]?) -> [Double]? {
        guard let s, s.count == MirrorEQ.bands else { return nil }
        return s.map { 10 * log10(max($0, 1e-20)) }
    }
}
