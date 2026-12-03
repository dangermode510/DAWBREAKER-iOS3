// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - STEREO SPREAD's post-slot vectorscope
// Three projections of the same real L/R pairs. All analysis and drawing run on the
// display thread; the existing watched ring remains the only audio-thread work.
// Fixed-size angular bins and bounded point paths, with a 60 Hz active ceiling.

struct StereoFieldScope: UIViewRepresentable {
    let ring: StereoFieldRing
    let accent: Color
    @Environment(\.scenePhase) private var scenePhase

    func makeUIView(context: Context) -> StereoFieldScopeView { StereoFieldScopeView(ring: ring) }

    func updateUIView(_ view: StereoFieldScopeView, context: Context) {
        view.setRing(ring)
        view.setAccent(UIColor(accent))
        // Only a scene in the background stops it. An inactive scene is still on screen (Stage
        // Manager's other windows, a screenshot being taken, Control Centre pulled down), and
        // stopping there emptied the picture.
        view.setSceneActive(scenePhase != .background)
    }
}

final class StereoFieldScopeView: UIView, UIGestureRecognizerDelegate {
    /// The face is drawn at its design size and scaled up to 1.3×: layers render for that.
    private static let sharpness: CGFloat = KitFaceLayout.maxScale
    private static let restRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
    private static var runRange: CAFrameRateRange {
        let hz = min(Float(60), DisplayClock.screenHz)
        return CAFrameRateRange(minimum: hz / 2, maximum: hz, preferred: hz)
    }
    /// Eight frames of scope persistence, progressively fading.
    private static let ages: Int = 8
    private static let ageOpacity: [Float] = [1, 0.76, 0.56, 0.40, 0.27, 0.17, 0.10, 0.05]
    /// After this long with no new pairs (the slot fell asleep) the rays fade out.
    private static let staleSeconds: Double = 0.05
    private static let meterLabels: [String] = ["L", "R", "MID", "SIDE"]
    private static let scaleMarks: [Float] = [6, 0, -12, -24, -36, -48, -60]
    private static let fieldMarksDB: [Float] = [-12, -6, 0]
    private enum Mode: Int { case sample, level, lissajous }
    private var mode: Mode = .level
    private let modeControl = UISegmentedControl(items: ["Polar Sample", "Polar Level", "Lissajous"])
    private static let bins = StereoFieldScopeMath.levelBins
    private static let clipBins = StereoFieldScopeMath.clipBins
    /// POLAR SAMPLE draws at most this many dots a frame (evenly picked), LISSAJOUS this many points.
    private static let maxDots = 1400, maxTrace = 2400
    private var levelShape = StereoFieldLevelShape()
    private var clipHits = [Bool](repeating: false, count: clipBins)
    private var clipDirty = false
    private let clipLayer = CAShapeLayer()
    private let balanceTrack = CALayer()
    private let balanceCentre = CALayer()
    private let balanceFill = CALayer()
    private var balanceLabels: [CATextLayer] = []
    private let balanceText = CATextLayer()
    private var balanceRect: CGRect = .zero
    private var balance: Float = 0
    private var balanceValid = false

    /// Calls the view without the display link keeping it alive.
    private final class Proxy: NSObject {
        weak var view: StereoFieldScopeView?
        init(_ view: StereoFieldScopeView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.step(link) }
    }

    private var ring: StereoFieldRing
    private var mark: Int = -1
    private let pairs: UnsafeMutablePointer<Float>
    private var meters = StereoFieldMeters()
    private var link: CADisplayLink?
    private var running = false
    private var sceneActive = false
    private var lastTime: CFTimeInterval = 0
    private var lastNew: CFTimeInterval = 0
    private var lastText: CFTimeInterval = 0
    private var shownMaximum = SIMD4<Float>(repeating: .nan)

    private var accent: UIColor = .systemTeal
    private let ink = UIColor(FaceGlass.ink)
    private let warn = UIColor(Hardware.ledRed)
    private let hot = UIColor(Hardware.amber)

    // Static picture.
    private let grid = CAShapeLayer()
    private let speakerZones = CAShapeLayer()
    private let phaseZones = CAShapeLayer()
    private var speakers: [CALayer] = []
    private var fieldLabels: [CATextLayer] = []
    private var scaleLabels: [CATextLayer] = []
    private var meterTitles: [CATextLayer] = []
    private let meterRule = CAShapeLayer()
    private let correlationTrack = CALayer()
    private let correlationCentre = CALayer()
    private var correlationLabels: [CATextLayer] = []
    // Live picture.
    private var rayLayers: [CAShapeLayer] = []      // ages × (inside, outside)
    private var rayPaths: [CGPath?] = []
    private var meterTracks: [CALayer] = []
    private var meterFills: [CAGradientLayer] = []
    private var meterMasks: [CALayer] = []
    private var meterMarks: [CALayer] = []
    private var maximumTexts: [CATextLayer] = []
    private let correlationFill = CALayer()
    private let correlationText = CATextLayer()

    // Geometry (set in layoutSubviews).
    private var centre: CGPoint = .zero
    private var radius: CGFloat = 0
    private var barRects: [CGRect] = []
    private var correlationRect: CGRect = .zero

    init(ring: StereoFieldRing) {
        self.ring = ring
        pairs = .allocate(capacity: 2 * StereoFieldRing.capacity)
        pairs.initialize(repeating: 0, count: 2 * StereoFieldRing.capacity)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        build()
        let tap = UITapGestureRecognizer(target: self, action: #selector(clearMaximum))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        isAccessibilityElement = false
        modeControl.selectedSegmentIndex = mode.rawValue
        modeControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                                            .foregroundColor: ink], for: .normal)
        modeControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .bold),
                                            .foregroundColor: UIColor.white], for: .selected)
        modeControl.selectedSegmentTintColor = accent.withAlphaComponent(0.50)
        modeControl.accessibilityLabel = "Vectorscope mode"
        modeControl.addTarget(self, action: #selector(changeMode), for: .valueChanged)
        addSubview(modeControl)
        accessibilityHint = "Tap the graph to clear clip indicators and peak readouts"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        link?.invalidate()
        if link != nil { ring.stopWatching() }
        pairs.deallocate()
    }

    // MARK: Building

    private func still<L: CALayer>(_ l: L) -> L {
        l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "path": NSNull(),
                     "opacity": NSNull(), "hidden": NSNull(), "contents": NSNull(), "string": NSNull(),
                     "backgroundColor": NSNull(), "foregroundColor": NSNull(), "fillColor": NSNull(),
                     "strokeColor": NSNull(), "colors": NSNull()]
        l.contentsScale = UIScreen.main.scale * Self.sharpness
        return l
    }

    private func text(_ s: String, size: CGFloat, weight: UIFont.Weight = .bold, mono: Bool = false) -> CATextLayer {
        let t = still(CATextLayer())
        let font: UIFont = mono ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        t.font = font
        t.fontSize = size
        t.string = s
        t.alignmentMode = .center
        t.foregroundColor = ink.withAlphaComponent(0.7).cgColor
        layer.addSublayer(t)
        return t
    }

    private func build() {
        for l in [phaseZones, speakerZones, grid, meterRule] {
            _ = still(l)
            layer.addSublayer(l)
        }
        grid.fillColor = nil
        grid.lineWidth = 0.75
        meterRule.fillColor = nil
        meterRule.lineWidth = 1
        for name in ["L", "M", "R"] { fieldLabels.append(text(name, size: 12, weight: .heavy)) }
        for db in Self.fieldMarksDB { fieldLabels.append(text(db == 0 ? "0 dB" : String(format: "%.0f", db).replacingOccurrences(of: "-", with: "−"), size: 8.5, weight: .semibold, mono: true)) }
        let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        for _ in 0..<2 {
            let s = still(CALayer())
            s.contentsGravity = .resizeAspect
            if let image = UIImage(systemName: "hifispeaker.fill", withConfiguration: config)?
                .withTintColor(ink.withAlphaComponent(0.42), renderingMode: .alwaysOriginal) {
                s.contents = UIGraphicsImageRenderer(size: image.size).image { _ in image.draw(at: .zero) }.cgImage
            }
            layer.addSublayer(s)
            speakers.append(s)
        }
        for age in 0..<Self.ages {
            for _ in 0..<2 {
                let r = still(CAShapeLayer())
                r.fillColor = nil
                r.lineWidth = 1.25
                r.lineCap = .round
                r.opacity = Self.ageOpacity[age]
                layer.addSublayer(r)
                rayLayers.append(r)
                rayPaths.append(nil)
            }
        }
        _ = still(clipLayer)
        clipLayer.fillColor = nil
        clipLayer.strokeColor = warn.cgColor
        clipLayer.lineWidth = 3
        clipLayer.lineCap = .round
        layer.addSublayer(clipLayer)
        for db in Self.scaleMarks {
            scaleLabels.append(text(db > 0 ? "+" + String(format: "%.0f", db) : String(format: "%.0f", db).replacingOccurrences(of: "-", with: "−"),
                                    size: 8.5, weight: .semibold, mono: true))
        }
        for i in 0..<StereoFieldMeters.bars {
            let track = still(CALayer())
            track.cornerRadius = 2.5
            layer.addSublayer(track)
            meterTracks.append(track)
            let fill = still(CAGradientLayer())
            fill.cornerRadius = 2.5
            fill.startPoint = CGPoint(x: 0.5, y: 1)
            fill.endPoint = CGPoint(x: 0.5, y: 0)
            let mask = still(CALayer())
            mask.backgroundColor = UIColor.black.cgColor
            fill.mask = mask
            layer.addSublayer(fill)
            meterFills.append(fill)
            meterMasks.append(mask)
            let peak = still(CALayer())
            peak.backgroundColor = ink.cgColor
            layer.addSublayer(peak)
            meterMarks.append(peak)
            meterTitles.append(text(Self.meterLabels[i], size: 10, weight: .heavy))
            maximumTexts.append(text("−∞", size: 10, weight: .bold, mono: true))
        }
        for l in [correlationTrack, correlationCentre, correlationFill] {
            _ = still(l)
            layer.addSublayer(l)
        }
        correlationTrack.cornerRadius = 3
        correlationFill.cornerRadius = 3
        for s in ["−1", "0", "+1"] { correlationLabels.append(text(s, size: 8.5, weight: .semibold, mono: true)) }
        correlationLabels.append(text("CORRELATION", size: 8.5, weight: .heavy))
        _ = still(correlationText)
        correlationText.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        correlationText.fontSize = 11
        correlationText.alignmentMode = .right
        layer.addSublayer(correlationText)
        for l in [balanceTrack, balanceCentre, balanceFill] {
            _ = still(l)
            layer.addSublayer(l)
        }
        balanceTrack.cornerRadius = 3
        balanceFill.cornerRadius = 3
        for name in ["L", "R", "STEREO BALANCE"] {
            balanceLabels.append(text(name, size: 11, weight: .semibold))
        }
        _ = still(balanceText)
        balanceText.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        balanceText.fontSize = 11
        balanceText.alignmentMode = .right
        layer.addSublayer(balanceText)
        paintColours()
    }

    func setRing(_ newRing: StereoFieldRing) {
        guard ring !== newRing else { return }
        if link != nil { ring.stopWatching() }
        ring = newRing
        mark = -1
        _ = ring.copyNew(since: &mark, into: pairs, maxPairs: StereoFieldRing.capacity)
        if link != nil { ring.startWatching() }
        clearTrails()
        meters = StereoFieldMeters()
        lastNew = 0
    }

    func setAccent(_ colour: UIColor) {
        guard colour != accent else { return }
        accent = colour
        modeControl.selectedSegmentTintColor = accent.withAlphaComponent(0.50)
        paintColours()
    }

    private func paintColours() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        grid.strokeColor = ink.withAlphaComponent(0.16).cgColor
        speakerZones.fillColor = accent.withAlphaComponent(0.13).cgColor
        phaseZones.fillColor = warn.withAlphaComponent(0.11).cgColor
        meterRule.strokeColor = ink.withAlphaComponent(0.2).cgColor
        // Even layers draw rays inside the speakers, odd ones those outside.
        for (k, r) in rayLayers.enumerated() {
            r.strokeColor = (mode == .level || k % 2 == 0 ? accent : hot).cgColor
            r.fillColor = mode == .level && k % 2 == 0 ? accent.withAlphaComponent(0.55).cgColor : nil
        }
        for t in meterTracks { t.backgroundColor = ink.withAlphaComponent(0.07).cgColor }
        for f in meterFills {
            f.colors = [accent.cgColor, accent.cgColor, hot.cgColor, warn.cgColor]
            // 0 dB sits at 60 / 66 of the bar; the colour turns hot over the last 12 dB below it.
            f.locations = [0, NSNumber(value: Double(StereoFieldMeters.fraction(-12))),
                           NSNumber(value: Double(StereoFieldMeters.fraction(-1))), NSNumber(value: Double(StereoFieldMeters.fraction(0)))]
        }
        correlationTrack.backgroundColor = ink.withAlphaComponent(0.08).cgColor
        correlationCentre.backgroundColor = ink.withAlphaComponent(0.55).cgColor
        correlationText.foregroundColor = ink.cgColor
        balanceTrack.backgroundColor = ink.withAlphaComponent(0.12).cgColor
        balanceCentre.backgroundColor = ink.withAlphaComponent(0.55).cgColor
        balanceFill.backgroundColor = accent.cgColor
        balanceText.foregroundColor = ink.cgColor
        for (i, t) in fieldLabels.enumerated() { t.foregroundColor = ink.withAlphaComponent(i < 3 ? 0.78 : 0.38).cgColor }
        for t in meterTitles { t.foregroundColor = ink.withAlphaComponent(0.78).cgColor }
        for t in scaleLabels { t.foregroundColor = ink.withAlphaComponent(0.42).cgColor }
        CATransaction.commit()
        update(now: CACurrentMediaTime(), count: 0, drawRays: false)
    }

    // MARK: Layout (once per size)

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        guard w > 40, h > 40 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Paths are in view coordinates. Give Core Animation a drawable surface.
        for l in [grid, speakerZones, phaseZones, meterRule, clipLayer] { l.frame = bounds }
        for l in rayLayers { l.frame = bounds }

        // Keep equal X/Y scales. The polar fan uses the full available width/height;
        // the Lissajous diamond is the largest undistorted diamond in the same space.
        let metersWidth: CGFloat = min(230, w * 0.24)
        let metersRect = CGRect(x: w - metersWidth, y: 0, width: metersWidth, height: h)
        let fieldRect = CGRect(x: 0, y: 0, width: w - metersWidth - 12, height: h)
        modeControl.frame = CGRect(x: fieldRect.minX + 8, y: 0, width: max(1, fieldRect.width - 16), height: 30)

        // Companion meters share the right column, leaving the whole glass height for the scope.
        let trackX = metersRect.minX + 20
        let trackWidth = max(1, metersRect.width - 40)
        correlationRect = CGRect(x: trackX, y: metersRect.maxY - 56, width: trackWidth, height: 6)
        correlationTrack.frame = correlationRect
        correlationCentre.frame = CGRect(x: correlationRect.midX - 0.5, y: correlationRect.minY - 3, width: 1, height: 12)
        place(correlationLabels[0], centre: CGPoint(x: correlationRect.minX - 12, y: correlationRect.midY), width: 24)
        place(correlationLabels[1], centre: CGPoint(x: correlationRect.midX, y: correlationRect.maxY + 7), width: 20)
        place(correlationLabels[2], centre: CGPoint(x: correlationRect.maxX + 12, y: correlationRect.midY), width: 24)
        place(correlationLabels[3], centre: CGPoint(x: correlationRect.minX + 41, y: correlationRect.minY - 13), width: 90)
        correlationText.frame = CGRect(x: correlationRect.maxX - 48, y: correlationRect.minY - 21, width: 48, height: 16)

        balanceRect = CGRect(x: trackX, y: metersRect.maxY - 10, width: trackWidth, height: 6)
        balanceTrack.frame = balanceRect
        balanceCentre.frame = CGRect(x: balanceRect.midX - 0.5, y: balanceRect.minY - 3, width: 1, height: 12)
        place(balanceLabels[0], centre: CGPoint(x: balanceRect.minX - 12, y: balanceRect.midY), width: 20)
        place(balanceLabels[1], centre: CGPoint(x: balanceRect.maxX + 13, y: balanceRect.midY), width: 20)
        place(balanceLabels[2], centre: CGPoint(x: balanceRect.minX + 55, y: balanceRect.minY - 13), width: 110)
        balanceText.frame = CGRect(x: balanceRect.maxX - 48, y: balanceRect.minY - 21, width: 48, height: 16)

        let top: CGFloat = 38
        let bottom = max(top + 1, fieldRect.maxY - 20)
        if mode == .lissajous {
            radius = max(1, min(fieldRect.width / 2 - 16, (bottom - top) / 2 - 7))
            centre = CGPoint(x: fieldRect.midX, y: (top + bottom) / 2)
        } else {
            radius = max(1, min(fieldRect.width / 2 - 16, bottom - top - 10))
            centre = CGPoint(x: fieldRect.midX, y: bottom)
        }
        layoutField()
        rebuildClips()

        // Bars: a scale column, then L R | MID SIDE.
        let scaleWidth: CGFloat = 28, gap: CGFloat = 10, split: CGFloat = 14
        let titleHeight: CGFloat = 16, readoutHeight: CGFloat = 18
        let barTop = metersRect.minY + titleHeight + 4
        let barBottom = max(barTop + 1, metersRect.maxY - 101 - readoutHeight)
        let barWidth = max(1, (metersRect.width - scaleWidth - 3 * gap - split) / 4)
        barRects = (0..<StereoFieldMeters.bars).map { i in
            let x = metersRect.minX + scaleWidth + CGFloat(i) * (barWidth + gap) + (i >= 2 ? split : 0)
            return CGRect(x: x, y: barTop, width: barWidth, height: barBottom - barTop)
        }
        for i in 0..<StereoFieldMeters.bars {
            let r = barRects[i]
            meterTracks[i].frame = r
            meterFills[i].frame = r
            place(meterTitles[i], centre: CGPoint(x: r.midX, y: metersRect.minY + titleHeight / 2), width: r.width + gap)
            place(maximumTexts[i], centre: CGPoint(x: r.midX, y: barBottom + readoutHeight / 2 + 2), width: r.width + gap)
        }
        for (k, db) in Self.scaleMarks.enumerated() {
            let y = barBottom - CGFloat(StereoFieldMeters.fraction(db)) * (barBottom - barTop)
            place(scaleLabels[k], centre: CGPoint(x: metersRect.minX + scaleWidth / 2 - 2, y: y), width: scaleWidth)
        }
        // A rule between the channel pair and the mid / side pair, and the 0 dB line across.
        let rule = CGMutablePath()
        let splitX = (barRects[1].maxX + barRects[2].minX) / 2
        rule.move(to: CGPoint(x: splitX, y: barTop))
        rule.addLine(to: CGPoint(x: splitX, y: barBottom))
        let zeroY = barBottom - CGFloat(StereoFieldMeters.fraction(0)) * (barBottom - barTop)
        rule.move(to: CGPoint(x: barRects[0].minX - 3, y: zeroY))
        rule.addLine(to: CGPoint(x: barRects[3].maxX + 3, y: zeroY))
        meterRule.path = rule
        shownMaximum = SIMD4<Float>(repeating: .nan)
        update(now: CACurrentMediaTime(), count: 0, drawRays: false)
    }

    private func place(_ t: CATextLayer, centre c: CGPoint, width: CGFloat) {
        let height = t.fontSize + 4
        t.frame = CGRect(x: c.x - width / 2, y: c.y - height / 2, width: width, height: height)
    }

    private func polarPoint(_ angle: Float, _ amplitude: Float = 1) -> CGPoint {
        CGPoint(x: centre.x + CGFloat(sinf(angle) * amplitude) * radius,
                y: centre.y - CGFloat(cosf(angle) * amplitude) * radius)
    }

    private func xyPoint(_ x: Float, _ y: Float) -> CGPoint {
        CGPoint(x: centre.x + CGFloat(x) * radius, y: centre.y - CGFloat(y) * radius)
    }

    private func layoutField() {
        let g = CGMutablePath()
        let c = centre, r = radius
        let quarter = Float.pi / 4
        for label in fieldLabels { label.isHidden = true }
        for speaker in speakers { speaker.isHidden = true }
        speakerZones.path = nil
        phaseZones.path = nil
        if mode == .lissajous {
            g.move(to: xyPoint(0, 1)); g.addLine(to: xyPoint(1, 0))
            g.addLine(to: xyPoint(0, -1)); g.addLine(to: xyPoint(-1, 0)); g.closeSubpath()
            g.move(to: xyPoint(0, 1)); g.addLine(to: xyPoint(0, -1))
            g.move(to: xyPoint(-1, 0)); g.addLine(to: xyPoint(1, 0))
            // The diagonals are the hard-panned channel axes.
            g.move(to: xyPoint(-0.5, 0.5)); g.addLine(to: xyPoint(0.5, -0.5))
            g.move(to: xyPoint(0.5, 0.5)); g.addLine(to: xyPoint(-0.5, -0.5))
        } else {
            g.move(to: CGPoint(x: c.x - r, y: c.y))
            g.addArc(center: c, radius: r, startAngle: .pi, endAngle: 0, clockwise: false)
            g.addLine(to: CGPoint(x: c.x - r, y: c.y))
            let safe = CGMutablePath()
            safe.move(to: c)
            safe.addArc(center: c, radius: r, startAngle: -.pi * 0.75, endAngle: -.pi * 0.25, clockwise: false)
            safe.closeSubpath()
            speakerZones.path = safe
            let risk = CGMutablePath()
            for angles in [(CGFloat(-Double.pi), CGFloat(-Double.pi * 0.75)), (CGFloat(-Double.pi * 0.25), CGFloat(0))] {
                risk.move(to: c)
                risk.addArc(center: c, radius: r, startAngle: angles.0, endAngle: angles.1, clockwise: false)
                risk.closeSubpath()
            }
            phaseZones.path = risk
            for a in [-quarter, 0, quarter] {
                g.move(to: c); g.addLine(to: polarPoint(a))
            }
            for db in Self.fieldMarksDB.dropLast() {
                let a = r * CGFloat(powf(10, db / 20))
                g.move(to: CGPoint(x: c.x - a, y: c.y))
                g.addArc(center: c, radius: a, startAngle: .pi, endAngle: 0, clockwise: false)
            }
        }
        grid.path = g
        fieldLabels[0].isHidden = false
        fieldLabels[2].isHidden = false
        place(fieldLabels[0], centre: CGPoint(x: c.x - r, y: c.y + 10), width: 24)
        place(fieldLabels[2], centre: CGPoint(x: c.x + r, y: c.y + 10), width: 24)
        clearTrails()
        for (i, l) in rayLayers.enumerated() {
            l.frame = bounds
            // Dots 2.4 pt round; the trace 1.1 pt; the level shape's outline 1.6 pt.
            l.lineWidth = mode == .level ? 1.6 : (mode == .sample ? 2.4 : 1.1)
            l.lineCap = .round
            l.lineJoin = .round
            l.fillColor = mode == .level && i % 2 == 0 ? accent.withAlphaComponent(0.55).cgColor : nil
            l.strokeColor = (mode == .level || i % 2 == 0 ? accent : hot).cgColor
        }
    }

    private func clearTrails() {
        for i in rayPaths.indices { rayPaths[i] = nil; rayLayers[i].path = nil }
        levelShape.clear()
    }

    @objc private func changeMode() {
        guard let selected = Mode(rawValue: modeControl.selectedSegmentIndex), selected != mode else { return }
        mode = selected
        setNeedsLayout()
        layoutIfNeeded()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = touch.view else { return true }
        return view !== modeControl && !view.isDescendant(of: modeControl)
    }

    // Clip hits are latched by raw sample direction, not by the thinned dot stream.
    // Full-scale sample peaks are indicated; this is not an inter-sample true-peak detector.
    private func rebuildClips() {
        let p = CGMutablePath()
        let step = 2 * Float.pi / Float(Self.clipBins)
        for i in clipHits.indices where clipHits[i] {
            let raw = Float(i) * step - Float.pi
            if mode == .lissajous {
                func edge(_ a: Float) -> CGPoint {
                    let x = sinf(a), y = cosf(a), d = abs(x) + abs(y)
                    return xyPoint(x / d, y / d)
                }
                p.move(to: edge(raw - step * 0.55)); p.addLine(to: edge(raw + step * 0.55))
            } else {
                var a = raw
                if a > Float.pi / 2 { a -= Float.pi }
                if a < -Float.pi / 2 { a += Float.pi }
                p.move(to: polarPoint(max(-Float.pi / 2, a - step * 0.55)))
                p.addLine(to: polarPoint(min(Float.pi / 2, a + step * 0.55)))
            }
        }
        clipLayer.path = p.isEmpty ? nil : p
        clipDirty = false
    }

    private func makeScopePaths(count: Int, seconds dt: Float) {
        for k in stride(from: rayPaths.count - 1, through: 2, by: -1) { rayPaths[k] = rayPaths[k - 2] }
        let inside = CGMutablePath(), outside = CGMutablePath()
        var leftEnergy: Float = 0, rightEnergy: Float = 0
        for k in 0..<count {
            let l = pairs[2 * k], r = pairs[2 * k + 1]
            guard l.isFinite && r.isFinite else { continue }
            leftEnergy += l * l; rightEnergy += r * r
            if let bin = StereoFieldScopeMath.clipBin(l, r), !clipHits[bin] {
                clipHits[bin] = true; clipDirty = true
            }
        }
        switch mode {
        case .level:
            // The level in every direction, filled (RMS) with its peak outline: a held shape.
            levelShape.take(pairs, count: count, seconds: dt)
            if !levelShape.isEmpty {
                inside.move(to: centre)
                outside.move(to: centre)
                for i in 0..<Self.bins {
                    let a = StereoFieldScopeMath.levelAngle(i)
                    inside.addLine(to: polarPoint(a, levelShape.rms[i]))
                    outside.addLine(to: polarPoint(a, levelShape.peak[i]))
                }
                inside.closeSubpath()
                outside.closeSubpath()
            }
        case .sample:
            // A dot per sample (evenly thinned past maxDots), at its direction and level.
            let every = max(1, (count + Self.maxDots - 1) / Self.maxDots)
            var k = 0
            while k < count {
                let l = pairs[2 * k], r = pairs[2 * k + 1]
                k += every
                guard l.isFinite, r.isFinite, max(abs(l), abs(r)) > StereoFieldMath.floor else { continue }
                let p = StereoFieldScopeMath.polar(l, r)
                let tip = xyPoint(p.x, p.y)
                let path = l * r < 0 ? outside : inside
                path.move(to: tip)
                path.addLine(to: CGPoint(x: tip.x + 0.01, y: tip.y))
            }
        case .lissajous:
            // The trace, sample to sample (evenly thinned past maxTrace).
            let every = max(1, (count + Self.maxTrace - 1) / Self.maxTrace)
            var previous: CGPoint? = nil
            var k = 0
            while k < count {
                let l = pairs[2 * k], r = pairs[2 * k + 1]
                k += every
                guard l.isFinite, r.isFinite, max(abs(l), abs(r)) > StereoFieldMath.floor else { previous = nil; continue }
                let p = StereoFieldScopeMath.lissajous(l, r)
                let tip = xyPoint(p.x, p.y)
                let path = l * r < 0 ? outside : inside
                path.move(to: previous ?? tip)
                path.addLine(to: tip)
                previous = tip
            }
        }
        rayPaths[0] = inside.isEmpty ? nil : inside
        rayPaths[1] = outside.isEmpty ? nil : outside
        if mode == .level {
            // A held shape: no trail of older frames.
            for k in 2..<rayPaths.count { rayPaths[k] = nil }
        }
        for (k, l) in rayLayers.enumerated() { l.path = rayPaths[k] }
        let measuredBalance = StereoFieldScopeMath.balance(leftEnergy: leftEnergy, rightEnergy: rightEnergy)
        balanceValid = measuredBalance != nil
        if let measuredBalance {
            balance += (measuredBalance - balance) * 0.2
        } else {
            balance = 0
        }
        if clipDirty { rebuildClips() }
    }

    // MARK: Running

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayLink()
    }

    override var isHidden: Bool {
        didSet { if oldValue != isHidden { updateDisplayLink() } }
    }

    func setSceneActive(_ active: Bool) {
        guard sceneActive != active else { return }
        sceneActive = active
        updateDisplayLink()
    }

    private func updateDisplayLink() {
        guard window != nil, !isHidden, sceneActive else {
            if let link {
                // Stops copying and drawing; the last picture stays (it fades out on its own once
                // sound returns and moves on).
                link.invalidate()
                self.link = nil
                ring.stopWatching()
                lastNew = 0
            }
            return
        }
        guard link == nil else { return }
        mark = ring.written
        ring.startWatching()
        let link = CADisplayLink(target: Proxy(self), selector: #selector(Proxy.tick(_:)))
        link.preferredFrameRateRange = Self.restRange
        running = false
        lastTime = 0
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    fileprivate func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let n = ring.copyNew(since: &mark, into: pairs, maxPairs: StereoFieldRing.capacity)
        if n == 0 && !running && meters.settled && rayPaths.allSatisfy({ $0 == nil }) {
            lastTime = now
            return
        }
        if n > 0 { lastNew = now }
        let fresh = n > 0 || now - lastNew > Self.staleSeconds
        update(now: now, count: n, drawRays: fresh)
        let live = !meters.settled || rayPaths.contains { $0 != nil }
        if live != running {
            running = live
            link.preferredFrameRateRange = live ? Self.runRange : Self.restRange
        }
    }

    /// One frame: the new pairs into the meters and (when `drawRays`) a new newest ray frame.
    private func update(now: CFTimeInterval, count: Int, drawRays: Bool) {
        let dt = lastTime > 0 ? Float(now - lastTime) : 0
        lastTime = now
        meters.take(pairs, count: count, seconds: dt)
        if count == 0 && drawRays { meters.invalidateCorrelation() }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if drawRays && radius > 0 && (meters.sounding || rayPaths.contains { $0 != nil }) {
            makeScopePaths(count: count, seconds: dt)
        }

        // Bars and peak marks.
        for i in 0..<barRects.count {
            let r = barRects[i]
            let f = CGFloat(StereoFieldMeters.fraction(meters.level[i]))
            meterMasks[i].frame = CGRect(x: 0, y: r.height * (1 - f), width: r.width, height: r.height * f)
            let m = CGFloat(StereoFieldMeters.fraction(meters.mark[i]))
            meterMarks[i].isHidden = m <= 0
            meterMarks[i].frame = CGRect(x: r.minX, y: r.maxY - r.height * m - 1, width: r.width, height: 2)
        }
        // Correlation: a fill from the centre toward the value, warning colour below zero.
        let c = CGFloat(meters.correlation)
        correlationFill.isHidden = !meters.correlationValid
        let rect = correlationRect
        let x = rect.midX + c * rect.width / 2
        correlationFill.frame = CGRect(x: min(rect.midX, x), y: rect.minY, width: abs(x - rect.midX), height: rect.height)
        correlationFill.backgroundColor = (c < 0 ? warn : accent).cgColor
        let b = balanceRect
        let bx = b.midX + CGFloat(balance) * b.width / 2
        balanceFill.isHidden = !balanceValid
        balanceFill.frame = CGRect(x: min(b.midX, bx), y: b.minY, width: abs(bx - b.midX), height: b.height)
        CATransaction.commit()

        // Readouts: at most ten times a second, and only the ones that changed.
        if now - lastText >= 0.1 || shownMaximum[0].isNaN {
            lastText = now
            setReadouts()
        }
    }

    private func setReadouts() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<StereoFieldMeters.bars {
            let v = (meters.maximum[i] * 10).rounded() / 10
            guard v != shownMaximum[i] else { continue }
            shownMaximum[i] = v
            maximumTexts[i].string = Self.dbText(v)
            maximumTexts[i].foregroundColor = (v > 0 ? warn : ink.withAlphaComponent(0.8)).cgColor
        }
        balanceText.string = balanceValid ? (abs(balance) < 0.005 ? "C" :
            String(format: "%.0f%% %@", abs(balance) * 100, balance < 0 ? "L" : "R")) : "—"
        correlationText.string = meters.correlationValid ? String(format: "%+.2f", meters.correlation).replacingOccurrences(of: "-", with: "−") : "—"
        CATransaction.commit()
    }

    private static func dbText(_ db: Float) -> String {
        db <= StereoFieldMeters.bottomDB - 30 ? "−∞" : String(format: "%.1f", db).replacingOccurrences(of: "-", with: "−")
    }

    @objc private func clearMaximum() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in clipHits.indices { clipHits[i] = false }
        clipLayer.path = nil
        clipDirty = false
        clearTrails()
        CATransaction.commit()
        meters.resetMaximum()
        shownMaximum = SIMD4<Float>(repeating: .nan)
        setReadouts()
    }
}
