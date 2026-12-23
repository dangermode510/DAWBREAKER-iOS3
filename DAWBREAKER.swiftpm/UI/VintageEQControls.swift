// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - The Vintage EQ faces' controls: where each one is touched and how it moves
//
// Every control on the three faces is listed here once, in the plate's own pixels: what it
// sets, the area that takes its touch (the knob's disc, a collar's ring, a switch's or button's
// rectangle, a fader cap), and how a touch moves it. The face (UI/VintageEQFaces.swift) draws
// from this list and sends every touch through `VintageTouch`; tools/vintageface presses,
// turns and drags every control through the same code, so a dead control fails the check.
//
// The drag is Console E's: read in SCREEN points (never the plate's, so a small window turns no
// lighter), a 6 pt break-away before anything moves, 450 pt of vertical drag for a knob's whole
// sweep, Shift for a fifth of the rate. Stepped selectors gather the drag and click from detent
// to detent (a detent every 55 pt or so, never less than 120 pt end to end). The graphic EQ's
// sliders move along their own slots but are dragged up or down (up = boost), as heavily as the
// knobs; the console's channel fader follows the finger. Switches and buttons flip on a tap;
// a double-tap puts a knob, selector or fader back to its default.
//
// Foundation only, so the Linux check runs it.

/// How a turning part maps its parameter to an angle.
struct VintageTravel {
    /// Pointer angle (degrees clockwise from up) at the parameter's minimum and maximum.
    var from: Double = -135
    var to: Double = 135
    /// Stepped: the angle of each step (index 0 … n−1).
    var detents: [Double] = []

    /// Evenly spread detents centred on straight up, `step` degrees apart (at most ±135°).
    static func stepped(_ count: Int, step: Double = 30) -> VintageTravel {
        let s = count > 1 ? min(step, 270 / Double(count - 1)) : 0
        let half = s * Double(count - 1) / 2
        return VintageTravel(from: -half, to: half, detents: (0..<count).map { -half + Double($0) * s })
    }
    static func sweep(_ degrees: Double) -> VintageTravel { VintageTravel(from: -degrees, to: degrees) }
}

/// The area that takes a control's touch, in plate pixels.
enum VintageHit {
    case disc(CGPoint, CGFloat)
    case ring(CGPoint, inner: CGFloat, outer: CGFloat)
    case box(CGRect)

    func contains(_ p: CGPoint) -> Bool {
        switch self {
        case let .disc(c, r): return hypot(p.x - c.x, p.y - c.y) <= r
        case let .ring(c, inner, outer):
            let d = hypot(p.x - c.x, p.y - c.y)
            return d > inner && d <= outer
        case let .box(r): return r.contains(p)
        }
    }

    /// Where a finger lands to use it (the test presses here).
    var target: CGPoint {
        switch self {
        case let .disc(c, _): return c
        case let .ring(c, inner, outer): return CGPoint(x: c.x, y: c.y - (inner + outer) / 2)
        case let .box(r): return CGPoint(x: r.midX, y: r.midY)
        }
    }
}

/// A fader's law: the cap's centre (along its slot, plate pixels) for a value, and back.
struct VintageFaderLaw {
    let vertical: Bool
    /// Slot position at the two ends (the drag is clamped between them).
    let low: CGFloat
    let high: CGFloat
    let position: (Double) -> CGFloat
    let value: (CGFloat) -> Double
    /// The cap follows the finger (true) or is dragged up / down by the knob weight (false).
    let follows: Bool
}

enum VintageAction {
    /// A continuous knob over the parameter's whole range.
    case knob(VintageTravel)
    /// A detented selector; `values` when its detents stand for only some of the steps.
    case selector(VintageTravel, values: [Double]?)
    /// A switch or button: a tap flips it.
    case toggle
    /// One key of a group (EXP IN · GATE IN, PRE EQ · POST EQ): a tap sets this value.
    case choose(Double)
    case fader(VintageFaderLaw)
}

struct VintageControl {
    /// The parameter it sets.
    let id: String
    /// The parameter it sets while `switchID` is on (the console's GAIN: LINE or MIC).
    let altID: String?
    let switchID: String?
    let hit: VintageHit
    let action: VintageAction
    /// How it moves while `switchID` is on.
    let altAction: VintageAction?

    init(id: String, altID: String? = nil, switchID: String? = nil, hit: VintageHit, action: VintageAction, altAction: VintageAction? = nil) {
        self.id = id
        self.altID = altID
        self.switchID = switchID
        self.hit = hit
        self.action = action
        self.altAction = altAction
    }

    /// The parameter it sets and how, as its switch stands now.
    func resolved(_ value: (String) -> Double) -> (id: String, action: VintageAction) {
        if let altID, let switchID, value(switchID) >= 0.5 { return (altID, altAction ?? action) }
        return (id, action)
    }
}

/// What a touch reads and writes (FaceState on the iPad, a plain store in the check).
protocol VintageParameters: AnyObject {
    func value(_ id: String) -> Double
    func range(_ id: String) -> (min: Double, max: Double, def: Double)
    func begin()
    func set(_ id: String, _ v: Double)
    func end()
    /// Knob travel (0…1) for a value, on the parameter's own taper (log for frequencies and times).
    func position(_ id: String, of v: Double) -> Double
    /// The value at a knob travel (0…1): the inverse of `position`.
    func value(_ id: String, atPosition t: Double) -> Double
}

extension VintageParameters {
    /// Linear travel over the range: what a store with no tapers uses.
    func position(_ id: String, of v: Double) -> Double {
        let r = range(id)
        return r.max > r.min ? min(max((v - r.min) / (r.max - r.min), 0), 1) : 0
    }
    func value(_ id: String, atPosition t: Double) -> Double {
        let r = range(id)
        return r.min + min(max(t, 0), 1) * (r.max - r.min)
    }
}

struct VintagePanel {
    let size: CGSize
    let controls: [VintageControl]

    /// The control under a plate point: the last listed wins where areas overlap (it is drawn on top).
    func control(at p: CGPoint) -> Int? {
        controls.indices.last { controls[$0].hit.contains(p) }
    }
}

enum VintageFeel {
    /// Break-away before a press becomes a drag (screen points): a greased pot's (KnobWeight).
    static let slack = KnobWeight.slack
    /// Vertical drag for a knob's whole sweep (screen points).
    static let knobTravel = KnobWeight.travel
    /// Shift held: this fraction of the rate.
    static let fine = KnobWeight.fine
    /// Drag between a selector's detents, and the least for its whole travel.
    static let detentTravel: Double = 55
    static let minimumSelectorTravel: Double = 120
    static let doubleTap: TimeInterval = 0.35

    static func selectorTravel(_ count: Int) -> Double {
        min(knobTravel, max(minimumSelectorTravel, detentTravel * Double(max(count - 1, 1))))
    }
}

/// One finger on a face, from press to lift.
struct VintageTouch {
    let index: Int
    let parameter: String
    private let action: VintageAction
    private let scale: CGFloat
    private var origin: CGPoint
    private var last: CGPoint
    private(set) var moving = false
    /// Knobs and selectors turn against a greased pot's damping (KnobWeight).
    private var grease = KnobWeight()
    /// Selector: the gathered drag (0…1); fader: the cap's position on the plate.
    private var gathered: Double
    private var began = false

    /// Starts a touch at a plate point (`screen` is the same point in screen points; `scale` is
    /// screen points per plate pixel). Nil where no control is.
    init?(panel: VintagePanel, plate: CGPoint, screen: CGPoint, scale: CGFloat, params: VintageParameters) {
        guard let i = panel.control(at: plate) else { return nil }
        index = i
        (parameter, action) = panel.controls[i].resolved(params.value)
        self.scale = max(scale, 0.0001)
        origin = screen
        last = screen
        let v = params.value(parameter)
        switch action {
        case let .selector(t, values):
            let n = max(t.detents.count - 1, 1)
            gathered = Double(VintageTouch.detent(v, values: values, min: params.range(parameter).min, count: t.detents.count)) / Double(n)
        case let .fader(law):
            gathered = Double(law.position(v))
        default:
            gathered = 0
        }
    }

    /// The detent a value sits on.
    static func detent(_ v: Double, values: [Double]?, min lo: Double, count: Int) -> Int {
        if let values { return values.firstIndex(of: v.rounded()) ?? 0 }
        return Swift.min(Swift.max(Int((v - lo).rounded()), 0), count - 1)
    }

    /// The finger moved (screen points) at `time`. Returns true when the value changed.
    @discardableResult
    mutating func move(to p: CGPoint, fine: Bool, params: VintageParameters, time: Date = Date()) -> Bool {
        if !moving {
            guard hypot(p.x - origin.x, p.y - origin.y) > VintageFeel.slack else { return false }
            moving = true
            last = p
            grease.start(at: time)
            return false
        }
        let dx = Double(p.x - last.x), dy = Double(p.y - last.y)
        last = p
        let g = fine ? VintageFeel.fine : 1
        // A knob or selector flicked faster than the grease lets through gets part of the move.
        let held = grease.give(dy, at: time)
        let r = params.range(parameter)
        let old = params.value(parameter)
        var new = old
        switch action {
        case .toggle, .choose:
            return false
        case .knob:
            guard r.max > r.min else { return false }
            // Travel on the parameter's own taper, so a frequency knob turns evenly by octaves.
            let t = params.position(parameter, of: old) - dy / VintageFeel.knobTravel * g * held
            new = min(max(params.value(parameter, atPosition: min(max(t, 0), 1)), r.min), r.max)
        case let .selector(t, values):
            let count = t.detents.count
            gathered = min(max(gathered - dy / VintageFeel.selectorTravel(count) * g * held, 0), 1)
            let i = min(max(Int((gathered * Double(count - 1)).rounded()), 0), count - 1)
            new = values?[i] ?? r.min + Double(i)
        case let .fader(law):
            let lo = Double(min(law.low, law.high)), hi = Double(max(law.low, law.high))
            if law.follows {
                gathered += (law.vertical ? dy : dx) / Double(scale) * g
            } else {
                // Up = more, whichever way the slot runs.
                let full = Double(law.high - law.low)
                gathered += -dy / VintageFeel.knobTravel * g * full
            }
            gathered = min(max(gathered, lo), hi)
            new = law.value(CGFloat(gathered))
        }
        guard new != old else { return false }
        if !began { params.begin(); began = true }
        params.set(parameter, new)
        return true
    }

    /// The finger lifted. A press that never moved is a tap: a switch flips; a second tap on a
    /// knob, selector or fader within the double-tap time puts it back to its default.
    /// Returns true when it was a tap that changed something.
    @discardableResult
    mutating func end(params: VintageParameters, now: Date = Date(), taps: inout VintageTaps) -> Bool {
        defer { if began { params.end(); began = false } }
        guard !moving else { return false }
        switch action {
        case .toggle:
            params.begin(); began = true
            params.set(parameter, params.value(parameter) >= 0.5 ? 0 : 1)
            return true
        case let .choose(v):
            guard params.value(parameter) != v else { return false }
            params.begin(); began = true
            params.set(parameter, v)
            return true
        default:
            if taps.second(index, now) {
                params.begin(); began = true
                params.set(parameter, params.range(parameter).def)
                return true
            }
            return false
        }
    }
}

/// The last tap, for double-taps.
struct VintageTaps {
    private var lastIndex = -1
    private var lastTime = Date.distantPast
    init() {}
    mutating func second(_ i: Int, _ now: Date) -> Bool {
        defer { lastIndex = i; lastTime = now }
        if i == lastIndex && now.timeIntervalSince(lastTime) <= VintageFeel.doubleTap {
            lastTime = .distantPast
            lastIndex = -1
            return true
        }
        return false
    }
}

// MARK: - The three panels

enum VintagePanels {
    // VINTAGE TUBE EQ
    static let lowPeakTravel = VintageTravel.stepped(5)
    static let dipTravel = VintageTravel.stepped(11, step: 27)
    static let highPeakTravel = VintageTravel.stepped(5)
    static let lowFreqTravel = VintageTravel.stepped(4, step: 32)
    static let highFreqTravel = VintageTravel.stepped(7, step: 26)
    static let attenTravel = VintageTravel.stepped(3, step: 34)
    static let mainsTravel = VintageTravel.stepped(3, step: 40)
    static let midMainsTravel = VintageTravel.stepped(3, step: 40)
    static let gainTravel = VintageTravel.sweep(135)

    static let tube: VintagePanel = {
        let a = VintageArtwork.tube
        func knob(_ part: String, _ id: String, _ t: VintageTravel = VintageTravel()) -> VintageControl {
            VintageControl(id: id, hit: .disc(a[part].center, a[part].radius), action: .knob(t))
        }
        func sel(_ part: String, _ id: String, _ t: VintageTravel, _ values: [Double]? = nil) -> VintageControl {
            VintageControl(id: id, hit: .disc(a[part].center, max(a[part].radius, 40)), action: .selector(t, values: values))
        }
        func flip(_ part: String, _ id: String) -> VintageControl {
            VintageControl(id: id, hit: .box(a[part].rect.insetBy(dx: -8, dy: -8)), action: .toggle)
        }
        return VintagePanel(size: a.size, controls: [
            flip("mid_in", "vtube.midin"),
            sel("low_peak_frequency", "vtube.peaklowfreq", lowPeakTravel),
            knob("low_peak", "vtube.peaklow"),
            sel("dip_frequency", "vtube.dipfreq", dipTravel),
            knob("dip", "vtube.dip"),
            sel("high_peak_frequency", "vtube.peakhighfreq", highPeakTravel),
            knob("high_peak", "vtube.peakhigh"),
            knob("mid_gain", "vtube.midgain", gainTravel),
            sel("mid_mains", "vtube.midmains", midMainsTravel),
            flip("program_in", "vtube.in"),
            knob("low_boost", "vtube.lowboost"),
            knob("low_attenuation", "vtube.lowatten"),
            knob("high_boost", "vtube.highboost"),
            knob("high_attenuation", "vtube.highatten"),
            sel("attenuation_frequency", "vtube.attensel", attenTravel),
            sel("low_frequency", "vtube.lowfreq", lowFreqTravel),
            knob("bandwidth", "vtube.bandwidth"),
            sel("high_frequency", "vtube.highfreq", highFreqTravel),
            sel("program_mains", "vtube.mains", mainsTravel),
            knob("program_gain", "vtube.gain", gainTravel)
        ])
    }()

    // VINTAGE GRAPHIC EQ
    static let graphicBandParts = ["band_31", "band_63", "band_125", "band_250", "band_500", "band_1k", "band_2k", "band_4k", "band_8k", "band_16k"]
    /// Slider centre on the plate (x) at −12, 0 and +12 dB as printed.
    static let graphicLow: CGFloat = 147, graphicMid: CGFloat = 248, graphicHigh: CGFloat = 353
    static let outputTravel = VintageTravel.sweep(126)

    static func graphicX(_ db: Double, band: Int) -> CGFloat {
        let t = CGFloat(VintageGraphicEQ.travel(dB: db, band: band))
        return t < 0 ? graphicMid + t * (graphicMid - graphicLow) : graphicMid + t * (graphicHigh - graphicMid)
    }
    static func graphicDB(_ x: CGFloat, band: Int) -> Double {
        let t = x < graphicMid ? (x - graphicMid) / (graphicMid - graphicLow) : (x - graphicMid) / (graphicHigh - graphicMid)
        // The ends of the slot are the printed ±12.
        if t >= 0.999 { return VintageGraphicEQ.range }
        if t <= -0.999 { return -VintageGraphicEQ.range }
        let d = min(max(VintageGraphicEQ.dB(travel: Double(min(max(t, -1), 1)), band: band), -VintageGraphicEQ.range), VintageGraphicEQ.range)
        return abs(d) < 0.15 ? 0 : d   // the centre detent catches
    }

    static let graphic: VintagePanel = {
        let a = VintageArtwork.graphic
        var controls: [VintageControl] = (0..<graphicBandParts.count).map { i in
            let part = a[graphicBandParts[i]]
            // The whole slot row takes the touch, so the cap is easy to catch wherever it sits.
            let row = CGRect(x: graphicLow - part.rect.width / 2 - 6, y: part.rect.minY - 6,
                             width: graphicHigh - graphicLow + part.rect.width + 12, height: part.rect.height + 12)
            return VintageControl(id: "vgraphic.band\(i)", hit: .box(row),
                                  action: .fader(VintageFaderLaw(vertical: false, low: graphicLow, high: graphicHigh,
                                                                 position: { graphicX($0, band: i) }, value: { graphicDB($0, band: i) },
                                                                 follows: false)))
        }
        controls += [
            VintageControl(id: "vgraphic.polarity", hit: .box(a["polarity"].rect.insetBy(dx: -6, dy: -6)), action: .toggle),
            VintageControl(id: "vgraphic.analog", hit: .box(a["analog"].rect.insetBy(dx: -6, dy: -6)), action: .toggle),
            VintageControl(id: "vgraphic.output", hit: .disc(a["output"].center, a["output"].radius), action: .knob(outputTravel)),
            VintageControl(id: "vgraphic.in", hit: .box(a["eq_in"].rect.insetBy(dx: -6, dy: -6)), action: .toggle)
        ]
        return VintagePanel(size: a.size, controls: controls)
    }()

    // VINTAGE CONSOLE EQ
    static let lineTravel = VintageTravel.stepped(7, step: 45)
    static let micTravel = VintageTravel.stepped(13, step: 22.5)
    static let midTravel = VintageTravel.stepped(7, step: 45)
    static let lowTravel = VintageTravel.stepped(5, step: 45)
    static let hpfTravel = VintageTravel.stepped(5, step: 45)
    static let hfTravel = VintageTravel.sweep(135)
    /// The frequency collar round the MID and LOW knobs: its ring, outside the knob (plate pixels).
    static let collarWidth: CGFloat = 15

    /// The channel fader's printed scale (cap centre y on the plate for each mark).
    static let faderMarks: [(db: Double, y: CGFloat)] = [(10, 360), (5, 431), (0, 501), (-5, 572), (-10, 641),
                                                         (-20, 706), (-30, 764), (-40, 821), (VintageConsoleEQ.faderFloor, 887)]
    static func faderY(_ db: Double) -> CGFloat {
        let d = min(max(db, VintageConsoleEQ.faderFloor), 10)
        for i in 1..<faderMarks.count where d >= faderMarks[i].db {
            let a = faderMarks[i - 1], b = faderMarks[i]
            return b.y + (a.y - b.y) * CGFloat((d - b.db) / (a.db - b.db))
        }
        return faderMarks[faderMarks.count - 1].y
    }
    static func faderDB(_ y: CGFloat) -> Double {
        let yy = min(max(y, faderMarks[0].y), faderMarks[faderMarks.count - 1].y)
        for i in 1..<faderMarks.count where yy <= faderMarks[i].y {
            let a = faderMarks[i - 1], b = faderMarks[i]
            let d = a.db + (b.db - a.db) * Double((yy - a.y) / (b.y - a.y))
            return abs(d) < 0.3 ? 0 : d    // the 0 dB mark catches
        }
        return VintageConsoleEQ.faderFloor
    }

    static let console: VintagePanel = {
        let a = VintageArtwork.console
        let fader = a["channel_fader"]
        func collar(_ part: String, _ id: String, _ t: VintageTravel) -> VintageControl {
            let p = a[part]
            return VintageControl(id: id, hit: .ring(p.center, inner: p.radius - 4, outer: p.radius + collarWidth + 14), action: .selector(t, values: nil))
        }
        func flip(_ part: String, _ id: String) -> VintageControl {
            VintageControl(id: id, hit: .box(a[part].rect.insetBy(dx: -8, dy: -8)), action: .toggle)
        }
        return VintagePanel(size: a.size, controls: [
            flip("line_mic", "vconsole.mic"),
            flip("pad", "vconsole.pad"),
            VintageControl(id: "vconsole.linegain", altID: "vconsole.micgain", switchID: "vconsole.mic",
                           hit: .disc(a["eq_gain"].center, a["eq_gain"].radius), action: .selector(lineTravel, values: nil),
                           altAction: .selector(micTravel, values: nil)),
            VintageControl(id: "vconsole.hf", hit: .disc(a["hf"].center, a["hf"].radius), action: .knob(hfTravel)),
            // The outer frequency selector includes its printed scale and has a generous hit area.
            VintageControl(id: "vconsole.midfreq", hit: .ring(a["hmf"].center, inner: a["hmf"].radius * 0.66, outer: a["hmf"].radius + collarWidth + 35), action: .selector(midTravel, values: nil)),
            VintageControl(id: "vconsole.mid", hit: .disc(a["hmf"].center, a["hmf"].radius * 0.66), action: .knob(.sweep(135))),
            collar("lmf", "vconsole.lowfreq", lowTravel),
            VintageControl(id: "vconsole.low", hit: .disc(a["lmf"].center, a["lmf"].radius - 4), action: .knob(.sweep(135))),
            VintageControl(id: "vconsole.hpf", hit: .disc(a["lf"].center, a["lf"].radius), action: .selector(hpfTravel, values: nil)),
            VintageControl(id: "vconsole.fader", hit: .box(CGRect(x: fader.rect.minX - 6, y: faderMarks[0].y - fader.rect.height / 2,
                                                                  width: fader.rect.width + 12, height: faderMarks[faderMarks.count - 1].y - faderMarks[0].y + fader.rect.height)),
                           action: .fader(VintageFaderLaw(vertical: true, low: faderMarks[0].y, high: faderMarks[faderMarks.count - 1].y,
                                                          position: { faderY($0) }, value: { faderDB($0) }, follows: true))),
            VintageControl(id: "vconsole.output", hit: .disc(a["output"].center, a["output"].radius), action: .knob(.sweep(126))),
            flip("eq", "vconsole.eq"),
            flip("phase", "vconsole.phase"),
            flip("power", "vconsole.power")
        ])
    }()
}
