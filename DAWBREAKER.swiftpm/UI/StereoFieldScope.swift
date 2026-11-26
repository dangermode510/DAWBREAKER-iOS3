// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - STEREO SPREAD's stereo field, on Core Animation layers
//
// Left: a half-circle field. Its middle ray is mono, the two speaker rays at 45° are hard left
// and hard right, and the floor at either side is fully out of phase. Every display frame the
// newest output pairs become rays from the centre (direction = where the sample sits, length
// = its level on a 48 dB scale), the newest bright and the two frames before fading behind,
// so the picture follows the sound sample by sample. Rays past the speakers (more side than
// mid) draw in the warning colour. Under the field, the correlation bar (−1 … +1).
// Right: L, R, MID and SIDE bars (−60 … +6 dB) with peak marks, and each bar's loudest peak
// under it (tap the display to clear them).
//
// Drawing: the grid, zones, labels and scale are drawn once per size. A frame changes only
// six ray paths, the bar and mark frames and the correlation fill, inside a CATransaction
// with actions off; the readout text changes at most ten times a second. No SwiftUI body
// runs per frame. The view's own display link runs at the screen's rate while there is sound
// and rests at 15 Hz (one look at the ring, nothing drawn) once everything has fallen; off
// screen it stops and the audio thread stops copying.

struct StereoFieldScope: UIViewRepresentable {
    let ring: StereoFieldRing
    let accent: Color

    func makeUIView(context: Context) -> StereoFieldScopeView { StereoFieldScopeView(ring: ring) }

    func updateUIView(_ view: StereoFieldScopeView, context: Context) {
        view.setAccent(UIColor(accent))
    }
}

final class StereoFieldScopeView: UIView {
    /// The face is drawn at its design size and scaled up to 1.3×: layers render for that.
    private static let sharpness: CGFloat = KitFaceLayout.maxScale
    private static let restRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
    private static var runRange: CAFrameRateRange {
        CAFrameRateRange(minimum: DisplayClock.screenHz / 2, maximum: DisplayClock.screenHz, preferred: DisplayClock.screenHz)
    }
    /// Ray trails: the newest frame and the two before it.
    private static let ages: Int = 3
    private static let ageOpacity: [Float] = [1.0, 0.5, 0.22]
    /// After this long with no new pairs (the slot fell asleep) the rays fade out.
    private static let staleSeconds: Double = 0.05
    private static let meterLabels: [String] = ["L", "R", "MID", "SIDE"]
    private static let scaleMarks: [Float] = [6, 0, -12, -24, -36, -48, -60]
    private static let fieldMarksDB: [Float] = [-32, -16, 0]

    /// Calls the view without the display link keeping it alive.
    private final class Proxy {
        weak var view: StereoFieldScopeView?
        init(_ view: StereoFieldScopeView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.step(link) }
    }

    private let ring: StereoFieldRing
    private var mark: Int = -1
    private let pairs: UnsafeMutablePointer<Float>
    private let rays: UnsafeMutablePointer<StereoFieldRay>
    private var meters = StereoFieldMeters()
    private var link: CADisplayLink?
    private var running = false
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
        rays = .allocate(capacity: StereoFieldMath.maxRays)
        rays.initialize(repeating: StereoFieldRay(x: 0, y: 0, outside: false), count: StereoFieldMath.maxRays)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        build()
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(clearMaximum)))
        isAccessibilityElement = true
        accessibilityLabel = "Stereo field"
        accessibilityHint = "Tap to clear the peak readouts"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        link?.invalidate()
        ring.watched = false
        pairs.deallocate()
        rays.deallocate()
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
        paintColours()
    }

    func setAccent(_ colour: UIColor) {
        guard colour != accent else { return }
        accent = colour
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
            r.strokeColor = (k % 2 == 0 ? accent : warn).cgColor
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

        // Meters on the right, the field on the left.
        let metersWidth: CGFloat = min(260, w * 0.27)
        let metersRect = CGRect(x: w - metersWidth, y: 0, width: metersWidth, height: h)
        let fieldRect = CGRect(x: 0, y: 0, width: w - metersWidth - 12, height: h)

        // Correlation bar under the field.
        let corrHeight: CGFloat = 34
        correlationRect = CGRect(x: fieldRect.minX + 34, y: fieldRect.maxY - 14, width: fieldRect.width - 110, height: 6)
        correlationTrack.frame = correlationRect
        correlationCentre.frame = CGRect(x: correlationRect.midX - 0.5, y: correlationRect.minY - 4, width: 1, height: correlationRect.height + 8)
        place(correlationLabels[0], centre: CGPoint(x: correlationRect.minX - 14, y: correlationRect.midY), width: 24)
        place(correlationLabels[1], centre: CGPoint(x: correlationRect.midX, y: correlationRect.minY - 11), width: 20)
        place(correlationLabels[2], centre: CGPoint(x: correlationRect.maxX + 14, y: correlationRect.midY), width: 24)
        place(correlationLabels[3], centre: CGPoint(x: correlationRect.minX + 36, y: correlationRect.minY - 11), width: 80)
        correlationText.frame = CGRect(x: fieldRect.maxX - 50, y: correlationRect.midY - 8, width: 50, height: 16)

        // The half-circle: its centre on the floor, as large as the room allows.
        let top: CGFloat = 18
        let floorY = fieldRect.maxY - corrHeight
        radius = max(10, min(fieldRect.width / 2 - 18, floorY - top))
        centre = CGPoint(x: fieldRect.midX, y: floorY)
        layoutField()

        // Bars: a scale column, then L R | MID SIDE.
        let scaleWidth: CGFloat = 28, gap: CGFloat = 10, split: CGFloat = 14
        let titleHeight: CGFloat = 16, readoutHeight: CGFloat = 18
        let barTop = metersRect.minY + titleHeight + 4
        let barBottom = metersRect.maxY - readoutHeight - 4
        let barWidth = (metersRect.width - scaleWidth - 3 * gap - split) / 4
        barRects = (0..<StereoFieldMeters.bars).map { i in
            let x = metersRect.minX + scaleWidth + CGFloat(i) * (barWidth + gap) + (i >= 2 ? split : 0)
            return CGRect(x: x, y: barTop, width: barWidth, height: barBottom - barTop)
        }
        for i in 0..<StereoFieldMeters.bars {
            let r = barRects[i]
            meterTracks[i].frame = r
            meterFills[i].frame = r
            place(meterTitles[i], centre: CGPoint(x: r.midX, y: metersRect.minY + titleHeight / 2), width: r.width + gap)
            place(maximumTexts[i], centre: CGPoint(x: r.midX, y: metersRect.maxY - readoutHeight / 2), width: r.width + gap)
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

    /// The field's grid, its two kinds of zone, labels and speakers.
    private func layoutField() {
        let c = centre, r = radius
        func point(_ angle: CGFloat, _ length: CGFloat) -> CGPoint {
            CGPoint(x: c.x + sin(angle) * length, y: c.y - cos(angle) * length)
        }
        let quarter = CGFloat.pi / 4, half = CGFloat.pi / 2
        let g = CGMutablePath()
        // Level arcs (−32, −16, 0 dB) and the floor.
        for db in Self.fieldMarksDB {
            let a = r * CGFloat(StereoFieldMath.radius(peak: powf(10, db / 20)))
            g.move(to: CGPoint(x: c.x - a, y: c.y))
            g.addArc(center: c, radius: a, startAngle: .pi, endAngle: 0, clockwise: false)
        }
        g.move(to: CGPoint(x: c.x - r, y: c.y))
        g.addLine(to: CGPoint(x: c.x + r, y: c.y))
        // The mono ray, the speaker rays, and two between each.
        for k in -3...3 {
            g.move(to: c)
            g.addLine(to: point(CGFloat(k) * half / 3, r))
        }
        g.move(to: c); g.addLine(to: point(-quarter, r))
        g.move(to: c); g.addLine(to: point(quarter, r))
        grid.path = g

        // Speaker zones: a narrow wedge round each speaker ray.
        let spread = CGFloat.pi / 24
        let s = CGMutablePath()
        for side in [-1.0, 1.0] as [CGFloat] {
            s.move(to: c)
            s.addArc(center: c, radius: r, startAngle: -half + side * quarter - spread, endAngle: -half + side * quarter + spread, clockwise: false)
            s.closeSubpath()
        }
        speakerZones.path = s
        // Out-of-phase zones: the last 22.5° above the floor on each side.
        let p = CGMutablePath()
        for (from, to) in [(CGFloat.pi, CGFloat.pi + quarter / 2), (-quarter / 2, 0)] as [(CGFloat, CGFloat)] {
            p.move(to: c)
            p.addArc(center: c, radius: r, startAngle: from, endAngle: to, clockwise: false)
            p.closeSubpath()
        }
        phaseZones.path = p

        place(fieldLabels[0], centre: point(-quarter, r + 12), width: 20)
        place(fieldLabels[1], centre: point(0, r + 9), width: 20)
        place(fieldLabels[2], centre: point(quarter, r + 12), width: 20)
        for (k, db) in Self.fieldMarksDB.enumerated() {
            let a = r * CGFloat(StereoFieldMath.radius(peak: powf(10, db / 20)))
            place(fieldLabels[3 + k], centre: CGPoint(x: c.x + a - 2, y: c.y + 8), width: 34)
        }
        let speakerSize: CGFloat = 18
        for (i, side) in ([-1.0, 1.0] as [CGFloat]).enumerated() {
            let at = point(side * quarter, r * 0.86)
            speakers[i].frame = CGRect(x: at.x + side * 22 - speakerSize / 2, y: at.y - speakerSize / 2, width: speakerSize, height: speakerSize)
        }
    }

    // MARK: Running

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else {
            ring.watched = false
            return
        }
        mark = -1
        _ = ring.copyNew(since: &mark, into: pairs, maxPairs: StereoFieldRing.capacity)
        ring.watched = true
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
        if drawRays && radius > 0 {
            // Age the trails, then draw the newest frame: inside the speakers and outside them.
            for k in stride(from: rayPaths.count - 1, through: 2, by: -1) { rayPaths[k] = rayPaths[k - 2] }
            let made = StereoFieldMath.rays(pairs, count: count, into: rays)
            let inside = CGMutablePath(), outside = CGMutablePath()
            var hasInside = false, hasOutside = false
            for k in 0..<made {
                let ray = rays[k]
                let tip = CGPoint(x: centre.x + CGFloat(ray.x) * radius, y: centre.y - CGFloat(ray.y) * radius)
                if ray.outside {
                    outside.move(to: centre); outside.addLine(to: tip); hasOutside = true
                } else {
                    inside.move(to: centre); inside.addLine(to: tip); hasInside = true
                }
            }
            rayPaths[0] = hasInside ? inside : nil
            rayPaths[1] = hasOutside ? outside : nil
            for (k, l) in rayLayers.enumerated() { l.path = rayPaths[k] }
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
        correlationText.string = meters.correlationValid ? String(format: "%+.2f", meters.correlation).replacingOccurrences(of: "-", with: "−") : "—"
        CATransaction.commit()
    }

    private static func dbText(_ db: Float) -> String {
        db <= StereoFieldMeters.bottomDB - 30 ? "−∞" : String(format: "%.1f", db).replacingOccurrences(of: "-", with: "−")
    }

    @objc private func clearMaximum() {
        meters.resetMaximum()
        shownMaximum = SIMD4<Float>(repeating: .nan)
        setReadouts()
    }
}
