// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: changing keyboard shortcuts (Model/ShortcutBindings.swift has the rules)

extension Session {
    /// Change on a shortcut's row: the next keys pressed become its keys (UI/KeyHost.swift
    /// catches them while no shortcut fires).
    func captureShortcut(_ name: String) {
        shortcutProblem = nil
        shortcutCapture = name
        NotificationCenter.default.post(name: ShortcutTable.changedNotification, object: nil)
    }

    /// The keys pressed for the shortcut waiting (nil: Esc or Cancel). Keys another shortcut has
    /// are refused with the reason, and the shortcut keeps its keys.
    func finishShortcutCapture(_ chord: KeyChord?) {
        guard let name = shortcutCapture else { return }
        shortcutCapture = nil
        defer { NotificationCenter.default.post(name: ShortcutTable.changedNotification, object: nil) }
        guard let chord, let def = ShortcutTable.defaults.first(where: { $0.name == name })?.chord else { return }
        if let why = ShortcutCustomizing.problem(chord, for: name, current: ShortcutTable.currentChords) {
            shortcutProblem = why
            flash(why.uppercased())
            return
        }
        AppSettings.shared.shortcutOverrides = ShortcutCustomizing.setting(chord, for: name, default: def, in: AppSettings.shared.shortcutOverrides)
        shortcutProblem = nil
        flash("\(name.uppercased()) — \(chord.label.uppercased())")
    }

    func resetShortcut(_ name: String) {
        guard let chord = ShortcutTable.defaults.first(where: { $0.name == name })?.chord else { return }
        if let why = ShortcutCustomizing.problem(chord, for: name, current: ShortcutTable.currentChords) {
            shortcutProblem = why
            flash(why.uppercased())
            return
        }
        shortcutProblem = nil
        AppSettings.shared.shortcutOverrides[name] = nil
        NotificationCenter.default.post(name: ShortcutTable.changedNotification, object: nil)
    }

    func resetAllShortcuts() {
        AppSettings.shared.shortcutOverrides = [:]
        shortcutProblem = nil
        NotificationCenter.default.post(name: ShortcutTable.changedNotification, object: nil)
    }
}
