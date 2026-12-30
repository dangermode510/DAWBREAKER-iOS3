// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate control bar's LCD
//
// A backlit liquid-crystal panel set into the bar: a soft recessed bezel, dark glass lit from
// behind (brighter in the middle, like a real backlight), a fine pixel grid, the bezel's shadow
// falling onto the top of the glass and a slanted sheen across the upper part of the glass.
// Numbers are seven-segment digits with every unlit segment faintly visible behind them;
// words (metre, key, the value being changed) are a 5 × 7 dot matrix with its unlit dots
// showing. Lit segments carry a soft halo in their own colour.
//
// The segment colour follows the palette (Studio Black ice blue, Graphite amber, Midnight Blue
// seafoam, Red warm red) and the glass stays dark in every tone (Dark, Grey, White), like the
// waveform screens on the instrument faces. Precision Dark draws the same panel flat: an
// obsidian well with a hairline edge and neon digits, no sheen.
//
// Cost: the glass, grid and sheen are still pictures; they redraw only when the bar's size or
// palette changes. Only the position and song time redraw with the clock (one small Canvas
// each, inside `TransportReader`). Everything here is paint: no layout changes, no touches.
//
// Geometry and glyph tables: UI/AltLCDModel.swift (pure, checked on Linux).

enum AltLCD {
    static func inkRGB(_ p: ColorPalette) -> PaletteRGB {
        PaletteRGB(hex: LCDGlyphs.inkHex(p.id.rawValue))
    }

    /// The colour of a lit segment or dot.
    static func ink(_ p: ColorPalette) -> Color { p.crayon ? p.textPrimary : p.hud ? p.accent : inkRGB(p).color }

    /// Unlit segments and dots: just visible behind the lit ones.
    static func ghost(_ p: ColorPalette) -> Color { ink(p).opacity(p.hud ? 0.05 : 0.075) }

    /// The printed legends on the glass ("BAR BEAT TICK", "BPM").
    static func legend(_ p: ColorPalette) -> Color { ink(p).opacity(0.42) }

    static let legendFont = Font.system(size: 6.5, weight: .bold, design: .monospaced)

    static let corner: CGFloat = 9
    /// The bezel's width around the glass.
    static let bezel: CGFloat = 3
}

// MARK: Glass

/// The bezel and the backlit glass: use as the panel's `.background`.
struct AltLCDGlass: View {
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        let p = paletteWatch
        let glassShape = RoundedRectangle(cornerRadius: AltLCD.corner - AltLCD.bezel, style: .continuous)
        if p.crayon {
            CrayonPlate(shape: RoundedRectangle(cornerRadius: AltLCD.corner), fill: p.well, strong: p.strongEdges)
        } else if p.hud {
            // Precision Dark: a flat obsidian well with a hairline.
            RoundedRectangle(cornerRadius: AltLCD.corner, style: .continuous)
                .fill(p.well)
                .overlay(RoundedRectangle(cornerRadius: AltLCD.corner, style: .continuous).strokeBorder(PrecisionHUD.hairline, lineWidth: 1))
        } else {
            let ink = AltLCD.inkRGB(p)
            ZStack {
                // The recess the panel sits in.
                NeuSurface(style: .inset, fill: Color(red: 0.035, green: 0.035, blue: 0.04), corner: AltLCD.corner, depth: 2)
                // The glass: near black with a breath of the segment colour, brighter where the
                // backlight sits, a pixel grid, and the bezel's shadow at the top.
                glassShape
                    .fill(LinearGradient(colors: [PaletteRGB(hex: 0x07080A).mixed(with: ink, 0.075).color,
                                                  PaletteRGB(hex: 0x020203).mixed(with: ink, 0.03).color],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(EllipticalGradient(colors: [ink.color.opacity(0.14), ink.color.opacity(0.04), .clear],
                                                center: .center, startRadiusFraction: 0, endRadiusFraction: 0.62))
                    .overlay(LCDPixelGrid())
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [Color.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 6)
                    }
                    .clipShape(glassShape)
                    .padding(AltLCD.bezel)
            }
        }
    }
}

/// The glass's pixel grid: fine dark lines between the liquid-crystal cells (one path each way).
private struct LCDPixelGrid: View {
    static let pitch: CGFloat = 1.5

    var body: some View {
        Canvas { ctx, size in
            var rows = Path(), columns = Path()
            var y: CGFloat = 0
            while y < size.height { rows.move(to: CGPoint(x: 0, y: y)); rows.addLine(to: CGPoint(x: size.width, y: y)); y += LCDPixelGrid.pitch }
            var x: CGFloat = 0
            while x < size.width { columns.move(to: CGPoint(x: x, y: 0)); columns.addLine(to: CGPoint(x: x, y: size.height)); x += LCDPixelGrid.pitch }
            ctx.stroke(rows, with: .color(Color.black.opacity(0.22)), lineWidth: 0.4)
            ctx.stroke(columns, with: .color(Color.black.opacity(0.12)), lineWidth: 0.4)
        }
        .allowsHitTesting(false)
    }
}

/// The sheen on the glass: a slanted band of reflected light over the upper part and a thin
/// catchlight along the top edge. Drawn over the digits (that is where a reflection sits);
/// takes no touches. Precision Dark has none.
struct AltLCDGlare: View {
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        if !paletteWatch.hud && !paletteWatch.crayon {
            let glassShape = RoundedRectangle(cornerRadius: AltLCD.corner - AltLCD.bezel, style: .continuous)
            ZStack(alignment: .top) {
                LCDSheen()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                Rectangle().fill(Color.white.opacity(0.16)).frame(height: 0.75).padding(.horizontal, 6)
            }
            .clipShape(glassShape)
            .padding(AltLCD.bezel)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The reflected band: the top of the glass, its lower edge rising to the right.
private struct LCDSheen: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.18))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.46))
        p.closeSubpath()
        return p
    }
}

// MARK: Seven-segment digits

/// Seven-segment digits laid into a fixed template ("888:88:888"): the template's unlit
/// segments always show, so the field never changes size or moves.
struct LCDSegmentText: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    let template: String
    var digitHeight: CGFloat

    static func digitWidth(_ h: CGFloat) -> CGFloat { h * 0.52 }

    /// The field's width for a template at a digit height.
    static func width(_ template: String, digitHeight h: CGFloat) -> CGFloat {
        let lay = LCDGlyphs.layout(LCDGlyphs.cells(template), digitWidth: Double(digitWidth(h)))
        return CGFloat(lay.width) + h * CGFloat(LCDGlyphs.slant)
    }

    var body: some View {
        let h = digitHeight
        let w = LCDSegmentText.digitWidth(h)
        let cells = LCDGlyphs.fit(text, into: template)
        let lay = LCDGlyphs.layout(cells, digitWidth: Double(w))
        let ink = AltLCD.ink(paletteWatch)
        let ghost = AltLCD.ghost(paletteWatch)
        Canvas { ctx, _ in
            var lit = Path(), dim = Path()
            let t = Double(h) * 0.135
            func lean(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: x + (Double(h) - y) * LCDGlyphs.slant, y: y)
            }
            func dot(_ x: Double, _ y: Double, _ on: Bool) {
                // A square dot centred on (x, y), leaning with the digits.
                let s = t * 1.05
                let c = lean(x, y)
                let r = CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
                if on { lit.addRoundedRect(in: r, cornerSize: CGSize(width: s * 0.3, height: s * 0.3)) }
                else { dim.addRoundedRect(in: r, cornerSize: CGSize(width: s * 0.3, height: s * 0.3)) }
            }
            for (k, cell) in cells.enumerated() {
                let x0 = lay.xs[k]
                switch cell {
                case .digit(let bits, let point):
                    for s in 0..<7 {
                        let seg = UInt8(1 << s)
                        let pts = LCDGlyphs.segmentPoints(seg, w: Double(w), h: Double(h), t: t)
                        guard let first = pts.first else { continue }
                        var poly = Path()
                        poly.move(to: lean(x0 + first.0, first.1))
                        for q in pts.dropFirst() { poly.addLine(to: lean(x0 + q.0, q.1)) }
                        poly.closeSubpath()
                        if bits & seg != 0 { lit.addPath(poly) } else { dim.addPath(poly) }
                    }
                    // The decimal point sits in the gap after the digit, on the baseline.
                    dot(x0 + Double(w) + Double(w) * LCDGlyphs.spacing * 0.5, Double(h) - t * 0.55, point)
                case .colon(let on):
                    let cx = x0 + Double(w) * LCDGlyphs.colonWidth * 0.5
                    dot(cx, Double(h) * 0.36, on)
                    dot(cx, Double(h) * 0.80, on)
                }
            }
            ctx.fill(dim, with: .color(ghost))
            // The halo: the lit segments' own colour bleeding into the glass, then the segments.
            if paletteWatch.crayon {
                ctx.stroke(lit, with: .color(ink.opacity(0.35)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 1, 3]))
            } else {
                ctx.stroke(lit, with: .color(ink.opacity(0.10)), lineWidth: 3.2)
                ctx.stroke(lit, with: .color(ink.opacity(0.22)), lineWidth: 1.4)
            }
            ctx.fill(lit, with: .color(ink))
        }
        .frame(width: LCDSegmentText.width(template, digitHeight: h), height: h)
        .accessibilityHidden(true)
    }
}

// MARK: Dot matrix

/// Words on the LCD as a 5 × 7 dot matrix, centred in a slot `columns` characters wide (every
/// character cell shows its unlit dots).
struct LCDMatrixText: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var columns: Int
    var pitch: CGFloat = 1.45

    static func width(columns: Int, pitch: CGFloat) -> CGFloat { CGFloat(LCDGlyphs.matrixColumns(columns)) * pitch }

    var body: some View {
        let chars = Array(LCDGlyphs.matrixText(text).prefix(columns))
        let lead = (columns - chars.count) / 2
        let ink = AltLCD.ink(paletteWatch)
        let ghost = AltLCD.ghost(paletteWatch)
        let pitch = self.pitch
        let columns = self.columns
        Canvas { ctx, _ in
            var lit = Path(), dim = Path()
            let s = pitch * 0.8
            for cell in 0..<columns {
                let k = cell - lead
                let rows = k >= 0 && k < chars.count ? LCDGlyphs.dots(chars[k]) : [UInt8](repeating: 0, count: 7)
                for row in 0..<7 {
                    for col in 0..<5 {
                        let r = CGRect(x: CGFloat(cell * 6 + col) * pitch, y: CGFloat(row) * pitch, width: s, height: s)
                        if rows[row] & UInt8(1 << (4 - col)) != 0 { lit.addRect(r) } else { dim.addRect(r) }
                    }
                }
            }
            ctx.fill(dim, with: .color(ghost))
            if !paletteWatch.crayon { ctx.stroke(lit, with: .color(ink.opacity(0.18)), lineWidth: pitch * 0.7) }
            ctx.fill(lit, with: .color(ink))
        }
        .frame(width: LCDMatrixText.width(columns: columns, pitch: pitch), height: pitch * 7)
        .accessibilityLabel(text)
    }
}

// MARK: The value being changed

/// The LCD's contents normally; while a value changes (pan, volume, a knob) the whole panel
/// shows that value in the dot matrix, centred, then the position and the rest come back. The
/// panel keeps its size, so nothing in the bar moves. `keepsPosition`: the value has a slot of
/// its own (Precision Dark's HUD slot), so the display never swaps.
struct LCDReadoutSwap<Content: View>: View {
    @ObservedObject var readout: ReadoutLive
    var keepsPosition = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let showing = readout.title != nil && !keepsPosition
        content()
            .opacity(showing ? 0 : 1)
            .allowsHitTesting(!showing)
            .overlay {
                if showing {
                    GeometryReader { g in
                        let pitch: CGFloat = 2.1
                        let cols = max(4, Int((g.size.width + pitch) / (6 * pitch)))
                        LCDMatrixText(text: readout.value, columns: cols, pitch: pitch)
                            .frame(width: g.size.width, height: g.size.height)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityLabel("\(readout.title ?? "") \(readout.value)")
                }
            }
            .animation(.easeOut(duration: 0.12), value: readout.title)
    }
}

/// The thin rule between two fields of the LCD, printed on the glass.
struct LCDRule: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        Rectangle().fill(AltLCD.ink(paletteWatch).opacity(0.16))
            .frame(width: 1, height: 30)
            .padding(.horizontal, CGFloat((AltBarFit.lcdRule - 1) / 2))
    }
}

/// A printed legend over a field ("BAR  BEAT  TICK").
struct LCDLegend: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var body: some View {
        Text(text).font(AltLCD.legendFont).kerning(1.2)
            .foregroundStyle(AltLCD.legend(paletteWatch))
            .lineLimit(1).fixedSize()
            .accessibilityHidden(true)
    }
}
