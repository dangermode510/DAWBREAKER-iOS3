// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Drawing a clip's waveform, sharp at every zoom
//
// Shared by the Tracks area's regions (RegionWaveformView), the audio editor and Q-Sampler, and
// drawn by the GPU (Graphics/MetalCanvas.swift). The clip's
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

    /// Adds `buffer` along `segments` in each lane to `list` (drawn by Graphics/MetalCanvas.swift).
    /// `amp(x)` scales the height at drawing x (clip gain, fades, waveform zoom); `level` is the
    /// clip gain alone, so the red clip marks show where the clip as it plays reaches full scale;
    /// `color` is the waveform's colour.
    static func add(to list: inout DrawList<Color>, buffer: ClipBuffer, segments: [WaveSegment], lanes: [WaveLane],
                    scale: CGFloat, color: Color, level: Float = 1, mode: ClipSpectralMode = .classic, spectrum: ClipSpectralData? = nil, crayon: Bool = false, amp: (CGFloat) -> CGFloat = { _ in 1 }) {
        guard buffer.frames > 0, !segments.isEmpty, !lanes.isEmpty else { return }
        let px = 1 / max(scale, 1)
        let body = color.opacity(crayon ? 0.30 : 0.55)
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
            var envelope = DrawLayer(body), core = DrawLayer(color), outline = DrawLayer(color, .stroke(width: crayon ? px * 1.3 : px, round: crayon))
            var dots = DrawLayer(color), clips = DrawLayer(WaveformPainter.clipRed)
            let spectral = mode != .classic ? spectrum : nil
            var spectralLayers = (0..<(spectral == nil ? 0 : ClipSpectralPalette.buckets)).map { DrawLayer(crayon ? ClipSpectralPalette.color($0).darker(0.28) : ClipSpectralPalette.color($0)) }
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
                        envelope.strips.append(band(xs: xs, top: top, bot: bot, px: px))
                        core.strips.append(band(xs: xs, top: rTop, bot: rBot, px: px))
                        outline.lines.append(edge(xs: xs, ys: top, px: px))
                        outline.lines.append(edge(xs: xs, ys: bot, px: px))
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
                            let rect = CGRect(x: CGFloat(x), y: upper, width: CGFloat(w) * (crayon ? (i % 3 == 0 ? 0.58 : 0.92) : 1), height: h)
                            if mode == .colorMap {
                                spectralLayers[ClipSpectralPalette.index(mix.hue)].rects.append(rect)
                            } else {
                                // Stack true relative band energies inside the original peak height.
                                let low = h * CGFloat(mix.low), mid = h * CGFloat(mix.mid)
                                if mix.low > 0 { spectralLayers[0].rects.append(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: low)) }
                                if mix.mid > 0 { spectralLayers[7].rects.append(CGRect(x: rect.minX, y: rect.minY + low, width: rect.width, height: mid)) }
                                if mix.high > 0 { spectralLayers[15].rects.append(CGRect(x: rect.minX, y: rect.minY + low + mid, width: rect.width, height: h * CGFloat(mix.high))) }
                            }
                        }
                        xs.append(CGFloat(x))
                        top.append(y(s.hi, g)); bot.append(y(s.lo, g))
                        if max(s.hi, -s.lo) * level >= WaveLayout.clipLevel {
                            clips.rects.append(CGRect(x: CGFloat(x), y: lane.mid - lane.half, width: px, height: mark))
                            clips.rects.append(CGRect(x: CGFloat(x), y: lane.mid + lane.half - mark, width: px, height: mark))
                        }
                        // RMS sits inside the peaks, centred on the line, never past them.
                        rTop.append(max(y(s.hi, g), yTrue(r, g))); rBot.append(min(y(s.lo, g), yTrue(-r, g)))
                    }
                    flush()
                case .line, .dots:
                    let withDots = WaveLayout.mode(framesPerPoint: seg.framesPerPoint, scale: Double(scale)) == .dots
                    // One sample past each end so the line runs to the segment's edges.
                    let k0 = max(seg.sourceStart ?? 0, Int(seg.frame0.rounded(.down)) - 1)
                    let k1 = min((seg.sourceEnd ?? buffer.frames) - 1, Int(seg.frame(atX: seg.x1).rounded(.up)) + 1)
                    guard k1 >= k0 else { continue }
                    var points: [CGPoint] = []
                    points.reserveCapacity(k1 - k0 + 1)
                    for k in k0...k1 {
                        let v: Float = lane.channel == 0 ? buffer.left[k] : lane.channel == 1 ? buffer.right[k] : 0.5 * (buffer.left[k] + buffer.right[k])
                        let x = CGFloat(seg.x(atFrame: Double(k)))
                        let p = CGPoint(x: x, y: y(v, amp(x)))
                        points.append(p)
                        if withDots, Double(x) >= seg.x0 - 0.01, Double(x) <= seg.x1 + 0.01 {
                            dots.ellipses.append(CGRect(x: p.x - 1.75, y: p.y - 1.75, width: 3.5, height: 3.5))
                        }
                    }
                    // Keep the extra samples inside this segment (a loop wrap starts a new one).
                    var line = DrawLayer(color, .stroke(width: max(px, 1.25), round: true),
                                         clip: CGRect(x: seg.x0, y: Double(lane.mid - lane.half - 2), width: seg.x1 - seg.x0, height: Double(lane.half * 2 + 4)))
                    line.lines = [points]
                    list.add(line)
                }
            }
            list.add(envelope)
            list.add(core)
            list.add(outline)
            for layer in spectralLayers { list.add(layer) }
            list.add(dots)
            list.add(clips)
        }
    }

    /// A closed band between two edges (left to right along `top`, back along `bot`), at least
    /// one pixel thick so silence still shows as a line.
    private static func band(xs: [CGFloat], top: [CGFloat], bot: [CGFloat], px: CGFloat) -> [DrawStripPoint] {
        guard let x0 = xs.first, let xl = xs.last else { return [] }
        var strip = [DrawStripPoint(x: x0, top: top[0], bottom: bot[0])]
        strip.reserveCapacity(xs.count + 2)
        for i in xs.indices { strip.append(DrawStripPoint(x: xs[i] + px * 0.5, top: min(top[i], bot[i] - px), bottom: bot[i])) }
        let l = xs.count - 1
        strip.append(DrawStripPoint(x: xl + px, top: min(top[l], bot[l] - px), bottom: bot[l]))
        return strip
    }

    /// The outline along one edge of the envelope, through each pixel's centre.
    private static func edge(xs: [CGFloat], ys: [CGFloat], px: CGFloat) -> [CGPoint] {
        guard !xs.isEmpty else { return [] }
        var line = [CGPoint(x: xs[0], y: ys[0])]
        line.reserveCapacity(xs.count + 2)
        for i in xs.indices { line.append(CGPoint(x: xs[i] + px * 0.5, y: ys[i])) }
        line.append(CGPoint(x: xs[xs.count - 1] + px, y: ys[xs.count - 1]))
        return line
    }
}
