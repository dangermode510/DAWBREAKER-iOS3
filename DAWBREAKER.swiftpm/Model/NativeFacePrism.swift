// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PRISM EQ's native face
//
// One graph fills the face: 20 Hz … 20 kHz across, the display range (±12 dB unless the song's
// patch says otherwise) in gold up the right edge, the output meter beside it. The gray
// analyzer has its own independent dBFS scale on the left (90 dB by default). Each band in use is a
// point in its own colour with its own curve filled from 0 dB; the whole EQ is the gold line over
// them, and the measured spectrum is grey behind. A double tap on the graph adds a band there, a
// drag moves a band's frequency and gain, a tap on the graph away from the points puts the card
// away. The picked band's card sits under the graph: Frequency, Gain (Slope on a cut) and Q
// rings, Dynamic and Spectral switches and the stereo placement; with Dynamic or Spectral on it
// widens to the left with Threshold (a live detector meter and slider), Range, Attack and
// Release, and, for Spectral, the density slider. The footer offers direct dropdowns for the EQ-wide and picked-band settings,
// and a centered Instances tab opens the project's PRISM EQ overview. The meter opens the Output card (output gain, gain scale, pan, polarity, auto gain).
//
// Values come through `FaceParams` under PRISM EQ's ids (prismeq.<band>.freq; the face-only ones in
// Stock/PrismEQStock.swift, `PrismFaceSpecs`). The curves are the plug-in's own sums and the
// spectrum its own analyzer, handed in by the app (UI/PrismNativeFace.swift).

/// What the face takes from the plug-in: its band sums and its live readings.
struct PrismFaceMaths {
    /// The same saved ranges offered by the plug-in's options menu.
    let eqRanges: [Double]
    let analyzerBottoms: [Double]
    /// Band `slot`'s response (dB) at each frequency, at the gain the patch gives it (× SCALE),
    /// plus `extraDB` (a dynamic band's range or its movement now).
    var band: (_ slot: Int, _ extraDB: Double, _ hz: [Double]) -> [Double]
    /// The latest measurement; nil while the plug-in hasn't run.
    var live: () -> PrismFaceReading?
    var collisions: () -> [Bool] = { [] }
}

/// The plug-in's analyzer and movement as the face draws them.
struct PrismFaceReading {
    /// Spectra (dBFS) on `PrismFace.grid`: before the EQ and after it.
    var pre: [Float]
    var post: [Float]
    /// Each band's dynamic movement now (dB), by slot.
    var moves: [Double]
    /// The output's peak now (dBFS) and the peak held over the last second and a half.
    var peak: Double
    var held: Double
    /// The detector (not the analyzer or the output meter), by EQ band slot.
    var detectorLevels: [Double] = []
    /// Signed combined movement of the real spectral stage, on the face frequency grid. Empty
    /// when the stage is not running. Its per-band maximum in moves is NOT a broadband EQ curve.
    var spectralMove: [Double] = []
    var rawPre: [Float] = []
    var rawPost: [Float] = []
    var fresh = false
    var revision: UInt64 = 0
}

final class PrismFace: FaceDesign {
    let name = "PRISM EQ"
    /// The sum curve's gold; each card takes its band's colour.
    let accent = FaceInk.rgb(255, 214, 10)
    let maths: PrismFaceMaths
    static let bands = 24
    static let outputHUD = 100

    /// The analyzer's points, evenly in octaves from 20 Hz to 20 kHz.
    static let points = 240
    static let grid: [Double] = (0..<points).map { 20 * pow(1000, Double($0) / Double(points - 1)) }

    /// Band colours in the order bands are made (the mock-up's: green, blue, red, purple, cyan,
    /// orange…), the same set as the other EQ faces.
    static let inks = SpectrumFace.bandInks

    /// The scale the graph was last drawn at (taps are read at it).
    private var k: CGFloat = 1
    /// Set by the slot's real power state before the scene is drawn.
    var slotOn = true

    init(maths: PrismFaceMaths) { self.maths = maths }

    static func id(_ slot: Int, _ field: String) -> String { "prismeq.\(slot + 1).\(field)" }
    static func ink(_ slot: Int) -> FaceInk { inks[slot % inks.count] }

    var titleRoom: CGFloat { 20 }
    var axisRoom: CGFloat { 33 }
    var tapCloses: Bool { true }

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    /// The bands in use.
    func used(_ p: FaceParams) -> [Int] { (0..<Self.bands).filter { p.on(Self.id($0, "used")) } }

    /// Shape index → what the band offers (PrismShape order: bell, low shelf, high shelf, low cut,
    /// high cut, notch, band pass, tilt, flat tilt, all pass).
    static func hasGain(_ shape: Int) -> Bool { [0, 1, 2, 7, 8].contains(shape) }
    static func hasSlope(_ shape: Int) -> Bool { shape == 3 || shape == 4 }
    static func hasQ(_ shape: Int) -> Bool { shape != 8 }

    // MARK: Cards

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        if index == Self.outputHUD {
            return FaceHUD(title: "Output",
                           controls: [FaceCtl("prismeq.output", "Gain", .ring), FaceCtl("prismeq.scale", "Scale", .ring),
                                      FaceCtl("prismeq.pan", "Pan", .ring)],
                           foot: [.toggle("prismeq.autogain", "Auto gain"), .toggle("prismeq.invert", "Polarity")])
        }
        let b = min(max(index, 0), Self.bands - 1)
        let id = { (f: String) in Self.id(b, f) }
        let shape = Int(p.value(id("shape")).rounded())
        var controls = [FaceCtl(id("freq"), "Frequency", .ring)]
        if Self.hasGain(shape) { controls.append(FaceCtl(id("gain"), "Gain", .ring)) }
        if Self.hasSlope(shape) { controls.append(FaceCtl(id("slope"), "Slope", .ring)) }
        if Self.hasQ(shape) { controls.append(FaceCtl(id("q"), "Q", .ring)) }
        var foot: [FaceFoot] = []
        var side: FaceSide?
        if Self.hasGain(shape) {
            foot = [.toggle(id("dyn"), "Dynamic"), .toggle(id("spec"), "Spectral")]
            let spectral = p.on(id("spec"))
            if spectral { foot.append(.toggle(id("reson"), "Resonance")) }
            let isOpen = p.on(id("dyn")) || spectral
            let levels = isOpen ? maths.live()?.detectorLevels : nil
            let detector = levels.flatMap { $0.indices.contains(b) ? $0[b] : nil } ?? -120
            side = FaceSide(detectorDB: detector, modeMenu: id("free"), title: "Threshold", readout: id("thresh"), level: FaceCtl(id("thresh"), "Threshold", .slider),
                            controls: [FaceCtl(id("range"), "Range", .ring), FaceCtl(id("attack"), "Attack", .ring),
                                       FaceCtl(id("release"), "Release", .ring)],
                            wide: spectral ? FaceCtl(id("dens"), "Spectral density", .slider) : nil,
                            open: p.on(id("dyn")) || spectral)
        }
        foot.append(.menu(id("place")))
        return FaceHUD(title: "Band \(b + 1)", power: id("on"), chip: id("shape"), controls: controls, foot: foot,
                       listen: id("solo"), accent: Self.ink(b), remove: true, side: side)
    }

    /// All of the former Settings submenu's choices, now surfaced directly in the footer.
    /// Keep the IDs here so the footer and regression tests share the same vocabulary.
    static let leadingSettings = ["prismeq.phase", "prismeq.resol", "prismeq.char", "prismeq.analyzer", "prismeq.analyzerrange"]
    static let trailingSettings = ["prismeq.view", "prismeq.autogain", "prismeq.gainq", "prismeq.invert"]

    static func bandSettings(_ band: Int?, shape: Int?) -> [String] {
        guard let b = band, (0..<bands).contains(b), let shape, hasGain(shape) else { return [] }
        return ["key", "auto", "free", "tilt", "reson"].map { id(b, $0) }
    }

    func settings(_ hud: Int?, _ p: FaceParams) -> [String] {
        let shape = hud.flatMap { (0..<Self.bands).contains($0) ? Int(p.value(Self.id($0, "shape")).rounded()) : nil }
        return Self.leadingSettings + Self.trailingSettings + Self.bandSettings(hud, shape: shape)
    }

    /// A filter response glyph in unit coordinates (Y grows down). This vocabulary follows
    /// PrismShape's stable parameter order; the HUD and dropdown use exactly the same paths.
    static func shapeGlyph(_ shape: Int, in rect: CGRect) -> [CGPoint] {
        let pairs: [(CGFloat, CGFloat)]
        switch shape {
        case 0: pairs = [(0,0.72),(0.15,0.72),(0.27,0.61),(0.42,0.24),(0.5,0.15),(0.58,0.24),(0.73,0.61),(0.85,0.72),(1,0.72)] // Bell
        case 1: pairs = [(0,0.15),(0.25,0.15),(0.4,0.24),(0.6,0.63),(0.75,0.72),(1,0.72)] // Low shelf
        case 2: pairs = [(0,0.72),(0.25,0.72),(0.4,0.63),(0.6,0.24),(0.75,0.15),(1,0.15)] // High shelf
        case 3: pairs = [(0,0.96),(0.16,0.87),(0.34,0.56),(0.5,0.27),(0.65,0.18),(1,0.18)] // Low cut
        case 4: pairs = [(0,0.18),(0.35,0.18),(0.5,0.27),(0.66,0.56),(0.84,0.87),(1,0.96)] // High cut
        case 5: pairs = [(0,0.18),(0.3,0.18),(0.42,0.42),(0.5,0.96),(0.58,0.42),(0.7,0.18),(1,0.18)] // Notch
        case 6: pairs = [(0,0.96),(0.17,0.82),(0.33,0.38),(0.42,0.18),(0.58,0.18),(0.67,0.38),(0.83,0.82),(1,0.96)] // Band pass
        case 7: pairs = [(0,0.85),(0.23,0.85),(0.38,0.69),(0.62,0.31),(0.77,0.15),(1,0.15)] // Tilt shelf
        case 8: pairs = [(0,0.87),(1,0.13)] // Flat tilt
        case 9: pairs = [(0,0.5),(1,0.5)] // All pass: flat magnitude
        default: return []
        }
        return pairs.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) }
    }

    // MARK: The graph

    /// Both axes are outside the plot, so their numerical labels never cover the signal.
    /// The existing meter keeps its own position and level mapping on the far right.
    static func plot(_ g: CGRect, k: CGFloat) -> CGRect {
        CGRect(x: g.minX + 44 * k, y: g.minY, width: max(1, g.width - 88 * k), height: g.height)
    }

    private func range(_ p: FaceParams) -> Double {
        let i = Int(p.value("prismeq.view").rounded())
        return maths.eqRanges.indices.contains(i) ? maths.eqRanges[i] : 12
    }

    /// This is a measurement scale, not a gain scale. Changing the selected EQ zoom must
    /// never rescale pre/post samples or the detector, and changing analyzer range must not
    /// move a band, handle, or the 0 dB line.
    private func analyzerLevel(_ p: FaceParams, plot: CGRect) -> FaceLevel {
        let i = Int(p.value("prismeq.analyzerrange").rounded())
        let bottom = maths.analyzerBottoms.indices.contains(i) ? maths.analyzerBottoms[i] : -90
        return FaceLevel(plot: plot, top: 0, bottom: bottom)
    }

    /// Integer dB marks, with fewer ticks in a short collapsed/phone display if needed.
    private func gainStep(_ r: Double, plot: CGRect, k: CGFloat) -> Double {
        let step = r == 3 ? 1.0 : r == 6 ? 2.0 : r == 30 ? 10.0 : r / 4
        return plot.height / CGFloat(2 * r / step) >= 16 * k ? step : r
    }

    private func drawAnalyzerAxis(_ s: inout FaceScene, level: FaceLevel, k: CGFloat) {
        let plot = level.plot
        let ticks = plot.height >= 112 * k ? 6 : 3
        let ink = FaceTone.ink2
        s.text("dBFS", CGPoint(x: plot.minX - 8 * k, y: plot.minY - 5 * k), 10 * k, .medium, ink, .right)
        var marks: [[CGPoint]] = []
        for i in 0...ticks {
            let db = level.bottom * Double(i) / Double(ticks)
            let y = level.y(db)
            let label = i == 0 ? "0" : String(format: "−%.0f", -db)
            s.text(label, CGPoint(x: plot.minX - 8 * k, y: y + 4.5 * k), 12 * k, .regular, ink, .right)
            marks.append([CGPoint(x: plot.minX - 4 * k, y: y), CGPoint(x: plot.minX, y: y)])
        }
        s.lines(marks, max(0.5, 0.7 * k), ink.alpha(0.65))
    }

    func tapHUD(at pt: CGPoint, graph: CGRect, p: FaceParams) -> Int? {
        pt.x > Self.plot(graph, k: k).maxX ? Self.outputHUD : nil
    }

    func add(at pt: CGPoint, graph: CGRect, p: FaceParams) -> [String: Double]? {
        let plot = Self.plot(graph, k: k)
        guard plot.contains(pt), used(p).count < Self.bands else { return nil }
        let r = range(p)
        let level = FaceLevel(plot: plot, top: r, bottom: -r)
        let db = r - Double((pt.y - plot.minY) / level.perDB)
        return ["hz": FaceFrequency(plot: plot).hz(pt.x), "db": (db * 10).rounded() / 10]
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        self.k = k
        let plot = Self.plot(g, k: k)
        let fx = FaceFrequency(plot: plot)
        let r = range(p)
        let level = FaceLevel(plot: plot, top: r, bottom: -r)
        let zero = level.y(0)
        s.fill(g, FaceTone.graph)
        SpectrumFace.grid(&s, fx, level, k: k, step: gainStep(r, plot: plot, k: k), axisInk: accent, signedGain: true)
        s.text("dB", CGPoint(x: plot.maxX + 9 * k, y: plot.minY - 5 * k), 10 * k, .medium, accent)
        let spectrumLevel = analyzerLevel(p, plot: plot)
        drawAnalyzerAxis(&s, level: spectrumLevel, k: k)
        let reading = slotOn ? maths.live() : nil
        let analyzer = Int(p.value("prismeq.analyzer").rounded())
        if let reading, analyzer > 0 { drawAnalyzer(&s, reading, mode: analyzer, fx, level: spectrumLevel, k: k) }
        let clashes = slotOn ? maths.collisions() : []
        if clashes.count == Self.points {
            let width = plot.width / CGFloat(Self.points - 1)
            for i in clashes.indices where clashes[i] {
                let x = plot.minX + CGFloat(i) * width - width / 2
                s.fill(CGRect(x: x, y: plot.minY, width: width, height: plot.height), FaceInk.rgb(246, 48, 46).alpha(0.22), clip: plot)
            }
        }

        let bands = used(p)
        let xs = (0..<150).map { plot.minX + plot.width * CGFloat($0) / 149 }
        let hz = xs.map { fx.hz($0) }
        var sum = [Double](repeating: p.value("prismeq.output"), count: hz.count)
        var liveDelta = [Double](repeating: 0, count: hz.count)
        let pickedBand = picked.flatMap { $0 < bands.count ? bands[$0] : nil }
        for b in bands {
            let on = p.on(Self.id(b, "on"))
            let curve = on ? maths.band(b, 0, hz) : [Double](repeating: 0, count: hz.count)
            if on { for i in sum.indices { sum[i] += curve[i] } }
            let pts = zip(xs, curve).map { CGPoint(x: $0, y: level.y($1)) }
            let lit = b == pickedBand
            let ink = Self.ink(b).mix(FaceTone.graph, on && slotOn ? 0 : 0.6)
            s.band(pts.map { DrawStripPoint(x: $0.x, top: min($0.y, zero), bottom: max($0.y, zero)) }, ink.alpha(lit ? 0.28 : 0.14), clip: plot)
            s.line(pts, (lit ? 1.5 : 0.9) * k, ink.alpha(lit ? 0.95 : 0.7), round: true, clip: plot)
            // A dynamic band: where its range takes it (dashed), and where it is now.
            if on && Self.hasGain(Int(p.value(Self.id(b, "shape")).rounded())) && p.on(Self.id(b, "dyn")) {
                let target = maths.band(b, p.value(Self.id(b, "range")), hz)
                dashed(&s, zip(xs, target).map { CGPoint(x: $0, y: level.y($1)) }, ink.alpha(0.9), k: k, clip: plot)
                if slotOn, !p.on(Self.id(b, "spec")), let m = reading?.moves, b < m.count, abs(m[b]) > 0.05 {
                    // A whole-band dynamic gain is a real filter response. For a spectral band
                    // the reported max movement is not that filter: its per-bin curve goes into
                    // the yellow response once, below, rather than being counted a second time.
                    let now = maths.band(b, m[b], hz)
                    for i in liveDelta.indices { liveDelta[i] += now[i] - curve[i] }
                    s.line(zip(xs, now).map { CGPoint(x: $0, y: level.y($1)) }, 1.2 * k, FaceTone.ink.alpha(0.55), round: true, clip: plot)
                }
            }
        }
        s.line([CGPoint(x: plot.minX, y: zero), CGPoint(x: plot.maxX, y: zero)], max(0.8, 1 * k), FaceTone.ink2.alpha(0.55), round: false)
        let actual = zip(sum, liveDelta).map { $0 + $1 }
        // Evaluate the yellow trace on the analyzer's octave grid when the actual spectral
        // stage is active. Keep the cheaper 150-point static curve and static node anchors.
        let spectralOn = bands.contains { p.on(Self.id($0, "on")) && p.on(Self.id($0, "dyn")) && p.on(Self.id($0, "spec")) }
        let line: [CGPoint]
        if !slotOn {
            line = xs.map { CGPoint(x: $0, y: zero) }
        } else if spectralOn, let moves = reading?.spectralMove, moves.count == Self.points {
            line = Self.grid.enumerated().map { i, f in
                let at = Double(i) * Double(actual.count - 1) / Double(Self.points - 1)
                let j = min(Int(at), actual.count - 2)
                let fraction = at - Double(j)
                let baseline = actual[j] + (actual[j + 1] - actual[j]) * fraction
                return CGPoint(x: fx.x(f), y: level.y(baseline + (moves[i].isFinite ? moves[i] : 0)))
            }
        } else {
            line = zip(xs, actual).map { CGPoint(x: $0, y: level.y($1)) }
        }
        s.line(line, 6 * k, accent.alpha(slotOn ? 0.14 : 0), round: true, clip: plot)
        s.line(line, 2.4 * k, slotOn ? accent : FaceTone.ink3, round: true, clip: plot)
        if let b = pickedBand {
            let x = fx.x(p.value(Self.id(b, "freq")))
            var dashes: [[CGPoint]] = []
            var y = plot.minY
            while y < plot.maxY { dashes.append([CGPoint(x: x, y: y), CGPoint(x: x, y: min(y + 3 * k, plot.maxY))]); y += 6 * k }
            s.lines(dashes, max(0.7, 0.8 * k), Self.ink(b).alpha(0.7))
        }
        drawMeter(&s, g, reading, k: k)

        // A point a band, on the whole EQ's line where the band sits.
        let spanX = fx.span(10, 30_000, k: k), spanY = level.perDB * 72 / k
        let nodes = bands.map { b in
            let f = p.value(Self.id(b, "freq"))
            let shape = Int(p.value(Self.id(b, "shape")).rounded())
            let at = sumAt(f, bands: bands, p: p)
            let y = min(max(level.y(at), plot.minY), plot.maxY)
            return FaceNode(at: CGPoint(x: fx.x(f), y: y), hud: b, dragX: Self.id(b, "freq"),
                            dragY: Self.hasGain(shape) ? Self.id(b, "gain") : nil, spanX: spanX, spanY: spanY,
                            ink: Self.ink(b), dim: !slotOn || !p.on(Self.id(b, "on")))
        }
        // Reuse the node's computed Y; do not recompute every other EQ curve for each arrow.
        for node in nodes where p.on(Self.id(node.hud, "on")) && p.on(Self.id(node.hud, "dyn"))
            && Self.hasGain(Int(p.value(Self.id(node.hud, "shape")).rounded())) {
            drawRangeHandle(&s, node.hud, dotY: node.at.y, fx: fx, level: level, k: k, p: p)
        }
        if let b = pickedBand, p.on(Self.id(b, "on")), p.on(Self.id(b, "dyn")), p.on(Self.id(b, "free")),
           Self.hasGain(Int(p.value(Self.id(b, "shape")).rounded())) {
            drawFreeRange(&s, b, fx: fx, k: k, p: p)
        }
        return nodes
    }

    /// The small band-colour triangle at the dashed range curve's centre frequency. When the
    /// range is zero, separate it from the gain node so the two controls never share a target.
    private func drawRangeHandle(_ s: inout FaceScene, _ b: Int, dotY: CGFloat, fx: FaceFrequency, level: FaceLevel,
                                 k: CGFloat, p: FaceParams) {
        let plot = fx.plot, id = Self.id(b, "range"), f = p.value(Self.id(b, "freq"))
        let initial = p.value(id)
        guard p.has(id), let gain = maths.band(b, initial, [f]).first else { return }
        let x = min(max(fx.x(f), plot.minX + 8 * k), plot.maxX - 8 * k)
        let direction: CGFloat = initial > 0 ? -1 : 1
        let target = level.y(gain)
        var y = min(max(target, plot.minY + 9 * k), plot.maxY - 9 * k)
        if abs(y - dotY) < 24 * k {
            let preferred = dotY + direction * 24 * k
            y = min(max(preferred, plot.minY + 9 * k), plot.maxY - 9 * k)
            if abs(y - dotY) < 18 * k { y = min(max(dotY - direction * 24 * k, plot.minY + 9 * k), plot.maxY - 9 * k) }
        }
        let ink = Self.ink(b), at = CGPoint(x: x, y: y)
        let base = y - direction * 5 * k, tip = y + direction * 6 * k
        s.band([DrawStripPoint(x: x - 6 * k, top: base, bottom: base),
                DrawStripPoint(x: x, top: min(base, tip), bottom: max(base, tip)),
                DrawStripPoint(x: x + 6 * k, top: base, bottom: base)], ink, clip: plot)
        let limit = p.range(id), perDB = max(Double(level.perDB), 0.001)
        let maximum = p.on(Self.id(b, "reson")) ? min(limit.upperBound, 0) : limit.upperBound
        s.graphHandles.append(FaceGraphHandle(area: CGRect(x: x - 19 * k, y: y - 15 * k, width: 38 * k, height: 30 * k),
            at: at, band: b, parameter: id, change: { delta in
                [.setValue(id, min(max(initial - Double(delta.y) / perDB, limit.lowerBound), maximum))]
            }))
    }

    /// The selected band's independent detector passband. Handles edit the cutoffs, and the
    /// centre moves both by the same number of octaves (keeping bandwidth, not a fixed Hz gap).
    private func drawFreeRange(_ s: inout FaceScene, _ b: Int, fx: FaceFrequency, k: CGFloat, p: FaceParams) {
        let lowID = Self.id(b, "low"), highID = Self.id(b, "high")
        guard p.has(lowID), p.has(highID) else { return }
        let lo = p.value(lowID), hi = p.value(highID), plot = fx.plot
        let bounds = p.range(lowID), ratio = 1.1
        let x0 = min(max(fx.x(lo), plot.minX + 5 * k), plot.maxX - 5 * k)
        let x1 = min(max(fx.x(hi), x0), plot.maxX - 5 * k)
        let y = plot.maxY - 26 * k, mid = (x0 + x1) / 2
        let ink = Self.ink(b)
        for (height, alpha) in [(64.0, 0.025), (46.0, 0.035), (28.0, 0.06), (12.0, 0.10)] {
            s.round(CGRect(x: x0, y: y - CGFloat(height) * k / 2, width: max(x1 - x0, 1), height: CGFloat(height) * k),
                    min(CGFloat(height) * k / 2, max(x1 - x0, 1) / 2), ink.alpha(alpha), clip: plot)
        }
        s.line([CGPoint(x: x0, y: y), CGPoint(x: x1, y: y)], 7 * k, ink.alpha(0.15), clip: plot)
        s.line([CGPoint(x: x0, y: y), CGPoint(x: x1, y: y)], 2.2 * k, ink, clip: plot)
        for x in [x0, x1] {
            s.round(CGRect(x: x - 3.5 * k, y: y - 7 * k, width: 7 * k, height: 14 * k), 3 * k, FaceTone.ink2, clip: plot)
        }
        // Cutoff values remain visible while dragging; on narrow ranges one compact readout.
        let lowText = p.text(lowID), highText = p.text(highID)
        let labelX = min(max(mid, plot.minX + 60 * k), plot.maxX - 60 * k)
        s.text(lowText + " – " + highText, CGPoint(x: labelX, y: y - 12 * k), 10 * k, .medium, ink, .center)
        let octavesPerPoint = FaceFrequency.octaves / max(Double(plot.width), 1)
        func factor(_ x: CGFloat) -> Double { pow(2, min(max(Double(x) * octavesPerPoint, -20), 20)) }
        let lowHandle = FaceGraphHandle(area: CGRect(x: x0 - 18 * k, y: y - 13 * k, width: 36 * k, height: 30 * k),
            at: CGPoint(x: x0, y: y), band: b, parameter: lowID, change: { delta in
                [.setValue(lowID, min(max(lo * factor(delta.x), bounds.lowerBound), hi / ratio))]
            })
        let highHandle = FaceGraphHandle(area: CGRect(x: x1 - 18 * k, y: y - 13 * k, width: 36 * k, height: 30 * k),
            at: CGPoint(x: x1, y: y), band: b, parameter: highID, change: { delta in
                [.setValue(highID, max(min(hi * factor(delta.x), bounds.upperBound), lo * ratio))]
            })
        // The lit interior and its glow are a grab target, including very narrow ranges.
        let body = CGRect(x: min(x0, mid - 15 * k), y: y - 36 * k, width: max(x1 - x0, 30 * k), height: 44 * k)
        s.graphHandles.append(FaceGraphHandle(area: body, at: CGPoint(x: mid, y: y - 17 * k), band: b, parameter: lowID,
            change: { delta in
                let f = min(max(factor(delta.x), bounds.lowerBound / lo), bounds.upperBound / hi)
                return [.setPair(lowID, lo * f, highID, hi * f)]
            }))
        s.graphHandles.append(contentsOf: [lowHandle, highHandle])
    }

    /// The whole EQ at one frequency.
    private func sumAt(_ f: Double, bands: [Int], p: FaceParams) -> Double {
        var v = p.value("prismeq.output")
        for b in bands where p.on(Self.id(b, "on")) { v += maths.band(b, 0, [f])[0] }
        return v
    }

    private func dashed(_ s: inout FaceScene, _ pts: [CGPoint], _ ink: FaceInk, k: CGFloat, clip: CGRect) {
        var out: [[CGPoint]] = [], run: [CGPoint] = []
        var length: CGFloat = 0
        for (i, q) in pts.enumerated() {
            if i > 0 { length += hypot(q.x - pts[i - 1].x, q.y - pts[i - 1].y) }
            let on = Int(length / (5 * k)) % 2 == 0
            if on { run.append(q) } else if !run.isEmpty { run.append(q); out.append(run); run = [] }
        }
        if run.count > 1 { out.append(run) }
        s.lines(out, 1.4 * k, ink, round: true, clip: clip)
    }

    /// The measured spectrum, grey: after the EQ filled, before it as a faint line (Pre + Post),
    /// or one of them alone.
    private func drawAnalyzer(_ s: inout FaceScene, _ r: PrismFaceReading, mode: Int, _ fx: FaceFrequency,
                              level: FaceLevel, k: CGFloat) {
        let plot = fx.plot
        func isVisible(_ db: [Float]) -> Bool {
            db.count == Self.points && db.contains(where: { $0.isFinite && Double($0) > level.bottom })
        }
        func points(_ db: [Float]) -> [CGPoint] {
            db.enumerated().map { i, d in
                let value = d.isFinite ? Double(d) : level.bottom
                return CGPoint(x: fx.x(Self.grid[i]), y: min(max(level.y(value), plot.minY), plot.maxY))
            }
        }
        if mode == 3, isVisible(r.pre) {
            // The faint, unfilled input remains distinguishable from the stronger output.
            if s.spatialSpectrum {
                s.frequencySpectrum(points(r.pre), plot: plot, k: k, fill: 0, edge: 0.38)
            } else {
                s.line(points(r.pre), max(0.7, 0.8 * k), FaceTone.ink.alpha(0.22), round: true, clip: plot)
            }
        }
        let filled = mode == 1 ? r.pre : r.post
        guard isVisible(filled) else { return }
        let line = points(filled)
        if s.crayon { s.rainbowSpectrum(line, plot: plot, k: k); return }
        if s.spatialSpectrum { s.frequencySpectrum(line, plot: plot, k: k, fill: 0.20); return }
        s.fadeBand(line.map { DrawStripPoint(x: $0.x, top: $0.y, bottom: plot.maxY) }, FaceTone.wave, from: 0.42, to: 0.08,
                   y0: plot.minY, y1: plot.maxY, x0: plot.minX, x1: plot.maxX, slices: 12)
        s.line(line, max(0.8, 0.9 * k), FaceTone.ink.alpha(0.62), round: true, clip: plot)
    }

    /// The output meter at the graph's right edge: the peak now, the held peak as a mark.
    private func drawMeter(_ s: inout FaceScene, _ g: CGRect, _ r: PrismFaceReading?, k: CGFloat) {
        let x = g.maxX + 4 * k, top = g.minY - 6 * k, h = g.maxY - top
        func t(_ db: Double) -> CGFloat { CGFloat(min(max((db + 60) / 60, 0), 1)) }
        let now = t(r?.peak ?? -120), held = t(r?.held ?? -120)
        for (i, shade) in [(0, 1.0), (1, 0.93)] {
            let bar = CGRect(x: x + CGFloat(i) * 5 * k, y: top, width: 3 * k, height: h)
            s.fill(bar, FaceTone.track.alpha(0.35))
            let lit = CGRect(x: bar.minX, y: bar.maxY - h * now * CGFloat(shade), width: bar.width, height: h * now * CGFloat(shade))
            s.fill(lit, FaceInk.rgb(1, 200, 110), clip: CGRect(x: bar.minX, y: top + h * 0.3, width: bar.width, height: h * 0.7))
            s.fill(lit, FaceInk.rgb(254, 194, 0), clip: CGRect(x: bar.minX, y: top + h * 0.08, width: bar.width, height: h * 0.22))
            s.fill(lit, FaceInk.rgb(255, 52, 85), clip: CGRect(x: bar.minX, y: top, width: bar.width, height: h * 0.08))
            if held > 0.01 {
                let y = bar.maxY - h * held * CGFloat(shade)
                s.fill(CGRect(x: bar.minX, y: y - 1 * k, width: bar.width, height: 2 * k), FaceInk.rgb(254, 194, 0))
            }
        }
    }
}
