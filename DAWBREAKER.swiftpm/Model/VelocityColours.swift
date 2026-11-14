// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Notes coloured by velocity
//
// Every note the piano roll draws, and every stem in its velocity lane, takes its colour from its
// velocity on one cool-to-warm scale: soft notes purple and blue, middle notes green and yellow,
// hard notes orange and red (127 is full red). The colour is read from the note each time it is
// drawn, so it follows every velocity change at once: the lane's Draw / Ramp / group drag, the
// Velocity menu and slider, Region and Inspector edits written into the notes, recorded notes.
// Selected notes keep their colour, lightened, with an edge in the text colour (Editors/RollNoteGrid.swift).
// The pure scale lives here (checked on Linux by tools/velocitycolours/check.sh); the 128 ready
// colours the views use are `VelocityPaint` (UI/VelocityPaint.swift).

enum VelocityColours {
    /// The scale's stops: velocity → red, green, blue (0…1). Straight lines between them.
    static let stops: [(velocity: Int, r: Double, g: Double, b: Double)] = [
        (1,   0.50, 0.30, 0.92),   // purple
        (32,  0.24, 0.44, 0.98),   // blue
        (56,  0.16, 0.74, 0.86),   // cyan
        (76,  0.22, 0.82, 0.38),   // green
        (96,  0.95, 0.86, 0.22),   // yellow
        (112, 1.00, 0.56, 0.14),   // orange
        (127, 0.96, 0.18, 0.18),   // red
    ]

    /// The colour of a note at velocity `v` (held inside 1…127).
    static func rgb(_ v: Int) -> (r: Double, g: Double, b: Double) {
        let v = max(1, min(127, v))
        var lo = stops[0]
        for hi in stops.dropFirst() {
            if v <= hi.velocity {
                let t = Double(v - lo.velocity) / Double(hi.velocity - lo.velocity)
                return (lo.r + (hi.r - lo.r) * t, lo.g + (hi.g - lo.g) * t, lo.b + (hi.b - lo.b) * t)
            }
            lo = hi
        }
        return (lo.r, lo.g, lo.b)
    }

    /// The hue of velocity `v`'s colour in degrees (purple ≈ 260 … red 0). Falls at every step
    /// from 1 to 127 (checked), so a harder note never reads cooler than a softer one.
    static func hue(_ v: Int) -> Double {
        let c = rgb(v)
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
        guard d > 1e-9 else { return 0 }
        var h: Double
        if mx == c.r { h = (c.g - c.b) / d } else if mx == c.g { h = (c.b - c.r) / d + 2 } else { h = (c.r - c.g) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
        return h
    }

    /// A selected note: its own colour moved `amount` of the way to white.
    static func lightened(_ c: (r: Double, g: Double, b: Double), by amount: Double = 0.35) -> (r: Double, g: Double, b: Double) {
        (c.r + (1 - c.r) * amount, c.g + (1 - c.g) * amount, c.b + (1 - c.b) * amount)
    }
}
