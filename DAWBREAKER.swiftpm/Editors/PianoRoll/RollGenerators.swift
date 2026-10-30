// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - GENERATE: Melody, Arp, Rhythm and MUTATE
//
// Everything comes from the seed, so the same seed and settings give the same notes and the
// dice gives something new. The generators write into the active clip in the chosen scale.

enum Generators {
    struct Context {
        var scale: MusicScale
        var root: Int
        var seed: Int
        var bars: Int
        var barTicks: Int
        var clipIndex: Int           // 0 melody, 1 chords, 2 bass
        var chordType: ChordType
        var chordDegree: Int
        var voicing: Voicing
        var chordsClip: Clip?        // the Chords clip: the harmony Melody and Bass write over
        var style: GenStyle = .trapRnb
    }

    static let sixteenth = Ticks.quarter / 4
    static let eighth = Ticks.quarter / 2

    /// The notes a generator makes for the clip; the controller replaces the clip's notes with them.
    /// The three buttons mean different things per clip (see GenKind.title(forClip:)).
    static func generate(kind: GenKind, context c: Context, existing: [Note]) -> [Note] {
        var r = SeededRandom(seed: UInt64(max(0, c.seed)) &* 7_919 &+ UInt64(kind.rawValue) &+ UInt64(c.style.rawValue) &* 131)
        switch (c.clipIndex, kind) {
        case (1, .melody): return StyleGen.chords(c, &r, pads: false)
        case (1, .rhythm): return StyleGen.chords(c, &r, pads: true)
        case (1, .arp): return arp(c, &r)
        case (2, .melody): return StyleGen.bass(c, &r, walk: false)
        case (2, .arp): return StyleGen.bass(c, &r, walk: true)
        case (2, .rhythm): return rhythm(c, &r, existing: existing)
        case (_, .melody): return StyleGen.melody(c, &r)
        case (_, .arp): return arp(c, &r)
        default: return rhythm(c, &r, existing: existing)
        }
    }

    /// Small changes to what is there (nothing when the clip is empty).
    static func mutate(context c: Context, existing: [Note]) -> [Note] {
        guard !existing.isEmpty else { return existing }
        var r = SeededRandom(seed: UInt64(max(0, c.seed)) &* 104_729 &+ 17)
        let total = c.bars * c.barTicks
        var out: [Note] = []
        for var n in existing {
            let roll = r.unit()
            if roll < 0.05 { continue }                                   // drop it
            if roll < 0.30 { n.pitch = clamp(c.scale.step(n.pitch, by: r.pick([-2, -1, 1, 2]), root: c.root)) }
            else if roll < 0.45 { n.start = max(0, min(total - sixteenth, n.start + r.pick([-sixteenth, sixteenth]))) }
            else if roll < 0.55 { n.velocity = max(30, min(127, n.velocity + r.int(-18...18))) }
            else if roll < 0.62 { n.length = max(sixteenth, min(c.barTicks, n.length * (r.chance(0.5) ? 2 : 1) / (r.chance(0.5) ? 2 : 1))) }
            out.append(n)
            if roll > 0.95, n.start + n.length + sixteenth <= total {
                // A neighbour note after it.
                var extra = n
                extra.id = 0
                extra.start = n.start + n.length
                extra.length = sixteenth
                extra.pitch = clamp(c.scale.step(n.pitch, by: r.pick([-1, 1]), root: c.root))
                out.append(extra)
            }
        }
        return out
    }

    // MARK: Arp

    private static func arp(_ c: Context, _ r: inout SeededRandom) -> [Note] {
        let total = c.bars * c.barTicks
        let rate = r.pick([sixteenth, sixteenth, eighth, Ticks.quarter / 6])
        let octaves = r.pick([1, 1, 2])
        let pattern = r.int(0...3)              // up, down, up-down, random
        let gate = r.pick([0.5, 0.75, 0.95])
        var notes: [Note] = []
        var index = 0
        var direction = 1
        var tick = 0
        while tick < total {
            // The chord sounding now: from the Chords clip when it has notes, else the stamp settings.
            var tones: [Int] = []
            if let chords = c.chordsClip {
                tones = chords.notes.filter { !$0.muted && $0.start <= tick && $0.end > tick }.map(\.pitch)
                if tones.isEmpty { tones = chords.notes.filter { !$0.muted && $0.start <= tick }.max { $0.start < $1.start }.map { n in chords.notes.filter { $0.start == n.start }.map(\.pitch) } ?? [] }
            }
            if tones.isEmpty {
                tones = ChordBuilder.pitches(scale: c.scale, root: c.root, degree: c.chordDegree, type: c.chordType, voicing: .close, octave: c.clipIndex == 2 ? 2 : 4)
            }
            tones = Array(Set(tones)).sorted()
            var pool = tones
            for o in 1..<max(1, octaves) { pool += tones.map { $0 + 12 * o } }
            if c.clipIndex == 2 { pool = pool.map { $0 - 12 } }
            pool = pool.map { clamp($0) }
            index = max(0, min(index, pool.count - 1))     // the chord under the arp can shrink
            let pitch: Int
            switch pattern {
            case 0: pitch = pool[index % pool.count]; index += 1
            case 1: pitch = pool[(pool.count - 1 - index % pool.count)]; index += 1
            case 2:
                pitch = pool[index]
                index += direction
                if index >= pool.count { index = max(0, pool.count - 2); direction = -1 }
                if index < 0 { index = min(pool.count - 1, 1); direction = 1 }
            default: pitch = r.pick(pool)
            }
            let onBeat = tick % Ticks.quarter == 0
            let velocity = min(127, (onBeat ? 104 : 86) + r.int(-6...6))
            notes.append(Note(id: 0, pitch: pitch, start: tick, length: max(sixteenth / 2, Int(Double(rate) * gate)), velocity: velocity))
            tick += rate
        }
        return notes
    }

    // MARK: Rhythm

    private static func rhythm(_ c: Context, _ r: inout SeededRandom, existing: [Note]) -> [Note] {
        let total = c.bars * c.barTicks
        let pitches = existing.filter { !$0.muted }.sorted { $0.start < $1.start }.map(\.pitch)
        let fallback = c.scale.note(degree: 1, root: c.root, octave: c.clipIndex == 2 ? 2 : 4)
        // Bar patterns in 16ths (1 = hit), bass-style syncopation and melody-style phrases.
        let bassPatterns: [[Int]] = [
            [1,0,0,0, 0,0,1,0, 0,0,1,0, 0,0,0,0],
            [1,0,0,1, 0,0,1,0, 0,0,0,0, 1,0,1,0],
            [1,0,0,0, 0,0,0,1, 0,0,1,0, 0,0,1,0],
            [1,0,1,0, 0,0,1,0, 1,0,0,0, 0,1,0,0],
        ]
        let melodyPatterns: [[Int]] = [
            [1,0,1,0, 1,0,0,1, 0,0,1,0, 1,0,1,0],
            [1,0,0,1, 0,1,0,0, 1,0,0,1, 0,0,1,0],
            [1,0,1,1, 0,0,1,0, 1,0,1,0, 0,1,0,0],
            [0,0,1,0, 1,0,1,0, 0,1,0,0, 1,0,0,0],
        ]
        let patterns = c.clipIndex == 2 ? bassPatterns : melodyPatterns
        var notes: [Note] = []
        var pitchIndex = 0
        let stepsPerBar = c.barTicks / sixteenth
        for bar in 0..<c.bars {
            let pattern = r.pick(patterns)
            for s in 0..<stepsPerBar where pattern[s % 16] == 1 && (s % 16 != 15 || r.chance(0.5)) {
                if r.chance(0.08) { continue }
                let start = bar * c.barTicks + s * sixteenth
                guard start < total else { continue }
                // Length: to the next hit or shorter.
                var next = s + 1
                while next < stepsPerBar && pattern[next % 16] == 0 { next += 1 }
                let lengthSteps = max(1, min(next - s, r.pick([1, 2, 2, 4])))
                let pitch = pitches.isEmpty ? fallback : pitches[pitchIndex % pitches.count]
                pitchIndex += 1
                let velocity = min(127, (s % 4 == 0 ? 100 : 82) + r.int(-8...8))
                notes.append(Note(id: 0, pitch: clamp(pitch), start: start, length: min(lengthSteps * sixteenth, total - start), velocity: velocity))
            }
        }
        return notes
    }

    static func clamp(_ pitch: Int, _ low: Int = MusicScale.lowestNote, _ high: Int = MusicScale.highestNote) -> Int {
        var p = pitch
        while p < low { p += 12 }
        while p > high { p -= 12 }
        return min(127, max(0, p))
    }
}
