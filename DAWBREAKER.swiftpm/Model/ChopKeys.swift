// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER on the typing keyboard (pure rules)
//
// While a KARATE SAMPLER window is open (shown on the focused track, not tucked away), sixteen keys
// play the shown bank's pads, laid out like the pads on its face (pad 1 bottom left):
//
//      1  2  3  4        pads 13 14 15 16
//      Q  W  E  R        pads  9 10 11 12
//      A  S  D  F        pads  5  6  7  8
//      Z  X  C  V        pads  1  2  3  4
//
//   [ / ]      the bank before / after (BANK 1 … 4)
//   ← / →      the selected pad's cut, one snap step (the Tracks area's Snap) earlier / later
//   Space      Play / Stop, always (never a pad, whatever is open)
//
// Those keys stand aside from their usual shortcuts (C Cycle, R Record, X Mixer…) only while the
// window is open; every other key keeps its shortcut. With musical typing on, the 16 keys are pads
// and the typing keyboard's other note keys (G H J K L ; ' T Y U O) do nothing, so no stray note
// plays under the pads. Keys are read by where they sit (the HID usage), not by the letter they
// type, so every keyboard language plays the same pads. Only plain presses count: with ⌘, ⌥, ⌃ or
// Shift held a key is its shortcut. UIKit side in UI/KeyHost.swift, the session side in
// Model/Session+ChopKeys.swift; checked by R CHOP KEYS (Tests/ChopKeysSelfTest.swift).

enum ChopKeys {
    /// HID usage → pad of the shown bank (0 … 15).
    static let padHID: [Int: Int] = [
        29: 0, 27: 1, 6: 2, 25: 3,        // Z X C V
        4: 4, 22: 5, 7: 6, 9: 7,          // A S D F
        20: 8, 26: 9, 8: 10, 21: 11,      // Q W E R
        30: 12, 31: 13, 32: 14, 33: 15,   // 1 2 3 4
    ]
    /// The key each pad sits on (what the pads on the face are labelled), pad 1 first.
    static let padLetters = ["Z", "X", "C", "V", "A", "S", "D", "F", "Q", "W", "E", "R", "1", "2", "3", "4"]

    static let bankDownHID = 47      // [
    static let bankUpHID = 48        // ]
    static let rightHID = 79
    static let leftHID = 80
    static let spaceHID = 44

    /// The typing keyboard's note and octave keys (UI/KeyHost.swift: A S D F G H J K L ; ' white,
    /// W E T Y U O black, Z / X octave).
    static let typingHID: Set<Int> = [4, 22, 7, 9, 10, 11, 13, 14, 15, 51, 52, 26, 8, 23, 28, 24, 18, 29, 27]

    enum Role: Equatable {
        /// A pad of the shown bank (0 … 15).
        case pad(Int)
        case bankDown, bankUp
        case cutLeft, cutRight
        /// A typing-keyboard key with nothing to do while the pads have the keys.
        case blocked
        /// Not KARATE SAMPLER's: the key does what it always does.
        case none
    }

    /// What a key does while a KARATE SAMPLER window has the keys. `modified` = ⌘, ⌥, ⌃ or Shift held;
    /// `typing` = musical typing is on.
    static func role(hid: Int, modified: Bool, typing: Bool) -> Role {
        guard !modified, hid != spaceHID else { return .none }
        if let p = padHID[hid] { return .pad(p) }
        switch hid {
        case bankDownHID: return .bankDown
        case bankUpHID: return .bankUp
        case leftHID: return .cutLeft
        case rightHID: return .cutRight
        default: return typing && typingHID.contains(hid) ? .blocked : .none
        }
    }

    /// The shortcut inputs (the shortcut table's lower-case strings) that stand aside while the
    /// pads have the keys: the 16 pad letters and digits and [ ]; the arrows are matched by the
    /// key host itself.
    static let shortcutInputs: Set<String> = Set(padLetters.map { $0.lowercased() } + ["[", "]"])

    /// Does a plain shortcut on `input` stand aside while the pads have the keys?
    static func standsAside(input: String, modified: Bool, arrow: (left: Bool, right: Bool) = (false, false)) -> Bool {
        guard !modified else { return false }
        return shortcutInputs.contains(input.lowercased()) || arrow.left || arrow.right
    }

    /// The bank [ or ] moves to, from `bank` (0 … 3): stops at the ends.
    static func bank(from bank: Int, up: Bool, count: Int = 4) -> Int {
        min(max(bank + (up ? 1 : -1), 0), max(count - 1, 0))
    }
}
