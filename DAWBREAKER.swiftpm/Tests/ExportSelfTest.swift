// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Self-test: Export Mix (WAV first, MP3, bit depth, sample rate, dither)
//
// WAV 24-bit at the project's rate is the default and WAV / MP3 lead the lists; MP3 and AAC fold
// 88.2 / 96 kHz to 44.1 / 48; AIFF never gets float; 16-bit dither stays within two steps and
// averages to nothing. The MP3 encoder's frames chain from the first header to the end of the
// file, and the Info frame counts them. A 48 kHz render exported as 16-bit 44.1 kHz WAV and as
// MP3 reads back (Apple's own decoder for the MP3) at the right rate, length and level. Formats
// written while the mix renders come out byte for byte as rendering first and encoding after.

@MainActor extension SelfTest {
    /// A written file's length and its left channel's peak, read back through Apple's decoder.
    static func readBack(_ url: URL) throws -> (frames: Int64, peak: Float) {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32_768) else { return (0, 0) }
        var frames: Int64 = 0, peak: Float = 0
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: 32_768)
            let n = Int(buffer.frameLength)
            guard n > 0, let left = buffer.floatChannelData?[0] else { break }
            for i in 0..<n { peak = max(peak, abs(left[i])) }
            frames += Int64(n)
        }
        return (frames, peak)
    }

    static func exportRegressions(_ check: (Bool, String) -> Void) {
        // Defaults and lists.
        let d = ExportOptions()
        check(d.format == .wav && d.bitDepth == .b24 && d.sampleRate == .project && d.dither && d.mp3Bitrate == 320,
              "R EXPORT: the default export must be WAV, 24-bit, at the project's rate (MP3 320 kbps when picked)")
        check(DubFormat.main == [.wav, .mp3] && DubFormat.allCases.first == .wav && !DubFormat.more.contains(.wav),
              "R EXPORT: WAV then MP3 must lead every format list")

        // Rates and depths each format can hold.
        var o = ExportOptions()
        o.sampleRate = .r96000
        check(o.outputRate(for: .mp3, projectRate: 48_000) == 48_000 && o.outputRate(for: .m4a, projectRate: 48_000) == 48_000
              && o.outputRate(for: .wav, projectRate: 48_000) == 96_000,
              "R EXPORT: 96 kHz must stay 96 kHz for WAV and fold to 48 kHz for MP3 / AAC")
        o.sampleRate = .project
        check(o.outputRate(for: .mp3, projectRate: 88_200) == 44_100, "R EXPORT: an 88.2 kHz project must export MP3 at 44.1 kHz")
        o.bitDepth = .b32Float
        check(o.bitDepth(for: .wav) == .b32Float && o.bitDepth(for: .aiff) == .b24 && o.bitDepth(for: .flac) == .b24,
              "R EXPORT: 32-bit float must go to WAV / CAF only (AIFF, FLAC, ALAC get 24-bit)")
        o.bitDepth = .b16
        check(o.dithers(.wav) && !o.dithers(.mp3), "R EXPORT: 16-bit WAV must dither; MP3 never does")

        // Dither: silence in, within ±2 steps out, averaging to zero, not all zero.
        var silence = [Float](repeating: 0, count: 20_000)
        var dither = TPDFDither()
        silence.withUnsafeMutableBufferPointer { dither.apply($0.baseAddress!, count: $0.count) }
        let mean = silence.reduce(0, +) / Float(silence.count)
        check(silence.allSatisfy { abs($0) <= 2 * TPDFDither.lsb } && abs(mean) < 0.05 * TPDFDither.lsb && silence.contains { $0 != 0 },
              "R EXPORT: 16-bit dither must stay within two steps and average to nothing")
        var hot: [Float] = [1.5, -1.5]
        hot.withUnsafeMutableBufferPointer { dither.apply($0.baseAddress!, count: 2) }
        check(hot[0] < 1 && hot[0] > 0.99 && hot[1] >= -1 && hot[1] < -0.99,
              "R EXPORT: 16-bit export must clamp overs, not wrap (got \(hot))")

        // MP3 frames: one second of a tone at 44.1 kHz, 128 kbps.
        if let mp3 = try? MP3Encoder(sampleRate: 44_100, bitrate: 128) {
            let n = 44_100
            var tone = [Float](repeating: 0, count: n)
            for i in 0..<n { tone[i] = Float(0.5 * sin(2 * Double.pi * 1_000 * Double(i) / 44_100)) }
            var stream: [UInt8] = []
            tone.withUnsafeBufferPointer { t in stream += mp3.encode(left: t.baseAddress!, right: t.baseAddress!, count: n) }
            stream += mp3.finish()
            check(MP3SelfTest.frameCount(stream, sampleRate: 44_100) == mp3.framesWritten && mp3.framesWritten == n / 1152 + 2
                  && stream.count == mp3.bytesWritten,
                  "R EXPORT: MP3 frames must chain header to header to the end of the stream")
            let info = mp3.infoFrame()
            check(info.count == mp3.infoFrameSize && Array(info[36..<40]) == Array("Info".utf8),
                  "R EXPORT: the MP3's Info frame must carry the frame count")
        } else { check(false, "R EXPORT: the MP3 encoder must accept 44.1 kHz at 128 kbps") }
        check((try? MP3Encoder(sampleRate: 96_000, bitrate: 320)) == nil, "R EXPORT: the MP3 encoder must refuse rates MPEG-1 can't hold")

        // Round trips through the real writers.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-export-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rate = 48_000.0, frames = 48_000
        let render = folder.appendingPathComponent("render.wav")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let ch = buf.floatChannelData else { check(false, "R EXPORT: could not make the test render"); return }
        buf.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames { let v = Float(0.5 * sin(2 * Double.pi * 1_000 * Double(i) / rate)); ch[0][i] = v; ch[1][i] = v }
        do {
            let out = try AVAudioFile(forWriting: render, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                                                                    AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
            try out.write(from: buf)
        } catch { check(false, "R EXPORT: could not write the test render (\(error.localizedDescription))"); return }

        var wav16 = ExportOptions()
        wav16.bitDepth = .b16
        wav16.sampleRate = .r44100
        do {
            let url = try DubEncoder.encode(wav: render, to: folder.appendingPathComponent("out.wav"), format: .wav, options: wav16)
            let file = try AVAudioFile(forReading: url)
            let back = try readBack(url)
            let bits = file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int
            check(file.fileFormat.sampleRate == 44_100 && bits == 16 && abs(file.length - 44_100) <= 64
                  && abs(back.peak - 0.5) < 0.02,
                  "R EXPORT: a 48 kHz render exported as 16-bit 44.1 kHz WAV must read back at that rate, length and level")
        } catch { check(false, "R EXPORT: WAV export failed (\(error.localizedDescription))") }

        var mp3 = ExportOptions()
        mp3.format = .mp3
        mp3.mp3Bitrate = 192
        do {
            let url = try DubEncoder.encode(wav: render, to: folder.appendingPathComponent("out.mp3"), format: .mp3, options: mp3, title: "Self Test")
            let file = try AVAudioFile(forReading: url)
            let back = try readBack(url)
            check(file.fileFormat.sampleRate == 48_000 && file.length >= 47_000 && file.length <= 48_000 + 3 * 1152
                  && abs(back.peak - 0.5) < 0.05,
                  "R EXPORT: an MP3 export must decode (Apple's decoder) at 48 kHz with the render's length and level")
        } catch { check(false, "R EXPORT: MP3 export failed (\(error.localizedDescription))") }

        // Written while rendering (ExportStream): the render's blocks fed in as the engine hands
        // them over must give the very same file, byte for byte, as rendering first and encoding after.
        var wav16Project = ExportOptions()
        wav16Project.bitDepth = .b16
        for (name, dub, options) in [("WAV 24-bit", DubFormat.wav, ExportOptions()), ("WAV 16-bit dithered", .wav, wav16Project),
                                     ("AIFF", .aiff, ExportOptions()), ("MP3", .mp3, mp3)] {
            check(ExportStream.streams(dub, options: options, projectRate: rate), "R EXPORT: \(name) at the project's rate must be written while rendering")
            do {
                let twoPass = try DubEncoder.encode(wav: render, to: folder.appendingPathComponent("two-pass\(dub.fileSuffix)"),
                                                    format: dub, options: options, title: "Self Test")
                let stream = try ExportStream(url: folder.appendingPathComponent("stream\(dub.fileSuffix)"), format: dub, options: options,
                                              rate: rate, title: "Self Test")
                var at = 0
                while at < frames {
                    let n = min(AudioEngine.maximumFrames, frames - at)
                    stream.append(left: ch[0] + at, right: ch[1] + at, count: n)
                    at += n
                }
                let streamed = try stream.finish()
                check(FileManager.default.contentsEqual(atPath: twoPass.path, andPath: streamed.path),
                      "R EXPORT: \(name) written while rendering must match the render-then-encode file byte for byte")
            } catch { check(false, "R EXPORT: \(name) written while rendering failed (\(error.localizedDescription))") }
        }
        check(!ExportStream.streams(.wav, options: wav16, projectRate: rate) && !ExportStream.streams(.m4a, options: ExportOptions(), projectRate: rate),
              "R EXPORT: a sample-rate change or a compressed format other than MP3 must render first, then convert")
    }
}

/// Pure helpers for the MP3 checks (also run on Linux: tools/mp3/check.sh).
enum MP3SelfTest {
    /// Walks MPEG-1 Layer III frame headers from the start; the count, or −1 if a header breaks.
    static func frameCount(_ bytes: [UInt8], sampleRate: Int) -> Int {
        let rates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        var p = 0, n = 0
        while p + 4 <= bytes.count {
            guard bytes[p] == 0xFF, bytes[p + 1] & 0xFE == 0xFA else { return -1 }   // sync, MPEG-1, Layer III
            let index = Int(bytes[p + 2] >> 4), padding = Int((bytes[p + 2] >> 1) & 1)
            guard index > 0, index < 15 else { return -1 }
            p += 144 * rates[index] * 1000 / sampleRate + padding
            n += 1
        }
        return p == bytes.count ? n : -1
    }
}
