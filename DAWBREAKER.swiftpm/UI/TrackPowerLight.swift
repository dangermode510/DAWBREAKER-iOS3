// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Track On/Off: the power light on a track header (Model/TrackPower.swift)
//
// A round soft key with the power glyph: a green lamp while the track is on, a dark unlit key
// while it is off. Tap = Session.toggleTrackPower (every selected track when pressed inside a
// multi-selection). Same look in Classic, Alternate and Glass (NeuCircle follows the theme).
// The lamp's glow is drawn in its own fill (a radial gradient), never a .shadow modifier.

struct TrackPowerLight: View {
    @PaletteWatch() private var palette: ColorPalette
    let trackID: UUID
    let name: String
    /// The track is on (its own switch; a track inside a switched-off stack shows its own).
    let on: Bool
    var size: CGFloat = 24
    @EnvironmentObject var session: Session

    static let lamp = Analog.playGreen

    var body: some View {
        Button { session.toggleTrackPower(trackID) } label: {
            ZStack {
                if on {
                    NeuCircle(style: .inset, fill: TrackPowerLight.lamp, depth: 1.2)
                    Circle().fill(RadialGradient(colors: [Color.white.opacity(0.45), TrackPowerLight.lamp.opacity(0)],
                                                 center: .center, startRadius: 0, endRadius: size * 0.5))
                        .padding(size * 0.12)
                } else {
                    NeuCircle(style: .raised, fill: palette.control, depth: 1.2)
                }
                Image(systemName: "power")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(on ? Color.white : palette.textPrimary.opacity(0.6))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Track On/Off, \(name)")
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// How much of a header or lane shows while its track is off (Logic greys a switched-off track).
enum TrackPowerDim {
    static let opacity: Double = 0.42
    static func of(_ off: Bool) -> Double { off ? opacity : 1 }
}
