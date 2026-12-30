// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Lamps and lit keys on the 500-series faces, lit like real ones
//
// A real lit key or LED is more than a tint: the filament or die is a near-white hot spot,
// the lens glows in its own colour around it, the light spills onto the panel round the key,
// and the lens keeps a small reflection. A filament also warms up fast and glows down slowly.
// FaceGlow draws exactly that, in the colour printed in the art (a lit key's own colour is
// sampled from the face image), and nothing here takes touches.
//
// Off state over art that was printed lit (most IN keys, the TUNE SONG KEY LED, the TUNER
// MUTE lamp): the lens goes dark and the printed spill round it is dimmed, so the key reads
// as switched off rather than tinted.

/// A lamp colour (0…1 RGB, brightest channel = 1).
struct LampTint: Equatable {
    var r: Double, g: Double, b: Double
    /// Incandescent amber: the keys of every face that wasn't printed with its own colour.
    static let amber = LampTint(r: 1.0, g: 0.68, b: 0.28)
    var color: Color { Color(red: r, green: g, blue: b) }
    /// The hot centre: the same hue pushed most of the way to white.
    var hot: Color { Color(red: r + (1 - r) * 0.75, green: g + (1 - g) * 0.75, blue: b + (1 - b) * 0.75) }
    var saturation: Double { let mx = max(r, g, b), mn = min(r, g, b); return mx > 0 ? (mx - mn) / mx : 0 }
}

extension ApprovedFaces {
    /// The colour a printed lamp or lit key shows, from the brightest quarter of its pixels
    /// (normalised to full brightness). nil when the art there is grey (an unlit key).
    static func lampTint(image: UIImage, key: String, rect: CGRect) -> LampTint? {
        let cacheKey = ShellTheme.isCrayon ? key + "#crayon" : key
        if let t = tintCache[cacheKey] { return t.tint }
        let t = sampleTint(image: image, rect: rect)
        tintCache[cacheKey] = CachedTint(tint: t)
        return t
    }
    private struct CachedTint { let tint: LampTint? }
    private static var tintCache: [String: CachedTint] = [:]

    static func sampleTint(image: UIImage, rect: CGRect) -> LampTint? {
        guard let cg = image.cgImage else { return nil }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let px = CGRect(x: rect.minX * W, y: rect.minY * H, width: max(2, rect.width * W), height: max(2, rect.height * H)).integral
        guard let crop = cg.cropping(to: px) else { return nil }
        let n = 12
        var buf = [UInt8](repeating: 0, count: n * n * 4)
        let drawn: Bool = buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var pixels: [(Double, Double, Double, Double)] = []
        pixels.reserveCapacity(n * n)
        for i in 0..<(n * n) {
            let r = Double(buf[i * 4]) / 255, g = Double(buf[i * 4 + 1]) / 255, b = Double(buf[i * 4 + 2]) / 255
            pixels.append((r, g, b, 0.3 * r + 0.59 * g + 0.11 * b))
        }
        pixels.sort { $0.3 > $1.3 }
        let top = pixels.prefix(max(1, pixels.count / 4))
        var r = 0.0, g = 0.0, b = 0.0
        for p in top { r += p.0; g += p.1; b += p.2 }
        let k = Double(top.count)
        r /= k; g /= k; b /= k
        let mx = max(r, g, b)
        guard mx > 0.25 else { return nil }
        let tint = LampTint(r: r / mx, g: g / mx, b: b / mx)
        return tint.saturation > 0.28 ? tint : nil
    }
}

/// One lamp or lit key: dark lens / hot core / coloured lens / spill / reflection.
struct FaceGlow: View {
    let on: Bool
    let tint: LampTint
    let size: CGSize
    var cornerRadius: CGFloat = 3
    /// The art already shows this lamp lit: when off it's darkened; when on only the live
    /// light (core, spill) is added over the printed lens.
    var printedLit = false
    /// 0…1 brightness while lit (a current PULSE FX step is brighter than the others).
    var intensity: Double = 1

    var body: some View {
        let w = size.width, h = size.height, m = min(w, h)
        let spill = max(4, m * 0.55)
        let shape = RoundedRectangle(cornerRadius: min(cornerRadius, m / 2), style: .continuous)
        ZStack {
            if printedLit {
                // Switched off: dark lens, and the printed glow round it dimmed.
                ZStack {
                    shape.fill(Color.black.opacity(0.35))
                        .frame(width: w + spill, height: h + spill).blur(radius: spill * 0.45)
                    shape.fill(Color(white: 0.28)).frame(width: w, height: h).blendMode(.color)
                    shape.fill(Color.black.opacity(0.58)).frame(width: w, height: h).blendMode(.multiply)
                }
                .opacity(on ? 0 : 1)
            }
            ZStack {
                // Light spilling onto the panel round the key.
                shape.fill(tint.color.opacity(0.5 * intensity))
                    .frame(width: w + spill * 2, height: h + spill * 2).blur(radius: spill * 0.8)
                    .blendMode(.screen)
                if !printedLit {
                    // The lens lit in its own colour, brightest in the middle.
                    shape.fill(RadialGradient(colors: [tint.hot, tint.color.opacity(0.9), tint.color.opacity(0.55)],
                                              center: .center, startRadius: 0, endRadius: max(w, h) * 0.62))
                        .frame(width: w, height: h)
                        .opacity(0.85 * intensity)
                        .blendMode(.screen)
                }
                // The filament / die: a near-white hot spot.
                Ellipse().fill(RadialGradient(colors: [Color.white.opacity(0.9 * intensity), tint.hot.opacity(0.5 * intensity), tint.color.opacity(0)],
                                              center: .center, startRadius: 0, endRadius: m * 0.5))
                    .frame(width: w * 0.85, height: h * 0.85)
                    .blendMode(.screen)
                // The lens' reflection, top left.
                Ellipse().fill(Color.white.opacity(0.3))
                    .frame(width: w * 0.34, height: h * 0.16)
                    .offset(x: -w * 0.2, y: -h * 0.28)
                    .blur(radius: 0.6)
            }
            .opacity(on ? 1 : 0)
        }
        .frame(width: w, height: h)
        // A filament warms up in a few tens of milliseconds and glows down more slowly.
        .animation(on ? Animation.easeOut(duration: 0.06) : Animation.easeIn(duration: 0.26), value: on)
        .allowsHitTesting(false)
    }
}
