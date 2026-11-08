// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Immersive exports (Export Mix › Immersive)
//
//   ADM BWF       the Atmos-compatible master: 24-bit at 48 or 96 kHz, tracks 1-10 the 7.1.2 bed,
//                 then two tracks per Object channel (its left and right sides) with their
//                 positions over time in the ADM metadata (Engine/ADMWriter.swift).
//   Binaural      the headphone render (no head tracking) as a stereo WAV.
//   Multichannel  the 7.1.4 render folded to 7.1.4 / 5.1.4 / 7.1 / 5.1 in one WAV with its
//                 speaker mask (the WAV channel order: L R C LFE, rear surrounds, side surrounds, tops).
// The engine renders the song offline with the immersive master in the export's mode and hands
// every block to `consume` (render queue). Rates other than the engine's are converted
// (Engine/StreamResampler.swift); 16-bit gets TPDF dither.

/// What an immersive export writes (saved on this iPad: AppSettings.immersiveExport).
struct ImmersiveExportOptions: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case adm, binaural, multichannel
        var id: String { rawValue }
        var label: String {
            switch self {
            case .adm: return "ADM BWF"
            case .binaural: return "Binaural"
            case .multichannel: return "Multichannel"
            }
        }
    }
    var kind: Kind = .adm
    var layout: SpeakerLayout = .l714
    /// Binaural and multichannel: 16 / 24 / 32-bit float. ADM is always 24-bit.
    var bitDepth: ExportBitDepth = .b24
    /// ADM: 48 or 96 kHz. Others: these or the project's rate (0).
    var sampleRate: Int = 48_000

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ImmersiveExportOptions()
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? d.kind
        layout = (try? c.decodeIfPresent(SpeakerLayout.self, forKey: .layout)) ?? d.layout
        bitDepth = (try? c.decodeIfPresent(ExportBitDepth.self, forKey: .bitDepth)) ?? d.bitDepth
        sampleRate = (try? c.decodeIfPresent(Int.self, forKey: .sampleRate)) ?? d.sampleRate
    }

    static let admRates = [48_000, 96_000]
    static let otherRates = [0, 44_100, 48_000, 88_200, 96_000]

    /// The rate the file gets (`projectRate` = the engine's).
    func outputRate(projectRate: Double) -> Int {
        if kind == .adm { return ImmersiveExportOptions.admRates.contains(sampleRate) ? sampleRate : 48_000 }
        return sampleRate == 0 ? Int(projectRate.rounded()) : sampleRate
    }
    var sample: WaveWriter.Sample {
        if kind == .adm { return .pcm24 }
        switch bitDepth { case .b16: return .pcm16; case .b24: return .pcm24; case .b32Float: return .float32 }
    }
    var renderMode: ImmersiveRenderMode {
        switch kind {
        case .adm: return .adm
        case .binaural: return .binaural
        case .multichannel: return .speakers(layout)
        }
    }
    var fileSuffix: String {
        switch kind {
        case .adm: return " ADM.wav"
        case .binaural: return " Binaural.wav"
        case .multichannel: return " \(layout.rawValue).wav"
        }
    }
    func summary(projectRate: Double) -> String {
        let rate = outputRate(projectRate: projectRate)
        let khz = rate % 1000 == 0 ? "\(rate / 1000) kHz" : String(format: "%.1f kHz", Double(rate) / 1000)
        switch kind {
        case .adm: return "ADM BWF · 7.1.2 bed + objects · 24-bit · \(khz)"
        case .binaural: return "BINAURAL WAV · \(bitDepth.label) · \(khz)"
        case .multichannel: return "\(layout.rawValue) WAV · \(bitDepth.label) · \(khz)"
        }
    }
}

final class ImmersiveExportJob: ImmersiveSink {
    let options: ImmersiveExportOptions
    let url: URL
    private let title: String
    private let engineRate: Double
    private let fileRate: Int
    /// ADM: the object names (two per Object channel, "Name L" / "Name R").
    private let objectNames: [String]
    private let writer: WaveWriter
    private let resampler: StreamResampler
    private(set) var error: Error?
    private var renderedFrames: Int64 = 0
    // ADM movement: per object, its blocks so far (in file frames).
    private var objects: [ADMObject]
    /// A new block starts when an object has moved this far (room units) or after this long.
    private static let moveThreshold = 0.002
    private static let minimumBlockSeconds = 0.02

    /// `objectChannelNames`: every Object channel's name, in the engine's order
    /// (Project.immersiveObjectChannels).
    init(options: ImmersiveExportOptions, url: URL, title: String, engineRate: Double, objectChannelNames: [String]) throws {
        self.options = options
        self.url = url
        self.title = title
        self.engineRate = engineRate
        fileRate = options.outputRate(projectRate: engineRate)
        objectNames = objectChannelNames.flatMap { ["\($0) L", "\($0) R"] }
        objects = objectNames.map { ADMObject(name: $0) }
        let channels: Int
        let mask: UInt32?
        switch options.kind {
        case .adm: channels = ImmersiveChannels.bedCount + objectNames.count; mask = nil
        case .binaural: channels = 2; mask = nil
        case .multichannel: channels = options.layout.count; mask = options.layout.waveMask
        }
        writer = try WaveWriter(url: url, channels: channels, sampleRate: fileRate, sample: options.sample, mask: mask,
                                bigID: options.kind == .adm ? "BW64" : "RF64")
        resampler = StreamResampler(channels: channels, inputRate: engineRate, outputRate: Double(fileRate))
    }

    /// The source of file channel `c` in this block.
    private func source(_ bus: ImmersiveBus, _ c: Int) -> UnsafePointer<Float> {
        switch options.kind {
        case .adm:
            return c < ImmersiveChannels.bedCount ? UnsafePointer(bus.bed[c]) : UnsafePointer(bus.objects[c - ImmersiveChannels.bedCount])
        case .binaural:
            return UnsafePointer(bus.out[c])
        case .multichannel:
            return UnsafePointer(bus.out[options.layout.waveOrder[c]])
        }
    }

    func consume(_ bus: ImmersiveBus, frames: Int) {
        guard error == nil, frames > 0 else { return }
        if options.kind == .adm { recordMovement(bus, frames: frames) }
        renderedFrames += Int64(frames)
        let out = resampler.process(frames: frames) { self.source(bus, $0) }
        write(out)
    }

    private func write(_ out: [[Float]]) {
        guard let n = out.first?.count, n > 0 else { return }
        do {
            try out.withUnsafeBufferPointers { ptrs in try writer.write(frames: n) { ptrs[$0] } }
        } catch { self.error = error }
    }

    /// One block of each object's movement, merged into the last block while it hasn't moved.
    private func recordMovement(_ bus: ImmersiveBus, frames: Int) {
        let scale = Double(fileRate) / engineRate
        let start = Int64((Double(renderedFrames) * scale).rounded())
        let end = Int64((Double(renderedFrames + Int64(frames)) * scale).rounded())
        let length = max(1, end - start)
        let minimum = Int64(ImmersiveExportJob.minimumBlockSeconds * Double(fileRate))
        for o in objects.indices where o < ImmersiveChannels.maxObjects {
            let p = bus.objectPositions[o]
            if var last = objects[o].blocks.last {
                let moved = abs(last.x - p.0) + abs(last.y - p.1) + abs(last.z - p.2) + abs(last.size - p.3)
                if moved < ImmersiveExportJob.moveThreshold || last.length < minimum {
                    // Still, or the block is still short: extend it (and take the newest position).
                    last.length = end - last.start
                    if moved >= ImmersiveExportJob.moveThreshold { last.x = p.0; last.y = p.1; last.z = p.2; last.size = p.3 }
                    objects[o].blocks[objects[o].blocks.count - 1] = last
                    continue
                }
            }
            objects[o].blocks.append(ADMBlock(start: start, length: length, x: p.0, y: p.1, z: p.2, size: p.3))
        }
    }

    /// After the last block: the converter's tail, the ADM chunks, the sizes. Throws the first error.
    func finish() throws -> URL {
        if let error { writer.abandon(); throw error }
        let tail = resampler.process(frames: 0, final: true) { _ in UnsafePointer(ImmersiveExportJob.emptySample) }
        write(tail)
        if let error { writer.abandon(); throw error }
        var chunks: [(String, Data)] = []
        if options.kind == .adm {
            let total = writer.framesWritten
            // The first block of every object starts at 0 and the last ends with the file.
            for o in objects.indices {
                if objects[o].blocks.isEmpty { continue }
                objects[o].blocks[0].start = 0
                let last = objects[o].blocks.count - 1
                objects[o].blocks[last].length = max(1, total - objects[o].blocks[last].start)
            }
            chunks.append(("chna", ADMDocument.chna(objectCount: objects.count)))
            chunks.append(("axml", Data(ADMDocument.xml(title: title, sampleRate: fileRate, totalFrames: total, objects: objects).utf8)))
        }
        do { try writer.finish(chunks: chunks) } catch { writer.abandon(); throw error }
        return url
    }

    func cancel() { writer.abandon() }

}

extension Array where Element == [Float] {
    /// Calls `body` with a pointer to every inner array's samples.
    func withUnsafeBufferPointers<R>(_ body: ([UnsafePointer<Float>]) throws -> R) rethrows -> R {
        var pointers: [UnsafePointer<Float>] = []
        func go(_ i: Int) throws -> R {
            if i == count { return try body(pointers) }
            return try self[i].withUnsafeBufferPointer { b in
                pointers.append(b.baseAddress ?? UnsafePointer(ImmersiveExportJob.emptySample))
                return try go(i + 1)
            }
        }
        return try go(0)
    }
}

extension ImmersiveExportJob {
    /// One silent sample: a pointer for "no samples" (never read past count 0).
    static let emptySample: UnsafeMutablePointer<Float> = { let p = UnsafeMutablePointer<Float>.allocate(capacity: 1); p.initialize(to: 0); return p }()
}
