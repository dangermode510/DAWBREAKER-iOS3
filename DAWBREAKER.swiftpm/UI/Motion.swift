// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Open and close motion (every theme)
//
// One set of moves for everything that opens and closes, so the whole app moves the same way
// in every theme:
//
//   panel      the Library, Inspector and Fader slide in from the left edge and back out
//   dock       Editor / piano roll, Plug-ins, Mixer and Play Surfaces (bar and window
//              together) slide up from the bottom and back down
//   window     floating windows (Efx Rack, Step Sequencer, plug-in windows) rise into place
//              and sink away
//   modal      Settings, Export Mix, Immersive and progress cards: the scrim fades while the
//              card slides up, and down again on close
//   page       Library pages, Settings panes and other lists that open a page: the page
//              slides in from the right, ‹ back slides it out to the right again
//   folder     folders and folder headers (Library groups, Inspector sections, track stacks,
//              mixer sections, editor panels): the contents drop down from under the header
//              and slide back up into it; the chevron turns with it
//   menu       app menus drop down from their anchor (or rise when they open upwards);
//   submenu    cascading submenus slide out of their parent's side
//
// Cost: every move is a transition or an implicit layout animation, drawn by the render
// server; nothing here runs per frame while the transport plays, and nothing is animated
// unless something opened or closed. The modal card is the one move that re-evaluates a body
// per frame, and only the card's own small wrapper, for the length of the slide.
// Reduce Motion (Settings › Accessibility): every move becomes a short cross-fade.

/// The pure timing table (no SwiftUI), checked on Linux by tools/motion/check.sh.
enum MotionSpec {
    enum Kind: String, CaseIterable {
        case panel, dock, window, modal, page, folder, menu, submenu

        /// How Settings › General › Smoothness names this kind of move.
        var smoothnessName: String {
            switch self {
            case .panel: return "side panels"
            case .dock: return "docked windows"
            case .window: return "floating windows"
            case .modal: return "Settings and cards"
            case .page: return "pages"
            case .folder: return "folders"
            case .menu: return "menus"
            case .submenu: return "submenus"
            }
        }
    }

    /// A cubic timing curve (the two control points of a CSS-style bezier) and its length.
    struct Curve: Equatable {
        let c0x: Double, c0y: Double, c1x: Double, c1y: Double
        let duration: Double
    }

    /// Gentle acceleration followed by a long deceleration. The old curve covered 40%
    /// of the distance in the first 10% of its already-short duration. This profile
    /// distributes travel across visible frames while remaining responsive, without overshoot.
    static let settle = (c0x: 0.2, c0y: 0.24, c1x: 0.25, c1y: 1.0)

    static func duration(_ k: Kind) -> Double {
        switch k {
        // Spatial motion: larger surfaces get 12–15 frames at 60 Hz; small
        // menus settle sooner. No fixed delays or animated playback values.
        case .panel: return 0.24
        case .dock: return 0.24
        case .window: return 0.22
        case .modal: return 0.25
        case .page: return 0.20
        case .folder: return 0.18
        case .menu: return 0.14
        case .submenu: return 0.12
        }
    }

    /// Reduce Motion: a plain cross-fade this long, whatever opened.
    static let reducedDuration = 0.15

    /// A close runs this share of its open: things leave quicker than they arrive.
    static let closeShare = 0.83
    /// A move started from the hardware keyboard runs this share: a key is pressed over and over,
    /// so its panels still slide, only faster.
    static let keyShare = 0.85
    /// No move is ever shorter than this (a quick key close still spans about 5 frames at 60 Hz).
    static let shortest = 0.09

    static func curve(_ k: Kind, reduced: Bool, closing: Bool = false, fromKey: Bool = false) -> Curve {
        if reduced { return Curve(c0x: 0.42, c0y: 0, c1x: 0.58, c1y: 1, duration: reducedDuration) }
        let d = max(shortest, duration(k) * (closing ? closeShare : 1) * (fromKey ? keyShare : 1))
        return Curve(c0x: settle.c0x, c0y: settle.c0y, c1x: settle.c1x, c1y: settle.c1y, duration: d)
    }

    /// How far a floating window rises while it opens (and sinks while it closes), in points.
    static let windowRise: Double = 22
    static let windowSink: Double = 14
    /// How far a modal card slides up from below while its scrim fades in.
    static let cardRise: Double = 32
    /// How far a menu drops from its anchor, and a submenu slides out of its parent.
    static let menuDrop: Double = 8
    static let submenuSlide: Double = 12
    /// How far a pane picked from a sidebar slides in while the old one fades.
    static let paneSlide: Double = 18
    /// Layout already moves the surrounding workspace, so the incoming surface
    /// only needs a small directional reveal. This keeps travel independent of screen size.
    static let panelSlide: Double = 24
    static let dockSlide: Double = 24
    static let pageSlide: Double = 20
    static let hudRise: Double = 10
    /// How far past the folder's sides and bottom its contents may draw while dropping (the soft
    /// plates' shadows), so the clip never cuts them.
    static let folderSpill: Double = 10
    /// A track stack opening or closing in the Tracks area (Model/StackFold.swift): a critically
    /// damped spring (no overshoot, so the rows never bounce past their places) that a second
    /// press turns round from where it is, keeping its speed. `stackFoldResponse` is the spring's
    /// response; the rows of a closed stack stop being drawn `stackFoldSettle` after the last
    /// press, once the spring has come to rest.
    static let stackFoldResponse: Double = 0.25
    static let stackFoldSettle: Double = 0.6

    /// Where a curve is at time fraction `t` (0…1): the eased progress 0…1. Used by the checks
    /// to prove each curve starts at 0, ends at 1 and never overshoots.
    static func progress(_ c: Curve, at t: Double) -> Double {
        let t = min(max(t, 0), 1)
        // Solve x(s) = t for the bezier parameter s (Newton, then bisection), return y(s).
        func bez(_ a: Double, _ b: Double, _ s: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        var lo = 0.0, hi = 1.0, s = t
        for _ in 0..<40 {
            let x = bez(c.c0x, c.c1x, s)
            if abs(x - t) < 1e-7 { break }
            if x < t { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return bez(c.c0y, c.c1y, s)
    }
}

/// R MOTION (Settings › General › Self-Test, and tools/motion/check.sh on Linux): the timing
/// table's rules.
enum MotionSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        for k in MotionSpec.Kind.allCases {
            let d = MotionSpec.duration(k)
            if !(d >= 0.08 && d <= 0.25) { f.append("Motion: \(k.rawValue) lasts \(d) s (keep 0.08…0.25 s: seen, never in the way)") }
            for reduced in [false, true] {
                let c = MotionSpec.curve(k, reduced: reduced)
                var last = -1.0
                for i in 0...50 {
                    let y = MotionSpec.progress(c, at: Double(i) / 50)
                    if y < -1e-6 || y > 1 + 1e-6 { f.append("Motion: \(k.rawValue) overshoots (\(y))"); break }
                    if y < last - 1e-6 { f.append("Motion: \(k.rawValue) runs backwards"); break }
                    last = y
                }
                if abs(MotionSpec.progress(c, at: 0)) > 1e-6 || abs(MotionSpec.progress(c, at: 1) - 1) > 1e-6 {
                    f.append("Motion: \(k.rawValue) must start at 0 and end at 1")
                }
            }
            if MotionSpec.curve(k, reduced: true).duration != MotionSpec.reducedDuration {
                f.append("Motion: Reduce Motion must be one short fade for \(k.rawValue)")
            }
        }
        // Decelerating: most of the way there in the first half (snappy to open, soft to land).
        if MotionSpec.progress(MotionSpec.curve(.panel, reduced: false), at: 0.5) < 0.8 {
            f.append("Motion: panels must settle (≥ 80 % of the way at half time)")
        }
        // The first frame must not look like a teleport. The remaining visible
        // frames still approach the target promptly at both 60 and 120 Hz.
        for k in MotionSpec.Kind.allCases {
            let c = MotionSpec.curve(k, reduced: false)
            if MotionSpec.progress(c, at: 0.10) > 0.25 { f.append("Motion: \(k.rawValue) jumps at startup") }
            if MotionSpec.progress(c, at: 0.75) < 0.92 { f.append("Motion: \(k.rawValue) settles too late") }
        }
        if !(MotionSpec.panelSlide <= 28 && MotionSpec.dockSlide <= 28 && MotionSpec.pageSlide <= 24 && MotionSpec.hudRise <= 12) {
            f.append("Motion: bounded travel for large surfaces and anchored HUDs")
        }
        // Smaller things move faster than bigger ones.
        if !(MotionSpec.duration(.submenu) <= MotionSpec.duration(.menu)
             && MotionSpec.duration(.menu) < MotionSpec.duration(.folder)
             && MotionSpec.duration(.folder) <= MotionSpec.duration(.window)
             && MotionSpec.duration(.window) <= MotionSpec.duration(.panel)) {
            f.append("Motion: menus faster than folders, folders no slower than windows, windows no slower than panels")
        }
        if !(MotionSpec.windowSink < MotionSpec.windowRise && MotionSpec.cardRise > MotionSpec.windowRise) {
            f.append("Motion: a window sinks less than it rises; a modal card travels further than a window")
        }
        if !(MotionSpec.folderSpill > 0 && MotionSpec.folderSpill <= 12) { f.append("Motion: folder spill must cover the plates' shadows and no more") }
        // A critically damped spring is 99.9 % of the way after about 1.5 × its response.
        if !(MotionSpec.stackFoldResponse >= 0.08 && MotionSpec.stackFoldResponse <= 0.25) {
            f.append("Motion: the stack fold's spring response must stay 0.08…0.25 s")
        }
        if !(MotionSpec.stackFoldSettle >= MotionSpec.stackFoldResponse * 2 && MotionSpec.stackFoldSettle <= 0.8) {
            f.append("Motion: a closed stack's rows must stay drawn until its spring has settled, and no longer than 0.8 s")
        }
        // Closes are quicker than opens, keyboard moves quicker than touched ones, never too quick to see.
        for k in MotionSpec.Kind.allCases {
            let open = MotionSpec.curve(k, reduced: false).duration
            let close = MotionSpec.curve(k, reduced: false, closing: true).duration
            let key = MotionSpec.curve(k, reduced: false, fromKey: true).duration
            let keyClose = MotionSpec.curve(k, reduced: false, closing: true, fromKey: true).duration
            if !(close < open) { f.append("Motion: \(k.rawValue) must close quicker than it opens") }
            if !(key < open) { f.append("Motion: \(k.rawValue) from a key must be quicker than from a touch") }
            if min(close, key, keyClose) < MotionSpec.shortest - 1e-9 { f.append("Motion: \(k.rawValue) shorter than \(MotionSpec.shortest) s") }
            for reduced in [false, true] {
                for closing in [false, true] {
                    for fromKey in [false, true] {
                        let variant = MotionSpec.curve(k, reduced: reduced, closing: closing, fromKey: fromKey)
                        for hz in [60.0, 120.0] {
                            let frames = Int(ceil(variant.duration * hz))
                            var previous = 0.0
                            for frame in 1...max(1, frames) {
                                let t = min(1, Double(frame) / (variant.duration * hz))
                                let next = MotionSpec.progress(variant, at: t)
                                if next + 1e-6 < previous || next > 1 + 1e-6 {
                                    f.append("Motion: \(k.rawValue) is not monotonic at \(Int(hz)) Hz")
                                }
                                previous = next
                            }
                            if abs(previous - 1) > 1e-6 { f.append("Motion: \(k.rawValue) does not reach its target") }
                        }
                    }
                }
            }
            if MotionSpec.curve(k, reduced: true, closing: true, fromKey: true).duration != MotionSpec.reducedDuration {
                f.append("Motion: Reduce Motion stays one short fade for \(k.rawValue), opening or closing, key or touch")
            }
        }
        return f
    }
}

/// The SwiftUI side: animations and transitions built from `MotionSpec`.
enum Motion {
    static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

    static func animation(_ k: MotionSpec.Kind, closing: Bool = false) -> Animation {
        let c = MotionSpec.curve(k, reduced: reduced, closing: closing, fromKey: fromKey)
        return .timingCurve(c.c0x, c.c0y, c.c1x, c.c1y, duration: c.duration)
    }

    /// A track stack's subtracks dropping down from behind the main or sliding back up
    /// (UI/StackFoldViews.swift). Reduce Motion: the same short fade as every other move.
    static var stackFold: Animation {
        if reduced { return .easeInOut(duration: MotionSpec.reducedDuration) }
        return .spring(response: MotionSpec.stackFoldResponse, dampingFraction: 1)
    }

    /// A change made with `stackFold`: the one move the Tracks area's rows let through (while a
    /// stack is moving, so nothing else in the rows ever animates).
    static func isStackFold(_ t: Transaction) -> Bool {
        guard let a = t.animation, StackFoldBox.moving else { return false }
        return a == stackFold
    }

    static func duration(_ k: MotionSpec.Kind, closing: Bool = false) -> Double {
        MotionSpec.curve(k, reduced: reduced, closing: closing, fromKey: fromKey).duration
    }

    /// When the last hardware-keyboard shortcut ran (UI/KeyHost.swift). The change it makes is
    /// drawn within a frame, so a move picked within `keyWindow` of it is the key's.
    private static var keyPressedAt: CFTimeInterval = -1
    private static let keyWindow: CFTimeInterval = 0.05
    static func markKeyPress() { keyPressedAt = CACurrentMediaTime() }
    static var fromKey: Bool { keyPressedAt >= 0 && CACurrentMediaTime() - keyPressedAt < keyWindow }


    /// Crossfade the two pages concurrently in the clipped Library/Inspector slot.
    /// No dead frames or delayed arrival when switching tabs repeatedly.
    static var slotSwapOut: Animation { animation(.page, closing: true) }
    static var slotSwapIn: Animation { animation(.page) }
    static var slotSwapDuration: Double { max(duration(.page, closing: true), duration(.page)) }

    /// Makes a change with a kind's move: a folder opening, a page pushed, a panel shown.
    @discardableResult
    static func run<R>(_ k: MotionSpec.Kind, _ body: () throws -> R) rethrows -> R {
        ScrollMotion.animated(seconds: duration(k), kind: k.rawValue)
        return try withAnimation(animation(k), body)
    }

    /// Same motion, with a shorter close and a matching diagnostic duration.
    @discardableResult
    static func run<R>(_ k: MotionSpec.Kind, closing: Bool, _ body: () throws -> R) rethrows -> R {
        ScrollMotion.animated(seconds: duration(k, closing: closing), kind: k.rawValue)
        return try withAnimation(animation(k, closing: closing), body)
    }
}

extension View {
    /// The kind's animation for changes of `value`, also counted as a window opening or
    /// closing (Settings › General › Smoothness), for as long as it runs.
    func motion<V: Equatable>(_ k: MotionSpec.Kind, value: V) -> some View {
        animation(Motion.animation(k), value: value)
            .onChange(of: value) { _ in ScrollMotion.animated(seconds: Motion.duration(k), kind: k.rawValue) }
    }

    /// Count the concurrent Library/Inspector replacement as one bounded page move.
    func slotSwapMotion<V: Equatable>(value: V) -> some View {
        animation(Motion.animation(.page), value: value)
            .onChange(of: value) { _ in ScrollMotion.animated(seconds: Motion.slotSwapDuration, kind: MotionSpec.Kind.panel.rawValue) }
    }

    /// The same for something that opens and closes: `open` is true while it is shown. The
    /// close runs quicker than the open (`MotionSpec.closeShare`).
    func motion(_ k: MotionSpec.Kind, open: Bool) -> some View {
        animation(Motion.animation(k, closing: !open), value: open)
            .onChange(of: open) { now in ScrollMotion.animated(seconds: Motion.duration(k, closing: !now), kind: k.rawValue) }
    }
}

extension AnyTransition {
    /// A side panel: slides in from (and back out to) `edge`.
    static func panel(from edge: Edge) -> AnyTransition {
        directionalReveal(edge, distance: MotionSpec.panelSlide)
    }

    /// The short, bounded transform is composited with the layout's own animation.
    /// A large display does not send a 500-point panel racing across the workspace.
    static func directionalReveal(_ edge: Edge, distance: Double) -> AnyTransition {
        if Motion.reduced { return .opacity }
        switch edge {
        case .leading: return .offset(x: -distance).combined(with: .opacity)
        case .trailing: return .offset(x: distance).combined(with: .opacity)
        case .top: return .offset(y: -distance).combined(with: .opacity)
        case .bottom: return .offset(y: distance).combined(with: .opacity)
        @unknown default: return .opacity
        }
    }

    /// A clipped, concurrent crossfade inside the Library/Inspector slot. The incoming
    /// page arrives gently while the old one leaves; rapid reversal does not queue a delay.
    /// Smoothness counts the full swap: `.slotSwapMotion(value:)` on the slot.
    static var slotPage: AnyTransition {
        if Motion.reduced { return .opacity }
        return .asymmetric(
            insertion: directionalReveal(.leading, distance: MotionSpec.pageSlide).animation(Motion.slotSwapIn),
            removal: .opacity.animation(Motion.slotSwapOut))
    }

    /// The dock appears with a bounded reveal and leaves downwards. Keep its
    /// full-travel removal: Quick Track's swipe derives release speed from its height.
    static var dockWindow: AnyTransition {
        if Motion.reduced { return .opacity }
        return .asymmetric(insertion: directionalReveal(.bottom, distance: MotionSpec.dockSlide),
                           removal: .move(edge: .bottom).combined(with: .opacity))
    }

    /// A floating window: rises into place from a little below, sinks away on close.
    static var floatingWindow: AnyTransition {
        if Motion.reduced { return .opacity }
        // Offset and fade only: the windows are placed with .position (they fill their layer),
        // so a scale would pull them toward the layer's middle.
        return .asymmetric(
            insertion: .offset(y: MotionSpec.windowRise).combined(with: .opacity),
            removal: .offset(y: MotionSpec.windowSink).combined(with: .opacity))
    }

    /// A pop-up window (plug-in, FX rack, Step Sequencer, Strum & Expression): rises into place
    /// on open; on close or hide (E, Shift-V) slides off to its side of the screen.
    static func popUpWindow(edge: Edge) -> AnyTransition {
        .asymmetric(insertion: .floatingWindow,
                    removal: directionalReveal(edge, distance: MotionSpec.windowSink))
    }

    /// A modal card on its scrim: the scrim fades, the card slides up (and down on close).
    /// The card reads the phase through `ModalCardLift` (`.modalCardLift()`).
    static var modalCard: AnyTransition {
        .modifier(active: ModalPhase(hidden: 1), identity: ModalPhase(hidden: 0))
    }

    /// A page opened from a list: in from the right, back out to the right.
    static var pageForward: AnyTransition {
        directionalReveal(.trailing, distance: MotionSpec.pageSlide)
    }

    /// The list the page was opened from: out to the left, back in from the left.
    static var pageBack: AnyTransition {
        directionalReveal(.leading, distance: MotionSpec.pageSlide)
    }

    /// A pane picked beside its list (Settings' sidebar, a tab): the new pane slides in a
    /// little from the right as the old one fades.
    static var paneSwap: AnyTransition {
        if Motion.reduced { return .opacity }
        return .asymmetric(insertion: .offset(x: MotionSpec.paneSlide).combined(with: .opacity), removal: .opacity)
    }

    /// A page that replaces another in place (a folder opened inside a folder, ‹ back): the
    /// new page slides in from the right going deeper, from the left going back, while the
    /// old one fades under it.
    static func pageSwap(deeper: Bool) -> AnyTransition {
        .asymmetric(insertion: deeper ? .pageForward : .pageBack, removal: .opacity)
    }

    /// A folder's contents: drop down from under the header, slide back up into it.
    static var folderDrop: AnyTransition {
        Motion.reduced ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    /// A menu panel: drops from its anchor (rises when it opens upwards).
    static func menuDrop(below: Bool) -> AnyTransition {
        if Motion.reduced { return .opacity }
        return directionalReveal(below ? .top : .bottom, distance: MotionSpec.menuDrop)
    }

    /// An anchored HUD's entrance moves only the card; the graph and hit geometry
    /// stay fixed. Keep live detector values out of animation triggers.
    static var hudReveal: AnyTransition {
        directionalReveal(.bottom, distance: MotionSpec.hudRise)
    }

    /// A cascading submenu: slides out of its parent's side.
    static func submenu(fromLeft: Bool) -> AnyTransition {
        if Motion.reduced { return .opacity }
        return .offset(x: fromLeft ? -MotionSpec.submenuSlide : MotionSpec.submenuSlide).combined(with: .opacity)
    }
}

// MARK: Modal phase

private struct ModalLiftKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// 0 = a modal card fully shown, 1 = fully hidden (mid-transition values in between).
    var modalLift: CGFloat {
        get { self[ModalLiftKey.self] }
        set { self[ModalLiftKey.self] = newValue }
    }
}

/// Carries the transition's progress down to the scrim and card (animatable, so they get
/// every in-between value while the card slides).
struct ModalPhase: ViewModifier, Animatable {
    var hidden: CGFloat
    var animatableData: CGFloat {
        get { hidden }
        set { hidden = newValue }
    }
    func body(content: Content) -> some View {
        content.environment(\.modalLift, hidden)
    }
}

/// The scrim: fades with the phase.
struct ModalScrimFade: ViewModifier {
    @Environment(\.modalLift) private var lift
    func body(content: Content) -> some View { content.opacity(Double(1 - lift)) }
}

/// The card: slides up from below and fades in with the phase.
struct ModalCardLift: ViewModifier {
    @Environment(\.modalLift) private var lift
    func body(content: Content) -> some View {
        let rise = Motion.reduced ? 0 : CGFloat(MotionSpec.cardRise) * lift
        content
            .offset(y: rise)
            .opacity(Double(min(1, max(0, 1 - lift))))
    }
}

extension View {
    func modalScrimFade() -> some View { modifier(ModalScrimFade()) }
    func modalCardLift() -> some View { modifier(ModalCardLift()) }
}

// MARK: Folders

/// A folder's contents: dropped down while `open`, slid back up while closed. Toggle `open`
/// inside `Motion.run(.folder)` so the rows below glide with it. It draws inside its own box,
/// plus a little room at the sides and bottom for the soft plates' shadows; the top edge is
/// exact, so the contents come out from under the header and never draw over it. Closed, it is
/// 0 pt tall and draws nothing.
struct DropDown<Content: View>: View {
    let open: Bool
    var alignment: HorizontalAlignment = .center
    @ViewBuilder let content: () -> Content

    var body: some View {
        let spill = CGFloat(MotionSpec.folderSpill)
        VStack(alignment: alignment, spacing: 0) {
            if open {
                content().transition(.folderDrop)
            }
        }
        // A plain rectangular clip (the layer's own bounds, never a mask drawn again offscreen
        // every frame a strip scrolls), reaching `spill` past the sides and bottom.
        .padding([.horizontal, .bottom], spill)
        .clipped()
        .padding([.horizontal, .bottom], -spill)
        // Touches follow the clip too: rows still sliding in never take a tap meant for the
        // rows below.
        .contentShape(Rectangle())
    }
}

/// The open / closed chevron of a folder header: points right closed, turns down open.
struct FolderChevron: View {
    let open: Bool
    var size: CGFloat = 13
    var color: Color = Hardware.textSecondary

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .rotationEffect(.degrees(open ? 90 : 0))
            .accessibilityHidden(true)
    }
}
