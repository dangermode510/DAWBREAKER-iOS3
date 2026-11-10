// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Mixer row: every strip built before it is scrolled to (MixerWarm, Model/MixerModel.swift)
// Which strips are built is each strip's own cell (MixerStripCell, UI/MixerStripParts.swift).

/// The mixer's row of strips: a plain HStack for a mixer of up to `MixerWarm.eagerLimit` strips
/// (every strip exists, so a scroll never builds one), a lazy one above that.
struct MixerStripRow<Content: View>: View {
    let eager: Bool
    var alignment: VerticalAlignment = .top
    var spacing: CGFloat = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        if eager {
            HStack(alignment: alignment, spacing: spacing) { content() }
        } else {
            LazyHStack(alignment: alignment, spacing: spacing) { content() }
        }
    }
}

/// Builds the rest of an eager mixer row's strips in the background, a little after the mixer
/// opens: one every `MixerWarm.stepSeconds`, nearest the screen first, never while a scroll or a
/// window move is under way (the strips on screen are built at once by the scroll itself).
struct MixerWarmup: ViewModifier {
    let count: Int
    let viewport: MixerViewportBox

    func body(content: Content) -> some View {
        content
            .task(id: count) {
                guard MixerWarm.eager(count: count) else { return }
                try? await Task.sleep(nanoseconds: UInt64(MixerWarm.startDelaySeconds * 1_000_000_000))
                while !Task.isCancelled {
                    if !ScrollMotion.isMoving && !viewport.warmNext() { return }
                    try? await Task.sleep(nanoseconds: UInt64(MixerWarm.stepSeconds * 1_000_000_000))
                }
            }
    }
}
