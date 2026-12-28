// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Session: the pressed pop-up window comes to the front (Model/WindowStack.swift)
//
// Any press on a pop-up window (Step Sequencer, Efx Rack, Strum & Expression, any
// plug-in window) brings it in front of every other one; opening one does the same. The window
// in front owns the keys a window can own (BreaKing's pad letters). Presses reach
// `pressFloatingWindow(at:)` from the window-level touch probe (UI/KeyFocusViews.swift), which
// never takes the touch: the window's own control still gets it.

/// Where each pop-up window is on screen (window coordinates), marked by `.floatingWindow(_:)`
/// (UI/FloatingWindowStack.swift). Main thread only; never published.
enum FloatingWindowFrames {
    static var frames: [FloatingWindowID: CGRect] = [:]

    static func set(_ id: FloatingWindowID, _ frame: CGRect?) {
        if let frame, frame.width > 0, frame.height > 0 { frames[id] = frame } else { frames[id] = nil }
    }
}

extension Session {
    /// `kind` draws in front of the other pop-up windows (publishes only when the order changes).
    func raiseFloatingWindow(_ kind: FloatingWindowKind) {
        var s = windowStack
        if s.raise(kind) { windowStack = s }
    }

    /// A press anywhere in the workspace: when it lands on a pop-up window, that window (and,
    /// for a plug-in, that plug-in's own window) comes to the front.
    func pressFloatingWindow(at p: CGPoint) {
        guard !popUpsHidden else { return }
        // A B-close may animate the face out. Its last sampled frame must not
        // steal keyboard focus or raise an invisible plug-in during that transition.
        let frames = pluginWindowsHiddenByQuickTrack
            ? FloatingWindowFrames.frames.filter { $0.key.kind != .plugins }
            : FloatingWindowFrames.frames
        guard let hit = windowStack.touched(p, frames: frames, pluginOrder: shownPluginWindows) else { return }
        raiseFloatingWindow(hit.kind)
        if case .plugin(let id) = hit { bringPluginWindowToFront(id) }
    }

    /// The pop-up windows on screen now (Shift-V hides them all; tucked plug-in windows are tabs).
    var shownFloatingWindows: Set<FloatingWindowKind> {
        guard !popUpsHidden else { return [] }
        var shown = Set<FloatingWindowKind>()
        if floatingSequencerID != nil { shown.insert(.sequencer) }
        if floatingRackID != nil { shown.insert(.rack) }
        if expressionOpen { shown.insert(.expression) }
        if quickQuantizeOpen { shown.insert(.quantize) }
        if stripSilenceOpen { shown.insert(.stripSilence) }
        if bounceInPlaceOpen { shown.insert(.bounceInPlace) }
        if modulationOpen { shown.insert(.modulation) }
        if playSurfaceOpen { shown.insert(.playSurface) }
        if !pluginWindowsTucked && !pluginPopUpsHidden && !shownPluginWindows.isEmpty { shown.insert(.plugins) }
        return shown
    }

    /// The plug-in windows are in front of every other pop-up window on screen.
    var pluginWindowsInFront: Bool { windowStack.front(among: shownFloatingWindows) == .plugins }
}
