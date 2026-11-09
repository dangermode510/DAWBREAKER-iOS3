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

/// A strip plate (track headers, console strips): the raised-panel fill as a soft raised plate.
struct DAWPlatinumPlate: View {
    var corner: CGFloat = 3
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        // A soft raised plate (UI/Neumorphism.swift).
        NeuSurface(style: .raised, fill: palette.panelRaised, corner: max(corner, 5), depth: Neu.panelDepth)
    }
}

/// A frame panel (bars, docks, toolbars): the bar fill as a soft raised plate.
struct GraphitePanel: View {
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        NeuSurface(style: .raised, fill: palette.barBottom, corner: 6, depth: Neu.panelDepth)
    }
}

/// A square dark metal well with a white symbol (bottom view bar, local toolbars).
struct MetalWell: View {
    let icon: String
    var lit = false
    var size: CGFloat = 54
    /// Height; nil = the classic 0.82 × width well.
    var height: CGFloat? = nil
    /// Lit colour; nil = the palette accent (these wells are navigation).
    var tint: Color? = nil
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        let tint = self.tint ?? palette.accent
        let h = height ?? size * 0.82
        ZStack {
            NeuSurface(style: lit ? .inset : .raised, fill: lit ? tint : palette.control, corner: 7)
            Image(systemName: icon).font(.system(size: min(size * 0.4, h * 0.55), weight: .regular))
                .foregroundStyle(lit ? palette.accentInk : palette.textPrimary)
        }
        .frame(width: size, height: h)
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
            NeuSurface(style: lit ? .inset : .raised, fill: lit ? litColor : palette.control, corner: 5, depth: 1.5)
            Text(title).font(.system(size: height * 0.5, weight: .semibold))
                .foregroundStyle(lit ? .white : palette.textPrimary)
        }
        .frame(width: width, height: height)
    }
}

/// A coloured knob on a 0…1 value (EQ bands, pan, aux, trim): a `VirtualKnob` with the colour
/// on its cap and value arc. A centred knob (`bipolar` with its default in the middle) fills
/// from the centre. `format` gives the value tag shown above it while it turns.
struct ColorKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var value: Double        // 0…1
    let color: Color
    var size: CGFloat = 30
    var bipolar = true
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    var defaultValue: Double = 0.5
    var name: String = "Knob"
    /// The value arc's colour when it isn't the cap's (the Fader dock's green pan ring).
    var arc: Color? = nil
    var format: (Double) -> String = { String(format: "%.0f %%", $0 * 100) }

    var body: some View {
        let dark = VirtualKnobStyle.luminance(color) < 0.2
        VirtualKnob(normalized: value,
                    onChange: { value = min(1, max(0, $0)) },
                    valueText: format(value),
                    name: name,
                    cap: dark ? paletteWatch.control : color,
                    fill: arc ?? (dark ? paletteWatch.accent : color),
                    diameter: size,
                    origin: bipolar && abs(defaultValue - 0.5) < 1e-6 ? 0.5 : 0,
                    defaultNormalized: defaultValue,
                    onBegin: onBegin, onEnd: onEnd)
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
            // The drop shade is part of the cap's fill (one pass; no off-screen .shadow).
            RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [paletteWatch.controlTop, paletteWatch.controlBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                .shadow(.drop(color: .black.opacity(0.55), radius: 2, x: 1, y: 2)))
            if horizontal {
                Rectangle().fill(paletteWatch.textPrimary).frame(width: 2).padding(.vertical, 4)
            } else {
                Rectangle().fill(paletteWatch.textPrimary).frame(height: 2).padding(.horizontal, 4)
            }
            RoundedRectangle(cornerRadius: 3).strokeBorder(LinearGradient(colors: [paletteWatch.highlight, Color.black.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .frame(width: width, height: height)
    }
}

/// A printed meter scale whose labels are evenly spaced (top first), levels between two labels
/// interpolated in dB: the ladder beside it lights exactly where its labels say. Pure.
struct EvenMeterScale: Equatable {
    /// dB, top label first, falling.
    let marks: [Double]

    /// 0 (bottom label and below) … 1 (top label and above).
    func fraction(_ dB: Double) -> Double {
        guard marks.count > 1, dB.isFinite else { return 0 }
        if dB >= marks[0] { return 1 }
        if dB <= marks[marks.count - 1] { return 0 }
        let step = 1.0 / Double(marks.count - 1)
        for i in 0..<(marks.count - 1) where dB <= marks[i] && dB >= marks[i + 1] {
            return 1 - Double(i + 1) * step + (dB - marks[i + 1]) / (marks[i] - marks[i + 1]) * step
        }
        return 0
    }

    /// The level at a height (the inverse of `fraction`).
    func decibels(atFraction f: Double) -> Double {
        guard marks.count > 1 else { return marks.first ?? 0 }
        let t = min(max(f, 0), 1) * Double(marks.count - 1)        // 0 at the bottom label
        let j = min(Int(t), marks.count - 2)
        let lo = marks[marks.count - 1 - j], hi = marks[marks.count - 2 - j]
        return lo + (hi - lo) * (t - Double(j))
    }

    /// The master OUT ladder's printed labels.
    static let masterOut = EvenMeterScale(marks: [6, 3, 0, -3, -6, -10, -20, -36, -60])

    /// An LED ladder's segment `top` (0 = the top one) of `n`: the level it lights above. With a
    /// scale, segment k from the bottom lights past the scale's height k / n; without one the
    /// segments step evenly from -48 to +6 dBFS (lit at or above their level).
    static func ledThreshold(top: Int, of n: Int, scale: EvenMeterScale?) -> Double {
        let k = n - 1 - top
        if let scale { return scale.decibels(atFraction: Double(k) / Double(max(n, 1))) }
        return -48 + Double(k) * (54.0 / Double(max(1, n - 1)))
    }
}

/// Vertical LED meter (green → yellow → red) driven by a dB value. Without a scale the segments
/// step evenly from -48 to +6 dBFS; with one, segment k (0 = bottom) lights once the level passes
/// the scale's height k / segments, so it lines up with that scale's printed labels.
struct LEDBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let decibels: Double
    var segments = 14
    var width: CGFloat = 8
    var scale: EvenMeterScale? = nil
    /// The ladder's inset inside its well (labels beside it line up using this).
    static let inset: CGFloat = 2

    /// The level at which segment `top` (0 = the top segment) of `n` lights.
    static func threshold(top: Int, of n: Int, scale: EvenMeterScale?) -> Double {
        EvenMeterScale.ledThreshold(top: top, of: n, scale: scale)
    }

    var body: some View {
        // One Canvas for the whole ladder (it was a view per segment, every one rebuilt on each
        // meter tick): the same segments, gaps and colours.
        let n = max(1, segments), dB = decibels, sc = scale
        Canvas { ctx, size in
            let segH = max(1, (size.height - CGFloat(n - 1) * 1.5) / CGFloat(n))
            for i in 0..<n {
                let threshold = LEDBar.threshold(top: i, of: n, scale: sc)
                let lit = sc == nil ? dB >= threshold : dB > threshold
                let color = LEDBar.color(sc == nil ? threshold : LEDBar.threshold(top: i - 1, of: n, scale: sc))
                let y = CGFloat(i) * (segH + 1.5)
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: segH)),
                         with: .color(lit ? color : color.opacity(0.12)))
            }
        }
        .frame(width: width)
        .padding(LEDBar.inset)
        .background(RoundedRectangle(cornerRadius: 2).fill(paletteWatch.well))
    }

    private static let red = Analog.recordRed
    private static let yellow = Color(red: 0.95, green: 0.82, blue: 0.2)
    private static let green = Color(red: 0.25, green: 0.85, blue: 0.3)
    static func color(_ threshold: Double) -> Color { threshold > -3 ? red : (threshold > -12 ? yellow : green) }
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
    /// What Line / Cell come to at the view's current zoom ("1/16"), shown beside them.
    var adaptiveValue: (SnapValue) -> String? = { _ in nil }

    var body: some View {
        if includeMain { item(.main) }
        Section { ForEach(SnapValue.adaptive) { item($0) } }
        Section("Steps") { ForEach(SnapValue.steps) { item($0) } }
        Section("Beats") { ForEach(SnapValue.beats) { item($0) } }
        Section("Bars") { ForEach(SnapValue.bars) { item($0) } }
    }

    private func item(_ v: SnapValue) -> some View {
        let note = v.followsZoom ? adaptiveValue(v) : v.noteValue
        let title = note.map { "\(v.label)  (\($0))" } ?? v.label
        return Button {
            selection = v
        } label: {
            if selection == v {
                MenuCheckedLabel(title)
            } else {
                Text(title)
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
