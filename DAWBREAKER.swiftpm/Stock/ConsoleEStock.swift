// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

enum ConsoleEStock {
    /// The id the Console E plug-in had before it left the 500 RACK. Songs that still carry one
    /// open with that bay empty (ProjectStore.repair).
    static let typeID = "danger.consolee"

    /// The control's value as every readout shows it (the panel's value tag, the control bar,
    /// Quick Track, automation): Console E's own text, with its unit (`CEParameterSpec.formatted`).
    static func text(_ p: StripParameter, _ v: Float) -> String {
        let s = p.spec
        if s.discrete && !(s.minValue == 0 && s.maxValue == 1) && p != .hpfSlope { return "\(Int(v.rounded()))" }
        return s.formatted(v)
    }

    // Core parameter specs retained for the standalone Console E DSP taper audit only.
    static let parameters: [ParameterSpec] = StripParameter.allCases.map { p in
        // Switches and selectors are steps (each named as the panel names it).
        if p.spec.discrete {
            let values = Array(Int(p.spec.minValue)...Int(p.spec.maxValue))
            return ParameterSpec.steps(ParameterID("consolee.\(p.rawValue)"), label: p.spec.name.uppercased(),
                                       names: values.map { text(p, Float($0)) }, defaultIndex: Int(p.spec.defaultValue) - values[0])
        }
        return ParameterSpec(id: ParameterID("consolee.\(p.rawValue)"), label: p.spec.name.uppercased(),
                             minimum: Double(p.spec.minValue), maximum: Double(p.spec.maxValue),
                             defaultValue: Double(p.spec.defaultValue), unit: .none,
                             // A filter that runs OUT, then up from 16 Hz (HPF) or 3 kHz (LPF), as on the panel.
                             taper: p.spec.logarithmic ? (p.spec.minValue == 0 ? .offThenLog : .logarithmic) : .linear, smoothingSeconds: 0,
                             logFloor: p.spec.logarithmic && p.spec.minValue == 0 ? Double(p.spec.denormalized(ParameterTaper.offStretch)) : 0)
    }
}
