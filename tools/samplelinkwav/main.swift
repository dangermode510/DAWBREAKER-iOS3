import AVFoundation
import Foundation

enum QuickSamplerHost {
    static var audioFolder: URL { URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Audio") }
    static func fileURL(_ name: String) -> URL { audioFolder.appendingPathComponent(name) }
}

@main enum SampleLinkWAVCheck {
    static func main() async throws {
        let directory = QuickSamplerHost.audioFolder.deletingLastPathComponent()
        let sound = try await SampleLinkImport.wav(from: directory.appendingPathComponent("source.mov"), name: "Stereo")
        let file = try AVAudioFile(forReading: sound.url)
        let format = file.processingFormat
        precondition(format.sampleRate == 48_000 && format.channelCount == 2 && abs(file.length - 48_000) < 64)
        precondition((file.fileFormat.settings[AVLinearPCMBitDepthKey] as? NSNumber)?.intValue == 24)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let data = buffer.floatChannelData!
        for (channel, hz) in [(0, 220.0), (1, 440.0)] {
            // Compare magnitude independent of phase / resampler priming.
            var real = 0.0, imaginary = 0.0
            for i in 4800..<28_800 {
                let phase = 2 * Double.pi * hz * Double(i) / format.sampleRate
                real += Double(data[channel][i]) * cos(phase)
                imaginary += Double(data[channel][i]) * sin(phase)
            }
            let amplitude = hypot(real, imaginary) / 12_000
            precondition(abs(amplitude - (channel == 0 ? 0.4 : 0.2)) < 0.01)
        }
        do {
            _ = try await SampleLinkImport.wav(from: directory.appendingPathComponent("silent.mov"), name: "Silent")
            fatalError("A movie with no audio was imported")
        } catch is SampleLinkImport.Failure {}
        let files = try FileManager.default.contentsOfDirectory(atPath: QuickSamplerHost.audioFolder.path)
        precondition(files == [sound.file], "partial WAV left after a failed conversion")
        print("WAV conversion passed: 44.1 to 48 kHz, duration, stereo tones, 24-bit PCM, no-audio rollback")
    }
}
