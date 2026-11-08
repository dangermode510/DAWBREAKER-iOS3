// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Glass theme (Settings › App Settings › Appearance › Theme › Glass)
//
// The Alternate layout drawn in Apple's own glass (UI/ShellTheme.swift):
//
//   Wallpaper   a soft still gradient made from the palette (canvas, accent, a cool second
//               hue), behind the whole shell. Drawn once; it never redraws with the clock.
//   Panes       the big chrome surfaces (top bar, bottom bar, Library / Inspector slot, Quick
//               Track, window title bars) are real system glass: Liquid Glass (`glassEffect`)
//               on iOS 26, the system's thin material on older iPadOS. Each sits right on the
//               wallpaper, so the blur samples a still image.
//   Keys        every soft key / plate / well (UI/Neumorphism.swift) becomes a clear glass cap:
//               a see-through fill with a light top rim and a faint edge. No blur, no shadow:
//               cheaper than the neumorphic keys, so 100 track headers cost nothing extra.
//
// Cost rules (smooth scrolling while playing): glass panes only on the handful of chrome
// surfaces above, never per track, per clip or per meter; the Tracks area, editors and Mixer
// keep their solid canvas, so nothing that scrolls or redraws per frame sits under a blur.
// Plug-in faces (500-series, the stock faces) never use any of this.

enum GlassLook {
    /// The light rim on a glass cap: bright at the top, gone in the middle, a faint edge below.
    static func rim(_ p: ColorPalette) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.95 : 0.42), Color.white.opacity(p.isLight ? 0.25 : 0.06),
                                Color.white.opacity(p.isLight ? 0.45 : 0.16)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// The sheen across a cap's top half.
    static func sheen(_ p: ColorPalette) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.45 : 0.16), Color.white.opacity(0)],
                       startPoint: .top, endPoint: .center)
    }

    /// How much of a key's own colour shows (the rest is whatever is behind it).
    static let fillOpacity: Double = 0.55
    /// A lit (pressed-in) key keeps most of its colour, so ON reads at a glance.
    static let litOpacity: Double = 0.85

    /// The tint a pane carries over the glass, so text keeps its contrast on any wallpaper.
    static func paneTint(_ p: ColorPalette) -> Color {
        p.panel.opacity(p.isLight ? 0.35 : 0.42)
    }
}

/// The still wallpaper behind the Glass shell: the palette's canvas with two soft glows.
struct GlassWallpaper: View {
    let palette: ColorPalette

    var body: some View {
        let p = palette
        // A cool second hue that sits beside any accent (teal / violet family).
        let second = p.isLight ? Color(red: 0.55, green: 0.62, blue: 0.95) : Color(red: 0.42, green: 0.30, blue: 0.85)
        ZStack {
            p.canvas
            RadialGradient(colors: [p.accent.opacity(p.isLight ? 0.38 : 0.45), .clear],
                           center: UnitPoint(x: 0.12, y: 0.08), startRadius: 0, endRadius: 900)
            RadialGradient(colors: [second.opacity(p.isLight ? 0.30 : 0.40), .clear],
                           center: UnitPoint(x: 0.92, y: 0.95), startRadius: 0, endRadius: 1000)
            LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.10 : 0.03), .clear], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One system glass pane in a shape (a `.background`). Liquid Glass on iOS 26, the thin
/// material before it; tinted with the panel colour so text keeps its contrast.
struct GlassPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var corner: CGFloat = 0
    /// A hairline at the top edge (bars that sit under other chrome).
    var topEdge = false

    var body: some View {
        let p = paletteWatch
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Group {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(GlassLook.paneTint(p)), in: shape)
            } else {
                materialPane(shape, p)
            }
            #else
            materialPane(shape, p)
            #endif
        }
        .overlay(alignment: .top) {
            if topEdge { Rectangle().fill(Color.white.opacity(p.isLight ? 0.6 : 0.14)).frame(height: 1) }
        }
        .allowsHitTesting(false)
    }

    private func materialPane(_ shape: RoundedRectangle, _ p: ColorPalette) -> some View {
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(GlassLook.paneTint(p)))
            .environment(\.colorScheme, p.colorScheme)
    }
}

/// A clear glass cap (what a soft key, plate or well becomes in the Glass theme): a see-through
/// fill, a sheen on the top half and a light rim. Drawn as plain shape fills: no blur, no shadow.
struct GlassCap<S: InsettableShape>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let shape: S
    var fill: Color
    /// Pressed in / lit: more of its own colour, no sheen (it reads as "down").
    var pressed = false

    var body: some View {
        let p = paletteWatch
        ZStack {
            shape.fill(fill.opacity(pressed ? GlassLook.litOpacity : GlassLook.fillOpacity))
            if !pressed { shape.fill(GlassLook.sheen(p)) }
            shape.strokeBorder(GlassLook.rim(p), lineWidth: pressed ? 0.75 : 1)
        }
    }
}

// MARK: - Self-test

enum GlassSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        if !(GlassLook.fillOpacity > 0.3 && GlassLook.fillOpacity < GlassLook.litOpacity && GlassLook.litOpacity < 1) {
            f.append("Glass: a key must be see-through and a lit key more solid than an unlit one")
        }
        return f
    }
}
