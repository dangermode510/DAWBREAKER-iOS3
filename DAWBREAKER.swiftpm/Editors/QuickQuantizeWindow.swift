// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The piano roll's Quick Quantize window
//
// Quick Quantize… quantizes the selected notes (all of them when none is selected) to the roll's Snap and
// opens this floating window on them, built like Strum & Expression (Editors/NoteExpressionWindow
// .swift): the same glass, title bar, ✕, Reset / Accept, move and resize. GRID: the common grids
// as keys, the full list (notes, triplets, swing A–F, tuplets) in the menu beside them, and
// Classic / Smart. AMOUNT: Strength, Swing, Range, Flam, Velocity and Length sliders with typed
// values. Every move previews on the notes at once; Accept keeps them as one undo
// step, Reset puts the Q- values back to their defaults on the same grid, ✕ or ⌘W closes and
// puts the notes back. The rules are in Model/QuickQuantize.swift (RegionQuantize does the maths).
//
// The window moves and resizes like every floating window (UI/FloatingWindowChrome.swift) and
// remembers where it was left (Session.quickQuantizeFrame). The controls reflow to its width:
//
//   two   Grid + algorithm | sliders + Reset / Accept
//   one   everything in one column
//
// Shorter than its controls, it scrolls them; nothing is cut off. It keeps its own copy of the
// settings (it does not watch the session, which changes on every preview).

/// Draws the window while it is open; takes no touches outside the window itself.
struct QuickQuantizeLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if session.quickQuantizeOpen && !session.popUpsHidden {
                QuickQuantizeWindow(session: session, scope: scope, bounds: geo.size)
                    .transition(.popUpWindow(edge: .trailing))
            }
        }
        .motion(.window, open: session.quickQuantizeOpen)
        .motion(.window, open: !session.popUpsHidden)
    }

    /// "4 selected notes" / "All 12 notes", from the notes as they were when the window opened.
    private var scope: String {
        guard let b = session.quickQuantizeBase else { return "" }
        let n = b.targets.count
        return n == b.notes.count ? "All \(n) notes" : "\(n) selected note\(n == 1 ? "" : "s")"
    }
}

struct QuickQuantizeWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let scope: String
    let bounds: CGSize
    @State private var s = RegionParameters()

    private typealias G = QuickQuantizeGeometry
    private static let gap = QuickQuantizeGeometry.gap
    /// The grids on keys (the rest are in the menu).
    private static let quickGrids: [QuantizeGrid] = [.note4, .note8, .note16, .note32, .triplet8, .triplet16, .swing16C, .swing8C]

    private var saved: CGRect {
        G.clamp(session.quickQuantizeFrame ?? G.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        FloatingWindowFrame(frame: saved,
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.edge,
                                                   grip: .soft, name: "Quick Quantize"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.quickQuantizeFrame = $0 }) { f, mover in
            window(f, mover)
        }
        .onAppear { s = session.quickQuantizeSettings }
        // Gone without Accept (the editor closed): the notes go back. Hidden by Shift-V it stays
        // open with its changes and comes back as it was.
        .onDisappear { if session.quickQuantizeOpen && !session.popUpsHidden { session.cancelQuickQuantize() } }
        .onChange(of: s) { if $0 != session.quickQuantizeSettings { session.setQuickQuantize($0) } }
        .onChange(of: bounds) { _ in
            if let r = session.quickQuantizeFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.quickQuantizeFrame = c }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = 12
        let width = f.width - 2 * G.edge
        return VStack(spacing: 0) {
            titleBar(mover)
            ViewThatFits(in: .vertical) {
                controls(width)
                ScrollView(.vertical) { controls(width) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped().dawMenuClip().contentShape(Rectangle())
            .padding(.horizontal, G.edge)
            .padding(.bottom, G.edge)
        }
        .frame(width: f.width, height: f.height)
        .windowBody(corner: corner)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
        .shieldsGestures()
        .floatingWindow(.window(.quantize))
        .windowShade(corner: corner, opacity: 0.5, radius: 18, y: 8)
    }

    // MARK: Layouts

    @ViewBuilder private func controls(_ width: CGFloat) -> some View {
        switch G.flow(for: width) {
        case .two:
            let c = G.columns(width)
            HStack(alignment: .top, spacing: Self.gap) {
                gridPanel.frame(width: c.grid)
                VStack(spacing: Self.gap) {
                    amountPanel
                    actionRow
                }
                .frame(width: c.sliders)
            }
            .padding(.top, Self.gap)
        case .one:
            VStack(alignment: .leading, spacing: Self.gap) {
                gridPanel
                amountPanel
                actionRow
            }
            .frame(width: width)
            .padding(.top, Self.gap)
        }
    }

    // MARK: Parts

    private func titleBar(_ mover: WindowMover) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text("Quick Quantize").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(scope).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            HelpButton(window: "Quick Quantize")
            Spacer(minLength: 4)
            Button { session.cancelQuickQuantize() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close and put the notes back")
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Quantize window. Drag to move")
    }

    private var gridPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("GRID")
            // The full list, grouped like the region menu's Quantize.
            Menu {
                ForEach(Array(QuickQuantize.grids.enumerated()), id: \.offset) { i, group in
                    if i > 0 { Divider() }
                    ForEach(group, id: \.self) { g in
                        Button { s.quantize = g } label: {
                            if g == s.quantize { Label(g.label, systemImage: "checkmark") } else { Text(g.label) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(s.quantize.label).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Hardware.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(paletteWatch.well))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(paletteWatch.divider, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Grid")
            .accessibilityValue(s.quantize.label)
            // The common grids, one tap each.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(Self.quickGrids, id: \.self) { g in
                    chip(Self.short(g), on: s.quantize == g, name: g.label) { s.quantize = g }
                }
            }
            heading("ALGORITHM").padding(.top, 2)
            HStack(spacing: 6) {
                ForEach(QuantizeAlgorithm.allCases, id: \.self) { a in
                    chip(a == .classic ? "Classic" : "Smart", on: s.qAlgorithm == a, name: a.label) { s.qAlgorithm = a }
                }
            }
            Text(s.qAlgorithm.detail)
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    private var amountPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("AMOUNT")
            sliderRow("Strength", value: $s.qStrength, range: RegionParameters.qStrengthRange, unit: "%", defaultValue: 100)
            sliderRow("Swing", value: $s.qSwing, range: RegionParameters.qSwingRange, unit: "%", defaultValue: 50)
            sliderRow("Range", value: $s.qRange, range: RegionParameters.qRangeRange, unit: "tick", defaultValue: 0)
            sliderRow("Flam", value: $s.qFlam, range: RegionParameters.qFlamRange, unit: "tick", defaultValue: 0)
            sliderRow("Velocity", value: $s.qVelocity, range: RegionParameters.qVelocityRange, unit: "%", defaultValue: 0)
            sliderRow("Length", value: $s.qLength, range: RegionParameters.qLengthRange, unit: "%", defaultValue: 0)
            Text("Moves only the selected notes' timing, length and velocity; never adds a note.")
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
    }

    private var actionRow: some View {
        HStack(spacing: Self.gap) {
            keyButton("Reset", filled: false) { s = QuickQuantize.settings(RegionParameters(), grid: s.quantize) }
                .accessibilityHint("Strength, swing and the rest back to their defaults on the same grid")
            keyButton("Accept", filled: true) { session.acceptQuickQuantize() }
                .accessibilityHint("Keep the quantized notes as one undo step")
        }
    }

    // MARK: Controls

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).kerning(1.5).foregroundStyle(Hardware.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// A grid key's short name: "1/16", "1/8 T", "1/16 Sw C".
    private static func short(_ g: QuantizeGrid) -> String {
        g.label.replacingOccurrences(of: " Note", with: "")
            .replacingOccurrences(of: #" Triplet \(.*\)"#, with: " T", options: .regularExpression)
            .replacingOccurrences(of: " Swing ", with: " Sw ")
    }

    private func chip(_ title: String, on: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(on ? Hardware.onAccent : Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Hardware.accent : Hardware.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? AccessibilityTraits([.isButton, .isSelected]) : .isButton)
    }

    private func sliderRow(_ label: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String, defaultValue: Int) -> some View {
        let lo = Double(range.lowerBound), span = Double(range.upperBound - range.lowerBound)
        let typed = Binding<Double>(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) })
        return HStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1)
                .frame(width: 70, alignment: .leading)
            AltHSlider(value: (Double(value.wrappedValue) - lo) / span,
                       onChange: { value.wrappedValue = Int((lo + $0 * span).rounded()) },
                       fill: paletteWatch.accent,
                       defaultValue: (Double(defaultValue) - lo) / span,
                       thumb: 18, name: label,
                       valueText: { String(format: "%.0f \(unit)", lo + $0 * span) })
                .frame(height: 28)
            ExpressionNumberField(value: typed, range: lo...Double(range.upperBound), unit: unit, name: label)
        }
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
