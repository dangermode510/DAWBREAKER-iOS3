// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The virtual knob (the app's own knob, in the flat palette)
//
// A range control whose values sit on a fragment of a circle: a 270° track ring with scale
// marks round it (one mark per step on a stepped knob), the value filled along the ring from
// its origin (the minimum, or the centre on a centred knob such as pan or trim), and a flat
// cap whose pointer points at the value. It turns with `KnobTurn` (vertical or circular drag,
// slow drag for fine, double-tap for the default). While it turns its value shows in amber in
// the label row; a knob without a label row shows a value tag above it instead.
//
// Plug-in faces (the 500-series, the stock plug-ins, PRISM EQ, the gear faces) keep their own
// art and use only `KnobTurn`, so every knob in the app turns the same way.
//
// Precision Dark (UI/PrecisionShell.swift), shell knobs only: a vector ring (a hairline track,
// the value as a glowing arc), a flat matte cap with a hairline edge and a neon pointer dot.
// Same frame, same marks; a knob on a plug-in face keeps this file's flat look.

/// A fragment of the knob's 270° circle, between two 0…1 positions.
struct KnobArc: Shape {
    var from: Double
    var to: Double
    /// A collapsed stereo image still has one real position on the ring.
    var pointWhenEmpty = false
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        let lo = min(max(min(from, to), 0), 1), hi = min(max(max(from, to), 0), 1)
        var p = Path()
        let r = min(rect.width, rect.height) / 2
        if hi == lo {
            guard pointWhenEmpty else { return p }
            // A tiny tangential segment with rounded stroke caps reads as a single point.
            let a = KnobTurn.angle(lo) * .pi / 180
            let at = CGPoint(x: rect.midX + r * CGFloat(sin(a)), y: rect.midY - r * CGFloat(cos(a)))
            p.move(to: at)
            p.addLine(to: CGPoint(x: at.x + CGFloat(cos(a)) * 0.01, y: at.y + CGFloat(sin(a)) * 0.01))
            return p
        }
        guard hi > lo else { return p }
        // SwiftUI angles start at 3 o'clock; the knob's start at 12 o'clock.
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: r,
                 startAngle: .degrees(KnobTurn.angle(lo) - 90), endAngle: .degrees(KnobTurn.angle(hi) - 90), clockwise: false)
        return p
    }
}

enum VirtualKnobStyle {
    /// How many scale marks a knob gets: one per step on a stepped knob (up to 25), else 11.
    static func tickCount(steps: Int?) -> Int {
        guard let steps, steps > 1 else { return 11 }
        return min(steps, 25)
    }
    /// Where the value fill starts: the centre when the default sits in the middle of a
    /// symmetric range (pan, trim, EQ gain), else the minimum.
    static func origin(minimum: Double, maximum: Double, defaultNormalized: Double) -> Double {
        if abs(minimum + maximum) < 1e-9 && minimum < 0 { return 0.5 }
        if minimum >= maximum { return 0 }
        return abs(defaultNormalized - 0.5) < 1e-6 && minimum < 0 ? 0.5 : 0
    }
    /// Relative luminance (0 dark … 1 light) of a colour, for picking readable ink.
    static func luminance(_ color: Color) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0.2 }
        return 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
    }
}

/// The drawing: ring, marks, value fill, cap and pointer. Sized `diameter + 8` square, the
/// same footprint the old machined knob had, so no layout moved.
struct VirtualKnobDial: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    private var pal: ColorPalette { ColorPalette.forControl(onFace: onFace, shell: paletteWatch) }
    let normalized: Double
    var origin: Double = 0
    var cap: Color
    var fill: Color
    var diameter: CGFloat
    var ticks: Int = 11
    var turning = false
    /// Only stereo pan uses two ends on the ring rather than a value filled from its origin.
    var stereoRange: ClosedRange<Double>? = nil

    private var valueArc: KnobArc {
        KnobArc(from: stereoRange?.lowerBound ?? origin, to: stereoRange?.upperBound ?? normalized,
                pointWhenEmpty: stereoRange != nil)
    }

    static func frame(_ diameter: CGFloat) -> CGFloat { diameter + 8 }

    @Environment(\.spatialFX) private var spatialFX

    var body: some View {
        if spatialFX && stereoRange == nil {
            SpatialFXKnobArt(normalized: normalized, origin: origin, diameter: VirtualKnobDial.frame(diameter), accent: fill, turning: turning)
        } else {
            standard
        }
    }

    @ViewBuilder private var standard: some View {
        if paletteWatch.hud && !onFace { vector } else { flat }
    }

    /// Precision Dark: the vector ring.
    private var vector: some View {
        let d = diameter
        let ring = max(2, d * 0.06)
        let capD = d - ring * 2 - max(4, d * 0.12)
        return ZStack {
            marks(d)
            KnobArc(from: 0, to: 1)
                .stroke(PrecisionHUD.edge, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(width: d - ring, height: d - ring)
            valueArc.stroke(fill, style: StrokeStyle(lineWidth: ring * 0.75, lineCap: .round))
                .frame(width: d - ring, height: d - ring)
            Circle().fill(pal.control)
                .overlay(Circle().strokeBorder(turning ? fill : PrecisionHUD.edge, lineWidth: 1))
                .frame(width: capD, height: capD)
            Circle().fill(fill)
                .frame(width: max(3, d * 0.1), height: max(3, d * 0.1))
                .offset(y: -capD * 0.3)
                .rotationEffect(.degrees(KnobTurn.angle(normalized)))
        }
        .frame(width: VirtualKnobDial.frame(d), height: VirtualKnobDial.frame(d))
        .accessibilityHidden(true)
    }

    /// Scale marks round the ring (static): ends and centre longer.
    private func marks(_ d: CGFloat) -> some View {
        ForEach(0..<max(ticks, 2), id: \.self) { i in
            let t = Double(i) / Double(max(ticks, 2) - 1)
            let major = i == 0 || i == max(ticks, 2) - 1 || abs(t - 0.5) < 1e-6
            Rectangle()
                .fill(pal.textSecondary.opacity(major ? 0.95 : 0.6))
                .frame(width: 1, height: major ? 3.5 : 2.5)
                .offset(y: -(d / 2 + 0.5 + (major ? 1.75 : 1.25)))
                .rotationEffect(.degrees(KnobTurn.angle(t)))
        }
    }

    private var flat: some View {
        let d = diameter
        let ring = max(2.5, d * 0.09)
        let capD = d - ring * 2 - max(3, d * 0.08)
        let capLight = VirtualKnobStyle.luminance(cap) > 0.55
        return ZStack {
            marks(d)
            // The track: the whole range of values (Spatial: a glass groove).
            KnobArc(from: 0, to: 1)
                .stroke(pal.spatial ? pal.well.opacity(SpatialLook.wellOpacity(pal)) : pal.well, style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: d - ring, height: d - ring)
            // The value, filled along the ring from its origin (Spatial: it glows softly).
            valueArc
                .stroke(VirtualKnobStyle.arc(fill, glow: pal.spatial, ring: ring), style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: d - ring, height: d - ring)
                .overlay {
                    if pal.crayon {
                        valueArc.stroke(CrayonShell.ink.opacity(0.32), style: StrokeStyle(lineWidth: 0.8, lineCap: .round, dash: [2, 1, 3]))
                    }
                }
            // A dot at the origin of a centred knob, so "centre" reads at a glance (not on a knob
            // whose ring starts fully right: its pointer rests there).
            if stereoRange == nil && origin > 0 && origin < 1 {
                Circle().fill(pal.textSecondary)
                    .frame(width: max(2, ring * 0.55), height: max(2, ring * 0.55))
                    .offset(y: -(d - ring) / 2)
                    .rotationEffect(.degrees(KnobTurn.angle(origin)))
            }
            // Cap (flat; Spatial: a glass cap with a light rim) with its pointer.
            Circle().fill(cap)
                .crayonGrain(Circle(), active: pal.crayon && !pal.strongEdges)
                .overlay(Circle().strokeBorder(VirtualKnobStyle.capEdge(pal, turning: turning, fill: fill), lineWidth: 1))
                .frame(width: capD, height: capD)
            Capsule()
                .fill(capLight ? Color.black.opacity(0.85) : pal.textPrimary)
                .frame(width: max(2, d * 0.07), height: capD * 0.38)
                .offset(y: -capD * 0.25)
                .rotationEffect(.degrees(KnobTurn.angle(normalized)))
        }
        .frame(width: VirtualKnobDial.frame(d), height: VirtualKnobDial.frame(d))
        .accessibilityHidden(true)
    }
}

/// The complete control: dial + touch + label / value. Works in 0…1; the adapters below
/// (`HardwareKnob`, `ColorKnob`) map a parameter's own units onto it.
struct VirtualKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.pluginFace) private var onFace
    private var pal: ColorPalette { ColorPalette.forControl(onFace: onFace, shell: paletteWatch) }
    let normalized: Double
    let onChange: (Double) -> Void
    var label: String? = nil
    var valueText: String
    /// VoiceOver's name for a knob without a label row.
    var name: String? = nil
    var cap: Color
    var fill: Color
    var diameter: CGFloat = 34
    var origin: Double = 0
    var ticks: Int = 11
    var defaultNormalized: Double? = nil
    var travel: Double = KnobTurn.standardTravel
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    /// false: no tag above the knob while it turns, for a knob whose value already shows in
    /// its own fixed slot beside it (Quick Track's send knobs).
    var turningTag = true

    @State private var turning = false
    @State private var hovering = false

    private var resetAction: (() -> Void)? {
        guard let d = defaultNormalized else { return nil }
        let begin = onBegin, change = onChange, end = onEnd
        return { begin(); change(d); end() }
    }

    var body: some View {
        VStack(spacing: 3) {
            VirtualKnobDial(normalized: normalized, origin: origin, cap: cap, fill: fill,
                            diameter: diameter, ticks: ticks, turning: turning)
                .contentShape(Rectangle())
                .knobTurn(value: normalized, travel: travel,
                          onBegin: { turning = true; onBegin() },
                          onChange: onChange,
                          onEnd: { turning = false; onEnd() },
                          onDoubleTap: resetAction,
                          cursor: ControlCursor.knob(named: label ?? name))
                .onContinuousHover { phase in
                    let over: Bool
                    switch phase {
                    case .active: over = true
                    case .ended: over = false
                    }
                    if hovering != over { hovering = over }
                }
                .onDisappear { hovering = false }
                // No label row: the value shows above the knob during a drag or hover. The
                // fixed value slot used by some compact knobs stays their only readout.
                .overlay(alignment: .top) {
                    if label == nil && (turning || hovering) && turningTag {
                        KnobValueTag(text: valueText, active: turning, fontSize: max(8, min(11, diameter * 0.3)), hovered: hovering)
                            .offset(y: -max(14, diameter * 0.45))
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(label ?? name ?? "Knob")
                .accessibilityValue(valueText)
                .accessibilityAdjustableAction { direction in
                    let step = ticks > 11 ? 1.0 / Double(max(ticks - 1, 1)) : 0.02
                    onBegin()
                    onChange(min(max(normalized + (direction == .increment ? step : -step), 0), 1))
                    onEnd()
                }

            if let label {
                EngravedLabel(text: turning ? valueText : label,
                              size: 8, color: turning ? Hardware.amber : pal.textPrimary)
                    .frame(height: 10)
                // The value under the name (Settings › Knobs › Show Knob Values: Always).
                if !turning { KnobValueTag(text: valueText, active: false, fontSize: 8) }
            }
        }
    }
}
