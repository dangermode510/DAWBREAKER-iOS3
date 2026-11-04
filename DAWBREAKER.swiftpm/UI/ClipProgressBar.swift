// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Progress drawn on the clip
//
// While a region-menu job runs (Tempo Detect, Pitch Detection, Key Detect, Match Track Tempo,
// Track Match, Stem Separation, MIDI Extraction…), the region shows a bar along its bottom,
// inside its own frame: the job's name, a fill for how far it is, the percent, and a spinner
// while a step can't say how far it is. It goes away when the job ends. Taps pass through.
// The state is `Session.regionProgress(for:)` (Model/ClipAnalysis.swift).

struct ClipProgressBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let progress: RegionProgress
    /// The region's width: the name and percent drop out when there is no room for them.
    let width: CGFloat

    static let height: CGFloat = 16

    var body: some View {
        let fraction = progress.fraction.map { min(max($0, 0), 1) }
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.65))
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 3).fill(Hardware.accent)
                    .frame(width: g.size.width * CGFloat(fraction ?? 0))
            }
            HStack(spacing: 4) {
                if fraction == nil || fraction == 0 {
                    ProgressView().controlSize(.mini).tint(Hardware.textPrimary).scaleEffect(0.6)
                        .frame(width: 10, height: 10)
                }
                if width > 70 {
                    Text(progress.title).font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Hardware.textPrimary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let fraction, width > 40 {
                    Text("\(Int(fraction * 100)) %").font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Hardware.textPrimary).lineLimit(1)
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(height: Self.height)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.title)
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "working")
    }
}
