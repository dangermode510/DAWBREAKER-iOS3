// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Spatial (the default shell theme, 2026-11-14)
//
// The layout drawn as layered glass. Every surface the shell draws through the soft
// kit (UI/Neumorphism.swift: keys, caps, plates, wells, bars, fader thumbs, slots) is drawn here
// instead when `ColorPalette.spatial` is on:
//
//   raised   a translucent frosted pane (the fill at ~80 %, a touch lighter at the top), a wide
//            soft shadow straight down (it floats), a thin light rim brightest along the top;
//   inset    a recessed well: its own fill (solid, so an LCD or a screen stays dark in every
//            tone), a soft inner shade at the top, a faint light line along its lower edge;
//   lit      a lit key lifts and glows: its colour, a soft halo in that colour, a bright rim.
//
// Bars (top bar, window title bars, dock bars) are glass strips with a light top edge; the
// workspace behind everything is a softly lit backdrop under one frosted veil (`ShellBackdrop`,
// 2026-12-08): the Tracks area, its toolbar and the gutters round the side cards draw nothing of
// their own, so the arrangement, the toolbar, the Library and the Fader window all sit on the
// same background: the thin frost, edged by the side cards' light rims. Text that sits on it gets
// its own glass plate (`plateOpacity`: Library rows, the search field) or, on track headers, a
// flat lighter tint (`headerTint`), so the background between them stays see-through. Floating
// windows are frosted panes with a wide shade.
//
// Cheap on purpose (100+ tracks, ProMotion, iPad): nothing here blurs live content. A real
// backdrop blur has to be worked out again on every frame something moves underneath (the
// playhead, meters, lanes) and once per window, which dropped frames when it was tried in
// 2026-11 (docs/STATUS.md "Glass theme: smooth graphics with windows open"). The frost is
// painted: translucency (plain alpha blending), a sheen gradient and the rim. Every shadow is a
// shape-style shadow inside the fill (one pass, never the `.shadow` view modifier); the backdrop
// is static and redraws only when the palette or theme changes. tools/theme/check.sh guards it.
//
// Same shapes, same frames as the other themes: no layout moves between themes. 500-series
// faces (anything inside `.pluginFace()`) keep the soft look in every theme.

enum SpatialLook {
    // Reduce Transparency or Increase Contrast (`solidGlass`): every pane, groove and window is
    // drawn solid, so nothing behind shows through; same shapes, rims and shades.

    /// How much of a raised pane's colour covers what is behind it (2026-11-19: clearer glass
    /// on every pane and page; 2026-12-08 clearer again, as far as text on a pane over a window
    /// over white keeps 7:1 (PaletteSelfTest); labels sit on their own keys and plates).
    static func paneOpacity(_ p: ColorPalette) -> Double {
        // The lighter graphite pane needs more pigment over white timeline content.
        let darkOpacity = p.id == .graphite ? 0.76 : 0.60
        return p.solidGlass ? 1 : (p.isLight ? 0.60 : darkOpacity)
    }
    /// A knob's groove lets more through.
    static func wellOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.50 : 0.58) }
    /// A floating window: clearly see-through (2026-11-14: windows have an opacity look), so
    /// the arrangement behind shows through the frame, the title bar and the gaps round the
    /// controls; the plates and keys inside are panes of their own, so labels stay readable.
    static func windowOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.56 : 0.58) }
    /// A menu or popover (the plug-in carousels, Output, the card menus): clearer than a window
    /// (2026-12-09), so the arrangement shows through the menu's own body; its cards, keys and
    /// rows are glass of their own on top, so their labels stay readable.
    static func menuOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.46 : p.id == .graphite ? 0.62 : 0.50) }
    /// Every app-drawn menu and context menu (UI/DAWMenu.swift, 2026-12-22): frosted glass in
    /// every theme. Thicker than a popover's body because its rows' text sits straight on it, with
    /// no plate of its own: the work behind shows as a soft tint, and a red clip under a row never
    /// takes its text below 7:1 (PaletteSelfTest: over white, black and a red clip; graphite's
    /// lighter popover needs the most cover).
    static func contextMenuOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.84 : p.id == .graphite ? 0.95 : 0.90) }
    /// The one thin frost over the backdrop (2026-12-08): the canvas colour at this cover, painted
    /// once by `ShellBackdrop`. The Library / Inspector card, the Fader window, the toolbar, the
    /// ruler, the Tracks area, the mixer, the editors and the gutters add nothing of their own, so
    /// they are one background (the Library's thin frost everywhere). Graphite's lighter canvas
    /// needs a little more.
    static func veilOpacity(_ p: ColorPalette) -> Double { p.id == .graphite && !p.isLight ? 0.42 : 0.32 }
    /// A glass plate for text on the thin frost: a Library row, the search field.
    /// Held by PaletteSelfTest: white text on a row stays readable where the Library list starts,
    /// near the backdrop's brightest corner.
    static func plateOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.30 : p.id == .graphite ? 0.48 : 0.42) }
    /// A track header's flat tint: lighter than a plate, so the header column reads as part of
    /// the see-through background, with just enough body under the name and keys. Solid under
    /// Reduce Transparency, like every plate.
    static func headerTint(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.18 : p.id == .graphite ? 0.30 : 0.24) }
    /// What the work areas draw in Spatial: next to nothing (the veil is under them), but not
    /// zero, so an area's background still takes touches.
    static let touchableClear = 0.001

    /// The wide soft shadow under a floating pane.
    static func shade(_ p: ColorPalette) -> Color {
        return Color.black.opacity(p.isLight ? (p.tone == .white ? 0.14 : 0.22) : 0.55)
    }

    /// The thin light rim: brightest along the top edge, nearly gone at the sides, a faint
    /// catch-light along the bottom (light passing through the glass).
    /// Increase Contrast: an even, clear edge all the way round instead.
    static func rim(_ p: ColorPalette) -> LinearGradient {
        if p.strongEdges {
            let edge = p.isLight ? Color.black.opacity(0.45) : Color.white.opacity(0.55)
            return LinearGradient(colors: [edge, edge], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(stops: [
            .init(color: Color.white.opacity(p.isLight ? 0.95 : 0.30), location: 0),
            .init(color: Color.white.opacity(p.isLight ? 0.35 : 0.07), location: 0.45),
            .init(color: Color.white.opacity(p.isLight ? 0.25 : 0.04), location: 0.8),
            .init(color: Color.white.opacity(p.isLight ? 0.55 : 0.12), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    /// A well's edge: in shade at the top, a faint light line along the bottom.
    static func wellRim(_ p: ColorPalette) -> LinearGradient {
        LinearGradient(colors: [Color.black.opacity(p.isLight ? 0.10 : 0.35), .clear,
                                Color.white.opacity(p.isLight ? 0.75 : 0.10)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// A lit key's rim.
    static let litRim = Color.white.opacity(0.42)

    /// The frost: a pane's colour, a touch lighter at the top than at the foot.
    static func frost(_ fill: Color, opacity: Double) -> LinearGradient {
        // Solid glass (opacity 1) is solid top to foot.
        LinearGradient(colors: [fill.opacity(min(1, opacity + 0.06)), fill.opacity(opacity >= 1 ? 1 : opacity - 0.06)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// The sheen across the top of a big pane or window (over its frost).
    static func sheen(_ p: ColorPalette) -> LinearGradient {
        return LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.30 : 0.07), Color.white.opacity(0)],
                       startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
    }

    /// The frost's light: glass is a touch brighter than what it floats over, most at the top.
    static func glow(_ p: ColorPalette) -> LinearGradient {
        return LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.40 : 0.11), Color.white.opacity(p.isLight ? 0.10 : 0.035)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension SpatialLook {
    /// Spatial's backdrop: dark navy at the foot to light blue at the top (the softly lit look
    /// the theme first shipped with). Dark tone: deep navy to a clear light blue; Grey and White:
    /// the same family lifted, so dark text on their panes keeps its contrast. One static
    /// gradient layer: no geometry reader, no clock; it redraws only with the palette or theme.
    static let navyRGB = PaletteRGB(hex: 0x081530), midNavyRGB = PaletteRGB(hex: 0x173A73), lightBlueRGB = PaletteRGB(hex: 0x6FB6FF)

    static func backdrop(_ p: ColorPalette) -> LinearGradient {
        let lift: Double = p.tone == .white ? 0.72 : p.tone == .grey ? 0.45 : 0
        let stops = [lightBlueRGB, midNavyRGB, navyRGB].map { $0.lighter(lift).color }
        return LinearGradient(stops: [.init(color: stops[0], location: 0), .init(color: stops[1], location: 0.55),
                                      .init(color: stops[2], location: 1)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// One glass surface (called by the soft kit's shared shape while Spatial is on). Raised = frost,
/// a wide drop and the light rim; inset = a recessed well; lit = the key's colour lifted with a
/// halo. Two layers at most, shape-style shadows only.
struct SpatialGlass<S: InsettableShape>: View {
    let palette: ColorPalette
    let shape: S
    let style: NeuStyle
    let fill: Color
    let depth: CGFloat
    var rim = true

    var body: some View {
        let p = palette
        switch style {
        case .raised:
            shape
                .fill(SpatialLook.frost(fill, opacity: SpatialLook.paneOpacity(p))
                    .shadow(.drop(color: SpatialLook.shade(p), radius: depth * 3.2, x: 0, y: depth * 1.4)))
                .overlay {
                    // The frost's light and the rim, together in one overlay.
                    ZStack {
                        shape.fill(SpatialLook.glow(p))
                        if rim { shape.strokeBorder(SpatialLook.rim(p), lineWidth: 1) }
                    }
                }
        case .inset:
            shape
                .fill(fill
                    .shadow(.inner(color: Color.black.opacity(p.isLight ? 0.18 : 0.5), radius: depth * 1.3, x: 0, y: depth * 0.7)))
                .overlay { if rim { shape.strokeBorder(SpatialLook.wellRim(p), lineWidth: 1) } }
        case .lit:
            shape
                .fill(fill.shadow(.drop(color: fill.opacity(p.isLight ? 0.45 : 0.6), radius: depth * 2.6, x: 0, y: depth * 0.6)))
                .overlay { shape.strokeBorder(SpatialLook.litRim, lineWidth: 1) }
        }
    }
}

/// A full-width glass bar: the frosted fill, a light line along the top edge, a soft shade at
/// the foot (inside the bar's own frame).
struct SpatialBar: View {
    let palette: ColorPalette
    let fill: Color

    var body: some View {
        let p = palette
        Rectangle()
            .fill(SpatialLook.frost(fill, opacity: SpatialLook.paneOpacity(p)))
            .overlay { Rectangle().fill(SpatialLook.sheen(p)) }
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(p.isLight ? 0.85 : 0.16)).frame(height: 1)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, SpatialLook.shade(p).opacity(0.45)], startPoint: .top, endPoint: .bottom).frame(height: 5)
            }
    }
}

/// What the workspace sits on: Spatial's navy to light blue gradient under its one frosted veil
/// (the background the Tracks area, toolbar, Library and Fader window share), Precision Dark's
/// plain surround. Static (no clock, no geometry reader): it redraws only when the palette or
/// theme changes. Reduce Transparency: the work areas and panes over it are solid anyway.
struct ShellBackdrop: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @AppStorage("DAWBREAKER.BackdropHue") private var hue = 0.60
    @AppStorage("DAWBREAKER.CustomBackdrop") private var custom = false

    var body: some View {
        let p = paletteWatch
        Group {
            if custom && !p.solidGlass {
                let light = p.isLight
                LinearGradient(colors: [Color(hue: hue, saturation: light ? 0.34 : 0.76, brightness: light ? 0.96 : 0.72),
                                        Color(hue: hue, saturation: light ? 0.42 : 0.84, brightness: light ? 0.76 : 0.30),
                                        Color(hue: hue, saturation: light ? 0.48 : 0.88, brightness: light ? 0.60 : 0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Rectangle().fill(p.canvas.opacity(p.spatial ? SpatialLook.veilOpacity(p) : 0.2)) }
            } else if p.spatial {
                Rectangle().fill(SpatialLook.backdrop(p))
                    .overlay { Rectangle().fill(p.canvas.opacity(SpatialLook.veilOpacity(p))) }
            } else {
                Hardware.surround
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Floating windows

/// A floating window's body (behind its content) and its shade (behind that). Precision
/// Dark: the solid popover with a drop. Spatial: the shade shape IS the frosted body
/// (one translucent layer, so what is behind shows faintly), a wider softer drop, a sheen.
private struct WindowBodyFill: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let corner: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if paletteWatch.spatial {
            shape.fill(SpatialLook.sheen(paletteWatch))
        } else {
            shape.fill(paletteWatch.popover)
        }
    }
}

private struct WindowShadeFill: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let corner: CGFloat
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    var body: some View {
        let p = paletteWatch
        // Spatial: the glass body is see-through, so its old shape-style drop showed at the
        // body's own alpha; the layer's shadow is scaled the same way to look the same.
        let glass = p.spatial ? SpatialLook.windowOpacity(p) : 1
        let shade = p.spatial ? (p.isLight ? opacity * 0.5 : opacity) * glass : opacity
        WindowShadeLayer(fill: UIColor(p.spatial ? p.popover.opacity(glass) : p.popover),
                         corner: corner,
                         shadowOpacity: Float(shade),
                         shadowRadius: p.spatial ? radius * 1.7 : radius,
                         shadowY: p.spatial ? y * 1.6 : y)
    }
}

/// A floating window's body fill and soft drop as one Core Animation layer with a fixed shadow
/// path (2026-11-26). The render server draws and keeps the blurred shadow on the GPU: nothing in
/// the app redraws it when the window's face changes (meters, step lights, a plug-in's own view),
/// and a window that only moves never re-blurs it. The old SwiftUI shape-style shadow was blurred
/// again by the app every time anything else in the window's layer changed. No touches.
private struct WindowShadeLayer: UIViewRepresentable {
    let fill: UIColor
    let corner: CGFloat
    let shadowOpacity: Float
    let shadowRadius: CGFloat
    let shadowY: CGFloat

    func makeUIView(context: Context) -> ShadeView {
        let v = ShadeView()
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        apply(to: v)
        return v
    }

    func updateUIView(_ v: ShadeView, context: Context) { apply(to: v) }

    private func apply(to v: ShadeView) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let l = v.layer
        l.backgroundColor = fill.cgColor
        l.cornerRadius = corner
        l.cornerCurve = .continuous
        l.shadowColor = UIColor.black.cgColor
        l.shadowOpacity = shadowOpacity
        l.shadowRadius = shadowRadius
        l.shadowOffset = CGSize(width: CGFloat(0), height: shadowY)
        CATransaction.commit()
        v.setNeedsLayout()
    }

    final class ShadeView: UIView {
        private var pathSize: CGSize = .zero
        private var pathCorner: CGFloat = -1

        override func layoutSubviews() {
            super.layoutSubviews()
            // The path only changes with the window's size (a move changes nothing here).
            guard bounds.size != pathSize || layer.cornerRadius != pathCorner else { return }
            pathSize = bounds.size
            pathCorner = layer.cornerRadius
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
            CATransaction.commit()
        }
    }
}

extension View {
    /// A floating window's body, directly behind its content (see `WindowBodyFill`).
    func windowBody(corner: CGFloat) -> some View {
        background(WindowBodyFill(corner: corner))
    }

    /// A floating window's shade, drawn by a shape behind the window in one pass (never a
    /// `.shadow` on the live window). Spatial makes it the frosted body too.
    func windowShade(corner: CGFloat, opacity: Double = 0.5, radius: CGFloat = 18, y: CGFloat = 8) -> some View {
        background(WindowShadeFill(corner: corner, opacity: opacity, radius: radius, y: y).allowsHitTesting(false))
    }
}

// MARK: - Side panels

/// The Library / Inspector slot and the Fader window as rounded cards (2026-11-19): a gutter of
/// backdrop round them, continuous corners, the glass rim (Precision Dark: a hairline). Spatial
/// (2026-12-08): inside the rim is the same thin frost as the gutter, the toolbar and the Tracks
/// area (`ShellBackdrop`'s veil); only the rim marks the card. The gutter sits outside the
/// panel's own width, so nothing inside narrows or moves.
enum SidePanelCard {
    static let corner: CGFloat = 14
    static let gutter: CGFloat = Session.sideGutter
}

private struct SidePanelCardShape: ViewModifier {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let gutterEdges: Edge.Set

    func body(content: Content) -> some View {
        let p = paletteWatch
        let shape = RoundedRectangle(cornerRadius: SidePanelCard.corner, style: .continuous)
        content
            .clipShape(shape)
            .contentShape(shape)
            .overlay {
                shape.strokeBorder(p.spatial ? AnyShapeStyle(SpatialLook.rim(p)) : AnyShapeStyle(Hardware.hairline), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .padding(gutterEdges, SidePanelCard.gutter)
    }
}

extension View {
    /// A side panel drawn as a rounded card (see `SidePanelCard`), with backdrop on `gutter` sides.
    func sidePanelCard(gutter: Edge.Set) -> some View { modifier(SidePanelCardShape(gutterEdges: gutter)) }
}

// MARK: - Knobs

extension VirtualKnobStyle {
    /// A knob's value arc: its colour; in Spatial it glows softly past its own stroke (a
    /// shape-style shadow, drawn with the arc in one pass).
    static func arc(_ fill: Color, glow: Bool, ring: CGFloat) -> AnyShapeStyle {
        glow ? AnyShapeStyle(fill.shadow(.drop(color: fill.opacity(0.6), radius: max(1.5, ring * 0.8), x: 0, y: 0))) : AnyShapeStyle(fill)
    }

    /// The edge round a knob's cap: the value colour while it turns, else the divider (Spatial:
    /// the glass rim).
    static func capEdge(_ p: ColorPalette, turning: Bool, fill: Color) -> AnyShapeStyle {
        if turning { return AnyShapeStyle(fill) }
        return p.spatial ? AnyShapeStyle(SpatialLook.rim(p)) : AnyShapeStyle(p.divider)
    }
}

/// A menu's body (what `.menuGlass()` puts behind a popover): in Spatial the popover colour at
/// the menu cover, lighter at the top, with the sheen, so the work behind shows through the
/// whole popover, its arrow included. Precision Dark and Reduce Transparency: the solid popover
/// colour. Painted, never blurred; static (no clock).
struct MenuGlass: View {
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        let p = paletteWatch
        if p.spatial && !p.solidGlass {
            Rectangle()
                .fill(SpatialLook.frost(p.popover, opacity: SpatialLook.menuOpacity(p)))
                .overlay { Rectangle().fill(SpatialLook.sheen(p)) }
        } else {
            Rectangle().fill(p.popover)
        }
    }
}

extension View {
    /// Frosted glass for a popover's whole body. iPadOS 16.4 and later replace the system's own
    /// solid popover backing with `MenuGlass`; before that the glass is painted inside it.
    @ViewBuilder func menuGlass() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground { MenuGlass() }
        } else {
            background(MenuGlass().ignoresSafeArea())
        }
    }
}

/// A menu list's rows in Spatial: glass plates (the panel colour at the plate cover) instead of
/// the system's solid grouped rows, so the frosted menu shows between and through them.
/// Precision Dark and Reduce Transparency keep the system rows.
private struct MenuRows: ViewModifier {
    @PaletteWatch() private var paletteWatch: ColorPalette

    func body(content: Content) -> some View {
        let p = paletteWatch
        let plate: Color? = p.spatial && !p.solidGlass ? p.panel.opacity(SpatialLook.plateOpacity(p)) : nil
        return content.listRowBackground(plate)
    }
}

extension View {
    /// Glass rows for a `List` inside a frosted menu (apply to its sections).
    func menuRows() -> some View { modifier(MenuRows()) }
}
