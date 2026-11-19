// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER: the waveform's zoom (pure rules)
//
// Which part of the sound the waveform shows, as fractions of the sound (`lo` … `lo + span`).
// Pinch (fingers or trackpad) and ⌥-scroll zoom around the fingers / pointer, so what is under them
// stays under them; − / + halve and double around the PLAY head when it is in view (else the
// middle); FIT shows the whole sound. Zoomed, a two-finger swipe (or a drag on the waveform away
// from the selected chop's handles) moves through the sound, and PLAY's head pages the view on
// when it runs off the right edge. The closest zoom shows `fewestFrames` samples across.
//
// The coloured overview has `overviewColumns` columns across the whole sound; once a zoomed view
// is finer than that, `detail` reads each point's peak from the sound itself (colour from the
// overview), so the waveform keeps full detail at every zoom. Checked by R CHOP (zoom).

struct ChopZoom: Equatable {
    var lo = 0.0
    var span = 1.0

    var hi: Double { lo + span }
    var isZoomed: Bool { span < 0.999_999 }

    /// The closest zoom: this many samples across the waveform.
    static let fewestFrames = 64.0
    /// What − / + zoom by.
    static let zoomStep = 2.0
    /// The coloured overview's columns across the whole sound (Engine/ChopAudio.swift).
    static let overviewColumns = 6400

    /// Where fraction `f` of the sound is across a view `width` wide starting at `minX`.
    @inline(__always) func x(_ f: Double, minX: Double = 0, width: Double) -> Double {
        minX + (f - lo) / max(span, 1e-12) * width
    }

    /// The fraction of the sound at `x` (kept inside the sound).
    @inline(__always) func fraction(atX x: Double, minX: Double = 0, width: Double) -> Double {
        min(max(lo + (x - minX) / max(width, 1e-9) * span, 0), 1)
    }

    /// Zoom by `scale` (> 1 in), keeping the point `around` (0 … 1 across the view) where it is.
    mutating func zoom(by scale: Double, around: Double, frames: Int) {
        guard scale.isFinite, scale > 0 else { return }
        let a = min(max(around.isFinite ? around : 0.5, 0), 1)
        let pivot = lo + a * span
        let newSpan = min(max(span / scale, ChopZoom.minSpan(frames: frames)), 1)
        move(lo: pivot - a * newSpan, span: newSpan)
    }

    /// The narrowest view for a sound of `frames` (the whole sound when it is shorter).
    static func minSpan(frames: Int) -> Double {
        frames > 0 ? min(1, fewestFrames / Double(frames)) : 1
    }

    /// − / + : where they zoom around (0 … 1 across the view): PLAY's head when it is in view,
    /// else the middle.
    func keyAnchor(head: Double?) -> Double {
        guard let h = head, h >= lo, h <= hi, span > 0 else { return 0.5 }
        return (h - lo) / span
    }

    /// Slide by part of the view (1 = a whole view to the right).
    mutating func pan(byViewFraction d: Double) {
        guard d.isFinite else { return }
        move(lo: lo + d * span)
    }

    /// Put the view's left edge at `newLo`, kept inside the sound.
    mutating func move(lo newLo: Double, span newSpan: Double? = nil) {
        let s = min(max(newSpan ?? span, 1e-9), 1)
        lo = min(max(newLo.isFinite ? newLo : 0, 0), 1 - s)
        span = s
    }

    /// PLAY's head ran out of the view: the view pages on so it is in view again, a little in
    /// from the left edge. Unzoomed (or the head in view) nothing moves.
    mutating func follow(_ head: Double) {
        guard isZoomed, head.isFinite, head < lo || head > hi else { return }
        move(lo: head - span * 0.05)
    }

    /// The selected chop (`start` … `end`) is out of view (another pad picked, ← / → moved its
    /// cut): the view moves to show its start, a little in from the left edge. In view: nothing.
    mutating func reveal(start: Double, end: Double) {
        guard isZoomed, start.isFinite, end.isFinite, end > start else { return }
        if start >= lo && start <= hi { return }
        move(lo: start - span * 0.1)
    }

    /// The zoom as the face shows it (×1, ×2, ×16…).
    var label: String {
        let z = 1 / max(span, 1e-9)
        return z < 9.95 ? String(format: "×%.1f", z).replacingOccurrences(of: ".0", with: "") : String(format: "×%.0f", z)
    }

    /// The overview columns `a ..< b` under view column `c` of `columns`, for an overview of `n`
    /// columns (at least one column each).
    func overviewRange(column c: Int, of columns: Int, n: Int) -> Range<Int> {
        guard n > 0, columns > 0 else { return 0..<0 }
        let f0 = lo + Double(c) / Double(columns) * span
        let f1 = lo + Double(c + 1) / Double(columns) * span
        let a = min(max(Int(f0 * Double(n)), 0), n - 1)
        let b = min(max(Int((f1 * Double(n)).rounded(.up)), a + 1), n)
        return a..<b
    }

    /// The view's own `columns` from the sound itself, when the overview (`base`) has fewer
    /// columns than that across the view; nil = draw from the overview. Each column is the peak of
    /// its samples (both sides), coloured by the overview at its place.
    func detail(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, columns: Int,
                base: ChopSlicer.Overview) -> ChopSlicer.Overview? {
        let n = base.peaks.count
        guard frames > 1, columns > 0, n > 0, Double(n) * span < Double(columns) else { return nil }
        var peaks = [Float](repeating: 0, count: columns)
        var hues = [Float](repeating: 0, count: columns)
        let total = Double(frames)
        for c in 0..<columns {
            let f0 = lo + Double(c) / Double(columns) * span
            let f1 = lo + Double(c + 1) / Double(columns) * span
            let a = min(max(Int(f0 * total), 0), frames - 1)
            let b = min(max(Int((f1 * total).rounded(.up)), a + 1), frames)
            var pk: Float = 0
            for i in a..<b { pk = max(pk, abs(left[i]), abs(right[i])) }
            peaks[c] = pk
            hues[c] = base.hues[min(max(Int((f0 + f1) * 0.5 * Double(n)), 0), n - 1)]
        }
        return ChopSlicer.Overview(peaks: peaks, hues: hues)
    }
}
