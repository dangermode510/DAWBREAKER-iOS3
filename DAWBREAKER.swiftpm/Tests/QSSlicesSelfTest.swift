// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test (R SAMPLER SLICES): per-slice reverse, slices to MIDI, Trim Silence
//
// Runs the real voice engine (Engine/QuickSamplerDSP.swift) on a rising ramp: a reversed slice
// plays from its end down, the others up, and the global REVERSE flips both. Slices become one
// note per slice at the right beats (song tempo, or the sample's own with Follow Tempo); the
// MIDI file written for the drag reads back with its tempo and notes. Trim Silence finds the
// sound's edges at −60 dBFS.

enum QSSlicesSelfTest {
    static func failures() -> [String] {
        var f: [String] = []

        // Reverse Slice: toggled by its start, pruned when the slice has gone.
        var p = QSPatch()
        p.mode = .slice; p.sliceMode = .manual; p.slices = [0.25, 0.5, 0.75]
        p.toggleSliceReverse(0.5)
        if !p.sliceReversed(0.5) || p.sliceReversed(0.25) { f.append("REVERSE SLICE flips only its slice") }
        p.toggleSliceReverse(0.5)
        if p.sliceReversed(0.5) { f.append("REVERSE SLICE again plays it forwards") }
        p.toggleSliceReverse(0.75)
        p.slices = [0.25, 0.5]
        p.toggleSliceReverse(0.25)
        if p.reversedSlices.contains(where: { abs($0 - 0.75) < 1e-9 }) { f.append("a slice that has gone loses its reverse") }
        if let d = try? JSONEncoder().encode(p), let back = try? JSONDecoder().decode(QSPatch.self, from: d) {
            if !back.sliceReversed(0.25) { f.append("REVERSE SLICE must save with the patch") }
        } else { f.append("the patch must encode") }

        // The voice: a ramp 0 … 1 over 4,000 frames, four slices of 1,000; slice 2 reversed.
        let n = 4_000
        let ramp = render(slices: [0, 1_000, 2_000, 3_000], reversed: [false, true, false, false], globalReverse: false, note: 25, frames: 900, n: n)
        let fwd = render(slices: [0, 1_000, 2_000, 3_000], reversed: [false, true, false, false], globalReverse: false, note: 26, frames: 900, n: n)
        if !(falls(ramp) && ramp.first.map { $0 > 0.45 } == true) { f.append("a reversed slice plays from its end down (first \(ramp.first ?? -1))") }
        if !(rises(fwd) && fwd.first.map { $0 >= 0.49 && $0 < 0.55 } == true) { f.append("a slice not reversed plays up from its start (first \(fwd.first ?? -1))") }
        let both = render(slices: [0, 1_000, 2_000, 3_000], reversed: [false, true, false, false], globalReverse: true, note: 25, frames: 900, n: n)
        if !rises(both) { f.append("REVERSE with REVERSE SLICE plays forwards") }

        // Slices to MIDI: one note per slice; beats from the song's tempo or the sample's.
        var s = QSPatch()
        s.mode = .slice; s.sliceMode = .manual; s.slices = [0.25, 0.5, 0.75]; s.sliceStartKey = 24
        let notes = QSSliceMIDI.notes(s, sampleSeconds: 2, songTempo: 120)   // 2 s at 120 = 4 beats
        if notes.map(\.pitch) != [24, 25, 26, 27] || notes.map(\.startBeats) != [0, 1, 2, 3] || notes.contains(where: { abs($0.lengthBeats - 1) > 1e-9 }) {
            f.append("slices become one note a slice where it starts (\(notes))")
        }
        s.followTempo = true; s.originalTempo = 90
        if let last = QSSliceMIDI.notes(s, sampleSeconds: 2, songTempo: 120).last, abs(last.startBeats - 2.25) > 1e-9 { f.append("Follow Tempo places the slices on the sample's own beats") }
        s.followTempo = false; s.start = 0.25
        if QSSliceMIDI.notes(s, sampleSeconds: 2, songTempo: 120).first?.startBeats != 0 || QSSliceMIDI.notes(s, sampleSeconds: 2, songTempo: 120).count != 3 { f.append("the first slice starts the region at the start marker") }
        var classic = s; classic.mode = .classic
        if !QSSliceMIDI.notes(classic, sampleSeconds: 2, songTempo: 120).isEmpty { f.append("only slice mode makes notes") }

        // The MIDI file: header, 480 ticks a beat, the tempo, every note on and off.
        let file = [UInt8](QSSliceMIDI.file(notes, tempo: 120, name: "Break Slices"))
        if Array(file.prefix(4)) != Array("MThd".utf8) || file[12] != 0x01 || file[13] != 0xE0 { f.append("the MIDI file's header (480 ticks a beat)") }
        if let read = readNotes(file) {
            if abs(read.tempo - 120) > 0.01 { f.append("the MIDI file's tempo (\(read.tempo))") }
            if read.notes.map(\.0) != [24, 25, 26, 27] || read.notes.map(\.1) != [0, 480, 960, 1_440] || read.notes.map(\.2) != [480, 960, 1_440, 1_920] {
                f.append("the MIDI file's notes (\(read.notes))")
            }
        } else { f.append("the MIDI file must read back") }

        // Trim Silence: 1,000 frames of near-silence each side of the sound.
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        for i in 0..<n { l[i] = (1_000..<3_000).contains(i) ? 0.5 : 0.0005; r[i] = l[i] }
        if let a = QSSliceMIDI.audibleRange(left: l, right: r, frames: n) {
            if abs(a.start - 0.25) > 1e-9 || abs(a.end - 0.75) > 1e-9 { f.append("Trim Silence finds the sound's edges (\(a))") }
        } else { f.append("Trim Silence must find the sound") }
        for i in 0..<n { l[i] = 0; r[i] = 0 }
        if QSSliceMIDI.audibleRange(left: l, right: r, frames: n) != nil { f.append("Trim Silence leaves silence alone") }
        return f
    }

    private static func rises(_ x: [Float]) -> Bool { zip(x, x.dropFirst()).allSatisfy { $1 >= $0 - 1e-4 } && (x.last ?? 0) > (x.first ?? 0) }
    private static func falls(_ x: [Float]) -> Bool { zip(x, x.dropFirst()).allSatisfy { $1 <= $0 + 1e-4 } && (x.last ?? 0) < (x.first ?? 0) }

    /// The left channel of `note` on a 0 … 1 ramp sliced at `slices` (the first `frames` frames,
    /// divided back to the ramp's value by the voice's level on the first frame of a flat run).
    private static func render(slices: [Int], reversed: [Bool], globalReverse: Bool, note: Int, frames: Int, n: Int) -> [Float] {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n { l[i] = Float(i) / Float(n); r[i] = l[i] }
        let buffer = ClipBuffer(frames: n, left: l, right: r)
        var p = QSPatch()
        p.mode = .slice; p.sliceMode = .manual; p.reverse = globalReverse; p.sliceStartKey = 24
        p.ampEnv.attack = 0; p.ampEnv.release = 0
        let e = QuickSamplerEngine()
        let block = 128
        e.prepare(sampleRate: 48_000, maximumFrames: block, clock: HostClockBox())
        e.publish(QSParams(p, frames: n), runtime: QSRuntime(buffer: buffer, sliceFrames: slices, sliceReversed: reversed))
        let ol = UnsafeMutablePointer<Float>.allocate(capacity: block), or = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { ol.deallocate(); or.deallocate() }
        var out: [Float] = []
        let events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(note), b2: 127)]
        var t = 0
        while t < frames {
            let count = t == 0 ? 1 : 0
            events.withUnsafeBufferPointer { e.render(StereoBlock(left: ol, right: or, frames: block), midi: $0.baseAddress!, midiCount: count) }
            for i in 0..<block { out.append(ol[i]) }
            t += block
        }
        // Skip the first frames (the slice's click-free fade-in); the shape is what's checked.
        return Array(out[16..<min(frames, out.count)])
    }

    /// Reads a format 0 file's tempo and notes (pitch, on tick, off tick).
    private static func readNotes(_ b: [UInt8]) -> (tempo: Double, notes: [(Int, Int, Int)])? {
        guard b.count > 22, Array(b[14..<18]) == Array("MTrk".utf8) else { return nil }
        var i = 22, tick = 0, tempo = 0.0, status: UInt8 = 0
        var open: [Int: Int] = [:], notes: [(Int, Int, Int)] = []
        func vlq() -> Int { var v = 0; while i < b.count { let c = b[i]; i += 1; v = (v << 7) | Int(c & 0x7F); if c & 0x80 == 0 { break } }; return v }
        while i < b.count {
            tick += vlq()
            guard i < b.count else { break }
            if b[i] == 0xFF {
                let type = b[i + 1]; i += 2
                let len = vlq()
                if type == 0x51, len == 3 { tempo = 60_000_000 / Double(Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2])) }
                i += len
                if type == 0x2F { break }
                continue
            }
            if b[i] & 0x80 != 0 { status = b[i]; i += 1 }
            let key = Int(b[i]), vel = Int(b[i + 1]); i += 2
            if status & 0xF0 == 0x90 && vel > 0 { open[key] = tick } else if let on = open.removeValue(forKey: key) { notes.append((key, on, tick)) }
        }
        return (tempo, notes.sorted { $0.1 < $1.1 })
    }
}
