// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// Q-Sampler authorized media import. A downloadable original or user-picked file becomes
// native-rate and channel-count float WAV, not a lossy AAC re-encode. Playback rate conversion
// belongs to the instrument. Every intermediate is bounded and cleaned up on failure.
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

    static func remembered(_ id: String) -> Sound? {
        guard let pair = UserDefaults.standard.stringArray(forKey: "qsampler.video." + id), pair.count == 2,
              pair[0].hasPrefix("QuickSampler-"), pair[0].lowercased().hasSuffix(".wav") else { return nil }
        let sound = Sound(file: pair[0], name: pair[1])
        return FileManager.default.fileExists(atPath: sound.url.path) ? sound : nil
    }

    static func remember(_ sound: Sound, for id: String) {
        UserDefaults.standard.set([sound.file, sound.name], forKey: "qsampler.video." + id)
    }

    private final class DownloadLimit: NSObject, URLSessionDownloadDelegate {
        private let origin: URL
        private var redirects = 0
        init(origin: URL) { self.origin = origin }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            redirects += 1
            guard redirects <= 5, let to = request.url, let from = response.url,
                  !SampleLink.playbackProvider(to), SampleLink.redirect(from: from, to: to),
                  SampleLink.redirect(from: origin, to: to) else { completionHandler(nil); return }
            var clean = request
            clean.httpShouldHandleCookies = false
            clean.setValue(nil, forHTTPHeaderField: "Authorization")
            clean.setValue(nil, forHTTPHeaderField: "Cookie")
            completionHandler(clean)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
                completionHandler(.performDefaultHandling, nil)
            } else { completionHandler(.cancelAuthenticationChallenge, nil) }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if max(totalBytesWritten, totalBytesExpectedToWrite) > ImportLimits.maxBytes(.audio) { downloadTask.cancel() }
        }
    }

    static func download(_ url: URL) async throws -> Sound {
        guard SampleLink.permitted(url) else { throw Failure("Unsupported or unsafe media URL.") }
        guard !SampleLink.playbackProvider(url) else { throw Failure(SampleLink.originalFileMessage) }
        try Task.checkCancellation()
        let temp: URL, response: URLResponse
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            (temp, response) = try await session.download(from: url, delegate: DownloadLimit(origin: url))
        } catch let error as URLError {
            try Task.checkCancellation()
            if error.code == .cancelled { throw Failure("The download was interrupted or exceeds the audio import limit.") }
            if error.code == .timedOut { throw Failure("The media link timed out. Try the original file from Files or Photos.") }
            throw Failure("The direct media download failed. Check your connection and the original file link.")
        }
        return try await finishDownload(temp: temp, response: response, origin: url)
    }

    /// The same post-download validation/publication path used by synthetic native fixtures.
    static func finishDownload(temp: URL, response: URLResponse, origin url: URL) async throws -> Sound {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        try Task.checkCancellation()
        guard SampleLink.permitted(url), !SampleLink.playbackProvider(url), let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode), http.statusCode != 206,
              let final = response.url, SampleLink.redirect(from: url, to: final),
              !SampleLink.playbackProvider(final) else {
            throw Failure("The link did not return a complete authorized media file.")
        }
        if let message = ImportLimits.refusal(temp, kind: .audio, checkExtension: false) { throw Failure(message) }
        let suggested = response.suggestedFilename ?? final.lastPathComponent
        let ext = (suggested as NSString).pathExtension
        var kind = SampleLink.kind(mime: response.mimeType, pathExtension: ext.isEmpty ? final.pathExtension : ext)
        if kind == .other, SampleLink.allowsHeaderDetection(response.mimeType) {
            let handle = try FileHandle(forReadingFrom: temp)
            defer { try? handle.close() }
            kind = SampleLink.unnamedKind(try handle.read(upToCount: 32) ?? Data())
        }
        let suffix: String
        switch kind {
        case .movie(let e), .audio(let e): suffix = e
        default: throw Failure(SampleLink.refusal(kind))
        }
        let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        try fm.moveItem(at: temp, to: staged)
        defer { try? fm.removeItem(at: staged) }
        let name = (suggested as NSString).deletingPathExtension
        return try await wav(from: staged, name: name.isEmpty ? SampleLink.name(final) : name)
    }

    /// Bound the stereo float playback geometry, even when the compressed original is compact.
    static let maxPlaybackBytes: Int64 = 256 * 1_048_576
    static func isLinkFile(_ name: String) -> Bool {
        name.hasPrefix("QuickSampler-Link-") && name.lowercased().hasSuffix(".wav")
    }
    static func canPrepare(_ file: AVAudioFile, rate: Double) -> Bool {
        guard let geometry = SampleLink.PCMGeometry(sampleRate: file.fileFormat.sampleRate,
                                                     channels: Int(file.fileFormat.channelCount)),
              let count = geometry.playbackFrames(sourceFrames: file.length, at: rate) else { return false }
        return count <= (maxPlaybackBytes - 512) / 8
    }

    /// AVAudioFile handles ordinary audio files; AVAssetReader handles the first audio track
    /// of a movie. Both preserve native geometry and write uncompressed float32 PCM to WAV.
    static func wav(from source: URL, name: String) async throws -> Sound {
        guard source.isFileURL else { throw Failure("Choose an original local media file.") }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        if let message = ImportLimits.refusal(source, kind: .audio, checkExtension: false) { throw Failure(message) }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: QuickSamplerHost.audioFolder, withIntermediateDirectories: true)
        let token = UUID().uuidString
        let displayName = String(name.components(separatedBy: .controlCharacters).joined().prefix(180))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sound = Sound(file: "QuickSampler-Link-\(token).wav", name: displayName.isEmpty ? "Link Sound" : displayName)
        let pending = QuickSamplerHost.audioFolder.appendingPathComponent(".\(token).wav")
        defer { try? fm.removeItem(at: pending) }
        if let audio = try? AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false) {
            try writeAudio(audio, to: pending)
        } else {
            let asset = AVURLAsset(url: source)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure("This file has no audio track.") }
            let descriptions = try await track.load(.formatDescriptions)
            guard let desc = descriptions.first,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                  let geometry = SampleLink.PCMGeometry(sampleRate: asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame)) else {
                throw Failure("The original audio track has an unsupported sample rate or channel count.")
            }
            try writeMovie(asset: asset, track: track, geometry: geometry, to: pending)
        }
        try Task.checkCancellation()
        guard let result = try? AVAudioFile(forReading: pending), result.length > 0 else {
            throw Failure("The WAV could not be opened after conversion.")
        }
        if let message = ImportLimits.refusal(pending, kind: .audio, checkExtension: false) { throw Failure(message) }
        try Task.checkCancellation()
        try fm.moveItem(at: pending, to: sound.url)
        return sound
    }

    private static func pcmSettings(_ geometry: SampleLink.PCMGeometry) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: geometry.sampleRate,
         AVNumberOfChannelsKey: geometry.channels, AVLinearPCMBitDepthKey: 32,
         AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    }

    private static func writeAudio(_ file: AVAudioFile, to url: URL) throws {
        let format = file.processingFormat
        guard let geometry = SampleLink.PCMGeometry(sampleRate: format.sampleRate, channels: Int(format.channelCount)),
              file.length > 0, file.length <= geometry.maxFrames(byteLimit: ImportLimits.maxBytes(.audio)),
              let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw Failure("The audio is empty, too long, or has an unsupported format.")
        }
        let writer = try AVAudioFile(forWriting: url, settings: pcmSettings(geometry),
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        // Match the WAV writer's processing format and copy floats exactly; no resampling.
        guard let out = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: block.frameCapacity),
              writer.processingFormat.sampleRate == geometry.sampleRate,
              Int(writer.processingFormat.channelCount) == geometry.channels,
              !writer.processingFormat.isInterleaved, !format.isInterleaved else {
            throw Failure("The original audio layout cannot be preserved in WAV.")
        }
        var written: Int64 = 0
        while written < file.length {
            try Task.checkCancellation()
            try file.read(into: block, frameCount: AVAudioFrameCount(min(Int64(block.frameCapacity), file.length - written)))
            guard block.frameLength > 0, let inputData = block.floatChannelData,
                  let outputData = out.floatChannelData else { throw Failure("The original audio ended before conversion completed.") }
            out.frameLength = block.frameLength
            for channel in 0..<geometry.channels {
                outputData[channel].update(from: inputData[channel], count: Int(block.frameLength))
            }
            try writer.write(from: out)
            written += Int64(block.frameLength)
        }
        guard written == file.length else { throw Failure("The complete original audio could not be converted.") }
    }

    private static func writeMovie(asset: AVAsset, track: AVAssetTrack, geometry: SampleLink.PCMGeometry, to url: URL) throws {
        let reader = try AVAssetReader(asset: asset)
        let pcm = pcmSettings(geometry)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcm)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure("This audio track could not be decoded.") }
        reader.add(output)
        let writer = try AVAudioFile(forWriting: url, settings: pcm, commonFormat: .pcmFormatFloat32, interleaved: true)
        guard let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 8192),
              writer.processingFormat.sampleRate == geometry.sampleRate,
              Int(writer.processingFormat.channelCount) == geometry.channels, writer.processingFormat.isInterleaved,
              reader.startReading() else { throw reader.error ?? Failure("Could not start WAV conversion.") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        let bytesPerFrame = geometry.bytesPerFrame
        let maxFrames = geometry.maxFrames(byteLimit: ImportLimits.maxBytes(.audio))
        var framesWritten: Int64 = 0
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let sample = output.copyNextSampleBuffer() else { return false }
            let frames = CMSampleBufferGetNumSamples(sample)
            if frames == 0 { return true }
            guard let desc = CMSampleBufferGetFormatDescription(sample),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                  asbd.mSampleRate == geometry.sampleRate, Int(asbd.mChannelsPerFrame) == geometry.channels,
                  Int(asbd.mBytesPerFrame) == bytesPerFrame,
                  let data = CMSampleBufferGetDataBuffer(sample),
                  frames <= Int.max / bytesPerFrame,
                  CMBlockBufferGetDataLength(data) == frames * bytesPerFrame else {
                throw Failure("The audio track contains an invalid or changing PCM format.")
            }
            guard Int64(frames) <= maxFrames - framesWritten else { throw Failure("The converted WAV exceeds the audio import limit.") }
            var offset = 0
            while offset < frames {
                try Task.checkCancellation()
                let n = min(frames - offset, Int(block.frameCapacity))
                block.frameLength = AVAudioFrameCount(n)
                guard let bytes = block.mutableAudioBufferList.pointee.mBuffers.mData,
                      CMBlockBufferCopyDataBytes(data, atOffset: offset * bytesPerFrame, dataLength: n * bytesPerFrame,
                                                 destination: bytes) == kCMBlockBufferNoErr else {
                    throw Failure("Could not read the audio samples.")
                }
                try writer.write(from: block)
                offset += n
            }
            framesWritten += Int64(frames)
            return true
        }) {}
        guard reader.status == .completed, framesWritten > 0 else {
            throw reader.error ?? Failure("The audio track ended before conversion completed.")
        }
    }
}
