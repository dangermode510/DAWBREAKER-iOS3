// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: the meters
//
// BPM COUNTER, CORRELATION METER, LEVEL METER, LUFS METER and TUNER, each one display the way its
// mock-up draws it. The numbers are the plug-ins' own (their meters in `FaceFeed.meters`, written
// by the DSP after each block); the waveforms are the slot's input (`FaceHistory`), and the lines
// over time are kept here (`FaceTrend`), sampled by the clock so a held value still moves on.

/// The clock the faces read for their lines over time (seconds; tests set their own).
enum FaceClock {
    nonisolated(unsafe) static var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
}

/// A value over the last `seconds`, in `count` equal slices of time, oldest first. Each update
/// fills every slice passed since the last one with the value now.
final class FaceTrend {
    let seconds: Double
    let count: Int
    private var values: [Double]
    private var head = 0
    private var last: Double?

    init(seconds: Double, count: Int, fill: Double) {
        self.seconds = seconds
        self.count = count
        values = Array(repeating: fill, count: count)
    }

    func update(_ v: Double, now: Double) {
        guard let l = last else { last = now; values[head] = v; return }
        let per = seconds / Double(count)
        let steps = Int((now - l) / per)
        if steps <= 0 { values[head] = v; return }
        for _ in 0..<min(steps, count) {
            head = (head + 1) % count
            values[head] = v
        }
        last = steps >= count ? now : l + Double(steps) * per
    }

    func reset(_ v: Double) {
        for i in values.indices { values[i] = v }
        last = nil
    }

    /// Slice `i` counted from the oldest (0) to the newest (count − 1).
    func at(_ i: Int) -> Double { values[(head + 1 + i) % count] }
}

/// The shared parts of the meter faces: the display's rectangle, waveform bars.
enum MeterDraw {
    /// The whole display from the graph (the title row above, `axis` below).
    static func display(_ g: CGRect, k: CGFloat, title: CGFloat = 46, axis: CGFloat = 0) -> CGRect {
        CGRect(x: g.minX - 17 * k, y: g.minY - title * k, width: g.width + 34 * k, height: g.height + (title + axis) * k)
    }

    /// The input (or output) waveform of the last `FaceHistory` seconds as thin bars about `mid`.
    static func wave(_ s: inout FaceScene, _ h: FaceHistory?, x0: CGFloat, x1: CGFloat, mid: CGFloat, amp: CGFloat,
                     output: Bool, ink: FaceInk, clip: CGRect) {
        guard let h, h.count > 1 else { return }
        let n = h.count, colW = (x1 - x0) / CGFloat(n), bar = max(0.6, colW * 0.62)
        var l = DrawLayer(ink, .fill, clip: clip)
        l.rects.reserveCapacity(n)
        for i in 0..<n {
            let c = h.at(i)
            let up = DynamicsFace.lift(output ? c.outHigh : c.inHigh) * amp, down = DynamicsFace.lift(output ? c.outLow : c.inLow) * amp
            guard up + down > 0.3 else { continue }
            let x = x0 + (CGFloat(i) + 0.5) * colW
            l.rects.append(CGRect(x: x - bar / 2, y: mid - up, width: bar, height: up + down))
        }
        s.shapes.add(l)
    }

    /// "−3.8" with a true minus sign.
    static func signed(_ v: Double, _ places: Int = 1) -> String {
        String(format: "%.\(places)f", abs(v) < 0.05 ? 0 : v).replacingOccurrences(of: "-", with: "−")
    }

    /// The note name with its octave (A3 = 220 Hz) and the cents off it, for a frequency.
    static func note(_ hz: Double, reference: Double) -> (name: String, cents: Double)? {
        guard hz > 10, reference > 0 else { return nil }
        let m = 69 + 12 * log2(hz / reference)
        let n = Int(m.rounded())
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return (names[((n % 12) + 12) % 12] + "\(n / 12 - 1)", (m - Double(n)) * 100)
    }
}

// MARK: BPM COUNTER

/// The tempo large, its confidence at the top right, the input's waveform under it with a line
/// on each beat. Meters: 0 BPM, 1 confidence, 2 transient, 3 beat this block.
final class BPMCounterFace: FaceDesign, FaceFed {
    let name = "BPM COUNTER"
    let accent = DynamicsFaces.green
    var feed: FaceFeed?
    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 0 }
    /// When the last beats were heard (FaceClock seconds), newest last.
    private var beats: [Double] = []
    private var lastTransient: Float = 0

    private func m(_ i: Int) -> Float { feed.map { $0.meters.count > i ? $0.meters[i] : 0 } ?? 0 }

    func titles(_ p: FaceParams) -> (String, String) {
        ("Tempo", m(0) > 0 ? "\(Int((m(1) * 100).rounded()))% confidence" : "Listening")
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Detection", controls: [FaceCtl("studiobpm.sensitivity", "Sensitivity", .slider),
                                              FaceCtl("studiobpm.lowbpm", "Min BPM", .slider),
                                              FaceCtl("studiobpm.highbpm", "Max BPM", .slider)])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let d = MeterDraw.display(g, k: k)
        let now = FaceClock.now()
        // A beat: the DSP's flag, or its transient leaping up (a frame can miss the flag).
        let t = m(2)
        if m(3) >= 0.5 || (t > 0.05 && t > lastTransient * 1.8) {
            if (beats.last.map { now - $0 > 0.12 } ?? true) { beats.append(now) }
        }
        lastTransient = t
        beats.removeAll { now - $0 > 4.2 }
        let bpm = Double(m(0))
        s.text(bpm > 0 ? String(format: "%.1f", bpm) : "—", CGPoint(x: d.midX, y: d.minY + d.height * 0.343), 72 * k, .bold, FaceTone.ink, .center)
        s.text("BPM", CGPoint(x: d.midX, y: d.minY + d.height * 0.449), 18 * k, .bold, accent, .center)
        let x0 = d.minX + 21 * k, x1 = d.maxX - 21 * k
        let mid = d.minY + d.height * 0.70, reach = d.height * 0.164
        let clip = CGRect(x: x0, y: mid - reach, width: x1 - x0, height: 2 * reach)
        MeterDraw.wave(&s, feed?.history, x0: x0, x1: x1, mid: mid, amp: d.height * 0.15, output: false, ink: accent, clip: clip)
        // A line on each beat: the ones heard, else the tempo's grid back from the newest.
        let span = feed?.history.seconds ?? 4
        var times = beats
        if bpm > 0, times.count < 2 {
            let last = beats.last ?? now
            times = stride(from: last, to: now - span, by: -60 / bpm).map { $0 }
        }
        var marks: [[CGPoint]] = []
        for b in times {
            let x = x1 - CGFloat((now - b) / span) * (x1 - x0)
            guard x >= x0 - 1 else { continue }
            marks.append([CGPoint(x: x, y: mid - reach), CGPoint(x: x, y: mid + reach)])
        }
        s.lines(marks, max(1, 1.1 * k), FaceTone.ink.alpha(0.55))
        let at = CGPoint(x: d.midX, y: mid)
        s.line([CGPoint(x: at.x, y: mid - reach), CGPoint(x: at.x, y: mid + reach)], max(1, 1.4 * k), FaceTone.ink)
        return [FaceNode(at: at, hud: 0, dragX: "studiobpm.sensitivity")]
    }
}

// MARK: CORRELATION METER

/// The stereo field in a circle (M up, L and R at the diagonals, S across; the host's scope draws
/// the sound in it), the correlation over the last seconds beside it, the correlation bar under
/// the field. Meters: 0 correlation (−1…+1), 1 level.
final class CorrelationMeterFace: FaceDesign, FaceFed {
    let name = "CORRELATION METER"
    let accent = DynamicsFaces.cyan
    var feed: FaceFeed?
    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 0 }
    static let historyChoices: [Double] = [4, 8, 16]
    /// The scope's picture for each choice of `studiocorr.scope` (`StereoScopeMode.rawValue`):
    /// Polar Sample, Polar Level, Lissajous.
    static let scopeModes = [StereoScopeMode.sample.rawValue, StereoScopeMode.level.rawValue, StereoScopeMode.lissajous.rawValue]
    private var trend = FaceTrend(seconds: 8, count: 320, fill: 0)

    private var value: Double { Double(feed.map { $0.meters.count > 0 ? $0.meters[0] : 0 } ?? 0) }

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Stereo field", chip: "studiocorr.history", controls: [FaceCtl("studiocorr.smooth", "Average", .slider)],
                foot: [.menu("studiocorr.scope")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let d = MeterDraw.display(g, k: k)
        let a = accent
        let seconds = Self.historyChoices[min(max(Int(p.value("studiocorr.history").rounded()), 0), Self.historyChoices.count - 1)]
        if trend.seconds != seconds { trend = FaceTrend(seconds: seconds, count: 320, fill: value) }
        trend.update(value, now: FaceClock.now())

        // The field: three rings, the cross and the diagonals, the words round it.
        let fy = d.minY + d.height * 0.43
        let r = min(d.height * 0.364, d.width * 0.18)
        let c = CGPoint(x: d.minX + d.width * 0.309, y: fy)
        let grid = FaceTone.ink3.alpha(0.55), w = max(0.7, 0.8 * k)
        for f in [1.0, 0.75, 0.5] { s.line(FaceGeometry.arc(c, r * CGFloat(f), from: 0, to: 2 * .pi, step: 0.05), w, grid) }
        var spokes: [[CGPoint]] = []
        for i in 0..<4 {
            let ang = Double(i) * .pi / 4
            let dx = r * CGFloat(cos(ang)), dy = r * CGFloat(sin(ang))
            spokes.append([CGPoint(x: c.x - dx, y: c.y - dy), CGPoint(x: c.x + dx, y: c.y + dy)])
        }
        s.lines(spokes, w, grid)
        let lab = 13 * k
        s.text("M", CGPoint(x: c.x, y: c.y - r - 17 * k), lab, .regular, FaceTone.ink2, .center)
        s.text("L", CGPoint(x: c.x - r * 0.81, y: c.y - r * 0.77), lab, .regular, FaceTone.ink2, .center)
        s.text("R", CGPoint(x: c.x + r * 0.81, y: c.y - r * 0.77), lab, .regular, FaceTone.ink2, .center)
        s.text("S", CGPoint(x: c.x - r - 28 * k, y: c.y + 5 * k), lab, .regular, FaceTone.ink2, .center)
        s.text("S", CGPoint(x: c.x + r + 28 * k, y: c.y + 5 * k), lab, .regular, FaceTone.ink2, .center)
        s.scope = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        s.scopeMode = Self.scopeModes[min(max(Int(p.value("studiocorr.scope").rounded()), 0), Self.scopeModes.count - 1)]
        s.scopeTint = a

        // The correlation bar: red at −1 through amber to green at +1, a white mark at the value.
        let by = d.minY + d.height * 0.946, bx0 = d.minX + 24 * k, bx1 = d.minX + d.width * 0.592
        let stops: [(Double, FaceInk)] = [(0, FaceInk.rgb(255, 52, 85)), (0.35, FaceInk.rgb(255, 127, 28)),
                                          (0.6, FaceInk.rgb(254, 194, 0)), (1, DynamicsFaces.green)]
        let pieces = 48
        for i in 0..<pieces {
            let t0 = Double(i) / Double(pieces), t1 = Double(i + 1) / Double(pieces), tm = (t0 + t1) / 2
            let j = stops.lastIndex { $0.0 <= tm } ?? 0, nxt = min(j + 1, stops.count - 1)
            let span = max(stops[nxt].0 - stops[j].0, 1e-6)
            let ink = stops[j].1.mix(stops[nxt].1, (tm - stops[j].0) / span)
            let xa = bx0 + (bx1 - bx0) * CGFloat(t0), xb = bx0 + (bx1 - bx0) * CGFloat(t1)
            s.fill(CGRect(x: xa, y: by - 1.5 * k, width: xb - xa + 0.5, height: 3 * k), ink)
        }
        let vx = bx0 + (bx1 - bx0) * CGFloat((value + 1) / 2)
        s.round(CGRect(x: vx - 1.6 * k, y: by - 7 * k, width: 3.2 * k, height: 14 * k), 1.2 * k, FaceTone.thumb)
        s.text("−1", CGPoint(x: bx0 - 7 * k, y: by + 5 * k), 13 * k, .regular, FaceTone.ink2, .right)
        s.text("+1", CGPoint(x: bx1 + 7 * k, y: by + 5 * k), 13 * k, .regular, FaceTone.ink2)

        // The divider and the correlation over time.
        let dx = d.minX + d.width * 0.606
        s.fill(CGRect(x: dx, y: d.minY + 23 * k, width: max(1, 0.8 * k), height: d.height * 0.915), FaceTone.grid)
        let gx0 = d.minX + d.width * 0.626, gx1 = d.maxX - 27.5 * k
        s.text("Correlation", CGPoint(x: gx0, y: d.minY + 35 * k), 15 * k, .regular, FaceTone.ink)
        s.text((value >= 0 ? "+" : "−") + String(format: "%.2f", abs(value)), CGPoint(x: gx1, y: d.minY + 35 * k), 16 * k, .bold, a, .right)
        let gy0 = d.minY + d.height * 0.144, gy1 = d.minY + d.height * 0.878
        let rows = (0...4).map { gy0 + (gy1 - gy0) * CGFloat($0) / 4 }
        s.lines(rows.map { [CGPoint(x: gx0, y: $0), CGPoint(x: gx1, y: $0)] }, w, FaceTone.grid)
        let zero = rows[2]
        let yOf: (Double) -> CGFloat = { v in zero - CGFloat(max(-1, min(1, v))) * (zero - gy0) }
        let n = trend.count
        var pts: [CGPoint] = [], area: [DrawStripPoint] = []
        pts.reserveCapacity(n); area.reserveCapacity(n)
        for i in 0..<n {
            let x = gx0 + (gx1 - gx0) * CGFloat(i) / CGFloat(n - 1), y = yOf(trend.at(i))
            pts.append(CGPoint(x: x, y: y))
            area.append(DrawStripPoint(x: x, top: min(y, zero), bottom: max(y, zero)))
        }
        s.band(area, a.alpha(0.16))
        s.line(pts, 2 * k, a)
        s.text("−\(Int(seconds)) s", CGPoint(x: gx0, y: gy1 + 25 * k), 13 * k, .regular, FaceTone.ink2)
        s.text("Now", CGPoint(x: gx1, y: gy1 + 25 * k), 13 * k, .regular, FaceTone.ink2, .right)
        let onLine = CGPoint(x: gx0 + (gx1 - gx0) * 0.62, y: zero)
        return [FaceNode(at: CGPoint(x: c.x + r * 0.7, y: c.y - r * 0.16), hud: 0), FaceNode(at: onLine, hud: 0)]
    }
}

// MARK: LEVEL METER

/// Left and right as rows of segments from the range's floor to 0 dBFS (green, amber from −9,
/// red from −2), the dB scale over them, each side's peak at the right. Hold leaves a mark at
/// each side's highest peak. Meters (dBFS): 0/1 peak, 2/3 RMS, 4/5 held peak, 6/7 clipped.
final class LevelMeterFace: FaceDesign, FaceFed {
    let name = "LEVEL METER"
    let accent = DynamicsFaces.green
    var feed: FaceFeed?
    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 0 }
    static let amber = DynamicsFaces.amber
    static let red = DynamicsFaces.red
    /// "No sound" in the plug-in's meters (LevelMeter.floor).
    static let floor: Float = -120

    private func m(_ i: Int) -> Double { Double(feed.map { $0.meters.count > i ? $0.meters[i] : LevelMeterFace.floor } ?? LevelMeterFace.floor) }

    func titles(_ p: FaceParams) -> (String, String) {
        (p.value("levelmeter.mode") >= 0.5 ? "True peak + RMS" : "Peak + RMS", "Stereo")
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: index == 1 ? "Right" : "Left",
                foot: [.menu("levelmeter.mode"), .menu("levelmeter.range"), .toggle("levelmeter.hold", "Hold")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let d = MeterDraw.display(g, k: k)
        let floor: Double = p.value("levelmeter.range") >= 0.5 ? -72 : -60
        let x0 = d.minX + d.width * 0.137, x1 = d.minX + d.width * 0.862
        let xOf: (Double) -> CGFloat = { db in x0 + (x1 - x0) * CGFloat((min(max(db, floor), 0) - floor) / -floor) }
        // The scale and its lines.
        let ty0 = d.minY + d.height * 0.273, ty1 = d.minY + d.height * 0.752
        var ticks: [[CGPoint]] = []
        for db in stride(from: floor, through: 0, by: 10) {
            let x = xOf(db)
            ticks.append([CGPoint(x: x, y: ty0), CGPoint(x: x, y: ty1)])
            s.text(db == 0 ? "0" : String(format: "%.0f", db), CGPoint(x: x, y: d.minY + d.height * 0.246), 13 * k, .regular, FaceTone.ink2, .center)
        }
        s.lines(ticks, max(0.7, 0.8 * k), FaceTone.grid)
        let segs = Int(-floor / 0.8), pitch = (x1 - x0) / CGFloat(segs), segW = pitch * 0.78
        let hold = p.on("levelmeter.hold")
        var nodes: [FaceNode] = []
        for side in 0..<2 {
            let top = d.minY + d.height * (side == 0 ? 0.298 : 0.532), bottom = d.minY + d.height * (side == 0 ? 0.432 : 0.666)
            let peak = m(side), held = m(4 + side), clipped = m(6 + side) >= 0.5
            var green = DrawLayer(accent), amber = DrawLayer(Self.amber), red = DrawLayer(Self.red), off = DrawLayer(FaceInk.rgb(58, 60, 63, 0.75))
            for i in 0..<segs {
                let lo = floor + Double(i) * 0.8
                let r = CGRect(x: x0 + CGFloat(i) * pitch, y: top, width: segW, height: bottom - top)
                if lo >= peak { off.rects.append(r); continue }
                if lo >= -2 { red.rects.append(r) } else if lo >= -9 { amber.rects.append(r) } else { green.rects.append(r) }
            }
            for l in [off, green, amber, red] { s.shapes.add(l) }
            if hold, held > floor {
                let hx = xOf(held)
                s.fill(CGRect(x: hx - 1.2 * k, y: top - 3 * k, width: 2.4 * k, height: bottom - top + 6 * k), held >= -2 ? Self.red : FaceTone.thumb)
            }
            let mid = (top + bottom) / 2
            s.text(side == 0 ? "L" : "R", CGPoint(x: d.minX + 21 * k, y: mid + 6 * k), 16 * k, .bold)
            let shown = hold ? held : peak
            s.text(shown <= floor ? "−∞" : MeterDraw.signed(shown), CGPoint(x: d.maxX - 21.5 * k, y: mid + 5 * k), 14 * k, .regular,
                   clipped ? Self.red : FaceTone.ink, .right)
            nodes.append(FaceNode(at: CGPoint(x: (x0 + x1) * 0.5, y: mid), hud: side))
        }
        return nodes
    }

    /// A tap on a row opens its side.
    func tapHUD(at: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        let d = MeterDraw.display(g, k: max(0.62, g.width / 892))
        return at.y > d.minY + d.height * 0.482 ? 1 : 0
    }
}

// MARK: LUFS METER

/// The integrated loudness large, the true peak at the top right, the momentary loudness of the
/// last half minute under it as a filled line with the target dashed across. Meters: 0 momentary,
/// 2 integrated, 4/5 true peak (LufsMeter.Meter).
final class LufsMeterFace: FaceDesign, FaceFed {
    let name = "LUFS METER"
    let accent = DynamicsFaces.amber
    var feed: FaceFeed?
    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 0 }
    /// The plug-in's meters (LufsMeter.Meter) and its "no reading yet".
    enum Meter { static let momentary = 0, integrated = 2, truePeakL = 4, truePeakR = 5, seconds = 8 }
    static let silent: Float = -120
    /// LufsMeter.targetValues, by `lufs.target`.
    static let targets: [Double] = [-14, -16, -18, -23, -24]
    private let trend = FaceTrend(seconds: 30, count: 360, fill: Double(LufsMeterFace.silent))
    private var lastSeconds: Float = 0

    private func m(_ i: Int) -> Double { Double(feed.map { $0.meters.count > i ? $0.meters[i] : LufsMeterFace.silent } ?? LufsMeterFace.silent) }

    func titles(_ p: FaceParams) -> (String, String) {
        let tp = max(m(LufsMeterFace.Meter.truePeakL), m(LufsMeterFace.Meter.truePeakR))
        return ("Integrated loudness", "True peak  ·\t" + (tp <= -119 ? "−∞ dBTP" : MeterDraw.signed(tp) + " dBTP"))
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Target", foot: [.menu("lufs.target"), .menu("lufs.peak"), .toggle("lufs.autoreset", "Auto reset"),
                                        .toggle("lufs.pause", "Pause")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let d = MeterDraw.display(g, k: k)
        let a = accent
        // A reset (the measured time going back) clears the line too.
        let secs = Float(m(LufsMeterFace.Meter.seconds))
        if secs + 0.5 < lastSeconds { trend.reset(Double(LufsMeterFace.silent)) }
        lastSeconds = secs
        if !p.on("lufs.pause") { trend.update(m(LufsMeterFace.Meter.momentary), now: FaceClock.now()) }
        let integrated = m(LufsMeterFace.Meter.integrated)
        s.text(integrated <= -119 ? "—" : MeterDraw.signed(integrated), CGPoint(x: d.midX, y: d.minY + d.height * 0.343), 72 * k, .bold, FaceTone.ink, .center)
        s.text("LUFS", CGPoint(x: d.midX, y: d.minY + d.height * 0.449), 18 * k, .bold, a, .center)
        let x0 = d.minX + 21 * k, x1 = d.maxX - 21 * k
        let top = d.minY + d.height * 0.56, bottom = d.minY + d.height * 0.927
        let yOf: (Double) -> CGFloat = { v in top + CGFloat((-6 - min(max(v, -30), -6)) / 24) * (bottom - top) }
        let n = trend.count
        var pts: [CGPoint] = [], area: [DrawStripPoint] = []
        for i in 0..<n {
            let x = x0 + (x1 - x0) * CGFloat(i) / CGFloat(n - 1), y = yOf(trend.at(i))
            pts.append(CGPoint(x: x, y: y))
            area.append(DrawStripPoint(x: x, top: y, bottom: bottom))
        }
        s.fadeBand(area, a, from: 0.38, to: 0.02, y0: top, y1: bottom, x0: x0, x1: x1, slices: 12)
        let target = Self.targets[min(max(Int(p.value("lufs.target").rounded()), 0), Self.targets.count - 1)]
        let ty = yOf(target)
        var dashes: [[CGPoint]] = []
        var x = x0
        while x < x1 { dashes.append([CGPoint(x: x, y: ty), CGPoint(x: min(x + 7 * k, x1), y: ty)]); x += 12 * k }
        s.lines(dashes, max(1, 1.1 * k), FaceTone.ink3.alpha(0.8))
        s.line(pts, 2 * k, a, round: true)
        return [FaceNode(at: CGPoint(x: x0 + (x1 - x0) * 0.62, y: ty), hud: 0)]
    }
}

// MARK: TUNER

/// The note large, its frequency under it, a cents scale from −50 to +50 with the needle on it,
/// the cents in words below. Hold keeps the last note shown when the sound stops. Meters: 3 the
/// frequency heard (0: none), 4 the A4 reference (StudioFXBridge).
final class TunerFace: FaceDesign, FaceFed {
    let name = "TUNER"
    let accent = DynamicsFaces.green
    var feed: FaceFeed?
    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 0 }
    /// The last frequency heard (Hold shows it after the sound stops).
    private var lastHz: Double = 0

    private func m(_ i: Int) -> Double { Double(feed.map { $0.meters.count > i ? $0.meters[i] : 0 } ?? 0) }

    func titles(_ p: FaceParams) -> (String, String) {
        ("Chromatic", String(format: "%.0f Hz", p.value("tuner.reference")))
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Tuning", controls: [FaceCtl("tuner.reference", "A4 ref", .ring)],
                foot: [.toggle("tuner.mute", "Mute"), .toggle("tuner.hold", "Hold")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let d = MeterDraw.display(g, k: k)
        let heard = m(3)
        if heard > 10 { lastHz = heard } else if !p.on("tuner.hold") { lastHz = 0 }
        let reading = MeterDraw.note(lastHz, reference: p.value("tuner.reference"))
        s.text(reading?.name ?? "—", CGPoint(x: d.midX, y: d.minY + d.height * 0.343), 72 * k, .bold, FaceTone.ink, .center)
        s.text(lastHz > 10 ? String(format: "%.1f Hz", lastHz) : "No pitch", CGPoint(x: d.midX, y: d.minY + d.height * 0.449), 17 * k, .bold,
               lastHz > 10 ? accent : FaceTone.ink3, .center)
        let x0 = d.minX + 21 * k, x1 = d.maxX - 21.5 * k
        let xOf: (Double) -> CGFloat = { c in x0 + (x1 - x0) * CGFloat((min(max(c, -50), 50) + 50) / 100) }
        let top = d.minY + d.height * 0.657, longBottom = d.minY + d.height * 0.71, shortBottom = d.minY + d.height * 0.684
        var long: [[CGPoint]] = [], short: [[CGPoint]] = []
        for c in stride(from: -50, through: 50, by: 2) {
            let x = xOf(Double(c))
            if c == 0 { continue }
            if c % 10 == 0 { long.append([CGPoint(x: x, y: top), CGPoint(x: x, y: longBottom)]) } else {
                short.append([CGPoint(x: x, y: top), CGPoint(x: x, y: shortBottom)])
            }
        }
        s.lines(long, max(1, 1.1 * k), FaceTone.ink3)
        s.lines(short, max(1, 1.1 * k), FaceTone.ink3.alpha(0.8))
        s.line([CGPoint(x: xOf(0), y: top), CGPoint(x: xOf(0), y: longBottom)], max(1, 1.3 * k), accent)
        for c in [-50, -30, -10, 0, 10, 30, 50] {
            s.text(c == 0 ? "0" : (c > 0 ? "+\(c)" : "−\(-c)"), CGPoint(x: xOf(Double(c)), y: d.minY + d.height * 0.765), 13 * k, .regular, FaceTone.ink2, .center)
        }
        let cents = reading?.cents ?? 0
        let nx = xOf(cents)
        let nodeY = d.minY + d.height * 0.6
        if reading != nil {
            let inTune = abs(cents) <= 5
            let ink = inTune ? accent : (abs(cents) <= 15 ? DynamicsFaces.amber : DynamicsFaces.red)
            s.line([CGPoint(x: nx, y: d.minY + d.height * 0.565), CGPoint(x: nx, y: d.minY + d.height * 0.70)], max(1.5, 2.2 * k), ink)
            s.text((cents >= 0 ? "+" : "−") + String(format: "%.0f ct", abs(cents)), CGPoint(x: d.midX, y: d.minY + d.height * 0.896), 16 * k)
        }
        return [FaceNode(at: CGPoint(x: xOf(0), y: nodeY), hud: 0)]
    }
}

enum MeterFaces {
    static let names = ["BPM COUNTER", "CORRELATION METER", "LEVEL METER", "LUFS METER", "TUNER"]

    static func make(_ name: String) -> FaceDesign? {
        switch name {
        case "BPM COUNTER": return BPMCounterFace()
        case "CORRELATION METER": return CorrelationMeterFace()
        case "LEVEL METER": return LevelMeterFace()
        case "LUFS METER": return LufsMeterFace()
        case "TUNER": return TunerFace()
        default: return nil
        }
    }
}
