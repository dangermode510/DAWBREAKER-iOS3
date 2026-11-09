// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Soft (neumorphic) surfaces
//
// The shell's look in both themes: keys, caps, panels and plates are soft shapes pushed out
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
// Plug-in faces (500-series, the stock plug-ins, PRISM EQ, the gear faces) never use these.
//
// Glass theme (UI/Glass.swift): outside a plug-in face, every surface here draws as a clear
// glass cap instead (raised = clear cap with a sheen, inset = more of its colour), and a bar
// becomes a system glass pane. Same frames, so nothing moves when the theme changes.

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
    static func rim(_ p: ColorPalette) -> LinearGradient {
        LinearGradient(colors: [p.isLight ? Color.white.opacity(0.7) : Color.white.opacity(0.10), .clear,
                                Color.black.opacity(p.isLight ? 0.08 : 0.35)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// How a soft surface sits: out of the surface or pressed into it.
enum NeuStyle {
    case raised
    case inset
}

/// One soft rounded surface. Use it as a `.background` (see `neuRaised` / `neuInset`).
struct NeuSurface: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    var style: NeuStyle = .raised
    var fill: Color
    var corner: CGFloat = 8
    var depth: CGFloat = Neu.depth

    var body: some View {
        let p = paletteWatch
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let blur = depth * 1.6
        if ShellTheme.isGlass && !onFace {
            GlassCap(shape: shape, fill: fill, pressed: style == .inset)
        } else {
        switch style {
        case .raised:
            shape
                .fill(fill
                    .shadow(.drop(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.drop(color: Neu.light(p), radius: blur, x: -depth, y: -depth)))
                .overlay(shape.strokeBorder(Neu.rim(p), lineWidth: 1))
        case .inset:
            shape
                .fill(fill
                    .shadow(.inner(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.inner(color: Neu.light(p), radius: blur, x: -depth * 0.8, y: -depth * 0.8)))
        }
        }
    }
}

/// A round soft surface (fader thumbs, round keys).
struct NeuCircle: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    var style: NeuStyle = .raised
    var fill: Color
    var depth: CGFloat = 2

    var body: some View {
        let p = paletteWatch
        let blur = depth * 1.6
        if ShellTheme.isGlass && !onFace {
            GlassCap(shape: Circle(), fill: fill, pressed: style == .inset)
        } else {
        switch style {
        case .raised:
            Circle()
                .fill(fill
                    .shadow(.drop(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.drop(color: Neu.light(p), radius: blur, x: -depth, y: -depth)))
                .overlay(Circle().strokeBorder(Neu.rim(p), lineWidth: 1))
        case .inset:
            Circle()
                .fill(fill
                    .shadow(.inner(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.inner(color: Neu.light(p), radius: blur, x: -depth * 0.8, y: -depth * 0.8)))
        }
        }
    }
}

/// A soft capsule (slider and fader slots).
struct NeuCapsule: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    var style: NeuStyle = .inset
    var fill: Color
    var depth: CGFloat = 1.5

    var body: some View {
        let p = paletteWatch
        let blur = depth * 1.6
        if ShellTheme.isGlass && !onFace {
            GlassCap(shape: Capsule(), fill: fill, pressed: style == .inset)
        } else {
        switch style {
        case .raised:
            Capsule()
                .fill(fill
                    .shadow(.drop(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.drop(color: Neu.light(p), radius: blur, x: -depth, y: -depth)))
        case .inset:
            Capsule()
                .fill(fill
                    .shadow(.inner(color: Neu.dark(p), radius: blur, x: depth, y: depth))
                    .shadow(.inner(color: Neu.light(p), radius: blur, x: -depth * 0.8, y: -depth * 0.8)))
        }
        }
    }
}

/// A full-width bar (top bar, bottom bar, header rails): its fill with a soft light edge on top
/// and a soft shade line at the bottom, both inside the bar's own frame.
///
/// Glass theme: a bar that sits right on the still wallpaper (`onWallpaper`: the top and bottom
/// bars) is a system glass pane; every other bar (window title bars, rack units, the Tracks
/// area, editors) is a painted glass sheet, so nothing blurs the live arrangement under a window.
struct NeuBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    var fill: Color
    var onWallpaper = false
    var body: some View {
        if ShellTheme.isGlass && !onFace {
            if GlassLook.systemPane(onWallpaper: onWallpaper) { GlassPane(topEdge: true) } else { GlassSheet(topEdge: true) }
        } else {
            softBar
        }
    }

    private var softBar: some View {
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
        background(NeuSurface(style: on ? .inset : .raised, fill: on ? onFill : fill, corner: corner, depth: depth))
    }
}
