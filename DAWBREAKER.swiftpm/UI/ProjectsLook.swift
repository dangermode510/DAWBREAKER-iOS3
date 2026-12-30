// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Projects page's look
//
// The page's colour roles (`DeckLook`), its keys, its drop-down and its wordmark, and the small
// reel mark on each tape card and the New Tape key. The page only opens, makes, renames, dubs and
// deletes projects (UI/ProjectsView.swift); nothing on it plays or animates.

/// The small reel mark on each tape card and the New Tape key: a disc with three holes.
struct AltReelGlyph: View {
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            for k in 0..<3 {
                let a = -Double.pi / 2 + Double(k) * 2 * .pi / 3
                let h = CGPoint(x: c.x + r * 0.52 * CGFloat(cos(a)), y: c.y + r * 0.52 * CGFloat(sin(a)))
                disc.addEllipse(in: CGRect(x: h.x - r * 0.27, y: h.y - r * 0.27, width: r * 0.54, height: r * 0.54))
            }
            disc.addEllipse(in: CGRect(x: c.x - r * 0.16, y: c.y - r * 0.16, width: r * 0.32, height: r * 0.32))
            ctx.fill(disc, with: .color(color.opacity(0.85)), style: FillStyle(eoFill: true))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r + 1, y: c.y - r + 1, width: 2 * r - 2, height: 2 * r - 2)), with: .color(color), lineWidth: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.07, y: c.y - r * 0.07, width: r * 0.14, height: r * 0.14)), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Flat Spatial deck

// The deck follows the same palette and backdrop as the workstation, including
// Precision Dark and accessibility contrast. Frost is a single translucent fill,
// never a beveled gradient or a live backdrop blur.
enum DeckLook {
    private static var p: ColorPalette { ColorPalette.current }
    private static var glass: Bool { p.spatial && !p.solidGlass }
    private static func cover(_ color: Color, _ opacity: Double) -> Color {
        color.opacity(glass ? opacity : 1)
    }

    static var header: Color { cover(p.panel, SpatialLook.paneOpacity(p)) }
    static var toolbar: Color { header }
    static var listColumn: Color { cover(p.canvas, glass ? 0.36 : 1) }
    static var panel: Color { cover(p.popover, SpatialLook.contextMenuOpacity(p)) }
    static var raised: Color { cover(p.popover, SpatialLook.paneOpacity(p)) }
    static var selectedCard: Color { cover(p.popoverRGB.mixed(with: p.accentRGB, 0.13).color, 0.90) }
    static var field: Color { cover(p.well, 0.62) }
    static var control: Color { cover(p.control, SpatialLook.paneOpacity(p)) }
    static var divider: Color { p.textPrimary.opacity(p.strongEdges ? 0.48 : 0.14) }
    static var separator: Color { p.textPrimary.opacity(p.strongEdges ? 0.48 : 0.18) }
    static var text: Color { p.textPrimary }
    static var textDim: Color { p.textSecondary }
    static var accent: Color { p.accent }
    static var accentInk: Color { p.accentInk }
    static var modalScrim: Color { p.backdrop.opacity(glass ? 0.55 : 1) }
}

/// A flat rounded key in the deck's colours: the control fill, or lit in `tint` (blue by default).
struct DeckKeyFace<Label: View>: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    var lit = false
    var tint: Color? = nil
    var width: CGFloat? = nil
    var height: CGFloat = 40
    var whiteInk = true
    let label: Label

    init(lit: Bool = false, tint: Color? = nil, width: CGFloat? = nil, height: CGFloat = 40, whiteInk: Bool = true,
         @ViewBuilder label: () -> Label) {
        self.lit = lit; self.tint = tint; self.width = width; self.height = height; self.whiteInk = whiteInk; self.label = label()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        label
            .foregroundStyle(lit && whiteInk ? (tint == nil ? DeckLook.accentInk : Color.white) : DeckLook.text)
            .padding(.horizontal, width == nil ? 14 : 0)
            .frame(width: width, height: height)
            .background {
                if deckPalette.crayon { CrayonPlate(shape: shape, fill: lit ? (tint ?? DeckLook.accent) : DeckLook.control, wax: lit, strong: deckPalette.strongEdges) }
                else { shape.fill(lit ? (tint ?? DeckLook.accent) : DeckLook.control) }
            }
            .overlay(shape.strokeBorder(lit ? Color.clear : DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
            .contentShape(shape)
    }
}

/// An SF Symbol key in the deck's colours.
struct DeckIconKey: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    let icon: String
    var lit = false
    var tint: Color? = nil
    var width: CGFloat = 44
    var height: CGFloat = 40
    var iconSize: CGFloat = 17
    var whiteInk = true
    var name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DeckKeyFace(lit: lit, tint: tint, width: width, height: height, whiteInk: whiteInk) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }
}

/// A dropdown's face in the deck's colours ("Recent ⌄").
struct DeckDropdownFace: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    let text: String
    var width: CGFloat? = 150
    var height: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(DeckLook.text)
                .lineLimit(width == nil ? nil : 1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(DeckLook.text)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(width: width)
        .frame(maxWidth: width ?? .infinity, minHeight: height)
        .background(shape.fill(DeckLook.control))
        .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle())
    }
}

/// // DAWBREAKER in the deck's colours.
struct DeckWordmark: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    var size: CGFloat = 24
    var body: some View {
        HStack(spacing: 8) {
            Text("//").font(.system(size: size, weight: .black)).italic().foregroundStyle(AltShell.brandOrange)
            Text("DAWBREAKER").font(.system(size: size, weight: .heavy)).foregroundStyle(DeckLook.text).lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("DAWBREAKER")
    }
}
