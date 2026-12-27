// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Q-Sampler's IMPORT LINK: a web link's sound saved into the shared Audio folder
//
// A direct link to an audio file is kept as it is (or turned into WAV when asked); a video file's
// first audio track is written to WAV one block at a time and published only once it is whole.
// Links are classified by Engine/SampleLink.swift; video page links go through
// Engine/SampleVideoSource.swift first. Every download stays under the audio import limit.

enum SampleLinkImport {
    struct Sound: Sendable {
        let file: String
        let name: String
        var url: URL { QuickSamplerHost.fileURL(file) }
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// A video page's sound imported before (by its id), still in the Audio folder: used again
    /// instead of downloading it twice.
    static func remembered(_ id: String) -> Sound? {
        guard let pair = UserDefaults.standard.stringArray(forKey: "qsampler.video." + id), pair.count == 2 else { return nil }
        let sound = Sound(file: pair[0], name: pair[1])
        return FileManager.default.fileExists(atPath: sound.url.path) ? sound : nil
    }

    static func remember(_ sound: Sound, for id: String) {
        UserDefaults.standard.set([sound.file, sound.name], forKey: "qsampler.video." + id)
    }

    private final class DownloadLimit: NSObject, URLSessionDownloadDelegate {
        private let origin: URL
        private let providerMedia: Bool
        private var redirects = 0
        init(origin: URL, providerMedia: Bool) { self.origin = origin; self.providerMedia = providerMedia }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            redirects += 1
            guard redirects <= 5, let to = request.url, let from = response.url,
                  SampleLink.redirect(from: from, to: to, providerMedia: providerMedia),
                  SampleLink.redirect(from: origin, to: to, providerMedia: providerMedia) else { completionHandler(nil); return }
            var clean = request
            clean.httpShouldHandleCookies = false
            clean.setValue(nil, forHTTPHeaderField: "Authorization")
            clean.setValue(nil, forHTTPHeaderField: "Cookie")
            completionHandler(clean)
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if max(totalBytesWritten, totalBytesExpectedToWrite) > ImportLimits.maxBytes(.audio) { downloadTask.cancel() }
        }
    }

    static func download(_ url: URL, forceWAV: Bool, name suggestedName: String? = nil, fileExtension: String? = nil,
                         providerMedia: Bool = false) async throws -> Sound {
        guard SampleLink.permitted(url), !providerMedia || SampleLink.mediaProvider(url) else { throw Failure("Unsupported or unsafe media URL.") }
        let temp: URL, response: URLResponse
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            (temp, response) = try await session.download(from: url, delegate: DownloadLimit(origin: url, providerMedia: providerMedia))
        } catch let error as URLError where error.code == .cancelled && !Task.isCancelled {
            throw Failure("The download was interrupted or exceeds the audio import limit.")
        }
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let final = response.url, SampleLink.permitted(final),
              !providerMedia || SampleLink.mediaProvider(final) else {
            throw Failure("The download failed. Check the original file link.")
        }
        if let message = ImportLimits.refusal(temp, kind: .audio, checkExtension: false) { throw Failure(message) }
        let suggested = response.suggestedFilename ?? url.lastPathComponent
        let ext = fileExtension ?? (suggested as NSString).pathExtension
        let kind = SampleLink.kind(mime: response.mimeType, pathExtension: ext.isEmpty ? url.pathExtension : ext)
        let suffix: String
        let convert: Bool
        switch kind {
        case .movie(let e): suffix = e; convert = true
        case .audio(let e): suffix = e; convert = forceWAV
        default: throw Failure(SampleLink.refusal(kind))
        }
        let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        try fm.moveItem(at: temp, to: staged)
        defer { try? fm.removeItem(at: staged) }
        let name = suggestedName ?? response.suggestedFilename.map { ($0 as NSString).deletingPathExtension } ?? SampleLink.name(url)
        if convert { return try await wav(from: staged, name: name) }
        try Task.checkCancellation()
        guard let audio = try? AVAudioFile(forReading: staged), audio.length > 0 else { throw Failure("This file has no readable audio.") }
        let sound = Sound(file: "QuickSampler-\(UUID().uuidString).\(suffix)", name: name)
        try fm.createDirectory(at: QuickSamplerHost.audioFolder, withIntermediateDirectories: true)
        try fm.moveItem(at: staged, to: sound.url)
        return sound
    }

    /// Read only the first audio track. Write one PCM block at a time and publish the WAV only
    /// after the reader reaches EOF and the writer closes its header.
    static func wav(from source: URL, name: String) async throws -> Sound {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        if let message = ImportLimits.refusal(source, kind: .audio, checkExtension: false) { throw Failure(message) }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure("This video has no audio track.") }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: QuickSamplerHost.audioFolder, withIntermediateDirectories: true)
        let token = UUID().uuidString
        let sound = Sound(file: "QuickSampler-\(token).wav", name: name)
        let pending = QuickSamplerHost.audioFolder.appendingPathComponent(".\(token).wav")
        defer { try? fm.removeItem(at: pending) }
        try writeWAV(asset: asset, track: track, to: pending)
        try Task.checkCancellation()
        try fm.moveItem(at: pending, to: sound.url)
        return sound
    }

    private static func writeWAV(asset: AVAsset, track: AVAssetTrack, to url: URL) throws {
        let reader = try AVAssetReader(asset: asset)
        let pcm: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcm)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure("This audio track could not be decoded.") }
        reader.add(output)
        var disk = pcm
        disk[AVLinearPCMBitDepthKey] = 24
        disk[AVLinearPCMIsFloatKey] = false
        let writer = try AVAudioFile(forWriting: url, settings: disk, commonFormat: .pcmFormatFloat32, interleaved: true)
        guard let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 8192),
              reader.startReading() else { throw reader.error ?? Failure("Could not start WAV conversion.") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var framesWritten: Int64 = 0
        let maxFrames = (ImportLimits.maxBytes(.audio) - 4096) / 6 // 24-bit stereo plus header
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let sample = output.copyNextSampleBuffer() else { return false }
            let frames = CMSampleBufferGetNumSamples(sample)
            if frames == 0 { return true }
            guard let data = CMSampleBufferGetDataBuffer(sample),
                  CMBlockBufferGetDataLength(data) == frames * 8 else { throw Failure("The audio track contains an invalid PCM block.") }
            guard framesWritten + Int64(frames) <= maxFrames else { throw Failure("The converted WAV exceeds the audio import limit.") }
            var offset = 0
            while offset < frames {
                let n = min(frames - offset, Int(block.frameCapacity))
                block.frameLength = AVAudioFrameCount(n)
                guard let bytes = block.mutableAudioBufferList.pointee.mBuffers.mData,
                      CMBlockBufferCopyDataBytes(data, atOffset: offset * 8, dataLength: n * 8, destination: bytes) == kCMBlockBufferNoErr
                else { throw Failure("Could not read the audio samples.") }
                try writer.write(from: block)
                offset += n
            }
            framesWritten += Int64(frames)
            return true
        }) {}
        guard reader.status == .completed, framesWritten > 0 else { throw reader.error ?? Failure("The audio track ended before conversion completed.") }
    }
}
