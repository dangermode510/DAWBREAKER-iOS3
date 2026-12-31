// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Standard MIDI files (.mid / .midi / .smf / .kar), read for drops and the Library
//
// A MIDI file dropped on the Tracks area (from Files, another app, a mail or message, iCloud
// Drive, or Library › MIDI Files) is read here, then placed by `MIDIFileImport` once the person
// picks Import Tempo or Match Project Tempo (Model/Session+MIDIFileDrop.swift).
//
// The reader is pure Foundation (no UIKit, no CoreMIDI) so tools/midifile/check.sh runs it on
// Linux. It takes formats 0, 1 and 2, running status, sysex, the RIFF ("RMID") wrapper, and
// files cut short (what was read so far is kept). Times come out in beats (quarter notes from
// the file's start): ticks ÷ ticks-per-quarter, which is the same at any tempo, so the notes
// sit on the same beats whichever choice is made. Files timed in SMPTE frames (rare) are turned
// into beats at the tempo given to `parse`.

struct MIDIFile: Equatable {
    /// One clip's worth: a file track's notes on one channel (a format 0 file playing several
    /// channels is split into one part per channel).
    struct Part: Equatable {
        /// The track's name (else its instrument name); empty when the file names neither.
        var name: String
        /// 1 … 16.
        var channel: Int
        var notes: [MidiNote]
        var controls: [MidiControl]
        var clipLengthBeats: Double? = nil
        var endBeats: Double { max(clipLengthBeats ?? 0, max(notes.map(\.endBeats).max() ?? 0, controls.last?.beat ?? 0)) }
    }
    struct TempoChange: Equatable { var beat: Double; var bpm: Double }
    struct MeterChange: Equatable { var beat: Double; var numerator: Int; var denominator: Int }

    enum ReadError: Error, Equatable { case notMIDI, noNotes }

    var format = 1
    var parts: [Part] = []
    var tempos: [TempoChange] = []
    var meters: [MeterChange] = []
    /// Timed in SMPTE frames (no beats of its own).
    var smpte = false
    /// SMF2 single-sequence clip, not legacy SMF format 2.
    var nativeClip = false
    var importNotices: [String] = []

    /// The tempo the file opens with (nil: it says none).
    var openingTempo: Double? { tempos.first(where: { $0.beat <= 0.0001 })?.bpm ?? tempos.first?.bpm }
    var openingMeter: MeterChange? { meters.first(where: { $0.beat <= 0.0001 }) ?? meters.first }
    /// How many times the tempo changes after the opening one (the song has one tempo).
    var laterTempoChanges: Int {
        var n = 0, last = openingTempo
        for t in tempos.dropFirst() where abs(t.bpm - (last ?? t.bpm)) >= 0.05 { n += 1; last = t.bpm }
        return n
    }
    var endBeats: Double { parts.map(\.endBeats).max() ?? 0 }

    /// The extensions MIDI files arrive with.
    static let extensions = ImportLimits.midiExtensions

    /// True when `data` starts like a MIDI file (or its RIFF wrapper).
    static func looksLikeMIDI(_ data: Data) -> Bool { MIDIClipFile.matches(data) || headerOffset(data) != nil }

    /// Reads a whole file. `smpteTempo`: the tempo frame-timed files are turned into beats at.
    static func parse(_ data: Data, smpteTempo: Double = 120) throws -> MIDIFile {
        if MIDIClipFile.matches(data) { return try MIDIClipFile.parse(data) }
        let bytes = [UInt8](data)
        guard let start = headerOffset(data), bytes.count >= start + 14 else { throw ReadError.notMIDI }
        var r = Reader(bytes: bytes, at: start + 4)
        let headerLength = Int(r.u32())
        let format = Int(r.u16())
        _ = r.u16()                                     // track count: the chunks are counted instead
        let division = r.u16()
        r.at = start + 8 + headerLength
        var file = MIDIFile()
        file.format = format
        // Ticks → beats.
        let toBeats: (Int) -> Double
        if division & 0x8000 != 0 {
            let fps = Double(256 - Int(division >> 8))          // 24, 25, 29 (29.97), 30, as a negative byte
            let perFrame = Double(max(Int(division & 0xFF), 1))
            let rate = (fps == 29 ? 29.97 : fps) * perFrame       // ticks a second
            let beatsPerSecond = max(smpteTempo, 1) / 60
            toBeats = { Double($0) / rate * beatsPerSecond }
            file.smpte = true
        } else {
            let tpq = Double(max(Int(division), 1))
            toBeats = { Double($0) / tpq }
        }
        var trackIndex = 0
        while r.at + 8 <= bytes.count {
            let id = r.fourCC()
            let length = Int(r.u32())
            let end = min(bytes.count, r.at + length)
            if id == "MTrk" {
                readTrack(bytes, from: r.at, to: end, index: trackIndex, toBeats: toBeats, into: &file)
                trackIndex += 1
            }
            r.at = end
        }
        file.tempos.sort { $0.beat < $1.beat }
        file.meters.sort { $0.beat < $1.beat }
        guard trackIndex > 0 || !file.parts.isEmpty else { throw ReadError.notMIDI }
        guard !file.parts.isEmpty else { throw ReadError.noNotes }
        return file
    }

    // MARK: Reading

    private static func headerOffset(_ data: Data) -> Int? {
        let b = [UInt8](data.prefix(64))
        func at(_ i: Int, _ s: String) -> Bool { i + 4 <= b.count && Array(b[i..<i + 4]) == Array(s.utf8) }
        if at(0, "MThd") { return 0 }
        // RIFF RMID: the MIDI file is the "data" chunk's contents.
        if at(0, "RIFF"), at(8, "RMID") {
            var i = 12
            while i + 8 <= b.count { if at(i, "data") { return at(i + 8, "MThd") ? i + 8 : nil }; i += 1 }
        }
        return nil
    }

    private struct Reader {
        let bytes: [UInt8]
        var at: Int
        var done: Bool { at >= bytes.count }
        mutating func u8() -> UInt8 { guard at < bytes.count else { at += 1; return 0 }; defer { at += 1 }; return bytes[at] }
        mutating func u16() -> UInt16 { UInt16(u8()) << 8 | UInt16(u8()) }
        mutating func u32() -> UInt32 { UInt32(u16()) << 16 | UInt32(u16()) }
        mutating func fourCC() -> String { String(decoding: [u8(), u8(), u8(), u8()], as: UTF8.self) }
        /// A variable-length quantity (at most 4 bytes, as the format allows).
        mutating func vlq() -> Int {
            var v = 0
            for _ in 0..<4 {
                let b = u8()
                v = (v << 7) | Int(b & 0x7F)
                if b & 0x80 == 0 { break }
            }
            return v
        }
    }

    /// One MTrk chunk: its notes (paired on / off per channel and key), controls, names, tempos
    /// and meters. Notes still held at the track's end stop there.
    private static func readTrack(_ bytes: [UInt8], from: Int, to: Int, index: Int, toBeats: (Int) -> Double, into file: inout MIDIFile) {
        var r = Reader(bytes: Array(bytes[from..<to]), at: 0)
        var tick = 0, running: UInt8 = 0
        var trackName = "", instrumentName = ""
        var held: [Int: [(tick: Int, velocity: Int)]] = [:]      // channel * 128 + key → starts, oldest first
        var notes: [Int: [MidiNote]] = [:]                          // channel → notes
        var controls: [Int: [MidiControl]] = [:]
        func close(_ key: Int, at endTick: Int) {
            guard var starts = held[key], !starts.isEmpty else { return }
            let s = starts.removeFirst()
            held[key] = starts
            let channel = key / 128
            let on = toBeats(s.tick), off = toBeats(endTick)
            notes[channel, default: []].append(MidiNote(pitch: key % 128, startBeats: on,
                                                        lengthBeats: max(off - on, MidiNote.minimumLengthBeats / 4),
                                                        velocity: max(1, min(127, s.velocity))))
        }
        while !r.done {
            tick += r.vlq()
            guard !r.done else { break }
            var status = r.u8()
            if status < 0x80 {
                // Running status: this byte is the first data byte of the last channel message.
                guard running != 0 else { break }
                status = running
                r.at -= 1
            }
            switch status {
            case 0xFF:
                let type = r.u8()
                let length = r.vlq()
                let body = Array(r.bytes[min(r.at, r.bytes.count)..<min(r.at + length, r.bytes.count)])
                r.at += length
                switch type {
                case 0x03: trackName = text(body)
                case 0x04: instrumentName = text(body)
                case 0x51 where body.count >= 3:
                    let micros = Int(body[0]) << 16 | Int(body[1]) << 8 | Int(body[2])
                    if micros > 0 { file.tempos.append(TempoChange(beat: toBeats(tick), bpm: 60_000_000 / Double(micros))) }
                case 0x58 where body.count >= 2:
                    let den = 1 << min(Int(body[1]), 6)
                    if body[0] > 0 { file.meters.append(MeterChange(beat: toBeats(tick), numerator: Int(body[0]), denominator: den)) }
                default: break
                }
                if type == 0x2F { r.at = r.bytes.count }
            case 0xF0, 0xF7:
                r.at += r.vlq()                         // sysex: skipped
            case 0xF1...0xFE:
                break                                   // system messages don't belong in a file; nothing to read
            default:
                running = status
                let kind = status & 0xF0, channel = Int(status & 0x0F) + 1
                let d1 = r.u8() & 0x7F
                let d2: UInt8 = (kind == 0xC0 || kind == 0xD0) ? 0 : r.u8() & 0x7F
                let key = channel * 128 + Int(d1)
                switch kind {
                case 0x90 where d2 > 0:
                    held[key, default: []].append((tick, Int(d2)))
                case 0x80, 0x90:
                    close(key, at: tick)
                default:
                    if let c = MidiControl.from(status: kind, data1: d1, data2: d2, beat: toBeats(tick)) {
                        controls[channel, default: []].append(c)
                    }
                }
            }
        }
        for key in held.keys.sorted() { while held[key]?.isEmpty == false { close(key, at: tick) } }
        let name = trackName.isEmpty ? instrumentName : trackName
        let channels = notes.keys.sorted()
        for ch in channels {
            let sorted = notes[ch]!.sorted { $0.startBeats < $1.startBeats || ($0.startBeats == $1.startBeats && $0.pitch < $1.pitch) }
            let partName = channels.count > 1 ? (name.isEmpty ? "CH \(ch)" : "\(name) CH \(ch)") : name
            file.parts.append(Part(name: partName, channel: ch, notes: sorted, controls: controls[ch] ?? []))
        }
    }

    /// Meta text: UTF-8 when it is, else Latin-1 (older files), trimmed.
    private static func text(_ body: [UInt8]) -> String {
        let s = String(bytes: body, encoding: .utf8) ?? String(bytes: body, encoding: .isoLatin1) ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    }
}

// MARK: - Placing a file in the song

/// The two choices the drop pop-up offers.
enum MIDIFileTempoChoice: String, CaseIterable {
    /// The song takes the file's opening tempo (and its time signature when it is n/4).
    case importTempo = "Import Tempo"
    /// The song keeps its tempo; the notes land on its grid on the same beats.
    case matchProject = "Match Project Tempo"
}

/// What a dropped file becomes: pure, so tools/midifile/check.sh checks it on Linux.
struct MIDIFileImport: Equatable {
    struct Clip: Equatable {
        var name: String
        var notes: [MidiNote]
        var controls: [MidiControl]
        var lengthBeats: Double
    }
    /// The song's new tempo / beats per bar (nil = unchanged).
    var tempo: Double? = nil
    var beatsPerBar: Int? = nil
    var clips: [Clip] = []
    /// What the person is told after the drop (besides "placed").
    var notes: [String] = []

    /// `songTempo` / `songBeatsPerBar`: the song now; `tempoRange` its allowed tempos.
    static func plan(_ file: MIDIFile, fileName: String, choice: MIDIFileTempoChoice, songTempo: Double, songBeatsPerBar: Int,
                     tempoRange: ClosedRange<Double>) -> MIDIFileImport {
        var out = MIDIFileImport()
        out.notes = file.importNotices
        var bars = max(songBeatsPerBar, 1)
        if choice == .importTempo {
            if let t = file.openingTempo {
                let clamped = (min(max(t, tempoRange.lowerBound), tempoRange.upperBound) * 10).rounded() / 10
                if abs(clamped - songTempo) >= 0.05 { out.tempo = clamped }
                if file.laterTempoChanges > 0 {
                    out.notes.append("TEMPO CHANGES IN FILE: SONG USES ITS OPENING \(Self.bpmText(clamped)) BPM")
                }
            } else {
                out.notes.append("NO TEMPO IN FILE: SONG STAYS \(Self.bpmText(songTempo)) BPM")
            }
            if let m = file.openingMeter {
                // The song's bars count quarter notes, so only n/4 meters come across.
                if m.denominator == 4, (1...16).contains(m.numerator) {
                    if m.numerator != songBeatsPerBar { out.beatsPerBar = m.numerator; bars = m.numerator }
                } else {
                    out.notes.append("\(m.numerator)/\(m.denominator) IN FILE: SONG STAYS \(songBeatsPerBar)/4")
                }
            }
        }
        let base = fileName.isEmpty ? "MIDI" : fileName
        let many = file.parts.count > 1
        out.clips = file.parts.enumerated().map { i, part in
            let name = !part.name.isEmpty ? part.name : (many ? "\(base) \(i + 1)" : base)
            // Whole bars, at least one, so a loop of the clip stays in time.
            let barBeats = Double(bars)
            let length = file.nativeClip ? max(Region.minimumLengthBeats, part.endBeats)
                : max(barBeats, (part.endBeats / barBeats - 0.0001).rounded(.up) * barBeats)
            return Clip(name: name, notes: part.notes, controls: part.controls, lengthBeats: length)
        }
        return out
    }

    static func bpmText(_ t: Double) -> String {
        t == t.rounded() ? String(Int(t)) : String(format: "%.1f", t)
    }
}

// MARK: - SMF2 MIDI Clip Files (.midi2)
//
// M2-116-U v1.0 (File Header / Configuration Header / Sequence Data) and
// M2-104-UM v1.1.2 (DCS / DCTPQ, Stream start/end, Flex time and channel voice).
// All packets are big endian. No device SysEx or MIDI-CI is executed on file import.
// Native channel voice words are persisted in the existing note/control model.
// Limits: this is one MIDI Clip sequence, not the MIDI Container format. The host
// supports one project tempo/meter; import reports omitted later tempo changes or
// unsupported setup (no automatic device negotiation). At equal timestamps the
// editor model stores notes and controls separately; export orders note releases,
// ordinary controllers, attacks, then per-note expression, not arbitrary source
// packet ordering. Export quantizes times to 1/57600 quarter-note resolution.
// Standards: https://midi.org/midi-clip-file-specification-smf-midi-2-0
// https://midi.org/universal-midi-packet-ump-and-midi-2-0-protocol-specification
enum MIDIClipFile {
    private static let magic = Array("SMF2CLIP".utf8)
    private static let clock: UInt32 = 0x00400000
    private static let resolution: UInt32 = 0x00300000
    private static let start: UInt32 = 0xF0200000
    private static let end: UInt32 = 0xF0210000
    private static let maxDelta: Int64 = 0xFFFFF
    private static let exportTPQ: Int64 = 57600   // divisible by 24 / 480 / 960 / 1920
    static let beatLimit: Double = 9999 * 16
    static let eventLimit = 250_000

    enum ClipError: LocalizedError {
        case malformed, tooLarge, unsupportedPerformance
        var errorDescription: String? {
            switch self {
            case .malformed: return "The MIDI 2.0 clip has invalid packet or timing data."
            case .tooLarge: return "The MIDI 2.0 clip exceeds the supported timeline or event limit."
            case .unsupportedPerformance: return "Export a deterministic MIDI performance (without note chance or cycle conditions)."
            }
        }
    }
    static func matches(_ data: Data) -> Bool { data.prefix(magic.count).elementsEqual(magic) }

    private struct WordReader {
        let bytes: [UInt8]
        var at = 8
        mutating func read() throws -> UInt32 {
            guard at <= bytes.count - 4 else { throw ClipError.malformed }
            let a = UInt32(bytes[at]) << 24
            let b = UInt32(bytes[at+1]) << 16
            let c = UInt32(bytes[at+2]) << 8
            let d = UInt32(bytes[at+3])
            at += 4
            return a | b | c | d
        }
        // UMP Table 2: each message type has a fixed word count even if reserved.
        static func words(_ first: UInt32) -> Int {
            switch first >> 28 {
            case 0, 1, 2, 6, 7: return 1
            case 3, 4, 8, 9, 10: return 2
            case 11, 12: return 3
            default: return 4
            }
        }
    }

    static func parse(_ data: Data) throws -> MIDIFile {
        guard matches(data), data.count >= 8, data.count % 4 == 0 else { throw ClipError.malformed }
        guard data.count <= Int(ImportLimits.maxBytes(.midi)) else { throw ClipError.tooLarge }
        var r = WordReader(bytes: Array(data))
        var file = MIDIFile()
        file.nativeClip = true
        var tpq: Int64 = 0, ticks: Int64 = 0
        var began = false, ended = false, previousClock = false, hasClock = false
        var origin: Int64 = 0, count = 0
        var unsupported = false, profileSetup = false, unpaired = false, zeroLength = false
        struct Attack { let tick: Int64; let voice: UMPVoice }
        var held: [Int: [Attack]] = [:]
        var notes: [Int: [MidiNote]] = [:], controls: [Int: [MidiControl]] = [:]
        func beat(_ tick: Int64) -> Double { Double(max(0, tick - origin)) / Double(max(1, tpq)) }
        func noteKey(_ v: UMPVoice) -> Int { (Int(v.group) * 16 + Int(v.channel)) * 128 + Int(v.index) }
        func close(_ attack: Attack, _ off: UMPVoice, _ at: Int64) {
            // A zero-length event pair cannot make an audible editable region note.
            guard at > attack.tick else { zeroLength = true; return }
            let on = attack.voice, b = on.projection
            var n = MidiNote(pitch: Int(on.index), startBeats: beat(attack.tick),
                             lengthBeats: Double(at - attack.tick) / Double(tpq), velocity: Int(b.2))
            n.channel = on.channel + 1
            n.midi2OnWord0 = on.word0; n.midi2OnWord1 = on.word1
            n.midi2OffWord0 = off.word0; n.midi2OffWord1 = off.word1
            notes[noteKey(on) / 128, default: []].append(n)
        }

        while r.at < r.bytes.count {
            count += 1
            guard count <= eventLimit else { throw ClipError.tooLarge }
            let w = try r.read(), size = WordReader.words(w)
            let w1: UInt32 = size >= 2 ? try r.read() : 0
            let w2: UInt32 = size >= 3 ? try r.read() : 0
            let w3: UInt32 = size == 4 ? try r.read() : 0
            // Profile setup arrives before DCTPQ; do not perform device negotiation.
            if tpq == 0 && (w >> 28 == 3 || w >> 28 == 5) && !hasClock {
                profileSetup = true
                continue
            }
            if w & 0xFFF00000 == clock {
                guard !previousClock else { throw ClipError.malformed }
                let delta = Int64(w & 0xFFFFF)
                guard tpq != 0 || delta == 0 else { throw ClipError.malformed }
                ticks += delta
                if tpq > 0, Double(ticks) / Double(tpq) > beatLimit { throw ClipError.tooLarge }
                previousClock = true; hasClock = true
                continue
            }
            if w & 0xFFFF0000 == resolution {
                guard tpq == 0, previousClock, ticks == 0, w & 0xFFFF != 0 else { throw ClipError.malformed }
                tpq = Int64(w & 0xFFFF)
                previousClock = false
                continue
            }
            guard tpq > 0, hasClock else { throw ClipError.malformed }
            let hadClock = previousClock
            previousClock = false
            if w == 0 { continue } // Null permits a new clock after a long silence.
            if w == start || w == end {
                guard size == 4, w1 == 0, w2 == 0, w3 == 0, hadClock else { throw ClipError.malformed }
                if w == start {
                    guard !began else { throw ClipError.malformed }
                    began = true; origin = ticks
                } else {
                    guard began, r.at == r.bytes.count else { throw ClipError.malformed }
                    ended = true
                }
                continue
            }
            if w & 0xF0FFFFFF == 0xD0100000, w1 > 0 {
                let at = began ? beat(ticks) : 0
                if file.tempos.last?.beat == at { file.tempos.removeLast() }
                file.tempos.append(.init(beat: at, bpm: 6_000_000_000 / Double(w1)))
                continue
            }
            if w & 0xF0FFFFFF == 0xD0100001 {
                let numerator = Int((w1 >> 24) & 255), power = Int((w1 >> 16) & 255)
                if numerator > 0, (0...6).contains(power) {
                    let at = began ? beat(ticks) : 0
                    if file.meters.last?.beat == at { file.meters.removeLast() }
                    file.meters.append(.init(beat: at, numerator: numerator, denominator: 1 << power))
                } else { unsupported = true }
                continue
            }
            let voice: UMPVoice?
            switch w >> 28 {
            case 4:
                guard let native = UMPVoice(word0: w, word1: w1) else { throw ClipError.malformed }
                voice = native
            case 2:
                let status = UInt8(truncatingIfNeeded: w >> 16)
                let d1 = UInt8(truncatingIfNeeded: w >> 8), d2 = UInt8(truncatingIfNeeded: w)
                guard d1 < 128, d2 < 128, status >= 0x80, status < 0xF0 else { throw ClipError.malformed }
                voice = UMPVoice.fromLegacy(status: status, data1: d1, data2: d2, group: UInt8((w >> 24) & 15))
            default: unsupported = true; continue
            }
            guard let v = voice else { unsupported = true; continue }
            if v.isNoteOn || v.isNoteOff {
                guard began else { unsupported = true; continue }
                let key = noteKey(v)
                if v.isNoteOn {
                    guard (held[key]?.count ?? 0) < 128 else { throw ClipError.tooLarge }
                    held[key, default: []].append(Attack(tick: ticks, voice: v))
                } else if held[key]?.isEmpty == false {
                    let attack = held[key]!.removeFirst()
                    close(attack, v, ticks)
                } else { unpaired = true }
            } else if let c = MidiControl.from(voice: v, beat: began ? beat(ticks) : 0) {
                controls[Int(v.group) * 16 + Int(v.channel), default: []].append(c)
            } else { unsupported = true }
        }
        guard began, ended else { throw ClipError.malformed }
        for key in held.keys.sorted() {
            for attack in held[key] ?? [] {
                unpaired = true
                close(attack, attack.voice.noteOff(), ticks)
            }
        }
        let length = beat(ticks)
        let keys = Set(notes.keys).union(controls.keys).sorted()
        for key in keys {
            let channel = key % 16 + 1, group = key / 16 + 1
            let sorted = (notes[key] ?? []).enumerated().sorted {
                $0.element.startBeats == $1.element.startBeats ? $0.offset < $1.offset : $0.element.startBeats < $1.element.startBeats
            }.map(\.element)
            let title = keys.count > 1 ? "G \(group) CH \(channel)" : ""
            file.parts.append(.init(name: title, channel: channel, notes: sorted, controls: controls[key] ?? [], clipLengthBeats: length))
        }
        guard !file.parts.isEmpty else { throw MIDIFile.ReadError.noNotes }
        if profileSetup { file.importNotices.append("FILE PROFILE SETUP NOT APPLIED") }
        if unsupported { file.importNotices.append("UNSUPPORTED DEVICE OR META EVENTS OMITTED") }
        if unpaired { file.importNotices.append("UNPAIRED NOTES REPAIRED") }
        if zeroLength { file.importNotices.append("ZERO LENGTH NOTES OMITTED") }
        return file
    }

    /// Write one deterministic sequence, independent of the receiver's MIDI 1.0 support.
    /// Exact note attributes, release velocity, UMP group/channel, 32-bit controllers and
    /// per-note expression survive. An edited note's projected pitch/velocity reconciles
    /// with its native words exactly the same way as the host.
    static func encode(notes: [MidiNote], controls: [MidiControl], lengthBeats: Double,
                       tempo: Double, numerator: Int, denominator: Int) throws -> Data {
        guard lengthBeats.isFinite, lengthBeats > 0, lengthBeats <= beatLimit,
              tempo.isFinite, tempo > 1.4, tempo < 1_000, (1...255).contains(numerator),
              (1...64).contains(denominator), denominator.nonzeroBitCount == 1 else { throw ClipError.malformed }
        guard notes.count <= eventLimit / 4, controls.count <= eventLimit / 4 else { throw ClipError.tooLarge }
        func tick(_ beat: Double) throws -> Int64 {
            guard beat.isFinite, beat >= 0, beat <= lengthBeats + 1e-9 else { throw ClipError.malformed }
            return Int64((max(0, beat) * Double(exportTPQ)).rounded())
        }
        let endTick = try tick(lengthBeats)
        guard endTick > 0 else { throw ClipError.malformed }
        struct Event { let tick: Int64; let priority: Int; let voice: UMPVoice; let order: Int }
        var events: [Event] = []
        for n in notes where !n.isMuted {
            guard n.chance.map({ $0 == 1 }) ?? true, n.repeatEvery == nil, n.repeatPass == nil else { throw ClipError.unsupportedPerformance }
            guard (0...127).contains(n.pitch), (0...127).contains(n.velocity),
                  (1...16).contains(Int(n.channel ?? 1)), n.lengthBeats.isFinite, n.lengthBeats >= 0 else { throw ClipError.malformed }
            let at = try tick(n.startBeats), naturalEnd = try tick(n.endBeats)
            guard at < endTick else { continue }
            let stop = min(endTick, max(at + 1, naturalEnd))
            let recorded = n.midi2OnWord0.flatMap { a in n.midi2OnWord1.flatMap { b in UMPVoice(word0: a, word1: b) } }
            let ch = (n.channel ?? recorded.map { $0.channel + 1 } ?? 1) - 1
            let pitch = UInt8(n.pitch), velocity = UInt8(max(1,n.velocity))
            let attack = recorded.flatMap { $0.isNoteOn ? $0.reconciled(status: 0x90 | ch, data1: pitch, data2: velocity) : nil }
                ?? UMPVoice.fromLegacy(status: 0x90 | ch, data1: pitch, data2: velocity)
            guard let on = attack else { throw ClipError.malformed }
            let storedOff = n.midi2OffWord0.flatMap { a in n.midi2OffWord1.flatMap { b in UMPVoice(word0: a, word1: b) } }
            let off = storedOff.flatMap { $0.isNoteOff && $0.group == on.group ? $0.withPitch(pitch).withChannel(ch) : nil } ?? on.noteOff()
            events.append(Event(tick: at, priority: 2, voice: on, order: events.count))
            events.append(Event(tick: stop, priority: 0, voice: off, order: events.count))
        }
        for c in controls {
            guard c.validProjectValue else { throw ClipError.malformed }
            let at = try tick(c.beat), b = c.bytes
            guard let v = c.voice ?? UMPVoice.fromLegacy(status:b.0,data1:b.1,data2:b.2) else { throw ClipError.malformed }
            // Ordinary controller setup precedes attack; per-note expression follows it.
            let priority = v.isNoteAddressed ? 3 : 1
            events.append(Event(tick: at, priority: priority, voice: v, order: events.count))
        }
        events.sort {
            if $0.tick != $1.tick { return $0.tick < $1.tick }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.order < $1.order
        }
        var data = Data(magic)
        func append(_ words: UInt32...) {
            for w in words {
                data.append(UInt8(truncatingIfNeeded: w >> 24)); data.append(UInt8(truncatingIfNeeded: w >> 16))
                data.append(UInt8(truncatingIfNeeded: w >> 8)); data.append(UInt8(truncatingIfNeeded: w))
            }
        }
        append(clock, resolution | UInt32(exportTPQ), clock, start, 0, 0, 0)
        append(clock, 0xD0100000, UInt32((6_000_000_000 / tempo).rounded()), 0, 0)
        append(clock, 0xD0100001, UInt32(numerator) << 24 | UInt32(denominator.trailingZeroBitCount) << 16 | 8 << 8, 0, 0)
        var last: Int64 = 0
        func seek(_ tick: Int64) {
            while tick - last > maxDelta {
                append(clock | UInt32(maxDelta), 0)
                last += maxDelta
            }
            append(clock | UInt32(tick - last))
            last = tick
        }
        for e in events {
            seek(e.tick)
            append(e.voice.word0, e.voice.word1)
        }
        seek(endTick); append(end, 0, 0, 0)
        guard data.count <= Int(ImportLimits.maxBytes(.midi)), data.count / 4 <= eventLimit else { throw ClipError.tooLarge }
        return data
    }
}
