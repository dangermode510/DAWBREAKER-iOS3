// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import GameController
import SwiftUI
import UIKit

// MARK: - Hardware keyboard: shortcuts + musical typing
//
// One UIKit responder owns the hardware keyboard. It sits behind the whole window, becomes
// first responder whenever nothing else (a text field) has the keyboard, and:
//   • publishes the ShortcutTable as UIKeyCommands (reliable on iPadOS, unlike hidden buttons);
//   • while musical typing is on, turns its keys into notes (key down = note on, key up = note
//     off); only those keys' shortcuts stand aside (Shortcut.typingKeys), every other shortcut
//     keeps working. Caps Lock is typing's only switch: typing is on exactly while its light
//     is on (CapsTypingSync); an open Play Surface never turns it on.
//
//   A S D F G H J K L ; '   white keys from C          W E   T Y U   O   black keys
//   (P, R, C, B, I, M, V, Shift-V, Space, Return, Delete, arrows and ⌘ keys are never notes)
//   Z / X  octave down / up     (velocity: the VEL slider in the piano roll header)
//   The notes come from both keyboard paths: a plug-in's own view runs in another process and
//   can take the keyboard (picking a preset in it) without this view ever losing first responder,
//   and then only the GameController keyboard still hears the keys.
//
// While a Q-Sampler with HOT CUES on, or in SLICE with Map to Keys, is the front plug-in window, its
// 16 pad keys (Z X C V / A S D F / Q W E R / 1 2 3 4, Model/PadKeys.swift) play its Hot Cues (or
// slices) and stand aside from their shortcuts; with musical typing on, the typing keyboard's
// other note keys do nothing. An empty Hot Cue key drops a cue at the playhead
// (Model/Session+PadKeys.swift).
// Space is Play / Stop on every screen: the
// GameController keyboard path sees it whatever has the keyboard, and the window's root view
// controller carries a Space key command too, for when something else in the window (a plug-in
// window's view, a focused control) is first responder (`WindowSpace`).
// While BreaKing's window is the front plug-in window, Z X C V / A S D F / Q W E R play its 12
// pads (C3 up, Stock/BreaKingPadKeys.swift) the same way, through the same held-key path; only
// those 12 letters stand aside, and BreaKing in front wins over a Q-Sampler window behind it.

/// Reconcile the two hardware event streams without waiting for a letter key.
/// UIKit supplies the actual lock flags. The GameController down edge is an immediate fallback
/// when the modifier event was not delivered to UIKit; matching edges must not toggle twice.
struct CapsTypingSync {
    private static let pairWindow: Double = 0.10
    private var gcDown = false
    private var uiChangeAt: Double?
    private var gcPredictionAt: Double?

    private static func pairs(_ time: Double, _ other: Double?) -> Bool {
        guard let other else { return false }
        return abs(time - other) <= pairWindow
    }

    /// The event's flags, not the UIKey's original key-down flags. A stale Caps-only
    /// began event arriving just after the GameController prediction must not undo it.
    mutating func ui(current: Bool, flagsOn: Bool, capsBegan: Bool, capsEnded: Bool,
                     ordinaryKey: Bool, now: Double) -> Bool {
        guard capsBegan || capsEnded || ordinaryKey else { return current }
        if ordinaryKey {
            gcPredictionAt = nil
            return flagsOn
        }
        if Self.pairs(now, gcPredictionAt) {
            if flagsOn == current { gcPredictionAt = nil }
            else if capsBegan && !capsEnded { return current }
        }
        gcPredictionAt = nil
        if flagsOn != current { uiChangeAt = now }
        return flagsOn
    }

    /// Physical button-up only rearms the fallback. It is NOT the value of Caps Lock.
    /// UIKit's global event observes the lock going off even if the host lacks focus.
    mutating func gc(current: Bool, pressed: Bool, now: Double) -> Bool {
        guard pressed else { gcDown = false; return current }
        guard !gcDown else { return current }
        gcDown = true
        if Self.pairs(now, uiChangeAt) {
            uiChangeAt = nil
            return current
        }
        uiChangeAt = nil
        gcPredictionAt = now
        return !current
    }
}

struct KeyHost: UIViewRepresentable {
    @ObservedObject var session: Session
    var modalInputBlocked = false
    let perform: (Shortcut) -> Void

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.perform = perform
        v.session = session
        return v
    }

    func updateUIView(_ v: HostView, context: Context) {
        v.perform = perform
        v.session = session
        // The Projects page: no key plays a note (its notes would be dropped anyway), so the
        // letters are left alone and typing comes back quietly when a song opens.
        let blocked = session.projectsPageShowing || modalInputBlocked
        v.quietTypingChange = blocked != v.notesBlocked
        v.notesBlocked = blocked
        v.surfaceExpressionActive = session.playSurfaceOpen && !session.popUpsHidden && !blocked
        v.nitrousTypingActive = v.surfaceExpressionActive && session.playSurfaceNitrous
            && session.selectedChannelID.flatMap { session.project.track($0) }?.kind == .midi
        v.chordTypingActive = v.surfaceExpressionActive && session.playSurfaceChordTyping && !v.nitrousTypingActive
        v.syncTypingRouting()
        v.quietTypingChange = false
        v.reclaimIfNeeded()
    }

    final class HostView: UIView {
        var perform: ((Shortcut) -> Void)?
        weak var session: Session? { didSet { focusProbe.session = session } }
        var typingActive = false {
            didSet {
                guard typingActive != oldValue else { return }
                if !typingActive && !nitrousTypingActive { releaseAll() }
                refreshKeyCommands()
                if !quietTypingChange {
                    session?.flash(typingActive ? "TYPING KEYBOARD ON — A S D F… PLAY NOTES" : "TYPING KEYBOARD OFF")
                }
            }
        }
        var surfaceExpressionActive = false {
            didSet {
                guard surfaceExpressionActive != oldValue else { return }
                if !surfaceExpressionActive { releaseExpressionKeys() }
                refreshKeyCommands()
            }
        }
        private var expressionKeys: Set<UIKeyboardHIDUsage> = []
        // Explicit Nitrous mode owns just its performance keys, even without Caps Lock.
        // The normal typing keyboard remains Caps Lock controlled.
        var nitrousTypingActive = false {
            didSet {
                guard nitrousTypingActive != oldValue else { return }
                releaseAll()
                refreshKeyCommands()
            }
        }
        var chordTypingActive = false {
            didSet {
                guard chordTypingActive != oldValue else { return }
                // Release the port that actually owns the held notes, not the newly
                // selected mode. Chord credits and downstream live note identities differ.
                releaseAll(chord: oldValue)
                refreshKeyCommands()
            }
        }
        /// The Projects page is up: typing and pad keys all stand aside.
        var notesBlocked = false
        /// Typing switched by the Projects page opening or closing, not by TYPING: no flash.
        var quietTypingChange = false

        /// A Q-Sampler with Map to Keys is in front: its 16 keys are slices (Model/PadKeys.swift).
        var padsActive = false {
            didSet {
                guard padsActive != oldValue else { return }
                if !padsActive { releasePads() }
                refreshKeyCommands()
            }
        }
        /// BreaKing's window is in front: Z X C V / A S D F / Q W E R are its pads 1 – 12.
        var breaKingActive = false {
            didSet {
                guard breaKingActive != oldValue else { return }
                if !breaKingActive { releasePads() }
                refreshKeyCommands()
            }
        }
        /// Pad keys held down (HID usage → the press), from either keyboard path.
        private var padsHeld: [Int: PadPress] = [:]

        /// UIKit caches a responder's key commands; letting go of first responder and taking it
        /// back makes it ask again, so letters stop being shortcuts the moment typing turns on.
        private func refreshKeyCommands() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.takeKeyboard(again: true)
            }
        }
        private var held: [UIKeyboardHIDUsage: [Int]] = [:]
        private var heldPitchCounts: [Int: Int] = [:]
        private var octave = 4
        private var observers: [NSObjectProtocol] = []

        override var canBecomeFirstResponder: Bool { true }

        /// Moves the key focus to the window a touch lands in (UI/KeyFocusViews.swift).
        private let focusProbe = KeyFocusTouchProbe(target: nil, action: nil)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            if focusProbe.view !== window { window.addGestureRecognizer(focusProbe) }
            WindowSpace.install(in: window, host: self)
            reclaimIfNeeded()
            installGameControllerKeyboard()
            if observers.isEmpty {
                let c = NotificationCenter.default
                observers.append(c.addObserver(forName: PluginKeyboard.mayHaveTakenNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.retakeFromPlugin()
                })
                // A shortcut got other keys, or Change is waiting for keys: publish the commands again.
                observers.append(c.addObserver(forName: ShortcutTable.changedNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.refreshKeyCommands()
                    UIMenuSystem.main.setNeedsRebuild()
                })
                observers.append(c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.capsSync = CapsTypingSync()
                    self?.releaseAll()
                })
                observers.append(c.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
                    self?.capsSync = CapsTypingSync()
                    self?.releaseAll()
                })
                for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
                             UIResponder.keyboardDidHideNotification, UIApplication.didBecomeActiveNotification] {
                    observers.append(c.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.reclaimIfNeeded() })
                }
            }
        }

        deinit {
            for o in observers { NotificationCenter.default.removeObserver(o) }
            if let gcObserver { NotificationCenter.default.removeObserver(gcObserver) }
            reclaimTimer?.invalidate()
        }

        /// Opening a dock can hand first responder to a new view (a scroll view, a menu), which
        /// silently cuts the shortcuts off: the second press of X / B / E never arrives. Check a
        /// few times a second and take the keyboard back unless a text field is being edited.
        private var reclaimTimer: Timer?
        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            reclaimTimer?.invalidate()
            reclaimTimer = nil
            if newWindow == nil { releaseAll() }
            if newWindow != nil {
                reclaimTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.reclaimIfNeeded() }
            }
        }

        /// Take the keyboard back unless a text field has it; while a plug-in's own view shows and
        /// the letters play, ask the system for it again every second no key has arrived.
        func reclaimIfNeeded() {
            // Never while a plug-in's view is still connecting (PluginKeyboard.viewArrived).
            guard window != nil, PluginKeyboard.settleRemaining == 0 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let claimDue = claimWanted && now - lastKeyTime > 1 && now - lastClaimTime > 1 && held.isEmpty && padsHeld.isEmpty && (session?.nitrousPerformance.activeInputs.isEmpty ?? true)
            guard claimDue || !(claimWanted ? claim.isFirstResponder : isFirstResponder) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.takeKeyboard(again: claimDue)
            }
        }

        // MARK: Keeping the keyboard from a plug-in's own view
        //
        // A plug-in's own view runs in the plug-in's process. Pressing in it (a preset menu, a
        // knob) moves the hardware keyboard to that process, and from then on no key reaches this
        // app by any path (UIKit or GameController) until something in the app is touched. This
        // view still counts as first responder here, and taking first responder again asks the
        // system for nothing: only a text-input responder becoming first responder does. So while
        // a plug-in's view shows and the letters play, `claim` (a text-input view with no on-screen
        // keyboard) holds the keyboard instead and asks for it back after every press in the
        // plug-in's view, every preset it loads, and every second no key has arrived.

        /// Holds the keyboard while a plug-in's view shows (`KeyboardClaim`); its keys come here.
        private lazy var claim: KeyboardClaim = {
            let c = KeyboardClaim(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            addSubview(c)
            return c
        }()
        private var lastKeyTime: TimeInterval = 0
        private var lastClaimTime: TimeInterval = 0

        /// The letters play and a plug-in's own view is on screen, with a hardware keyboard.
        private var claimWanted: Bool {
            (typingActive || padsActive || breaKingActive) && PluginKeyboard.viewsShowing > 0 && GCKeyboard.coalesced != nil
        }

        /// Gives the keyboard to `claim` or to this view, whichever should have it; `again` lets go
        /// first so the system is asked anew (and UIKit re-reads the key commands).
        private func takeKeyboard(again: Bool) {
            guard let window else { return }
            if let first = window.firstResponderView, first is UITextField || first is UITextView { return }
            let target: UIResponder = claimWanted ? claim : self
            if target.isFirstResponder {
                guard again else { return }
                _ = target.resignFirstResponder()
            }
            if target === claim { lastClaimTime = ProcessInfo.processInfo.systemUptime }
            _ = target.becomeFirstResponder()
        }

        /// A press in a plug-in's own view ended or it loaded a preset: ask for the keyboard back.
        /// Only while the letters play (typing, pads), never over a text field of
        /// this app, never with a note held (that would cut it); twice, because a plug-in's menu
        /// can still be closing at the first try.
        private var retakePendingUntil: TimeInterval = 0
        func retakeFromPlugin() {
            // One pending pair at a time: a plug-in moving several controls on every block
            // (automation) never keeps pushing the retake away.
            let now = ProcessInfo.processInfo.systemUptime
            guard now >= retakePendingUntil else { return }
            // A plug-in's view still connecting (it was just added or opened, and its first
            // parameter burst is its own state, not a preset): wait until it has settled.
            let settle = PluginKeyboard.settleRemaining
            retakePendingUntil = now + settle + 0.6
            for delay in [settle + 0.15, settle + 0.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.retakeKeyboard() }
            }
        }

        private func retakeKeyboard() {
            guard let window, typingActive || padsActive || breaKingActive,
                  held.isEmpty, padsHeld.isEmpty else { return }
            if !window.isKeyWindow { window.makeKey() }
            takeKeyboard(again: true)
        }

        // MARK: Shortcuts

        override var keyCommands: [UIKeyCommand]? {
            // Settings › Keyboard Shortcuts is waiting for new keys: none fires, pressesBegan takes them.
            if session?.shortcutCapture != nil { return [] }
            var out: [UIKeyCommand] = []
            // While the typing keyboard plays notes only its own keys stand aside; every other
            // shortcut always works.
            for s in ShortcutTable.published where !typingTakes(s) && !padTakes(s) {
                guard let input = KeyHost.input(for: s.key) else { continue }
                var flags: UIKeyModifierFlags = []
                if s.modifiers.contains(.command) { flags.insert(.command) }
                if s.modifiers.contains(.shift) { flags.insert(.shift) }
                if s.modifiers.contains(.option) { flags.insert(.alternate) }
                if s.modifiers.contains(.control) { flags.insert(.control) }
                let cmd = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(fire(_:)))
                cmd.title = s.name
                cmd.wantsPriorityOverSystemBehavior = true
                out.append(cmd)
            }
            return out
        }

        @objc private func fire(_ cmd: UIKeyCommand) {
            guard let s = ShortcutTable.all.first(where: { $0.name == cmd.title }) else { return }
            if typingTakes(s) { return }     // a stale cached command: that key is a note now
            if padTakes(s) { return }                        // a stale cached command: that key is a pad now
            fireOnce(s, source: .keyCommand)
        }

        /// Space from the window's own key command (`WindowSpace`): the same press goes
        /// through the gate, so it fires once whichever path carried it.
        func windowShortcut(_ chord: KeyChord, source: Source = .keyCommand) {
            if let session, session.shortcutCapture != nil {
                session.finishShortcutCapture(chord)
                return
            }
            guard let shortcut = ShortcutTable.published.first(where: { $0.chord == chord }) else { return }
            fireOnce(shortcut, source: source)
        }

        private func typingTakes(_ s: Shortcut) -> Bool {
            // On the standard number row, Shift-= produces +. Reserve that exact
            // shortcut only in Nitrous, whether UIKit describes it as = or +.
            if nitrousTypingActive, s.modifiers == .shift, let input = KeyHost.input(for: s.key),
               NitrousHarmony.keyInput(input) == "+" { return true }
            guard (typingActive || nitrousTypingActive), s.modifiers.isEmpty else { return false }
            if surfaceExpressionActive, let input = KeyHost.input(for: s.key),
               [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow,
                UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow].contains(input) { return true }
            if nitrousTypingActive, let input = KeyHost.input(for: s.key)?.lowercased() {
                return NitrousHarmony.takes(input) || input == "z" || input == "x"
            }
            if chordTypingActive, let input = KeyHost.input(for: s.key)?.lowercased() {
                return SurfaceChordTyping.takes(input) || input == "z" || input == "x"
            }
            return s.isTypingKey
        }

        /// Does this shortcut stand aside because a pad has its key?
        private func padTakes(_ s: Shortcut) -> Bool {
            if breaKingActive { return s.isPadKey }
            guard padsActive, let input = KeyHost.input(for: s.key) else { return false }
            return PadKeys.standsAside(input: input, modified: !s.modifiers.isEmpty)
        }

        /// One key press can arrive up to three ways (UIKit key command, the raw press, and the
        /// GameController keyboard); `KeyPressGate` lets exactly one of them through.
        enum Source { case keyCommand, press, gameController }
        private var gate = KeyPressGate()
        private func fireOnce(_ s: Shortcut, source: Source) {
            if session?.shortcutCapture != nil { return }       // Change is waiting for keys
            if typingTakes(s) { return }
            let mappable = KeyHost.input(for: s.key).map { KeyHost.gcInputs.contains($0.lowercased()) } ?? false
            guard gate.allow(s.name, source: source, now: ProcessInfo.processInfo.systemUptime,
                             gameControllerCanSee: mappable, repeats: KeyHost.repeatable(s)) else { return }
            if padArrow(s) { return }       // a held Hot Cue pad's marker, not the arrow's shortcut
            if s.modifiers.isEmpty, !notesBlocked,
               let input = KeyHost.input(for: s.key)?.lowercased() {
                FloatingNavVisibility.shared.keyDown(input)
            }
            Motion.markKeyPress()       // what this key opens or closes slides quicker (UI/Motion.swift)
            perform?(s)
        }

        // MARK: Keyboard on every screen (GameController)
        //
        // UIKit key commands only reach us while this view is in the responder chain; a sheet,
        // a full-screen plug-in window or a focused control can cut it off. The GameController
        // keyboard sees every hardware key while the app is in front, so Space, Return and the
        // window keys work on any screen. Text fields still get their typing.

        private var gcObserver: NSObjectProtocol?

        private func installGameControllerKeyboard() {
            attachGameControllerKeyboard()
            if gcObserver == nil {
                gcObserver = NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
                    self?.attachGameControllerKeyboard()
                }
            }
        }

        private func attachGameControllerKeyboard() {
            guard let input = GCKeyboard.coalesced?.keyboardInput else { return }
            input.keyChangedHandler = { [weak self] keyboard, _, keyCode, pressed in
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                // ⌘ held: the picked tool (Session.setCmdHeld). ⌥ tap: the tool pie; ⌥ hold: ⌥-drag copy,
                // ⌥-scroll zoom (Session.setOptionHeld).
                if keyCode == .leftGUI || keyCode == .rightGUI {
                    let held = pressed || keyboard.button(forKeyCode: keyCode == .leftGUI ? .rightGUI : .leftGUI)?.isPressed == true
                    self.dispatchGameKey(at: now) {
                        CmdReadout.shared.log("game keyboard ⌘ \(pressed ? "down" : "up") → held \(held)")
                        ToolCursor.keyboardReportsCommand = true; self.session?.setCmdHeld(held)
                    }
                    return
                }
                if keyCode == .leftAlt || keyCode == .rightAlt {
                    let held = pressed || keyboard.button(forKeyCode: keyCode == .leftAlt ? .rightAlt : .leftAlt)?.isPressed == true
                    self.dispatchGameKey(at: now) { self.session?.setOptionHeld(held) }
                    return
                }
                // Both directions must be heard immediately, even when this responder
                // did not get the UIKit press. Do not treat button-up as the lock light.
                if keyCode == .capsLock {
                    self.dispatchGameKey(at: now) { self.capsGameController(pressed, at: now) }
                    return
                }
                if !pressed {
                    self.dispatchGameKey(at: now) {
                        if let input = KeyHost.gcInput[Int(keyCode.rawValue)] { FloatingNavVisibility.shared.keyUp(input) }
                        if !self.padKeyUp(Int(keyCode.rawValue)), let usage = UIKeyboardHIDUsage(rawValue: Int(keyCode.rawValue)) {
                            self.typingKeyUp(usage)
                        }
                    }
                    return
                }
                let modifierKey = [GCKeyCode.leftShift, .rightShift, .leftControl, .rightControl].contains(keyCode)
                self.dispatchGameKey(at: now) {
                    // Any other key: with ⌥ held it is an ⌥ shortcut, not a look for the pie.
                    if !modifierKey { self.session?.keyPressedWithModifier() }
                    self.handleGameControllerKey(keyboard, keyCode)
                }
            }
        }

        /// One main-queue submission per physical event: the source/timestamp and action
        /// are committed together, including key releases. Never enqueue a second no-op
        /// task on the UI run loop for every note while the audio engine is busy.
        private func dispatchGameKey(at now: TimeInterval, perform: @escaping () -> Void) {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.gate.gameControllerSeen = true
                self.lastKeyTime = now
                perform()
            }
        }

        private func handleGameControllerKey(_ keyboard: GCKeyboardInput, _ keyCode: GCKeyCode) {
            func down(_ codes: [GCKeyCode]) -> Bool { codes.contains { keyboard.button(forKeyCode: $0)?.isPressed == true } }
            if down([.leftGUI, .rightGUI]), !down([.leftShift, .rightShift, .leftAlt, .rightAlt, .leftControl, .rightControl]),
               KeyHost.gcInput[Int(keyCode.rawValue)] == "q" {
                // ⌘Q does nothing (CommandQGuard): swallowed here too.
                return
            }
            if let first = window?.firstResponderView,
               first is UITextField || first is UITextView { return }
            var mods: EventModifiers = []
            if down([.leftGUI, .rightGUI]) { mods.insert(.command) }
            if down([.leftShift, .rightShift]) { mods.insert(.shift) }
            if down([.leftAlt, .rightAlt]) { mods.insert(.option) }
            if down([.leftControl, .rightControl]) { mods.insert(.control) }
            if padKeyDown(Int(keyCode.rawValue), modified: !mods.isEmpty, source: .gameController) { return }
            if mods.intersection([.command, .option, .control]).isEmpty,
               let usage = UIKeyboardHIDUsage(rawValue: Int(keyCode.rawValue)),
               !(mods.contains(.shift) && Self.expressionArrowKeys.contains(usage)),
               typingKeyDown(usage, source: .gameController) { return }
            guard let input = KeyHost.gcInput[Int(keyCode.rawValue)] else { return }
            guard let s = ShortcutTable.published.first(where: { sc in
                KeyHost.input(for: sc.key)?.lowercased() == input && sc.modifiers == mods
            }) else { return }
            if typingTakes(s) { return }   // a typing note now
            fireOnce(s, source: .gameController)
        }

        // MARK: Caps Lock: typing follows its light

        private var capsSync = CapsTypingSync()

        /// UIApplication.sendEvent catches the modifier before a menu, text field or plug-in
        /// responder can consume it. UIPressesEvent.modifierFlags is the current event state;
        /// UIKey.modifierFlags can describe the earlier key-down on a Caps Lock release.
        func observeCapsEvent(_ event: UIEvent) {
            guard let event = event as? UIPressesEvent, let session, window != nil else { return }
            var capsBegan = false, capsEnded = false, ordinary = false
            for press in event.allPresses {
                guard let key = press.key else { continue }
                if key.keyCode == .keyboardCapsLock {
                    if press.phase == .began { capsBegan = true }
                    if press.phase == .ended || press.phase == .changed { capsEnded = true }
                } else if press.phase == .began {
                    ordinary = true
                }
            }
            let on = capsSync.ui(current: session.editorTypingOn,
                                 flagsOn: event.modifierFlags.contains(.alphaShift),
                                 capsBegan: capsBegan, capsEnded: capsEnded, ordinaryKey: ordinary,
                                 now: event.timestamp)
            applyCapsTyping(on)
        }

        private func capsGameController(_ pressed: Bool, at now: Double) {
            guard let session, window != nil else { return }
            let on = capsSync.gc(current: session.editorTypingOn, pressed: pressed, now: now)
            applyCapsTyping(on)
        }

        private func applyCapsTyping(_ on: Bool) {
            guard let session, session.editorTypingOn != on else { return }
            session.editorTypingOn = on
            // Synchronous routing and note-offs, before another hardware event is dispatched.
            syncTypingRouting()
        }

        /// Both the SwiftUI update and the hardware event path use the same ownership rule.
        func syncTypingRouting() {
            guard let session else { return }
            typingActive = session.typingOwnsKeys && !notesBlocked
            let breaKing = session.breaKingPadsOwnKeys && !notesBlocked && !nitrousTypingActive && !(chordTypingActive && typingActive)
            breaKingActive = breaKing
            padsActive = !breaKing && !notesBlocked && !nitrousTypingActive && !(chordTypingActive && typingActive) && session.quickSamplerWithKeys != nil
        }

        /// Caps Lock's own presses go no further than the light (no shortcut, no note).
        private static func withoutCapsLock(_ presses: Set<UIPress>) -> Set<UIPress> {
            presses.filter { $0.key?.keyCode != .keyboardCapsLock }
        }

        // MARK: Musical typing

        private static let whites: [UIKeyboardHIDUsage: Int] = [
            .keyboardA: 0, .keyboardS: 2, .keyboardD: 4, .keyboardF: 5, .keyboardG: 7, .keyboardH: 9, .keyboardJ: 11,
            .keyboardK: 12, .keyboardL: 14, .keyboardSemicolon: 16, .keyboardQuote: 17,
        ]
        private static let blacks: [UIKeyboardHIDUsage: Int] = [
            .keyboardW: 1, .keyboardE: 3, .keyboardT: 6, .keyboardY: 8, .keyboardU: 10, .keyboardO: 13,
        ]

        /// ⌘ / ⌥ by themselves (UIKit path; the GameController path does the same).
        /// `cancelled`: UIKit took the presses away (the keyboard focus moved) with the keys still
        /// down: ⌘ stays held (CmdKeyRule); CmdKeyWatch sees the real key-up wherever it goes.
        private func trackModifiers(_ presses: Set<UIPress>, down: Bool, cancelled: Bool = false) {
            for press in presses {
                guard let code = press.key?.keyCode else { continue }
                if code == .keyboardLeftGUI || code == .keyboardRightGUI {
                    CmdReadout.shared.log("key host ⌘ \(cancelled ? "cancelled" : down ? "down" : "up")")
                    if !cancelled { session?.setCmdHeld(down) }
                    continue
                }
                if code == .keyboardLeftAlt || code == .keyboardRightAlt { session?.setOptionHeld(down); continue }
                let modifiers: [UIKeyboardHIDUsage] = [.keyboardLeftGUI, .keyboardRightGUI, .keyboardLeftShift, .keyboardRightShift,
                                                       .keyboardLeftControl, .keyboardRightControl]
                if down && !modifiers.contains(code) { session?.keyPressedWithModifier() }
                if code == .keyboardLeftShift || code == .keyboardRightShift { session?.shiftHeld = down; KnobTurn.fineKeyDown = down }
            }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            lastKeyTime = ProcessInfo.processInfo.systemUptime
            trackModifiers(presses, down: true)
            let presses = Self.withoutCapsLock(presses)
            if presses.isEmpty { return }
            if let session, session.shortcutCapture != nil {
                for press in presses {
                    guard let key = press.key, let chord = KeyHost.chord(of: key) else { continue }
                    session.finishShortcutCapture(chord.key == "escape" && chord.modifiers == 0 ? nil : chord)
                    return
                }
                return      // a modifier on its own: keep waiting
            }
            // Consume even if the normal app-event or key-command path missed it.
            if presses.contains(where: { $0.key.map { CommandQGuard.isReserved($0) } ?? false }) {
                return
            }
            // A render that holds the screen (Freeze / Bounce / Join) owns the keys too. An
            // export leaves them working.
            if let session, session.renderJob?.background == false {
                // Esc: the progress card's Cancel (a Freeze stops and leaves the track as it was).
                if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) { session.cancelRender() }
                super.pressesBegan(presses, with: event); return
            }
            // Fallback for Space, Return/Enter and Delete: if a focused control (a Play Surface
            // pad, a menu) swallowed the key command, the raw key still does its job.
            for press in presses {
                guard let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty else { continue }
                if let chord = KeyHost.chord(of: key), ["space", "return", "delete"].contains(chord.key),
                   let shortcut = ShortcutTable.published.first(where: { $0.chord == chord }) {
                    fireOnce(shortcut, source: .press)
                    return
                }
            }
            // Pad keys first, before musical typing.
            var pending = presses
            if padsActive || breaKingActive {
                pending = presses.filter { press in
                    guard let key = press.key else { return true }
                    let modified = !key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty
                    return !padKeyDown(key.keyCode.rawValue, modified: modified, source: .press)
                }
                if pending.isEmpty { return }
            }
            guard typingActive || nitrousTypingActive else { super.pressesBegan(pending, with: event); return }
            var handled = false
            // The UIKit Set is unordered. Process the controls first if both hands land together.
            let ordered = pending.sorted { a, b in
                guard nitrousTypingActive else { return false }
                func modifier(_ p: UIPress) -> Bool {
                    guard let code = p.key?.keyCode, let input = KeyHost.gcInput[code.rawValue] else { return false }
                    return NitrousHarmony.quality(input) != nil || NitrousHarmony.ext(input) != nil
                }
                return modifier(a) && !modifier(b)
            }
            for press in ordered {
                guard let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty else { continue }
                if key.modifierFlags.contains(.shift) && Self.expressionArrowKeys.contains(key.keyCode) { continue }
                if typingKeyDown(key.keyCode, source: .press) { handled = true }
            }
            if !handled { super.pressesBegan(pending, with: event) }
        }

        /// A musical-typing key went down (true when it was one). Both keyboard paths call this:
        /// UIKit's raw press only arrives while this view holds the keyboard, and a plug-in's own
        /// view (another process) can take the keyboard without this app ever hearing of it, so
        /// the GameController copy keeps the notes playing. `held` makes a note sound once
        /// whichever copy comes first; the octave keys go through the one-press gate.
        private func typingKeyDown(_ code: UIKeyboardHIDUsage, source: Source) -> Bool {
            guard typingActive || nitrousTypingActive, let session, session.renderJob?.background != false else { return false }
            if surfaceExpressionActive && Self.expressionArrowKeys.contains(code) {
                // Raw UIKit and GameController may deliver the same physical press.
                guard expressionKeys.insert(code).inserted else { return true }
                switch code {
                case .keyboardUpArrow, .keyboardDownArrow: updatePitchFromKeys()
                case .keyboardLeftArrow:
                    session.setPlaySurfaceModulation(session.playSurfaceExpression.modulation - 8)
                case .keyboardRightArrow:
                    session.setPlaySurfaceModulation(session.playSurfaceExpression.modulation + 8)
                default: break
                }
                return true
            }
            if nitrousTypingActive,
               let input = NitrousHarmony.hardwareInput(usage: code.rawValue, input: KeyHost.gcInput[code.rawValue]) {
                session.nitrousPerformance.down(input, id: "hid:" + String(code.rawValue), session: session)
                return true
            }
            if !nitrousTypingActive, chordTypingActive, let input = KeyHost.gcInput[code.rawValue],
               SurfaceChordTyping.takes(input) {
                guard held[code] == nil else { return true }
                let chord = SurfaceChordTyping.chord(input: input, bank: session.playSurfaceTypingBank,
                                                     projectRoot: session.project.key.root, scale: session.project.key.scale)
                let bass = UserDefaults.standard.integer(forKey: "DAWBREAKER.ChordSurface.bass")
                session.playSurfaceHeldChordInputs.insert(input.lowercased())
                hold(code, pitches: chord?.pitches(octave: session.playSurfaceTypingOctave, bass: bass) ?? [], chord: true)
                return true
            }
            if !nitrousTypingActive, !chordTypingActive, let offset = Self.whites[code] ?? Self.blacks[code] {
                guard held[code] == nil else { return true }
                let base = session.playSurfaceOpen ? session.playSurfaceTypingOctave : octave
                let pitch = min(127, max(0, (base + 1) * 12 + offset))
                hold(code, pitches: [pitch])
                return true
            }
            guard code == .keyboardZ || code == .keyboardX else { return false }
            let up = code == .keyboardX
            let now = ProcessInfo.processInfo.systemUptime
            if gate.allow(up ? "Typing octave up" : "Typing octave down", source: source, now: now,
                          gameControllerCanSee: true, repeats: false) {
                if session.playSurfaceOpen {
                    let current = session.playSurfaceTypingOctave
                    session.playSurfaceTypingOctave = min(7, max(-1, current + (up ? 1 : -1)))
                    session.flash("TYPING OCTAVE C\(session.playSurfaceTypingOctave)")
                } else {
                    octave = up ? min(8, octave + 1) : max(-1, octave - 1)
                    session.flash("TYPING OCTAVE C\(octave)")
                }
            }
            return true
        }

        /// A musical-typing key came up: its note ends (true when it was one sounding).
        @discardableResult
        private func typingKeyUp(_ code: UIKeyboardHIDUsage) -> Bool {
            if expressionKeys.remove(code) != nil {
                if code == .keyboardUpArrow || code == .keyboardDownArrow { updatePitchFromKeys() }
                return true
            }
            if let session, session.nitrousPerformance.up("hid:" + String(code.rawValue), session: session) { return true }
            guard let pitches = held.removeValue(forKey: code) else { return false }
            if chordTypingActive, let input = KeyHost.gcInput[code.rawValue] {
                session?.playSurfaceHeldChordInputs.remove(input.lowercased())
            }
            var released: [Int] = []
            for pitch in pitches {
                let count = heldPitchCounts[pitch, default: 1] - 1
                if count <= 0 {
                    heldPitchCounts[pitch] = nil
                    released.append(pitch)
                } else { heldPitchCounts[pitch] = count }
            }
            if chordTypingActive { session?.liveChordOff(released) }
            else { for pitch in released { session?.liveNoteOff(pitch) } }
            return true
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            keysUp(presses, with: event, cancelled: false)
        }

        private func keysUp(_ presses: Set<UIPress>, with event: UIPressesEvent?, cancelled: Bool) {
            let presses = Self.withoutCapsLock(presses)
            if presses.isEmpty { return }
            trackModifiers(presses, down: false, cancelled: cancelled)
            for press in presses {
                if let code = press.key?.keyCode, let input = KeyHost.gcInput[code.rawValue] { FloatingNavVisibility.shared.keyUp(input) }
            }
            var handled = false
            for press in presses {
                guard let key = press.key else { continue }
                if padKeyUp(key.keyCode.rawValue) || typingKeyUp(key.keyCode) { handled = true }
            }
            if !handled {
                if cancelled { super.pressesCancelled(presses, with: event) } else { super.pressesEnded(presses, with: event) }
            }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            keysUp(presses, with: event, cancelled: true)
        }

        private func hold(_ code: UIKeyboardHIDUsage, pitches: [Int], chord: Bool = false) {
            let notes = Array(Set(pitches)).sorted()
            let newNotes = notes.filter { heldPitchCounts[$0, default: 0] == 0 }
            if chord {
                // Retrigger shared pitches at the new chord boundary. Transfer ownership
                // so releasing an older key cannot terminate the newly sounding notes.
                let shared = notes.filter { heldPitchCounts[$0, default: 0] > 0 }
                if !shared.isEmpty {
                    session?.liveChordOff(shared)
                    let sharedSet = Set(shared)
                    for key in Array(held.keys) {
                        held[key]?.removeAll { sharedSet.contains($0) }
                    }
                    for pitch in shared { heldPitchCounts[pitch] = nil }
                }
                guard session?.liveChordOn(notes, velocity: session?.noteVelocity ?? 100) == true else { return }
            } else {
                for pitch in newNotes { session?.liveNoteOn(pitch, velocity: session?.noteVelocity ?? 100) }
            }
            held[code] = notes
            for pitch in notes { heldPitchCounts[pitch, default: 0] += 1 }
        }

        private static let expressionArrowKeys: Set<UIKeyboardHIDUsage> = [
            .keyboardUpArrow, .keyboardDownArrow, .keyboardLeftArrow, .keyboardRightArrow
        ]

        private func updatePitchFromKeys() {
            let up = expressionKeys.contains(.keyboardUpArrow)
            let down = expressionKeys.contains(.keyboardDownArrow)
            session?.setPlaySurfacePitch(up == down ? 8192 : (up ? 16383 : 0))
        }

        private func releaseExpressionKeys() {
            expressionKeys.removeAll(keepingCapacity: true)
            session?.resetPlaySurfaceExpression()
        }

        private func releaseAll(chord: Bool? = nil) {
            releaseExpressionKeys()
            session?.playSurfaceHeldChordInputs.removeAll()
            if let session { session.nitrousPerformance.releaseAll(session: session) }
            if chord ?? chordTypingActive {
                session?.liveChordOff(Array(heldPitchCounts.keys))
            } else {
                for pitch in heldPitchCounts.keys { session?.liveNoteOff(pitch) }
            }
            held.removeAll(keepingCapacity: true)
            heldPitchCounts.removeAll(keepingCapacity: true)
        }

        // MARK: Pad keys

        /// A key went down while pads may have the keys: true when it was a pad's (or a typing
        /// note key silenced under the pads). Either keyboard path may call this for the same
        /// press; a pad plays once (held).
        @discardableResult
        private func padKeyDown(_ hid: Int, modified: Bool, source: Source) -> Bool {
            guard padsActive || breaKingActive, let session, session.renderJob?.background != false else { return false }
            if let first = window?.firstResponderView, first is UITextField || first is UITextView { return false }
            if breaKingActive {
                // BreaKing's 12 pads into the focused track's MIDI input (plays and records);
                // with musical typing on, its other note keys stay silent under the pads.
                guard !modified, let note = BreaKingPadKeys.note(forKeyCode: hid) else {
                    return !modified && typingActive && PadKeys.typingHID.contains(hid)
                }
                if padsHeld[hid] == nil {
                    session.liveNoteOn(note, velocity: session.noteVelocity)
                    padsHeld[hid] = PadPress(note: note)
                }
                return true
            }
            guard let sampler = session.quickSamplerWithKeys, !modified else { return false }
            guard let local = PadKeys.padHID[hid] else {
                return typingActive && PadKeys.typingHID.contains(hid)
            }
            if sampler.patch.hotCuesOn {
                // Hot Cues: a set pad plays its cue, an empty one drops a cue at the playhead.
                if padsHeld[hid] == nil { padsHeld[hid] = session.hotCuePress(sampler, pad: local) ?? PadPress(note: -1, pad: local) }
                return true
            }
            let note = sampler.patch.sliceStartKey + local
            if padsHeld[hid] == nil && note <= 127 && local < sampler.patch.sliceStarts.count {
                session.liveNoteOn(note, velocity: session.noteVelocity)
                padsHeld[hid] = PadPress(note: note)
            }
            return true
        }

        /// A pad key came up: its note ends (true when it was one).
        @discardableResult
        private func padKeyUp(_ hid: Int) -> Bool {
            guard let press = padsHeld.removeValue(forKey: hid) else { return false }
            release(press)
            return true
        }

        private func releasePads() {
            for (_, press) in padsHeld { release(press) }
            padsHeld.removeAll()
        }

        /// A Hot Cue pad's press goes back to its sampler (a Hold pad releases, held nudges end);
        /// any other pad's note ends (-1: an empty Hot Cue pad).
        private func release(_ press: PadPress) {
            if let sampler = press.sampler { session?.hotCueRelease(sampler, press); return }
            if press.note >= 0 { session?.liveNoteOff(press.note) }
        }

        /// ← / → (start) or ⇧← / ⇧→ (end) while a set Hot Cue pad's key is held: that pad's
        /// marker moves (Q-Sampler, `nudgePad`) instead of the arrow's shortcut. True when taken.
        private func padArrow(_ s: Shortcut) -> Bool {
            guard padsActive, s.modifiers.isEmpty || s.modifiers == .shift, let input = KeyHost.input(for: s.key),
                  input == UIKeyCommand.inputLeftArrow || input == UIKeyCommand.inputRightArrow else { return false }
            guard let press = padsHeld.values.first(where: { $0.sampler != nil && $0.pad >= 0 }),
                  let sampler = press.sampler, sampler.patch.hotCuesOn else { return false }
            return sampler.nudgePad(press.pad, s.modifiers == .shift ? .end : .start,
                                    steps: input == UIKeyCommand.inputLeftArrow ? -1 : 1)
        }
    }

    /// Compares characters, not KeyEquivalent values: KeyEquivalent is only Equatable on
    /// iOS 17+, and the app supports iOS 16.
    /// HID usage → the same input string the shortcut table uses (letters lower-case).
    static let gcInput: [Int: String] = {
        var m: [Int: String] = [:]
        for (i, c) in "abcdefghijklmnopqrstuvwxyz".enumerated() { m[4 + i] = String(c) }
        for (i, c) in "1234567890".enumerated() { m[30 + i] = String(c) }
        m[40] = "\r"; m[88] = "\r"                 // Return, keypad Enter
        m[41] = UIKeyCommand.inputEscape
        m[42] = "\u{8}"; m[76] = "\u{8}"           // Delete (backspace), forward delete
        m[43] = "\t"; m[44] = " "
        m[45] = "-"; m[46] = "="; m[47] = "["; m[48] = "]"; m[49] = "\\"
        m[51] = ";"; m[52] = "'"; m[53] = "`"; m[54] = ","; m[55] = "."; m[56] = "/"
        m[79] = UIKeyCommand.inputRightArrow; m[80] = UIKeyCommand.inputLeftArrow
        m[81] = UIKeyCommand.inputDownArrow; m[82] = UIKeyCommand.inputUpArrow
        return m
    }()

    /// Every input string the GameController keyboard can produce.
    static let gcInputs: Set<String> = Set(gcInput.values)

    /// Shortcuts that repeat while the key is held (UIKit's key repeat): the arrows and Undo / Redo.
    /// Window keys (X, E, B…) never repeat, so holding X can't open and close the mixer.
    static func repeatable(_ s: Shortcut) -> Bool {
        guard let i = input(for: s.key) else { return false }
        return [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].contains(i)
            || s.name == "Undo" || s.name == "Redo"
            || (s.modifiers == .shift && (i == "[" || i == "]"))
    }

    /// A press as stored keys (Model/ShortcutBindings.swift); nil for a modifier on its own.
    static func chord(of key: UIKey) -> KeyChord? {
        let name: String
        switch key.keyCode {
        case .keyboardLeftGUI, .keyboardRightGUI, .keyboardLeftShift, .keyboardRightShift, .keyboardLeftAlt, .keyboardRightAlt,
             .keyboardLeftControl, .keyboardRightControl, .keyboardCapsLock: return nil
        case .keyboardSpacebar: name = "space"
        case .keyboardReturnOrEnter, .keypadEnter: name = "return"
        case .keyboardDeleteOrBackspace, .keyboardDeleteForward: name = "delete"
        case .keyboardTab: name = "tab"
        case .keyboardEscape: name = "escape"
        case .keyboardUpArrow: name = "up"
        case .keyboardDownArrow: name = "down"
        case .keyboardLeftArrow: name = "left"
        case .keyboardRightArrow: name = "right"
        default:
            guard let c = key.charactersIgnoringModifiers.lowercased().first, !c.isWhitespace else { return nil }
            name = String(c)
        }
        var m = 0
        if key.modifierFlags.contains(.shift) { m |= KeyChord.shift }
        if key.modifierFlags.contains(.control) { m |= KeyChord.control }
        if key.modifierFlags.contains(.alternate) { m |= KeyChord.option }
        if key.modifierFlags.contains(.command) { m |= KeyChord.command }
        return KeyChord(key: name, modifiers: m)
    }

    static func input(for key: KeyEquivalent) -> String? {
        let c = key.character
        if c == KeyEquivalent.space.character { return " " }
        if c == KeyEquivalent.return.character { return "\r" }
        if c == KeyEquivalent.delete.character { return "\u{8}" }
        if c == KeyEquivalent.escape.character { return UIKeyCommand.inputEscape }
        if c == KeyEquivalent.tab.character { return "\t" }
        if c == KeyEquivalent.leftArrow.character { return UIKeyCommand.inputLeftArrow }
        if c == KeyEquivalent.rightArrow.character { return UIKeyCommand.inputRightArrow }
        if c == KeyEquivalent.upArrow.character { return UIKeyCommand.inputUpArrow }
        if c == KeyEquivalent.downArrow.character { return UIKeyCommand.inputDownArrow }
        return String(c)
    }
}

/// A plug-in's own view may have taken the hardware keyboard (UI/PluginWindowView.swift's
/// touch watch, or a preset load reported by a plug-in whose view shows: AUv3Unit.viewShowing); the key host
/// asks for it back (`KeyHost.HostView.retakeFromPlugin`). Main thread.
enum PluginKeyboard {
    static let mayHaveTakenNotification = Notification.Name("DAWBREAKERPluginMayHaveTakenKeyboard")
    /// Plug-in views on screen now (UI/PluginWindowView.swift's AUViewContainer).
    static var viewsShowing = 0
    /// A plug-in's view arrived this recently: the keyboard is left alone (no first-responder
    /// change, no focus update) until its view has finished connecting.
    static let settleSeconds: TimeInterval = 1.0
    private static var settledAt: TimeInterval = 0
    /// AUViewContainer: a plug-in's view came on screen (window opened or its view attached).
    static func viewArrived() {
        settledAt = ProcessInfo.processInfo.systemUptime + settleSeconds
    }
    /// Seconds until the newest plug-in view has settled (0 once it has).
    static var settleRemaining: TimeInterval {
        max(0, settledAt - ProcessInfo.processInfo.systemUptime)
    }
    static func mayHaveTaken() {
        NotificationCenter.default.post(name: mayHaveTakenNotification, object: nil)
    }
}

/// Space on every screen: the window's root view controller carries its key command, so a press
/// still reaches Play / Stop when another view of the window holds the keyboard (a plug-in
/// window's view, a focused control, a sheet, a text field). UIKit sends the command to the first
/// responder, which is why the action sits on every responder; a text field being typed in gets
/// its space. ⌘Q and Control-Q do nothing, and ⌘Q never quits (CommandQGuard, MainMenuQuit).
enum WindowSpace {
    /// The key host that plays (main thread).
    static weak var host: KeyHost.HostView?

    @MainActor static func install(in window: UIWindow, host: KeyHost.HostView) {
        self.host = host
        CommandQGuard.install()
        MainMenuQuit.remove()      // after SwiftUI has set up its own menu: the removal is the last word
        guard let root = window.rootViewController else { return }
        add(" ", [], #selector(UIResponder.dawbreakerWindowSpace(_:)), to: root)
    }

    @MainActor private static func add(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector, to root: UIViewController) {
        guard !(root.keyCommands ?? []).contains(where: { $0.action == action && $0.input == input }) else { return }
        let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
        command.wantsPriorityOverSystemBehavior = true
        root.addKeyCommand(command)
    }
}

extension UIResponder {
    /// Space from the window's key command (`WindowSpace`).
    @objc func dawbreakerWindowSpace(_ sender: UIKeyCommand) {
        if let text = self as? UIKeyInput, self is UITextField || self is UITextView { text.insertText(" "); return }
        WindowSpace.host?.windowShortcut(KeyChord(key: "space", modifiers: 0))
    }
}

enum KeyboardHolder {
    /// The type of the view holding the keyboard in `window` (the ⌘ Key Readout).
    static func name(in window: UIWindow?) -> String {
        guard let v = window?.firstResponderView else { return "none" }
        return String(describing: type(of: v))
    }
}

private extension UIWindow {
    /// The view holding the keyboard. Asked of UIKit directly (one message to the first
    /// responder) instead of walking every view in the window: the walk visited thousands of
    /// views with a big session and ran every 0.3 s, a regular hitch in scrolling and meters.
    var firstResponderView: UIView? {
        FirstResponderProbe.found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.dawbreakerReportFirstResponder), to: nil, from: nil, for: nil)
        defer { FirstResponderProbe.found = nil }
        guard let v = FirstResponderProbe.found as? UIView, v.window === self else { return nil }
        return v
    }
}

private enum FirstResponderProbe {
    /// Main thread only. Weak, so a probe never keeps a responder alive.
    static weak var found: UIResponder?
}

extension UIResponder {
    /// Sent with a nil target, so UIKit delivers it to the first responder (`firstResponderView`).
    @objc fileprivate func dawbreakerReportFirstResponder() { FirstResponderProbe.found = self }
}

/// One key press, one action. A press can reach the app as a UIKit key command, a raw press and
/// a GameController key, and the old 150 ms window between them wasn't enough: X opened the
/// mixer through one path, building the mixer kept the main thread busy for longer than that,
/// and the late copy from the other path closed it again (the mixer "glitch"). Now:
///   • once the GameController keyboard has delivered a key, it is the only path for every key
///     it can see (it never misses one while the app is in front, and it has no key repeat);
///   • the UIKit paths still carry key repeat for the arrows and Undo / Redo, but never within
///     0.35 s of the GameController firing the same shortcut (that is the same press);
///   • before the GameController has spoken (or for a key it can't see), the first path wins and
///     another path's copy within 0.5 s is dropped, and a window key doesn't repeat (a second
///     press from the same path counts after 0.3 s, so a quick Space-Space still pauses).
/// Pure: checked by the self-test (R KEYS).
struct KeyPressGate {
    var gameControllerSeen = false
    private var last: (name: String, source: KeyHost.HostView.Source, time: TimeInterval)?
    private var lastGameController: [String: TimeInterval] = [:]

    mutating func allow(_ name: String, source: KeyHost.HostView.Source, now: TimeInterval,
                        gameControllerCanSee: Bool, repeats: Bool) -> Bool {
        if source == .gameController {
            gameControllerSeen = true
            lastGameController[name] = now
            // The very first press can reach UIKit first: its GameController copy is the same press.
            if let l = last, l.name == name, l.source != .gameController, now - l.time < 0.5 { return false }
            last = (name, source, now)
            return true
        }
        if gameControllerSeen && gameControllerCanSee {
            // UIKit only adds key repeat here, for keys that repeat, after the press itself.
            guard repeats, let g = lastGameController[name], now - g >= 0.35 else { return false }
            last = (name, source, now)
            return true
        }
        if let l = last, l.name == name {
            if l.source != source, now - l.time < 0.5 { return false }
            if l.source == source, !repeats, now - l.time < 0.3 { return false }
        }
        last = (name, source, now)
        return true
    }
}

/// The key host's keyboard holder while a plug-in's own view shows (`KeyHost.HostView.claim`).
/// A text-input view, because only a text-input responder taking first responder asks the system
/// for the hardware keyboard back from another process. It shows nothing: no on-screen keyboard,
/// no shortcuts bar, no suggestions, and it types nothing. Its presses and key commands go on up
/// to the key host (its superview), which plays them.
final class KeyboardClaim: UIView, UIKeyInput {
    private let noKeyboard = UIView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var canBecomeFirstResponder: Bool { true }
    override var inputView: UIView? { noKeyboard }
    override var inputAccessoryView: UIView? { nil }

    var hasText: Bool { false }
    func insertText(_ text: String) {}
    func deleteBackward() {}

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
}
