// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Clip gain: one static level per audio clip
//
// Every audio clip carries its own gain (`Region.gainDecibels`), applied to its samples as they
// are read (Engine/AudioGraph.swift › mixRegion), so it lands before the track's plug-ins and
// fader, in playback, bounces and exports alike. With the Clip Gain tool picked (Tracks toolbar
// or tool pie), the selected audio clip's volume slider slides out from behind its left edge
// (drag it, or drag up / down anywhere on the clip) and slides back behind the clip when the
// Command is released, the clip is deselected or another tool is picked in Tracks. The Inspector's Clip Gain field and the clip
// menu's Gain › set it too. The waveform is drawn at the clip's gain, so a quiet take grows on
// screen as it is raised.
// Pure (no UIKit): tools/clipgain/check.sh runs every rule on Linux.

enum ClipGain {
    /// The range a clip's gain stays in (dB).
    static let range: ClosedRange<Double> = -48...24   // = AudioClipEdits.gainRange (the clip menu's steps)
    /// Gain per point dragged up (dB); Shift: a quarter of it, for fine moves. A heavy drag for
    /// fine-tuning: 20 pt is 1 dB, with Shift 80 pt is 1 dB (was 0.15, 20 pt = 3 dB).
    static let decibelsPerPoint = 0.05
    static let fineFactor = 0.25
    /// A drag that lands this close to 0 dB lands on it (the fader's detent).
    static let detent = 0.25

    /// The gain change for a drag of `dy` points (down is positive, so it lowers). Each clip
    /// lands through `moved` (rounded, held in `range`, caught at 0 dB).
    static func delta(dy: Double, fine: Bool = false) -> Double {
        -dy * decibelsPerPoint * (fine ? fineFactor : 1)
    }

    /// A mouse wheel turned over an audio clip with the Clip Gain tool: as heavy as a drag, its
    /// travel at `decibelsPerPoint` (20 pt a dB, Shift 80 pt a dB); wheel up raises, down lowers.
    static func wheelDelta(dy: Double, fine: Bool = false) -> Double {
        dy * decibelsPerPoint * (fine ? fineFactor : 1)
    }

    /// `v` rounded to 0.1 dB, inside `range`, with the 0 dB detent.
    static func clamp(_ v: Double) -> Double {
        let r = min(max((v * 10).rounded() / 10, range.lowerBound), range.upperBound)
        return abs(r) < detent ? 0 : r
    }

    /// The slider's and readout's text: "0 dB" at unity, else signed to 0.1 dB ("+0.6 dB").
    static func text(_ db: Double) -> String {
        let r = (db * 10).rounded() / 10
        return r == 0 ? "0 dB" : String(format: "%+.1f dB", r)
    }

    /// The slider's narrow readout: the same value without the unit ("0", "+0.6", "-12.5").
    static func shortText(_ db: Double) -> String {
        let r = (db * 10).rounded() / 10
        return r == 0 ? "0" : String(format: "%+.1f", r)
    }

    /// The linear factor for drawing the waveform (what the engine multiplies by).
    static func linear(_ db: Double) -> Double { pow(10, db / 20) }

    /// Every chosen clip's gain moved by the same amount from where it was when the drag began
    /// (`origins`: region → its gain then). Each lands in `range` on its own.
    static func moved(_ origins: [UUID: Double], by delta: Double) -> [UUID: Double] {
        origins.mapValues { clamp($0 + delta) }
    }
}

/// The Clip Gain tool's volume slider: a vertical slider that lives behind the selected audio
/// clip's left edge and slides out to the clip's left while the tool is picked.
enum ClipGainSlider {
    /// The slider's width and the gap between it and the clip.
    static let width = 34.0
    static let gap = 4.0
    /// How far it slides out (and back in behind the clip).
    static var travel: Double { width + gap }
    /// Never shorter than this, however short the lane (the readout and the thumb need room).
    static let minimumHeight = 64.0
    /// The readout above the track and the padding below it (points).
    static let readoutHeight = 16.0
    static let padding = 6.0

    /// The audio editor has its own explicit Clip Gain tool and selection.
    static func shown(tool: EditTool, isAudio: Bool, selected: Bool) -> Bool {
        tool == .gain && isAudio && selected
    }

    /// In the arrangement, a fader is a momentary Command secondary control, not a
    /// decoration on a selected clip. Marquee retains its lower-left hover shortcut
    /// only during the same Command hold and without an active range.
    static func tracksShown(tool: EditTool, cmdHeld: Bool, isAudio: Bool, selected: Bool,
                            focused: Bool, hasRange: Bool, marqueeRevealed: Bool,
                            dragging: Bool = false) -> Bool {
        guard isAudio else { return false }
        if dragging { return true }   // a real gain drag owns its press through release
        return cmdHeld && selected && focused && !hasRange
            && (tool == .gain || (tool == .marquee && marqueeRevealed))
    }

    /// Left edge in viewport points. Leave room before the clip when possible and pin
    /// the slider to the visible edge when the clip begins at or beyond that edge.
    static func left(clipStart: Double, clipEnd: Double, viewport: Double) -> Double? {
        guard clipEnd > 0, clipStart < viewport, viewport >= width else { return nil }
        return min(max(0, clipStart - travel), viewport - width)
    }

    /// The slider's height beside a clip `clipHeight` points tall.
    static func height(clipHeight h: Double) -> Double { max(h, minimumHeight) }

    /// The length of the track the thumb runs along.
    static func trackLength(height: Double) -> Double { max(1, height - readoutHeight - padding * 2) }

    /// Where `db` sits on the track: 0 at the bottom (−48 dB), 1 at the top (+24 dB), linear in dB.
    static func position(_ db: Double) -> Double {
        let r = ClipGain.range
        return min(max((db - r.lowerBound) / (r.upperBound - r.lowerBound), 0), 1)
    }

    /// The gain change for a drag of `dy` points on the slider (down is positive, so it lowers):
    /// the same heavy law as a drag on the clip (`ClipGain.delta`, 20 pt a dB, Shift a quarter as
    /// far), so the thumb moves slower than the finger and lands to a tenth of a dB. `length` is
    /// kept for callers; a long drag still reaches either end of the range.
    static func delta(dy: Double, length: Double, fine: Bool = false) -> Double {
        ClipGain.delta(dy: dy, fine: fine)
    }
}
