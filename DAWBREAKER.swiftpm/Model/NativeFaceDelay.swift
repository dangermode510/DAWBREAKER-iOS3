// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: the delays
//
// ECHO and STEREO DELAY draw a hit and its repeats along a time axis: every repeat where the
// plug-in's loop puts it, as loud as the loop leaves it (the loop is run here on an impulse, the
// same feedback, ping-pong and width cross-feed as Native/Delays.cpp), with the feedback's
// decay dashed over them. MULTI-TAP DESIGNER and TAPGRID draw a column per tap, its level or its
// pan as a bar. SAMPLE DELAY draws a test signal in each channel, moved along by its samples,
// turned over by its phase switch and swapped by SWAP. Points drag the main setting and open
// the HUD.

/// The plug-ins' own timing, handed in by the app (UI/NativeFaceView.swift) so this file needs
/// none of the engine.
struct DelayMaths {
    /// ECHO's delay in seconds at the face's values (TIME, or SYNC's note at the song's tempo).
    var echoSeconds: (FaceParams) -> Double
    /// STEREO DELAY's left and right delays in seconds (TIME L / R, SYNC, LINK).
    var stereoSeconds: (FaceParams) -> (Double, Double)
    /// A dry / wet knob's wet share (0…1 in, 0…1 out).
    var wet: (Double) -> Double
}

/// One sound in the time display: where it starts, how loud it leaves each channel.
struct DelayHit: Equatable {
    var time: Double
    var left: Float
    var right: Float
}

/// The delays' loops run on one impulse at 1 kHz: repeats land within a millisecond of where
/// the plug-in puts them, at the level its feedback leaves them (the tone filters, whose gain is
/// 1 at low frequencies, are left out).
enum DelayLoop {
    static let rate = 1_000.0

    /// ECHO (daw_echo_run): both lines fed back through FEEDBACK; with PING PONG the left line
    /// takes the input's mono sum and the right one's repeats, the right line the left's.
    static func echo(seconds: Double, feedback: Float, wet: Float, pingPong: Bool, span: Double) -> [DelayHit] {
        let d = max(1, Int((seconds * rate).rounded())), n = Int(span * rate) + 1
        var lineL = [Float](repeating: 0, count: n), lineR = [Float](repeating: 0, count: n)
        var out: [DelayHit] = []
        for i in 0..<n {
            let tl = i >= d ? lineL[i - d] : 0, tr = i >= d ? lineR[i - d] : 0
            let x: Float = i == 0 ? 1 : 0
            if pingPong {
                lineL[i] = x + tr * feedback; lineR[i] = tl * feedback
            } else {
                lineL[i] = x + tl * feedback; lineR[i] = x + tr * feedback
            }
            let l = x + (tl - x) * wet, r = x + (tr - x) * wet
            if abs(l) > 1e-4 || abs(r) > 1e-4 { out.append(DelayHit(time: Double(i) / rate, left: l, right: r)) }
        }
        return out
    }

    /// STEREO DELAY (daw_digital_delay_run): each line fed its own repeats, WIDTH crossing them
    /// over, softly limited; each side plays its line at 0.7 over the dry signal.
    static func stereo(left: Double, right: Double, feedback: Float, width: Float, span: Double) -> [DelayHit] {
        let dl = max(1, Int((left * rate).rounded())), dr = max(1, Int((right * rate).rounded())), n = Int(span * rate) + 1
        var lineL = [Float](repeating: 0, count: n), lineR = [Float](repeating: 0, count: n)
        let w = width * 0.5
        var out: [DelayHit] = []
        for i in 0..<n {
            let a = i >= dl ? lineL[i - dl] : 0, c = i >= dr ? lineR[i - dr] : 0
            let x: Float = i == 0 ? 1 : 0
            let ml = a * (1 - w) + c * w, mr = c * (1 - w) + a * w
            lineL[i] = x + tanhf(ml * feedback); lineR[i] = x + tanhf(mr * feedback)
            let l = x + a * 0.7, r = x + c * 0.7
            if abs(l) > 1e-4 || abs(r) > 1e-4 { out.append(DelayHit(time: Double(i) / rate, left: l, right: r)) }
        }
        return out
    }
}

/// Drawing shared by the time displays.
enum DelayDraw {
    /// A hit's outline: its height, top and bottom, at 128 points along it (attack, then a noisy
    /// decay), the same for every repeat.
    static let shape: [(Float, Float)] = {
        var seed: UInt32 = 11
        func noise() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) }
        let raw: [(Float, Float)] = (0..<128).map { j in
            let u = Float(j) / 127
            let env = (u < 0.02 ? u / 0.02 : 1) * expf(-u * 4.2)
            return (env * (0.38 + 0.62 * noise()), env * (0.34 + 0.56 * noise()))
        }
        // Its tallest line reaches the hit's level, so the dashed decay touches every repeat.
        let top = raw.map(\.0).max() ?? 1
        return raw.map { ($0.0 / top, $0.1 / top) }
    }()

    /// Hits as columns of thin vertical lines about `mid`, `scale` points per unit of level, each
    /// lasting `length` seconds; later hits fade.
    static func hits(_ s: inout FaceScene, _ list: [(time: Double, level: Float, ink: FaceInk)], g: CGRect, mid: CGFloat,
                     scale: CGFloat, span: Double, length: Double, k: CGFloat, clip: CGRect) {
        let pitch = 1.3 * k
        for (n, h) in list.enumerated() where h.level > 1e-4 {
            let x0 = g.minX + CGFloat(h.time / span) * g.width
            let w = max(pitch, CGFloat(length / span) * g.width)
            guard x0 < g.maxX else { break }
            var cols: [[CGPoint]] = []
            var x = x0
            while x < min(x0 + w, g.maxX) {
                let j = min(127, Int((x - x0) / w * 128))
                let (up, down) = shape[j]
                let a = CGFloat(h.level) * scale
                cols.append([CGPoint(x: x, y: mid - CGFloat(up) * a), CGPoint(x: x, y: mid + CGFloat(down) * a + 0.5 * k)])
                x += pitch
            }
            let fade = 1 - 0.5 * Double(n) / Double(max(list.count, 1))
            s.lines(cols, 1.1 * k, h.ink.alpha(fade), clip: clip)
        }
    }

    /// "0.00 s" … under the graph, five marks.
    static func axis(_ s: inout FaceScene, _ g: CGRect, span: Double, k: CGFloat) {
        let y = g.maxY + 21 * k
        for i in 0...4 {
            let x = g.minX + g.width * CGFloat(i) / 4
            let align: FaceAlign = i == 0 ? .left : i == 4 ? .right : .center
            s.text(String(format: "%.2f s", span * Double(i) / 4), CGPoint(x: x, y: y), 12 * k, .regular, FaceTone.ink2, align)
        }
    }

    /// The feedback's decay, dashed: level `first` at one delay, times `feedback` per delay after.
    static func decay(first: Float, feedback: Float, delay: Double, span: Double, g: CGRect, mid: CGFloat, scale: CGFloat) -> [CGPoint] {
        let f = Double(max(feedback, 0.001))
        return (0...80).map { i in
            let t = span * Double(i) / 80
            let level = Double(first) * pow(f, (t - delay) / max(delay, 1e-3))
            return CGPoint(x: g.minX + g.width * CGFloat(i) / 80, y: max(g.minY, mid - CGFloat(level) * scale))
        }
    }

    /// The decay's height at time `t`.
    static func decayY(_ t: Double, first: Float, feedback: Float, delay: Double, mid: CGFloat, scale: CGFloat, top: CGFloat) -> CGFloat {
        let level = Double(first) * pow(Double(max(feedback, 0.001)), (t - delay) / max(delay, 1e-3))
        return max(top, mid - CGFloat(level) * scale)
    }
}

// MARK: ECHO and STEREO DELAY

final class DelayTimeFace: FaceDesign {
    enum Kind { case echo, stereo }

    let name: String
    let accent: FaceInk
    let kind: Kind
    let maths: DelayMaths
    /// STEREO DELAY's right side.
    static let rightInk = FaceInk.rgb(52, 120, 245)
    /// ECHO's repeats on the right with PING PONG.
    var pingInk: FaceInk { accent.mix(FaceTone.ink, 0.45) }

    private var cacheKey: [Double] = []
    private var cache: [DelayHit] = []

    init(_ name: String, _ accent: FaceInk, kind: Kind, maths: DelayMaths) {
        self.name = name
        self.accent = accent
        self.kind = kind
        self.maths = maths
    }

    var titleRoom: CGFloat { 46 }

    func titles(_ p: FaceParams) -> (String, String) {
        switch kind {
        case .echo: return ("Feedback", p.value("echo.sync") >= 0.5 ? p.text("echo.sync") : p.text("echo.time"))
        case .stereo: return ("Stereo repeats", "L / R")
        }
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        switch kind {
        case .echo:
            return FaceHUD(title: "Echo", chip: "echo.sync",
                           controls: [FaceCtl("echo.time", "Time", .ring), FaceCtl("echo.feedback", "Feedback", .ring),
                                      FaceCtl("echo.tone", "Tone", .ring), FaceCtl("echo.mix", "Mix", .ring)],
                           foot: [.toggle("echo.pingpong", "Ping pong")])
        case .stereo:
            return FaceHUD(title: index == 1 ? "Right delay" : "Left delay", power: nil,
                           controls: [FaceCtl("dd.timel", "Time L", .slider), FaceCtl("dd.timer", "Time R", .slider),
                                      FaceCtl("dd.feedback", "Feedback", .ring)],
                           more: [FaceCtl("dd.width", "Width", .slider), FaceCtl("dd.highcut", "High cut", .ring),
                                  FaceCtl("dd.lowcut", "Low cut", .ring), FaceCtl("dd.output", "Output", .slider)],
                           foot: [.toggle("dd.link", "Link"), .toggle("dd.sync", "Sync"), .toggle("dd.tap", "Tap")])
        }
    }

    func tapHUD(at pt: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        kind == .stereo && pt.y > g.midY ? 1 : 0
    }

    /// The delays in seconds (left, right) and the display's span.
    private func timing(_ p: FaceParams) -> (Double, Double, Double) {
        switch kind {
        case .echo:
            let t = max(0.001, min(2, maths.echoSeconds(p)))
            return (t, t, 8 * t)
        case .stereo:
            let (l0, r0) = maths.stereoSeconds(p)
            let l = max(0.02, min(5, l0)), r = max(0.02, min(5, r0))
            return (l, r, max(9 * min(l, r), 2.25 * max(l, r)))
        }
    }

    private func loopHits(_ p: FaceParams, _ l: Double, _ r: Double, _ span: Double) -> [DelayHit] {
        let key: [Double]
        switch kind {
        case .echo:
            key = [l, span, p.value("echo.feedback"), p.value("echo.mix"), p.value("echo.pingpong")]
        case .stereo:
            key = [l, r, span, p.value("dd.feedback"), p.value("dd.width")]
        }
        if key == cacheKey { return cache }
        cacheKey = key
        switch kind {
        case .echo:
            cache = DelayLoop.echo(seconds: l, feedback: Float(p.value("echo.feedback") / 100), wet: Float(maths.wet(p.value("echo.mix") / 100)),
                                   pingPong: p.on("echo.pingpong"), span: span)
        case .stereo:
            // FEEDBACK 0…10 as the module reads it (tenths, × 0.98), WIDTH 0…100 %.
            cache = DelayLoop.stereo(left: l, right: r, feedback: Float(min(max(p.value("dd.feedback") / 10, 0), 1) * 0.98),
                                     width: Float(p.value("dd.width") / 100), span: span)
        }
        return cache
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g, FaceTone.graph)
        FaceGrid.draw(&s, g, columns: 8, rows: 6, k: k)
        let (l, r, span) = timing(p)
        let hits = loopHits(p, l, r, span)
        DelayDraw.axis(&s, g, span: span, k: k)
        let clip = g.insetBy(dx: 0, dy: -2 * k)
        switch kind {
        case .echo:
            let fb = Float(p.value("echo.feedback") / 100)
            let ping = p.on("echo.pingpong")
            let list = hits.map { h -> (time: Double, level: Float, ink: FaceInk) in
                let right = ping && abs(h.right) > abs(h.left)
                return (h.time, max(abs(h.left), abs(h.right)), right ? pingInk : accent)
            }
            let first = hits.first { $0.time > 0 }.map { max(abs($0.left), abs($0.right)) } ?? 0
            let peak = max(list.map(\.level).max() ?? 1, first / max(fb, 0.05), 0.05)
            let mid = g.midY, scale = g.height / 2 * 0.86 / CGFloat(peak)
            DelayDraw.hits(&s, list, g: g, mid: mid, scale: scale, span: span, length: min(0.22, 0.62 * l), k: k, clip: clip)
            s.lines(DriveFace.dashes(DelayDraw.decay(first: first, feedback: fb, delay: l, span: span, g: g, mid: mid, scale: scale), k: k),
                    1.6 * k, accent, clip: g)
            let t = 2 * l <= span ? 2 * l : l
            let at = CGPoint(x: g.minX + CGFloat(t / span) * g.width,
                             y: DelayDraw.decayY(t, first: first, feedback: fb, delay: l, mid: mid, scale: scale, top: g.minY))
            let free = p.value("echo.sync") < 0.5
            return [FaceNode(at: at, hud: 0, dragX: free ? "echo.time" : nil, dragY: "echo.feedback", spanX: g.width / k)]
        case .stereo:
            let fb = Float(min(max(p.value("dd.feedback") / 10, 0), 1) * 0.98)
            let lanes: [(top: CGFloat, delay: Double, ink: FaceInk, level: (DelayHit) -> Float)] = [
                (g.minY, l, accent, { $0.left }), (g.midY, r, Self.rightInk, { $0.right })
            ]
            var nodes: [FaceNode] = []
            let firsts = lanes.map { lane in hits.first { $0.time > 0 && abs(lane.level($0)) > 1e-4 }.map { abs(lane.level($0)) } ?? 0 }
            let peak = max(hits.map { max(abs($0.left), abs($0.right)) }.max() ?? 1, (firsts.max() ?? 0) / max(fb, 0.05), 0.05)
            for (i, lane) in lanes.enumerated() {
                let mid = lane.top + g.height * 0.3, scale = g.height * 0.25 / CGFloat(peak)
                let list = hits.map { (time: $0.time, level: abs(lane.level($0)), ink: lane.ink) }
                DelayDraw.hits(&s, list, g: g, mid: mid, scale: scale, span: span, length: min(0.22, 0.62 * lane.delay), k: k, clip: clip)
                let first = firsts[i]
                let top = lane.top + 4 * k
                s.lines(DriveFace.dashes(DelayDraw.decay(first: first, feedback: fb, delay: lane.delay, span: span, g: g, mid: mid, scale: scale)
                    .map { CGPoint(x: $0.x, y: max(top, $0.y)) }, k: k), 1.6 * k, lane.ink, clip: g)
                let t = (i == 0 ? 2 : 3) * lane.delay <= span ? Double(i == 0 ? 2 : 3) * lane.delay : lane.delay
                let at = CGPoint(x: g.minX + CGFloat(t / span) * g.width,
                                 y: DelayDraw.decayY(t, first: first, feedback: fb, delay: lane.delay, mid: mid, scale: scale, top: top))
                let free = !p.on("dd.sync")
                nodes.append(FaceNode(at: at, hud: i, dragX: free ? (i == 0 ? "dd.timel" : "dd.timer") : nil, dragY: "dd.feedback",
                                      spanX: g.width / k))
            }
            return nodes
        }
    }
}

// MARK: MULTI-TAP DESIGNER and TAPGRID

final class DelayTapFace: FaceDesign {
    enum Kind { case levels, pan }

    let name: String
    let accent: FaceInk
    let kind: Kind
    /// TAPGRID's taps panned right (up); left ones (down) take the face's colour.
    static let upInk = FaceInk.rgb(62, 140, 255)
    /// The pattern's HUD (taps, feedback, cuts, grid): a tap on the display away from every bar.
    static let patternHUD = 100

    init(_ name: String, _ accent: FaceInk, kind: Kind) {
        self.name = name
        self.accent = accent
        self.kind = kind
    }

    var titleRoom: CGFloat { 46 }

    static func count(_ p: FaceParams) -> Int { min(max(Int(p.value("tapgrid.taps").rounded()), 1), 26) }

    func titles(_ p: FaceParams) -> (String, String) {
        let n = Self.count(p)
        return (kind == .levels ? "Tap levels" : "Tap pan", n == 1 ? "1 tap" : "\(n) taps")
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        if index == Self.patternHUD {
            return FaceHUD(title: "Pattern",
                           controls: [FaceCtl("tapgrid.taps", "Taps", .ring), FaceCtl("tapgrid.feedback", "Feedback", .ring),
                                      FaceCtl("tapgrid.mix", "Mix", .ring)],
                           more: [FaceCtl("tapgrid.fbtap", "Feedback tap", .ring), FaceCtl("tapgrid.lowcut", "Low cut", .ring),
                                  FaceCtl("tapgrid.highcut", "High cut", .ring)],
                           foot: [.toggle("tapgrid.sync", "Sync"), .labeled("tapgrid.grid", "Grid")])
        }
        let n = min(max(index, 0), Self.count(p) - 1) + 1
        let title = String(format: "Tap %02d", n)
        switch kind {
        case .levels:
            return FaceHUD(title: title,
                           controls: [FaceCtl("tapgrid.time\(n)", "Time", .ring), FaceCtl("tapgrid.level\(n)", "Level", .slider),
                                      FaceCtl("tapgrid.pan\(n)", "Pan", .slider)],
                           more: [FaceCtl("tapgrid.cutoff\(n)", "Tone", .ring), FaceCtl("tapgrid.pitch\(n)", "Pitch", .slider)],
                           foot: [.toggle("tapgrid.mute\(n)", "Mute"), .toggle("tapgrid.sync", "Sync")])
        case .pan:
            return FaceHUD(title: title,
                           controls: [FaceCtl("tapgrid.level\(n)", "Level", .slider), FaceCtl("tapgrid.pan\(n)", "Pan", .slider),
                                      FaceCtl("tapgrid.cutoff\(n)", "Tone", .ring)],
                           more: [FaceCtl("tapgrid.pitch\(n)", "Pitch", .slider), FaceCtl("tapgrid.feedback", "Feedback", .ring),
                                  FaceCtl("tapgrid.time\(n)", "Time", .ring)],
                           foot: [.toggle("tapgrid.mute\(n)", "Mute")])
        }
    }

    /// Tap `t`'s column, the bar's tip and its base.
    private func bar(_ t: Int, _ count: Int, _ g: CGRect, _ p: FaceParams) -> (x: CGFloat, tip: CGFloat, base: CGFloat) {
        let n = t + 1
        let x = g.minX + g.width * (CGFloat(t) + 0.5) / CGFloat(count)
        switch kind {
        case .levels:
            return (x, g.maxY - CGFloat(p.norm("tapgrid.level\(n)")) * g.height, g.maxY)
        case .pan:
            return (x, g.midY - CGFloat(p.value("tapgrid.pan\(n)")) * g.height / 2 * 0.82, g.midY)
        }
    }

    func tapHUD(at pt: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        let count = Self.count(p)
        let t = min(max(Int((pt.x - g.minX) / g.width * CGFloat(count)), 0), count - 1)
        let b = bar(t, count, g, p)
        let slack = 14 * g.width / 926
        return pt.y >= min(b.tip, b.base) - slack && pt.y <= max(b.tip, b.base) + slack ? t : Self.patternHUD
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g, FaceTone.graph)
        let count = Self.count(p)
        FaceGrid.draw(&s, g, columns: count, rows: 6, k: k)
        if kind == .pan { s.line([CGPoint(x: g.minX, y: g.midY), CGPoint(x: g.maxX, y: g.midY)], 1 * k, FaceTone.ink3.alpha(0.6)) }
        let colW = g.width / CGFloat(count), barW = colW * 0.52
        var nodes: [FaceNode] = []
        for t in 0..<count {
            let n = t + 1
            let (x, tip, base) = bar(t, count, g, p)
            let muted = p.on("tapgrid.mute\(n)")
            let ink = kind == .pan && tip < base ? Self.upInk : accent
            let dim = muted ? 0.35 : 1.0
            let r = CGRect(x: x - barW / 2, y: min(tip, base), width: barW, height: max(abs(base - tip), 1))
            // The bar in the tap's colour, darker toward its base.
            s.round(r, 4 * k, ink.mix(FaceTone.graph, 0.66).alpha(dim))
            let tipHalf = tip <= base ? CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)
                                      : CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)
            s.round(tipHalf, 4 * k, ink.mix(FaceTone.graph, 0.58).alpha(0.5 * dim))
            s.line([CGPoint(x: x, y: base), CGPoint(x: x, y: tip)], 1.5 * k, ink.alpha(dim))
            s.text(String(format: "%02d", n), CGPoint(x: x, y: g.maxY + 21 * k), 12 * k, .regular, FaceTone.ink2, .center)
            nodes.append(FaceNode(at: CGPoint(x: x, y: tip), hud: t, dragY: kind == .levels ? "tapgrid.level\(n)" : "tapgrid.pan\(n)",
                                  spanY: kind == .levels ? g.height / k : g.height / k * 0.82, ink: ink, dim: muted))
        }
        return nodes
    }
}

// MARK: SAMPLE DELAY

final class SampleDelayFace: FaceDesign {
    let name: String
    let accent: FaceInk

    init(_ name: String, _ accent: FaceInk) {
        self.name = name
        self.accent = accent
    }

    var titleRoom: CGFloat { 46 }

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: index == 1 ? "Right" : "Left",
                controls: [FaceCtl("offset.left", "Left", .slider), FaceCtl("offset.right", "Right", .slider)],
                more: [FaceCtl("offset.output", "Output", .ring)],
                foot: [.toggle("offset.link", "Link"), .toggle("offset.swap", "Swap"),
                       .toggle("offset.flipL", "Ø Left"), .toggle("offset.flipR", "Ø Right")])
    }

    func tapHUD(at pt: CGPoint, graph g: CGRect, p: FaceParams) -> Int? { pt.y > g.midY ? 1 : 0 }

    /// The test signal at 48 kHz, left and right: short swells of a bright tone one after
    /// another, as a mix looks this close up, one loud swell in each that its point sits on.
    static let rate = 48_000.0
    static let length = 24_000
    static let loud = (left: 1_150, right: 2_750)
    static let waves: (left: [Float], right: [Float]) = {
        var seed: UInt32 = 5
        func noise() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) }
        var l = [Float](repeating: 0, count: length), r = [Float](repeating: 0, count: length)
        func swell(_ w: inout [Float], at: Int, size: Int, amp: Float, hz: Float) {
            for i in 0..<min(size, length - at) {
                let u = Float(i) / Float(size)
                let env = powf(sinf(.pi * u), 1.3) * (u < 0.12 ? 1 + 0.6 * (0.12 - u) / 0.12 : 1)
                w[at + i] += amp * env * sinf(2 * .pi * hz * Float(i) / Float(rate))
            }
        }
        var at = 0
        while at < length {
            let size = 90 + Int(140 * noise()), a = 0.3 + 0.38 * noise(), hz = 3_000 + 2_500 * noise()
            swell(&l, at: at, size: size, amp: a, hz: hz)
            swell(&r, at: at, size: size, amp: a * (0.85 + 0.3 * noise()), hz: hz * (0.97 + 0.06 * noise()))
            at += size + Int(12 * noise())
        }
        swell(&l, at: loud.left - 40, size: 200, amp: 0.55, hz: 3_400)
        swell(&r, at: loud.right - 40, size: 200, amp: 0.55, hz: 3_600)
        return (l, r)
    }()

    /// The samples shown across: 100 ms, more when a side is moved further than 50 ms.
    static func window(_ p: FaceParams) -> Int {
        let far = max(p.value("offset.left"), p.value("offset.right"))
        return max(4_800, Int(((far + 2_400) / 2_400).rounded(.up)) * 2_400)
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g, FaceTone.graph)
        FaceGrid.draw(&s, g, columns: 16, rows: 2, k: k)
        let window = Self.window(p)
        let swap = p.on("offset.swap")
        let level = Float(pow(10, p.value("offset.output") / 20))
        let most = p.has("offset.left") ? p.range("offset.left").upperBound : 9_600
        var nodes: [FaceNode] = []
        let lanes: [(name: String, id: String, flip: String, ink: FaceInk)] = [
            ("Left", "offset.left", "offset.flipL", FaceTone.ink2), ("Right", "offset.right", "offset.flipR", accent)
        ]
        for (i, lane) in lanes.enumerated() {
            let top = i == 0 ? g.minY : g.midY, half = g.height / 4, mid = top + half
            s.text(lane.name, CGPoint(x: g.minX + 5 * k, y: top + 19 * k), 13 * k, .regular, FaceTone.ink)
            s.line([CGPoint(x: g.minX, y: mid), CGPoint(x: g.maxX, y: mid)], 0.8 * k, FaceTone.ink3.alpha(0.5))
            // Its input (the other side's with SWAP), moved along by its samples, turned over by Ø.
            let fromRight = (i == 1) != swap
            let wave = fromRight ? Self.waves.right : Self.waves.left
            let offset = Int(p.value(lane.id).rounded())
            let sign: Float = p.on(lane.flip) ? -1 : 1
            let cols = max(Int(g.width / (1.4 * k)), 2)
            var lines: [[CGPoint]] = []
            for c in 0..<cols {
                let a = c * window / cols - offset, b = (c + 1) * window / cols - offset
                guard b > 0 else { continue }
                var lo: Float = 0, hi: Float = 0
                for j in max(a, 0)..<min(max(b, a + 1), Self.length) { lo = min(lo, wave[j]); hi = max(hi, wave[j]) }
                let x = g.minX + g.width * CGFloat(c) / CGFloat(cols)
                let up = (sign > 0 ? hi : -lo) * level, down = (sign > 0 ? lo : -hi) * level
                lines.append([CGPoint(x: x, y: mid - CGFloat(min(up, 1.15)) * half * 0.9),
                              CGPoint(x: x, y: mid - CGFloat(max(down, -1.15)) * half * 0.9 + 0.5 * k)])
            }
            s.lines(lines, 1.1 * k, lane.ink, clip: CGRect(x: g.minX, y: top, width: g.width, height: g.height / 2))
            let loud = fromRight ? Self.loud.right : Self.loud.left
            let x = g.minX + g.width * CGFloat(Double(offset + loud) / Double(window))
            nodes.append(FaceNode(at: CGPoint(x: min(x, g.maxX), y: mid), hud: i, dragX: lane.id,
                                  spanX: g.width / k * CGFloat(most / Double(window)), ink: i == 0 ? FaceTone.ink : accent))
        }
        return nodes
    }
}

enum DelayFaces {
    static let names = ["ECHO", "STEREO DELAY", "MULTI-TAP DESIGNER", "TAPGRID", "SAMPLE DELAY"]

    static func make(_ name: String, maths: DelayMaths) -> FaceDesign? {
        switch name {
        case "ECHO": return DelayTimeFace(name, .rgb(0, 210, 245), kind: .echo, maths: maths)
        case "STEREO DELAY": return DelayTimeFace(name, .rgb(16, 226, 140), kind: .stereo, maths: maths)
        case "MULTI-TAP DESIGNER": return DelayTapFace(name, .rgb(48, 140, 255), kind: .levels)
        case "TAPGRID": return DelayTapFace(name, .rgb(0, 215, 240), kind: .pan)
        case "SAMPLE DELAY": return SampleDelayFace(name, .rgb(0, 200, 235))
        default: return nil
        }
    }
}
