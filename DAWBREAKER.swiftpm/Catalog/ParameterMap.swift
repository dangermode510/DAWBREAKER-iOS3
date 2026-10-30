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
/// frequencies, where the middle of the knob should sit at the geometric middle of the range.
enum ParameterTaper: String, Codable {
    case linear
    case logarithmic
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
    /// Seconds the engine takes to glide to a new value (zipper-noise protection).
    /// 0 for switches, which change at a block boundary.
    let smoothingSeconds: Double

    init(id: ParameterID, label: String, minimum: Double, maximum: Double, defaultValue: Double,
         unit: ParameterUnit, taper: ParameterTaper = .linear, stepNames: [String] = [],
         smoothingSeconds: Double = 0.02) {
        self.id = id
        self.label = label
        self.minimum = minimum
        self.maximum = maximum
        self.defaultValue = defaultValue
        self.unit = unit
        self.taper = taper
        self.stepNames = stepNames
        self.smoothingSeconds = smoothingSeconds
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
        }
    }

    /// The text a readout shows while the control moves, units included.
    func formatted(_ value: Double) -> String {
        let v = clamped(value)
        switch unit {
        case .none:
            return String(format: "%.2f", v)
        case .decibels:
            if v <= minimum && minimum <= -90 { return "-inf dB" }
            return String(format: "%+.1f dB", v)
        case .percent:
            return String(format: "%.0f %%", v)
        case .hertz:
            return v >= 1000 ? String(format: "%.2f kHz", v / 1000) : String(format: "%.0f Hz", v)
        case .milliseconds:
            return String(format: "%.1f ms", v)
        case .pan:
            let amount = Int((abs(v) * 100).rounded())
            if amount == 0 { return "C" }
            return v < 0 ? "L\(amount)" : "R\(amount)"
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
