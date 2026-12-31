// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: reading MIDI files and placing them (R MIDI FILE)
//
// Model/MIDIFile.swift: formats 0 and 1, running status, note-on velocity 0 as note-off, held
// notes closed at the track's end, controls, names, tempo and meter, SMPTE timing, the RIFF
// wrapper, cut-short and non-MIDI files; then `MIDIFileImport.plan` for Import Tempo and Match
// Project Tempo. Pure Foundation, so tools/midifile/check.sh runs these lines on Linux too.

enum MIDIFileSelfTest {
    // MARK: Building test files

    static func vlq(_ v: Int) -> [UInt8] {
        var out = [UInt8(v & 0x7F)], x = v >> 7
        while x > 0 { out.insert(UInt8(x & 0x7F) | 0x80, at: 0); x >>= 7 }
        return out
    }
    static func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        let n = body.count
        return cat(Array(id.utf8), [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)], body)
    }
    static func header(format: Int, tracks: Int, division: UInt16) -> [UInt8] {
        chunk("MThd", [0, UInt8(format), 0, UInt8(tracks), UInt8(division >> 8), UInt8(division & 0xFF)])
    }
    static func meta(_ delta: Int, _ type: UInt8, _ body: [UInt8]) -> [UInt8] { cat(vlq(delta), [0xFF, type], vlq(body.count), body) }
    static func name(_ s: String) -> [UInt8] { meta(0, 0x03, Array(s.utf8)) }
    static func tempo(_ delta: Int, bpm: Double) -> [UInt8] {
        let us = Int((60_000_000 / bpm).rounded())
        return meta(delta, 0x51, [UInt8(us >> 16 & 0xFF), UInt8(us >> 8 & 0xFF), UInt8(us & 0xFF)])
    }
    static let end: [UInt8] = [0, 0xFF, 0x2F, 0]
    /// Joins byte runs (plain `+` chains of literals type-check too slowly).
    static func cat(_ runs: [UInt8]...) -> [UInt8] { runs.flatMap { $0 } }

    /// Format 1, 480 per quarter: a conductor (128 BPM, 3/4, a later 140 BPM), "Bass" (running
    /// status, velocity-0 offs, a sustain pedal, a bend) and "Keys" (a chord, a note never let go).
    static func song() -> Data {
        let conductor = cat(name("Song"), tempo(0, bpm: 128), meta(0, 0x58, [3, 2, 24, 8]), tempo(1920, bpm: 140), end)
        let bass = cat(name("Bass"),
                       vlq(0), [0x90, 36, 100], vlq(480), [36, 0],          // running status: on, then on-vel-0 = off
                       vlq(0), [38, 90], vlq(240), [38, 0],
                       vlq(0), [0xB0, 64, 127], vlq(0), [0xE0, 0, 0x50],
                       end)
        let keys = cat(name("Keys"),
                       vlq(960), [0x91, 60, 80], vlq(0), [0x91, 64, 81], vlq(960), [0x81, 60, 0], vlq(0), [0x81, 64, 0],
                       vlq(0), [0x91, 67, 70],                              // never let go: ends with the track
                       vlq(480), [0xFF, 0x2F, 0])
        return Data(cat(header(format: 1, tracks: 3, division: 480), chunk("MTrk", conductor), chunk("MTrk", bass), chunk("MTrk", keys)))
    }

    static func run(_ check: (Bool, String) -> Void) {
        nativeClip(check)
        let near = { (a: Double, b: Double) in abs(a - b) < 1e-6 }

        // Format 1.
        guard let f = try? MIDIFile.parse(song()) else { check(false, "R MIDI FILE: a format 1 file must read"); return }
        let names: [String] = f.parts.map { $0.name }
        check(names == ["Bass", "Keys"], "R MIDI FILE: one part per track with notes, named from the file (conductor left out)")
        let bass = f.parts[0], keys = f.parts[1]
        check(bass.notes.count == 2 && bass.notes[0].pitch == 36 && near(bass.notes[0].lengthBeats, 1) && bass.notes[0].velocity == 100
              && bass.notes[1].pitch == 38 && near(bass.notes[1].startBeats, 1) && near(bass.notes[1].lengthBeats, 0.5),
              "R MIDI FILE: running status and note-on velocity 0 read as notes on their beats")
        check(bass.controls.count == 2 && bass.controls[0].controller == MidiControl.sustain && bass.controls[0].value == 127
              && bass.controls[1].controller == MidiControl.pitchBend && bass.controls[1].value == 0x50 << 7,
              "R MIDI FILE: sustain pedal and pitch bend come across as the clip's controls")
        check(keys.channel == 2 && keys.notes.count == 3 && near(keys.notes[0].startBeats, 2) && keys.notes.map(\.pitch) == [60, 64, 67],
              "R MIDI FILE: a chord reads in pitch order on its channel")
        check(keys.notes.last.map { near($0.startBeats, 4) && near($0.lengthBeats, 1) } == true,
              "R MIDI FILE: a note never let go ends with its track")
        check(f.openingTempo.map { abs($0 - 128) < 0.01 } == true && f.laterTempoChanges == 1 && f.openingMeter?.numerator == 3 && f.openingMeter?.denominator == 4,
              "R MIDI FILE: the opening tempo, later changes and the time signature are read")

        // Format 0, two channels: split into parts.
        let one = cat(name("Groove"), vlq(0), [0x90, 48, 100], vlq(0), [0x99, 36, 110], vlq(240), [0x80, 48, 0], vlq(0), [0x89, 36, 0], end)
        let zero = try? MIDIFile.parse(Data(cat(header(format: 0, tracks: 1, division: 96), chunk("MTrk", one))))
        let zeroNames: [String]? = zero?.parts.map { $0.name }
        check(zeroNames == ["Groove CH 1", "Groove CH 10"] && zero.map { near($0.parts[1].notes[0].lengthBeats, 2.5) } == true,
              "R MIDI FILE: a format 0 file playing two channels becomes one part per channel")

        // Same key twice: first on, first off.
        let twice = cat(vlq(0), [0x90, 60, 100], vlq(96), [0x90, 60, 50], vlq(96), [0x80, 60, 0], vlq(96), [0x80, 60, 0], end)
        let t2 = try? MIDIFile.parse(Data(cat(header(format: 0, tracks: 1, division: 96), chunk("MTrk", twice))))
        check(t2.map { $0.parts[0].notes.count == 2 && near($0.parts[0].notes[0].lengthBeats, 2) && near($0.parts[0].notes[1].lengthBeats, 2) } == true,
              "R MIDI FILE: overlapping notes on one key pair oldest first")

        // RIFF wrapper, SMPTE timing.
        let plain = [UInt8](song())
        let riffBody = cat(Array("RMID".utf8), chunk("data", plain))
        let riff = cat(Array("RIFF".utf8), [UInt8(riffBody.count & 0xFF), UInt8(riffBody.count >> 8 & 0xFF), 0, 0], riffBody)
        check((try? MIDIFile.parse(Data(riff)))?.parts.count == 2, "R MIDI FILE: a RIFF-wrapped (RMID) file reads")
        let smpteTrack = cat(vlq(0), [0x90, 60, 100], vlq(25 * 40), [0x80, 60, 0], end)   // one second at 25 fps × 40
        let smpte = try? MIDIFile.parse(Data(cat(header(format: 0, tracks: 1, division: UInt16(0xE7) << 8 | 40), chunk("MTrk", smpteTrack))), smpteTempo: 90)
        check(smpte.map { $0.smpte && near($0.parts[0].notes[0].lengthBeats, 1.5) } == true,
              "R MIDI FILE: a frame-timed file turns seconds into beats at the given tempo")

        // Damaged and foreign files.
        let cut = Data(plain.prefix(plain.count - 30))
        check((try? MIDIFile.parse(cut)).map { !$0.parts.isEmpty } == true, "R MIDI FILE: a file cut short keeps what was read")
        check(MIDIFile.looksLikeMIDI(song()) && !MIDIFile.looksLikeMIDI(Data("RIFF....WAVEfmt ".utf8)), "R MIDI FILE: a MIDI file is told apart from audio")
        do { _ = try MIDIFile.parse(Data("hello".utf8)); check(false, "R MIDI FILE: text must not read as MIDI") }
        catch { check((error as? MIDIFile.ReadError) == .notMIDI, "R MIDI FILE: text is refused as not MIDI") }
        let empty = Data(cat(header(format: 1, tracks: 1, division: 480), chunk("MTrk", cat(tempo(0, bpm: 100), end))))
        do { _ = try MIDIFile.parse(empty); check(false, "R MIDI FILE: a file without notes must be refused") }
        catch { check((error as? MIDIFile.ReadError) == .noNotes, "R MIDI FILE: a file without notes says so") }
        for n in stride(from: 0, to: plain.count, by: 7) { _ = try? MIDIFile.parse(Data(plain.prefix(n))) }   // never traps
        var junk = plain
        for i in stride(from: 22, to: junk.count, by: 5) { junk[i] = junk[i] &+ 0x81 }
        _ = try? MIDIFile.parse(Data(junk))
        check(true, "R MIDI FILE: cut and scrambled files never crash the reader")

        // Placing: Import Tempo.
        let range: ClosedRange<Double> = 20...400
        let imp = MIDIFileImport.plan(f, fileName: "Song", choice: .importTempo, songTempo: 92, songBeatsPerBar: 4, tempoRange: range)
        check(imp.tempo == 128 && imp.beatsPerBar == 3, "R MIDI FILE: Import Tempo takes the file's opening tempo and n/4 time signature")
        let clipNames: [String] = imp.clips.map { $0.name }
        check(clipNames == ["Bass", "Keys"] && imp.clips.allSatisfy { near($0.lengthBeats.truncatingRemainder(dividingBy: 3), 0) }
              && near(imp.clips[1].lengthBeats, 6), "R MIDI FILE: clips are whole bars of the new time signature")
        check(imp.notes.contains { $0.contains("TEMPO CHANGES") }, "R MIDI FILE: tempo changes in the file are reported (the song has one tempo)")
        check(imp.clips[0].notes == f.parts[0].notes, "R MIDI FILE: Import Tempo keeps the notes on their beats")

        // Placing: Match Project Tempo.
        let match = MIDIFileImport.plan(f, fileName: "Song", choice: .matchProject, songTempo: 92, songBeatsPerBar: 4, tempoRange: range)
        check(match.tempo == nil && match.beatsPerBar == nil && match.notes.isEmpty, "R MIDI FILE: Match Project Tempo leaves the song's tempo and meter alone")
        check(match.clips[0].notes == f.parts[0].notes && near(match.clips[1].lengthBeats, 8),
              "R MIDI FILE: Match Project Tempo puts the notes on the same beats of the song's grid, whole 4/4 bars")

        // Edges.
        var fast = f; fast.tempos = [MIDIFile.TempoChange(beat: 0, bpm: 999)]; fast.meters = [MIDIFile.MeterChange(beat: 0, numerator: 6, denominator: 8)]
        let edge = MIDIFileImport.plan(fast, fileName: "Song", choice: .importTempo, songTempo: 120, songBeatsPerBar: 4, tempoRange: range)
        check(edge.tempo == 400 && edge.beatsPerBar == nil && edge.notes.contains { $0.contains("6/8") },
              "R MIDI FILE: tempos clamp to the song's range; a meter the song can't hold is reported, not taken")
        var bare = f; bare.tempos = []; bare.meters = []
        let none = MIDIFileImport.plan(bare, fileName: "Song", choice: .importTempo, songTempo: 120, songBeatsPerBar: 4, tempoRange: range)
        check(none.tempo == nil && none.notes.contains { $0.contains("NO TEMPO") }, "R MIDI FILE: a file without a tempo leaves the song's")
        var unnamed = f; unnamed.parts[0].name = ""; unnamed.parts[1].name = ""
        let takeNames: [String] = MIDIFileImport.plan(unnamed, fileName: "Take", choice: .matchProject, songTempo: 120, songBeatsPerBar: 4, tempoRange: range).clips.map { $0.name }
        check(takeNames == ["Take 1", "Take 2"],
              "R MIDI FILE: unnamed parts are named from the file")
        let same = MIDIFileImport.plan(f, fileName: "Song", choice: .importTempo, songTempo: 128, songBeatsPerBar: 3, tempoRange: range)
        check(same.tempo == nil && same.beatsPerBar == nil, "R MIDI FILE: a tempo / meter the song already has is no change")
    }
    /// Independent synthetic SMF2 bytes, not created by our own writer.
    static func nativeClip(_ check: (Bool, String) -> Void) {
        func file(_ words: [UInt32]) -> Data {
            var bytes = Data("SMF2CLIP".utf8)
            for word in words {
                for shift in [24, 16, 8, 0] { bytes.append(UInt8(truncatingIfNeeded: word >> shift)) }
            }
            return bytes
        }
        let fixture: [UInt32] = [
            0x00400000, 0x003001E0, 0x00400000, 0xF0200000, 0, 0, 0,
            0xD0100000, 50_000_000, 0, 0, 0xD0100001, 0x03020800, 0, 0,
            0x00400000, 0x42923C03, 0xA1237900,
            0x00400078, 0x42623C00, 0x91234567,
            0x00400078, 0x42B20100, 0xFEDCBA98,
            0x004000F0, 0x42823C03, 0x45697900,
            0x00400168, 0xF0210000, 0, 0, 0
        ]
        let data = file(fixture)
        guard let parsed = try? MIDIFile.parse(data), let part = parsed.parts.first,
              let note = part.notes.first else {
            check(false, "R MIDI2 CLIP: read the independent SMF2CLIP fixture"); return
        }
        check(parsed.nativeClip && MIDIFile.looksLikeMIDI(data) && parsed.parts.count == 1 && part.channel == 3,
              "R MIDI2 CLIP: MIDI 2.0 native group/channel")
        check(note.pitch == 60 && note.startBeats == 0 && note.lengthBeats == 1 &&
              note.midi2OnWord0 == 0x42923C03 && note.midi2OnWord1 == 0xA1237900 &&
              note.midi2OffWord0 == 0x42823C03 && note.midi2OffWord1 == 0x45697900,
              "R MIDI2 CLIP: exact attributes, attack and release velocity")
        check(part.controls.count == 2 && part.controls.allSatisfy { $0.validProjectValue } &&
              part.controls.first?.beat == 0.25 && part.controls.last?.beat == 0.5 &&
              part.controls.first?.umpWord1 == 0x91234567 && part.controls.last?.umpWord1 == 0xFEDCBA98,
              "R MIDI2 CLIP: per-note pitch and full 32-bit CC")
        let plan = MIDIFileImport.plan(parsed, fileName: "Native", choice: .importTempo, songTempo: 90,
                                       songBeatsPerBar: 4, tempoRange: 20...400)
        check(parsed.openingTempo == 120 && parsed.openingMeter?.numerator == 3 &&
              plan.clips.first?.lengthBeats == 1.75 && plan.clips.first?.controls == part.controls &&
              plan.clips.first?.notes == part.notes, "R MIDI2 CLIP: tempo, meter, native project clip and trailing silence")
        let round = try? MIDIClipFile.encode(notes: part.notes, controls: part.controls,
                                            lengthBeats: 1.75, tempo: 120, numerator: 3, denominator: 4)
        let reread = round.flatMap { try? MIDIFile.parse($0) }
        let n = reread?.parts.first?.notes.first
        check(n?.midi2OnWord0 == note.midi2OnWord0 && n?.midi2OnWord1 == note.midi2OnWord1 &&
              n?.midi2OffWord0 == note.midi2OffWord0 && n?.midi2OffWord1 == note.midi2OffWord1 &&
              n?.lengthBeats == note.lengthBeats && reread?.parts.first?.controls == part.controls &&
              reread?.endBeats == 1.75, "R MIDI2 CLIP: native words and position survive round trip")
        let long = try? MIDIClipFile.encode(notes: part.notes, controls: part.controls,
                                           lengthBeats: 100, tempo: 120, numerator: 3, denominator: 4)
        check(long.flatMap { try? MIDIFile.parse($0) }?.endBeats == 100,
              "R MIDI2 CLIP: long DCS gaps use Null UMPs")
        let legacy: [UInt32] = [0x00400000, 0x003001E0, 0x00400000, 0xF0200000, 0, 0, 0,
                                0x00400000, 0x21913C64, 0x22943E50,
                                0x004001E0, 0x21813C40, 0x22843E00,
                                0x00400000, 0xF0210000, 0, 0, 0]
        let converted = try? MIDIFile.parse(file(legacy))
        check(converted?.parts.count == 2 && converted?.parts.first?.notes.first?.velocity == 100 &&
              converted?.parts.first?.notes.first?.midi2OnWord0 == 0x41913C00 &&
              converted?.parts.first?.notes.first?.midi2OnWord1 == UInt32(UMPVoice.velocity(100)) << 16,
              "R MIDI2 CLIP: embedded MIDI 1.0 channel voice converts using the standard scaling")
        let invalid = [file(Array(fixture.dropLast())), file(fixture + [0]), file([0x00400000, 0x00300000])]
        check(invalid.allSatisfy { (try? MIDIFile.parse($0)) == nil },
              "R MIDI2 CLIP: missing end, trailing data and zero TPQ rejected")
        for i in 0..<data.count { _ = try? MIDIFile.parse(Data(data.prefix(i))) }
        for i in 8..<data.count { var changed = data; changed[i] ^= 0xFF; _ = try? MIDIFile.parse(changed) }
        check(true, "R MIDI2 CLIP: every truncation and single-byte corruption stays safe")
    }

}
