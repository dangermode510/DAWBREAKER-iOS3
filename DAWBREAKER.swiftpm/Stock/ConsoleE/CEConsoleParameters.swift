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
        .init("hpfSlope", "High-pass slope", 0, 2, 0, "", discrete: true)
    ]

    /// Values saved before later parameters existed, with those parameters
    /// at their defaults. Nil when the list cannot be a Console E state.
    static func upgraded(_ values: [Float]) -> [Float]? {
        let count = allCases.count
        guard values.count <= count, values.count >= StripParameter.lpfSlope.rawValue else { return nil }
        return values + defaults[values.count...]
    }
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

struct StripPreset: Codable, Equatable {
    var name: String
    var values: [Float]

    init(name: String, values: [Float]) { self.name = name; self.values = values }
    /// Presets saved by earlier versions load with newer parameters at default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        let saved = try container.decode([Float].self, forKey: .values)
        values = StripParameter.upgraded(saved) ?? saved
    }
    /// The factory presets: original Console E settings, hand-tuned per instrument, plus genre packs
    /// and sound packs. Names are permanent (favorites are saved by name); descriptions and
    /// categories are in PresetInfo.
    static let factory: [StripPreset] = {
        func preset(_ name: String, _ changes: [(StripParameter, Float)]) -> StripPreset {
            var values = StripParameter.defaults
            for (p, v) in changes { values[p.rawValue] = p.spec.clamp(v) }
            return .init(name: name, values: values)
        }
        var list: [StripPreset] = []
        list.reserveCapacity(165)
        list.append(preset("Default", []))
        list.append(preset("Vocal Focus", [(.hpf, 80), (.compThreshold, -12), (.compRatio, 3), (.hfGain, 2), (.lmfGain, -2), (.lmfFrequency, 350)]))
        list.append(preset("Drum Punch", [(.eqType, 1), (.compThreshold, -8), (.compRatio, 4), (.compRelease, 0.15), (.lfGain, 3), (.hfGain, 3)]))
        list.append(preset("Bass Control", [(.hpf, 30), (.compThreshold, -10), (.compRatio, 4), (.lfGain, 2), (.hmfGain, 1.5), (.hmfFrequency, 1200)]))
        list.append(preset("De-Esser", [(.eqSidechain, 1), (.hfBell, 1), (.hfFrequency, 6500), (.hfGain, 12), (.compThreshold, -15), (.compRatio, 5), (.compFast, 1), (.compRelease, 0.1)]))
        list.append(preset("Mix Polish", [(.compThreshold, -6), (.compRatio, 2), (.hfGain, 1.5), (.lfGain, 1)]))
        list.append(preset("Lead Vocal Modern", [(.hpf, 100), (.compThreshold, -14), (.compRatio, 4), (.compRelease, 0.25), (.lmfGain, -3), (.lmfFrequency, 300), (.lmfQ, 1.4), (.hmfGain, 1.5), (.hmfFrequency, 3500), (.hmfQ, 0.8), (.hfGain, 3.5), (.hfFrequency, 12000)]))
        list.append(preset("Lead Vocal Warm", [(.analog, 1), (.hpf, 70), (.compThreshold, -12), (.compRatio, 2.5), (.compRelease, 0.6), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 180), (.hmfGain, -1.5), (.hmfFrequency, 3000), (.hmfQ, 1.2), (.hfGain, 1.5), (.hfFrequency, 10000)]))
        list.append(preset("Rap Vocal Upfront", [(.hpf, 110), (.compThreshold, -16), (.compRatio, 6), (.compFast, 1), (.compRelease, 0.2), (.lmfGain, -3.5), (.lmfFrequency, 450), (.lmfQ, 1.6), (.hmfGain, 3), (.hmfFrequency, 4000), (.hmfQ, 1), (.hfGain, 2), (.hfFrequency, 10000), (.eqType, 1)]))
        list.append(preset("Rap Ad-Libs", [(.hpf, 200), (.compThreshold, -18), (.compRatio, 8), (.compFast, 1), (.compRelease, 0.15), (.lmfGain, -2), (.lmfFrequency, 400), (.hmfGain, 2.5), (.hmfFrequency, 3000), (.hfGain, 4), (.hfFrequency, 9000), (.width, 0.6)]))
        list.append(preset("Background Vocals", [(.hpf, 150), (.compThreshold, -14), (.compRatio, 4), (.compRelease, 0.5), (.hmfGain, -2.5), (.hmfFrequency, 2500), (.hmfQ, 0.9), (.hfGain, 2.5), (.hfFrequency, 12000), (.extraWide, 1)]))
        list.append(preset("Breathy Pop Vocal", [(.hpf, 90), (.compThreshold, -13), (.compRatio, 3), (.compRelease, 0.35), (.lmfGain, -2), (.lmfFrequency, 250), (.hmfGain, 1.5), (.hmfFrequency, 5000), (.hmfQ, 0.7), (.hfGain, 5), (.hfFrequency, 16000)]))
        list.append(preset("Soul Vocal", [(.analog, 1), (.micGain, 10), (.hpf, 60), (.compThreshold, -12), (.compRatio, 3), (.compRelease, 0.8), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 200), (.hmfGain, 1), (.hmfFrequency, 2000), (.hmfQ, 0.6), (.lpf, 16000)]))
        list.append(preset("Gospel Lead", [(.hpf, 90), (.compThreshold, -15), (.compRatio, 4), (.compRelease, 0.9), (.lmfGain, -2), (.lmfFrequency, 320), (.hmfGain, 2), (.hmfFrequency, 2800), (.hmfQ, 0.8), (.hfGain, 2.5), (.hfFrequency, 11000)]))
        list.append(preset("Choir Bus", [(.hpf, 100), (.compThreshold, -10), (.compRatio, 2), (.compRelease, 1.2), (.lmfGain, -1.5), (.lmfFrequency, 400), (.lmfQ, 0.6), (.hfGain, 2.5), (.hfFrequency, 12000)]))
        list.append(preset("Telephone Vocal", [(.hpf, 350), (.lpf, 3500), (.hmfGain, 6), (.hmfFrequency, 1500), (.hmfQ, 1.5), (.compThreshold, -12), (.compRatio, 6), (.analog, 1), (.micGain, 20)]))
        list.append(preset("Spoken Word", [(.hpf, 80), (.compThreshold, -14), (.compRatio, 3), (.compRelease, 0.5), (.gateThreshold, -24), (.gateRange, 8), (.gateRelease, 0.6), (.lmfGain, -2), (.lmfFrequency, 300), (.hmfGain, 2), (.hmfFrequency, 3000)]))
        list.append(preset("Podcast Voice", [(.hpf, 70), (.compThreshold, -16), (.compRatio, 4), (.compRelease, 0.4), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 120), (.hmfGain, 1.5), (.hmfFrequency, 2500), (.hfBell, 1), (.hfGain, -2), (.hfFrequency, 6000), (.gateThreshold, -26), (.gateRange, 10)]))
        list.append(preset("Vocal Doubler Thin", [(.hpf, 250), (.compThreshold, -14), (.compRatio, 4), (.hfGain, -2), (.hfFrequency, 8000), (.width, 0.7)]))
        list.append(preset("Harsh Vocal Tamer", [(.hmfGain, -1.5), (.hmfFrequency, 3200), (.eqSidechain, 1), (.hfBell, 1), (.hfFrequency, 7000), (.hfGain, 10), (.compThreshold, -14), (.compRatio, 4), (.compFast, 1), (.compRelease, 0.1), (.hpf, 80)]))
        list.append(preset("Kick Deep", [(.eqType, 1), (.lfBell, 1), (.lfGain, 5), (.lfFrequency, 60), (.lmfGain, -5), (.lmfFrequency, 350), (.lmfQ, 1.5), (.hmfGain, 3), (.hmfFrequency, 4000), (.hmfQ, 1.2), (.lpf, 12000)]))
        list.append(preset("Kick Punchy", [(.eqType, 1), (.compThreshold, -10), (.compRatio, 4), (.compRelease, 0.12), (.lfBell, 1), (.lfGain, 4), (.lfFrequency, 80), (.lmfGain, -4), (.lmfFrequency, 400), (.hmfGain, 4), (.hmfFrequency, 3000)]))
        list.append(preset("Kick Gated", [(.gateMode, 1), (.gateThreshold, -12), (.gateRange, 30), (.gateFast, 1), (.gateRelease, 0.15), (.lfGain, 3), (.lfFrequency, 70), (.lmfGain, -3), (.lmfFrequency, 300)]))
        list.append(preset("808 Kick Click", [(.eqType, 1), (.hmfGain, 5), (.hmfFrequency, 2500), (.hmfQ, 1.4), (.lmfGain, -2), (.lmfFrequency, 250), (.compThreshold, -6), (.compRatio, 3), (.compFast, 1), (.compRelease, 0.2)]))
        list.append(preset("Snare Crack", [(.eqType, 1), (.hpf, 80), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 200), (.lmfGain, -3), (.lmfFrequency, 900), (.lmfQ, 2), (.hmfGain, 4), (.hmfFrequency, 5000), (.compThreshold, -10), (.compRatio, 4), (.compRelease, 0.15)]))
        list.append(preset("Snare Fat", [(.analog, 1), (.micGain, 10), (.hpf, 70), (.lfBell, 1), (.lfGain, 5), (.lfFrequency, 180), (.hmfGain, 2), (.hmfFrequency, 3000), (.compThreshold, -12), (.compRatio, 5), (.compRelease, 0.2)]))
        list.append(preset("Snare Gated", [(.gateMode, 1), (.gateThreshold, -14), (.gateRange, 25), (.gateFast, 1), (.gateRelease, 0.25), (.hpf, 90), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 200), (.hmfGain, 3), (.hmfFrequency, 5000)]))
        list.append(preset("Rimshot Bright", [(.hpf, 150), (.hmfGain, 3), (.hmfFrequency, 6000), (.hfGain, 3), (.hfFrequency, 12000), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Toms Full", [(.gateMode, 1), (.gateThreshold, -16), (.gateRange, 20), (.gateRelease, 0.8), (.lfBell, 1), (.lfGain, 4), (.lfFrequency, 100), (.lmfGain, -4), (.lmfFrequency, 500), (.hmfGain, 3), (.hmfFrequency, 4000)]))
        list.append(preset("Floor Tom Boom", [(.gateMode, 1), (.gateThreshold, -18), (.gateRange, 20), (.gateRelease, 1), (.lfBell, 1), (.lfGain, 5), (.lfFrequency, 80), (.lmfGain, -3), (.lmfFrequency, 400), (.hmfGain, 2.5), (.hmfFrequency, 3500)]))
        list.append(preset("Hi-Hat Crisp", [(.hpf, 300), (.lmfGain, -2), (.lmfFrequency, 1000), (.hfGain, 3), (.hfFrequency, 12000), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Hi-Hat Soft", [(.hpf, 250), (.hfBell, 1), (.hfGain, -3), (.hfFrequency, 8000), (.lpf, 15000)]))
        list.append(preset("Overheads Clear", [(.hpf, 120), (.compThreshold, -6), (.compRatio, 2), (.compRelease, 0.6), (.lmfGain, -2), (.lmfFrequency, 400), (.hfGain, 3), (.hfFrequency, 12000)]))
        list.append(preset("Overheads Full Kit", [(.hpf, 40), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.5), (.lmfGain, -1.5), (.lmfFrequency, 500), (.hmfGain, 1), (.hmfFrequency, 3500), (.hfGain, 2)]))
        list.append(preset("Room Smash", [(.compThreshold, -20), (.compRatio, 20), (.compFast, 1), (.compRelease, 0.1), (.analog, 1), (.hfGain, 4), (.hfFrequency, 10000), (.lfGain, 2), (.lfFrequency, 100)]))
        list.append(preset("Room Natural", [(.compThreshold, -6), (.compRatio, 2), (.compRelease, 0.8), (.lmfGain, -2), (.lmfFrequency, 350), (.hfGain, 1.5)]))
        list.append(preset("Drum Bus Glue", [(.compThreshold, -8), (.compRatio, 4), (.compRelease, 0.3), (.lfGain, 1.5), (.lfFrequency, 80), (.hfGain, 1.5), (.hfFrequency, 10000)]))
        list.append(preset("Drum Bus Crush", [(.analog, 1), (.compThreshold, -18), (.compRatio, 10), (.compFast, 1), (.compRelease, 0.15), (.eqType, 1), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 100), (.hmfGain, 2), (.hmfFrequency, 3000)]))
        list.append(preset("Trap Hats & Perc", [(.hpf, 350), (.hmfGain, 2), (.hmfFrequency, 5000), (.hfGain, 4), (.hfFrequency, 14000), (.compThreshold, -6), (.compRatio, 3), (.compFast, 1)]))
        list.append(preset("Clap Snap", [(.hpf, 200), (.lmfGain, 2), (.lmfFrequency, 1000), (.hmfGain, 3), (.hmfFrequency, 3000), (.compThreshold, -8), (.compRatio, 4), (.compFast, 1), (.compRelease, 0.1)]))
        list.append(preset("Bass DI Solid", [(.hpf, 30), (.compThreshold, -12), (.compRatio, 4), (.compRelease, 0.4), (.lfGain, 2), (.lfFrequency, 80), (.lmfGain, 2), (.lmfFrequency, 800), (.lmfQ, 1), (.hmfGain, -1), (.hmfFrequency, 3000)]))
        list.append(preset("Bass Amp Grit", [(.analog, 1), (.micGain, 15), (.hpf, 35), (.compThreshold, -10), (.compRatio, 4), (.lmfGain, 3), (.lmfFrequency, 600), (.lpf, 6000), (.lfGain, 2)]))
        list.append(preset("808 Sub Control", [(.compThreshold, -12), (.compRatio, 6), (.compRelease, 0.6), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 55), (.lmfGain, -3), (.lmfFrequency, 250), (.lmfQ, 1.2), (.width, 0), (.widthFilter, 1)]))
        list.append(preset("808 Distorted", [(.analog, 1), (.micGain, 25), (.compThreshold, -14), (.compRatio, 8), (.compRelease, 0.3), (.hmfGain, 4), (.hmfFrequency, 1000), (.hmfQ, 0.8), (.lmfGain, -2), (.lmfFrequency, 300)]))
        list.append(preset("Synth Bass Tight", [(.hpf, 30), (.compThreshold, -10), (.compRatio, 4), (.compFast, 1), (.compRelease, 0.2), (.lfGain, 1.5), (.lfFrequency, 70), (.hmfGain, 2), (.hmfFrequency, 2000)]))
        list.append(preset("Upright Bass", [(.hpf, 40), (.lfBell, 1), (.lfGain, -2), (.lfFrequency, 120), (.hmfGain, 2), (.hmfFrequency, 1500), (.hmfQ, 0.8), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.6)]))
        list.append(preset("Bass Mono Anchor", [(.width, 0), (.widthFilter, 1), (.compThreshold, -10), (.compRatio, 4), (.hpf, 30)]))
        list.append(preset("Acoustic Strum", [(.hpf, 90), (.lmfGain, -3), (.lmfFrequency, 220), (.lmfQ, 1.2), (.hmfGain, 1), (.hmfFrequency, 3000), (.hfGain, 3), (.hfFrequency, 10000), (.compThreshold, -10), (.compRatio, 3), (.compRelease, 0.4)]))
        list.append(preset("Acoustic Fingerpick", [(.hpf, 60), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 150), (.hmfGain, 1.5), (.hmfFrequency, 5000), (.hmfQ, 0.7), (.compThreshold, -8), (.compRatio, 2), (.compRelease, 0.6)]))
        list.append(preset("Electric Clean", [(.hpf, 100), (.hmfGain, 2), (.hmfFrequency, 3000), (.hfGain, 2), (.hfFrequency, 10000), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.3)]))
        list.append(preset("Electric Crunch", [(.hpf, 90), (.lmfGain, -3), (.lmfFrequency, 400), (.hmfGain, 2.5), (.hmfFrequency, 2000), (.lpf, 12000), (.eqType, 1)]))
        list.append(preset("Heavy Guitar Wall", [(.hpf, 80), (.lpf, 9000), (.lmfGain, -2.5), (.lmfFrequency, 500), (.lmfQ, 0.8), (.hmfGain, 1.5), (.hmfFrequency, 1800), (.eqType, 1), (.extraWide, 1)]))
        list.append(preset("Funk Guitar", [(.hpf, 150), (.compThreshold, -12), (.compRatio, 4), (.compFast, 1), (.compRelease, 0.15), (.hmfGain, 3), (.hmfFrequency, 4000), (.hfGain, 2)]))
        list.append(preset("Lead Guitar Sing", [(.hpf, 100), (.hmfGain, 3), (.hmfFrequency, 2500), (.hmfQ, 0.8), (.compThreshold, -6), (.compRatio, 3), (.compRelease, 0.4), (.lmfGain, -1.5), (.lmfFrequency, 300)]))
        list.append(preset("Guitar Out of the Way", [(.hpf, 120), (.hmfGain, -3), (.hmfFrequency, 2800), (.hmfQ, 0.8), (.hfGain, 1.5), (.hfFrequency, 12000)]))
        list.append(preset("Grand Piano", [(.hpf, 30), (.lmfGain, -2), (.lmfFrequency, 400), (.lmfQ, 0.9), (.hfGain, 2), (.hfFrequency, 12000), (.compThreshold, -6), (.compRatio, 2), (.compRelease, 0.8)]))
        list.append(preset("Pop Piano Bright", [(.hpf, 120), (.hmfGain, 2.5), (.hmfFrequency, 3000), (.hfGain, 2.5), (.compThreshold, -10), (.compRatio, 3), (.compRelease, 0.4)]))
        list.append(preset("Warm EP", [(.analog, 1), (.micGain, 10), (.hpf, 50), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 200), (.lpf, 12000), (.compThreshold, -8), (.compRatio, 2.5), (.compRelease, 0.6)]))
        list.append(preset("Organ Drive", [(.analog, 1), (.micGain, 20), (.hpf, 60), (.lmfGain, 2), (.lmfFrequency, 800), (.lpf, 10000), (.compThreshold, -6), (.compRatio, 3)]))
        list.append(preset("Reed EP Bite", [(.hpf, 70), (.hmfGain, 3), (.hmfFrequency, 1500), (.hmfQ, 1), (.lmfGain, -2), (.lmfFrequency, 300), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Keys Background", [(.hpf, 200), (.hmfGain, -2.5), (.hmfFrequency, 2500), (.hmfQ, 0.7), (.extraWide, 1), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Upright Piano Lo-fi", [(.analog, 1), (.hpf, 150), (.lpf, 6000), (.lmfGain, 3), (.lmfFrequency, 600), (.compThreshold, -10), (.compRatio, 4)]))
        list.append(preset("Synth Pad Wide", [(.hpf, 150), (.hfGain, 1.5), (.hfFrequency, 12000), (.lmfGain, -2), (.lmfFrequency, 400), (.extraWide, 1), (.widthFilter, 1)]))
        list.append(preset("Synth Lead Cut", [(.hpf, 150), (.hmfGain, 3), (.hmfFrequency, 2000), (.compThreshold, -10), (.compRatio, 4), (.compRelease, 0.2)]))
        list.append(preset("Synth Pluck Snap", [(.hpf, 120), (.compThreshold, -12), (.compRatio, 5), (.compFast, 1), (.compRelease, 0.1), (.hmfGain, 2.5), (.hmfFrequency, 5000)]))
        list.append(preset("Arp Sparkle", [(.hpf, 200), (.hfGain, 4), (.hfFrequency, 14000), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Supersaw Tamer", [(.hpf, 100), (.hmfGain, -2.5), (.hmfFrequency, 3500), (.hmfQ, 1.2), (.lmfGain, -2), (.lmfFrequency, 350), (.extraWide, 1)]))
        list.append(preset("Analog Synth Warm", [(.analog, 1), (.micGain, 10), (.lpf, 10000), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 250), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Strings Lush", [(.hpf, 80), (.hmfGain, -1.5), (.hmfFrequency, 3000), (.hmfQ, 0.8), (.hfGain, 2.5), (.hfFrequency, 12000), (.compThreshold, -6), (.compRatio, 2), (.compRelease, 1)]))
        list.append(preset("Brass Bold", [(.hpf, 90), (.lmfGain, 1.5), (.lmfFrequency, 400), (.hmfGain, 2), (.hmfFrequency, 2500), (.compThreshold, -10), (.compRatio, 3), (.compRelease, 0.3)]))
        list.append(preset("Sax Smooth", [(.hpf, 80), (.lmfGain, -2), (.lmfFrequency, 1000), (.lmfQ, 1.2), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 200), (.compThreshold, -10), (.compRatio, 3)]))
        list.append(preset("Flute Air", [(.hpf, 200), (.hfGain, 3), (.hfFrequency, 10000), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Cello Body", [(.hpf, 50), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 150), (.hmfGain, 1.5), (.hmfFrequency, 2000), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Shaker & Tamb", [(.hpf, 350), (.hfGain, 2.5), (.hfFrequency, 12000), (.compThreshold, -6), (.compRatio, 3), (.compFast, 1)]))
        list.append(preset("Congas & Bongos", [(.hpf, 60), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 120), (.hmfGain, 2.5), (.hmfFrequency, 4000), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.2)]))
        list.append(preset("Percussion Loop", [(.hpf, 150), (.compThreshold, -12), (.compRatio, 4), (.compRelease, 0.2), (.hmfGain, 2), (.hmfFrequency, 5000), (.extraWide, 1)]))
        list.append(preset("Mix Bus Gentle", [(.compThreshold, -4), (.compRatio, 2), (.compRelease, 1), (.hfGain, 1), (.hfFrequency, 14000)]))
        list.append(preset("Mix Bus Punch", [(.compThreshold, -8), (.compRatio, 4), (.compRelease, 0.3), (.lfGain, 1.5), (.lfFrequency, 60), (.hfGain, 1.5)]))
        list.append(preset("Master Warmth", [(.analog, 1), (.lmfGain, 1), (.lmfFrequency, 250), (.lmfQ, 0.5), (.hfGain, 0.5), (.compThreshold, -4), (.compRatio, 2)]))
        list.append(preset("Beat Bus", [(.hpf, 30), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.4), (.lfGain, 1.5), (.lfFrequency, 90), (.hfGain, 2), (.hfFrequency, 12000)]))
        list.append(preset("Mono Check", [(.width, 0)]))
        list.append(preset("Wide Stereo Bus", [(.extraWide, 1), (.widthFilter, 1), (.hfGain, 1), (.hfFrequency, 12000)]))
        list.append(preset("Instrumental Under Vocal", [(.hmfGain, -2), (.hmfFrequency, 2500), (.hmfQ, 0.5), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Trap Vocal Lead", [(.hpf, 120), (.compThreshold, -16), (.compRatio, 6), (.compFast, 1), (.compRelease, 0.15), (.lmfGain, -3), (.lmfFrequency, 350), (.hmfGain, 2.5), (.hmfFrequency, 4000), (.hfGain, 4), (.hfFrequency, 13000), (.eqType, 1)]))
        list.append(preset("Trap 808", [(.analog, 1), (.micGain, 15), (.compThreshold, -12), (.compRatio, 6), (.compRelease, 0.5), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 50), (.hmfGain, 3), (.hmfFrequency, 900), (.width, 0), (.widthFilter, 1)]))
        list.append(preset("Trap Snare/Clap", [(.hpf, 180), (.hmfGain, 4), (.hmfFrequency, 3500), (.hfGain, 3), (.compThreshold, -10), (.compRatio, 5), (.compFast, 1), (.compRelease, 0.1), (.eqType, 1)]))
        list.append(preset("Trap Hi-Hats", [(.hpf, 350), (.hfGain, 5), (.hfFrequency, 14000), (.compThreshold, -6), (.compRatio, 3), (.compFast, 1)]))
        list.append(preset("Trap Melody", [(.hpf, 200), (.hmfGain, -3), (.hmfFrequency, 3000), (.lpf, 12000), (.extraWide, 1)]))
        list.append(preset("R&B Silky Vocal", [(.hpf, 80), (.compThreshold, -14), (.compRatio, 3), (.compRelease, 0.5), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 200), (.hmfGain, -1.5), (.hmfFrequency, 3000), (.hfGain, 4), (.hfFrequency, 12000)]))
        list.append(preset("R&B Stack Vocals", [(.hpf, 180), (.compThreshold, -16), (.compRatio, 5), (.compRelease, 0.4), (.hfGain, 4), (.hfFrequency, 14000), (.hmfGain, -2), (.hmfFrequency, 2500), (.extraWide, 1)]))
        list.append(preset("R&B Kick Soft", [(.lfBell, 1), (.lfGain, 3), (.lfFrequency, 60), (.lmfGain, -3), (.lmfFrequency, 350), (.hfGain, -2), (.compThreshold, -6), (.compRatio, 3)]))
        list.append(preset("R&B Bass Warm", [(.analog, 1), (.hpf, 30), (.lfGain, 2), (.lfFrequency, 100), (.lpf, 5000), (.compThreshold, -10), (.compRatio, 4), (.compRelease, 0.5)]))
        list.append(preset("R&B Keys Glow", [(.analog, 1), (.hpf, 80), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 250), (.lpf, 14000), (.extraWide, 1), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Boom Bap Drums", [(.analog, 1), (.micGain, 10), (.compThreshold, -16), (.compRatio, 10), (.compFast, 1), (.compRelease, 0.2), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 100), (.lpf, 12000), (.eqType, 1)]))
        list.append(preset("Hip-Hop Vocal", [(.hpf, 100), (.compThreshold, -15), (.compRatio, 5), (.compRelease, 0.25), (.lmfGain, -3), (.lmfFrequency, 400), (.hmfGain, 2.5), (.hmfFrequency, 3500), (.hfGain, 2)]))
        list.append(preset("Sample Chop Grit", [(.analog, 1), (.micGain, 20), (.hpf, 120), (.lpf, 8000), (.lmfGain, 2), (.lmfFrequency, 700), (.compThreshold, -10), (.compRatio, 4)]))
        list.append(preset("Hip-Hop Bass", [(.hpf, 25), (.compThreshold, -12), (.compRatio, 4), (.compRelease, 0.4), (.lfGain, 2.5), (.lfFrequency, 60), (.lmfGain, 1.5), (.lmfFrequency, 700)]))
        list.append(preset("Hip-Hop Snare", [(.eqType, 1), (.hpf, 90), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 200), (.hmfGain, 3.5), (.hmfFrequency, 5000), (.compThreshold, -12), (.compRatio, 4), (.compRelease, 0.15)]))
        list.append(preset("Pop Lead Vocal", [(.hpf, 100), (.compThreshold, -15), (.compRatio, 4), (.compRelease, 0.3), (.lmfGain, -2.5), (.lmfFrequency, 300), (.hmfGain, 1.5), (.hmfFrequency, 3000), (.hfGain, 4.5), (.hfFrequency, 15000)]))
        list.append(preset("Pop Drums Tight", [(.compThreshold, -10), (.compRatio, 4), (.compRelease, 0.2), (.lfGain, 2), (.lfFrequency, 80), (.hfGain, 2.5), (.hfFrequency, 12000), (.eqType, 1)]))
        list.append(preset("Pop Synth Bright", [(.hpf, 150), (.hfGain, 3), (.hfFrequency, 12000), (.extraWide, 1), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Pop Acoustic", [(.hpf, 120), (.lmfGain, -3), (.lmfFrequency, 220), (.hfGain, 3.5), (.hfFrequency, 12000), (.compThreshold, -10), (.compRatio, 3)]))
        list.append(preset("Pop Bass Clean", [(.hpf, 30), (.compThreshold, -10), (.compRatio, 4), (.lfGain, 2), (.lfFrequency, 80), (.hmfGain, 2), (.hmfFrequency, 1000)]))
        list.append(preset("Rock Vocal", [(.analog, 1), (.micGain, 15), (.hpf, 100), (.compThreshold, -14), (.compRatio, 5), (.compRelease, 0.3), (.hmfGain, 3), (.hmfFrequency, 2500), (.hfGain, 1.5)]))
        list.append(preset("Rock Kick", [(.eqType, 1), (.lfBell, 1), (.lfGain, 4), (.lfFrequency, 70), (.lmfGain, -5), (.lmfFrequency, 400), (.hmfGain, 4), (.hmfFrequency, 3500), (.compThreshold, -8), (.compRatio, 4)]))
        list.append(preset("Rock Snare", [(.eqType, 1), (.gateMode, 1), (.gateThreshold, -14), (.gateRange, 20), (.gateRelease, 0.3), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 220), (.hmfGain, 3), (.hmfFrequency, 4500), (.compThreshold, -10), (.compRatio, 4)]))
        list.append(preset("Rock Guitars", [(.hpf, 90), (.lpf, 10000), (.hmfGain, 2), (.hmfFrequency, 1500), (.lmfGain, -2), (.lmfFrequency, 450), (.eqType, 1), (.extraWide, 1)]))
        list.append(preset("Rock Bass Pick", [(.analog, 1), (.hpf, 35), (.lmfGain, 2.5), (.lmfFrequency, 800), (.hmfGain, 2), (.hmfFrequency, 2500), (.compThreshold, -12), (.compRatio, 5)]))
        list.append(preset("Gospel Choir", [(.hpf, 110), (.compThreshold, -12), (.compRatio, 2.5), (.compRelease, 1), (.lmfGain, -2), (.lmfFrequency, 350), (.hfGain, 3), (.hfFrequency, 12000), (.extraWide, 1)]))
        list.append(preset("Gospel Organ", [(.analog, 1), (.micGain, 15), (.hpf, 50), (.lmfGain, 2), (.lmfFrequency, 700), (.lpf, 11000), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Gospel Drums", [(.compThreshold, -10), (.compRatio, 4), (.compFast, 1), (.compRelease, 0.15), (.lfGain, 2), (.lfFrequency, 80), (.hmfGain, 2.5), (.hmfFrequency, 4000), (.eqType, 1)]))
        list.append(preset("Gospel Keys", [(.hpf, 100), (.hmfGain, 2), (.hmfFrequency, 3000), (.hfGain, 2), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Gospel Bass", [(.hpf, 30), (.compThreshold, -12), (.compRatio, 5), (.compRelease, 0.3), (.lfGain, 1.5), (.lfFrequency, 80), (.hmfGain, 2.5), (.hmfFrequency, 1000)]))
        list.append(preset("Neo Soul Vocal", [(.analog, 1), (.micGain, 10), (.hpf, 70), (.compThreshold, -12), (.compRatio, 3), (.compRelease, 0.6), (.lfBell, 1), (.lfGain, 1.5), (.lfFrequency, 180), (.hfGain, 2.5), (.hfFrequency, 11000)]))
        list.append(preset("Neo Soul EP", [(.analog, 1), (.hpf, 50), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 200), (.lpf, 9000), (.compThreshold, -8), (.compRatio, 2.5)]))
        list.append(preset("Neo Soul Drums", [(.analog, 1), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.4), (.lpf, 11000), (.lfGain, 1.5), (.lfFrequency, 90)]))
        list.append(preset("Neo Soul Bass", [(.analog, 1), (.hpf, 30), (.lfGain, 2.5), (.lfFrequency, 90), (.lpf, 3000), (.compThreshold, -10), (.compRatio, 4)]))
        list.append(preset("Neo Soul Guitar", [(.hpf, 120), (.lmfGain, 1.5), (.lmfFrequency, 800), (.lpf, 10000), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Lo-fi Drums", [(.analog, 1), (.micGain, 15), (.hpf, 120), (.lpf, 7000), (.compThreshold, -14), (.compRatio, 8), (.compRelease, 0.3)]))
        list.append(preset("Lo-fi Keys", [(.analog, 1), (.hpf, 100), (.lpf, 5000), (.lmfGain, 2.5), (.lmfFrequency, 500), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Lo-fi Vocal", [(.hpf, 300), (.lpf, 5000), (.hmfGain, 4), (.hmfFrequency, 1500), (.compThreshold, -14), (.compRatio, 8), (.analog, 1)]))
        list.append(preset("Lo-fi Bass", [(.analog, 1), (.hpf, 30), (.lpf, 3000), (.lfGain, 1.5), (.lfFrequency, 90), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Lo-fi Master", [(.analog, 1), (.hpf, 60), (.lpf, 10000), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.6), (.width, 0.7)]))
        list.append(preset("EDM Kick", [(.eqType, 1), (.lfBell, 1), (.lfGain, 4), (.lfFrequency, 50), (.lmfGain, -5), (.lmfFrequency, 300), (.hmfGain, 3), (.hmfFrequency, 5000), (.compThreshold, -8), (.compRatio, 4), (.compFast, 1)]))
        list.append(preset("EDM Lead", [(.hpf, 150), (.hmfGain, 2.5), (.hmfFrequency, 2500), (.hfGain, 3), (.hfFrequency, 14000), (.compThreshold, -10), (.compRatio, 4), (.compFast, 1)]))
        list.append(preset("EDM Bass", [(.hpf, 35), (.compThreshold, -14), (.compRatio, 6), (.compRelease, 0.15), (.lfGain, 2), (.lfFrequency, 60), (.hmfGain, 3), (.hmfFrequency, 1500)]))
        list.append(preset("EDM Vocal", [(.hpf, 200), (.compThreshold, -18), (.compRatio, 8), (.compFast, 1), (.compRelease, 0.15), (.hmfGain, 2), (.hmfFrequency, 4000), (.hfGain, 5), (.hfFrequency, 14000)]))
        list.append(preset("EDM Pad Pump", [(.hpf, 200), (.compThreshold, -18), (.compRatio, 10), (.compRelease, 0.35), (.extraWide, 1), (.widthFilter, 1)]))
        list.append(preset("Live Vocal Mic", [(.hpf, 120), (.compThreshold, -14), (.compRatio, 4), (.compRelease, 0.3), (.gateThreshold, -26), (.gateRange, 10), (.hmfGain, 2), (.hmfFrequency, 3000), (.lmfGain, -2), (.lmfFrequency, 350)]))
        list.append(preset("Live Kick", [(.gateMode, 1), (.gateThreshold, -14), (.gateRange, 25), (.gateFast, 1), (.gateRelease, 0.2), (.lfBell, 1), (.lfGain, 4), (.lfFrequency, 70), (.lmfGain, -4), (.lmfFrequency, 380), (.hmfGain, 3), (.hmfFrequency, 3000)]))
        list.append(preset("Live Snare", [(.gateMode, 1), (.gateThreshold, -14), (.gateRange, 20), (.gateFast, 1), (.gateRelease, 0.3), (.hpf, 90), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 200), (.hmfGain, 3), (.hmfFrequency, 4500), (.compThreshold, -8), (.compRatio, 4)]))
        list.append(preset("Live Bass DI", [(.hpf, 35), (.compThreshold, -12), (.compRatio, 4), (.lfGain, 2), (.lfFrequency, 80), (.hmfGain, 1.5), (.hmfFrequency, 1200)]))
        list.append(preset("Live Guitar Amp", [(.hpf, 100), (.lmfGain, -3), (.lmfFrequency, 400), (.hmfGain, 2), (.hmfFrequency, 2000), (.lpf, 10000)]))
        list.append(preset("Clean Vocal", [(.hpf, 80), (.compThreshold, -10), (.compRatio, 2), (.compRelease, 0.5)]))
        list.append(preset("Clean Instrument", [(.hpf, 40), (.compThreshold, -8), (.compRatio, 2), (.compRelease, 0.6)]))
        list.append(preset("Clean Bus", [(.compThreshold, -6), (.compRatio, 1.8), (.compRelease, 1)]))
        list.append(preset("Clean Low Cut", [(.hpf, 60)]))
        list.append(preset("Punchy Drums", [(.compThreshold, -12), (.compRatio, 4), (.compRelease, 0.15), (.lfBell, 1), (.lfGain, 2.5), (.lfFrequency, 100), (.hmfGain, 2), (.hmfFrequency, 4000), (.eqType, 1)]))
        list.append(preset("Punchy Bass", [(.compThreshold, -12), (.compRatio, 6), (.compRelease, 0.15), (.lfBell, 1), (.lfGain, 3), (.lfFrequency, 80), (.hpf, 30)]))
        list.append(preset("Punchy Vocal", [(.hpf, 100), (.compThreshold, -15), (.compRatio, 6), (.compFast, 1), (.compRelease, 0.2), (.hmfGain, 2.5), (.hmfFrequency, 3000)]))
        list.append(preset("Punchy Mix", [(.compThreshold, -8), (.compRatio, 4), (.compRelease, 0.2), (.lfGain, 1.5), (.lfFrequency, 70)]))
        list.append(preset("Warm Vocal", [(.analog, 1), (.micGain, 10), (.hpf, 70), (.lfBell, 1), (.lfGain, 2), (.lfFrequency, 220), (.lpf, 14000), (.compThreshold, -10), (.compRatio, 3)]))
        list.append(preset("Warm Instrument", [(.analog, 1), (.lpf, 10000), (.lmfGain, 1.5), (.lmfFrequency, 300), (.lmfQ, 0.6)]))
        list.append(preset("Warm Drums", [(.analog, 1), (.micGain, 10), (.lpf, 10000), (.lfGain, 1.5), (.lfFrequency, 90), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Warm Bus", [(.analog, 1), (.lmfGain, 1.5), (.lmfFrequency, 250), (.lmfQ, 0.5), (.compThreshold, -6), (.compRatio, 2)]))
        list.append(preset("Aggressive Vocal", [(.analog, 1), (.micGain, 25), (.hpf, 120), (.compThreshold, -18), (.compRatio, 10), (.compFast, 1), (.compRelease, 0.15), (.hmfGain, 4), (.hmfFrequency, 2500), (.eqType, 1)]))
        list.append(preset("Aggressive Drums", [(.analog, 1), (.micGain, 15), (.compThreshold, -20), (.compRatio, 20), (.compFast, 1), (.compRelease, 0.1), (.hfGain, 3), (.lfGain, 2), (.eqType, 1)]))
        list.append(preset("Aggressive Bass", [(.analog, 1), (.micGain, 30), (.hpf, 35), (.compThreshold, -16), (.compRatio, 8), (.hmfGain, 4), (.hmfFrequency, 1000)]))
        list.append(preset("Aggressive Synth", [(.analog, 1), (.micGain, 20), (.hpf, 100), (.hmfGain, 3.5), (.hmfFrequency, 2000), (.compThreshold, -14), (.compRatio, 8), (.compFast, 1)]))
        list.append(preset("Vintage Vocal", [(.analog, 1), (.micGain, 15), (.hpf, 150), (.lpf, 9000), (.hmfGain, 2), (.hmfFrequency, 1800), (.compThreshold, -12), (.compRatio, 4), (.compRelease, 0.6)]))
        list.append(preset("Vintage Drums", [(.analog, 1), (.micGain, 15), (.hpf, 80), (.lpf, 8000), (.compThreshold, -14), (.compRatio, 8), (.compRelease, 0.4), (.width, 0.4)]))
        list.append(preset("Vintage Keys", [(.analog, 1), (.lpf, 7000), (.lmfGain, 2), (.lmfFrequency, 500), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Vintage Bus", [(.analog, 1), (.lpf, 12000), (.compThreshold, -8), (.compRatio, 3), (.compRelease, 0.8), (.width, 0.8)]))
        list.append(preset("Modern Vocal", [(.hpf, 110), (.compThreshold, -16), (.compRatio, 5), (.compRelease, 0.2), (.lmfGain, -3), (.lmfFrequency, 300), (.hfGain, 5), (.hfFrequency, 16000), (.eqType, 1)]))
        list.append(preset("Modern Drums", [(.hpf, 30), (.compThreshold, -10), (.compRatio, 4), (.compFast, 1), (.compRelease, 0.15), (.lfGain, 2), (.lfFrequency, 60), (.hfGain, 3), (.hfFrequency, 12000), (.eqType, 1)]))
        list.append(preset("Modern Instrument", [(.hpf, 150), (.hfGain, 2.5), (.hfFrequency, 12000), (.compThreshold, -8), (.compRatio, 3)]))
        list.append(preset("Modern Mix", [(.hpf, 25), (.compThreshold, -8), (.compRatio, 4), (.compRelease, 0.3), (.lfGain, 1.5), (.lfFrequency, 50), (.hfGain, 2), (.hfFrequency, 15000)]))
        list.append(preset("Glue Drums", [(.compThreshold, -8), (.compRatio, 2), (.compRelease, 0.3)]))
        list.append(preset("Glue Vocals", [(.hpf, 100), (.compThreshold, -10), (.compRatio, 3), (.compRelease, 0.8)]))
        list.append(preset("Glue Music", [(.compThreshold, -8), (.compRatio, 2), (.compRelease, 0.6)]))
        list.append(preset("Glue Master", [(.compThreshold, -6), (.compRatio, 4), (.compRelease, 0.6)]))
        list.append(preset("Air Vocal", [(.hfGain, 5), (.hfFrequency, 16000), (.hpf, 80), (.compThreshold, -8), (.compRatio, 2)]))
        list.append(preset("Air Acoustic", [(.hpf, 80), (.lmfGain, -2), (.lmfFrequency, 220), (.hfGain, 4), (.hfFrequency, 12000)]))
        list.append(preset("Air Cymbals", [(.hpf, 250), (.hfGain, 4), (.hfFrequency, 14000)]))
        list.append(preset("Air Master", [(.hfGain, 1.5), (.hfFrequency, 16000)]))
        return list
    }()
}
