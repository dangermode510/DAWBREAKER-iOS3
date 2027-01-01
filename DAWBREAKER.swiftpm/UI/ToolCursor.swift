// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import GameController
import QuartzCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - The pointer takes the tool's shape (trackpad / mouse)
//
// The ⌥ pie's pick is the ⌘ tool: while ⌘ is held over that window the iPadOS pointer turns
// into the tool (the two-finger touch pie's pick stays on as the pointer, Session.setTool): crosshair for
// the Marquee, a pencil, scissors, a stacked chord for Stamp, a fade ramp, a loop arrow, a stretch arrow, a plus for Copy.
// The Pointer tool keeps the system pointer.
//
// The existing action resolver remains the single source of truth. A single reusable
// window CALayer draws the editor glyph independently of native style callbacks.
// A native interaction on the hovered UIView asks iPadOS to hide its arrow while
// that glyph is visible. The mixer uses native pointer styles for its controls. No touch overlay,
// display link, timer, SwiftUI redraw loop or audio-thread work.

final class ToolCursor: NSObject, UIPointerInteractionDelegate {
    static let shared = ToolCursor()

    private weak var session: Session?
    private weak var interaction: UIPointerInteraction?
    private weak var window: UIWindow?
    private var editorGlyph: CAShapeLayer?
    private var editorInteraction: UIPointerInteraction?
    private weak var editorHost: UIView?
    private var renderedID: String?
    private var renderedPoint: CGPoint?
    private var lastHostPoint: CGPoint?
    private var routingEpoch = 0
    private weak var pressWatcher: PressWatcher?
    private weak var pressDown: PressDownTracker?
    private weak var moveWatcher: PointerMoveWatcher?
    private var inputRecoveryTokens: [NSObjectProtocol] = []

    override init() {
        super.init()
        // Control Center (including Screen Recording), an incoming call, or a
        // capture start can interrupt UIKit touches before SwiftUI's knob drag
        // gets its final onEnded. A stopped window-wide PressDownTracker then
        // makes every knob reject its next drag while Button taps still work.
        let center = NotificationCenter.default
        inputRecoveryTokens = [
            center.addObserver(forName: UIApplication.willResignActiveNotification,
                               object: nil, queue: .main) { [weak self] _ in
                self?.pressDown?.clearForInterruption()
                self?.pointerDeparted()
                FloatingNavVisibility.shared.clearKeys()
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                               object: nil, queue: .main) { [weak self] _ in
                self?.restorePressTracking()
            },
            // Covers capture state changes that don't trigger a complete
            // application foreground cycle (e.g. recording started in-place).
            center.addObserver(forName: UIScreen.capturedDidChangeNotification,
                               object: nil, queue: .main) { [weak self] _ in
                self?.restorePressTracking()
            }
        ]
    }

    deinit { inputRecoveryTokens.forEach { NotificationCenter.default.removeObserver($0) } }

    /// Restore the global press gate after iPadOS interrupts the active window.
    /// Rebuild only the touch observer; don't discard intelligent pointer hover,
    /// keyboard modifiers, existing mixer windows, or a running audio engine.
    private func restorePressTracking() {
        guard let window else { return }
        pressDown?.clearForInterruption()
        if let previous = pressDown, previous.view === window {
            window.removeGestureRecognizer(previous)
        }
        let next = PressDownTracker(target: nil, action: nil)
        window.addGestureRecognizer(next)
        pressDown = next
    }

    /// Put the interaction on `window` (once per window).
    func attach(to window: UIWindow, session: Session) {
        self.session = session
        // The same UIWindow can outlive a recording/Control Center interruption
        // even if its PressDown recognizer has been detached by UIKit.
        if self.window === window {
            if pressDown?.view !== window { restorePressTracking() }
            return
        }
        pointerDeparted()
        editorGlyph?.removeFromSuperlayer()
        editorGlyph = nil
        if let old = interaction, let v = old.view { v.removeInteraction(old) }
        if let old = pressWatcher, let v = old.view { v.removeGestureRecognizer(old) }
        let watcher = PressWatcher(target: nil, action: nil)
        watcher.onPress = { [weak self] in self?.session?.pointerPressed() }
        window.addGestureRecognizer(watcher)
        pressWatcher = watcher
        if let old = pressDown, let v = old.view { v.removeGestureRecognizer(old) }
        let down = PressDownTracker(target: nil, action: nil)
        window.addGestureRecognizer(down)
        pressDown = down
        if let old = moveWatcher, let v = old.view { v.removeGestureRecognizer(old) }
        let moves = PointerMoveWatcher(target: self, action: #selector(pointerMoved(_:)))
        window.addGestureRecognizer(moves)
        moveWatcher = moves
        let i = UIPointerInteraction(delegate: self)
        window.addInteraction(i)
        interaction = i
        self.window = window
    }

    /// The pointer is over a loop point (a cycle end, a punch locator) or dragging one, or over a
    /// piano roll note's trim area: it shows the resize pointer (|↔|), whatever the tool.
    private(set) static var resizePointer = false
    static func setResizePointer(_ on: Bool) {
        guard on != resizePointer else { return }
        resizePointer = on
        refresh()
    }

    /// The tool, the window, a modifier key or a setting changed: the hover claims are looked at
    /// again and the pointer re-reads its shape.
    static func refresh() {
        if Thread.isMainThread { shared.refreshNow() }
        else { DispatchQueue.main.async { shared.refreshNow() } }
    }

    private func refreshNow() {
        CursorEngine.shared.reresolve()
        // Stationary Command down/up must repaint immediately.
        updateEditorGlyph()
        if CmdReadout.shared.on {
            CmdReadout.shared.log("refresh: ⌘ \(session?.cmdHeld == true) → wants \(identifier(shown(at: lastLocation))), pointer \(interaction == nil ? "MISSING" : "ok")")
        }
        interaction?.invalidate()
        shownID = nil
    }

    /// The Intelligent Cursor's claims changed: re-read the shape only when what is shown changes.
    func claimsChanged() {
        updateEditorGlyph()
        let id = identifier(shown(at: lastLocation))
        guard id != shownID else { return }
        interaction?.invalidate()
    }

    /// Route a real pointer location through the editor bounds before reading its glyph.
    /// UIKit hover and an actual mouse-down both use this exact path; neither depends on
    /// an ancestor SwiftUI .onContinuousHover surviving its descendants' recognizers.
    private func routeEditor(at p: CGPoint, pressed: Bool = PressDown.isDown) {
        guard let window, let session else { return }
        let owner = CursorEditorRouter.shared.route(p, in: window, overMixer: overMixer(p), pressed: pressed)
        if session.toolBubble == nil {
            session.pointerPoint = p
            // While a button is down the initiating editor keeps its tool and shape.
            if !pressed { session.pointerWindow = owner }
        }
    }

    /// A mouse button can go down even if the previous hover was lost by SwiftUI.
    func preparePointerPress(at p: CGPoint) {
        routingEpoch &+= 1
        lastLocation = p
        CursorEngine.shared.pointerMoved(to: p)
        routeEditor(at: p, pressed: false)
        updateEditorGlyph()
    }

    func touchBeganWithoutPointer() { pointerDeparted() }

    private func pointerDeparted() {
        routingEpoch &+= 1
        lastMoveAt = nil
        FloatingNavVisibility.shared.moved(nil)
        lastLocation = nil
        CursorEditorRouter.shared.clear()
        CursorEngine.shared.pointerDeparted()
        if session?.toolBubble == nil { session?.pointerWindow = nil }
        hideEditorGlyph()
    }

    private func hideEditorGlyph() {
        if renderedID != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            editorGlyph?.isHidden = true
            CATransaction.commit()
            renderedID = nil
            renderedPoint = nil
            interaction?.invalidate()
        }
        if let old = editorInteraction, let host = old.view { host.removeInteraction(old) }
        editorHost = nil
        lastHostPoint = nil
    }

    /// The drawn glyph stands for the pointer: over an editor, or through a press that began with
    /// the glyph showing (an editor's hover can end while a click drags across it).
    private var glyphOwnsPointer: Bool {
        session?.pointerWindow != nil || (renderedID != nil && CursorEngine.shared.latch.isHeld)
    }

    /// A trackpad / mouse press moved (PressDownTracker): iPadOS sends no hover while the button
    /// is down, so the drawn glyph is carried along with the press, a trim, fade or knob turn
    /// included. Only the layer moves: no claim, hit test or style request per step.
    func pressMoved(to p: CGPoint) {
        guard p != lastLocation else { return }
        lastLocation = p
        guard renderedID != nil else { return }
        updateEditorGlyph()
    }

    private func updateEditorGlyph() {
        guard let window, let p = lastLocation, glyphOwnsPointer,
              session?.toolBubble == nil, !overMixer(p),
              let kind = shown(at: p) else {
            hideEditorGlyph()
            return
        }
        let options = CursorEngine.shared.options
        let size = options.style
        let id = kind.rawValue + "." + size.rawValue
        let shapeChanged = renderedID != id
        let pointChanged = renderedPoint != p
        if shapeChanged || editorGlyph == nil {
            guard let path = ToolCursorShape.path(kind, style: size) else {
                hideEditorGlyph()
                return
            }
            let layer: CAShapeLayer
            if let existing = editorGlyph {
                layer = existing
            } else {
                layer = CAShapeLayer()
                layer.name = "DAWBREAKER.EditorCursor"
                // Glyph coordinates use (0,0) as the edit hotspot.
                layer.bounds = CGRect(x: -32, y: -32, width: 64, height: 64)
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.fillRule = .nonZero
                layer.fillColor = UIColor.white.cgColor
                layer.strokeColor = UIColor.black.cgColor
                layer.lineWidth = 1.25
                layer.lineJoin = .round
                layer.zPosition = 10_000
                layer.contentsScale = window.screen.scale
                layer.isHidden = true
                window.layer.addSublayer(layer)
                editorGlyph = layer
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.path = path.cgPath
            layer.position = p
            layer.isHidden = false
            CATransaction.commit()
            renderedID = id
            renderedPoint = p
            if CmdReadout.shared.on { CmdReadout.shared.log("renderer: glyph " + id) }
        } else if pointChanged {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            editorGlyph?.position = p
            CATransaction.commit()
            renderedPoint = p
        }
        // Bind suppression to the actual hit view rather than relying on UIWindow alone.
        // Reuse the interaction; no repeated hit tests at an unchanged point.
        // While pressed the host stays the view the press began on (iPadOS keeps its style).
        if shapeChanged || (!PressDown.isDown && lastHostPoint != p) || editorHost?.window !== window {
            lastHostPoint = p
            let hit = window.hitTest(p, with: nil)
            let host = hit === window ? nil : hit
            if host !== editorHost {
                if let old = editorInteraction, let v = old.view { v.removeInteraction(old) }
                if let host {
                    let local = editorInteraction ?? UIPointerInteraction(delegate: self)
                    editorInteraction = local
                    host.addInteraction(local)
                    local.invalidate()
                }
                editorHost = host
            }
        }
        if shapeChanged {
            editorInteraction?.invalidate()
            interaction?.invalidate()
        }
    }

    /// Where the window's hover watcher last saw the pointer, and the modifier keys it carried.
    private var lastMoveAt: CGPoint? = nil
    private var lastMoveFlags: Int = 0
    /// Where the pointer was last seen (window points), for the floating-window test.
    private var lastLocation: CGPoint? = nil
    /// The region identifier handed out last.
    private var shownID: String? = nil

    /// The mixer is not an editing surface; only its control zones can change the pointer.
    /// KeyFocusBorder already tracks the mixer's global frame for touch focus; read
    /// that existing rectangle instead of adding any hover gesture or redraw.
    private func overMixer(_ p: CGPoint?) -> Bool {
        guard let p, session?.mixerPaneOpen == true else { return false }
        // A floating plug-in above the dock owns its own controls, not the mixer behind it.
        return KeyFocusFrames.frames[.mixer]?.contains(p) == true && GestureShields.covering(p).isEmpty
    }

    /// Used by the Option pie as well as the pointer renderer: a stale Tracks
    /// hover must never open an editor tool picker on top of the Mixer.
    var isPointerOverMixer: Bool { overMixer(lastLocation) }

    /// The ⌘ Key Readout's cursor line: the shape on screen now, the claim under the pointer and
    /// how many views claim, so one screenshot says why a shape did or didn't show.
    var readoutLine: String {
        let engine = CursorEngine.shared
        let top = engine.pickClaim(at: lastLocation)
        let shape = shown(at: lastLocation).map { "\($0)" } ?? "system arrow"
        return "cursor \(engine.options.mode.rawValue) · shape \(shape) · under pointer \(top.map { "\($0.kind)" } ?? "nothing")"
            + " · rendered \(renderedID ?? "system") · claims \(engine.claimCount)" + (overMixer(lastLocation) ? " · over mixer" : "")
    }

    /// The tool the pointer shows now (nil = the system pointer): only over an editing window,
    /// never while the pie is open (picking in the pie uses the normal pointer).
    var shownTool: EditTool? {
        // The window under the pointer: the shape is what a click there does (R TOOL FOCUS).
        guard let s = session, s.toolBubble == nil, let w = s.pointerWindow else { return nil }
        let t = s.activeTool(w)
        return t == .pointer ? nil : t
    }

    /// The actual iPad pointer's visible outline, not merely the editing action.
    /// Fixed (default): the tool in use, or the control / border under the pointer
    /// (FixedCursorRule). Intelligent: the hovered clip/note/handle's action.
    /// Holding Command shows the Option-pie's secondary tool over an editor surface.
    /// A press holds the shape of the job it started until it lets go.
    func shown(at p: CGPoint?) -> CursorKind? {
        let engine = CursorEngine.shared
        // The mixer accepts knobs and faders, but never a stale clip or Command tool claim.
        if overMixer(p) {
            return MixerCursorRule.shown(claim: engine.pickClaim(at: p), held: engine.latch.held)
        }
        if session?.toolBubble != nil { return nil }
        // An in-progress edit holds its initiating cursor; a subsequent new press
        // takes the Command tool. Releasing Command clears that latch in setCmdHeld.
        if let held = engine.latch.held { return held == .select ? nil : held }
        let hovered = engine.pickClaim(at: p)
        if engine.options.mode == .fixed {
            return FixedCursorRule.shown(claim: hovered, tool: shownTool, resizeHandle: ToolCursor.resizePointer)
        }
        // The tool a click uses now (⌘-aware); the claim under the pointer was worked out from it.
        let secondary = session?.pointerWindow.flatMap { session?.activeTool($0) }
        return MomentaryCursorRule.shown(
            contextual: hovered,
            main: shownTool.flatMap(CursorKind.init(tool:)),
            secondary: secondary,
            command: session?.cmdHeld == true,
            resizeHandle: ToolCursor.resizePointer
        )
    }

    private func identifier(_ k: CursorKind?) -> String {
        guard let k else { return "system" }
        return k.rawValue + "." + CursorEngine.shared.options.style.rawValue
    }

    /// A trackpad / mouse press went down: the shape under it holds until it lets go.
    func pressBegan() {
        guard session?.toolBubble == nil else { return }
        let engine = CursorEngine.shared
        let showing: CursorKind
        if engine.options.mode == .fixed, !overMixer(lastLocation) {
            // The job the press starts (trim, fade, move, turn…), else the tool.
            showing = FixedCursorRule.pressed(claim: engine.pickClaim(at: lastLocation), tool: shownTool,
                                              resizeHandle: ToolCursor.resizePointer)
        } else {
            showing = shown(at: lastLocation) ?? .select
        }
        engine.latch.press(showing: showing)
        claimsChanged()
    }

    /// A knob, fader or slider drag took its first step under a trackpad / mouse press: the
    /// pointer shows that control's shape until the press lets go (the mixer included, where
    /// nothing claims on hover). One call per drag, nothing per step.
    func controlGrabbed(_ control: CursorKind) {
        guard PressDown.kind == .pointer, CursorEngine.shared.latch.held != control.pressed else { return }
        CursorEngine.shared.latch.grab(control)
        claimsChanged()
    }

    /// The pointer moved over the window (nothing pressed): stale shapes are let go.
    @objc private func pointerMoved(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed else {
            // iPadOS stops hover while a mouse button is held. That isn't a departure:
            // PressDownTracker carries the latched glyph until the real lift.
            if g.state == .ended || g.state == .cancelled || g.state == .failed {
                if !(PressDown.isDown && PressDown.kind == .pointer) { pointerDeparted() }
            }
            return
        }
        let p = g.location(in: nil)
        // Content scrolling under a resting pointer can report "moves" to the same spot: nothing
        // changed for the window, so nothing is worked out again.
        guard PointerMoveRule.isMove(state: g.state == .began ? .began : .changed, to: p, from: lastMoveAt,
                                     flags: g.modifierFlags.rawValue, lastFlags: lastMoveFlags) else { return }
        routingEpoch &+= 1
        lastMoveAt = p
        lastMoveFlags = g.modifierFlags.rawValue
        FloatingNavVisibility.shared.moved(p)
        let mixerBefore = overMixer(lastLocation)
        lastLocation = p
        syncModifiers(g.modifierFlags)
        // Crossing the mixer edge switches between editor and mixer pointer rules.
        if overMixer(p) != mixerBefore { claimsChanged() }
        // The existing hover watcher adds no timer, display link or SwiftUI invalidation.
        CursorEngine.shared.pointerMoved(to: p)
        routeEditor(at: p)
        updateEditorGlyph()
    }

    /// The session ⌘ belongs to (CmdKeyWatch).
    var watchedSession: Session? { session }

    /// A press or a pointer move: ⌘ is checked against the keyboard (Session.syncCmd).
    func syncModifiers(_ flags: UIKeyModifierFlags) {
        if CmdReadout.shared.on, flags.contains(.command), session?.cmdHeld == false { CmdReadout.shared.log("pointer move carries ⌘") }
        session?.syncCmd(keyboard: ToolCursor.keyboardCommandHeld(), eventFlags: flags)
    }

    /// The GameController keyboard has reported a ⌘ key change, so its ⌘ state is live (main
    /// thread). Until then its state is never trusted to turn ⌘ off.
    static var keyboardReportsCommand = false

    /// The hardware keyboard's own ⌘ state (either ⌘ key), nil when no keyboard is connected or
    /// it hasn't shown that it reports ⌘.
    static func keyboardCommandHeld() -> Bool? {
        guard keyboardReportsCommand, let k = GCKeyboard.coalesced?.keyboardInput else { return nil }
        return k.button(forKeyCode: .leftGUI)?.isPressed == true || k.button(forKeyCode: .rightGUI)?.isPressed == true
    }

    /// Every touch is up: the pointer shows what is under it again.
    func pressEnded() {
        guard CursorEngine.shared.latch.isHeld else { return }
        CursorEngine.shared.latch.release()
        if let p = lastLocation { routeEditor(at: p, pressed: false) }
        claimsChanged()
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
                            defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        // Descendant requests are in local coordinates. The hover watcher owns
        // the renderer location; native style exits do not clear it.
        let point = interaction.view?.convert(request.location, to: window) ?? request.location
        if !PressDown.isDown, point != lastLocation, !overMixer(point) {
            // On some iPadOS versions the region request arrives before the hover watcher.
            // Never spin invalidation in UIKit's synchronous region callback; one deferred
            // update is harmless if the regular watcher has already reported a newer point.
            let epoch = routingEpoch
            DispatchQueue.main.async { [weak self] in
                guard let self, !PressDown.isDown, self.routingEpoch == epoch else { return }
                self.routingEpoch &+= 1
                self.lastLocation = point
                CursorEngine.shared.pointerMoved(to: point)
                self.routeEditor(at: point)
                self.updateEditorGlyph()
            }
        }
        let k = shown(at: point)
        let id = identifier(k)
        if CmdReadout.shared.on, id != shownID { CmdReadout.shared.log("iPad asks: shape \(id)") }
        shownID = id
        guard k != nil else { return nil }
        // The identifier changes with the shape, so a change asks for a new style.
        return UIPointerRegion(rect: defaultRegion.rect, identifier: id as NSString)
    }

    // UIKit may ask for the same outline repeatedly as the pointer crosses regions.
    // Keep only the last custom style. The system pointer needs no cached object.
    private var lastCustomStyle: (kind: CursorKind, size: CursorStyle, pointer: UIPointerStyle)?

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        if renderedID != nil, let p = lastLocation, glyphOwnsPointer, !overMixer(p) {
            if CmdReadout.shared.on { CmdReadout.shared.log("iPad style: hidden for editor glyph") }
            return UIPointerStyle.hidden()
        }
        guard let k = shown(at: lastLocation) else {
            if CmdReadout.shared.on { CmdReadout.shared.log("iPad style: system arrow (region \(String(describing: region.identifier)))") }
            return nil
        }
        if CmdReadout.shared.on { CmdReadout.shared.log("iPad style: drawn \(k)") }
        let options = CursorEngine.shared.options
        let size = options.style
        if let cached = lastCustomStyle, cached.kind == k, cached.size == size {
            return cached.pointer
        }
        guard let path = ToolCursorShape.path(k, style: size) else { return nil }
        let pointer = UIPointerStyle(shape: .path(path), constrainedAxes: [])
        lastCustomStyle = (k, size, pointer)
        return pointer
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, willExit region: UIPointerRegion, animator: UIPointerInteractionAnimating) {
        // Invalidation can trigger willExit without physical pointer movement.
    }
}

/// Whether a finger, pencil or click is down on the screen right now (main thread). A trackpad or
/// mouse two-finger SCROLL puts nothing down, but iPadOS still hands it to SwiftUI drags under the
/// pointer, which moved clips and notes along with the scroll. Every drag that edits (clips,
/// notes, audio regions) checks this when it starts: no press down = a scroll, never an edit.
enum PressDown {
    static private(set) var secondaryWindow: ToolWindow?
    fileprivate static func setSecondaryWindow(_ window: ToolWindow?) {
        secondaryWindow = window
        ToolCursor.refresh()
    }
    static private(set) var count = 0
    static private(set) var rollSequence: UInt64 = 0
    private static var rollMultiSequence: UInt64? = nil
    /// Stays true after all fingers lift, until a new physical press begins. A late SwiftUI
    /// end from a two-finger gesture can never be mistaken for a note tap.
    static var rollWasMultiTouch: Bool { rollMultiSequence == rollSequence }
    static var isDown: Bool { count > 0 }
    /// The right mouse button is down as the window's right-click tool (Settings › View › Mouse,
    /// RightClickRule): every press reads it through `Session.activeTool`. Nil when it isn't.
    static private(set) var rightHeld: (window: ToolWindow, tool: EditTool)?
    /// Whether the last right-button press may open a context menu (UI/DAWMenu.swift reads it
    /// when the click ends, which can come after the lift cleared `rightHeld`).
    static private(set) var rightPressOpensMenu = true
    fileprivate static func setRightHeld(_ r: (window: ToolWindow, tool: EditTool)?) {
        let changed = (rightHeld == nil) != (r == nil)
        rightHeld = r
        if changed { ToolCursor.refresh() }
    }
    fileprivate static func rightPressed(opensMenu: Bool) { rightPressOpensMenu = opensMenu }
    /// Pure rule for a drag's first step: an edit only when something is pressed (R PRESS DOWN).
    static func dragIsEdit(pressed: Bool) -> Bool { pressed }
    /// May a knob, slider or fader drag take this step? One already under way carries on; a new
    /// one needs something pressed. A two-finger trackpad scroll over the mixer reached every knob
    /// and fader under the pointer: knobs turned, faders moved, and each knob switched the
    /// mixer's scroll off while it "turned" (R PRESS GRAB).
    static func grabMayStart(started: Bool, pressed: Bool = PressDown.isDown) -> Bool { started || pressed }
    fileprivate static func set(_ n: Int) {
        if n <= 0 && count > 0 { liftedAt = ProcessInfo.processInfo.systemUptime }
        count = max(0, n); if n >= 2 { multiTouched = true; rollMultiSequence = rollSequence }
    }
    /// When the last touch lifted (uptime seconds).
    static private(set) var liftedAt: TimeInterval = -1_000
    /// Something is down, or the last touch lifted a moment ago (a drag's end can come just
    /// after the tracker saw the lift). A trackpad scroll ends long after any press.
    static var pressedLately: Bool { isDown || ProcessInfo.processInfo.systemUptime - liftedAt < 0.25 }
    /// A second touch has been down at some point since the first went down (cleared only when
    /// every touch is up): a two-finger scroll whose first finger lifts first is still a scroll.
    static private(set) var multiTouched = false

    /// What the first press of the current touch sequence is (nil: nothing down), when it went
    /// down, and whether a finger slid off before holding (a swipe).
    static private(set) var kind: EditDragRule.Kind? = nil
    static private(set) var downAt: TimeInterval = 0
    static private(set) var swiped = false
    fileprivate static func begin(_ k: EditDragRule.Kind) { rollSequence &+= 1; kind = k; downAt = ProcessInfo.processInfo.systemUptime; swiped = false }
    fileprivate static func markSwiped() { swiped = true }
    fileprivate static func clear() {
        if multiTouched { multiTouchLiftedAt = ProcessInfo.processInfo.systemUptime }
        kind = nil; swiped = false; multiTouched = false
    }
    /// When the last press that had two fingers down ended (uptime seconds).
    static private(set) var multiTouchLiftedAt: TimeInterval = -1_000
    /// May a track header key act now? Never during a two-finger press (a pinch resizing the
    /// tracks, a scroll) nor just after one (Model/HeaderHitZones.swift).
    static var headerKeyMayAct: Bool {
        HeaderHit.keyMayAct(multiTouched: multiTouched,
                            sinceMultiTouchLift: ProcessInfo.processInfo.systemUptime - multiTouchLiftedAt)
    }
    static var heldFor: Double { ProcessInfo.processInfo.systemUptime - downAt }

    /// May a clip drag start now? Click and drag (trackpad / mouse), Pencil press and drag, or a
    /// finger that was held a moment first (EditDragRule, Model/Timeline.swift).
    /// `sinceHandScroll`: seconds since the view under the drag was last scrolled or zoomed by hand.
    static func clipDragMayStart(sinceHandScroll: Double) -> Bool {
        isDown && EditDragRule.mayStart(kind: kind, heldFor: heldFor, swiped: swiped,
                                        multiTouched: multiTouched, sinceHandScroll: sinceHandScroll)
    }

    /// What is pressed now, for the rulers' scroll rule (Model/CycleRuler.swift › RulerPress):
    /// a trackpad / mouse click or Pencil is `.pointer`, a finger `.finger`, nil = nothing seen.
    static var rulerKind: RulerPress.Kind? {
        guard isDown, let k = kind else { return nil }
        return k == .finger ? .finger : .pointer
    }

    static func kind(of t: UITouch) -> EditDragRule.Kind {
        switch t.type {
        case .pencil: return .pencil
        case .indirectPointer, .indirect: return .pointer
        default: return .finger
        }
    }
}

/// One drag's press latch, for every SwiftUI drag in the app that is not a knob / fader (those use
/// `PressDown.grabMayStart`) or a hold-then-drag (a LongPressGesture first needs a press). A
/// trackpad / mouse two-finger scroll puts nothing down, yet iPadOS hands it to the drag under
/// the pointer: step keys painted, keyboards played, faders and window edges moved, and the edit
/// was taken back a moment later, each step redrawing the whole screen (the lag in the
/// sequencer). The drag's first step decides: something pressed = a real drag (finger, Pencil,
/// click), nothing pressed = a scroll passing over, which the control never takes, to its end.
/// A step from a new start point is a new drag (one the system cancelled without an end).
/// A class held in `@State`, so a drag step never redraws the view that owns it (R PRESS GATE).
///
///     @State private var gate = PressGate()
///     .onChanged { g in guard gate.admit(g.startLocation) else { return } … }
///     .onEnded { g in guard gate.end(g.startLocation) else { return } … }
final class PressGate {
    private var start: CGPoint? = nil
    private var pressed = false

    /// May this step act? Not until something is seen pressed; from then on, to the drag's end.
    /// (Each step looks again until then: the window's press tracker and SwiftUI's drag see a
    /// touch in no fixed order, so a real press can show up a step late, as the rulers allow.)
    func admit(_ startLocation: CGPoint, pressed now: Bool = PressDown.isDown) -> Bool {
        if start != startLocation { start = startLocation; pressed = false }
        if !pressed && now { pressed = true }
        return pressed
    }

    /// Explicit cancellation (a removed view or interrupted UIKit gesture) clears even the same start point.
    func reset() { start = nil; pressed = false }

    /// The drag ended: was it a real one (act on the end)? A tap whose press the tracker saw only
    /// as it lifted still counts. The gate is ready for the next drag.
    func end(_ startLocation: CGPoint, pressedLately: Bool = PressDown.pressedLately) -> Bool {
        defer { reset() }
        return (start == startLocation && pressed) || pressedLately
    }
}

/// Counts the touches (fingers, Pencil, trackpad / mouse clicks) down on the window. Never claims
/// a touch and never stops another gesture; it stays possible while anything is down, so it sees
/// every touch end, then fails and resets.
final class PressDownTracker: UIGestureRecognizer {
    private var touches: Set<UITouch> = []
    /// The first touch of the sequence and where it went down (window points).
    private weak var first: UITouch?
    private var firstAt: CGPoint = .zero
    private var secondaryHold: DispatchWorkItem?
    private func cancelSecondaryHold() {
        secondaryHold?.cancel()
        secondaryHold = nil
        if PressDown.secondaryWindow != nil { PressDown.setSecondaryWindow(nil) }
    }
    private func scheduleSecondaryHold(_ touch: UITouch) {
        guard touch.type == .direct, let session = ToolCursor.shared.watchedSession,
              session.toolBubble == nil, GestureShields.covering(firstAt).isEmpty,
              let area = KeyFocusArea.touched(firstAt, frames: KeyFocusFrames.frames, open: session.keyFocusAreas) else { return }
        let window: ToolWindow
        switch area {
        case .tracks: window = .tracks
        case .editor:
            guard session.selectedChannelID.flatMap({ session.project.track($0) })?.kind != .audio else { return }
            window = .pianoRoll
        case .mixer: return
        }
        let work = DispatchWorkItem { [weak self, weak touch, weak session] in
            guard let self, let touch, let session, self.first === touch,
                  self.touches.count == 1, !PressDown.swiped, session.toolBubble == nil,
                  hypot(touch.location(in: nil).x - self.firstAt.x, touch.location(in: nil).y - self.firstAt.y) <= 6 else { return }
            PressDown.setSecondaryWindow(window)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        secondaryHold = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [UITouch.TouchType.direct, .indirect, .pencil, .indirectPointer].map { NSNumber(value: $0.rawValue) }
    }
    override func touchesBegan(_ t: Set<UITouch>, with event: UIEvent) {
        // ⌘ as held at this press, before the latch reads the shape or any drag reads the tool.
        ToolCursor.shared.syncModifiers(event.modifierFlags)
        if touches.isEmpty, let f = t.first {
            first = f
            firstAt = f.location(in: nil)
            PressDown.begin(PressDown.kind(of: f))
            if PressDown.kind == .pointer { ToolCursor.shared.preparePointerPress(at: firstAt) }
            if PressDown.kind == .pointer { rightButton(event) }
            if t.count == 1 { scheduleSecondaryHold(f) }
            if PressDown.kind == .pointer { ToolCursor.shared.pressBegan() }
            else { ToolCursor.shared.touchBeganWithoutPointer() }
        }
        touches.formUnion(t)
        if touches.count > 1 && PressDown.secondaryWindow == nil { cancelSecondaryHold() }
        PressDown.set(touches.count)
    }
    /// A click went down: with the right button, Settings › View › Mouse decides what it is
    /// (RightClickRule) before any press reads its tool or the cursor latches its shape.
    private func rightButton(_ event: UIEvent) {
        guard event.buttonMask.contains(.secondary) else { return }
        guard let session = ToolCursor.shared.watchedSession else { PressDown.rightPressed(opensMenu: true); return }
        let app = AppSettings.shared
        let w = session.toolWindowNow
        let action = RightClickRule.action(mode: app.rightClickMode, window: w,
                                           covered: !GestureShields.covering(firstAt).isEmpty,
                                           assigned: w.map { app.rightClickTool($0) })
        PressDown.rightPressed(opensMenu: action == .menu)
        switch action {
        case .menu: break
        case .tool(let tool): if let w { PressDown.setRightHeld((w, tool)) }
        case .toolMenu:
            if let w, session.toolBubble == nil { session.showTouchToolBubble(w, at: session.pointerPoint) }
        }
    }

    override func touchesMoved(_ t: Set<UITouch>, with event: UIEvent) {
        guard let f = first, t.contains(f) else { return }
        // A click-drag: the drawn pointer goes where the iPad pointer goes.
        if PressDown.kind == .pointer { ToolCursor.shared.pressMoved(to: f.location(in: nil)); return }
        // A finger that slides off before holding is a swipe: it never drags a clip.
        guard PressDown.kind == .finger, !PressDown.swiped else { return }
        let p = f.location(in: nil)
        if EditDragRule.isSwipe(heldFor: PressDown.heldFor, moved: Double(hypot(p.x - firstAt.x, p.y - firstAt.y))) {
            PressDown.markSwiped()
        }
    }
    override func touchesEnded(_ t: Set<UITouch>, with event: UIEvent) { lift(t) }
    override func touchesCancelled(_ t: Set<UITouch>, with event: UIEvent) { lift(t) }
    private func lift(_ t: Set<UITouch>) {
        if let first, t.contains(first) { cancelSecondaryHold() }
        touches.subtract(t)
        PressDown.set(touches.count)
        if touches.isEmpty {
            state = .failed
            clearForInterruption()
        }
    }
    /// UIKit may reset a recognizer without a matching touchesEnded when the
    /// scene becomes inactive. A knob's pending scroll lock must be released in
    /// EVERY reset path, not only after an ordinary finger lift.
    func clearForInterruption() {
        cancelSecondaryHold()
        PressDown.setRightHeld(nil)
        touches.removeAll()
        PressDown.set(0)
        PressDown.clear()
        first = nil
        KnobTurnActivity.releaseAll()
        TrackReorderHold.end()
        ToolCursor.shared.pressEnded()
    }
    override func reset() {
        super.reset()
        clearForInterruption()
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Whether a hover report is a real pointer move worth working on. Pure, checked by tools/mixer.
enum PointerMoveRule {
    enum Phase { case began, changed }
    static func isMove(state: Phase, to p: CGPoint, from last: CGPoint?, flags: Int, lastFlags: Int) -> Bool {
        state == .began || p != last || flags != lastFlags
    }
}

/// Sees the pointer move over the whole window (trackpad / mouse hover, nothing pressed) so the
/// Intelligent Cursor can let go of a shape whose view never heard the pointer leave. Never
/// stops or is stopped by another gesture (the views' own hovers keep working).
final class PointerMoveWatcher: UIHoverGestureRecognizer, UIGestureRecognizerDelegate {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Sees every click and touch go down on the window without claiming any (it fails at once, so
/// every view underneath keeps its gestures): with ⌥ held the press is an ⌥-click / ⌥-drag
/// (copy), so the ⌥ tool pie stays shut (Session.pointerPressed).
final class PressWatcher: UIGestureRecognizer {
    var onPress: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onPress?()
        state = .failed
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// ⌘ from the app's whole event stream (UIApplication.sendEvent, DAWBREAKERApp.swift): every key
/// event passes here whichever view or window holds the keyboard, so ⌘ held is known even when
/// the key host isn't first responder (a plug-in face, MS26's typing keys, a sheet, a text field)
/// or UIKit cancelled its presses when the focus moved. A click or touch carrying ⌘ turns it on.
@MainActor
enum CmdKeyWatch {
    static func observe(_ event: UIEvent) {
        if let presses = event as? UIPressesEvent {
            var cmd: [CmdKeyRule.Phase] = []
            for p in presses.allPresses {
                if p.phase == .ended || p.phase == .cancelled,
                   let code = p.key?.keyCode, let input = KeyHost.gcInput[code.rawValue] {
                    FloatingNavVisibility.shared.keyUp(input)
                }
                guard let code = p.key?.keyCode, code == .keyboardLeftGUI || code == .keyboardRightGUI else { continue }
                switch p.phase {
                case .began: cmd.append(.began)
                case .ended: cmd.append(.ended)
                case .cancelled: cmd.append(.cancelled)
                default: cmd.append(.held)
                }
            }
            let flags = presses.modifierFlags.contains(.command)
            if !cmd.isEmpty || CmdReadout.shared.on && flags {
                CmdReadout.shared.log("app event ⌘ \(cmd.map { "\($0)" }.joined(separator: "+")) flags ⌘ \(flags)")
            }
            apply(cmd: cmd, flagsCommand: flags)
        } else if event.type == .touches, let touches = event.allTouches,
                  touches.contains(where: { $0.phase == .began }) {
            // A click or touch going down carries the keys held right then (the one path that
            // works even while the keyboard is held elsewhere): ⌘ follows them, on or off, so a
            // ⌘ key-up the app never saw can't leave the secondary tool stuck on.
            let flags = event.modifierFlags.contains(.command)
            CmdReadout.shared.log("press: flags ⌘ \(flags), keyboard ⌘ \(ToolCursor.keyboardCommandHeld().map { "\($0)" } ?? "unknown")")
            apply(cmd: [], flagsCommand: flags)
        }
    }

    private static func apply(cmd: [CmdKeyRule.Phase], flagsCommand: Bool) {
        guard let s = ToolCursor.shared.watchedSession else { return }
        let next = CmdKeyRule.held(now: s.cmdHeld, cmd: cmd, flagsCommand: flagsCommand)
        // Only a ⌘ key event itself makes a key hold (released only by the key-up); a hold seen
        // in a click's or another key's flags lets go on the next pointer move without ⌘.
        if next != s.cmdHeld { s.setCmdHeld(next, fromKey: !cmd.isEmpty) }
    }
}

/// Puts ToolCursor on the window this view lands in. A zero-size background view that takes no
/// touches (RootView's background), not an overlay.
struct ToolCursorHost: UIViewRepresentable {
    let session: Session

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.session = session
        return v
    }
    func updateUIView(_ v: HostView, context: Context) { v.session = session }

    final class HostView: UIView {
        weak var session: Session?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let w = window, let s = session { ToolCursor.shared.attach(to: w, session: s) }
        }
    }
}

// MARK: - The shapes

/// Each tool's pointer outline (Model/CursorGlyphs.swift holds every shape), as an iPadOS path.
enum ToolCursorShape {

    static func path(_ t: EditTool) -> UIBezierPath? {
        let pieces = polygons(t)
        return pieces.isEmpty ? nil : path(pieces)
    }

    /// An Intelligent Cursor shape at a style's size (nil: the system pointer).
    static func path(_ kind: CursorKind, style: CursorStyle) -> UIBezierPath? {
        let pieces = CursorGlyphs.polygons(kind, style: style)
        return pieces.isEmpty ? nil : path(pieces)
    }

    /// The pieces of the outline (empty for the Pointer: the system pointer).
    static func polygons(_ t: EditTool) -> [[CGPoint]] { CursorGlyphs.tool(t) }

    static func signedArea(_ poly: [CGPoint]) -> CGFloat { CursorGlyphs.signedArea(poly) }
    static func clockwise(_ poly: [CGPoint]) -> [CGPoint] { CursorGlyphs.clockwise(poly) }

    private static func path(_ pieces: [[CGPoint]]) -> UIBezierPath {
        let p = UIBezierPath()
        for poly in pieces {
            let c = CursorGlyphs.clockwise(poly)
            guard let first = c.first else { continue }
            p.move(to: first)
            for q in c.dropFirst() { p.addLine(to: q) }
            p.close()
        }
        p.usesEvenOddFillRule = false
        return p
    }
}
