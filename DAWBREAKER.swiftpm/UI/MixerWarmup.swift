// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Mixer row: every strip built before it is scrolled to (MixerWarm, Model/Timeline.swift)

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

/// How many strips of an eager mixer row are built so far. The ones on screen are built at once;
/// the rest follow one by one in the background, a little after the mixer opens. A strip that
/// isn't built yet holds its exact place with an empty frame of its width.
struct MixerWarmup: ViewModifier {
    let count: Int
    let viewportWidth: CGFloat
    let stripWidth: CGFloat
    @Binding var built: Int

    func body(content: Content) -> some View {
        content
            .task(id: count) {
                built = max(built, MixerWarm.firstBuilt(viewportWidth: Double(viewportWidth), stripWidth: Double(stripWidth), count: count))
                guard MixerWarm.eager(count: count), built < count else { return }
                try? await Task.sleep(nanoseconds: UInt64(MixerWarm.startDelaySeconds * 1_000_000_000))
                while built < count && !Task.isCancelled {
                    built += 1
                    try? await Task.sleep(nanoseconds: UInt64(MixerWarm.stepSeconds * 1_000_000_000))
                }
            }
    }
}
