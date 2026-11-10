// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Meter leaves
//
// A `ChannelMeter` publishes up to once per display frame (120 a second on a ProMotion iPad).
// Whatever view watches it is rebuilt that often, so only these small leaves watch it; a strip,
// the master, the Fader dock or a track header takes the meter as a plain `let` and hands it
// down. A strip full of knobs, plug-in slots and keys then never rebuilds while music plays.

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

/// An `LEDBar` that reads its own level from the meter.
struct MeterLEDBar: View {
    @ObservedObject var meter: ChannelMeter
    var side: MeterSide = .louder
    var segments = 14
    var width: CGFloat = 8
    var scale: EvenMeterScale? = nil

    var body: some View {
        let dB: Double = {
            switch side {
            case .left: return meter.leftDecibels
            case .right: return meter.rightDecibels
            case .louder: return max(meter.leftDecibels, meter.rightDecibels)
            }
        }()
        LEDBar(decibels: dB, segments: segments, width: width, scale: scale)
    }
}

/// The master output's true peak in a value window ("-3.2 dBTP"): the highest inter-sample
/// peak (4× oversampled, BS.1770) since it was last cleared, so it reads what a DAC or an
/// encoder will make of the mix. Red from 0 dBTP up (or after a clip); tap to clear.
struct MeterPeakWindow: View {
    @ObservedObject var meter: ChannelMeter
    var width: CGFloat = 110

    /// "-3.2 dBTP"; "-∞ dBTP" with nothing measured yet.
    static func text(_ decibels: Double) -> String {
        if decibels <= -89.5 { return "-∞ dBTP" }
        let r = (decibels * 10).rounded() / 10
        return r > 0 ? String(format: "+%.1f dBTP", r) : String(format: "%.1f dBTP", r == 0 ? 0 : r)
    }

    var body: some View {
        let tp = meter.truePeakHoldDecibels
        let over = tp >= 0 || meter.clipped
        ValueWindow(text: MeterPeakWindow.text(tp), width: width, color: over ? Hardware.ledRed : Analog.cream)
            .contentShape(Rectangle())
            .onTapGesture { meter.resetClip() }
            .accessibilityElement()
            .accessibilityLabel("True peak")
            .accessibilityValue(MeterPeakWindow.text(tp))
            .accessibilityHint("Tap to clear")
            .accessibilityAddTraits(.isButton)
    }
}

/// A console strip's COMP or GATE lamp column: green while the section is in, yellow past 2 dB
/// of gain reduction, red past 6 dB. Only the lamp watches the meter.
struct ConsoleGRLamp: View {
    let label: String
    let on: Bool
    @ObservedObject var meter: ChannelMeter

    var body: some View {
        let gr = meter.consoleGR
        VStack(spacing: 1) {
            Text(label).font(.system(size: 5, weight: .bold)).foregroundStyle(Analog.engraving)
            VStack(spacing: 1) {
                Circle().fill(on && gr > 6 ? Analog.recordRed : Analog.recordRed.opacity(0.15)).frame(width: 6, height: 6)
                Circle().fill(on && gr > 2 ? Color.yellow : Color.yellow.opacity(0.15)).frame(width: 6, height: 6)
                Circle().fill(on ? Analog.midiGreen : Analog.midiGreen.opacity(0.15)).frame(width: 6, height: 6)
            }
            .padding(2).background(RoundedRectangle(cornerRadius: 1).fill(Hardware.shade(0.85)))
        }
    }
}

/// The master OUT ladder's printed scale: each label at the height where `LEDBar` (with
/// `EvenMeterScale.masterOut`) lights for it. Static: never watches the meter.
struct MasterOutScaleLabels: View {
    var body: some View {
        GeometryReader { g in
            let marks = EvenMeterScale.masterOut.marks
            let inner = max(g.size.height - 2 * LEDBar.inset, 1)
            ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                let f = EvenMeterScale.masterOut.fraction(m)
                Text(m > 0 ? "+\(Int(m))" : "\(Int(m))")
                    .font(.system(size: 7)).foregroundStyle(Hardware.ink.opacity(0.8))
                    .fixedSize()
                    .position(x: g.size.width / 2, y: LEDBar.inset + inner * CGFloat(1 - f))
            }
        }
        .frame(width: 16)
        .accessibilityHidden(true)
    }
}
