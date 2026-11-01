// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Dubbing formats
//
// The mix is rendered once to a 24-bit WAV, then encoded with Apple's own encoders:
//   WAV / AIFF / CAF        uncompressed 24-bit PCM
//   ALAC                    Apple Lossless in an .m4a
//   AAC (.aac)              ADTS stream, 256 kbps
//   M4A / MP4A / M4R / M4B  AAC 256 kbps in an MPEG-4 container (.m4a, .mp4, ringtone, audiobook)
// Not available: MP3 (iPadOS has no MP3 encoder; it needs a bundled encoder library) and M4P
// (Apple's DRM-protected store format; apps can't create it).

enum DubFormat: String, CaseIterable, Identifiable {
    case wav, aiff, caf, alac, aac, m4a, mp4a, m4r, m4b, mp3, m4p
    var id: String { rawValue }

    var label: String {
        switch self {
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .alac: return "ALAC"
        case .aac: return "AAC"
        case .m4a: return "M4A"
        case .mp4a: return "MP4A"
        case .m4r: return "M4R (RINGTONE)"
        case .m4b: return "M4B (AUDIOBOOK)"
        case .mp3: return "MP3"
        case .m4p: return "M4P"
        }
    }

    var fileSuffix: String {
        switch self {
        case .wav: return ".wav"
        case .aiff: return ".aiff"
        case .caf: return ".caf"
        case .alac: return " ALAC.m4a"
        case .aac: return ".aac"
        case .m4a: return ".m4a"
        case .mp4a: return ".mp4"
        case .m4r: return ".m4r"
        case .m4b: return ".m4b"
        case .mp3: return ".mp3"
        case .m4p: return ".m4p"
        }
    }

    var isSupported: Bool { unsupportedReason == nil }

    var unsupportedReason: String? {
        switch self {
        case .mp3: return "NOT BUILT YET (IPADOS HAS NO MP3 ENCODER; NEEDS A BUNDLED ENCODER)"
        case .m4p: return "NOT POSSIBLE (APPLE'S DRM-PROTECTED STORE FORMAT)"
        default: return nil
        }
    }

    var detail: String {
        switch self {
        case .wav, .aiff, .caf: return "24-bit lossless"
        case .alac: return "Apple Lossless"
        case .aac, .m4a, .mp4a, .m4b: return "AAC 256 kbps"
        case .m4r: return "AAC, first 40 s"
        case .mp3, .m4p: return unsupportedReason ?? ""
        }
    }
}

enum DubEncoder {
    struct EncodeError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Encodes `wav` into `url`. MPEG-4 variants are written as .m4a and renamed (same container).
    static func encode(wav: URL, to url: URL, format: DubFormat) throws -> URL {
        guard format.isSupported else { throw EncodeError(message: format.unsupportedReason ?? "unsupported") }
        let input = try AVAudioFile(forReading: wav)
        let rate = input.fileFormat.sampleRate
        var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: 2]
        var writeURL = url
        switch format {
        case .wav, .caf:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
            settings[AVLinearPCMIsNonInterleaved] = false
        case .aiff:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = true
            settings[AVLinearPCMIsNonInterleaved] = false
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = 24
        case .aac, .m4a, .mp4a, .m4r, .m4b:
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 256_000
            if format != .aac && format != .m4a {
                writeURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
            }
        case .mp3, .m4p:
            throw EncodeError(message: format.unsupportedReason ?? "unsupported")
        }
        try? FileManager.default.removeItem(at: url)
        do {
            let output = try AVAudioFile(forWriting: writeURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk: AVAudioFrameCount = 32_768
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: chunk) else {
                throw EncodeError(message: "could not make a buffer")
            }
            while input.framePosition < input.length {
                try input.read(into: buffer, frameCount: chunk)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
        }   // `output` closes (and finishes the file) here
        if writeURL != url {
            try FileManager.default.moveItem(at: writeURL, to: url)
        }
        return url
    }
}
