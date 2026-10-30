// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - Standard MIDI Files
//
// What DRAG MIDI and EXPORT hand to the DAW: a type 1 file at 960 ticks per quarter with a tempo
// track and one track per clip (notes with the expression baked in, lane controllers, pitch
// bend, CC74 per note for the MPE lane). The reader brings a .mid back into a clip.

struct MIDIEvent: Comparable {
    var tick: Int
    var status: UInt8     // channel included
    var d1: UInt8
    var d2: UInt8
    /// At the same tick: note-offs first (so repeated notes retrigger), then controllers (so a
    /// per-note CC74 lands before its note), then note-ons.
    private var order: Int {
        switch status & 0xF0 {
        case 0x80: return 0
        case 0x90: return d2 == 0 ? 0 : 2
        default: return 1
        }
    }
    static func < (a: MIDIEvent, b: MIDIEvent) -> Bool {
        if a.tick != b.tick { return a.tick < b.tick }
        if a.order != b.order { return a.order < b.order }
        return a.d1 < b.d1
    }
}

struct MIDITrack {
    var name: String
    var events: [MIDIEvent]
}

enum MIDIFile {
    static func write(tracks: [MIDITrack], tempo: Double, timeSigNum: Int, timeSigDen: Int, to url: URL) throws {
        try data(tracks: tracks, tempo: tempo, timeSigNum: timeSigNum, timeSigDen: timeSigDen).write(to: url, options: .atomic)
    }

    static func data(tracks: [MIDITrack], tempo: Double, timeSigNum: Int, timeSigDen: Int) -> Data {
        var out = Data()
        out.append(contentsOf: Array("MThd".utf8))
        out.append(u32(6))
        out.append(u16(1))
        out.append(u16(UInt16(tracks.count + 1)))
        out.append(u16(UInt16(Ticks.ppq)))

        // Track 0: tempo and time signature.
        var t0 = Data()
        t0.append(vlq(0)); t0.append(contentsOf: [0xFF, 0x03]); appendText(&t0, "CPTP")
        let micros = UInt32((60_000_000.0 / max(20, tempo)).rounded())
        t0.append(vlq(0)); t0.append(contentsOf: [0xFF, 0x51, 0x03, UInt8((micros >> 16) & 0xFF), UInt8((micros >> 8) & 0xFF), UInt8(micros & 0xFF)])
        var den = max(1, timeSigDen); var power: UInt8 = 0
        while den > 1 { den /= 2; power += 1 }
        t0.append(vlq(0)); t0.append(contentsOf: [0xFF, 0x58, 0x04, UInt8(max(1, min(timeSigNum, 32))), power, 24, 8])
        t0.append(vlq(0)); t0.append(contentsOf: [0xFF, 0x2F, 0x00])
        appendChunk(&out, t0)

        for track in tracks {
            var t = Data()
            t.append(vlq(0)); t.append(contentsOf: [0xFF, 0x03]); appendText(&t, track.name)
            var last = 0
            for e in track.events.sorted() {
                let tick = max(e.tick, 0)
                t.append(vlq(UInt32(tick - last)))
                last = tick
                t.append(e.status)
                t.append(e.d1)
                if (e.status & 0xF0) != 0xC0 && (e.status & 0xF0) != 0xD0 { t.append(e.d2) }
            }
            t.append(vlq(0)); t.append(contentsOf: [0xFF, 0x2F, 0x00])
            appendChunk(&out, t)
        }
        return out
    }

    private static func appendChunk(_ out: inout Data, _ track: Data) {
        out.append(contentsOf: Array("MTrk".utf8))
        out.append(u32(UInt32(track.count)))
        out.append(track)
    }

    private static func appendText(_ d: inout Data, _ s: String) {
        let bytes = Array(s.utf8.prefix(120))
        d.append(vlq(UInt32(bytes.count)))
        d.append(contentsOf: bytes)
    }

    static func vlq(_ value: UInt32) -> Data {
        var v = value
        var bytes: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            bytes.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        return Data(bytes.reversed())
    }

    private static func u32(_ v: UInt32) -> Data { Data([UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]) }
    private static func u16(_ v: UInt16) -> Data { Data([UInt8(v >> 8), UInt8(v & 0xFF)]) }

    // MARK: Reading

    struct Imported {
        var notes: [Note] = []
        var lanes = Lanes()
        var tempo: Double?
        var ticks: Int = 0         // where the last event ends
    }

    /// Reads every track's notes into one clip (times rescaled to 960 ppq).
    static func read(_ data: Data) -> Imported? {
        let bytes = [UInt8](data)
        guard bytes.count > 14, String(bytes: bytes[0..<4], encoding: .ascii) == "MThd" else { return nil }
        let tracks = Int(bytes[10]) << 8 | Int(bytes[11])
        let division = Int(bytes[12]) << 8 | Int(bytes[13])
        guard division & 0x8000 == 0, division > 0 else { return nil }
        var pos = 8 + (Int(bytes[4]) << 24 | Int(bytes[5]) << 16 | Int(bytes[6]) << 8 | Int(bytes[7]))
        var out = Imported()
        var nextID: UInt32 = 1
        let scale = Double(Ticks.ppq) / Double(division)
        for _ in 0..<tracks {
            guard pos + 8 <= bytes.count, String(bytes: bytes[pos..<pos + 4], encoding: .ascii) == "MTrk" else { break }
            let length = Int(bytes[pos + 4]) << 24 | Int(bytes[pos + 5]) << 16 | Int(bytes[pos + 6]) << 8 | Int(bytes[pos + 7])
            var p = pos + 8
            let end = min(bytes.count, p + length)
            var tick = 0
            var running: UInt8 = 0
            var open: [Int: (tick: Int, velocity: Int, channel: Int)] = [:]   // key: channel * 128 + pitch
            var timbre: [Int: (tick: Int, value: Int)] = [:]                    // CC74 just before a note, per channel
            var mpeOf: [Int: Int] = [:]
            func readVLQ() -> Int {
                var v = 0
                while p < end {
                    let b = bytes[p]; p += 1
                    v = (v << 7) | Int(b & 0x7F)
                    if b & 0x80 == 0 { break }
                }
                return v
            }
            while p < end {
                tick += readVLQ()
                guard p < end else { break }
                var status = bytes[p]
                if status & 0x80 != 0 { p += 1; running = status } else { status = running }
                if status == 0xFF {
                    guard p < end else { break }
                    let type = bytes[p]; p += 1
                    let len = readVLQ()
                    if type == 0x51, len == 3, p + 3 <= end {
                        let micros = Int(bytes[p]) << 16 | Int(bytes[p + 1]) << 8 | Int(bytes[p + 2])
                        if micros > 0 { out.tempo = 60_000_000.0 / Double(micros) }
                    }
                    p += len
                    continue
                }
                if status == 0xF0 || status == 0xF7 { p += readVLQ(); continue }
                let kind = status & 0xF0
                let channel = Int(status & 0x0F)
                let needs = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
                guard p + needs <= end else { break }
                let d1 = Int(bytes[p]); let d2 = needs == 2 ? Int(bytes[p + 1]) : 0
                p += needs
                let t = Int((Double(tick) * scale).rounded())
                switch kind {
                case 0x90 where d2 > 0:
                    open[channel * 128 + d1] = (t, d2, channel)
                    var mpe = 64
                    if let m = timbre[channel], m.tick == t { mpe = m.value }
                    mpeOf[channel * 128 + d1] = mpe
                case 0x80, 0x90:
                    if let on = open.removeValue(forKey: channel * 128 + d1) {
                        var note = Note(id: nextID, pitch: d1, start: on.tick, length: max(1, t - on.tick), velocity: on.velocity, channel: on.channel)
                        note.mpe = mpeOf[channel * 128 + d1] ?? 64
                        nextID &+= 1
                        out.notes.append(note)
                        out.ticks = max(out.ticks, t)
                    }
                case 0xB0:
                    let v = Float(d2) / 127
                    if d1 == 64 { out.lanes.sustain.append(LanePoint(tick: t, value: v)) }
                    else if d1 == 1 { out.lanes.mod.append(LanePoint(tick: t, value: v)) }
                    else if d1 == 74 { timbre[channel] = (t, d2) }
                case 0xE0:
                    out.lanes.pitchBend.append(LanePoint(tick: t, value: Float(d1 | (d2 << 7)) / 16383))
                default:
                    break
                }
            }
            pos = end
        }
        out.notes.sort { $0.start < $1.start }
        return out
    }
}
