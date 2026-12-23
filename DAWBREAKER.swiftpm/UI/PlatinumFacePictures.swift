// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PLATINUM SYNTH: the face's pictures
//
// Each is drawn from the values and analysed data it is given (no timers): the source's
// partials, spectrogram, pitch line and waveform from its analysis (PlatinumSourceData); the
// filter, formant, oscillator, envelope and LFO shapes from the knobs. They sit on the dark glass
// screens, which stay dark in every theme, so their faint ink is white. The MSEG and the step
// bars are edited by dragging on them (one undo step per drag).

private enum PictureInk {
    static let grid = Color.white.opacity(0.07)
    static let faint = Color.white.opacity(0.22)
}

private func gridLines(_ ctx: GraphicsContext, _ size: CGSize, columns: Int = 8, rows: Int = 4) {
    var p = Path()
    for i in 1..<columns { let x = size.width * CGFloat(i) / CGFloat(columns); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
    for i in 1..<rows { let y = size.height * CGFloat(i) / CGFloat(rows); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
    ctx.stroke(p, with: .color(PictureInk.grid), lineWidth: 1)
}

/// A filter's response sketch (shape from its type, peak from its resonance).
struct PlatinumFilterCurve: View {
    let type: Int
    let cutoff: Double
    let res: Double
    let on: Bool
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size, columns: 4, rows: 3)
            let fc = log10(max(cutoff, 20) / 20) / 3          // 20 Hz … 20 kHz → 0…1
            let q = 1 + res / 100 * 6
            var path = Path()
            let n = 60
            for i in 0...n {
                let x = Double(i) / Double(n)
                let r = pow(10, (x - fc) * 3)                   // f / fc
                let g = PlatinumFilterCurve.gain(type: type, r: r, q: q)
                let db = 20 * log10(max(g, 1e-4))
                let y = 0.35 - db / 48
                let pt = CGPoint(x: size.width * CGFloat(x), y: size.height * CGFloat(min(max(y, 0), 1)))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .color(on ? accent : PictureInk.faint), lineWidth: 1.6)
        }
        .accessibilityHidden(true)
    }

    /// Magnitude of an analog prototype at r = f / fc.
    static func gain(type: Int, r: Double, q: Double) -> Double {
        let r2 = r * r
        let d = ((1 - r2) * (1 - r2) + r2 / (q * q)).squareRoot()
        switch type {
        case 0: return 1 / (d * d)                       // LP24
        case 1: return 1 / d                             // LP12
        case 2: return (r / q) / d                       // BP12
        case 3: return r2 / d                            // HP12
        case 4: return (r2 / d) * (r2 / d)               // HP24
        case 5: return 1 + 1.5 * (r / q) / d             // Peak
        default: return abs(1 - r2) / d                  // Notch
        }
    }
}

/// The partials the additive element draws (bars, the first 64).
struct PlatinumPartials: View {
    let amps: [Float]
    let count: Int
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            guard !amps.isEmpty else { return }
            let shown = min(64, amps.count)
            let peak = max(amps.prefix(shown).max() ?? 0, 1e-6)
            let w = size.width / CGFloat(shown)
            for k in 0..<shown {
                let a = CGFloat(min(1, (amps[k] / peak).squareRoot()))
                let h = a * size.height * 0.92
                let r = CGRect(x: CGFloat(k) * w + 0.5, y: size.height - h, width: max(1, w - 1.5), height: h)
                ctx.fill(Path(r), with: .color(k < count ? accent.opacity(k % 7 == 0 ? 1 : 0.8) : PictureInk.faint))
            }
        }
        .overlay { if amps.isEmpty { PlatinumNoData(text: "Analyse a sound, or pick a drawn shape") } }
        .accessibilityHidden(true)
    }
}

/// The analysed spectrogram (64 columns × 24 bands).
struct PlatinumSpectrogram: View {
    let cells: [Float]
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            guard cells.count == 64 * 24 else { return }
            let w = size.width / 64, h = size.height / 24
            for c in 0..<64 {
                for r in 0..<24 {
                    let v = cells[c * 24 + r]
                    guard v > 0.25 else { continue }
                    let colour = v > 0.8 ? PlatinumStyle.amber.dark : accent
                    ctx.fill(Path(CGRect(x: CGFloat(c) * w, y: size.height - CGFloat(r + 1) * h, width: w + 0.5, height: h - 0.5)),
                             with: .color(colour.opacity(Double(v))))
                }
            }
        }
        .overlay { if cells.isEmpty { PlatinumNoData(text: "Needs a sound with Full analysis") } }
        .accessibilityHidden(true)
    }
}

/// The analysed pitch line (semitones from the detected pitch; gaps where unvoiced).
struct PlatinumPitchTrack: View {
    let points: [Float]
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            guard points.count > 1 else { return }
            var path = Path()
            var drawing = false
            for (i, p) in points.enumerated() {
                guard p.isFinite else { drawing = false; continue }
                let x = size.width * CGFloat(i) / CGFloat(points.count - 1)
                let y = size.height * (0.5 - CGFloat(max(-2, min(2, p))) / 4)
                if drawing { path.addLine(to: CGPoint(x: x, y: y)) } else { path.move(to: CGPoint(x: x, y: y)); drawing = true }
            }
            ctx.stroke(path, with: .color(accent), lineWidth: 1.6)
        }
        .overlay { if points.isEmpty { PlatinumNoData(text: "Needs a sound with Full analysis") } }
        .accessibilityHidden(true)
    }
}

/// The synthesized vowel's formant peaks (Vowel 1…4 blended), shifted and sized.
struct PlatinumFormantCurve: View {
    let vowel: Double
    let shift: Double
    let size: Double
    @Environment(\.faceAccent) private var accent

    /// First two formants of A, E, I, O (Hz).
    private static let formants: [(Double, Double)] = [(800, 1200), (500, 1900), (300, 2300), (500, 900)]

    var body: some View {
        Canvas { ctx, canvasSize in
            gridLines(ctx, canvasSize)
            let v = min(max(vowel, 1), 4) - 1
            let i = min(Int(v), 2), t = v - Double(i)
            let a = Self.formants[i], b = Self.formants[min(i + 1, 3)]
            let ratio = pow(2, shift / 12)
            let f1 = (a.0 + (b.0 - a.0) * t) * ratio, f2 = (a.1 + (b.1 - a.1) * t) * ratio
            let depth = size / 100
            var path = Path()
            for k in 0...80 {
                let x = Double(k) / 80
                let hz = 100 * pow(50, x)
                let p1 = exp(-pow(log(hz / f1) * 4, 2)), p2 = exp(-pow(log(hz / f2) * 4, 2)) * 0.7
                let y = 1 - (0.15 + depth * 0.75 * max(p1, p2))
                let pt = CGPoint(x: canvasSize.width * CGFloat(x), y: canvasSize.height * CGFloat(y))
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .color(accent), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

/// A sound's waveform overview with an optional region (start / end) and marks (loop, position).
struct PlatinumWave: View {
    let overview: [Float]
    let marks: [Double]
    let region: (Double, Double)?
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            guard !overview.isEmpty else { return }
            let peak = max(overview.max() ?? 0, 1e-6)
            let mid = size.height / 2
            var path = Path()
            for (i, v) in overview.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(max(overview.count - 1, 1))
                let h = CGFloat(v / peak) * mid * 0.92
                path.move(to: CGPoint(x: x, y: mid - h)); path.addLine(to: CGPoint(x: x, y: mid + h))
            }
            ctx.stroke(path, with: .color(accent.opacity(0.85)), lineWidth: 1)
            if let region {
                let a = CGFloat(min(region.0, region.1)), b = CGFloat(max(region.0, region.1))
                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width * a, height: size.height)), with: .color(Color.black.opacity(0.45)))
                ctx.fill(Path(CGRect(x: size.width * b, y: 0, width: size.width * (1 - b), height: size.height)), with: .color(Color.black.opacity(0.45)))
            }
            for m in marks {
                let x = size.width * CGFloat(min(max(m, 0), 1))
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                           with: .color(PlatinumStyle.amber.dark), lineWidth: 1.4)
            }
        }
        .overlay { if overview.isEmpty { PlatinumNoData(text: "No sound loaded") } }
        .accessibilityHidden(true)
    }
}

/// Two cycles of the VA oscillator's wave at its symmetry and sync.
struct PlatinumOscillator: View {
    let wave: Int
    let sym: Double
    let sync: Double
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            var path = Path()
            let n = 160
            let ratio = 1 + sync * 3
            var rng: UInt32 = 0x1234
            for i in 0...n {
                let t = Double(i) / Double(n) * 2
                var ph = (t * ratio).truncatingRemainder(dividingBy: 1)
                if sync > 0 { ph = ((t - floor(t)) * ratio).truncatingRemainder(dividingBy: 1) }
                let s = min(max(sym, 0.02), 0.98)
                let y: Double
                switch wave {
                case 0: y = ph * 2 - 1
                case 1: y = ph < 0.5 ? 1 : -1
                case 2: y = ph < s * 0.5 + 0.05 ? 1 : -1
                case 3: y = ph < s ? ph / s * 2 - 1 : 1 - (ph - s) / (1 - s) * 2
                case 4: y = sin(2 * .pi * ph)
                default:
                    rng = rng &* 1_664_525 &+ 1_013_904_223
                    y = Double(rng >> 8) / Double(1 << 24) * 2 - 1
                }
                let pt = CGPoint(x: size.width * CGFloat(t / 2), y: size.height * CGFloat(0.5 - y * 0.4))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .color(accent), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

/// An ADSR envelope (times in ms; each stage's width follows its time, on a square-root scale).
struct PlatinumEnvelopeCurve: View {
    let a: Double
    let d: Double
    let s: Double
    let r: Double
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            let wa = a.squareRoot(), wd = d.squareRoot(), wr = r.squareRoot(), hold = 30.0
            let total = max(wa + wd + hold + wr, 1)
            let sx = size.width / CGFloat(total)
            let top: CGFloat = 8, bottom = size.height - 4
            let sy = bottom - (bottom - top) * CGFloat(s)
            let p0 = CGPoint(x: 0, y: bottom)
            let p1 = CGPoint(x: CGFloat(wa) * sx, y: top)
            let p2 = CGPoint(x: CGFloat(wa + wd) * sx, y: sy)
            let p3 = CGPoint(x: CGFloat(wa + wd + hold) * sx, y: sy)
            let p4 = CGPoint(x: size.width, y: bottom)
            var line = Path()
            line.move(to: p0); line.addLine(to: p1)
            line.addQuadCurve(to: p2, control: CGPoint(x: p1.x + (p2.x - p1.x) * 0.25, y: p2.y))
            line.addLine(to: p3)
            line.addQuadCurve(to: p4, control: CGPoint(x: p3.x + (p4.x - p3.x) * 0.25, y: p4.y))
            var fill = line
            fill.addLine(to: CGPoint(x: 0, y: bottom)); fill.closeSubpath()
            ctx.fill(fill, with: .color(accent.opacity(0.22)))
            ctx.stroke(line, with: .color(accent), lineWidth: 1.6)
            for p in [p1, p2, p3] {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(Color.white))
            }
        }
        .accessibilityHidden(true)
    }
}

/// One cycle of an LFO shape.
struct PlatinumLFOCurve: View {
    let shape: Int
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Canvas { ctx, size in
            gridLines(ctx, size)
            var path = Path()
            let steps: [Double] = [0.3, -0.6, 0.9, -0.2, 0.5, -0.9, 0.1, 0.7]
            for i in 0...120 {
                let t = Double(i) / 120 * 2
                let ph = t - floor(t)
                let y: Double
                switch shape {
                case 1: y = ph < 0.5 ? ph * 4 - 1 : 3 - ph * 4
                case 2: y = ph * 2 - 1
                case 3: y = ph < 0.5 ? 1 : -1
                case 4: y = steps[min(7, Int(t * 4))]
                default: y = sin(2 * .pi * ph)
                }
                let pt = CGPoint(x: size.width * CGFloat(t / 2), y: size.height * CGFloat(0.5 - y * 0.4))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .color(accent), lineWidth: 1.6)
        }
        .accessibilityHidden(true)
    }
}

/// The MSEG: its points drawn as the engine reads them (PlatinumVoice.mseg); drag a point to
/// move its time and level.
struct PlatinumMSEGEditor: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    @State private var gate = PressGate()
    @State private var grabbed: Int? = nil

    var body: some View {
        let count = max(2, min(8, face.index("pt.mseg.points")))
        let pts = (1...count).map { (t: face.value("pt.mseg.t\($0)") / 100, v: face.value("pt.mseg.v\($0)") / 100) }
        GeometryReader { g in
            Canvas { ctx, size in
                gridLines(ctx, size)
                var path = Path()
                var prevT = 0.0
                for (i, p) in pts.enumerated() {
                    let t = max(prevT, p.t)
                    prevT = t
                    let pt = CGPoint(x: size.width * CGFloat(t), y: size.height * CGFloat(1 - p.v))
                    if i == 0 { path.move(to: CGPoint(x: 0, y: pt.y)); path.addLine(to: pt) } else { path.addLine(to: pt) }
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height * CGFloat(1 - (pts.last?.v ?? 0))))
                ctx.stroke(path, with: .color(accent), lineWidth: 1.6)
                prevT = 0
                for (i, p) in pts.enumerated() {
                    let t = max(prevT, p.t)
                    prevT = t
                    let r: CGFloat = grabbed == i ? 6 : 4
                    let c = CGPoint(x: size.width * CGFloat(t), y: size.height * CGFloat(1 - p.v))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(Color.white))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard gate.admit(d.startLocation) else { return }
                    let w = max(g.size.width, 1), h = max(g.size.height, 1)
                    if grabbed == nil {
                        // The nearest point to where the drag began.
                        let start = d.startLocation
                        var best = 0, dist = CGFloat.greatestFiniteMagnitude
                        for (i, p) in pts.enumerated() {
                            let dx = CGFloat(p.t) * w - start.x, dy = CGFloat(1 - p.v) * h - start.y
                            let dd = dx * dx + dy * dy
                            if dd < dist { dist = dd; best = i }
                        }
                        grabbed = best
                        face.begin()
                    }
                    guard let k = grabbed else { return }
                    let t = min(max(Double(d.location.x / w), 0), 1) * 100
                    let v = min(max(1 - Double(d.location.y / h), 0), 1) * 100
                    face.set("pt.mseg.t\(k + 1)", t)
                    face.set("pt.mseg.v\(k + 1)", v)
                }
                .onEnded { d in
                    _ = gate.end(d.startLocation)
                    if grabbed != nil { grabbed = nil; face.end() }
                })
        }
        .accessibilityElement()
        .accessibilityLabel("MSEG curve, \(count) points")
    }
}

/// Step bars (the sequencer's −100…100 steps, the arpeggiator's 0…100 step levels): drag across
/// them to draw; the playing step is lit.
struct PlatinumStepBars: View {
    let ids: [String]
    let count: Int
    let bipolar: Bool
    let playing: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @State private var gate = PressGate()
    @State private var drawing = false

    var body: some View {
        let values = ids.map { face.value($0) }
        let lit = bipolar ? accent : PlatinumStyle.amber.color(palette)
        GeometryReader { g in
            let w = g.size.width / CGFloat(max(ids.count, 1))
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    gridLines(ctx, size, columns: 16, rows: bipolar ? 2 : 4)
                    for (i, v) in values.enumerated() {
                        let on = i < count
                        let x = CGFloat(i) * w + 3
                        let r: CGRect
                        if bipolar {
                            let h = CGFloat(abs(v) / 100) * size.height / 2
                            r = CGRect(x: x, y: v >= 0 ? size.height / 2 - h : size.height / 2, width: w - 6, height: max(h, 1))
                        } else {
                            let h = CGFloat(v / 100) * (size.height - 14)
                            r = CGRect(x: x, y: size.height - 14 - h, width: w - 6, height: max(h, 1))
                        }
                        let colour = i == playing ? lit : (on ? accent.opacity(0.55) : PictureInk.faint)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(colour))
                        if !bipolar {
                            ctx.draw(Text(String(format: "%02d", i + 1)).font(.system(size: 8, design: .monospaced)).foregroundColor(Color.white.opacity(0.5)),
                                     at: CGPoint(x: x + (w - 6) / 2, y: size.height - 6))
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard gate.admit(d.startLocation) else { return }
                    if !drawing { drawing = true; face.begin() }
                    let i = min(max(Int(d.location.x / max(w, 1)), 0), ids.count - 1)
                    let h = max(g.size.height - (bipolar ? 0 : 14), 1)
                    let y = min(max(d.location.y, 0), h)
                    let v = bipolar ? (1 - Double(y / h) * 2) * 100 : (1 - Double(y / h)) * 100
                    face.set(ids[i], v)
                }
                .onEnded { d in
                    _ = gate.end(d.startLocation)
                    if drawing { drawing = false; face.end() }
                })
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(StockHybrid.tone(0x0C1116)))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel(bipolar ? "Sequencer steps" : "Arpeggiator step levels")
    }
}

/// What a screen says when it has nothing to draw.
struct PlatinumNoData: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.45))
            .multilineTextAlignment(.center)
            .padding(6)
    }
}
