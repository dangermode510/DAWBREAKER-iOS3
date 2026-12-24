// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: a column per band
//
// MULTIPRESSOR, QUADPRESS, IMPACT, COLOR GLOW, SCORCH and BLAST RADIUS share one display: the
// spectrum split into its bands at the plug-in's crossovers, each band a tinted column named at
// the top, the crossover frequencies under it. Each band has a line at its main setting
// (threshold, attack, drive, width) with a point that drags it and opens the band's HUD, and the
// plug-in's live reading drawn on the line: gain reduction hanging under a compressor's line, an
// enveloper's gain moving about it, the heat of a drive, a width's spread.

final class BandFace: FaceDesign, FaceFed {
    enum Kind { case quadpress, multipressor, impact, glow, scorch, blast, finisherDynamics, finisherExciter, finisherImager }

    let name: String
    let accent: FaceInk
    let kind: Kind
    var feed: FaceFeed?
    /// Per band, the live reading over the last moments (newest last), for the drawings that move.
    private var trail: [[Float]] = []
    private var trailClock = -1
    static let trailLength = 96

    init(_ name: String, _ accent: FaceInk, kind: Kind) {
        self.name = name
        self.accent = accent
        self.kind = kind
    }

    var titleRoom: CGFloat { 42 }
    var axisRoom: CGFloat { 33 }

    static let inks: [FaceInk] = [.rgb(1, 238, 146), .rgb(0, 210, 245), .rgb(150, 92, 255), .rgb(255, 127, 28)]

    var bandCount: Int { [.multipressor, .impact, .glow].contains(kind) ? 3 : 4 }

    func bandName(_ b: Int) -> String {
        bandCount == 4 ? ["Low", "Low mid", "High mid", "High"][b] : ["Low", "Mid", "High"][b]
    }

    /// The crossovers' parameter ids, low to high.
    var crossovers: [String] {
        switch kind {
        case .quadpress: return ["quadpress.x1", "quadpress.x2", "quadpress.x3"]
        case .multipressor: return ["bandpress.lowx", "bandpress.highx"]
        case .impact: return ["im.xlow", "im.xhigh"]
        case .glow: return ["satx.lowx", "satx.highx"]
        case .scorch: return ["scorch.x1", "scorch.x2", "scorch.x3"]
        case .blast: return ["blast.x1", "blast.x2", "blast.x3"]
        case .finisherDynamics: return ["finisher.dyn.x1", "finisher.dyn.x2", "finisher.dyn.x3"]
        case .finisherExciter: return ["finisher.exc.x1", "finisher.exc.x2", "finisher.exc.x3"]
        case .finisherImager: return ["finisher.img.x1", "finisher.img.x2", "finisher.img.x3"]
        }
    }

    /// Band `b`'s line: the setting its point drags.
    func lineID(_ b: Int) -> String {
        let n = b + 1
        switch kind {
        case .quadpress: return "quadpress.thresh\(n)"
        case .multipressor: return ["bandpress.lowt", "bandpress.midt", "bandpress.hight"][b]
        case .impact: return ["im.lowAtk", "im.midAtk", "im.highAtk"][b]
        case .glow: return ["satx.low", "satx.mid", "satx.high"][b]
        case .scorch: return "scorch.drive\(n)"
        case .blast: return "blast.width\(n)"
        case .finisherDynamics: return "finisher.dyn.cthr\(n)"
        case .finisherExciter: return "finisher.exc.amount\(n)"
        case .finisherImager: return "finisher.img.width\(n)"
        }
    }

    /// FINISHER's dynamics: each band's limiter threshold, a dashed second line with its own
    /// point (HUD `bandCount + b`).
    private func limitID(_ b: Int) -> String? { kind == .finisherDynamics ? "finisher.dyn.lthr\(b + 1)" : nil }

    /// The crossover at band `b`'s top edge (the last band: its bottom edge).
    private func edge(_ b: Int) -> FaceCtl {
        FaceCtl(crossovers[min(b, crossovers.count - 1)], "Crossover", .ring)
    }

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        let b = min(max(index % bandCount, 0), bandCount - 1), n = b + 1
        var h: FaceHUD
        switch kind {
        case .finisherDynamics where index >= bandCount:
            h = FaceHUD(title: bandName(b) + " limit", power: "finisher.dyn.on\(n)",
                        controls: [FaceCtl("finisher.dyn.lthr\(n)", "Threshold", .slider), FaceCtl("finisher.dyn.lratio\(n)", "Ratio", .ring),
                                   FaceCtl("finisher.dyn.latt\(n)", "Attack", .ring), FaceCtl("finisher.dyn.lrel\(n)", "Release", .ring)],
                        more: [FaceCtl("finisher.dyn.lknee\(n)", "Knee", .ring)],
                        foot: [.toggle("finisher.dyn.solo\(n)", "Solo"), .toggle("finisher.dyn.auto", "Auto gain"),
                               .toggle("finisher.dyn.on", "Dynamics")])
        case .finisherDynamics:
            h = FaceHUD(title: bandName(b), power: "finisher.dyn.on\(n)",
                        controls: [FaceCtl("finisher.dyn.cthr\(n)", "Threshold", .slider), FaceCtl("finisher.dyn.cratio\(n)", "Ratio", .ring),
                                   FaceCtl("finisher.dyn.catt\(n)", "Attack", .ring), FaceCtl("finisher.dyn.crel\(n)", "Release", .ring)],
                        more: [FaceCtl("finisher.dyn.cknee\(n)", "Knee", .ring), FaceCtl("finisher.dyn.par\(n)", "Parallel", .ring),
                               FaceCtl("finisher.dyn.gain\(n)", "Gain", .ring), edge(b)],
                        foot: [.toggle("finisher.dyn.solo\(n)", "Solo"), .toggle("finisher.dyn.adaptive", "Adaptive"),
                               .menu("finisher.dyn.detect"), .menu("finisher.dyn.mode"), .toggle("finisher.dyn.on", "Dynamics")])
        case .finisherExciter:
            h = FaceHUD(title: bandName(b), power: "finisher.exc.on\(n)", chip: "finisher.exc.type\(n)",
                        controls: [FaceCtl("finisher.exc.amount\(n)", "Amount", .ring), FaceCtl("finisher.exc.mix\(n)", "Mix", .ring)],
                        more: [edge(b)],
                        foot: [.toggle("finisher.exc.solo\(n)", "Solo"), .menu("finisher.exc.mode"), .toggle("finisher.exc.on", "Exciter")])
        case .finisherImager:
            h = FaceHUD(title: bandName(b), power: "finisher.img.on\(n)",
                        controls: [FaceCtl("finisher.img.width\(n)", "Width", .slider), FaceCtl("finisher.img.st.delay", "Stereoize", .ring)],
                        more: [edge(b)],
                        foot: [.toggle("finisher.img.solo\(n)", "Solo"), .toggle("finisher.img.link", "Link bands"),
                               .toggle("finisher.img.st.on", "Stereoize"), .menu("finisher.img.st.mode"), .toggle("finisher.img.on", "Imager")])
        case .quadpress:
            h = FaceHUD(title: bandName(b),
                        controls: [FaceCtl("quadpress.thresh\(n)", "Threshold", .slider), FaceCtl("quadpress.ratio\(n)", "Ratio", .ring),
                                   FaceCtl("quadpress.attack\(n)", "Attack", .ring)],
                        more: [FaceCtl("quadpress.release\(n)", "Release", .ring), FaceCtl("quadpress.expand\(n)", "Expand", .ring),
                               FaceCtl("quadpress.gain\(n)", "Gain", .ring), edge(b),
                               FaceCtl("quadpress.mix", "Mix", .ring), FaceCtl("quadpress.output", "Output", .slider)],
                        foot: [.toggle("quadpress.bypass\(n)", "Bypass"), .menu("quadpress.detect")],
                        listen: "quadpress.solo\(n)")
        case .multipressor:
            h = FaceHUD(title: bandName(b),
                        controls: [FaceCtl(lineID(b), bandName(b), .slider), FaceCtl("bandpress.ratio", "Ratio", .slider),
                                   FaceCtl("bandpress.release", "Release", .slider)],
                        more: [edge(b), FaceCtl("bandpress.output", "Output", .slider)])
        case .impact:
            let key = ["low", "mid", "high"][b]
            h = FaceHUD(title: bandName(b),
                        controls: [FaceCtl("im.\(key)Atk", "Attack", .ring), FaceCtl("im.\(key)Sus", "Sustain", .ring),
                                   FaceCtl("im.punch", "Punch", .ring)],
                        more: [FaceCtl("im.length", "Length", .ring), FaceCtl("im.sat", "Saturate", .ring), FaceCtl("im.drive", "Drive", .ring),
                               edge(b), FaceCtl("im.mix", "Mix", .ring), FaceCtl("im.output", "Output", .slider)],
                        foot: [.toggle("im.auto", "Auto gain")])
        case .glow:
            h = FaceHUD(title: bandName(b), chip: "satx.mode",
                        controls: [FaceCtl(lineID(b), bandName(b) + " drive", .ring), FaceCtl("satx.output", "Output", .slider)],
                        more: [edge(b)],
                        foot: [.toggle("satx.link", "Link")])
        case .scorch:
            h = FaceHUD(title: bandName(b), chip: "scorch.type\(n)",
                        controls: [FaceCtl("scorch.drive\(n)", "Drive", .ring), FaceCtl("scorch.level\(n)", "Level", .ring)],
                        more: [edge(b), FaceCtl("scorch.mix", "Mix", .ring), FaceCtl("scorch.output", "Output", .slider)],
                        foot: [.toggle("scorch.solo\(n)", "Solo")])
        case .blast:
            h = FaceHUD(title: bandName(b),
                        controls: [FaceCtl("blast.width\(n)", "Width", .slider), FaceCtl("blast.gain\(n)", "Level", .slider)],
                        more: [edge(b), FaceCtl("blast.output", "Output", .slider)],
                        foot: [.toggle("blast.solo\(n)", "Solo")])
        }
        h.accent = Self.inks[b]
        return h
    }

    // MARK: Drawing

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let plot = g
        let fx = FaceFrequency(plot: plot)
        let level = FaceLevel(plot: plot, top: 0, bottom: -72)
        s.fill(g, FaceTone.graph)
        // Column edges from the crossovers, kept in order and inside the plot.
        var edges = [plot.minX]
        for id in crossovers { edges.append(min(max(fx.x(p.value(id)), edges.last! + 8 * k), plot.maxX - 8 * k)) }
        edges.append(plot.maxX)
        let n = bandCount
        for b in 0..<n {
            let col = CGRect(x: edges[b], y: plot.minY, width: edges[b + 1] - edges[b], height: plot.height)
            let lit = picked == b
            s.fadeBand([DrawStripPoint(x: col.minX, top: col.minY, bottom: col.maxY), DrawStripPoint(x: col.maxX, top: col.minY, bottom: col.maxY)],
                       Self.inks[b], from: lit ? 0.24 : 0.10, to: lit ? 0.16 : 0.05, y0: col.minY, y1: col.maxY,
                       x0: col.minX, x1: col.maxX, slices: 6)
            s.text(bandName(b), CGPoint(x: col.midX, y: plot.minY - 14 * k), 13 * k, .semibold, FaceTone.ink, .center)
        }
        // Horizontal rules, and the column edges.
        var rules: [[CGPoint]] = []
        for j in 1..<6 { let y = plot.minY + plot.height * CGFloat(j) / 6; rules.append([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)]) }
        s.lines(rules, max(0.5, 0.55 * k), FaceTone.grid.alpha(0.45))
        s.lines((1..<n).map { [CGPoint(x: edges[$0], y: plot.minY), CGPoint(x: edges[$0], y: plot.maxY)] }, max(0.6, 0.7 * k), FaceTone.ink3.alpha(0.5))
        for (i, id) in crossovers.enumerated() {
            s.text(FaceReadout.hz(p.value(id)), CGPoint(x: edges[i + 1], y: plot.maxY + 21 * k), 12 * k, .regular, FaceTone.ink2, .center)
        }
        drawSpectrum(&s, fx, level, k: k)
        advanceTrail()

        var nodes: [FaceNode] = []
        for b in 0..<n {
            let col = CGRect(x: edges[b], y: plot.minY, width: edges[b + 1] - edges[b], height: plot.height)
            let id = lineID(b), ink = Self.inks[b]
            let y = plot.minY + plot.height * (0.05 + 0.9 * CGFloat(1 - p.norm(id)))
            drawReading(&s, b, col, y, level, fx, k: k, p: p)
            s.line([CGPoint(x: col.minX, y: y), CGPoint(x: col.maxX, y: y)], 1.6 * k, ink, round: false)
            let at = CGPoint(x: col.midX, y: y)
            s.text(Self.short(p.text(id)), CGPoint(x: at.x, y: y - 16 * k), 12 * k, .bold, FaceTone.ink, .center)
            nodes.append(FaceNode(at: at, hud: b, dragY: id, spanY: plot.height * 0.9 / k, ink: ink))
        }
        for b in 0..<n {
            guard let id = limitID(b) else { continue }
            let col = CGRect(x: edges[b], y: plot.minY, width: edges[b + 1] - edges[b], height: plot.height)
            let ink = Self.inks[b]
            let y = plot.minY + plot.height * (0.05 + 0.9 * CGFloat(1 - p.norm(id)))
            var dashes: [[CGPoint]] = []
            var x = col.minX
            while x < col.maxX { dashes.append([CGPoint(x: x, y: y), CGPoint(x: min(x + 5 * k, col.maxX), y: y)]); x += 9 * k }
            s.lines(dashes, 1.2 * k, ink.alpha(0.8))
            let at = CGPoint(x: col.minX + col.width * 0.78, y: y)
            nodes.append(FaceNode(at: at, hud: n + b, dragY: id, spanY: plot.height * 0.9 / k, ink: ink.mix(FaceTone.ink, 0.35)))
        }
        return nodes
    }

    /// A value as the line's label shows it: no space before a percent sign.
    static func short(_ t: String) -> String { t.replacingOccurrences(of: " %", with: "%") }

    private func drawSpectrum(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat) {
        FaceAnalyzer.draw(&s, feed?.spectrum, fx, level, k: k, fill: 0.30)
    }

    /// The band's live number now: QUADPRESS gain reduction (dB, ≤ 0), IMPACT gain (dB), SCORCH
    /// harmonics (%); nil where the plug-in has none for its face.
    private func reading(_ b: Int) -> Float? {
        guard let m = feed?.meters, m.count >= 8 else { return nil }
        switch kind {
        case .quadpress: return m[b]
        case .impact: return m[b]
        case .scorch: return m[b]
        case .finisherDynamics: return m.count > 21 + b ? m[18 + b] : nil
        case .finisherExciter: return m.count > 30 + b ? m[30 + b] : nil
        default: return nil
        }
    }

    /// Keeps each band's reading over time, one step per new column of sound.
    private func advanceTrail() {
        let n = bandCount
        if trail.count != n { trail = Array(repeating: [Float](repeating: 0, count: Self.trailLength), count: n) }
        guard let f = feed, f.history.version != trailClock else { return }
        trailClock = f.history.version
        for b in 0..<n {
            trail[b].removeFirst()
            trail[b].append(reading(b) ?? 0)
        }
    }

    private func drawReading(_ s: inout FaceScene, _ b: Int, _ col: CGRect, _ y: CGFloat, _ level: FaceLevel,
                             _ fx: FaceFrequency, k: CGFloat, p: FaceParams) {
        let ink = Self.inks[b]
        let t = trail.count > b ? trail[b] : []
        func across(_ i: Int) -> CGFloat { col.minX + col.width * CGFloat(i) / CGFloat(max(t.count - 1, 1)) }
        switch kind {
        case .quadpress, .impact, .finisherDynamics:
            // Gain over the last moments across the column: under the line when it pulls down,
            // above it when it lifts (IMPACT), 1 dB = one 60th of the plot.
            guard t.contains(where: { abs($0) > 0.05 }) else { return }
            let perDB = col.height / 60
            let pts = t.indices.map { i in DrawStripPoint(x: across(i), top: min(y, y - CGFloat(t[i]) * perDB), bottom: max(y, y - CGFloat(t[i]) * perDB)) }
            s.fadeBand(pts, ink, from: 0.75, to: 0.35, y0: y - 30 * k, y1: y + 40 * k, x0: col.minX, x1: col.maxX, slices: 5)
        case .glow, .scorch, .finisherExciter:
            // Heat: the band's sound as bars along the foot, as tall as it is driven (COLOR
            // GLOW's DRIVE, SCORCH's measured harmonics).
            guard let sp = feed?.spectrum, sp.hasSound else { return }
            let heat: Double = kind == .glow ? p.value(lineID(b)) / 10 : Double(reading(b) ?? 0) / 100
                * (kind == .finisherExciter ? max(p.value(lineID(b)) / 10, 0.3) : 1)
            guard heat > 0.005 else { return }
            var bars: [CGRect] = []
            let lo = fx.hz(col.minX), hi = fx.hz(col.maxX)
            var hz = lo * pow(2, 1.0 / 12)
            let w = max(1.5, 3.2 * k)
            while hz < hi {
                let x = fx.x(hz)
                if x > col.minX + w && x < col.maxX - w {
                    let fill = max(0, (Double(sp.db[sp.point(hz)]) + 72) / 72)
                    let h = col.height * 0.5 * CGFloat(pow(fill, 1.5) * min(heat * 1.4, 1.5))
                    if h > 0.5 { bars.append(CGRect(x: x - w / 2, y: col.maxY - h, width: w, height: h)) }
                }
                hz *= pow(2, 1.0 / 6)
            }
            var l = DrawLayer(ink.alpha(0.9), .fill, clip: col)
            l.rects = bars
            s.shapes.add(l)
        case .finisherImager:
            // The real picture of the width is FINISHER's vectorscope under the columns.
            break
        case .blast:
            // Width: a cloud of points around the column's middle, spread sideways by WIDTH and
            // as tall as the band is loud.
            let width = p.value(lineID(b)) / 200
            var loud = 0.5
            if let sp = feed?.spectrum, sp.hasSound {
                let mid = sqrt(fx.hz(col.minX) * fx.hz(col.maxX))
                loud = max(0.1, min(1, (Double(sp.db[sp.point(mid)]) + 72) / 60))
            }
            var dots: [CGRect] = []
            var seed: UInt32 = UInt32(b * 7919 + 17)
            func rnd() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed >> 8) / Double(1 << 24) }
            let r = max(0.6, 0.9 * k)
            for _ in 0..<240 {
                let u = rnd() * 2 - 1, v = rnd() * 2 - 1
                let x = col.midX + CGFloat(u * u * u + u * 0.4) / 1.4 * col.width * 0.46 * CGFloat(max(width, 0.04))
                let yy = col.midY + CGFloat(v) * col.height * 0.42 * CGFloat(loud) * CGFloat(sqrt(max(0, 1 - u * u * 0.6)))
                dots.append(CGRect(x: x - r, y: yy - r, width: 2 * r, height: 2 * r))
            }
            var l = DrawLayer(ink.alpha(0.7), .fill, clip: col)
            l.ellipses = dots
            s.shapes.add(l)
        case .multipressor:
            break
        }
    }

    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { nil }
}

// MARK: - The six faces

enum BandFaces {
    static let names = ["MULTIPRESSOR", "QUADPRESS", "IMPACT", "COLOR GLOW", "SCORCH", "BLAST RADIUS"]

    static func make(_ name: String) -> FaceDesign? {
        switch name {
        case "MULTIPRESSOR": return BandFace(name, BandFace.inks[1], kind: .multipressor)
        case "QUADPRESS": return BandFace(name, BandFace.inks[1], kind: .quadpress)
        case "IMPACT": return BandFace(name, BandFace.inks[1], kind: .impact)
        case "COLOR GLOW": return BandFace(name, BandFace.inks[1], kind: .glow)
        case "SCORCH": return BandFace(name, BandFace.inks[1], kind: .scorch)
        case "BLAST RADIUS": return BandFace(name, BandFace.inks[1], kind: .blast)
        default: return nil
        }
    }
}
