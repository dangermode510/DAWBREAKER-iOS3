// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: notes coloured by velocity, R VELOCITY COLOURS
//
// The cool-to-warm scale (Model/VelocityColours.swift): soft notes purple / blue, middle notes
// green / yellow, hard notes red; every step up in velocity is the same hue or warmer; each step
// changes the colour only a little (no jumps); out-of-range velocities read as 1 or 127; selected
// notes stay recognisably their own colour, lighter. Linux: tools/velocitycolours/check.sh.

enum VelocityColoursSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let h = { (v: Int) in VelocityColours.hue(v) }
        check(h(1) > 240 && h(1) < 290, "R VELOCITY COLOURS velocity 1 is purple (hue \(Int(h(1))))")
        check(h(24) > 200 && h(24) < 245, "R VELOCITY COLOURS velocity 24 is blue (hue \(Int(h(24))))")
        check(h(76) > 90 && h(76) < 160, "R VELOCITY COLOURS velocity 76 is green (hue \(Int(h(76))))")
        check(h(96) > 40 && h(96) < 65, "R VELOCITY COLOURS velocity 96 is yellow (hue \(Int(h(96))))")
        check(h(112) > 15 && h(112) < 40, "R VELOCITY COLOURS velocity 112 is orange (hue \(Int(h(112))))")
        let top = VelocityColours.rgb(127)
        check(h(127) < 5 && top.r > 0.9 && top.g < 0.3 && top.b < 0.3, "R VELOCITY COLOURS velocity 127 is red")
        check(VelocityColours.rgb(NoteVelocity.newNotes) == top, "R VELOCITY COLOURS a new note (127) draws red")

        var warmer = true, smooth = true
        for v in 2...127 {
            if h(v) > h(v - 1) + 1e-9 { warmer = false }
            let a = VelocityColours.rgb(v - 1), b = VelocityColours.rgb(v)
            if max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) > 0.05 { smooth = false }
        }
        check(warmer, "R VELOCITY COLOURS a harder note is never cooler than a softer one")
        check(smooth, "R VELOCITY COLOURS one velocity step changes the colour only a little")

        check(VelocityColours.rgb(0) == VelocityColours.rgb(1) && VelocityColours.rgb(-5) == VelocityColours.rgb(1)
              && VelocityColours.rgb(200) == top, "R VELOCITY COLOURS out-of-range velocities clamp")

        // Every colour reads on every theme: bright enough for the dark grids (the darkest rows are
        // under 10 % grey; brightest channel at least 0.7) and never a washed-out grey on the
        // Alternate Grey / White tones (channels at least 0.45 apart; each note keeps its dark edge).
        check((1...127).allSatisfy { let c = VelocityColours.rgb($0); return max(c.r, c.g, c.b) >= 0.7 },
              "R VELOCITY COLOURS every note colour reads on a dark grid")
        check((1...127).allSatisfy { let c = VelocityColours.rgb($0); return max(c.r, c.g, c.b) - min(c.r, c.g, c.b) >= 0.45 },
              "R VELOCITY COLOURS every note colour stays a clear colour on a light grid")

        // Selected: lighter, same hue family.
        var sameFamily = true
        for v in stride(from: 1, through: 127, by: 6) {
            let c = VelocityColours.rgb(v), l = VelocityColours.lightened(c)
            if !(l.r >= c.r && l.g >= c.g && l.b >= c.b) { sameFamily = false }
            let mx = max(c.r, c.g, c.b)
            let lmx = max(l.r, l.g, l.b)
            if (mx == c.r) != (lmx == l.r) || (mx == c.b) != (lmx == l.b) { sameFamily = false }
        }
        check(sameFamily, "R VELOCITY COLOURS a selected note is its own colour, lighter")
    }
}
