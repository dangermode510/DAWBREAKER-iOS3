// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The track colour spectrum
//
// The 96 shades Track Color › Auto Assign hands to new tracks (`TrackColor.spectrum`). They
// walk the colour wheel from red through orange, yellow, green, cyan, blue, violet and magenta,
// at one perceived lightness (OKLCH), so neighbouring tracks differ only in hue and the run
// reads as one smooth gradient. The lightness sits in the middle of the eight named colours, so
// clip names, waveforms and notes drawn over a shade read the same as over the named colours,
// on every palette and theme. Chroma is as rich as sRGB allows at that lightness, up to a cap
// that keeps the shades from glaring next to the named colours.
// Checked by tools/trackcolors/check.sh.

enum TrackSpectrum {
    /// OKLCH lightness of every shade (the eight named colours run 0.55 … 0.75).
    static let lightness = 0.66
    /// The most chroma a shade gets (the named colours run 0.09 … 0.22).
    static let maxChroma = 0.16
    /// Hue of shade 0, degrees: the named red's hue.
    static let startHue = 27.0

    /// Hue of shade `n`, degrees, 0 ..< 360.
    static func hue(_ n: Int) -> Double {
        let steps = TrackColor.spectrumSteps
        let k = ((n % steps) + steps) % steps
        return (startHue + Double(k) * 360 / Double(steps)).truncatingRemainder(dividingBy: 360)
    }

    /// Shade `n` as sRGB, each channel 0 … 1.
    static func rgb(_ n: Int) -> (red: Double, green: Double, blue: Double) {
        let steps = TrackColor.spectrumSteps
        return table[((n % steps) + steps) % steps]
    }

    /// Worked out once, the first time a shade is drawn.
    private static let table: [(red: Double, green: Double, blue: Double)] = (0..<TrackColor.spectrumSteps).map { n in
        let h = hue(n) * .pi / 180
        // The richest chroma at this lightness and hue that stays inside sRGB (bisection).
        var lo = 0.0, hi = maxChroma
        if inGamut(lightness, maxChroma, h) { lo = maxChroma } else {
            for _ in 0..<24 {
                let mid = (lo + hi) / 2
                if inGamut(lightness, mid, h) { lo = mid } else { hi = mid }
            }
        }
        let (r, g, b) = linearRGB(lightness, lo, h)
        return (encode(r), encode(g), encode(b))
    }

    private static func inGamut(_ l: Double, _ c: Double, _ h: Double) -> Bool {
        let (r, g, b) = linearRGB(l, c, h)
        let e = 1e-6
        return r >= -e && r <= 1 + e && g >= -e && g <= 1 + e && b >= -e && b <= 1 + e
    }

    /// OKLCH → linear sRGB.
    private static func linearRGB(_ l: Double, _ c: Double, _ h: Double) -> (Double, Double, Double) {
        let a = c * cos(h), b = c * sin(h)
        let l1 = l + 0.3963377774 * a + 0.2158037573 * b
        let m1 = l - 0.1055613458 * a - 0.0638541728 * b
        let s1 = l - 0.0894841775 * a - 1.2914855480 * b
        let L = l1 * l1 * l1, M = m1 * m1 * m1, S = s1 * s1 * s1
        return (4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S,
                -1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S,
                -0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S)
    }

    /// Linear → gamma-encoded sRGB, clamped to 0 … 1.
    private static func encode(_ x: Double) -> Double {
        let v = min(max(x, 0), 1)
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
}
