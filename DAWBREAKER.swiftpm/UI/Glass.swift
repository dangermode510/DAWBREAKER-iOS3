// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Glass theme (Settings › App Settings › Appearance › Theme › Glass)
//
// The Alternate layout drawn in Apple's own glass (UI/ShellTheme.swift):
//
//   Wallpaper   a soft still gradient made from the palette (canvas, accent, a cool second
//               hue), behind the whole shell. Drawn once; it never redraws with the clock.
//   Panes       the chrome that sits right on the wallpaper (top bar, bottom bar, Library /
//               Inspector slot, Quick Track) is real system glass: Liquid Glass (`glassEffect`)
//               on iOS 26, the system's thin material on older iPadOS. The blur samples a
//               still image, so it never has to be worked out again while the song plays.
//   Sheets      every other bar (floating window and rack unit title bars, the Tracks area's
//               edit bar and ruler headers, editor bars) is a painted glass sheet: the same
//               tint, sheen and top edge, but no blur. A window floats over the live Tracks
//               area (playhead, meters, scrolling lanes), and a blurred bar there would be
//               blurred again every frame for every window open.
//   Keys        every soft key / plate / well (UI/Neumorphism.swift) becomes a clear glass cap:
//               a see-through fill with a light top rim and a faint edge. No blur, no shadow:
//               cheaper than the neumorphic keys, so 100 track headers cost nothing extra.
//
// Cost rules (smooth scrolling while playing): glass panes only on the handful of chrome
// surfaces above (NeuBar on the wallpaper: the top and bottom bars, and the Library
// slot), never in a window, never per track, per clip or per meter; the Tracks area, editors and Mixer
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

    /// The sheen across a painted glass sheet: a soft light from the top fading by the middle.
    static func sheetSheen(_ p: ColorPalette) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.30 : 0.09), Color.white.opacity(0)],
                       startPoint: .top, endPoint: .center)
    }

    /// Whether a bar draws real system glass (a blur of what is behind it) or a painted sheet.
    /// Only bars sitting on the still wallpaper blur; anything over live content (a floating
    /// window over the Tracks area) must not, or the blur is redone every frame.
    static func systemPane(onWallpaper: Bool) -> Bool { onWallpaper }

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

/// A painted glass sheet: what a bar becomes in the Glass theme anywhere it does not sit on
/// the still wallpaper (window title bars, rack unit bars, the Tracks area's edit bar and ruler
/// headers, editor bars). The panel colour with the glass sheen and a light top edge, drawn as
/// plain fills: nothing behind it is sampled, so it costs the same however much moves under it.
struct GlassSheet: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// A hairline at the top edge (bars that sit under other chrome).
    var topEdge = false

    var body: some View {
        let p = paletteWatch
        ZStack {
            p.panel
            GlassLook.sheetSheen(p)
        }
        .overlay(alignment: .top) {
            if topEdge { Rectangle().fill(Color.white.opacity(p.isLight ? 0.6 : 0.14)).frame(height: 1) }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(p.isLight ? 0.08 : 0.30)).frame(height: 1)
        }
        .allowsHitTesting(false)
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
        if GlassLook.systemPane(onWallpaper: false) || !GlassLook.systemPane(onWallpaper: true) {
            f.append("Glass: only bars on the still wallpaper may blur; window and Tracks area bars are painted sheets")
        }
        return f
    }
}
