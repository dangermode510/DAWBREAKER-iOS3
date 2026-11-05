// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from BreakBoss. Renamed types: see Stock/BreakBoss/PORT_NOTES.md.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A Canvas that only redraws when `key` changes (SwiftUI otherwise repaints a Canvas every time
/// its parent's body runs). `key` must cover everything `draw` reads.
struct EquatableCanvas: View, Equatable {
    let key: Int
    let draw: (inout GraphicsContext, CGSize) -> Void
    init(key: Int, draw: @escaping (inout GraphicsContext, CGSize) -> Void) { self.key = key; self.draw = draw }
    static func == (a: EquatableCanvas, b: EquatableCanvas) -> Bool { a.key == b.key }
    var body: some View { Canvas { ctx, size in draw(&ctx, size) } }
}

/// The rack's own UIScrollView, found by `GridScrollHook`, so a two-finger slide up or down on the
/// grid (read on the window by `RollGestures`, Editors/TwoFingerGestures.swift) moves the rack.
final class GridRackScroller {
    weak var scrollView: UIScrollView?

    /// Moves the rack by `dy` points (fingers going down show the rows above).
    func scroll(by dy: CGFloat) {
        guard let scrollView else { return }
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        scrollView.contentOffset.y = min(maxY, max(0, scrollView.contentOffset.y - dy))
    }
}

/// Two-finger taps and right-clicks on the sequencer's grid (its menu). Sits behind the grid inside
/// the rack's ScrollView, finds that UIScrollView, adds the taps to it and hands it to `scroller`.
/// The two-finger SLIDE is not here: SwiftUI's one-finger drawing gesture on the grid claims the
/// first finger, so a two-finger pan on the scroll view never began inside DAWBREAKER. The grid
/// reads two fingers and trackpad swipes on the window instead (`RollGestures`, Tyrone, Nov 5).
struct GridScrollHook: UIViewRepresentable {
    /// A second finger landed on the grid: the first finger stops drawing.
    var began: () -> Void
    /// A two-finger tap or a trackpad / mouse right-click on the grid: where each finger landed and
    /// the point between them (grid points).
    var twoFingerTap: ([CGPoint]) -> Void = { _ in }
    /// Gets the rack's scroll view.
    var scroller: GridRackScroller? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HookView {
        let view = HookView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: HookView, context: Context) {
        context.coordinator.hook = self
        view.coordinator = context.coordinator
    }

    final class HookView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                var v = self.superview
                while let current = v, !(current is UIScrollView) { v = current.superview }
                if let scrollView = v as? UIScrollView { self.coordinator?.attach(to: scrollView, area: self) }
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var hook: GridScrollHook? { didSet { hook?.scroller?.scrollView = scrollView } }
        private weak var scrollView: UIScrollView?
        private weak var area: UIView?
        private var tap2: TwoFingerTap?
        private var rightClick: UITapGestureRecognizer?

        func attach(to scrollView: UIScrollView, area: UIView) {
            self.area = area
            hook?.scroller?.scrollView = scrollView
            guard self.scrollView !== scrollView else { return }
            if let tap2 { tap2.view?.removeGestureRecognizer(tap2) }
            if let rightClick { rightClick.view?.removeGestureRecognizer(rightClick) }
            // the rack's own scrolling stays one finger; two fingers belong to the grid
            scrollView.panGestureRecognizer.maximumNumberOfTouches = 1
            // a two-finger tap (or a right-click) on a note: its octave glyphs. The second finger
            // landing stops the first one drawing, like the two-finger slide does.
            let tap2 = TwoFingerTap(target: self, action: #selector(tapped2(_:)))
            tap2.numberOfTouchesRequired = 2
            tap2.cancelsTouchesInView = false
            tap2.delegate = self
            tap2.secondFinger = { [weak self] in self?.hook?.began() }
            scrollView.addGestureRecognizer(tap2)
            self.tap2 = tap2
            let rightClick = UITapGestureRecognizer(target: self, action: #selector(rightClicked(_:)))
            rightClick.buttonMaskRequired = .secondary
            rightClick.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            rightClick.cancelsTouchesInView = false
            rightClick.delegate = self
            scrollView.addGestureRecognizer(rightClick)
            self.rightClick = rightClick
            self.scrollView = scrollView
            hook?.scroller?.scrollView = scrollView
        }

        @objc private func tapped2(_ g: TwoFingerTap) {
            guard g.state == .ended, let area, !g.points.isEmpty else { return }
            hook?.twoFingerTap(g.points.map { area.convert($0, from: nil) } + [g.location(in: area)])
        }

        @objc private func rightClicked(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let area else { return }
            hook?.twoFingerTap([g.location(in: area)])
        }

        /// Only on the grid (the rack scrolls with one finger).
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let area else { return false }
            if g === tap2, let first = tap2?.points.first { return area.bounds.contains(area.convert(first, from: nil)) }
            return area.bounds.contains(g.location(in: area))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// A thin line the display link moves every frame. `clock` is the engine's playhead (ticks), how many
/// ticks a second it moves and the pattern's length (nil when nothing plays here); `place` says where a
/// tick sits across the view (0...1); `offScreen` is called when it leaves the view.
struct PlayheadLine: UIViewRepresentable {
    var color: UIColor
    var clock: () -> (tick: Double, perSecond: Double, length: Double)?
    var place: (Double) -> CGFloat
    var offScreen: () -> Void

    func makeUIView(context: Context) -> LineView {
        let view = LineView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.line = self
        return view
    }

    func updateUIView(_ view: LineView, context: Context) { view.line = self }

    final class LineView: UIView {
        var line: PlayheadLine? { didSet { bar.backgroundColor = line?.color.cgColor } }
        private let bar = CALayer()
        private var link: CADisplayLink?
        private var lastNudge: CFTimeInterval = 0
        private var smooth = PlayheadSmoother()

        override init(frame: CGRect) {
            super.init(frame: frame)
            bar.isHidden = true
            bar.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
            layer.addSublayer(bar)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            let link = CADisplayLink(target: Proxy(self), selector: #selector(Proxy.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        deinit { link?.invalidate() }

        fileprivate func tick(_ link: CADisplayLink) {
            guard let line, let c = line.clock() else { smooth.reset(); bar.isHidden = true; return }
            // where the playhead is when this frame reaches the screen, not where the last audio block left it
            let t = smooth.step(raw: c.tick, perSecond: c.perSecond, length: c.length, at: link.targetTimestamp)
            let f = line.place(t)
            if f < 0 || f > 1 {
                bar.isHidden = true
                // ask the window to catch up, at most every tenth of a second
                if link.timestamp - lastNudge > 0.1 { lastNudge = link.timestamp; line.offScreen() }
                return
            }
            bar.isHidden = false
            bar.frame = CGRect(x: f * bounds.width - 1, y: 0, width: 2, height: bounds.height)
        }

        /// Keeps the display link from holding the view alive.
        private final class Proxy: NSObject {
            weak var view: LineView?
            init(_ view: LineView) { self.view = view }
            @objc func tick(_ link: CADisplayLink) {
                if let view { view.tick(link) } else { link.invalidate() }
            }
        }
    }
}

/// The engine only says where the playhead is once per audio block (every 3 to 20 ms, whatever the
/// device's buffer is), which made the line step instead of glide. This runs its own clock at the
/// tempo, frame by frame, and pulls it gently toward the engine's; a jump (a loop change, a tempo
/// change, a stop and start) is taken at once.
struct PlayheadSmoother {
    private var shown: Double?
    private var at: CFTimeInterval = 0

    mutating func reset() { shown = nil }

    mutating func step(raw: Double, perSecond: Double, length: Double, at now: CFTimeInterval) -> Double {
        guard let last = shown, perSecond > 0, length > 0, now > at, now - at < 0.25 else {
            shown = raw
            at = now
            return raw
        }
        var t = last + perSecond * (now - at)
        at = now
        var err = raw - t
        err -= (err / length).rounded() * length          // across the loop's end, the short way
        if abs(err) > perSecond * 0.06 { t = raw } else { t += err * 0.04 }
        t = t.truncatingRemainder(dividingBy: length)
        if t < 0 { t += length }
        shown = t
        return t
    }
}

/// A two-finger tap that remembers where each finger landed (window points) and says when the
/// second finger is down on the grid, so the first finger's note isn't drawn or erased.
final class TwoFingerTap: UITapGestureRecognizer {
    var points: [CGPoint] = []
    var secondFinger: () -> Void = {}
    private var told = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        points += touches.map { $0.location(in: nil) }
        super.touchesBegan(touches, with: event)
        if points.count >= 2 && !told && (delegate?.gestureRecognizerShouldBegin?(self) ?? true) {
            told = true
            secondFinger()
        }
    }

    override func reset() {
        super.reset()
        points = []
        told = false
    }
}

/// The engine's clock on Face 2, ticking while something plays.
final class EngineTick: ObservableObject {
    @Published var now = Date()
}

/// Redraws its content with the engine's clock, and nothing around it.
struct EngineTicking<Content: View>: View {
    @ObservedObject var tick: EngineTick
    @ViewBuilder var content: () -> Content
    var body: some View { content() }
}

/// The SAMPLER window while its title bar or corner is being dragged. Only the window's placement
/// watches it, so a drag moves the window frame by frame without redrawing Face 2 or what's inside.
final class SamplerWindowDrag: ObservableObject {
    @Published var move: CGSize = .zero
    @Published var grow: CGFloat = 0
}

/// Puts the SAMPLER window where it sits plus the drag in progress. While the corner is pulled the
/// window is scaled (its art is laid out to its width, so it looks the same); at let go it's laid out
/// at the new size.
struct SamplerWindowPlacement: ViewModifier {
    @ObservedObject var drag: SamplerWindowDrag
    let x0: CGFloat, y0: CGFloat, width: CGFloat, minWidth: CGFloat, maxWidth: CGFloat, bounds: CGSize

    func body(content: Content) -> some View {
        let p = SamplerWindowPlacement.spot(x0: x0, y0: y0, width: width, minWidth: minWidth, maxWidth: maxWidth, bounds: bounds, drag: drag)
        content
            .scaleEffect(p.width / width, anchor: .topLeading)
            .offset(x: p.x, y: p.y)
    }

    /// The window's width and top-left corner with the drag in it; the title bar stays on screen.
    static func spot(x0: CGFloat, y0: CGFloat, width: CGFloat, minWidth: CGFloat, maxWidth: CGFloat, bounds: CGSize,
                     drag: SamplerWindowDrag) -> (width: CGFloat, x: CGFloat, y: CGFloat) {
        let w = (width + drag.grow).clamped(minWidth, maxWidth)
        let x = (x0 + drag.move.width).clamped(80 - w, bounds.width - 80)
        let y = (y0 + drag.move.height).clamped(0, bounds.height - 48)
        return (w, x, y)
    }
}
