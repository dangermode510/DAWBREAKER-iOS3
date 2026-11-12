// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - How the mixer's Console E knobs turn (UI/AltConsoleE.swift, AltCEKnob)
//
// Each knob maps a knob position (0...1, fully left to fully right) to the channel's Console E
// parameter on Console E's own taper (CEParameterSpec.normalized / denormalized), with one
// exception: the LPF turns high to low. Fully left is OUT (filter open, past 22 kHz), the first
// step right is 22 kHz, and turning on sweeps the cutoff down to 3 kHz, so the knob starts at
// the top of its range like a hardware low-pass. The HPF keeps Console E's taper (OUT fully left,
// then 16 Hz up to 350 Hz): its off position is already its lowest frequency. Only the mixer knob
// moves; the parameter's values, presets, automation and the plug-in faceplate are unchanged.

enum ConsoleEKnobTaper {
    /// Where Console E's OUT-first filter taper ends its OUT stretch: OUT below it, the
    /// frequencies from it to 1 (CEParameterSpec.normalized for a 0-minimum logarithmic range).
    static let outStretch = 0.04

    /// True for the knobs that turn high to low.
    static func sweepsDown(_ parameter: StripParameter) -> Bool { parameter == .lpf }

    /// Knob position (0...1) for a parameter value.
    static func position(_ value: Float, for parameter: StripParameter) -> Double {
        let normal = parameter.spec.normalized(value)
        return sweepsDown(parameter) ? flip(normal) : normal
    }

    /// Parameter value for a knob position: the inverse of `position`.
    static func value(at position: Double, for parameter: StripParameter) -> Float {
        parameter.spec.denormalized(sweepsDown(parameter) ? flip(position) : position)
    }

    /// Mirrors the frequency stretch end for end, leaving OUT where it is. Its own inverse.
    static func flip(_ normal: Double) -> Double {
        normal < outStretch ? normal : 1 + outStretch - normal
    }
}
