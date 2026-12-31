// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Spatial
//
// Flat architectural glass: uniformly translucent panes, solid values, even fine borders.
// No raised cap, directional lighting, bevel or shadow on controls. The same control geometry
// and semantic palette roles serve every window; real vintage faces keep their own materials.
// Controls remain cheap painted alpha. Smoked Glass is one native material layer only
// for overlapping shell windows; fixed docks use the same pigment over one passive
// blurred project-arrangement backing shared by the workspace.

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
    /// Neutral charcoal pigment has a visible grey floor even over a black workspace.
    /// Pure black here erased the approved smoked-glass finish in empty docks.
    /// Light Spatial tones, other themes and accessibility fallback keep their own pigment.
    static func smokeRGB(_ p: ColorPalette) -> PaletteRGB {
        p.spatial && !p.solidGlass && !p.isLight ? PaletteRGB(hex: 0x343434) : p.popoverRGB
    }
    /// Retain 15% of the backdrop while keeping a visible grey floor and readable text
    /// even without native blur.
    /// Use one cover, not a second raised pane behind the surface. White needs more cover
    /// than Grey because its secondary ink is lighter.
    static func windowOpacity(_ p: ColorPalette) -> Double {
        if !p.spatial { return p.solidGlass ? 1 : (p.isLight ? 0.84 : p.id == .graphite ? 0.95 : 0.87) }
        return p.solidGlass ? 1 : (p.isLight ? (p.tone == .white ? 0.84 : 0.78) : 0.85)
    }
    static func menuOpacity(_ p: ColorPalette) -> Double { windowOpacity(p) }
    /// Every app-drawn menu and context menu (UI/DAWMenu.swift, 2026-12-22): frosted glass in
    /// every theme. Thicker than a popover's body because its rows' text sits straight on it, with
    /// no plate of its own: the work behind shows as a soft tint, and a red clip under a row never
    /// takes its text below 7:1 (PaletteSelfTest: over white, black and a red clip; graphite's
    /// lighter popover needs the most cover).
    static func contextMenuOpacity(_ p: ColorPalette) -> Double {
        if !p.spatial { return p.solidGlass ? 1 : (p.isLight ? 0.84 : p.id == .graphite ? 0.95 : 0.90) }
        return p.solidGlass ? 1 : (p.isLight ? 0.84 : 0.85)
    }
    /// The one thin frost over the backdrop (2026-12-08): the canvas colour at this cover, painted
    /// once by `ShellBackdrop`. The toolbar, ruler, tracks, Inspector and editor share it.
    /// Library, Fader, Quick Track and Mixer each paint a single MenuGlass over the same
    /// workspace; the gutters remain the shared canvas. Graphite needs a little more.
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

    /// A quiet edge separates panes without implying a direction of light. The thicker
    /// contrast setting keeps the edge legible in every tone.
    static func rim(_ p: ColorPalette) -> LinearGradient {
        if p.strongEdges {
            let edge = p.isLight ? Color.black.opacity(0.45) : Color.white.opacity(0.55)
            return LinearGradient(colors: [edge, edge], startPoint: .top, endPoint: .bottom)
        }
        let edge = p.isLight ? Color.black.opacity(0.18) : Color.white.opacity(0.18)
        return LinearGradient(colors: [edge, edge], startPoint: .top, endPoint: .bottom)
    }

    static func wellRim(_ p: ColorPalette) -> LinearGradient { rim(p) }
    static let litRim = Color.white.opacity(0.32)

    /// Preserve the shared ShapeStyle API, but use constant cover over the entire surface.
    static func frost(_ fill: Color, opacity: Double) -> LinearGradient {
        LinearGradient(colors: [fill.opacity(opacity), fill.opacity(opacity)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// The selected palette’s workspace, not the former fixed navy/blue lighting gradient.
    static func backdropRGB(_ p: ColorPalette) -> PaletteRGB { p.canvasRGB }
    static func backdrop(_ p: ColorPalette) -> Color { backdropRGB(p).color }
}

/// Paint two flat styles (panel / well) and an in-use style without shadows.
struct SpatialGlass<S: InsettableShape>: View {
    let palette: ColorPalette
    let shape: S
    let style: NeuStyle
    let fill: Color
    let depth: CGFloat // compatibility: a flat style has no visual depth
    var rim = true

    var body: some View {
        let p = palette
        switch style {
        case .raised:
            shape
                .fill(fill.opacity(SpatialLook.paneOpacity(p)))
                .overlay { if rim { shape.strokeBorder(SpatialLook.rim(p), lineWidth: 1) } }
        case .inset:
            shape
                .fill(fill)
                .overlay { if rim { shape.strokeBorder(SpatialLook.wellRim(p), lineWidth: 1) } }
        case .lit:
            shape
                .fill(fill)
                .overlay { shape.strokeBorder(SpatialLook.litRim, lineWidth: 1) }
        }
    }
}

/// A full-width translucent strip with a single even separator.
struct SpatialBar: View {
    let palette: ColorPalette
    let fill: Color

    var body: some View {
        Rectangle().fill(fill.opacity(SpatialLook.paneOpacity(palette)))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.divider).frame(height: 1)
            }
    }
}

/// One static canvas for Tracks, the toolbar, Library, Fader and editors.
struct ShellBackdrop: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @AppStorage("DAWBREAKER.BackdropHue") private var hue = 0.60
    @AppStorage("DAWBREAKER.CustomBackdrop") private var custom = false

    var body: some View {
        let p = paletteWatch
        Group {
            if p.crayon {
                CrayonPlate(shape: Rectangle(), fill: p.canvas, rim: false, strong: p.strongEdges)
            } else if custom && !p.solidGlass {
                let light = p.isLight
                Color(hue: hue, saturation: light ? 0.24 : 0.42, brightness: light ? 0.86 : 0.23)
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

// MARK: - Fixed dock backdrop

/// The docked windows reflow the editable arrangement, so the actual clips are
/// not physically behind those windows. Render one passive, full-workspace wash
/// from the current project's real clip geometry and colors. No duplicate track
/// views, waveforms, gestures, meters or transport clock. The foreground Tracks
/// area covers this wash, keeping the original interactive grid and clips crisp.
struct DockArrangementBackdrop: View {
    @ObservedObject var scroll: ArrangeScroll
    let tracks: [Track]
    let originY: CGFloat

    var body: some View {
        let map = scroll.map
        let scrollY = CGFloat(scroll.y)
        let tracks = self.tracks
        let followsTrackColor = AppSettings.shared.regionColor == .asTrackColor
        // This wash is sampled only behind stationary docks. It follows scrolling
        // and edits, but never samples the audio/transport timeline.
        Canvas { context, size in
            guard size.width > 0, size.height > 0,
                  map.pointsPerBeat.isFinite, map.pointsPerBeat > 0 else { return }
            let blurRadius: CGFloat = 14
            let bounds = CGRect(origin: .zero, size: size)
            let bleed = bounds.insetBy(dx: -2 * blurRadius, dy: -2 * blurRadius)
            var blurred = context
            blurred.addFilter(.blur(radius: blurRadius))
            blurred.drawLayer { layer in
                var top = originY - scrollY
                var visibleClips = 0
                for track in tracks {
                    let h = CGFloat(track.laneHeight)
                    guard h.isFinite, h > 0 else { continue }
                    let y = top
                    top += h + 2
                    if y > bleed.maxY || visibleClips >= 512 { break }
                    guard y + h >= bleed.minY else { continue }
                    for region in track.regions {
                        guard visibleClips < 512 else { break }
                        let x = map.x(region.startBeats)
                        let w = map.width(region.lengthBeats)
                        guard x.isFinite, w.isFinite, w > 0 else { continue }
                        let rect = CGRect(x: x, y: y + 3, width: w, height: max(1, h - 6)).intersection(bleed)
                        guard !rect.isNull, !rect.isEmpty else { continue }
                        let color = followsTrackColor ? track.color.color : (region.color ?? track.color).color
                        layer.fill(Path(roundedRect: rect, cornerRadius: 5),
                                   with: .color(color.opacity(region.muted ? 0.13 : 0.88)))
                        visibleClips += 1
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Floating windows

/// The approved Smoked Glass material (Option 1), shared by all shell surfaces.
/// Actual overlapping windows sample their surroundings through the native material.
/// Fixed sibling panes share the passive blurred arrangement backdrop instead of
/// each running a separate compositor blur.
/// No blur on controls, no additional clocks/animations, no changes to the audio thread.
struct SmokedGlassSurface<S: Shape>: View {
    let shape: S
    let palette: ColorPalette
    let cover: Double
    var blursBackdrop = true
    /// The HUD is neutral even when the face has a colored accent or palette.
    /// All existing shell call sites keep their palette popover pigment.
    var pigment: Color? = nil

    var body: some View {
        Group {
            if palette.crayon {
                CrayonPlate(shape: shape, fill: pigment ?? palette.popover, strong: palette.strongEdges)
            } else if palette.spatial && !palette.solidGlass {
                ZStack {
                    if blursBackdrop { shape.fill(.thinMaterial) }
                    if let pigment { shape.fill(pigment.opacity(cover)) }
                    else { shape.fill(SpatialLook.smokeRGB(palette).color.opacity(cover)) }
                }
            } else {
                if let pigment { shape.fill(pigment) }
                else { shape.fill(palette.popover) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A floating window is one translucent body in Spatial, never a raised plate. Precision
/// Dark retains its solid panel and window separation; its controls are still flat.
private struct WindowBodyFill: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let corner: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if paletteWatch.crayon {
            CrayonPlate(shape: shape, fill: paletteWatch.popover, strong: paletteWatch.strongEdges)
        } else if paletteWatch.spatial {
            SmokedGlassSurface(shape: shape, palette: paletteWatch, cover: SpatialLook.windowOpacity(paletteWatch))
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
        // The Spatial body already owns its single material and has no cast depth.
        // Precision Dark retains the original shape-layer fill and cached shadow.
        if p.spatial || p.crayon {
            Color.clear
        } else {
            WindowShadeLayer(fill: UIColor(p.popover), corner: corner,
                             shadowOpacity: Float(opacity), shadowRadius: radius, shadowY: y)
        }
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
    /// `.shadow` on the live window). Spatial owns its material in windowBody instead.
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
    /// A knob's value arc: the real saturated color, with no surrounding depth shadow.
    static func arc(_ fill: Color, glow: Bool, ring: CGFloat) -> AnyShapeStyle {
        AnyShapeStyle(fill)
    }

    /// The edge round a knob's cap: the value colour while it turns, else the divider (Spatial:
    /// the glass rim).
    static func capEdge(_ p: ColorPalette, turning: Bool, fill: Color) -> AnyShapeStyle {
        if turning { return AnyShapeStyle(fill) }
        return p.spatial ? AnyShapeStyle(SpatialLook.rim(p)) : AnyShapeStyle(p.divider)
    }
}

/// One smoked-glass body for popovers and fixed docks. Precision Dark and
/// accessibility solid mode keep the existing opaque popover color.
struct MenuGlass: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let blursBackdrop: Bool

    init(blursBackdrop: Bool = true) { self.blursBackdrop = blursBackdrop }

    var body: some View {
        let p = paletteWatch
        SmokedGlassSurface(shape: Rectangle(), palette: p, cover: SpatialLook.menuOpacity(p),
                           blursBackdrop: blursBackdrop)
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
    /// Apply the same native popover backing to shell-owned menus only in Spatial.
    /// Precision Dark keeps its original system presentation and painted content.
    @ViewBuilder func smokedPopover(_ palette: ColorPalette) -> some View {
        if palette.spatial || palette.crayon { menuGlass() } else { self }
    }

    /// Glass rows for a `List` inside a frosted menu (apply to its sections).
    func menuRows() -> some View { modifier(MenuRows()) }
}
