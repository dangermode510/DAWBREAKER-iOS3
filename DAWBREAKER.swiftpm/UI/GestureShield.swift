// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Each window keeps its own scrolling (2026-11-05)
//
// "im 2 finger scrolling in the effects rack window but the arrangement window behind it is also
// moving, each window should have their own 2 finger scrolling without effecting the page or
// window or information behind it."
//
// The Tracks area's and the piano roll's two-finger recognizers (UI/TracksGestures.swift,
// Editors/TwoFingerGestures.swift) sit on the WINDOW, so they see every touch and every trackpad
// or mouse-wheel scroll on the screen and keep only the ones over their own lanes
// (`RollGestures.covers`). That test knew where the lanes were but not what was drawn on top of
// them: a two-finger scroll in the floating FX rack, the Settings window or an open menu also
// scrolled, zoomed or panned the arrangement behind it.
//
// Now a point counts for the lanes only when nothing sits over it there:
//  • Windows drawn over the workspace in SwiftUI (the floating FX rack, Settings, the DAW menus,
//    the tool pie, the render card) mark their frame with `.shieldsGestures()`. Nothing is drawn:
//    the frame goes in a plain table (never published, so a moving window redraws nothing else).
//  • Anything UIKit presents over the app (sheets, popovers, the full-screen plug-in window, the
//    Projects page) is found by asking the window what is under the point: if it is not part of
//    the app's own screen, the touch belongs to that presentation.
// The windows' own scroll views (the rack bay, Settings pages, menus) scroll as before; only the
// lanes behind them keep still. Docked windows (Editor, Plug-ins, Mixer, Play Surfaces) never
// overlap the lanes, so the lanes' own bounds already keep their scrolling apart; the mixer is
// also fenced (`fencesLaneScrolls`, LaneFences) so a two-finger or trackpad scroll over it can
// never reach a lane recognizer, whatever bounds SwiftUI gives the lanes' views.

// The rule itself (pure, also checked on Linux): Model/GestureShieldRule.swift.

/// The frames of the windows drawn over the workspace (SwiftUI global = window coordinates).
/// Main thread only; never published.
enum GestureShields {
    static var frames: [UUID: CGRect] = [:]

    static func set(_ id: UUID, _ frame: CGRect?) {
        if let frame, frame.width > 0, frame.height > 0 { frames[id] = frame } else { frames[id] = nil }
    }

    /// The marked windows over `p` (window coordinates).
    static func covering(_ p: CGPoint) -> Set<UUID> { GestureShieldRule.covering(p, shields: frames) }

    /// Something sits over `p` (window coordinates) in `window`: a marked window, or a view that
    /// UIKit presented over the app's own screen.
    /// `except`: the shield of the window the asking lanes are in (the Step Sequencer window's
    /// own grid scrolls inside it; other windows over it still block).
    /// `area`: the asking view. Lanes on the app's own screen are blocked by anything UIKit
    /// presents over it; a view inside a presentation (the full-screen plug-in window) is
    /// blocked only by what sits over that presentation.
    static func blocks(_ p: CGPoint, in window: UIWindow, except: UUID? = nil, area: UIView? = nil) -> Bool {
        if GestureShieldRule.blocks(p, shields: frames.filter { $0.key != except }.map(\.value)) { return true }
        guard let root = area.flatMap(screenRoot) ?? window.rootViewController?.view,
              let hit = window.hitTest(p, with: nil) else { return false }
        return !hit.isDescendant(of: root)
    }

    /// The view of the screen `view` is on: its view controller's top parent (the app's root, or
    /// the presented controller it sits in).
    static func screenRoot(_ view: UIView) -> UIView? {
        var r: UIResponder? = view
        while let next = r, !(next is UIViewController) { r = next.next }
        guard var vc = r as? UIViewController else { return nil }
        while let parent = vc.parent { vc = parent }
        return vc.view
    }
}

extension View {
    /// Put on a window drawn over the workspace: two-finger scroll, pinch and trackpad / mouse
    /// scrolls inside it stay with it and never move the lanes behind it. `active` = false
    /// (a closed menu layer) takes the mark off.
    /// `id`: a fixed id, so lanes inside this window can leave its own shield out
    /// (`RollGestures(shieldID:)`).
    /// Everything drawn inside it is tagged with the window's layer (`\.gestureShieldLayer`), so
    /// a touch-and-hold or a right-click over the window opens only the window's own menus and
    /// selects only its own items, never the arrangement's behind it (UI/DAWMenu.swift).
    func shieldsGestures(_ active: Bool = true, id: UUID? = nil) -> some View {
        modifier(GestureShieldModifier(active: active, fixedID: id))
    }
}

private struct GestureShieldLayerKey: EnvironmentKey { static let defaultValue: UUID? = nil }

extension EnvironmentValues {
    /// The window (shield id) the view is drawn in; nil = the workspace itself.
    var gestureShieldLayer: UUID? {
        get { self[GestureShieldLayerKey.self] }
        set { self[GestureShieldLayerKey.self] = newValue }
    }
}

private struct GestureShieldModifier: ViewModifier {
    let active: Bool
    var fixedID: UUID? = nil
    @State private var ownID = UUID()

    func body(content: Content) -> some View {
        let id = fixedID ?? ownID
        content
            .environment(\.gestureShieldLayer, id)
            .background(GestureShieldMark(active: active, id: id, set: GestureShields.set))
    }
}

/// Docked windows that scroll themselves (the mixer): the lanes' window-level two-finger and
/// trackpad recognizers never take a scroll over them, whatever the lanes' own bounds say. Unlike
/// a shield, the docked window stays part of the workspace (its menus, key focus and selection
/// work as before); only the lanes' scrolls keep out. Main thread only; never published.
enum LaneFences {
    static var frames: [UUID: CGRect] = [:]

    static func set(_ id: UUID, _ frame: CGRect?) {
        if let frame, frame.width > 0, frame.height > 0 { frames[id] = frame } else { frames[id] = nil }
    }

    /// `p` (window coordinates) is over a fenced dock.
    static func fences(_ p: CGPoint) -> Bool { GestureShieldRule.blocks(p, shields: Array(frames.values)) }
}

extension View {
    /// Put on a docked window with its own scroll views (the mixer): two-finger and trackpad
    /// scrolls over it scroll it alone, never the Tracks area or an editor beside it.
    func fencesLaneScrolls() -> some View { modifier(LaneFenceModifier()) }
}

private struct LaneFenceModifier: ViewModifier {
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.background(GestureShieldMark(active: true, id: id, set: LaneFences.set))
    }
}

/// Records a view's frame (window coordinates) under `id` while it is on screen.
struct GestureShieldMark<ID: Hashable>: View {
    let active: Bool
    let id: ID
    /// Where the frame goes (GestureShields, LaneFences or FloatingWindowFrames).
    let set: (ID, CGRect?) -> Void

    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            Color.clear
                .onAppear { set(id, active ? f : nil) }
                .onChange(of: f) { nf in set(id, active ? nf : nil) }
                .onChange(of: active) { on in set(id, on ? f : nil) }
                .onDisappear { set(id, nil) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
