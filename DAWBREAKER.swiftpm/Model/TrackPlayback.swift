// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track playback parameters (Track Inspector, 2026-11-10)
//
// A MIDI track's Transpose, Velocity (offset), Key Limit, Velocity Limit and Delay change how
// its notes play, never the notes themselves: the regions keep what was recorded and drawn.
//
//   Key Limit / Velocity Limit   notes outside the range don't play (judged as recorded)
//   Transpose                    semitones, the track's own (−96 … +96)
//   Song Transpose               the project's (Settings › Project › Tuning); a track with
//                                No Transpose (drums) and every Step Sequencer row ignore it
//   Velocity                     added to every note (−99 … +99), kept in 1 … 127
//   Delay                        regions play later (+) or earlier (−), in milliseconds
//   No Reset                     stop and locate leave the sustain pedal, bend and pressure as
//                                they are (notes are still released)
//
// Regions are shaped when their plan is built (main thread, cached); the keys played live go
// through the same shape on the audio thread (what records is what was played). Delay applies
// to the regions only. Pure: no SwiftUI, no Session. Also run on Linux by tools/trackplayback/check.sh.

struct TrackPlayback: Codable, Equatable {
    var transpose = 0
    var velocity = 0
    var keyLow = 0
    var keyHigh = 127
    var velocityLow = 1
    var velocityHigh = 127
    /// Milliseconds, −500 … +500.
    var delayMs: Double = 0
    var noTranspose = false
    var noReset = false
    /// Follow Chords (Model/ChordFollow.swift): the regions' notes follow the Chord Track.
    var chordFollow: ChordFollow = .off

    static let transposeRange = -96...96
    static let velocityRange = -99...99
    static let delayRange: ClosedRange<Double> = -500...500

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ k: CodingKeys, _ d: Int, _ r: ClosedRange<Int>) -> Int {
            ((try? c.decodeIfPresent(Int.self, forKey: k)) ?? nil).map { max(r.lowerBound, min(r.upperBound, $0)) } ?? d
        }
        transpose = int(.transpose, 0, TrackPlayback.transposeRange)
        velocity = int(.velocity, 0, TrackPlayback.velocityRange)
        keyLow = int(.keyLow, 0, 0...127)
        keyHigh = int(.keyHigh, 127, 0...127)
        velocityLow = int(.velocityLow, 1, 1...127)
        velocityHigh = int(.velocityHigh, 127, 1...127)
        delayMs = ((try? c.decodeIfPresent(Double.self, forKey: .delayMs)) ?? nil).map { max(-500, min(500, $0)) } ?? 0
        noTranspose = (try? c.decodeIfPresent(Bool.self, forKey: .noTranspose)) ?? false
        noReset = (try? c.decodeIfPresent(Bool.self, forKey: .noReset)) ?? false
        chordFollow = (try? c.decodeIfPresent(ChordFollow.self, forKey: .chordFollow)) ?? .off
    }

    /// Every value where it does nothing.
    var isNeutral: Bool { self == TrackPlayback() }

    /// Moves `keyLow` / `keyHigh` (or the velocity pair) so low ≤ high, the other end following.
    mutating func setKeyLimit(low: Int? = nil, high: Int? = nil) {
        if let low { keyLow = max(0, min(127, low)); keyHigh = max(keyHigh, keyLow) }
        if let high { keyHigh = max(0, min(127, high)); keyLow = min(keyLow, keyHigh) }
    }

    mutating func setVelocityLimit(low: Int? = nil, high: Int? = nil) {
        if let low { velocityLow = max(1, min(127, low)); velocityHigh = max(velocityHigh, velocityLow) }
        if let high { velocityHigh = max(1, min(127, high)); velocityLow = min(velocityLow, velocityHigh) }
    }

    /// What the player uses: the semitones with the song's transposition (unless this track
    /// ignores it), and the delay in beats at `tempo`.
    func shape(songTranspose: Int, ignoresSong: Bool, tempo: Double) -> MidiShape {
        let song = noTranspose || ignoresSong ? 0 : songTranspose
        return MidiShape(semitones: transpose + song, velocity: velocity,
                         keyLow: keyLow, keyHigh: keyHigh, velocityLow: velocityLow, velocityHigh: velocityHigh,
                         delayBeats: delayMs / 1000 * max(tempo, 1) / 60, noReset: noReset)
    }

    // MARK: Readouts

    static func signed(_ v: Int) -> String { v > 0 ? "+\(v)" : "\(v)" }
    var transposeLabel: String { TrackPlayback.signed(transpose) }
    var velocityLabel: String { TrackPlayback.signed(velocity) }
    var delayLabel: String { delayMs == 0 ? "0 ms" : String(format: "%+.0f ms", delayMs) }
}

/// A track's playback shape as the engine uses it (`TrackPlayback.shape`). Plain values: the
/// audio thread reads it each block.
struct MidiShape: Equatable {
    var semitones = 0
    var velocity = 0
    var keyLow = 0
    var keyHigh = 127
    var velocityLow = 1
    var velocityHigh = 127
    var delayBeats = 0.0
    var noReset = false

    static let neutral = MidiShape()

    /// Changes pitch or velocity (not the timing or reset rule).
    var shapesNotes: Bool {
        semitones != 0 || velocity != 0 || keyLow != 0 || keyHigh != 127 || velocityLow != 1 || velocityHigh != 127
    }

    /// A pitch as played (a note-off with no held key): nil outside Key Limit or 0 … 127.
    @inline(__always) func pitch(_ pitch: Int) -> Int? {
        guard pitch >= keyLow && pitch <= keyHigh else { return nil }
        let p = pitch + semitones
        return p >= 0 && p <= 127 ? p : nil
    }

    /// A note-on as played: nil when a limit keeps it out or the transposition leaves 0 … 127.
    @inline(__always) func note(pitch: Int, velocity v: Int) -> (pitch: Int, velocity: Int)? {
        guard pitch >= keyLow && pitch <= keyHigh && v >= velocityLow && v <= velocityHigh else { return nil }
        let p = pitch + semitones
        guard p >= 0 && p <= 127 else { return nil }
        return (p, max(1, min(127, v + velocity)))
    }
}
