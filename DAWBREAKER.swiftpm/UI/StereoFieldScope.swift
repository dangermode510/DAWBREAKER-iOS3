// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The stereo vectorscope (STEREO SPREAD, FINISHER's IMAGER)
//
// Three views of the slot's real L / R output, picked with the icon keys top left:
//   POLAR LEVEL   the level in every direction, a degree at a time: a filled shape (the level
//                 now) inside a thin outline (each direction's peak, held). Mono stands up the
//                 middle, wide sound spreads toward the speakers, out of phase lies on the floor.
//   POLAR SAMPLE  a dot for every sample at its direction and size, on a phosphor that dims
//                 every frame: mono is a column up the middle, the wider the sound the wider
//                 the cloud.
//   LISSAJOUS     every sample in the diamond (side across, mid up), joined to the next one.
// The correlation (+1 mono, 0 unrelated, −1 opposed) is the mark on the meter at the right, the
// balance the mark under the floor. Whether the sound is stereo or mono is read from the
// samples themselves: nothing to set. Everything is drawn on layers by the view's own display
// link (screen rate with sound, resting without); the audio thread only fills the ring.
// Geometry and colours: `StereoScopeLayout` / `StereoScopeStyle` (Engine/StereoFieldTap.swift),
// shared with the Linux picture check (tools/stereofield/render.swift).

struct StereoFieldScope: UIViewRepresentable {
    let ring: StereoFieldRing
    @Environment(\.scenePhase) private var scenePhase

    func makeUIView(context: Context) -> StereoFieldScopeView { StereoFieldScopeView(ring: ring) }

    func updateUIView(_ view: StereoFieldScopeView, context: Context) {
        view.setRing(ring)
        // Only a scene in the background stops it. An inactive scene is still on screen (Stage
        // Manager's other windows, a screenshot being taken, Control Centre pulled down), and
        // stopping there emptied the picture.
        view.setSceneActive(scenePhase != .background)
    }
}

final class StereoFieldScopeView: UIView, UIGestureRecognizerDelegate {
    private static let restRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
    private static var runRange: CAFrameRateRange {
        let hz = max(30, min(Float(60), DisplayClock.screenHz))
        return CAFrameRateRange(minimum: hz / 2, maximum: hz, preferred: hz)
    }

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
    private var shape = StereoFieldLevelShape()
    private let phosphor = StereoScopePhosphor()
    private var phosphorContext: CGContext?
    private var phosphorScale: CGFloat = 1
    private var balance: Float = 0
    private var balanceValid = false
    private var link: CADisplayLink?
    private var running = false
    private var sceneActive = false
    private var lastTime: CFTimeInterval = 0
    private var lastNew: CFTimeInterval = 0
    private var mode: StereoScopeMode = .level
    private var layout = StereoScopeLayout(size: .zero, mode: .level)
    private var laidOutSize: CGSize = .zero
    private var laidOutMode: StereoScopeMode?
    private var laidOutScale: CGFloat = 0
    private(set) var layoutRebuildCount = 0
    /// The suite faces' field (FINISHER, STEREO SPREAD): only the sound, in the suite's emerald,
    /// on the face's own panel; the face draws the keys, grid, words, correlation and balance.
    var chromeless = false {
        didSet {
            guard chromeless != oldValue else { return }
            applyChrome()
        }
    }
    /// The sound's colour on a chromeless field when the face names its own (CORRELATION METER's
    /// cyan); nil: the suite's emerald.
    var tint: SIMD3<Float>? = nil {
        didSet {
            guard tint != oldValue else { return }
            applyChrome()
        }
    }
    private var chromelessRGB: SIMD3<Float> { tint ?? StereoScopeStyle.suiteTraceRGB }
    /// POLAR LEVEL's rays, drawn on the suite's field.
    private let levelRays = CAShapeLayer()
    private let coverMask = CAShapeLayer()
    private var covered: CGRect?

    private static func colour(_ c: SIMD4<Float>) -> CGColor {
        UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w)).cgColor
    }
    private let trace = UIColor(red: CGFloat(StereoScopeStyle.trace.x), green: CGFloat(StereoScopeStyle.trace.y),
                                blue: CGFloat(StereoScopeStyle.trace.z), alpha: 1).cgColor

    // The picture, back to front.
    private let grid = CAShapeLayer()
    private let dots = CALayer()
    private let levelFill = CAShapeLayer()
    private let levelPeak = CAShapeLayer()
    private let meterLine = CAShapeLayer()
    private let correlationMark = CALayer()
    private let balanceMark = CALayer()
    private let title = CATextLayer()
    private let leftLabel = CATextLayer(), rightLabel = CATextLayer()
    private var meterLabels: [CATextLayer] = []
    private let keysFrame = CALayer()
    private var keys: [UIButton] = []
    private var keyIcons: [CAShapeLayer] = []

    init(ring: StereoFieldRing) {
        self.ring = ring
        pairs = .allocate(capacity: 2 * StereoFieldRing.capacity)
        pairs.initialize(repeating: 0, count: 2 * StereoFieldRing.capacity)
        super.init(frame: .zero)
        isOpaque = false
        clipsToBounds = true
        layer.backgroundColor = Self.colour(StereoScopeStyle.field)
        layer.cornerRadius = 6
        build()
        let tap = UITapGestureRecognizer(target: self, action: #selector(clearPeaks))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        accessibilityHint = "Tap the picture to clear the held peaks"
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
                     "strokeColor": NSNull()]
        l.contentsScale = UIScreen.main.scale * KitFaceLayout.maxScale
        return l
    }

    private func style(_ t: CATextLayer, _ s: String, size: CGFloat, align: CATextLayerAlignmentMode = .center) {
        _ = still(t)
        t.font = UIFont.systemFont(ofSize: size, weight: .regular)
        t.fontSize = size
        t.string = s
        t.alignmentMode = align
        t.foregroundColor = Self.colour(StereoScopeStyle.label)
    }

    private func build() {
        for l in [grid, meterLine] {
            _ = still(l)
            l.fillColor = nil
            l.strokeColor = Self.colour(StereoScopeStyle.grid)
            l.lineWidth = 1
            layer.addSublayer(l)
        }
        meterLine.lineWidth = 1.5
        _ = still(dots)
        dots.magnificationFilter = .linear
        layer.addSublayer(dots)
        _ = still(levelFill)
        levelFill.fillColor = trace
        levelFill.strokeColor = nil
        layer.addSublayer(levelFill)
        _ = still(levelPeak)
        levelPeak.fillColor = nil
        levelPeak.strokeColor = trace
        levelPeak.lineWidth = 1.2
        levelPeak.lineJoin = .miter
        layer.addSublayer(levelPeak)
        _ = still(levelRays)
        levelRays.fillColor = trace
        levelRays.strokeColor = trace
        levelRays.lineWidth = 0.8
        levelRays.isHidden = true
        layer.addSublayer(levelRays)
        _ = still(coverMask)
        coverMask.fillRule = .evenOdd
        for m in [correlationMark, balanceMark] {
            _ = still(m)
            m.backgroundColor = Self.colour(StereoScopeStyle.marker)
            layer.addSublayer(m)
        }
        for (t, s, size) in [(title, mode.title, CGFloat(14)), (leftLabel, "L", 13), (rightLabel, "R", 13)] {
            style(t, s, size: size)
            layer.addSublayer(t)
        }
        for s in ["+1", "0", "−1"] {
            let t = CATextLayer()
            style(t, s, size: 12, align: .left)
            layer.addSublayer(t)
            meterLabels.append(t)
        }
        _ = still(keysFrame)
        keysFrame.borderColor = Self.colour(StereoScopeStyle.keyEdge)
        keysFrame.borderWidth = 1
        keysFrame.cornerRadius = 14
        keysFrame.masksToBounds = true
        layer.addSublayer(keysFrame)
        for m in StereoScopeMode.allCases {
            let key = UIButton(type: .custom)
            key.tag = m.rawValue
            key.accessibilityLabel = m.title
            key.addTarget(self, action: #selector(pick(_:)), for: .touchUpInside)
            let icon = still(CAShapeLayer())
            icon.strokeColor = Self.colour(StereoScopeStyle.label)
            icon.fillColor = nil
            icon.lineWidth = 1.3
            icon.lineJoin = .round
            icon.lineCap = .round
            key.layer.addSublayer(icon)
            addSubview(key)
            keys.append(key)
            keyIcons.append(icon)
        }
        paintKeys()
    }

    private func paintKeys() {
        for (i, key) in keys.enumerated() {
            let on = i == mode.rawValue
            key.backgroundColor = on ? UIColor(cgColor: Self.colour(StereoScopeStyle.keyFill)) : .clear
            key.accessibilityTraits = on ? [.button, .selected] : .button
        }
    }

    /// Shows or hides the view's own chrome (`chromeless`).
    private func applyChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let own: [CALayer] = [grid, meterLine, correlationMark, balanceMark, title, leftLabel, rightLabel, keysFrame] + meterLabels
        for l in own { l.isHidden = chromeless }
        for k in keys { k.isHidden = chromeless }
        levelRays.isHidden = !chromeless
        let rgb = chromelessRGB
        let ink = chromeless ? Self.colour(SIMD4<Float>(rgb.x, rgb.y, rgb.z, 1)) : trace
        levelFill.fillColor = chromeless ? ink.copy(alpha: 0.28) ?? ink : ink
        levelPeak.strokeColor = ink
        levelRays.fillColor = ink
        levelRays.strokeColor = ink.copy(alpha: 0.8) ?? ink
        layer.backgroundColor = chromeless ? UIColor.clear.cgColor : Self.colour(StereoScopeStyle.field)
        layer.cornerRadius = chromeless ? 0 : 6
        CATransaction.commit()
        laidOutSize = .zero
        setNeedsLayout()
    }

    /// The suite face's pill picked a picture.
    func setMode(_ m: StereoScopeMode) {
        guard m != mode else { return }
        mode = m
        title.string = m.title
        paintKeys()
        setNeedsLayout()
    }

    /// Keeps the picture off `rect` (the suite's HUD card over the field), in the view's points.
    func cover(_ rect: CGRect?) {
        let r = rect.flatMap { $0.intersects(bounds) ? $0 : nil }
        guard r != covered else { return }
        covered = r
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let r {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRoundedRect(in: r, cornerWidth: 12, cornerHeight: 12)
            coverMask.frame = bounds
            coverMask.path = path
            layer.mask = coverMask
        } else {
            layer.mask = nil
        }
        CATransaction.commit()
    }

    func setRing(_ newRing: StereoFieldRing) {
        guard ring !== newRing else { return }
        if link != nil { ring.stopWatching() }
        ring = newRing
        mark = -1
        _ = ring.copyNew(since: &mark, into: pairs, maxPairs: StereoFieldRing.capacity)
        if link != nil { ring.startWatching() }
        clearPicture()
        meters = StereoFieldMeters()
        lastNew = 0
    }

    // MARK: Layout (once per size or mode)

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 120, bounds.height > 80 else { return }
        let scale = window?.screen.scale ?? UIScreen.main.scale
        guard bounds.size != laidOutSize || mode != laidOutMode || scale != laidOutScale else { return }
        if covered != nil { covered = nil; layer.mask = nil }
        laidOutSize = bounds.size
        laidOutMode = mode
        laidOutScale = scale
        layoutRebuildCount += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layout = StereoScopeLayout(size: bounds.size, mode: mode, chromeless: chromeless)
        for l in [grid, meterLine, levelFill, levelPeak, levelRays] { l.frame = bounds }

        let g = CGMutablePath()
        for line in layout.grid where line.count > 1 { g.addLines(between: line) }
        grid.path = g
        let m = CGMutablePath()
        m.move(to: CGPoint(x: layout.meterX, y: layout.meterTop))
        m.addLine(to: CGPoint(x: layout.meterX, y: layout.meterBottom))
        meterLine.path = m
        let mid = (layout.meterTop + layout.meterBottom) / 2
        for (t, y) in zip(meterLabels, [layout.meterTop + 6, mid, layout.meterBottom - 6]) {
            t.frame = CGRect(x: layout.meterX + 11, y: y - 9, width: 26, height: 18)
        }
        place(title, at: layout.title, width: StereoScopeLayout.titleWidth)
        place(leftLabel, at: layout.leftLabel, width: 20)
        place(rightLabel, at: layout.rightLabel, width: 20)
        keysFrame.frame = layout.keysFrame
        for (i, key) in keys.enumerated() where i < layout.keys.count {
            key.frame = layout.keys[i]
            // The lit key follows the frame's rounded ends, so its fill never pokes past them.
            key.layer.cornerRadius = i == 0 || i == keys.count - 1 ? keysFrame.cornerRadius : 0
            key.layer.maskedCorners = i == 0 ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            key.clipsToBounds = true
            let r = CGRect(origin: .zero, size: layout.keys[i].size).insetBy(dx: 10, dy: 5)
            let icon = StereoScopeLayout.icon(StereoScopeMode(rawValue: i) ?? .level, in: r)
            let p = CGMutablePath()
            for line in icon.lines where line.count > 1 { p.addLines(between: line) }
            for d in icon.dots { p.addEllipse(in: CGRect(x: d.x - 0.6, y: d.y - 0.6, width: 1.2, height: 1.2)) }
            keyIcons[i].frame = CGRect(origin: .zero, size: layout.keys[i].size)
            keyIcons[i].path = p
        }
        dots.frame = layout.dotArea
        phosphorScale = layout.phosphorScale(screen: scale)
        phosphor.resize(width: Int(layout.dotArea.width * phosphorScale), height: Int(layout.dotArea.height * phosphorScale))
        phosphorContext = CGContext(data: phosphor.rgba, width: phosphor.width, height: phosphor.height, bitsPerComponent: 8,
                                    bytesPerRow: 4 * phosphor.width, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        clearPicture()
        levelRays.path = nil
        update(now: CACurrentMediaTime(), count: 0)
    }

    private func place(_ t: CATextLayer, at c: CGPoint, width: CGFloat) {
        let h = t.fontSize + 5
        t.frame = CGRect(x: c.x - width / 2, y: c.y - h / 2, width: width, height: h)
    }

    private func clearPicture() {
        shape.clear()
        phosphor.clear()
        levelFill.path = nil
        levelPeak.path = nil
        dots.contents = nil
    }

    @objc private func pick(_ key: UIButton) {
        guard let picked = StereoScopeMode(rawValue: key.tag), picked != mode else { return }
        mode = picked
        title.string = picked.title
        paintKeys()
        setNeedsLayout()
        layoutIfNeeded()
    }

    @objc private func clearPeaks() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clearPicture()
        CATransaction.commit()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIButton)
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
                // Stops copying and drawing; the last picture stays.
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
        if n == 0 && !running && meters.settled && shape.isEmpty && phosphor.isDark {
            lastTime = now
            return
        }
        if n > 0 { lastNew = now }
        update(now: now, count: n)
        let live = n > 0 || !meters.settled || !shape.isEmpty || !phosphor.isDark
        if live != running {
            running = live
            link.preferredFrameRateRange = live ? Self.runRange : Self.restRange
        }
    }

    /// One frame: the new pairs into the correlation, the balance and the picture.
    private func update(now: CFTimeInterval, count n: Int) {
        let dt = lastTime > 0 ? Float(now - lastTime) : 0
        lastTime = now
        meters.take(pairs, count: n, seconds: dt)
        var le: Float = 0, re: Float = 0
        for k in 0..<n { le += pairs[2 * k] * pairs[2 * k]; re += pairs[2 * k + 1] * pairs[2 * k + 1] }
        if n > 0 {
            if let b = StereoFieldScopeMath.balance(leftEnergy: le, rightEnergy: re) {
                balance = balanceValid ? balance + (b - balance) * 0.25 : b
                balanceValid = true
            } else {
                balanceValid = false
            }
        } else if meters.settled {
            balanceValid = false
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch mode {
        case .level: drawLevel(count: n, seconds: dt)
        case .sample, .lissajous: drawDots(count: n, seconds: dt)
        }
        let sounding = !meters.settled && !chromeless
        correlationMark.isHidden = !sounding
        correlationMark.frame = layout.correlationMark(meters.correlationValid ? meters.correlation : 0)
        balanceMark.isHidden = !balanceValid || chromeless
        balanceMark.frame = layout.balanceMark(balance)
        CATransaction.commit()
    }

    private func drawLevel(count n: Int, seconds dt: Float) {
        shape.take(pairs, count: n, seconds: dt)
        guard !shape.isEmpty else { levelFill.path = nil; levelPeak.path = nil; levelRays.path = nil; return }
        let fill = CGMutablePath(), peak = CGMutablePath()
        fill.addLines(between: layout.levelOutline(shape.rms)); fill.closeSubpath()
        peak.addLines(between: layout.levelOutline(shape.peak)); peak.closeSubpath()
        levelFill.path = fill
        levelPeak.path = peak
        if chromeless {
            // Rays from the centre to each direction's level, a dot at each tip.
            let rays = CGMutablePath()
            let step = max(1, shape.rms.count / 60)
            for i in stride(from: 0, to: shape.rms.count, by: step) where shape.rms[i] > 0.02 {
                let tip = layout.polar(angle: StereoFieldScopeMath.levelAngle(i), radius: shape.rms[i])
                rays.move(to: layout.centre)
                rays.addLine(to: tip)
                rays.addEllipse(in: CGRect(x: tip.x - 1.6, y: tip.y - 1.6, width: 3.2, height: 3.2))
            }
            levelRays.path = rays
        }
    }

    private func drawDots(count n: Int, seconds dt: Float) {
        phosphor.take(pairs, count: n, seconds: dt, layout: layout, scale: Float(phosphorScale))
        phosphor.paint(chromeless ? chromelessRGB : StereoScopeStyle.trace)
        dots.contents = phosphor.isDark ? nil : phosphorContext?.makeImage()
    }
}
