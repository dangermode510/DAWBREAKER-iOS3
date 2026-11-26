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
// workspace behind everything is a softly lit backdrop (`ShellBackdrop`), so what sits behind
// a pane shows faintly through it. Floating windows are frosted panes with a wide shade.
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
    /// on every pane and page; labels sit on their own keys and plates, so they stay readable).
    static func paneOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.60 : 0.66) }
    /// A knob's groove lets more through.
    static func wellOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.50 : 0.58) }
    /// A floating window: clearly see-through (2026-11-14: windows have an opacity look), so
    /// the arrangement behind shows through the frame, the title bar and the gaps round the
    /// controls; the plates and keys inside are panes of their own, so labels stay readable.
    static func windowOpacity(_ p: ColorPalette) -> Double { p.solidGlass ? 1 : (p.isLight ? 0.56 : 0.58) }
    /// The Tracks area, toolbar, mixer and editors over the backdrop (`Hardware.workspace`).
    static let workspaceOpacity = 0.32

    /// The wide soft shadow under a floating pane.
    static func shade(_ p: ColorPalette) -> Color {
        Color.black.opacity(p.isLight ? (p.tone == .white ? 0.14 : 0.22) : 0.55)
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
        LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.30 : 0.07), Color.white.opacity(0)],
                       startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
    }

    /// The frost's light: glass is a touch brighter than what it floats over, most at the top.
    static func glow(_ p: ColorPalette) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(p.isLight ? 0.40 : 0.11), Color.white.opacity(p.isLight ? 0.10 : 0.035)],
                       startPoint: .top, endPoint: .bottom)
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

/// What the workspace sits on. Spatial: the canvas lit softly from the upper left in the
/// palette's accent and from the lower right in white, so the glass above has something to
/// show. Static (no clock, no meters): it redraws only when the palette or theme changes.
/// Precision Dark: the plain canvas.
struct ShellBackdrop: View {
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        let p = paletteWatch
        if p.spatial {
            GeometryReader { geo in
                let reach = max(geo.size.width, geo.size.height)
                ZStack {
                    p.canvas
                    RadialGradient(colors: [p.accent.opacity(p.isLight ? 0.20 : 0.30), p.accent.opacity(0)],
                                   center: UnitPoint(x: 0.12, y: 0.0), startRadius: 0, endRadius: reach * 0.75)
                    RadialGradient(colors: [p.accent.opacity(p.isLight ? 0.10 : 0.14), p.accent.opacity(0)],
                                   center: UnitPoint(x: 0.85, y: 0.55), startRadius: 0, endRadius: reach * 0.5)
                    RadialGradient(colors: [Color.white.opacity(p.isLight ? 0.55 : 0.07), Color.white.opacity(0)],
                                   center: UnitPoint(x: 0.92, y: 1.0), startRadius: 0, endRadius: reach * 0.6)
                }
            }
            .allowsHitTesting(false)
        } else {
            Hardware.surround
        }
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
/// backdrop round them, continuous corners, the glass rim (Precision Dark: a hairline). The gutter
/// sits outside the panel's own width, so nothing inside narrows or moves.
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
