// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The pop-up windows, stacked by the last press (Model/WindowStack.swift)
//
// The Step Sequencer, Efx Rack, Strum & Expression, Quick Quantize, Strip Silence, Bounce In Place and plug-in windows are drawn in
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
            StripSilenceLayer().zIndex(stack.z(.stripSilence))
            BounceInPlaceLayer().zIndex(stack.z(.bounceInPlace))
            ModulationLayer().zIndex(stack.z(.modulation))
            PlaySurfaceLayer().zIndex(stack.z(.playSurface))
            FloatingPluginLayer().zIndex(stack.z(.plugins))
        }
    }
}

extension View {
    /// A press or tap anywhere on a floating window brings it to the front.
    func floatingWindow(_ id: FloatingWindowID) -> some View {
        modifier(FloatingWindowFocus(id: id))
    }
}

private struct FloatingWindowFocus: ViewModifier {
    @EnvironmentObject private var session: Session
    let id: FloatingWindowID

    /// Records the window's frame, and tells the floating navigation keys (UI/AltShell.swift)
    /// so a group a window covers hides: the keys and their handles never draw over a window.
    static func mark(_ id: FloatingWindowID, _ frame: CGRect?) {
        FloatingWindowFrames.set(id, frame)
        FloatingNavVisibility.shared.windows(Array(FloatingWindowFrames.frames.values))
    }

    func body(content: Content) -> some View {
        content
            .background(GestureShieldMark(active: true, id: id, set: Self.mark))
            // The window-level touch probe handles presses; this also catches taps delivered
            // through a plug-in's controls or surface, without consuming their own gestures.
            .simultaneousGesture(TapGesture().onEnded {
                session.raiseFloatingWindow(id.kind)
                if case .plugin(let instanceID) = id {
                    session.bringPluginWindowToFront(instanceID)
                }
            })
    }
}
