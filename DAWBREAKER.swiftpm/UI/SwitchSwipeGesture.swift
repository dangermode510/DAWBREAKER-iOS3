// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The swipe across M / S keys (Model/SwitchSwipe.swift)
//
// On each header M and S key, beside its tap. The drag only becomes a swipe once the finger has
// moved 10 pt, so a tap is still a tap, and only from a real press (a two-finger trackpad scroll
// reaches SwiftUI drags too, PressDown); from then the finger's height in the header column picks
// the track under it. Locations are read in the column's own space (named below), which scrolls
// with the rows, so the lookup never depends on the scroll.

enum SwitchSwipeSpace {
    static let headers = "DAWBREAKER.TrackHeaderColumn"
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
                    guard PressDown.grabMayStart(started: session.switchSwipe.run != nil) else { return }
                    session.swipeSwitch(kind, from: channelID, over: session.arrangeHeaderTrack(atY: g.location.y))
                }
                .onEnded { _ in session.endSwitchSwipe() }
        )
    }
}

extension View {
    /// Lets a header's M or S key start a swipe that sets the keys it passes.
    func switchSwipe(_ kind: SwitchSwipeKind, channel: UUID) -> some View {
        modifier(SwitchSwipeGesture(kind: kind, channelID: channel))
    }
}
