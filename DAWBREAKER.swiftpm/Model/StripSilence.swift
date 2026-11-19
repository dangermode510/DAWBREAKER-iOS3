// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Strip Silence (Ctrl-X): the rules
//
// Ctrl-X opens the Strip Silence window on the selected audio clips (UI/StripSilenceWindow.swift).
// Each clip is read as it plays (its stretch, its gain) in short blocks; every stretch louder
// than the Threshold is kept, the quiet between is cut out. A sound shorter than Minimum Region
// is dropped (a click, a breath), quiet gaps shorter than Pre-Attack + Post-Release are bridged,
// each kept part opens Pre-Attack before the sound and closes Post-Release after it, and every
// cut edge gets a short Fade so nothing clicks. The clip's own fades stay on its own start and
// end. Moving a control redraws the cut-out parts over the clips at once; Accept (or Ctrl-X
// again) splits every clip into its kept parts as one undo step. Pure (no UIKit) so
// tools/stripsilence/check.sh runs it on Linux.

struct StripSilenceSettings: Equatable, Codable {
    /// dBFS: blocks at or over it are sound.
    var thresholdDB: Double = -40
    /// A sound shorter than this is dropped (ms).
    var minimumRegionMs: Double = 100
    /// Each kept part opens this long before its sound (ms).
    var preAttackMs: Double = 20
    /// And closes this long after it (ms).
    var postReleaseMs: Double = 150
    /// The fade on every new cut edge (ms).
    var fadeMs: Double = 5

    static let thresholdRange: ClosedRange<Double> = -80...0
    static let minimumRegionRange: ClosedRange<Double> = 0...2000
    static let preAttackRange: ClosedRange<Double> = 0...500
    static let postReleaseRange: ClosedRange<Double> = 0...2000
    static let fadeRange: ClosedRange<Double> = 0...50

    /// Every value inside its range (a saved copy from an older build, a typed number).
    var clamped: StripSilenceSettings {
        func c(_ v: Double, _ r: ClosedRange<Double>) -> Double { v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : r.lowerBound }
        var s = self
        s.thresholdDB = c(thresholdDB, Self.thresholdRange)
        s.minimumRegionMs = c(minimumRegionMs, Self.minimumRegionRange)
        s.preAttackMs = c(preAttackMs, Self.preAttackRange)
        s.postReleaseMs = c(postReleaseMs, Self.postReleaseRange)
        s.fadeMs = c(fadeMs, Self.fadeRange)
        return s
    }
}

/// One kept part, in seconds from the start of what was read.
struct SilenceSpan: Equatable {
    var start: Double
    var end: Double
    var length: Double { end - start }
}

enum StripSilence {
    /// A clip's loudness, block by block: the loudest |sample| of either channel in each block
    /// (gain applied), `blockSeconds` long, the first block starting `origin` seconds from the
    /// clip's start (it may begin a little before it), over `total` seconds of clip.
    struct Levels: Equatable {
        var peaks: [Float]
        var blockSeconds: Double
        var origin: Double
        var total: Double
    }

    /// The parts to keep, in seconds from the clip's start, in order, never overlapping.
    static func keep(_ levels: Levels, _ settings: StripSilenceSettings) -> [SilenceSpan] {
        let s = settings.clamped
        let total = max(0, levels.total)
        guard total > 0, levels.blockSeconds > 0 else { return [] }
        let threshold = Float(pow(10, s.thresholdDB / 20))
        // 1. Runs of blocks at or over the threshold.
        var runs: [SilenceSpan] = []
        var runStart: Int? = nil
        for (i, p) in levels.peaks.enumerated() {
            if p >= threshold {
                if runStart == nil { runStart = i }
            } else if let a = runStart {
                runs.append(span(a, i, levels)); runStart = nil
            }
        }
        if let a = runStart { runs.append(span(a, levels.peaks.count, levels)) }
        // 2. Quiet gaps shorter than Pre-Attack + Post-Release are bridged (the parts would overlap).
        let pre = s.preAttackMs / 1000, post = s.postReleaseMs / 1000
        var merged: [SilenceSpan] = []
        for r in runs {
            if let last = merged.last, r.start - last.end < pre + post {
                merged[merged.count - 1].end = r.end
            } else {
                merged.append(r)
            }
        }
        // 3. Sounds shorter than Minimum Region are dropped.
        let minimum = s.minimumRegionMs / 1000
        merged.removeAll { $0.length < minimum - 1e-9 }
        // 4. Each part opens Pre-Attack early and closes Post-Release late, inside the clip.
        var out: [SilenceSpan] = []
        for r in merged {
            let a = max(0, r.start - pre), b = min(total, r.end + post)
            guard b > a else { continue }
            if let last = out.last, a <= last.end { out[out.count - 1].end = max(last.end, b) }
            else { out.append(SilenceSpan(start: a, end: b)) }
        }
        return out
    }

    private static func span(_ a: Int, _ b: Int, _ l: Levels) -> SilenceSpan {
        let start = max(0, l.origin + Double(a) * l.blockSeconds)
        let end = min(l.total, l.origin + Double(b) * l.blockSeconds)
        return SilenceSpan(start: start, end: max(start, end))
    }

    /// Nothing would be cut: one part covering the whole clip (a hair either side allowed).
    static func keepsWhole(_ parts: [SilenceSpan], total: Double) -> Bool {
        parts.count == 1 && parts[0].start <= 1e-4 && parts[0].end >= total - 1e-4
    }

    /// Seconds cut out of a clip `total` seconds long.
    static func removedSeconds(_ parts: [SilenceSpan], total: Double) -> Double {
        max(0, total - parts.reduce(0) { $0 + $1.length })
    }

    /// The clips `region` becomes: one per kept part (seconds from the clip's start, at
    /// `secondsPerBeat`). The first keeps the clip's ID. A part that starts at the clip's start
    /// keeps the clip's fade-in, one that ends at its end keeps its fade-out; every cut edge gets
    /// `fadeMs`. No parts: the clip was all quiet and goes. Nothing cut: the clip as it was.
    static func pieces(of region: Region, parts: [SilenceSpan], secondsPerBeat: Double, fadeMs: Double,
                       newID: () -> UUID = UUID.init) -> [Region] {
        guard secondsPerBeat > 0 else { return [region] }
        let total = region.lengthBeats * secondsPerBeat
        if keepsWhole(parts, total: total) { return [region] }
        let fade = max(0, fadeMs) / 1000 / secondsPerBeat
        var out: [Region] = []
        for p in parts {
            let a = region.startBeats + p.start / secondsPerBeat
            let b = region.startBeats + p.end / secondsPerBeat
            guard b - a >= Region.minimumPieceBeats - 1e-9 else { continue }
            // Cut like the Scissors (Model/Regions.swift › split): the audio stays where it plays.
            var r = region
            r.startBeats = a
            r.lengthBeats = b - a
            r.offsetBeats = region.offsetBeats + (a - region.startBeats)
            if !out.isEmpty { r.id = newID() }
            let atStart = p.start <= 1e-4, atEnd = p.end >= total - 1e-4
            let half = r.lengthBeats / 2
            r.fadeInBeats = min(atStart ? region.fadeInBeats : fade, half)
            r.fadeOutBeats = min(atEnd ? region.fadeOutBeats : fade, half)
            out.append(r)
        }
        return out
    }
}

/// The Strip Silence window's size and place (UI/StripSilenceWindow.swift).
enum StripSilenceGeometry {
    static let titleHeight: CGFloat = 44
    static let edge: CGFloat = 14
    static let gap: CGFloat = 10
    static let minimumSize = CGSize(width: 320, height: 240)

    /// The first open: one column of sliders, centred in the workspace.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(420, bounds.width), h = min(400, bounds.height)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}
