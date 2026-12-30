// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Independent Swift reader of the public format observations in Evilander/logic2ableton (MIT).
import Foundation

/// Pro Tools' little/big-endian, XOR-obfuscated session block stream. The parser uses
/// source sample positions for audio (never BWF guesses) and the explicit MIDI region
/// placement table. No plugin data, proprietary DSP or media is fetched/executed.
enum ProToolsInterchange {
    private static let tickEpoch: UInt64 = 1_000_000_000_000
    private static let ppq = 960_000.0

    private struct Block {
        var type: Int
        var data: Int // content type starts here
        var end: Int
        var children: [Block] = []
    }

    private struct Reader {
        var bytes: [UInt8]
        var bigEndian: Bool
        var budget: Int
        var blockCount = 0
        var cancelled: () -> Bool

        init(_ raw: Data, cancelled: @escaping () -> Bool) throws {
            if cancelled() { throw InterchangeFailure.cancelled }
            guard raw.count >= 64, raw.count <= InterchangeArchive.xmlLimit,
                  raw[0] == 3, Data(raw[1..<17]) == Data("0010111100101011".utf8), raw[17] <= 1 else {
                throw InterchangeFailure.invalid("Not a recognized Pro Tools session container.")
            }
            bytes = Array(raw); bigEndian = raw[17] != 0; self.cancelled = cancelled
            budget = raw.count * 4
            let scheme = raw[18], seed = Int(raw[19])
            guard scheme == 1 || scheme == 5 else { throw InterchangeFailure.unsupported("Unsupported Pro Tools session encoding.") }
            let multiplier = scheme == 1 ? 53 : 11
            guard let k = (0..<256).first(where: { ($0 * multiplier) & 255 == seed }) else {
                throw InterchangeFailure.invalid("Invalid Pro Tools session encoding.")
            }
            let delta = scheme == 5 ? (256 - k) & 255 : k
            for i in 20..<bytes.count {
                if i & 0xffff == 0, cancelled() { throw InterchangeFailure.cancelled }
                let key = scheme == 1 ? i & 255 : (i >> 12) & 255
                bytes[i] ^= UInt8((key * delta) & 255)
            }
        }
        func contains(_ p: Int, _ n: Int, until end: Int) -> Bool { p >= 0 && n >= 0 && end <= bytes.count && p <= end && n <= end-p }
        func int(_ p: Int, _ size: Int, until end: Int, little: Bool? = nil) throws -> UInt64 {
            guard (0...8).contains(size), contains(p, size, until: end) else { throw InterchangeFailure.invalid("Truncated Pro Tools field.") }
            var result: UInt64 = 0
            for i in 0..<size {
                let shift = (little ?? !bigEndian) ? i * 8 : (size - 1 - i) * 8
                result |= UInt64(bytes[p+i]) << shift
            }
            return result
        }
        func string(_ p: Int, until end: Int) throws -> (text: String, next: Int) {
            let n = Int(try int(p, 4, until: end))
            guard n <= 16_384, contains(p+4, n, until: end) else { throw InterchangeFailure.invalid("Invalid Pro Tools name length.") }
            return (String(decoding: bytes[p+4..<p+4+n], as: UTF8.self), p+4+n)
        }
        func header(_ p: Int, until end: Int) -> Block? {
            guard contains(p, 9, until: end), bytes[p] == 0x5a,
                  let headerType = try? int(p+1, 2, until: end), headerType <= 255,
                  let length = try? int(p+3, 4, until: end), length >= 2,
                  length <= UInt64(end-p-7), let type = try? int(p+7, 2, until: end) else { return nil }
            return Block(type: Int(type), data: p+7, end: p+7+Int(length))
        }
        mutating func tree(from start: Int, until end: Int, depth: Int = 0) throws -> [Block] {
            guard depth <= 64 else { throw InterchangeFailure.limit("Pro Tools block tree is too deep.") }
            var p = start, result: [Block] = []
            while p < end {
                budget -= 1
                guard budget >= 0 else { throw InterchangeFailure.limit("Pro Tools block scan limit exceeded.") }
                if budget & 0x3fff == 0, cancelled() { throw InterchangeFailure.cancelled }
                if var node = header(p, until: end) {
                    blockCount += 1
                    guard blockCount <= 100_000 else { throw InterchangeFailure.limit("Too many Pro Tools blocks.") }
                    node.children = try tree(from: node.data+2, until: node.end, depth: depth+1)
                    result.append(node); p = node.end
                } else { p += 1 }
            }
            return result
        }
        func triple(_ p: Int, until end: Int) throws -> (offset: UInt64, length: UInt64, start: UInt64) {
            guard contains(p, 5, until: end) else { throw InterchangeFailure.invalid("Invalid Pro Tools region descriptor.") }
            let width = bigEndian ? [Int(bytes[p+4] >> 4), Int(bytes[p+3] >> 4), Int(bytes[p+2] >> 4)] :
                [Int(bytes[p+1] >> 4), Int(bytes[p+2] >> 4), Int(bytes[p+3] >> 4)]
            guard width.allSatisfy({ (0...5).contains($0) }) else { throw InterchangeFailure.invalid("Unsupported Pro Tools region width.") }
            var result: [UInt64] = [], cursor = p+5
            for n in width {
                result.append(try int(cursor,n,until:end,little:true)); cursor += n
            }
            return (result[0],result[1],result[2])
        }
    }
    private struct AudioSource { var name: String; var frames: UInt64? }
    private struct AudioRegion { var name: String; var offset: UInt64; var duration: UInt64; var source: Int? }

    static func parse(_ data: Data, name: String, cancelled: @escaping () -> Bool = { false }) throws -> InterchangeProject {
        var reader = try Reader(data, cancelled: cancelled)
        // Modern header block types carry the exact format revision. Do not try guessed
        // offsets if the header is not recognized.
        guard let versionBlock = reader.header(0x1f, until: reader.bytes.count) else {
            throw InterchangeFailure.unsupported("Unrecognized Pro Tools version header.")
        }
        let version: Int
        switch versionBlock.type {
        case 0x2067:
            version = Int(try reader.int(versionBlock.data+20,4,until:versionBlock.end))+2
        case 0x0003:
            let label = try reader.string(versionBlock.data+3,until:versionBlock.end)
            version = Int(try reader.int(label.next+4,4,until:versionBlock.end))
        default: throw InterchangeFailure.unsupported("Unrecognized Pro Tools version header.")
        }
        guard (8...12).contains(version) else { throw InterchangeFailure.unsupported("Pro Tools format revision \(version) is not yet supported.") }
        let tree = try reader.tree(from:20,until:reader.bytes.count)
        guard let rateBlock = tree.first(where: { $0.type == 0x1028 }) else { throw InterchangeFailure.invalid("Pro Tools sample rate is missing.") }
        let rate = Double(try reader.int(rateBlock.data+4,4,until:rateBlock.end))
        guard (8_000...384_000).contains(rate) else { throw InterchangeFailure.invalid("Unrecognized Pro Tools sample rate.") }
        var song = InterchangeProject(format:"Pro Tools (partial, format \(version))",name:name)
        song.warn("tempo and meter map unavailable; audio sample timing retained at 120 BPM, MIDI beats retained")
        song.warn("original mixer, plugins, fades, Elastic Audio and automation not restored")
        let beatPerSample = song.bpm / (60 * rate)
        var sources: [AudioSource] = []
        let audioCode: Set<String> = ["WAVE","EVAW","AIFF","FFIA","fFXM","MXFf"]
        for container in tree where container.type == 0x1004 {
            let declared = Int(try reader.int(container.data+2,4,until:container.end))
            guard declared <= 4096 else { throw InterchangeFailure.limit("Too many Pro Tools audio sources.") }
            var files: [AudioSource] = []
            for list in container.children where list.type == 0x103a {
                var p = list.data+11
                while p < list.end && files.count < declared {
                    let (name,next) = try reader.string(p,until:list.end)
                    guard reader.contains(next,9,until:list.end) else { throw InterchangeFailure.invalid("Truncated Pro Tools audio table.") }
                    let kind = String(decoding:reader.bytes[next..<next+4],as:UTF8.self)
                    let leaf = (name.replacingOccurrences(of:"\\",with:"/") as NSString).lastPathComponent
                    p = next+9
                    if name.contains(".grp") || ["Audio Files","Fade Files"].contains(name) { continue }
                    if audioCode.contains(kind) || (version >= 10 && reader.bytes[next] == 0 && InputPath.mediaLeaf(leaf)) {
                        files.append(AudioSource(name:name,frames:nil))
                    } else { song.warn("unknown Pro Tools audio file type") }
                }
            }
            guard files.count == declared else { throw InterchangeFailure.unsupported("Audio source table could not be decoded without guessing its indices.") }
            let lengths = try container.children.filter { $0.type == 0x1003 }.flatMap { $0.children }.filter { $0.type == 0x1001 }.map {
                try reader.int($0.data+8,8,until:$0.end)
            }
            if lengths.count == files.count { for i in files.indices { files[i].frames = lengths[i] } }
            sources += files
            guard sources.count <= 4096 else { throw InterchangeFailure.limit("Too many Pro Tools audio sources.") }
        }
        var regions: [AudioRegion] = []
        let regionList = version >= 10 ? 0x262a : 0x100b
        let regionEntry = version >= 10 ? 0x2629 : 0x1008
        for parent in tree where parent.type == regionList {
            for node in parent.children where node.type == regionEntry {
                let (regionName,next) = try reader.string(node.data+11,until:node.end)
                let triple = try reader.triple(next,until:node.end)
                let index: Int?
                if let child = node.children.first, let v = try? reader.int(child.end,4,until:node.end) { index = Int(v) }
                else { index = nil }
                regions.append(AudioRegion(name:regionName,offset:triple.offset,duration:triple.length,source:index))
                guard regions.count <= 30_000 else { throw InterchangeFailure.limit("Too many Pro Tools clip definitions.") }
            }
        }
        var clipCount = 0
        for parent in tree where parent.type == 0x1054 {
            for node in parent.children where node.type == 0x1052 {
                let laneName = try reader.string(node.data+2,until:node.end).text
                var lane = InterchangeProject.Lane(id:"audio-\(song.lanes.count)",name:InterchangeProject.label(laneName,fallback:"Audio"),kind:.audio)
                for entry in node.children where entry.type == 0x1050 {
                    guard reader.contains(entry.data+46,1,until:entry.end) else { throw InterchangeFailure.invalid("Truncated Pro Tools placement wrapper.") }
                    if reader.bytes[entry.data+46] == 1 { song.warn("crossfade render omitted"); continue }
                    for place in entry.children where place.type == 0x104f {
                        let index = Int(try reader.int(place.data+4,4,until:place.end))
                        let start = try reader.int(place.data+9,4,until:place.end)
                        guard regions.indices.contains(index), let source = regions[index].source, sources.indices.contains(source) else {
                            song.warn("unresolved Pro Tools region placement"); continue
                        }
                        let region = regions[index], file = sources[source]
                        guard region.duration > 0 else { song.warn("empty Pro Tools audio clip"); continue }
                        var clip = InterchangeProject.Clip(name:InterchangeProject.label(region.name,fallback:file.name),
                            beat:Double(start)*beatPerSample,duration:Double(region.duration)*beatPerSample,offset:Double(region.offset)/rate)
                        clip.media = file.name; clip.fileRate=rate
                        clip.fileSeconds=file.frames.map { Double($0)/rate }
                        lane.clips.append(clip)
                        clipCount += 1
                        guard clipCount <= 30_000 else { throw InterchangeFailure.limit("Too many Pro Tools placements.") }
                    }
                }
                if !lane.clips.isEmpty { song.lanes.append(lane) }
            }
        }
        // Interleaved stereo files can have duplicate L/R lanes. Only merge when the lane
        // name and every placement match in file, time, offset and duration, and paired
        // region names explicitly distinguish L/R. Otherwise preserve two distinct lanes.
        var stereo: [InterchangeProject.Lane] = []
        for lane in song.lanes {
            if let last = stereo.last, last.name == lane.name, last.clips.count == lane.clips.count,
               zip(last.clips,lane.clips).allSatisfy({ a,b in
                    a.name.hasSuffix(".L") && b.name.hasSuffix(".R") &&
                    a.name.dropLast(2) == b.name.dropLast(2) && a.media == b.media &&
                    a.beat == b.beat && a.offset == b.offset && a.duration == b.duration
               }) {
                for i in stereo[stereo.count-1].clips.indices {
                    stereo[stereo.count-1].clips[i].name = String(stereo[stereo.count-1].clips[i].name.dropLast(2))
                    stereo[stereo.count-1].clips[i].fileChannels = 2
                }
                song.warn("matching interleaved stereo lanes merged")
            } else { stereo.append(lane) }
        }
        song.lanes = stereo
        // MIDI events have their own clock and do not depend on the assumed audio BPM.
        var chunks: [[InterchangeProject.Note]] = [], rawNotes = 0
        let marker = Array("MdNLB".utf8)
        for node in tree where node.type == 0x2000 {
            var p = node.data+2
            while p+15 <= node.end {
                if cancelled() { throw InterchangeFailure.cancelled }
                guard reader.bytes[p..<p+5].elementsEqual(marker) else { p += 1; continue }
                let count = Int(try reader.int(p+11,4,until:node.end))
                p += 15
                guard count <= (node.end-p)/35, rawNotes <= 250_000-count else { throw InterchangeFailure.limit("Invalid or excessive Pro Tools MIDI event count.") }
                rawNotes += count
                let zero = count > 0 ? try reader.int(p,5,until:node.end) : 0
                var notes: [InterchangeProject.Note] = []
                for _ in 0..<count {
                    let pos = try reader.int(p,5,until:node.end), len = try reader.int(p+9,5,until:node.end)
                    let key = Int(reader.bytes[p+8]), vel = Int(reader.bytes[p+17])
                    if pos >= zero, len > 0, key <= 127, (1...127).contains(vel) {
                        notes.append(.init(pitch:key,beat:Double(pos-zero)/ppq,duration:Double(len)/ppq,velocity:vel))
                    } else { song.warn("non-note or invalid Pro Tools MIDI event skipped") }
                    p += 35
                }
                chunks.append(notes)
                guard chunks.count <= 30_000 else { throw InterchangeFailure.limit("Too many Pro Tools MIDI chunks.") }
            }
        }
        var midiRegions: [[InterchangeProject.Note]?] = []
        for parent in tree where parent.type == (version >= 10 ? 0x2634 : 0x2002) {
            for node in parent.children where node.type == (version >= 10 ? 0x2633 : 0x2001) {
                for entry in node.children where entry.type == 0x1007 || entry.type == 0x2628 {
                    let index = Int(try reader.int(entry.end,4,until:node.end))
                    midiRegions.append(chunks.indices.contains(index) ? chunks[index] : nil)
                    guard midiRegions.count <= 30_000 else { throw InterchangeFailure.limit("Too many Pro Tools MIDI definitions.") }
                }
            }
        }
        var midiNames: [String] = []
        for node in tree where node.type == 0x2519 {
            for child in node.children where child.type == 0x251a {
                midiNames.append(try reader.string(child.data+4,until:child.end).text)
            }
        }
        var expanded = 0
        for parent in tree where parent.type == 0x1058 {
            for (i,node) in parent.children.filter({ $0.type == 0x1057 }).enumerated() {
                let trackName = InterchangeProject.label(midiNames.indices.contains(i) ? midiNames[i] : nil,fallback:"MIDI \(i+1)")
                var lane = InterchangeProject.Lane(id:"midi-\(song.lanes.count)",name:trackName,kind:.midi)
                for entry in node.children where entry.type == 0x1056 {
                    for place in entry.children where place.type == 0x104f {
                        let index = Int(try reader.int(place.data+4,4,until:place.end))
                        let raw = try reader.int(place.data+9,5,until:place.end)
                        guard raw >= tickEpoch, midiRegions.indices.contains(index), let notes = midiRegions[index],
                              !notes.isEmpty else { song.warn("unresolved or negative MIDI placement omitted"); continue }
                        expanded += notes.count; clipCount += 1
                        guard expanded <= 250_000, clipCount <= 30_000 else { throw InterchangeFailure.limit("Expanded Pro Tools MIDI exceeds import budget.") }
                        let duration = notes.map { $0.beat+$0.duration }.max() ?? 0
                        var clip = InterchangeProject.Clip(name:"MIDI \(index+1)",beat:Double(raw-tickEpoch)/ppq,duration:duration)
                        clip.notes = notes
                        lane.clips.append(clip)
                    }
                }
                if !lane.clips.isEmpty { song.lanes.append(lane) }
            }
        }
        if expanded > 0 { song.warn("original MIDI instruments unavailable; clip lengths inferred from valid note ends") }
        try song.validate()
        return song
    }
}
