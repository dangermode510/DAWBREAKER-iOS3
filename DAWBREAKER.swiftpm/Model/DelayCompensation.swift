// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Plug-in delay compensation (the pure rules)
//
// A plug-in with latency (PRISM EQ in LINEAR PHASE, TUNE, RESTORE, VOXFORM, a look-ahead
// limiter, an AUv3) makes its channel arrive late. Compensation delays everything else by the
// difference, wherever signals meet (an aux, a Summing Stack main, the master), so the whole mix
// stays in time with the timeline:
//
//   natural(c) = what arrives at c's input + c's own plug-ins' latency
//   input(t)   = the latest natural(c) of everything that plays into t (outputs and sends)
//   each connection c → t is delayed by input(t) − natural(c)
//
// Every connection has its own delay (a track's output and each of its sends), so a track that
// plays into the master directly and into an aux with a latent plug-in lines up on both paths.
// Sends only count toward auxes that render later (as in the graph). A monitored audio input
// is never delayed. A MIDI live path uses its undelayed output when auditioning or recording;
// ordinary song playback keeps its route delay so existing notes remain with the metronome.
// What a performer plays is moved earlier by the mix's total delay when it is recorded.
// The master's output is late by `total` (the master's input delay plus its own plug-ins):
// the metronome is delayed to match and every offline render skips that much at the start.

enum DelayCompensation {
    struct Plan: Equatable {
        /// Per channel (tracks then buses): delay on its output connection.
        var output: [Int]
        /// Per channel: delay on send k (0 = none or no such send).
        var sends: [[Int]]
        /// Per channel: what arrives at its input (summing channels; 0 for a source).
        var input: [Int]
        /// What arrives at the master's input.
        var masterInput: Int
        /// The master's output: masterInput + the master's own plug-ins.
        var total: Int

        static func none(channels: Int, sends: Int) -> Plan {
            Plan(output: Array(repeating: 0, count: channels), sends: Array(repeating: Array(repeating: 0, count: sends), count: channels),
                 input: Array(repeating: 0, count: channels), masterInput: 0, total: 0)
        }
        var isEmpty: Bool { total == 0 && output.allSatisfy { $0 == 0 } && sends.allSatisfy { $0.allSatisfy { $0 == 0 } } }
    }

    /// - Parameters:
    ///   - rack: per channel (tracks then buses), its plug-ins' latency in samples.
    ///   - targets: per channel, where its output goes (a channel index, −1 = master, −2 = nowhere).
    ///   - order: the render order (everything before what it feeds).
    ///   - sends: per channel, the send slots in use (send k plays into channel trackCount + k).
    ///   - summing: per channel, true when its input is what plays into it (an aux, a stack main).
    ///   - live: per channel, true = never delayed (monitoring its input, armed MIDI).
    ///   - masterRack: the master's own plug-ins' latency.
    static func plan(rack: [Int], targets: [Int], order: [Int], sends: [[Int]], trackCount: Int, summing: [Bool],
                     live: [Bool], masterRack: Int, sendSlots: Int) -> Plan {
        let n = rack.count
        guard n > 0, targets.count == n, order.count == n, sends.count == n, summing.count == n, live.count == n else {
            return .none(channels: n, sends: sendSlots)
        }
        var position = Array(repeating: 0, count: n)
        for (k, c) in order.enumerated() where c >= 0 && c < n { position[c] = k }
        var arrive = Array(repeating: 0, count: n)      // latest natural(input) seen so far, per summing channel
        var natural = Array(repeating: 0, count: n)
        var input = Array(repeating: 0, count: n)
        var master = 0
        func sendTarget(_ c: Int, _ k: Int) -> Int? {
            let b = trackCount + k
            return b >= 0 && b < n && b != c && position[b] > position[c] ? b : nil
        }
        for c in order where c >= 0 && c < n {
            input[c] = summing[c] ? arrive[c] : 0
            natural[c] = input[c] + max(0, rack[c])
            let t = targets[c]
            if t == -1 { master = max(master, natural[c]) } else if t >= 0 && t < n { arrive[t] = max(arrive[t], natural[c]) }
            for k in sends[c] { if let b = sendTarget(c, k) { arrive[b] = max(arrive[b], natural[c]) } }
        }
        var output = Array(repeating: 0, count: n)
        var sendDelays = Array(repeating: Array(repeating: 0, count: sendSlots), count: n)
        for c in 0..<n where !live[c] {
            let t = targets[c]
            if t == -1 { output[c] = master - natural[c] } else if t >= 0 && t < n { output[c] = input[t] - natural[c] }
            output[c] = max(0, output[c])
            for k in sends[c] where k >= 0 && k < sendSlots {
                if let b = sendTarget(c, k) { sendDelays[c][k] = max(0, input[b] - natural[c]) }
            }
        }
        return Plan(output: output, sends: sendDelays, input: input, masterInput: master, total: master + max(0, masterRack))
    }

    /// A sidechain key in time with the slot that hears it. The key leaves its source after the
    /// source's plug-ins (`input(source) + rack(source)`); the slot hears its own audio after what
    /// came into its channel and the plug-ins in front of it (`input(receiver) + before`). A key
    /// that would arrive early waits the difference. One that would arrive late can't be pulled
    /// earlier, so it is left as it is (0).
    /// - Parameters:
    ///   - source: the key's channel (tracks then buses).
    ///   - receiver: the listening channel, or −1 for the master.
    ///   - rack: per channel, its own latency (instrument + plug-ins), as given to `plan`.
    ///   - before: the latency in the receiver ahead of the listening slot (its instrument and the
    ///     slots before it).
    static func keyDelay(_ plan: Plan, source: Int, receiver: Int, rack: [Int], before: Int) -> Int {
        guard source >= 0, source < plan.input.count, source < rack.count, receiver < plan.input.count else { return 0 }
        let leaves = plan.input[source] + max(0, rack[source])
        let heard = (receiver < 0 ? plan.masterInput : plan.input[receiver]) + max(0, before)
        return max(0, heard - leaves)
    }

    /// True when a key from `source` reaches `receiver` (−1 = master) in the same block, so its
    /// delay can be exact: a track's key reaches every track (keyed tracks render after their
    /// sources), every aux and the master; an aux's key reaches the master and the auxes that
    /// render after it. A stack main's key, or an aux's key to a track, comes a block late
    /// (Engine/Sidechain.swift) and is left alone.
    static func keyInSameBlock(source: Int, receiver: Int, trackCount: Int, order: [Int], mains: [Bool]) -> Bool {
        if receiver < 0 { return true }
        if source < trackCount {
            if source < mains.count && mains[source] { return false }
            return true
        }
        if receiver < trackCount { return false }
        guard let s = order.firstIndex(of: source), let r = order.firstIndex(of: receiver) else { return false }
        return s < r
    }
}

/// The instrument's written MIDI and live keys share one synth and rack. Do not advance
/// written playback just because its track is selected/armed in Low Latency Mode. With
/// actual record/audition (or an empty instrument) keep the live input's undelayed path;
/// ordinary Space playback of written notes takes priority over live jamming on that
/// same populated instrument. Live audio input monitoring is a separate, unchanged path.
enum MIDILiveTiming {
    @inline(__always) static func bypassCompensation(livePath: Bool, playing: Bool, recording: Bool,
                                                   hasWrittenPlayback: Bool) -> Bool {
        livePath && (!playing || recording || !hasWrittenPlayback)
    }

    /// Main-thread graph build. Internal MIDI In can make a destination play written
    /// notes from any ancestor even when the destination's own roll is empty.
    static func hasWrittenPlayback(at track: Int, ownWritten: [Bool], sources: [Int]) -> Bool {
        var c = track, walked = 0
        while c >= 0 && c < ownWritten.count && walked < ownWritten.count {
            if ownWritten[c] { return true }
            guard c < sources.count else { return false }
            c = sources[c]
            walked += 1
        }
        return false
    }
}

/// A stereo delay whose length can change on the audio thread without allocating (up to
/// `capacity − 1` samples): the metronome's line, so the clicks stay with the compensated mix.
/// A new length clears the line (a click in flight is dropped rather than doubled).
final class VariableDelay {
    static let capacity = 1 << 17          // 2.7 s at 48 kHz
    private let l: UnsafeMutablePointer<Float>
    private let r: UnsafeMutablePointer<Float>
    private var write = 0
    // Frames written since reset, capped at delay. Until then the old ring is invalid.
    private var primed = 0
    private(set) var delay = 0
    /// Silent samples fed since the last sound (a quiet line costs nothing).
    private var quiet = Int.max / 2

    init() {
        l = .allocate(capacity: Self.capacity); l.initialize(repeating: 0, count: Self.capacity)
        r = .allocate(capacity: Self.capacity); r.initialize(repeating: 0, count: Self.capacity)
    }
    deinit { l.deallocate(); r.deallocate() }

    /// Audio thread.
    func setDelay(_ samples: Int) {
        let d = min(max(samples, 0), Self.capacity - 1)
        guard d != delay else { return }
        delay = d
        reset()
    }

    /// Audio thread. O(1) invalidation; never clear a potentially multi-second buffer
    /// in a transport callback. The next delay frames output silence as they are filled.
    @inline(__always) func reset() {
        write = 0
        primed = 0
        quiet = Int.max / 2
    }

    /// True while something fed in is still to come out.
    var isBusy: Bool { quiet < delay }

    /// Audio thread. In place; `silent` = the input is silence. Returns false when the output is
    /// silence too (nothing to add).
    @discardableResult
    func process(_ inL: UnsafeMutablePointer<Float>, _ inR: UnsafeMutablePointer<Float>, silent: Bool, frames: Int) -> Bool {
        if delay == 0 { return !silent }
        if silent {
            if quiet >= delay { return false }
            inL.update(repeating: 0, count: frames); inR.update(repeating: 0, count: frames)
            quiet += frames
        } else {
            quiet = 0
        }
        let size = Self.capacity, mask = size - 1
        var w = write
        let warm = min(frames, delay - primed)
        for i in 0..<warm {
            l[w] = inL[i]; r[w] = inR[i]
            inL[i] = 0; inR[i] = 0
            w = (w + 1) & mask
        }
        primed += warm
        for i in warm..<frames {
            let rd = (w - delay) & mask
            let a = inL[i], b = inR[i]
            inL[i] = l[rd]; inR[i] = r[rd]
            l[w] = a; r[w] = b
            w = (w + 1) & mask
        }
        write = w
        return true
    }
}
