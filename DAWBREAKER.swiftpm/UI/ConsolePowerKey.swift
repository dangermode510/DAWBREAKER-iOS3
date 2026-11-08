// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The mixer strip's console ON key (Model/ChannelConsole.swift)
//
// Lit green while the channel's built-in console (Console E + the E-series DESK section) is in;
// tap = off (skipped entirely, clean pass-through, settings kept), tap again = on. One undo step
// each. Only this key watches its value, so switching it redraws nothing else on the strip
// except the dimmed sections that read it.

/// The Classic strip's key: sits beside COLLAPSE, so it shows whether the channel section is open or not.
struct ConsolePowerKeyClassic: View {
    let channelID: UUID
    var width: CGFloat = 30
    var height: CGFloat = 16
    @EnvironmentObject var session: Session

    var body: some View {
        ConsolePowerKeyClassicBody(live: session.live(instance: channelID, parameter: ChannelConsole.offID),
                                   channelID: channelID, width: width, height: height)
    }
}

private struct ConsolePowerKeyClassicBody: View {
    @ObservedObject var live: ParameterLive
    let channelID: UUID
    let width: CGFloat
    let height: CGFloat
    @EnvironmentObject var session: Session

    var body: some View {
        let on = live.value <= 0.5
        Button { session.setConsoleOn(channelID, !on) } label: {
            IlluminatedKey(title: on ? "ON" : "OFF", lit: on, litColor: Analog.midiGreen.darker(0.15), width: width, height: height, dark: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Channel console, Console E and E-series section")
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The Alternate strip's key: a full-width row under CONSOLE E / DESK, there whether the Console E
/// section is open or folded.
struct ConsolePowerKeyAlt: View {
    let channelID: UUID
    var height: CGFloat = 28
    @EnvironmentObject var session: Session

    var body: some View {
        ConsolePowerKeyAltBody(live: session.live(instance: channelID, parameter: ChannelConsole.offID),
                               channelID: channelID, height: height)
    }
}

private struct ConsolePowerKeyAltBody: View {
    @ObservedObject var live: ParameterLive
    let channelID: UUID
    let height: CGFloat
    @EnvironmentObject var session: Session

    var body: some View {
        let on = live.value <= 0.5
        Button { session.setConsoleOn(channelID, !on) } label: {
            AltKeyFace(lit: on, tint: AltShell.playGreen, height: height, corner: 6, whiteInk: true) {
                HStack(spacing: 6) {
                    Image(systemName: "power").font(.system(size: 11, weight: .bold))
                    Text(on ? "CONSOLE ON" : "CONSOLE OFF").font(.system(size: 12, weight: .bold)).kerning(0.5)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Channel console, Console E and DESK")
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// Dims a console section while the strip's console is off (its knobs still turn and keep their
/// settings; they just aren't heard). Observes only the key's value.
struct ConsoleOffDim: ViewModifier {
    @ObservedObject var live: ParameterLive
    func body(content: Content) -> some View {
        content.opacity(live.value > 0.5 ? 0.45 : 1)
    }
}
