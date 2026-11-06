// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The piano roll's ⌘S window: strum and expression
//
// A card over the piano roll that shapes the selected notes (all of them when none is selected):
// START (strum time and velocity ramp, each with strength and tension knobs), END (the notes
// letting go in turn), the option switches (Preserve End, Trigger Ahead, Chop Chords, Alternate
// Direction) and the EXPRESSION sliders (Humanize, Strum, Flam, Flam Velocity, Swing) with typed
// values. Every move previews on the notes at once; Accept keeps them as one undo step, Reset puts
// every control (and the notes) back, ✕ closes and puts the notes back.
// The rules are in Model/NoteExpression.swift; the session side is in Model/Session+Notes.swift.
//
// Fit: the card is laid out wide and short (Start | End + options | Expression side by side, about
// 290 pt tall) so the whole card shows on an iPad screen. Where that is too wide it falls back to
// Start | End over Expression, and only where neither fits (a very small window) does it scroll,
// so no part of it is ever cut off behind the screen edge or the bottom bar.
//
// It does not watch the session (it would redraw on every preview): it keeps its own copy of
// the settings and hands each change to `Session.setExpression`.

struct NoteExpressionWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    /// "4 selected notes" / "All 12 notes", worked out when the window opened.
    let scope: String
    @State private var s = NoteExpressionSettings.neutral

    static let gap: CGFloat = 10

    var body: some View {
        // The first layout that fits whole; the last (only in a window too small for either)
        // scrolls up / down instead of cutting the card off.
        ViewThatFits {
            wide
            stacked
            ScrollView(.vertical) {
                ViewThatFits(in: .horizontal) { wide; stacked }
            }
        }
        .background(Hardware.popover.ignoresSafeArea())
        .onAppear { s = session.expressionSettings }
        // Gone without Accept (the editor closed, another track picked): the notes go back.
        .onDisappear { if session.expressionOpen { session.cancelExpression() } }
        .onChange(of: s) { session.setExpression($0) }
    }

    // MARK: Layouts

    /// Start | End + options + Reset / Accept | Expression, side by side (the iPad layout).
    private var wide: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            titleRow
            HStack(alignment: .top, spacing: Self.gap) {
                startPanel.frame(width: 214)
                VStack(spacing: Self.gap) {
                    endPanel
                    optionPanel
                    actionRow
                }
                .frame(width: 214)
                expressionPanel.frame(width: 330)
            }
        }
        .padding(14)
        .fixedSize()
    }

    /// Start | End over Expression (narrow windows).
    private var stacked: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            titleRow
            HStack(alignment: .top, spacing: Self.gap) {
                startPanel.frame(width: 214)
                VStack(spacing: Self.gap) {
                    endPanel
                    optionPanel
                }
                .frame(width: 214)
            }
            expressionPanel.frame(width: 438)
            actionRow.frame(width: 438)
        }
        .padding(14)
        .fixedSize()
    }

    // MARK: Parts

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Strum & Expression").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(scope).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            Spacer(minLength: 4)
            Button { session.cancelExpression() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Hardware.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close without changing the notes")
        }
    }

    private var startPanel: some View {
        panel(title: "Start", on: s.startOn, toggle: { s.startOn.toggle() }) {
            knobRow("Time", strength: $s.startTimeStrength, tension: $s.startTimeTension,
                    strengthText: String(format: "%.2f beat", s.startTimeStrength * NoteExpression.maxSpreadBeats))
            knobRow("Velocity", strength: $s.velocityStrength, tension: $s.velocityTension,
                    strengthText: String(format: "−%.0f %%", s.velocityStrength * 80))
            switchRow("Preserve end", on: $s.preserveEnd)
            switchRow("Trigger ahead", on: $s.triggerAhead)
        }
    }

    private var endPanel: some View {
        panel(title: "End", on: s.endOn, toggle: { s.endOn.toggle() }) {
            knobRow("Time", strength: $s.endTimeStrength, tension: $s.endTimeTension,
                    strengthText: String(format: "%.2f beat", s.endTimeStrength * NoteExpression.maxSpreadBeats))
        }
    }

    private var optionPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            switchRow("Chop chords", on: $s.chopChords)
            switchRow("Alternate direction", on: $s.alternateDirection)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    private var actionRow: some View {
        HStack(spacing: Self.gap) {
            keyButton("Reset", filled: false) { s = .neutral }
                .accessibilityHint("Every control back to zero; the notes go back to how they were")
            keyButton("Accept", filled: true) { session.acceptExpression() }
                .accessibilityHint("Keep the shaped notes as one undo step")
        }
    }

    private var expressionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("EXPRESSION").font(.system(size: 11, weight: .semibold)).kerning(1.5).foregroundStyle(Hardware.textSecondary)
                .accessibilityAddTraits(.isHeader)
            sliderRow("Humanize", value: $s.humanizeMs, range: NoteExpressionSettings.humanizeRange, unit: "ms")
            sliderRow("Strum", value: $s.strumMs, range: NoteExpressionSettings.strumRange, unit: "ms")
            sliderRow("Flam", value: $s.flamMs, range: NoteExpressionSettings.flamRange, unit: "ms")
            sliderRow("Flam vel", value: Binding(get: { s.flamVelocity * 100 }, set: { s.flamVelocity = $0 / 100 }),
                      range: 10.0...100.0,
                      unit: "%", name: "Flam velocity", defaultValue: 60)
                .opacity(s.flamMs > 0 ? 1 : 0.45)
            sliderRow("Swing", value: $s.swingPercent, range: NoteExpressionSettings.swingRange, unit: "%")
            Text("Flam: chords trail their first note; a lone note gets a softer grace note before it.")
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    /// A framed section with its switch in the title (off dims the controls, they still turn).
    private func panel<Content: View>(title: String, on: Bool, toggle: @escaping () -> Void,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switchRow(title, on: Binding(get: { on }, set: { if $0 != on { toggle() } }), bold: true)
            VStack(alignment: .leading, spacing: 6) { content() }
                .opacity(on ? 1 : 0.45)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    /// Name, then a STRENGTH and a TENSION virtual knob (slide up / down), each with its value under it.
    private func knobRow(_ name: String, strength: Binding<Double>, tension: Binding<Double>, strengthText: String) -> some View {
        HStack(spacing: 0) {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 66, alignment: .leading)
            VirtualKnob(normalized: strength.wrappedValue, onChange: { strength.wrappedValue = min(1, max(0, $0)) },
                        label: "STRENGTH", valueText: strengthText, name: "\(name) strength",
                        cap: paletteWatch.control, fill: paletteWatch.accent, diameter: 36, defaultNormalized: 0)
                .frame(width: 64)
            VirtualKnob(normalized: (tension.wrappedValue + 1) / 2, onChange: { tension.wrappedValue = min(1, max(-1, $0 * 2 - 1)) },
                        label: "TENSION", valueText: String(format: "%+.0f", tension.wrappedValue * 100), name: "\(name) tension",
                        cap: paletteWatch.control, fill: Hardware.capGreen, diameter: 36, origin: 0.5, defaultNormalized: 0.5)
                .frame(width: 64)
        }
    }

    private func sliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String,
                           name: String? = nil, defaultValue: Double? = nil) -> some View {
        let span = range.upperBound - range.lowerBound
        let voice = name ?? label
        return HStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1)
                .frame(width: 70, alignment: .leading)
            AltHSlider(value: (value.wrappedValue - range.lowerBound) / span,
                       onChange: { value.wrappedValue = (range.lowerBound + $0 * span).rounded() },
                       fill: paletteWatch.accent,
                       defaultValue: ((defaultValue ?? range.lowerBound) - range.lowerBound) / span,
                       thumb: 18, name: voice,
                       valueText: { String(format: "%.0f \(unit)", range.lowerBound + $0 * span) })
                .frame(height: 28)
            ExpressionNumberField(value: value, range: range, unit: unit, name: voice)
        }
    }

    /// An option: its name and an on / off switch, the whole row one tap target.
    private func switchRow(_ title: String, on: Binding<Bool>, bold: Bool = false) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: bold ? 13 : 12, weight: bold ? .semibold : .regular))
                    .foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                ExpressionSwitch(on: on.wrappedValue)
            }
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on.wrappedValue ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }

    private func keyButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(filled ? Hardware.onAccent : Hardware.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(filled ? Hardware.accent : Hardware.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The on / off switch drawn in an option row (the row is the button).
private struct ExpressionSwitch: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let on: Bool

    var body: some View {
        Capsule()
            .fill(on ? paletteWatch.accent : paletteWatch.well)
            .overlay(Capsule().strokeBorder(paletteWatch.divider, lineWidth: 1))
            .frame(width: 36, height: 20)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(paletteWatch.control)
                    .overlay(Circle().strokeBorder(paletteWatch.divider, lineWidth: 1))
                    .frame(width: 16, height: 16)
                    .padding(2)
            }
            .animation(.easeOut(duration: 0.12), value: on)
            .accessibilityHidden(true)
    }
}

/// The typed value beside an EXPRESSION slider: type a number, Return (or tap away) sets it,
/// clamped to the slider's range.
private struct ExpressionNumberField: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    let name: String
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 3) {
            TextField("", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Hardware.textPrimary)
                .focused($focused)
                .onSubmit(commit)
                .accessibilityLabel("\(name), \(unit)")
            Text(unit).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(.horizontal, 8)
        .frame(width: 76, height: 28)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(paletteWatch.well))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused ? paletteWatch.accent : paletteWatch.divider, lineWidth: 1))
        .onAppear { text = Self.format(value) }
        .onChange(of: value) { if !focused { text = Self.format($0) } }
        .onChange(of: focused) { if !$0 { commit() } }
    }

    private func commit() {
        let typed = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? value
        value = min(range.upperBound, max(range.lowerBound, typed.rounded()))
        text = Self.format(value)
    }

    static func format(_ v: Double) -> String { String(format: "%.0f", v) }
}
