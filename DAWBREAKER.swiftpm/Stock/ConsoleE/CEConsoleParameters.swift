// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import Foundation

enum StripParameter: Int, CaseIterable, Codable {
    case inputTrim, micGain, analog, pad, polarity, hpf, lpf, filterSplit
    case dynBypass, dynPostEQ, compThreshold, compRatio, compRelease, compFast
    case gateThreshold, gateRange, gateRelease, gateFast, gateMode
    case eqType, eqBypass, eqSidechain, hfGain, hfFrequency, hfBell
    case hmfGain, hmfFrequency, hmfQ, lmfGain, lmfFrequency, lmfQ
    case lfGain, lfFrequency, lfBell, eqSolo, soloBand
    case outputGain, width, extraWide, widthFilter, meterInput, bypass, externalSidechain
    // Added after release: new parameters go last so host automation
    // addresses and saved values keep their places.
    case lpfSlope, hpfSlope
    case compAttack, compMakeup, compAutoRelease, dynUnlink, gateAttack

    var spec: CEParameterSpec { Self.specs[rawValue] }
    static var defaults: [Float] { specs.map(\.defaultValue) }
    static let specs: [CEParameterSpec] = [
        .init("inputTrim", "Line trim", -20, 20, 0, "dB"),
        .init("micGain", "Mic gain", 0, 50, 0, "dB"),
        .toggle("analog", "Analog", false), .toggle("pad", "−20 dB pad", false),
        .toggle("polarity", "Polarity", false),
        .init("hpf", "High-pass", 0, 350, 0, "Hz", logarithmic: true),
        .init("lpf", "Low-pass", 0, 22000, 0, "Hz", logarithmic: true),
        .toggle("filterSplit", "Split filters", false),
        .toggle("dynBypass", "Dynamics bypass", false),
        .toggle("dynPostEQ", "Dynamics post EQ", false),
        .init("compThreshold", "Compressor threshold", -20, 10, 0, "dB"),
        .init("compRatio", "Compressor ratio", 1, 20, 1, ":1", logarithmic: true),
        .init("compRelease", "Compressor release", 0.1, 4, 0.4, "s", logarithmic: true),
        .toggle("compFast", "Compressor fast attack", false),
        .init("gateThreshold", "Gate threshold", -30, 10, -30, "dB"),
        .init("gateRange", "Gate range", 0, 40, 0, "dB"),
        .init("gateRelease", "Gate release", 0.1, 4, 0.4, "s", logarithmic: true),
        .toggle("gateFast", "Gate fast attack", false), .toggle("gateMode", "Gate mode", false),
        .toggle("eqType", "Black 242 EQ", false), .toggle("eqBypass", "EQ bypass", false),
        .toggle("eqSidechain", "EQ to dynamics sidechain", false),
        .init("hfGain", "HF gain", -18, 18, 0, "dB"),
        .init("hfFrequency", "HF frequency", 1500, 16000, 8000, "Hz", logarithmic: true),
        .toggle("hfBell", "HF bell", false),
        .init("hmfGain", "HMF gain", -18, 18, 0, "dB"),
        .init("hmfFrequency", "HMF frequency", 600, 7000, 2500, "Hz", logarithmic: true),
        .init("hmfQ", "HMF Q", 0.1, 3.5, 1, "Q", logarithmic: true),
        .init("lmfGain", "LMF gain", -18, 18, 0, "dB"),
        .init("lmfFrequency", "LMF frequency", 200, 2500, 700, "Hz", logarithmic: true),
        .init("lmfQ", "LMF Q", 0.1, 3.5, 1, "Q", logarithmic: true),
        .init("lfGain", "LF gain", -18, 18, 0, "dB"),
        .init("lfFrequency", "LF frequency", 30, 450, 100, "Hz", logarithmic: true),
        .toggle("lfBell", "LF bell", false), .toggle("eqSolo", "EQ solo", false),
        .init("soloBand", "Audition band", 0, 3, 0, "", discrete: true),
        .init("outputGain", "Output fader", -48, 12, 0, "dB"),
        .init("width", "Stereo width", -1, 1, 1, ""),
        .toggle("extraWide", "Extra wide", false), .toggle("widthFilter", "Width bass filter", false),
        .toggle("meterInput", "Meter input", false), .toggle("bypass", "Bypass", false),
        .toggle("externalSidechain", "External sidechain", false),
        .toggle("lpfSlope", "Low-pass 24 dB/oct", false),
        // 0 follows EQ TYPE (Brown 12, Black 18 dB/oct); 1 is 12, 2 is 24.
        .init("hpfSlope", "High-pass slope", 0, 2, 0, "", discrete: true),
        // 0 keeps the program-dependent attack (and the FAST switches); above 0 a fixed time.
        .init("compAttack", "Compressor attack", 0, 30, 0, "ms"),
        .init("compMakeup", "Compressor make-up", -10, 10, 0, "dB"),
        .toggle("compAutoRelease", "Compressor auto release", false),
        .toggle("dynUnlink", "Dynamics unlinked", false),
        .init("gateAttack", "Gate attack", 0, 20, 0, "ms")
    ]
}

struct CEParameterSpec {
    let identifier: String
    let name: String
    let minValue: Float
    let maxValue: Float
    let defaultValue: Float
    let unit: String
    var logarithmic: Bool = false
    var discrete: Bool = false

    init(_ identifier: String, _ name: String, _ min: Float, _ max: Float, _ value: Float,
         _ unit: String, logarithmic: Bool = false, discrete: Bool = false) {
        self.identifier = identifier; self.name = name
        minValue = min; maxValue = max; defaultValue = value; self.unit = unit
        self.logarithmic = logarithmic; self.discrete = discrete
    }
    static func toggle(_ identifier: String, _ name: String, _ value: Bool) -> Self {
        .init(identifier, name, 0, 1, value ? 1 : 0, "", discrete: true)
    }
    func clamp(_ value: Float) -> Float {
        guard value.isFinite else { return defaultValue }
        let bounded = max(minValue, min(maxValue, value))
        return discrete ? bounded.rounded() : bounded
    }
    func normalized(_ value: Float) -> Double {
        let value = clamp(value)
        if logarithmic && minValue > 0 {
            return Double(log(value / minValue) / log(maxValue / minValue))
        }
        if logarithmic && minValue == 0 {
            let floor: Float = maxValue > 1000 ? 3000 : 16
            if value < floor { return 0 }
            return 0.04 + 0.96 * Double(log(value / floor) / log(maxValue / floor))
        }
        return Double((value - minValue) / (maxValue - minValue))
    }
    func denormalized(_ normalized: Double) -> Float {
        let n = Float(max(0, min(1, normalized)))
        if logarithmic && minValue > 0 { return clamp(minValue * pow(maxValue / minValue, n)) }
        if logarithmic && minValue == 0 {
            let floor: Float = maxValue > 1000 ? 3000 : 16
            return n < 0.04 ? 0 : clamp(floor * pow(maxValue / floor, (n - 0.04) / 0.96))
        }
        return clamp(minValue + n * (maxValue - minValue))
    }
    func formatted(_ value: Float) -> String {
        if identifier == "lpfSlope" { return value > 0.5 ? "24 dB/oct" : "12 dB/oct" }
        if identifier == "hpfSlope" { return value > 1.5 ? "24 dB/oct" : value > 0.5 ? "12 dB/oct" : "EQ type" }
        if discrete { return value > 0.5 ? "ON" : "OFF" }
        if identifier == "compRatio" && value >= 19.9 { return "∞:1" }
        if identifier == "hpf" || identifier == "lpf", value == 0 { return "OUT" }
        if identifier == "compAttack" || identifier == "gateAttack" {
            return value <= 0 ? "AUTO" : String(format: value < 1 ? "%.2f ms" : "%.1f ms", value)
        }
        if unit == "Hz" { return value >= 1000 ? String(format: "%.2f kHz", value / 1000) : String(format: "%.0f Hz", value) }
        // Width: a signed share of full stereo, REV when the sides are flipped.
        if identifier == "width" { return abs(value) < 0.005 ? "MONO" : String(format: "%+.0f %%%@", value * 100, value < 0 ? " REV" : "") }
        if unit == "s" { return value < 1 ? String(format: "%.0f ms", value * 1000) : String(format: "%.2f s", value) }
        if unit == "Q" { return String(format: "Q %.2f", value) }
        if unit == ":1" { return String(format: "%.1f:1", value) }
        if unit == "dB" && minValue < 0 { return String(format: "%+.1f dB", value) }
        return String(format: "%.1f %@", value, unit)
    }

    /// A value typed into a control's value box, in the control's own units:
    /// "-6", "-6.0 dB", "120 Hz", "2.5k", "400 ms", "1.2 s", "4:1", "Q 0.7",
    /// "50%", "OUT", "MONO". Units are optional; a bare number is read the way
    /// the readout under the knob shows it (release in ms below 1 s, width in
    /// percent, a small number on a kHz-range knob in kHz). The result is
    /// clamped to the range; nil when there is no value in the text.
    func parsed(_ text: String) -> Float? {
        var s = text.lowercased()
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: ".")
            .filter { !$0.isWhitespace }
        if unit == "Hz" && minValue == 0 && (s == "out" || s == "off") { return 0 }
        if identifier == "width", let word = ["mono": Float(0), "std": 1, "rev": -1][s] { return word }
        if identifier == "compRatio" && ["∞", "∞:1", "inf", "inf:1"].contains(s) { return maxValue }
        var reversed = false
        if identifier == "width", s.hasPrefix("r") {
            reversed = true
            s.removeFirst(s.hasPrefix("rev") ? 3 : 1)
        }
        if unit == "Q", s.hasPrefix("q") { s.removeFirst() }
        var end = s.startIndex
        for (index, character) in zip(s.indices, s) {
            if character.isNumber || character == "." || (index == s.startIndex && (character == "-" || character == "+")) {
                end = s.index(after: index)
            } else { break }
        }
        guard var value = Float(s[..<end]), value.isFinite else { return nil }
        let suffix = String(s[end...])
        switch unit {
        case "Hz":
            if suffix.hasPrefix("k") || (suffix.isEmpty && value < minValue && value * 1000 <= maxValue) { value *= 1000 }
        case "s":
            if suffix.hasPrefix("ms") || (suffix.isEmpty && value > maxValue) { value /= 1000 }
        case "" where identifier == "width":
            value /= 100
            if reversed { value = -abs(value) }
        default: break
        }
        return clamp(value)
    }
}
