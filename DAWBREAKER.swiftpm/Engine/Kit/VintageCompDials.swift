// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The vintage compressors' meter dials, as printed
//
// Each dial is a table of printed marks: the value the mark stands for (in the units the coil is
// driven in) and the needle's angle when it points at the mark, in degrees from straight up,
// measured around the needle's own pivot on the supplied dial art. The needle swings in angle
// (that is its deflection), so the DSP drives `CompNeedle` with `angle(for:)` and the face
// only rotates the needle sprite: whatever the art's scale spacing, the needle lands on the
// printed number for the value it shows.
//
// VU dials are keyed by voltage ratio (1 = 0 VU): a movement is linear in voltage, so values in
// between interpolate in voltage, and a rectified signal averaged by the needle reads its
// rectified average as a real VU does. dB dials are keyed by dB.

struct CompDial {
    /// (value, angle) in increasing value order.
    let marks: [(Float, Float)]
    /// Where the needle lies with no current (its left pin) and the right pin.
    let restAngle: Float
    let pinAngle: Float
    let lowAngle: Float

    init(_ marks: [(Float, Float)], rest: Float, pin: Float, low: Float? = nil) {
        self.marks = marks
        restAngle = rest
        pinAngle = pin
        lowAngle = low ?? min(rest, marks.first?.1 ?? rest) - 1.5
    }

    /// The needle angle for a value, interpolated between marks. Below the first mark a VU dial
    /// runs linearly in voltage down to the rest angle at 0 V; a dB dial holds the first mark.
    /// Above the last mark the last segment continues up to the pin. No allocation (audio thread).
    @inline(__always) func angle(for value: Float) -> Float {
        let n = marks.count
        let (v0, a0) = marks[0]
        if value <= v0 {
            guard voltage else { return a0 }
            return max(lowAngle, restAngle + (a0 - restAngle) * max(value, 0) / max(v0, 1e-6))
        }
        var i = 1
        while i < n - 1 && value > marks[i].0 { i += 1 }
        let (va, aa) = marks[i - 1], (vb, ab) = marks[i]
        return min(pinAngle, aa + (ab - aa) * (value - va) / max(vb - va, 1e-6))
    }

    var voltage = false

    /// A VU dial: marks printed in VU dB, keyed by voltage ratio.
    static func vu(_ marks: [(Float, Float)], rest: Float, pin: Float) -> CompDial {
        var d = CompDial(marks.map { (CompLevel.lin($0.0), $0.1) }, rest: rest, pin: pin, low: rest - 1.5)
        d.voltage = true
        return d
    }
}

enum CompDials {
    /// FET: VU −20 … +3 (black to 0, red +1 … +3).
    static let fetVU = CompDial.vu([(-20, -50), (-10, -35.5), (-7, -22), (-5, -2), (-3, 16.5), (-2, 27.5), (-1, 36),
                                       (0, 44.5), (1, 54), (2, 60), (3, 67)], rest: -58, pin: 70)
    /// OPTO: GAIN REDUCTION 0 … 20 dB, rest at 0 on the left.
    static let optoGR = CompDial([(0, -58.5), (1, -44), (3, -23), (5, -3.5), (7, 15), (10, 33), (15, 50), (20, 63.5)],
                                    rest: -58.5, pin: 66, low: -60)
    /// OPTO in OUTPUT: the same dial driven by the output's voltage, 0 VU at the "10" mark.
    static let optoOutput: CompDial = {
        var d = CompDial([(1, 33), (1.5, 33 + 0.5 * 91.5)], rest: -58.5, pin: 66, low: -60)
        d.voltage = true
        return d
    }()
    /// VCA: DECIBELS −40 … +20 (a log dial: equal dB, equal-ish steps as printed).
    static let vca = CompDial([(-40, -60.5), (-30, -46.5), (-20, -23), (-10, 4), (0, 28.5), (10, 45), (20, 64)],
                                 rest: -62, pin: 67, low: -62)
    /// BUS COMP: dB COMPRESSION 0 … 20, rest at 0 on the left.
    static let busGR = CompDial([(0, -43), (4, -20), (6, 2.5), (8, 22.5), (10, 35.5), (12, 48), (16, 57.5), (20, 66)],
                                   rest: -43, pin: 69, low: -45)
    /// RED COMP level meter: VU −20 … +3 (0 VU at +4 or +14 dBu, the +14 dB switch).
    static let redLevel = CompDial.vu([(-20, -56.5), (-10, -40), (-7, -21.5), (-5, -2), (-3, 21), (0, 39), (3, 54)],
                                      rest: -58, pin: 57)
    /// RED COMP GAIN REDUCTION: −20 … 0 dB, rest at 0 on the right, swinging left.
    static let redGR = CompDial([(-20, -63), (-15, -49), (-10, -30), (-5, -7), (0, 25)], rest: 25, pin: 27, low: -65)
}
