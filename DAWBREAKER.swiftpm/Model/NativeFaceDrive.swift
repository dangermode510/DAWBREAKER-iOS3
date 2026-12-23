// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: drive and bits
//
// DISTORTION and OVERDRIVE draw their clipper's transfer curve (input across, output up) over the
// dashed straight line of a clean signal. PHASE DISTORTION, DISTORTION PLUS and BITCRUSHER draw a
// test wave (dashed) and the same wave through the plug-in (its warp, its clipper, its bits and
// sample rate). Every curve comes from the plug-in's own code through `DriveMaths`; the face only
// lays it out. Points on the curve drag the main setting and open the HUD.

/// The plug-ins' own shapers, handed in by the app (UI/NativeFaceView.swift) so this file needs
/// none of the engine.
struct DriveMaths {
    /// DISTORTION and OVERDRIVE: the output (−1…1 of full scale) for an input `x` (−1…1 of the
    /// face's input span) at the face's values.
    var transfer: (_ face: String, _ p: FaceParams, _ x: Float) -> Float
    /// PHASE DISTORTION, DISTORTION PLUS, BITCRUSHER: `wave` (samples at `rate` Hz) through the
    /// plug-in's stage at the face's values.
    var process: (_ face: String, _ p: FaceParams, _ wave: [Float], _ rate: Double) -> [Float]
}

final class DriveFace: FaceDesign {
    enum Kind { case transfer, wave }

    let name: String
    let accent: FaceInk
    let kind: Kind
    let title: String
    let maths: DriveMaths
    let card: FaceHUD
    /// What the points drag up and down: the lower and upper point on a transfer curve, every
    /// point on a wave.
    let dragLow: String
    let dragHigh: String
    let readout: (FaceParams) -> String

    init(_ name: String, _ accent: FaceInk, kind: Kind, title: String, maths: DriveMaths, hud: FaceHUD,
         dragLow: String, dragHigh: String? = nil, readout: @escaping (FaceParams) -> String) {
        self.name = name
        self.accent = accent
        self.kind = kind
        self.title = title
        self.maths = maths
        self.card = hud
        self.dragLow = dragLow
        self.dragHigh = dragHigh ?? dragLow
        self.readout = readout
    }

    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 12 }

    func titles(_ p: FaceParams) -> (String, String) { (title, readout(p)) }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD { card }

    // The test wave: a fundamental and two partials, 2.3 cycles across the display, at 110 Hz
    // and 48 kHz, so a sample rate or bit depth the plug-in reduces shows as steps.
    static let waveRate = 48_000.0
    static let waveSamples = 1_000
    static let testWave: [Float] = (0..<waveSamples).map(testSample)
    private static func testSample(_ i: Int) -> Float {
        let t: Double = Double(i) / waveRate * 2 * Double.pi * 110 + 0.35
        let a: Double = 0.62 * sin(t), b: Double = 0.2 * sin(2 * t + 0.9), c: Double = 0.09 * sin(3 * t + 2.1)
        return Float(a + b + c)
    }

    /// Transfer curves are drawn at this many inputs across.
    static let transferSteps = 161

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g, FaceTone.graph)
        let full = [DrawStripPoint(x: g.minX, top: g.minY, bottom: g.maxY), DrawStripPoint(x: g.maxX, top: g.minY, bottom: g.maxY)]
        s.fadeBand(full, accent, from: 0.06, to: 0, y0: g.minY, y1: g.maxY, x0: g.minX, x1: g.maxX, slices: 8)
        FaceGrid.draw(&s, g, columns: 16, rows: 8, k: k)
        let plot = g.insetBy(dx: 0, dy: g.height * 0.08)
        let y: (Float) -> CGFloat = { v in plot.midY - CGFloat(max(-1.1, min(1.1, v))) * plot.height / 2 }

        let clean: [CGPoint], shaped: [CGPoint]
        switch kind {
        case .transfer:
            let n = Self.transferSteps
            let xs = (0..<n).map { Float($0) / Float(n - 1) * 2 - 1 }
            let at: (Float) -> CGFloat = { x in g.minX + CGFloat((x + 1) / 2) * g.width }
            clean = [CGPoint(x: g.minX, y: y(-1)), CGPoint(x: g.maxX, y: y(1))]
            shaped = xs.map { CGPoint(x: at($0), y: y(maths.transfer(name, p, $0))) }
        case .wave:
            let w = Self.testWave
            let out = maths.process(name, p, w, Self.waveRate)
            let at: (Int) -> CGFloat = { i in g.minX + g.width * CGFloat(i) / CGFloat(w.count - 1) }
            clean = w.indices.map { CGPoint(x: at($0), y: y(w[$0])) }
            shaped = out.indices.map { CGPoint(x: at($0), y: y(out[$0])) }
        }

        // The clean signal dashed, the shaped one in the face's colour with a glow under it.
        s.lines(Self.dashes(clean, k: k), 1.1 * k, FaceTone.ink3.alpha(0.75))
        let area = shaped.map { DrawStripPoint(x: $0.x, top: $0.y, bottom: g.maxY) }
        s.fadeBand(area, accent, from: 0.28, to: 0.0, y0: g.minY, y1: g.maxY, x0: g.minX, x1: g.maxX, slices: 12)
        s.line(shaped, 2.2 * k, accent, round: true, clip: g)

        return points(shaped, g)
    }

    /// The points on the curve: on a transfer curve one low and one high (lower: drive, upper:
    /// output); on a wave, one on its rise, one at its top, one at its lowest.
    private func points(_ shaped: [CGPoint], _ g: CGRect) -> [FaceNode] {
        guard shaped.count > 2 else { return [] }
        switch kind {
        case .transfer:
            let lo = shaped[Int(Double(shaped.count - 1) * 0.325)], hi = shaped[Int(Double(shaped.count - 1) * 0.65)]
            return [FaceNode(at: lo, hud: 0, dragY: dragLow), FaceNode(at: hi, hud: 0, dragY: dragHigh)]
        case .wave:
            let n = shaped.count
            let half = n / 2
            let top = shaped[(half / 3)..<(n * 3 / 4)].min { $0.y < $1.y } ?? shaped[half]
            let low = shaped[half..<n].max { $0.y < $1.y } ?? shaped[n - 1]
            let rise = shaped[n / 4]
            return [FaceNode(at: rise, hud: 0, dragY: dragLow), FaceNode(at: top, hud: 0, dragY: dragLow),
                    FaceNode(at: low, hud: 0, dragY: dragLow)]
        }
    }

    /// A line cut into dashes about 5 long with 4 between, along its length.
    static func dashes(_ pts: [CGPoint], k: CGFloat) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], cur: [CGPoint] = []
        var run: CGFloat = 0, drawing = true
        let on = 5 * k, off = 4 * k
        guard var last = pts.first else { return [] }
        cur = [last]
        for q in pts.dropFirst() {
            var from = last
            var left = hypot(q.x - from.x, q.y - from.y)
            while left > 0 {
                let need = (drawing ? on : off) - run
                if left < need {
                    run += left; left = 0
                    if drawing { cur.append(q) }
                } else {
                    let t = need / hypot(q.x - from.x, q.y - from.y)
                    let m = CGPoint(x: from.x + (q.x - from.x) * t, y: from.y + (q.y - from.y) * t)
                    if drawing { cur.append(m); out.append(cur); cur = [] } else { cur = [m] }
                    drawing.toggle(); run = 0
                    left -= need; from = m
                }
            }
            last = q
        }
        if drawing, cur.count > 1 { out.append(cur) }
        return out
    }
}

enum DriveFaces {
    static let names = ["DISTORTION", "OVERDRIVE", "PHASE DISTORTION", "DISTORTION PLUS", "BITCRUSHER"]

    static func make(_ name: String, maths: DriveMaths) -> DriveFace? {
        let orange = FaceInk.rgb(255, 128, 32), gold = FaceInk.rgb(255, 196, 26), rose = FaceInk.rgb(255, 64, 96)
        switch name {
        case "DISTORTION":
            return DriveFace(name, orange, kind: .transfer, title: "Transfer", maths: maths,
                             hud: FaceHUD(title: "Drive", chip: "dist.mode",
                                          controls: [FaceCtl("dist.drive", "Drive", .ring), FaceCtl("dist.tone", "Tone", .ring),
                                                     FaceCtl("dist.lowcut", "Low cut", .ring)],
                                          more: [FaceCtl("dist.highcut", "High cut", .ring), FaceCtl("dist.bias", "Bias", .ring),
                                                 FaceCtl("dist.output", "Output", .ring)],
                                          foot: [.toggle("dist.in", "Effect in")]),
                             dragLow: "dist.drive", dragHigh: "dist.output", readout: { "Drive\t" + $0.text("dist.drive") })
        case "OVERDRIVE":
            return DriveFace(name, gold, kind: .transfer, title: "Transfer", maths: maths,
                             hud: FaceHUD(title: "Drive", chip: "over.circuit",
                                          controls: [FaceCtl("over.drive", "Drive", .ring), FaceCtl("over.tone", "Tone", .ring),
                                                     FaceCtl("over.level", "Level", .slider), FaceCtl("over.mix", "Mix", .slider)]),
                             dragLow: "over.drive", dragHigh: "over.level", readout: { "Drive\t" + $0.text("over.drive") })
        case "PHASE DISTORTION":
            return DriveFace(name, rose, kind: .wave, title: "Phase warp", maths: maths,
                             hud: FaceHUD(title: "Phase warp",
                                          controls: [FaceCtl("studiophase.drive", "Drive", .ring), FaceCtl("studiophase.warp", "Warp", .ring),
                                                     FaceCtl("studiophase.mix", "Mix", .slider), FaceCtl("studiophase.output", "Output", .slider)]),
                             dragLow: "studiophase.warp", readout: { "Drive\t" + $0.text("studiophase.drive") })
        case "DISTORTION PLUS":
            return DriveFace(name, rose, kind: .wave, title: "Resolution", maths: maths,
                             hud: FaceHUD(title: "Bit depth", chip: "dd.mode",
                                          controls: [FaceCtl("dd.drive", "Drive", .ring), FaceCtl("dd.clip", "Clip", .ring),
                                                     FaceCtl("dd.bits", "Bits", .ring)],
                                          more: [FaceCtl("dd.rate", "Rate", .ring), FaceCtl("dd.tone", "Tone", .ring),
                                                 FaceCtl("dd.output", "Output", .ring)]),
                             dragLow: "dd.drive", readout: { bits($0, "dd.bits") })
        case "BITCRUSHER":
            return DriveFace(name, orange, kind: .wave, title: "Resolution", maths: maths,
                             hud: FaceHUD(title: "Bit depth", chip: "crush.mode",
                                          controls: [FaceCtl("crush.bits", "Bits", .ring), FaceCtl("crush.rate", "Rate", .ring),
                                                     FaceCtl("crush.drive", "Drive", .ring), FaceCtl("crush.lowpass", "Low pass", .ring)],
                                          more: [FaceCtl("crush.mix", "Mix", .slider)],
                                          foot: [.toggle("crush.antialias", "Anti-alias")]),
                             dragLow: "crush.bits", readout: { bits($0, "crush.bits") })
        default:
            return nil
        }
    }

    /// "4 bit": the bit depth as a whole number.
    static func bits(_ p: FaceParams, _ id: String) -> String { "\(Int(p.value(id).rounded())) bit" }
}
