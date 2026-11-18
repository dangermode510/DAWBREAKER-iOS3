// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Clip gain: one static level per audio clip
//
// Every audio clip carries its own gain (`Region.gainDecibels`), applied to its samples as they
// are read (Engine/AudioGraph.swift › mixRegion), so it lands before the track's plug-ins and
// fader, in playback, bounces and exports alike. It is set three ways: the small fader badge at
// the clip's bottom-left (drag up / down), the Clip Gain tool (drag up / down anywhere on an
// audio clip) and the Inspector's Gain field; the clip menu's Gain › steps it too. The
// waveform is drawn at the clip's gain, so a quiet take grows on screen as it is raised.
// Pure (no UIKit): tools/clipgain/check.sh runs every rule on Linux.

enum ClipGain {
    /// The range a clip's gain stays in (dB).
    static let range: ClosedRange<Double> = -48...24   // = AudioClipEdits.gainRange (the clip menu's steps)
    /// Gain per point dragged up (dB); Shift: a quarter of it, for fine moves.
    static let decibelsPerPoint = 0.15
    static let fineFactor = 0.25
    /// A drag that lands this close to 0 dB lands on it (the fader's detent).
    static let detent = 0.25

    /// The gain change for a drag of `dy` points (down is positive, so it lowers). Each clip
    /// lands through `moved` (rounded, held in `range`, caught at 0 dB).
    static func delta(dy: Double, fine: Bool = false) -> Double {
        -dy * decibelsPerPoint * (fine ? fineFactor : 1)
    }

    /// `v` rounded to 0.1 dB, inside `range`, with the 0 dB detent.
    static func clamp(_ v: Double) -> Double {
        let r = min(max((v * 10).rounded() / 10, range.lowerBound), range.upperBound)
        return abs(r) < detent ? 0 : r
    }

    /// The badge's and readout's text: "0 dB" at unity, else signed to 0.1 dB ("+0.6 dB").
    static func text(_ db: Double) -> String {
        let r = (db * 10).rounded() / 10
        return r == 0 ? "0 dB" : String(format: "%+.1f dB", r)
    }

    /// The linear factor for drawing the waveform (what the engine multiplies by).
    static func linear(_ db: Double) -> Double { pow(10, db / 20) }

    /// Every chosen clip's gain moved by the same amount from where it was when the drag began
    /// (`origins`: region → its gain then). Each lands in `range` on its own.
    static func moved(_ origins: [UUID: Double], by delta: Double) -> [UUID: Double] {
        origins.mapValues { clamp($0 + delta) }
    }
}

/// Where the clip gain badge sits on an audio clip `w` × `h` points (x from its left edge, y from
/// its top): bottom-left, just right of the start grabber, and right of the fade-in handle when
/// a fade reaches that far, so the badge, the trim edge and the fade handle never overlap. nil:
/// the clip is too small to hold it (the Clip Gain tool and the Inspector still set the gain).
enum ClipGainBadge {
    static let width = 58.0
    static let height = 14.0
    /// Gap from the clip's bottom and from the zones beside it.
    static let inset = 2.0
    /// Clips lower than this show no badge (the name and the waveform need the room).
    static let minimumClipHeight = 30.0

    static func frame(width w: Double, height h: Double, fadeInWidth: Double, fadeOutWidth: Double)
        -> (x: Double, y: Double, width: Double, height: Double)? {
        guard h >= minimumClipHeight else { return nil }
        let z = RegionEdge.zone(width: w)
        // Clear of the fade-in handle's reach (and the 3 pt it holds while shown).
        let fadeClear = fadeInWidth > 0 ? fadeInWidth + ClipPointerRule.handleReach + ClipPointerRule.stickyMargin : 0
        let x = max(z, fadeClear) + inset
        // Room up to the end grabber and the fade-out handle.
        let right = min(w - z, fadeOutWidth > 0 ? w - fadeOutWidth - ClipPointerRule.handleReach - ClipPointerRule.stickyMargin : w) - inset
        guard x + width <= right else { return nil }
        return (x, h - height - inset, width, height)
    }

    /// Whether (x, y) presses the badge. `held`: the badge was the zone shown last (it holds
    /// `ClipPointerRule.stickyMargin` more, so a resting pointer never flickers at its edge).
    static func contains(x: Double, y: Double, width w: Double, height h: Double,
                         fadeInWidth: Double, fadeOutWidth: Double, held: Bool) -> Bool {
        guard let f = frame(width: w, height: h, fadeInWidth: fadeInWidth, fadeOutWidth: fadeOutWidth) else { return false }
        let m = held ? ClipPointerRule.stickyMargin : 0
        return x >= f.x - m && x <= f.x + f.width + m && y >= f.y - m && y <= f.y + f.height + m
    }
}
