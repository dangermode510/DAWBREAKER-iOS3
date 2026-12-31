// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Independent bounded reader of little-endian Compound File Binary (MS-CFB) AAF audio
/// edits. Object IDs, property IDs and index layouts follow AAF Object Specification and
/// the publicly documented AAF structured-storage model verified with synthetic pyaaf2
/// fixtures. No foreign code, codec, locator URL or executable metadata is loaded.
enum AAFInterchange {
    private struct Bytes {
        let b: [UInt8]
        var count: Int { b.count }
        func u16(_ p: Int) -> UInt16 { UInt16(b[p]) | UInt16(b[p+1]) << 8 }
        func u32(_ p: Int) -> UInt32 { UInt32(u16(p)) | UInt32(u16(p+2)) << 16 }
        func u64(_ p: Int) -> UInt64 { UInt64(u32(p)) | UInt64(u32(p+4)) << 32 }
        func i64(_ p: Int) -> Int64 { Int64(bitPattern: u64(p)) }
        func slice(_ p: Int, _ n: Int) -> [UInt8] { Array(b[p..<p+n]) }
        func text(_ p: Int, _ n: Int) -> String? {
            guard n >= 2, n & 1 == 0, u16(p+n-2) == 0,
                  let s = String(bytes: b[p..<p+n-2], encoding: .utf16LittleEndian),
                  !s.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            return s
        }
        var rawSound: Bool {
            let id = slice(5,16)
            return id == [2,2,3,1,0,2,0,0,6,0x0e,0x2b,0x34,4,1,1,1] ||
                id == [0xe1,0xeb,0xe1,0x78,0xef,0x6c,0xd2,0x11,0x80,0x7d,0,0x60,8,0x14,0x3e,0x6f]
        }
    }
    private static let noSector = UInt32.max
    private static let endOfChain = UInt32.max - 1
    private static let free = UInt32.max
    private static let fatSector = UInt32.max - 2
    private static let difatSector = UInt32.max - 3
    private static func invalid(_ message: String) -> InterchangeFailure { .invalid("AAF: " + message) }
    private static func unsupported(_ message: String) -> InterchangeFailure { .unsupported("AAF: " + message) }

    /// Directory and FAT access only: no filesystem path construction from CFB entries.
    private final class Container {
        struct Entry {
            let name: String
            let type: UInt8
            let classID: [UInt8]
            let left: UInt32
            let right: UInt32
            let child: UInt32
            let start: UInt32
            let size: Int
            func isClass(_ kind: UInt8) -> Bool {
                classID == [1,1,1,0x0d,1,1,0,kind,6,0x0e,0x2b,0x34,2,6,1,1]
            }
        }
        private let data: Bytes
        private let sectorSize: Int
        private let sectorCount: Int
        private let fat: [UInt32]
        private let cancelled: () -> Bool
        private var miniFAT: [UInt32] = []
        private var miniData = Bytes(b: [])
        private var occupied: [UInt32:Int] = [:]
        private var miniOccupied: [UInt32:Int] = [:]
        private var childrenCache: [Int:[String:Int]] = [:]
        private var childOwners: [Int:Int] = [:]
        private(set) var entries: [Entry] = []

        init(_ raw: Data, cancelled: @escaping () -> Bool) throws {
            if cancelled() { throw InterchangeFailure.cancelled }
            guard raw.count >= 512, raw.count <= InterchangeArchive.xmlLimit else { throw invalid("container exceeds metadata/essence limit or is truncated") }
            let bytes = Bytes(b: Array(raw))
            guard bytes.slice(0,8) == [0xd0,0xcf,0x11,0xe0,0xa1,0xb1,0x1a,0xe1],
                  bytes.u16(28) == 0xfffe, bytes.u16(32) == 6, bytes.u32(56) == 4096 else {
                throw unsupported("only little-endian MS-CFB structured storage is supported")
            }
            let version = bytes.u16(26), shift = bytes.u16(30)
            guard (version == 3 && shift == 9) || (version == 4 && shift == 12) else { throw unsupported("unknown CFB sector geometry") }
            let sectorSize = 1 << Int(shift)
            guard raw.count >= sectorSize * 2, raw.count % sectorSize == 0 else { throw invalid("invalid sector geometry") }
            let sectorCount = raw.count / sectorSize - 1
            let fatCount = Int(bytes.u32(44)), difatCount = Int(bytes.u32(72))
            let difatCapacity = sectorSize/4-1
            let neededDIFAT = (max(0,fatCount-109)+difatCapacity-1)/difatCapacity
            guard fatCount > 0, fatCount <= min(sectorCount,1024), difatCount == neededDIFAT else {
                throw invalid("invalid FAT/DIFAT count")
            }
            var fatIDs: [UInt32] = [], difatIDs: [UInt32] = []
            for i in 0..<109 {
                let id = bytes.u32(76+4*i)
                if id != Self.freeID {
                    guard fatIDs.count < fatCount else { throw invalid("surplus FAT sector references") }
                    fatIDs.append(id)
                }
            }
            var next = bytes.u32(68)
            var seen = Set<UInt32>()
            for _ in 0..<difatCount {
                if cancelled() { throw InterchangeFailure.cancelled }
                guard Int(next) < sectorCount, seen.insert(next).inserted else { throw invalid("invalid DIFAT chain") }
                difatIDs.append(next)
                let base = (Int(next)+1)*sectorSize
                for i in 0..<(sectorSize/4-1) {
                    let id = bytes.u32(base+4*i)
                    if id != Self.freeID {
                    guard fatIDs.count < fatCount else { throw invalid("surplus FAT sector references") }
                    fatIDs.append(id)
                }
                }
                next = bytes.u32(base+sectorSize-4)
            }
            guard next == endOfChain || (difatCount == 0 && next == free),
                  fatIDs.count == fatCount, fatIDs.allSatisfy({ Int($0) < sectorCount }),
                  Set(fatIDs).count == fatIDs.count, Set(fatIDs).isDisjoint(with: difatIDs),
                  fatCount * (sectorSize/4) >= sectorCount else { throw invalid("FAT ids are malformed") }
            var table: [UInt32] = []
            table.reserveCapacity(sectorCount)
            for id in fatIDs {
                if cancelled() { throw InterchangeFailure.cancelled }
                let base = (Int(id)+1)*sectorSize
                for i in 0..<(sectorSize/4) where table.count < sectorCount { table.append(bytes.u32(base+4*i)) }
            }
            guard fatIDs.allSatisfy({ table[Int($0)] == fatSector }),
                  difatIDs.allSatisfy({ table[Int($0)] == difatSector }) else { throw invalid("invalid FAT allocation markers") }
            self.data = bytes; self.sectorSize = sectorSize; self.sectorCount = sectorCount
            self.fat = table; self.cancelled = cancelled
            for id in fatIDs + difatIDs { occupied[id] = -1 }
            let directoryCount = Int(bytes.u32(40))
            guard version != 3 || directoryCount == 0,
                  version != 4 || (directoryCount > 0 && directoryCount <= sectorCount) else { throw invalid("invalid directory sector count") }
            let directory = try regular(start: bytes.u32(48),
                expected: version == 4 ? directoryCount*sectorSize : nil, owner: -2, limit: 8*1_048_576)
            guard directory.count % 128 == 0, !directory.b.isEmpty else { throw invalid("directory length is malformed") }
            for p in stride(from: 0, to: directory.count, by: 128) {
                if cancelled() { throw InterchangeFailure.cancelled }
                let type = directory.b[p+66]
                if type == 0 {
                    entries.append(Entry(name: "", type: 0, classID: [], left: noSector, right: noSector, child: noSector, start: endOfChain, size: 0))
                    continue
                }
                let nameLength = Int(directory.u16(p+64))
                let size = directory.u64(p+120)
                guard [UInt8(1),2,5].contains(type), (2...64).contains(nameLength),
                      let name = directory.text(p,nameLength), !name.isEmpty,
                      !name.contains("/"), !name.contains("\\"), size <= UInt64(raw.count),
                      (version != 3 || size <= UInt64(UInt32.max)),
                      (type != 5 || p == 0) else { throw invalid("malformed directory entry") }
                entries.append(Entry(name: name, type: type, classID: directory.slice(p+80,16),
                    left: directory.u32(p+68), right: directory.u32(p+72), child: directory.u32(p+76),
                    start: directory.u32(p+116), size: Int(size)))
            }
            guard entries.first?.type == 5 else { throw invalid("root storage missing") }
            let miniCount = Int(bytes.u32(64))
            guard miniCount <= sectorCount else { throw invalid("mini FAT exceeds file size") }
            let mini = try regular(start: bytes.u32(60), expected: miniCount*sectorSize, owner: -3, limit: 8*1_048_576)
            miniFAT = stride(from: 0, to: mini.count, by: 4).map { mini.u32($0) }
            let root = entries[0]
            miniData = try regular(start: root.start, expected: root.size, owner: -4, limit: InterchangeArchive.xmlLimit)
        }
        private static let freeID = UInt32.max

        private static func chain(start: UInt32, table: [UInt32], count: Int?, limit: Int, owner: Int,
                           already: inout [UInt32:Int], cancelled: () -> Bool) throws -> [UInt32] {
            var out: [UInt32] = [], next = start
            var seen = Set<UInt32>()
            if count == 0 {
                guard next == endOfChain || next == free else { throw invalid("unallocated stream has a chain") }
                return out
            }
            while next != endOfChain {
                if cancelled() { throw InterchangeFailure.cancelled }
                guard Int(next) < table.count, out.count < limit, seen.insert(next).inserted,
                      already[next].map({ $0 == owner }) ?? true else { throw invalid("invalid, overlapping or cyclic sector chain") }
                out.append(next); already[next] = owner
                next = table[Int(next)]
            }
            guard count.map({ $0 == out.count }) ?? true else { throw invalid("sector chain size mismatch") }
            return out
        }
        private func regular(start: UInt32, expected: Int?, owner: Int, limit: Int) throws -> Bytes {
            guard expected.map({ $0 >= 0 && $0 <= limit }) ?? true else { throw InterchangeFailure.limit("AAF stream exceeds import limit") }
            let count = expected.map { ($0+sectorSize-1)/sectorSize }
            let ids = try Self.chain(start: start, table: fat, count: count, limit: min(sectorCount,(limit+sectorSize-1)/sectorSize),
                                     owner: owner, already: &occupied, cancelled: cancelled)
            let size = expected ?? ids.count*sectorSize
            guard size <= limit else { throw InterchangeFailure.limit("AAF stream exceeds import limit") }
            var out: [UInt8] = []
            out.reserveCapacity(size)
            for id in ids {
                let base = (Int(id)+1)*sectorSize
                let n = min(sectorSize,size-out.count)
                out.append(contentsOf: data.b[base..<base+n])
            }
            return Bytes(b: out)
        }
        func read(_ id: Int, limit: Int = 4*1_048_576) throws -> Bytes {
            guard entries.indices.contains(id), entries[id].type == 2 else { throw invalid("not a stream") }
            let entry = entries[id]
            guard entry.size <= limit else { throw InterchangeFailure.limit("AAF property/index stream exceeds limit") }
            if entry.size >= 4096 { return try regular(start: entry.start, expected: entry.size, owner: id, limit: limit) }
            let count = (entry.size+63)/64
            let ids = try Self.chain(start: entry.start, table: miniFAT, count: count,
                                     limit: count, owner: id, already: &miniOccupied, cancelled: cancelled)
            var out: [UInt8] = []; out.reserveCapacity(entry.size)
            for sid in ids {
                let p = Int(sid)*64, n = min(64,entry.size-out.count)
                guard p <= miniData.count-n else { throw invalid("mini-sector lies outside root stream") }
                out.append(contentsOf: miniData.b[p..<p+n])
            }
            return Bytes(b: out)
        }
        func children(_ parent: Int) throws -> [String:Int] {
            if let known = childrenCache[parent] { return known }
            guard entries.indices.contains(parent), [UInt8(1),5].contains(entries[parent].type) else { throw invalid("not an object storage") }
            var pending = [entries[parent].child], seen = Set<UInt32>(), names: [String:Int] = [:]
            while let id = pending.popLast() {
                if id == noSector { continue }
                if cancelled() { throw InterchangeFailure.cancelled }
                let i = Int(id)
                guard i > 0, i != parent, entries.indices.contains(i), seen.insert(id).inserted,
                      entries[i].type != 0, entries[i].type != 5,
                      childOwners[i].map({ $0 == parent }) ?? true,
                      names[entries[i].name.lowercased()] == nil else { throw invalid("invalid object sibling tree") }
                childOwners[i] = parent
                names[entries[i].name.lowercased()] = i
                pending += [entries[i].left, entries[i].right]
            }
            childrenCache[parent] = names
            return names
        }
        func child(_ parent: Int, _ name: String) throws -> Int {
            guard let id = try children(parent)[name.lowercased()] else { throw invalid("missing object storage/stream") }
            return id
        }
    }

    private struct Property {
        let format: UInt16
        let raw: Bytes
    }
    private final class Reader {
        let cfb: Container
        let cancelled: () -> Bool
        var properties: [Int:[UInt16:Property]] = [:]
        var mobs: [[UInt8]:Int] = [:]
        var essence: [[UInt8]:Int] = [:]
        var slotCache: [Int:[UInt32:Int]] = [:]
        var mediaCache: [Int:Media] = [:]
        var externalIDs: [String:String] = [:]
        var embedded: [String:Data] = [:]
        var embeddedBytes = 0
        init(_ data: Data, cancelled: @escaping () -> Bool) throws {
            cfb = try Container(data, cancelled: cancelled); self.cancelled = cancelled
        }
        func props(_ id: Int) throws -> [UInt16:Property] {
            if let known = properties[id] { return known }
            let stream = try cfb.read(cfb.child(id, "properties"))
            guard stream.count >= 4, stream.b[0] == 0x4c, stream.b[1] == 0x20 else { throw unsupported("unsupported property encoding") }
            let n = Int(stream.u16(2))
            guard n <= 1024, n*6 <= stream.count-4 else { throw invalid("truncated property table") }
            var p = 4+n*6, out: [UInt16:Property] = [:]
            for q in stride(from: 4, to: p, by: 6) {
                let pid = stream.u16(q), form = stream.u16(q+2), size = Int(stream.u16(q+4))
                guard size <= stream.count-p, out[pid] == nil else { throw invalid("duplicate/truncated property") }
                out[pid] = Property(format: form, raw: Bytes(b: stream.slice(p,size))); p += size
            }
            guard p == stream.count else { throw invalid("trailing property bytes") }
            properties[id] = out; return out
        }
        func property(_ obj: Int, _ pid: UInt16, format: UInt16 = 0x82, size: Int? = nil) throws -> Bytes {
            guard let p = try props(obj)[pid], p.format == format,
                  size.map({ $0 == p.raw.count }) ?? true else { throw invalid("missing or malformed object property") }
            return p.raw
        }
        func label(_ obj: Int, _ pid: UInt16, fallback: String) throws -> String {
            guard let p = try props(obj)[pid] else { return fallback }
            guard p.format == 0x82, let s = p.raw.text(0,p.raw.count), s.utf8.count <= 1024 else { throw invalid("invalid name") }
            return InterchangeProject.label(s, fallback: fallback)
        }
        func single(_ obj: Int, _ pid: UInt16) throws -> Int {
            let p = try property(obj,pid,format:0x22)
            guard let name = p.text(0,p.count) else { throw invalid("malformed strong reference") }
            let result = try cfb.child(obj,name)
            guard cfb.entries[result].type == 1 else { throw invalid("strong reference is not an object") }
            return result
        }
        func vector(_ obj: Int, _ pid: UInt16, maximum: Int = 30_000) throws -> [Int] {
            let p = try property(obj,pid,format:0x32)
            guard let name = p.text(0,p.count) else { throw invalid("malformed vector reference") }
            let index = try cfb.read(cfb.child(obj,name+" index"))
            guard index.count >= 12 else { throw invalid("truncated vector index") }
            let n = Int(index.u32(0))
            guard n <= maximum, index.count == 12+4*n else { throw invalid("vector index size mismatch") }
            var result: [Int] = [], seen = Set<Int>()
            for i in 0..<n {
                let id = try cfb.child(obj,name+"{"+String(index.u32(12+i*4),radix:16)+"}")
                guard cfb.entries[id].type == 1, seen.insert(id).inserted else { throw invalid("invalid vector member") }
                result.append(id)
            }
            return result
        }
        func mobSet(_ obj: Int, _ pid: UInt16, keyPID: UInt16) throws -> [[UInt8]:Int] {
            let p = try property(obj,pid,format:0x3a)
            guard let name = p.text(0,p.count) else { throw invalid("malformed object set reference") }
            let index = try cfb.read(cfb.child(obj,name+" index"))
            guard index.count >= 15, index.u16(12) == keyPID, index.b[14] == 32 else { throw invalid("invalid UMID set index") }
            let n = Int(index.u32(0))
            guard n <= 4096, index.count == 15+40*n else { throw invalid("UMID index size mismatch") }
            var result: [[UInt8]:Int] = [:], seen = Set<Int>()
            for i in 0..<n {
                let q = 15+40*i, key = index.slice(q+8,32)
                let id = try cfb.child(obj,name+"{"+String(index.u32(q),radix:16)+"}")
                guard cfb.entries[id].type == 1, index.u32(q+4) == 1,
                      result[key] == nil, seen.insert(id).inserted,
                      try property(id,keyPID,size:32).b == key else { throw invalid("inconsistent UMID set") }
                result[key] = id
            }
            return result
        }
        func slots(_ mob: Int) throws -> [UInt32:Int] {
            if let cached = slotCache[mob] { return cached }
            var result: [UInt32:Int] = [:]
            for slot in try vector(mob,0x4403,maximum:256) {
                let id = try property(slot,0x4801,size:4).u32(0)
                guard result[id] == nil else { throw invalid("duplicate slot ID") }
                result[id] = slot
            }
            slotCache[mob] = result; return result
        }
        func rate(_ obj: Int, _ pid: UInt16) throws -> Double {
            let p = try property(obj,pid,size:8)
            let num = Int32(bitPattern:p.u32(0)), den = Int32(bitPattern:p.u32(4))
            guard num > 0, den > 0 else { throw invalid("invalid edit rate") }
            let r = Double(num)/Double(den)
            guard (1...768_000).contains(r) else { throw unsupported("edit rate outside supported range") }
            return r
        }
        func length(_ obj: Int, pid: UInt16 = 0x0202) throws -> Int64 {
            let n = try property(obj,pid,size:8).i64(0)
            guard n >= 0, n <= 1_000_000_000_000 else { throw invalid("invalid object length or origin") }
            return n
        }
        func isSound(_ obj: Int) throws -> Bool {
            let p = try property(obj,0x0201,format:2,size:21)
            // DataDef_Sound and legacy Sound AUID. Weak ref carries the actual AUID.
            return p.rawSound
        }
        func classIs(_ obj: Int, _ cls: UInt8) -> Bool { cfb.entries[obj].isClass(cls) }
        struct Media {
            let reference: String
            let rate: Double
            let frames: UInt64
            let channels: Int
        }
        func media(_ mob: Int, slot: Int, id: [UInt8]) throws -> Media {
            if let cached = mediaCache[mob] { return cached }
            let d = try single(mob,0x4701)
            // Single mono/stereo PCM file descriptor. No compressed or multiple descriptors.
            guard classIs(d,0x48), try props(d)[0x3d06] == nil else { throw unsupported("non-PCM or compressed source descriptor") }
            let sampling = try rate(d,0x3d03), fileRate = try rate(d,0x3001)
            let channels = Int(try property(d,0x3d07,size:4).u32(0))
            let bits = Int(try property(d,0x3d01,size:4).u32(0))
            let block = Int(try property(d,0x3d0a,size:2).u16(0))
            let frames = try length(d,pid:0x3002)
            guard channels == 1 || channels == 2, [16,24,32].contains(bits),
                  block == channels*bits/8, sampling == fileRate,
                  sampling.rounded() == sampling, frames > 0 else { throw unsupported("PCM sample layout is not supported") }
            if let linked = try props(d)[0x3006] {
                guard linked.format == 0x82, linked.raw.count == 4,
                      linked.raw.u32(0) == (try property(slot,0x4801,size:4).u32(0)) else { throw unsupported("descriptor references a different slot") }
            }
            let name: String
            if let e = essence[id] {
                guard classIs(e,0x23), bits == 16 || bits == 24,
                      try props(d)[0x3004] == nil, try props(d)[0x3005] == nil else { throw unsupported("embedded PCM must be 16/24-bit integer audio") }
                let p = try property(e,0x2702,format:0x42)
                guard p.count >= 3, p.b[0] == 0x55, let streamName = p.text(1,p.count-1),
                      frames * Int64(block) <= Int64(InterchangeArchive.xmlLimit - 44) else { throw unsupported("invalid or oversized embedded PCM stream") }
                let stream = try cfb.read(cfb.child(e,streamName),limit: InterchangeArchive.xmlLimit)
                guard stream.count == Int(frames)*block else { throw invalid("embedded PCM length differs from descriptor") }
                let wav = try AAFInterchange.wave(pcm:stream.b, rate:UInt32(sampling),channels:channels,bits:bits)
                guard wav.count <= InterchangeArchive.xmlLimit-embeddedBytes else { throw InterchangeFailure.limit("AAF embedded audio exceeds total import limit") }
                name = "AAF-" + id.map { String(format:"%02x",$0) }.joined() + ".wav"
                embedded[name] = wav; embeddedBytes += wav.count
            } else {
                guard try props(d)[0x2f01] != nil else { throw unsupported("external PCM source has no resolvable locator") }
                var references: [String:Set<String>] = [:]
                for locator in try vector(d,0x2f01,maximum:64) where classIs(locator,0x32) {
                    let p = try property(locator,0x4001)
                    if let s = p.text(0,p.count), let leaf = AAFInterchange.localLeaf(s) {
                        references[leaf, default: []].insert(s)
                    }
                }
                guard references.count == 1, let (leaf, identities) = references.first,
                      identities.count == 1, let identity = identities.first else {
                    throw unsupported("external PCM source locator is missing or ambiguous")
                }
                let folded = leaf.precomposedStringWithCanonicalMapping.lowercased()
                guard externalIDs[folded].map({ $0 == identity }) ?? true else {
                    throw invalid("distinct external AAF sources share a media filename; collect them under unique names")
                }
                externalIDs[folded] = identity
                name = leaf
            }
            let m = Media(reference:name,rate:sampling,frames:UInt64(frames),channels:channels)
            mediaCache[mob] = m; return m
        }
        /// StartTime uses the referenced slot's edit units, not the current composition's.
        /// Restrict to simple explicit SourceClip chains with zero origins and no channel mapping.
        func resolve(_ clip: Int, rate currentRate: Double, seconds: Double, duration: Double,
                     visited: Set<Int> = []) throws -> (Media, UInt64, UInt64, String) {
            guard classIs(clip,0x11), try isSound(clip), visited.count < 16, !visited.contains(clip),
                  try props(clip)[0x1103] == nil, try props(clip)[0x1104] == nil else { throw unsupported("unsupported/cyclic source clip chain or channel mapping") }
            let clipLength = Double(try length(clip))/currentRate
            guard seconds >= 0, duration > 0, seconds+duration <= clipLength+1e-8 else { throw invalid("clip range exceeds source segment") }
            let id = try property(clip,0x1101,size:32).b
            let slotID = try property(clip,0x1102,size:4).u32(0)
            guard let mob = mobs[id], let slot = try slots(mob)[slotID],
                  classIs(slot,0x3b), try length(slot,pid:0x4b02) == 0 else { throw unsupported("source mob or zero-origin timeline slot not found") }
            let sourceRate = try rate(slot,0x4b01)
            let start = try length(clip,pid:0x1201)
            let sourceOffset = Double(start)/sourceRate + seconds
            let seg = try single(slot,0x4803)
            let segLength = Double(try length(seg))/sourceRate
            guard try isSound(seg), sourceOffset+duration <= segLength+1e-8 else { throw invalid("source trim exceeds slot") }
            if classIs(mob,0x37) {
                // The supported FileDescriptor's terminal SourceClip refers to the original
                // source (nil UMID). Never substitute a physical tape/timecode chain.
                guard classIs(seg,0x11), try property(seg,0x1101,size:32).b.allSatisfy({ $0 == 0 }),
                      try length(seg,pid:0x1201) == 0, try slots(mob).count == 1 else { throw unsupported("non-terminal or multichannel source-mob layout") }
                let m = try media(mob,slot:slot,id:id)
                let startFrame = try AAFInterchange.sampleFrame(sourceOffset*m.rate)
                let lengthFrames = try AAFInterchange.sampleFrame(duration*m.rate)
                guard lengthFrames > 0, startFrame <= m.frames, lengthFrames <= m.frames-startFrame else { throw invalid("source frame trim exceeds PCM length") }
                return (m,startFrame,lengthFrames,try label(mob,0x4402,fallback:"AAF audio"))
            }
            guard classIs(mob,0x36) else { throw unsupported("source chain refers to a non-master composition") }
            var seen = visited; seen.insert(clip)
            let (m, first, count, _) = try resolve(seg,rate:sourceRate,seconds:sourceOffset,duration:duration,visited:seen)
            return (m,first,count,try label(mob,0x4402,fallback:"AAF audio"))
        }

        func project(name: String) throws -> InterchangeProject {
            let rootChildren = try cfb.children(0)
            let headers = rootChildren.values.filter { classIs($0,0x2f) }
            guard headers.count == 1, let header = headers.first,
                  try property(header,0x3b01,size:2).u16(0) == 0x4949 else { throw unsupported("expected one little-endian AAF Header") }
            let content = try single(header,0x3b03)
            guard classIs(content,0x18) else { throw invalid("header content is not ContentStorage") }
            mobs = try mobSet(content,0x1901,keyPID:0x4401)
            if try props(content)[0x1902] != nil { essence = try mobSet(content,0x1902,keyPID:0x2701) }
            let compositions = mobs.values.filter { classIs($0,0x35) }
            guard compositions.count == 1, let comp = compositions.first else { throw unsupported("select/export exactly one composition") }
            var plan = InterchangeProject(format:"AAF (audio edits)",name:name)
            plan.warn("AAF opening tempo/meter not provided; 120 BPM, 4/4 preserve absolute sample time")
            plan.warn("AAF insert FX, mixer automation, markers, fades and timecode are not restored")
            let slots = try vector(comp,0x4403,maximum:256)
            var totalClips = 0
            for (index,slot) in slots.enumerated() {
                if cancelled() { throw InterchangeFailure.cancelled }
                guard classIs(slot,0x3b) else { plan.warn("non-timeline AAF slots skipped"); continue }
                let segment = try single(slot,0x4803)
                guard try isSound(segment) else { plan.warn("non-audio AAF slots skipped"); continue }
                do {
                    guard try length(slot,pid:0x4b02) == 0 else { throw unsupported("timeline origin is not zero") }
                    let tRate = try rate(slot,0x4b01)
                    let parts: [Int] = classIs(segment,0x0f) ? try vector(segment,0x1001) : [segment]
                    let name = try label(slot,0x4802,fallback:"Audio \(index+1)")
                    var lane = InterchangeProject.Lane(id:"AAF-\(index)",name:name,kind:.audio)
                    var position: Int64 = 0
                    for child in parts {
                        if cancelled() { throw InterchangeFailure.cancelled }
                        let n = try length(child)
                        guard n <= 1_000_000_000_000-position, try isSound(child) else { throw invalid("bad audio sequence span") }
                        if classIs(child,0x09) { position += n; continue }
                        guard classIs(child,0x11) else { throw unsupported("audio track contains transitions, operation groups or unsupported segments") }
                        if n > 0 {
                            let duration = Double(n)/tRate
                            let (m,start,frames,clipName) = try resolve(child,rate:tRate,seconds:0,duration:duration)
                            let beat = Double(position)/tRate*2
                            var clip = InterchangeProject.Clip(name:clipName,beat:beat,duration:duration*2)
                            clip.media = m.reference
                            clip.fileRate = m.rate; clip.fileChannels = m.channels
                            clip.fileSeconds = Double(m.frames)/m.rate
                            clip.sourceFrameOffset = start; clip.sourceFrameLength = frames
                            clip.offset = Double(start)/m.rate
                            lane.clips.append(clip); totalClips += 1
                            guard totalClips <= 30_000 else { throw InterchangeFailure.limit("AAF clip limit exceeded") }
                        }
                        position += n
                    }
                    guard position == (try length(segment)) else { throw invalid("sequence component lengths do not agree with the slot length") }
                    if !lane.clips.isEmpty { plan.lanes.append(lane) }
                } catch let error as InterchangeFailure {
                    if case .unsupported(let message) = error { plan.warn(message+"; entire track skipped") }
                    else { throw error }
                }
            }
            guard !plan.lanes.isEmpty else { throw unsupported("no supported audio tracks; export plain audio edits as one composition without transitions or effects") }
            // Only publish embedded PCM referenced by successfully parsed lanes.
            let used = Set(plan.lanes.flatMap { $0.clips.compactMap(\.media) })
            plan.embeddedMedia = embedded.filter { used.contains($0.key) }
            try plan.validate()
            return plan
        }
    }

    static func parse(_ data: Data, name: String, cancelled: @escaping () -> Bool = { false }) throws -> InterchangeProject {
        try Reader(data, cancelled: cancelled).project(name:name)
    }
    private static func sampleFrame(_ value: Double) throws -> UInt64 {
        guard value.isFinite, value >= 0, value <= 1_000_000_000_000,
              abs(value-value.rounded()) <= 1e-5 else { throw unsupported("source edit falls between PCM samples") }
        return UInt64(value.rounded())
    }
    /// Foreign NetworkLocators are identifiers only. Never open a network URL or original
    /// absolute path. Return a literal safe filename for the existing unique collected-media lookup.
    static func localLeaf(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf8.count <= 4096,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let path: String
        if raw.lowercased().hasPrefix("file:") {
            guard let c = URLComponents(string:raw), c.scheme?.lowercased() == "file",
                  c.host == nil || c.host == "" || c.host?.lowercased() == "localhost",
                  c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
                  let decoded = c.percentEncodedPath.removingPercentEncoding else { return nil }
            path = decoded.replacingOccurrences(of:"\\",with:"/")
        } else {
            guard !raw.contains("://"), !raw.contains("%") else { return nil }
            path = raw.replacingOccurrences(of:"\\",with:"/")
            // A colon is only valid as a Windows drive prefix, not another URL scheme.
            if let colon = path.firstIndex(of:":") {
                guard path.distance(from:path.startIndex,to:colon) == 1,
                      path[path.index(after:colon)...].first == "/" else { return nil }
            }
        }
        let parts = path.split(separator:"/")
        guard !parts.contains(".."), let last = parts.last, InputPath.mediaLeaf(String(last)),
              ["wav","wave","bwf","rf64","aif","aiff","aifc","caf"].contains((String(last) as NSString).pathExtension.lowercased()) else { return nil }
        return String(last)
    }
    private static func wave(pcm: [UInt8], rate: UInt32, channels: Int, bits: Int) throws -> Data {
        let block = channels*bits/8, pad = pcm.count & 1
        guard pcm.count > 0, pcm.count <= InterchangeArchive.xmlLimit-44-pad else { throw InterchangeFailure.limit("AAF WAV size limit exceeded") }
        var output = Data()
        func tag(_ s: String) { output.append(contentsOf:s.utf8) }
        func u16(_ n: UInt16) { output.append(UInt8(truncatingIfNeeded:n)); output.append(UInt8(truncatingIfNeeded:n>>8)) }
        func u32(_ n: UInt32) { u16(UInt16(truncatingIfNeeded:n)); u16(UInt16(truncatingIfNeeded:n>>16)) }
        tag("RIFF"); u32(UInt32(36+pcm.count+pad)); tag("WAVE"); tag("fmt "); u32(16)
        u16(1); u16(UInt16(channels)); u32(rate); u32(rate*UInt32(block)); u16(UInt16(block)); u16(UInt16(bits))
        tag("data"); u32(UInt32(pcm.count)); output.append(contentsOf:pcm)
        if pad != 0 { output.append(0) }
        return output
    }
}

