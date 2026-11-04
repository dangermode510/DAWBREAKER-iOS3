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
//           release, FAST, EXP; DYN IN, PRE / POST EQ, the gain-reduction lamps
//   EQ      HF (gain, frequency, BELL), HMF and LMF (gain, frequency, Q), LF (gain, frequency,
//           BELL); EQ IN, BLACK (the 242 curves) or BROWN
//   OUT     output, width
// Knobs are the shared virtual knob (ColorKnob) on Console E's own tapers; double-tap = default.
// Each touch is one undo step. Switches are flat keys lit in the section's colour.

struct AltConsoleESection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    @ObservedObject var meter: ChannelMeter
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
                    grLamps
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

    /// Gain reduction from the channel's consoles: green from 1 dB, amber from 3, red from 6.
    private var grLamps: some View {
        let gr = meter.consoleGR
        return HStack(spacing: 3) {
            Text("GR").font(.system(size: 8, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            ForEach([1.0, 3.0, 6.0, 10.0, 15.0], id: \.self) { step in
                RoundedRectangle(cornerRadius: 2)
                    .fill(step >= 6 ? AltShell.meterRed : (step >= 3 ? AltShell.meterAmber : AltShell.meterMint))
                    .opacity(gr >= step ? 1 : 0.16)
                    .frame(width: 18, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gain reduction")
        .accessibilityValue(String(format: "%.0f dB", gr))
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
