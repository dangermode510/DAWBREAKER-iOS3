// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import QuartzCore
import SwiftUI

// MARK: - Drawing a clip's waveform, sharp at every zoom
//
// Shared by the Tracks area's regions (RegionWaveformView) and the audio editor. The clip's
// samples are read through its peak cache (Engine/WavePeaks.swift), one column per DEVICE pixel:
//   • zoomed out (a pixel covers a frame or more): the exact min / max envelope of the frames
//     under each pixel, filled, with the RMS (the body of the sound) brighter inside it and a
//     one-pixel outline along the peaks, so it is crisp rather than a clump of grey bars;
//   • zoomed in past one sample per pixel: the samples themselves joined by a line;
//   • further in (≥ 4 pt between samples): a dot on every sample.
// Peak and sample heights go through `WaveLayout.display` (a gentle curve: quiet detail stands
// up, full scale still reaches the edge) while the RMS body stays at its true height, so hits
// stand out of the body; every pixel whose peak reaches −0.1 dBFS gets a red clip mark at
// the lane's edges, so loud hits and overs read at a glance.
// Only the part of the clip on screen is ever drawn (callers pass the visible window).

/// One lane of a drawing: which channel (0 left, 1 right, -1 both) and where its centre line is.
struct WaveLane {
    var channel: Int
    var mid: CGFloat
    /// Half the lane's height: a full-scale sample reaches this far from `mid`.
    var half: CGFloat
}

enum WaveformPainter {
    /// The clip marks' colour (fixed, like Record red).
    static let clipRed = Color(red: 1.0, green: 0.27, blue: 0.23)

    /// Draws `buffer` along `segments` into each lane. `amp(x)` scales the height at drawing x
    /// (clip gain, fades, waveform zoom); `level` is the clip gain alone, so the red clip marks
    /// show where the clip as it plays reaches full scale; `color` is the waveform's colour.
    static func draw(_ ctx: inout GraphicsContext, buffer: ClipBuffer, segments: [WaveSegment], lanes: [WaveLane],
                     scale: CGFloat, color: Color, level: Float = 1, mode: ClipSpectralMode = .classic, spectrum: ClipSpectralData? = nil, amp: (CGFloat) -> CGFloat = { _ in 1 }) {
        guard buffer.frames > 0, !segments.isEmpty, !lanes.isEmpty else { return }
        let lagStart = LagFinder.on ? CACurrentMediaTime() : 0
        defer { if LagFinder.on { LagFinder.add(.waveforms, seconds: CACurrentMediaTime() - lagStart) } }
        let px = 1 / max(scale, 1)
        let body = color.opacity(0.55)
        for lane in lanes {
            func y(_ v: Float, _ a: CGFloat) -> CGFloat {
                let d = CGFloat(WaveLayout.display(v)) * lane.half * a
                return lane.mid - min(lane.half, max(-lane.half, d))
            }
            // The body (RMS) at its true height, inside the curved peaks: loud hits stand out of
            // the body, quiet tails and room still show in the peaks.
            func yTrue(_ v: Float, _ a: CGFloat) -> CGFloat {
                let d = CGFloat(v) * lane.half * a
                return lane.mid - min(lane.half, max(-lane.half, d))
            }
            var envelope = Path(), core = Path(), outline = Path(), dots = Path(), clips = Path()
            let spectral = mode != .classic ? spectrum : nil
            var spectralPaths = [Path](repeating: Path(), count: spectral == nil ? 0 : ClipSpectralPalette.buckets)
            let mark = max(px * 2, 1.5)
            for seg in segments {
                switch WaveLayout.mode(framesPerPoint: seg.framesPerPoint, scale: Double(scale)) {
                case .envelope:
                    let n = Int(((seg.x1 - seg.x0) * Double(scale)).rounded(.up))
                    guard n > 0 else { continue }
                    var xs: [CGFloat] = [], top: [CGFloat] = [], bot: [CGFloat] = [], rTop: [CGFloat] = [], rBot: [CGFloat] = []
                    xs.reserveCapacity(n); top.reserveCapacity(n); bot.reserveCapacity(n); rTop.reserveCapacity(n); rBot.reserveCapacity(n)
                    func flush() {
                        guard !xs.isEmpty else { return }
                        addBand(&envelope, xs: xs, top: top, bot: bot, px: px)
                        addBand(&core, xs: xs, top: rTop, bot: rBot, px: px)
                        addEdge(&outline, xs: xs, ys: top, px: px)
                        addEdge(&outline, xs: xs, ys: bot, px: px)
                        xs.removeAll(keepingCapacity: true); top.removeAll(keepingCapacity: true); bot.removeAll(keepingCapacity: true)
                        rTop.removeAll(keepingCapacity: true); rBot.removeAll(keepingCapacity: true)
                    }
                    for i in 0..<n {
                        let x = seg.x0 + Double(i) / Double(scale)
                        let w = min(Double(px), seg.x1 - x)
                        guard w > 0, let (a, b) = WaveLayout.columnFrames(seg, x: x, width: w, frames: buffer.frames) else { flush(); continue }
                        let s = buffer.span(channel: lane.channel, from: a, to: b)
                        guard !s.isEmpty else { flush(); continue }
                        let g = amp(CGFloat(x))
                        let r = min(s.rms, max(abs(s.lo), abs(s.hi)))
                        if let mix = spectral?.mix(from: a, to: b) {
                            let upper = y(s.hi, g), lower = y(s.lo, g)
                            let h = max(px, lower - upper)
                            let rect = CGRect(x: CGFloat(x), y: upper, width: CGFloat(w), height: h)
                            if mode == .colorMap {
                                spectralPaths[ClipSpectralPalette.index(mix.hue)].addRect(rect)
                            } else {
                                // Stack true relative band energies inside the original peak height.
                                let low = h * CGFloat(mix.low), mid = h * CGFloat(mix.mid)
                                if mix.low > 0 { spectralPaths[0].addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: low)) }
                                if mix.mid > 0 { spectralPaths[7].addRect(CGRect(x: rect.minX, y: rect.minY + low, width: rect.width, height: mid)) }
                                if mix.high > 0 { spectralPaths[15].addRect(CGRect(x: rect.minX, y: rect.minY + low + mid, width: rect.width, height: h * CGFloat(mix.high))) }
                            }
                        }
                        xs.append(CGFloat(x))
                        top.append(y(s.hi, g)); bot.append(y(s.lo, g))
                        if max(s.hi, -s.lo) * level >= WaveLayout.clipLevel {
                            clips.addRect(CGRect(x: CGFloat(x), y: lane.mid - lane.half, width: px, height: mark))
                            clips.addRect(CGRect(x: CGFloat(x), y: lane.mid + lane.half - mark, width: px, height: mark))
                        }
                        // RMS sits inside the peaks, centred on the line, never past them.
                        rTop.append(max(y(s.hi, g), yTrue(r, g))); rBot.append(min(y(s.lo, g), yTrue(-r, g)))
                    }
                    flush()
                case .line, .dots:
                    let withDots = WaveLayout.mode(framesPerPoint: seg.framesPerPoint, scale: Double(scale)) == .dots
                    // One sample past each end so the line runs to the segment's edges.
                    let k0 = max(0, Int(seg.frame0.rounded(.down)) - 1)
                    let k1 = min(buffer.frames - 1, Int(seg.frame(atX: seg.x1).rounded(.up)) + 1)
                    guard k1 >= k0 else { continue }
                    var first = true
                    var segLine = Path()
                    for k in k0...k1 {
                        let v: Float = lane.channel == 0 ? buffer.left[k] : lane.channel == 1 ? buffer.right[k] : 0.5 * (buffer.left[k] + buffer.right[k])
                        let x = CGFloat(seg.x(atFrame: Double(k)))
                        let p = CGPoint(x: x, y: y(v, amp(x)))
                        if first { segLine.move(to: p); first = false } else { segLine.addLine(to: p) }
                        if withDots, Double(x) >= seg.x0 - 0.01, Double(x) <= seg.x1 + 0.01 {
                            dots.addEllipse(in: CGRect(x: p.x - 1.75, y: p.y - 1.75, width: 3.5, height: 3.5))
                        }
                    }
                    // Keep the extra samples inside this segment (a loop wrap starts a new one).
                    var clipped = ctx
                    clipped.clip(to: Path(CGRect(x: seg.x0, y: Double(lane.mid - lane.half - 2), width: seg.x1 - seg.x0, height: Double(lane.half * 2 + 4))))
                    clipped.stroke(segLine, with: .color(color), style: StrokeStyle(lineWidth: max(px, 1.25), lineCap: .round, lineJoin: .round))
                }
            }
            ctx.fill(envelope, with: .color(body))
            ctx.fill(core, with: .color(color))
            ctx.stroke(outline, with: .color(color), lineWidth: px)
            for (i, path) in spectralPaths.enumerated() where !path.isEmpty {
                ctx.fill(path, with: .color(ClipSpectralPalette.color(i)))
            }
            ctx.fill(dots, with: .color(color))
            ctx.fill(clips, with: .color(WaveformPainter.clipRed))
        }
    }

    /// A closed band between two edges (left to right along `top`, back along `bot`), at least
    /// one pixel thick so silence still shows as a line.
    private static func addBand(_ path: inout Path, xs: [CGFloat], top: [CGFloat], bot: [CGFloat], px: CGFloat) {
        guard let x0 = xs.first, let xl = xs.last else { return }
        path.move(to: CGPoint(x: x0, y: top[0]))
        for i in xs.indices { path.addLine(to: CGPoint(x: xs[i] + px * 0.5, y: min(top[i], bot[i] - px))) }
        path.addLine(to: CGPoint(x: xl + px, y: min(top[xs.count - 1], bot[xs.count - 1] - px)))
        path.addLine(to: CGPoint(x: xl + px, y: bot[xs.count - 1]))
        for i in xs.indices.reversed() { path.addLine(to: CGPoint(x: xs[i] + px * 0.5, y: bot[i])) }
        path.addLine(to: CGPoint(x: x0, y: bot[0]))
        path.closeSubpath()
    }

    /// The outline along one edge of the envelope, through each pixel's centre.
    private static func addEdge(_ path: inout Path, xs: [CGFloat], ys: [CGFloat], px: CGFloat) {
        guard !xs.isEmpty else { return }
        path.move(to: CGPoint(x: xs[0], y: ys[0]))
        for i in xs.indices { path.addLine(to: CGPoint(x: xs[i] + px * 0.5, y: ys[i])) }
        path.addLine(to: CGPoint(x: xs[xs.count - 1] + px, y: ys[xs.count - 1]))
    }
}
