// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Hold a track, drag it to a new place
//
// Touch and hold a track header (Tracks area) or a mixer strip's name plate for a moment, then
// drag: the track lifts and follows the finger, the tracks it passes slide over to make room,
// and letting go puts it there (one undo step; Model/TrackReorder.swift). Holding still without
// dragging does nothing (menus open on a two-finger tap or right-click, Model/ContextMenuTouch.swift),
// and a press that lands on a fader, slider or knob in the header is that control's alone: the
// track never lifts or moves under it (HoldDragRule). No overlay: the rows themselves move. The
// mixer's strips and the Tracks area use the same plan and the same project order, so moving a
// track in one moves it in the other.

enum ReorderAxis { case vertical, horizontal }

/// A track's hold has landed (0.3 s, still) and the finger may now drag it. In the mixer the
/// strips sit in a ScrollView whose pan took the finger as soon as it moved sideways
/// (2026-11-06: hold to reorder works in the mixer as in the arrangement), so the drag never reached the strip. While a hold is on,
/// every scroll with the knob guard (UI/KnobScrollGuard.swift, part of `.scrollLockedToOneAxis()`,
/// on both mixers) switches its pan off, before the finger moves. Main thread only.
enum TrackReorderHold {
    static let began = Notification.Name("DAWBREAKER.TrackReorderHold.began")
    static let ended = Notification.Name("DAWBREAKER.TrackReorderHold.ended")
    private(set) static var isHeld = false
    static func begin() {
        guard !isHeld else { return }
        isHeld = true
        NotificationCenter.default.post(name: began, object: nil)
    }
    static func end() {
        guard isHeld else { return }
        isHeld = false
        NotificationCenter.default.post(name: ended, object: nil)
    }
}

/// Edge auto-scroll while a track is dragged: how fast the list scrolls (screen points a second,
/// signed: negative = towards the top / left) when the finger is near or past an edge of the
/// viewport `lo…hi`. Zero away from the edges. Pure; checked by the self-test (R TRACK MOVE).
enum ReorderAutoScroll {
    /// How close to an edge (pt) the scroll starts, and its top speed (pt / s) at the edge.
    static let zone: Double = 64
    static let maxSpeed: Double = 1100

    static func speed(finger: Double, lo: Double, hi: Double) -> Double {
        guard hi - lo > zone * 2 else { return 0 }
        if finger < lo + zone { return -maxSpeed * min(1, (lo + zone - finger) / zone) }
        if finger > hi - zone { return maxSpeed * min(1, (finger - (hi - zone)) / zone) }
        return 0
    }
}

/// A scrolling view a track can be dragged in: where it is on screen (window points) and how to
/// scroll its content by `d` content units (returns how far it really went, stopped at the ends).
final class ReorderScrollHost {
    var frame: () -> CGRect
    var scrollBy: (Double) -> Double
    init(frame: @escaping () -> CGRect, scrollBy: @escaping (Double) -> Double) {
        self.frame = frame; self.scrollBy = scrollBy
    }
}

/// The drag in progress. `active` changes only when a drag starts or ends (the mixer watches it
/// to hold its scrolling still); the rows watch `motion`, which changes as the finger moves, so a
/// drag redraws only them. Near the top / bottom of the Tracks area (or the mixer's left / right
/// edge) the list scrolls by itself and the dragged track stays under the finger.
final class TrackReorderBox: ObservableObject {
    @Published private(set) var active = false
    let motion = TrackReorderMotion()
    /// The Tracks area (vertical drags) and the mixer (horizontal drags) register themselves.
    var verticalHost: ReorderScrollHost? = nil
    var horizontalHost: ReorderScrollHost? = nil
    private var plan: TrackReorderPlan? = nil
    /// Finger travel (content units), and how far the list has auto-scrolled since the drag began.
    private var travel: Double = 0
    private var scrolled: Double = 0
    private var finger: CGPoint = .zero
    private var scale: CGFloat = 1
    private let link = FrameLink()
    private var delta: Double { travel + scrolled }
    /// Shift (the copy key) is down: the drag will copy, not move (Model/CopyDrag.swift), so
    /// only the dragged row follows the finger and the others stay where they are.
    var copying = false {
        didSet { if copying != oldValue, let plan { motion.set(shown(plan.offsets(delta)), moving: motion.moving, axis: motion.axis) } }
    }

    private func shown(_ offsets: [UUID: Double]) -> [UUID: Double] {
        copying ? offsets.filter { motion.moving.contains($0.key) } : offsets
    }

    /// The dragged unit's place among its siblings while a drag runs.
    var movingIndex: Int? { active ? plan?.movingIndex : nil }
    var allowsCopy: Bool { plan?.allowsTrackCopy == true }

    func begin(_ plan: TrackReorderPlan, axis: ReorderAxis, scale: CGFloat = 1) {
        self.plan = plan
        travel = 0; scrolled = 0; self.scale = scale
        copying = false
        motion.set(plan.offsets(0), moving: plan.movingRows, axis: axis)
        active = true
        link.start { [weak self] dt in self?.tick(dt) }
    }

    /// The finger moved: `travel` in content units, `finger` in window points.
    func move(travel: Double, finger: CGPoint) {
        guard let plan else { return }
        self.travel = travel
        self.finger = finger
        motion.set(shown(plan.offsets(delta)), moving: motion.moving, axis: motion.axis)
    }

    private func tick(_ dt: Double) {
        guard let plan, let host = motion.axis == .vertical ? verticalHost : horizontalHost else { return }
        let f = host.frame()
        let v = motion.axis == .vertical
            ? ReorderAutoScroll.speed(finger: Double(finger.y), lo: Double(f.minY), hi: Double(f.maxY))
            : ReorderAutoScroll.speed(finger: Double(finger.x), lo: Double(f.minX), hi: Double(f.maxX))
        guard v != 0, dt > 0 else { return }
        let went = host.scrollBy(v * dt / Double(max(scale, 0.0001)))
        guard went != 0 else { return }
        scrolled += went
        motion.set(shown(plan.offsets(delta)), moving: motion.moving, axis: motion.axis)
    }

    /// Ends the drag; returns where it lands (nil: no drag).
    func end() -> (moving: UUID, before: UUID?, moved: Bool, movingHeads: [UUID])? {
        guard let plan else { return nil }
        let out = (plan.moving, plan.before(delta), !plan.isNoMove(delta), plan.movingHeads)
        cancel()
        return out
    }

    func cancel() {
        link.stop()
        plan = nil; travel = 0; scrolled = 0; copying = false
        motion.set([:], moving: [], axis: motion.axis)
        if active { active = false }
    }
}

/// Where each row is shifted to right now.
final class TrackReorderMotion: ObservableObject {
    @Published private(set) var offsets: [UUID: Double] = [:]
    private(set) var moving: Set<UUID> = []
    private(set) var axis: ReorderAxis = .vertical

    func set(_ offsets: [UUID: Double], moving: Set<UUID>, axis: ReorderAxis) {
        self.moving = moving
        self.axis = axis
        if offsets != self.offsets { self.offsets = offsets }
    }
    func offset(_ id: UUID, axis: ReorderAxis) -> Double { axis == self.axis ? offsets[id] ?? 0 : 0 }
    func isLifted(_ id: UUID, axis: ReorderAxis) -> Bool { axis == self.axis && moving.contains(id) }
}

/// A row (header, lane, automation lane or mixer strip) that slides while a track is dragged.
private struct TrackReorderRow: ViewModifier {
    @ObservedObject var motion: TrackReorderMotion
    let id: UUID
    let axis: ReorderAxis
    /// Screen points per content point (a mixer strip drawn scaled slides that much further).
    var scale: CGFloat = 1

    func body(content: Content) -> some View {
        let off = CGFloat(motion.offset(id, axis: axis)) * scale
        let lifted = motion.isLifted(id, axis: axis)
        content
            // The lifted row's shade exists only while it is lifted, as its own soft shape
            // behind it. (A .shadow on the row itself, even a clear one, made every header, lane
            // and mixer strip draw its whole content off screen again on every meter tick.)
            .background {
                if lifted {
                    Rectangle().fill(Color.black.opacity(0.45)).blur(radius: 8).offset(y: 3)
                        .allowsHitTesting(false)
                }
            }
            .offset(x: axis == .horizontal ? off : 0, y: axis == .vertical ? off : 0)
            .scaleEffect(lifted ? 1.02 : 1)
            .zIndex(lifted ? 30 : 0)
            .animation(lifted ? nil : .easeOut(duration: 0.15), value: off)
    }
}

/// Where the drag is held: the header itself, or a mixer strip's name plate.
private struct TrackReorderHandle: ViewModifier {
    let trackID: UUID
    let axis: ReorderAxis
    /// Content points per screen point (the mixer is drawn scaled).
    let scale: CGFloat
    let rows: () -> [TrackReorderPlan.Row]
    @SessionRef private var session: Session
    @State private var started = false
    /// The hold has landed; the scroll around a mixer strip keeps still from here (TrackReorderHold).
    @State private var held = false
    /// This press landed on a control (a header fader or knob): it never moves the track.
    @State private var refused = false
    /// Where the finger is (window points), for a Shift-drag let go over another track.
    @State private var finger: CGPoint? = nil
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global))
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { value in
                    guard case .second(true, let dragValue) = value, !refused else { return }
                    if !started, !HoldDragRule.mayLift(controlHeld: KnobTurnActivity.isTurning) {
                        refused = true
                        releaseHold()
                        return
                    }
                    if !held {
                        // Before the finger moves: the mixer's scroll must not take the drag.
                        held = true
                        if axis == .horizontal { TrackReorderHold.begin() }
                    }
                    guard let drag = dragValue else { return }
                    finger = drag.location
                    let t = axis == .vertical ? drag.translation.height : drag.translation.width
                    if !started {
                        guard let plan = session.trackReorderPlan(rows: rows(), pressed: trackID) else {
                            refused = true
                            releaseHold()
                            return
                        }
                        started = true
                        DAWMenuHold.suppressed = true          // no track menu while dragging
                        session.trackReorder.begin(plan, axis: axis, scale: scale)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    session.trackReorder.copying = session.copyHeld && session.trackReorder.allowsCopy
                    session.trackReorder.move(travel: Double(t / max(scale, 0.0001)), finger: drag.location)
                }
                .onEnded { _ in finish(commit: true) })
            // Shift down / up mid-drag: the other rows stay put / make room again.
            .onReceive(session.copyKey.$held) { on in if started { session.trackReorder.copying = on && session.trackReorder.allowsCopy } }
            // A touch taken away (a sheet, a second finger's scroll) never sends its end.
            .onChange(of: pressing) { on in
                guard !on else { return }
                refused = false
                if started || held { finish(commit: false) }
            }
            // A strip the lazy mixer lets go of mid-hold must not leave the scroll switched off.
            .onDisappear { releaseHold() }
    }

    /// The hold is over: a mixer's scroll may take the finger again.
    private func releaseHold() {
        guard held else { return }
        held = false
        if axis == .horizontal { TrackReorderHold.end() }
    }

    private func finish(commit: Bool) {
        refused = false
        releaseHold()
        let at = finger
        finger = nil
        // Shift still down when it is let go: the channel strip setting is copied onto the
        // track under the finger and the order stays as it was (Model/CopyDrag.swift).
        if commit, started, let at, session.copyHeld, session.trackReorder.allowsCopy {
            if started { started = false; DAWMenuHold.suppressed = false; session.trackReorder.cancel() }
            if let to = session.trackTargets.track(at: at, excluding: trackID) {
                session.copyChannelStrip(from: trackID, to: to)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                session.flash("LET GO ON ANOTHER TRACK TO COPY ITS CHANNEL STRIP")
            }
            return
        }
        guard started else { return }
        started = false
        DAWMenuHold.suppressed = false
        guard let r = session.trackReorder.end() else { return }
        if commit, r.moved {
            session.moveTracks(r.movingHeads, before: r.before)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

/// The mixer's scroll holds still while a strip is dragged sideways (else both would move).
private struct HoldScrollDuringReorder: ViewModifier {
    @ObservedObject var box: TrackReorderBox
    func body(content: Content) -> some View { content.scrollDisabled(box.active) }
}

/// Finds the mixer's UIScrollView (SwiftUI's) and offers it for edge auto-scroll. Zero size,
/// takes no touches, draws nothing.
private struct MixerReorderScrollProbe: UIViewRepresentable {
    let box: TrackReorderBox
    /// Content units per screen point inverse: the mixer's drawing scale.
    let scale: CGFloat

    func makeUIView(context: Context) -> Probe {
        let p = Probe(); p.isUserInteractionEnabled = false; p.box = box; p.scale = scale; return p
    }
    func updateUIView(_ p: Probe, context: Context) { p.box = box; p.scale = scale }

    final class Probe: UIView {
        weak var box: TrackReorderBox?
        var scale: CGFloat = 1
        private var owned: ReorderScrollHost?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let box else { return }
            guard window != nil else {
                if let owned, box.horizontalHost === owned { box.horizontalHost = nil }
                owned = nil
                return
            }
            var v = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            guard let scroll = v as? UIScrollView else { return }
            let h = ReorderScrollHost(frame: { [weak scroll] in
                guard let scroll else { return .zero }
                return scroll.convert(scroll.bounds, to: nil)
            }, scrollBy: { [weak scroll, weak self] d in
                guard let scroll, let self else { return 0 }
                let inset = scroll.adjustedContentInset
                let lo = -inset.left, hi = max(lo, scroll.contentSize.width - scroll.bounds.width + inset.right)
                let old = scroll.contentOffset.x
                let new = min(max(old + CGFloat(d) * self.scale, lo), hi)
                guard new != old else { return 0 }
                scroll.contentOffset.x = new
                return Double((new - old) / max(self.scale, 0.0001))
            })
            owned = h
            box.horizontalHost = h
        }
    }
}

extension View {
    /// Put inside the mixer's scroll content: dragging a strip to the left / right edge scrolls.
    func mixerReorderScrollHost(_ box: TrackReorderBox, scale: CGFloat = 1) -> some View {
        background(MixerReorderScrollProbe(box: box, scale: scale).frame(width: 0, height: 0).allowsHitTesting(false))
    }

    func scrollHeldDuringTrackReorder(_ box: TrackReorderBox) -> some View { modifier(HoldScrollDuringReorder(box: box)) }

    /// This view slides with a track drag (all of a track's rows use the same id).
    /// `scale`: put on a mixer strip after it is scaled up, the drawing scale (its slide is in
    /// strip widths, like the drag).
    func trackReorderRow(_ id: UUID, axis: ReorderAxis, box: TrackReorderBox, scale: CGFloat = 1) -> some View {
        modifier(TrackReorderRow(motion: box.motion, id: id, axis: axis, scale: scale))
    }

    /// Hold here, then drag, to move the track.
    func trackReorderHandle(_ id: UUID, axis: ReorderAxis, scale: CGFloat = 1,
                            rows: @escaping () -> [TrackReorderPlan.Row]) -> some View {
        modifier(TrackReorderHandle(trackID: id, axis: axis, scale: scale, rows: rows))
    }
}
