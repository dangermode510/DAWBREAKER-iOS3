// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Imported audio
//
// An AudioClip's samples are decoded once (main thread, on import or project open) into a
// `ClipBuffer` at the engine's sample rate, stereo, plus a mipmapped peak cache for drawing
// (`WavePeaks`, Engine/WavePeaks.swift: min / max / RMS down to single samples). The project's
// clips live in clip files mapped into memory (Engine/ClipMemory.swift), not in the app's own
// memory. The audio thread only reads `left` / `right` by frame index. Buffers are shared
// between snapshots by clip ID and freed with the last snapshot that holds them.

final class ClipBuffer {
    let frames: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    /// Min / max / RMS at every zoom (Engine/WavePeaks.swift): what waveforms are drawn from.
    let wave: WavePeaks
    /// The loudest |sample| per `peakBlock` frames (a coarse overview, from `wave`).
    let peaks: [Float]
    static let peakBlock = 256
    /// The clip file the samples are mapped from (Engine/ClipMemory.swift); nil = the app's memory.
    let file: ClipFile?
    var isFileBacked: Bool { file != nil }

    /// Samples in the app's memory (this buffer frees them).
    init(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        self.frames = frames
        self.left = left
        self.right = right
        file = nil
        wave = WavePeaks(left: left, right: right, frames: frames)
        peaks = wave.absPeaks(block: ClipBuffer.peakBlock)
    }

    /// Samples and waveform cache in a clip file (Engine/ClipMemory.swift).
    init(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, wave: WavePeaks, file: ClipFile) {
        self.frames = frames
        self.left = left
        self.right = right
        self.wave = wave
        self.file = file
        peaks = wave.absPeaks(block: ClipBuffer.peakBlock)
    }

    /// Exact min / max / RMS of frames a ..< b (channel 0 left, 1 right, -1 both).
    func span(channel: Int, from a: Int, to b: Int) -> WaveSpan {
        wave.span(channel: channel, from: a, to: b, left: left, right: right)
    }

    deinit {
        guard file == nil else { return }      // the file's mapping goes with it
        left.deallocate()
        right.deallocate()
    }
}

final class AudioClipStore {
    /// Identity of the resolved media, not just a clip UUID or an untrusted file name.
    /// The resolver has already checked project containment or opened a security-scoped URL.
    struct SourceIdentity: Equatable {
        let url: URL
        let fileName: String
        let source: ClipSource?
        let sampleRate: Double
        let bytes: UInt64
        let modified: Date?
        let created: Date?
        let volume: UInt64?
        let inode: UInt64?
    }
    private struct Entry {
        let identity: SourceIdentity
        let buffer: ClipBuffer
    }
    private var entries: [UUID: Entry] = [:]
    private var activeProject: UUID?
    private let decoder: (URL, Double) -> ClipBuffer?

    init(decoder: @escaping (URL, Double) -> ClipBuffer? = { AudioClipStore.decode($0, to: $1, toFile: true) }) {
        self.decoder = decoder
    }

    func buffer(for clipID: UUID) -> ClipBuffer? { entries[clipID]?.buffer }

    /// Stat the currently authorized path directly (no URL resource-value cache).
    /// Missing, inaccessible or non-regular media must not play an earlier cached file.
    static func sourceIdentity(clip: AudioClip, url: URL, sampleRate: Double) -> SourceIdentity? {
        guard sampleRate.isFinite, sampleRate > 0, url.isFileURL else { return nil }
        let canonical = url.standardizedFileURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: canonical.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? NSNumber else { return nil }
        return SourceIdentity(url: canonical, fileName: clip.fileName, source: clip.source,
                              sampleRate: sampleRate, bytes: size.uint64Value,
                              modified: attrs[.modificationDate] as? Date, created: attrs[.creationDate] as? Date,
                              volume: (attrs[.systemNumber] as? NSNumber)?.uint64Value,
                              inode: (attrs[.systemFileNumber] as? NSNumber)?.uint64Value)
    }

    /// Main thread. Called on project change before asking for any files. A UUID copied from
    /// another project cannot give the new project access to the former decoded media.
    func beginProject(_ id: UUID) {
        guard activeProject != id else { return }
        activeProject = id
        entries.removeAll(keepingCapacity: true)
    }

    /// Main thread. The buffer itself goes when the next snapshot no longer holds it.
    func forget(_ clipID: UUID) { entries[clipID] = nil }

    /// Main thread. Installs an already decoded, immutable replacement, avoiding a second
    /// expensive decode. Accept only the exact file version prepared by the caller.
    @discardableResult
    func installPrepared(clip: AudioClip, url: URL, sampleRate: Double, buffer: ClipBuffer,
                         expectedIdentity: SourceIdentity? = nil) -> Bool {
        guard let expectedIdentity,
              let identity = Self.sourceIdentity(clip: clip, url: url, sampleRate: sampleRate),
              expectedIdentity == identity,
              buffer.frames > 0 else { return false }
        entries[clip.id] = Entry(identity: identity, buffer: buffer)
        return true
    }

    /// Main thread. For every used clip, resolve its *current* file before accepting a cache
    /// hit; on relink/undo, offline transitions, or decode failure, never play the stale source.
    func load(_ clips: [AudioClip], file: (AudioClip) -> URL?, sampleRate: Double) {
        let wanted = Set(clips.map(\.id))
        for id in entries.keys where !wanted.contains(id) { entries[id] = nil }
        for clip in clips {
            guard let url = file(clip),
                  let identity = Self.sourceIdentity(clip: clip, url: url, sampleRate: sampleRate) else {
                forget(clip.id)
                continue
            }
            if entries[clip.id]?.identity == identity { continue }
            forget(clip.id)
            guard let b = decoder(url, sampleRate),
                  Self.sourceIdentity(clip: clip, url: url, sampleRate: sampleRate) == identity else { continue }
            entries[clip.id] = Entry(identity: identity, buffer: b)
        }
    }

    /// Reads a file with AVAudioFile, converting to stereo float at `rate`. `toFile`: a clip of
    /// 1 MB or more goes straight into a clip file (Engine/ClipMemory.swift) chunk by chunk, so
    /// neither the decode nor the clip is ever whole in the app's memory; smaller ones (and
    /// `toFile: false`: samplers, analysis) are decoded into memory as before.
    static func decode(_ url: URL, to rate: Double, toFile: Bool = false,
                       strict: Bool = false, cancelled: @escaping () -> Bool = { false }) -> ClipBuffer? {
        guard !cancelled(), rate.isFinite, rate > 0,
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let inFormat = file.processingFormat
        guard let outFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else { return nil }
        let estimatedFrames = (Double(file.length) * rate / inFormat.sampleRate).rounded(.up)
        guard estimatedFrames.isFinite, estimatedFrames >= 0, estimatedFrames <= Double(AVAudioFrameCount.max) - 64 else { return nil }
        let outFrames = Int(estimatedFrames) + 64
        let large = toFile && ClipBuffer.sampleBytes(frames: outFrames) >= ClipFile.minimumBytes
        let chunk = AVAudioFrameCount(32768)
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: chunk) else { return nil }
        var finished = false
        var readFailed = false
        let feed: AVAudioConverterInputBlock = { _, outStatus in
            if finished || cancelled() { outStatus.pointee = .endOfStream; return nil }
            do {
                try file.read(into: inBuffer, frameCount: chunk)
            } catch {
                readFailed = true
                outStatus.pointee = .endOfStream
                return nil
            }
            if inBuffer.frameLength == 0 { finished = true; outStatus.pointee = .endOfStream; return nil }
            outStatus.pointee = .haveData
            return inBuffer
        }
        let layout = ClipBuffer.fileLayout(capacity: outFrames)
        if large, let clipFile = ClipFile(bytes: layout.total),
           let piece = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(65536)) {
            // Chunk by chunk into the file: left at 0, right at `layout.right`.
            var n = 0
            var failed = false
            while n < outFrames {
                if cancelled() { return nil }
                piece.frameLength = 0
                var error: NSError?
                let status = converter.convert(to: piece, error: &error, withInputFrom: feed)
                if status == .error { failed = true; break }
                let got = min(Int(piece.frameLength), outFrames - n)
                if got > 0, let data = piece.floatChannelData {
                    let r = piece.format.channelCount > 1 ? data[1] : data[0]
                    let bytes = got * MemoryLayout<Float>.stride
                    if !clipFile.write(data[0], count: bytes, at: n * MemoryLayout<Float>.stride)
                        || !clipFile.write(r, count: bytes, at: layout.right + n * MemoryLayout<Float>.stride) { failed = true; break }
                    n += got
                }
                if status == .endOfStream || status == .inputRanDry || got == 0 { break }
            }
            guard !cancelled(), !strict || (!readFailed && file.framePosition >= file.length &&
                                            abs(Double(n) - estimatedFrames) <= 128) else { return nil }
            if !failed, n > 0, let b = ClipBuffer.finishFile(clipFile, frames: n, layout: layout) { return b }
            // Strict link preparation never falls back to a huge heap allocation.
            if strict { return nil }
            return decode(url, to: rate, toFile: false, cancelled: cancelled)
        }
        guard !cancelled(), !strict || !large, outFrames <= Int(AVAudioFrameCount.max),
              let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(outFrames)) else { return nil }
        var error: NSError?
        let status = converter.convert(to: out, error: &error, withInputFrom: feed)
        guard status != .error, !cancelled(), !strict || !readFailed, let data = out.floatChannelData else { return nil }
        let n = Int(out.frameLength)
        guard n > 0, !strict || (file.framePosition >= file.length && abs(Double(n) - estimatedFrames) <= 128) else { return nil }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        l.update(from: data[0], count: n)
        r.update(from: out.format.channelCount > 1 ? data[1] : data[0], count: n)
        return ClipBuffer(frames: n, left: l, right: r)
    }

    /// Metadata for a file about to be imported.
    static func describe(_ url: URL) -> (sampleRate: Double, frames: Int64, channels: Int)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        return (file.processingFormat.sampleRate, file.length, Int(file.processingFormat.channelCount))
    }
}

/// A region as the audio thread sees it: frames, not beats, for the snapshot's tempo.
struct RegionPlay {
    let startFrames: Int64
    let endFrames: Int64
    let offsetFrames: Int64
    let looped: Bool
    let gain: Float
    /// Audio: the samples. nil for MIDI regions.
    let buffer: ClipBuffer?
    /// Audio: how many frames one pass of the selected repeat has (file length if not looped).
    let contentFrames: Int64
    /// MIDI: where the roll's clip starts, in beats, and the region's start / length in beats.
    let startBeats: Double
    let offsetBeats: Double
    let lengthBeats: Double
    /// Audio: fade-in / fade-out lengths in frames (Fade tool), 0 = none.
    var fadeInFrames: Int64 = 0
    var fadeOutFrames: Int64 = 0
    /// Explicit repeat anchor; zero keeps legacy manually constructed full-file loops.
    var loopAnchorFrames: Int64 = 0

    @inline(__always) func sourceWindow(frames: Int64) -> AudioLoopWindow {
        AudioLoopWindow(offset: offsetFrames, anchor: loopAnchorFrames,
                        period: looped && contentFrames > 0 ? contentFrames : nil, frames: frames)
    }

    /// Audio thread: the fade gain at timeline frame `f` (1 outside the fades). Equal-power
    /// curves, so a fade sounds even rather than dipping in the middle.
    @inline(__always) func fadeGain(at f: Int64) -> Float {
        var g: Float = 1
        if fadeInFrames > 0 {
            let t = Float(f - startFrames) / Float(fadeInFrames)
            if t < 1 { g *= sinf(max(0, t) * .pi / 2) }
        }
        if fadeOutFrames > 0 {
            let t = Float(endFrames - f) / Float(fadeOutFrames)
            if t < 1 { g *= sinf(max(0, t) * .pi / 2) }
        }
        return g
    }
}
