// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI
import UIKit

// MARK: - Musical typing (Tyrone, Oct 27)
//
// A hardware keyboard (Magic Keyboard) plays the roll like a MIDI keyboard. Keys go into the
// engine as live notes, so Scale Lock remaps them, they record, the preview synth sounds them
// and the plug-in sends them on to the host's instrument.
//
//   A S D F G H J K L ; '   white keys from C          W E   T Y U   O P   black keys
//   Z / X  octave down / up     C / V  velocity down / up
//
// Off while a name is being typed in PRESETS (the text field has the keyboard then).

struct TypingKeys: UIViewRepresentable {
    @ObservedObject var c: RollController

    func makeUIView(context: Context) -> KeysView {
        let v = KeysView()
        v.controller = c
        return v
    }

    func updateUIView(_ v: KeysView, context: Context) {
        v.controller = c
        v.wantsKeys = c.panel == nil && c.typingEnabled
        if v.wantsKeys, v.window != nil, !v.isFirstResponder {
            DispatchQueue.main.async { v.becomeFirstResponder() }
        }
    }

    final class KeysView: UIView {
        weak var controller: RollController?
        var wantsKeys = true
        private var held: [UIKeyboardHIDUsage: Int] = [:]      // key → MIDI note sounding

        private static let whites: [UIKeyboardHIDUsage: Int] = [
            .keyboardA: 0, .keyboardS: 2, .keyboardD: 4, .keyboardF: 5, .keyboardG: 7, .keyboardH: 9, .keyboardJ: 11,
            .keyboardK: 12, .keyboardL: 14, .keyboardSemicolon: 16, .keyboardQuote: 17,
        ]
        private static let blacks: [UIKeyboardHIDUsage: Int] = [
            .keyboardW: 1, .keyboardE: 3, .keyboardT: 6, .keyboardY: 8, .keyboardU: 10, .keyboardO: 13, .keyboardP: 15,
        ]

        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, wantsKeys { DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() } }
        }

        private func note(for key: UIKeyboardHIDUsage) -> Int? {
            guard let c = controller else { return nil }
            let offset = Self.whites[key] ?? Self.blacks[key]
            guard let offset else { return nil }
            return min(127, max(0, (c.typingOctave + 1) * 12 + offset))
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard wantsKeys, let c = controller else { super.pressesBegan(presses, with: event); return }
            var unhandled = Set<UIPress>()
            for press in presses {
                if let key = press.key, key.keyCode == .keyboardLeftAlt || key.keyCode == .keyboardRightAlt {
                    c.altHeld = true          // ⌥ held: drags and resizes ignore the snap
                    continue
                }
                if let key = press.key, key.keyCode == .keyboardLeftShift || key.keyCode == .keyboardRightShift {
                    c.shiftHeld = true        // ⇧ held: free drag, ⇧ + tap adds to the selection
                    continue
                }
                // Plain keys play; anything with a modifier is a shortcut for the face.
                guard let key = press.key, key.modifierFlags.isDisjoint(with: [.command, .control, .alternate, .shift]) else { unhandled.insert(press); continue }
                let code = key.keyCode
                if let n = note(for: code) {
                    if held[code] == nil {
                        held[code] = n
                        c.keyDown(n, velocity: c.typingVelocity)
                    }
                } else if code == .keyboardZ {
                    c.shiftTypingOctave(-1)
                } else if code == .keyboardX {
                    c.shiftTypingOctave(1)
                } else if code == .keyboardC {
                    c.shiftTypingVelocity(-16)
                } else if code == .keyboardV {
                    c.shiftTypingVelocity(16)
                } else {
                    unhandled.insert(press)
                }
            }
            if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            release(presses, with: event, cancelled: false)
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            release(presses, with: event, cancelled: true)
        }

        private func release(_ presses: Set<UIPress>, with event: UIPressesEvent?, cancelled: Bool) {
            var unhandled = Set<UIPress>()
            for press in presses {
                if let key = press.key, key.keyCode == .keyboardLeftAlt || key.keyCode == .keyboardRightAlt {
                    controller?.altHeld = false
            controller?.shiftHeld = false
                    continue
                }
                if let key = press.key, key.keyCode == .keyboardLeftShift || key.keyCode == .keyboardRightShift {
                    controller?.shiftHeld = false
                    continue
                }
                if let key = press.key, let n = held.removeValue(forKey: key.keyCode) {
                    controller?.keyUp(n)
                } else {
                    unhandled.insert(press)
                }
            }
            if !unhandled.isEmpty {
                if cancelled { super.pressesCancelled(unhandled, with: event) } else { super.pressesEnded(unhandled, with: event) }
            }
        }

        /// Keys still down when the view loses the keyboard (a panel opened) are let go.
        override func resignFirstResponder() -> Bool {
            for (_, n) in held { controller?.keyUp(n) }
            held.removeAll()
            controller?.altHeld = false
            return super.resignFirstResponder()
        }
    }
}
