// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Soft surfaces (the shared surface kit)
//
// Every shell key, cap, panel, plate, well and bar draws through this kit, so a theme changes the
// whole shell in one place. Spatial (the default) draws glass (UI/SpatialShell.swift); Precision
// Dark draws flat vector hardware; plug-in faces draw the soft recipe below.
//
// The soft look: keys, caps, panels and plates are soft shapes pushed out
// of the surface they sit on, lit from the upper left (a light glow up and left, a soft shade
// down and right); wells, slots, readouts and lit keys are pressed into it. No outlines.
//
// Cheap on purpose (100+ tracks, ProMotion): every shadow is part of the shape's own fill
// (`ShapeStyle.shadow(.drop / .inner)`), so it is drawn with the shape in one pass. Nothing
// here uses the `.shadow` view modifier, which renders a whole view subtree off screen, and
// nothing here redraws with the clock or the meters.
//
// Layout: a soft surface is always a `.background` of its own frame. The glow and shade spill
// a few points past the edge as paint only: they take no space, never move a neighbour and
// never take touches.
//
// Precision Dark (UI/PrecisionShell.swift) draws the same surfaces as flat vector hardware:
// one fill, a crisp 1 pt hairline edge and a short soft drop; a lit key glows in its own
// colour; wells are flat with a hairline. Same shapes, same frames, same single pass.
//
// 500-series faces never change: inside a face (`.pluginFace()`) the soft look is drawn in every
// theme. The stock plug-in faces are drawn outside `.pluginFace()` and follow the theme.

enum Neu {
    /// How far a raised key stands out (points of shadow offset).
    static let depth: CGFloat = 2.5
    /// A big panel or strip stands out less.
    static let panelDepth: CGFloat = 2

    /// The glow on the lit (upper-left) side.
    static func light(_ p: ColorPalette) -> Color {
        p.isLight ? Color.white.opacity(p.tone == .white ? 0.95 : 0.55) : Color.white.opacity(0.075)
    }
    /// The shade on the far (lower-right) side.
    static func dark(_ p: ColorPalette) -> Color {
        p.isLight ? Color.black.opacity(p.tone == .white ? 0.16 : 0.28) : Color.black.opacity(0.62)
    }
    /// The soft rim on a raised edge: light at the top left, fading out, dark at the bottom right.
    /// Spatial: the glass rim (light along the top).
    static func rim(_ p: ColorPalette) -> LinearGradient {
        if p.spatial { return SpatialLook.rim(p) }
        if p.hud { return LinearGradient(colors: [p.divider, p.divider], startPoint: .top, endPoint: .bottom) }
        return LinearGradient(colors: [p.isLight ? Color.white.opacity(0.7) : Color.white.opacity(0.10), .clear,
                                Color.black.opacity(p.isLight ? 0.08 : 0.35)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// How a soft surface sits: out of the surface, pressed into it, or a lit key (pressed in and
/// filled with its colour; Precision Dark makes it glow).
enum NeuStyle {
    case raised
    case inset
    case lit
}

/// One soft rounded surface. Use it as a `.background` (see `neuRaised` / `neuInset`).
struct NeuSurface: View {
    var style: NeuStyle = .raised
    var fill: Color
    var corner: CGFloat = 8
    var depth: CGFloat = Neu.depth

    var body: some View {
        NeuShape(shape: RoundedRectangle(cornerRadius: corner, style: .continuous), style: style, fill: fill, depth: depth)
    }
}

/// A round soft surface (fader thumbs, round keys).
struct NeuCircle: View {
    var style: NeuStyle = .raised
    var fill: Color
    var depth: CGFloat = 2

    var body: some View { NeuShape(shape: Circle(), style: style, fill: fill, depth: depth) }
}

/// A soft capsule (slider and fader slots). No rim: the slot reads as a groove.
struct NeuCapsule: View {
    var style: NeuStyle = .inset
    var fill: Color
    var depth: CGFloat = 1.5

    var body: some View { NeuShape(shape: Capsule(), style: style, fill: fill, depth: depth, rim: false) }
}

/// The one drawing every soft surface shares: raised = two drop shadows inside the fill and a
/// light rim; inset and lit = two inner shadows. Precision Dark: the flat vector recipe.
/// Spatial: glass (`SpatialGlass`, UI/SpatialShell.swift).
/// Shape-style shadows only (never the view modifier).
private struct NeuShape<S: InsettableShape>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    let shape: S
    let style: NeuStyle
    let fill: Color
    let depth: CGFloat
    var rim = true

    var body: some View {
        if paletteWatch.crayon {
            CrayonPlate(shape: shape, fill: fill, wax: style == .lit, rim: rim, strong: paletteWatch.strongEdges)
        } else if paletteWatch.hud && !onFace {
            vector
        } else if paletteWatch.spatial && !onFace {
            SpatialGlass(palette: paletteWatch, shape: shape, style: style, fill: fill, depth: depth, rim: rim)
        } else {
            soft
        }
    }

    @ViewBuilder private var soft: some View {
        let p = paletteWatch
        let blur = depth * 1.6
        switch style {
        case .raised:
            shape
                .fill(fill
                    .shadow(.drop(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.drop(color: Neu.light(p), radius: blur, x: -depth, y: -depth)))
                .overlay { if rim { shape.strokeBorder(Neu.rim(p), lineWidth: 1) } }
        case .inset, .lit:
            shape
                .fill(fill
                    .shadow(.inner(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.inner(color: Neu.light(p), radius: blur, x: -depth * 0.8, y: -depth * 0.8)))
        }
    }

    /// Precision Dark: flat vector hardware. Raised = fill, hairline edge, a short soft drop;
    /// inset = flat well with a hairline; lit = the key's colour glowing past its edge.
    @ViewBuilder private var vector: some View {
        switch style {
        case .raised:
            shape
                .fill(fill)
                .overlay { if rim { shape.strokeBorder(PrecisionHUD.edge, lineWidth: 1) } }
        case .inset:
            shape
                .fill(fill)
                .overlay { shape.strokeBorder(PrecisionHUD.hairline, lineWidth: 1) }
        case .lit:
            shape
                .fill(fill)
                .overlay { shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1) }
        }
    }
}

/// A full-width bar (top bar, bottom bar, header rails): its fill with a soft light edge on top
/// and a soft shade line at the bottom, both inside the bar's own frame. Spatial: a glass bar.
struct NeuBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var fill: Color
    var body: some View {
        if paletteWatch.crayon {
            CrayonPlate(shape: Rectangle(), fill: fill, rim: false, strong: paletteWatch.strongEdges)
                .overlay(alignment: .bottom) { Rectangle().fill(paletteWatch.textSecondary.opacity(0.5)).frame(height: 1) }
        } else if paletteWatch.hud {
            // Precision Dark: the flat bar with one hairline along its foot.
            fill.overlay(alignment: .bottom) { Rectangle().fill(PrecisionHUD.edge).frame(height: 1) }
        } else if paletteWatch.spatial {
            SpatialBar(palette: paletteWatch, fill: fill)
        } else {
            soft
        }
    }

    private var soft: some View {
        let p = paletteWatch
        return fill
            .overlay(alignment: .top) {
                LinearGradient(colors: [Neu.light(p), .clear], startPoint: .top, endPoint: .bottom).frame(height: 3)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, Neu.dark(p).opacity(0.7)], startPoint: .top, endPoint: .bottom).frame(height: 3)
            }
    }
}

extension View {
    /// A soft key / plate standing out of the surface behind it.
    func neuRaised(_ fill: Color, corner: CGFloat = 8, depth: CGFloat = Neu.depth) -> some View {
        background(NeuSurface(style: .raised, fill: fill, corner: corner, depth: depth))
    }

    /// A soft well pressed into the surface (slots, readouts, lit keys).
    func neuInset(_ fill: Color, corner: CGFloat = 8, depth: CGFloat = Neu.depth) -> some View {
        background(NeuSurface(style: .inset, fill: fill, corner: corner, depth: depth))
    }

    /// Raised when off, pressed in (and filled) when on: the app's key.
    func neuKey(on: Bool, fill: Color, onFill: Color, corner: CGFloat = 8, depth: CGFloat = Neu.depth) -> some View {
        background(NeuSurface(style: on ? .lit : .raised, fill: on ? onFill : fill, corner: corner, depth: depth))
    }
}
