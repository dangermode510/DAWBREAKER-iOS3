// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - VU needles and the true-peak window, moved outside SwiftUI
//
// The master's arc VUs (Spatial / Precision Dark mixer) moved every display tick through a SwiftUI body and a Canvas. Like the mixer's ladders
// (UI/LayerMeters.swift), they are now shape layers that the meter moves directly on each
// publish: a tick sets one or two paths and nothing else. Each needle is drawn exactly as its
// Canvas drew it (same points, widths, colours and caps). The scale, marks and captions around
// them never moved and stay in SwiftUI.
//
// The master's true-peak window watched the whole meter, so it re-ran every tick although its
// text changes only when the held peak moves a tenth of a dB. It now watches `TruePeakReading`,
// which publishes only when the text or the red state changes.

/// A VU needle on a shape layer, in one of the shell's two looks.
final class VUNeedleLayerView: LayerMeterView {
    enum Look: Equatable {
        /// Spatial arc VU (AltArcVU): an orange needle from 0.25 to 1.0 radius.
        case arc
        /// Precision Dark arc VU: a glowing arc along the scale up to the level and a short tip.
        case hud
    }

    var look: Look = .arc { didSet { if look != oldValue { restyle() } } }
    /// "L" / "R" read that side; anything else reads both.
    var caption = "" { didSet { accessibilityLabel = "Meter " + caption } }

    private let halo = CAShapeLayer()     // HUD glow
    private let needle = CAShapeLayer()   // the needle, or the HUD arc
    private let tip = CAShapeLayer()      // HUD tip
    private var size = CGSize.zero
    private var shownLevel = -90.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        isAccessibilityElement = true
        for l in [halo, needle, tip] {
            l.fillColor = nil
            l.lineCap = .round
            l.lineJoin = .round
            l.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull(), "lineWidth": NSNull()]
            layer.addSublayer(l)
        }
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var accessibilityValue: String? {
        get { String(format: "%.0f dB", shownLevel) }
        set {}
    }

    private func restyle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch look {
        case .arc:
            halo.isHidden = true; tip.isHidden = true
            needle.lineCap = .round
            needle.lineWidth = 2.5
            needle.strokeColor = LayerMeterView.cg(AltShell.needle)
        case .hud:
            halo.isHidden = false; tip.isHidden = false
            halo.lineCap = .round; needle.lineCap = .round
            halo.lineWidth = 8          // PrecisionHUD.glow: 4 × the 2 pt line at 22 %
            needle.lineWidth = 2
            tip.lineWidth = 2
        }
        CATransaction.commit()
        meterMoved()
    }

    override func layoutLayers(_ size: CGSize) {
        self.size = size
        for l in [halo, needle, tip] { l.frame = CGRect(origin: .zero, size: size) }
    }

    override func render(_ meter: ChannelMeter) {
        let level = caption == "L" ? meter.vuLeftDecibels : caption == "R" ? meter.vuRightDecibels : meter.vuDecibels
        shownLevel = level
        guard size.width > 0, size.height > 0 else { return }
        switch look {
        case .arc:
            let g = AltArcVU.geometry(size)
            let deg = AltArcVU.angle(level)
            let p = CGMutablePath()
            p.move(to: AltArcVU.point(g, degrees: deg, r: 0.25))
            p.addLine(to: AltArcVU.point(g, degrees: deg, r: 1.0))
            needle.path = p
        case .hud:
            let g = AltArcVU.geometry(size)
            let deg = AltArcVU.angle(level)
            let start = -AltArcVU.sweep / 2
            let arc = CGMutablePath()
            let steps = 24
            for i in 0...steps {
                let p = AltArcVU.point(g, degrees: start + (deg - start) * Double(i) / Double(steps), r: 0.8)
                if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
            }
            let color = AltShell.meterColor(decibels: level)
            halo.path = arc
            halo.strokeColor = LayerMeterView.cg(color.opacity(0.22))
            needle.path = arc
            needle.strokeColor = LayerMeterView.cg(color)
            let t = CGMutablePath()
            t.move(to: AltArcVU.point(g, degrees: deg, r: 0.72))
            t.addLine(to: AltArcVU.point(g, degrees: deg, r: 1.0))
            tip.path = t
            tip.strokeColor = LayerMeterView.cg(color)
        }
    }
}

/// `VUNeedleLayerView` in SwiftUI: built once, updated only when the look or the size changes.
struct LayerVUNeedle: UIViewRepresentable {
    let meter: ChannelMeter
    let caption: String
    let look: VUNeedleLayerView.Look

    func makeUIView(context: Context) -> VUNeedleLayerView {
        let v = VUNeedleLayerView(frame: .zero)
        update(v)
        return v
    }

    func updateUIView(_ v: VUNeedleLayerView, context: Context) { update(v) }

    private func update(_ v: VUNeedleLayerView) {
        v.look = look
        v.caption = caption
        v.meter = meter
    }

    static func dismantleUIView(_ v: VUNeedleLayerView, coordinator: ()) { v.meter = nil }
}

// MARK: - The true-peak window's reading

/// What the master's true-peak window shows: its text and whether it is red. Follows the meter
/// while the window is on screen and publishes only when one of the two changes.
final class TruePeakReading: ObservableObject, MeterLayerTarget {
    @Published private(set) var text = MeterPeakWindow.text(-90)
    @Published private(set) var over = false
    private weak var meter: ChannelMeter?

    func follow(_ m: ChannelMeter?) {
        guard m !== meter else { return }
        meter?.removeLayerView(self)
        meter = m
        m?.addLayerView(self)
        meterMoved()
    }

    func meterMoved() {
        guard let m = meter else { return }
        let t = MeterPeakWindow.text(m.truePeakHoldDecibels)
        let o = m.truePeakHoldDecibels >= 0 || m.clipped
        if t != text { text = t }
        if o != over { over = o }
    }
}
