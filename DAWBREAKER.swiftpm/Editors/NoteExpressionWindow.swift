// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The piano roll's ⌘S window: strum and expression
//
// A small window over the piano roll (Tyrone, 2026-11-06) that shapes the selected notes (all of
// them when none is selected): START (strum time and velocity ramp, each with strength and
// tension), END (the notes letting go in turn), Preserve End, Trigger Ahead, Chop Chords,
// Alternate Direction, and the EXPRESSION sliders (Humanize, Strum, Flam in ms, Swing in %) with
// typed values. Every move previews on the notes at once; Accept keeps them as one undo step,
// Reset puts every control (and the notes) back, ✕ closes and puts the notes back.
// The rules are in Model/NoteExpression.swift; the session side is in Model/Session+Notes.swift.
//
// It does not watch the session (it would redraw on every preview): it keeps its own copy of
// the settings and hands each change to `Session.setExpression`.

struct NoteExpressionWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    /// "4 selected notes" / "All 12 notes", worked out when the window opened.
    let scope: String
    @State private var s = NoteExpressionSettings.neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            titleRow
            HStack(alignment: .top, spacing: 10) {
                startPanel
                VStack(spacing: 10) {
                    endPanel
                    VStack(alignment: .leading, spacing: 8) {
                        lampToggle("Chop chords", on: s.chopChords) { s.chopChords.toggle() }
                        lampToggle("Alternate direction", on: s.alternateDirection) { s.alternateDirection.toggle() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }
            }
            expressionPanel
            HStack(spacing: 10) {
                keyButton("Reset", filled: false) { s = .neutral }
                    .accessibilityHint("Every control back to zero; the notes go back to how they were")
                keyButton("Accept", filled: true) { session.acceptExpression() }
                    .accessibilityHint("Keep the shaped notes as one undo step")
            }
        }
        .padding(14)
        .frame(width: 470)
        .background(Hardware.popover.ignoresSafeArea())
        .onAppear { s = session.expressionSettings }
        // Gone without Accept (the editor closed, another track picked): the notes go back.
        .onDisappear { if session.expressionOpen { session.cancelExpression() } }
        .onChange(of: s) { session.setExpression($0) }
    }

    // MARK: Parts

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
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
            knobHeader
            knobRow("Time", strength: $s.startTimeStrength, tension: $s.startTimeTension,
                    strengthText: String(format: "%.2f beat", s.startTimeStrength * NoteExpression.maxSpreadBeats))
            knobRow("Velocity", strength: $s.velocityStrength, tension: $s.velocityTension,
                    strengthText: String(format: "−%.0f %%", s.velocityStrength * 80))
            VStack(alignment: .leading, spacing: 8) {
                lampToggle("Preserve end", on: s.preserveEnd) { s.preserveEnd.toggle() }
                lampToggle("Trigger ahead", on: s.triggerAhead) { s.triggerAhead.toggle() }
            }
            .padding(.top, 2)
        }
    }

    private var endPanel: some View {
        panel(title: "End", on: s.endOn, toggle: { s.endOn.toggle() }) {
            knobHeader
            knobRow("Time", strength: $s.endTimeStrength, tension: $s.endTimeTension,
                    strengthText: String(format: "%.2f beat", s.endTimeStrength * NoteExpression.maxSpreadBeats))
        }
    }

    private var expressionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("EXPRESSION").font(.system(size: 11, weight: .semibold)).kerning(1.5).foregroundStyle(Hardware.textSecondary)
            sliderRow("Humanize", value: $s.humanizeMs, range: NoteExpressionSettings.humanizeRange, unit: "ms")
            sliderRow("Strum", value: $s.strumMs, range: NoteExpressionSettings.strumRange, unit: "ms")
            sliderRow("Flam", value: $s.flamMs, range: NoteExpressionSettings.flamRange, unit: "ms")
            sliderRow("Swing", value: $s.swingPercent, range: NoteExpressionSettings.swingRange, unit: "%")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    /// A framed section with its lamp switch in the title (off dims the knobs, they still turn).
    private func panel<Content: View>(title: String, on: Bool, toggle: @escaping () -> Void,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            lampToggle(title, on: on, bold: true, action: toggle)
            VStack(alignment: .leading, spacing: 8) { content() }
                .opacity(on ? 1 : 0.45)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    private var knobHeader: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: 64)
            Text("STRENGTH").frame(width: 62)
            Text("TENSION").frame(width: 62)
        }
        .font(.system(size: 8, weight: .semibold)).kerning(1).foregroundStyle(Hardware.textSecondary)
        .accessibilityHidden(true)
    }

    private func knobRow(_ name: String, strength: Binding<Double>, tension: Binding<Double>, strengthText: String) -> some View {
        HStack(spacing: 0) {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 64, alignment: .leading)
            VirtualKnob(normalized: strength.wrappedValue, onChange: { strength.wrappedValue = min(1, max(0, $0)) },
                        valueText: strengthText, name: "\(name) strength",
                        cap: paletteWatch.control, fill: paletteWatch.accent, diameter: 40, defaultNormalized: 0)
                .frame(width: 62)
            VirtualKnob(normalized: (tension.wrappedValue + 1) / 2, onChange: { tension.wrappedValue = min(1, max(-1, $0 * 2 - 1)) },
                        valueText: String(format: "%+.0f", tension.wrappedValue * 100), name: "\(name) tension",
                        cap: paletteWatch.control, fill: Hardware.capGreen, diameter: 40, origin: 0.5, defaultNormalized: 0.5)
                .frame(width: 62)
        }
    }

    private func sliderRow(_ name: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        let span = range.upperBound - range.lowerBound
        return HStack(spacing: 10) {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 76, alignment: .leading)
            AltHSlider(value: (value.wrappedValue - range.lowerBound) / span,
                       onChange: { value.wrappedValue = (range.lowerBound + $0 * span).rounded() },
                       fill: paletteWatch.accent, defaultValue: 0, thumb: 18, name: name,
                       valueText: { String(format: "%.0f \(unit)", range.lowerBound + $0 * span) })
            ExpressionNumberField(value: value, range: range, unit: unit, name: name)
        }
    }

    private func lampToggle(_ title: String, on: Bool, bold: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle().fill(on ? paletteWatch.accent : paletteWatch.well)
                    .overlay(Circle().strokeBorder(paletteWatch.divider, lineWidth: 1))
                    .frame(width: 14, height: 14)
                Text(title).font(.system(size: bold ? 13 : 12, weight: bold ? .semibold : .regular)).foregroundStyle(Hardware.textPrimary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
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
        .frame(width: 84, height: 30)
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
