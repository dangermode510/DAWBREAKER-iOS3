// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// A fixed reflection on a meter's glass. Needle travel and the engraved scale remain visible; the
/// meter's own bezel is in the art, so no edge line is drawn round the glass.
struct VintageLens: View {
    var body: some View {
        Rectangle()
            .fill(LinearGradient(stops: [.init(color: .white.opacity(0.16), location: 0),
                                        .init(color: .white.opacity(0.03), location: 0.34),
                                        .init(color: .clear, location: 0.35),
                                        .init(color: .clear, location: 0.83),
                                        .init(color: .black.opacity(0.10), location: 1)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
