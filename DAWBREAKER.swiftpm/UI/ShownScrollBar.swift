// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Always-shown scroll bars (Model/ScrollSpan.swift)
//
// A bar that is always there (a scroll view's own indicators fade out at rest): the thumb shows
// which part of the content is on screen. Drag the thumb, or tap the bar, to scroll there. The
// bar sits in the layout beside the content (never over it). Only the bar watches its box: a
// scroll step redraws the thumb and nothing else (keep the boxes in @State, not @StateObject,
// so the view that owns them never redraws on a scroll).
//
// Use: `feedsScrollBars(x:y:)` on a ScrollView's content, `ShownScrollBar(box:axis:)` beside it.

/// One axis of a scroll view: where it is, and the scroll view to move when the bar is dragged.
final class ScrollSpanBox: ObservableObject {
    @Published private(set) var span = ScrollSpan()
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

        func set(x: ScrollSpanBox?, y: ScrollSpanBox?) {
            x?.axis = .horizontal
            y?.axis = .vertical
            self.x = x
            self.y = y
            if let s = scroll { feedLater(s) }
        }

        func attach(_ s: UIScrollView) {
            guard s !== scroll else { return }
            detach()
            scroll = s
            // Offset (every scroll step), content size (strips added, a section opened) and the
            // view's own size (the dock resized).
            observations = [
                s.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in self?.feed(s) },
                // These change while SwiftUI lays the content out: read on the next turn of the
                // main loop (publishing in the middle of a view update is not allowed).
                s.observe(\.contentSize, options: [.new]) { [weak self] s, _ in self?.feedLater(s) },
                s.observe(\.bounds, options: [.new]) { [weak self] s, _ in self?.feedLater(s) }
            ]
            feedLater(s)
        }

        func detach() {
            observations.forEach { $0.invalidate() }
            observations = []
            scroll = nil
        }

        private func feedLater(_ s: UIScrollView) {
            DispatchQueue.main.async { [weak self, weak s] in if let s { self?.feed(s) } }
        }

        private func feed(_ s: UIScrollView) {
            x?.update(from: s)
            y?.update(from: s)
        }
    }
}

/// The bar: a track as long as the content's side of the screen and a thumb for the part on
/// screen. Always drawn, at rest too.
struct ShownScrollBar: View {
    @ObservedObject var box: ScrollSpanBox
    let axis: Axis
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// Where in the thumb the press landed (points from its start), while dragging.
    @State private var grab: Double? = nil

    /// The bar's thickness, and the room it takes beside the content.
    static let thickness: CGFloat = 8
    static let room: CGFloat = 12
    static let minimumThumb = 28.0

    var body: some View {
        GeometryReader { g in
            let track = Double(axis == .horizontal ? g.size.width : g.size.height)
            let thumb = box.span.thumb(track: track, minimum: Self.minimumThumb)
            ZStack(alignment: axis == .horizontal ? .leading : .top) {
                Capsule().fill(Hardware.wash(0.08))
                Capsule().fill(Hardware.textPrimary.opacity(box.span.scrolls ? 0.55 : 0.22))
                    .frame(width: axis == .horizontal ? CGFloat(thumb.length) : nil,
                           height: axis == .vertical ? CGFloat(thumb.length) : nil)
                    .offset(x: axis == .horizontal ? CGFloat(thumb.start) : 0,
                            y: axis == .vertical ? CGFloat(thumb.start) : 0)
            }
            .frame(width: axis == .horizontal ? g.size.width : Self.thickness,
                   height: axis == .vertical ? g.size.height : Self.thickness)
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)   // press: PressDown.grabMayStart in drag(_:track:thumb:)
                .onChanged { d in drag(d, track: track, thumb: thumb) }
                .onEnded { _ in grab = nil })
        }
        .frame(width: axis == .vertical ? Self.room : nil, height: axis == .horizontal ? Self.room : nil)
        .accessibilityElement()
        .accessibilityLabel(axis == .horizontal ? "Horizontal scroll" : "Vertical scroll")
        .accessibilityAdjustableAction { dir in
            let step = box.span.viewport * 0.8
            box.scroll(to: min(box.span.maxOffset, max(0, box.span.offset + (dir == .increment ? step : -step))))
        }
    }

    private func drag(_ d: DragGesture.Value, track: Double, thumb: (start: Double, length: Double)) {
        // A trackpad two-finger scroll passing over the bar presses nothing: never a grab (PressDown).
        guard PressDown.grabMayStart(started: grab != nil) else { return }
        let at = Double(axis == .horizontal ? d.location.x : d.location.y)
        if grab == nil {
            let start = Double(axis == .horizontal ? d.startLocation.x : d.startLocation.y)
            // On the thumb: it moves with the press. On the track: the thumb's middle jumps there.
            grab = (start >= thumb.start && start <= thumb.start + thumb.length) ? start - thumb.start : thumb.length / 2
        }
        let to = box.span.offset(thumbStart: at - (grab ?? 0), track: track, minimum: Self.minimumThumb)
        box.scroll(to: to)
    }
}
