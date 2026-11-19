// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The pop-up windows, stacked by the last press (Model/WindowStack.swift)
//
// The Step Sequencer, Efx Rack, Strum & Expression, Quick Quantize, LOCKSMITH, Strip Silence and plug-in windows are drawn in
// one stack over the workspace. Each layer's place in it is `Session.windowStack`: the window
// last pressed or opened is on top. A press reaches the stack through the window-level touch
// probe (UI/KeyFocusViews.swift), which finds the window under the finger from the frames each
// window marks with `.floatingWindow(_:)`. The layers have no background of their own, so the
// stack takes no touches outside the windows themselves.

struct FloatingWindowsLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        let stack = session.windowStack
        ZStack {
            BeatSequencerLayer().zIndex(stack.z(.sequencer))
            FloatingRackLayer().zIndex(stack.z(.rack))
            NoteExpressionLayer().zIndex(stack.z(.expression))
            QuickQuantizeLayer().zIndex(stack.z(.quantize))
            ChordGeneratorLayer().zIndex(stack.z(.locksmith))
            StripSilenceLayer().zIndex(stack.z(.stripSilence))
            FloatingPluginLayer().zIndex(stack.z(.plugins))
        }
    }
}

extension View {
    /// Put on a pop-up window: its frame is where a press brings it to the front.
    func floatingWindow(_ id: FloatingWindowID) -> some View {
        background(GestureShieldMark(active: true, id: id, set: FloatingWindowFrames.set))
    }
}
