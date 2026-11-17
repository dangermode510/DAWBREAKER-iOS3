// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - How the mixer's Console E knobs turn (UI/AltConsoleE.swift, AltCEKnob)
//
// Each knob maps a knob position (0...1, fully left to fully right) to the channel's Console E
// parameter on Console E's own taper (CEParameterSpec.normalized / denormalized), with one
// exception: the LPF. Its off position points right: fully right is OUT (filter open, past
// 22 kHz), the first step left is 22 kHz, and turning left sweeps the cutoff down to 3 kHz fully
// left, high to low, like the Console E faceplate and a hardware low-pass. Its value ring starts
// at OUT (fully right, `origin`). The HPF keeps Console E's taper (OUT fully left, then 16 Hz up
// to 350 Hz): its off position is already its lowest frequency. Only the mixer knob moves; the
// parameter's values, presets, automation and the plug-in faceplate are unchanged.

enum ConsoleEKnobTaper {
    /// Where Console E's OUT-first filter taper ends its OUT stretch: OUT below it, the
    /// frequencies from it to 1 (CEParameterSpec.normalized for a 0-minimum logarithmic range).
    static let outStretch = 0.04

    /// True for the knobs whose off position is fully right (OUT right, then high to low).
    static func sweepsDown(_ parameter: StripParameter) -> Bool { parameter == .lpf }

    /// Where the knob's value ring starts when it isn't the knob's usual origin: fully right,
    /// at OUT, on the LPF; nil for every other knob.
    static func origin(for parameter: StripParameter) -> Double? { sweepsDown(parameter) ? 1 : nil }

    /// Knob position (0...1) for a parameter value.
    static func position(_ value: Float, for parameter: StripParameter) -> Double {
        let normal = parameter.spec.normalized(value)
        return sweepsDown(parameter) ? offRight(normal) : normal
    }

    /// Parameter value for a knob position: the inverse of `position`.
    static func value(at position: Double, for parameter: StripParameter) -> Float {
        parameter.spec.denormalized(sweepsDown(parameter) ? normal(atOffRight: position) : position)
    }

    /// Knob position for Console E's normal (OUT below `outStretch`, then lowest to highest
    /// frequency): OUT moves to the right end, the frequencies fill the rest, lowest fully left,
    /// highest next to OUT. So turning left from OUT sweeps high to low.
    static func offRight(_ normal: Double) -> Double {
        normal < outStretch ? 1 - normal : normal - outStretch
    }

    /// The inverse of `offRight`.
    static func normal(atOffRight position: Double) -> Double {
        position > 1 - outStretch ? 1 - position : position + outStretch
    }
}
