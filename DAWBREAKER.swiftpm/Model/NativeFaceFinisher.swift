// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native face: FINISHER
//
// FINISHER is a whole mastering chain, so its face switches sections from the title row:
// Dynamics, Exciter and Imager as band columns at their own crossovers (BandFace; the Imager's
// with the live vectorscope of the output under them), Maximizer as
// the last seconds of the sound under the ceiling (DynamicsFace), Assist as the tone curve over
// the spectrum. A loudness meter stands at the right in every section.

final class FinisherFace: FaceDesign, FaceFed {
    let name = "FINISHER"
    let accent = FaceInk.rgb(242, 204, 89)
    let tabs = ["Dynamics", "Exciter", "Imager", "Maximizer", "Assist"]
    private(set) var tab = 0
    private let dynamics = BandFace("FINISHER", BandFace.inks[1], kind: .finisherDynamics)
    private let exciter = BandFace("FINISHER", BandFace.inks[1], kind: .finisherExciter)
    private let imager = BandFace("FINISHER", BandFace.inks[1], kind: .finisherImager)
    private let maximizer: DynamicsFace
    var feed: FaceFeed? {
        didSet {
            for f in [dynamics, exciter, imager] { f.feed = feed }
            maximizer.history = feed?.history
        }
    }
    /// HUD numbers: section × `stride` + the section's own.
    static let stride = 16

    /// The Imager's band columns take this share of the display; the vectorscope the rest.
    static let imagerBands: CGFloat = 0.42

    static let eqHz: [Double] = [60, 150, 400, 2500, 6000, 12_000]
    static let eqNames = ["Sub", "Low", "Low mid", "Presence", "Bite", "Air"]

    init() {
        let hud = FaceHUD(title: "Maximizer", power: "finisher.max.on", chip: "finisher.max.mode",
                          controls: [FaceCtl("finisher.gain", "Loudness", .slider), FaceCtl("finisher.ceiling", "Ceiling", .slider),
                                     FaceCtl("finisher.max.char", "Character", .ring), FaceCtl("finisher.max.transient", "Transient", .ring)],
                          more: [FaceCtl("finisher.max.ind.transient", "Ind. transient", .ring), FaceCtl("finisher.max.ind.sustain", "Ind. sustain", .ring),
                                 FaceCtl("finisher.lufs", "Target", .ring), FaceCtl("finisher.input", "Input", .ring),
                                 FaceCtl("finisher.output", "Output", .slider)],
                          foot: [.toggle("finisher.max.tp", "True peak"), .toggle("finisher.lock", "Target lock"),
                                 .toggle("finisher.max.ind.link", "Link"), .toggle("finisher.gainmatch", "Gain match"),
                                 .toggle("finisher.on", "Finisher")])
        maximizer = DynamicsFace("FINISHER", FaceInk.rgb(242, 204, 89), title: "",
                                 wave: .compress,
                                 level: .line(label: "Ceiling", db: { $0.value("finisher.ceiling") }, drag: "finisher.ceiling", invert: false),
                                 fixedGain: { $0.value("finisher.input") + $0.value("finisher.gain") }, huds: [hud])
    }

    func selectTab(_ i: Int) { tab = min(max(i, 0), tabs.count - 1) }

    /// The section names on the title row, the bands' names on a row under them.
    var titleRoom: CGFloat { 66 }
    /// The readout ends left of the tone scale and the loudness column.
    var readoutInset: CGFloat { 17 + 70 + 40 }
    var axisRoom: CGFloat { 33 }

    /// Each section's own switch, in tab order. Dynamics, Exciter and Imager start off.
    static let sectionSwitch = ["finisher.dyn.on", "finisher.exc.on", "finisher.img.on", "finisher.max.on", "finisher.assist.on"]

    /// Band `b`'s own switch in the shown section (nil: Maximizer and Assist have none).
    private func bandSwitch(_ b: Int) -> String? {
        switch tab {
        case 0: return "finisher.dyn.on\(b + 1)"
        case 1: return "finisher.exc.on\(b + 1)"
        case 2: return "finisher.img.on\(b + 1)"
        default: return nil
        }
    }

    func titles(_ p: FaceParams) -> (String, String) {
        // A section that is off says so where its readout goes; its switch is in every HUD.
        if !p.on(Self.sectionSwitch[tab]) { return ("", tabs[tab] + "\tOff") }
        guard tab == 4 else { return ("", "") }
        if let note = feed?.note, p.value("finisher.target") >= 3.5 { return ("", "Reference\t" + note) }
        return ("", "Target\t" + NativeFaceEngine.shown(p.text("finisher.target")))
    }

    private var section: FaceDesign? {
        switch tab {
        case 0: return dynamics
        case 1: return exciter
        case 2: return imager
        case 3: return maximizer
        default: return nil
        }
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        let s = index / Self.stride, local = index % Self.stride
        switch s {
        case 0: return dynamics.hud(local, p)
        case 1: return exciter.hud(local, p)
        case 2: return imager.hud(local, p)
        case 3: return maximizer.hud(0, p)
        default:
            let i = min(max(local, 0), 5)
            return FaceHUD(title: Self.eqNames[i], chip: "finisher.character",
                           controls: [FaceCtl("finisher.eq\(i + 1)", "Gain", .ring), FaceCtl("finisher.eqamount", "Amount", .ring),
                                      FaceCtl("finisher.glue", "Glue", .ring), FaceCtl("finisher.width", "Width", .ring)],
                           foot: [.toggle("finisher.assist.on", "Assist"), .toggle("finisher.analyze", "Listen"), .menu("finisher.target")])
        }
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let meter = CGRect(x: g.maxX - 58 * k, y: g.minY - 22 * k, width: 58 * k, height: g.height + 22 * k)
        let inner = CGRect(x: g.minX, y: g.minY, width: g.width - 70 * k, height: g.height)
        let base = tab * Self.stride
        var nodes: [FaceNode]
        if tab == 2 {
            // Imager: the bands' widths over the spectrum on top, the live vectorscope of the
            // output under them (its crossover labels between the two).
            let bands = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: (inner.height * Self.imagerBands).rounded())
            nodes = imager.draw(&s, graph: bands, k: k, p: p, picked: picked)
            let top = bands.maxY + 30 * k
            s.scope = CGRect(x: inner.minX, y: top, width: inner.width, height: max(0, inner.maxY + 22 * k - top))
        } else if let sec = section {
            nodes = sec.draw(&s, graph: inner, k: k, p: p, picked: picked)
        } else {
            nodes = drawTone(&s, inner, k: k, p: p)
        }
        // Points of a section (or band) that is off are drawn dim: they still open its HUD.
        let sectionOn = p.on(Self.sectionSwitch[tab])
        nodes = nodes.map { n in
            var m = n
            let band = bandSwitch(n.hud % 4)
            m.dim = n.dim || !sectionOn || band.map { !p.on($0) } ?? false
            m.hud += base
            return m
        }
        drawLoudness(&s, meter, k: k)
        return nodes
    }

    /// Assist: the tone curve (the six TONE bands scaled by EQ AMOUNT) over the spectrum.
    private func drawTone(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let plot = CGRect(x: g.minX, y: g.minY, width: g.width - 40 * k, height: g.height)
        let fx = FaceFrequency(plot: plot)
        let level = FaceLevel(plot: plot, top: 12, bottom: -12)
        s.fill(g, FaceTone.graph)
        SpectrumFace.grid(&s, fx, level, k: k, step: 6)
        FaceAnalyzer.draw(&s, feed?.spectrum, fx, FaceLevel(plot: plot, top: 0, bottom: -72), k: k)
        let amount = p.value("finisher.eqamount") / 100
        let gains = (1...6).map { p.value("finisher.eq\($0)") * amount }
        var pts = [CGPoint(x: plot.minX, y: level.y(gains[0]))]
        for (i, f) in Self.eqHz.enumerated() { pts.append(CGPoint(x: fx.x(f), y: level.y(gains[i]))) }
        pts.append(CGPoint(x: plot.maxX, y: level.y(gains[5])))
        let line = FaceGeometry.smooth(pts, per: 10)
        let zero = level.y(0)
        s.band(line.map { DrawStripPoint(x: $0.x, top: min($0.y, zero), bottom: max($0.y, zero)) }, accent.alpha(0.2), clip: plot)
        s.line([CGPoint(x: plot.minX, y: zero), CGPoint(x: plot.maxX, y: zero)], max(0.8, 1 * k), FaceTone.ink2.alpha(0.5), round: false)
        s.line(line, 2.2 * k, accent, round: true, clip: plot)
        return Self.eqHz.indices.map { i in
            FaceNode(at: pts[i + 1], hud: i, dragY: "finisher.eq\(i + 1)", spanY: level.perDB * 18 / k)
        }
    }

    /// The loudness column: momentary LUFS as a number and a bar, the output peak under it.
    private func drawLoudness(_ s: inout FaceScene, _ r: CGRect, k: CGFloat) {
        let m = feed?.meters ?? []
        let lufs = m.count > 1 ? Double(m[0]) : -120, peak = m.count > 1 ? Double(m[1]) : -120
        s.text("LUFS", CGPoint(x: r.midX, y: r.minY + 6 * k), 12 * k, .regular, FaceTone.ink2, .center)
        s.text(lufs > -70 ? FaceReadout.number(lufs) : "−∞", CGPoint(x: r.midX, y: r.minY + 30 * k), 20 * k, .bold, FaceTone.ink, .center)
        let bars = CGRect(x: r.midX - 9 * k, y: r.minY + 44 * k, width: 18 * k, height: r.maxY - r.minY - 44 * k)
        let t = CGFloat(min(max((lufs + 48) / 48, 0), 1)), tp = CGFloat(min(max((peak + 48) / 48, 0), 1))
        for (i, v) in [(0, t), (1, tp)] {
            let col = CGRect(x: bars.minX + CGFloat(i) * 11 * k, y: bars.minY, width: 7 * k, height: bars.height)
            // Segments, lit from the foot.
            var lit: [CGRect] = [], dark: [CGRect] = [], warm: [CGRect] = []
            let seg = 4 * k
            var y = col.maxY - seg
            while y > col.minY {
                let cell = CGRect(x: col.minX, y: y + 0.6 * k, width: col.width, height: seg - 1.2 * k)
                let on = (col.maxY - y) / col.height <= v
                if !on { dark.append(cell) } else if (col.maxY - y) / col.height > 0.86 { warm.append(cell) } else { lit.append(cell) }
                y -= seg
            }
            var d = DrawLayer(FaceTone.track.alpha(0.3)); d.rects = dark; s.shapes.add(d)
            var l = DrawLayer(FaceInk.rgb(1, 200, 110)); l.rects = lit; s.shapes.add(l)
            var w = DrawLayer(FaceInk.rgb(254, 194, 0)); w.rects = warm; s.shapes.add(w)
        }
        s.text(peak > -70 ? FaceReadout.db(peak) : "−∞ dB", CGPoint(x: r.midX, y: r.maxY + 21 * k), 12 * k, .regular, FaceTone.ink2, .center)
    }

    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { nil }
}

extension FaceReadout {
    /// "−12.8".
    static func number(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: "-", with: "−") }
}
