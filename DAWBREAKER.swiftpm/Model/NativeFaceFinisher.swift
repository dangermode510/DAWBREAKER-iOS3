// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native face: FINISHER, a whole mastering chain on the suite layout
//
// Five pages (Model/NativeFaceSuite.swift draws the header, the pills, the OUTPUT column and the
// footer):
//   Overview   the four dynamics bands over the spectrum, the output's stereo field and the
//              loudness history; a tap on the history opens Assist (amount, glue, width, the six
//              tone bands, target and character).
//   Dynamics   one threshold line a band (compressor or limiter, the footer picks), its gain
//              reduction hanging under it, crossovers dragged by their top handles.
//   Exciter    one amount line a band.
//   Imager     one width line a band over the spectrum, then the live stereo field (Polar Sample,
//              Polar Level, Lissajous), its correlation and balance; Expand gives the field the
//              whole page.
//   Maximizer  the gain reduction and the output level of the last seconds under the ceiling.
//   Assist     the six tone bands' curve (scaled by Amount) over the spectrum, target and
//              character beside it; each band's point drags its gain.
// Every number on the page is a parameter or a measurement: nothing is drawn that does nothing.

final class FinisherFace: FaceDesign, FaceFed {
    let name = "FINISHER"
    let accent = SuiteTone.cyan
    let tabs = ["Overview", "Dynamics", "Exciter", "Imager", "Maximizer", "Assist"]
    private(set) var tab = 0
    var feed: FaceFeed?
    var suite: Bool { true }

    /// HUD numbers: page × `stride` + the page's own (a band, 0…3).
    static let stride = 16
    enum Page { static let overview = 0, dynamics = 1, exciter = 2, imager = 3, maximizer = 4, assist = 5 }

    static let bandNames = ["Low", "Low mid", "High mid", "High"]
    static let eqNames = ["Sub", "Low", "Low mid", "Presence", "Bite", "Air"]
    static let eqHz: [Double] = [60, 150, 400, 2500, 6000, 12_000]

    /// Each page's own switch (Overview has none: it shows the chain).
    static let sectionSwitch = [nil, "finisher.dyn.on", "finisher.exc.on", "finisher.img.on", "finisher.max.on", "finisher.assist.on"]
    /// The band pages' parameter stems.
    private static let stems = [Page.dynamics: "dyn", Page.exciter: "exc", Page.imager: "img"]

    /// Dynamics: the lines are the limiter's thresholds (else the compressor's).
    private(set) var showLimiter = false
    /// Imager: the field takes the whole page.
    private(set) var expanded = false
    /// The Imager's field picture (`StereoScopeMode.rawValue`); Overview always shows Polar Sample.
    private(set) var scopeMode = StereoScopeMode.sample.rawValue

    /// The face's own keys (`SuiteItem.local`).
    enum Key {
        static let compressor = 1, limiter = 2, expand = 3
        /// + a scope mode.
        static let scope = 100
    }

    // The bands' gain reduction trails (dB, newest last), one column per completed history column.
    static let trailLength = 96
    private var trails = [[Float]](repeating: [Float](repeating: 0, count: FinisherFace.trailLength), count: 4)
    private var trailClock = -1

    func selectTab(_ i: Int) { tab = min(max(i, 0), tabs.count - 1) }

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    func tapLocal(_ code: Int) {
        switch code {
        case Key.compressor: showLimiter = false
        case Key.limiter: showLimiter = true
        case Key.expand: expanded.toggle()
        case Key.scope...(Key.scope + 2): scopeMode = code - Key.scope
        default: break
        }
    }

    // MARK: Rows

    func subheader(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem]) { ([], [.presets]) }

    func footer(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem]) {
        let match: [SuiteItem] = [.toggle("finisher.gainmatch", "Gain match")]
        switch tab {
        case Page.dynamics:
            return ([switchItem("finisher.dyn.on", "Dynamics", p), .local(Key.compressor, "Compressor", !showLimiter), .then(" / "),
                     .local(Key.limiter, "Limiter", showLimiter), .menu("finisher.dyn.detect", "Detect"), .menu("finisher.dyn.mode", "Mode")], match)
        case Page.exciter:
            return ([switchItem("finisher.exc.on", "Exciter", p), .menu("finisher.exc.mode", "Channels")], match)
        case Page.imager:
            if expanded {
                return ((0..<4).map { .text(Self.bandNames[$0] + " " + Self.width(p, $0)) }, match)
            }
            return ([switchItem("finisher.img.on", "Imager", p), switchItem("finisher.img.st.on", "Stereoize", p),
                     .toggle("finisher.img.link", "Link bands")], match)
        case Page.maximizer:
            return ([.text("Input " + p.text("finisher.input")), switchItem("finisher.max.tp", "True Peak", p)], match)
        case Page.assist:
            return ([switchItem("finisher.assist.on", "Assist", p), .toggle("finisher.analyze", "Listen"),
                     .menu("finisher.target", "Target"), .menu("finisher.character", "Character")], match)
        default:
            var chain: [SuiteItem] = [.text("Modules"), .then(" ")]
            for (i, t) in ["Dynamics", "Exciter", "Imager", "Maximizer"].enumerated() {
                if i > 0 { chain.append(.then(" → ")) }
                chain.append(.toggle(Self.sectionSwitch[i + 1]!, t))
            }
            return (chain, [.toggle("finisher.assist.on", "Assist"), .menu("finisher.target", "Target")] + match)
        }
    }

    /// "Dynamics On" / "Dynamics Off": a page's switch, saying where it stands.
    private func switchItem(_ id: String, _ name: String, _ p: FaceParams) -> SuiteItem {
        .toggle(id, name + (p.on(id) ? " On" : " Off"))
    }

    /// An Imager band's width as the change it makes ("+28%", "−100%", "0%").
    static func width(_ p: FaceParams, _ b: Int) -> String {
        let v = Int((p.value("finisher.img.width\(b + 1)") - 100).rounded())
        return (v > 0 ? "+\(v)" : v < 0 ? "−\(-v)" : "0") + "%"
    }

    // MARK: HUDs

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        let page = index / Self.stride, b = min(max(index % Self.stride, 0), 3), n = b + 1
        let ink = SuiteTone.bands[b]
        switch page {
        case Page.dynamics:
            let c = showLimiter ? "l" : "c"
            let other = showLimiter ? "c" : "l"
            return FaceHUD(title: Self.bandNames[b], power: "finisher.dyn.on\(n)",
                           controls: [FaceCtl("finisher.dyn.\(c)thr\(n)", "Threshold", .slider), FaceCtl("finisher.dyn.\(c)ratio\(n)", "Ratio", .ring),
                                      FaceCtl("finisher.dyn.\(c)att\(n)", "Attack", .ring), FaceCtl("finisher.dyn.\(c)rel\(n)", "Release", .ring)],
                           more: [FaceCtl("finisher.dyn.\(c)knee\(n)", "Knee", .ring), FaceCtl("finisher.dyn.\(other)thr\(n)", showLimiter ? "Comp thr." : "Limit thr.", .ring),
                                  FaceCtl("finisher.dyn.par\(n)", "Parallel", .ring), FaceCtl("finisher.dyn.gain\(n)", "Band gain", .ring)],
                           foot: [.toggle("finisher.dyn.adaptive", "Adaptive"), .toggle("finisher.dyn.auto", "Auto gain"),
                                  .toggle("finisher.dyn.on", "Dynamics")],
                           listen: "finisher.dyn.solo\(n)", accent: ink)
        case Page.exciter:
            return FaceHUD(title: Self.bandNames[b], power: "finisher.exc.on\(n)",
                           controls: [FaceCtl("finisher.exc.amount\(n)", "Amount", .ring), FaceCtl("finisher.exc.mix\(n)", "Mix", .ring)],
                           foot: [.labeled("finisher.exc.type\(n)", "Mode"), .toggle("finisher.exc.on", "Exciter")],
                           listen: "finisher.exc.solo\(n)", accent: ink)
        case Page.imager:
            return FaceHUD(title: Self.bandNames[b], power: "finisher.img.on\(n)",
                           controls: [FaceCtl("finisher.img.width\(n)", "Width", .ring), FaceCtl("finisher.img.st.delay", "Stereoize", .ring)],
                           foot: [.toggle("finisher.img.st.on", "Stereoize"), .labeled("finisher.img.st.mode", "Mode"),
                                  .toggle("finisher.img.on", "Imager"), .reset("Reset")],
                           listen: "finisher.img.solo\(n)", accent: ink)
        case Page.maximizer:
            return FaceHUD(title: "Maximizer", power: "finisher.max.on",
                           controls: [FaceCtl("finisher.gain", "Gain", .slider), FaceCtl("finisher.ceiling", "Ceiling", .ring),
                                      FaceCtl("finisher.max.char", "Character", .ring), FaceCtl("finisher.max.transient", "Transient", .ring)],
                           more: [FaceCtl("finisher.max.ind.transient", "Ind. transient", .ring), FaceCtl("finisher.max.ind.sustain", "Ind. sustain", .ring),
                                  FaceCtl("finisher.lufs", "Target", .ring), FaceCtl("finisher.input", "Input", .ring), FaceCtl("finisher.output", "Output", .ring)],
                           foot: [.toggle("finisher.max.tp", "True Peak"), .labeled("finisher.max.mode", "Style"), .toggle("finisher.lock", "Target lock"),
                                  .toggle("finisher.max.ind.link", "Link"), .toggle("finisher.on", "Finisher")])
        case Page.assist:
            let i = min(index % Self.stride, 5)
            return FaceHUD(title: Self.eqNames[i], power: "finisher.assist.on",
                           controls: [FaceCtl("finisher.eq\(i + 1)", "Gain", .slider), FaceCtl("finisher.eqamount", "Amount", .ring),
                                      FaceCtl("finisher.glue", "Glue", .ring), FaceCtl("finisher.width", "Width", .ring)],
                           foot: [.toggle("finisher.analyze", "Listen"), .labeled("finisher.target", "Target"),
                                  .labeled("finisher.character", "Character")])
        default:
            return FaceHUD(title: "Assist", power: "finisher.assist.on",
                           controls: [FaceCtl("finisher.eqamount", "Amount", .ring), FaceCtl("finisher.glue", "Glue", .ring),
                                      FaceCtl("finisher.width", "Width", .ring)],
                           more: (0..<6).map { FaceCtl("finisher.eq\($0 + 1)", Self.eqNames[$0], .ring) },
                           foot: [.toggle("finisher.analyze", "Listen"), .labeled("finisher.target", "Target"),
                                  .labeled("finisher.character", "Character")])
        }
    }

    // MARK: Drawing

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        advanceTrails()
        let pickedBand = picked.flatMap { $0 / Self.stride == tab ? $0 % Self.stride : nil }
        // The region holds the crossovers' words under the band panels.
        let area = CGRect(x: g.minX, y: g.minY, width: g.width, height: g.height - 22 * k)
        switch tab {
        case Page.dynamics:
            return bandPage(&s, area, k: k, p: p, page: tab, picked: pickedBand)
        case Page.exciter:
            return bandPage(&s, area, k: k, p: p, page: tab, picked: pickedBand)
        case Page.imager:
            return imagerPage(&s, g, k: k, p: p, picked: pickedBand)
        case Page.maximizer:
            return maximizerPage(&s, area, k: k, p: p)
        case Page.assist:
            return assistPage(&s, area, k: k, p: p, picked: pickedBand)
        default:
            return overviewPage(&s, g, k: k, p: p, picked: picked)
        }
    }

    func tapHUD(at: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        switch tab {
        case Page.dynamics, Page.exciter:
            return band(at: at, in: g, page: tab, p: p).map { tab * Self.stride + $0 }
        case Page.imager:
            guard !expanded, at.y < g.minY + Self.imagerBandsHeight * k(g) else { return nil }
            return band(at: at, in: g, page: tab, p: p).map { tab * Self.stride + $0 }
        case Page.maximizer:
            return Page.maximizer * Self.stride
        case Page.assist:
            return nil
        default:
            // The loudness history opens Assist.
            let r = overviewPanels(g, k: k(g)).history
            return r.contains(at) ? 0 : nil
        }
    }

    /// The scale the engine laid out with (the region is 455 design units tall at k = 1).
    private func k(_ g: CGRect) -> CGFloat { max(0.5, min(1.6, g.width / 908)) }

    /// Which band a point on a band panel lies in.
    private func band(at: CGPoint, in g: CGRect, page: Int, p: FaceParams) -> Int? {
        let fx = FaceFrequency(plot: g.insetBy(dx: 1, dy: 0))
        let edges = crossovers(page, p).map { fx.x($0) }
        guard g.contains(at) else { return nil }
        return edges.filter { $0 < at.x }.count
    }

    private func crossovers(_ page: Int, _ p: FaceParams) -> [Double] {
        let stem = Self.stems[page] ?? "dyn"
        return (1...3).map { p.value("finisher.\(stem).x\($0)") }
    }

    /// The four band columns over the spectrum: tints, names, crossovers (dragged by the handle
    /// on top) and their frequencies under the panel. Returns the columns' edges.
    private func columns(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, p: FaceParams, page: Int, picked: Int?,
                         nodes: inout [FaceNode]) -> (fx: FaceFrequency, edges: [CGFloat]) {
        SuiteDraw.panel(&s, r, k: k)
        let plot = r.insetBy(dx: 1, dy: 1)
        let fx = FaceFrequency(plot: plot)
        let stem = Self.stems[page] ?? "dyn"
        let x = crossovers(page, p)
        let edges = [plot.minX] + x.map { fx.x($0) } + [plot.maxX]
        let on = Self.sectionSwitch[page].map { p.on($0) } ?? true
        for b in 0..<4 {
            let col = CGRect(x: edges[b], y: plot.minY, width: max(0, edges[b + 1] - edges[b]), height: plot.height)
            let lit = p.on("finisher.\(stem).on\(b + 1)") && on
            let ink = SuiteTone.bands[b]
            s.fadeBand([DrawStripPoint(x: col.minX, top: col.minY, bottom: col.maxY), DrawStripPoint(x: col.maxX, top: col.minY, bottom: col.maxY)],
                       ink, from: picked == b ? 0.2 : lit ? 0.1 : 0.04, to: picked == b ? 0.1 : lit ? 0.03 : 0.01,
                       y0: col.minY, y1: col.maxY, x0: col.minX, x1: col.maxX, slices: 8)
            s.text(Self.bandNames[b], CGPoint(x: col.midX, y: plot.minY + 20 * k), 12 * k, picked == b ? .bold : .semibold,
                   picked == b ? FaceTone.ink : lit ? FaceTone.ink2 : FaceTone.ink3, .center)
        }
        FaceAnalyzer.draw(&s, feed?.spectrum, fx, FaceLevel(plot: plot, top: 0, bottom: -84), k: k, fill: 0.3)
        let range = p.range("finisher.\(stem).x1")
        for i in 0..<3 {
            let ink = SuiteTone.bands[i + 1], cx = edges[i + 1]
            s.fill(CGRect(x: cx - 0.6 * k, y: plot.minY, width: max(1, 1.2 * k), height: plot.height), ink.alpha(on ? 0.9 : 0.4))
            let handle = CGPoint(x: cx, y: plot.minY + 8 * k)
            let id = "finisher.\(stem).x\(i + 1)"
            let span = p.range(id)
            nodes.append(FaceNode(at: handle, hud: page * Self.stride + i + 1, dragX: id,
                                  spanX: fx.span(span.lowerBound, span.upperBound, k: k), ink: ink, dim: !on))
            s.text(FaceReadout.hz(x[i]), CGPoint(x: cx, y: r.maxY + 15 * k), 9.5 * k, .regular, FaceTone.ink2, .center)
        }
        _ = range
        return (fx, edges)
    }

    /// Dynamics and Exciter: the columns and one line a band.
    private func bandPage(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, p: FaceParams, page: Int, picked: Int?) -> [FaceNode] {
        var nodes: [FaceNode] = []
        let (_, edges) = columns(&s, r, k: k, p: p, page: page, picked: picked, nodes: &nodes)
        let on = Self.sectionSwitch[page].map { p.on($0) } ?? true
        for b in 0..<4 { nodes.append(bandLine(&s, r, edges: edges, b: b, k: k, p: p, page: page, picked: picked == b, on: on)) }
        return nodes
    }

    /// One band's line: a threshold (Dynamics, its gain reduction hanging under it), an amount
    /// (Exciter) or a width (Imager), its value over the point that drags it.
    private func bandLine(_ s: inout FaceScene, _ r: CGRect, edges: [CGFloat], b: Int, k: CGFloat, p: FaceParams,
                          page: Int, picked: Bool, on: Bool) -> FaceNode {
        let plot = r.insetBy(dx: 1, dy: 1)
        let ink = SuiteTone.bands[b], n = b + 1
        let x0 = edges[b], x1 = edges[b + 1], cx = (x0 + x1) / 2
        let lit = on && p.on("finisher.\(Self.stems[page]!).on\(n)")
        let shade = lit ? ink : ink.mix(FaceTone.graph, 0.55)
        let id: String, y: CGFloat, label: String, span: CGFloat
        switch page {
        case Page.dynamics:
            id = "finisher.dyn.\(showLimiter ? "l" : "c")thr\(n)"
            let level = FaceLevel(plot: plot, top: 0, bottom: -48)
            y = level.y(p.value(id))
            label = FaceReadout.db(p.value(id))
            span = level.perDB * 60 / k
            // The gain reduction of the last moments, oldest at the left, hanging from the line.
            let trail = trails[b], perDB = level.perDB
            var pts: [DrawStripPoint] = [], line: [CGPoint] = []
            for (j, gr) in trail.enumerated() {
                let x = x0 + (x1 - x0) * CGFloat(j) / CGFloat(trail.count - 1)
                let d = min(CGFloat(gr) * perDB * 2, plot.maxY - y)
                pts.append(DrawStripPoint(x: x, top: y, bottom: y + d))
                line.append(CGPoint(x: x, y: y + d))
            }
            if trail.contains(where: { $0 > 0.05 }) {
                s.band(pts, shade.alpha(0.32))
                s.line(line, 1.2 * k, shade, round: true)
            }
        case Page.exciter:
            id = "finisher.exc.amount\(n)"
            let t = CGFloat(p.norm(id))
            y = plot.maxY - plot.height * (0.12 + 0.72 * t)
            label = String(format: "%.1f", p.value(id))
            span = plot.height * 0.72 / k
        default:
            id = "finisher.img.width\(n)"
            let t = CGFloat(p.norm(id))
            let top = plot.minY + 34 * k, bottom = plot.maxY - 18 * k
            y = bottom - (bottom - top) * t
            label = Self.width(p, b)
            span = (bottom - top) / k
        }
        s.line([CGPoint(x: x0, y: y), CGPoint(x: x1, y: y)], (picked ? 2 : 1.6) * k, shade, round: false)
        s.text(label, CGPoint(x: cx, y: y - 12 * k), 12 * k, .bold, shade, .center)
        return FaceNode(at: CGPoint(x: cx, y: y), hud: page * Self.stride + b, dragY: id, spanY: span, ink: ink, dim: !lit)
    }

    // MARK: Imager

    /// The Imager's band panel height (design units).
    static let imagerBandsHeight: CGFloat = 133

    private func imagerPage(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        var nodes: [FaceNode] = []
        let side = 99 * k
        var top = g.minY
        if !expanded {
            let r = CGRect(x: g.minX, y: g.minY, width: g.width, height: Self.imagerBandsHeight * k)
            let (_, edges) = columns(&s, r, k: k, p: p, page: Page.imager, picked: picked, nodes: &nodes)
            let on = p.on("finisher.img.on")
            for b in 0..<4 { nodes.append(bandLine(&s, r, edges: edges, b: b, k: k, p: p, page: Page.imager, picked: picked == b, on: on)) }
            top = r.maxY + 28 * k
        } else {
            top = g.minY + 4 * k
        }
        let field = CGRect(x: g.minX, y: top + 42 * k, width: g.width - side, height: g.maxY - 52 * k - (top + 42 * k))
        SuiteDraw.modeKeys(&s, midX: field.midX, y: top + 16 * k, mode: scopeMode, k: k) { Key.scope + $0 }
        let word = expanded ? "↙ Bands" : "↗ Expand"
        s.text(word, CGPoint(x: g.maxX - 10 * k, y: top + 20 * k), 11 * k, .semibold, FaceTone.ink2, .right)
        s.localKeys.append((CGRect(x: g.maxX - 80 * k, y: top, width: 80 * k, height: 32 * k), Key.expand))
        stereoField(&s, field, k: k, mode: scopeMode)
        let o = feed?.output ?? FaceOutput()
        SuiteDraw.correlation(&s, CGRect(x: field.maxX + 16 * k, y: field.minY + 6 * k, width: side - 16 * k, height: field.height + 36 * k),
                              o.correlation, k: k)
        SuiteDraw.balance(&s, midX: field.midX, y: g.maxY - 16 * k, width: 313 * k, o.balance, k: k)
        return nodes
    }

    /// The stereo field's panel: the grid and words here, the live picture from the host's view.
    private func stereoField(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, mode: Int) {
        SuiteDraw.panel(&s, r, k: k)
        let inner = r.insetBy(dx: 2 * k, dy: 2 * k)
        SuiteScope.grid(&s, inner, mode: mode, k: k)
        s.scope = inner
        s.scopeMode = mode
    }

    // MARK: Maximizer

    private func maximizerPage(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, p: FaceParams) -> [FaceNode] {
        SuiteDraw.panel(&s, r, k: k)
        let plot = CGRect(x: r.minX + 1 * k, y: r.minY + 1 * k, width: r.width - 2 * k, height: r.height - 2 * k)
        let scale = CGRect(x: plot.minX, y: plot.minY + 12 * k, width: plot.width, height: plot.height - 24 * k)
        let level = FaceLevel(plot: scale, top: 0, bottom: -15)
        // Grid: every 3 dB, the scale at the right.
        var grid: [[CGPoint]] = []
        for i in 0...5 {
            let y = level.y(Double(-3 * i))
            grid.append([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)])
            s.text(i == 0 ? "0" : "−\(3 * i)", CGPoint(x: plot.maxX - 8 * k, y: y + 3.5 * k), 9 * k, .regular, FaceTone.ink3, .right)
        }
        for i in 1..<8 {
            let x = plot.minX + plot.width * CGFloat(i) / 8
            grid.append([CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)])
        }
        s.lines(grid, max(0.6, 0.8 * k), FaceTone.ink3.alpha(0.18))
        let on = p.on("finisher.max.on")
        // The output's level (grey) and the gain reduction (red) of the last seconds.
        if let h = feed?.history, h.hasSound {
            var wave: [CGPoint] = [], under: [DrawStripPoint] = []
            for i in 0..<h.count {
                let c = h.at(i)
                let x = plot.minX + plot.width * CGFloat(i) / CGFloat(h.count - 1)
                let peak = max(abs(c.outLow), abs(c.outHigh))
                let y = level.y(peak > 1e-6 ? 20 * log10(Double(peak)) : -120)
                wave.append(CGPoint(x: x, y: min(y, plot.maxY)))
                under.append(DrawStripPoint(x: x, top: min(y, plot.maxY), bottom: plot.maxY))
            }
            s.fadeBand(under, FaceTone.wave, from: 0.22, to: 0.04, y0: plot.minY, y1: plot.maxY, x0: plot.minX, x1: plot.maxX, slices: 8)
            s.line(wave, max(0.8, 1 * k), FaceTone.ink.alpha(0.6), round: true, clip: plot)
            let gr = h.gainChange(offset: p.value("finisher.input") + p.value("finisher.gain") + p.value("finisher.output"))
            let red = gr.enumerated().map { i, v in
                CGPoint(x: plot.minX + plot.width * CGFloat(i) / CGFloat(gr.count - 1), y: level.y(v))
            }
            if gr.contains(where: { $0 < -0.05 }) {
                s.fadeBand(red.map { DrawStripPoint(x: $0.x, top: level.y(0), bottom: $0.y) }, SuiteTone.red, from: 0.3, to: 0.12,
                           y0: level.y(0), y1: level.y(-3), x0: plot.minX, x1: plot.maxX, slices: 4)
                s.line(red, 1.6 * k, on ? SuiteTone.red : SuiteTone.red.mix(FaceTone.graph, 0.5), round: true, clip: plot)
            }
        }
        let reduction = abs(feed?.meters.count ?? 0 > 2 ? feed!.meters[2] : 0)
        s.text("GAIN REDUCTION " + FaceReadout.number(-Double(reduction)) + " dB", CGPoint(x: plot.minX + 16 * k, y: plot.minY + 18 * k),
               10.5 * k, .bold, SuiteTone.red)
        // The ceiling, dragged by its point.
        let ceiling = p.value("finisher.ceiling"), y = level.y(ceiling)
        s.line([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)], 1.4 * k, on ? accent : accent.mix(FaceTone.graph, 0.5), round: false)
        let at = CGPoint(x: plot.midX + 80 * k, y: y)
        s.text("Ceiling " + FaceReadout.number(ceiling) + " dBTP", CGPoint(x: at.x, y: y - 11 * k), 12 * k, .bold, accent, .center)
        let span = p.range("finisher.ceiling")
        return [FaceNode(at: at, hud: Page.maximizer * Self.stride, dragY: "finisher.ceiling",
                         spanY: level.perDB * CGFloat(span.upperBound - span.lowerBound) / k, ink: accent, dim: !on)]
    }

    // MARK: Assist

    private func assistPage(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        SuiteDraw.panel(&s, r, k: k)
        let plot = CGRect(x: r.minX + 1 * k, y: r.minY + 34 * k, width: r.width - 40 * k, height: r.height - 46 * k)
        let fx = FaceFrequency(plot: plot)
        let level = FaceLevel(plot: plot, top: 12, bottom: -12)
        SpectrumFace.grid(&s, fx, level, k: k, step: 6)
        FaceAnalyzer.draw(&s, feed?.spectrum, fx, FaceLevel(plot: plot, top: 0, bottom: -72), k: k, fill: 0.3)
        let on = p.on("finisher.assist.on"), ink = on ? accent : accent.mix(FaceTone.graph, 0.55)
        // The target, or the reference's name, and the character, top left.
        let target = feed?.note.flatMap { p.value("finisher.target") >= 3.5 ? "Reference " + $0 : nil }
            ?? "Target " + NativeFaceEngine.shown(p.text("finisher.target"))
        s.text(target + "  ·  " + NativeFaceEngine.shown(p.text("finisher.character")), CGPoint(x: r.minX + 16 * k, y: r.minY + 22 * k),
               12 * k, .semibold, on ? FaceTone.ink : FaceTone.ink3)
        s.text("Amount " + p.text("finisher.eqamount"), CGPoint(x: r.maxX - 16 * k, y: r.minY + 22 * k), 12 * k, .semibold, FaceTone.ink2, .right)
        let amount = p.value("finisher.eqamount") / 100
        let gains = (1...6).map { p.value("finisher.eq\($0)") * amount }
        var pts = [CGPoint(x: plot.minX, y: level.y(gains[0]))]
        for (i, f) in Self.eqHz.enumerated() { pts.append(CGPoint(x: fx.x(f), y: level.y(gains[i]))) }
        pts.append(CGPoint(x: plot.maxX, y: level.y(gains[5])))
        let line = FaceGeometry.smooth(pts, per: 10)
        let zero = level.y(0)
        s.band(line.map { DrawStripPoint(x: $0.x, top: min($0.y, zero), bottom: max($0.y, zero)) }, ink.alpha(0.2), clip: plot)
        s.line([CGPoint(x: plot.minX, y: zero), CGPoint(x: plot.maxX, y: zero)], max(0.8, 1 * k), FaceTone.ink2.alpha(0.5), round: false)
        s.line(line, 2.2 * k, ink, round: true, clip: plot)
        let span = p.range("finisher.eq1")
        return Self.eqHz.indices.map { i in
            s.text(Self.eqNames[i], CGPoint(x: pts[i + 1].x, y: plot.maxY + 9 * k), 9.5 * k, picked == i ? .bold : .regular,
                   picked == i ? FaceTone.ink : FaceTone.ink2, .center)
            return FaceNode(at: pts[i + 1], hud: Page.assist * Self.stride + i, dragY: "finisher.eq\(i + 1)",
                            spanY: level.perDB * CGFloat(span.upperBound - span.lowerBound) * CGFloat(max(amount, 0.25)) / k, ink: accent, dim: !on)
        }
    }

    // MARK: Overview

    private func overviewPanels(_ g: CGRect, k: CGFloat) -> (bands: CGRect, field: CGRect, history: CGRect) {
        let bands = CGRect(x: g.minX, y: g.minY, width: g.width, height: 246 * k)
        let top = bands.maxY + 34 * k, h = g.maxY - 12 * k - top, w = (g.width - 16 * k) / 2
        return (bands, CGRect(x: g.minX, y: top, width: w, height: h), CGRect(x: g.maxX - w, y: top, width: w, height: h))
    }

    private func overviewPage(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let panels = overviewPanels(g, k: k)
        var nodes: [FaceNode] = []
        let pickedBand = picked.flatMap { $0 / Self.stride == Page.dynamics ? $0 % Self.stride : nil }
        let (_, edges) = columns(&s, panels.bands, k: k, p: p, page: Page.dynamics, picked: pickedBand, nodes: &nodes)
        let on = p.on("finisher.dyn.on")
        for b in 0..<4 {
            nodes.append(bandLine(&s, panels.bands, edges: edges, b: b, k: k, p: p, page: Page.dynamics, picked: pickedBand == b, on: on))
        }
        // OUTPUT STEREO FIELD: Polar Sample of what leaves the chain.
        SuiteDraw.panel(&s, panels.field, k: k)
        SuiteDraw.heading(&s, "OUTPUT STEREO FIELD", CGPoint(x: panels.field.minX + 13 * k, y: panels.field.minY + 17 * k), k: k)
        let field = CGRect(x: panels.field.minX + 60 * k, y: panels.field.minY + 26 * k, width: panels.field.width - 120 * k, height: panels.field.height - 30 * k)
        let sample = StereoScopeMode.sample.rawValue
        SuiteScope.grid(&s, field, mode: sample, k: k)
        s.scope = field
        s.scopeMode = sample
        history(&s, panels.history, k: k, picked: picked == 0)
        return nodes
    }

    /// LOUDNESS HISTORY: momentary loudness of the last 24 seconds, integrated and true peak under.
    private func history(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, picked: Bool) {
        SuiteDraw.panel(&s, r, k: k)
        if picked { s.roundEdge(r, 9 * k, max(1, 1.2 * k), accent) }
        SuiteDraw.heading(&s, "LOUDNESS HISTORY", CGPoint(x: r.minX + 16 * k, y: r.minY + 20 * k), k: k)
        let o = feed?.output ?? FaceOutput()
        let plot = CGRect(x: r.minX + 10 * k, y: r.minY + 32 * k, width: r.width - 46 * k, height: r.height - 76 * k)
        let level = FaceLevel(plot: plot, top: -6, bottom: -24)
        var grid: [[CGPoint]] = []
        for (i, db) in [-6, -12, -18, -24].enumerated() {
            let y = level.y(Double(db))
            if i > 0 && i < 3 { grid.append([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)]) }
            s.text("−\(-db)", CGPoint(x: r.maxX - 12 * k, y: y + 3.5 * k), 9 * k, .regular, FaceTone.ink3, .right)
        }
        for i in 1..<6 { let x = plot.minX + plot.width * CGFloat(i) / 6; grid.append([CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)]) }
        s.lines(grid, max(0.6, 0.8 * k), FaceTone.ink3.alpha(0.16))
        let h = o.history, n = FaceOutput.historyLength
        if h.count > 1 {
            var pts: [CGPoint] = []
            pts.reserveCapacity(h.count)
            for (i, v) in h.enumerated() where v > -70 {
                let x = plot.maxX - plot.width * CGFloat(h.count - 1 - i) / CGFloat(n - 1)
                pts.append(CGPoint(x: x, y: min(max(level.y(Double(v)), plot.minY), plot.maxY)))
            }
            if pts.count > 1 { s.line(FaceGeometry.smooth(pts, per: 3), 2 * k, accent, round: true, clip: plot) }
        }
        s.text((o.lufs > -70 ? FaceReadout.number(Double(o.lufs)) : "−∞") + " LUFS-I", CGPoint(x: r.minX + 16 * k, y: r.maxY - 16 * k),
               14 * k, .bold, FaceTone.ink)
        s.text((o.truePeak > -70 ? FaceReadout.number(Double(o.truePeak)) : "−∞") + " dBTP", CGPoint(x: r.maxX - 16 * k, y: r.maxY - 16 * k),
               14 * k, .bold, FaceTone.ink, .right)
    }

    // MARK: The bands' gain reduction trails

    /// One column a completed history column (the history's clock), so the trails move at the
    /// same pace however often the face is drawn.
    private func advanceTrails() {
        guard let feed else { return }
        let clock = feed.history.version
        if trailClock < 0 { trailClock = clock; return }
        let steps = min(Self.trailLength, max(0, clock &- trailClock))
        trailClock = clock
        guard steps > 0 else { return }
        let m = feed.meters
        typealias M = FinisherMeterIndex
        for b in 0..<4 {
            let comp = m.count > M.compGR + b ? abs(m[M.compGR + b]) : 0
            let limit = m.count > M.limitGR + b ? abs(m[M.limitGR + b]) : 0
            let gr = comp + limit
            trails[b].removeFirst(steps)
            trails[b].append(contentsOf: repeatElement(gr, count: steps))
        }
    }
}

/// FINISHER's meter slots the face reads (the plug-in's `FinisherSuite.Meter`).
enum FinisherMeterIndex {
    static let compGR = 18, limitGR = 22
}

extension FaceReadout {
    /// "−12.8".
    static func number(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: "-", with: "−") }
}
