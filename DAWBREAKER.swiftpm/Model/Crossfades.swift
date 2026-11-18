// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Crossfades between audio clips (Tracks area)
//
// Two audio clips on one track that touch or overlap can share a crossfade: the left clip runs on
// past the join into its own hidden audio while fading out, the right clip starts earlier into its
// hidden audio while fading in, and the two overlap by the crossfade's length. The engine already
// plays overlapping clips on one track together and every fade is equal-power (sine in, sine out,
// AudioClips.swift › RegionPlay.fadeGain), so a crossfade is simply the overlap with the left
// clip's fade-out and the right clip's fade-in both spanning it: no new audio code, nothing new on
// the audio thread. With a trackpad or mouse, drag where two clips meet along their top
// (Intelligent Cursor, Contextual Tool Switching): away from the join widens it, back to the join
// takes it off. A crossfade can only reach as far as each clip has hidden audio; looped clips have
// none. Pure (no UIKit), checked by tools/cursor/check.sh (R CROSSFADE).

enum Crossfade {
    /// Two clip edges this close (beats) touch.
    static let touch = 1e-4

    private static func eligible(_ r: Region) -> Bool { r.kind == .audio && !r.looped && !r.muted }

    /// The audio clip whose end meets or overlaps `b`'s start on the same track (the latest such).
    static func leftPartner(of b: Region, in regions: [Region]) -> Region? {
        guard eligible(b) else { return nil }
        var best: Region? = nil
        for r in regions where r.id != b.id && eligible(r) && r.startBeats < b.startBeats
            && r.endBeats >= b.startBeats - touch && r.endBeats < b.endBeats {
            if best.map({ r.endBeats > $0.endBeats }) ?? true { best = r }
        }
        return best
    }

    /// The audio clip whose start meets or overlaps `a`'s end on the same track (the earliest such).
    static func rightPartner(of a: Region, in regions: [Region]) -> Region? {
        guard eligible(a) else { return nil }
        var best: Region? = nil
        for r in regions where r.id != a.id && eligible(r) && r.startBeats > a.startBeats
            && r.startBeats <= a.endBeats + touch && r.endBeats > a.endBeats {
            if best.map({ r.startBeats < $0.startBeats }) ?? true { best = r }
        }
        return best
    }

    /// Where the two clips meet: the join when they touch, the middle of their overlap otherwise.
    static func junction(_ a: Region, _ b: Region) -> Double {
        a.endBeats <= b.startBeats + touch ? b.startBeats : (b.startBeats + a.endBeats) / 2
    }

    /// The crossfade the two clips share now (beats; 0 = none): they overlap and both fades span it.
    static func length(_ a: Region, _ b: Region) -> Double {
        let overlap = a.endBeats - b.startBeats
        guard overlap > touch, abs(a.fadeOutBeats - overlap) < 1e-3, abs(b.fadeInBeats - overlap) < 1e-3 else { return 0 }
        return overlap
    }

    /// The pair with a crossfade of `length` beats centred on their junction, as far as each clip
    /// has hidden audio (`leftContentBeats`: the left clip's whole audio in song beats; nil =
    /// unknown, taken as enough). Never past the other clip's far end. 0 = no crossfade: the clips
    /// meet at the junction with no fades there.
    static func applied(left a: Region, right b: Region, length: Double, leftContentBeats: Double?) -> (left: Region, right: Region) {
        let j = junction(a, b)
        let half = max(0, length) / 2
        let roomA = leftContentBeats.map { max(0, $0 - (a.offsetBeats + j - a.startBeats)) } ?? .infinity
        let roomB = max(0, b.offsetBeats + j - b.startBeats)
        let m = Region.minimumLengthBeats
        let extA = max(0, min(half, roomA, b.endBeats - j - m))
        let extB = max(0, min(half, roomB, j - a.startBeats - m))
        var na = a.trimmingEnd(to: j + extA)
        var nb = b.trimmingStart(to: j - extB)
        let overlap = max(0, na.endBeats - nb.startBeats)
        na.fadeOutBeats = overlap
        na.fadeInBeats = min(na.fadeInBeats, max(0, na.lengthBeats - overlap))
        nb.fadeInBeats = overlap
        nb.fadeOutBeats = min(nb.fadeOutBeats, max(0, nb.lengthBeats - overlap))
        return (na, nb)
    }

    /// The crossfade `r` already shares on its start (`atStart`) or its end: the pair, left clip
    /// first, or nil when that side has none. A fade asked for on such a side resizes the
    /// crossfade instead of making the two clips' fades disagree.
    static func active(_ r: Region, atStart: Bool, in regions: [Region]) -> (left: Region, right: Region)? {
        if atStart {
            guard let a = leftPartner(of: r, in: regions), length(a, r) > 0 else { return nil }
            return (a, r)
        }
        guard let b = rightPartner(of: r, in: regions), length(r, b) > 0 else { return nil }
        return (r, b)
    }

    /// The length a drag asks for: twice the distance from the junction (either way).
    static func dragged(to beat: Double, junction j: Double) -> Double { 2 * abs(beat - j) }
}
