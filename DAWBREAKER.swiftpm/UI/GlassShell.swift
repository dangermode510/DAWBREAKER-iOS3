// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Glass (glassmorphism shell theme, 2026-12-08)
//
// The Spatial glass kit (UI/SpatialShell.swift) drawn the glassmorphism way: elements look like
// translucent frosted glass floating in layers over a vivid colour field.
//
//   transparency   panes are deep indigo glass at about half cover, so the colour behind shows;
//   background blur the big panes (Library / Inspector slot, Fader window, floating windows, the
//                  top bar, title bars and dock bars) blur what is behind them for real
//                  (`GlassBlurPane`, the system's thinnest material). Keys, plates and wells stay
//                  painted glass: one blur per big pane, never one per key;
//   light borders  every pane has a semi-transparent white edge, brightest along the top;
//   vivid colours  the backdrop is a saturated violet, magenta, electric blue and orange field
//                  with enough tonal difference for the glass to show; accents are saturated per
//                  palette (never pastel; PaletteSelfTest holds contrast and saturation).
//
// Reduce Transparency or Increase Contrast (iPad Settings › Accessibility) turn the blur off
// and draw every pane solid, like Spatial. The backdrop is static: it redraws only when the
// palette or theme changes. This is the only file allowed to use a system material
// (tools/theme/check.sh), and nothing here runs unless Glass is the picked theme.

enum GlassLook {
    /// How much of a raised pane's colour covers what is behind it (and the blur).
    static let paneOpacity = 0.55
    /// A floating window's body.
    static let windowOpacity = 0.50
    /// A knob's groove or a well.
    static let wellOpacity = 0.62
    /// The Tracks area, toolbar, mixer and editors over the backdrop.
    static let workspaceOpacity = 0.40

    /// The accent each palette picks in Glass: saturated, never pastel.
    static func accentRGB(_ id: PaletteID) -> PaletteRGB {
        switch id {
        case .studioBlack: return PaletteRGB(hex: 0x00E5FF)   // electric cyan
        case .graphite: return PaletteRGB(hex: 0xFF8A00)      // hot orange
        case .midnightBlue: return PaletteRGB(hex: 0x00F5A0)  // neon green
        case .red: return PaletteRGB(hex: 0xFF6AA8)           // hot pink
        }
    }

    /// Pastel = washed out: low saturation or very light (HSL).
    static func isPastel(_ c: PaletteRGB) -> Bool {
        let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
        let light = (hi + lo) / 2
        let sat = hi == lo ? 0 : (hi - lo) / (1 - abs(2 * light - 1))
        return sat < 0.75 || light > 0.78
    }

    /// The backdrop's colours, darkest first (the contrast check walks them).
    static let backdropStops: [PaletteRGB] = [PaletteRGB(hex: 0x0D0628), PaletteRGB(hex: 0x6A00F4), PaletteRGB(hex: 0xC2007A),
                                              PaletteRGB(hex: 0x0057FF), PaletteRGB(hex: 0xFF4D00), PaletteRGB(hex: 0x00B3FF)]

    /// The vivid field: a deep indigo to electric violet diagonal, with magenta, electric blue and
    /// orange pools (three static layers; nothing animates).
    static var backdrop: some View {
        let s = backdropStops
        return ZStack {
            LinearGradient(colors: [s[1].color, s[0].color, s[3].color], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [s[2].color, s[2].color.opacity(0)], center: UnitPoint(x: 0.82, y: 0.12), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [s[4].color.opacity(0.85), s[4].color.opacity(0)], center: UnitPoint(x: 0.10, y: 0.95), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [s[5].color.opacity(0.7), s[5].color.opacity(0)], center: UnitPoint(x: 0.55, y: 0.65), startRadius: 0, endRadius: 360)
        }
    }

    /// The light border: semi-transparent white, brightest along the top, a catch-light at the foot.
    static let rim = LinearGradient(stops: [
        .init(color: Color.white.opacity(0.62), location: 0),
        .init(color: Color.white.opacity(0.30), location: 0.4),
        .init(color: Color.white.opacity(0.22), location: 0.8),
        .init(color: Color.white.opacity(0.42), location: 1),
    ], startPoint: .top, endPoint: .bottom)

    /// The frost's light over a pane: the glass is brighter than the colour it floats over.
    static let glow = LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom)

    /// The sheen across the top of a big pane or window.
    static let sheen = LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4))

    /// The soft drop under a floating pane.
    static let shade = Color.black.opacity(0.42)

    /// True when the big panes blur what is behind them: Glass, unless Reduce Transparency or
    /// Increase Contrast asked for solid panes.
    static func blurs(_ p: ColorPalette) -> Bool { p.glassmorph && !p.solidGlass }
}

/// The real background blur behind a big pane (Glass only): the system's thinnest material in
/// `shape`. Drawn under the pane's own translucent tint, rim and content; takes no touches.
struct GlassBlurPane<S: Shape>: View {
    let palette: ColorPalette
    let shape: S

    var body: some View {
        if GlassLook.blurs(palette) {
            shape.fill(.ultraThinMaterial).allowsHitTesting(false)
        }
    }
}
