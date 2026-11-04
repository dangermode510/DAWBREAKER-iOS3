// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Dubbing formats
//
// The mix is rendered once to a 24-bit WAV, then encoded with Apple's own encoders:
//   WAV / AIFF / CAF        uncompressed 24-bit PCM
//   FLAC                    Free Lossless Audio Codec, 24-bit (16-bit if the encoder refuses 24)
//   ALAC                    Apple Lossless in an .m4a
//   AAC (.aac)              ADTS stream, 256 kbps
//   M4A / MP4A / M4R / M4B  AAC 256 kbps in an MPEG-4 container (.m4a, .mp4, ringtone, audiobook)
// Not available: MP3 (iPadOS has no MP3 encoder; it needs a bundled encoder library) and M4P
// (Apple's DRM-protected store format; apps can't create it).
// M4R (ringtone) keeps the first 40 seconds: iOS ringtones are 40 s at most.

enum DubFormat: String, CaseIterable, Identifiable {
    case wav, aiff, caf, flac, alac, aac, m4a, mp4a, m4r, m4b, mp3, m4p
    var id: String { rawValue }

    var label: String {
        switch self {
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .flac: return "FLAC"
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
        case .flac: return ".flac"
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
        case .flac: return "24-bit lossless, compressed"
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

    /// The longest a ringtone may be.
    static let ringtoneSeconds = 40.0

    /// Encodes `wav` into `url`. MPEG-4 variants are written as .m4a and renamed (same container).
    static func encode(wav: URL, to url: URL, format: DubFormat) throws -> URL {
        guard format.isSupported else { throw EncodeError(message: format.unsupportedReason ?? "unsupported") }
        if format == .flac {
            // Some encoders take only 16-bit sources: try 24, fall back to 16.
            do { return try write(wav: wav, to: url, format: format, flacBits: 24) }
            catch { return try write(wav: wav, to: url, format: format, flacBits: 16) }
        }
        return try write(wav: wav, to: url, format: format, flacBits: 24)
    }

    private static func write(wav: URL, to url: URL, format: DubFormat, flacBits: Int) throws -> URL {
        let input = try AVAudioFile(forReading: wav)
        let rate = input.fileFormat.sampleRate
        let limit: AVAudioFramePosition = format == .m4r ? AVAudioFramePosition(ringtoneSeconds * rate) : input.length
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
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = flacBits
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
            while input.framePosition < min(input.length, limit) {
                let want = AVAudioFrameCount(min(AVAudioFramePosition(chunk), limit - input.framePosition))
                try input.read(into: buffer, frameCount: want)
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
