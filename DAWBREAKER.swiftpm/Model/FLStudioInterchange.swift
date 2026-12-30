// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Independent parser for the documented FLhd/FLdt event framing and common playlist and
/// note records. It intentionally does not decode executable plugin states, license fields,
/// or infer an arrangement from unused Channel Rack patterns. Unknown versions/record sizes
/// must be refused instead of guessing the arrangement.
enum FLStudioInterchange {
    private struct Channel {
        var name: String?
        var sample: String?
        var type: Int = 0
        var mute = false
        var pan = 0.0
        var db = 0.0
    }
    private struct Pattern {
        var name: String?
        var notes: [Int: [InterchangeProject.Note]] = [:]
    }
    private struct Item {
        var start: Double
        var duration: Double
        var pattern: Int?
        var channel: Int?
        var lane: Int
        var offset: Double
        var audioOffsetUnknown: Bool
        var muted: Bool
    }
    static func parse(_ data: Data, name: String, cancelled: () -> Bool = { false }) throws -> InterchangeProject {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i+1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i+1]) << 8 | UInt32(b[i+2]) << 16 | UInt32(b[i+3]) << 24 }
        func f32(_ i: Int) -> Double { Double(Float(bitPattern: u32(i))) }
        guard b.count >= 22, b.count <= InterchangeArchive.xmlLimit, Array(b[0..<4]) == Array("FLhd".utf8), u32(4) == 6,
              u16(8) == 0, Array(b[14..<18]) == Array("FLdt".utf8),
              Int(u32(18)) == b.count - 22 else { throw InterchangeFailure.invalid("Not a supported FL Studio project file.") }
        let ppq = Double(u16(12))
        guard ppq >= 24, ppq <= 9600 else { throw InterchangeFailure.invalid("Invalid FL Studio tick resolution.") }
        var song = InterchangeProject(format: "FL Studio (partial)", name: name)
        var channels: [Int: Channel] = [:], patterns: [Int: Pattern] = [:], playlists: [[Item]] = []
        var channel: Int?, pattern: Int?, major: Int?, p = 22, count = 0, noteCount = 0
        func string(_ start: Int, _ length: Int, utf16: Bool) -> String? {
            guard length <= 16_384 else { return nil }
            let d = Data(b[start..<(start + length)])
            return String(data: d, encoding: utf16 ? .utf16LittleEndian : .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        }
        while p < b.count {
            if cancelled() { throw InterchangeFailure.cancelled }
            count += 1
            guard count <= 1_000_000 else { throw InterchangeFailure.limit("Too many FL Studio events.") }
            let id = Int(b[p]); p += 1
            var length: Int
            if id < 192 { length = id < 64 ? 1 : (id < 128 ? 2 : 4) }
            else {
                length = 0; var finished = false
                for i in 0..<4 {
                    guard p < b.count else { throw InterchangeFailure.invalid("Truncated FL event length.") }
                    let value = Int(b[p]); p += 1
                    length |= (value & 127) << (7 * i)
                    if value & 128 == 0 { finished = true; break }
                }
                guard finished else { throw InterchangeFailure.invalid("Invalid FL event length.") }
            }
            guard length <= b.count - p else { throw InterchangeFailure.invalid("Truncated FL Studio event.") }
            let end = p + length
            switch id {
            case 199:
                major = string(p, length, utf16: false)?.split(separator: ".").first.flatMap { Int($0) }
            case 64:
                pattern = nil; channel = u16(p); if let channel, channels[channel] == nil { channels[channel] = Channel() }
            case 65:
                channel = nil; pattern = u16(p); if let pattern, patterns[pattern] == nil { patterns[pattern] = Pattern() }
            case 99, 147: channel = nil; pattern = nil
            case 66: song.bpm = Double(u16(p))
            case 156: song.bpm = Double(u32(p)) / 1000
            case 17: song.meter = Int(b[p])
            case 18: song.denominator = Int(b[p])
            case 0: if let channel { channels[channel]?.mute = b[p] == 0 }
            case 21: if let channel { channels[channel]?.type = Int(b[p]) }
            case 192, 203:
                if let channel { channels[channel]?.name = string(p, length, utf16: (major ?? 20) >= 12) }
            case 196:
                if let channel { channels[channel]?.sample = string(p, length, utf16: (major ?? 20) >= 12) }
            case 193:
                if let pattern { patterns[pattern]?.name = string(p, length, utf16: (major ?? 20) >= 12) }
            case 219:
                if let channel, length >= 8 {
                    channels[channel]?.pan = min(1, max(-1, (Double(u32(p)) - 6400) / 6400))
                    channels[channel]?.db = InterchangeProject.db(Double(u32(p + 4)) / 12800)
                }
            case 224:
                guard let pattern, length % 24 == 0 else { throw InterchangeFailure.unsupported("Unsupported FL note record.") }
                noteCount += length / 24
                guard noteCount <= 250_000 else { throw InterchangeFailure.limit("FL project contains too many notes.") }
                for n in stride(from: p, to: end, by: 24) {
                    let position = Double(u32(n)) / ppq, duration = Double(u32(n+8)) / ppq
                    let rack = u16(n+6), key = u16(n+12), velocity = Int(b[n+21])
                    guard key <= 127, duration > 0 else { song.warn("invalid FL note"); continue }
                    if u16(n+4) & 8 != 0 { song.warn("slide notes approximated") }
                    patterns[pattern]?.notes[rack, default: []].append(.init(pitch: key, beat: position,
                        duration: duration, velocity: min(127, max(1, velocity)), channel: min(16, Int(b[n+19]) + 1)))
                    if b[n+16] != 120 || b[n+20] != 64 { song.warn("per-note pitch or pan not restored") }
                }
            case 233:
                let possible = [32, 60, 80, 88].filter { width in
                    length % width == 0 && length > 0 && stride(from: p, to: end, by: width).allSatisfy {
                        u16($0 + 4) == 20480 && u32($0 + 8) > 0 && u16($0 + 12) < 500
                    }
                }
                if length == 0 { break }
                let preferred: Int? = major.map { $0 < 21 ? 32 : ($0 < 25 ? 60 : ($0 == 25 ? 80 : 88)) }
                guard let width = possible.count == 1 ? possible.first : preferred.flatMap({ possible.contains($0) ? $0 : nil }),
                      length / width <= 30_000 else { throw InterchangeFailure.unsupported("Unrecognized FL playlist record layout.") }
                var items: [Item] = []
                for n in stride(from: p, to: end, by: width) {
                    let raw = u16(n+6), base = u16(n+4)
                    let offset = u32(n+24) == UInt32.max ? 0 : f32(n + 24)
                    let isPattern = raw >= base
                    guard offset.isFinite else { throw InterchangeFailure.invalid("Invalid FL playlist offset.") }
                    if u16(n+18) != 64 { song.warn("Playlist item flags not fully understood") }
                    items.append(Item(start: Double(u32(n)) / ppq, duration: Double(u32(n+8)) / ppq,
                                      pattern: isPattern ? raw - base : nil, channel: isPattern ? nil : raw,
                                      lane: 500 - u16(n+12), offset: isPattern ? max(0, offset / ppq) : 0,
                                      audioOffsetUnknown: !isPattern && offset > 0,
                                      muted: false))
                }
                playlists.append(items)
            case 223, 234: song.warn("FL automation data not restored")
            case 212, 213: song.warn("foreign plugin state not restored")
            default: break
            }
            p = end
        }
        guard let major, (10...26).contains(major), !playlists.isEmpty else {
            throw InterchangeFailure.unsupported("FL file has no recognized Playlist arrangement. Export MIDI and aligned stems for this version.")
        }
        if playlists.count > 1 { song.warn("only first Playlist arrangement imported", count: playlists.count - 1) }
        var laneIndices: [String: Int] = [:]
        func add(_ id: String, channel: Channel, kind: InterchangeProject.Kind, defaultName: String, clip: InterchangeProject.Clip) {
            let index: Int
            if let existing = laneIndices[id] { index = existing } else {
                index = song.lanes.count; laneIndices[id] = index
                var lane = InterchangeProject.Lane(id: id, name: InterchangeProject.label(channel.name, fallback: defaultName), kind: kind)
                lane.mute = channel.mute; lane.pan = channel.pan; lane.volumeDB = channel.db
                song.lanes.append(lane)
            }
            song.lanes[index].clips.append(clip)
        }
        var placedNotes = 0, placedClips = 0
        for item in playlists[0] {
            if let id = item.pattern, let pattern = patterns[id] {
                for (rack, notes) in pattern.notes.sorted(by: { $0.key < $1.key }) {
                    placedNotes += notes.count; placedClips += 1
                    guard placedNotes <= 250_000, placedClips <= 30_000 else { throw InterchangeFailure.limit("Expanded FL Playlist exceeds import limits.") }
                    var clip = InterchangeProject.Clip(name: InterchangeProject.label(pattern.name, fallback: "Pattern \(id)"),
                                                       beat: item.start, duration: item.duration, offset: item.offset)
                    clip.notes = notes; clip.muted = item.muted
                    add("p-\(item.lane)-\(rack)", channel: channels[rack] ?? Channel(), kind: .midi,
                        defaultName: "Playlist \(item.lane) · Channel \(rack)", clip: clip)
                }
            } else if let id = item.channel, let channel = channels[id], let sample = channel.sample, !sample.isEmpty, channel.type == 4 {
                placedClips += 1
                guard placedClips <= 30_000 else { throw InterchangeFailure.limit("Too many FL Playlist clips.") }
                var clip = InterchangeProject.Clip(name: InterchangeProject.label(channel.name, fallback: "Audio \(id)"), beat: item.start, duration: item.duration)
                clip.media = sample; clip.muted = item.muted
                if item.audioOffsetUnknown { song.warn("audio trim offset requires manual review") }
                add("a-\(item.lane)-\(id)", channel: channel, kind: .audio,
                    defaultName: "Playlist \(item.lane)", clip: clip)
            } else { song.warn("unsupported or unresolved FL Playlist item") }
        }
        song.warn("FL mixer inserts, automation, sample instruments and stretch settings not restored")
        song.warn("FL channel faders approximated; Playlist lane mute/solo not restored")
        if placedNotes > 0 { song.warn("original instruments unavailable; editable MIDI retained") }
        try song.validate()
        return song
    }
}
