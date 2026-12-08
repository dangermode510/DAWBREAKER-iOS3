// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Pads on the typing keyboard (pure rules)
//
// While a Q-Sampler with HOT CUES on (its Hot Cue pads 1–16), or in SLICE with Map to Keys (its
// slices), is the front plug-in window, sixteen keys play it, laid out like a pad grid (pad 1
// bottom left, as the face's Hot Cue pads sit):
//
//      1  2  3  4        pads   13 14 15 16
//      Q  W  E  R        pads    9 10 11 12
//      A  S  D  F        pads    5  6  7  8
//      Z  X  C  V        pads    1  2  3  4
//
// Those keys stand aside from their usual shortcuts (C Cycle, R Record, X Mixer…) only while the
// window is in front; every other key keeps its shortcut, and Space is always Play / Stop. With
// musical typing on, the 16 keys are pads and the typing keyboard's other note keys (G H J K L ; '
// T Y U O) do nothing, so no stray note plays under the pads. Keys are read by where they sit (the
// HID usage), not by the letter they type, so every keyboard language plays the same pads. Only
// plain presses count: with ⌘, ⌥, ⌃ or Shift held a key is its shortcut. UIKit side in
// UI/KeyHost.swift, the session side in Model/Session+PadKeys.swift.

enum PadKeys {
    /// HID usage → pad (0 … 15).
    static let padHID: [Int: Int] = [
        29: 0, 27: 1, 6: 2, 25: 3,        // Z X C V
        4: 4, 22: 5, 7: 6, 9: 7,          // A S D F
        20: 8, 26: 9, 8: 10, 21: 11,      // Q W E R
        30: 12, 31: 13, 32: 14, 33: 15,   // 1 2 3 4
    ]
    /// The key each pad sits on (what the slices are labelled), pad 1 first.
    static let padLetters = ["Z", "X", "C", "V", "A", "S", "D", "F", "Q", "W", "E", "R", "1", "2", "3", "4"]

    /// The typing keyboard's note and octave keys (UI/KeyHost.swift: A S D F G H J K L ; ' white,
    /// W E T Y U O black, Z / X octave).
    static let typingHID: Set<Int> = [4, 22, 7, 9, 10, 11, 13, 14, 15, 51, 52, 26, 8, 23, 28, 24, 18, 29, 27]

    /// The shortcut inputs (the shortcut table's lower-case strings) that stand aside while the
    /// pads have the keys: the 16 pad letters and digits.
    static let shortcutInputs: Set<String> = Set(padLetters.map { $0.lowercased() })

    /// Does a plain shortcut on `input` stand aside while the pads have the keys?
    static func standsAside(input: String, modified: Bool) -> Bool {
        !modified && shortcutInputs.contains(input.lowercased())
    }
}
