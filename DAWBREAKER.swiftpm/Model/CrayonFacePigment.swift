// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Pigment conversion for independent stock artwork parts, performed only on
/// cache misses of small images. The largest plates are prepared with
/// tools/crayonface/make_art.py. This pure integer loop does not touch DSP.
enum CrayonFacePigment {
    static func draw(_ pixels: UnsafeMutablePointer<UInt8>, width w: Int, height h: Int, shadow: Bool, mark: Bool = false) {
        guard w > 0, h > 0 else { return }
        let count = w * h
        var histogram = [Int](repeating: 0, count: 16)
        for n in stride(from: 0, to: count, by: max(1, count / 8192)) {
            let i = n * 4
            if pixels[i + 3] < 240 { continue }
            let lo = min(pixels[i], pixels[i + 1], pixels[i + 2])
            let hi = max(pixels[i], pixels[i + 1], pixels[i + 2])
            if Int(hi) - Int(lo) > 62 { continue }
            let luma = (Int(pixels[i]) * 77 + Int(pixels[i + 1]) * 150 + Int(pixels[i + 2]) * 29) >> 8
            histogram[min(15, luma >> 4)] += 1
        }
        let dominant = histogram.indices.max { histogram[$0] < histogram[$1] } ?? 0
        let base = dominant * 16 + 8
        let dark = dominant < 8
        let divisor = max(64, dark ? 255 - base : base)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let a = Int(pixels[i + 3])
                if a == 0 { continue }
                let r = Int(pixels[i]) * 255 / a
                let g = Int(pixels[i + 1]) * 255 / a
                let b = Int(pixels[i + 2]) * 255 / a
                let maxC = max(r, g, b), minC = min(r, g, b)
                let l = (r * 77 + g * 150 + b * 29) >> 8
                let delta = dark ? l - base : base - l
                let colored = maxC - minC > 46 && maxC > 51 && !shadow
                // A separate photographed pointer or VU needle is a mark,
                // not a substrate. White pointers become dark pencil; colored
                // needles and indicator lenses retain a saturated live signal.
                let coverage = shadow ? 41 : mark ? 255 : min(255, max(colored ? 150 : 15, delta * 383 / divisor + 26))
                var pr = 66, pg = 40, pb = 72
                if colored {
                    let white = minC * 7 / 10
                    pr = max(6, (r - white) * 209 / maxC)
                    pg = max(6, (g - white) * 209 / maxC)
                    pb = max(6, (b - white) * 209 / maxC)
                }
                var seed = UInt32(x & 63) &* 1597334677 ^ UInt32(y & 63) &* 3812015801
                seed ^= seed >> 16; seed = seed &* 2246822519; seed ^= seed >> 13
                let tooth = Int(seed & 255)
                let hatch = (x + 2 * y) % 7 < 2 ? 28 : 0
                let wax = min(245, coverage * (tooth > 199 ? (mark ? 232 : 184) : 255) / 255 + hatch)
                let grain = 247 + tooth * 8 / 255
                let paperR = 250 * grain / 255, paperG = 236 * grain / 255, paperB = 211 * grain / 255
                pixels[i] = UInt8((paperR * (255 - wax) + pr * wax) * a / 65_025)
                pixels[i + 1] = UInt8((paperG * (255 - wax) + pg * wax) * a / 65_025)
                pixels[i + 2] = UInt8((paperB * (255 - wax) + pb * wax) * a / 65_025)
            }
        }
    }
}
