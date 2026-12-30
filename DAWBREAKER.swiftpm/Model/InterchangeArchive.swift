// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if os(Linux)
import CZlib
#else
import zlib
#endif

/// A bounded reader, not a general purpose unzipper. Archive names never become destination
/// paths. The caller writes named media to its own generated URLs and never executes content.
enum InterchangeFailure: LocalizedError {
    case invalid(String), unsupported(String), limit(String), cancelled
    var errorDescription: String? {
        switch self {
        case .invalid(let text), .unsupported(let text), .limit(let text): return text
        case .cancelled: return "Import cancelled."
        }
    }
}

enum InterchangeArchive {
    static let xmlLimit = 32 * 1_048_576
    static let mediaLimit = 512 * 1_048_576
    static let archiveLimit = 2 * 1_024 * 1_048_576
    static let entryLimit = 4096

    static func read(_ url: URL, limit: Int) throws -> Data {
        let v = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize, size > 0 else {
            throw InterchangeFailure.invalid("Invalid or empty source file.")
        }
        guard size <= limit else { throw InterchangeFailure.limit("The selected file exceeds the import size limit.") }
        let d = try Data(contentsOf: url, options: .alwaysMapped)
        guard d.count == size else { throw InterchangeFailure.invalid("Source file changed while reading.") }
        return d
    }

    // gzip member integrity is verified by zlib; ZIP uses raw DEFLATE and its central CRC.
    private static func inflate(_ data: Data, range: Range<Int>, window: Int32, expected: Int?,
                                limit: Int, cancelled: () -> Bool, sink: (Data) throws -> Void) throws {
        guard range.lowerBound >= 0, range.upperBound <= data.count, !range.isEmpty else {
            throw InterchangeFailure.invalid("Truncated compressed file.")
        }
        var stream = z_stream()
        guard inflateInit2_(&stream, window, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw InterchangeFailure.invalid("Unable to initialize decompressor.")
        }
        defer { inflateEnd(&stream) }
        var produced = 0
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            guard let base = input.bindMemory(to: UInt8.self).baseAddress else { throw InterchangeFailure.invalid("Empty archive.") }
            stream.next_in = UnsafeMutablePointer(mutating: base.advanced(by: range.lowerBound))
            stream.avail_in = UInt32(range.count)
            while true {
                if cancelled() { throw InterchangeFailure.cancelled }
                let before = stream.avail_in
                let capacity = buffer.count
                let status = buffer.withUnsafeMutableBufferPointer { dst -> Int32 in
                    stream.next_out = dst.baseAddress
                    stream.avail_out = UInt32(capacity)
                    return zlibInflate(&stream)
                }
                let count = capacity - Int(stream.avail_out)
                guard produced <= limit - count, expected.map({ produced + count <= $0 }) ?? true else {
                    throw InterchangeFailure.limit("Compressed data exceeds its declared or allowed size.")
                }
                produced += count
                if count > 0 { try sink(Data(buffer.prefix(count))) }
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0, expected.map({ $0 == produced }) ?? true else {
                        throw InterchangeFailure.invalid("Compressed member length does not match.")
                    }
                    break
                }
                guard status == Z_OK, count > 0 || stream.avail_in < before else {
                    throw InterchangeFailure.invalid("Invalid or incomplete compressed data.")
                }
            }
        }
    }

    private static func zlibInflate(_ stream: inout z_stream) -> Int32 {
        #if os(Linux)
        return CZlib.inflate(&stream, Z_NO_FLUSH)
        #else
        return zlib.inflate(&stream, Z_NO_FLUSH)
        #endif
    }

    static func gzip(_ data: Data, cancelled: () -> Bool = { false }) throws -> Data {
        var output = Data()
        try inflate(data, range: 0..<data.count, window: 31, expected: nil, limit: xmlLimit,
                    cancelled: cancelled) { output.append($0) }
        return output
    }

    struct Zip {
        struct Entry {
            let name: String
            let method: Int
            let flags: Int
            let crc: UInt32
            let compressed: Int
            let size: Int
            let local: Int
        }

        let data: Data
        private let directoryOffset: Int
        let entries: [String: Entry]

        init(_ bytes: Data) throws {
            data = bytes
            func valid(_ p: Int, _ n: Int) -> Bool { p >= 0 && n >= 0 && p <= bytes.count && n <= bytes.count - p }
            guard bytes.count >= 22, bytes.count <= archiveLimit else { throw InterchangeFailure.invalid("Invalid ZIP size.") }
            let lower = max(0, bytes.count - 65_557)
            var end: Int?
            for p in stride(from: bytes.count - 22, through: lower, by: -1) {
                if bytes.le32(p) == 0x06054b50, p + 22 + bytes.le16(p + 20) == bytes.count { end = p; break }
            }
            guard let e = end, bytes.le16(e + 4) == 0, bytes.le16(e + 6) == 0 else {
                throw InterchangeFailure.unsupported("Multi-part, ZIP64 or invalid ZIP archive.")
            }
            let count = bytes.le16(e + 10), size = Int(bytes.le32(e + 12)), start = Int(bytes.le32(e + 16))
            directoryOffset = start
            guard count == bytes.le16(e + 8), count <= entryLimit, valid(start, size), start + size == e else {
                throw InterchangeFailure.limit("Invalid, ZIP64 or oversized ZIP directory.")
            }
            var found: [String: Entry] = [:], names = Set<String>(), total = 0, p = start
            for _ in 0..<count {
                guard valid(p, 46), p + 46 <= e, bytes.le32(p) == 0x02014b50 else {
                    throw InterchangeFailure.invalid("Invalid ZIP directory member.")
                }
                let flags = bytes.le16(p + 8), method = bytes.le16(p + 10)
                let compressed = Int(bytes.le32(p + 20)), uncompressed = Int(bytes.le32(p + 24))
                let n = bytes.le16(p + 28), extra = bytes.le16(p + 30), comment = bytes.le16(p + 32)
                let local = Int(bytes.le32(p + 42))
                let endEntry = p + 46 + n + extra + comment
                guard endEntry <= e, n > 0, n <= 4096, bytes.le16(p + 34) == 0,
                      flags & 1 == 0, (method == 0 || method == 8),
                      let raw = String(data: bytes.subdata(in: (p + 46)..<(p + 46 + n)), encoding: .utf8) else {
                    throw InterchangeFailure.unsupported("Encrypted or unsupported ZIP member.")
                }
                let directory = raw.hasSuffix("/")
                let name = directory ? String(raw.dropLast()) : raw
                let unixMode = (bytes.le32(p + 38) >> 16) & 0xf000
                guard InputPath.parts(name) != nil, !name.contains(":"), unixMode != 0xa000,
                      names.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                      total <= archiveLimit - uncompressed, uncompressed <= mediaLimit,
                      local < start else {
                    throw InterchangeFailure.invalid("Unsafe, duplicate or oversized ZIP member.")
                }
                total += uncompressed
                if !directory {
                    found[name] = Entry(name: name, method: method, flags: flags, crc: bytes.le32(p + 16),
                                        compressed: compressed, size: uncompressed, local: local)
                }
                p = endEntry
            }
            guard p == e else { throw InterchangeFailure.invalid("ZIP directory size does not match.") }
            entries = found
        }

        func extract(_ name: String, limit: Int, cancelled: () -> Bool = { false },
                     sink: (Data) throws -> Void) throws {
            guard let entry = entries[name], entry.size <= limit else {
                throw InterchangeFailure.limit("Missing or oversized ZIP member.")
            }
            let p = entry.local
            guard p >= 0, p <= directoryOffset - 30, data.le32(p) == 0x04034b50,
                  data.le16(p + 6) == entry.flags, data.le16(p + 8) == entry.method else {
                throw InterchangeFailure.invalid("ZIP member header disagrees with directory.")
            }
            let n = data.le16(p + 26), extra = data.le16(p + 28)
            let start = p + 30 + n + extra
            guard start <= directoryOffset, entry.compressed <= directoryOffset - start,
                  String(data: data.subdata(in: (p + 30)..<(p + 30 + n)), encoding: .utf8) == name else {
                throw InterchangeFailure.invalid("Invalid ZIP member offset or name.")
            }
            let range = start..<(start + entry.compressed)
            var checksum = crc32(0, nil, 0)
            func checked(_ chunk: Data) throws {
                checksum = chunk.withUnsafeBytes { b in crc32(checksum, b.bindMemory(to: UInt8.self).baseAddress, UInt32(b.count)) }
                try sink(chunk)
            }
            if entry.method == 0 {
                guard entry.compressed == entry.size else { throw InterchangeFailure.invalid("Invalid stored ZIP size.") }
                for begin in stride(from: range.lowerBound, to: range.upperBound, by: 64 * 1024) {
                    if cancelled() { throw InterchangeFailure.cancelled }
                    try checked(data.subdata(in: begin..<min(range.upperBound, begin + 64 * 1024)))
                }
            } else {
                try InterchangeArchive.inflate(data, range: range, window: -15, expected: entry.size,
                                               limit: limit, cancelled: cancelled, sink: checked)
            }
            guard UInt32(checksum) == entry.crc else { throw InterchangeFailure.invalid("ZIP member checksum failed.") }
        }

        func member(_ name: String, limit: Int = xmlLimit, cancelled: () -> Bool = { false }) throws -> Data {
            var result = Data()
            try extract(name, limit: limit, cancelled: cancelled) { result.append($0) }
            return result
        }
    }
}

extension Data {
    fileprivate func le16(_ i: Int) -> Int { Int(self[i]) | Int(self[i + 1]) << 8 }
    fileprivate func le32(_ i: Int) -> UInt32 {
        UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
