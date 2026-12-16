// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import Combine

// Visual cadence only. The audio engine and its sample clock are never throttled.
// One cadence state for all layers, based on display timestamps rather than a
// frame modulo (the screen can change refresh rate under ProMotion).
struct PlayheadVisualPace {
    static let mainHz = 60.0
    static let mixerHz = 30.0
    private var previous: TransportTelemetry?
    private var previousTime = 0.0
    private var mainSent: TransportTelemetry?
    private var mixerSent: TransportTelemetry?
    private var mainTime = -Double.infinity
    private var mixerTime = -Double.infinity

    private static func differs(_ old: TransportTelemetry?, _ new: TransportTelemetry) -> Bool {
        guard let old else { return true }
        return old.positionFrames != new.positionFrames || old.playing != new.playing
            || old.tempo != new.tempo || old.sampleRate != new.sampleRate
            || old.beatsPerBar != new.beatsPerBar || old.recordingAudio != new.recordingAudio
    }

    mutating func advance(_ t: TransportTelemetry, now: Double) -> (main: Bool, mixer: Bool) {
        var force = previous == nil
        if let old = previous {
            let elapsed = max(0, now - previousTime)
            let moved = (Double(t.positionFrames) - Double(old.positionFrames)) / max(t.sampleRate, 1)
            force = old.playing != t.playing || old.tempo != t.tempo
                || old.sampleRate != t.sampleRate || old.beatsPerBar != t.beatsPerBar
                || old.recordingAudio != t.recordingAudio || moved < 0
                || moved > elapsed + 0.080 || now < previousTime
        }
        previous = t
        previousTime = now
        // Stopped locates, start/stop, loops and discontinuities never wait for cadence.
        let immediate = force || !t.playing
        let main = Self.differs(mainSent, t)
            && (immediate || now - mainTime >= 1 / Self.mainHz - 0.0005)
        let mixer = Self.differs(mixerSent, t)
            && (immediate || now - mixerTime >= 1 / Self.mixerHz - 0.0005)
        if main { mainSent = t; mainTime = now }
        if mixer { mixerSent = t; mixerTime = now }
        return (main, mixer)
    }
}

// The transport owns one renderer. No Combine position subscription per layer,
// extra timer, per-frame arrays, or SwiftUI redraw of notes/waves. All visible
// layers share a single Core Animation transaction per due display tick.
@MainActor
final class PlayheadRenderCoordinator {
    private final class Target {
        weak var view: PlayheadLineView?
        init(_ view: PlayheadLineView) { self.view = view }
    }
    private var main: [ObjectIdentifier: Target] = [:]
    private var mixer: [ObjectIdentifier: Target] = [:]
    private var pace = PlayheadVisualPace()

    func register(_ view: PlayheadLineView, preview: Bool) {
        let id = ObjectIdentifier(view)
        // Safety net for hosts that destroy a representable without calling dismantle.
        // Prune only on registration, never on a display tick.
        if main.count > 32 { main = main.filter { $0.value.view != nil } }
        if mixer.count > 32 { mixer = mixer.filter { $0.value.view != nil } }
        if preview {
            if mixer[id]?.view !== view { mixer[id] = Target(view) }
        } else {
            if main[id]?.view !== view { main[id] = Target(view) }
        }
    }

    func unregister(_ view: PlayheadLineView) {
        let id = ObjectIdentifier(view)
        main.removeValue(forKey: id)
        mixer.removeValue(forKey: id)
    }

    @discardableResult func tick(_ t: TransportTelemetry, now: CFTimeInterval) -> Bool {
        let due = pace.advance(t, now: now)
        if (due.main && !main.isEmpty) || (due.mixer && !mixer.isEmpty) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if due.main { for target in main.values { target.view?.place(t, visibleOnly: true) } }
            if due.mixer { for target in mixer.values { target.view?.place(t, visibleOnly: true) } }
            CATransaction.commit()
        }
        return due.main
    }
}

// MARK: - Persistent playhead layers
struct LayerPlayhead: UIViewRepresentable {
    let position: TransportPositionBox
    let scrollBeats: Double
    let pointsPerBeat: Double
    var lineWidth: CGFloat = 1.5
    var xShift: CGFloat = 0
    var clampAtZero = false
    var color: Color
    var head: (color: Color, top: CGFloat)? = nil
    var clipLengthBeats: Double? = nil
    // Arrange uses its original pentagon and the immediate drag/release box.
    var arrangeScrub: PlayheadScrub? = nil
    @Environment(\.meterShown) private var viewport

    func makeUIView(context: Context) -> PlayheadLineView { PlayheadLineView() }

    func updateUIView(_ view: PlayheadLineView, context: Context) {
        view.configure(PlayheadLineView.Look(scrollBeats: scrollBeats, pointsPerBeat: pointsPerBeat, lineWidth: lineWidth,
                                             xShift: xShift, clampAtZero: clampAtZero, color: UIColor(color),
                                             headColor: head.map { UIColor($0.color) }, headTop: head?.top ?? 0,
                                             clipLengthBeats: clipLengthBeats, arrange: arrangeScrub != nil),
                       position: position, viewport: clipLengthBeats == nil ? nil : viewport, scrub: arrangeScrub)
    }

    static func dismantleUIView(_ view: PlayheadLineView, coordinator: ()) { view.detach() }
}

final class PlayheadLineView: UIView {
    struct Look: Equatable {
        var scrollBeats = 0.0
        var pointsPerBeat = 1.0
        var lineWidth: CGFloat = 1.5
        var xShift: CGFloat = 0
        var clampAtZero = false
        var color = UIColor.white
        var headColor: UIColor? = nil
        var headTop: CGFloat = 0
        var clipLengthBeats: Double? = nil
        var arrange = false
    }

    static let headSize = CGSize(width: 10, height: 9)
    private static let arrangeSize = CGSize(width: 18, height: 21)
    private static let triangle: CGPath = {
        let p = CGMutablePath()
        p.move(to: .zero); p.addLine(to: CGPoint(x: 10, y: 0))
        p.addLine(to: CGPoint(x: 5, y: 9)); p.closeSubpath()
        return p
    }()
    private static let pentagon = PlayheadHead().path(in: CGRect(origin: .zero, size: arrangeSize)).cgPath

    private let line = CALayer()
    private let head = CAShapeLayer()
    private var shadow: CAShapeLayer?
    private var look = Look()
    private var configured = false
    private weak var box: TransportPositionBox?
    private weak var viewport: MeterShownFlag?
    private weak var scrub: PlayheadScrub?
    private var viewportWatch: AnyCancellable?
    private var scrubWatch: AnyCancellable?
    private var viewportOn = true
    private var registered = false
    private var detached = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        line.isHidden = true
        head.isHidden = true
        head.path = Self.triangle
        head.bounds = CGRect(origin: .zero, size: Self.headSize)
        layer.addSublayer(line)
        layer.addSublayer(head)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ newLook: Look, position: TransportPositionBox, viewport newViewport: MeterShownFlag?, scrub newScrub: PlayheadScrub?) {
        let styleChanged = !configured || look != newLook
        let sourceChanged = box !== position
        let modeChanged = (look.clipLengthBeats == nil) != (newLook.clipLengthBeats == nil)
        if sourceChanged || modeChanged { unregister() }
        box = position
        detached = false
        look = newLook
        configured = true

        if styleChanged {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            line.backgroundColor = look.color.cgColor
            head.fillColor = look.headColor?.cgColor
            let size = look.arrange ? Self.arrangeSize : Self.headSize
            head.path = look.arrange ? Self.pentagon : Self.triangle
            head.bounds = CGRect(origin: .zero, size: size)
            if look.arrange && shadow == nil {
                let s = CAShapeLayer()
                s.path = Self.pentagon
                s.bounds = CGRect(origin: .zero, size: Self.arrangeSize)
                s.fillColor = UIColor.black.withAlphaComponent(0.35).cgColor
                s.isHidden = true
                layer.insertSublayer(s, below: head)
                shadow = s
            }
            if !look.arrange { shadow?.isHidden = true }
            CATransaction.commit()
        }

        let viewportChanged = viewport !== newViewport
        if viewportChanged {
            viewportWatch = nil
            viewport = newViewport
            viewportOn = newViewport?.on ?? true
            // The existing mixer viewport has an intentional one-strip prewarm
            // margin. Its edge changes, not transport ticks, register/unregister.
            viewportWatch = newViewport?.$on.sink { [weak self] on in
                guard let self, self.viewportOn != on else { return }
                self.viewportOn = on
                self.syncRegistration()
                self.refresh()
            }
        }

        let scrubChanged = scrub !== newScrub
        if scrubChanged {
            scrubWatch = nil
            scrub = newScrub
            scrubWatch = newScrub?.$dragging.sink { [weak self, weak newScrub] dragging in
                guard let self, let s = newScrub, let box = self.box else { return }
                // Published sends before storage changes; use the incoming drag
                // value, including nil on release, rather than re-reading it.
                let beat = ScrubRule.shown(dragging: dragging, released: s.released, releasedAt: s.releasedAt,
                                           now: ProcessInfo.processInfo.systemUptime, engine: box.value.positionBeats)
                self.refresh(overrideBeat: beat)
            }
        }

        syncRegistration()
        if styleChanged || sourceChanged || viewportChanged || scrubChanged { refresh() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncRegistration()
        refresh()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    func detach() {
        detached = true
        unregister()
        viewportWatch = nil
        scrubWatch = nil
        box = nil
        viewport = nil
        scrub = nil
    }

    private func unregister() {
        if registered { box?.playheads.unregister(self); registered = false }
    }

    private func syncRegistration() {
        guard !detached, window != nil, viewportOn, let box else { unregister(); return }
        if !registered {
            box.playheads.register(self, preview: look.clipLengthBeats != nil)
            registered = true
        }
    }

    private func refresh(overrideBeat: Double? = nil) {
        guard let box, !detached else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(box.value, visibleOnly: false, overrideBeat: overrideBeat)
        CATransaction.commit()
    }

    // Check the remaining warm-margin strips against real clipping. Also reject
    // hidden/detached UIKit ancestors. Never move a physically clipped layer
    // during playback just because its view is attached to the same window.
    private func visibleInWindow() -> Bool {
        guard let window, !bounds.isEmpty, !window.isHidden else { return false }
        let rect = convert(bounds, to: window)
        guard rect.intersects(window.bounds) else { return false }
        var ancestor: UIView? = self
        while let v = ancestor {
            if v.isHidden || v.alpha < 0.01 { return false }
            if v.clipsToBounds && !rect.intersects(v.convert(v.bounds, to: window)) { return false }
            ancestor = v.superview
        }
        return true
    }

    private func hide() {
        if !line.isHidden { line.isHidden = true }
        if !head.isHidden { head.isHidden = true }
        if let shadow, !shadow.isHidden { shadow.isHidden = true }
    }

    // Caller owns the transaction. A hidden or unchanged line makes no layer
    // writes. Geometry/style are reused, never regenerated on a clock tick.
    func place(_ t: TransportTelemetry, visibleOnly: Bool, overrideBeat: Double? = nil) {
        guard registered, viewportOn, !bounds.isEmpty else { hide(); return }
        // A stopped locate is placed even in the warm margin so a subsequent
        // scroll immediately reveals the right position without another tick.
        let actual = overrideBeat ?? scrub?.shown(engine: t.positionBeats) ?? t.positionBeats
        let beat = look.clampAtZero ? max(0, actual) : actual
        let scale = look.clipLengthBeats.flatMap { $0 > 0 ? Double(bounds.width) / $0 : nil } ?? look.pointsPerBeat
        // A MIDI preview only moves while its own clip is actually in playback.
        let localBeat = beat - look.scrollBeats
        if let length = look.clipLengthBeats,
           !t.playing || localBeat < 0 || localBeat >= length { hide(); return }
        let rawX = CGFloat(localBeat * scale)
        let x = look.clipLengthBeats == nil ? rawX : min(rawX, max(0, bounds.width - look.lineWidth))
        let tolerance: CGFloat = look.arrange ? 1 : (look.headColor == nil || look.clipLengthBeats != nil ? 0 : 6)
        guard x.isFinite, x >= -tolerance, x <= bounds.width + (look.arrange ? 14 : tolerance) else { hide(); return }
        if visibleOnly && t.playing && !visibleInWindow() { return }
        let frame = CGRect(x: x + look.xShift, y: 0, width: look.lineWidth, height: bounds.height)
        if line.frame != frame { line.frame = frame }
        if line.isHidden { line.isHidden = false }

        if look.headColor != nil {
            let size = look.arrange ? Self.arrangeSize : Self.headSize
            let point = CGPoint(x: x + (look.arrange ? 0 : look.lineWidth / 2), y: look.headTop + size.height / 2)
            if head.position != point { head.position = point }
            if head.isHidden { head.isHidden = false }
            if look.arrange, let shadow {
                let p = CGPoint(x: point.x, y: point.y + 1)
                if shadow.position != p { shadow.position = p }
                if shadow.isHidden { shadow.isHidden = false }
            }
        } else if !head.isHidden { head.isHidden = true }
    }
}
