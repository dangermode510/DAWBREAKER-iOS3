// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Track stacks: the fold key and the rows dropping from behind the main
//
// The fold key sits on a stack main's header with the other header keys (same size, same
// raised key face as M S R). Its glyph is the stack itself: a lid in the stack's colour with the
// subtracks as plates under it, gathered behind the lid while the stack is closed and hanging
// down, indented like the subtracks, while it is open. The plates move with the same spring as
// the rows (Model/StackFold.swift).

extension Motion {
    /// Opens or closes a stack with the stack's spring on the press itself, so the rows of a
    /// closing stack slide back up behind the main from wherever they are.
    static func foldStack(_ session: Session, _ mainID: UUID) {
        withAnimation(stackFold) { session.foldStack(mainID) }
    }
}

/// The fold key on a stack main's track header.
struct StackFoldKey: View {
    let mainID: UUID
    let name: String
    let open: Bool
    let color: Color
    var size: CGFloat = 26
    /// How tall the touch reaches (AltSwitchKey's rule: 44 pt, less on short rows).
    var touch: CGFloat = CGFloat(HeaderHit.reach)
    @SessionRef private var session: Session
    private var reach: CGFloat { max(0, (touch - size) / 2) }

    var body: some View {
        Button {
            if PressDown.headerKeyMayAct { Motion.foldStack(session, mainID) }
        } label: {
            StackPlatesGlyph(open: open, lid: color, ink: Hardware.textPrimary, width: size * 0.56)
                .frame(width: size, height: size)
                .neuKey(on: false, fill: Hardware.control, onFill: Hardware.control, corner: 5, depth: 1.5)
                .padding(.vertical, reach)
                .contentShape(Rectangle())
                .padding(.vertical, -reach)
        }
        .shellKeyPress()
        .accessibilityLabel(open ? "Close \(name)" : "Open \(name)")
        .accessibilityValue(open ? "Open" : "Closed")
    }
}

/// The stack drawn as plates: the lid (the main, in the stack's colour) over two plates (the
/// subtracks). Closed, the plates sit gathered behind the lid; open, they hang below it, set in
/// like the subtracks under their main.
struct StackPlatesGlyph: View {
    let open: Bool
    let lid: Color
    let ink: Color
    /// The lid's width; every other measure follows it.
    var width: CGFloat = 14
    /// The plates' own copy of `open`, moved with the stack's spring (an explicit animation:
    /// the Tracks area lets only that one through).
    @State private var spread: Bool?

    var body: some View {
        let open = spread ?? self.open
        let bar = max(2, (width * 0.21).rounded())
        let step = bar + max(1.5, (width * 0.13).rounded())
        let tuck = bar * 0.55
        let indent = (width * 0.28).rounded()
        ZStack(alignment: .topLeading) {
            ForEach(0..<2, id: \.self) { i in
                let n = CGFloat(i + 1)
                Capsule().fill(ink)
                    .frame(width: open ? width - indent : width - n * indent * 0.6, height: bar)
                    .offset(x: open ? indent : n * indent * 0.3, y: open ? n * step : n * tuck)
                    .opacity(open ? 0.9 : 0.55)
            }
            Capsule().fill(lid)
                .frame(width: width, height: bar)
        }
        .frame(width: width, height: bar + 2 * step, alignment: .topLeading)
        .onChange(of: self.open) { now in withAnimation(Motion.stackFold) { spread = now } }
        .accessibilityHidden(true)
    }
}

/// One row of the Tracks area (a header or a lane, or its automation lane) that can sit inside a
/// stack. With no `place` it is just the row and the 2 pt gap under it. With a place (its stack
/// opening or closing) it moves with the stack's block and draws only below the main's bottom
/// edge, so the subtracks come out from behind the main; its laid-out height grows and shrinks
/// with the block, so the rows under the stack glide with the block's bottom edge.
struct StackFoldRow<Content: View>: View {
    let place: StackFoldPlace?
    /// The row's own height, without the gap.
    let height: CGFloat
    /// Only rows inside a stack ever move (a plain row skips the clip).
    let foldable: Bool
    @ViewBuilder let content: () -> Content
    @State private var shown: Double

    static var gap: CGFloat { 2 }

    init(place: StackFoldPlace?, height: CGFloat, foldable: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.place = place
        self.height = height
        self.foldable = foldable
        self.content = content
        // A row that appears inside an opening stack starts hidden behind the main.
        _shown = State(initialValue: place.map { $0.open ? 0 : 1 } ?? 1)
    }

    var body: some View {
        if foldable {
            content()
                .padding(.bottom, Self.gap)
                // Two drives, the lower wins: the press's own transaction moves `target`
                // (closing slides back from where the rows are), the row's state moves `shown`
                // (opening rows are new, so only their own state can start them behind the main).
                .modifier(StackDrop(shown: shown, target: place?.open == false ? 0 : 1, place: place,
                                    unit: height + Self.gap, reduced: Motion.reduced))
                .onAppear { follow(place) }
                .onChange(of: place?.open) { _ in follow(place) }
        } else {
            content().padding(.bottom, Self.gap)
        }
    }

    /// Heads for the place's side with the stack's spring, from wherever the row is now.
    private func follow(_ place: StackFoldPlace?) {
        guard let place else { shown = 1; return }
        let target: Double = place.open ? 1 : 0
        if shown != target { withAnimation(Motion.stackFold) { shown = target } }
    }
}

/// The row's move: offset with the block, laid out at `unit × shown`, drawn only inside the
/// block's window (under the main, above the block's bottom). Reduce Motion: no slide, the row
/// fades in place while the rows under it glide.
private struct StackDrop: ViewModifier, Animatable {
    var shown: Double
    var target: Double
    let place: StackFoldPlace?
    let unit: CGFloat
    let reduced: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(shown, target) }
        set { shown = newValue.first; target = newValue.second }
    }

    func body(content: Content) -> some View {
        let s = place == nil ? 1 : min(1, max(0, min(shown, target)))
        let laid = unit * CGFloat(s)
        // The drawn window, from the row's slot top. At rest it reaches far past the row, so a
        // clip dragged out of its lane is never cut.
        let window: (top: Double, bottom: Double)
        let offset: Double
        if let place, !reduced {
            window = place.window(shown: s)
            offset = place.offset(shown: s)
        } else if place != nil {
            window = (0, Double(laid))
            offset = 0
        } else {
            window = (-1e4, 1e4)
            offset = 0
        }
        let above = CGFloat(max(0, -window.top))
        let below = max(0, CGFloat(window.bottom) - laid)
        let spill = CGFloat(MotionSpec.folderSpill)
        return content
            .offset(y: CGFloat(offset))
            .opacity(reduced ? s : 1)
            .frame(height: laid, alignment: .top)
            // A plain rectangular clip (layer bounds, no offscreen mask), widened to the window.
            .padding(.top, above).padding(.bottom, below).padding(.horizontal, spill)
            .clipped()
            .padding(.top, -above).padding(.bottom, -below).padding(.horizontal, -spill)
            // Touches follow the clip: rows still sliding never take a tap meant for the main.
            .allowsHitTesting(place == nil || s > 0.98)
    }
}
