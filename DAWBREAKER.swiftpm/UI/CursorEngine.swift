// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Intelligent Cursor: the engine
//
// Views under the trackpad / mouse pointer claim a shape for what a press there will do
// (Model/CursorRules.swift has the rules, Model/CursorGlyphs.swift the shapes). The engine keeps
// one claim per view, picks the one on top, and tells ToolCursor (UI/ToolCursor.swift, the one
// UIPointerInteraction on the window) only when the shape shown changes.
//
// Cost: main thread only, never the audio thread. Claims change on hover events, not per frame;
// a claim that doesn't change does nothing; the pointer is invalidated only when the shape it
// shows changes. Plain controls (knobs, faders, borders) use enter / exit only (`onHover`); the
// editors reuse the hit tests their drags already run. Nothing is published, so a pointer move
// never redraws a view, except a hovered audio clip's fade handles, which redraw that one clip
// when the zone under the pointer changes.

final class CursorEngine {
    static let shared = CursorEngine()

    private(set) var options = CursorOptions()
    /// Rule 1: a press holds its shape (ToolCursor.pressBegan / pressEnded).
    var latch = CursorLatch()
    private var claims: [String: CursorClaim] = [:]
    /// How to work a claim out again when only a key or the tool changed (no pointer move).
    private var again: [String: () -> CursorKind] = [:]
    /// Claims on their way out (CursorGrace).
    private var leaving: [String: DispatchWorkItem] = [:]
    /// The views that report on every pointer move: when each last did (CursorFreshness).
    private var stamps: [String: CursorFreshness.Stamp] = [:]
    /// Pointer moves seen on the window (ToolCursor's hover watcher), and where the last one was.
    private var moveSerial = 0
    private var pointerAt: CGPoint? = nil
    /// The clip action shown last and on which clip: a trackpad press on that clip reads the
    /// same zone (ClipPointerRule's sticky margin), so the edit is the one the pointer showed.
    private(set) var clipHover: (id: UUID, action: ClipAction)? = nil

    private init() { options = CursorEngine.read() }

    private static func read() -> CursorOptions {
        let a = AppSettings.shared
        return CursorOptions(mode: a.cursorMode, style: a.cursorStyle,
                             transitions: a.cursorTransitions, contextual: a.contextualToolSwitching)
    }

    /// A setting changed (Settings › View › Cursor).
    func reload() {
        options = CursorEngine.read()
        latch.release()
        ToolCursor.refresh()
    }

    /// Nothing to work out now: the mixer is scrolling (a trackpad scroll
    /// slides the strips under a resting pointer; their hovers are let pass untouched so the
    /// scroll costs what it did before; the next pointer move after it settles shows the shape).
    /// Other scrolls (Follow during playback included) keep the shapes live.
    var quiet: Bool {
        guard ScrollMotion.movingArea(now: ProcessInfo.processInfo.systemUptime) == .mixer else { return false }
        return CursorRoutingRule.quiet(mixerMoving: true, overMixer: ToolCursor.shared.isPointerOverMixer)
    }

    /// The view `source` is under the pointer and asks for `claim`. `live`: the view reports on
    /// every pointer move over it, so its claim lasts only while it keeps reporting.
    func claim(_ source: String, _ claim: CursorClaim, again: (() -> CursorKind)? = nil, live: Bool = false) {
        guard !quiet else { return }
        // Another view claiming means the pointer has left the ones on their way out.
        if !leaving.isEmpty { flushLeaving(except: source) }
        self.again[source] = again
        if live { stamps[source] = CursorFreshness.Stamp(serial: moveSerial, x: pointerAt.map { Double($0.x) }, y: pointerAt.map { Double($0.y) }) }
        guard claims[source] != claim else { return }
        claims[source] = claim
        changed()
    }

    /// At most one look at the pointer per run-loop turn, however many claims came in.
    private var changePending = false
    private func changed() {
        guard !changePending else { return }
        changePending = true
        DispatchQueue.main.async { [weak self] in
            self?.changePending = false
            ToolCursor.shared.claimsChanged()
        }
    }

    /// The pointer left `source`: its claim goes a moment later unless another view claims first.
    func leave(_ source: String) {
        if let w = leaving[source] { w.cancel() }
        guard claims[source] != nil else { leaving[source] = nil; again[source] = nil; return }
        let w = DispatchWorkItem { [weak self] in self?.drop(source) }
        leaving[source] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + CursorGrace.seconds, execute: w)
    }

    /// A real geometry-based exit has no ambiguity: never keep a clip glyph over empty space.
    func leaveImmediately(_ source: String) {
        leaving[source]?.cancel()
        drop(source)
    }

    /// Window hover ended or touch input took over. Clear old tool and control claims so
    /// entering the next window cannot retain a trim or rotary from an abandoned view.
    func pointerDeparted() {
        for item in leaving.values { item.cancel() }
        leaving.removeAll()
        claims.removeAll()
        again.removeAll()
        stamps.removeAll()
        pointerAt = nil
        clipHover = nil
        latch.release()
        changed()
    }

    private func drop(_ source: String) {
        leaving[source] = nil
        again[source] = nil
        stamps[source] = nil
        if claims.removeValue(forKey: source) != nil { changed() }
    }

    private func flushLeaving(except keep: String) {
        for (k, w) in leaving {
            w.cancel()
            if k != keep { claims[k] = nil; again[k] = nil; stamps[k] = nil }
        }
        leaving.removeAll(keepingCapacity: true)
    }

    /// The pointer moved over the window with nothing pressed (ToolCursor's hover watcher): a
    /// press whose lift went unseen lets its shape go, and a live view that has stopped reporting
    /// while the pointer moved on loses its claim (CursorFreshness). A handful of entries at most.
    func pointerMoved(to p: CGPoint) {
        moveSerial &+= 1
        pointerAt = p
        var gone = latch.hovered(pressed: PressDown.isDown)
        if !stamps.isEmpty {
            let x = Double(p.x), y = Double(p.y)
            for (k, s) in stamps where CursorFreshness.isStale(s, serial: moveSerial, x: x, y: y) {
                leaving[k]?.cancel()
                leaving[k] = nil
                stamps[k] = nil
                again[k] = nil
                if claims.removeValue(forKey: k) != nil { gone = true }
            }
        }
        if gone { changed() }
    }

    /// The tool or a modifier key changed: every claim that depends on them is worked out again.
    func reresolve() {
        for (k, f) in again where claims[k] != nil { claims[k]?.kind = f() }
    }

    /// The top contextual cursor AND its interaction level. Command must know
    /// whether this was an editor clip/note or an independent control, so its
    /// momentary tool replaces only editor actions (never a knob/window handle).
    func pickClaim(at p: CGPoint?) -> CursorClaim? {
        guard !claims.isEmpty else { return nil }
        let covering = p.map { GestureShields.covering($0) } ?? []
        return CursorPick.winningClaim(claims, covering: covering)
    }

    /// How many views claim the pointer now (the ⌘ Key Readout).
    var claimCount: Int { claims.count }

    /// Existing callers that only need the pointer shape.
    func pick(at p: CGPoint?) -> CursorKind? { pickClaim(at: p)?.kind }

    func setClipHover(_ id: UUID, _ action: ClipAction) { clipHover = (id, action) }
    func clearClipHover(_ id: UUID) { if clipHover?.id == id { clipHover = nil } }

    /// The action shown last on clip `id`, for a trackpad / mouse press on it (nil for a finger
    /// or Pencil: they never saw a pointer shape).
    func stickyClip(_ id: UUID) -> ClipAction? {
        guard PressDown.kind == .pointer, let h = clipHover, h.id == id else { return nil }
        return h.action
    }
}

// MARK: - Plain controls

/// A fixed shape over a control (a knob, fader, slider, border, window edge): enter / exit only.
/// Mixer controls use the same hover zones as the rest of the app. Claims change only on
/// enter/exit; scrolling still suppresses hover work through `CursorEngine.quiet`.
private struct CursorZoneModifier: ViewModifier {
    let kind: CursorKind
    let level: Int
    @Environment(\.gestureShieldLayer) private var layer
    /// This view's name in the claims, made on its first hover (nothing is built per redraw).
    @State private var source: String? = nil

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside {
                    let s = source ?? "zone." + UUID().uuidString
                    if source == nil { source = s }
                    CursorEngine.shared.claim(s, CursorClaim(kind: kind, level: level, layer: layer))
                } else if let s = source {
                    CursorEngine.shared.leave(s)
                }
            }
            .onDisappear { if let s = source { CursorEngine.shared.leave(s) } }
    }
}

extension View {
    /// With a trackpad or mouse over this view, the pointer takes `kind`'s shape (Intelligent Cursor).
    func cursorZone(_ kind: CursorKind, level: Int = CursorLevel.control) -> some View {
        modifier(CursorZoneModifier(kind: kind, level: level))
    }
}

// MARK: - Native editor routing
//
// One real window hover watcher supplies the point. SwiftUI's nested .onContinuousHover
// recognizers do not reliably cooperate with a descendant UIPointerInteraction on iPadOS.
// Each existing editing surface marks its bounds, and its visible clip/lane marks the very
// same geometry as its drag. These markers accept no touches, own no recognizers and do no
// polling. Only actual pointer movement (or a changed modifier) queries the visible surface.
// The mixer installs none of these markers; its scroll/rest fast path stays unchanged.
final class CursorEditorRouter {
    static let shared = CursorEditorRouter()
    private final class WeakProbe {
        weak var view: CursorEditorProbe.Mark?
        init(_ view: CursorEditorProbe.Mark) { self.view = view }
    }
    private var scopes: [UUID: WeakProbe] = [:]
    private var probes: [UUID: WeakProbe] = [:]
    private weak var active: CursorEditorProbe.Mark?

    func add(_ view: CursorEditorProbe.Mark) {
        if view.isScope { scopes[view.id] = WeakProbe(view) }
        else { probes[view.id] = WeakProbe(view) }
    }
    func remove(_ view: CursorEditorProbe.Mark) {
        scopes[view.id] = nil
        probes[view.id] = nil
        if active === view { active = nil; view.hover?(.ended) }
    }

    func clear() {
        let old = active
        active = nil
        old?.hover?(.ended)
    }

    /// Returns the owning lanes (not keyboard, toolbar, mixer, or window over the lanes).
    /// Do not resolve actions while pressed: the press owns its already latched shape.
    func route(_ point: CGPoint, in window: UIWindow, overMixer: Bool, pressed: Bool) -> ToolWindow? {
        if overMixer { if !pressed { clear() }; return nil }
        let covering = GestureShields.covering(point)
        // Surface marks are few (at most three); RollGestures.covers also checks
        // clipped ancestors, dock fences and UIKit-presented popovers/sheets.
        let scope = scopes.values.compactMap(\.view).first { v in
            guard v.isScope, v.window === window,
                  GestureShieldRule.answers(layer: v.layerID, covering: covering) else { return false }
            return RollGestures.covers(v, v.convert(point, from: window), except: v.layerID)
        }
        guard let scope else { if !pressed { clear() }; return nil }
        guard !pressed else { return scope.toolWindow }
        let hits = probes.values.compactMap(\.view).filter { v in
            guard !v.isScope, v.window === window, v.toolWindow == scope.toolWindow,
                  GestureShieldRule.answers(layer: v.layerID, covering: covering) else { return false }
            return v.contains(point, in: window)
        }
        let best = CursorRoutingRule.target(hits.map(\.target), in: scope.toolWindow, covering: covering)
        let next = hits.first { $0.id == best?.id }
        if active !== next { clear(); active = next }
        if let next { next.hover?(.active(next.convert(point, from: window))) }
        return scope.toolWindow
    }
}

struct CursorEditorProbe: UIViewRepresentable {
    let toolWindow: ToolWindow
    let level: Int
    let order: Double
    let tie: Int
    let hover: ((HoverPhase) -> Void)?
    @Environment(\.gestureShieldLayer) private var layerID

    func makeUIView(context: Context) -> Mark {
        let v = Mark()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        assign(v)
        return v
    }
    func updateUIView(_ v: Mark, context: Context) { assign(v) }
    private func assign(_ v: Mark) {
        v.toolWindow = toolWindow
        v.level = level
        v.order = order
        v.tie = tie
        v.layerID = layerID
        v.hover = hover
    }
    static func dismantleUIView(_ v: Mark, coordinator: ()) { CursorEditorRouter.shared.remove(v) }

    final class Mark: UIView {
        let id = UUID()
        var toolWindow: ToolWindow = .tracks
        var level = 0
        var order = 0.0
        var tie = 0
        var layerID: UUID?
        var hover: ((HoverPhase) -> Void)?
        var isScope: Bool { hover == nil }
        var target: CursorRoutingRule.Target { .init(id: id, window: toolWindow, level: level, order: order, tie: tie, layer: layerID) }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { CursorEditorRouter.shared.add(self) }
            else { CursorEditorRouter.shared.remove(self) }
        }
        /// The region marker may move or be clipped during a scroll/zoom, so use the
        /// live UIKit bounds rather than retaining an old geometry snapshot.
        func contains(_ p: CGPoint, in window: UIWindow) -> Bool {
            guard !isHidden, alpha > 0.01, bounds.contains(convert(p, from: window)) else { return false }
            var ancestor = superview
            while let a = ancestor, a !== window {
                if a.isHidden || a.alpha <= 0.01 || (a.clipsToBounds && !a.bounds.contains(a.convert(p, from: window))) { return false }
                ancestor = a.superview
            }
            return true
        }
    }
}

extension View {
    /// Bounds of the actual editable lanes, independent of parent hover recognition.
    func cursorEditorSurface(_ window: ToolWindow) -> some View {
        background(CursorEditorProbe(toolWindow: window, level: 0, order: 0, tie: 0, hover: nil).allowsHitTesting(false))
    }

    /// A visible editor object/lane, with hover and edit using exactly the same hit resolver.
    func cursorEditorTarget(_ window: ToolWindow, level: Int = CursorLevel.surface, order: Double = 0, tie: Int = 0,
                            hover: @escaping (HoverPhase) -> Void) -> some View {
        background(CursorEditorProbe(toolWindow: window, level: level, order: order, tie: tie, hover: hover).allowsHitTesting(false))
    }
}
