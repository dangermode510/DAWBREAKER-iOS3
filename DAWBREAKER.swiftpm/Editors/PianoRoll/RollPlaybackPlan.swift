// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - What the engine plays
//
// A clip with the EXPRESSION panel applied: swing moves off-beats, humanize nudges timing and
// velocity (seeded, so the same settings always give the same feel), strum spreads stacked
// notes upward and flam pulls the lowest note of a stack a little early. Built on the main
// thread whenever the clip or a setting changes, then handed to the audio thread. The MIDI
// file writer bakes the same plan, so what you drag out is what you heard.

final class PlaybackPlan {
    struct PlanNote {
        var onTick: Int32
        var offTick: Int32
        var onMs: Float          // milliseconds added to the on time (strum, flam, humanize)
        var pitch: UInt8
        var velocity: UInt8
        var channel: UInt8
        var mpe: UInt8
    }

    struct PlanControl {
        var tick: Int32
        var status: UInt8
        var d1: UInt8
        var d2: UInt8
    }

    let notes: [PlanNote]          // sorted by onTick
    let controls: [PlanControl]    // sorted by tick
    let loopStart: Int32
    let loopEnd: Int32
    let clipIndex: Int
    let channel: UInt8

    init(notes: [PlanNote], controls: [PlanControl], loopStart: Int, loopEnd: Int, clipIndex: Int, channel: Int) {
        self.notes = notes.sorted { $0.onTick < $1.onTick }
        self.controls = controls.sorted { $0.tick < $1.tick }
        self.loopStart = Int32(loopStart)
        self.loopEnd = Int32(max(loopEnd, loopStart + Ticks.quarter))
        self.clipIndex = clipIndex
        self.channel = UInt8(channel & 0x0F)
    }

    /// The plan for one clip, or for several clips played together (standalone, or PLAY ALL CLIPS).
    static func build(state: RollState, clips: [Int]) -> PlaybackPlan {
        var notes: [PlanNote] = []
        var controls: [PlanControl] = []
        for index in clips where state.clips.indices.contains(index) {
            let part = build(state: state, clipIndex: index)
            notes += part.notes
            controls += part.controls
        }
        let first = clips.first ?? state.activeClip
        let loopEnd = max(state.loopEnd, state.loopStart + Ticks.quarter)
        return PlaybackPlan(notes: notes, controls: controls, loopStart: state.loopStart, loopEnd: loopEnd,
                            clipIndex: first, channel: state.clips[min(max(first, 0), state.clips.count - 1)].channel)
    }

    static func build(state: RollState, clipIndex: Int) -> PlaybackPlan {
        let clip = state.clips[clipIndex]
        var out: [PlanNote] = []
        out.reserveCapacity(clip.notes.count)
        let swing = Double(min(max(state.swing, 50), 75))
        let humanize = Double(max(0, state.humanizeMs))
        let quarter = Ticks.quarter

        // 1. Swing and humanize, note by note.
        var placed: [(note: Note, tick: Int, ms: Float, velocity: Int)] = []
        placed.reserveCapacity(clip.notes.count)
        for note in clip.notes where !note.muted {
            var tick = note.start
            let inBeat = ((note.start % quarter) + quarter) % quarter
            let beatStart = note.start - inBeat
            let amount = (swing - 50) / 100 * Double(quarter)        // how far the off-beat 8th moves
            if abs(inBeat - quarter / 2) <= 30 {
                tick = beatStart + quarter / 2 + Int(amount.rounded())
            } else if abs(inBeat - quarter / 4) <= 30 || abs(inBeat - quarter * 3 / 4) <= 30 {
                tick = note.start + Int((amount / 2).rounded())
            }
            var ms: Float = 0
            var velocity = note.velocity
            if humanize > 0 {
                // Seeded by the note, so moving the slider scales the same feel instead of rerolling it.
                var r = SeededRandom(seed: UInt64(note.id) &* 2_654_435_761 ^ UInt64(max(0, state.seed)))
                ms = Float((r.unit() * 2 - 1) * humanize)
                let v = Int((r.unit() * 2 - 1) * humanize / 50 * 18)
                velocity = min(127, max(1, velocity + v))
            }
            placed.append((note, tick, ms, velocity))
        }

        // 2. Strum and flam on stacks (notes starting together).
        placed.sort { $0.tick != $1.tick ? $0.tick < $1.tick : $0.note.pitch < $1.note.pitch }
        var i = 0
        var mpeChannel = 1
        while i < placed.count {
            var j = i + 1
            while j < placed.count, abs(placed[j].tick - placed[i].tick) <= 2 { j += 1 }
            let stack = placed[i..<j].sorted { $0.note.pitch < $1.note.pitch }
            for (k, item) in stack.enumerated() {
                var ms = item.ms
                if stack.count > 1 {
                    ms += Float(k) * state.strumMs
                    if k == 0 { ms -= state.flamMs }
                }
                var channel = clip.channel
                if state.mpeMode {
                    channel = 1 + (mpeChannel % 15)     // channels 2...16
                    mpeChannel += 1
                }
                let pitch = min(127, max(0, item.note.pitch + state.transpose))
                out.append(PlanNote(onTick: Int32(item.tick), offTick: Int32(item.tick + max(1, item.note.length)),
                                    onMs: ms, pitch: UInt8(pitch), velocity: UInt8(min(127, max(1, item.velocity))),
                                    channel: UInt8(channel & 0x0F), mpe: UInt8(min(127, max(0, item.note.mpe)))))
            }
            i = j
        }

        // 3. Lanes.
        var controls: [PlanControl] = []
        let master = UInt8(clip.channel & 0x0F)
        for p in clip.lanes.pitchBend {
            let v = Int(min(max(p.value, 0), 1) * 16383)
            controls.append(PlanControl(tick: Int32(p.tick), status: 0xE0 | master, d1: UInt8(v & 0x7F), d2: UInt8(v >> 7)))
        }
        for p in clip.lanes.sustain {
            controls.append(PlanControl(tick: Int32(p.tick), status: 0xB0 | master, d1: 64, d2: p.value >= 0.5 ? 127 : 0))
        }
        for p in clip.lanes.mod {
            controls.append(PlanControl(tick: Int32(p.tick), status: 0xB0 | master, d1: UInt8(min(max(state.laneController, 0), 127)),
                                        d2: UInt8(min(max(p.value, 0), 1) * 127)))
        }
        let loopEnd = max(state.loopEnd, state.loopStart + Ticks.quarter)
        return PlaybackPlan(notes: out, controls: controls, loopStart: state.loopStart, loopEnd: loopEnd,
                            clipIndex: clipIndex, channel: clip.channel)
    }

    /// The plan as MIDI file events, with the millisecond offsets turned into ticks at `tempo`.
    func events(tempo: Double) -> [MIDIEvent] {
        var out: [MIDIEvent] = []
        out.reserveCapacity(notes.count * 3 + controls.count)
        let ticksPerMs = tempo / 60 / 1000 * Double(Ticks.ppq)
        for n in notes {
            let on = max(0, Int(n.onTick) + Int((Double(n.onMs) * ticksPerMs).rounded()))
            let off = max(on + 1, Int(n.offTick) + Int((Double(n.onMs) * ticksPerMs).rounded()))
            out.append(MIDIEvent(tick: on, status: 0xB0 | n.channel, d1: 74, d2: n.mpe))
            out.append(MIDIEvent(tick: on, status: 0x90 | n.channel, d1: n.pitch, d2: n.velocity))
            out.append(MIDIEvent(tick: off, status: 0x80 | n.channel, d1: n.pitch, d2: 64))
        }
        for c in controls {
            out.append(MIDIEvent(tick: Int(c.tick), status: c.status, d1: c.d1, d2: c.d2))
        }
        return out.sorted()
    }
}
