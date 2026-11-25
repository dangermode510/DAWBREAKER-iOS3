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

// MARK: - The page's look (the tape-deck mockup, in the colour palette)
//
// 2026-11-17: the Projects page follows the colour palette and tone like the rest of the app
// (it was fixed to the mockup's charcoal and blue from 2026-11-06). Studio Black in the Dark
// tone keeps the exact mockup colours; every other palette and tone maps the same roles onto
// its own canvas, panel, popover, control, well, text and accent. The layout never changes. Views that read these carry @PaletteWatch so they recolour.

enum DeckLook {
    private static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
    private static var p: ColorPalette { ColorPalette.current }
    /// Studio Black, Dark tone, not Precision Dark: the mockup's own sampled colours.
    static var isMockup: Bool { p.id == .studioBlack && p.tone == .dark && !p.hud }
    private static func pick(_ mockup: UInt32, _ role: PaletteRGB) -> Color { isMockup ? hex(mockup) : role.color }
    /// Light tones lighten toward white and shade toward black the other way round.
    private static func lift(_ c: PaletteRGB, _ t: Double) -> PaletteRGB { p.isLight ? c.darker(t * 0.6) : c.lighter(t) }

    static var header: Color { pick(0x101012, p.canvasRGB) }
    static var toolbar: Color { pick(0x1C1D20, p.panelRGB) }
    static var canvas: Color { pick(0x1B1B1D, p.panelRGB) }          // the deck column
    static var listColumn: Color { pick(0x141317, p.canvasRGB.mixed(with: p.panelRGB, 0.35)) }
    static var bar: Color { pick(0x1E1E21, p.panelRGB) }             // bottom bar
    static var panel: Color { pick(0x1B1B1D, p.panelRGB) }
    static var raised: Color { pick(0x242426, p.popoverRGB) }        // tape cards
    static var selectedCard: Color { pick(0x272C36, p.popoverRGB.mixed(with: p.accentRGB, 0.10)) }
    static var deckTop: Color { pick(0x2F3032, lift(p.controlRGB, 0.04)) }       // the project facts box, top to bottom
    static var deckBottom: Color { pick(0x1F2022, p.panelRGB) }
    static var field: Color { pick(0x202124, p.wellRGB) }             // search box
    static var control: Color { pick(0x303032, p.controlRGB) }
    static var controlTop: Color { pick(0x3A3A3D, lift(p.controlRGB, 0.06)) }
    static var controlBottom: Color { pick(0x2B2B2E, p.controlRGB.darker(0.06)) }
    static var well: Color { pick(0x0A0B0C, p.wellRGB) }
    static var divider: Color { isMockup ? Color.black.opacity(0.55) : p.divider }
    static var separator: Color { pick(0x2E2F32, p.panelRGB.mixed(with: p.textPrimaryRGB, 0.12)) }
    static var text: Color { pick(0xF3F4F6, p.textPrimaryRGB) }
    static var textDim: Color { pick(0xB6BAC3, p.textSecondaryRGB) }
    static var accent: Color { pick(0x2E9EF1, p.accentRGB) }        // selected tape outline
    /// Letters on an accent fill (OPEN PROJECT, a lit key): white on the mockup's blue, else
    /// the palette's ink for its accent.
    static var accentInk: Color { isMockup ? .white : p.accentInk }
    static var openTop: Color { pick(0x279BFB, p.accentRGB.lighter(0.06)) }      // OPEN PROJECT
    static var openBottom: Color { pick(0x1B8BFA, p.accentRGB) }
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
            .background(shape.fill(lit ? AnyShapeStyle(tint ?? DeckLook.accent)
                                       : AnyShapeStyle(LinearGradient(colors: [DeckLook.controlTop, DeckLook.controlBottom], startPoint: .top, endPoint: .bottom))))
            .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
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
    var width: CGFloat = 150
    var height: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        HStack(spacing: 8) {
            Text(text).font(.system(size: 17, weight: .medium)).foregroundStyle(DeckLook.text).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(DeckLook.text)
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: height)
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
            Text("DAWBREAKER").font(.system(size: size, weight: .heavy)).foregroundStyle(DeckLook.text).lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("DAWBREAKER")
    }
}
