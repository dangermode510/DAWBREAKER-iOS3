// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Ctrl-X: the Strip Silence window
//
// Built like Quick Quantize (Editors/QuickQuantizeWindow.swift): the same glass, title bar, ✕,
// Reset / Accept, move and resize, remembered place (Session.stripSilenceFrame). One column:
// Threshold, Minimum Region, Pre-Attack, Post-Release and Fade sliders with typed values, then
// a line saying what Accept will do. Every move redraws the parts to be cut out, dimmed over the
// clips in the Tracks area; nothing in the song changes until Accept (or Ctrl-X again), which
// splits each clip into its kept parts as one undo step. ✕ or ⌘W closes and leaves the clips.
// Rules: Model/StripSilence.swift; the work: Model/Session+StripSilence.swift. Shorter than its
// controls, it scrolls them; nothing is cut off.

/// Draws the window while it is open; takes no touches outside the window itself.
struct StripSilenceLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if session.stripSilenceOpen && !session.popUpsHidden {
                StripSilenceWindow(session: session, bounds: geo.size)
                    .transition(.popUpWindow(edge: .trailing))
            }
        }
        .motion(.window, open: session.stripSilenceOpen)
        .motion(.window, open: !session.popUpsHidden)
    }
}

struct StripSilenceWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let bounds: CGSize
    /// Its own copy of the settings (the session publishes on every preview).
    @State private var s = StripSilenceSettings()
    /// What Accept will do, re-read only when the kept parts change (not on every session publish).
    @State private var summary = ""

    private typealias G = StripSilenceGeometry

    private var saved: CGRect {
        G.clamp(session.stripSilenceFrame ?? G.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        FloatingWindowFrame(frame: saved,
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.edge,
                                                   grip: .soft, name: "Strip Silence"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.stripSilenceFrame = $0 }) { f, mover in
            window(f, mover)
        }
        .onAppear { s = session.stripSilenceSettings }
        .onChange(of: s) { if $0 != session.stripSilenceSettings { session.setStripSilence($0) } }
        .onChange(of: bounds) { _ in
            if let r = session.stripSilenceFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.stripSilenceFrame = c }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = 12
        return VStack(spacing: 0) {
            titleBar(mover)
            ViewThatFits(in: .vertical) {
                controls
                ScrollView(.vertical) { controls }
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
        .floatingWindow(.window(.stripSilence))
        .windowShade(corner: corner, opacity: 0.5, radius: 18, y: 8)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: G.gap) {
            VStack(alignment: .leading, spacing: 8) {
                heading("DETECT")
                sliderRow("Threshold", value: $s.thresholdDB, range: StripSilenceSettings.thresholdRange, unit: "dB", defaultValue: -40)
                sliderRow("Min Region", value: $s.minimumRegionMs, range: StripSilenceSettings.minimumRegionRange, unit: "ms", defaultValue: 100)
                heading("EDGES").padding(.top, 2)
                sliderRow("Pre-Attack", value: $s.preAttackMs, range: StripSilenceSettings.preAttackRange, unit: "ms", defaultValue: 20)
                sliderRow("Post-Release", value: $s.postReleaseMs, range: StripSilenceSettings.postReleaseRange, unit: "ms", defaultValue: 150)
                sliderRow("Fade", value: $s.fadeMs, range: StripSilenceSettings.fadeRange, unit: "ms", defaultValue: 5)
                Text(summary.isEmpty ? " " : summary)
                    .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(summary)
                    .onReceive(session.$stripSilencePreview) { _ in
                        // After the publish lands (the receive comes as it is about to change).
                        DispatchQueue.main.async { summary = Self.summaryText(session.stripSilenceSummary) }
                    }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.panel))
            HStack(spacing: G.gap) {
                keyButton("Reset", filled: false) { s = StripSilenceSettings() }
                    .accessibilityHint("Every control back to its default")
                keyButton("Accept", filled: true) { session.acceptStripSilence() }
                    .accessibilityHint("Cut the clips into their kept parts as one undo step")
            }
        }
        .padding(.top, G.gap)
    }

    /// "Keeps 12 parts of 3 clips · cuts 4.2 s"
    private static func summaryText(_ m: (parts: Int, removedSeconds: Double, clips: Int)) -> String {
        let clips = m.clips == 1 ? "1 clip" : "\(m.clips) clips"
        return "Keeps \(m.parts) part\(m.parts == 1 ? "" : "s") of \(clips) · cuts \(String(format: "%.1f", m.removedSeconds)) s"
    }

    private func titleBar(_ mover: WindowMover) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text("Strip Silence").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text("Ctrl-X keeps").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            HelpButton(window: "Strip Silence")
            Spacer(minLength: 4)
            Button { session.cancelStripSilence() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close and leave the clips as they are")
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Strip Silence window. Drag to move")
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).kerning(1.5).foregroundStyle(Hardware.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func sliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String, defaultValue: Double) -> some View {
        let lo = range.lowerBound, span = range.upperBound - range.lowerBound
        let whole = Binding<Double>(get: { value.wrappedValue.rounded() }, set: { value.wrappedValue = min(max($0.rounded(), lo), range.upperBound) })
        return HStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.85)
                .frame(width: 92, alignment: .leading)
            AltHSlider(value: (value.wrappedValue - lo) / span,
                       onChange: { value.wrappedValue = (lo + $0 * span).rounded() },
                       fill: paletteWatch.accent,
                       defaultValue: (defaultValue - lo) / span,
                       thumb: 18, name: label,
                       valueText: { String(format: "%.0f \(unit)", lo + $0 * span) })
                .frame(height: 28)
            ExpressionNumberField(value: whole, range: range, unit: unit, name: label)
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
