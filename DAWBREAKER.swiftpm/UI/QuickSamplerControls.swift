// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Q-Sampler's small controls (the graph-first face)
//
// The pieces the face is built from, in the face palette (flat charcoal, no raised plastic):
// page keys with a coloured underline, captioned value boxes (a menu, a drag value, a switch or
// a key), ring knobs with the value inside, and the four accents: the wave's colour (the face
// accent), the loop's amber, the Hot Cues' green and the modulation violet. Every box is at least
// 34 pt tall with a 44 pt press area; every knob and drag box is one undo step per touch.

enum QSLook {
    static var wave: Color { Hardware.Face.accent }
    static var loop: Color { Hardware.amber }
    static var cue: Color { Hardware.ledGreen }
    static var mod: Color { TrackColor.violet.color }
    static var record: Color { Hardware.ledRed }
    /// A value box's and a page key's fill, and its edge.
    static var box: Color { Hardware.Face.glass }
    static var edge: Color { Hardware.Face.divider }
    static let corner: CGFloat = 7
    static let boxHeight: CGFloat = 34

    static func caption(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 9, weight: .bold)).kerning(0.6)
            .foregroundStyle(Hardware.Face.textSecondary).lineLimit(1)
    }
}

/// A page or switch key: its word, raised when on with the tint under the word.
struct QSPageKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let on: Bool
    var tint: Color = QSLook.wave
    var minWidth: CGFloat = 96
    var height: CGFloat = 34
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Hardware.Face.textPrimary : Hardware.Face.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minWidth: minWidth, minHeight: height)
                .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(on ? Hardware.Face.control : QSLook.box))
                .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(QSLook.edge, lineWidth: 1))
                .overlay(alignment: .bottom) {
                    if on { Capsule().fill(tint).frame(height: 2).padding(.horizontal, 14).padding(.bottom, 3) }
                }
                .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A caption over a value box.
struct QSField<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let caption: String
    var width: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            QSLook.caption(caption)
            content()
                .frame(width: width, height: QSLook.boxHeight)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(QSLook.box))
                .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(QSLook.edge, lineWidth: 1))
        }
        .fixedSize(horizontal: width != nil, vertical: true)
    }
}

/// A box's value text (lit in the tint when the value is a switched-on or chosen state).
struct QSValueText: View {
    let text: String
    var tint: Color? = nil
    var chevron = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 13, weight: .regular, design: .default))
                .foregroundStyle(tint ?? Hardware.Face.textPrimary).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 2)
            if chevron {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// A captioned pop-up menu.
struct QSMenuField<Items: View>: View {
    let caption: String
    let value: String
    var tint: Color? = nil
    var width: CGFloat = 110
    @ViewBuilder let items: () -> Items

    var body: some View {
        QSField(caption: caption, width: width) {
            Menu { items() } label: { QSValueText(text: value, tint: tint, chevron: true) }
                .accessibilityLabel(caption)
                .accessibilityValue(value)
        }
    }
}

/// A captioned value that drags up / down (fine with a slow drag), double-tap for its default.
struct QSDragField: View {
    @EnvironmentObject private var sampler: QuickSamplerInstance
    let caption: String
    let text: String
    var tint: Color? = nil
    var width: CGFloat = 96
    /// The value as 0 … 1 (the box's whole travel).
    let normalized: Double
    var defaultNormalized: Double? = nil
    var step = 0.02
    let change: (Double) -> Void

    var body: some View {
        QSField(caption: caption, width: width) {
            QSValueText(text: text, tint: tint)
                .knobTurn(value: normalized, onBegin: { sampler.beginGesture() }, onChange: change, onEnd: { sampler.endGesture() },
                          onDoubleTap: defaultNormalized.map { d in { change(d) } }, cursor: .parameter)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { dir in
            change(min(max(normalized + (dir == .increment ? step : -step), 0), 1))
        }
    }
}

/// A captioned on / off switch.
struct QSToggleField: View {
    let caption: String
    let on: Bool
    var onText = "On"
    var offText = "Off"
    var width: CGFloat = 80
    let action: () -> Void

    var body: some View {
        QSField(caption: caption, width: width) {
            Button(action: action) { QSValueText(text: on ? onText : offText, tint: on ? QSLook.wave : nil) }
                .buttonStyle(.plain)
                .accessibilityLabel(caption)
                .accessibilityValue(on ? onText : offText)
        }
    }
}

/// A captioned key that does something once (Re-slice).
struct QSActionField: View {
    let caption: String
    let systemImage: String
    var width: CGFloat = 80
    let label: String
    let action: () -> Void

    var body: some View {
        QSField(caption: caption, width: width) {
            Button(action: action) {
                HStack {
                    Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }
    }
}

/// A ring knob: its label over a thin ring with the value written inside (drawers, slice HUD).
struct QSRing: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var sampler: QuickSamplerInstance
    let label: String
    let text: String
    /// 0 … 1 along the ring.
    let normalized: Double
    var bipolar = false
    var tint: Color = QSLook.wave
    var diameter: CGFloat = 46
    var defaultNormalized: Double? = nil
    var step = 0.02
    let change: (Double) -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary).lineLimit(1)
            ZStack {
                KnobArc(from: 0, to: 1).stroke(Hardware.Face.control, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                KnobArc(from: bipolar ? 0.5 : 0, to: normalized).stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6).frame(width: diameter - 6)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle().inset(by: -6))
            .knobTurn(value: normalized, onBegin: { sampler.beginGesture() }, onChange: change, onEnd: { sampler.endGesture() },
                      onDoubleTap: defaultNormalized.map { d in { change(d) } })
        }
        .frame(minWidth: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { dir in
            change(min(max(normalized + (dir == .increment ? step : -step), 0), 1))
        }
    }
}

extension QSRing {
    /// A ring over one of Q-Sampler's automatable values (`QSAuto.specs`: range, curve, default,
    /// readout), the same map automation and Quick Track read.
    init(_ a: QSAuto, label: String, value: Double, bipolar: Bool = false, whole: Bool = false, tint: Color = QSLook.wave,
         text: String? = nil, set: @escaping (Double) -> Void) {
        let s = a.spec
        self.init(label: label, text: text ?? s.formatted(value), normalized: s.normalized(value), bipolar: bipolar, tint: tint,
                  defaultNormalized: s.normalized(s.defaultValue), step: whole ? 1 / max(s.maximum - s.minimum, 1) : 0.02) { n in
            let v = s.denormalized(n)
            set(whole ? v.rounded() : v)
        }
    }
}

/// A value box with a caption over it, dragged like `QSDragField` but sized by its row (drawers).
struct QSStageBox: View {
    @EnvironmentObject private var sampler: QuickSamplerInstance
    let caption: String
    let text: String
    let normalized: Double
    var defaultNormalized: Double? = nil
    let change: (Double) -> Void

    var body: some View {
        QSField(caption: caption) {
            QSValueText(text: text)
                .knobTurn(value: normalized, onBegin: { sampler.beginGesture() }, onChange: change, onEnd: { sampler.endGesture() },
                          onDoubleTap: defaultNormalized.map { d in { change(d) } }, cursor: .parameter)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { dir in change(min(max(normalized + (dir == .increment ? 0.02 : -0.02), 0), 1)) }
    }
}

extension QSStageBox {
    init(_ a: QSAuto, caption: String, value: Double, set: @escaping (Double) -> Void) {
        let s = a.spec
        self.init(caption: caption, text: s.formatted(value), normalized: s.normalized(value), defaultNormalized: s.normalized(s.defaultValue)) {
            set(s.denormalized($0))
        }
    }
}

/// A small key in a drawer's lower row (Key tracking, Sync, Poly, Power On…): raised with the
/// tint under its word when on.
struct QSSmallKey: View {
    let title: String
    let on: Bool
    var tint: Color = QSLook.wave
    let action: () -> Void

    var body: some View {
        QSPageKey(title: title, on: on, tint: tint, minWidth: 76, height: QSLook.boxHeight, action: action)
    }
}

/// The note names a key menu offers, an octave to a submenu (C-1 … G9).
struct QSNoteMenuItems: View {
    let current: Int
    var range: ClosedRange<Int> = 0...127
    let pick: (Int) -> Void

    var body: some View {
        ForEach(Array(stride(from: 0, through: 120, by: 12)), id: \.self) { base in
            let notes = (base..<min(base + 12, 128)).filter { range.contains($0) }
            if !notes.isEmpty {
                Menu("Octave \(base / 12 - 1)") {
                    ForEach(notes, id: \.self) { n in
                        Button { pick(n) } label: {
                            if n == current { MenuCheckedLabel(NoteName.of(n)) } else { Text(NoteName.of(n)) }
                        }
                    }
                }
            }
        }
    }
}
