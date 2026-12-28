// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Stem Separation inside the cycle: the pure rules
//
// Region menu › Stem Separation (Model/Session+AutoAnalysis.swift) with Cycle on and the cycle
// over part of the clip works on that part only:
//   - the stem regions cover just the cycle (`cut`: Trim to Cycle's rule, audio kept in place);
//   - only the file's seconds that part plays are split (`excerpt`), plus a second of audio each
//     side so the split has context at the edges; the stem regions then play that excerpt
//     (`excerptRegion`), its slice markers moved with it (`excerptMarks`);
//   - when the outputs replace the original (all stems, vocals + instrumental), the original is
//     cut at the cycle edges and only the middle piece is muted (`mutedPieces`).
// Cycle off, or a cycle that misses the clip: the whole clip, as before.
// The whole file is split instead of an excerpt (the stem regions still cover only the cycle)
// when its stems are cached already, when the part loops past the file's end, when warp markers
// pin it (their map starts at the file's first sample), or when the part is most of the file.
//
// Pure (Foundation only): tools/stemcycle/check.sh runs it on Linux (R STEM CYCLE).

enum StemCycle {

    /// Audio either side of the excerpt, in seconds, so the split hears what leads in and out.
    static let contextSeconds = 1.0
    /// An excerpt this share of the file or more: the whole file is split (and cached for reuse).
    static let wholeFileShare = 0.9

    /// The part of `r` the stems cover: inside the cycle when it is on and over the clip, else
    /// the whole region.
    static func cut(_ r: Region, cycleOn: Bool, start: Double, end: Double) -> (region: Region, inCycle: Bool) {
        guard cycleOn, end > start, start > r.startBeats + 1e-9 || end < r.endBeats - 1e-9,
              let x = AudioClipEdits.trimmed(r, toStart: start, end: end) else { return (r, false) }
        return (x, true)
    }

    /// The file seconds to split for `cut` (context included, inside the file), or nil when the
    /// whole file should be split. `map`: the region's content beats ↔ file seconds.
    static func excerpt(_ cut: Region, map: FlexTimeMap, fileSeconds: Double) -> (from: Double, to: Double)? {
        guard fileSeconds > 0, map.markers.isEmpty else { return nil }
        // A repeated window may not be contiguous in the source. Keep the original repeat
        // when splitting the whole file; only an unwrapped excerpt can be a one-shot.
        if cut.looped, cut.offsetBeats + cut.lengthBeats > cut.audioLoopAnchor + cut.audioLoopPeriod + 1e-9 { return nil }
        let b0 = cut.offsetBeats, b1 = cut.offsetBeats + cut.lengthBeats
        // A looped part that runs past the file's end wraps to its start: that needs the whole file.
        if cut.looped, map.seconds(atBeat: b1) > fileSeconds + 1e-6 { return nil }
        let s0 = max(0, map.seconds(atBeat: b0) - contextSeconds)
        let s1 = min(fileSeconds, map.seconds(atBeat: b1) + contextSeconds)
        guard s1 > s0, s1 - s0 < fileSeconds * wholeFileShare else { return nil }
        return (s0, s1)
    }

    /// A stem region for `cut` playing an excerpt that starts at file second `from`: same place,
    /// length, fades and gain, its offset now counted from the excerpt's start. No loop: the
    /// excerpt holds everything the part plays.
    static func excerptRegion(_ cut: Region, from: Double, map: FlexTimeMap) -> Region {
        var r = cut
        let shift = map.beat(atSeconds: from)
        r.offsetBeats = max(0, cut.offsetBeats - shift)
        // Chord marks are content beats from the file's start: now from the excerpt's.
        r.chords = cut.chords.compactMap { c in
            var m = c
            m.startBeats -= shift
            return m.startBeats + m.lengthBeats > 0 ? m : nil
        }
        r.looped = false
        r.audioLoopAnchorBeats = nil
        r.loopLengthBeats = 0
        return r
    }

    /// Slice markers (file seconds) of the excerpt `from…to`, counted from its start.
    static func excerptMarks(_ marks: [Double]?, from: Double, to: Double) -> [Double]? {
        marks.map { $0.filter { $0 >= from && $0 <= to }.map { $0 - from } }
    }

    /// The original region cut at the cycle edges with the part inside muted: the pieces in time
    /// order. The first keeps the region's ID; a fade-in stays on the first piece, a fade-out on
    /// the last. A region inside the cycle comes back whole and muted.
    static func mutedPieces(_ r: Region, start: Double, end: Double) -> [Region] {
        guard var middle = AudioClipEdits.trimmed(r, toStart: start, end: end) else { return [r] }
        var pieces: [Region] = []
        if middle.startBeats > r.startBeats + 1e-9, var left = AudioClipEdits.trimmed(r, toStart: r.startBeats, end: middle.startBeats) {
            left.fadeInBeats = min(r.fadeInBeats, left.lengthBeats)
            left.fadeOutBeats = 0
            pieces.append(left)
            middle.fadeInBeats = 0
        }
        middle.muted = true
        let hasRight = middle.endBeats < r.endBeats - 1e-9
        if hasRight { middle.fadeOutBeats = 0 }
        pieces.append(middle)
        if hasRight, var right = AudioClipEdits.trimmed(r, toStart: middle.endBeats, end: r.endBeats) {
            right.fadeInBeats = 0
            right.fadeOutBeats = min(r.fadeOutBeats, right.lengthBeats)
            pieces.append(right)
        }
        for i in pieces.indices { pieces[i].id = i == 0 ? r.id : UUID() }
        return pieces
    }
}
