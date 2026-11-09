// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The hardware family
//
// Colors and the reusable controls every panel is built from: knobs, the long fader, the
// LED ladder, the analog VU, square switches and the engraved label style. Materials follow
// the brief: matte charcoal surround, satin grey strips, ivory fader caps, restrained
// red / blue / green caps, warm amber meters. Light from the upper left, soft shadow lower
// right, mostly square edges.

enum Hardware {
    // Surfaces: semantic roles from the selected colour palette (UI/Palette.swift). Every
    // app-owned screen reads these, so Settings › Appearance › Color Palette recolours all of
    // them. Never write a literal grey for a surface; pick the role.
    static var surround: Color { ColorPalette.current.canvas }      // the workspace behind everything
    static var panel: Color { ColorPalette.current.panel }          // strips, docks, side panels
    static var panelLight: Color { ColorPalette.current.control }   // raised keys, rows, caps
    static var strip: Color { ColorPalette.current.panelRaised }    // a strip a step above the panel
    static var rail: Color { ColorPalette.current.well }            // recessed wells: lanes, slots
    static var glass: Color { ColorPalette.current.well }           // displays and meter glass
    static var popover: Color { ColorPalette.current.popover }      // menus, sheets, floating windows
    static var control: Color { ColorPalette.current.control }
    static var accent: Color { ColorPalette.current.accent }        // navigation, selection, focus
    static var accentInk: Color { ColorPalette.current.accentInk }  // text on a filled accent
    static var textPrimary: Color { ColorPalette.current.textPrimary }
    static var textSecondary: Color { ColorPalette.current.textSecondary }
    static var textDisabled: Color { ColorPalette.current.textDisabled }
    static var selection: Color { ColorPalette.current.selectionFill }
    static var backdrop: Color { ColorPalette.current.backdrop }
    /// The hairline between the faces' own parts. Fixed: plug-in faces use it.
    static let seam = Color.black.opacity(0.55)
    static let bevel = Color.white.opacity(0.07)
    /// The shell's hairline between surfaces: `seam` on the dark palettes, a soft grey line on
    /// the Alternate theme's Grey and White tones.
    static var hairline: Color { ColorPalette.current.divider }
    /// Bright label ink on a shell surface: white on the dark palettes, the primary text colour
    /// on the Alternate Grey / White tones. (Ink on a saturated fill stays `Color.white`.)
    static var ink: Color { ColorPalette.current.isLight ? ColorPalette.current.textPrimary : .white }
    /// A faint wash over a shell surface (see `ColorPalette.wash`).
    static func wash(_ amount: Double) -> Color { ColorPalette.current.wash(amount) }
    /// A recessed shade over a shell surface (see `ColorPalette.shade`).
    static func shade(_ amount: Double) -> Color { ColorPalette.current.shade(amount) }
    /// Warm cream label ink on the dark palettes; the primary text colour on the light tones.
    static var creamInk: Color { ColorPalette.current.isLight ? ColorPalette.current.textPrimary : Analog.cream }
    /// Amber label ink: the meter amber on the dark palettes; a deep amber that reads on the
    /// light tones (Grey darker still).
    static var amberInk: Color {
        switch ColorPalette.current.tone {
        case .dark: return amber
        case .white: return Color(red: 0.60, green: 0.36, blue: 0.0)
        case .grey: return Color(red: 0.37, green: 0.21, blue: 0.0)
        }
    }
    /// LCD readout ink (tempo, position): cyan on the dark palettes; the accent on light tones.
    static var lcdInk: Color { ColorPalette.current.isLight ? ColorPalette.current.accent : Analog.lcdCyan }
    /// Ink on a filled accent key: the old near-black on the dark palettes, the light tones'
    /// white accent ink (their accents are deep).
    static var onAccent: Color { ColorPalette.current.isLight ? ColorPalette.current.accentInk : Color.black.opacity(0.85) }
    /// A solid black edge on the dark palettes; a soft grey line on the light tones.
    static var edge: Color { ColorPalette.current.isLight ? Color.black.opacity(0.2) : Color.black }

    /// The palette roles as the plug-in faces read them (500-series modules, Quick Sampler):
    /// always the dark palette, so the Alternate Grey / White tones never restyle a face.
    enum Face {
        static var panel: Color { ColorPalette.face.panel }
        static var strip: Color { ColorPalette.face.panelRaised }
        static var glass: Color { ColorPalette.face.well }
        static var well: Color { ColorPalette.face.well }
        static var control: Color { ColorPalette.face.control }
        static var accent: Color { ColorPalette.face.accent }
        static var accentInk: Color { ColorPalette.face.accentInk }
        static var textPrimary: Color { ColorPalette.face.textPrimary }
        static var textSecondary: Color { ColorPalette.face.textSecondary }
        static var textDisabled: Color { ColorPalette.face.textDisabled }
        static var divider: Color { ColorPalette.face.divider }
        static var surround: Color { ColorPalette.face.canvas }
        static var popover: Color { ColorPalette.face.popover }
        static var selection: Color { ColorPalette.face.selectionFill }
    }

    /// Fixed surfaces for approved plug-in and tape-machine artwork: these never follow the
    /// palette, so a face looks the same in every palette (the window around it does follow).
    enum Art {
        static let surround = Color(red: 0.10, green: 0.10, blue: 0.105)
        static let panel = Color(red: 0.16, green: 0.165, blue: 0.17)
        static let panelLight = Color(red: 0.22, green: 0.225, blue: 0.23)
        static let strip = Color(red: 0.19, green: 0.195, blue: 0.20)
        static let rail = Color(red: 0.07, green: 0.07, blue: 0.075)
        static let glass = Color(red: 0.05, green: 0.05, blue: 0.055)
    }

    // Caps
    static let capRed = Color(red: 0.78, green: 0.18, blue: 0.16)
    static let capBlue = Color(red: 0.18, green: 0.42, blue: 0.72)
    static let capGreen = Color(red: 0.22, green: 0.52, blue: 0.32)
    static let capAmber = Color(red: 0.93, green: 0.62, blue: 0.16)
    static let capBlack = Color(red: 0.12, green: 0.12, blue: 0.125)
    static let ivory = Color(red: 0.90, green: 0.87, blue: 0.80)

    // Text and lamps
    static let cream = Color(red: 0.88, green: 0.85, blue: 0.78)
    static let dim = Color(red: 0.55, green: 0.54, blue: 0.50)
    static let amber = Color(red: 0.98, green: 0.70, blue: 0.22)
    static let ledGreen = Color(red: 0.35, green: 0.90, blue: 0.35)
    static let ledYellow = Color(red: 0.95, green: 0.85, blue: 0.25)
    static let ledRed = Color(red: 0.95, green: 0.25, blue: 0.20)
    static let vuFace = Color(red: 0.93, green: 0.80, blue: 0.50)

    static func label(_ size: CGFloat = 10) -> Font {
        .system(size: size, weight: .semibold, design: .monospaced)
    }
    static func readout(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}

/// Engraved cream caption.
struct EngravedLabel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    private var pal: ColorPalette { ColorPalette.forControl(onFace: onFace, shell: paletteWatch) }
    let text: String
    var size: CGFloat = 9
    /// nil: the primary text colour (the face palette's on a plug-in face).
    var color: Color? = nil
    var body: some View {
        Text(text)
            .font(Hardware.label(size))
            .foregroundStyle(color ?? pal.textPrimary)
            .kerning(0.8)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// A panel in the palette. In the shell it is a soft raised plate (UI/Neumorphism.swift); on a
/// plug-in face it stays flat: one fill and a 1 pt divider edge.
struct PanelBackground: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    var fill: Color = Hardware.panel
    var corner: CGFloat = 3
    var body: some View {
        if onFace {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(fill)
                .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(ColorPalette.forControl(onFace: onFace, shell: paletteWatch).divider, lineWidth: 1))
        } else {
            NeuSurface(style: .raised, fill: fill, corner: max(corner, 6), depth: Neu.panelDepth)
        }
    }
}

// MARK: - Knob

/// The app's knob for a parameter in its own units: a `VirtualKnob` (UI/VirtualKnob.swift):
/// value arc and scale marks round a flat cap, slide up / down, Shift for fine,
/// value shown while turning, double-tap for the default. `cap` colours the cap; a coloured
/// cap also colours the value arc (a dark one uses the palette's accent).
struct HardwareKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    private var pal: ColorPalette { ColorPalette.forControl(onFace: onFace, shell: paletteWatch) }
    @Binding var value: Double          // raw value in the parameter's units
    let spec: ParameterSpec
    var cap: Color = Hardware.capBlack
    var diameter: CGFloat = 34
    var showLabel = true
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    var body: some View {
        let dn = spec.normalized(spec.defaultValue)
        VirtualKnob(normalized: spec.normalized(value),
                    onChange: { value = spec.denormalized($0) },
                    label: showLabel ? spec.label : nil,
                    valueText: spec.formatted(value),
                    name: spec.label,
                    cap: VirtualKnobStyle.luminance(cap) < 0.2 ? pal.control : cap,
                    fill: VirtualKnobStyle.luminance(cap) < 0.2 ? pal.accent : cap,
                    diameter: diameter,
                    origin: VirtualKnobStyle.origin(minimum: spec.minimum, maximum: spec.maximum, defaultNormalized: dn),
                    ticks: VirtualKnobStyle.tickCount(steps: spec.unit == .steps ? spec.stepNames.count : nil),
                    defaultNormalized: dn,
                    onBegin: onBegin, onEnd: onEnd)
    }
}

/// The machined knob some plug-in faces are drawn with (the rack's TRIM face, the 500-series
/// module face): a fixed skirt with tick marks (labels never rotate) and a rotating cap +
/// pointer, its look unchanged. It turns like every other knob (`KnobTurn`).
struct MachinedKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    private var pal: ColorPalette { ColorPalette.forControl(onFace: onFace, shell: paletteWatch) }
    @Binding var value: Double          // raw value in the parameter's units
    let spec: ParameterSpec
    var cap: Color = Hardware.capBlack
    var diameter: CGFloat = 34
    var showLabel = true
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    @State private var editing = false

    private var normalized: Double { spec.normalized(value) }
    private var angle: Angle { .degrees(KnobTurn.angle(normalized)) }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                // Skirt with tick marks (static).
                Circle()
                    .fill(pal.well)
                    .frame(width: diameter + 8, height: diameter + 8)
                ForEach(0..<11, id: \.self) { i in
                    Rectangle()
                        .fill(pal.textSecondary.opacity(0.7))
                        .frame(width: 1, height: i % 5 == 0 ? 4 : 2.5)
                        .offset(y: -(diameter / 2 + 2))
                        .rotationEffect(.degrees(-135 + Double(i) * 27))
                }
                // Cap (rotates) with pointer.
                Circle()
                    .fill(
                        // The drop shade is part of the cap's fill (drawn with it in one pass;
                        // a .shadow on the view drew the knob off screen again on every redraw).
                        RadialGradient(colors: [cap.opacity(1.0), cap.opacity(0.75)],
                                       center: UnitPoint(x: 0.35, y: 0.3), startRadius: 1, endRadius: diameter / 2)
                            .shadow(.drop(color: .black.opacity(0.6), radius: 2, x: 1.5, y: 2))
                    )
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                    .frame(width: diameter, height: diameter)
                    .overlay(
                        Capsule()
                            .fill(Hardware.ivory)
                            .frame(width: 3, height: diameter * 0.36)
                            .offset(y: -diameter * 0.26)
                            .rotationEffect(angle)
                    )
            }
            .frame(width: diameter + 8, height: diameter + 8)
            .contentShape(Rectangle())
            .knobTurn(value: normalized,
                      onBegin: { editing = true; onBegin() },
                      onChange: { value = spec.denormalized($0) },
                      onEnd: { editing = false; onEnd() },
                      onDoubleTap: { onBegin(); value = spec.defaultValue; onEnd() })
            .accessibilityElement()
            .accessibilityLabel(spec.label)
            .accessibilityValue(spec.formatted(value))
            .accessibilityAdjustableAction { direction in
                let step = (spec.maximum - spec.minimum) / 50
                onBegin()
                value = spec.clamped(value + (direction == .increment ? step : -step))
                onEnd()
            }

            if showLabel {
                EngravedLabel(text: editing ? spec.formatted(value) : spec.label,
                              size: 8, color: editing ? Hardware.amber : pal.textPrimary)
                    .frame(height: 10)
                // The value under the name (Settings › Knobs › Show Knob Values: Always).
                if !editing { KnobValueTag(text: spec.formatted(value), active: false, fontSize: 8) }
            }
        }
    }
}

// MARK: - Long fader

/// The console fader: an ivory cap on a dark slot, dB scale beside it. Drag moves the cap;
/// double-tap returns to 0 dB. Travel is the SSL-style curve: 0 dB sits at ~75 % of the
/// slot, +6 at the top, -inf at the bottom.
struct LongFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    var height: CGFloat = 180
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    @State private var dragStart: Double?

    static func position(forDecibels dB: Double) -> Double {
        // Piecewise: [-120,-60] -> [0, 0.05], [-60,-12] -> [0.05, 0.45], [-12, 0] -> [0.45, 0.75], [0, 6] -> [0.75, 1]
        if dB <= -60 { return max(0, (dB + 120) / 60 * 0.05) }
        if dB <= -12 { return 0.05 + (dB + 60) / 48 * 0.40 }
        if dB <= 0 { return 0.45 + (dB + 12) / 12 * 0.30 }
        return 0.75 + min(dB, 6) / 6 * 0.25
    }

    static func decibels(forPosition p: Double) -> Double {
        let t = min(max(p, 0), 1)
        if t <= 0.05 { return t <= 0.002 ? -120 : -120 + t / 0.05 * 60 }
        if t <= 0.45 { return -60 + (t - 0.05) / 0.40 * 48 }
        if t <= 0.75 { return -12 + (t - 0.45) / 0.30 * 12 }
        return (t - 0.75) / 0.25 * 6
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let capH: CGFloat = 30
            let travel = h - capH
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            ZStack(alignment: .top) {
                // Slot
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(paletteWatch.well)
                    .frame(width: 5)
                    .padding(.vertical, capH / 2)
                    .frame(maxWidth: .infinity)
                // Scale ticks
                ForEach([6.0, 0, -6, -12, -24, -60], id: \.self) { mark in
                    let y = capH / 2 + travel * (1 - CGFloat(LongFader.position(forDecibels: mark)))
                    HStack(spacing: 2) {
                        Rectangle().fill(Hardware.textSecondary).frame(width: 5, height: 1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                    .offset(y: y)
                }
                // Cap
                // Raised cap in the palette's control role; a bright index line marks the level.
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(colors: [paletteWatch.controlTop, paletteWatch.controlBottom],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .shadow(.drop(color: .black.opacity(0.6), radius: 2, x: 1, y: 2))
                    )
                    .overlay(Rectangle().fill(paletteWatch.textPrimary).frame(height: 2).padding(.horizontal, 4))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(LinearGradient(colors: [paletteWatch.highlight, Hardware.shade(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                    .frame(width: 26, height: capH)
                    .offset(y: travel * (1 - pos))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { g in
                        if dragStart == nil {
                            dragStart = LongFader.position(forDecibels: decibels)
                            onBegin()
                        }
                        let delta = -Double(g.translation.height / max(travel, 1))
                        decibels = LongFader.decibels(forPosition: (dragStart ?? 0) + delta)
                    }
                    .onEnded { _ in
                        dragStart = nil
                        onEnd()
                    }
            )
            .onTapGesture(count: 2) {
                onBegin(); decibels = 0; onEnd()
            }
        }
        .frame(width: 34, height: height)
        .accessibilityElement()
        .accessibilityLabel("Fader")
        .accessibilityValue(decibels <= -119 ? "minus infinity" : String(format: "%.1f dB", decibels))
    }
}

// MARK: - LED ladder meter

/// Vertical LED ladder, dBFS. 24 segments: green to -6, yellow to -1, red above. Driven only
/// by a `ChannelMeter`; shows the floor when silent.
struct LEDMeterView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ChannelMeter
    var height: CGFloat = 180
    var stereo = true

    private let marks: [Double] = [0, -3, -6, -12, -24, -60]

    var body: some View {
        HStack(spacing: 2) {
            ladder(meter.leftDecibels, hold: meter.holdLeft)
            if stereo { ladder(meter.rightDecibels, hold: meter.holdRight) }
        }
        .frame(height: height)
        .overlay(alignment: .topTrailing) {
            if meter.clipped {
                Rectangle().fill(Hardware.ledRed).frame(width: stereo ? 12 : 5, height: 3)
                    .offset(y: -5)
                    .onTapGesture { meter.resetClip() }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(String(format: "%.0f dB", max(meter.leftDecibels, meter.rightDecibels)))
    }

    private func ladder(_ dB: Double, hold: Double) -> some View {
        // One Canvas per ladder (it was 24 views, all rebuilt on every meter tick).
        Canvas { ctx, size in
            let segments = 24
            let gap: CGFloat = 1.5
            let segH = max((size.height - gap * CGFloat(segments - 1)) / CGFloat(segments), 1)
            for i in 0..<segments {
                let threshold = LEDMeterView.threshold(segment: i, of: segments)
                let lit = dB >= threshold
                let isHold = hold >= threshold && hold < LEDMeterView.threshold(segment: i + 1, of: segments)
                // Segment 0 sits at the bottom.
                let y = size.height - CGFloat(i + 1) * segH - CGFloat(i) * gap
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: segH)),
                         with: .color(LEDMeterView.color(for: threshold).opacity(lit || isHold ? 1 : 0.14)))
            }
        }
        .frame(width: 5)
    }

    /// Segment i (0 = bottom) lights at this dBFS: -60, -54, -48, -42, then 3 dB steps from -36
    /// to -12, then 1 dB steps to the top segment at -1 (0 dBFS and over light the clip bar).
    /// Past the top the next threshold is +inf, so a hold mark above -1 dB stays on the top segment.
    static func threshold(segment i: Int, of count: Int) -> Double {
        let table: [Double] = [-60, -54, -48, -42, -36, -33, -30, -27, -24, -21, -18, -15, -12, -11, -10, -9, -8, -7, -6, -5, -4, -3, -2, -1]
        if i >= table.count { return .infinity }
        return table[max(0, i)]
    }

    static func color(for dB: Double) -> Color {
        if dB >= -2 { return Hardware.ledRed }
        if dB >= -7 { return Hardware.ledYellow }
        return Hardware.ledGreen
    }
}

// MARK: - Analog VU

/// The master's VU: a needle on a real pivot behind inset glass, scale -20 … +3 VU, where
/// 0 VU = -18 dBFS (a sine whose peak is -18 dBFS; the meter's level is AES17 RMS). The needle
/// swings in proportion to the level, like a real VU's coil (so -10 VU sits a third of the way
/// up the 0 VU swing, not half); ballistics come from `ChannelMeter.vuDecibels`.
struct VUMeterView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// Read only by the needle (`VUNeedle`), so a meter tick redraws the needle, not the face.
    let meter: ChannelMeter
    let caption: String
    var referenceDBFS: Double = -18

    static func angle(forVU vu: Double) -> Double { VUScale.angle(forVU: vu) }
    static func deflection(forVU vu: Double) -> Double { VUScale.deflection(forVU: vu) }

    private static let marks: [Double] = [-20, -10, -5, -3, 0, 1, 2, 3]

    static func point(vu: Double, scale: Double, pivot: CGPoint, radius: CGFloat) -> CGPoint {
        let a = angle(forVU: vu) * Double.pi / 180
        return CGPoint(x: pivot.x + CGFloat(sin(a)) * radius * scale, y: pivot.y - CGFloat(cos(a)) * radius * scale)
    }

    private func scaleMark(_ mark: Double, pivot: CGPoint, radius: CGFloat) -> some View {
        let p1 = Self.point(vu: mark, scale: 0.86, pivot: pivot, radius: radius)
        let p2 = Self.point(vu: mark, scale: 0.95, pivot: pivot, radius: radius)
        let label = Self.point(vu: mark, scale: 1.04, pivot: pivot, radius: radius)
        let color: Color = mark > 0 ? Hardware.capRed : Color.black.opacity(0.75)
        return ZStack {
            Path { path in path.move(to: p1); path.addLine(to: p2) }
                .stroke(color, lineWidth: mark == 0 ? 1.5 : 1)
            Text(mark == 0 ? "0" : String(format: "%+.0f", mark))
                .font(.system(size: 6, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .position(label)
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Hardware.rail)
            RoundedRectangle(cornerRadius: 2)
                .fill(LinearGradient(colors: [Hardware.vuFace, Hardware.vuFace.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                .padding(4)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let pivot = CGPoint(x: w / 2, y: h * 1.05)
                let radius = h * 0.78
                // Scale marks
                ForEach(VUMeterView.marks, id: \.self) { mark in
                    scaleMark(mark, pivot: pivot, radius: radius)
                }
                .accessibilityHidden(true)
                // Needle (the only part that moves)
                VUNeedle(meter: meter, caption: caption, referenceDBFS: referenceDBFS, pivot: pivot, radius: radius)
                Circle().fill(Color.black.opacity(0.85)).frame(width: 6, height: 6).position(pivot)
                    .accessibilityHidden(true)
                Text("VU").font(.system(size: 9, weight: .bold, design: .serif))
                    .foregroundStyle(Color.black.opacity(0.75))
                    .position(x: w / 2, y: h * 0.72)
                    .accessibilityHidden(true)
            }
            .padding(4)
            // Glass
            RoundedRectangle(cornerRadius: 2)
                .fill(LinearGradient(colors: [Color.white.opacity(0.10), .clear, Color.white.opacity(0.03)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(4)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            EngravedLabel(text: caption, size: 8).offset(y: 12).accessibilityHidden(true)
        }
    }
}

/// A VUMeterView's needle: the only part of the meter that watches the levels. Its shadow is a
/// second, offset stroke (a blurred shadow on a line that moves every frame cost a blur pass
/// per frame).
private struct VUNeedle: View {
    @ObservedObject var meter: ChannelMeter
    let caption: String
    let referenceDBFS: Double
    let pivot: CGPoint
    let radius: CGFloat

    var body: some View {
        // Each needle reads its own side ("L" / "R"); any other caption reads both.
        let measured = caption == "L" ? meter.vuLeftDecibels : caption == "R" ? meter.vuRightDecibels : meter.vuDecibels
        let vu = measured - referenceDBFS     // the level is AES17 RMS: a sine reads its peak
        let tip = VUMeterView.point(vu: vu, scale: 0.98, pivot: pivot, radius: radius)
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: pivot.x + 1, y: pivot.y + 1))
                path.addLine(to: CGPoint(x: tip.x + 1, y: tip.y + 1))
            }
            .stroke(Color.black.opacity(0.22), lineWidth: 2)
            Path { path in
                path.move(to: pivot)
                path.addLine(to: tip)
            }
            .stroke(Color.black.opacity(0.9), lineWidth: 1.2)
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("VU \(caption)")
        .accessibilityValue(String(format: "%.0f VU", vu))
    }
}

// MARK: - Switches and buttons

/// Square console switch: lit color when on, dark when off.
struct SquareSwitch: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    private var pal: ColorPalette { ColorPalette.forControl(onFace: onFace, shell: paletteWatch) }
    let title: String
    let isOn: Bool
    let onColor: Color
    var width: CGFloat = 26
    var height: CGFloat = 22
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Hardware.label(9))
                .foregroundStyle(isOn ? Color.black.opacity(0.85) : pal.textPrimary.opacity(0.8))
                .frame(width: width, height: height)
                .background {
                    if onFace {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isOn ? onColor : pal.control)
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                    } else {
                        NeuSurface(style: isOn ? .inset : .raised, fill: isOn ? onColor : pal.control, corner: 4, depth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "on" : "off")
    }
}

/// Wide labelled key (RACK 0/8, ADD EFFECT, SAVE...).
struct HardwareKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String? = nil
    var highlighted = false
    var width: CGFloat? = nil
    var height: CGFloat = 28
    /// Lit color when highlighted (the palette accent by default; green for MIDI FX, blue for AUDIO FX).
    var tint: Color = Hardware.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HardwareKeyLabel(title: title, icon: icon, highlighted: highlighted, width: width, height: height, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

/// The face of a `HardwareKey` on its own, for `Menu` labels and the like.
struct HardwareKeyLabel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String? = nil
    var highlighted = false
    var width: CGFloat? = nil
    var height: CGFloat = 28
    var tint: Color = Hardware.accent

    /// Near-black ink on the light fills (amber, every palette accent).
    private var lightText: Bool { highlighted && (tint == Hardware.capAmber || tint == Hardware.accent) }

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
            Text(title).font(Hardware.label(10)).kerning(1)
        }
        .foregroundStyle(highlighted ? (lightText ? Hardware.accentInk : Color.white) : Hardware.textPrimary)
        .padding(.horizontal, 10)
        .frame(width: width, height: height)
        .neuKey(on: highlighted, fill: Hardware.panelLight, onFill: tint, corner: 5, depth: 2)
    }
}

/// The Dry/Wet slider every module carries. Horizontal, 0 = DRY, 1 = WET.
struct DryWetSlider: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var value: Double
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var dragStart: Double?

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                EngravedLabel(text: "DRY", size: 7)
                Spacer()
                EngravedLabel(text: String(format: "%.0f %%", value * 100), size: 7, color: Hardware.amberInk)
                Spacer()
                EngravedLabel(text: "WET", size: 7)
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    // Soft slot pressed in, amber fill, soft raised thumb (UI/Neumorphism.swift).
                    NeuCapsule(style: .inset, fill: Hardware.rail, depth: 1).frame(height: 6)
                    Capsule().fill(Hardware.amber.opacity(0.8)).frame(width: max(6, 6 + (w - 6) * value), height: 4).padding(.leading, 1)
                    NeuSurface(style: .raised, fill: Hardware.panelLight, corner: 4, depth: 1.5)
                        .overlay(Capsule().fill(Hardware.textSecondary).frame(width: 2, height: 9))
                        .frame(width: 14, height: 18)
                        .offset(x: (w - 14) * value)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { g in
                            if dragStart == nil { dragStart = value; onBegin() }
                            value = min(max((dragStart ?? 0) + Double(g.translation.width / max(w - 14, 1)), 0), 1)
                        }
                        .onEnded { _ in dragStart = nil; onEnd() }
                )
            }
            .frame(height: 18)
        }
        .accessibilityElement()
        .accessibilityLabel("Dry wet")
        .accessibilityValue(String(format: "%.0f percent wet", value * 100))
    }
}

// MARK: - Analog materials (console surfaces)

/// A bar surface (top bar, bottom bar, header rail): the palette's bar colour with a soft light
/// top edge and a soft shade at the bottom (`NeuBar`). (Kept under its old name so every call
/// site follows.)
struct BrushedMetal: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var dark = false
    var body: some View {
        NeuBar(fill: dark ? paletteWatch.barBottom : paletteWatch.panel)
    }
}

/// A soft console key: raised in the control fill, pressed in and filled with its colour when on.
struct ConsoleKeyCap: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let icon: String
    var lit: Bool
    var tint: Color
    var width: CGFloat = 46
    var height: CGFloat = 40
    var iconSize: CGFloat = 17
    var body: some View {
        ZStack {
            NeuSurface(style: lit ? .inset : .raised, fill: lit ? tint : paletteWatch.control, corner: 7)
            Image(systemName: icon).font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(lit ? Color.black.opacity(0.85) : Hardware.textPrimary)
        }
        .frame(width: width, height: height)
    }
}

/// A bare glyph key (2026-11-04): no tile, no border.
/// Off it is the plain text colour; on, the glyph itself turns the accent and a 2 pt accent bar
/// sits under it. The touch area is the whole (invisible) frame, which stays inside its bar.
struct GlyphKey<Glyph: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var lit: Bool
    var tint: Color? = nil
    var width: CGFloat = 36
    var height: CGFloat = 32
    @ViewBuilder var glyph: () -> Glyph
    var body: some View {
        let on = tint ?? paletteWatch.accent
        ZStack(alignment: .bottom) {
            glyph()
                .foregroundStyle(lit ? on : Hardware.textPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Capsule().fill(lit ? on : Color.clear).frame(width: 14, height: 2).padding(.bottom, 2)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
    }
}

extension GlyphKey where Glyph == AnyView {
    /// An SF Symbol glyph key.
    init(icon: String, lit: Bool, tint: Color? = nil, width: CGFloat = 36, height: CGFloat = 32, iconSize: CGFloat = 14) {
        self.init(lit: lit, tint: tint, width: width, height: height) {
            AnyView(Image(systemName: icon).font(.system(size: iconSize, weight: lit ? .semibold : .regular)))
        }
    }
}

/// Backlit LCD glass: warm amber phosphor on dark glass with an inner shadow and a faint scanline.
struct LCDGlass<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .foregroundStyle(Hardware.amber)
            .background(
                NeuSurface(style: .inset, fill: Hardware.glass, corner: 6, depth: 2)
            )
    }
}

// MARK: - Knob value tag

/// A knob's value, in its units. Small and dark under the knob (when Settings › Knobs › Show
/// Knob Values is Always, the default); big and amber above it while the knob turns (always). Never takes
/// touches.
struct KnobValueTag: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    static let alwaysKey = "DAWBREAKER.KnobValuesAlways.v1"
    let text: String
    let active: Bool
    let fontSize: CGFloat
    @AppStorage(KnobValueTag.alwaysKey) private var always = true

    var body: some View {
        if active || always {
            let size = active ? fontSize * 1.35 : fontSize
            Text(text)
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .lineLimit(1)
                .foregroundStyle(active ? Color.black : Color(red: 1.0, green: 0.86, blue: 0.58))
                .padding(.horizontal, size * 0.4).padding(.vertical, size * 0.12)
                // The lifted tag's shade is part of its plate's fill (one pass). A .shadow here,
                // even a clear one, drew every knob's tag off screen again on each redraw.
                .background(RoundedRectangle(cornerRadius: size * 0.3)
                    .fill(active ? AnyShapeStyle(Hardware.amber.shadow(.drop(color: .black.opacity(0.5), radius: 3, y: 2)))
                                 : AnyShapeStyle(Color.black.opacity(0.78))))
                .fixedSize()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
