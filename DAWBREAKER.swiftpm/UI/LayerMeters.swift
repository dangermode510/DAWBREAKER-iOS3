// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Mixer meters drawn on the screen's own layers
//
// The mixer's moving meters (the Spatial / Alternate ladders and GR bars, the Classic fader
// meters, signal trail and COMP / GATE lamps) are small UIViews whose layers the display clock
// moves directly: a meter tick sets a few layer frames and opacities and never goes through
// SwiftUI. Before (CPU reports from build 68, 2026-11-16) every tick re-ran a SwiftUI body and
// redrew a Canvas per meter on every strip on screen, and that view-graph work was most of the
// 60 % of a core the app used with the mixer open, so scrolling dropped frames while music
// played. Now SwiftUI builds each meter once (and again only when the strip comes into or leaves
// the screen, or the theme changes); the levels themselves never touch it.
//
// Each look is drawn exactly as its SwiftUI Canvas drew it: same rects, colours, corners and
// order. A layer view only moves while it is in a window and its meter is live (MeterGate still
// hands an off-screen strip the resting meter, which never moves).

/// A layer-drawn meter view: registers with its ChannelMeter while it is in a window, and the
/// meter calls `meterMoved()` on each publish (ChannelMeter.apply, on the main thread).
class LayerMeterView: UIView, MeterLayerTarget {
    var meter: ChannelMeter? {
        didSet {
            guard meter !== oldValue else { return }
            oldValue?.removeLayerView(self)
            if window != nil { meter?.addLayerView(self) }
            meterMoved()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { meter?.addLayerView(self); meterMoved() } else { meter?.removeLayerView(self) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutLayers(bounds.size)
        if let m = meter { render(m) }
        CATransaction.commit()
    }

    /// The meter's readings changed: move the layers (no implicit animation: the ballistics
    /// already move them smoothly).
    func meterMoved() {
        guard let m = meter, window != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        render(m)
        CATransaction.commit()
    }

    /// Places the fixed layers for a new size (subclasses).
    func layoutLayers(_ size: CGSize) {}
    /// Shows the meter's current readings (subclasses).
    func render(_ meter: ChannelMeter) {}

    /// A plain layer with no implicit animations.
    static func plainLayer(_ color: CGColor? = nil, corner: CGFloat = 0) -> CALayer {
        let l = CALayer()
        l.backgroundColor = color
        l.cornerRadius = corner
        l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "opacity": NSNull(),
                     "backgroundColor": NSNull(), "hidden": NSNull(), "path": NSNull(), "fillColor": NSNull()]
        return l
    }

    static func cg(_ c: Color) -> CGColor { UIColor(c).cgColor }
}

// MARK: - The Spatial / Alternate segmented ladder (AltSegmentMeter)

/// 40 segment layers lit by the louder side's peak and the peak-hold mark: a tick changes only
/// the opacity of the segments whose state changed.
final class SegmentLadderView: LayerMeterView {
    var segments = 40 { didSet { if segments != oldValue { rebuild() } } }
    /// Mint, amber, red (the theme's meter colours).
    var colors: [CGColor] = [] { didSet { recolor() } }
    private var cells: [CALayer] = []
    private var lit: [Bool] = []
    /// Every segment's opacity is set on the next render (new layers or a new size).
    private var dirty = true
    private var shownLevel = -90.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityLabel = "Level"
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var accessibilityValue: String? {
        get { String(format: "%.0f dB", shownLevel) }
        set {}
    }

    private func rebuild() {
        cells.forEach { $0.removeFromSuperlayer() }
        let n = max(segments, 1)
        cells = (0..<n).map { _ in LayerMeterView.plainLayer(nil, corner: 1) }
        cells.forEach { layer.addSublayer($0) }
        lit = Array(repeating: true, count: n)
        dirty = true
        recolor()
        setNeedsLayout()
    }

    private func recolor() {
        guard colors.count == 3 else { return }
        let n = cells.count
        for (i, c) in cells.enumerated() {
            let mid = (Double(i) + 0.5) / Double(n)
            c.backgroundColor = colors[SegmentLadderView.zone(atFraction: mid)]
        }
    }

    /// 0 mint, 1 amber, 2 red: the zone of the ladder at `f` (AltSegmentMeter.color(atFraction:)).
    static func zone(atFraction f: Double) -> Int {
        if f > AltMeterScale.fraction(0) { return 2 }
        if f > AltMeterScale.fraction(-6.5) { return 1 }
        return 0
    }

    override func layoutLayers(_ size: CGSize) {
        let n = cells.count, gap: CGFloat = 2
        let segH = max(1, (size.height - gap * CGFloat(n - 1)) / CGFloat(n))
        for (i, c) in cells.enumerated() {
            // Segment 0 is the bottom one.
            c.frame = CGRect(x: 0, y: CGFloat(n - 1 - i) * (segH + gap), width: size.width, height: segH)
        }
        dirty = true
    }

    override func render(_ meter: ChannelMeter) {
        let level = max(meter.leftDecibels, meter.rightDecibels)
        shownLevel = level
        let litFraction = AltMeterScale.fraction(level)
        let holdFraction = AltMeterScale.fraction(max(meter.holdLeft, meter.holdRight))
        let n = cells.count
        for i in 0..<n {
            let on = AltSegmentMeter.segmentLit(i, of: n, litFraction: litFraction)
                || AltSegmentMeter.segmentHolds(i, of: n, holdFraction: holdFraction)
            if on != lit[i] || dirty {
                lit[i] = on
                cells[i].opacity = on ? 1 : 0.13
            }
        }
        dirty = false
    }
}

/// `SegmentLadderView` in SwiftUI. Builds once; only the theme's colours update it.
struct SegmentLadder: UIViewRepresentable {
    let meter: ChannelMeter
    let segments: Int
    let mint: Color, amber: Color, red: Color

    func makeUIView(context: Context) -> SegmentLadderView {
        let v = SegmentLadderView(frame: .zero)
        update(v)
        return v
    }

    func updateUIView(_ v: SegmentLadderView, context: Context) { update(v) }

    private func update(_ v: SegmentLadderView) {
        v.segments = segments
        let c = [mint, amber, red].map(LayerMeterView.cg)
        if c != v.colors { v.colors = c }
        v.meter = meter
    }

    static func dismantleUIView(_ v: SegmentLadderView, coordinator: ()) { v.meter = nil }
}

// MARK: - Console E GR bars (AltGRMeters)

/// One GR bar: the well, the filled steps up to the reduction (mint to 3 dB, amber to 6, red
/// beyond) and the step marks over the fill.
final class GRBarView: LayerMeterView {
    /// true: the gate / expander's reduction; false: the compressor's.
    var gate = false
    var wellColor: CGColor? { didSet { well.backgroundColor = wellColor } }
    var tickColor: CGColor? { didSet { ticks.forEach { $0.backgroundColor = tickColor } } }
    /// Mint, amber, red.
    var colors: [CGColor] = [] { didSet { recolor() } }
    private let well = LayerMeterView.plainLayer(nil, corner: 2)
    private var fills: [CALayer] = []
    private var ticks: [CALayer] = []
    private var shownGR = 0.0
    private var size: CGSize = .zero

    private static var steps: Int { AltGRMeters.marks.count - 1 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(well)
        fills = (0..<GRBarView.steps).map { _ in LayerMeterView.plainLayer() }
        fills.forEach { layer.addSublayer($0) }
        ticks = (1..<GRBarView.steps).map { _ in LayerMeterView.plainLayer() }
        ticks.forEach { layer.addSublayer($0) }
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var accessibilityValue: String? {
        get { String(format: "%.1f dB", shownGR) }
        set {}
    }

    private func recolor() {
        guard colors.count == 3 else { return }
        for (i, f) in fills.enumerated() {
            let m = AltGRMeters.marks[i]
            f.backgroundColor = colors[m >= 6 ? 2 : (m >= 3 ? 1 : 0)]
        }
    }

    override func layoutLayers(_ size: CGSize) {
        self.size = size
        well.frame = CGRect(origin: .zero, size: size)
        let steps = GRBarView.steps
        for (k, t) in ticks.enumerated() {
            let x = CGFloat(k + 1) / CGFloat(steps) * size.width
            t.frame = CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)
        }
    }

    override func render(_ meter: ChannelMeter) {
        let gr = gate ? meter.gateGR : meter.compGR
        shownGR = gr
        let w = size.width, h = size.height
        let filled = CGFloat(AltGRMeters.position(gr)) * w
        let steps = GRBarView.steps
        for (i, f) in fills.enumerated() {
            let x0 = CGFloat(i) / CGFloat(steps) * w, x1 = CGFloat(i + 1) / CGFloat(steps) * w
            if filled > x0 {
                f.isHidden = false
                f.frame = CGRect(x: x0, y: 1, width: min(filled, x1) - x0, height: max(0, h - 2))
            } else if !f.isHidden {
                f.isHidden = true
            }
        }
    }
}

/// `GRBarView` in SwiftUI.
struct GRBar: UIViewRepresentable {
    let meter: ChannelMeter
    let gate: Bool
    let well: Color, tick: Color
    let mint: Color, amber: Color, red: Color

    func makeUIView(context: Context) -> GRBarView {
        let v = GRBarView(frame: .zero)
        update(v)
        return v
    }

    func updateUIView(_ v: GRBarView, context: Context) { update(v) }

    private func update(_ v: GRBarView) {
        v.gate = gate
        v.accessibilityLabel = gate ? "Gate gain reduction" : "Compressor gain reduction"
        let w = LayerMeterView.cg(well), t = LayerMeterView.cg(tick)
        if v.wellColor != w { v.wellColor = w }
        if v.tickColor != t { v.tickColor = t }
        let c = [mint, amber, red].map(LayerMeterView.cg)
        if c != v.colors { v.colors = c }
        v.meter = meter
    }

    static func dismantleUIView(_ v: GRBarView, coordinator: ()) { v.meter = nil }
}

/// A GR bar's reading ("0.0", "-4.2"), right-aligned: amber while it reduces.
final class GRReadoutView: LayerMeterView {
    var gate = false
    var font: UIFont = .monospacedDigitSystemFont(ofSize: 9, weight: .semibold) { didSet { label.font = font } }
    var activeColor: UIColor = .orange { didSet { shown = nil } }
    var restColor: UIColor = .gray { didSet { shown = nil } }
    private let label = UILabel()
    private var shown: String? = nil

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .right
        label.numberOfLines = 1
        label.font = font
        addSubview(label)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutLayers(_ size: CGSize) { label.frame = CGRect(origin: .zero, size: size) }

    override func render(_ meter: ChannelMeter) {
        let gr = gate ? meter.gateGR : meter.compGR
        let text = AltGRMeters.text(gr)
        guard text != shown else { return }
        shown = text
        label.text = text
        label.textColor = gr >= 0.05 ? activeColor : restColor
    }
}

/// `GRReadoutView` in SwiftUI.
struct GRReadout: UIViewRepresentable {
    let meter: ChannelMeter
    let gate: Bool
    let font: UIFont
    let active: Color, rest: Color

    func makeUIView(context: Context) -> GRReadoutView {
        let v = GRReadoutView(frame: .zero)
        update(v)
        return v
    }

    func updateUIView(_ v: GRReadoutView, context: Context) { update(v) }

    private func update(_ v: GRReadoutView) {
        v.gate = gate
        if v.font != font { v.font = font }
        let a = UIColor(active), r = UIColor(rest)
        if v.activeColor != a { v.activeColor = a }
        if v.restColor != r { v.restColor = r }
        v.meter = meter
        v.meterMoved()
    }

    static func dismantleUIView(_ v: GRReadoutView, coordinator: ()) { v.meter = nil }
}

// MARK: - Classic strip fader meters (MeteredStripFader)

/// The live signal trail inside the Classic fader: a mirrored waveform scrolling up from the
/// bottom, oldest at the top (StripFaderMeters.drawTrail), one shape layer.
final class FaderTrailView: LayerMeterView {
    var tint: CGColor? { didSet { shape.fillColor = tint } }
    private let trail = SignalTrailBox()
    private let shape = CAShapeLayer()
    private var size: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        shape.actions = ["path": NSNull(), "fillColor": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.addSublayer(shape)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutLayers(_ size: CGSize) {
        self.size = size
        shape.frame = CGRect(origin: .zero, size: size)
    }

    override func meterMoved() {
        // The trail moves on as the left level does, as the SwiftUI trail did.
        if let m = meter { trail.advance(left: m.leftDecibels, right: m.rightDecibels) }
        super.meterMoved()
    }

    override func render(_ meter: ChannelMeter) {
        let ring = trail.trail
        let count = ring.count
        guard count > 1 else { shape.path = nil; return }
        let mid = size.width / 2
        let top = MeteredStripFader.capHeight / 2, bottom = size.height - MeteredStripFader.capHeight / 2
        let step = (bottom - top) / CGFloat(SignalTrail.capacity - 1)
        let path = CGMutablePath()
        for i in 0..<count {
            let y = bottom - CGFloat(count - 1 - i) * step
            let half = max(0.5, CGFloat(ring.amplitude(i)) * (mid - 3))
            path.addRect(CGRect(x: mid - half, y: y - step / 2, width: half * 2, height: max(1, step)))
        }
        shape.path = path
    }
}

/// The L / R bars inside the Classic fader: the track, the green / yellow / red bands filled up
/// to the level and the hold mark (StripFaderMeters.bar).
final class FaderBarsView: LayerMeterView {
    var trackColor: CGColor? { didSet { sides.forEach { $0.track.backgroundColor = trackColor } } }
    var holdColor: CGColor? { didSet { held = nil } }
    var redColor: CGColor? { didSet { held = nil } }
    private struct Side {
        let track = LayerMeterView.plainLayer()
        let bands = (0..<3).map { _ in LayerMeterView.plainLayer() }
        let hold = LayerMeterView.plainLayer()
    }
    private let sides = [Side(), Side()]
    private var size: CGSize = .zero
    private var held: [Bool]? = nil

    /// The bands: green to -12, yellow to -3, red above (StripFaderMeters).
    static let bandRanges: [(lo: Double, hi: Double)] = [(-120, -12), (-12, -3), (-3, 6)]

    override init(frame: CGRect) {
        super.init(frame: frame)
        for s in sides {
            layer.addSublayer(s.track)
            s.bands.forEach { layer.addSublayer($0) }
            layer.addSublayer(s.hold)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setBandColors(_ c: [CGColor]) {
        for s in sides { for (i, b) in s.bands.enumerated() where i < c.count { b.backgroundColor = c[i] } }
    }

    private func x(_ side: Int) -> CGFloat { size.width / 2 + (side == 0 ? -13 : 8) }

    override func layoutLayers(_ size: CGSize) {
        self.size = size
        let h = size.height
        let bottom = MeteredStripFader.y(forDecibels: -120, height: h), top = MeteredStripFader.y(forDecibels: 6, height: h)
        for (k, s) in sides.enumerated() {
            s.track.frame = CGRect(x: x(k), y: top, width: 5, height: bottom - top)
        }
        held = nil
    }

    override func render(_ meter: ChannelMeter) {
        let h = size.height
        let levels = [(meter.leftDecibels, meter.holdLeft), (meter.rightDecibels, meter.holdRight)]
        var nowHeld = [false, false]
        for (k, s) in sides.enumerated() {
            let (dB, hold) = levels[k]
            let x = x(k)
            for (i, band) in FaderBarsView.bandRanges.enumerated() {
                if dB > band.lo {
                    let y0 = MeteredStripFader.y(forDecibels: band.lo, height: h)
                    let y1 = MeteredStripFader.y(forDecibels: min(dB, band.hi), height: h)
                    s.bands[i].isHidden = false
                    s.bands[i].frame = CGRect(x: x, y: y1, width: 5, height: max(0, y0 - y1))
                } else if !s.bands[i].isHidden {
                    s.bands[i].isHidden = true
                }
            }
            if hold > -89 {
                let y = MeteredStripFader.y(forDecibels: min(hold, 6), height: h)
                s.hold.isHidden = false
                s.hold.frame = CGRect(x: x, y: y - 0.75, width: 5, height: 1.5)
                nowHeld[k] = hold > -3
            } else if !s.hold.isHidden {
                s.hold.isHidden = true
            }
        }
        // The hold mark is red near the top, white below.
        if held != nowHeld {
            held = nowHeld
            for (k, s) in sides.enumerated() { s.hold.backgroundColor = nowHeld[k] ? redColor : holdColor }
        }
    }
}

/// The Classic fader's moving parts in SwiftUI: the trail under the printed scale, the bars
/// over it (the order StripFaderMeters drew them in).
struct FaderTrail: UIViewRepresentable {
    let meter: ChannelMeter
    let tint: Color

    func makeUIView(context: Context) -> FaderTrailView {
        let v = FaderTrailView(frame: .zero)
        updateUIView(v, context: context)
        return v
    }

    func updateUIView(_ v: FaderTrailView, context: Context) {
        let t = LayerMeterView.cg(tint.opacity(0.35))
        if v.tint != t { v.tint = t }
        v.meter = meter
    }

    static func dismantleUIView(_ v: FaderTrailView, coordinator: ()) { v.meter = nil }
}

struct FaderBars: UIViewRepresentable {
    let meter: ChannelMeter
    let track: Color

    func makeUIView(context: Context) -> FaderBarsView {
        let v = FaderBarsView(frame: .zero)
        v.setBandColors([Color(red: 0.25, green: 0.85, blue: 0.3), Color(red: 0.95, green: 0.82, blue: 0.2), Analog.recordRed].map(LayerMeterView.cg))
        v.holdColor = LayerMeterView.cg(.white)
        v.redColor = LayerMeterView.cg(Analog.recordRed)
        updateUIView(v, context: context)
        return v
    }

    func updateUIView(_ v: FaderBarsView, context: Context) {
        let t = LayerMeterView.cg(track)
        if v.trackColor != t { v.trackColor = t }
        v.meter = meter
    }

    static func dismantleUIView(_ v: FaderBarsView, coordinator: ()) { v.meter = nil }
}

// MARK: - Classic COMP / GATE lamps (ConsoleGRLamp)

/// Three 6 pt lamps, 1 pt apart, top to bottom: red past 6 dB of reduction, yellow past 2 dB,
/// green while the section is in; each dims to 15 % when out.
final class GRLampsView: LayerMeterView {
    var on = false { didSet { if on != oldValue { lit = nil; meterMoved() } } }
    private let lamps = (0..<3).map { _ in LayerMeterView.plainLayer(nil, corner: 3) }
    private var lit: [Bool]? = nil
    private static let colors: [UIColor] = [UIColor(Analog.recordRed), UIColor(Color.yellow), UIColor(Analog.midiGreen)]

    override init(frame: CGRect) {
        super.init(frame: frame)
        lamps.forEach { layer.addSublayer($0) }
        for (i, l) in lamps.enumerated() { l.frame = CGRect(x: 0, y: CGFloat(i) * 7, width: 6, height: 6) }
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutLayers(_ size: CGSize) {
        for (i, l) in lamps.enumerated() { l.frame = CGRect(x: (size.width - 6) / 2, y: CGFloat(i) * 7, width: 6, height: 6) }
    }

    override func render(_ meter: ChannelMeter) {
        let gr = meter.consoleGR
        let now = [on && gr > 6, on && gr > 2, on]
        guard now != lit else { return }
        lit = now
        for (i, l) in lamps.enumerated() {
            l.backgroundColor = GRLampsView.colors[i].withAlphaComponent(now[i] ? 1 : 0.15).cgColor
        }
    }
}

struct GRLamps: UIViewRepresentable {
    let meter: ChannelMeter
    let on: Bool

    func makeUIView(context: Context) -> GRLampsView {
        let v = GRLampsView(frame: .zero)
        updateUIView(v, context: context)
        return v
    }

    func updateUIView(_ v: GRLampsView, context: Context) {
        v.on = on
        v.meter = meter
    }

    static func dismantleUIView(_ v: GRLampsView, coordinator: ()) { v.meter = nil }
}

// MARK: - LED ladders (LEDBar look): track headers, the Fader dock, the Classic master

/// An `LEDBar` ladder lit from a meter side: `segments` layers, top first, 1.5 pt apart, each lit
/// or at 12 % (LEDBar's own rule and colours). A tick changes only the segments that flipped.
final class LEDLadderView: LayerMeterView {
    var side: MeterSide = .louder
    var scale: EvenMeterScale? = nil { didSet { if scale != oldValue { rebuild() } } }
    var segments = 14 { didSet { if segments != oldValue { rebuild() } } }
    private var cells: [CALayer] = []
    private var thresholds: [Double] = []
    private var lit: [Bool] = []
    private var dirty = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func rebuild() {
        cells.forEach { $0.removeFromSuperlayer() }
        let n = max(1, segments), sc = scale
        thresholds = (0..<n).map { LEDBar.threshold(top: $0, of: n, scale: sc) }
        cells = (0..<n).map { i in
            let colorAt = sc == nil ? thresholds[i] : LEDBar.threshold(top: i - 1, of: n, scale: sc)
            return LayerMeterView.plainLayer(LayerMeterView.cg(LEDBar.color(colorAt)))
        }
        cells.forEach { layer.addSublayer($0) }
        lit = Array(repeating: false, count: n)
        dirty = true
        setNeedsLayout()
    }

    override func layoutLayers(_ size: CGSize) {
        let n = cells.count
        let segH = max(1, (size.height - CGFloat(n - 1) * 1.5) / CGFloat(n))
        for (i, c) in cells.enumerated() { c.frame = CGRect(x: 0, y: CGFloat(i) * (segH + 1.5), width: size.width, height: segH) }
        dirty = true
    }

    override func render(_ meter: ChannelMeter) {
        let dB: Double
        switch side {
        case .left: dB = meter.leftDecibels
        case .right: dB = meter.rightDecibels
        case .louder: dB = max(meter.leftDecibels, meter.rightDecibels)
        }
        let even = scale == nil
        for i in cells.indices {
            let on = even ? dB >= thresholds[i] : dB > thresholds[i]
            if on != lit[i] || dirty {
                lit[i] = on
                cells[i].opacity = on ? 1 : 0.12
            }
        }
        dirty = false
    }
}

/// An `LEDBar` whose level comes straight from a meter, layer-drawn: same well, inset and
/// segments as LEDBar, but a meter tick never redraws SwiftUI.
struct MeterLEDLadder: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let meter: ChannelMeter
    var side: MeterSide = .louder
    var segments = 14
    var width: CGFloat = 8
    var scale: EvenMeterScale? = nil

    var body: some View {
        LEDLadderLayers(meter: meter, side: side, segments: segments, scale: scale)
            .frame(width: width)
            .padding(LEDBar.inset)
            .background(RoundedRectangle(cornerRadius: 2).fill(paletteWatch.well))
    }
}

private struct LEDLadderLayers: UIViewRepresentable {
    let meter: ChannelMeter
    let side: MeterSide
    let segments: Int
    let scale: EvenMeterScale?

    func makeUIView(context: Context) -> LEDLadderView {
        let v = LEDLadderView(frame: .zero)
        updateUIView(v, context: context)
        return v
    }

    func updateUIView(_ v: LEDLadderView, context: Context) {
        v.side = side
        v.segments = segments
        v.scale = scale
        v.meter = meter
        v.meterMoved()
    }

    static func dismantleUIView(_ v: LEDLadderView, coordinator: ()) { v.meter = nil }
}
