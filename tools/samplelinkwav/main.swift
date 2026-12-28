import AVFoundation
import Foundation

enum QuickSamplerHost {
    static var audioFolder: URL { URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Audio") }
    static func fileURL(_ name: String) -> URL { audioFolder.appendingPathComponent(name) }
}

@main enum SampleLinkWAVCheck {
    static func main() async throws {
        let directory = QuickSamplerHost.audioFolder.deletingLastPathComponent()
        var outputNames: Set<String> = []
        let cases: [(String, Double, Int, [Double], [Double])] = [
            ("source.mov", 44100, 2, [220,440], [0.4,0.2]),
            ("stereo.wav", 44100, 2, [220,440], [0.4,0.2]),
            ("stereo.m4a", 44100, 2, [220,440], [0.4,0.2]),
            ("mono.mov", 32000, 1, [330], [0.125]),
            ("mono.wav", 32000, 1, [330], [0.125])
        ]
        for (name, rate, channels, frequencies, amplitudes) in cases {
            let source = directory.appendingPathComponent(name)
            let sound = try await SampleLinkImport.wav(from: source, name: name)
            outputNames.insert(sound.file)
            let file = try AVAudioFile(forReading: sound.url)
            let format = file.processingFormat
            precondition(format.sampleRate == rate && Int(format.channelCount) == channels)
            precondition(abs(Double(file.length) - rate) <= (name.hasSuffix(".m4a") ? 2048 : 64))
            precondition((file.fileFormat.settings[AVLinearPCMBitDepthKey] as? NSNumber)?.intValue == 32)
            precondition((file.fileFormat.settings[AVLinearPCMIsFloatKey] as? NSNumber)?.boolValue == true)
            precondition(SampleLinkImport.canPrepare(file, rate: 48000))
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            let data = buffer.floatChannelData!
            for channel in 0..<channels {
                let hz = frequencies[channel]
                let lower = Int(rate * 0.2), upper = Int(rate * 0.7)
                var real = 0.0, imaginary = 0.0
                for i in lower..<upper {
                    let phase = 2 * Double.pi * hz * Double(i) / format.sampleRate
                    real += Double(data[channel][i]) * cos(phase)
                    imaginary += Double(data[channel][i]) * sin(phase)
                }
                let amplitude = 2 * hypot(real, imaginary) / Double(upper-lower)
                precondition(abs(amplitude - amplitudes[channel]) < 0.02, "native pitch, amplitude and channel must survive")
            }
            if name.hasSuffix(".wav") {
                let original = try AVAudioFile(forReading: source)
                let raw = AVAudioPCMBuffer(pcmFormat: original.processingFormat, frameCapacity: AVAudioFrameCount(original.length))!
                try original.read(into: raw)
                precondition(raw.frameLength == buffer.frameLength)
                for c in 0..<channels {
                    for i in 0..<Int(buffer.frameLength) {
                        precondition(raw.floatChannelData![c][i].bitPattern == data[c][i].bitPattern, "float PCM must be bit exact")
                    }
                }
            }
        }
        // Actual post-download entry, no network requests.
        let origin = URL(string: "https://media.example.org/download")!
        let final = URL(string: "https://cdn.example.org/source")!
        func fixture() throws -> URL {
            let copy = directory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at: directory.appendingPathComponent("stereo.wav"), to: copy)
            return copy
        }
        let ok = HTTPURLResponse(url: final, statusCode: 200, httpVersion: "HTTP/1.1",
                                 headerFields: ["Content-Type": "application/octet-stream"])!
        let direct = try await SampleLinkImport.finishDownload(temp: fixture(), response: ok, origin: origin)
        outputNames.insert(direct.file)
        let directAudio = try AVAudioFile(forReading: direct.url)
        precondition(directAudio.fileFormat.sampleRate == 44100 && directAudio.fileFormat.channelCount == 2)
        for (code, mime) in [(206, "audio/wav"), (401, "audio/wav"), (200, "text/html")] {
            let denied = HTTPURLResponse(url: final, statusCode: code, httpVersion: "HTTP/1.1",
                                         headerFields: ["Content-Type": mime])!
            let copy = try fixture()
            do {
                _ = try await SampleLinkImport.finishDownload(temp: copy, response: denied, origin: origin)
                fatalError("Invalid direct media response imported")
            } catch is SampleLinkImport.Failure {}
            precondition(!FileManager.default.fileExists(atPath: copy.path))
        }
        for name in ["silent.mov", "corrupt.wav"] {
            do {
                _ = try await SampleLinkImport.wav(from: directory.appendingPathComponent(name), name: name)
                fatalError("Unreadable media was imported")
            } catch {}
        }
        // Refused BEFORE any network request.
        do {
            _ = try await SampleVideoSource.shared.download("abcDEF12345")
            fatalError("Playback page was treated as downloadable")
        } catch is SampleLinkImport.Failure {}
        do {
            _ = try await SampleLinkImport.download(URL(string: "https://www.youtube.com/watch?v=abcDEF12345")!) // names-check: synthetic provider refusal fixture, not UI
            fatalError("Playback page was downloaded")
        } catch is SampleLinkImport.Failure {}
        let cancelled = Task {
            try await Task.sleep(nanoseconds: 50_000_000)
            try Task.checkCancellation()
            return try await SampleLinkImport.wav(from: directory.appendingPathComponent("source.mov"), name: "Cancelled")
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Cancelled source committed") } catch is CancellationError {}
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: QuickSamplerHost.audioFolder.path))
        precondition(files == outputNames, "partial WAV left after failure or cancellation")
        print("WAV conversion passed: native stereo/mono, AAC, exact float PCM, duration/pitch/channels, HTTP response/page/corrupt/no-audio/cancel rollback")
    }
}
