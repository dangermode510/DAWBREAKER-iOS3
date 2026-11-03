// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Software instrument tuning (Settings › Project › Tuning)
//
// One table of 128 note frequencies, written on the main thread when the project's tuning
// changes and read by the built-in voices on the audio thread (aligned whole-word reads, like
// HostClockBox; a change mid-block is heard from the next note).
//
//   Tune     −50 … +50 cents around A = 440 Hz. The preview synth uses the table directly.
//            Other instruments (AUv3, MS26, BreakBoss) get it as a pitch-bend offset sent ahead
//            of their notes (`bendOffset`, assuming the usual ±2 semitone bend range); a bend
//            from a keyboard's wheel is added to it, so the wheel's centre is the tuned pitch.
//   Scale    Equal Tempered or a historical temperament built on the project key's root. Each
//            note of the preview synth is retuned exactly. iOS gives a host no per-note tuning
//            hook into another app's instrument, so AUv3 / stock instruments keep their own scale.

enum Tuning {
    /// Note number → Hz. Allocated once, never freed (lives as long as the app).
    static let table: UnsafeMutablePointer<Double> = {
        let p = UnsafeMutablePointer<Double>.allocate(capacity: 128)
        for n in 0..<128 { p[n] = 440 * pow(2, Double(n - 69) / 12) }
        return p
    }()

    /// Pitch-bend offset (14-bit units around 8192) for instruments the table can't reach.
    static var bendOffset: Int = 0

    /// Main thread. Fills the table for `settings` with the scale on `root` (0 = C).
    static func apply(_ settings: TuningSettings, root: Int) {
        let reference = settings.referenceHz
        let anchor = settings.scale.offsetCents(pitch: 69, root: root)    // A stays at the reference
        for n in 0..<128 {
            let cents = settings.scale.offsetCents(pitch: n, root: root) - anchor
            table[n] = reference * pow(2, (Double(n - 69) * 100 + cents) / 1200)
        }
        bendOffset = bend(cents: settings.cents)
    }

    /// Cents → 14-bit bend units with a ±2 semitone (±200 cent) range.
    static func bend(cents: Double) -> Int { Int((cents / 200 * 8192).rounded()) }

    /// The Hz a note number sounds at right now (audio thread).
    @inline(__always) static func frequency(_ pitch: Int) -> Double { table[max(0, min(127, pitch))] }
}
