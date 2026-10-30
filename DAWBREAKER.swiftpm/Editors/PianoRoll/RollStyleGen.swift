// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - The style generators: Chords, Bass and Melody in a genre
//
// Chords picks a progression from the style and voices it the way the genre does. Bass and
// Melody read the harmony from the Chords clip when it has notes (so generate Chords first and
// the others follow it), otherwise from a progression of the style.

enum StyleGen {
    typealias Context = Generators.Context
    static let sixteenth = Ticks.quarter / 4
    static let eighth = Ticks.quarter / 2

    // MARK: Harmony

    /// What chord is sounding at a tick: root (semitones from the tonic) and the chord's pitch classes.
    struct Harmony {
        var start: Int
        var end: Int
        var rootPitch: Int             // an absolute MIDI pitch for the root (any octave)
        var pitches: [Int]             // the chord tones, ascending, absolute
    }

    /// The harmony over the loop: from the Chords clip when it has notes, else a style progression.
    static func harmony(_ c: Context, _ r: inout SeededRandom) -> [Harmony] {
        if let chords = c.chordsClip, !chords.notes.filter({ !$0.muted }).isEmpty {
            // Group the Chords clip's notes by start (a stack = a chord), ordered in time.
            let total = c.bars * c.barTicks
            let notes = chords.notes.filter { !$0.muted }.sorted { $0.start < $1.start }
            var stacks: [(start: Int, pitches: [Int])] = []
            for n in notes {
                if let last = stacks.last, abs(n.start - last.start) <= sixteenth / 2 {
                    stacks[stacks.count - 1].pitches.append(n.pitch)
                } else {
                    stacks.append((n.start, [n.pitch]))
                }
            }
            var out: [Harmony] = []
            for (i, s) in stacks.enumerated() {
                let end = i + 1 < stacks.count ? stacks[i + 1].start : total
                let pitches = Array(Set(s.pitches)).sorted()
                out.append(Harmony(start: s.start, end: max(end, s.start + sixteenth), rootPitch: pitches.first ?? 60, pitches: pitches))
            }
            if let first = out.first, first.start > 0 { out[0].start = 0 }
            return out
        }
        let progression = pickProgression(c, &r)
        return progressionHarmony(progression, c)
    }

    static func pickProgression(_ c: Context, _ r: inout SeededRandom) -> Progression {
        let minorKey = c.scale.steps.contains(3) && !c.scale.steps.contains(4)
        let all = StyleBook.progressions(c.style)
        let fitting = all.filter { $0.minor == minorKey }
        return r.pick(fitting.isEmpty ? all : fitting)
    }

    static func progressionHarmony(_ p: Progression, _ c: Context) -> [Harmony] {
        let total = c.bars * c.barTicks
        var out: [Harmony] = []
        var tick = 0, i = 0
        while tick < total {
            let chord = p.chords[i % p.chords.count]
            let root = 48 + c.root + chord.root                 // C3 region; voicing moves it
            let pitches = chord.quality.intervals.map { root + $0 }
            let length = p.barsPerChord * c.barTicks
            out.append(Harmony(start: tick, end: min(total, tick + length), rootPitch: root, pitches: pitches))
            tick += length; i += 1
        }
        return out
    }

    // MARK: Chords

    static func chords(_ c: Context, _ r: inout SeededRandom, pads: Bool) -> [Note] {
        let feel = StyleBook.chordFeel(c.style)
        let progression = pickProgression(c, &r)
        let harmony = progressionHarmony(progression, c)
        var notes: [Note] = []
        for h in harmony {
            let voiced = voice(h, feel: feel, c)
            let rhythm: ChordFeel.Rhythm = pads ? .sustained : feel.rhythm
            switch rhythm {
            case .sustained:
                let length = h.end - h.start - (r.chance(0.4) ? sixteenth : 0)
                for p in voiced { notes.append(Note(id: 0, pitch: p, start: h.start, length: max(sixteenth, length), velocity: feel.velocity + r.int(-6...6))) }
            case .pulse:
                // Neo soul: the chord re-struck on 1 and the "and" of 2 or 3, slightly uneven.
                var t = h.start
                while t < h.end {
                    let hits = r.chance(0.5) ? [0, eighth * 3] : [0, eighth * 5]
                    for off in hits where t + off < h.end {
                        let length = min(h.end - (t + off), Ticks.quarter * (r.chance(0.5) ? 2 : 1))
                        for p in voiced { notes.append(Note(id: 0, pitch: p, start: t + off, length: length, velocity: feel.velocity + r.int(-10...6))) }
                    }
                    t += c.barTicks
                }
            case .stabs(let positions):
                var t = h.start
                while t < h.end {
                    for pos in positions where r.chance(0.9) {
                        let start = t + pos * sixteenth
                        guard start < h.end else { continue }
                        let length = feel.staccato ? sixteenth / 2 + sixteenth / 4 : sixteenth
                        let accent = pos % 4 == 0
                        for p in voiced { notes.append(Note(id: 0, pitch: p, start: start, length: length, velocity: min(127, feel.velocity + (accent ? 8 : -8) + r.int(-5...5)))) }
                    }
                    t += c.barTicks
                }
            }
        }
        return notes
    }

    /// Voices a chord the way the style does and keeps it in a playable range.
    static func voice(_ h: Harmony, feel: ChordFeel, _ c: Context) -> [Int] {
        let base = (feel.octave + 1) * 12 + ((h.rootPitch % 12) + 12) % 12
        var tones = h.pitches.map { base + (($0 - h.rootPitch) % 24 + 24) % 24 }
        tones = Array(Set(tones)).sorted()
        if feel.rootless, tones.count > 3 { tones.removeFirst() }
        if feel.spread, tones.count >= 3 {
            // Root low, the colour an octave up, like a Rhodes player with a sub underneath.
            let root = tones[0]
            tones = [root] + tones.dropFirst().map { $0 < root + 7 ? $0 + 12 : $0 }
        }
        // Keep the top within reach.
        while let top = tones.last, top > (feel.octave + 2) * 12 + 11 + (feel.spread ? 7 : 0) { tones = tones.map { $0 - 12 } }
        return tones.map { Generators.clamp($0) }
    }

    // MARK: Bass

    static func bass(_ c: Context, _ r: inout SeededRandom, walk: Bool) -> [Note] {
        let feel = StyleBook.bassFeel(c.style)
        let harmony = Self.harmony(c, &r)
        let pattern: BassFeel.Pattern = walk ? (c.style == .detroit ? .bounce : .melodic) : r.pick(feel.patterns)
        var notes: [Note] = []
        let low = (feel.octave + 1) * 12          // C1 = 24
        func rootNote(_ h: Harmony) -> Int {
            var p = low + ((h.rootPitch % 12) + 12) % 12
            if p > low + 7 { p -= 12 }               // keep 808s between G0 and G1-ish
            return max(24, p)
        }
        for (hi, h) in harmony.enumerated() {
            let root = rootNote(h)
            let fifth = root + 7
            let next = harmony[(hi + 1) % harmony.count]
            let nextRoot = rootNote(next)
            let span = h.end - h.start
            let v = feel.velocity
            switch pattern {
            case .rootHeld:
                notes.append(Note(id: 0, pitch: root, start: h.start, length: max(sixteenth / 2, span - sixteenth), velocity: v))
            case .longSlide:
                // Trap R&B: 1-2 bar notes alternating root and fifth, a short slide note into the next chord.
                var t = h.start
                var useFifth = false
                while t < h.end {
                    let len = min(h.end - t, c.barTicks * (r.chance(0.5) ? 2 : 1))
                    let last = t + len >= h.end
                    let slide = last && nextRoot != root && span >= Ticks.quarter
                    notes.append(Note(id: 0, pitch: useFifth ? fifth : root, start: t, length: max(sixteenth / 2, slide ? len - eighth : len), velocity: v))
                    if slide { notes.append(Note(id: 0, pitch: nextRoot + (nextRoot > root ? -1 : 1), start: h.end - eighth, length: eighth, velocity: v - 12)) }
                    t += len; useFifth.toggle()
                }
            case .rootFifth:
                var t = h.start
                while t < h.end {
                    notes.append(Note(id: 0, pitch: root, start: t, length: Ticks.quarter * 2 - sixteenth, velocity: v))
                    if t + Ticks.quarter * 2 < h.end {
                        notes.append(Note(id: 0, pitch: r.chance(0.7) ? fifth : root, start: t + Ticks.quarter * 2, length: Ticks.quarter + eighth, velocity: v - 8))
                        if r.chance(0.5) {
                            let passing = c.scale.step(root, by: nextRoot > root ? -1 : 1, root: c.root)
                            notes.append(Note(id: 0, pitch: Generators.clamp(passing, 24, 55), start: t + Ticks.quarter * 3 + eighth, length: eighth, velocity: v - 16))
                        }
                    }
                    t += c.barTicks
                }
            case .tresillo:
                // 3-3-2 on the 16th grid, run-up into the next chord at the end.
                var t = h.start
                while t < h.end {
                    let hits = [(0, 3), (3, 3), (6, 2), (8, 3), (11, 3), (14, 2)]
                    for (pos, lenSteps) in hits where r.chance(0.85) {
                        let start = t + pos * sixteenth
                        guard start < h.end else { continue }
                        let pitch = pos == 8 && r.chance(0.4) ? fifth : root
                        notes.append(Note(id: 0, pitch: pitch, start: start, length: lenSteps * sixteenth - sixteenth / 4, velocity: pos == 0 ? v : v - 10))
                    }
                    t += c.barTicks
                }
                if nextRoot != root, span >= c.barTicks, r.chance(0.6) {
                    // Scale-tone run-up over the last two 16ths into the next root.
                    let dir = nextRoot > root ? -1 : 1
                    let one = c.scale.step(nextRoot, by: dir, root: c.root)
                    let two = c.scale.step(nextRoot, by: dir * 2, root: c.root)
                    notes.removeAll { $0.start >= h.end - 2 * sixteenth && $0.start < h.end }
                    notes.append(Note(id: 0, pitch: Generators.clamp(two, 24, 55), start: h.end - 2 * sixteenth, length: sixteenth, velocity: v - 14))
                    notes.append(Note(id: 0, pitch: Generators.clamp(one, 24, 55), start: h.end - sixteenth, length: sixteenth, velocity: v - 10))
                }
            case .bounce:
                // Detroit: quick 8ths and 16ths jumping root / octave / fifth, slides as short lead-in notes.
                var t = h.start
                let shape = r.pick([[0, 0, 12, 0, 7, 0, 12, 7], [0, 12, 0, 7, 0, 12, 0, 0], [0, 0, 7, 12, 0, 0, 7, 5]])
                while t < h.end {
                    for (i, off) in shape.enumerated() where r.chance(0.9) {
                        let start = t + i * eighth
                        guard start < h.end else { continue }
                        let p = root + off
                        let len = r.chance(0.3) ? sixteenth : eighth - sixteenth / 4
                        notes.append(Note(id: 0, pitch: Generators.clamp(p, 24, 60), start: start, length: len, velocity: i % 2 == 0 ? v : v - 14))
                    }
                    t += c.barTicks
                }
                if nextRoot != root {
                    notes.removeAll { $0.start >= h.end - sixteenth && $0.start < h.end }
                    notes.append(Note(id: 0, pitch: Generators.clamp(nextRoot + (nextRoot > root ? -2 : 2), 24, 60), start: h.end - sixteenth, length: sixteenth, velocity: v - 10))
                }
            case .melodic:
                // Neo soul / R&B: root on 1, chord tones and passing notes on off-beat 16ths.
                var t = h.start
                let tones = h.pitches.map { low + (($0 - h.rootPitch) % 12 + 12) % 12 }.filter { $0 <= low + 12 }
                while t < h.end {
                    notes.append(Note(id: 0, pitch: root, start: t, length: Ticks.quarter + eighth, velocity: v))
                    let offs = [eighth * 3, Ticks.quarter * 2, Ticks.quarter * 2 + eighth + sixteenth, Ticks.quarter * 3 + sixteenth, Ticks.quarter * 3 + eighth + sixteenth]
                    for (i, off) in offs.enumerated() where r.chance(i == 1 ? 0.9 : 0.5) && t + off < h.end {
                        let p = i == 1 ? (r.chance(0.5) ? fifth : root) : (r.chance(0.6) ? r.pick(tones.isEmpty ? [root] : tones) : c.scale.step(root, by: r.pick([-1, 1, 2]), root: c.root))
                        notes.append(Note(id: 0, pitch: Generators.clamp(p, 24, 55), start: t + off, length: min(i == 1 ? Ticks.quarter : eighth, h.end - (t + off)), velocity: v - (i == 1 ? 6 : 16)))
                    }
                    t += c.barTicks
                }
            case .octaveAccent:
                // Bay cruiser: the root held for the chord, an octave jump on the "and" of 4.
                var t = h.start
                while t < h.end {
                    let len = min(h.end - t, c.barTicks)
                    let pop = len >= Ticks.quarter && r.chance(0.8)
                    notes.append(Note(id: 0, pitch: root, start: t, length: max(sixteenth / 2, pop ? len - eighth : len), velocity: v))
                    if pop { notes.append(Note(id: 0, pitch: root + 12, start: t + len - eighth, length: eighth, velocity: v - 10)) }
                    t += len
                }
            }
        }
        return notes
    }

    // MARK: Melody

    static func melody(_ c: Context, _ r: inout SeededRandom) -> [Note] {
        let feel = StyleBook.melodyFeel(c.style)
        let harmony = Self.harmony(c, &r)
        let total = c.bars * c.barTicks
        let stepsPerBar = c.barTicks / sixteenth
        let pentaMinor = [0, 3, 5, 7, 10], pentaMajor = [0, 2, 4, 7, 9]
        let minorKey = c.scale.steps.contains(3) && !c.scale.steps.contains(4)
        let allowed: Set<Int> = feel.pentatonic ? Set((minorKey ? pentaMinor : pentaMajor).map { ($0 + c.root) % 12 }) : Set(c.scale.steps.map { ($0 + c.root) % 12 })
        func inSet(_ p: Int) -> Bool { allowed.contains(((p % 12) + 12) % 12) }
        func nearest(_ p: Int) -> Int {
            if inSet(p) { return p }
            for d in 1...6 { if inSet(p - d) { return p - d }; if inSet(p + d) { return p + d } }
            return p
        }
        func stepFrom(_ p: Int, _ by: Int) -> Int {
            var q = p, moved = 0
            let dir = by > 0 ? 1 : -1
            while moved < abs(by) { q += dir; if inSet(q) { moved += 1 } }
            return q
        }
        /// Pitch classes of the chord sounding at a tick.
        func chordTones(at tick: Int) -> [Int] {
            let h = harmony.last { $0.start <= tick } ?? harmony[0]
            return h.pitches.map { (($0 % 12) + 12) % 12 }
        }

        // A rhythm motif per bar: onsets in 16ths with lengths, at the style's density.
        func motif() -> [(step: Int, len: Int)] {
            var m: [(step: Int, len: Int)] = []
            let target = max(2, Int((feel.density * Double(c.barTicks / Ticks.quarter)).rounded()))
            var step = r.chance(0.3) ? 2 : 0
            while step < stepsPerBar && m.count < target {
                let len = r.pick(feel.density >= 1.8 ? [1, 1, 2, 2] : [1, 2, 2, 3, 4])
                m.append((step, min(len, stepsPerBar - step)))
                step += r.pick(feel.density >= 1.8 ? [1, 2, 2] : [2, 2, 3, 4])
            }
            return m
        }
        let motifA = motif(), motifB = feel.repeatMotif ? motifA : motif()

        let centre = (feel.low + feel.high) / 2
        var pitch = nearest(centre)
        var notes: [Note] = []
        var barPitches: [[Int]] = []
        for bar in 0..<c.bars {
            let m = bar % 2 == 0 ? motifA : motifB
            var ps: [Int] = []
            for (i, hit) in m.enumerated() {
                let tick = bar * c.barTicks + hit.step * sixteenth
                let tones = chordTones(at: tick)
                let onChord = tones.contains(((pitch % 12) + 12) % 12)
                if i == 0 && (bar == 0 || r.chance(0.6)) {
                    // Phrases start on a chord tone near the centre.
                    let candidates = (feel.low...feel.high).filter { tones.contains(($0 % 12 + 12) % 12) && inSet($0) }
                    pitch = candidates.min { abs($0 - centre) < abs($1 - centre) } ?? pitch
                } else if r.chance(feel.stepBias) {
                    var dir = r.pick([-1, 1])
                    if pitch > centre + 5 { dir = -1 } else if pitch < centre - 5 { dir = 1 }
                    pitch = stepFrom(pitch, dir * (r.chance(0.7) ? 1 : 2))
                } else {
                    let candidates = (feel.low...feel.high).filter { tones.contains(($0 % 12 + 12) % 12) && inSet($0) && abs($0 - pitch) <= 7 && $0 != pitch }
                    pitch = candidates.isEmpty ? pitch : r.pick(candidates)
                }
                if !onChord && r.chance(0.5) {
                    // Pull strong beats onto a chord tone.
                    if hit.step % 4 == 0, let t = (feel.low...feel.high).filter({ tones.contains(($0 % 12 + 12) % 12) && abs($0 - pitch) <= 2 }).first { pitch = t }
                }
                pitch = max(feel.low, min(feel.high, pitch))
                ps.append(pitch)
            }
            barPitches.append(ps)
        }
        if feel.repeatMotif && c.bars >= 3 { barPitches[2] = barPitches[0] }
        for bar in 0..<c.bars {
            let m = bar % 2 == 0 ? motifA : motifB
            for (i, hit) in m.enumerated() where i < barPitches[bar].count {
                let start = bar * c.barTicks + hit.step * sixteenth
                guard start < total else { continue }
                let p = barPitches[bar][i]
                let length = min(hit.len * sixteenth, total - start)
                let accent = hit.step % 4 == 0
                let velocity = min(127, max(40, feel.velocity + (accent ? 6 : -6) + r.int(-8...8)))
                if r.chance(feel.chromaticApproach), start >= sixteenth / 2 {
                    // A half-step approach from below, just before the note.
                    notes.append(Note(id: 0, pitch: p - 1, start: start - sixteenth / 2, length: sixteenth / 2, velocity: velocity - 20))
                }
                notes.append(Note(id: 0, pitch: p, start: start, length: length, velocity: velocity))
            }
        }
        return notes
    }
}
