// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// KEYMAP deliberately remains on the existing web face.
struct NativeMidiFXView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.windowMover) private var mover
    let instanceID: UUID
    let descriptor: MidiProcessorDescriptor

    var body: some View {
        NativeFaceRepresentable(make: { MidiFaceSource(session: session, instanceID: instanceID, descriptor: descriptor) },
                                session: session, mover: mover)
            .id(instanceID)
    }
}
