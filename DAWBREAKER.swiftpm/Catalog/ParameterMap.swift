// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The one parameter map
//
// Every control in DAWBREAKER (a knob on a module face, a label, a MIDI assignment, a preset
// value, the DSP itself) refers to a parameter by its `ParameterID`, and gets the parameter's
// range, default, units and display formatting from one `ParameterSpec`. Nothing else is
// allowed to invent a range or a unit. Add a parameter here once and every layer sees it.

/// Stable string key. Saved in projects and presets, so never rename one that has shipped;
/// add a new one and migrate instead.
struct ParameterID: Hashable, Codable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(stringLiteral value: String) { rawValue = value }
    init(_ value: String) { rawValue = value }
    var description: String { rawValue }
}

/// How a control's travel maps to the value. Linear covers most things; `.decibels` is still
/// linear in dB (the value *is* dB) and only changes the readout; `.logarithmic` is for
/// frequencies, where the middle of the knob should sit at the geometric middle of the range;
/// `.cubic` is for times that start near zero (an MS26 envelope: value = min + travel³ × span),
/// so the short times get most of the knob; `.offThenLog` is a filter that switches OUT at 0
/// (Console E's HPF / LPF): its first `offStretch` of travel is OUT, the rest logarithmic from
/// the spec's `logFloor` up to its maximum.
enum ParameterTaper: String, Codable {
    case linear
    case logarithmic
    case cubic
    case offThenLog

    static let offStretch = 0.04
}

enum ParameterUnit: String, Codable {
    case none
    case decibels
    case percent
    case hertz
    case milliseconds
    case pan          // -1 (left) … +1 (right)
    case toggle       // 0 or 1
    case steps        // integer choices (ratio buttons, stage counts)
}

/// How fast a moved control is heard: every knob, fader, send and Dry/Wet glides to a new value
/// with this one-pole time constant, per sample (gains) or per 16-frame slice (filters and
/// other coefficients, `ModuleBase`): 90 % of a jump within 3.5 ms, 99 % within 7 ms, and
/// no click on a full-range jump. Before 2026-11-14 most glides were 20 to 30 ms, and the
/// 500-series modules glided once per buffer, so a 1024-frame buffer took over half a second.
/// The check: tools/knobtaper/check.sh (R KNOB RESPONSE).
enum ControlGlide {
    static let seconds = 0.0015
}

/// Everything the app needs to know about one parameter.
struct ParameterSpec: Hashable {
    let id: ParameterID
    /// Engraved label on the face, e.g. "INPUT". Short, upper case.
    let label: String
    let minimum: Double
    let maximum: Double
    let defaultValue: Double
    let unit: ParameterUnit
    let taper: ParameterTaper
    /// Names for `.steps` parameters (index = value). Empty for continuous parameters.
    let stepNames: [String]
    /// Time constant of the engine's glide to a new value (zipper-noise protection), seconds.
    /// 0 for switches, which change at a block boundary. Knobs use `ControlGlide.seconds`.
    let smoothingSeconds: Double
    /// `.offThenLog` only: the lowest frequency past OUT.
    let logFloor: Double

    init(id: ParameterID, label: String, minimum: Double, maximum: Double, defaultValue: Double,
         unit: ParameterUnit, taper: ParameterTaper = .linear, stepNames: [String] = [],
         smoothingSeconds: Double = ControlGlide.seconds, logFloor: Double = 0) {
        self.id = id
        self.label = label
        self.minimum = minimum
        self.maximum = maximum
        self.defaultValue = defaultValue
        self.unit = unit
        self.taper = taper
        self.stepNames = stepNames
        self.smoothingSeconds = smoothingSeconds
        self.logFloor = logFloor
    }

    static func toggle(_ id: ParameterID, label: String, defaultOn: Bool = false) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: 0, maximum: 1, defaultValue: defaultOn ? 1 : 0,
                      unit: .toggle, stepNames: ["OFF", "ON"], smoothingSeconds: 0)
    }

    static func steps(_ id: ParameterID, label: String, names: [String], defaultIndex: Int = 0) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: 0, maximum: Double(max(names.count - 1, 0)),
                      defaultValue: Double(defaultIndex), unit: .steps, stepNames: names, smoothingSeconds: 0)
    }

    var isSwitch: Bool { unit == .toggle || unit == .steps }

    /// The same parameter with a longer glide (time constant in seconds): for the few controls
    /// that sweep a modulated delay, where a 1.5 ms glide would zip.
    func gliding(_ seconds: Double) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: minimum, maximum: maximum, defaultValue: defaultValue, unit: unit,
                      taper: taper, stepNames: stepNames, smoothingSeconds: seconds)
    }

    /// The same parameter with no glide: for times the DSP reaches by its own crossfade
    /// (`CrossfadeTap`), where a glide would sweep the pitch.
    var instant: ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: minimum, maximum: maximum, defaultValue: defaultValue, unit: unit,
                      taper: taper, stepNames: stepNames, smoothingSeconds: 0)
    }

    func clamped(_ value: Double) -> Double {
        let v = value.isFinite ? value : defaultValue
        let c = min(max(v, minimum), maximum)
        return isSwitch ? c.rounded() : c
    }

    // MARK: Knob travel (0…1) <-> value. Used by knobs, faders, MIDI CC and automation alike.

    func normalized(_ value: Double) -> Double {
        let v = clamped(value)
        guard maximum > minimum else { return 0 }
        switch taper {
        case .linear:
            return (v - minimum) / (maximum - minimum)
        case .logarithmic:
            let lo = max(minimum, 1e-6), hi = max(maximum, lo * 1.000001)
            return log(max(v, lo) / lo) / log(hi / lo)
        case .cubic:
            return cbrt((v - minimum) / (maximum - minimum))
        case .offThenLog:
            let f = ParameterTaper.offStretch, lo = max(logFloor, 1e-6)
            return v < lo ? 0 : f + (1 - f) * log(v / lo) / log(max(maximum, lo * 1.000001) / lo)
        }
    }

    func denormalized(_ t: Double) -> Double {
        let u = min(max(t.isFinite ? t : 0, 0), 1)
        switch taper {
        case .linear:
            return clamped(minimum + u * (maximum - minimum))
        case .logarithmic:
            let lo = max(minimum, 1e-6), hi = max(maximum, lo * 1.000001)
            return clamped(lo * pow(hi / lo, u))
        case .cubic:
            return clamped(minimum + u * u * u * (maximum - minimum))
        case .offThenLog:
            let f = ParameterTaper.offStretch, lo = max(logFloor, 1e-6)
            return u < f ? minimum : clamped(lo * pow(max(maximum, lo * 1.000001) / lo, (u - f) / (1 - f)))
        }
    }

    /// The text a readout shows while the control moves, units included: what the module really
    /// does with the value (ParameterDisplay), not just the stored number.
    func formatted(_ value: Double) -> String { formatted(value, context: nil) }

    /// `context`: the value of `ParameterDisplay.context(of: id)` (a SYNC key, a ROOM switch),
    /// when the readout depends on it; nil reads it at its default.
    func formatted(_ value: Double, context: Double?) -> String {
        let v = clamped(value)
        if let text = ParameterDisplay.text(self, v, context: context) { return text }
        switch unit {
        case .none:
            // A 0 … 10 dial reads like the printed scale; other plain numbers keep two decimals.
            return minimum == 0 && maximum == 10 ? String(format: "%.1f", v) : String(format: "%.2f", v)
        case .decibels:
            if v <= minimum && minimum <= -90 { return "-inf dB" }
            if v <= -59.5 && ParameterDisplay.mutesAtMinimum.contains(id) { return "-inf dB" }
            return ParameterDisplay.db(v)
        case .percent:
            return String(format: "%.0f %%", v)
        case .hertz:
            return ParameterDisplay.hz(v)
        case .milliseconds:
            return ParameterDisplay.ms(v)
        case .pan:
            return PanReadout.text(v)          // the scale: L64 … C … R63
        case .toggle, .steps:
            let index = Int(v.rounded())
            return stepNames.indices.contains(index) ? stepNames[index] : "\(index)"
        }
    }
}

// MARK: - A set of values

/// Lets `[ParameterID: Double]` save as a normal JSON object ("trim.input": 0) instead of a
/// flat key/value array. Swift provides the implementation for String-backed raw values.
extension ParameterID: CodingKeyRepresentable {}

/// Parameter values for one processor instance, keyed by ID. Missing keys mean "default".
typealias ParameterValues = [ParameterID: Double]

extension Dictionary where Key == ParameterID, Value == Double {
    func value(for spec: ParameterSpec) -> Double {
        spec.clamped(self[spec.id] ?? spec.defaultValue)
    }
}

/// dB <-> linear gain helpers everybody uses, so there is one definition.
enum Gain {
    @inline(__always) static func linear(fromDecibels dB: Double) -> Double {
        dB <= -120 ? 0 : pow(10, dB / 20)
    }
    @inline(__always) static func linear(fromDecibels dB: Float) -> Float {
        dB <= -120 ? 0 : powf(10, dB / 20)
    }
    @inline(__always) static func decibels(fromLinear g: Double) -> Double {
        g <= 1e-6 ? -120 : 20 * log10(g)
    }
}

/// A send's level: stored as gain, 0 (off) … 1 (unity), the same value the Mixer's send
/// knobs and sliders, Quick Track's send knobs, automation and MIDI Learn move. Every send
/// control reads it in dB: "-∞ dB" at zero, "0.0 dB" at unity, "-6.0 dB" at half.
enum SendLevel {
    /// The parameter the send knobs use (`SendsView.sendSpec`): its readout is `text`.
    static let parameterID: ParameterID = "send.level"
    /// Below this the send is silent and reads -∞ (-80 dB).
    static let silent = 0.0001

    static func text(_ gain: Double) -> String {
        guard gain > silent else { return "-∞ dB" }
        let rounded = (Gain.decibels(fromLinear: gain) * 10).rounded() / 10
        return String(format: "%.1f dB", rounded == 0 ? 0 : rounded)
    }
}
