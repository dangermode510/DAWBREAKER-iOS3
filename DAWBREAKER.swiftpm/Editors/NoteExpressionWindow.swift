// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The piano roll's ⌘S window: strum and expression
//
// A floating window over the workspace that shapes the selected notes (all of them when none is
// selected): START (strum time and velocity ramp, each with strength and tension knobs), END (the
// notes letting go in turn), the option switches (Preserve End, Trigger Ahead, Chop Chords,
// Alternate Direction) and the EXPRESSION sliders (Humanize, Strum, Flam, Flam Velocity, Swing)
// with typed values. Every move previews on the notes at once; Accept keeps them as one undo
// step, Reset puts every control (and the notes) back, ✕ closes and puts the notes back.
// The rules are in Model/NoteExpression.swift; the session side is in Model/Session+Notes.swift.
//
// The window moves and resizes like every floating window (UI/FloatingWindowChrome.swift): drag
// the title bar to move it; drag its left, right or bottom edge, or the grip in its lower-right
// corner, to resize it. It stays inside the workspace and remembers where it was left
// (Session.expressionWindowFrame). The controls reflow to the window's width:
//
//   wide      Start | End + options + Reset / Accept | Expression, side by side
//   two       Start | End + options, with Expression and Reset / Accept across under them
//   one       everything in one column
//
// Panels and sliders stretch with the window. Where the window is shorter than its controls they
// scroll up and down; nothing is ever cut off.
//
// The window does not watch the session (it would redraw on every preview): it keeps its own
// copy of the settings and hands each change to `Session.setExpression`.

/// Draws the window while it is open. Fills the workspace but takes no touches outside the
/// window itself (the layer has no background of its own).
struct NoteExpressionLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if session.expressionOpen && !session.popUpsHidden {
                // Rises into place and sinks away (UI/Motion.swift).
                NoteExpressionWindow(session: session, scope: scope, bounds: geo.size)
                    .transition(.floatingWindow)
            }
        }
        .motion(.window, value: session.expressionOpen)
        .motion(.window, value: session.popUpsHidden)
        .motion(.window, value: session.editorTilesWindows)
    }

    /// "4 selected notes" / "All 12 notes", from the notes as they were when the window opened.
    private var scope: String {
        guard let b = session.expressionBase else { return "" }
        let n = b.targets.count
        return n == b.notes.count ? "All \(n) notes" : "\(n) selected note\(n == 1 ? "" : "s")"
    }
}

struct NoteExpressionWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    /// "4 selected notes" / "All 12 notes", worked out when the window opened.
    let scope: String
    let bounds: CGSize
    @State private var s = NoteExpressionSettings.neutral

    private typealias G = ExpressionWindowGeometry
    static let gap = ExpressionWindowGeometry.gap

    private var saved: CGRect {
        G.clamp(session.expressionWindowFrame ?? G.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        FloatingWindowFrame(frame: saved, tile: session.editorTile(.expression),
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.edge,
                                                   grip: .soft, name: "Strum and Expression"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.expressionWindowFrame = $0 }) { f, mover in
            window(f, mover)
        }
        .onAppear { s = session.expressionSettings }
        // Gone without Accept (the editor closed): the notes go back. Hidden by Shift-V it stays
        // open with its changes and comes back as it was.
        .onDisappear { if session.expressionOpen && !session.popUpsHidden { session.cancelExpression() } }
        .onChange(of: s) { session.setExpression($0) }
        .onChange(of: bounds) { _ in
            // Rotation or a panel opening: keep the window on screen.
            if let r = session.expressionWindowFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.expressionWindowFrame = c }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = ShellTheme.isAlternate ? 12 : 8
        let width = f.width - 2 * G.edge
        return VStack(spacing: 0) {
            titleBar(mover)
            // The first that fits whole; shorter than its controls, the window scrolls them.
            ViewThatFits(in: .vertical) {
                controls(width)
                ScrollView(.vertical) { controls(width) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped().dawMenuClip().contentShape(Rectangle())
            // The resize handles' margin: they never sit over a control.
            .padding(.horizontal, G.edge)
            .padding(.bottom, G.edge)
        }
        .frame(width: f.width, height: f.height)
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(paletteWatch.popover))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        // Soft rim (light top left, shade bottom right) like every soft surface in the shell.
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
        // Scrolls in here stay in here; menus behind never open through it (UI/GestureShield.swift).
        .shieldsGestures()
        // The shade is a shape behind the window (one pass), never a .shadow on the live controls.
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(paletteWatch.popover.shadow(.drop(color: .black.opacity(0.5), radius: 18, x: 0, y: 8)))
            .allowsHitTesting(false))
    }

    // MARK: Layouts

    /// The controls laid out for `width` (see the layouts at the top of the file).
    @ViewBuilder private func controls(_ width: CGFloat) -> some View {
        switch G.flow(for: width) {
        case .wide:
            let c = G.wideColumns(width)
            HStack(alignment: .top, spacing: Self.gap) {
                startPanel.frame(width: c.side)
                VStack(spacing: Self.gap) {
                    endPanel
                    optionPanel
                    actionRow
                }
                .frame(width: c.side)
                expressionPanel.frame(width: c.expression)
            }
            .padding(.top, Self.gap)
        case .two:
            let side = (width - Self.gap) / 2
            VStack(alignment: .leading, spacing: Self.gap) {
                HStack(alignment: .top, spacing: Self.gap) {
                    startPanel.frame(width: side)
                    VStack(spacing: Self.gap) {
                        endPanel
                        optionPanel
                    }
                    .frame(width: side)
                }
                expressionPanel
                actionRow
            }
            .frame(width: width)
            .padding(.top, Self.gap)
        case .one:
            VStack(alignment: .leading, spacing: Self.gap) {
                startPanel
                endPanel
                optionPanel
                expressionPanel
                actionRow
            }
            .frame(width: width)
            .padding(.top, Self.gap)
        }
    }

    // MARK: Parts

    /// The title bar: drag it to move the window.
    private func titleBar(_ mover: WindowMover) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text("Strum & Expression").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(scope).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            Spacer(minLength: 4)
            Button { session.cancelExpression() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close without changing the notes")
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Strum and Expression window. Drag to move")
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
