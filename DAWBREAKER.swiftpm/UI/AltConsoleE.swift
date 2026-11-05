// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate mixer's channel section: a digital Console E strip
//
// Tyrone, 2026-11-04: "i still want the tracks to have the console eqe look with all the hp and
// lp knobs and comp and gate, it needs to look like a digital version of an ssl channel strip and
// work the same as well, not just looks, use Console Es code for this".
//
// Every control here is a parameter of the channel's own built-in Console E strip
// (ChannelNode.channelE: Console E's ChannelStripDSP, see Stock/ConsoleEStock.swift), so it is
// the plug-in's sound, not a look-alike. Laid out in the console's signal order, top to bottom:
//   IN      line trim (the channel's input trim), Ø polarity, ANALOG (Console E's drive stage)
//   FILTERS high-pass and low-pass, the 24 dB/oct low-pass switch
//   DYN     compressor: threshold, ratio, release, FAST; gate / expander: threshold, range,
//           release, FAST, EXP; DYN IN, PRE / POST EQ, the COMP and GATE gain-reduction
//           meters (live dB from the engine, see AltGRMeters)
//   EQ      HF (gain, frequency, BELL), HMF and LMF (gain, frequency, Q), LF (gain, frequency,
//           BELL); EQ IN, BLACK (the 242 curves) or BROWN
//   OUT     output, width
// Knobs are the shared virtual knob (ColorKnob) on Console E's own tapers; double-tap = default.
// Each touch is one undo step. Switches are flat keys lit in the section's colour.

struct AltConsoleESection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    /// Not observed here: only the GR meters redraw with it (AltGRMeters), never the knobs.
    let meter: ChannelMeter
    @EnvironmentObject var session: Session

    /// The strip's inner width (AltMixerView.stripWidth less its padding).
    static let width: CGFloat = 144
    static let knob: CGFloat = 34

    var body: some View {
        VStack(spacing: 6) {
            section("IN") {
                HStack(spacing: 4) {
                    VStack(spacing: 1) {
                        ColorKnob(value: Binding(get: { (live.trimDecibels + 20) / 40 }, set: { session.setTrim(channelID, decibels: $0 * 40 - 20) }),
                                  color: paletteWatch.control, size: Self.knob, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Trim") },
                                  name: "Line trim", format: { String(format: "%+.1f dB", $0 * 40 - 20) })
                        caption("TRIM")
                    }
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            AltCESwitch(channelID: channelID, parameter: .polarity, title: "Ø", tint: paletteWatch.accent)
                            AltCESwitch(channelID: channelID, parameter: .analog, title: "ANA", tint: Analog.vocalAmber)
                        }
                        AltCESwitch(channelID: channelID, parameter: .bypass, title: "BYPASS", tint: Analog.recordRed, width: 84)
                    }
                }
            }
            section("FILTERS") {
                HStack(spacing: 6) {
                    AltCEKnob(channelID: channelID, parameter: .hpf, color: paletteWatch.control, caption: "HPF")
                    AltCEKnob(channelID: channelID, parameter: .lpf, color: paletteWatch.control, caption: "LPF")
                    VStack(spacing: 4) {
                        AltCESwitch(channelID: channelID, parameter: .lpfSlope, title: "24dB", tint: paletteWatch.accent, width: 40)
                        AltCESwitch(channelID: channelID, parameter: .filterSplit, title: "SPLIT", tint: paletteWatch.accent, width: 40)
                    }
                }
            }
            section("DYNAMICS") {
                VStack(spacing: 5) {
                    HStack(spacing: 4) {
                        AltCESwitch(channelID: channelID, parameter: .dynBypass, title: "DYN IN", tint: AltShell.playGreen, inverted: true, width: 62)
                        AltCESwitch(channelID: channelID, parameter: .dynPostEQ, title: "POST EQ", tint: paletteWatch.accent, width: 62)
                    }
                    AltGRMeters(meter: meter)
                    subhead("COMP")
                    HStack(spacing: 2) {
                        AltCEKnob(channelID: channelID, parameter: .compThreshold, color: paletteWatch.control, caption: "THR")
                        AltCEKnob(channelID: channelID, parameter: .compRatio, color: paletteWatch.control, caption: "RATIO")
                        AltCEKnob(channelID: channelID, parameter: .compRelease, color: paletteWatch.control, caption: "REL")
                    }
                    AltCESwitch(channelID: channelID, parameter: .compFast, title: "FAST ATTACK", tint: Analog.vocalAmber, width: 130)
                    subhead("GATE / EXP")
                    HStack(spacing: 2) {
                        AltCEKnob(channelID: channelID, parameter: .gateThreshold, color: AltShell.sendGreen.opacity(0.75), caption: "THR")
                        AltCEKnob(channelID: channelID, parameter: .gateRange, color: AltShell.sendGreen.opacity(0.75), caption: "RANGE")
                        AltCEKnob(channelID: channelID, parameter: .gateRelease, color: AltShell.sendGreen.opacity(0.75), caption: "REL")
                    }
                    HStack(spacing: 4) {
                        AltCESwitch(channelID: channelID, parameter: .gateFast, title: "FAST", tint: Analog.vocalAmber, width: 62)
                        AltCESwitch(channelID: channelID, parameter: .gateMode, title: "EXP", tint: paletteWatch.accent, width: 62)
                    }
                }
            }
            section("EQ") {
                VStack(spacing: 5) {
                    HStack(spacing: 4) {
                        AltCESwitch(channelID: channelID, parameter: .eqBypass, title: "EQ IN", tint: AltShell.playGreen, inverted: true, width: 62)
                        AltCESwitch(channelID: channelID, parameter: .eqType, title: "BLACK", tint: Color(white: 0.12), width: 62, whiteInk: true)
                    }
                    band("HF", gain: .hfGain, freq: .hfFrequency, third: .hfBell, color: Analog.hf, thirdIsSwitch: true)
                    band("HMF", gain: .hmfGain, freq: .hmfFrequency, third: .hmfQ, color: Analog.hmf, thirdIsSwitch: false)
                    band("LMF", gain: .lmfGain, freq: .lmfFrequency, third: .lmfQ, color: Analog.lmf, thirdIsSwitch: false)
                    band("LF", gain: .lfGain, freq: .lfFrequency, third: .lfBell, color: Analog.lf, thirdIsSwitch: true)
                    AltCESwitch(channelID: channelID, parameter: .eqSidechain, title: "EQ → DYN S/C", tint: paletteWatch.accent, width: 130)
                }
            }
            section("OUT") {
                HStack(spacing: 6) {
                    AltCEKnob(channelID: channelID, parameter: .outputGain, color: paletteWatch.control, caption: "OUTPUT")
                    AltCEKnob(channelID: channelID, parameter: .width, color: paletteWatch.control, caption: "WIDTH")
                }
            }
        }
        .frame(width: Self.width)
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 10, weight: .bold)).kerning(1).foregroundStyle(paletteWatch.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            content()
        }
        .padding(6)
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(paletteWatch.well))
    }

    private func subhead(_ t: String) -> some View {
        Text(t).font(.system(size: 9, weight: .semibold)).foregroundStyle(paletteWatch.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ t: String) -> some View {
        Text(t).font(.system(size: 8, weight: .semibold)).foregroundStyle(paletteWatch.textSecondary).lineLimit(1)
    }

    private func band(_ name: String, gain: StripParameter, freq: StripParameter, third: StripParameter, color: Color, thirdIsSwitch: Bool) -> some View {
        HStack(spacing: 2) {
            AltCEKnob(channelID: channelID, parameter: gain, color: color, caption: name)
            AltCEKnob(channelID: channelID, parameter: freq, color: paletteWatch.control, caption: "FREQ")
            if thirdIsSwitch {
                AltCESwitch(channelID: channelID, parameter: third, title: "BELL", tint: color, width: 40, whiteInk: true)
                    .frame(width: 42)
            } else {
                AltCEKnob(channelID: channelID, parameter: third, color: paletteWatch.control, caption: "Q")
            }
        }
    }
}

/// The channel's Console E gain reduction, live from the engine: one bar for the compressor and
/// one for the gate / expander, each with its reading in dB. The bars fill left to right on the
/// console's own GR scale (1 · 3 · 6 · 10 · 15 · 20 dB, evenly spaced like the hardware's lamps,
/// so 1 dB of gentle compression is as easy to see as 15 dB of squash); mint to 3 dB, amber to
/// 6, red beyond. Tyrone, 2026-11-05: "we need proper gain reduction visuals showing how many db
/// is being reduced". Only this view watches the meter, so 60 Hz movement never redraws a knob.
struct AltGRMeters: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ChannelMeter

    var body: some View {
        VStack(spacing: 2) {
            row("COMP", meter.compGR)
            row("GATE", meter.gateGR)
            HStack(spacing: 3) {
                Color.clear.frame(width: Self.labelWidth, height: 1)
                scale
                Color.clear.frame(width: Self.readoutWidth, height: 1)
            }
        }
        .frame(height: Self.height)
    }

    static let labelWidth: CGFloat = 26
    static let readoutWidth: CGFloat = 34
    static let barHeight: CGFloat = 9
    static let height: CGFloat = 9 + 2 + 9 + 2 + 8
    /// The printed GR scale, dB; each step gets the same width.
    static let marks: [Double] = [0, 1, 3, 6, 10, 15, 20]

    /// 0…1 along the bar for a reduction in dB (piecewise between the evenly spaced marks).
    static func position(_ db: Double) -> Double {
        let d = max(0, db)
        let m = marks
        if d >= m[m.count - 1] { return 1 }
        for i in 1..<m.count where d <= m[i] {
            let t = (d - m[i - 1]) / (m[i] - m[i - 1])
            return (Double(i - 1) + t) / Double(m.count - 1)
        }
        return 1
    }

    /// The reading: "0.0" at rest, "-4.2" while it reduces (one decimal, like the readouts).
    static func text(_ db: Double) -> String {
        db < 0.05 ? "0.0" : String(format: "-%.1f", min(db, 99.9))
    }

    private func row(_ name: String, _ gr: Double) -> some View {
        HStack(spacing: 3) {
            Text(name).font(.system(size: 8, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                .frame(width: Self.labelWidth, alignment: .leading)
            bar(gr)
            Text(Self.text(gr)).font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(gr >= 0.05 ? AltShell.meterAmber : paletteWatch.textSecondary)
                .lineLimit(1)
                .frame(width: Self.readoutWidth, alignment: .trailing)
        }
        .frame(height: Self.barHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name == "COMP" ? "Compressor gain reduction" : "Gate gain reduction")
        .accessibilityValue(String(format: "%.1f dB", gr))
    }

    private func bar(_ gr: Double) -> some View {
        let well = paletteWatch.canvas, tick = paletteWatch.divider
        return Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerRadius: 2), with: .color(well))
            let filled = CGFloat(Self.position(gr)) * w
            let steps = Self.marks.count - 1
            for i in 0..<steps {
                let x0 = CGFloat(i) / CGFloat(steps) * w, x1 = CGFloat(i + 1) / CGFloat(steps) * w
                guard filled > x0 else { break }
                let color = Self.marks[i] >= 6 ? AltShell.meterRed : (Self.marks[i] >= 3 ? AltShell.meterAmber : AltShell.meterMint)
                ctx.fill(Path(CGRect(x: x0, y: 1, width: min(filled, x1) - x0, height: h - 2)), with: .color(color))
            }
            // The step marks, over the fill.
            for i in 1..<steps {
                let x = CGFloat(i) / CGFloat(steps) * w
                ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: h)), with: .color(tick))
            }
        }
        .frame(height: Self.barHeight)
    }

    /// The dB under each step mark, centred on it.
    private var scale: some View {
        let ink = paletteWatch.textSecondary
        return Canvas { ctx, size in
            let steps = Self.marks.count - 1
            for i in 1...steps {
                let x = CGFloat(i) / CGFloat(steps) * size.width
                let label = Text("\(Int(Self.marks[i]))").font(.system(size: 6.5, weight: .semibold)).foregroundColor(ink)
                ctx.draw(label, at: CGPoint(x: i == steps ? x - 3 : x, y: size.height / 2), anchor: .center)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// One Console E knob on the channel's built-in strip, on Console E's own taper.
private struct AltCEKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let parameter: StripParameter
    let color: Color
    let caption: String
    @EnvironmentObject var session: Session

    var body: some View {
        AltCEKnobBody(live: session.live(instance: channelID, parameter: ConsoleEStock.channelID(parameter)),
                      channelID: channelID, parameter: parameter, color: color, caption: caption)
    }
}

private struct AltCEKnobBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ParameterLive
    let channelID: UUID
    let parameter: StripParameter
    let color: Color
    let caption: String
    @EnvironmentObject var session: Session

    var body: some View {
        let spec = parameter.spec
        let centred = spec.minValue < 0 && spec.maxValue > 0
        VStack(spacing: 1) {
            ColorKnob(value: Binding(get: { spec.normalized(Float(live.value)) },
                                     set: { session.setParameter(instance: channelID, ConsoleEStock.channelID(parameter), value: Double(spec.denormalized($0))) }),
                      color: color, size: AltConsoleESection.knob, bipolar: centred,
                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: spec.name) },
                      defaultValue: spec.normalized(spec.defaultValue), name: spec.name,
                      format: { ConsoleEStock.text(parameter, spec.denormalized($0)) })
            Text(caption).font(.system(size: 8, weight: .semibold)).foregroundStyle(paletteWatch.textSecondary).lineLimit(1)
        }
        .frame(width: 42)
    }
}

/// A Console E switch on the channel's strip. `inverted`: lit while the parameter is OFF (IN keys
/// whose parameter is a bypass).
private struct AltCESwitch: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let parameter: StripParameter
    let title: String
    let tint: Color
    var inverted = false
    var width: CGFloat = 40
    var whiteInk = true
    @EnvironmentObject var session: Session

    var body: some View {
        AltCESwitchBody(live: session.live(instance: channelID, parameter: ConsoleEStock.channelID(parameter)),
                        channelID: channelID, parameter: parameter, title: title, tint: tint, inverted: inverted, width: width, whiteInk: whiteInk)
    }
}

private struct AltCESwitchBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ParameterLive
    let channelID: UUID
    let parameter: StripParameter
    let title: String
    let tint: Color
    let inverted: Bool
    let width: CGFloat
    let whiteInk: Bool
    @EnvironmentObject var session: Session

    var body: some View {
        let on = live.value > 0.5
        let lit = inverted ? !on : on
        Button {
            session.beginGesture()
            session.setParameter(instance: channelID, ConsoleEStock.channelID(parameter), value: on ? 0 : 1)
            session.endGesture(label: parameter.spec.name)
        } label: {
            AltKeyFace(lit: lit, tint: tint, width: width, height: 24, corner: 5, whiteInk: whiteInk) {
                Text(title).font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(parameter.spec.name)
        .accessibilityValue(lit ? "On" : "Off")
    }
}
