// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The channel console's on / off key (2026-11-08)
//
// Every mixer strip has an ON key for its built-in console: the Alternate strip's Console E
// section and the Classic strip's E-series channel section (DESK). Off takes BOTH built-in
// consoles out of the channel: their DSP is skipped entirely (no CPU, the audio passes through
// untouched, the gain-reduction meters rest at 0), and every knob keeps its setting for when it
// comes back on. The state is one more value in the channel's `console` values, so saving,
// undo / redo, Copy / Paste Channel Strip Setting and channel patches carry it unchanged.
// Absent (every project made before the key) = on. A NEW channel starts with it off
// (`newChannel`, used by Track's initialiser and by Reset Channel Strip): the power key turns
// it on.

enum ChannelConsole {
    /// 1 = the channel's built-in consoles are off. Not a DESK id ("desk.") nor a Console E one
    /// ("consolee."), so neither DSP ever reads it.
    static let offID: ParameterID = "console.off"

    /// True while the channel's console is switched off.
    static func isOff(_ values: ParameterValues) -> Bool { (values[offID] ?? 0) > 0.5 }

    /// The console values a new channel starts with: powered off, every knob at its default.
    static let newChannel: ParameterValues = [offID: 1]

    /// The stored value for a key position.
    static func value(on: Bool) -> Double { on ? 0 : 1 }

    /// The readout for the key: "ON" / "OFF".
    static func text(_ value: Double) -> String { value > 0.5 ? "OFF" : "ON" }
}

extension Session {
    /// The strip's console ON key: one undo step ("Console On" / "Console Off").
    func setConsoleOn(_ channelID: UUID, _ on: Bool) {
        beginGesture()
        setParameter(instance: channelID, ChannelConsole.offID, value: ChannelConsole.value(on: on))
        endGesture(label: on ? "Console On" : "Console Off")
    }
}
