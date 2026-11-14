// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Where a scroll is along one axis, for an always-shown scroll bar (UI/ShownScrollBar.swift)
//
// A scroll view's own indicators fade out a moment after a scroll and never show while it rests.
// The mixer (and any view that wants it) draws its own bar that is always there: the thumb is the
// part on screen out of the whole content. Pure, checked by tools/mixer/check.sh (R SCROLL BAR).

struct ScrollSpan: Equatable {
    /// How far the content is scrolled, how long the content is, and how much of it fits on
    /// screen (points, along one axis).
    var offset = 0.0
    var content = 0.0
    var viewport = 0.0

    /// The farthest the content can scroll.
    var maxOffset: Double { max(0, content - viewport) }
    /// The content is longer than the screen along this axis.
    var scrolls: Bool { maxOffset > 0.5 }

    /// The thumb in a bar `track` points long: where it starts and how long it is. Never shorter
    /// than `minimum`; the whole track when nothing scrolls. A rubber-band past either end keeps
    /// the thumb at that end.
    func thumb(track: Double, minimum: Double) -> (start: Double, length: Double) {
        guard scrolls, track > 0 else { return (0, max(0, track)) }
        let length = min(track, max(minimum, track * viewport / content))
        let t = min(1, max(0, offset / maxOffset))
        return ((track - length) * t, length)
    }

    /// The offset that puts the thumb's start at `thumbStart` in a `track`-long bar.
    func offset(thumbStart: Double, track: Double, minimum: Double) -> Double {
        guard scrolls else { return 0 }
        let travel = track - thumb(track: track, minimum: minimum).length
        guard travel > 0 else { return 0 }
        return min(1, max(0, thumbStart / travel)) * maxOffset
    }
}
