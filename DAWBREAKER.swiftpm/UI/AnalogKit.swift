// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Analog kit (the handoff's shared components)
//
// Satin platinum strips, graphite frames, corner fasteners, ivory fader caps, colour-coded
// rotary caps, dark-glass readouts, square metal wells and illuminated keys — the pieces the
// eight workspace mockups are built from. Upper-left light, lower-right contact shadow on all.

enum Analog {
    // Strip plates and frames: semantic roles from the colour palette (UI/Palette.swift).
    // The strips were satin platinum; in every palette they are now the raised panel role
    // (charcoal in Studio Black), with primary text as the engraving.
    static var platinumTop: Color { ColorPalette.current.panelRaised }
    static var platinumBottom: Color { ColorPalette.current.panel }
    static var graphite: Color { ColorPalette.current.panel }
    static var graphiteDeep: Color { ColorPalette.current.canvas }
    static var navyGlass: Color { ColorPalette.current.well }
    static let lcdCyan = Color(red: 0.55, green: 0.85, blue: 1.0)
    static var engraving: Color { ColorPalette.current.textPrimary }
    // Signal / type colours
    static let audioBlue = Color(red: 0.12, green: 0.42, blue: 0.95)
    static let midiGreen = Color(red: 0.16, green: 0.68, blue: 0.28)
    static let vocalAmber = Color(red: 0.95, green: 0.58, blue: 0.12)
    static let playGreen = Color(red: 0.20, green: 0.75, blue: 0.30)
    static let recordRed = Color(red: 0.90, green: 0.15, blue: 0.12)
    // Control coding (E-series)
    static let hf = Color(red: 0.86, green: 0.12, blue: 0.12)
    static let hmf = Color(red: 0.14, green: 0.62, blue: 0.24)
    static let lmf = Color(red: 0.16, green: 0.42, blue: 0.86)
    static let lf = Color(red: 0.80, green: 0.36, blue: 0.10)
    static let cream = Color(red: 0.92, green: 0.89, blue: 0.80)
    static let aux = Color(red: 0.18, green: 0.45, blue: 0.90)
}

/// A satin platinum plate with fine grain, bevel and a screw in each corner.
struct DAWPlatinumPlate: View {
    var screws = true
    var corner: CGFloat = 3
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        ZStack {
            // Matte: a flat raised-panel fill, one restrained upper-left highlight on the edge.
            RoundedRectangle(cornerRadius: corner).fill(LinearGradient(colors: [palette.panelRaised, palette.panel], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: corner).strokeBorder(LinearGradient(colors: [palette.highlight, .black.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            if screws {
                VStack { HStack { ScrewHead(); Spacer(); ScrewHead() }; Spacer(); HStack { ScrewHead(); Spacer(); ScrewHead() } }.padding(3)
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 1.5, x: 1, y: 1.5)
    }
}

/// Graphite frame panel (dark rails, docks, toolbar) with screws.
struct GraphitePanel: View {
    var screws = true
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        ZStack {
            LinearGradient(colors: [palette.barTop, palette.barBottom], startPoint: .top, endPoint: .bottom)
            VStack { Rectangle().fill(.white.opacity(0.08)).frame(height: 1); Spacer(); Rectangle().fill(.black.opacity(0.8)).frame(height: 1) }
            if screws { VStack { HStack { ScrewHead(); Spacer(); ScrewHead() }; Spacer(); HStack { ScrewHead(); Spacer(); ScrewHead() } }.padding(4) }
        }
    }
}

/// A square dark metal well with a white symbol (bottom view bar, local toolbars).
struct MetalWell: View {
    let icon: String
    var lit = false
    var size: CGFloat = 54
    /// Lit colour; nil = the palette accent (these wells are navigation).
    var tint: Color? = nil
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        let tint = self.tint ?? palette.accent
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(palette.well)
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(colors: lit ? [tint.opacity(0.95), tint.opacity(0.78)] : [palette.controlTop, palette.controlBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(3)
            RoundedRectangle(cornerRadius: 3).strokeBorder(LinearGradient(colors: [palette.highlight, .black.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1).padding(3)
            Image(systemName: icon).font(.system(size: size * 0.4, weight: .regular))
                .foregroundStyle(lit ? palette.accentInk : palette.textPrimary)
        }
        .frame(width: size, height: size * 0.82)
        .shadow(color: .black.opacity(0.6), radius: 1.5, x: 1, y: 1.5)
    }
}

/// Small illuminated square key: M / S / R / IN.
struct IlluminatedKey: View {
    let title: String
    let lit: Bool
    var litColor: Color = Analog.vocalAmber
    var width: CGFloat = 30
    var height: CGFloat = 26
    /// Kept for call sites; both now use the palette's control role (strips are no longer pale).
    var dark = true
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(colors: lit ? [litColor, litColor.opacity(0.8)] : [palette.controlTop, palette.controlBottom],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 3).strokeBorder(LinearGradient(colors: [palette.highlight, Color.black.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            Text(title).font(.system(size: height * 0.5, weight: .semibold))
                .foregroundStyle(lit ? .white : palette.textPrimary)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.45), radius: 1, x: 0.5, y: 1)
    }
}

/// A coloured rotary cap with pointer and dark skirt (EQ bands, pan, aux).
struct ColorKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var value: Double        // 0…1
    let color: Color
    var size: CGFloat = 30
    var bipolar = true
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    var defaultValue: Double = 0.5
    @State private var start: Double? = nil

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.75)).frame(width: size * 1.12, height: size * 1.12)
            Circle().fill(RadialGradient(colors: [color.opacity(1).lighter(0.35), color, color.darker(0.45)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.6))
                .frame(width: size, height: size)
            Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1).frame(width: size, height: size)
            Capsule().fill(Color.white.opacity(0.95)).frame(width: max(2, size * 0.08), height: size * 0.36).offset(y: -size * 0.24)
                .rotationEffect(.degrees(-135 + value * 270))
        }
        .frame(width: size * 1.15, height: size * 1.15)
        .shadow(color: .black.opacity(0.5), radius: 1.5, x: 1, y: 1.5)
        .contentShape(Rectangle().inset(by: -8))
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { g in
                if start == nil { start = value; onBegin() }
                value = min(1, max(0, (start ?? 0) - Double(g.translation.height) / 180))
            }
            .onEnded { _ in start = nil; onEnd() })
        .onTapGesture(count: 2) { onBegin(); value = defaultValue; onEnd() }
    }
}

/// Ribbed ivory fader cap.
struct IvoryCap: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var width: CGFloat = 26
    var height: CGFloat = 40
    var horizontal = false
    var body: some View {
        ZStack {
            // A raised cap in the palette's control role: upper-left highlight, short lower-right
            // shadow, and one bright index line so the fader position reads at a glance.
            RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [paletteWatch.controlTop, paletteWatch.controlBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            if horizontal {
                Rectangle().fill(paletteWatch.textPrimary).frame(width: 2).padding(.vertical, 4)
            } else {
                Rectangle().fill(paletteWatch.textPrimary).frame(height: 2).padding(.horizontal, 4)
            }
            RoundedRectangle(cornerRadius: 3).strokeBorder(LinearGradient(colors: [paletteWatch.highlight, Color.black.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.55), radius: 2, x: 1, y: 2)
    }
}

/// Vertical LED meter (green → yellow → red) driven by a dB value.
struct LEDBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let decibels: Double
    var segments = 14
    var width: CGFloat = 8
    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 1.5) {
                ForEach(0..<segments, id: \.self) { i in
                    let top = segments - 1 - i
                    let threshold = -48 + Double(top) * (54.0 / Double(segments - 1))
                    let color: Color = threshold > -3 ? Analog.recordRed : (threshold > -12 ? Color(red: 0.95, green: 0.82, blue: 0.2) : Color(red: 0.25, green: 0.85, blue: 0.3))
                    Rectangle().fill(decibels >= threshold ? color : color.opacity(0.12))
                        .frame(height: max(1, (geo.size.height - CGFloat(segments - 1) * 1.5) / CGFloat(segments)))
                }
            }
        }
        .frame(width: width)
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 2).fill(paletteWatch.well))
    }
}

/// Dark recessed value window.
struct ValueWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var width: CGFloat = 46
    var color: Color = Analog.cream
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(color)
            .frame(width: width, height: 18)
            .background(RoundedRectangle(cornerRadius: 2).fill(paletteWatch.well))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.white.opacity(0.08)))
    }
}

extension Color {
    func lighter(_ amount: Double) -> Color {
        let ui = UIColor(self); var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r + (1 - r) * amount), green: Double(g + (1 - g) * amount), blue: Double(b + (1 - b) * amount))
    }
    func darker(_ amount: Double) -> Color {
        let ui = UIColor(self); var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r * (1 - amount)), green: Double(g * (1 - amount)), blue: Double(b * (1 - amount)))
    }
}

// MARK: - Track colours (restored: lost when the Tracks Area was rebuilt)

extension TrackColor {
    var color: Color {
        switch self {
        case .amber: return Analog.vocalAmber
        case .blue: return Analog.audioBlue
        case .green: return Analog.midiGreen
        case .red: return Hardware.capRed
        case .violet: return Color(red: 0.55, green: 0.38, blue: 0.75)
        case .teal: return Color(red: 0.20, green: 0.60, blue: 0.62)
        case .orange: return Color(red: 0.85, green: 0.45, blue: 0.18)
        case .grey: return Hardware.textSecondary
        }
    }
}

// MARK: - Snap menu (FL-style list, shared by the arrangement and the piano roll)

struct SnapMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var selection: SnapValue
    let includeMain: Bool

    var body: some View {
        if includeMain { item(.main) }
        Section { ForEach(SnapValue.adaptive) { item($0) } }
        Section("Steps") { ForEach(SnapValue.steps) { item($0) } }
        Section("Beats") { ForEach(SnapValue.beats) { item($0) } }
        Section("Bars") { ForEach(SnapValue.bars) { item($0) } }
    }

    private func item(_ v: SnapValue) -> some View {
        Button {
            selection = v
        } label: {
            if selection == v {
                Label(v.noteValue.map { "\(v.label)  (\($0))" } ?? v.label, systemImage: "checkmark")
            } else {
                Text(v.noteValue.map { "\(v.label)  (\($0))" } ?? v.label)
            }
        }
    }
}


// MARK: - Pan readout (Logic's scale: −64 … +63, shown as L / C / R)

enum PanReadout {
    /// `pan` −1 … 1 → "L64" … "C" … "R63".
    static func text(_ pan: Double) -> String {
        let v = Int((max(-1, min(1, pan)) * 64).rounded())
        if v == 0 { return "C" }
        return v < 0 ? "L\(min(64, -v))" : "R\(min(63, v))"
    }

    /// The control bar's pan value (Logic): −64 … 0 … +63, signed.
    static func signed(_ pan: Double) -> String {
        let v = Int((max(-1, min(1, pan)) * 64).rounded())
        if v == 0 { return "0" }
        return v < 0 ? "-\(min(64, -v))" : "+\(min(63, v))"
    }

    /// The control bar's level value (Logic): "-1.0 dB", "+0.4 dB", "0.0 dB", "-∞ dB".
    static func decibels(_ db: Double) -> String {
        if db <= -119 { return "-∞ dB" }
        if abs(db) < 0.05 { return "0.0 dB" }
        return String(format: "%+.1f dB", db)
    }
}

/// The pan value under / beside a pan knob.
struct PanValueText: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let pan: Double
    var size: CGFloat = 8
    var body: some View {
        Text(PanReadout.text(pan)).font(.system(size: size, weight: .semibold, design: .monospaced))
            .foregroundStyle(Analog.engraving)
            .frame(minWidth: size * 3)
            .accessibilityLabel("Pan \(PanReadout.text(pan))")
    }
}
