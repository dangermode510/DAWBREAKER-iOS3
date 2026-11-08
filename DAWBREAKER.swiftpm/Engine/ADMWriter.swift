// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - WAV / BW64 files and ADM metadata (immersive exports)
//
// `WaveWriter` writes PCM (16-bit with TPDF dither, 24-bit) or 32-bit float as it renders, any
// number of channels. It starts as a RIFF / WAVE file with a 28-byte JUNK chunk held in reserve;
// past 4 GB (a 128-track ADM master passes that in under four minutes) the header becomes BW64
// (ITU-R BS.2088) or RF64 and the JUNK becomes the ds64 chunk with the 64-bit sizes, so a file of
// any length stays readable. Channel layouts get WAVE_FORMAT_EXTENSIBLE with their speaker mask.
//
// `ADMDocument` writes the Audio Definition Model (ITU-R BS.2076) that makes a BW64 file an
// immersive master: the axml chunk (programme → content → objects → pack / channel / stream /
// track formats → audioTrackUIDs, with every object's positions over time as audioBlockFormats)
// and the chna chunk tying each file track to its UID. The bed is a 7.1.2 DirectSpeakers pack
// (BS.2051 speaker labels); each object is an Objects pack with Cartesian (room) positions,
// size as width / depth / height, as Atmos masters carry them. Pure Foundation: tools/immersive
// checks it on Linux.

final class WaveWriter {
    enum Sample: Equatable { case pcm16, pcm24, float32
        var bytes: Int { self == .pcm16 ? 2 : (self == .pcm24 ? 3 : 4) }
        var bits: Int { bytes * 8 }
    }

    struct WriteError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let url: URL
    let channels: Int
    let sampleRate: Int
    let sample: Sample
    private let mask: UInt32?
    private let bigID: String
    private let handle: FileHandle
    private var buffer = Data()
    private(set) var framesWritten: Int64 = 0
    private var ditherState: UInt64 = 0x9E37_79B9_7F4A_7C15
    private let fmtChunk: Data
    private let dataStart: UInt64

    /// `mask`: a speaker layout's WAVE_FORMAT_EXTENSIBLE mask (nil = plain PCM / float).
    /// `bigID`: the 64-bit header when the file passes 4 GB ("BW64" for ADM, "RF64" otherwise).
    init(url: URL, channels: Int, sampleRate: Int, sample: Sample, mask: UInt32? = nil, bigID: String = "RF64") throws {
        self.url = url
        self.channels = max(1, channels)
        self.sampleRate = sampleRate
        self.sample = sample
        self.mask = mask
        self.bigID = bigID
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let h = try? FileHandle(forWritingTo: url) else {
            throw WriteError(message: "could not create \(url.lastPathComponent)")
        }
        handle = h
        fmtChunk = WaveWriter.fmt(channels: self.channels, sampleRate: sampleRate, sample: sample, mask: mask)
        var header = Data()
        header.append(ascii: "RIFF"); header.append(le32: 0); header.append(ascii: "WAVE")
        header.append(ascii: "JUNK"); header.append(le32: 28); header.append(Data(count: 28))
        header.append(ascii: "fmt "); header.append(le32: UInt32(fmtChunk.count)); header.append(fmtChunk)
        header.append(ascii: "data"); header.append(le32: 0)
        dataStart = UInt64(header.count)
        try handle.write(contentsOf: header)
    }

    /// The fmt chunk's body.
    static func fmt(channels: Int, sampleRate: Int, sample: Sample, mask: UInt32?) -> Data {
        let block = channels * sample.bytes
        var d = Data()
        let extensible = mask != nil || (channels > 2 && sample == .float32)
        let tag: UInt16 = extensible ? 0xFFFE : (sample == .float32 ? 3 : 1)
        d.append(le16: tag)
        d.append(le16: UInt16(channels))
        d.append(le32: UInt32(sampleRate))
        d.append(le32: UInt32(sampleRate * block))
        d.append(le16: UInt16(block))
        d.append(le16: UInt16(sample.bits))
        if extensible {
            d.append(le16: 22)
            d.append(le16: UInt16(sample.bits))
            d.append(le32: mask ?? 0)
            // KSDATAFORMAT_SUBTYPE_PCM / _IEEE_FLOAT: {0000000x-0000-0010-8000-00AA00389B71}
            d.append(le32: sample == .float32 ? 3 : 1)
            d.append(contentsOf: [0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        }
        return d
    }

    private func uniform() -> Float {
        ditherState ^= ditherState << 13; ditherState ^= ditherState >> 7; ditherState ^= ditherState << 17
        return Float(ditherState >> 40) / Float(1 << 24) - 0.5
    }

    /// Appends `frames` frames; `channel(c)` gives channel c's samples (non-interleaved).
    func write(frames: Int, channel: (Int) -> UnsafePointer<Float>) throws {
        guard frames > 0 else { return }
        let ptrs = (0..<channels).map { channel($0) }
        buffer.reserveCapacity(buffer.count + frames * channels * sample.bytes)
        for i in 0..<frames {
            for c in 0..<channels {
                let v = ptrs[c][i]
                let x = v.isFinite ? v : 0
                switch sample {
                case .float32:
                    buffer.append(le32: x.bitPattern)
                case .pcm24:
                    let s = Int32((Double(min(max(x, -1), 1)) * 8_388_607).rounded())
                    let u = UInt32(bitPattern: s)
                    buffer.append(contentsOf: [UInt8(u & 0xFF), UInt8((u >> 8) & 0xFF), UInt8((u >> 16) & 0xFF)])
                case .pcm16:
                    let d = x + (uniform() + uniform()) / 32_768
                    let s = Int16((Double(min(max(d, -1), 32_767.0 / 32_768)) * 32_768).rounded(.down))
                    buffer.append(le16: UInt16(bitPattern: s))
                }
            }
        }
        framesWritten += Int64(frames)
        if buffer.count >= 1 << 20 { try flush() }
    }

    private func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    /// Closes the data chunk, appends `chunks` (id, body) after it, and writes the sizes (64-bit
    /// in a ds64 chunk if the file passed 4 GB).
    func finish(chunks: [(String, Data)] = []) throws {
        try flush()
        let dataSize = UInt64(framesWritten) * UInt64(channels * sample.bytes)
        if dataSize % 2 == 1 { try handle.write(contentsOf: Data([0])) }
        for (id, body) in chunks {
            var c = Data()
            c.append(ascii: id)
            c.append(le32: UInt32(min(UInt64(body.count), 0xFFFF_FFFF)))
            c.append(body)
            if body.count % 2 == 1 { c.append(0) }
            try handle.write(contentsOf: c)
        }
        let end = try handle.seekToEnd()
        let riffSize = end - 8
        let big = riffSize > 0xFFFF_FFFF || dataSize > 0xFFFF_FFFF
        if big {
            try handle.seek(toOffset: 0)
            var h = Data(); h.append(ascii: bigID); h.append(le32: 0xFFFF_FFFF)
            try handle.write(contentsOf: h)
            try handle.seek(toOffset: 12)
            var ds = Data(); ds.append(ascii: "ds64"); ds.append(le32: 28)
            ds.append(le64: riffSize); ds.append(le64: dataSize); ds.append(le64: UInt64(framesWritten)); ds.append(le32: 0)
            try handle.write(contentsOf: ds)
            try handle.seek(toOffset: dataStart - 4)
            var d = Data(); d.append(le32: 0xFFFF_FFFF)
            try handle.write(contentsOf: d)
        } else {
            try handle.seek(toOffset: 4)
            var h = Data(); h.append(le32: UInt32(riffSize))
            try handle.write(contentsOf: h)
            try handle.seek(toOffset: dataStart - 4)
            var d = Data(); d.append(le32: UInt32(dataSize))
            try handle.write(contentsOf: d)
        }
        try handle.close()
    }

    /// Stop without finishing (an export that failed): the file is removed.
    func abandon() {
        try? handle.close()
        try? FileManager.default.removeItem(at: url)
    }
}

extension Data {
    mutating func append(ascii s: String) { append(contentsOf: Array(s.utf8)) }
    mutating func append(le16 v: UInt16) { append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8)]) }
    mutating func append(le32 v: UInt32) {
        append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)])
    }
    mutating func append(le64 v: UInt64) { append(le32: UInt32(v & 0xFFFF_FFFF)); append(le32: UInt32(v >> 32)) }
}

// MARK: - ADM

/// One object's movement: blocks of (start frame, length, x, y, z, size), at the file's rate.
struct ADMObject: Equatable {
    var name: String
    var blocks: [ADMBlock] = []
}

struct ADMBlock: Equatable {
    var start: Int64
    var length: Int64
    var x: Double, y: Double, z: Double, size: Double
}

enum ADMDocument {
    /// "hh:mm:ss.zzzzz" for a frame count at `rate`.
    static func time(_ frames: Int64, rate: Int) -> String {
        let seconds = Double(frames) / Double(max(rate, 1))
        let h = Int(seconds / 3600), m = Int(seconds / 60) % 60
        let s = seconds - Double(h * 3600 + m * 60)
        return String(format: "%02d:%02d:%08.5f", h, m, s)
    }

    private static func hex4(_ v: Int) -> String { String(format: "%04x", v) }
    private static func hex8(_ v: Int) -> String { String(format: "%08x", v) }
    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func num(_ v: Double) -> String { String(format: "%.6f", v) }

    /// The file's tracks in order: the ten bed channels, then the objects. Returns, per track,
    /// (UID, track format ID, pack format ID).
    static func trackIDs(objectCount: Int) -> [(uid: String, track: String, pack: String)] {
        var out: [(String, String, String)] = []
        for c in 0..<ImmersiveChannels.bedCount {
            out.append(("ATU_" + hex8(c + 1), "AT_0001" + hex4(0x1001 + c) + "_01", "AP_00011001"))
        }
        for o in 0..<objectCount {
            out.append(("ATU_" + hex8(ImmersiveChannels.bedCount + o + 1), "AT_0003" + hex4(0x1001 + o) + "_01", "AP_0003" + hex4(0x1001 + o)))
        }
        return out
    }

    /// The chna chunk's body.
    static func chna(objectCount: Int) -> Data {
        let ids = trackIDs(objectCount: objectCount)
        var d = Data()
        d.append(le16: UInt16(ids.count)); d.append(le16: UInt16(ids.count))
        for (i, t) in ids.enumerated() {
            d.append(le16: UInt16(i + 1))
            d.append(ascii: t.uid.padding(toLength: 12, withPad: "\0", startingAt: 0))
            d.append(ascii: t.track.padding(toLength: 14, withPad: "\0", startingAt: 0))
            d.append(ascii: t.pack.padding(toLength: 11, withPad: "\0", startingAt: 0))
            d.append(0)
        }
        return d
    }

    /// The axml chunk's body (UTF-8 XML).
    static func xml(title: String, sampleRate: Int, totalFrames: Int64, objects: [ADMObject]) -> String {
        var x = ""
        func line(_ s: String) { x += s + "\n" }
        let end = time(totalFrames, rate: sampleRate)
        let ids = trackIDs(objectCount: objects.count)
        line("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        line("<ebuCoreMain xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns=\"urn:ebu:metadata-schema:ebuCore_2016\" schema=\"EBU_CORE_20171009.xsd\" xml:lang=\"en\">")
        line("  <coreMetadata>")
        line("    <format>")
        line("      <audioFormatExtended version=\"ITU-R_BS.2076-2\">")
        // Programme and contents: the bed, then one content per object.
        line("        <audioProgramme audioProgrammeID=\"APR_1001\" audioProgrammeName=\"\(esc(title))\" start=\"00:00:00.00000\" end=\"\(end)\">")
        line("          <audioContentIDRef>ACO_1001</audioContentIDRef>")
        for o in objects.indices { line("          <audioContentIDRef>ACO_\(hex4(0x1002 + o))</audioContentIDRef>") }
        line("        </audioProgramme>")
        line("        <audioContent audioContentID=\"ACO_1001\" audioContentName=\"Bed\">")
        line("          <audioObjectIDRef>AO_1001</audioObjectIDRef>")
        line("          <dialogue mixedContentKind=\"0\">2</dialogue>")
        line("        </audioContent>")
        for (o, obj) in objects.enumerated() {
            line("        <audioContent audioContentID=\"ACO_\(hex4(0x1002 + o))\" audioContentName=\"\(esc(obj.name))\">")
            line("          <audioObjectIDRef>AO_\(hex4(0x1002 + o))</audioObjectIDRef>")
            line("          <dialogue mixedContentKind=\"0\">2</dialogue>")
            line("        </audioContent>")
        }
        // Objects.
        line("        <audioObject audioObjectID=\"AO_1001\" audioObjectName=\"Bed 7.1.2\" start=\"00:00:00.00000\" duration=\"\(end)\">")
        line("          <audioPackFormatIDRef>AP_00011001</audioPackFormatIDRef>")
        for c in 0..<ImmersiveChannels.bedCount { line("          <audioTrackUIDRef>\(ids[c].uid)</audioTrackUIDRef>") }
        line("        </audioObject>")
        for (o, obj) in objects.enumerated() {
            line("        <audioObject audioObjectID=\"AO_\(hex4(0x1002 + o))\" audioObjectName=\"\(esc(obj.name))\" start=\"00:00:00.00000\" duration=\"\(end)\">")
            line("          <audioPackFormatIDRef>\(ids[ImmersiveChannels.bedCount + o].pack)</audioPackFormatIDRef>")
            line("          <audioTrackUIDRef>\(ids[ImmersiveChannels.bedCount + o].uid)</audioTrackUIDRef>")
            line("        </audioObject>")
        }
        // Pack formats.
        line("        <audioPackFormat audioPackFormatID=\"AP_00011001\" audioPackFormatName=\"7.1.2\" typeLabel=\"0001\" typeDefinition=\"DirectSpeakers\">")
        for c in 0..<ImmersiveChannels.bedCount { line("          <audioChannelFormatIDRef>AC_0001\(hex4(0x1001 + c))</audioChannelFormatIDRef>") }
        line("        </audioPackFormat>")
        for (o, obj) in objects.enumerated() {
            line("        <audioPackFormat audioPackFormatID=\"AP_0003\(hex4(0x1001 + o))\" audioPackFormatName=\"\(esc(obj.name))\" typeLabel=\"0003\" typeDefinition=\"Objects\">")
            line("          <audioChannelFormatIDRef>AC_0003\(hex4(0x1001 + o))</audioChannelFormatIDRef>")
            line("        </audioPackFormat>")
        }
        // Channel formats: the bed's speakers, then each object's movement.
        for c in 0..<ImmersiveChannels.bedCount {
            let id = "0001\(hex4(0x1001 + c))"
            let dir = ImmersiveChannels.bedDirections[c]
            line("        <audioChannelFormat audioChannelFormatID=\"AC_\(id)\" audioChannelFormatName=\"\(ImmersiveChannels.bedNames[c])\" typeLabel=\"0001\" typeDefinition=\"DirectSpeakers\">")
            if c == ImmersiveChannels.lfe { line("          <frequency typeDefinition=\"lowPass\">120</frequency>") }
            line("          <audioBlockFormat audioBlockFormatID=\"AB_\(id)_00000001\">")
            line("            <speakerLabel>\(ImmersiveChannels.bedLabels[c])</speakerLabel>")
            line("            <position coordinate=\"azimuth\">\(num(dir.azimuth))</position>")
            line("            <position coordinate=\"elevation\">\(num(dir.elevation))</position>")
            line("            <position coordinate=\"distance\">1.000000</position>")
            line("          </audioBlockFormat>")
            line("        </audioChannelFormat>")
        }
        for (o, obj) in objects.enumerated() {
            let id = "0003\(hex4(0x1001 + o))"
            line("        <audioChannelFormat audioChannelFormatID=\"AC_\(id)\" audioChannelFormatName=\"\(esc(obj.name))\" typeLabel=\"0003\" typeDefinition=\"Objects\">")
            let blocks = obj.blocks.isEmpty ? [ADMBlock(start: 0, length: totalFrames, x: 0, y: 1, z: 0, size: 0)] : obj.blocks
            for (b, block) in blocks.enumerated() {
                line("          <audioBlockFormat audioBlockFormatID=\"AB_\(id)_\(hex8(b + 1))\" rtime=\"\(time(block.start, rate: sampleRate))\" duration=\"\(time(block.length, rate: sampleRate))\">")
                line("            <cartesian>1</cartesian>")
                line("            <position coordinate=\"X\">\(num(block.x))</position>")
                line("            <position coordinate=\"Y\">\(num(block.y))</position>")
                line("            <position coordinate=\"Z\">\(num(block.z))</position>")
                line("            <width>\(num(block.size))</width>")
                line("            <depth>\(num(block.size))</depth>")
                line("            <height>\(num(block.size))</height>")
                // The first block places the object; later ones glide from the last position.
                line("            <jumpPosition>\(b == 0 ? 1 : 0)</jumpPosition>")
                line("          </audioBlockFormat>")
            }
            line("        </audioChannelFormat>")
        }
        // Stream and track formats (PCM), one per file track.
        for (i, t) in ids.enumerated() {
            let channel = i < ImmersiveChannels.bedCount ? "AC_0001\(hex4(0x1001 + i))" : "AC_0003\(hex4(0x1001 + i - ImmersiveChannels.bedCount))"
            let stream = "AS_" + channel.dropFirst(3)
            line("        <audioStreamFormat audioStreamFormatID=\"\(stream)\" audioStreamFormatName=\"PCM_\(i + 1)\" formatLabel=\"0001\" formatDefinition=\"PCM\">")
            line("          <audioChannelFormatIDRef>\(channel)</audioChannelFormatIDRef>")
            line("          <audioTrackFormatIDRef>\(t.track)</audioTrackFormatIDRef>")
            line("        </audioStreamFormat>")
            line("        <audioTrackFormat audioTrackFormatID=\"\(t.track)\" audioTrackFormatName=\"PCM_\(i + 1)\" formatLabel=\"0001\" formatDefinition=\"PCM\">")
            line("          <audioStreamFormatIDRef>\(stream)</audioStreamFormatIDRef>")
            line("        </audioTrackFormat>")
        }
        for t in ids {
            line("        <audioTrackUID UID=\"\(t.uid)\" sampleRate=\"\(sampleRate)\" bitDepth=\"24\">")
            line("          <audioTrackFormatIDRef>\(t.track)</audioTrackFormatIDRef>")
            line("          <audioPackFormatIDRef>\(t.pack)</audioPackFormatIDRef>")
            line("        </audioTrackUID>")
        }
        line("      </audioFormatExtended>")
        line("    </format>")
        line("  </coreMetadata>")
        line("</ebuCoreMain>")
        return x
    }
}
