// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

/// One ivory paper tooth per stock face. Stable tile, not a screenshot or a
/// frame-wide effect; SwiftUI controls and their actual parameters remain live.
enum CrayonFaceArt {
    static let paper = Color(red: 0.98, green: 0.93, blue: 0.84)
    static let ink = Color(red: 0.26, green: 0.16, blue: 0.28)
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 96 * 1024 * 1024
        c.countLimit = 192
        return c
    }()

    /// Illustrate the original stock artwork part, keeping the exact alpha,
    /// dimensions, printed scales, pointer, cutout and placement. Every part
    /// is converted separately at load time, cached across windows, and moves
    /// as it did before. The original photorealistic artwork is never changed.
    static func part(_ original: UIImage, name: String) -> UIImage {
        guard ShellTheme.isCrayon, !name.lowercased().contains("ms26") else { return original }
        if let hit = cache.object(forKey: name as NSString) { return hit }
        // All large original images have a pre-rendered variant in the paid theme's
        // asset folder. Load/decode just like the normal face; do not compute a
        // full plate on the main thread when the window first opens.
        let bundled = name == "fxface_redclip_rack" ? "fxface_redclip" : name
        if let source = original.cgImage, source.width * source.height > 1024 * 1024 {
            for bundle in [Bundle.main] + Bundle.allBundles {
                for ext in ["png", "jpg"] {
                    let file = "crayon_" + bundled
                    if let url = bundle.url(forResource: file, withExtension: ext)
                        ?? bundle.url(forResource: file, withExtension: ext, subdirectory: "CrayonFaces"),
                        let result = UIImage(contentsOfFile: url.path), let cg = result.cgImage,
                        cg.width == source.width, cg.height == source.height {
                        let final = UIImage(cgImage: cg, scale: original.scale, orientation: original.imageOrientation)
                        cache.setObject(final, forKey: name as NSString, cost: cg.width * cg.height * 4)
                        return final
                    }
                }
            }
        }
        guard let source = original.cgImage else { return original }
        let w = source.width, h = source.height
        guard w > 0, h > 0, w <= 4096, h <= 4096, w * h <= 1024 * 1024,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                    CGBitmapInfo.byteOrder32Big.rawValue),
              let raw = ctx.data else { return original }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = raw.assumingMemoryBound(to: UInt8.self)
        let count = w * h
        let isShadow = name.hasSuffix("_shadow") || name.hasSuffix("_shade") ||
                       name.hasSuffix("_glass") || name.hasSuffix("_glint")
        let mark = name.hasSuffix("_needle") || name.hasSuffix("_pointer")
        CrayonFacePigment.draw(pixels, width: w, height: h, shadow: isShadow, mark: mark)
        guard let image = ctx.makeImage() else { return original }
        let result = UIImage(cgImage: image, scale: original.scale, orientation: original.imageOrientation)
        cache.setObject(result, forKey: name as NSString, cost: count * 4)
        return result
    }
}

/// Cached paper tile used under native controls, separate from the rendered
/// face. It is drawn once at a fixed size, then tiled with no new noise.
struct CrayonFacePaper: View {
    static let tile: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format).image { c in
            UIColor(red: 0.98, green: 0.93, blue: 0.84, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            for y in 0..<64 {
                for x in 0..<64 {
                    var seed = UInt32(x) &* 1597334677 ^ UInt32(y) &* 3812015801
                    seed ^= seed >> 16; seed = seed &* 2246822519; seed ^= seed >> 13
                    if seed & 7 < 3 {
                        UIColor(red: 0.50, green: 0.30, blue: 0.14, alpha: 0.09).setFill()
                        c.fill(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
        }
    }()
    var body: some View {
        Image(uiImage: Self.tile).resizable(resizingMode: .tile)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Irregular, subtly doubled pencil edge without changing the hit rectangle.
struct CrayonFaceEdge: Shape {
    let corner: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 1.2, dy: 1.2)
        let c = max(0, min(corner, min(r.width, r.height) / 4))
        guard r.width > 2, r.height > 2 else { return Path() }
        var p = Path(roundedRect: r, cornerRadius: c)
        let inner = r.insetBy(dx: 1, dy: 0.6)
        if inner.width > 0, inner.height > 0 {
            p.addRoundedRect(in: inner, cornerSize: CGSize(width: c, height: c))
        }
        return p
    }
}
