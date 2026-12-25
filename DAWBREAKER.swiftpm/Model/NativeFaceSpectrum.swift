// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: the spectrum, and what the plug-in does to it
//
// TRUEPHASE EQ, MIRROR EQ, DEFUSE, DE-ESSER, SPECTRAL PRESS, EXCITER, FORMANT, RESONANCE,
// SHRAPNEL and HUSH share one display: a log frequency axis (20 Hz … 20 kHz) under a dB scale on
// the right, the live spectrum in grey, and over it the plug-in's own drawing in its colour:
// EQ bands and their sum, the cuts a reducer makes (read from the plug-in), a match or formant
// curve, a gate or de-esser band, harmonics, resonators. Points sit on that drawing; each opens
// its HUD and drags what it stands for.

/// What the faces take from the plug-ins' own code, handed in by the app (UI/NativeFaceView.swift)
/// so the drawing is the plug-in's maths, never a copy of it.
struct SpectrumMaths {
    /// TRUEPHASE EQ: band `b`'s response (dB) at `hz` for its frequency, gain (slope step on the
    /// cut bands) and Q.
    var eqBand: (_ b: Int, _ f: Double, _ g: Double, _ q: Double, _ hz: Double) -> Double
    /// RESONANCE: the resonators' frequencies (Hz) for the face's values.
    var resonators: (FaceParams) -> [Double]
    /// FORMANT: the tilt's gain (dB) at `hz` for TILT (%).
    var formantTilt: (_ tilt: Double, _ hz: Double) -> Double
}

/// The frequency axis: 20 Hz at the plot's left, 20 kHz at its right, evenly in octaves.
struct FaceFrequency {
    let plot: CGRect
    static let octaves = log2(1000.0)

    func x(_ hz: Double) -> CGFloat {
        plot.minX + plot.width * CGFloat(log2(max(hz, 1) / 20) / Self.octaves)
    }

    func hz(_ x: CGFloat) -> Double { 20 * pow(2, Double((x - plot.minX) / plot.width) * Self.octaves) }

    /// Points a sideways drag takes for a whole travel of a frequency parameter (log travel
    /// from `lo` to `hi`), in design units.
    func span(_ lo: Double, _ hi: Double, k: CGFloat) -> CGFloat {
        plot.width * CGFloat(log2(hi / lo) / Self.octaves) / k
    }
}

/// A dB scale: `top` at the plot's top, `bottom` at its foot.
struct FaceLevel {
    let plot: CGRect
    let top: Double, bottom: Double

    func y(_ db: Double) -> CGFloat {
        plot.minY + plot.height * CGFloat((top - min(max(db, bottom - 40), top + 40)) / (top - bottom))
    }

    /// Points per dB.
    var perDB: CGFloat { plot.height / CGFloat(top - bottom) }
}

final class SpectrumFace: FaceDesign, FaceFed {
    enum Kind {
        case eq, mirror, defuse, deesser, press, exciter, formant, resonance, shrapnel, hush
    }

    let name: String
    let accent: FaceInk
    let kind: Kind
    let maths: SpectrumMaths
    var feed: FaceFeed?
    /// Each point's frequency as last drawn (the HUD titles name it).
    private var pointHz: [Double] = []

    init(_ name: String, _ accent: FaceInk, kind: Kind, maths: SpectrumMaths) {
        self.name = name
        self.accent = accent
        self.kind = kind
        self.maths = maths
    }

    var titleRoom: CGFloat { kind == .eq ? 12 : 42 }
    var axisRoom: CGFloat { 33 }
    /// The readout ends where the plot does, clear of the dB labels.
    var readoutInset: CGFloat { 17 + 44 }

    // MARK: Titles and HUDs

    func titles(_ p: FaceParams) -> (String, String) {
        switch kind {
        case .eq: return ("", "")
        case .mirror: return ("Match curve", p.text("mirror.learn").capitalized)
        case .defuse: return ("Resonance reduction", p.text("defuse.mode").capitalized)
        case .deesser: return ("Sibilance", p.on("sibil.split") ? "Split" : "Wideband")
        case .press: return ("Spectral reduction", p.text("sp.stereo").capitalized)
        case .exciter: return ("Harmonics", p.text("exciter.color").capitalized)
        case .formant: return ("Vocal envelope", "Shift\t" + p.text("formant.shift"))
        case .resonance:
            let key = p.on("rs.songkey") ? "Song key" : p.text("rs.root") + " " + p.text("rs.scale").lowercased()
            return ("Resonators", key)
        case .shrapnel: return ("Spectral gate", "Threshold\t" + p.text("shrapnel.threshold"))
        case .hush: return ("Noise profile", p.text("hush.mode").capitalized)
        }
    }

    static let bandNames = ["Low cut", "Low shelf", "Bell", "Bell", "Bell", "Bell", "High shelf", "High cut"]
    static let bandInks: [FaceInk] = [.rgb(1, 238, 146), .rgb(48, 138, 255), .rgb(255, 52, 85), .rgb(170, 90, 255),
                                      .rgb(0, 219, 253), .rgb(255, 127, 28), .rgb(254, 194, 0), .rgb(1, 210, 130)]

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        let hz = index >= 0 && index < pointHz.count ? pointHz[index] : 1000
        let at = FaceReadout.hz(hz)
        switch kind {
        case .eq:
            let b = min(max(index, 0), 7), n = b + 1
            let cut = b == 0 || b == 7
            return FaceHUD(title: "Band \(n)  " + Self.bandNames[b], power: "truephase.on\(n)",
                           chip: cut ? "truephase.gain\(n)" : nil,
                           controls: [FaceCtl("truephase.freq\(n)", "Frequency", .ring)]
                               + (cut ? [] : [FaceCtl("truephase.gain\(n)", "Gain", .ring)])
                               + [FaceCtl("truephase.q\(n)", "Q", .ring)],
                           more: [FaceCtl("truephase.output", "Output", .slider)],
                           foot: [.menu("truephase.view")], accent: Self.bandInks[b])
        case .mirror:
            return FaceHUD(title: "Match", chip: "mirror.learn",
                           controls: [FaceCtl("mirror.amount", "Apply", .slider), FaceCtl("mirror.smooth", "Smoothing", .slider),
                                      FaceCtl("mirror.range", "Max gain", .slider), FaceCtl("mirror.output", "Output", .slider)],
                           more: [FaceCtl("mirror.lowcut", "Low limit", .ring), FaceCtl("mirror.highcut", "High limit", .ring)],
                           foot: [.toggle("mirror.on", "Match")])
        case .defuse:
            return FaceHUD(title: at,
                           controls: [FaceCtl("defuse.depth", "Depth", .ring), FaceCtl("defuse.sharp", "Sharpness", .ring),
                                      FaceCtl("defuse.select", "Selectivity", .ring)],
                           more: [FaceCtl("defuse.attack", "Attack", .ring), FaceCtl("defuse.release", "Release", .ring),
                                  FaceCtl("defuse.low", "Focus low", .ring), FaceCtl("defuse.high", "Focus high", .ring),
                                  FaceCtl("defuse.mix", "Mix", .ring)],
                           foot: [.toggle("defuse.delta", "Delta"), .menu("defuse.mode")])
        case .deesser:
            return FaceHUD(title: "Sibilance",
                           controls: [FaceCtl("sibil.frequency", "Frequency", .ring), FaceCtl("sibil.threshold", "Threshold", .slider),
                                      FaceCtl("sibil.range", "Range", .slider)],
                           foot: [.toggle("sibil.listen", "Listen"), .toggle("sibil.split", "Split")])
        case .press:
            return FaceHUD(title: at, chip: "sp.mode",
                           controls: [FaceCtl("sp.threshold", "Threshold", .slider), FaceCtl("sp.tilt", "Tilt", .ring),
                                      FaceCtl("sp.ratio", "Ratio", .ring)],
                           more: [FaceCtl("sp.range", "Range", .ring), FaceCtl("sp.attack", "Attack", .ring),
                                  FaceCtl("sp.release", "Release", .ring), FaceCtl("sp.smooth", "Smoothing", .ring),
                                  FaceCtl("sp.mix", "Mix", .ring), FaceCtl("sp.output", "Output", .slider)],
                           foot: [.toggle("sp.delta", "Delta"), .menu("sp.stereo")])
        case .exciter:
            return FaceHUD(title: "Harmonics", chip: "exciter.color",
                           controls: [FaceCtl("exciter.frequency", "Frequency", .ring), FaceCtl("exciter.drive", "Drive", .ring),
                                      FaceCtl("exciter.harmonics", "Harmonics", .ring), FaceCtl("exciter.mix", "Mix", .ring)],
                           more: [FaceCtl("exciter.output", "Output", .slider)])
        case .formant:
            return FaceHUD(title: "Formants",
                           controls: [FaceCtl("formant.shift", "Shift", .ring), FaceCtl("formant.tilt", "Tilt", .ring),
                                      FaceCtl("formant.pitch", "Pitch", .ring), FaceCtl("formant.mix", "Mix", .ring)],
                           more: [FaceCtl("formant.drive", "Drive", .ring), FaceCtl("formant.output", "Output", .slider)],
                           foot: [.toggle("formant.link", "Link"), .toggle("formant.robot", "Robot")])
        case .resonance:
            return FaceHUD(title: "Voice \(min(max(index, 0), 15) + 1)", chip: "rs.root",
                           controls: [FaceCtl("rs.voices", "Voices", .ring), FaceCtl("rs.stretch", "Stretch", .ring),
                                      FaceCtl("rs.decay", "Decay", .ring), FaceCtl("rs.damp", "Damping", .ring)],
                           more: [FaceCtl("rs.amount", "Amount", .ring), FaceCtl("rs.tone", "Tone", .ring),
                                  FaceCtl("rs.transient", "Transients", .ring), FaceCtl("rs.width", "Width", .ring),
                                  FaceCtl("rs.mix", "Mix", .ring), FaceCtl("rs.output", "Output", .slider)],
                           foot: [.menu("rs.mode"), .menu("rs.octave")]
                               + resonanceNotes(p) + [.toggle("rs.songkey", "Song key")])
        case .shrapnel:
            return FaceHUD(title: "Gate band",
                           controls: [FaceCtl("shrapnel.center", "Center", .slider), FaceCtl("shrapnel.width", "Bandwidth", .ring),
                                      FaceCtl("shrapnel.threshold", "Threshold", .slider)],
                           more: [FaceCtl("shrapnel.super", "Above", .ring), FaceCtl("shrapnel.sub", "Below", .ring),
                                  FaceCtl("shrapnel.outside", "Outside", .ring), FaceCtl("shrapnel.smooth", "Smooth", .ring),
                                  FaceCtl("shrapnel.rate", "Sweep rate", .ring), FaceCtl("shrapnel.depth", "Sweep depth", .ring),
                                  FaceCtl("shrapnel.mix", "Mix", .ring)])
        case .hush:
            return FaceHUD(title: at,
                           controls: [FaceCtl("hush.noise", "Denoise", .ring), FaceCtl("hush.sense", "Sensitivity", .slider),
                                      FaceCtl("hush.verb", "Dereverb", .ring)],
                           more: [FaceCtl("hush.adapt", "Adapt", .ring), FaceCtl("hush.decay", "Room decay", .ring),
                                  FaceCtl("hush.early", "Early", .ring), FaceCtl("hush.smooth", "Smoothing", .ring),
                                  FaceCtl("hush.output", "Output", .slider)],
                           foot: [.menu("hush.mode"), .menu("hush.listen")])
        }
    }

    /// RESONANCE tunes by SCALE or CHORD in those modes; the harmonic modes need neither.
    private func resonanceNotes(_ p: FaceParams) -> [FaceFoot] {
        switch Int(p.value("rs.mode").rounded()) {
        case 0: return [.menu("rs.scale")]
        case 1: return [.menu("rs.chord")]
        default: return []
        }
    }

    // MARK: Drawing

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let plot = CGRect(x: g.minX, y: g.minY, width: g.width - 44 * k, height: g.height)
        let fx = FaceFrequency(plot: plot)
        let spectrumLevel = FaceLevel(plot: plot, top: 0, bottom: -72)
        let level = kind == .eq ? FaceLevel(plot: plot, top: eqRange(p), bottom: -eqRange(p)) : spectrumLevel
        s.fill(g, FaceTone.graph)
        Self.grid(&s, fx, level, k: k, step: kind == .eq ? eqRange(p) / 4 : 9)
        drawSpectrum(&s, fx, spectrumLevel, k: k)
        pointHz.removeAll(keepingCapacity: true)
        let nodes: [FaceNode]
        switch kind {
        case .eq: nodes = drawEQ(&s, fx, level, k: k, p: p, picked: picked)
        case .mirror: nodes = drawMirror(&s, fx, level, k: k, p: p)
        case .defuse, .press, .hush: nodes = drawCuts(&s, fx, level, k: k, p: p)
        case .deesser: nodes = drawDeesser(&s, fx, level, k: k, p: p)
        case .exciter: nodes = drawExciter(&s, fx, level, k: k, p: p)
        case .formant: nodes = drawFormant(&s, fx, level, k: k, p: p)
        case .resonance: nodes = drawResonance(&s, fx, level, k: k, p: p)
        case .shrapnel: nodes = drawShrapnel(&s, fx, level, k: k, p: p)
        }
        if kind == .eq { drawMeter(&s, g, k: k) }
        return nodes
    }

    /// TRUEPHASE EQ's scale: ±12 dB, ±24 once any band goes past 12.
    private func eqRange(_ p: FaceParams) -> Double {
        for n in 2...7 where abs(p.value("truephase.gain\(n)")) > 12 { return 24 }
        return 12
    }

    static func grid(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, step: Double,
                     axisInk: FaceInk = FaceTone.ink2, signedGain: Bool = false) {
        let plot = fx.plot
        var minor: [[CGPoint]] = [], major: [[CGPoint]] = []
        var decade = 10.0
        while decade < 20_000 {
            for m in 1...9 {
                let f = decade * Double(m)
                guard f >= 20, f <= 20_000 else { continue }
                let x = fx.x(f)
                let line = [CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)]
                if m == 1 || m == 2 || m == 5 || (decade == 10 && m == 3) { major.append(line) } else { minor.append(line) }
            }
            decade *= 10
        }
        var db = level.top
        while db >= level.bottom - 0.01 {
            let y = level.y(db)
            major.append([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)])
            let t = db > 0.01 && (signedGain || (level.top < 30 && level.bottom < 0 && level.top > 0)) ? String(format: "+%.0f", db) : String(format: "%.0f", db)
            s.text(t.replacingOccurrences(of: "-", with: "−"), CGPoint(x: plot.maxX + 9 * k, y: y + 4.5 * k), 12 * k, .regular, axisInk)
            db -= step
        }
        s.lines(minor, max(0.5, 0.5 * k), FaceTone.grid.alpha(0.3))
        s.lines(major, max(0.5, 0.55 * k), FaceTone.grid.alpha(0.6))
        for f in [30.0, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000] {
            s.text(FaceReadout.axisHz(f), CGPoint(x: fx.x(f), y: plot.maxY + 21 * k), 12 * k, .regular, FaceTone.ink2, .center)
        }
    }

    private func drawSpectrum(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat) {
        FaceAnalyzer.draw(&s, feed?.spectrum, fx, level, k: k)
    }

    /// A curve filled from `base` (a dB level) to the curve, its line on top.
    private func curve(_ s: inout FaceScene, _ pts: [CGPoint], base: CGFloat, _ ink: FaceInk, k: CGFloat,
                       fill: Double = 0.22, width: CGFloat = 2, plot: CGRect) {
        guard pts.count > 1 else { return }
        let band = pts.map { DrawStripPoint(x: $0.x, top: min($0.y, base), bottom: max($0.y, base)) }
        s.band(band, ink.alpha(fill), clip: plot)
        s.line(pts, width * k, ink, round: true, clip: plot)
    }

    private func sampled(_ fx: FaceFrequency, count: Int = 200, _ f: (Double) -> Double, _ level: FaceLevel) -> [CGPoint] {
        (0..<count).map { i in
            let x = fx.plot.minX + fx.plot.width * CGFloat(i) / CGFloat(count - 1)
            return CGPoint(x: x, y: level.y(f(fx.hz(x))))
        }
    }

    // MARK: TRUEPHASE EQ

    private func drawEQ(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let zero = level.y(0)
        func band(_ b: Int) -> (Double) -> Double {
            let n = b + 1
            let f = p.value("truephase.freq\(n)"), g = p.value("truephase.gain\(n)"), q = p.value("truephase.q\(n)")
            return { hz in self.maths.eqBand(b, f, g, q, hz) }
        }
        let on = (0..<8).map { p.on("truephase.on\($0 + 1)") }
        // Each band's own shape, faint, in its colour; the sum bright on top.
        for b in 0..<8 where on[b] {
            let pts = sampled(fx, count: 140, band(b), level)
            let lit = picked == b
            curve(&s, pts, base: zero, Self.bandInks[b], k: k, fill: lit ? 0.26 : 0.13, width: lit ? 1.4 : 0.9, plot: fx.plot)
        }
        s.line([CGPoint(x: fx.plot.minX, y: zero), CGPoint(x: fx.plot.maxX, y: zero)], max(0.8, 1 * k), FaceTone.ink2.alpha(0.55), round: false)
        let bands = (0..<8).filter { on[$0] }.map(band)
        let sum = sampled(fx, count: 260, { hz in bands.reduce(0) { $0 + $1(hz) } }, level)
        let gold = FaceInk.rgb(255, 214, 10)
        s.line(sum, 5 * k, gold.alpha(0.16), round: true, clip: fx.plot)
        s.line(sum, 2.2 * k, gold, round: true, clip: fx.plot)
        if let b = picked, b < 8 {
            let x = fx.x(p.value("truephase.freq\(b + 1)"))
            var dashes: [[CGPoint]] = []
            var y = fx.plot.minY
            while y < fx.plot.maxY { dashes.append([CGPoint(x: x, y: y), CGPoint(x: x, y: min(y + 3 * k, fx.plot.maxY))]); y += 6 * k }
            s.lines(dashes, max(0.7, 0.8 * k), Self.bandInks[b].alpha(0.7))
        }
        var nodes: [FaceNode] = []
        for b in 0..<8 {
            let n = b + 1, f = p.value("truephase.freq\(n)")
            pointHz.append(f)
            let cut = b == 0 || b == 7
            nodes.append(FaceNode(at: CGPoint(x: fx.x(f), y: min(max(level.y(band(b)(f)), fx.plot.minY), fx.plot.maxY)), hud: b,
                                  dragX: "truephase.freq\(n)", dragY: cut ? nil : "truephase.gain\(n)",
                                  spanX: fx.span(20, 20_000, k: k), spanY: level.perDB * 48 / k,
                                  ink: Self.bandInks[b], dim: !on[b]))
        }
        return nodes
    }

    /// The output meter at the right edge: the last column's peaks, left and right as one.
    private func drawMeter(_ s: inout FaceScene, _ g: CGRect, k: CGFloat) {
        let x = g.maxX + 4 * k, top = g.minY - 10 * k, h = g.maxY - top
        let peak: Float = feed.map { f in
            let c = f.history.at(f.history.count - 1)
            return max(abs(c.outLow), abs(c.outHigh))
        } ?? 0
        let db = peak > 1e-6 ? 20 * log10(Double(peak)) : -120
        let t = CGFloat(min(max((db + 60) / 60, 0), 1))
        for (i, shade) in [(0, 1.0), (1, 0.92)] {
            let r = CGRect(x: x + CGFloat(i) * 5 * k, y: top, width: 3 * k, height: h)
            s.fill(r, FaceTone.track.alpha(0.35))
            let lit = CGRect(x: r.minX, y: r.maxY - h * t * CGFloat(shade), width: r.width, height: h * t * CGFloat(shade))
            s.fill(lit, FaceInk.rgb(1, 200, 110), clip: CGRect(x: r.minX, y: top + h * 0.25, width: r.width, height: h * 0.75))
            s.fill(lit, FaceInk.rgb(254, 194, 0), clip: CGRect(x: r.minX, y: top + h * 0.08, width: r.width, height: h * 0.17))
            s.fill(lit, FaceInk.rgb(255, 52, 85), clip: CGRect(x: r.minX, y: top, width: r.width, height: h * 0.08))
        }
    }

    // MARK: Reducers (DEFUSE, SPECTRAL PRESS, HUSH)

    /// The plug-in's cut per display band (dB, 0 or less) and each band's centre frequency.
    private func cuts(_ p: FaceParams) -> [(hz: Double, db: Double)] {
        let m = feed?.meters ?? []
        switch kind {
        case .defuse:
            // 56 bands from 20 Hz to 20 kHz, the cut as a positive number.
            return (0..<56).map { (b: Int) -> (hz: Double, db: Double) in
                let hz: Double = 20 * pow(1000, (Double(b) + 0.5) / 56)
                let db: Double = b < m.count ? -Double(m[b]) : 0
                return (hz, db)
            }
        case .press, .hush:
            // 20 bands from 40 Hz to 16 kHz; SPECTRAL PRESS from meter 20, HUSH from meter 40.
            let first = kind == .press ? 20 : 40
            return (0..<20).map { (b: Int) -> (hz: Double, db: Double) in
                let hz: Double = 40 * pow(400, (Double(b) + 0.5) / 20)
                let db: Double = first + b < m.count ? Double(m[first + b]) : 0
                return (hz, db)
            }
        default:
            return []
        }
    }

    private func drawCuts(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let rest = level.y(-15)
        // HUSH: the noise it has learned, a filled shape from the foot.
        if kind == .hush, let m = feed?.meters, m.count >= 40, m[20..<40].contains(where: { $0 > -110 }) {
            let pts = (0..<20).map { (b: Int) -> CGPoint in
                let hz: Double = 40 * pow(400, (Double(b) + 0.5) / 20)
                let tilt: Double = 4.5 * log2(hz / 1000)
                let y: CGFloat = min(level.y(Double(m[20 + b]) + tilt), plot.maxY)
                return CGPoint(x: fx.x(hz), y: y)
            }
            let line = FaceGeometry.smooth(pts, per: 6)
            s.band(line.map { DrawStripPoint(x: $0.x, top: $0.y, bottom: plot.maxY) }, a.alpha(0.28), clip: plot)
            s.line(line, 1.2 * k, a.alpha(0.8), round: true, clip: plot)
        }
        let list = cuts(p)
        var pts = [CGPoint(x: plot.minX, y: rest - CGFloat(list.first?.db ?? 0) * level.perDB)]
        for c in list { pts.append(CGPoint(x: fx.x(c.hz), y: rest - CGFloat(c.db) * level.perDB)) }
        pts.append(CGPoint(x: plot.maxX, y: rest - CGFloat(list.last?.db ?? 0) * level.perDB))
        let line = FaceGeometry.smooth(pts, per: 5)
        s.band([DrawStripPoint(x: plot.minX, top: rest - 0.5 * k, bottom: rest + 0.5 * k), DrawStripPoint(x: plot.maxX, top: rest - 0.5 * k, bottom: rest + 0.5 * k)], FaceTone.ink2.alpha(0.35))
        s.fadeBand(line.map { DrawStripPoint(x: $0.x, top: min(rest, $0.y), bottom: max(rest, $0.y)) }, a,
                   from: 0.34, to: 0.18, y0: rest - 40 * k, y1: rest + 120 * k, x0: plot.minX, x1: plot.maxX, slices: 6)
        s.line(line, 2 * k, a, round: true, clip: plot)

        // Points: the deepest cuts, apart from each other; spread evenly while nothing is cut.
        let count = 6
        var picks: [Int] = []
        let order = list.indices.sorted { list[$0].db < list[$1].db }
        let apart = max(1, list.count / (count * 2))
        for i in order where picks.count < count && list[i].db < -0.3 && !picks.contains(where: { abs($0 - i) < apart }) {
            picks.append(i)
        }
        let drag: String, invert: Bool
        switch kind {
        case .defuse: drag = "defuse.depth"; invert = true
        case .press: drag = "sp.threshold"; invert = false
        default: drag = "hush.noise"; invert = true
        }
        var nodes: [FaceNode] = []
        if picks.isEmpty {
            for j in 0..<count {
                let hz = 20 * pow(1000, (Double(j) + 0.5) / Double(count))
                pointHz.append(hz)
                nodes.append(FaceNode(at: CGPoint(x: fx.x(hz), y: rest), hud: j, dragY: drag, spanY: 260, invertY: invert))
            }
        } else {
            for (j, i) in picks.sorted().enumerated() {
                pointHz.append(list[i].hz)
                nodes.append(FaceNode(at: CGPoint(x: fx.x(list[i].hz), y: rest - CGFloat(list[i].db) * level.perDB), hud: j,
                                      dragY: drag, spanY: 260, invertY: invert))
            }
        }
        return nodes
    }

    // MARK: MIRROR EQ

    private func drawMirror(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let curveDB = feed?.curve ?? []
        // The spectrum's envelope as it is (dashed), and with the match curve on it (solid).
        let sp = feed?.spectrum
        let env = sp.flatMap { $0.hasSound ? $0.envelope(octaves: 0.5) : nil }
        let n = 120
        func bandHz(_ b: Int) -> Double { 20 * pow(1000, Double(b) / Double(n - 1)) }
        func envAt(_ hz: Double) -> Double {
            guard let env, let sp else { return -36 }
            let i = sp.point(hz)
            return Double(env[i])
        }
        func matchAt(_ b: Int) -> Double { curveDB.count == n ? curveDB[b] : 0 }
        let before = (0..<n).map { b in CGPoint(x: fx.x(bandHz(b)), y: level.y(envAt(bandHz(b)))) }
        let after = (0..<n).map { b in CGPoint(x: fx.x(bandHz(b)), y: level.y(envAt(bandHz(b)) + matchAt(b))) }
        let between = zip(before, after).map { DrawStripPoint(x: $0.x, top: min($0.y, $1.y), bottom: max($0.y, $1.y)) }
        s.band(between, a.alpha(0.3), clip: plot)
        var dashes: [[CGPoint]] = []
        for i in stride(from: 0, to: before.count - 1, by: 2) { dashes.append([before[i], before[i + 1]]) }
        s.lines(dashes, max(0.8, 1 * k), FaceTone.ink.alpha(0.75), round: true, clip: plot)
        s.line(FaceGeometry.smooth(after, per: 3), 2 * k, a, round: true, clip: plot)
        // Points: the curve's three biggest moves.
        var picks: [Int] = []
        if curveDB.count == n, curveDB.contains(where: { abs($0) > 0.3 }) {
            for i in curveDB.indices.sorted(by: { abs(curveDB[$0]) > abs(curveDB[$1]) })
            where picks.count < 3 && !picks.contains(where: { abs($0 - i) < 15 }) { picks.append(i) }
        } else {
            picks = [24, 60, 96]
        }
        return picks.sorted().map { i in
            pointHz.append(bandHz(i))
            return FaceNode(at: after[i], hud: 0, dragY: "mirror.amount", spanY: 260)
        }
    }

    // MARK: DE-ESSER

    private func drawDeesser(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let f = p.value("sibil.frequency"), thr = p.value("sibil.threshold"), range = p.value("sibil.range")
        let split = p.on("sibil.split")
        let cut = Double(min(max(feed?.reduction ?? 0, 0), Float(range)))
        // The detector's band (a band-pass at FREQUENCY, Q 1.2: about ±0.6 octave), shaded.
        let lo = fx.x(f / pow(2, 0.6)), hi = fx.x(f * pow(2, 0.6))
        s.fadeBand([DrawStripPoint(x: lo, top: plot.minY, bottom: plot.maxY), DrawStripPoint(x: hi, top: plot.minY, bottom: plot.maxY)],
                   a, from: 0.26, to: 0.16, y0: plot.minY, y1: plot.maxY, x0: lo, x1: hi, slices: 6)
        // The cut: the band above 0.7 × FREQUENCY on SPLIT, the whole sound without it.
        let shown = max(cut, 0.0)
        let line = sampled(fx, count: 200, { hz in
            let share = split ? 1 / (1 + pow(f * 0.7 / hz, 4)) : 1
            return thr - shown * share
        }, level)
        // RANGE: the deepest the cut goes, dashed across the band.
        var dashes: [[CGPoint]] = []
        let ry = level.y(thr - range)
        var x = lo
        while x < hi { dashes.append([CGPoint(x: x, y: ry), CGPoint(x: min(x + 4 * k, hi), y: ry)]); x += 7 * k }
        s.lines(dashes, max(0.8, 1 * k), a.alpha(0.7))
        s.line(line, 2 * k, a, round: true, clip: plot)
        pointHz.append(f)
        return [FaceNode(at: CGPoint(x: fx.x(f), y: level.y(thr - shown)), hud: 0, dragX: "sibil.frequency", dragY: "sibil.threshold",
                         spanX: fx.span(2000, 12_000, k: k), spanY: level.perDB * 40 / k)]
    }

    // MARK: EXCITER

    private func drawExciter(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let f = p.value("exciter.frequency")
        let drive = p.value("exciter.drive") / 100, harm = p.value("exciter.harmonics") / 100, mix = p.value("exciter.mix") / 100
        let x0 = fx.x(f)
        s.fadeBand([DrawStripPoint(x: x0, top: plot.minY, bottom: plot.maxY), DrawStripPoint(x: plot.maxX, top: plot.minY, bottom: plot.maxY)],
                   a, from: 0.10, to: 0.03, y0: plot.minY, y1: plot.maxY, x0: x0, x1: plot.maxX, slices: 6)
        // What it adds: the sound above FREQUENCY, raised by DRIVE and HARMONICS, as lines every
        // twelfth of an octave; how bright they are follows MIX.
        var bars: [[CGPoint]] = []
        if let sp = feed?.spectrum, sp.hasSound {
            let lift = 20 * log10(max(drive * (0.4 + harm), 0.01))
            var hz = f
            while hz < 20_000 {
                let i = sp.point(hz)
                let y = level.y(Double(sp.db[i]) + lift)
                if y < plot.maxY - 2 { bars.append([CGPoint(x: fx.x(hz), y: plot.maxY), CGPoint(x: fx.x(hz), y: y)]) }
                hz *= pow(2, 1.0 / 12)
            }
        }
        s.lines(bars, max(1, 1.6 * k), a.alpha(0.35 + 0.6 * mix), round: false, clip: plot)
        s.line([CGPoint(x: x0, y: plot.minY), CGPoint(x: x0, y: plot.maxY)], max(1, 1.2 * k), a.alpha(0.9), round: false)
        pointHz.append(f)
        let y = level.y(-36 + 24 * drive)
        return [FaceNode(at: CGPoint(x: x0, y: y), hud: 0, dragX: "exciter.frequency", dragY: "exciter.drive",
                         spanX: fx.span(800, 14_000, k: k), spanY: level.perDB * 24 / k)]
    }

    // MARK: FORMANT

    private func drawFormant(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let shift = p.value("formant.shift") + (p.on("formant.link") ? p.value("formant.pitch") : 0)
        let tilt = p.value("formant.tilt")
        let sp = feed?.spectrum
        let env = sp.flatMap { $0.hasSound ? $0.envelope(octaves: 0.6) : nil }
        func envAt(_ hz: Double) -> Double {
            guard let env, let sp else { return -40 - 6 * log2(max(hz, 20) / 500) * (hz > 500 ? 1 : -0.6) }
            return Double(env[sp.point(hz)])
        }
        let n = 160
        let ratio = pow(2, shift / 12)
        let hzs = (0..<n).map { 20 * pow(1000, Double($0) / Double(n - 1)) }
        let before = hzs.map { CGPoint(x: fx.x($0), y: level.y(envAt($0))) }
        // The envelope carried up or down by SHIFT, tilted about 1 kHz.
        let after = hzs.map { CGPoint(x: fx.x($0), y: level.y(envAt($0 / ratio) + maths.formantTilt(tilt, $0))) }
        s.band(zip(before, after).map { DrawStripPoint(x: $0.x, top: min($0.y, $1.y), bottom: max($0.y, $1.y)) }, a.alpha(0.28), clip: plot)
        var dashes: [[CGPoint]] = []
        for i in stride(from: 0, to: before.count - 1, by: 2) { dashes.append([before[i], before[i + 1]]) }
        s.lines(dashes, max(0.8, 1 * k), FaceTone.ink.alpha(0.75), round: true, clip: plot)
        s.line(after, 2 * k, a, round: true, clip: plot)
        // Points: the shifted envelope's three highest peaks (the formants).
        var peaks: [Int] = []
        for i in 1..<(n - 1) where after[i].y < after[i - 1].y && after[i].y <= after[i + 1].y { peaks.append(i) }
        peaks.sort { after[$0].y < after[$1].y }
        var picks: [Int] = []
        for i in peaks where picks.count < 3 && !picks.contains(where: { abs($0 - i) < 16 }) { picks.append(i) }
        if picks.count < 3 { picks = [40, 80, 120] }
        return picks.sorted().map { i in
            pointHz.append(hzs[i])
            return FaceNode(at: after[i], hud: 0, dragX: "formant.shift", spanX: plot.width * CGFloat(2 / FaceFrequency.octaves) / k)
        }
    }

    // MARK: RESONANCE

    private func drawResonance(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let freqs = maths.resonators(p).filter { $0 >= 20 && $0 <= 20_000 }
        // Longer DECAY rings narrower; DAMPING takes the top off the high ones.
        let decay = p.value("rs.decay"), damp = p.value("rs.damp") / 100
        let width = min(max(0.16 / sqrt(max(decay, 0.05)), 0.03), 0.4)
        let sp = feed?.spectrum
        var nodes: [FaceNode] = []
        for (j, f) in freqs.enumerated() {
            var top = -30.0
            if let sp, sp.hasSound {
                let i = sp.point(f)
                top = Double(sp.db[i]) + 6
            }
            top -= damp * 12 * max(0, log2(f / 1000))
            top = min(top, -6)
            let floor = level.bottom
            var band: [DrawStripPoint] = [], line: [CGPoint] = []
            for t in stride(from: -3.0, through: 3.0, by: 0.15) {
                let hz = f * pow(2, t * width)
                let y = level.y(floor + (top - floor) * exp(-t * t / 2))
                band.append(DrawStripPoint(x: fx.x(hz), top: y, bottom: plot.maxY))
                line.append(CGPoint(x: fx.x(hz), y: y))
            }
            s.fadeBand(band, a, from: 0.42, to: 0.12, y0: level.y(top), y1: plot.maxY, x0: plot.minX, x1: plot.maxX, slices: 5)
            s.line(line, 1.6 * k, a, round: true, clip: plot)
            pointHz.append(f)
            nodes.append(FaceNode(at: CGPoint(x: fx.x(f), y: level.y(top)), hud: j, dragY: "rs.amount", spanY: 260))
        }
        s.line([CGPoint(x: plot.minX, y: plot.maxY - 1 * k), CGPoint(x: plot.maxX, y: plot.maxY - 1 * k)], 2 * k, a, round: false)
        if nodes.isEmpty {
            pointHz.append(1000)
            nodes.append(FaceNode(at: CGPoint(x: fx.x(1000), y: plot.maxY - 1 * k), hud: 0, dragY: "rs.amount", spanY: 260))
        }
        return nodes
    }

    // MARK: SHRAPNEL

    private func drawShrapnel(_ s: inout FaceScene, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let a = accent, plot = fx.plot
        let c = p.value("shrapnel.center"), w = p.value("shrapnel.width"), thr = p.value("shrapnel.threshold")
        let sup = p.value("shrapnel.super"), sub = p.value("shrapnel.sub"), out = p.value("shrapnel.outside")
        let lo = fx.x(c / pow(2, w / 2)), hi = fx.x(c * pow(2, w / 2))
        s.fadeBand([DrawStripPoint(x: lo, top: plot.minY, bottom: plot.maxY), DrawStripPoint(x: hi, top: plot.minY, bottom: plot.maxY)],
                   a, from: 0.30, to: 0.22, y0: plot.minY, y1: plot.maxY, x0: lo, x1: hi, slices: 4)
        // The gate's gain at each frequency from the band levels it measured: in the band, ABOVE
        // where louder than THRESHOLD and BELOW where quieter; OUTSIDE beyond it. Drawn about
        // the threshold line (0 dB of gain on it).
        let m = feed?.meters ?? []
        let bands = 56
        var pts: [CGPoint] = [], gainsDB: [Double] = [], hzs: [Double] = []
        for b in 0..<bands {
            let hz = 20 * pow(1000, (Double(b) + 0.5) / Double(bands))
            let o = log2(hz / c)
            let share = Self.inBand(o, width: w)
            let heard = 2 + b < m.count ? Double(m[2 + b]) : -120
            let inside = heard >= thr ? sup : sub
            let g = share * inside + (1 - share) * out
            gainsDB.append(max(g, -36))
            hzs.append(hz)
        }
        // Band to band the gate opens and shuts with the sound; five bands averaged read as one shape.
        for b in 0..<bands {
            let near = gainsDB[max(0, b - 2)...min(bands - 1, b + 2)]
            pts.append(CGPoint(x: fx.x(hzs[b]), y: level.y(thr + near.reduce(0, +) / Double(near.count))))
        }
        var dashes: [[CGPoint]] = []
        var x = plot.minX
        let ty = level.y(thr)
        while x < plot.maxX { dashes.append([CGPoint(x: x, y: ty), CGPoint(x: min(x + 4 * k, plot.maxX), y: ty)]); x += 7 * k }
        s.lines(dashes, max(0.7, 0.8 * k), FaceTone.ink.alpha(0.4))
        s.line(FaceGeometry.smooth(pts, per: 4), 2 * k, a, round: true, clip: plot)
        pointHz.append(c)
        return [FaceNode(at: CGPoint(x: fx.x(c), y: ty), hud: 0, dragX: "shrapnel.center", dragY: "shrapnel.threshold",
                         spanX: fx.span(40, 16_000, k: k), spanY: level.perDB * 80 / k)]
    }

    /// How much of a frequency `o` octaves from the centre is in the band (SHRAPNEL's own law:
    /// 1 inside, fading to 0 over a sixth of an octave).
    static func inBand(_ o: Double, width: Double) -> Double {
        let edge = abs(o) - width / 2
        if edge <= 0 { return 1 }
        if edge >= 1.0 / 6 { return 0 }
        return 0.5 + 0.5 * cos(Double.pi * edge * 6)
    }

    // MARK: Touches

    /// A tap on the display away from the points opens nothing (each point has its own HUD).
    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { nil }
}

/// The live spectrum as every spectrum display draws it: a grey line over a fill that fades
/// toward the foot.
enum FaceAnalyzer {
    static func draw(_ s: inout FaceScene, _ sp: FaceSpectrum?, _ fx: FaceFrequency, _ level: FaceLevel, k: CGFloat, fill: Double = 0.42) {
        guard let sp, sp.hasSound else { return }
        let plot = fx.plot
        var line: [CGPoint] = [], band: [DrawStripPoint] = []
        line.reserveCapacity(sp.points); band.reserveCapacity(sp.points)
        for i in 0..<sp.points {
            let x = fx.x(sp.hz(i)), y = min(level.y(Double(sp.db[i])), plot.maxY)
            line.append(CGPoint(x: x, y: y))
            band.append(DrawStripPoint(x: x, top: y, bottom: plot.maxY))
        }
        s.fadeBand(band, FaceTone.wave, from: fill, to: fill * 0.18, y0: plot.minY, y1: plot.maxY, x0: plot.minX, x1: plot.maxX, slices: 12)
        s.line(line, max(0.8, 0.9 * k), FaceTone.ink.alpha(0.62), round: true, clip: plot)
    }
}

extension FaceReadout {
    /// "418 Hz", "1 kHz", "6.5 kHz".
    static func hz(_ v: Double) -> String {
        if v >= 10_000 { return String(format: "%.0f kHz", v / 1000) }
        if v >= 1000 {
            let t = String(format: "%.1f", v / 1000)
            return (t.hasSuffix(".0") ? String(t.dropLast(2)) : t) + " kHz"
        }
        return String(format: "%.0f Hz", v)
    }

    /// The axis' labels: "30", "1k", "20k".
    static func axisHz(_ v: Double) -> String { v >= 1000 ? "\(Int(v / 1000))k" : "\(Int(v))" }
}

// MARK: - The ten faces

enum SpectrumFaces {
    static let names = ["TRUEPHASE EQ", "MIRROR EQ", "DEFUSE", "DE-ESSER", "SPECTRAL PRESS", "EXCITER", "FORMANT",
                        "RESONANCE", "SHRAPNEL", "HUSH"]

    static func make(_ name: String, maths: SpectrumMaths) -> FaceDesign? {
        let d = DynamicsFaces.self
        switch name {
        case "TRUEPHASE EQ": return SpectrumFace(name, .rgb(170, 90, 255), kind: .eq, maths: maths)
        case "MIRROR EQ": return SpectrumFace(name, d.orange, kind: .mirror, maths: maths)
        case "DEFUSE": return SpectrumFace(name, d.green, kind: .defuse, maths: maths)
        case "DE-ESSER": return SpectrumFace(name, d.cyan, kind: .deesser, maths: maths)
        case "SPECTRAL PRESS": return SpectrumFace(name, d.cyan, kind: .press, maths: maths)
        case "EXCITER": return SpectrumFace(name, d.amber, kind: .exciter, maths: maths)
        case "FORMANT": return SpectrumFace(name, d.red, kind: .formant, maths: maths)
        case "RESONANCE": return SpectrumFace(name, d.cyan, kind: .resonance, maths: maths)
        case "SHRAPNEL": return SpectrumFace(name, d.amber, kind: .shrapnel, maths: maths)
        case "HUSH": return SpectrumFace(name, d.blue, kind: .hush, maths: maths)
        default: return nil
        }
    }

    /// Whether the face's grey spectrum is what goes into the plug-in (a reducer shows what it
    /// works on) rather than what comes out.
    static func readsInput(_ name: String) -> Bool {
        ["DEFUSE", "DE-ESSER", "SPECTRAL PRESS", "SHRAPNEL", "HUSH", "MIRROR EQ", "FORMANT"].contains(name)
    }
}
