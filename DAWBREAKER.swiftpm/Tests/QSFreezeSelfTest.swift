// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test (R QS FREEZE): Q-Sampler's Freeze loop
//
// The real voice engine (Engine/QuickSamplerDSP.swift + Engine/QSFreeze.swift) on made sounds:
// - an 808-style tail (a falling-level sine with two partials): held for 8 s after the loop
//   end, the level holds within 0.5 dB, at the level the sample had at LOOP END (±1.5 dB),
//   with no dip across the melt, the same pitch as the sample, an octave up on a key 12 up;
// - noise (breath, a string section's bow noise): held 8 s, no stretch of the frozen sound
//   comes back (no 200 ms window matches any later one above 0.5 correlation), while Forward
//   on the same loop repeats exactly (the check would catch a loop);
// - reverse playback freezes at LOOP START; the key's release ends the voice;
// - Freeze saves with the patch; picking it on a whole-sound loop lands on the held body;
// - the CPU a frozen voice costs (reported; held under the 2 % budget for 8 voices).

enum QSFreezeSelfTest {
    static let rate = 48_000.0

    /// What the last run measured, for the check's report.
    nonisolated(unsafe) static var measured: [String] = []

    static func failures() -> [String] {
        var f: [String] = []
        measured = []

        // Saved with the patch.
        var saved = QSPatch(); saved.loop = .freeze
        if let data = try? JSONEncoder().encode(saved), let back = try? JSONDecoder().decode(QSPatch.self, from: data) {
            if back.loop != .freeze { f.append("Freeze saves with the patch") }
        } else { f.append("the patch encodes") }
        if QSLoopMode.freeze.repeats || !QSLoopMode.forward.repeats || QSLoopMode.freeze.title != "Freeze" { f.append("Freeze is a loop mode that does not go round") }

        // An 808-style tail: 50 Hz + 100 Hz, level falling 12 dB a second, 2 s.
        let frames = Int(rate * 2)
        let tail = Rig(n: frames) { i in
            let t = Double(i) / rate
            let env = pow(10, -12 * t / 20) * min(1, t / 0.002)
            return Float(env * (0.6 * sin(2 * .pi * 50 * t) + 0.25 * sin(2 * .pi * 100 * t + 0.3)))
        }
        defer { tail.free() }
        var p = QSPatch(); p.loop = .freeze; p.loopStart = 0.40; p.loopEnd = 0.45
        tail.publish(p)
        let endFrame = Int(0.45 * Double(frames)), meltFrame = Int(0.40 * Double(frames))
        let held = tail.run(note: 48, seconds: 10)
        // Level at LOOP END in the source vs the frozen sound.
        let sourceLevel = rms(tail.l, from: endFrame - 4800, count: 4800)
        var levels: [Double] = []
        var t0 = endFrame + 9600
        while t0 + 4800 <= held.count { levels.append(rms(held, from: t0, count: 4800)); t0 += 4800 }
        let db = levels.map { 20 * log10(max($0, 1e-9)) }
        if let lo = db.min(), let hi = db.max() {
            measured.append(String(format: "808 held 8 s: level swings %.2f dB", hi - lo))
            if hi - lo > 0.5 { f.append(String(format: "an 808 tail holds its level (swings %.2f dB over 8 s)", hi - lo)) }
            let off = 20 * log10(max(levels.reduce(0, +) / Double(levels.count), 1e-9) / max(sourceLevel, 1e-9))
            measured.append(String(format: "808 frozen level vs LOOP END: %+.2f dB", off))
            if abs(off) > 1.5 { f.append(String(format: "the frozen 808 plays at the level of LOOP END (%.2f dB off)", off)) }
        } else { f.append("the 808 tail sounds after LOOP END") }
        // No dip across the melt: 10 ms windows never drop more than 3 dB below the line from
        // the sample's level at LOOP START to the frozen level.
        do {
            let a = rms(held, from: meltFrame - 480, count: 480), b = rms(held, from: endFrame + 4800, count: 4800)
            var worst = 0.0
            var w = meltFrame
            while w + 480 <= endFrame + 4800 {
                let x = Double(min(max(w - meltFrame, 0), endFrame - meltFrame)) / Double(endFrame - meltFrame)
                let line = a + (b - a) * x
                worst = min(worst, 20 * log10(max(rms(held, from: w, count: 480), 1e-9) / max(line, 1e-9)))
                w += 480
            }
            measured.append(String(format: "deepest dip across the melt: %.2f dB", worst))
            if worst < -3 { f.append(String(format: "the melt into the freeze has no dip (%.1f dB)", worst)) }
        }
        // Pitch: the frozen tail's fundamental is the sample's; a key 12 up plays it an octave up.
        let frozen = Array(held[(endFrame + 9600)...])
        let pitch = fundamental(frozen)
        measured.append(String(format: "frozen 808 pitch: %.2f Hz (sample 50 Hz)", pitch))
        if abs(pitch - 50) > 0.5 { f.append(String(format: "the frozen 808 keeps its pitch (%.2f Hz, wants 50)", pitch)) }
        tail.engine.panic(); _ = tail.run(note: nil, seconds: 0.05)
        let up = tail.run(note: 60, seconds: 6)
        let upPitch = fundamental(Array(up[(Int(Double(endFrame) / 2) + 9600)...]))
        measured.append(String(format: "key 12 up: %.2f Hz", upPitch))
        if abs(upPitch - 100) > 1 { f.append(String(format: "a key 12 up freezes an octave up (%.2f Hz)", upPitch)) }
        // The release ends it.
        _ = tail.run(note: nil, off: 60, seconds: 0.3)
        if rms(tail.run(note: nil, seconds: 0.1), from: 0, count: 4800) > 1e-5 { f.append("the key's release ends a frozen voice") }

        // Noise: nothing comes back. Forward on the same loop does (the check sees a loop).
        let noise = Rig(n: frames) { i in
            var x = UInt32(truncatingIfNeeded: i &* 2_654_435_761 &+ 12345)
            x ^= x >> 13; x = x &* 0x5BD1_E995; x ^= x >> 15
            return (Float(x & 0xFFFF) / 32_768 - 1) * 0.3
        }
        defer { noise.free() }
        var np = QSPatch(); np.loop = .forward; np.loopStart = 0.5; np.loopEnd = 0.6
        noise.publish(np)
        let looped = noise.run(note: 48, seconds: 6)
        let loopScore = repeatScore(Array(looped[(frames * 6 / 10)...]))
        measured.append(String(format: "noise, Forward loop: best later match %.2f", loopScore))
        if loopScore < 0.9 { f.append("the repeat check finds a Forward loop") }
        noise.engine.panic(); _ = noise.run(note: nil, seconds: 0.05)
        np.loop = .freeze
        noise.publish(np)
        let still = noise.run(note: 48, seconds: 10)
        let score = repeatScore(Array(still[(frames * 6 / 10 + 9600)...]))
        measured.append(String(format: "noise, Freeze: best later match %.2f", score))
        if score > 0.5 { f.append(String(format: "frozen noise never repeats (a later window matches at %.2f)", score)) }
        let noiseLevels = stride(from: frames * 6 / 10 + 9600, to: still.count - 9600, by: 9600).map { rms(still, from: $0, count: 9600) }
        if let lo = noiseLevels.min(), let hi = noiseLevels.max() { measured.append(String(format: "frozen noise level swings %.2f dB", 20 * log10(hi / max(lo, 1e-9)))) }
        if let lo = noiseLevels.min(), let hi = noiseLevels.max(), 20 * log10(hi / max(lo, 1e-9)) > 1.5 {
            f.append(String(format: "frozen noise holds its level (swings %.2f dB)", 20 * log10(hi / max(lo, 1e-9))))
        }

        // Reverse: freezes at LOOP START, the sound keeps going.
        noise.engine.panic(); _ = noise.run(note: nil, seconds: 0.05)
        np.reverse = true
        noise.publish(np)
        let back = noise.run(note: 48, seconds: 4)
        if rms(back, from: back.count - 48_000, count: 48_000) < 0.05 { f.append("reverse playback freezes at LOOP START and holds") }

        // Picking Freeze on a whole-sound loop lands on the held body of the 808.
        if let (from, at) = QSFreeze.autoLoop(tail.buffer, start: 0, end: 1, rate: rate) {
            measured.append(String(format: "808 Freeze lands at %.2f s … %.2f s", from * 2, at * 2))
            if !(at > 0.05 && at < 0.4 && from < at) { f.append(String(format: "Freeze starts on the held body (%.3f … %.3f)", from, at)) }
        } else { f.append("Freeze finds the held body of an 808") }

        return f
    }

    /// Milliseconds of one core per second of sound for one frozen voice (the CPU figure).
    static func cpuPercent(voices: Int = 8) -> Double {
        let frames = Int(rate * 2)
        let rig = Rig(n: frames) { i in Float(sin(Double(i) * 0.01) * 0.5 + sin(Double(i) * 0.137) * 0.2) }
        defer { rig.free() }
        var p = QSPatch(); p.loop = .freeze; p.loopStart = 0.1; p.loopEnd = 0.12
        rig.publish(p)
        for k in 0..<voices { _ = rig.run(note: 48 + k, seconds: 0.01) }
        _ = rig.run(note: nil, seconds: 0.5)                  // every voice frozen now
        let seconds = 10.0
        let start = DispatchTime.now().uptimeNanoseconds
        _ = rig.run(note: nil, seconds: seconds)
        let used = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        return used / seconds * 100 / Double(voices)
    }

    private static func rms(_ x: UnsafeMutablePointer<Float>, from: Int, count: Int) -> Double {
        var s = 0.0
        for i in from..<(from + count) { s += Double(x[i]) * Double(x[i]) }
        return (s / Double(count)).squareRoot()
    }
    private static func rms(_ x: [Float], from: Int, count: Int) -> Double {
        x.withUnsafeBufferPointer { rms(UnsafeMutablePointer(mutating: $0.baseAddress!), from: from, count: min(count, x.count - from)) }
    }

    /// Fundamental from upward zero crossings of a low-passed copy (one-pole at 150 Hz).
    private static func fundamental(_ x: [Float]) -> Double {
        var y = 0.0, last = 0.0
        let k = 1 - exp(-2 * Double.pi * 150 / rate)
        var crossings: [Double] = []
        for (i, s) in x.enumerated() {
            y += k * (Double(s) - y)
            if i > 0 && last < 0 && y >= 0 { crossings.append(Double(i - 1) + last / (last - y)) }
            last = y
        }
        guard crossings.count > 2 else { return 0 }
        return Double(crossings.count - 1) / ((crossings.last! - crossings.first!) / rate)
    }

    /// The best normalised correlation between a 200 ms window at the start and any later
    /// window (every 1 ms from 250 ms on): 1 means the sound came back exactly.
    private static func repeatScore(_ x: [Float]) -> Double {
        let w = Int(rate * 0.2)
        guard x.count > w * 3 else { return 0 }
        let a = Array(x[0..<w])
        let ea = a.reduce(0.0) { $0 + Double($1) * Double($1) }
        var best = 0.0
        var lag = Int(rate * 0.25)
        while lag + w <= x.count {
            var dot = 0.0, eb = 0.0
            for i in 0..<w { let b = Double(x[lag + i]); dot += Double(a[i]) * b; eb += b * b }
            best = max(best, dot / max((ea * eb).squareRoot(), 1e-12))
            lag += 48
        }
        return best
    }

    /// A sampler on a made sound, rendered 128 frames at a time.
    private final class Rig {
        let engine = QuickSamplerEngine()
        let n: Int
        let buffer: ClipBuffer
        let block = 128
        let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
        let ol: UnsafeMutablePointer<Float>, or: UnsafeMutablePointer<Float>

        init(n: Int, fill: (Int) -> Float) {
            self.n = n
            l = .allocate(capacity: n); r = .allocate(capacity: n)
            for i in 0..<n { l[i] = fill(i); r[i] = l[i] }
            buffer = ClipBuffer(frames: n, left: l, right: r)
            ol = .allocate(capacity: block); or = .allocate(capacity: block)
            engine.prepare(sampleRate: QSFreezeSelfTest.rate, maximumFrames: block, clock: HostClockBox())
        }
        func free() { ol.deallocate(); or.deallocate() }

        func publish(_ p: QSPatch) {
            let params = QSParams(p, frames: n)
            let freeze = params.loop == .freeze ? QSFreezeKey(params, rate: QSFreezeSelfTest.rate).voices(buffer) : nil
            engine.publish(params, runtime: QSRuntime(buffer: buffer, sliceFrames: [0], freeze: freeze))
        }

        /// The left channel for `seconds`, `note` struck (or `off` lifted) at the first frame.
        func run(note: Int?, off: Int? = nil, seconds: Double) -> [Float] {
            let blocks = max(1, Int(seconds * QSFreezeSelfTest.rate) / block)
            var out: [Float] = []
            out.reserveCapacity(blocks * block)
            let events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: off != nil ? 0x80 : 0x90, b1: UInt8(off ?? note ?? 0), b2: off != nil ? 0 : 127)]
            for b in 0..<blocks {
                let count = b == 0 && (note != nil || off != nil) ? 1 : 0
                events.withUnsafeBufferPointer { engine.render(StereoBlock(left: ol, right: or, frames: block), midi: $0.baseAddress!, midiCount: count) }
                for i in 0..<block { out.append(ol[i]) }
            }
            return out
        }
    }
}
