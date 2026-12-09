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

    // Independent stock materials: do not inherit the old soft-panel RGB values.
    static func tone(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }

    static func rim(_ p: ColorPalette, emphasized: Bool = false) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(p.isLight ? 0.96 : (emphasized ? 0.72 : 0.47)),
                Color.white.opacity(p.isLight ? 0.50 : 0.21),
                Color.black.opacity(p.isLight ? 0.19 : 0.24),
                Color.white.opacity(p.isLight ? 0.64 : 0.16)
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

/// The stock face's enclosing background. It is drawn once for the face, not
/// under each individual control. Never sample, blur or re-render the DAW beneath.
struct StockHybridBackdrop: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.spatialFX) private var spatialFX
    let accent: Color

    @ViewBuilder var body: some View {
        if spatialFX { spatial } else { hybrid }
    }

    /// Smoked glass over a steel-blue field (UI/SpatialFX.swift).
    private var spatial: some View {
        Rectangle()
            .fill(LinearGradient(colors: [StockHybrid.tone(0x353D47), StockHybrid.tone(0x22282F), StockHybrid.tone(0x14181D)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(Rectangle().fill(RadialGradient(colors: [StockHybrid.tone(0x8FA6BC).opacity(0.22), Color.clear],
                                                     center: .topLeading, startRadius: 0, endRadius: 700)))
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.28)).frame(height: 1) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var hybrid: some View {
        Rectangle()
            .fill(LinearGradient(
                colors: palette.isLight
                    ? [StockHybrid.tone(0xE6EAF0), StockHybrid.tone(0xB9C2CF), StockHybrid.tone(0xD9DFE6)]
                    : [StockHybrid.tone(0x292E35), StockHybrid.tone(0x15191F), StockHybrid.tone(0x0B0E12)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay {
                Rectangle().fill(RadialGradient(
                    colors: [accent.opacity(palette.isLight ? 0.035 : 0.09), Color.clear],
                    center: .topLeading, startRadius: 0, endRadius: 520))
                .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                Rectangle().fill(
                    LinearGradient(colors: [accent.opacity(0.27), Color.white.opacity(0.12), Color.clear],
                                   startPoint: .leading, endPoint: .trailing)
                ).frame(height: 1)
                .allowsHitTesting(false)
            }
            .allowsHitTesting(false)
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
    @Environment(\.spatialFX) private var spatialFX

    @ViewBuilder var body: some View {
        if spatialFX { spatial } else { hybrid }
    }

    /// A smoked pane (or a pressed-in well), lit along its top edge.
    private var spatial: some View {
        let shape = RoundedRectangle(cornerRadius: min(corner, inset ? 8 : 11), style: .continuous)
        let tones: [Color] = inset
            ? [Color.black.opacity(0.55), Color.black.opacity(0.35)]
            : [Color.white.opacity(0.13), Color.white.opacity(0.045)]
        return shape
            .fill(LinearGradient(colors: tones, startPoint: .top, endPoint: .bottom))
            .overlay { if selected { shape.fill(accent.opacity(0.3)) } }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: inset ? [Color.black.opacity(0.7), Color.white.opacity(0.14)]
                                                                : [Color.white.opacity(0.32), Color.white.opacity(0.07)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay { if selected { shape.strokeBorder(accent.opacity(0.85), lineWidth: 1.2) } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var hybrid: some View {
        let shape = RoundedRectangle(cornerRadius: min(corner, inset ? 7 : 9), style: .continuous)
        let tones: [Color] = palette.isLight
            ? (inset
               ? [StockHybrid.tone(0xBFC9D5), StockHybrid.tone(0xE1E7ED)]
               : [StockHybrid.tone(0xF4F7FA), StockHybrid.tone(0xD0D9E3), StockHybrid.tone(0xE2E8EF)])
            : (inset
               ? [StockHybrid.tone(0x0B0E13), StockHybrid.tone(0x131920)]
               : [StockHybrid.tone(0x383E46), StockHybrid.tone(0x242930), StockHybrid.tone(0x171B21)])
        return shape
            .fill(LinearGradient(colors: tones, startPoint: .top, endPoint: .bottom))
            .overlay {
                // A single optical reflection, not a soft raised pillow.
                shape.fill(LinearGradient(colors: [Color.white.opacity(inset ? 0.015 : 0.09),
                                                    Color.clear, Color.clear],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(selected ? accent.opacity(0.85) : Color.white.opacity(0.02),
                                   lineWidth: selected ? 1.25 : 0.5)
            }
            .overlay {
                shape.strokeBorder(StockHybrid.rim(palette, emphasized: selected), lineWidth: 1)
            }
            .overlay(alignment: .top) {
                if selected {
                    shape.fill(accent.opacity(0.075)).allowsHitTesting(false)
                }
            }
            .allowsHitTesting(false)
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
                StockHybrid.tone(0x080D13),
                StockHybrid.tone(0x121920),
                StockHybrid.tone(0x070A0E)
            ], startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.fill(RadialGradient(
                    colors: [accent.opacity(Double(min(max(glow, 0), 1)) * 0.20), Color.clear],
                    center: .center, startRadius: 5, endRadius: 380
                ))
            }
            .overlay {
                shape.strokeBorder(StockHybrid.rim(palette), lineWidth: 0.9)
            }
            .allowsHitTesting(false)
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
                    StockHybrid.tone(0xD6E0EB), StockHybrid.tone(0x647486),
                    StockHybrid.tone(0x263442), StockHybrid.tone(0x101923),
                    StockHybrid.tone(0xA5B5C7), StockHybrid.tone(0x46586A),
                    StockHybrid.tone(0xD6E0EB)
                ],
                center: .center
            ))
            .overlay {
                Circle()
                    .fill(LinearGradient(
                        colors: palette.isLight
                            ? [StockHybrid.tone(0xF1F5F8), StockHybrid.tone(0xCCD5DE), StockHybrid.tone(0xB8C4D1)]
                            : [StockHybrid.tone(0x31363D), StockHybrid.tone(0x191E24), StockHybrid.tone(0x0C1015)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .padding(3)
            }
            .overlay {
                Circle()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.15), Color.clear, Color.black.opacity(0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .padding(4)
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
            .allowsHitTesting(false)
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
