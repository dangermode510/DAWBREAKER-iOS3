// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Custom keyboard shortcuts (pure rules)
//
// Settings › Keyboard Shortcuts: any shortcut can be given other keys. Press Change on its row,
// then the keys (Esc cancels); Reset puts one back, Reset All every one. The change is kept on
// this iPad (AppSettings.shortcutOverrides, by the shortcut's name) and the key commands are
// published again at once (UI/KeyHost.swift). Rules:
// - A shortcut's keys can't be another's (piano roll shortcuts may share keys with app-wide
//   ones, as ⌘T does: the roll's runs while the roll has the key focus), and can't be a lone
//   modifier.
// - ⌘Q is kept for Quick Quantize (the window's own guard routes it), and Play / Stop, Go to
//   Beginning, Delete selection and Quick Quantize keep their keys: the raw-key fallbacks that
//   rescue them when a control swallows a key command are tied to Space, Return and Delete.
// - Plain letters are allowed; like the built-in ones they stand aside while the letters play
//   notes (Musical Typing, BreaKing's pads).
// UI/Shortcuts.swift turns these into SwiftUI keys; this file is checked on Linux by
// tools/shortcuts/check.sh.

/// A key and its modifiers, stored by name: a lowercase character, or one of `KeyChord.specials`.
struct KeyChord: Codable, Equatable, Hashable {
    var key: String
    /// `KeyChord.shift | control | option | command`.
    var modifiers: Int

    static let shift = 1, control = 2, option = 4, command = 8
    static let specials = ["space", "return", "delete", "tab", "escape", "up", "down", "left", "right"]

    init(key: String, modifiers: Int) {
        self.key = KeyChord.specials.contains(key) ? key : key.lowercased()
        self.modifiers = modifiers & 15
    }

    /// How the list shows it, the same way the built-in labels read: "Shift-Cmd-S", "Ctrl-X", "Space", "↑".
    var label: String {
        var parts: [String] = []
        if modifiers & KeyChord.control != 0 { parts.append("Ctrl") }
        if modifiers & KeyChord.option != 0 { parts.append("Opt") }
        if modifiers & KeyChord.shift != 0 { parts.append("Shift") }
        if modifiers & KeyChord.command != 0 { parts.append("Cmd") }
        let name: String
        switch key {
        case "space": name = "Space"
        case "return": name = "Return"
        case "delete": name = "Delete"
        case "tab": name = "Tab"
        case "escape": name = "Esc"
        case "up": name = "↑"
        case "down": name = "↓"
        case "left": name = "←"
        case "right": name = "→"
        default: name = key.uppercased()
        }
        return (parts + [name]).joined(separator: "-")
    }
}

enum ShortcutCustomizing {
    /// Shortcuts whose keys stay as they are (see the file comment).
    static let fixed: Set<String> = ["Play / Stop", "Go to Beginning", "Delete selection", "Quick Quantize (piano roll)"]
    /// ⌘Q belongs to Quick Quantize.
    static let quantizeChord = KeyChord(key: "q", modifiers: KeyChord.command)

    static func isRollOnly(_ name: String) -> Bool { name.hasSuffix("(piano roll)") }

    /// Every shortcut's keys: the defaults with this iPad's changes over them.
    static func effective(defaults: [(name: String, chord: KeyChord)], overrides: [String: KeyChord]) -> [String: KeyChord] {
        var out: [String: KeyChord] = [:]
        for d in defaults { out[d.name] = fixed.contains(d.name) ? d.chord : (overrides[d.name] ?? d.chord) }
        return out
    }

    /// Why `chord` can't be `name`'s keys, or nil when it can. `current` is every shortcut's keys now.
    static func problem(_ chord: KeyChord, for name: String, current: [String: KeyChord]) -> String? {
        if fixed.contains(name) { return "\(name) keeps its keys" }
        if chord.key.isEmpty || chord.key == "escape" { return "Press a key with the modifiers" }
        if chord == quantizeChord { return "Cmd-Q is kept for Quick Quantize" }
        let clash = current.filter { $0.key != name && $0.value == chord && isRollOnly($0.key) == isRollOnly(name) }
            .map(\.key).sorted().first
        if let clash { return "\(chord.label) is already \(clash)" }
        return nil
    }

    /// The overrides after giving `name` the keys `chord` (a chord equal to the default removes
    /// the override, so Reset and "set back by hand" are the same).
    static func setting(_ chord: KeyChord, for name: String, default def: KeyChord, in overrides: [String: KeyChord]) -> [String: KeyChord] {
        var o = overrides
        o[name] = chord == def ? nil : chord
        return o
    }
}

// MARK: - Command palette search (pure)

/// ⌘K's list, searched as typed: every word typed must start a word of the entry's title (or
/// its keys' label, or a word in its group); entries whose title starts with the text come
/// first, then the rest in their list order.
enum CommandSearch {
    static func words(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    static func matches(_ query: String, title: String, extra: String = "") -> Bool {
        let wanted = words(query)
        guard !wanted.isEmpty else { return true }
        let have = words(title) + words(extra)
        return wanted.allSatisfy { w in have.contains { $0.hasPrefix(w) } }
    }

    /// The indexes of `titles` (with `extras`) that match, best first.
    static func rank(_ query: String, titles: [String], extras: [String]) -> [Int] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let hits = titles.indices.filter { matches(q, title: titles[$0], extra: $0 < extras.count ? extras[$0] : "") }
        guard !q.isEmpty else { return hits }
        let starts = hits.filter { titles[$0].lowercased().hasPrefix(q) }
        return starts + hits.filter { !starts.contains($0) }
    }
}
