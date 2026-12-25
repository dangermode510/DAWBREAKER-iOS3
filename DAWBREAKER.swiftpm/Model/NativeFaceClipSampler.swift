// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: RED CLIP — four seconds from the actual nonlinear stage

/// One pair of peaks from the same slice of the actual oversampled clip stage, not the
/// finished output after Broil, Fire, parallel mix and output trim. Silence is zero.
struct RedClipFaceColumn: Equatable {
    let input: Float
    let clipped: Float
}

final class RedClipNativeDesign: FaceDesign {
    let name = "RED CLIP"
    let accent = FaceInk.rgb(255, 55, 65)
    private let history: () -> [RedClipFaceColumn]

    init(history: @escaping () -> [RedClipFaceColumn]) { self.history = history }

    // The Red Clip parameter map is stable and persisted by raw value (Stock/RedClip/RCClipDSP.swift).
    static func id(_ index: Int) -> String { "redclip.\(index)" }
    private func id(_ index: Int) -> String { Self.id(index) }

    func titles(_ p: FaceParams) -> (String, String) { ("Waveform · Clip stage", "Ceiling\t" + p.text(id(2))) }
    var tapCloses: Bool { true }
    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { nil }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Clip", chip: id(5),
                controls: [FaceCtl(id(0), "Input", .ring), FaceCtl(id(1), "Drive", .ring), FaceCtl(id(2), "Ceiling", .ring)],
                more: [FaceCtl(id(4), "Output", .ring), FaceCtl(id(3), "Mix", .ring), FaceCtl(id(18), "Broil", .ring),
                       FaceCtl(id(9), "Red", .ring), FaceCtl(id(12), "Fire", .ring),
                       FaceCtl(id(16), "Dry", .ring), FaceCtl(id(17), "Wet", .ring)],
                foot: [.toggle(id(14), "Delta")])
    }

    func settings(_ hud: Int?, _ p: FaceParams) -> [String] {
        [6, 7, 8, 10, 11, 13, 15].map(id)
    }

    /// A symmetrical dB scale so a low ceiling can still be adjusted precisely;
    /// +24 dB accommodates the full Input + Drive range, −60 dB at the centre.
    static func level(_ db: Double) -> CGFloat {
        CGFloat(max(0, min(1, (db + 60) / 84)))
    }
    static func peak(_ a: Float) -> CGFloat {
        guard a.isFinite, a > 0 else { return 0 }
        return level(20 * log10(Double(a)))
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let a = accent, mid = g.midY, half = g.height * 0.46
        s.fill(g, FaceTone.graph)
        let gutter = min(g.width * 0.12, 48 * k)
        let plot = CGRect(x: g.minX + gutter, y: g.minY, width: max(1, g.width - gutter), height: g.height)
        FaceGrid.draw(&s, plot, columns: 16, rows: 8, k: k)
        let midLine = [CGPoint(x: plot.minX, y: mid), CGPoint(x: plot.maxX, y: mid)]
        s.line(midLine, 0.8 * k, FaceTone.ink3.alpha(0.65), round: false)
        let columns = history().suffix(800)
        let n = max(columns.count, 1)
        let barWidth = plot.width / CGFloat(n)
        var clean = DrawLayer(FaceTone.ink.alpha(0.88), .fill, clip: plot)
        var cut = DrawLayer(a, .fill, clip: plot)
        clean.rects.reserveCapacity(n); cut.rects.reserveCapacity(n * 2)
        for (i, c) in columns.enumerated() {
            let x = plot.minX + CGFloat(i) * barWidth, w = max(0.5 * k, barWidth * 0.88)
            let input = Self.peak(c.input) * half
            let kept = min(input, Self.peak(c.clipped) * half)
            if kept > 0 { clean.rects.append(CGRect(x: x, y: mid - kept, width: w, height: 2 * kept)) }
            // The red caps are exclusively the samples the clipper took off, even at a soft knee.
            if input > kept {
                cut.rects.append(CGRect(x: x, y: mid - input, width: w, height: input - kept))
                cut.rects.append(CGRect(x: x, y: mid + kept, width: w, height: input - kept))
            }
        }
        s.shapes.add(clean); s.shapes.add(cut)

        let lift = Self.level(p.value(id(2))) * half
        let y = mid - lift, bottom = mid + lift
        s.line([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)], 1.6 * k, a, round: false)
        s.lines(DriveFace.dashes([CGPoint(x: plot.minX, y: bottom), CGPoint(x: plot.maxX, y: bottom)], k: k), 1 * k, a.alpha(0.85))
        for db in [24.0, 12, 0, -12, -24, -36, -48] {
            let d = Self.level(db) * half
            s.text(FaceReadout.db(db, places: 0), CGPoint(x: g.minX + 5 * k, y: mid - d - 3 * k),
                   10 * k, .regular, FaceTone.ink3)
        }
        // The current ceiling value remains in the graph's title, away from the moving waveform.
        FaceTimeAxis.time(&s, plot, k: k)
        let span = max(1, half * 36 / 84 / k)
        return [FaceNode(at: CGPoint(x: plot.minX + plot.width * 0.76, y: y), hud: 0, dragY: id(2), spanY: span),
                FaceNode(at: CGPoint(x: plot.minX + plot.width * 0.76, y: bottom), hud: 0, dragY: id(2), spanY: span, invertY: true)]
    }
}

// MARK: SUPER SAMPLER — the actual engine's response to a bounded probe wave

struct SuperSamplerFaceWave {
    let input: [Float]
    let output: [Float]
}

final class SuperSamplerNativeDesign: FaceDesign {
    let name = "SUPER SAMPLER"
    let accent = FaceInk.rgb(76, 224, 126)
    private let preview: (FaceParams) -> SuperSamplerFaceWave
    init(preview: @escaping (FaceParams) -> SuperSamplerFaceWave) { self.preview = preview }
    var axisRoom: CGFloat { 12 }
    var tapCloses: Bool { true }
    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { nil }

    func titles(_ p: FaceParams) -> (String, String) {
        ("Resampling · Test wave", p.text("ss.rate") + "  ·  " + String(format: "%.1f bit", p.value("ss.bits")))
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        switch index {
        case 1:
            return FaceHUD(title: "Drive", power: "ss.drv.on", chip: "ss.drv.mode",
                           controls: [FaceCtl("ss.drv.drive", "Drive", .ring), FaceCtl("ss.drv.tone", "Tone", .ring),
                                      FaceCtl("ss.drv.bias", "Bias", .ring)],
                           more: [FaceCtl("ss.input", "Input", .ring), FaceCtl("ss.output", "Output", .ring),
                                  FaceCtl("ss.mix", "Mix", .slider), FaceCtl("ss.noise", "Noise", .ring)],
                           foot: [.toggle("ss.drv.comp", "Comp."), .toggle("ss.noise.on", "Noise"), .toggle("ss.match", "Match")])
        case 2:
            return FaceHUD(title: "Filters",
                           controls: [FaceCtl("ss.pre.freq", "Pre freq", .ring), FaceCtl("ss.pre.res", "Pre res", .ring),
                                      FaceCtl("ss.post.freq", "Post freq", .ring), FaceCtl("ss.post.res", "Post res", .ring)],
                           foot: [.toggle("ss.pre.on", "Pre"), .menu("ss.pre.mode"), .menu("ss.pre.slope"),
                                  .toggle("ss.post.on", "Post"), .menu("ss.post.mode"), .menu("ss.post.slope")])
        default:
            return FaceHUD(title: "Bit depth",
                           controls: [FaceCtl("ss.rate", "Rate", .ring), FaceCtl("ss.bits", "Bits", .ring),
                                      FaceCtl("ss.jitter", "Jitter", .ring)],
                           more: [FaceCtl("ss.aastr", "AA strength", .ring), FaceCtl("ss.shape", "Noise shape", .ring)],
                           foot: [.toggle("ss.rs.on", "Rate"), .toggle("ss.bc.on", "Bits"), .toggle("ss.aa", "Anti-alias")])
        }
    }

    func settings(_ hud: Int?, _ p: FaceParams) -> [String] {
        // All remaining choices and switches; no fake or disconnected controls.
        ["ss.order", "ss.quality", "ss.recon", "ss.interp", "ss.clock", "ss.quant",
         "ss.dither", "ss.bclink", "ss.noise.color"]
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g, FaceTone.graph)
        FaceGrid.draw(&s, g, columns: 16, rows: 8, k: k)
        let w = preview(p)
        let n = min(w.input.count, w.output.count)
        let plot = g.insetBy(dx: 0, dy: g.height * 0.08)
        let y: (Float) -> CGFloat = { v in plot.midY - CGFloat(v.isFinite ? max(-1, min(1, v)) : 0) * plot.height / 2 }
        guard n > 2 else { return [] }
        let x: (Int) -> CGFloat = { i in g.minX + CGFloat(i) * g.width / CGFloat(n - 1) }
        let clean = (0..<n).map { CGPoint(x: x($0), y: y(w.input[$0])) }
        let output = (0..<n).map { CGPoint(x: x($0), y: y(w.output[$0])) }
        s.lines(DriveFace.dashes(clean, k: k), 1.1 * k, FaceTone.ink3.alpha(0.85))
        // Draw the discrete engine samples as steps only when its interpolation is actually HOLD.
        var shaped = output
        if p.on("ss.rs.on"), p.value("ss.interp") < 0.5 {
            shaped = [output[0]]
            shaped.reserveCapacity(n * 2)
            for i in 1..<n {
                shaped.append(CGPoint(x: output[i].x, y: output[i-1].y))
                shaped.append(output[i])
            }
        }
        s.band(output.map { DrawStripPoint(x: $0.x, top: min($0.y, plot.midY), bottom: max($0.y, plot.midY)) },
               accent.alpha(0.10), clip: g)
        s.line(shaped, 2.2 * k, accent, round: true, clip: g)

        // Separate positions along the wave, so picking each panel remains possible even with
        // an extreme filter, zero mix or silence. Prefer its highest and lowest actual samples.
        let third = max(1, n / 3)
        let riseIndex = (0..<max(1, third - 1)).max { i, j in
            output[i].y - output[i+1].y < output[j].y - output[j+1].y
        } ?? 0
        let rise = output[riseIndex]
        let top = output[third..<min(n, 2 * third)].min { $0.y < $1.y } ?? output[third]
        let low = output[min(n - 1, 2 * third)..<n].max { $0.y < $1.y } ?? output[n - 1]
        return [FaceNode(at: top, hud: 0, dragY: "ss.bits", spanY: 240),
                FaceNode(at: rise, hud: 1, dragY: "ss.drv.drive", spanY: 240),
                FaceNode(at: low, hud: 2, dragY: "ss.post.freq", spanY: 240)]
    }
}
