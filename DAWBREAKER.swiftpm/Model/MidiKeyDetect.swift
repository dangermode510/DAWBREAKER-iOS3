// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Key and scale of a MIDI clip, from its notes
//
// Every MIDI clip (imported from a .mid file, recorded, drawn, rolled from a sequencer lane)
// shows its key and scale on the clip, in the same tag audio clips use ("F MIN", "A DOR").
// Read straight from the notes, so it is exact where audio has to listen:
//   1. twelve pitch-class weights: each note counts its length (capped at one bar, so a held pad
//      doesn't drown a melody) a little more when it is played harder;
//   2. the 24 major and minor keys are scored against them (Engine/ScaleDetect.swift ›
//      KeyProfile, the same rule audio Key Detect uses); a key whose third isn't the one
//      played is left out (MIDI thirds are exact);
//   3. close calls (a fifth apart) go to the bass: the lowest note of the last chord, then the
//      note the bass sits on most; the relative major / minor wins when the bass rests and ends
//      on its root (Am–F–C–G–Am reads A minor);
//   4. the scale on that root (Dorian, Harmonic Minor, Pentatonic, Blues…): ScaleDetect.scaleID,
//      with MIDI's lower "is this note there" share.
// Too little to go by (under four notes, under three different notes, or no key fitting well)
// reads as no key: the clip shows no tag rather than a guess. Only the notes inside the clip
// count (a trimmed clip's hidden notes don't; a looped clip's notes count once).
//
// The tag never changes the song's key: it is a label only (Detect and Match on audio is the
// only way a clip sets the key, and only when asked). Pure Foundation, any thread; the cache
// is main-thread only.

enum MidiKeyDetect {

    /// Fewer notes than this, or fewer different pitch classes, is no key.
    static let minimumNotes = 4
    static let minimumPitchClasses = 3
    /// The winning key must fit at least this well (Pearson, -1 … 1).
    static let minimumCorrelation = 0.5
    /// Top two keys closer than this: the bass picks between them.
    static let tieMargin = 0.04
    /// The relative major / minor may trail by this much and still win on the bass.
    static let relativeMargin = 0.2
    /// The longest a note can weigh, in beats (one 4/4 bar).
    static let longestWeight = 4.0
    /// Notes starting within this many beats of each other are one chord (for the bass).
    static let chordSpread = 1.0 / 32
    /// Scale notes: a share of the loudest pitch class this big is there, under `missing` is a
    /// passing note (MIDI notes are exact, so these sit lower than audio's).
    static let present = 0.1
    static let missing = 0.03

    /// The notes heard in a clip: those starting inside its window (from the clip's offset, one
    /// loop period when looped, else its length).
    static func heard(_ notes: [MidiNote], offsetBeats: Double, windowBeats: Double) -> [MidiNote] {
        let end = offsetBeats + max(windowBeats, 0)
        guard notes.contains(where: { $0.startBeats < offsetBeats - 1e-9 || $0.startBeats >= end }) else { return notes }
        return notes.filter { $0.startBeats >= offsetBeats - 1e-9 && $0.startBeats < end }
    }

    /// Twelve pitch-class weights: length (capped) × a velocity lean (0.6 … 1).
    static func chroma(_ notes: [MidiNote]) -> [Double] {
        var c = [Double](repeating: 0, count: 12)
        for n in notes where n.lengthBeats > 0 {
            let weight = min(n.lengthBeats, longestWeight) * (0.6 + 0.4 * Double(min(max(n.velocity, 1), 127)) / 127)
            c[((n.pitch % 12) + 12) % 12] += weight
        }
        return c
    }

    /// The bass: how long each pitch class is the lowest note of its chord, and the lowest note of
    /// the last chord (nil when there are no notes).
    static func bass(_ notes: [MidiNote]) -> (weights: [Double], last: Int?) {
        var w = [Double](repeating: 0, count: 12)
        guard !notes.isEmpty else { return (w, nil) }
        let sorted = notes.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
        var last: Int? = nil
        var i = 0
        while i < sorted.count {
            let start = sorted[i].startBeats
            var low = sorted[i]
            var j = i + 1
            while j < sorted.count && sorted[j].startBeats - start <= chordSpread {
                if sorted[j].pitch < low.pitch { low = sorted[j] }
                j += 1
            }
            let pc = ((low.pitch % 12) + 12) % 12
            w[pc] += min(low.lengthBeats, longestWeight)
            last = pc
            i = j
        }
        return (w, last)
    }

    /// The clip's key and scale, or nil when the notes don't point clearly at one.
    static func key(_ notes: [MidiNote]) -> MusicalKey? {
        guard notes.count >= minimumNotes else { return nil }
        let c = chroma(notes)
        guard c.filter({ $0 > 0 }).count >= minimumPitchClasses else { return nil }
        // The third is exact in MIDI: keys whose own third isn't the one played are left out
        // (a D drone with F natural is never D major). With neither third played, both stay.
        let scored = KeyProfile.ranked(c).filter { thirdAllowed(c, root: $0.root, minor: $0.minor) }
        guard var best = scored.first, best.correlation >= minimumCorrelation else { return nil }
        let b = bass(notes)
        // Close calls: the lowest note of the last chord, then the note the bass sits on most.
        let close = scored.filter { best.correlation - $0.correlation < tieMargin }
        if close.count > 1, b.last != best.root {
            if let last = b.last, let pick = close.first(where: { $0.root == last }) {
                best = pick
            } else if let pick = close.max(by: { b.weights[$0.root] < b.weights[$1.root] }), b.weights[pick.root] > b.weights[best.root] {
                best = pick
            }
        }
        // Relative major / minor use the same notes: when the bass both rests on and ends on the
        // other one's root, that is the key (Am–F–C–G–Am is A minor, not C major).
        let relativeRoot = best.minor ? (best.root + 3) % 12 : (best.root + 9) % 12
        if let other = scored.first(where: { $0.root == relativeRoot && $0.minor != best.minor }),
           other.correlation >= minimumCorrelation, best.correlation - other.correlation < relativeMargin,
           b.last == other.root, b.weights.max() == b.weights[other.root], b.weights[other.root] > b.weights[best.root] {
            best = other
        }
        var key = MusicalKey()
        key.root = best.root
        key.minor = best.minor
        key.scaleID = ScaleDetect.scaleID(chroma: c, root: best.root, minor: best.minor, present: present, missing: missing)
        key.scaleLock = false
        return key
    }

    /// The key's own third is played at least as much as the other one.
    static func thirdAllowed(_ c: [Double], root: Int, minor: Bool) -> Bool {
        let flat = c[(root + 3) % 12], natural = c[(root + 4) % 12]
        return minor ? flat >= natural : natural >= flat
    }

    /// The key of a whole MIDI file's melodic parts (General MIDI channel 10, index 9, is drums
    /// and left out), for Library › MIDI Files.
    static func key(parts: [(channel: Int, notes: [MidiNote])]) -> MusicalKey? {
        key(parts.filter { $0.channel != 9 }.flatMap(\.notes))
    }
}

/// The last key found for each MIDI clip, kept until its notes, offset or window change. A clip
/// whose notes array is untouched compares in constant time (same storage), so redrawing the
/// Tracks area costs nothing; an edited clip is read again once. Main thread only.
final class MidiKeyCache {
    private struct Entry {
        var notes: [MidiNote]
        var offsetBeats: Double
        var windowBeats: Double
        var key: MusicalKey?
    }
    private var entries: [UUID: Entry] = [:]
    /// Past this many clips the cache starts over (deleted clips leave entries behind).
    static let limit = 4096
    /// How many times a key was worked out (not read from the cache): for the checks.
    private(set) var computed = 0

    func key(regionID: UUID, notes: [MidiNote], offsetBeats: Double, windowBeats: Double) -> MusicalKey? {
        if let e = entries[regionID], e.offsetBeats == offsetBeats, e.windowBeats == windowBeats, e.notes == notes {
            return e.key
        }
        if entries.count >= Self.limit { entries.removeAll(keepingCapacity: true) }
        computed += 1
        let key = MidiKeyDetect.key(MidiKeyDetect.heard(notes, offsetBeats: offsetBeats, windowBeats: windowBeats))
        entries[regionID] = Entry(notes: notes, offsetBeats: offsetBeats, windowBeats: windowBeats, key: key)
        return key
    }
}
