// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Offline time-stretch (Match Track Tempo)
//
// Renders a file through Apple's time-pitch unit (tempo changes, pitch stays) in a private
// AVAudioEngine in offline manual-rendering mode, into a new WAV. It never touches the live
// engine or its audio thread: call it on a background queue. The unit's own latency is
// trimmed off the front so the stretched audio starts where the original did.

enum TimeStretch {
    enum Failure: Error { case unreadable, renderFailed(String) }

    /// `rate` > 1 plays faster (shorter file), < 1 slower. Returns the new file's length.
    static func render(_ source: URL, to destination: URL, rate: Double,
                       progress: ((Double) -> Void)? = nil) throws -> (frames: Int64, sampleRate: Double, channels: Int) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: source) } catch { throw Failure.unreadable }
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let channels = Int(format.channelCount)
        guard channels > 0, file.length > 0, rate > 0 else { throw Failure.unreadable }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = Float(min(max(rate, 1.0 / 32), 32))
        timePitch.pitch = 0
        timePitch.overlap = 16          // 3 … 32; higher is smoother on sustained material
        engine.attach(player)
        engine.attach(timePitch)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)

        let maxFrames: AVAudioFrameCount = 4096
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
            try engine.start()
        } catch { throw Failure.renderFailed(error.localizedDescription) }
        defer { player.stop(); engine.stop() }

        player.scheduleFile(file, at: nil)
        player.play()

        let output: AVAudioFile
        do {
            output = try AVAudioFile(forWriting: destination, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch { throw Failure.renderFailed(error.localizedDescription) }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFrames) else {
            throw Failure.renderFailed("no buffer")
        }
        let wanted = Int64((Double(file.length) / rate).rounded())
        var skip = Int64(((timePitch.latency + player.latency) * sampleRate).rounded())
        var written: Int64 = 0
        var stalls = 0
        while written < wanted {
            let ask = AVAudioFrameCount(min(Int64(maxFrames), wanted - written + skip))
            let status: AVAudioEngineManualRenderingStatus
            do { status = try engine.renderOffline(ask, to: buffer) } catch { throw Failure.renderFailed(error.localizedDescription) }
            switch status {
            case .success:
                stalls = 0
                var frames = Int64(buffer.frameLength)
                var start = 0
                if skip > 0 {
                    let drop = min(skip, frames)
                    skip -= drop; frames -= drop; start = Int(drop)
                }
                frames = min(frames, wanted - written)
                guard frames > 0 else { continue }
                if start > 0, let data = buffer.floatChannelData {
                    for c in 0..<channels { data[c].update(from: data[c] + start, count: Int(frames)) }
                }
                buffer.frameLength = AVAudioFrameCount(frames)
                do { try output.write(from: buffer) } catch { throw Failure.renderFailed(error.localizedDescription) }
                written += frames
                progress?(Double(written) / Double(max(wanted, 1)))
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                stalls += 1
                if stalls > 1000 { throw Failure.renderFailed("render stalled") }
            case .error:
                throw Failure.renderFailed("render error")
            @unknown default:
                throw Failure.renderFailed("render status \(status.rawValue)")
            }
        }
        return (written, sampleRate, channels)
    }
}
