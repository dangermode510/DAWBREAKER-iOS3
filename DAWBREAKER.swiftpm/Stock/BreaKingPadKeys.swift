// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - BreaKing's pads on the typing keyboard
//
// While BreaKing's window is the front plug-in window (Session.breaKingPadsOwnKeys), twelve
// letter keys play its twelve pads into the focused track, like a MIDI keyboard would: the note
// plays the pad and records when the track is armed.
//
//   Q W E R    pads  9 – 12
//   A S D F    pads  5 – 8
//   Z X C V    pads  1 – 4      (Z = pad 1 = C3, X = pad 2 = C#3, … R = pad 12 = B3)
//
// Keys are read by where they sit on the keyboard (the HID usage), so any keyboard language
// plays the same pads. Only plain presses: Shift, ⌘, ⌥ and ⌃ with these letters stay shortcuts
// (UI/KeyHost.swift). Pure logic, checked on Linux by tools/breaking/check.sh.

enum BreaKingPadKeys {
    /// HID usages of Z X C V A S D F Q W E R: index = pad (0 = pad 1).
    static let codes: [Int] = [29, 27, 6, 25, 4, 22, 7, 9, 20, 26, 8, 21]
    /// The same keys as the shortcut table writes them.
    static let letters: [Character] = ["z", "x", "c", "v", "a", "s", "d", "f", "q", "w", "e", "r"]

    /// The native 4 × 3 pad grid: QWER, ASDF, ZXCV, top to bottom.
    static let graphRows = [[8, 9, 10, 11], [4, 5, 6, 7], [0, 1, 2, 3]]

    /// The pad a key plays (0 = pad 1), nil for any other key.
    static func pad(forKeyCode code: Int) -> Int? { codes.firstIndex(of: code) }

    /// The note a key sends: its pad's own note (pad 1 on C3, then a semitone a pad).
    static func note(forKeyCode code: Int) -> Int? { pad(forKeyCode: code).map { Pad.firstNote + $0 } }

    /// A plain letter shortcut that stands aside while the pads own these keys.
    static func owns(_ character: Character) -> Bool { letters.contains(Character(character.lowercased())) }
}
