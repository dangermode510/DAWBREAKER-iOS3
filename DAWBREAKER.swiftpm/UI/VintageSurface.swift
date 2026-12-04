// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

/// Fine directional machining and edge lighting over the calibrated photographic base plate.
/// The grain tile is shared by all eight faces and never redrawn as the controls move.
struct VintageMetalSurface: View {
    private static let grain: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let tile = CGSize(width: 256, height: 96)
        return UIGraphicsImageRenderer(size: tile, format: format).image { renderer in
            let context = renderer.cgContext
            var state: UInt32 = 0x70AB19F3
            func fraction() -> CGFloat {
                state = state &* 1664525 &+ 1013904223
                return CGFloat(state >> 8) / 16777216
            }
            for _ in 0..<330 {
                let x = fraction() * tile.width
                let y = floor(fraction() * tile.height)
                let width = 9 + fraction() * 108
                context.setFillColor(UIColor(white: fraction() < 0.55 ? 1 : 0, alpha: 0.025 + fraction() * 0.045).cgColor)
                context.fill(CGRect(x: x, y: y, width: width, height: 0.7))
                if x + width > tile.width {
                    context.fill(CGRect(x: 0, y: y, width: x + width - tile.width, height: 0.7))
                }
            }
        }
    }()

    var body: some View {
        ZStack {
            Image(uiImage: Self.grain).resizable(resizingMode: .tile)
            LinearGradient(stops: [.init(color: .white.opacity(0.09), location: 0),
                                   .init(color: .clear, location: 0.29),
                                   .init(color: .white.opacity(0.045), location: 0.56),
                                   .init(color: .black.opacity(0.12), location: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .clear, .black.opacity(0.62)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A fixed reflection and a recessed rim. Needle travel and the engraved scale remain visible.
struct VintageLens: View {
    var body: some View {
        Rectangle()
            .fill(LinearGradient(stops: [.init(color: .white.opacity(0.16), location: 0),
                                        .init(color: .white.opacity(0.03), location: 0.34),
                                        .init(color: .clear, location: 0.35),
                                        .init(color: .clear, location: 0.83),
                                        .init(color: .black.opacity(0.10), location: 1)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Rectangle().strokeBorder(LinearGradient(colors: [.black.opacity(0.62), .clear, .white.opacity(0.45)],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
