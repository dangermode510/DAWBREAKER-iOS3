// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Offline time-stretch into a new file (Match Track Tempo, the Stretch tool, Quick Sampler)
//
// Reads the file, stretches it with DAWBREAKER's own engine (Engine/StretchEngine.swift: Slice,
// Monophonic, Polyphonic or Speed, Auto picking from the audio) and writes a 32-bit float WAV
// at the file's own rate and channel count. It never touches the live engine or its audio
// thread: call it on a background queue.

enum TimeStretch {
    enum Failure: Error { case unreadable, renderFailed(String) }

    /// `rate` > 1 plays faster (shorter file), < 1 slower. `transients` are the clip's slice
    /// markers in seconds (nil = found here). Returns the new file's length.
    static func render(_ source: URL, to destination: URL, rate: Double, mode: StretchMode = .auto, transients: [Double]? = nil,
                       progress: ((Double) -> Void)? = nil) throws -> (frames: Int64, sampleRate: Double, channels: Int) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: source) } catch { throw Failure.unreadable }
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let channels = Int(format.channelCount)
        guard channels > 0, file.length > 0, rate > 0,
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { throw Failure.unreadable }
        do { try file.read(into: input) } catch { throw Failure.unreadable }
        guard let data = input.floatChannelData else { throw Failure.unreadable }
        let frames = Int(input.frameLength)
        let left = UnsafePointer(data[0])
        let right = UnsafePointer(channels > 1 ? data[1] : data[0])
        progress?(0.05)

        let factor = 1 / min(max(rate, 1.0 / 32), 32)
        let timeline = StretchTimeline.uniform(sourceLength: frames, factor: factor)
        var marks = (transients ?? []).map { Int($0 * sampleRate) }
        if transients == nil {
            marks = TransientDetector.detect(left: left, right: right, frames: frames, sampleRate: sampleRate)
        }
        var algorithm = mode
        if algorithm == .auto {
            algorithm = StretchEngine.classify(left: left, right: right, frames: frames, sampleRate: sampleRate, transients: marks)
        }
        let n = timeline.targetLength
        let outL = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let outR = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { outL.deallocate(); outR.deallocate() }
        StretchEngine.render(left: left, right: right, frames: frames, sampleRate: sampleRate, timeline: timeline,
                             mode: algorithm, transients: marks, outLeft: outL, outRight: outR,
                             progress: { progress?(0.05 + 0.85 * $0) })

        let output: AVAudioFile
        do {
            output = try AVAudioFile(forWriting: destination, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch { throw Failure.renderFailed(error.localizedDescription) }
        let chunk = 32768
        guard let block = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(chunk)),
              let out = block.floatChannelData else { throw Failure.renderFailed("no buffer") }
        var written = 0
        while written < n {
            let count = min(chunk, n - written)
            for c in 0..<channels {
                // Channels past the second carry the right channel's stretch (the engine works in stereo).
                out[c].update(from: (c == 0 ? outL : outR) + written, count: count)
            }
            block.frameLength = AVAudioFrameCount(count)
            do { try output.write(from: block) } catch { throw Failure.renderFailed(error.localizedDescription) }
            written += count
            progress?(0.9 + 0.1 * Double(written) / Double(n))
        }
        return (Int64(n), sampleRate, channels)
    }
}
