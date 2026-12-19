// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PRISM EQ on its approved face
//
// The song's other PRISM EQs show in the face's own instances panel, which slides up from its
// bottom bar (dbface_f7.js `drawInstances`, fed by UI/PrismInstanceFeed.swift).

struct PrismWebFace: View {
    let instance: PrismEQInstance

    var body: some View {
        PluginWebFace(PrismEQStock.descriptor.displayName) { [instance] in PrismFaceSource(instance) }
    }
}
