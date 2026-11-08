// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Internal MIDI In and MIDI Out Channel (Track Inspector › General)
//
// Internal MIDI In: a MIDI track takes its MIDI from another MIDI track instead of the
// keyboards. What it gets is the source track's MIDI as it reaches the source's instrument:
// its regions and live keys, after its MIDI FX chain (an arpeggio, a chord trigger), on the
// source's MIDI Out Channel. The receiving track plays that through its own MIDI FX and
// instrument, as live input: Scale Lock fits it (Map to Whites is not applied twice) and the
// Record button records it when the receiving track is the one recording. Keys played while the
// receiving track is selected or armed go to the start of its chain, so they pass through the
// source first (arm the receiver, play, and the source's arpeggio is what gets recorded).
//
// MIDI Out Channel: the channel (1–16) every channel message leaves the track on, into its
// instrument and to any track that takes it as Internal MIDI In. All = leave each message on
// the channel it came in on.
//
// Engine: `ChannelEntry.midiSource / midiOutChannel / keyboardAliases`, `ChannelNode.midiOut`,
// `GraphSnapshot.midiChain` (receivers render after their sources, in chain order).

enum InternalMIDI {
    /// For every track (by index): the index of the track its MIDI comes from, or −1. Only MIDI
    /// tracks send or receive; a source that is missing, itself, not a MIDI track or would close
    /// a loop (A ← B ← A) is ignored, earlier tracks winning.
    static func sources(_ tracks: [Track]) -> [Int] {
        var index: [UUID: Int] = [:]
        for (i, t) in tracks.enumerated() { index[t.id] = i }
        var src = [Int](repeating: -1, count: tracks.count)
        for (i, t) in tracks.enumerated() {
            guard t.kind == .midi, let id = t.internalMidiIn, let s = index[id], s != i, tracks[s].kind == .midi else { continue }
            if reaches(from: s, to: i, src) { continue }
            src[i] = s
        }
        return src
    }

    /// Walking the chain from `start` (start, its source, that one's source…) meets `target`.
    static func reaches(from start: Int, to target: Int, _ src: [Int]) -> Bool {
        var k = start, steps = 0
        while k >= 0 && steps <= src.count {
            if k == target { return true }
            k = src[k]
            steps += 1
        }
        return false
    }

    /// The first track of each track's chain (itself when it takes no Internal MIDI In).
    static func roots(_ src: [Int]) -> [Int] {
        src.indices.map { i in
            var k = i, steps = 0
            while src[k] >= 0 && steps < src.count { k = src[k]; steps += 1 }
            return k
        }
    }

    /// The receivers, every source before the tracks that take its MIDI (render order).
    static func chainOrder(_ src: [Int]) -> [Int] {
        func depth(_ i: Int) -> Int {
            var k = i, d = 0
            while src[k] >= 0 && d < src.count { k = src[k]; d += 1 }
            return d
        }
        return src.indices.filter { src[$0] >= 0 }.sorted { (depth($0), $0) < (depth($1), $1) }
    }

    /// The tracks a track may take its MIDI from: the other MIDI tracks, minus any that already
    /// take theirs from it (directly or down a chain), which would make a loop.
    static func choices(for trackID: UUID, in tracks: [Track]) -> [Track] {
        guard let me = tracks.firstIndex(where: { $0.id == trackID }), tracks[me].kind == .midi else { return [] }
        var withoutMine = tracks
        withoutMine[me].internalMidiIn = nil
        let src = sources(withoutMine)
        return tracks.indices.filter { $0 != me && tracks[$0].kind == .midi && !reaches(from: $0, to: me, src) }.map { tracks[$0] }
    }

    /// Channel messages (note, pressure, CC, program, bend) moved to `channel` (1–16); system
    /// messages and channel 0 (All) are left alone.
    @inline(__always) static func rechannel(_ status: UInt8, to channel: UInt8) -> UInt8 {
        guard channel >= 1 && channel <= 16, status >= 0x80 && status < 0xF0 else { return status }
        return (status & 0xF0) | (channel - 1)
    }

    /// The Inspector's label for a channel setting.
    static func channelLabel(_ channel: Int?) -> String { channel.map(String.init) ?? "All" }
}

extension Session {
    /// Track Inspector › Internal MIDI In. nil = Off (the keyboards). One undo step.
    func setInternalMidiIn(_ trackID: UUID, source: UUID?) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        if let source, !InternalMIDI.choices(for: trackID, in: project.tracks).contains(where: { $0.id == source }) { return }
        edit("Internal MIDI In") { $0.update(trackID) { $0.internalMidiIn = source } }
        let name = source.flatMap { project.track($0)?.name }
        flash(name.map { "\(t.name): MIDI IN FROM \($0)" } ?? "\(t.name): INTERNAL MIDI IN OFF")
    }

    /// Track Inspector › MIDI Out Channel. nil = All (each message keeps its channel).
    func setMidiOutChannel(_ trackID: UUID, channel: Int?) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        let ch = channel.map { max(1, min(16, $0)) }
        edit("MIDI Out Channel") { $0.update(trackID) { $0.midiOutChannel = ch } }
        flash("\(t.name): MIDI OUT CHANNEL \(InternalMIDI.channelLabel(ch).uppercased())")
    }
}
