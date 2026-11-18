// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Meter leaves
//
// A `ChannelMeter` publishes up to once per display frame (120 a second on a ProMotion iPad).
// Whatever view watches it is rebuilt that often, so only these small leaves watch it; a strip,
// the master, the Fader dock or a track header takes the meter as a plain `let` and hands it
// down. A strip full of knobs, plug-in slots and keys then never rebuilds while music plays.
// The mixer strips' meters go further: they are layer-drawn (UI/LayerMeters.swift) and watch
// nothing in SwiftUI at all.

// In the mixer only the strips on screen have live meters: each leaf there sits in a MeterGate,
// which hands it the resting meter while its strip is off screen. The gate reads its strip's
// MeterShownFlag from the environment (the mixer sets one per strip, MixerStripCell); anywhere
// else the flag is `always` and the gate hands the live meter straight through.

extension ChannelMeter {
    /// A meter that never moves: what an off-screen strip's meters watch.
    static let resting = ChannelMeter()
}

/// Whether the meters of one mixer strip are live (its strip is on screen). Changed only when
/// the strip comes into or leaves the screen.
final class MeterShownFlag: ObservableObject {
    @Published private(set) var on = true
    func set(_ v: Bool) { if v != on { on = v } }
    /// Outside the mixer's row every meter is live.
    static let always = MeterShownFlag()
}

private struct MeterShownKey: EnvironmentKey { static let defaultValue = MeterShownFlag.always }

extension EnvironmentValues {
    /// The flag of the mixer strip a meter leaf is on (`MeterShownFlag.always` elsewhere).
    var meterShown: MeterShownFlag {
        get { self[MeterShownKey.self] }
        set { self[MeterShownKey.self] = newValue }
    }
}

/// Hands `content` the live meter while its strip is on screen and the resting one while it is
/// not, so strips scrolled away cost nothing per frame and a strip scrolled in moves at once.
/// Only the gate and its leaf redraw when the strip comes or goes; the strip itself never does.
struct MeterGate<Content: View>: View {
    @Environment(\.meterShown) private var flag
    let meter: ChannelMeter
    @ViewBuilder let content: (ChannelMeter) -> Content
    init(_ meter: ChannelMeter, @ViewBuilder content: @escaping (ChannelMeter) -> Content) {
        self.meter = meter
        self.content = content
    }
    var body: some View { MeterGateBody(flag: flag, meter: meter, content: content) }
}

private struct MeterGateBody<Content: View>: View {
    @ObservedObject var flag: MeterShownFlag
    let meter: ChannelMeter
    let content: (ChannelMeter) -> Content
    var body: some View { content(flag.on ? meter : ChannelMeter.resting) }
}

/// One side of a channel meter (or the louder of the two).
enum MeterSide { case left, right, louder }

/// An `LEDBar` that reads its own level from the meter: layer-drawn (UI/LayerMeters.swift,
/// LEDLadderView), so a meter tick never redraws SwiftUI.
struct MeterLEDBar: View {
    let meter: ChannelMeter
    var side: MeterSide = .louder
    var segments = 14
    var width: CGFloat = 8
    var scale: EvenMeterScale? = nil

    var body: some View {
        MeterLEDLadder(meter: meter, side: side, segments: segments, width: width, scale: scale)
    }
}

/// The master output's true peak in a value window ("-3.2 dBTP"): the highest inter-sample
/// peak (4× oversampled, BS.1770) since it was last cleared, so it reads what a DAC or an
/// encoder will make of the mix. Red from 0 dBTP up (or after a clip); tap to clear.
struct MeterPeakWindow: View {
    let meter: ChannelMeter
    var width: CGFloat = 110
    /// Publishes only when the text or the red state changes (UI/LayerNeedles.swift).
    @StateObject private var reading = TruePeakReading()

    /// "-3.2 dBTP"; "-∞ dBTP" with nothing measured yet.
    static func text(_ decibels: Double) -> String {
        if decibels <= -89.5 { return "-∞ dBTP" }
        let r = (decibels * 10).rounded() / 10
        return r > 0 ? String(format: "+%.1f dBTP", r) : String(format: "%.1f dBTP", r == 0 ? 0 : r)
    }

    var body: some View {
        ValueWindow(text: reading.text, width: width, color: reading.over ? Hardware.ledRed : Analog.cream)
            .contentShape(Rectangle())
            .onTapGesture { meter.resetClip() }
            .onAppear { reading.follow(meter) }
            .onDisappear { reading.follow(nil) }
            .accessibilityElement()
            .accessibilityLabel("True peak")
            .accessibilityValue(reading.text)
            .accessibilityHint("Tap to clear")
            .accessibilityAddTraits(.isButton)
    }
}

