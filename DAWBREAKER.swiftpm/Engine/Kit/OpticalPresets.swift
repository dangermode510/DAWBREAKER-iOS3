// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OPTICAL's factory presets
//
// Starting points set the way engineers set the hardware: threshold in dBu against the calibration
// (+4 dBu = 0 VU = −18 dBFS RMS), so a part peaking around −6 dBFS sits 12 dB over 0 VU. GAIN is
// levelled so a steady −18 dBFS tone comes out within 1 dB of where it went in (tools/optical
// measures each one). Model/StockFactoryPresets.swift lists them in the Library.

enum OpticalPresets {
    struct Preset {
        let category: String
        let name: String
        let values: [String: Double]
    }

    private static func p(_ category: String, _ name: String, gain: Double, ratio: Double, threshold: Double,
                          timing: Int, attack: Double = 10, release: Double = 300) -> Preset {
        Preset(category: category, name: name,
               values: ["optical.gain": gain, "optical.ratio": ratio, "optical.threshold": threshold,
                        "optical.timing": Double(timing), "optical.attack": attack, "optical.release": release])
    }

    /// Timing: 0 FIXED, 1 FIX/MAN, 2 MANUAL.
    static let all: [Preset] = [
        p("Vocals", "Rap Vocal Upfront", gain: 4, ratio: 4, threshold: -2, timing: 1, attack: 4, release: 180),
        p("Vocals", "Trap Vocal Tight", gain: 5.8, ratio: 6, threshold: -4, timing: 1, attack: 2, release: 120),
        p("Vocals", "R&B Lead Smooth", gain: 2.7, ratio: 3, threshold: 0, timing: 2, attack: 15, release: 600),
        p("Vocals", "Background Vocals Tuck", gain: 4.1, ratio: 5, threshold: -2, timing: 2, attack: 20, release: 400),
        p("Bass", "Bass Steady", gain: 2.7, ratio: 4, threshold: 0, timing: 2, attack: 30, release: 250),
        p("Bass", "808 Sustain Hold", gain: 1.7, ratio: 3, threshold: 2, timing: 1, attack: 20, release: 500),
        p("Drums", "Drum Bus Punch", gain: 1.7, ratio: 4, threshold: 2, timing: 2, attack: 30, release: 120),
        p("Drums", "Drum Room Crush", gain: 11.3, ratio: 10, threshold: -10, timing: 0),
        p("Mix", "Mix Bus Glue", gain: 1, ratio: 2, threshold: 4, timing: 2, attack: 30, release: 800),
        p("Mix", "Mix Bus Fixed Glue", gain: 0.6, ratio: 2, threshold: 6, timing: 0),
    ]
}
