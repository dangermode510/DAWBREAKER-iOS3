// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import SwiftUI

/// Faceplate-only interface state: the help switch, which control's help
/// bubble is showing, and which knob is being turned. None of this is a
/// parameter: it never reaches the DSP, presets, host automation or undo.
@MainActor final class FaceplateUIState: ObservableObject {
    private static let helpKey = "ConsoleE.HelpBubbles"
    private static let platinumKey = "ConsoleE.Faceplate.Platinum"

    /// Show the Platinum faceplate instead of the classic one (iPad and iPhone).
    /// Same layout, controls and sound; only the picture changes.
    @Published var platinum: Bool {
        didSet { UserDefaults.standard.set(platinum, forKey: Self.platinumKey) }
    }

    @Published var helpEnabled: Bool {
        didSet {
            UserDefaults.standard.set(helpEnabled, forKey: Self.helpKey)
            if !helpEnabled { helpTarget = nil }
        }
    }
    /// The control whose help bubble is showing (help mode only).
    @Published private(set) var helpTarget: String?
    /// The parameter whose value bubble is showing while it is turned.
    @Published private(set) var activeValue: StripParameter?
    /// The knob whose slope window is open (opened by holding the HPF or LPF knob).
    @Published var slopeMenu: StripParameter?
    /// The control whose value box is open (opened by holding it still for 2.5 seconds).
    @Published var valueEntry: StripParameter?

    private var helpHide: DispatchWorkItem?
    private var valueHide: DispatchWorkItem?

    init() {
        helpEnabled = UserDefaults.standard.bool(forKey: Self.helpKey)
        platinum = UserDefaults.standard.bool(forKey: Self.platinumKey)
    }

    /// Show a control's explanation (only while help is switched on).
    func showHelp(_ id: String) {
        guard helpEnabled else { return }
        helpTarget = id
        helpHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            if self?.helpTarget == id { self?.helpTarget = nil }
        }
        helpHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: hide)
    }

    func hoverEnded(_ id: String) {
        // Leave the bubble a moment so it can be read after the pointer moves on.
        guard helpTarget == id else { return }
        helpHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            if self?.helpTarget == id { self?.helpTarget = nil }
        }
        helpHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: hide)
    }

    func beginValue(_ parameter: StripParameter) {
        valueHide?.cancel()
        activeValue = parameter
    }

    /// Open a control's value box, highlighting its readout while it is open.
    func openValueEntry(_ parameter: StripParameter) {
        slopeMenu = nil
        beginValue(parameter)
        valueEntry = parameter
    }

    func endValue(_ parameter: StripParameter) {
        valueHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            if self?.activeValue == parameter && self?.valueEntry != parameter { self?.activeValue = nil }
        }
        valueHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: hide)
    }
}

/// Short explanations for every control, written for someone who has never
/// used a console channel strip.
enum HelpCatalog {
    struct Entry { let title: String; let text: String }

    static func entry(_ id: String) -> Entry? { entries[id] }

    private static let entries: [String: Entry] = [
        // Input & filters
        "inputTrim": .init(title: "LINE", text: "Turns the incoming level up or down by up to 20 dB before anything else, so the compressor and EQ get a healthy signal."),
        "micGain": .init(title: "MIC", text: "Preamp gain in 5 dB clicks, up to +50 dB. Use it for quiet sources. With ANALOG on, more gain means more warmth."),
        "analog": .init(title: "ANALOG", text: "Adds the soft saturation of an analog console channel. Turn it on for warmth and glue."),
        "pad": .init(title: "−20 dB", text: "Drops the input by 20 dB when a loud source is overloading the strip."),
        "polarity": .init(title: "Ø  POLARITY", text: "Flips the signal upside down. If two mics on one source sound thin together, try flipping one."),
        "hpf": .init(title: "HPF", text: "High-pass filter. Cuts the low end below the frequency you pick, 16–350 Hz. Fully left is OUT. Great for rumble and mud. Hold the knob to choose a 12 or 24 dB/oct slope, or the EQ type's own (Brown 12, Black 18)."),
        "lpf": .init(title: "LPF", text: "Low-pass filter. Cuts the top end above the frequency you pick. Fully right is OUT; turning left brings it down from 22 kHz to 3 kHz. Tames hiss and harshness. Hold the knob to choose a 12 or 24 dB/oct slope."),
        "filterSplit": .init(title: "SPLIT", text: "Puts the HPF and LPF in front of the dynamics, so the compressor stops reacting to the lows you are filtering out."),
        // Dynamics
        "dynBypass": .init(title: "DYN  BYP", text: "Switches the whole dynamics section (compressor and expander/gate) out."),
        "dynPostEQ": .init(title: "CH.OUT", text: "Moves the dynamics after the EQ, so EQ boosts push the compressor harder. Off, the dynamics come first."),
        "compThreshold": .init(title: "COMP THRESHOLD", text: "The level where compression starts. Turn left to compress more. Makeup gain is added automatically, so the level stays steady."),
        "compRatio": .init(title: "RATIO", text: "How hard the compressor squeezes once you pass the threshold. 2:1 is gentle, 4:1 is punchy, ∞ makes it a limiter."),
        "compRelease": .init(title: "COMP RELEASE", text: "How fast the compressor lets go, 0.1 to 4 seconds. Short sounds lively and pumpy, long sounds smooth."),
        "compFast": .init(title: "F.ATK  (COMP)", text: "Fast 1 ms attack, so the compressor grabs peaks right away. Off, the attack follows the music on its own."),
        "gateThreshold": .init(title: "GATE THRESHOLD", text: "Anything quieter than this gets turned down. Cleans up bleed and noise between hits."),
        "gateRange": .init(title: "RANGE", text: "How far the quiet parts get turned down, up to 40 dB. At 0 the expander/gate does nothing."),
        "gateRelease": .init(title: "GATE RELEASE", text: "How fast the expander/gate closes after the sound drops. Longer keeps natural tails like drum decay."),
        "gateFast": .init(title: "F.ATK  (GATE)", text: "Fast 0.1 ms attack, so the gate opens instantly on sharp hits. Off, it opens in 1.5 ms."),
        "gateMode": .init(title: "GATE", text: "Off it is an expander that gently turns quiet parts down. On it is a gate that shuts them off."),
        "grMeters": .init(title: "GATE / COMP", text: "Gain reduction in dB: green for the expander/gate, orange for the compressor."),
        // EQ
        "eqBrown": .init(title: "BROWN 02", text: "The smooth E-series EQ: up to ±15 dB per band and a 12 dB/octave high-pass."),
        "eqBlack": .init(title: "BLACK 242", text: "The punchier E-series EQ: up to ±18 dB on bells and a steeper 18 dB/octave high-pass."),
        "eqSolo": .init(title: "EQ SOLO", text: "Touch a frequency or Q knob and you hear only that band. The fastest way to find a problem frequency."),
        "headroom": .init(title: "HEADROOM", text: "Lights when the EQ output gets within 3 dB of clipping. Back off the boosts or the input."),
        "hfGain": .init(title: "HF GAIN", text: "Boosts or cuts the highs. A shelf by default, a bell with BELL on. Adds air and brightness or softens harsh tops."),
        "hfFrequency": .init(title: "HF FREQUENCY", text: "Where the high band works, 1.5 to 16 kHz."),
        "hfBell": .init(title: "HF BELL", text: "Changes the HF band from a shelf to a bell curve, so it only affects the area around its frequency."),
        "hmfGain": .init(title: "HMF GAIN", text: "Boosts or cuts the high mids: presence, bite and vocal clarity. Wide Q settings give a gentler maximum, like the console."),
        "hmfFrequency": .init(title: "HMF FREQUENCY", text: "Center of the high-mid band, 600 Hz to 7 kHz."),
        "hmfQ": .init(title: "HMF Q", text: "Width of the high-mid band. Low Q is broad and musical, high Q is narrow for surgical fixes."),
        "lmfGain": .init(title: "LMF GAIN", text: "Boosts or cuts the low mids: body and warmth. Cutting here cleans up boxiness and mud."),
        "lmfFrequency": .init(title: "LMF FREQUENCY", text: "Center of the low-mid band, 200 Hz to 2.5 kHz."),
        "lmfQ": .init(title: "LMF Q", text: "Width of the low-mid band. Low Q is broad, high Q is narrow."),
        "lfGain": .init(title: "LF GAIN", text: "Boosts or cuts the lows. A shelf by default, a bell with BELL on. Adds weight or tightens the bottom."),
        "lfFrequency": .init(title: "LF FREQUENCY", text: "Where the low band works, 30 to 450 Hz."),
        "lfBell": .init(title: "LF BELL", text: "Changes the LF band from a shelf to a bell curve."),
        "eqBypass": .init(title: "EQ  BYP", text: "Takes the four EQ bands out so you can hear the difference."),
        "eqSidechain": .init(title: "DYN SC", text: "Sends the filters and EQ to the compressor's sidechain instead of the audio. Boost the highs here to make a de-esser."),
        // Output
        "meterIn": .init(title: "IN", text: "The meters show the level coming into the strip."),
        "meterOut": .init(title: "OUT", text: "The meters show the level leaving the strip."),
        "meters": .init(title: "PEAK METERS", text: "Output (or input) level in dBFS. The red CLIP lights come on only while the meter reaches 0 dBFS and go out a second later."),
        "outputGain": .init(title: "FADER", text: "Final output level, −48 to +12 dB. Double-tap to snap back to 0 dB; hold still for 2.5 seconds to type an exact level."),
        "width": .init(title: "WIDTH", text: "Stereo width. Fully left is normal stereo, the top is mono, fully right swaps left and right."),
        "extraWide": .init(title: "EXTRA WIDE", text: "Spreads the stereo image past the speakers. A strong effect, so use it gently."),
        "widthFilter": .init(title: "FILTER", text: "Keeps the low end centered and solid while the image is widened."),
        // Toolbar
        "help": .init(title: "?  HELP", text: "Turns these help bubbles on and off. With help on, touch or hover over any control to learn what it does. Hold a knob or the fader still for 2.5 seconds to type an exact value."),
        "undo": .init(title: "UNDO", text: "Steps back through your last changes."),
        "redo": .init(title: "REDO", text: "Puts back a change you undid."),
        "previous": .init(title: "PREVIOUS PRESET", text: "Loads the preset before this one."),
        "next": .init(title: "NEXT PRESET", text: "Loads the next preset."),
        "preset": .init(title: "PRESET", text: "Shows the current preset. Tap to open Preset Memory and browse, search and favorite presets."),
        "compare": .init(title: "A/B", text: "Switches between two complete settings, A and B, so you can compare them. The display shows which one you are on."),
        "copy": .init(title: "COPY", text: "Copies the current setting into the other A/B slot."),
        "load": .init(title: "LOAD", text: "Opens Preset Memory: browse and load presets, import them, and pick the standalone app's audio source."),
        "save": .init(title: "SAVE", text: "Saves your changes to your preset, or saves the current setting as a new preset."),
        "externalSidechain": .init(title: "EXT SC", text: "Lets another track in your host trigger the dynamics through the sidechain input."),
        "bypass": .init(title: "BYPASS", text: "Switches the whole channel strip out, with a click-free fade, so you can compare."),
        "play": .init(title: "PLAY / PAUSE", text: "Plays or pauses the loaded audio, the test signal or live input (pick it in LOAD → AUDIO). The spacebar does the same."),
    ]
}

/// Compact readout text for the value under each knob.
enum ValueText {
    static func short(_ parameter: StripParameter, _ value: Float) -> String {
        let spec = parameter.spec
        switch parameter {
        case .hpf, .lpf, .hfFrequency, .hmfFrequency, .lmfFrequency, .lfFrequency:
            // Every hertz shows, so 136, 178 or 1234 can be dialled exactly.
            if value <= 0 { return "OUT" }
            return String(format: "%.0f Hz", value)
        case .compRatio:
            return value >= 19.9 ? "∞ : 1" : trimmed(value) + ":1"
        case .compRelease, .gateRelease:
            return value < 1 ? String(format: "%.0f ms", value * 1000) : trimmed(value) + " s"
        case .hmfQ, .lmfQ:
            return "Q " + trimmed(value)
        case .width:
            if abs(value) < 0.02 { return "MONO" }
            return value > 0 ? (value > 0.99 ? "STD" : String(format: "%.0f%%", value * 100))
                : (value < -0.99 ? "REV" : String(format: "R %.0f%%", -value * 100))
        default:
            if spec.unit == "dB" {
                let rounded = (value * 10).rounded() / 10
                return rounded == 0 ? "0.0 dB" : String(format: "%+.1f dB", rounded)
            }
            return spec.formatted(value)
        }
    }

    /// Up to two decimals without trailing zeros: 1.25, 1.5, 4.
    private static func trimmed(_ value: Float) -> String {
        var text = String(format: "%.2f", value)
        while text.contains(".") && (text.hasSuffix("0") || text.hasSuffix(".")) { text.removeLast() }
        return text
    }

    /// Full wording for the bubble shown while a control moves.
    static func long(_ parameter: StripParameter, _ value: Float) -> String {
        switch parameter {
        case .hpf, .lpf, .hfFrequency, .hmfFrequency, .lmfFrequency, .lfFrequency:
            if value <= 0 { return "OUT" }
            return value >= 1000 ? String(format: "%.3f kHz", value / 1000) : String(format: "%.0f Hz", value)
        case .width: return short(parameter, value)
        default: return parameter.spec.formatted(value)
        }
    }
}

// MARK: - Bubbles

/// A small smoked-glass plate with a cream legend, in the faceplate's style.
struct FaceplateBubble: View {
    let title: String
    let text: String?
    var accent = Color(red: 1, green: 0.62, blue: 0.2)
    var width: CGFloat = 236

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded)).tracking(0.8)
                .foregroundColor(accent)
            if let text {
                Text(text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Color(red: 0.93, green: 0.9, blue: 0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(width: text == nil ? nil : width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.17).opacity(0.97),
                                              Color(red: 0.05, green: 0.06, blue: 0.07).opacity(0.97)],
                                     startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.22), lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: 6).inset(by: 2).stroke(Color.black.opacity(0.7), lineWidth: 1))
        .shadow(color: .black.opacity(0.75), radius: 6, x: 2, y: 4)
        .allowsHitTesting(false)
    }
}

/// The always-on value readout under a knob: a small recessed window.
struct ValueChip: View {
    let text: String
    let active: Bool
    /// Sits in a value window printed on the faceplate, so it covers the
    /// whole window with a solid face instead of floating over the plate.
    var printed = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundColor(active ? Color(red: 1, green: 0.7, blue: 0.3) : Color(red: 0.93, green: 0.88, blue: 0.76))
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 4)
            .frame(minWidth: printed ? 62 : 40, maxWidth: printed ? 62 : 58)
            .frame(height: printed ? 16 : 15)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.06).opacity(printed ? 1 : 0.82)))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(printed ? 0.08 : 0.14), lineWidth: 1))
            .shadow(color: active ? Color.orange.opacity(0.45) : .clear, radius: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
