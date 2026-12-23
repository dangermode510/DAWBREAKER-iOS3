// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Quick Quantize: the rules (Editors/QuickQuantizeWindow.swift draws the window)
//
// Quick Quantize… in the piano roll's menu quantizes the selected notes (all of them when none is selected) to the
// roll's Snap at once, and opens the Quick Quantize window over the workspace with the same
// settings as a region's Quantize (Model/RegionQuantize.swift): Grid, Strength, Swing, Range,
// Flam, Velocity, Length and Classic / Smart. Every change previews on the notes; Accept
// keeps them as one undo step "Quantize"; ✕ (or ⌘W) puts the notes back as they were.
//
// Unlike a region's Quantize, which changes only how the region plays, this window writes the
// notes themselves. It changes only the target notes' timing, length and velocity, in place by
// ID: it never adds, removes or re-pitches a note. Pure: no SwiftUI, no Session. Run on Linux by
// tools/quickquantize/check.sh.

enum QuickQuantize {
    /// The grids the window offers: every Quantize grid except Off.
    static let grids: [[QuantizeGrid]] = QuantizeGrid.groups.compactMap { g in
        let kept = g.filter { $0 != .off }
        return kept.isEmpty ? nil : kept
    }

    /// The grid whose step is `step` beats (the roll's Snap): a note, triplet or tuplet grid
    /// that matches exactly, else the nearest straight note grid. Never a swing grid.
    static func grid(forStep step: Double) -> QuantizeGrid {
        let target = step > 0 ? step : 0.25
        let plain = QuantizeGrid.allCases.filter { $0 != .off && !$0.rawValue.hasPrefix("swing") }
        if let exact = plain.first(where: { abs($0.stepBeats! - target) < 1e-9 }) { return exact }
        let straight: [QuantizeGrid] = [.note1, .note2, .note4, .note8, .note16, .note32, .note64]
        return straight.min { abs(log2($0.stepBeats! / target)) < abs(log2($1.stepBeats! / target)) } ?? .note16
    }

    /// The window's settings: the region parameters' quantize values on `grid`, every playback
    /// row (Transpose, Velocity, Dynamics, Gate Time, Delay) left neutral.
    static func settings(_ kept: RegionParameters, grid: QuantizeGrid) -> RegionParameters {
        var p = RegionParameters()
        p.quantize = grid == .off ? .note16 : grid
        p.qSwing = kept.qSwing
        p.qStrength = kept.qStrength
        p.qRange = kept.qRange
        p.qFlam = kept.qFlam
        p.qVelocity = kept.qVelocity
        p.qLength = kept.qLength
        p.qAlgorithm = kept.qAlgorithm
        return p
    }

    /// `notes` with the targets quantized by `p` (song beat of content beat 0 = `base`). Same
    /// notes, same order, same IDs and pitches; notes not in `targets` are untouched.
    static func apply(_ p: RegionParameters, to notes: [MidiNote], targets: Set<UUID>, base: Double) -> [MidiNote] {
        let picked = notes.filter { targets.contains($0.id) }
        guard !picked.isEmpty else { return notes }
        let moved = RegionQuantize.apply(picked, base: base, settings(p, grid: p.quantize))
        let byID = Dictionary(moved.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return notes.map { byID[$0.id] ?? $0 }
    }
}

// MARK: - The window's size rules (Editors/QuickQuantizeWindow.swift)
//
// Moves and resizes like every floating window (WindowFrames in Model/PluginWindowLayout.swift).
// The controls reflow to its width: Grid + Algorithm beside the sliders (`two`), or one column.

enum QuickQuantizeGeometry {
    static let titleHeight: CGFloat = 44
    static let edge: CGFloat = 14
    static let minimumSize = CGSize(width: 300, height: 220)
    static let gap: CGFloat = 10
    /// Grid and Algorithm column, and the sliders' column, at their narrowest.
    static let gridColumn: CGFloat = 220
    static let sliderColumn: CGFloat = 320

    enum Flow: Equatable { case two, one }

    static func flow(for width: CGFloat) -> Flow {
        width >= gridColumn + sliderColumn + gap ? .two : .one
    }

    /// Column widths in the two-column layout: the extra width shared 35 / 65 %.
    static func columns(_ width: CGFloat) -> (grid: CGFloat, sliders: CGFloat) {
        let extra = max(0, width - (gridColumn + sliderColumn + gap))
        return (gridColumn + extra * 0.35, sliderColumn + extra * 0.65)
    }

    /// The first open: wide enough for two columns (as much as fits), low in the workspace.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(gridColumn + sliderColumn + gap + 2 * edge + 40, bounds.width)
        let h = min(380, bounds.height)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}
