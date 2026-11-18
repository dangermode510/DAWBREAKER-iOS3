// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The mixer strip's console ON key (Model/ChannelConsole.swift)
//
// One ON / OFF key beside each strip's collapse key. Lit green while the channel's built-in
// console (Console E + the E-series DESK section) is in; tap = off (skipped entirely, clean
// pass-through, settings kept), tap again = on. One undo step each. Off, the strip builds no
// console section at all (MixerStripState.consoleOn): no knobs, no gain-reduction meters,
// nothing to lay out, redraw or tear down. Switching it redraws that strip only.

/// The Alternate strip's key: beside the CONSOLE E show / fold key, there whether the Console E
/// section is open or folded.
struct ConsolePowerKeyAlt: View {
    let channelID: UUID
    @ObservedObject var live: ParameterLive
    var width: CGFloat = 46
    var height: CGFloat = 28
    @SessionRef private var session: Session

    var body: some View {
        let on = live.value <= 0.5
        Button {
            // ON brings the Console E section in on this strip (opened if it was folded); OFF
            // takes it away. Its knobs keep their settings either way.
            Motion.run(.folder) {
                session.setConsoleOn(channelID, !on)
                if !on { session.setConsoleOpen(true, tracks: [channelID]) }
            }
        } label: {
            AltKeyFace(lit: on, tint: AltShell.playGreen, width: width, height: height, corner: 6, whiteInk: true) {
                Text(on ? "ON" : "OFF").font(.system(size: 11, weight: .bold))
            }
        }
        .shellKeyPress()
        .accessibilityLabel("Channel console")
        .accessibilityValue(on ? "On" : "Off")
    }
}

