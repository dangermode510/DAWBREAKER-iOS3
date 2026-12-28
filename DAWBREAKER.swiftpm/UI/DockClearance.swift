// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Floating windows move out of the way of every window that opens (2026-11-13, 2026-11-18, 2026-11-19)
//
// The left side panels: when the Library (Y), the Inspector (I) or the Fader window (V) opens,
// widens (its border dragged, an aux strip joining the Fader window) or a second one opens beside
// it, every floating window that reaches left of their right edge (`sidePanelsRight(total:)`)
// glides right just enough to sit past it.
// The bottom docks: when Quick Track (B), the docked Efx Rack or the Mixer (X) opens or grows,
// every floating window that reaches below their top edge (`bottomDocksTop(column:)`) glides up
// just enough to sit above it. The editor (E) is not one of them: opening it hides the windows.
// A pop-up window that opens (or comes back with Shift-V) while those are open starts clear of
// them too. With both sides open, windows clear both
// (`WindowFrames.cleared(_:rightOf:above:in:minimum:)`); a window with no room left gets
// narrower or shorter, never under its minimum size. Windows already clear stay put.
// Plug-in windows nobody moved share a grid laid out in the room the panels and docks leave
// (`Session.floatingRoom(in:)`), so they glide aside with it and back when the panel closes.
// It is a nudge, not a fixed place: the windows stay floating, are dragged and resized anywhere
// afterwards (over a panel too), and stay where they are when the panel or dock closes.

extension Session {
    /// The pop-up windows open now, one id per window: one per kind, one per plug-in window.
    /// Tucked plug-in windows are tabs, not windows.
    var openFloatingWindowIDs: Set<FloatingWindowID> {
        var ids = Set<FloatingWindowID>()
        if floatingRackID != nil { ids.insert(.window(.rack)) }
        if floatingSequencerID != nil { ids.insert(.window(.sequencer)) }
        if expressionOpen { ids.insert(.window(.expression)) }
        if quickQuantizeOpen { ids.insert(.window(.quantize)) }
        if stripSilenceOpen { ids.insert(.window(.stripSilence)) }
        if bounceInPlaceOpen { ids.insert(.window(.bounceInPlace)) }
        if modulationOpen { ids.insert(.window(.modulation)) }
        if playSurfaceOpen { ids.insert(.window(.playSurface)) }
        if !pluginWindowsTucked && !pluginWindowsHiddenByQuickTrack {
            for id in shownPluginWindows { ids.insert(.plugin(id)) }
        }
        return ids
    }

    /// Moves the floating windows (plug-in windows, the floating Efx Rack, the Step Sequencer,
    /// Strum & Expression, Quick Quantize, Strip Silence, Bounce In Place, Modulation, Play Surface) that overlap the left side
    /// panels or the bottom docks out of their way, in a workspace of `size`. `only`: just these
    /// windows (the ones that just opened); nil = every open one.
    func clearDockedWindows(in size: CGSize, only: Set<FloatingWindowID>? = nil) {
        let left = sidePanelsRight(total: size.width)
        let top = bottomDocksTop(column: size.height)
        guard left != nil || top != nil else { return }
        let ids = only.map { $0.intersection(openFloatingWindowIDs) } ?? openFloatingWindowIDs
        guard !ids.isEmpty else { return }
        // One rule for every kind of window: its frame as drawn, its minimum size, its setter.
        func clear(_ f: CGRect, minimum: CGSize, _ keep: (CGRect) -> Void) {
            if let c = WindowFrames.cleared(f, rightOf: left, above: top, in: size, minimum: minimum) { keep(c) }
        }
        Motion.run(.window) {
            let plugins = pluginWindowLayout(in: size).frames
            // Plug-in windows in the grid lay themselves out in the room left (`floatingRoom(in:)`);
            // only the ones moved by hand need a nudge.
            for case .plugin(let id) in ids where pluginWindowFrames[id] != nil {
                if let f = plugins[id] { clear(f, minimum: PluginWindowLayout.minimumSize) { setPluginWindowFrame(id, $0) } }
            }
            if let id = floatingRackID, ids.contains(.window(.rack)) {
                typealias G = FloatingRackGeometry
                clear(G.clamp(rackWindowFrame(id) ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { setRackWindowFrame(id, $0) }
            }
            if let id = floatingSequencerID, ids.contains(.window(.sequencer)) {
                typealias G = BeatWindowGeometry
                clear(G.clamp(sequencerWindowFrame(id) ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { setSequencerWindowFrame(id, $0) }
            }
            if ids.contains(.window(.expression)) {
                typealias G = ExpressionWindowGeometry
                clear(G.clamp(expressionWindowFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { expressionWindowFrame = $0 }
            }
            if ids.contains(.window(.quantize)) {
                typealias G = QuickQuantizeGeometry
                clear(G.clamp(quickQuantizeFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { quickQuantizeFrame = $0 }
            }
            if ids.contains(.window(.stripSilence)) {
                typealias G = StripSilenceGeometry
                clear(G.clamp(stripSilenceFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { stripSilenceFrame = $0 }
            }
            if ids.contains(.window(.bounceInPlace)) {
                typealias G = BounceInPlaceGeometry
                clear(G.clamp(bounceInPlaceFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { bounceInPlaceFrame = $0 }
            }
            if ids.contains(.window(.modulation)) {
                typealias G = ModulationWindowGeometry
                clear(G.clamp(modulationFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { modulationFrame = $0 }
            }
            if ids.contains(.window(.playSurface)) {
                typealias G = PlaySurfaceWindowGeometry
                clear(G.clamp(playSurfaceFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { playSurfaceFrame = $0 }
            }
        }
    }
}

/// Watches the side panels, the bottom docks and the open pop-up windows (see the top of the file).
private struct DockClearance: ViewModifier {
    @ObservedObject var session: Session
    let size: CGSize
    /// The pop-up windows on screen at the last look, so only the ones that just opened move.
    @State private var shown: Set<FloatingWindowID> = []

    func body(content: Content) -> some View {
        let visible: Set<FloatingWindowID> = session.popUpsHidden ? [] : session.openFloatingWindowIDs
        content
            .onChange(of: session.sidePanelsRight(total: size.width)) { left in
                if left != nil { session.clearDockedWindows(in: size) }
            }
            .onChange(of: session.bottomDocksTop(column: size.height)) { top in
                if top != nil { session.clearDockedWindows(in: size) }
            }
            .onChange(of: visible) { now in
                let opened = now.subtracting(shown)
                shown = now
                if !opened.isEmpty { session.clearDockedWindows(in: size, only: opened) }
            }
            .onAppear { shown = visible }
    }
}

extension View {
    /// The workspace (`size`): floating windows make room each time a side panel or a bottom
    /// dock opens or grows, and a pop-up window that opens starts clear of them.
    func clearsDockedWindows(_ session: Session, size: CGSize) -> some View {
        modifier(DockClearance(session: session, size: size))
    }
}
