// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import GameController
import SwiftUI
import UIKit

// MARK: - Hardware keyboard: shortcuts + musical typing
//
// One UIKit responder owns the hardware keyboard. It sits behind the whole window, becomes
// first responder whenever nothing else (a text field) has the keyboard, and:
//   • publishes the ShortcutTable as UIKeyCommands (reliable on iPadOS, unlike hidden buttons);
//   • while the Play Surface is open, or the editor's TYPING is on for a MIDI track, turns
//     letter keys into notes (key down = note on, key up = note off) and suspends every
//     plain-letter shortcut, so typing a melody never toggles the mixer.
//
//   A S D F G H J K L ; '   white keys from C          W E   T Y U   O   black keys
//   (P always opens / closes the Play Surface and C always toggles Cycle, so neither is a note)
//   Z / X  octave down / up     (velocity: the VEL slider in the piano roll header)

struct KeyHost: UIViewRepresentable {
    @ObservedObject var session: Session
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
        v.typingActive = session.typingOwnsKeys
        v.suspendAll = session.playSurfaceOpen
        v.reclaimIfNeeded()
    }

    final class HostView: UIView {
        var perform: ((Shortcut) -> Void)?
        weak var session: Session? { didSet { focusProbe.session = session } }
        var typingActive = false {
            didSet {
                guard typingActive != oldValue else { return }
                if !typingActive { releaseAll() }
                refreshKeyCommands()
                session?.flash(typingActive ? "TYPING KEYBOARD ON — A S D F… PLAY NOTES" : "TYPING KEYBOARD OFF")
            }
        }
        var suspendAll = false { didSet { if suspendAll != oldValue { refreshKeyCommands() } } }

        /// UIKit caches a responder's key commands; letting go of first responder and taking it
        /// back makes it ask again, so letters stop being shortcuts the moment typing turns on.
        private func refreshKeyCommands() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                if self.isFirstResponder { _ = self.resignFirstResponder() }
                _ = self.becomeFirstResponder()
            }
        }
        private var held: [UIKeyboardHIDUsage: Int] = [:]
        private var octave = 4
        private var observers: [NSObjectProtocol] = []

        override var canBecomeFirstResponder: Bool { true }

        /// Moves the key focus to the window a touch lands in (UI/KeyFocusViews.swift).
        private let focusProbe = KeyFocusTouchProbe(target: nil, action: nil)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            if focusProbe.view !== window { window.addGestureRecognizer(focusProbe) }
            reclaimIfNeeded()
            installGameControllerKeyboard()
            if observers.isEmpty {
                let c = NotificationCenter.default
                for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
                             UIResponder.keyboardDidHideNotification, UIApplication.didBecomeActiveNotification] {
                    observers.append(c.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.reclaimIfNeeded() })
                }
            }
        }

        deinit {
            for o in observers { NotificationCenter.default.removeObserver(o) }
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
            if newWindow != nil {
                reclaimTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.reclaimIfNeeded() }
            }
        }

        /// Take the keyboard back unless a text field has it.
        func reclaimIfNeeded() {
            guard window != nil, !isFirstResponder else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                if let first = self.window?.firstResponderView, first is UITextField || first is UITextView { return }
                self.becomeFirstResponder()
            }
        }

        // MARK: Shortcuts

        override var keyCommands: [UIKeyCommand]? {
            var out: [UIKeyCommand] = []
            // Space (play/stop), Return (to start) and Delete always work, even while the Play
            // Surface has suspended every other shortcut.
            for s in ShortcutTable.all where !(typingActive && s.isPlainLetter && !KeyHost.transportNames.contains(s.name))
                && (!suspendAll || KeyHost.liveWithPlaySurface.contains(s.name)) {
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
            if typingActive && s.isPlainLetter { return }     // a stale cached command: that letter is a note now
            fireOnce(s, source: .keyCommand)
        }

        /// One key press can arrive up to three ways (UIKit key command, the raw press, and the
        /// GameController keyboard); `KeyPressGate` lets exactly one of them through.
        enum Source { case keyCommand, press, gameController }
        private var gate = KeyPressGate()
        private func fireOnce(_ s: Shortcut, source: Source) {
            let mappable = KeyHost.input(for: s.key).map { KeyHost.gcInputs.contains($0.lowercased()) } ?? false
            guard gate.allow(s.name, source: source, now: ProcessInfo.processInfo.systemUptime,
                             gameControllerCanSee: mappable, repeats: KeyHost.repeatable(s)) else { return }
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
                DispatchQueue.main.async { self.gate.gameControllerSeen = true }
                // ⌘ held: the picked tool (Session.setCmdHeld). ⌥: the tool pie, ⌥-drag copy,
                // ⌥-scroll zoom (Session.setOptionHeld).
                if keyCode == .leftGUI || keyCode == .rightGUI {
                    let held = pressed || keyboard.button(forKeyCode: keyCode == .leftGUI ? .rightGUI : .leftGUI)?.isPressed == true
                    DispatchQueue.main.async { self.session?.setCmdHeld(held) }
                    return
                }
                if keyCode == .leftAlt || keyCode == .rightAlt {
                    let held = pressed || keyboard.button(forKeyCode: keyCode == .leftAlt ? .rightAlt : .leftAlt)?.isPressed == true
                    DispatchQueue.main.async { self.session?.setOptionHeld(held) }
                    return
                }
                guard pressed else { return }
                let modifierKey = [GCKeyCode.leftShift, .rightShift, .leftControl, .rightControl].contains(keyCode)
                DispatchQueue.main.async {
                    // Any other key: with ⌥ held it is an ⌥ shortcut, not a look for the pie.
                    if !modifierKey { self.session?.keyPressedWithModifier() }
                    self.handleGameControllerKey(keyboard, keyCode)
                }
            }
        }

        private func handleGameControllerKey(_ keyboard: GCKeyboardInput, _ keyCode: GCKeyCode) {
            if let first = window?.firstResponderView,
               first is UITextField || first is UITextView { return }
            guard let input = KeyHost.gcInput[Int(keyCode.rawValue)] else { return }
            func down(_ codes: [GCKeyCode]) -> Bool { codes.contains { keyboard.button(forKeyCode: $0)?.isPressed == true } }
            var mods: EventModifiers = []
            if down([.leftGUI, .rightGUI]) { mods.insert(.command) }
            if down([.leftShift, .rightShift]) { mods.insert(.shift) }
            if down([.leftAlt, .rightAlt]) { mods.insert(.option) }
            if down([.leftControl, .rightControl]) { mods.insert(.control) }
            guard let s = ShortcutTable.all.first(where: { sc in
                KeyHost.input(for: sc.key)?.lowercased() == input && sc.modifiers == mods
            }) else { return }
            if typingActive && s.isPlainLetter && !KeyHost.transportNames.contains(s.name) { return }   // piano keys now (P stays the Play Surface key)
            if suspendAll && !KeyHost.liveWithPlaySurface.contains(s.name) { return }
            fireOnce(s, source: .gameController)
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
        private func trackModifiers(_ presses: Set<UIPress>, down: Bool) {
            for press in presses {
                guard let code = press.key?.keyCode else { continue }
                if code == .keyboardLeftGUI || code == .keyboardRightGUI { session?.setCmdHeld(down) }
                if code == .keyboardLeftAlt || code == .keyboardRightAlt { session?.setOptionHeld(down); continue }
                let modifiers: [UIKeyboardHIDUsage] = [.keyboardLeftGUI, .keyboardRightGUI, .keyboardLeftShift, .keyboardRightShift,
                                                       .keyboardLeftControl, .keyboardRightControl]
                if down && !modifiers.contains(code) { session?.keyPressedWithModifier() }
                if code == .keyboardLeftShift || code == .keyboardRightShift { session?.shiftHeld = down; KnobTurn.fineKeyDown = down }
            }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            trackModifiers(presses, down: true)
            // A background render (Freeze / Bounce / Join) owns the transport and the graph.
            if session?.renderJob != nil { super.pressesBegan(presses, with: event); return }
            // Fallback for Space, Return/Enter and Delete: if a focused control (a Play Surface
            // pad, a menu) swallowed the key command, the raw key still does its job.
            for press in presses {
                guard let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty else { continue }
                let name: String?
                switch key.keyCode {
                case .keyboardSpacebar: name = "Play / Stop"
                case .keyboardReturnOrEnter, .keypadEnter: name = "Go to Beginning"
                case .keyboardDeleteOrBackspace, .keyboardDeleteForward: name = "Delete selection"
                default: name = nil
                }
                if let name, let s = ShortcutTable.all.first(where: { $0.name == name }) {
                    fireOnce(s, source: .press)
                    return
                }
            }
            guard typingActive else { super.pressesBegan(presses, with: event); return }
            var handled = false
            for press in presses {
                guard let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty else { continue }
                let code = key.keyCode
                if let offset = Self.whites[code] ?? Self.blacks[code] {
                    guard held[code] == nil else { handled = true; continue }
                    let pitch = min(127, max(0, (octave + 1) * 12 + offset))
                    held[code] = pitch
                    session?.liveNoteOn(pitch, velocity: session?.noteVelocity ?? 100)   // the VEL slider's value
                    handled = true
                } else if code == .keyboardZ { octave = max(-1, octave - 1); session?.flash("TYPING OCTAVE C\(octave)"); handled = true }
                else if code == .keyboardX { octave = min(8, octave + 1); session?.flash("TYPING OCTAVE C\(octave)"); handled = true }

            }
            if !handled { super.pressesBegan(presses, with: event) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            trackModifiers(presses, down: false)
            var handled = false
            for press in presses {
                guard let key = press.key, let pitch = held.removeValue(forKey: key.keyCode) else { continue }
                session?.liveNoteOff(pitch)
                handled = true
            }
            if !handled { super.pressesEnded(presses, with: event) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            pressesEnded(presses, with: event)
        }

        private func releaseAll() {
            for (_, pitch) in held { session?.liveNoteOff(pitch) }
            held.removeAll()
        }
    }

    /// Compares characters, not KeyEquivalent values: KeyEquivalent is only Equatable on
    /// iOS 17+, and the app supports iOS 16.
    /// Always live, even while the Play Surface or musical typing owns the letter keys:
    /// Space, Return, R (record, with its count-in), C (Cycle) and P (the Play Surface itself, so
    /// P always opens AND closes it). R and C are not typing notes, so they stay transport keys.
    static let transportNames: Set<String> = ["Play / Stop", "Go to Beginning", "Record", "Cycle Mode", "Play Surfaces (Keyboard)"]

    /// Live while the Play Surface is open: the transport keys plus Delete, so whatever is
    /// selected (notes, clips, automation points, tracks) can still be deleted with the keyboard
    /// on screen. Delete is never a typing note, so it can't clash with musical typing.
    static let liveWithPlaySurface: Set<String> = transportNames.union(["Delete selection"])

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
