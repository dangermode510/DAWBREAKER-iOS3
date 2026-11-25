// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Danger Audio stock plug-ins: hybrid Spatial × tactile metal
//
// Shared by the stock Audio FX, instruments and MIDI FX. The deliberate boundary
// is the stock-face roots, NOT the global NeuSurface kit: the separate BreaKing,
// MS26 and 500-series hardware artwork is never changed by these materials.
//
// Design: quiet smoked-glass panes, precise edge reflections, satin-dark metal
// caps, real parameter arcs and telemetry. No thick raised pillows, live blur,
// per-frame shader, timer, or user interaction lives in this file. All drawing
// uses cheap static shape gradients and palette roles, so knob drags keep pace.

enum StockHybrid {
    static let plateCorner: CGFloat = 12
    static let keyCorner: CGFloat = 7

    static func rim(_ p: ColorPalette, emphasized: Bool = false) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(p.isLight ? 0.57 : (emphasized ? 0.51 : 0.31)),
                Color.white.opacity(0.14),
                Color.white.opacity(0.045),
                Color.white.opacity(p.isLight ? 0.34 : 0.18)
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

/// The stock face's enclosing background. It is drawn once for the face, not
/// under each individual control. Never sample, blur or re-render the DAW beneath.
struct StockHybridBackdrop: View {
    @PaletteWatch() private var palette: ColorPalette
    let accent: Color

    var body: some View {
        Rectangle()
            .fill(LinearGradient(
                colors: [palette.panel, palette.canvas, palette.panel],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay(alignment: .top) {
                Rectangle().fill(
                    LinearGradient(colors: [accent.opacity(0.27), Color.white.opacity(0.12), Color.clear],
                                   startPoint: .leading, endPoint: .trailing)
                ).frame(height: 1)
                .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }
}

/// Thin, lightly floating glass or pressed-in glass. Not a global shell skin:
/// the analog equipment faces need their own materials and remain unchanged.
struct StockHybridSurface: View {
    @PaletteWatch() private var palette: ColorPalette
    var fill: Color
    var corner: CGFloat = StockHybrid.plateCorner
    var inset = false
    var selected = false
    var accent: Color = .clear

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        shape
            .fill(
                LinearGradient(
                    colors: inset
                        ? [palette.well, fill, palette.well.opacity(0.94)]
                        : [fill.opacity(palette.solidGlass ? 1 : 0.96),
                           palette.control.opacity(0.22),
                           fill.opacity(palette.solidGlass ? 1 : 0.90)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .shadow(.drop(color: Color.black.opacity(inset ? 0.16 : 0.23),
                              radius: inset ? 1 : 5, x: 0, y: inset ? 1 : 3))
            )
            .overlay {
                shape.strokeBorder(selected ? accent.opacity(0.85) : Color.white.opacity(0.02),
                                   lineWidth: selected ? 1.25 : 0.5)
            }
            .overlay {
                shape.strokeBorder(StockHybrid.rim(palette, emphasized: selected), lineWidth: 0.8)
            }
            .overlay(alignment: .top) {
                if selected {
                    shape.fill(accent.opacity(0.075)).allowsHitTesting(false)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A dark-glass instrument display, not a soft inset well. All graphs and meters
/// inside it still come from the existing DSP-driven FaceScreen content.
struct StockHybridScreenSurface: View {
    @PaletteWatch() private var palette: ColorPalette
    let accent: Color
    let corner: CGFloat
    let glow: Float

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        shape
            .fill(LinearGradient(colors: [
                palette.well,
                palette.canvas.opacity(0.98),
                palette.well
            ], startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.fill(RadialGradient(
                    colors: [accent.opacity(Double(min(max(glow, 0), 1)) * 0.13), Color.clear],
                    center: .center, startRadius: 5, endRadius: 380
                ))
            }
            .overlay {
                shape.strokeBorder(StockHybrid.rim(palette), lineWidth: 0.9)
            }
            .accessibilityHidden(true)
    }
}

/// Tactile, restrained anodized-metal knob cap like the approved hybrid reference.
/// Keep the original KnobTurn's 270-degree drag arc and every control's range.
struct StockHybridDialCap: View {
    @PaletteWatch() private var palette: ColorPalette
    let active: Bool
    let accent: Color

    var body: some View {
        Circle()
            .fill(AngularGradient(
                colors: [
                    Color.white.opacity(0.76), palette.control,
                    Color.white.opacity(0.17), palette.well,
                    Color.white.opacity(0.55), palette.control,
                    Color.white.opacity(0.76)
                ],
                center: .center
            ))
            .overlay {
                Circle()
                    .fill(LinearGradient(
                        colors: [palette.control, palette.well, palette.control],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .padding(3)
            }
            .overlay {
                Circle()
                    .strokeBorder(LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.05),
                                 Color.white.opacity(0.22)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ), lineWidth: 0.8)
                    .padding(4)
            }
            .overlay {
                Circle().strokeBorder(active ? accent.opacity(0.95) :
                                       Color.white.opacity(0.19),
                                       lineWidth: active ? 1.35 : 0.65)
            }
            .accessibilityHidden(true)
    }
}

extension View {
    func stockHybridPlate(_ fill: Color, corner: CGFloat = StockHybrid.plateCorner) -> some View {
        background(StockHybridSurface(fill: fill, corner: corner))
    }

    func stockHybridWell(_ fill: Color, corner: CGFloat = StockHybrid.plateCorner) -> some View {
        background(StockHybridSurface(fill: fill, corner: corner, inset: true))
    }

    func stockHybridKey(on: Bool, accent: Color, fill: Color,
                        corner: CGFloat = StockHybrid.keyCorner) -> some View {
        background(StockHybridSurface(fill: on ? fill.opacity(0.86) : fill,
                                      corner: corner, selected: on, accent: accent))
    }
}
