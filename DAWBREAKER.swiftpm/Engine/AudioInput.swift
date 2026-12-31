// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - Audio input: monitoring and recording
//
// The device input (mic or interface) arrives on a sink node; its samples go into a ring
// the source node's render reads in the same I/O cycle, so a monitoring audio track hears the
// input through its channel strip with one block of latency (the ring is kept from building a
// backlog: `trimBacklog`). While the transport records, every
// input block is also copied into a second ring that the session drains to an audio file
// on the main thread — nothing on the audio thread opens or writes files.

/// Fixed-capacity stereo float ring. Single writer (I/O thread), single reader.
final class InputRing {
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private var head = 0, tail = 0
    private let capacity: Int
    private let lock = RealtimeLock()
    /// Frames ever written (only the audio thread writes it, inside the lock) and frames ever
    /// taken out by `drain` / `discard` / `clear` (main thread). The record ring's punch passes
    /// are counted in these (Model/PunchRecording.swift › PunchPasses).
    private(set) var pushedTotal: Int64 = 0
    private(set) var drainedTotal: Int64 = 0

    init(capacity: Int) {
        self.capacity = capacity
        left = .allocate(capacity: capacity)
        right = .allocate(capacity: capacity)
        left.initialize(repeating: 0, count: capacity)
        right.initialize(repeating: 0, count: capacity)
    }

    deinit { left.deallocate(); right.deallocate() }

    private var waiting: Int { (tail - head + capacity) % capacity }
    var available: Int { lock.withLock { waiting } }

    /// Leave one frame free to distinguish full from empty. Copy at most two spans per channel.
    @inline(__always) func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int) {
        guard lock.tryLock() else { return }
        let n = min(count, capacity - 1 - waiting)
        let first = min(n, capacity - tail)
        (left + tail).update(from: l, count: first)
        (right + tail).update(from: r, count: first)
        if n > first {
            left.update(from: l + first, count: n - first)
            right.update(from: r + first, count: n - first)
        }
        tail = (tail + n) % capacity
        pushedTotal += Int64(n)
        lock.unlock()
    }

    @inline(__always) private func readLocked(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) -> Int {
        let n = min(count, waiting)
        let first = min(n, capacity - head)
        l.update(from: left + head, count: first)
        r.update(from: right + head, count: first)
        if n > first {
            (l + first).update(from: left, count: n - first)
            (r + first).update(from: right, count: n - first)
        }
        head = (head + n) % capacity
        return n
    }

    /// Monitoring optionally trims and reads with one try-lock. Recording keeps every queued frame.
    @inline(__always) @discardableResult
    func pop(into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int, keeping: Int? = nil, minimumReady: Int = 0) -> Int {
        popWithStatus(into: l, r, count: count, keeping: keeping, minimumReady: minimumReady).frames
    }

    /// Report the actual trim in the same try-lock as the read so the monitor can conceal a
    /// splice even when a full block was returned. No copy or additional synchronization.
    @inline(__always) func popWithStatus(into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                                         count: Int, keeping: Int? = nil, minimumReady: Int = 0) -> (frames: Int, dropped: Int) {
        var n = 0, dropped = 0
        if lock.tryLock() {
            if let keeping { dropped = trimLocked(keeping: keeping) }
            if waiting >= min(capacity - 1, minimumReady) { n = readLocked(l, r, count: count) }
            lock.unlock()
        }
        if n < count {
            (l + n).update(repeating: 0, count: count - n)
            (r + n).update(repeating: 0, count: count - n)
        }
        return (n, dropped)
    }

    @inline(__always) private func trimLocked(keeping keep: Int) -> Int {
        let dropped = max(0, waiting - max(0, keep))
        head = (head + dropped) % capacity
        return dropped
    }

    @discardableResult func trimBacklog(keeping keep: Int) -> Int {
        guard lock.tryLock() else { return 0 }
        defer { lock.unlock() }
        return trimLocked(keeping: keep)
    }

    /// Main thread. Drains everything (or at most `limit` frames) into the closure in chunks.
    func drain(chunk: Int, limit: Int64 = .max, _ body: (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void) {
        var l = [Float](repeating: 0, count: chunk), r = [Float](repeating: 0, count: chunk)
        var left64 = max(0, limit)
        while left64 > 0 {
            let want = Int(min(Int64(chunk), left64))
            let n = l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                lock.withLock {
                    let n = readLocked(lp.baseAddress!, rp.baseAddress!, count: want)
                    drainedTotal += Int64(n)
                    return n
                }
            } }
            if n == 0 { break }
            left64 -= Int64(n)
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in body(lp.baseAddress!, rp.baseAddress!, n) } }
        }
    }

    /// Main thread. Throws away what is waiting, up to frame count `total` (frames that belong
    /// to an earlier pass than the one about to be written).
    func discard(upTo total: Int64) {
        lock.withLock {
            guard total > drainedTotal else { return }
            let n = Int(min(total - drainedTotal, Int64(waiting)))
            head = (head + n) % capacity
            drainedTotal += Int64(n)
        }
    }

    func clear() { lock.withLock { head = 0; tail = 0; drainedTotal = pushedTotal } }
}

/// One stereo pair at the project's fixed rate. Built on the stopped device's control thread;
/// the sink owns the immutable converter and bounded output scratch for its entire lifetime.
final class LiveInputRatePair {
    static let inputCapacity = 256
    static let outputCapacity = 3073
    private let state: OpaquePointer
    private let left = SampleBuffer(capacity: LiveInputRatePair.outputCapacity)
    private let right = SampleBuffer(capacity: LiveInputRatePair.outputCapacity)

    init?(inputRate: Double, projectRate: Double) {
        guard let state = daw_live_input_create(inputRate, projectRate) else { return nil }
        self.state = state
    }
    deinit { daw_live_input_destroy(state) }

    @inline(__always) func convert(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>,
                                   leftStride: Int, rightStride: Int, frames: Int,
                                   _ consume: (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void) {
        var offset = 0
        while offset < frames {
            let n = min(LiveInputRatePair.inputCapacity, frames - offset)
            let count = daw_live_input_process(state, l + offset * leftStride, r + offset * rightStride,
                                                Int32(leftStride), Int32(rightStride), Int32(n), left.pointer, right.pointer)
            if count > 0 { consume(left.pointer, right.pointer, Int(count)) }
            offset += n
        }
    }
}

/// Writes recorded input to a WAV file on the main thread, at display rate.
final class RecordingWriter {
    let url: URL
    let startFrame: Int64
    /// 2 = stereo (Input 1-2), 1 = mono (a track recording Input 1 or Input 2).
    let channels: Int
    private var file: AVAudioFile?
    private(set) var framesWritten: Int64 = 0
    private let buffer: AVAudioPCMBuffer
    let sampleRate: Double

    /// Settings › App › Recording › File Type and Bit Depth pick the file (the URL's extension
    /// matches the type: .wav, .aif, .caf). AIFF is big-endian integer; WAVE and CAF can hold float.
    init?(url: URL, sampleRate: Double, startFrame: Int64, channels: Int = 2, bitDepth: Int = 24, isFloat: Bool = false) {
        self.url = url
        self.startFrame = startFrame
        self.sampleRate = sampleRate
        self.channels = channels == 1 ? 1 : 2
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(self.channels)),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { return nil }
        buffer = buf
        let aiff = ["aif", "aiff"].contains(url.pathExtension.lowercased())
        let float = isFloat && !aiff
        do {
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: self.channels,
                AVLinearPCMBitDepthKey: float ? 32 : bitDepth, AVLinearPCMIsFloatKey: float,
                AVLinearPCMIsBigEndianKey: aiff, AVLinearPCMIsNonInterleaved: false
            ])
        } catch { return nil }
    }

    /// A mono file keeps `l` only (the caller hands it the side it records).
    func append(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int) {
        guard let file, count > 0, let data = buffer.floatChannelData else { return }
        let n = min(count, Int(buffer.frameCapacity))
        data[0].update(from: l, count: n)
        if channels == 2 { data[1].update(from: r, count: n) }
        buffer.frameLength = AVAudioFrameCount(n)
        try? file.write(from: buffer)
        framesWritten += Int64(n)
    }

    func finish() { file = nil }
}

/// One audio take: a file for each Input the armed audio tracks record (Input 1-2 stereo, Input 1
/// or Input 2 mono), all written from the same device input at the same time. Main thread.
final class TakeWriters {
    /// The engine's record pass this take holds (a Label Punch take writes one per pass).
    var pass: UInt32 = 0
    private(set) var files: [InputChannels: RecordingWriter]

    /// `make` opens the file for one Input (nil when it can't be created: that Input is left out).
    init?(inputs: Set<InputChannels>, make: (InputChannels) -> RecordingWriter?) {
        var f: [InputChannels: RecordingWriter] = [:]
        for side in inputs { if let w = make(side) { f[side] = w } }
        guard !f.isEmpty else { return nil }
        files = f
    }

    /// The first file (they all start at the same frame, at the same rate, with the same length).
    var any: RecordingWriter { files.values.first! }

    func append(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int) {
        for (side, w) in files {
            let (a, b) = InputChannels.sides(side.rawValue, left: l, right: r)
            w.append(a, b, count: count)
        }
    }

    func finish() { for w in files.values { w.finish() } }

    /// The file a track recording `side` gets (a track armed after the take began: any file).
    func file(for side: InputChannels) -> RecordingWriter { files[side] ?? files[.stereo] ?? any }
}
