// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Danger Audio stock plug-ins: flat smoked glass
//
// Modern stock effect and instrument fallback faces only. Vintage, 500-series
// and separately authored hardware faces do not use these materials. No bevels,
// radial reflections, shadows or simulated metal; parameter arcs and graphs stay live.
enum StockHybrid {
    static let plateCorner: CGFloat = 12
    static let keyCorner: CGFloat = 7

    // Independent stock materials: do not inherit the old soft-panel RGB values.
    static func tone(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }

    static func rim(_ p: ColorPalette, emphasized: Bool = false) -> LinearGradient {
        let edge: Color = p.isLight ? Color.black.opacity(emphasized ? 0.34 : 0.18)
                                   : Color.white.opacity(emphasized ? 0.32 : 0.15)
        return LinearGradient(colors: [edge, edge], startPoint: .top, endPoint: .bottom)
    }
}

/// The stock face's enclosing background. It is drawn once for the face, not
/// under each individual control. Never sample, blur or re-render the DAW beneath.
struct StockHybridBackdrop: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.spatialFX) private var spatialFX
    let accent: Color

    @ViewBuilder var body: some View {
        if palette.crayon { CrayonFacePaper() } else if spatialFX { spatial } else { hybrid }
    }

    /// A neutral, uniformly smoked panel behind the tools and displays.
    private var spatial: some View {
        Rectangle().fill(StockHybrid.tone(0x1C1F23))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var hybrid: some View {
        Rectangle().fill(palette.isLight ? StockHybrid.tone(0xE2E5E9) : StockHybrid.tone(0x202226))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Thin, lightly floating glass or pressed-in glass. Not a global shell skin:
/// the analog equipment faces need their own materials and remain unchanged.
struct StockHybridSurface: View {
    @PaletteWatch() private var palette: ColorPalette
    var fill: Color
    var corner: CGFloat = StockHybrid.plateCorner
    var inset = false
    var selected = false
    var accent: Color = .clear
    @Environment(\.spatialFX) private var spatialFX

    @ViewBuilder var body: some View {
        if palette.crayon { crayon } else if spatialFX { spatial } else { hybrid }
    }

    private var crayon: some View {
        let shape = RoundedRectangle(cornerRadius: min(corner, 8), style: .continuous)
        return CrayonFacePaper()
            .clipShape(shape)
            .overlay { if selected { shape.fill(accent.opacity(0.14)) } }
            .overlay { CrayonFaceEdge(corner: corner).stroke(selected ? accent : CrayonFaceArt.ink.opacity(0.65), lineWidth: 0.9) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Uniform alpha gives the transparent glass look without a light direction.
    private var spatial: some View {
        let shape = RoundedRectangle(cornerRadius: min(corner, inset ? 8 : 11), style: .continuous)
        return shape
            .fill(inset ? Color.black.opacity(0.45) : Color.white.opacity(0.08))
            .overlay { if selected { shape.fill(accent.opacity(0.22)) } }
            .overlay { shape.strokeBorder(selected ? accent.opacity(0.95) : Color.white.opacity(0.17), lineWidth: selected ? 1.2 : 1) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var hybrid: some View {
        let shape = RoundedRectangle(cornerRadius: min(corner, inset ? 7 : 9), style: .continuous)
        let tint: Color = palette.isLight
            ? (inset ? StockHybrid.tone(0xC6CAD0) : StockHybrid.tone(0xE1E4E8))
            : (inset ? StockHybrid.tone(0x131519) : StockHybrid.tone(0x2D3035))
        return shape
            .fill(tint)
            .overlay { if selected { shape.fill(accent.opacity(0.12)) } }
            .overlay { shape.strokeBorder(selected ? AnyShapeStyle(accent) : AnyShapeStyle(StockHybrid.rim(palette)), lineWidth: selected ? 1.25 : 1) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A dark-glass instrument display, not a soft inset well. All graphs and meters
/// inside it still come from the existing DSP-driven FaceScreen content.
struct StockHybridScreenSurface: View {
    @PaletteWatch() private var palette: ColorPalette
    let accent: Color
    let corner: CGFloat
    let glow: Float

    @ViewBuilder var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if palette.crayon {
            CrayonFacePaper().clipShape(shape)
                .overlay { CrayonFaceEdge(corner: corner).stroke(CrayonFaceArt.ink.opacity(0.76), lineWidth: 1) }
        } else { shape
            .fill(StockHybrid.tone(0x101216))
            .overlay { shape.strokeBorder(StockHybrid.rim(palette), lineWidth: 0.9) }
            .allowsHitTesting(false)
            .accessibilityHidden(true) }
    }
}

/// Tactile, restrained anodized-metal knob cap like the approved hybrid reference.
/// Keep the original KnobTurn's 270-degree drag arc and every control's range.
struct StockHybridDialCap: View {
    @PaletteWatch() private var palette: ColorPalette
    let active: Bool
    let accent: Color

    @ViewBuilder var body: some View {
        if palette.crayon {
            CrayonFacePaper().clipShape(Circle())
                .overlay { Circle().strokeBorder(accent.opacity(active ? 1 : 0.82), lineWidth: 2) }
                .overlay { Circle().inset(by: 3).strokeBorder(CrayonFaceArt.ink.opacity(0.45), lineWidth: 0.8) }
        } else { Circle()
            .fill(palette.isLight ? StockHybrid.tone(0xC9CCD1) : StockHybrid.tone(0x282B30))
            .overlay { Circle().strokeBorder(active ? accent : palette.divider, lineWidth: active ? 1.35 : 1) }
            .allowsHitTesting(false)
            .accessibilityHidden(true) }
    }
}

extension View {
    func stockHybridPlate(_ fill: Color, corner: CGFloat = StockHybrid.plateCorner) -> some View {
        background(StockHybridSurface(fill: fill, corner: corner))
    }

    func stockHybridWell(_ fill: Color, corner: CGFloat = StockHybrid.plateCorner) -> some View {
        background(StockHybridSurface(fill: fill, corner: corner, inset: true))
    }

    func stockHybridKey(on: Bool, accent: Color, fill: Color,
                        corner: CGFloat = StockHybrid.keyCorner) -> some View {
        background(StockHybridSurface(fill: on ? fill.opacity(0.86) : fill,
                                      corner: corner, selected: on, accent: accent))
    }
}
