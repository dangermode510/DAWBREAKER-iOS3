// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Spatial faces' live displays
//
// Every picture is drawn from `SpatialFXFeed` (what really went in and came out) at the display's
// rate while there is sound, and rests after it (UI/RestingTimeline.swift).

/// A canvas redrawn with the sound.
struct SpatialFXLive: View {
    let feed: SpatialFXFeed
    let draw: (GraphicsContext, CGSize) -> Void

    var body: some View {
        RestingTimeline(minimumInterval: 1.0 / 60.0, moving: { feed.moving() }) { _ in
            Canvas { ctx, size in
                feed.step()
                draw(ctx, size)
            }
        }
        .allowsHitTesting(false)
    }
}

/// One of the live displays in its well.
struct SpatialFXDisplayView: View {
    @EnvironmentObject private var feed: SpatialFXFeed
    @Environment(\.faceAccent) private var accent
    let kind: SpatialFXDisplay
    var title: String?

    var body: some View {
        SpatialFXWell(title: title ?? kind.title) {
            if kind == .field {
                GeometryReader { g in
                    StereoFieldScope(ring: feed.output)
                        .frame(width: g.size.width, height: g.size.height)
                }
            } else {
                picture
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? kind.title)
    }

    private var picture: some View {
        let feed = self.feed, accent = self.accent, kind = self.kind
        return SpatialFXLive(feed: feed) { c, s in
            switch kind {
            case .spectrum: SpatialFXDraw.spectrum(c, s, feed, accent)
            case .wave: SpatialFXDraw.wave(c, s, feed, accent, reduction: false)
            case .gram: SpatialFXDraw.gram(c, s, feed)
            case .reduction: SpatialFXDraw.reduction(c, s, feed, accent)
            case .meters: SpatialFXDraw.meters(c, s, feed, accent)
            case .correlation: SpatialFXDraw.correlation(c, s, feed, accent)
            case .transfer: SpatialFXDraw.transfer(c, s, feed, accent)
            case .scope: SpatialFXDraw.scope(c, s, feed, accent)
            case .field: break
            }
        }
    }
}

enum SpatialFXDraw {
    static func label(_ c: GraphicsContext, _ text: String, _ x: CGFloat, _ y: CGFloat, _ anchor: UnitPoint = .leading,
                      size: CGFloat = 9.5, color: Color = SpatialFX.dim, weight: Font.Weight = .medium) {
        c.draw(Text(text).font(.system(size: size, weight: weight)).foregroundColor(color), at: CGPoint(x: x, y: y), anchor: anchor)
    }

    static func line(_ c: GraphicsContext, _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ color: Color, _ width: CGFloat = 1) {
        var p = Path()
        p.move(to: CGPoint(x: x0, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y1))
        c.stroke(p, with: .color(color), lineWidth: width)
    }

    static func dB(_ v: Float) -> Float { 20 * log10f(max(v, 1e-6)) }

    /// A number with a true minus sign.
    static func number(_ v: Float, _ decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f", v).replacingOccurrences(of: "-", with: "−")
    }

    private static func path(_ levels: [Float], _ r: CGRect, top: Float, bottom: Float) -> Path {
        var p = Path()
        let n = levels.count
        guard n > 1 else { return p }
        for i in 0..<n {
            let t = CGFloat(min(max((top - levels[i]) / (top - bottom), 0), 1))
            let pt = CGPoint(x: r.minX + r.width * CGFloat(i) / CGFloat(n - 1), y: r.minY + r.height * t)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }

    /// What goes in (thin) and what comes out (filled), 20 Hz to 20 kHz.
    static func spectrum(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color) {
        let r = CGRect(x: 26, y: 2, width: max(s.width - 30, 1), height: max(s.height - 18, 1))
        let top: Float = -6, bottom: Float = -84
        for d in stride(from: Float(-12), through: Float(-72), by: Float(-12)) {
            let y = r.minY + r.height * CGFloat((top - d) / (top - bottom))
            line(c, r.minX, y, r.maxX, y, SpatialFX.grid)
            label(c, "\(Int(d))", r.minX - 4, y, .trailing, size: 8.5)
        }
        let marks: [(Double, String)] = [(50, "50"), (100, "100"), (200, "200"), (500, "500"), (1000, "1k"), (2000, "2k"), (5000, "5k"), (10000, "10k")]
        for (hz, name) in marks {
            let x = r.minX + r.width * CGFloat(log(hz / 20) / log(1000.0))
            line(c, x, r.minY, x, r.maxY, SpatialFX.grid)
            if r.width > 400 || hz == 100 || hz == 1000 || hz == 10000 { label(c, name, x, s.height - 7, .center, size: 8.5) }
        }
        var clipped = c
        clipped.clip(to: Path(r))
        let out = path(f.outputSpectrum, r, top: top, bottom: bottom)
        var body = out
        body.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        body.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        body.closeSubpath()
        if ShellTheme.isSpatial {
            clipped.fill(body, with: SpatialSpectrumPaint.shading(in: r, opacity: 0.20))
            clipped.stroke(path(f.inputSpectrum, r, top: top, bottom: bottom), with: SpatialSpectrumPaint.shading(in: r, opacity: 0.38), lineWidth: 1)
            clipped.stroke(path(f.outputPeaks, r, top: top, bottom: bottom), with: .color(Color.white.opacity(0.2)), lineWidth: 0.8)
            clipped.stroke(out, with: SpatialSpectrumPaint.shading(in: r, opacity: 0.9), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            return
        }
        clipped.fill(body, with: .linearGradient(Gradient(colors: [accent.opacity(0.45), accent.opacity(0.05)]),
                                                 startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
        clipped.stroke(path(f.inputSpectrum, r, top: top, bottom: bottom), with: .color(Color.white.opacity(0.35)), lineWidth: 1)
        clipped.stroke(path(f.outputPeaks, r, top: top, bottom: bottom), with: .color(Color.white.opacity(0.2)), lineWidth: 0.8)
        clipped.stroke(out, with: .color(accent), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
    }

    /// The last seconds: the input as a ghost, the output over it, and the gain reduction from the top.
    static func wave(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color, reduction: Bool,
                     threshold: Float? = nil, thresholdName: String = "") {
        let mid = s.height / 2
        let half = max(mid - 3, 1)
        for d in [Float(0), -6, -12, -24] {
            let a = CGFloat(powf(10, d / 20)) * half
            line(c, 0, mid - a, s.width, mid - a, SpatialFX.grid)
            line(c, 0, mid + a, s.width, mid + a, SpatialFX.grid)
            if s.height > 110 { label(c, number(d, 0), 3, mid - a + 7, size: 8.5) }
        }
        line(c, 0, mid, s.width, mid, SpatialFX.axis)
        let step: CGFloat = 1.5
        let count = min(Int(s.width / step), SpatialFXFeed.columns - 1)
        var ghost = Path(), body = Path(), core = Path()
        for k in 0..<count {
            let x = s.width - CGFloat(k + 1) * step
            let gi = CGFloat(min(f.inputPeak(k), 1.05)) * half
            let go = CGFloat(min(f.outputPeak(k), 1.05)) * half
            let gr = CGFloat(min(f.outputRMS(k), 1.05)) * half
            ghost.addRect(CGRect(x: x, y: mid - gi, width: 1.1, height: gi * 2))
            body.addRect(CGRect(x: x, y: mid - go, width: 1.1, height: go * 2))
            core.addRect(CGRect(x: x, y: mid - gr, width: 1.1, height: gr * 2))
        }
        c.fill(ghost, with: .color(Color.white.opacity(0.16)))
        c.fill(body, with: .color(accent.opacity(0.75)))
        c.fill(core, with: .color(Color.white.opacity(0.4)))
        if let threshold {
            let a = CGFloat(powf(10, min(threshold, 0) / 20)) * half
            line(c, 0, mid - a, s.width, mid - a, Color.white.opacity(0.8), 1)
            line(c, 0, mid + a, s.width, mid + a, Color.white.opacity(0.8), 1)
            label(c, thresholdName, s.width - 6, max(mid - a - 8, 7), .trailing, color: SpatialFX.ink)
        }
        if reduction {
            var g = Path()
            for k in 0..<count {
                let x = s.width - CGFloat(k) * step
                let y = CGFloat(min(f.reduction(k) / 24, 1)) * s.height
                if k == 0 { g.move(to: CGPoint(x: x, y: y)) } else { g.addLine(to: CGPoint(x: x, y: y)) }
            }
            c.stroke(g, with: .color(SpatialFXTint.sand.color), lineWidth: 1.6)
            label(c, "Gain reduction " + number(-f.reductionNow) + " dB", 34, s.height - 10, size: 11, color: SpatialFXTint.sand.color, weight: .semibold)
        }
    }

    static func gram(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed) {
        let r = CGRect(x: 26, y: 0, width: max(s.width - 26, 1), height: s.height)
        if let image = f.gramImage() { c.draw(Image(decorative: image, scale: 1), in: r) }
        for (hz, name) in [(100.0, "100"), (1000.0, "1k"), (10000.0, "10k")] {
            let y = r.maxY - r.height * CGFloat(log(hz / 20) / log(1000.0))
            line(c, r.minX, y, r.maxX, y, SpatialFX.grid)
            label(c, name, r.minX - 4, y, .trailing, size: 8.5)
        }
    }

    static func reduction(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color) {
        for d in stride(from: CGFloat(6), through: CGFloat(18), by: CGFloat(6)) {
            let y = d / 24 * s.height
            line(c, 0, y, s.width, y, SpatialFX.grid)
            label(c, "−\(Int(d))", 4, y - 6, size: 8.5)
        }
        let step: CGFloat = 1.5
        let count = min(Int(s.width / step), SpatialFXFeed.columns - 1)
        guard count > 1 else { return }
        var edge = Path()
        for k in 0..<count {
            let pt = CGPoint(x: s.width - CGFloat(k) * step, y: CGFloat(min(f.reduction(k) / 24, 1)) * s.height)
            if k == 0 { edge.move(to: pt) } else { edge.addLine(to: pt) }
        }
        var body = edge
        body.addLine(to: CGPoint(x: s.width - CGFloat(count - 1) * step, y: 0))
        body.addLine(to: CGPoint(x: s.width, y: 0))
        body.closeSubpath()
        c.fill(body, with: .color(accent.opacity(0.28)))
        c.stroke(edge, with: .color(accent), lineWidth: 1.5)
        label(c, number(-f.reductionNow) + " dB", s.width - 8, s.height - 14, .trailing, size: 16, color: SpatialFX.ink, weight: .bold)
    }

    /// Left, right, mid and side, 0 to −60 dB.
    static func meters(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color) {
        let r = CGRect(x: 28, y: 2, width: max(s.width - 32, 1), height: max(s.height - 32, 1))
        func at(_ d: Float) -> CGFloat { CGFloat(min(max(-d / 60, 0), 1)) }
        for d in [Float(0), -6, -12, -24, -36, -48] {
            let y = r.minY + r.height * at(d)
            line(c, r.minX, y, r.maxX, y, SpatialFX.grid)
            label(c, number(d, 0), r.minX - 4, max(y, 7), .trailing, size: 8.5)
        }
        let names = ["L", "R", "M", "S"]
        let w = r.width / 4
        for k in 0..<4 {
            let x = r.minX + CGFloat(k) * w + 4
            let level = at(dB(f.levels[k])), hold = at(dB(f.holds[k]))
            var y = r.maxY - 3
            while y > r.minY {
                let t = (y - r.minY) / r.height
                let lit = t >= level
                let hot = t < 0.1
                let color: Color = lit ? (hot ? SpatialFX.clip : accent) : Color.white.opacity(0.05)
                c.fill(Path(CGRect(x: x, y: y, width: w - 8, height: 2.2)), with: .color(color))
                y -= 3.6
            }
            if hold < 1 { c.fill(Path(CGRect(x: x, y: r.minY + r.height * hold, width: w - 8, height: 1.6)), with: .color(Color.white)) }
            label(c, names[k], x + (w - 8) / 2, r.maxY + 10, .center, size: 10.5, color: SpatialFX.ink, weight: .semibold)
            let d = dB(f.holds[k])
            label(c, d < -60 ? "−∞" : number(d), x + (w - 8) / 2, r.maxY + 22, .center, size: 9)
        }
    }

    static func correlation(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color) {
        let mid = s.height / 2
        let half = max(mid - 4, 1)
        c.fill(Path(CGRect(x: 0, y: mid, width: s.width, height: mid)), with: .color(SpatialFX.clip.opacity(0.07)))
        for (v, name) in [(1.0, "+1"), (0.0, "0"), (-1.0, "−1")] {
            let y = mid - CGFloat(v) * half
            line(c, 0, y, s.width, y, v == 0 ? SpatialFX.axis : SpatialFX.grid)
            label(c, name, 4, min(max(y, 7), s.height - 7), size: 8.5)
        }
        let step: CGFloat = 1.5
        let count = min(Int(s.width / step), SpatialFXFeed.columns - 4)
        var p = Path()
        for k in 0..<max(count, 0) {
            // Three columns together, so the line reads the sound rather than one wave of it.
            let v = (f.correlation(k) + f.correlation(k + 1) + f.correlation(k + 2)) / 3
            let pt = CGPoint(x: s.width - CGFloat(k) * step, y: mid - CGFloat(v) * half)
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        c.stroke(p, with: .color(accent), lineWidth: 1.5)
    }

    /// The newest samples, in across and out up: a straight diagonal is untouched, a bend is what
    /// the plug-in does to the sound.
    static func transfer(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color) {
        let side = min(s.width, s.height) - 6
        guard side > 10 else { return }
        let r = CGRect(x: (s.width - side) / 2, y: (s.height - side) / 2, width: side, height: side)
        c.fill(Path(r), with: .color(Color.white.opacity(0.02)))
        for k in 0...4 {
            let t = CGFloat(k) / 4
            let color = k == 2 ? SpatialFX.axis : SpatialFX.grid
            line(c, r.minX + t * side, r.minY, r.minX + t * side, r.maxY, color)
            line(c, r.minX, r.minY + t * side, r.maxX, r.minY + t * side, color)
        }
        line(c, r.minX, r.maxY, r.maxX, r.minY, Color.white.opacity(0.25))
        var loudest: Float = 0.05
        for k in stride(from: 0, to: 1024, by: 4) { loudest = max(loudest, max(abs(f.inputSample(matching: k)), abs(f.outputSample(k)))) }
        // The view closes in on quiet sound (1, 1/2, 1/4, 1/8 of full scale).
        var span: Float = 1
        while span > 0.125 && loudest < span * 0.45 { span *= 0.5 }
        var dots = Path()
        for k in 0..<900 {
            let x = min(max(f.inputSample(matching: k) / span, -1), 1), y = min(max(f.outputSample(k) / span, -1), 1)
            if abs(x) < 0.002 && abs(y) < 0.002 { continue }
            dots.addRect(CGRect(x: r.midX + CGFloat(x) * side / 2 - 0.9, y: r.midY - CGFloat(y) * side / 2 - 0.9, width: 1.8, height: 1.8))
        }
        c.fill(dots, with: .color(accent))
        label(c, "in", r.maxX - 4, r.midY + 8, .trailing, size: 9)
        label(c, "out", r.midX + 5, r.minY + 8, size: 9)
        if span < 1 { label(c, "×\(Int(1 / span))", r.minX + 5, r.minY + 8, size: 9) }
    }

    /// The output's waveform, standing on a rising edge, with the input behind it.
    static func scope(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color) {
        let mid = s.height / 2
        for k in 1..<8 { line(c, s.width * CGFloat(k) / 8, 0, s.width * CGFloat(k) / 8, s.height, SpatialFX.grid) }
        line(c, 0, mid, s.width, mid, SpatialFX.axis)
        let n = 640
        var start = SpatialFXFeed.window - 8
        while start > n + 8 && !(f.outputSample(start) <= 0 && f.outputSample(start - 1) > 0) { start -= 1 }
        var loudest: Float = 0.1
        for k in stride(from: 0, to: n, by: 3) { loudest = max(loudest, abs(f.outputSample(start - k))) }
        let scale = CGFloat(0.9 / loudest) * mid
        var before = Path(), after = Path()
        for k in 0..<n {
            let x = s.width * CGFloat(k) / CGFloat(n - 1)
            let a = CGPoint(x: x, y: mid - CGFloat(f.inputSample(matching: start - k)) * scale)
            let b = CGPoint(x: x, y: mid - CGFloat(f.outputSample(start - k)) * scale)
            if k == 0 { before.move(to: a); after.move(to: b) } else { before.addLine(to: a); after.addLine(to: b) }
        }
        c.stroke(before, with: .color(Color.white.opacity(0.28)), lineWidth: 1)
        c.stroke(after, with: .color(accent), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
    }
}
