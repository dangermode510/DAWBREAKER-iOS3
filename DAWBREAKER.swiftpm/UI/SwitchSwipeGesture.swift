// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The swipe across M / S / R keys and the M / S hold (Model/SwitchSwipe.swift)
//
// On each header M and S key, beside its tap. The drag only becomes a swipe once the finger has
// moved 10 pt, so a tap is still a tap, and only from a real press (a two-finger trackpad scroll
// reaches SwiftUI drags too, PressDown); from then the finger's height in the header column picks
// the track under it. Locations are read in the column's own space (named below), which scrolls
// with the rows, so the lookup never depends on the scroll.

enum SwitchSwipeSpace {
    static let headers = "DAWBREAKER.TrackHeaderColumn"
    static let mixer = "DAWBREAKER.MixerStripRow"
}

/// The mixer's row is in content coordinates, so a horizontal swipe keeps selecting the strip
/// under the finger after scrolling. This shared, unobserved lookup avoids rebuilding a layout
/// or searching every strip for each drag event.
final class MixerSwipeTargets {
    private var ids: [UUID] = []
    private var width: CGFloat = 0
    private var pitch: CGFloat = 0

    func configure(ids: [UUID], width: CGFloat, spacing: CGFloat) {
        if self.ids != ids { self.ids = ids }
        self.width = width
        pitch = width + spacing
    }

    func channel(atX x: CGFloat) -> UUID? {
        guard x.isFinite, x >= 0, pitch > 0, x < CGFloat(ids.count) * pitch else { return nil }
        let index = Int(x / pitch)
        guard ids.indices.contains(index), x - CGFloat(index) * pitch < width else { return nil }
        return ids[index]
    }
}

private struct SwitchSwipeGesture: ViewModifier {
    let kind: SwitchSwipeKind
    let channelID: UUID
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .named(SwitchSwipeSpace.headers))
                .onChanged { g in
                    // A two-finger trackpad scroll over the headers presses nothing: never a swipe.
                    // Nor is a pinch resizing the tracks that one finger started on a key.
                    let started = session.switchSwipe.run != nil
                    guard PressDown.grabMayStart(started: started), started || PressDown.headerKeyMayAct else { return }
                    session.swipeSwitch(kind, from: channelID, over: session.arrangeHeaderTrack(atY: g.location.y))
                }
                .onEnded { _ in session.endSwitchSwipe() }
        )
    }
}

private struct MixerSwitchSwipeGesture: ViewModifier {
    let kind: SwitchSwipeKind
    let channelID: UUID
    let targets: MixerSwipeTargets
    @EnvironmentObject private var session: Session
    @State private var started = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .named(SwitchSwipeSpace.mixer))
                .onChanged { g in
                    // A vertical two-finger scroll is never a channel-button swipe. Once the
                    // horizontal gesture wins, following the finger across strips is continuous.
                    guard PressDown.grabMayStart(started: started), !PressDown.multiTouched else { return }
                    if !started {
                        guard abs(g.translation.width) > abs(g.translation.height) * 1.5 else { return }
                        started = true
                    }
                    session.swipeSwitch(kind, from: channelID, over: targets.channel(atX: g.location.x))
                }
                .onEnded { _ in
                    if started { session.endSwitchSwipe() }
                    started = false
                }
        )
        .onDisappear {
            if started { session.endSwitchSwipe() }
            started = false
        }
    }
}

/// Held still, an M or S key is momentary (Model/SwitchSwipe.swift, MomentaryHold). The press is
/// watched beside the key's own tap: a long press that never completes reports only down and up,
/// and gives way once the finger moves 10 pt (a swipe).
private struct MomentaryHoldGesture: ViewModifier {
    let kind: SwitchSwipeKind
    let channelID: UUID
    @EnvironmentObject private var session: Session
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                LongPressGesture(minimumDuration: .infinity, maximumDistance: 10)
                    .updating($pressing) { value, state, _ in state = value }
            )
            .onChange(of: pressing) { down in
                // A finger of a pinch or a two-finger scroll resting on the key is no hold.
                guard !down || PressDown.headerKeyMayAct else { return }
                session.switchKeyPressing(kind, channel: channelID, down: down)
            }
            .onDisappear { session.switchKeyPressing(kind, channel: channelID, down: false) }
    }
}

extension View {
    /// Held still, the key flips only while it is held.
    func momentaryHold(_ kind: SwitchSwipeKind, channel: UUID) -> some View {
        modifier(MomentaryHoldGesture(kind: kind, channelID: channel))
    }

    /// Lets a header's M or S key start a swipe that sets the keys it passes.
    func switchSwipe(_ kind: SwitchSwipeKind, channel: UUID) -> some View {
        modifier(SwitchSwipeGesture(kind: kind, channelID: channel))
    }

    /// Horizontal M/S swipe across the mixer; the same project edit and undo step as headers.
    func mixerSwitchSwipe(_ kind: SwitchSwipeKind, channel: UUID, targets: MixerSwipeTargets) -> some View {
        modifier(MixerSwitchSwipeGesture(kind: kind, channelID: channel, targets: targets))
    }
}
