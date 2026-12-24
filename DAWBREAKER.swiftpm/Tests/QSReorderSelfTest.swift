// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test (R QS REORDER): slice Reorder, the face's graphs, the Recorder's live peaks
//
// Reorder: the keys play the slices in a saved order (slice starts, Start Key first); markers and
// the sample are untouched; a new slice joins the end in time order; a moved marker keeps its
// place; the order saves; the voice plays the reordered slice on each key; Slices to MIDI lays the
// keyed slices end to end. The drawers' graphs follow the voice's own laws (envelope fall, pitch
// envelope, LFO shapes, the TPT filter's response). The live take's peaks are the real input's.

enum QSReorderSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        var p = QSPatch()
        p.mode = .slice; p.sliceMode = .manual; p.slices = [0.25, 0.5, 0.75]; p.sliceStartKey = 24
        p.sanitize()
        if p.isReordered || p.keyToSlice != [0, 1, 2, 3] || p.keyStarts != p.sliceStarts { f.append("no order: key i plays slice i") }

        // Apply: keys play 4 3 2 1.
        p.sliceOrder = p.sliceStarts.reversed()
        p.sanitize()
        if !p.isReordered || p.keyToSlice != [3, 2, 1, 0] { f.append("the saved order maps the keys (\(p.keyToSlice))") }
        if p.keyIndex(ofSlice: 0) != 3 || p.sliceToKey != [3, 2, 1, 0] { f.append("a slice knows the key it plays on (\(p.sliceToKey))") }
        if p.slices != [0.25, 0.5, 0.75] { f.append("Reorder leaves the markers where they are") }
        if let d = try? JSONEncoder().encode(p), let back = try? JSONDecoder().decode(QSPatch.self, from: d) {
            if back.keyToSlice != [3, 2, 1, 0] { f.append("the order saves with the song") }
        } else { f.append("the patch must encode") }

        // A new slice joins the end, in time order; a dragged marker keeps its key.
        var q = p
        q.slices = [0.25, 0.5, 0.6, 0.75]
        q.sanitize()
        if q.keyToSlice != [4, 2, 1, 0, 3] { f.append("a new slice plays on the next free key (\(q.keyToSlice))") }
        var m = p
        m.moveSliceStart(from: 0.5, to: 0.55); m.slices = [0.25, 0.55, 0.75]
        m.sanitize()
        if m.keyToSlice != [3, 2, 1, 0] { f.append("a moved marker keeps its slice's key (\(m.keyToSlice))") }
        var back = p
        back.sliceOrder = back.sliceStarts
        back.sanitize()
        if back.isReordered || !back.sliceOrder.isEmpty { f.append("the time order saves as no order") }

        // The voice: a 0 … 1 ramp in four slices; the first key plays the last slice.
        let n = 4_000
        let first = render(order: [3, 2, 1, 0], note: 24, n: n)
        if !(first > 0.74 && first < 0.8) { f.append("key 1 plays slice 4 after Reorder (\(first))") }
        let plain = render(order: [], note: 24, n: n)
        if !(plain >= 0 && plain < 0.05) { f.append("key 1 plays slice 1 without Reorder (\(plain))") }
        if !QSRuntime(buffer: nil, sliceFrames: [0, 10], sliceOrder: [0, 5]).sliceOrder.isEmpty { f.append("a bad order is never played") }

        // Slices to MIDI: keys in order, each slice's own length, end to end.
        var s = QSPatch()
        s.mode = .slice; s.sliceMode = .manual; s.slices = [0.5, 0.75]; s.sliceStartKey = 36
        s.sliceOrder = [0.75, 0, 0.5]; s.sanitize()
        let notes = QSSliceMIDI.notes(s, sampleSeconds: 2, songTempo: 120)    // 4 beats
        if notes.map(\.pitch) != [36, 37, 38] || notes.map(\.startBeats) != [0, 1, 3] || notes.map(\.lengthBeats) != [1, 2, 1] {
            f.append("the MIDI region plays the slices as reordered (\(notes))")
        }

        // Graphs: the voice's laws.
        if abs(QSGraph.decay(from: 1, to: 0, t: 0.5, time: 0.5) - exp(-4.6)) > 1e-9 { f.append("a decay falls to 1 % in its time") }
        if abs(QSGraph.pitchEnvelope(depth: 12, time: 1, t: 0) - 12) > 1e-9 || QSGraph.pitchEnvelope(depth: 12, time: 0, t: 0) != 0 { f.append("the pitch envelope starts at its depth") }
        if QSGraph.lfo(.triangle, phase: 0.25, hold: 0) != 1 || QSGraph.lfo(.square, phase: 0.75, hold: 0) != -1 || QSGraph.lfo(.sampleHold, phase: 0.3, hold: 0.4) != 0.4 {
            f.append("the LFO shapes")
        }
        let lp12 = QSGraph.filterDB(.lp12Lush, cutoff: 1_000, resonance: 0, hz: 1_000, sampleRate: 48_000)
        let lp24 = QSGraph.filterDB(.lp24, cutoff: 1_000, resonance: 0, hz: 1_000, sampleRate: 48_000)
        if abs(lp12 + 6.0206) > 0.01 || abs(lp24 + 9.0309) > 0.01 { f.append("the filter at its cutoff (\(lp12), \(lp24))") }
        if QSGraph.filterDB(.lp12Lush, cutoff: 1_000, resonance: 0.9, hz: 1_000, sampleRate: 48_000) < 10 { f.append("resonance peaks at the cutoff") }
        if QSGraph.filterDB(.hp24, cutoff: 1_000, resonance: 0, hz: 100, sampleRate: 48_000) > -70 { f.append("a 24 dB high-pass falls away below its cutoff") }
        if abs(QSGraph.filterDB(.lp12Lush, cutoff: 1_000, resonance: 0, hz: 20, sampleRate: 48_000)) > 0.01 { f.append("a low-pass passes the lows") }
        if QSGraph.filterDB(.notch, cutoff: 1_000, resonance: 0, hz: 1_000, sampleRate: 48_000) > -100 { f.append("the notch takes out its frequency") }

        // The take's live peaks: the loudest of each 256 frames, added as the take grows.
        var peaks = QSRecordPeaks()
        var l = [Float](repeating: 0.1, count: 600), r = [Float](repeating: -0.2, count: 600)
        l[300] = -0.9
        peaks.take(left: l, right: r, rate: 48_000)
        if peaks.left != [0.1, 0.9] || peaks.right != [0.2, 0.2] { f.append("peaks are the loudest sample of each stride (\(peaks.left))") }
        l += [Float](repeating: 0.5, count: 200); r += [Float](repeating: 0.5, count: 200)
        peaks.take(left: l, right: r, rate: 48_000)
        if peaks.left.count != 3 || peaks.left[2] != 0.5 || abs(peaks.seconds - 768.0 / 48_000) > 1e-12 { f.append("the peaks grow with the take") }
        return f
    }

    /// Which part of a 0 … 1 ramp in four slices key 1 plays first, with the keys in `order`
    /// (the voice's output over its output on a flat 1.0 sample, past the fade-in).
    private static func render(order: [Int], note: Int, n: Int) -> Float {
        let ramp = firstPeak(order: order, note: note, n: n) { Float($0) / Float(n) }
        let flat = firstPeak(order: order, note: note, n: n) { _ in 1 }
        return ramp / max(flat, 1e-6)
    }

    private static func firstPeak(order: [Int], note: Int, n: Int, sample: (Int) -> Float) -> Float {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n { l[i] = sample(i); r[i] = l[i] }
        let buffer = ClipBuffer(frames: n, left: l, right: r)
        var p = QSPatch()
        p.mode = .slice; p.sliceMode = .manual; p.sliceStartKey = 24
        p.ampEnv.attack = 0; p.ampEnv.release = 0
        let e = QuickSamplerEngine()
        let block = 128
        e.prepare(sampleRate: 48_000, maximumFrames: block, clock: HostClockBox())
        e.publish(QSParams(p, frames: n), runtime: QSRuntime(buffer: buffer, sliceFrames: [0, 1_000, 2_000, 3_000], sliceOrder: order))
        let ol = UnsafeMutablePointer<Float>.allocate(capacity: block), or = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { ol.deallocate(); or.deallocate() }
        let events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(note), b2: 127)]
        events.withUnsafeBufferPointer { e.render(StereoBlock(left: ol, right: or, frames: block), midi: $0.baseAddress!, midiCount: 1) }
        return ol[64]
    }
}
