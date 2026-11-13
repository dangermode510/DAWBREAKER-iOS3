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
        var endBeats: Double { max(notes.map(\.endBeats).max() ?? 0, controls.last?.beat ?? 0) }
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
    static let extensions: Set<String> = ["mid", "midi", "smf", "kar", "rmi"]

    /// True when `data` starts like a MIDI file (or its RIFF wrapper).
    static func looksLikeMIDI(_ data: Data) -> Bool { headerOffset(data) != nil }

    /// Reads a whole file. `smpteTempo`: the tempo frame-timed files are turned into beats at.
    static func parse(_ data: Data, smpteTempo: Double = 120) throws -> MIDIFile {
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
            let length = max(barBeats, (part.endBeats / barBeats - 0.0001).rounded(.up) * barBeats)
            return Clip(name: name, notes: part.notes, controls: part.controls, lengthBeats: length)
        }
        return out
    }

    static func bpmText(_ t: Double) -> String {
        t == t.rounded() ? String(Int(t)) : String(format: "%.1f", t)
    }
}
