// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Mixer meters drawn on the screen's own layers
//
// The mixer's moving meters (the segmented ladders, the GR bars and the LED ladders) are small
// UIViews whose layers the display clock moves directly: a meter tick sets a few layer frames and opacities and never goes through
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

// MARK: - The segmented ladder (AltSegmentMeter)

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
    private var shownLeft = -90.0, shownRight = -90.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityLabel = "Stereo level"
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var accessibilityValue: String? {
        get { String(format: "Left %.0f dB, right %.0f dB", shownLeft, shownRight) }
        set {}
    }

    private func rebuild() {
        cells.forEach { $0.removeFromSuperlayer() }
        let n = max(segments, 1)
        cells = (0..<(n * 2)).map { _ in LayerMeterView.plainLayer(nil, corner: 1) }
        cells.forEach { layer.addSublayer($0) }
        lit = Array(repeating: true, count: n * 2)
        dirty = true
        recolor()
        setNeedsLayout()
    }

    private func recolor() {
        guard colors.count == 3 else { return }
        let n = max(segments, 1)
        for (i, c) in cells.enumerated() {
            let mid = (Double(i % n) + 0.5) / Double(n)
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
        let n = max(segments, 1), gap: CGFloat = 2, split: CGFloat = 2
        let segH = max(1, (size.height - gap * CGFloat(n - 1)) / CGFloat(n))
        for (i, c) in cells.enumerated() {
            // Both channels share one calibrated track; L is the left half, R the right.
            c.frame = CGRect(x: i < n ? 0 : (size.width + split) / 2,
                             y: CGFloat(n - 1 - i % n) * (segH + gap),
                             width: max(1, (size.width - split) / 2), height: segH)
        }
        dirty = true
    }

    override func render(_ meter: ChannelMeter) {
        shownLeft = meter.leftDecibels; shownRight = meter.rightDecibels
        let n = max(segments, 1)
        for side in 0..<2 {
            let level = side == 0 ? meter.leftDecibels : meter.rightDecibels
            let held = side == 0 ? meter.holdLeft : meter.holdRight
            let litFraction = AltMeterScale.fraction(level)
            let holdFraction = AltMeterScale.fraction(held)
            for i in 0..<n {
                let index = side * n + i
                let on = AltSegmentMeter.segmentLit(i, of: n, litFraction: litFraction)
                    || AltSegmentMeter.segmentHolds(i, of: n, holdFraction: holdFraction)
                if on != lit[index] || dirty {
                    lit[index] = on
                    cells[index].opacity = on ? 1 : 0.13
                }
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

// MARK: - LED ladders (LEDBar look): the Fader dock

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

/// L and R are independent narrow ladders in one shared meter well.
struct MeterLEDStereoBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let meter: ChannelMeter
    var segments = 20

    var body: some View {
        HStack(spacing: 1) {
            LEDLadderLayers(meter: meter, side: .left, segments: segments, scale: nil).frame(width: 3)
            LEDLadderLayers(meter: meter, side: .right, segments: segments, scale: nil).frame(width: 3)
        }
        .padding(LEDBar.inset)
        .background(RoundedRectangle(cornerRadius: 2).fill(paletteWatch.well))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stereo level, left and right")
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
