// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The on-screen Shift key (Shift-drag to copy without a keyboard)
//
// In the control bar of both themes, beside Undo / Redo. Hold it with one finger while another
// finger drags a region, notes, automation points, a plug-in or a channel strip: the drag copies
// (Model/CopyDrag.swift). Let go of it before lifting the dragging finger and it is a move, as
// with the keyboard's Shift. Double-tap it to latch it on (a mouse, a trackpad or one hand):
// it stays lit until tapped again. Only this key watches `Session.copyKey` in the bar.

/// Owns the press and the watching; each theme draws its own face (lit = Shift is down).
struct CopyKey<Face: View>: View {
    @EnvironmentObject var session: Session
    @ObservedObject var live: CopyKeyLive
    let face: (_ lit: Bool, _ latched: Bool) -> Face
    @State private var pressing = false

    init(live: CopyKeyLive, @ViewBuilder face: @escaping (_ lit: Bool, _ latched: Bool) -> Face) {
        self.live = live
        self.face = face
    }

    var body: some View {
        face(live.held, live.screenLatched)
            .contentShape(Rectangle())
            // Down = Shift down, up = Shift up, wherever the finger goes meanwhile.
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { _ in
                    guard !pressing else { return }
                    pressing = true
                    session.screenShiftPressed()
                }
                .onEnded { _ in
                    pressing = false
                    session.screenShiftReleased()
                })
            .accessibilityElement()
            .accessibilityLabel("Shift")
            .accessibilityValue(live.screenLatched ? "Latched" : (live.held ? "Down" : "Up"))
            .accessibilityHint("Hold while dragging to copy. Double-tap to latch.")
            .accessibilityAction { session.screenShiftPressed(); session.screenShiftReleased() }
    }
}

/// SHIFT in the control bar's display: lit while Shift is held (the copy modifier for drags).
/// Only this word watches the copy key, so the rest of the bar doesn't redraw.
struct ShiftReadout: View {
    @ObservedObject var live: CopyKeyLive
    var lit: Color
    var size: CGFloat = 8
    var body: some View {
        Text("SHIFT").font(.system(size: size, weight: .bold, design: .monospaced)).kerning(1)
            .foregroundStyle(live.shift ? lit : lit.opacity(0.12))
            .shadow(color: live.shift ? lit.opacity(0.6) : .clear, radius: 3)
            .lineLimit(1).fixedSize()
            .accessibilityLabel("Shift")
            .accessibilityValue(live.shift ? "Down" : "Up")
    }
}

/// The Shift glyph: an outlined arrow, filled while Shift is down, with a bar under it while latched.
struct ShiftGlyph: View {
    let lit: Bool
    let latched: Bool
    var size: CGFloat = 17
    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: lit ? "shift.fill" : "shift").font(.system(size: size, weight: .semibold))
            Capsule().frame(width: size * 0.9, height: 2).opacity(latched ? 1 : 0)
        }
    }
}

// MARK: - Where tracks sit on screen, for a plug-in or channel strip dropped on one

private struct TrackDropTargetFrame: ViewModifier {
    let trackID: UUID?
    let targets: TrackDropTargets
    @State private var key = UUID()

    func body(content: Content) -> some View {
        // A plain UIView behind the content, asked for its window frame only when a drop lands.
        // (A GeometryReader reporting its global frame ran on every scroll step for every lane,
        // header and mixer strip.)
        content
            .background(DropTargetProbe(key: key, trackID: trackID, targets: targets).allowsHitTesting(false))
    }
}

/// Registers its own UIView's frame (window points, the same as SwiftUI's global space) with
/// the drop targets while it is in a window. Draws nothing, takes no touches.
private struct DropTargetProbe: UIViewRepresentable {
    let key: UUID
    let trackID: UUID?
    let targets: TrackDropTargets

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.configure(key: key, trackID: trackID, targets: targets)
        return v
    }

    func updateUIView(_ v: ProbeView, context: Context) {
        v.configure(key: key, trackID: trackID, targets: targets)
    }

    final class ProbeView: UIView {
        private var key: UUID?
        private var trackID: UUID?
        private weak var targets: TrackDropTargets?

        deinit { if let key { targets?.remove(key) } }

        func configure(key: UUID, trackID: UUID?, targets: TrackDropTargets) {
            guard key != self.key || trackID != self.trackID || targets !== self.targets else { return }
            if let old = self.key, old != key { self.targets?.remove(old) }
            self.key = key
            self.trackID = trackID
            self.targets = targets
            register()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            register()
        }

        private func register() {
            guard let key, let targets else { return }
            guard window != nil else { targets.remove(key); return }
            let reader: () -> CGRect? = { [weak self] in
                guard let self, self.window != nil, !self.isHiddenOnScreen else { return nil }
                return self.convert(self.bounds, to: nil)
            }
            if let trackID { targets.set(key, track: trackID, reader: reader) } else { targets.setShield(key, reader: reader) }
        }

        /// Hidden here or by a parent (a closed dock keeps its views but hides them).
        private var isHiddenOnScreen: Bool {
            var v: UIView? = self
            while let x = v { if x.isHidden || x.alpha < 0.01 { return true }; v = x.superview }
            return false
        }
    }
}

extension View {
    /// A Shift-dragged plug-in or channel strip let go over this view lands on `trackID`.
    func trackDropTarget(_ trackID: UUID, in targets: TrackDropTargets) -> some View {
        modifier(TrackDropTargetFrame(trackID: trackID, targets: targets))
    }

    /// A window drawn over the tracks (the Efx Rack): a drop on it is on no track.
    func trackDropShield(in targets: TrackDropTargets) -> some View {
        modifier(TrackDropTargetFrame(trackID: nil, targets: targets))
    }
}
