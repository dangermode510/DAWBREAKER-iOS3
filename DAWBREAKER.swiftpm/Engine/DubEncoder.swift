// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Export formats (Export Mix window, the Projects deck's DUB)
//
// WAV is the main format and the default; MP3 is second. The mix is rendered once to a 32-bit
// float WAV at the project's rate, then written out with the export options:
//   WAV / AIFF / CAF        PCM: 16-bit (TPDF dither on by default), 24-bit, or 32-bit float
//                           (AIFF holds integers only, so 32-bit float is written as 24-bit)
//   MP3                     DAWBREAKER's own encoder (Engine/MP3Encoder.swift), CBR 128-320 kbps,
//                           44.1 or 48 kHz
//   FLAC                    lossless, 16 or 24-bit (16 if the encoder refuses 24)
//   ALAC                    Apple Lossless in an .m4a, 16 or 24-bit
//   AAC (.aac)              ADTS stream, 256 kbps
//   M4A / MP4A / M4R / M4B  AAC 256 kbps in an MPEG-4 container (.m4a, .mp4, ringtone, audiobook)
// Sample rate: the project's, or 44.1 / 48 / 88.2 / 96 kHz (converted with Apple's best-quality
// sample-rate converter). MP3 and AAC stop at 48 kHz: 88.2 goes to 44.1, 96 to 48.
// M4R (ringtone) keeps the first 40 seconds: iOS ringtones are 40 s at most.

enum DubFormat: String, CaseIterable, Identifiable, Codable {
    case wav, mp3, aiff, caf, flac, alac, aac, m4a, mp4a, m4r, m4b
    var id: String { rawValue }

    /// WAV and MP3 lead every format list; the rest sit under "More Formats".
    static let main: [DubFormat] = [.wav, .mp3]
    static let more: [DubFormat] = allCases.filter { !main.contains($0) }

    var label: String {
        switch self {
        case .wav: return "WAV"
        case .mp3: return "MP3"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .flac: return "FLAC"
        case .alac: return "ALAC"
        case .aac: return "AAC"
        case .m4a: return "M4A"
        case .mp4a: return "MP4A"
        case .m4r: return "M4R (RINGTONE)"
        case .m4b: return "M4B (AUDIOBOOK)"
        }
    }

    var fileSuffix: String {
        switch self {
        case .wav: return ".wav"
        case .mp3: return ".mp3"
        case .aiff: return ".aiff"
        case .caf: return ".caf"
        case .flac: return ".flac"
        case .alac: return " ALAC.m4a"
        case .aac: return ".aac"
        case .m4a: return ".m4a"
        case .mp4a: return ".mp4"
        case .m4r: return ".m4r"
        case .m4b: return ".m4b"
        }
    }

    /// Uncompressed PCM (bit depth and dither apply).
    var isPCM: Bool { self == .wav || self == .aiff || self == .caf }
    /// Lossless compressed (16 or 24-bit).
    var isLossless: Bool { self == .flac || self == .alac }
    var isAAC: Bool { [.aac, .m4a, .mp4a, .m4r, .m4b].contains(self) }
    var hasBitDepth: Bool { isPCM || isLossless }

    /// The bit depths this format can hold.
    var bitDepths: [ExportBitDepth] {
        switch self {
        case .wav, .caf: return ExportBitDepth.allCases
        case .aiff, .flac, .alac: return [.b16, .b24]
        default: return []
        }
    }

    /// The sample rates this format can hold.
    var sampleRates: [ExportSampleRate] {
        (self == .mp3 || isAAC) ? [.project, .r44100, .r48000] : ExportSampleRate.allCases
    }

    /// One line for menus: what this format writes with `options`.
    func detail(_ options: ExportOptions, projectRate: Double) -> String {
        let rate = SampleRateChoice.label(hz: options.outputRate(for: self, projectRate: projectRate))
        switch self {
        case .wav, .aiff, .caf, .flac, .alac:
            let lossless = isLossless ? ", lossless" : ""
            return "\(options.bitDepth(for: self).label) · \(rate)\(lossless)"
        case .mp3: return "\(options.mp3Bitrate) kbps · \(rate)"
        case .m4r: return "AAC 256 kbps · \(rate), first 40 s"
        case .aac, .m4a, .mp4a, .m4b: return "AAC 256 kbps · \(rate)"
        }
    }
}

/// Export bit depth (PCM and lossless formats).
enum ExportBitDepth: Int, CaseIterable, Identifiable, Codable {
    case b16 = 16, b24 = 24, b32Float = 32
    var id: Int { rawValue }
    var label: String { self == .b32Float ? "32-bit float" : "\(rawValue)-bit" }
}

/// Export sample rate: the project's own, or a fixed one.
enum ExportSampleRate: Int, CaseIterable, Identifiable, Codable {
    case project = 0, r44100 = 44100, r48000 = 48000, r88200 = 88200, r96000 = 96000
    var id: Int { rawValue }
    func label(projectRate: Double) -> String {
        self == .project ? "Project (\(SampleRateChoice.label(hz: projectRate)))" : SampleRateChoice.label(hz: Double(rawValue))
    }
}

/// What Export Mix and DUB write. Saved on this iPad (AppSettings.exportOptions). WAV, 24-bit,
/// the project's rate unless changed.
struct ExportOptions: Codable, Equatable {
    var format: DubFormat = .wav
    var bitDepth: ExportBitDepth = .b24
    var sampleRate: ExportSampleRate = .project
    /// TPDF dither when writing 16-bit (the 32-bit render is cut to 16 without a quantising buzz).
    var dither = true
    /// MP3 constant bit rate, kbps (MP3Encoder.bitrates).
    var mp3Bitrate = 320

    /// The bit depth `format` really gets (AIFF / FLAC / ALAC hold no float).
    func bitDepth(for format: DubFormat) -> ExportBitDepth {
        format.bitDepths.contains(bitDepth) ? bitDepth : .b24
    }

    /// The rate `format` really gets: the chosen one, or the project's; MP3 and AAC fold 88.2 to
    /// 44.1 and 96 to 48 (and any other rate to whichever of the two is nearer).
    func outputRate(for format: DubFormat, projectRate: Double) -> Double {
        let wanted = sampleRate == .project ? projectRate : Double(sampleRate.rawValue)
        guard format == .mp3 || format.isAAC else { return wanted }
        if wanted.truncatingRemainder(dividingBy: 44_100) == 0 { return 44_100 }
        if wanted.truncatingRemainder(dividingBy: 48_000) == 0 { return 48_000 }
        return abs(wanted - 44_100) < abs(wanted - 48_000) ? 44_100 : 48_000
    }

    /// Whether 16-bit dither is used for `format`.
    func dithers(_ format: DubFormat) -> Bool { dither && bitDepth(for: format) == .b16 && format.hasBitDepth }

    /// "WAV · 24-bit · 48 kHz", for the export window and the deck.
    func summary(projectRate: Double) -> String { "\(format.label) · \(format.detail(self, projectRate: projectRate))" }
}

/// Triangular (TPDF) dither: two uniform randoms of ±½ LSB each, added before the cut to 16 bits.
/// Deterministic (a fixed-seed generator), so the same mix exports to the same file.
struct TPDFDither {
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    /// One 16-bit step in the −1…1 float scale.
    static let lsb: Float = 1.0 / 32_768

    private mutating func uniform() -> Float {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Float(state >> 40) / Float(1 << 24) - 0.5      // −0.5 ..< 0.5
    }

    /// Adds dither to `count` samples and clamps them to what 16 bits can hold.
    mutating func apply(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        let top: Float = 32_767.0 / 32_768
        for i in 0..<count {
            let v = samples[i] + (uniform() + uniform()) * TPDFDither.lsb
            // Plain compares, not min/max: a NaN or an over must land on a 16-bit step, never wrap.
            samples[i] = v >= top ? top : (v > -1 ? v : -1)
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
    /// Frames per write: dither runs over each chunk's left side, then its right.
    static let chunkFrames: AVAudioFrameCount = 32_768

    /// Encodes the rendered `wav` into `url` as `format`, with `options`' bit depth, sample rate,
    /// dither and MP3 bit rate. `title` goes in the MP3's tag. `progress` (any thread) runs 0…1.
    @discardableResult
    static func encode(wav: URL, to url: URL, format: DubFormat, options: ExportOptions = ExportOptions(),
                       title: String = "", progress: @escaping (Double) -> Void = { _ in }) throws -> URL {
        if format == .flac {
            // Some encoders take only 16-bit sources: try what was asked, fall back to 16.
            do { return try write(wav: wav, to: url, format: format, options: options, title: title, progress: progress) }
            catch {
                var sixteen = options; sixteen.bitDepth = .b16
                return try write(wav: wav, to: url, format: format, options: sixteen, title: title, progress: progress)
            }
        }
        return try write(wav: wav, to: url, format: format, options: options, title: title, progress: progress)
    }

    private static func write(wav: URL, to url: URL, format: DubFormat, options: ExportOptions,
                              title: String, progress: @escaping (Double) -> Void) throws -> URL {
        let input = try AVAudioFile(forReading: wav)
        let sourceRate = input.processingFormat.sampleRate
        let rate = options.outputRate(for: format, projectRate: sourceRate)
        let depth = options.bitDepth(for: format)
        let limitSeconds = format == .m4r ? ringtoneSeconds : nil
        try? FileManager.default.removeItem(at: url)

        let reader = try ResampledReader(input: input, outputRate: rate, limitSeconds: limitSeconds)
        if format == .mp3 {
            try writeMP3(reader, to: url, rate: Int(rate), bitrate: options.mp3Bitrate, title: title, progress: progress)
            return url
        }

        var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: 2]
        var writeURL = url
        switch format {
        case .wav, .caf, .aiff:
            settings = pcmSettings(format, depth: depth, rate: rate)
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = depth.rawValue
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = depth.rawValue
        case .aac, .m4a, .mp4a, .m4r, .m4b:
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 256_000
            if format != .aac && format != .m4a {
                writeURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
            }
        case .mp3:
            break
        }
        var dither: TPDFDither? = options.dithers(format) ? TPDFDither() : nil
        do {
            let output = try AVAudioFile(forWriting: writeURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            while let buffer = try reader.next() {
                if dither != nil, let ch = buffer.floatChannelData {
                    for c in 0..<Int(buffer.format.channelCount) { dither!.apply(ch[c], count: Int(buffer.frameLength)) }
                }
                try output.write(from: buffer)
                progress(reader.fraction)
            }
        }   // `output` closes (and finishes the file) here
        if writeURL != url {
            try FileManager.default.moveItem(at: writeURL, to: url)
        }
        progress(1)
        return url
    }

    /// WAV / CAF / AIFF writer settings at `depth` (AIFF big-endian, the others little).
    static func pcmSettings(_ format: DubFormat, depth: ExportBitDepth, rate: Double) -> [String: Any] {
        [AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
         AVFormatIDKey: kAudioFormatLinearPCM,
         AVLinearPCMBitDepthKey: depth.rawValue,
         AVLinearPCMIsFloatKey: depth == .b32Float,
         AVLinearPCMIsBigEndianKey: format == .aiff,
         AVLinearPCMIsNonInterleaved: false]
    }

    private static func writeMP3(_ reader: ResampledReader, to url: URL, rate: Int, bitrate: Int, title: String,
                                 progress: (Double) -> Void) throws {
        let file = try MP3File(url: url, rate: rate, bitrate: bitrate, title: title)
        defer { file.close() }
        while let buffer = try reader.next() {
            try file.write(buffer)
            progress(reader.fraction)
        }
        try file.finish()
        progress(1)
    }
}

/// An .mp3 being written: the ID3 tag, room for the "Info" frame, the frames, then the Info frame
/// filled in at the end.
final class MP3File {
    private let encoder: MP3Encoder
    private let handle: FileHandle
    private let tagBytes: Int

    init(url: URL, rate: Int, bitrate: Int, title: String) throws {
        encoder = try MP3Encoder(sampleRate: rate, bitrate: bitrate)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else {
            throw DubEncoder.EncodeError(message: "could not create \(url.lastPathComponent)")
        }
        self.handle = handle
        let tag = MP3Encoder.id3Tag(title: title)
        tagBytes = tag.count
        do {
            try handle.write(contentsOf: Data(tag))
            try handle.write(contentsOf: Data(count: encoder.infoFrameSize))      // filled in at the end
        } catch { try? handle.close(); throw error }
    }

    /// One buffer of the mix (stereo; a mono buffer is used for both sides).
    func write(_ buffer: AVAudioPCMBuffer) throws {
        guard let ch = buffer.floatChannelData else { return }
        let right = buffer.format.channelCount > 1 ? ch[1] : ch[0]
        let bytes = encoder.encode(left: ch[0], right: right, count: Int(buffer.frameLength))
        if !bytes.isEmpty { try handle.write(contentsOf: Data(bytes)) }
    }

    /// The last frames and the Info frame.
    func finish() throws {
        try handle.write(contentsOf: Data(encoder.finish()))
        try handle.seek(toOffset: UInt64(tagBytes))
        try handle.write(contentsOf: Data(encoder.infoFrame()))
    }

    func close() { try? handle.close() }
}

/// Export Mix's file written while the mix renders, so no second pass over a temporary file
/// follows the render: each rendered block is gathered into chunks of the size the file writer
/// above uses (`DubEncoder.chunkFrames`, so dither and every byte come out exactly as that
/// writer's), and each full chunk is written on the stream's own queue while the next blocks
/// render. For WAV / AIFF / CAF and MP3 at the project's rate (`streams`); the other formats and
/// sample-rate changes keep the render-then-encode path.
final class ExportStream {
    let url: URL
    private let format: AVAudioFormat
    private let queue = DispatchQueue(label: "DAWBREAKER.export-stream", qos: .userInitiated)
    /// Chunks handed over and not yet written: the render waits when the writer is this far behind.
    private let room = DispatchSemaphore(value: 8)
    // The render queue's side.
    private var filling: AVAudioPCMBuffer?
    // The stream queue's side.
    private var pcm: AVAudioFile?
    private var mp3: MP3File?
    private var dither: TPDFDither?
    private let lock = NSLock()
    private var failure: Error?

    /// Whether `format` with `options` can be written while the mix renders at `projectRate`.
    static func streams(_ format: DubFormat, options: ExportOptions, projectRate: Double) -> Bool {
        (format.isPCM || format == .mp3) && options.outputRate(for: format, projectRate: projectRate) == projectRate
    }

    init(url: URL, format dub: DubFormat, options: ExportOptions, rate: Double, title: String) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw DubEncoder.EncodeError(message: "could not make the export buffers")
        }
        self.url = url
        self.format = format
        try? FileManager.default.removeItem(at: url)
        if dub == .mp3 {
            mp3 = try MP3File(url: url, rate: Int(rate), bitrate: options.mp3Bitrate, title: title)
        } else {
            pcm = try AVAudioFile(forWriting: url, settings: DubEncoder.pcmSettings(dub, depth: options.bitDepth(for: dub), rate: rate),
                                  commonFormat: .pcmFormatFloat32, interleaved: false)
            dither = options.dithers(dub) ? TPDFDither() : nil
        }
    }

    /// The first write that failed (any thread).
    var error: Error? { lock.lock(); defer { lock.unlock() }; return failure }

    /// The render queue: `count` frames of the mix.
    func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        var done = 0
        while done < count {
            if filling == nil { filling = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: DubEncoder.chunkFrames) }
            guard let chunk = filling, let ch = chunk.floatChannelData else { fail(DubEncoder.EncodeError(message: "out of memory")); return }
            let at = Int(chunk.frameLength)
            let n = min(count - done, Int(chunk.frameCapacity) - at)
            (ch[0] + at).update(from: left + done, count: n)
            (ch[1] + at).update(from: right + done, count: n)
            chunk.frameLength += AVAudioFrameCount(n)
            done += n
            if chunk.frameLength == chunk.frameCapacity { handOver() }
        }
    }

    /// After the render (not on the render queue): writes what is left, closes the file and
    /// returns it, or throws the first error (the file is then deleted).
    func finish() throws -> URL {
        handOver()
        queue.sync {
            guard error == nil else { return }
            do { try mp3?.finish() } catch { fail(error) }
            mp3?.close(); mp3 = nil
            pcm = nil                                     // closes (and finishes) the file
        }
        if let error { try? FileManager.default.removeItem(at: url); throw error }
        return url
    }

    /// The render stopped (cancelled or failed): the half-written file goes.
    func cancel() {
        filling = nil
        queue.sync { mp3?.close(); mp3 = nil; pcm = nil }
        try? FileManager.default.removeItem(at: url)
    }

    private func handOver() {
        guard let chunk = filling, chunk.frameLength > 0 else { return }
        filling = nil
        room.wait()
        queue.async { [self] in
            defer { room.signal() }
            guard error == nil else { return }
            do {
                if let mp3 { try mp3.write(chunk); return }
                if dither != nil, let ch = chunk.floatChannelData {
                    for c in 0..<2 { dither!.apply(ch[c], count: Int(chunk.frameLength)) }
                }
                try pcm?.write(from: chunk)
            } catch { fail(error) }
        }
    }

    private func fail(_ error: Error) {
        lock.lock()
        if failure == nil { failure = error }
        lock.unlock()
    }
}

/// Reads a file in chunks as stereo 32-bit float at `outputRate` (Apple's mastering-quality
/// sample-rate converter when the rates differ), stopping after `limitSeconds` if given.
final class ResampledReader {
    private let input: AVAudioFile
    private let converter: AVAudioConverter?
    private let inBuffer: AVAudioPCMBuffer
    private let outFormat: AVAudioFormat
    private static let chunk = DubEncoder.chunkFrames
    private var chunk: AVAudioFrameCount { ResampledReader.chunk }
    private let limitFrames: AVAudioFramePosition
    private var produced: AVAudioFramePosition = 0
    private var inputDone = false

    init(input: AVAudioFile, outputRate: Double, limitSeconds: Double?) throws {
        self.input = input
        guard let inFormat = AVAudioFormat(standardFormatWithSampleRate: input.processingFormat.sampleRate, channels: 2),
              let outFormat = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 2),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: ResampledReader.chunk) else {
            throw DubEncoder.EncodeError(message: "could not make the export buffers")
        }
        self.outFormat = outFormat
        self.inBuffer = inBuffer
        let outLength = AVAudioFramePosition((Double(input.length) * outputRate / input.processingFormat.sampleRate).rounded())
        limitFrames = limitSeconds.map { min(outLength, AVAudioFramePosition($0 * outputRate)) } ?? outLength
        if outputRate != input.processingFormat.sampleRate || input.processingFormat != inFormat {
            guard let c = AVAudioConverter(from: input.processingFormat, to: outFormat) else {
                throw DubEncoder.EncodeError(message: "can't convert to \(SampleRateChoice.label(hz: outputRate))")
            }
            c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            c.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            converter = c
        } else {
            converter = nil
        }
    }

    /// 0…1 through the output.
    var fraction: Double { limitFrames > 0 ? min(1, Double(produced) / Double(limitFrames)) : 1 }

    /// The next chunk, or nil at the end.
    func next() throws -> AVAudioPCMBuffer? {
        guard produced < limitFrames else { return nil }
        let want = AVAudioFrameCount(min(AVAudioFramePosition(chunk), limitFrames - produced))
        let buffer: AVAudioPCMBuffer
        if let converter {
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: want) else { return nil }
            var readError: Error?
            var convertError: NSError?
            let status = converter.convert(to: out, error: &convertError) { [self] _, inputStatus in
                if inputDone || input.framePosition >= input.length { inputDone = true; inputStatus.pointee = .endOfStream; return nil }
                do {
                    inBuffer.frameLength = 0
                    try input.read(into: inBuffer, frameCount: chunk)
                } catch { readError = error }
                if inBuffer.frameLength == 0 { inputDone = true; inputStatus.pointee = .endOfStream; return nil }
                inputStatus.pointee = .haveData
                return inBuffer
            }
            if let readError { throw readError }
            if status == .error {
                if let convertError { throw convertError }
                throw DubEncoder.EncodeError(message: "sample-rate conversion failed")
            }
            buffer = out
        } else {
            guard input.framePosition < input.length else { return nil }
            inBuffer.frameLength = 0
            try input.read(into: inBuffer, frameCount: want)
            buffer = inBuffer
        }
        guard buffer.frameLength > 0 else { produced = limitFrames; return nil }
        if AVAudioFramePosition(buffer.frameLength) > limitFrames - produced {
            buffer.frameLength = AVAudioFrameCount(limitFrames - produced)
        }
        produced += AVAudioFramePosition(buffer.frameLength)
        return buffer
    }
}
