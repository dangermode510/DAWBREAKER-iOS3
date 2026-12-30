// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

/// Original wax/paper rendering, not a screenshot. The two small deterministic images are made
/// once, on first use of the theme; there is no noise animation, live backdrop sampling, or work
/// on the audio/render callback. Texture is transparent pigment, so every semantic fill remains
/// the actual state/track colour and every control keeps its existing hit shape.
enum CrayonShell {
    static let ink = Color(red: 0.20, green: 0.14, blue: 0.17)
    static let yellow = Color(red: 0.98, green: 0.76, blue: 0.12)
    static func lettering(_ size: CGFloat) -> Font {
        .custom("ChalkboardSE-Regular", fixedSize: size)
    }

    private static func grain(wax: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format)
        return renderer.image { image in
            let c = image.cgContext
            // Copy pigment rather than compositing overlapping marks; this bounds alpha.
            c.setBlendMode(.copy)
            var state: UInt32 = wax ? 493849 : 173983
            func pick(_ max: UInt32) -> CGFloat {
                state = 1664525 &* state &+ 1013904223
                return CGFloat((state >> 8) % max)
            }
            for _ in 0..<(wax ? 1250 : 1800) {
                let x = pick(128), y = pick(128)
                let light = pick(3) != 0
                c.setFillColor((light ? UIColor.white : UIColor.brown).withAlphaComponent(wax ? 0.16 : 0.075).cgColor)
                let w = wax ? 1 + pick(5) : 1 + pick(2)
                c.fill(CGRect(x: x, y: y, width: w, height: 1))
                if wax {
                    c.setStrokeColor(UIColor.black.withAlphaComponent(0.07).cgColor)
                    c.setLineWidth(0.6)
                    c.move(to: CGPoint(x: x, y: y))
                    c.addLine(to: CGPoint(x: x + w, y: y - 1))
                    c.strokePath()
                }
            }
        }
    }
    private static let paperImage = grain(wax: false)
    private static let waxImage = grain(wax: true)

    static func texture(wax: Bool) -> some View {
        Image(uiImage: wax ? waxImage : paperImage)
            .resizable(resizingMode: .tile)
            .interpolation(.none)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A paper plate with two imperfect pencil contours (one broken graphite line over the other).
/// Used by the shell control kit, bars, menus and windows. No extra layer for solid accessibility.
struct CrayonPlate<S: Shape>: View {
    let shape: S
    let fill: Color
    var wax = false
    var rim = true
    var strong = false

    var body: some View {
        shape.fill(fill)
            .overlay {
                if !strong { CrayonShell.texture(wax: wax).clipShape(shape) }
            }
            .overlay {
                if rim {
                    shape.stroke(CrayonShell.ink.opacity(strong ? 0.9 : 0.46),
                                 style: StrokeStyle(lineWidth: strong ? 1.5 : 1, lineCap: .round))
                    if !strong {
                        shape.stroke(CrayonShell.ink.opacity(0.38),
                                     style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [5, 2, 1, 3, 8, 1]))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Pigment misses the paper tooth in an existing coloured shape. Use behind labels/notes,
    /// not on top of the control or its live data.
    @ViewBuilder func crayonGrain<S: Shape>(_ shape: S, active: Bool, wax: Bool = true) -> some View {
        if active {
            overlay { CrayonShell.texture(wax: wax).clipShape(shape) }
        } else { self }
    }
}
