// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sidechain keys between channels
//
// A rack slot can listen to another channel: `RackSlot.sidechainSource` names a track or an aux,
// and a processor that takes a key (`SidechainReceiver`, PRISM EQ's KEY EXT bands) gets that
// channel's signal before every block. Or it keys from the device input (`RackSlot.sidechainInput`,
// Input 1-2 / Input 1 / Input 2): the engine copies each block's input into one tap of its own
// (`AudioEngine.inputKeyTap`) before the graph renders, so the key is from the same block.
//
// The key is the source's signal AFTER its Audio FX inserts and BEFORE its fader, pan and mute
// (like a pre-fader send), so riding or muting the source never changes what the key hears.
//
// Timing: a source's tap is written the moment its plug-ins finish. Tracks that key from other
// tracks render after them (`SidechainOrder.lateTracks`, the same late phase as Internal MIDI
// In), so the key is from the same block. A slot on an aux or the master hears every track's key
// from the same block (tracks render first); a key from an aux that renders later, a stack main,
// or a loop (A keys B, B keys A) arrives one block later, never out of range.

/// One channel's post-insert signal, kept for the slots that key from it.
final class SidechainTap {
    let left: SampleBuffer
    let right: SampleBuffer
    /// Audio thread: frames in the buffers (the last block captured).
    private(set) var frames = 0
    /// Audio thread: counts captures, so a key's delay line moves on once per captured block
    /// however many feeds (a fading rack order keeps two) deliver it.
    private(set) var serial: UInt32 = 0

    init(maximumFrames: Int) {
        left = SampleBuffer(capacity: maximumFrames)
        right = SampleBuffer(capacity: maximumFrames)
    }

    /// Audio thread: keep this block.
    @inline(__always) func capture(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames n: Int) {
        let c = min(n, left.capacity)
        left.pointer.update(from: l, count: c)
        right.pointer.update(from: r, count: c)
        frames = c
        serial &+= 1
    }
}

/// A sidechain key's delay (plug-in delay compensation, `DelayCompensation.keyDelay`): the key
/// waits for the latency of the listening channel's own path, so it lines up with what the slot
/// hears. Reused across graph builds while its length holds, so the key never drops out.
final class SidechainKeyLine {
    let delay: Int
    /// The delayed key handed to the slot.
    let left: SampleBuffer
    let right: SampleBuffer
    private let ringL: SampleBuffer
    private let ringR: SampleBuffer
    private var write = 0
    private var frames = 0
    // Samples valid since initialization/reset; reset never clears a large ring on the audio thread.
    private var valid = 0
    private var lastSerial: UInt32 = 0
    private var fed = false

    init(delay: Int, maximumFrames: Int) {
        self.delay = max(0, delay)
        left = SampleBuffer(capacity: maximumFrames)
        right = SampleBuffer(capacity: maximumFrames)
        ringL = SampleBuffer(capacity: self.delay + 1)
        ringR = SampleBuffer(capacity: self.delay + 1)
    }

    /// Clear a disconnected/nested-bypassed key without touching ring storage.
    func reset() { write = 0; valid = 0; frames = 0; fed = false }

    /// Audio thread: the tap's block through the line (once per captured block). Returns the
    /// frames now in `left` / `right`.
    @inline(__always) func run(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames n: Int, serial: UInt32) -> Int {
        if fed && serial == lastSerial { return frames }
        fed = true
        lastSerial = serial
        let c = min(n, left.capacity), size = ringL.capacity
        if delay == 0 {
            left.pointer.update(from: l, count: c); right.pointer.update(from: r, count: c)
            frames = c
            return c
        }
        let ol = left.pointer, or = right.pointer, rl = ringL.pointer, rr = ringR.pointer
        var w = write
        for i in 0..<c {
            var rd = w - delay
            if rd < 0 { rd += size }
            let a = l[i], b = r[i]
            ol[i] = valid >= delay ? rl[rd] : 0; or[i] = valid >= delay ? rr[rd] : 0
            if valid < delay { valid += 1 }
            rl[w] = a; rr[w] = b
            w += 1
            if w == size { w = 0 }
        }
        write = w
        frames = c
        return c
    }
}

/// One slot's link to its key, built with the snapshot.
struct SidechainFeed {
    let receiver: SidechainReceiver
    let tap: SidechainTap
    /// The source in the snapshot's channel list (tracks then buses), −1 = not a channel there.
    let sourceIndex: Int
    /// A key from the device input: `InputChannels.rawValue` (0 Input 1-2, 1 Input 1 alone,
    /// 2 Input 2 alone); −1 = a channel's key.
    var inputSide = -1
    /// Delay compensation: the key's wait, when the listening path is later than the key
    /// (`DelayCompensation.keyDelay`); nil = the key is heard as it comes.
    var line: SidechainKeyLine? = nil

    /// Audio thread: hand the key to the slot's processor for the coming block (Input 1 or 2
    /// alone is heard in both sides), through its compensation line when it has one.
    @inline(__always) func deliver() {
        let (l, r) = InputChannels.sides(inputSide, left: tap.left.pointer, right: tap.right.pointer)
        if let line {
            let n = line.run(UnsafePointer(l), UnsafePointer(r), frames: tap.frames, serial: tap.serial)
            receiver.setSidechain(left: UnsafePointer(line.left.pointer), right: UnsafePointer(line.right.pointer), frames: n)
        } else {
            receiver.setSidechain(left: UnsafePointer(l), right: UnsafePointer(r), frames: tap.frames)
        }
    }
}

enum SidechainOrder {
    /// The tracks that must render after others in the same block (Internal MIDI In receivers and
    /// tracks keyed by another track), every source first. `deps[i]` = the tracks track i reads
    /// from. A loop is broken at its lowest index (that track reads the previous block).
    static func lateTracks(deps: [[Int]], excluded: [Bool]) -> [Int] {
        let n = deps.count
        let late = (0..<n).filter { i in !excluded[i] && deps[i].contains { $0 >= 0 && $0 < n && $0 != i } }
        var inLate = [Bool](repeating: false, count: n)
        for i in late { inLate[i] = true }
        var placed = [Bool](repeating: false, count: n)
        var order: [Int] = []
        order.reserveCapacity(late.count)
        while order.count < late.count {
            var progress = false
            for i in late where !placed[i] {
                let ready = deps[i].allSatisfy { d in d < 0 || d >= n || d == i || !inLate[d] || placed[d] }
                if ready { placed[i] = true; order.append(i); progress = true }
            }
            if !progress, let first = late.first(where: { !placed[$0] }) {
                placed[first] = true
                order.append(first)
            }
        }
        return order
    }
}
