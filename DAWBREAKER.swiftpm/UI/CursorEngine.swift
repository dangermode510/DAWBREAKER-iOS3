// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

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
// editors re-use the hit tests their drags already run. Nothing is published, so a pointer move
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
    /// The clip action shown last and on which clip: a trackpad press on that clip reads the
    /// same zone (ClipPointerRule's sticky margin), so the edit is the one the pointer showed.
    private(set) var clipHover: (id: UUID, action: ClipAction)? = nil

    private init() { options = CursorEngine.read() }

    private static func read() -> CursorOptions {
        let a = AppSettings.shared
        return CursorOptions(enabled: a.intelligentCursor, style: a.cursorStyle,
                             transitions: a.cursorTransitions, contextual: a.contextualToolSwitching)
    }

    /// A setting changed (Settings › View › Intelligent Cursor).
    func reload() {
        options = CursorEngine.read()
        if !options.enabled { claims.removeAll(); again.removeAll(); clipHover = nil; latch.release() }
        ToolCursor.refresh()
    }

    /// Nothing to work out now: the cursor is off, or the mixer is scrolling (a trackpad scroll
    /// slides the strips under a resting pointer; their hovers are let pass untouched so the
    /// scroll costs what it did before; the next pointer move after it settles shows the shape).
    /// Other scrolls (Follow during playback included) keep the shapes live.
    var quiet: Bool {
        !options.enabled || ScrollMotion.movingArea(now: ProcessInfo.processInfo.systemUptime) == .mixer
    }

    /// The view `source` is under the pointer and asks for `claim`.
    func claim(_ source: String, _ claim: CursorClaim, again: (() -> CursorKind)? = nil) {
        guard !quiet else { return }
        // Another view claiming means the pointer has left the ones on their way out.
        if !leaving.isEmpty { flushLeaving(except: source) }
        self.again[source] = again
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

    private func drop(_ source: String) {
        leaving[source] = nil
        again[source] = nil
        if claims.removeValue(forKey: source) != nil { changed() }
    }

    private func flushLeaving(except keep: String) {
        for (k, w) in leaving {
            w.cancel()
            if k != keep { claims[k] = nil; again[k] = nil }
        }
        leaving.removeAll(keepingCapacity: true)
    }

    /// The tool or a modifier key changed: every claim that depends on them is worked out again.
    func reresolve() {
        for (k, f) in again where claims[k] != nil { claims[k]?.kind = f() }
    }

    /// The claim on top at `p` (window points; nil = unknown, every claim answers).
    func pick(at p: CGPoint?) -> CursorKind? {
        guard !claims.isEmpty else { return nil }
        let covering = p.map { GestureShields.covering($0) } ?? []
        return CursorPick.choose(claims, covering: covering)
    }

    func setClipHover(_ id: UUID, _ action: ClipAction) { clipHover = (id, action) }

    /// The action shown last on clip `id`, for a trackpad / mouse press on it (nil for a finger
    /// or Pencil: they never saw a pointer shape).
    func stickyClip(_ id: UUID) -> ClipAction? {
        guard PressDown.kind == .pointer, let h = clipHover, h.id == id else { return nil }
        return h.action
    }
}

// MARK: - Plain controls

/// A fixed shape over a control (a knob, fader, slider, border, window edge): enter / exit only.
/// Inside the mixer and the Fader window (`\.cursorZonesMixer`) nothing takes a zone, faders
/// included: the mixer keeps the system arrow and runs no pointer code at all, so playing tracks
/// with plug-ins and scrolling strips cost exactly what they did before the Intelligent Cursor.
private struct CursorZoneModifier: ViewModifier {
    let kind: CursorKind
    let level: Int
    @Environment(\.gestureShieldLayer) private var layer
    @Environment(\.cursorZonesMixer) private var mixer
    /// This view's name in the claims, made on its first hover (nothing is built per redraw).
    @State private var source: String? = nil

    @ViewBuilder func body(content: Content) -> some View {
        if mixer {
            content
        } else {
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
}

private struct CursorZonesMixerKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set on the mixer and the Fader window: nothing inside takes an Intelligent Cursor zone.
    var cursorZonesMixer: Bool {
        get { self[CursorZonesMixerKey.self] }
        set { self[CursorZonesMixerKey.self] = newValue }
    }
}

extension View {
    /// With a trackpad or mouse over this view, the pointer takes `kind`'s shape (Intelligent Cursor).
    func cursorZone(_ kind: CursorKind, level: Int = CursorLevel.control) -> some View {
        modifier(CursorZoneModifier(kind: kind, level: level))
    }
}
