// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the mixer's Console E knob tapers (Model/ConsoleEKnobTaper.swift), R CONSOLE E LPF
//
// The LPF knob turns high to low: fully left is OUT, the next step 22 kHz, fully right 3 kHz,
// the cutoff falling all the way. The HPF keeps OUT fully left, then rises 16 Hz to 350 Hz.
// Every knob's position and value round-trip. Also run on Linux by tools/consoleelpf/check.sh.

enum ConsoleEKnobTaperSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias T = ConsoleEKnobTaper
        check(T.position(0, for: .lpf) == 0, "R CONSOLE E LPF: OUT sits fully left")
        check(T.position(StripParameter.lpf.spec.defaultValue, for: .lpf) == 0, "R CONSOLE E LPF: the default (double-tap) is OUT, fully left")
        check(T.value(at: 0, for: .lpf) == 0, "R CONSOLE E LPF: fully left reads OUT")
        check(abs(T.value(at: T.outStretch, for: .lpf) - 22000) < 1, "R CONSOLE E LPF: the first step right is 22 kHz")
        check(abs(T.value(at: 1, for: .lpf) - 3000) < 1, "R CONSOLE E LPF: fully right is 3 kHz")
        var last = Float.infinity, falling = true
        for i in 0...100 {
            let v = T.value(at: T.outStretch + (1 - T.outStretch) * Double(i) / 100, for: .lpf)
            if v > last { falling = false }
            last = v
        }
        check(falling, "R CONSOLE E LPF: turning right lowers the cutoff all the way")
        check(T.position(12000, for: .lpf) > T.position(16000, for: .lpf), "R CONSOLE E LPF: 12 kHz sits right of 16 kHz")
        check(T.value(at: 0, for: .hpf) == 0 && abs(T.value(at: 1, for: .hpf) - 350) < 1
              && T.position(100, for: .hpf) < T.position(200, for: .hpf), "R CONSOLE E LPF: HPF still runs OUT, then 16 Hz up to 350 Hz")
        for p in [StripParameter.lpf, .hpf, .hfFrequency, .compThreshold, .width] {
            let spec = p.spec
            for v in [spec.minValue, spec.defaultValue, spec.maxValue, (spec.minValue + spec.maxValue) / 2] where !(p == .lpf || p == .hpf) || v == 0 || v >= (p == .lpf ? 3000 : 16) {
                let back = T.value(at: T.position(v, for: p), for: p)
                check(abs(back - spec.clamp(v)) <= max(0.5, abs(v) * 0.001), "R CONSOLE E LPF: \(spec.name) \(v) round-trips (got \(back))")
            }
        }
    }
}
