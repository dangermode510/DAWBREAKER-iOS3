// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Always-shown scroll bars (Model/ScrollSpan.swift)
//
// A bar that is always there (a scroll view's own indicators fade out at rest): the thumb shows
// which part of the content is on screen. Drag the thumb, or tap the bar, to scroll there. The
// bar sits in the layout beside the content (never over it). The bar is layer-drawn
// (ScrollBarView): a scroll step moves its thumb layer directly and never goes through SwiftUI,
// so a two-finger, mouse-wheel or bar-dragged scroll costs SwiftUI nothing per frame (keep the
// boxes in @State, so the view that owns them never redraws on a scroll).
//
// Use: `feedsScrollBars(x:y:)` on a ScrollView's content, `ShownScrollBar(box:axis:)` beside it.

/// One axis of a scroll view: where it is, and the scroll view to move when the bar is dragged.
/// Never publishes: its bar (ScrollBarView) is told directly.
final class ScrollSpanBox {
    private(set) var span = ScrollSpan() {
        didSet { bar?.spanChanged() }
    }
    fileprivate weak var bar: ScrollBarView?
    fileprivate weak var scrollView: UIScrollView?
    fileprivate var axis: Axis = .horizontal

    /// Main thread: reads the scroll view (only a real change publishes).
    fileprivate func update(from s: UIScrollView) {
        scrollView = s
        let inset = s.adjustedContentInset
        let next: ScrollSpan = axis == .horizontal
            ? ScrollSpan(offset: Double(s.contentOffset.x + inset.left), content: Double(s.contentSize.width + inset.left + inset.right),
                         viewport: Double(s.bounds.width))
            : ScrollSpan(offset: Double(s.contentOffset.y + inset.top), content: Double(s.contentSize.height + inset.top + inset.bottom),
                         viewport: Double(s.bounds.height))
        if next != span { span = next }
    }

    /// Scrolls the content to `offset` along this axis (the other axis stays).
    func scroll(to offset: Double) {
        guard let s = scrollView else { return }
        let inset = s.adjustedContentInset
        var o = s.contentOffset
        if axis == .horizontal { o.x = CGFloat(offset) - inset.left } else { o.y = CGFloat(offset) - inset.top }
        guard o != s.contentOffset else { return }
        s.setContentOffset(o, animated: false)
        // Thumb dragging should be immediate, not use the passive scroll observer's
        // coalesced display update.
        update(from: s)
    }
}

extension View {
    /// Put on a ScrollView's content: its scroll position goes to the boxes (either may be nil).
    func feedsScrollBars(x: ScrollSpanBox?, y: ScrollSpanBox?) -> some View {
        background(ScrollBarProbe(x: x, y: y).frame(width: 0, height: 0).allowsHitTesting(false))
    }
}

private struct ScrollBarProbe: UIViewRepresentable {
    let x: ScrollSpanBox?
    let y: ScrollSpanBox?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> EnclosingScrollProbe {
        context.coordinator.set(x: x, y: y)
        return EnclosingScrollProbe(follower: context.coordinator)
    }
    func updateUIView(_ v: EnclosingScrollProbe, context: Context) { context.coordinator.set(x: x, y: y) }
    static func dismantleUIView(_ v: EnclosingScrollProbe, coordinator: Coordinator) { coordinator.detach() }

    final class Coordinator: NSObject, EnclosingScrollFollower {
        private weak var x: ScrollSpanBox?
        private weak var y: ScrollSpanBox?
        private weak var scroll: UIScrollView?
        private var observations: [NSKeyValueObservation] = []
        // The scroll view keeps moving at UIKit's native rate. Only the decorative
        // scrollbar layers wait until the next main-loop turn, collapsing multiple
        // trackpad offsets and any axis correction into one layer update.
        private var feedScheduled = false

        func set(x: ScrollSpanBox?, y: ScrollSpanBox?) {
            x?.axis = .horizontal
            y?.axis = .vertical
            self.x = x
            self.y = y
            if scroll != nil { feedLater() }
        }

        func attach(_ s: UIScrollView) {
            guard s !== scroll else { return }
            detach()
            scroll = s
            // Offset (every scroll step), content size (strips added, a section opened) and the
            // view's own size (the dock resized).
            observations = [
                s.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in self?.feedLater() },
                // These change while SwiftUI lays the content out: read on the next turn of the
                // main loop (publishing in the middle of a view update is not allowed).
                s.observe(\.contentSize, options: [.new]) { [weak self] _, _ in self?.feedLater() },
                s.observe(\.bounds, options: [.new]) { [weak self] _, _ in self?.feedLater() }
            ]
            feedLater()
        }

        func detach() {
            observations.forEach { $0.invalidate() }
            observations = []
            scroll = nil
        }

        private func feedLater() {
            guard !feedScheduled else { return }
            feedScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.feedScheduled = false
                guard let s = self.scroll else { return }
                self.feed(s)
            }
        }

        private func feed(_ s: UIScrollView) {
            x?.update(from: s)
            y?.update(from: s)
        }
    }
}

/// The bar: a track as long as the content's side of the screen and a thumb for the part on
/// screen. Always drawn, at rest too. Press the thumb and drag, or press the track (the thumb's
/// middle jumps there) and drag; a two-finger trackpad scroll passing over it presses nothing.
struct ShownScrollBar: View {
    let box: ScrollSpanBox
    let axis: Axis

    /// The bar's thickness, and the room it takes beside the content.
    static let thickness: CGFloat = 8
    static let room: CGFloat = 12
    static let minimumThumb = 28.0

    var body: some View {
        ShownScrollBarLayers(box: box, axis: axis)
            .frame(width: axis == .vertical ? Self.room : nil, height: axis == .horizontal ? Self.room : nil)
    }
}

/// `ScrollBarView` in SwiftUI. Rebuilt only for a new theme or box, never by a scroll.
private struct ShownScrollBarLayers: UIViewRepresentable {
    let box: ScrollSpanBox
    let axis: Axis
    @PaletteWatch() private var paletteWatch: ColorPalette

    func makeUIView(context: Context) -> ScrollBarView {
        let v = ScrollBarView(axis: axis)
        updateUIView(v, context: context)
        return v
    }

    func updateUIView(_ v: ScrollBarView, context: Context) {
        v.setColors(track: UIColor(Hardware.wash(0.08)), thumb: UIColor(Hardware.textPrimary))
        v.box = box
    }
}

/// The always-shown bar's drawing and drag (ShownScrollBar): two capsule layers, the thumb moved
/// straight from its box on every scroll step.
final class ScrollBarView: UIView {
    let axis: Axis
    var box: ScrollSpanBox? {
        didSet {
            guard box !== oldValue else { return }
            box?.bar = self
            spanChanged()
        }
    }
    private let track = CALayer()
    private let thumb = CALayer()
    private var thumbColor: UIColor = .white
    /// Where in the thumb the press landed (points from its start), while dragging.
    private var grab: Double? = nil

    init(axis: Axis) {
        self.axis = axis
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        for l in [track, thumb] {
            l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull()]
            layer.addSublayer(l)
        }
        isAccessibilityElement = true
        accessibilityLabel = axis == .horizontal ? "Horizontal scroll" : "Vertical scroll"
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setColors(track t: UIColor, thumb th: UIColor) {
        let tc = t.cgColor
        if track.backgroundColor != tc { track.backgroundColor = tc }
        if thumbColor != th { thumbColor = th; spanChanged() }
    }

    private var trackLength: Double { Double(axis == .horizontal ? bounds.width : bounds.height) }

    /// The track: `thickness` thick, centred across the bar's room.
    private var trackRect: CGRect {
        let t = ShownScrollBar.thickness
        return axis == .horizontal
            ? CGRect(x: 0, y: (bounds.height - t) / 2, width: bounds.width, height: t)
            : CGRect(x: (bounds.width - t) / 2, y: 0, width: t, height: bounds.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spanChanged()
    }

    /// The box's span moved (a scroll step) or the bar changed size: place the layers.
    func spanChanged() {
        guard let span = box?.span else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let r = trackRect
        track.frame = r
        track.cornerRadius = ShownScrollBar.thickness / 2
        let th = span.thumb(track: trackLength, minimum: ShownScrollBar.minimumThumb)
        thumb.frame = axis == .horizontal
            ? CGRect(x: CGFloat(th.start), y: r.minY, width: CGFloat(th.length), height: r.height)
            : CGRect(x: r.minX, y: CGFloat(th.start), width: r.width, height: CGFloat(th.length))
        thumb.cornerRadius = ShownScrollBar.thickness / 2
        thumb.backgroundColor = thumbColor.withAlphaComponent(span.scrolls ? 0.55 : 0.22).cgColor
        CATransaction.commit()
    }

    // A real press (finger, pencil, a pointer click): a trackpad scroll never reaches touchesBegan.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let span = box?.span else { return }
        let at = position(t)
        let th = span.thumb(track: trackLength, minimum: ShownScrollBar.minimumThumb)
        // On the thumb: it moves with the press. On the track: the thumb's middle jumps there.
        grab = (at >= th.start && at <= th.start + th.length) ? at - th.start : th.length / 2
        drag(to: at)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, grab != nil else { return }
        drag(to: position(t))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { grab = nil }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { grab = nil }

    private func position(_ t: UITouch) -> Double {
        let p = t.location(in: self)
        return Double(axis == .horizontal ? p.x : p.y)
    }

    private func drag(to at: Double) {
        guard let box else { return }
        let to = box.span.offset(thumbStart: at - (grab ?? 0), track: trackLength, minimum: ShownScrollBar.minimumThumb)
        box.scroll(to: to)
    }

    override var accessibilityValue: String? {
        get {
            guard let s = box?.span, s.scrolls else { return nil }
            return String(format: "%.0f %%", 100 * s.offset / s.maxOffset)
        }
        set {}
    }

    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }

    private func step(_ dir: Double) {
        guard let box else { return }
        let s = box.span, by = s.viewport * 0.8
        box.scroll(to: min(s.maxOffset, max(0, s.offset + dir * by)))
    }
}
