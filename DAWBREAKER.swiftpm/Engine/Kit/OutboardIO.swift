// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OUTPOST's way out to the interface and back (hardware inserts)
//
// OUTPOST (Engine/Kit/OutpostDSP.swift) sends a track's sound out of an output pair past 1-2 (to
// a compressor, a pedal, a tape machine) and takes it back from an input pair. Both ends meet
// here:
//   SEND    each output pair 3-4 … 15-16 has a block of the device callback's frames. OUTPOST
//           writes its frames at `deviceOffset` (the render's place in the callback); after the
//           render the engine copies every pair written this callback into the device's buffers
//           (`copySends`) and clears them. The source node renders the device's channels while
//           any OUTPOST sends (DeviceRoute.outputChannels).
//   RETURN  each input pair 1-2 … 15-16 that an OUTPOST listens to has a ring; the input sink
//           pushes the device's channels into it (`pushReturns`) and OUTPOST pops one block each
//           render, kept from building a backlog (`returnBacklog`), so the round trip stays the
//           same from block to block and PING measures it once.
// Each OUTPOST says which pairs it uses (`use`, from its definition's onChange; `release` when it
// goes); the audio threads read two whole-number masks. Offline renders (bounce, freeze, export) can't reach the
// interface: OUTPOST plays its dry then (`offline`).

final class OutboardIO {
    static let shared = OutboardIO()
    /// Pairs: 0 = channels 1-2 … 7 = channels 15-16. Sends never use pair 0 (the main mix).
    static let pairs = 8
    static let capacity = 1 << 15
    /// The frames OUTPOST keeps waiting in a return ring: two of the device's blocks.
    static let returnBacklog = 2

    /// Main → audio: the pairs in use (bit p = pair p).
    private let masks = UnsafeMutablePointer<Int>.allocate(capacity: 2)
    var sendMask: Int { masks[0] }
    var returnMask: Int { masks[1] }

    // SEND: per pair, the callback's frames (left, then right), and whether written this callback.
    private let sends: UnsafeMutablePointer<Float>
    private let written: UnsafeMutablePointer<Bool>
    /// The render's place in the device callback (set before each sub-block, like the immersive bus).
    var deviceOffset = 0
    /// The device callback's length (set at its start).
    private(set) var callbackFrames = 0

    // RETURN: one stereo ring per pair.
    private let rings: [ReturnRing]

    init() {
        masks.initialize(repeating: 0, count: 2)
        sends = .allocate(capacity: OutboardIO.pairs * 2 * OutboardIO.capacity)
        sends.initialize(repeating: 0, count: OutboardIO.pairs * 2 * OutboardIO.capacity)
        written = .allocate(capacity: OutboardIO.pairs)
        written.initialize(repeating: false, count: OutboardIO.pairs)
        rings = (0..<OutboardIO.pairs).map { _ in ReturnRing(capacity: OutboardIO.capacity) }
    }

    // The OUTPOSTs alive and their pairs (main thread, or a DSP's deinit: under `usersLock`).
    private let usersLock = NSLock()
    private var users: [ObjectIdentifier: (send: Int, ret: Int)] = [:]
    /// Called on the main thread when the pairs in use changed (the engine opens the outputs).
    var changed: (() -> Void)?

    /// The highest output channel a send needs (2 = none past 1-2).
    var outputsWanted: Int {
        let m = masks[0]
        guard m != 0 else { return 2 }
        return 2 * (Int.bitWidth - m.leadingZeroBitCount)
    }

    /// An OUTPOST's send and return pairs (send ≥ 1; pair 0 is the main mix).
    func use(_ owner: ObjectIdentifier, sendPair: Int, returnPair: Int) {
        usersLock.lock(); users[owner] = (sendPair, returnPair); usersLock.unlock()
        recompute()
    }

    /// An OUTPOST went away.
    func release(_ owner: ObjectIdentifier) {
        usersLock.lock(); let had = users.removeValue(forKey: owner) != nil; usersLock.unlock()
        if had { recompute() }
    }

    private func recompute() {
        usersLock.lock()
        var s = 0, r = 0
        for u in users.values {
            if u.send > 0 && u.send < OutboardIO.pairs { s |= 1 << u.send }
            if u.ret >= 0 && u.ret < OutboardIO.pairs { r |= 1 << u.ret }
        }
        usersLock.unlock()
        let moved = s != masks[0] || r != masks[1]
        masks[0] = s; masks[1] = r
        for p in 0..<OutboardIO.pairs where r & (1 << p) == 0 { rings[p].clear() }
        if moved { DispatchQueue.main.async { [weak self] in self?.changed?() } }
    }

    // MARK: Audio thread (the source node's render)

    /// The start of a device callback of `frames`.
    @inline(__always) func beginCallback(frames: Int) {
        callbackFrames = min(frames, OutboardIO.capacity)
        deviceOffset = 0
    }

    /// OUTPOST: its sound for output pair `pair`, `frames` from the current `deviceOffset`.
    @inline(__always) func send(pair: Int, _ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int) {
        guard pair > 0, pair < OutboardIO.pairs else { return }
        let base = sends + pair * 2 * OutboardIO.capacity
        let start = deviceOffset
        if !written[pair] {
            base.update(repeating: 0, count: callbackFrames)
            (base + OutboardIO.capacity).update(repeating: 0, count: callbackFrames)
            written[pair] = true
        }
        let n = max(0, min(frames, OutboardIO.capacity - start))
        for i in 0..<n { base[start + i] = l[i]; base[OutboardIO.capacity + start + i] = r[i] }
    }

    /// After the render: every pair written this callback into the device's buffers (channels
    /// 2p and 2p + 1, when the device has them); then cleared for the next callback.
    @inline(__always) func copySends(into channel: (Int) -> UnsafeMutablePointer<Float>?, frames: Int) {
        for p in 1..<OutboardIO.pairs where written[p] {
            written[p] = false
            let base = sends + p * 2 * OutboardIO.capacity
            let n = min(frames, callbackFrames)
            if let l = channel(2 * p) { for i in 0..<n { l[i] += base[i] } }
            if let r = channel(2 * p + 1) { for i in 0..<n { r[i] += base[OutboardIO.capacity + i] } }
        }
    }

    /// OUTPOST: `frames` of input pair `pair`'s return (silence where none has arrived).
    @inline(__always) func takeReturn(pair: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int) {
        guard pair >= 0, pair < OutboardIO.pairs else { for i in 0..<frames { l[i] = 0; r[i] = 0 }; return }
        rings[pair].pop(l, r, frames)
    }

    /// OUTPOST, once per block before `takeReturn`: drops what waits past the backlog, so the
    /// round trip holds still (input and output clocks drift; a stall leaves a pile).
    @inline(__always) func trimReturn(pair: Int, keeping: Int) {
        guard pair >= 0, pair < OutboardIO.pairs else { return }
        rings[pair].trim(keeping: keeping)
    }

    /// Device stopped: no previous device's frames may reach hardware inserts on the new route.
    func clearReturns() { for ring in rings { ring.clear() } }

    /// The input sink has already converted this pair to the fixed project sample clock.
    @inline(__always) func pushReturn(pair: Int, _ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int) {
        guard pair >= 0, pair < OutboardIO.pairs, returnMask & (1 << pair) != 0 else { return }
        rings[pair].push(l, r, frames)
    }

    // MARK: Audio thread (the input sink)

    /// The device's input channels: each wanted pair into its ring (a mono pair repeats its one side).
    @inline(__always) func pushReturns(channels: Int, frames: Int, _ channel: (Int) -> UnsafePointer<Float>?) {
        let mask = masks[1]
        guard mask != 0 else { return }
        for p in 0..<OutboardIO.pairs where mask & (1 << p) != 0 && 2 * p < channels {
            guard let l = channel(2 * p) else { continue }
            let r = 2 * p + 1 < channels ? (channel(2 * p + 1) ?? l) : l
            rings[p].push(l, r, frames)
        }
    }
}

/// A stereo ring: one writer (the input sink), one reader (the render). Try-lock only.
final class ReturnRing {
    private let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    private let capacity: Int
    private var head = 0, tail = 0
    private let lock = RealtimeLock()

    init(capacity: Int) {
        self.capacity = capacity
        left = .allocate(capacity: capacity); left.initialize(repeating: 0, count: capacity)
        right = .allocate(capacity: capacity); right.initialize(repeating: 0, count: capacity)
    }
    deinit { left.deallocate(); right.deallocate() }

    @inline(__always) func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        guard lock.tryLock() else { return }
        for i in 0..<count {
            let next = (tail + 1) % capacity
            if next == head { break }
            left[tail] = l[i]; right[tail] = r[i]
            tail = next
        }
        lock.unlock()
    }

    @inline(__always) func pop(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ count: Int) {
        var n = 0
        if lock.tryLock() {
            while n < count && head != tail {
                l[n] = left[head]; r[n] = right[head]
                head = (head + 1) % capacity
                n += 1
            }
            lock.unlock()
        }
        for i in n..<count { l[i] = 0; r[i] = 0 }
    }

    @inline(__always) func trim(keeping keep: Int) {
        guard lock.tryLock() else { return }
        let waiting = (tail - head + capacity) % capacity
        if waiting > keep { head = (head + waiting - keep) % capacity }
        lock.unlock()
    }

    /// Main thread.
    func clear() { lock.lock(); head = tail; lock.unlock() }
}
