// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Clip audio kept on disk, not in the app's memory
//
// A clip used to be decoded into the app's own memory: three minutes of stereo at 48 kHz is
// 66 MB of floats, plus its waveform cache, so a hundred tracks of recorded audio was several GB
// and iPadOS would close the app long before that. Now the decoded samples (and the waveform
// cache) are written once to a scratch file and the file is mapped into memory. The audio
// thread reads them by pointer exactly as before (`ClipBuffer.left` / `right`, same samples,
// same speed once resident), but the pages are the file's: iPadOS counts clean file pages as
// cache, not as the app's footprint, and can drop and read them back on its own.
//
// So a page is never missing when the audio thread reaches it, `ClipPrefetcher` reads the next
// seconds of every playing region (and the cycle start) on a background queue a few times a
// second. The file is removed from its folder as soon as it is open (it lives as long as the
// mapping and leaves nothing behind, even after a crash).
//
// Small clips (under `ClipFile.minimumBytes`, one-shots and short loops) stay in memory: the
// mapping would save little and a sampler wants them resident. Pure code: tools/memory checks it.

/// The memory of a clip file mapped in: one or more page-aligned regions of one scratch file.
final class ClipFile {
    private var regions: [(base: UnsafeMutableRawPointer, length: Int)] = []
    private var fd: Int32

    /// Clips smaller than this (samples, both sides) stay in the app's memory.
    static let minimumBytes = 1 << 20
    /// Where the scratch files are made (removed again the moment they are open).
    static var folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("ClipMemory", isDirectory: true)
    static let pageSize = Int(getpagesize())
    /// Bytes mapped by all clip files right now (memory check, Settings).
    private(set) static var mappedBytes = 0
    private static let countLock = NSLock()

    @inline(__always) static func pageRounded(_ n: Int) -> Int { (max(0, n) + pageSize - 1) / pageSize * pageSize }

    /// An empty scratch file of `bytes` (sparse: nothing is written until `write`). nil when the
    /// file can't be made (no space): the caller keeps the clip in memory instead.
    init?(bytes: Int) {
        let dir = ClipFile.folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent(UUID().uuidString + ".clip").path
        let f = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        guard f >= 0 else { return nil }
        unlink(path)                      // lives as long as it is open or mapped
        guard ftruncate(f, off_t(max(bytes, 1))) == 0 else { close(f); return nil }
        fd = f
    }

    deinit {
        if fd >= 0 { close(fd) }
        for r in regions {
            munmap(r.base, r.length)
            ClipFile.countLock.lock(); ClipFile.mappedBytes -= r.length; ClipFile.countLock.unlock()
        }
    }

    /// Writes `count` bytes at `offset`. False on a disk error.
    func write(_ p: UnsafeRawPointer, count: Int, at offset: Int) -> Bool {
        var done = 0
        while done < count {
            let n = pwrite(fd, p + done, count - done, off_t(offset + done))
            if n <= 0 { return false }
            done += n
        }
        return true
    }

    /// Maps `length` bytes from `offset` (a page multiple). Map only what is already written:
    /// what the file holds when it is mapped is what reads see.
    func map(offset: Int, length: Int) -> UnsafeMutableRawPointer? {
        guard fd >= 0, length > 0, offset % ClipFile.pageSize == 0 else { return nil }
        let len = ClipFile.pageRounded(length)
        // Private: a stray write would copy that one page, never change the file under another reader.
        guard let p = mmap(nil, len, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, off_t(offset)),
              p != UnsafeMutableRawPointer(bitPattern: -1) else { return nil }
        regions.append((p, len))
        ClipFile.countLock.lock(); ClipFile.mappedBytes += len; ClipFile.countLock.unlock()
        return p
    }

    /// Done writing: the descriptor closes, the mappings stay.
    func finish() { if fd >= 0 { close(fd); fd = -1 } }

    /// Background thread. Reads every page of `bytes` at `p` that is not in memory, so the audio
    /// thread finds it there. Returns the pages looked at.
    @discardableResult
    static func prefetch(_ p: UnsafeRawPointer, bytes: Int) -> Int {
        guard bytes > 0 else { return 0 }
        let page = pageSize
        let start = Int(bitPattern: p) / page * page
        let end = Int(bitPattern: p) + bytes
        guard let first = UnsafeMutableRawPointer(bitPattern: start) else { return 0 }
        _ = madvise(first, end - start, MADV_WILLNEED)
        var sum: UInt8 = 0, pages = 0
        var a = start
        while a < end {
            if let q = UnsafePointer<UInt8>(bitPattern: a) { sum &+= q.pointee }
            pages += 1
            a += page
        }
        touchSink = sum
        return pages
    }
    /// Keeps the prefetch reads from being optimised away.
    private(set) static var touchSink: UInt8 = 0
}

extension ClipBuffer {
    /// Samples (both sides) of a clip this long.
    static func sampleBytes(frames: Int) -> Int { frames * 2 * MemoryLayout<Float>.stride }

    /// Where a clip file of `capacity` frames keeps each part: left, right, waveform cache.
    static func fileLayout(capacity: Int) -> (right: Int, wave: Int, total: Int) {
        let side = ClipFile.pageRounded(capacity * MemoryLayout<Float>.stride)
        let wave = 2 * side
        return (side, wave, wave + ClipFile.pageRounded(WavePeaks.byteCount(frames: capacity)))
    }

    /// A clip made from samples in the app's memory (this takes them over): 1 MB or more goes
    /// into a clip file and the memory is freed; smaller, or when no file can be made, the
    /// samples stay where they are. Background or main thread; never the audio thread.
    static func keeping(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) -> ClipBuffer {
        if frames > 0, sampleBytes(frames: frames) >= ClipFile.minimumBytes {
            let lay = fileLayout(capacity: frames)
            if let f = ClipFile(bytes: lay.total),
               f.write(left, count: frames * 4, at: 0), f.write(right, count: frames * 4, at: lay.right),
               let b = finishFile(f, frames: frames, layout: lay) {
                left.deallocate(); right.deallocate()
                return b
            }
        }
        return ClipBuffer(frames: frames, left: left, right: right)
    }

    /// A clip file whose samples are written (left at 0, right at `layout.right`): maps the
    /// samples, builds the waveform cache from them, writes it after the samples and maps it.
    static func finishFile(_ f: ClipFile, frames: Int, layout lay: (right: Int, wave: Int, total: Int)) -> ClipBuffer? {
        guard frames > 0, let s = f.map(offset: 0, length: lay.wave) else { return nil }
        let l = s.assumingMemoryBound(to: Float.self)
        let r = (s + lay.right).assumingMemoryBound(to: Float.self)
        // The cache is built in heap memory, written, then read back from the file.
        let built = WavePeaks(left: l, right: r, frames: frames)
        let bytes = WavePeaks.byteCount(frames: frames)
        guard f.write(built.flatStorage, count: bytes, at: lay.wave),
              let w = f.map(offset: lay.wave, length: bytes) else { return nil }
        f.finish()
        let wave = WavePeaks(rebased: built, onto: w.assumingMemoryBound(to: Int16.self), owner: f)
        return ClipBuffer(frames: frames, left: l, right: r, wave: wave, file: f)
    }

    /// Background thread. Brings source frames `a ..< b` of a file-backed clip into memory.
    @discardableResult
    func prefetch(from a: Int, to b: Int) -> Int {
        guard file != nil else { return 0 }
        let a = max(0, a), b = min(frames, b)
        guard b > a else { return 0 }
        let n = (b - a) * MemoryLayout<Float>.stride
        return ClipFile.prefetch(UnsafeRawPointer(left + a), bytes: n) + ClipFile.prefetch(UnsafeRawPointer(right + a), bytes: n)
    }
}
