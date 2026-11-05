// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Hold a track, drag it to a new place (Logic Pro for iPad)
//
// Touch and hold a track header (Tracks area) or a mixer strip's name plate for a moment, then
// drag: the track lifts and follows the finger, the tracks it passes slide over to make room,
// and letting go puts it there (one undo step; Model/TrackReorder.swift). Holding still without
// dragging still opens the track menu, as before. No overlay: the rows themselves move.

enum ReorderAxis { case vertical, horizontal }

/// The drag in progress. `active` changes only when a drag starts or ends (the mixer watches it
/// to hold its scrolling still); the rows watch `motion`, which changes as the finger moves, so a
/// drag redraws only them.
final class TrackReorderBox: ObservableObject {
    @Published private(set) var active = false
    let motion = TrackReorderMotion()
    private var plan: TrackReorderPlan? = nil
    private var delta: Double = 0

    func begin(_ plan: TrackReorderPlan, axis: ReorderAxis) {
        self.plan = plan
        delta = 0
        motion.set(plan.offsets(0), moving: Set(plan.units[plan.movingIndex].ids), axis: axis)
        active = true
    }

    func move(_ delta: Double) {
        guard let plan else { return }
        self.delta = delta
        motion.set(plan.offsets(delta), moving: motion.moving, axis: motion.axis)
    }

    /// Ends the drag; returns where it lands (nil: no drag).
    func end() -> (moving: UUID, before: UUID?, moved: Bool)? {
        guard let plan else { return nil }
        let out = (plan.moving, plan.before(delta), !plan.isNoMove(delta))
        cancel()
        return out
    }

    func cancel() {
        plan = nil; delta = 0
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

    func body(content: Content) -> some View {
        let off = CGFloat(motion.offset(id, axis: axis))
        let lifted = motion.isLifted(id, axis: axis)
        content
            .offset(x: axis == .horizontal ? off : 0, y: axis == .vertical ? off : 0)
            .shadow(color: .black.opacity(lifted ? 0.55 : 0), radius: lifted ? 8 : 0, y: lifted ? 3 : 0)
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
    @EnvironmentObject var session: Session
    @State private var started = false
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global))
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { value in
                    guard case .second(true, let drag?) = value else { return }
                    let t = axis == .vertical ? drag.translation.height : drag.translation.width
                    if !started {
                        guard let plan = TrackReorderPlan(rows: rows(), moving: trackID) else { return }
                        started = true
                        DAWMenuHold.suppressed = true          // no track menu while dragging
                        session.trackReorder.begin(plan, axis: axis)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    session.trackReorder.move(Double(t / max(scale, 0.0001)))
                }
                .onEnded { _ in finish(commit: true) })
            // A touch taken away (a sheet, a second finger's scroll) never sends its end.
            .onChange(of: pressing) { on in if !on, started { finish(commit: false) } }
    }

    private func finish(commit: Bool) {
        guard started else { return }
        started = false
        DAWMenuHold.suppressed = false
        guard let r = session.trackReorder.end() else { return }
        if commit, r.moved {
            session.moveTrack(r.moving, before: r.before)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

/// The mixer's scroll holds still while a strip is dragged sideways (else both would move).
private struct HoldScrollDuringReorder: ViewModifier {
    @ObservedObject var box: TrackReorderBox
    func body(content: Content) -> some View { content.scrollDisabled(box.active) }
}

extension View {
    func scrollHeldDuringTrackReorder(_ box: TrackReorderBox) -> some View { modifier(HoldScrollDuringReorder(box: box)) }

    /// This view slides with a track drag (all of a track's rows use the same id).
    func trackReorderRow(_ id: UUID, axis: ReorderAxis, box: TrackReorderBox) -> some View {
        modifier(TrackReorderRow(motion: box.motion, id: id, axis: axis))
    }

    /// Hold here, then drag, to move the track.
    func trackReorderHandle(_ id: UUID, axis: ReorderAxis, scale: CGFloat = 1,
                            rows: @escaping () -> [TrackReorderPlan.Row]) -> some View {
        modifier(TrackReorderHandle(trackID: id, axis: axis, scale: scale, rows: rows))
    }
}
