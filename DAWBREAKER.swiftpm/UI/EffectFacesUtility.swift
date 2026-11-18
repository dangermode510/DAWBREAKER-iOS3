// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Faces: LUFS METER (mint), SCANNER (tonewheel amber), BUNKER (violet)
//
// LUFS METER: header (PAUSE, AUTO RESET, RESET) · the screen: INTEGRATED large, coloured by how
// far it sits from TARGET (within 1 LU: the accent; louder: attention; quieter: the ink), then
// MOMENTARY, SHORT-TERM, RANGE and TRUE PEAK L / R (red over PEAK LIMIT), the highest momentary and
// short-term, the time measured; under them the last 60 s of momentary (thin) and short-term
// (thick) drawn against the TARGET line · TARGET and PEAK LIMIT keys.
// SCANNER: header (MODE keys V1 … C3) · the screen: the nine taps of the delay line on an arc,
// the left and right scanners' places lit as they sweep · RATE, STEREO PHASE, CHORUS MIX (dim on
// V settings), TONE, OUTPUT.
// BUNKER: header (OCTAVE keys) · the screen: 20–500 Hz, the FOCUS band shaded, the bass note
// heard and the sub it plays marked with their names and Hz, the sub's level as a bar · FOCUS,
// SENSITIVITY, GLIDE, SHAPE, SUB, DRY.
// Each follows the shell's palette and theme like every stock face; screens stay dark glass.

extension FaceAccent {
    static let lufs = FaceAccent(light: Color(red: 0.10, green: 0.55, blue: 0.32), dark: Color(red: 0.40, green: 1.0, blue: 0.62))
    static let scanner = FaceAccent(light: Color(red: 0.70, green: 0.38, blue: 0.04), dark: Color(red: 1.0, green: 0.64, blue: 0.22))
    static let bunker = FaceAccent(light: Color(red: 0.40, green: 0.25, blue: 0.78), dark: Color(red: 0.66, green: 0.50, blue: 1.0))
}

extension InstrumentFaces {
    @MainActor static func lufsMeter(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .lufs) { LufsFace(instance: i) })
    }
    @MainActor static func scanner(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .scanner) { ScannerFace(instance: i) })
    }
    @MainActor static func bunker(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .bunker) { BunkerFace(instance: i) })
    }
}

/// LUFS: "−14.2" (one decimal), "–" with no reading.
func lufsText(_ v: Float) -> String { v > -119 ? String(format: "%.1f", v).replacingOccurrences(of: "-", with: "−") : "–" }

// MARK: LUFS METER

/// The meter's readings ten times a second, with the last 60 s of momentary and short-term.
final class LufsFeed: ObservableObject {
    static let historyCount = 600
    @Published private(set) var readings = [Float](repeating: LufsMeter.silent, count: 10)
    private(set) var momentaryHistory = [Float](repeating: LufsMeter.silent, count: LufsFeed.historyCount)
    private(set) var shortHistory = [Float](repeating: LufsMeter.silent, count: LufsFeed.historyCount)
    private weak var instance: KitInstance?
    private var timer: Timer?

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        let r = (0..<10).map { m[$0] }
        // The graph scrolls only while measuring (time moved on).
        if r[LufsMeter.Meter.seconds] != readings[LufsMeter.Meter.seconds] || r[LufsMeter.Meter.seconds] == 0 {
            momentaryHistory.removeFirst(); momentaryHistory.append(r[LufsMeter.Meter.momentary])
            shortHistory.removeFirst(); shortHistory.append(r[LufsMeter.Meter.shortTerm])
        }
        if r[LufsMeter.Meter.seconds] == 0 && readings[LufsMeter.Meter.seconds] > 0 {
            momentaryHistory = [Float](repeating: LufsMeter.silent, count: LufsFeed.historyCount)
            shortHistory = momentaryHistory
        }
        if r != readings { readings = r }
    }
}

private struct LufsFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var feed: LufsFeed

    init(instance: KitInstance) {
        self.instance = instance
        _feed = StateObject(wrappedValue: LufsFeed(instance))
    }

    var body: some View {
        let r = feed.readings
        let measuring = r[LufsMeter.Meter.momentary] > -119
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("LUFS METER", "Loudness meter", status: status(r), lamp: measuring && !face.on("lufs.pause")) {
                HStack(spacing: 10) {
                    FaceLatch("lufs.pause", title: "PAUSE", width: 92)
                    FaceLatch("lufs.autoreset", title: "AUTO RESET", width: 132)
                    FaceActionKey(title: "RESET", symbol: "arrow.counterclockwise", width: 116) { instance.hand(LufsMeter.Reset()) }
                }
            }
            LufsScreen(feed: feed, target: LufsMeter.targetLUFS(face.index("lufs.target")), limit: LufsMeter.peakLimit(face.index("lufs.peak")))
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("TARGET", titleSize: 17, padding: 10) {
                    FaceKeys("lufs.target", height: 34, fontSize: 11, look: .solid)
                }
                FacePlate("PEAK LIMIT", titleSize: 17, padding: 10) {
                    FaceKeys("lufs.peak", height: 34, fontSize: 11, look: .solid)
                }
                .frame(width: 250)
            }
            .frame(height: 98)
        }
    }

    private func status(_ r: [Float]) -> String {
        let s = Int(r[LufsMeter.Meter.seconds])
        let time = String(format: "%d:%02d MEASURED", s / 60, s % 60)
        if face.on("lufs.pause") { return "PAUSED  ·  \(time)" }
        return r[LufsMeter.Meter.momentary] > -119 ? "MEASURING  ·  \(time)" : "WAITING FOR SOUND"
    }
}

private struct LufsScreen: View {
    @Environment(\.faceAccent) private var accent
    @ObservedObject var feed: LufsFeed
    let target: Double
    let limit: Double

    var body: some View {
        let r = feed.readings
        let integrated = r[LufsMeter.Meter.integrated]
        let off = Double(integrated) - target
        let tone: Color = integrated < -119 ? FaceGlass.ink : (abs(off) <= 1 ? accent : (off > 1 ? Hardware.ledRed : FaceGlass.ink))
        let peak = max(r[LufsMeter.Meter.truePeakL], r[LufsMeter.Meter.truePeakR])
        FaceScreen(glow: integrated > -119 ? 0.5 : 0) {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 28) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("INTEGRATED").font(.system(size: 12, weight: .heavy)).foregroundStyle(accent)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(lufsText(integrated)).font(.system(size: 64, weight: .bold)).monospacedDigit().foregroundStyle(tone)
                                .contentTransition(.numericText())
                            Text("LUFS").font(.system(size: 15, weight: .bold)).foregroundStyle(FaceGlass.ink.opacity(0.8))
                        }
                        Text(integrated > -119 ? String(format: "%@%.1f LU FROM TARGET", off >= 0 ? "+" : "−", abs(off)) : "TARGET \(lufsText(Float(target))) LUFS")
                            .font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(FaceGlass.ink.opacity(0.75))
                    }
                    .frame(width: 290, alignment: .leading)
                    Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 6) {
                        GridRow {
                            reading("MOMENTARY", lufsText(r[LufsMeter.Meter.momentary]), "LUFS")
                            reading("SHORT-TERM", lufsText(r[LufsMeter.Meter.shortTerm]), "LUFS")
                            reading("RANGE", r[LufsMeter.Meter.shortTerm] > -119 ? String(format: "%.1f", r[LufsMeter.Meter.range]) : "–", "LU")
                        }
                        GridRow {
                            reading("MAX MOMENTARY", lufsText(r[LufsMeter.Meter.maxMomentary]), "LUFS")
                            reading("MAX SHORT-TERM", lufsText(r[LufsMeter.Meter.maxShortTerm]), "LUFS")
                            reading("TRUE PEAK", "\(lufsText(r[LufsMeter.Meter.truePeakL])) / \(lufsText(r[LufsMeter.Meter.truePeakR]))", "dBTP",
                                    warn: Double(peak) > limit)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18).padding(.top, 14)
                LufsHistory(momentary: feed.momentaryHistory, short: feed.shortHistory, target: target, color: accent)
                    .padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Integrated \(lufsText(integrated)) LUFS, momentary \(lufsText(r[LufsMeter.Meter.momentary])), true peak \(lufsText(peak)) dBTP")
    }

    private func reading(_ title: String, _ value: String, _ unit: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10, weight: .heavy)).foregroundStyle(FaceGlass.ink.opacity(0.7))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(warn ? Hardware.ledRed : FaceGlass.ink)
                Text(unit).font(.system(size: 10, weight: .bold)).foregroundStyle(FaceGlass.ink.opacity(0.6))
            }
        }
        .frame(minWidth: 132, alignment: .leading)
    }
}

/// The last 60 s: short-term thick, momentary thin, −6 … −48 LUFS, TARGET dashed.
private struct LufsHistory: View {
    let momentary: [Float]
    let short: [Float]
    let target: Double
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(x: 46, y: 6, width: max(size.width - 52, 1), height: max(size.height - 24, 1))
            let hi = -6.0, lo = -48.0
            func y(_ v: Double) -> CGFloat { r.minY + CGFloat((hi - min(max(v, lo), hi)) / (hi - lo)) * r.height }
            var grid = Path()
            for db in stride(from: -12.0, through: -48, by: -12) {
                grid.move(to: CGPoint(x: r.minX, y: y(db))); grid.addLine(to: CGPoint(x: r.maxX, y: y(db)))
                ctx.draw(Text("\(Int(db))".replacingOccurrences(of: "-", with: "−")).font(.system(size: 10, weight: .semibold)).foregroundColor(FaceGlass.ink.opacity(0.7)),
                         at: CGPoint(x: r.minX - 6, y: y(db)), anchor: .trailing)
            }
            ctx.stroke(grid, with: .color(FaceGlass.ink.opacity(0.1)), lineWidth: 1)
            var t = Path(); t.move(to: CGPoint(x: r.minX, y: y(target))); t.addLine(to: CGPoint(x: r.maxX, y: y(target)))
            ctx.stroke(t, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
            func line(_ values: [Float]) -> Path {
                var p = Path()
                var drawing = false
                for (i, v) in values.enumerated() {
                    let x = r.minX + CGFloat(i) / CGFloat(max(values.count - 1, 1)) * r.width
                    if v < -119 { drawing = false; continue }
                    let pt = CGPoint(x: x, y: y(Double(v)))
                    if drawing { p.addLine(to: pt) } else { p.move(to: pt); drawing = true }
                }
                return p
            }
            ctx.stroke(line(momentary), with: .color(FaceGlass.ink.opacity(0.45)), lineWidth: 1)
            let s = line(short)
            ctx.stroke(s, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
            ctx.stroke(s, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
            ctx.draw(Text("60 s").font(.system(size: 10, weight: .semibold)).foregroundColor(FaceGlass.ink.opacity(0.7)),
                     at: CGPoint(x: r.minX, y: r.maxY + 4), anchor: .topLeading)
            ctx.draw(Text("NOW").font(.system(size: 10, weight: .semibold)).foregroundColor(FaceGlass.ink.opacity(0.7)),
                     at: CGPoint(x: r.maxX, y: r.maxY + 4), anchor: .topTrailing)
        }
    }
}

// MARK: SCANNER

private struct ScannerFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<2, step: 0.05))
    }

    var body: some View {
        let mode = face.index("scanner.mode")
        let chorus = mode >= 3
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SCANNER", "Organ scanner vibrato", status: chorus ? "CHORUS: SWEPT LINE WITH THE DRY" : "VIBRATO: THE SWEPT LINE ALONE") {
                FaceKeys("scanner.mode", height: 32, fontSize: 12, look: .solid).frame(width: 430)
            }
            ScannerScreen(places: meters.values, depth: mode % 3, stereo: face.value("scanner.phase") > 1)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SWEEP", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("scanner.rate", size: 88, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("scanner.phase", size: 70, top: true, format: .units(0, "°"), labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("CHORUS", titleSize: 17, padding: 10) {
                    KitFaceKnob("scanner.chorus", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        .opacity(chorus ? 1 : 0.4)
                }
                .frame(width: 170)
                FacePlate("LINE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("scanner.tone", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("scanner.output", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 300)
            }
            .frame(height: 190)
        }
    }
}

/// The nine taps on an arc; each scanner (L, R) lights the tap it reads.
private struct ScannerScreen: View {
    @Environment(\.faceAccent) private var accent
    let places: [Float]
    let depth: Int
    let stereo: Bool

    var body: some View {
        let l = places.first ?? 0, r = places.count > 1 ? places[1] : l
        FaceScreen(glow: 0.35) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let centre = CGPoint(x: size.width / 2, y: size.height * 0.92)
                let radius = min(size.width * 0.42, size.height * 0.78)
                func point(_ place: Double, _ rr: CGFloat) -> CGPoint {
                    let a = Double.pi * (1 - place / 8)
                    return CGPoint(x: centre.x + CGFloat(cos(a)) * rr, y: centre.y - CGFloat(sin(a)) * rr)
                }
                var arc = Path()
                arc.addArc(center: centre, radius: radius, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                ctx.stroke(arc, with: .color(ink.opacity(0.18)), lineWidth: 2)
                // How far the sweep reaches with this depth (V1 / C1 a third of the line, and so on).
                let reach = Scanner.sweepMs[min(max(depth, 0), 2)] / Scanner.sweepMs[2]
                for t in 0..<Scanner.taps {
                    let p = point(Double(t), radius)
                    let inReach = Double(t) / 8 <= reach + 1e-9
                    let nearL = max(0, 1 - abs(Double(l) - Double(t)))
                    let nearR = stereo ? max(0, 1 - abs(Double(r) - Double(t))) : 0
                    let lit = max(nearL, nearR)
                    let d: CGFloat = 16 + CGFloat(lit) * 10
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)),
                             with: .color(lit > 0.05 ? accent.opacity(0.35 + 0.65 * lit) : ink.opacity(inReach ? 0.32 : 0.12)))
                    ctx.draw(Text("\(t + 1)").font(.system(size: 11, weight: .bold)).foregroundColor(ink.opacity(0.75)),
                             at: point(Double(t), radius + 26))
                }
                // The scanner arms: from the centre to each place it reads.
                func arm(_ place: Float, _ label: String) {
                    var p = Path(); p.move(to: centre); p.addLine(to: point(Double(place), radius - 18))
                    ctx.stroke(p, with: .color(accent.opacity(0.85)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    ctx.draw(Text(label).font(.system(size: 12, weight: .heavy)).foregroundColor(accent), at: point(Double(place), radius * 0.55))
                }
                arm(l, stereo ? "L" : "")
                if stereo { arm(r, "R") }
                ctx.fill(Path(ellipseIn: CGRect(x: centre.x - 9, y: centre.y - 9, width: 18, height: 18)), with: .color(ink.opacity(0.5)))
                ctx.draw(Text("DELAY LINE  ·  9 TAPS").font(.system(size: 11, weight: .heavy)).foregroundColor(accent),
                         at: CGPoint(x: 14, y: 16), anchor: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scanner reading tap \(Int(l.rounded()) + 1)")
    }
}

// MARK: BUNKER

private struct BunkerFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 0.01))
    }

    var body: some View {
        let hz = meters.values.first ?? 0
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("BUNKER", "Sub-octave generator", status: hz > 0 ? String(format: "PLAYING %.1f Hz", hz) : "LISTENING", lamp: hz > 0) {
                FaceKeys("bunker.octave", height: 32, fontSize: 12, look: .solid).frame(width: 240)
            }
            BunkerScreen(meters: meters.values, focus: face.value("bunker.focus"), octaves: face.index("bunker.octave") == 1 ? 2 : 1)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("DETECT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("bunker.focus", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("bunker.sense", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("bunker.glide", size: 66, top: true, format: .time, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("TONE", titleSize: 17, padding: 10) {
                    KitFaceKnob("bunker.shape", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                }
                .frame(width: 150)
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("bunker.sub", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("bunker.dry", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 290)
            }
            .frame(height: 190)
        }
    }
}

/// 20–500 Hz: the FOCUS band, the bass heard and the sub played, the sub's level.
private struct BunkerScreen: View {
    @Environment(\.faceAccent) private var accent
    let meters: [Float]
    let focus: Double
    let octaves: Int

    static func note(_ hz: Double) -> String {
        guard hz > 0 else { return "–" }
        return NoteName.of(Int((69 + 12 * log2(hz / 440)).rounded()))
    }

    var body: some View {
        let sub = Double(meters.first ?? 0), level = Double(meters.count > 1 ? meters[1] : 0)
        let bass = sub * pow(2, Double(octaves))
        FaceScreen(glow: Float(level)) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let r = CGRect(x: 30, y: 40, width: max(size.width - 60, 1), height: max(size.height - 76, 1))
                let lo = 15.0, hi = 500.0
                func x(_ hz: Double) -> CGFloat { r.minX + CGFloat(log(min(max(hz, lo), hi) / lo) / log(hi / lo)) * r.width }
                // FOCUS: the band the bass is listened for in.
                let band = CGRect(x: x(focus * 0.4), y: r.minY, width: x(focus * 1.4) - x(focus * 0.4), height: r.height)
                ctx.fill(Path(roundedRect: band, cornerRadius: 6), with: .color(accent.opacity(0.12)))
                var grid = Path()
                for (hz, name) in [(20.0, "20"), (30, "30"), (50, "50"), (100, "100"), (200, "200"), (500, "500 Hz")] {
                    grid.move(to: CGPoint(x: x(hz), y: r.minY)); grid.addLine(to: CGPoint(x: x(hz), y: r.maxY))
                    ctx.draw(Text(name).font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.75)),
                             at: CGPoint(x: x(hz), y: r.maxY + 6), anchor: .top)
                }
                ctx.stroke(grid, with: .color(ink.opacity(0.1)), lineWidth: 1)
                if sub > 0 {
                    // The sub: a bar as tall as its level, with its note.
                    let h = CGFloat(min(max(level, 0), 1)) * r.height
                    let bar = CGRect(x: x(sub) - 9, y: r.maxY - h, width: 18, height: h)
                    ctx.fill(Path(roundedRect: bar, cornerRadius: 4), with: .linearGradient(Gradient(colors: [accent, accent.opacity(0.35)]),
                                                                                         startPoint: CGPoint(x: 0, y: bar.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
                    ctx.draw(Text("SUB  \(Self.note(sub))  \(String(format: "%.1f Hz", sub))").font(.system(size: 13, weight: .heavy)).foregroundColor(accent),
                             at: CGPoint(x: x(sub), y: max(r.minY, bar.minY - 8)), anchor: .bottom)
                    var heard = Path(); heard.move(to: CGPoint(x: x(bass), y: r.minY)); heard.addLine(to: CGPoint(x: x(bass), y: r.maxY))
                    ctx.stroke(heard, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    ctx.draw(Text("BASS  \(Self.note(bass))").font(.system(size: 11, weight: .bold)).foregroundColor(ink),
                             at: CGPoint(x: x(bass) + 6, y: r.minY + 4), anchor: .topLeading)
                }
                ctx.draw(Text("FOCUS \(faceHzText(focus))").font(.system(size: 11, weight: .heavy)).foregroundColor(accent),
                         at: CGPoint(x: 14, y: 16), anchor: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sub > 0 ? String(format: "Sub at %.1f hertz", sub) : "Listening")
    }
}
