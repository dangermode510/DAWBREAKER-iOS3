// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation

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
    private var left: [Float]
    private var right: [Float]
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
        left = [Float](repeating: 0, count: capacity)
        right = [Float](repeating: 0, count: capacity)
    }

    var available: Int { lock.withLock { (tail - head + capacity) % capacity } }

    /// Audio thread. Drops when full.
    @inline(__always) func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int) {
        guard lock.tryLock() else { return }
        var written = 0
        for i in 0..<count {
            let next = (tail + 1) % capacity
            if next == head { break }
            left[tail] = l[i]; right[tail] = r[i]
            tail = next
            written += 1
        }
        pushedTotal += Int64(written)
        lock.unlock()
    }

    /// Audio thread. Reads up to `count` frames (zero-fills the rest). Returns frames read.
    @inline(__always) @discardableResult
    func pop(into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) -> Int {
        guard lock.tryLock() else { for i in 0..<count { l[i] = 0; r[i] = 0 }; return 0 }
        var n = 0
        while n < count && head != tail {
            l[n] = left[head]; r[n] = right[head]
            head = (head + 1) % capacity
            n += 1
        }
        lock.unlock()
        for i in n..<count { l[i] = 0; r[i] = 0 }
        return n
    }

    /// Audio thread. Low-latency monitoring: if more than `keep` frames are waiting (the input
    /// and output clocks drifted, or a stall left a backlog), the oldest are dropped so what you
    /// hear never lags further behind than `keep` frames. Returns the frames dropped.
    @inline(__always) @discardableResult
    func trimBacklog(keeping keep: Int) -> Int {
        guard lock.tryLock() else { return 0 }
        let waiting = (tail - head + capacity) % capacity
        var dropped = 0
        if waiting > keep {
            dropped = waiting - keep
            head = (head + dropped) % capacity
        }
        lock.unlock()
        return dropped
    }

    /// Main thread. Drains everything (or at most `limit` frames) into the closure in chunks.
    func drain(chunk: Int, limit: Int64 = .max, _ body: (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void) {
        var l = [Float](repeating: 0, count: chunk), r = [Float](repeating: 0, count: chunk)
        var left64 = max(0, limit)
        while left64 > 0 {
            let want = Int(min(Int64(chunk), left64))
            lock.lock()
            var n = 0
            while n < want && head != tail {
                l[n] = left[head]; r[n] = right[head]
                head = (head + 1) % capacity
                n += 1
            }
            drainedTotal += Int64(n)
            lock.unlock()
            if n == 0 { break }
            left64 -= Int64(n)
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in body(lp.baseAddress!, rp.baseAddress!, n) } }
        }
    }

    /// Main thread. Throws away what is waiting, up to frame count `total` (frames that belong
    /// to an earlier pass than the one about to be written).
    func discard(upTo total: Int64) {
        lock.withLock {
            while drainedTotal < total && head != tail {
                head = (head + 1) % capacity
                drainedTotal += 1
            }
        }
    }

    func clear() { lock.withLock { head = 0; tail = 0; drainedTotal = pushedTotal } }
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
