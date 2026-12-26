// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Automatic analysis readouts
//
//   AutoAnalysisBar          on an audio region: the background work on its file ("BPM · KEY",
//                            "STEMS 40 %", "STEMS PAUSED" while the song plays; a cycle
//                            excerpt's split too), drawn like the region menu's progress bar,
//                            inside the region's bottom edge
//   LibraryAnalysisReadout   on a Library Loops / Samples row, in its own slot at the right:
//                            "F DOR · 124 BPM" once known, the work while it runs; asks for the
//                            analysis of a sound imported before this existed when its row shows
// Both watch only Model/AudioAnalysisCenter.swift, so its progress redraws them alone.

struct AutoAnalysisBar: View {
    @ObservedObject private var center = AudioAnalysisCenter.shared
    let url: URL
    let width: CGFloat

    var body: some View {
        if let s = center.shownStatus(url) {
            ClipProgressBar(progress: RegionProgress(title: s.title, fraction: s.fraction), width: width)
        }
    }
}

struct LibraryAnalysisReadout: View {
    @Environment(\.libraryFlat) private var flat
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject private var center = AudioAnalysisCenter.shared
    let url: URL
    /// A tempo in the file's name, shown until the analysis is in.
    let nameTempo: Int?

    /// The slot's width: the longest readout ("C# MNP · 128.5 BPM") fits, so rows never shift.
    static let slot: CGFloat = 132

    var body: some View {
        let _ = center.resultsVersion
        let status = center.status[AudioAnalysisCenter.key(url)]
        let result = center.result(for: url)
        Text(Self.text(result: result, status: status, nameTempo: nameTempo))
            .font(Hardware.readout(10))
            .foregroundStyle(status == nil ? Hardware.textSecondary : Hardware.accent)
            .lineLimit(flat ? nil : 1).fixedSize(horizontal: false, vertical: flat)
            .frame(width: flat ? nil : Self.slot, alignment: flat ? .leading : .trailing)
            .onAppear { if result == nil && status == nil { center.analyse(url) } }
            .accessibilityLabel(Self.text(result: result, status: status, nameTempo: nameTempo))
    }

    static func text(result: FileAnalysis?, status: AudioAnalysisCenter.Status?, nameTempo: Int?) -> String {
        if let s = status, result == nil || s.phase != .waiting {
            return s.title + (s.fraction.map { " \(Int($0 * 100)) %" } ?? "")
        }
        if let result {
            let label = result.label
            return label.isEmpty ? "NO BPM · NO KEY" : label
        }
        return nameTempo.map { "\($0) BPM" } ?? ""
    }
}
