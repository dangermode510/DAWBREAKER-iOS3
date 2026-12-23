// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: the last four seconds of the sound, and what the plug-in did to it
//
// COMPRESSOR, LIMITER, ADAPTIVE LIMITER, EXPANDER, NOISE GATE, ENVELOPER and CLIP DISTORTION
// share one display: the gain change line along the top (measured, output against input), the
// waveform below it on a dB scale (what came out in the face's colour, what was taken away in
// grey), and the plug-in's level line (ceiling or threshold) as a solid line above the middle and
// a dashed one below. Points: on the level line (drag it up or down), or on the gain line's
// deepest dips (each opens the HUD).

final class DynamicsFace: FaceDesign {
    enum Wave { case compress, gate, clip }
    enum Level {
        case none
        /// A level line at this many dB (read from the plug-in), dragged by `drag`; `invert`:
        /// the line goes down as the parameter goes up (CLIP DISTORTION's DRIVE lowers its ceiling).
        case line(label: String, db: (FaceParams) -> Double, drag: String, invert: Bool)
    }

    let name: String
    let accent: FaceInk
    let title: String
    let wave: Wave
    let level: Level
    let huds: [FaceHUD]
    /// The plug-in's fixed gains, in dB, taken out of the measured gain change.
    let fixedGain: (FaceParams) -> Double
    /// Points on the gain line (0: one point on the level line instead).
    let dips: Int
    var history: FaceHistory?
    /// A fixed readout (top right) in place of the measured one.
    var readout: String?

    init(_ name: String, _ accent: FaceInk, title: String, wave: Wave, level: Level, dips: Int = 0,
         fixedGain: @escaping (FaceParams) -> Double = { _ in 0 }, huds: [FaceHUD]) {
        self.name = name
        self.accent = accent
        self.title = title
        self.wave = wave
        self.level = level
        self.dips = dips
        self.fixedGain = fixedGain
        self.huds = huds
    }

    func titles(_ p: FaceParams) -> (String, String) {
        if let readout { return (title, readout) }
        switch level {
        case .none:
            let gr = history.map { h in h.gainChange(offset: fixedGain(p)).suffix(12).min() ?? 0 } ?? 0
            return (title, String(format: "%.1f dB", gr).replacingOccurrences(of: "-", with: "−"))
        case .line(let label, let db, _, _):
            return (title, label + "\t" + FaceReadout.db(db(p), places: abs(db(p)) < 10 && db(p).rounded() != db(p) ? 1 : 0))
        }
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD { huds[min(max(index, 0), huds.count - 1)] }

    /// Height (fraction of the 0 dBFS height) of a peak: the square root of its size, so quiet
    /// tails and a −24 dB threshold still read while a full-scale peak stays in the graph.
    @inline(__always) static func lift(_ v: Float) -> CGFloat { CGFloat(sqrt(min(abs(v), 2))) }

    @inline(__always) static func lift(db: Double) -> CGFloat { CGFloat(sqrt(pow(10, db / 20))) }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let a = accent
        // The graph's glass: the face's colour from the top, fading out.
        s.fill(g, FaceTone.graph)
        let full = [DrawStripPoint(x: g.minX, top: g.minY, bottom: g.maxY), DrawStripPoint(x: g.maxX, top: g.minY, bottom: g.maxY)]
        s.fadeBand(full, a, from: 0.07, to: 0, y0: g.minY, y1: g.minY + g.height * 0.6, x0: g.minX, x1: g.maxX, slices: 10)
        FaceGrid.draw(&s, g, columns: 16, rows: 6, k: k)
        let mid = g.minY + g.height * 0.55
        s.fill(CGRect(x: g.minX, y: mid - 0.4 * k, width: g.width, height: 0.8 * k), FaceTone.ink.alpha(0.35))
        let amp = g.height * 0.28
        let n = history?.count ?? 0
        let colW = n > 0 ? g.width / CGFloat(n) : g.width

        // Waveforms: one band per side, the face's colour over the grey.
        var levelDB: Double?
        if case .line(_, let db, _, _) = level { levelDB = db(p) }
        if let h = history, n > 1 {
            var grey: [DrawStripPoint] = [], lit: [DrawStripPoint] = [], over: [DrawStripPoint] = []
            grey.reserveCapacity(n); lit.reserveCapacity(n)
            let lineLift = levelDB.map { Self.lift(db: $0) * amp }
            for i in 0..<n {
                let c = h.at(i)
                let x = g.minX + (CGFloat(i) + 0.5) * colW
                let inUp = Self.lift(c.inHigh) * amp, inDown = Self.lift(c.inLow) * amp
                let outUp = Self.lift(c.outHigh) * amp, outDown = Self.lift(c.outLow) * amp
                switch wave {
                case .compress:
                    grey.append(DrawStripPoint(x: x, top: mid - inUp, bottom: mid + inDown))
                    lit.append(DrawStripPoint(x: x, top: mid - outUp, bottom: mid + outDown))
                case .gate:
                    grey.append(DrawStripPoint(x: x, top: mid - inUp, bottom: mid + inDown))
                    // Lit only where the gate is open (the output is near the input).
                    let open = FaceHistory.db(c.outSquare) - FaceHistory.db(c.inSquare) > -6
                    lit.append(DrawStripPoint(x: x, top: open ? mid - outUp : mid, bottom: open ? mid + outDown : mid))
                case .clip:
                    let cap = lineLift ?? amp
                    lit.append(DrawStripPoint(x: x, top: mid - min(inUp, cap), bottom: mid + min(inDown, cap)))
                    over.append(DrawStripPoint(x: x, top: mid - inUp, bottom: mid + inDown))
                }
            }
            // Each column a thin bar with a gap beside it, as a sample-accurate view reads.
            let bar = max(0.6, colW * 0.62)
            func bars(_ list: [DrawStripPoint], _ ink: FaceInk) {
                var l = DrawLayer(ink, .fill, clip: g)
                l.rects = list.compactMap { q in
                    q.bottom - q.top < 0.3 ? nil : CGRect(x: q.x - bar / 2, y: q.top, width: bar, height: q.bottom - q.top)
                }
                s.shapes.add(l)
            }
            switch wave {
            case .compress, .gate:
                bars(grey, FaceTone.wave.alpha(0.5))
                bars(lit, a.alpha(0.82))
            case .clip:
                bars(over, a.alpha(0.85))
                bars(lit, FaceTone.ink.mix(a, 0.12).alpha(0.82))
            }
        }

        // The level line, solid above and dashed below.
        var nodes: [FaceNode] = []
        if case .line(_, _, let drag, let invert) = level, let db = levelDB {
            let y = mid - Self.lift(db: db) * amp, y2 = mid + Self.lift(db: db) * amp
            s.line([CGPoint(x: g.minX, y: y), CGPoint(x: g.maxX, y: y)], 1.6 * k, a, round: false)
            var dashes: [[CGPoint]] = []
            var x = g.minX
            while x < g.maxX {
                dashes.append([CGPoint(x: x, y: y2), CGPoint(x: min(x + 5 * k, g.maxX), y: y2)])
                x += 9 * k
            }
            s.lines(dashes, 1 * k, a.alpha(0.85))
            if dips == 0 {
                nodes.append(FaceNode(at: CGPoint(x: g.minX + g.width * 0.66, y: y), hud: 0, dragX: nil, dragY: drag,
                                      spanY: 260, invertY: invert))
            }
        }

        // The gain line along the top: 0 dB at 9 % down, 12 dB of travel over 16 %.
        let rest = g.minY + g.height * 0.092, travel = g.height * 0.16
        let gains = history?.gainChange(offset: fixedGain(p)) ?? []
        var line: [CGPoint] = []
        var area: [DrawStripPoint] = []
        if gains.count > 1 {
            line.reserveCapacity(gains.count)
            for (i, gr) in gains.enumerated() {
                let x = g.minX + (CGFloat(i) + 0.5) * colW
                let y = rest + CGFloat(min(12, -gr) / 12) * travel
                line.append(CGPoint(x: x, y: y))
                area.append(DrawStripPoint(x: x, top: g.minY, bottom: y))
            }
        } else {
            line = [CGPoint(x: g.minX, y: rest), CGPoint(x: g.maxX, y: rest)]
            area = [DrawStripPoint(x: g.minX, top: g.minY, bottom: rest), DrawStripPoint(x: g.maxX, top: g.minY, bottom: rest)]
        }
        s.fadeBand(area, a, from: 0.13, to: 0.03, y0: g.minY, y1: rest + travel, x0: g.minX, x1: g.maxX, slices: 6)
        s.line(line, 1.8 * k, a, round: true, clip: g)

        if dips > 0 {
            // The deepest dips, apart from each other; evenly placed when there is no sound.
            var picks: [Int] = []
            if gains.count > 1, (gains.min() ?? 0) < -0.3 {
                let order = gains.indices.sorted { gains[$0] < gains[$1] }
                let apart = gains.count / (dips * 2)
                for i in order where picks.count < dips && !picks.contains(where: { abs($0 - i) < apart }) {
                    if gains[i] < -0.3 { picks.append(i) }
                }
            }
            if picks.count < dips {
                picks = (0..<dips).map { (gains.count > 1 ? gains.count : 100) * (2 * $0 + 1) / (2 * dips) }
            }
            for i in picks.sorted() {
                let at = gains.count > 1 ? line[min(i, line.count - 1)] : CGPoint(x: g.minX + g.width * CGFloat(i) / 100, y: rest)
                nodes.append(FaceNode(at: at, hud: 0, dragX: nil, dragY: dragForDips, spanY: 260))
            }
        }
        FaceTimeAxis.time(&s, g, k: k)
        return nodes
    }

    /// What dragging a point on the gain line moves (more = deeper).
    var dragForDips: String?
}

// MARK: - Shared display pieces

enum FaceGrid {
    static func draw(_ s: inout FaceScene, _ g: CGRect, columns: Int, rows: Int, k: CGFloat, ink: FaceInk = FaceTone.grid) {
        var l: [[CGPoint]] = []
        for i in 0...columns {
            let x = g.minX + g.width * CGFloat(i) / CGFloat(columns)
            l.append([CGPoint(x: x, y: g.minY), CGPoint(x: x, y: g.maxY)])
        }
        for j in 0...rows {
            let y = g.minY + g.height * CGFloat(j) / CGFloat(rows)
            l.append([CGPoint(x: g.minX, y: y), CGPoint(x: g.maxX, y: y)])
        }
        s.lines(l, max(0.5, 0.55 * k), ink.alpha(0.55))
    }
}

enum FaceTimeAxis {
    /// −4 s … Now under the graph.
    static func time(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, seconds: Int = 4) {
        let y = g.maxY + 21 * k
        for i in 0...seconds {
            let x = g.minX + g.width * CGFloat(i) / CGFloat(seconds)
            let t = i == seconds ? "Now" : "−\(seconds - i) s"
            let align: FaceAlign = i == 0 ? .left : i == seconds ? .right : .center
            s.text(t, CGPoint(x: x, y: y), 12 * k, .regular, FaceTone.ink2, align)
        }
    }
}

enum FaceReadout {
    static func db(_ v: Double, places: Int = 1) -> String {
        let t = String(format: "%.\(places)f dB", v)
        return t.replacingOccurrences(of: "-", with: "−")
    }
}

// MARK: - The seven faces

enum DynamicsFaces {
    static let cyan = FaceInk.rgb(0, 219, 253)
    static let amber = FaceInk.rgb(254, 194, 0)
    static let blue = FaceInk.rgb(48, 138, 255)
    static let green = FaceInk.rgb(1, 238, 146)
    static let orange = FaceInk.rgb(255, 127, 28)
    static let red = FaceInk.rgb(255, 52, 85)

    static func make(_ name: String) -> FaceDesign? {
        switch name {
        case "COMPRESSOR":
            let f = DynamicsFace(name, cyan, title: "Gain reduction", wave: .compress, level: .none, dips: 3,
                                 fixedGain: { $0.value("press.input") + $0.value("press.output") },
                                 huds: [FaceHUD(title: "Compression", chip: "press.ratio",
                                                controls: [FaceCtl("press.input", "Input", .slider), FaceCtl("press.attack", "Attack", .ring),
                                                           FaceCtl("press.release", "Release", .ring)],
                                                more: [FaceCtl("press.mix", "Mix", .slider), FaceCtl("press.output", "Output", .slider)])])
            f.dragForDips = "press.input"
            return f
        case "ADAPTIVE LIMITER":
            return DynamicsFace(name, amber, title: "Peak control", wave: .compress,
                                level: .line(label: "Ceiling", db: { $0.value("master.ceiling") }, drag: "master.ceiling", invert: false),
                                fixedGain: { $0.value("master.loudness") },
                                huds: [FaceHUD(title: "Ceiling",
                                               controls: [FaceCtl("master.loudness", "Loudness", .slider), FaceCtl("master.ceiling", "Ceiling", .slider),
                                                          FaceCtl("master.glue", "Glue", .ring)],
                                               more: [FaceCtl("master.width", "Width", .slider), FaceCtl("master.air", "Air", .ring)])])
        case "LIMITER":
            return DynamicsFace(name, amber, title: "Peak control", wave: .compress,
                                level: .line(label: "Ceiling", db: { $0.value("brick.ceiling") }, drag: "brick.ceiling", invert: false),
                                fixedGain: { $0.value("brick.gain") },
                                huds: [FaceHUD(title: "Ceiling",
                                               controls: [FaceCtl("brick.gain", "Gain", .slider), FaceCtl("brick.ceiling", "Ceiling", .slider),
                                                          FaceCtl("brick.release", "Release", .ring)])])
        case "EXPANDER", "NOISE GATE":
            return DynamicsFace(name, name == "EXPANDER" ? blue : green, title: "Detector", wave: .gate,
                                level: .line(label: "Threshold", db: { $0.value("silence.threshold") }, drag: "silence.threshold", invert: false),
                                huds: [FaceHUD(title: "Gate",
                                               controls: [FaceCtl("silence.threshold", "Threshold", .slider), FaceCtl("silence.range", "Range", .slider),
                                                          FaceCtl("silence.attack", "Attack", .ring)],
                                               more: [FaceCtl("silence.hold", "Hold", .ring), FaceCtl("silence.release", "Release", .ring)])])
        case "ENVELOPER":
            let f = DynamicsFace(name, orange, title: "Transient shape", wave: .compress, level: .none, dips: 3,
                                 fixedGain: { $0.value("transient.output") },
                                 huds: [FaceHUD(title: "Sustain",
                                                controls: [FaceCtl("transient.attack", "Attack", .ring), FaceCtl("transient.sustain", "Sustain", .ring),
                                                           FaceCtl("transient.output", "Output", .slider)])])
            f.dragForDips = "transient.attack"
            f.readout = "Attack / sustain"
            return f
        case "CLIP DISTORTION":
            return DynamicsFace(name, red, title: "Clipped peaks", wave: .clip,
                                level: .line(label: "Ceiling", db: { -$0.value("edge.drive") }, drag: "edge.drive", invert: true),
                                fixedGain: { $0.value("edge.output") },
                                huds: [FaceHUD(title: "Clip",
                                               controls: [FaceCtl("edge.drive", "Drive", .ring), FaceCtl("edge.shape", "Soft", .ring),
                                                          FaceCtl("edge.output", "Output", .slider)])])
        default:
            return nil
        }
    }

    static let names = ["COMPRESSOR", "ADAPTIVE LIMITER", "LIMITER", "EXPANDER", "NOISE GATE", "ENVELOPER", "CLIP DISTORTION"]
}
