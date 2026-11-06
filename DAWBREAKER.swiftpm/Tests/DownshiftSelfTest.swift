// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: DOWNSHIFT (R DOWNSHIFT)
//
// Sines through the real processor in 128-frame blocks at 48 kHz with the song playing at
// 120 BPM: each GEAR must drop the pitch by its ratio, POWER off must be a straight wire, MIX 0
// and the band split must leave the sound as it was, BAND SOLO must play only the band, FADE
// IN must take its bars, loop changes must not click, automation must ride over the face, and
// patches must survive a save. Pure: also run on Linux by tools/downshift/check.sh.

enum DownshiftSelfTest {
    static let rate = 48_000.0
    static let block = 128

    /// Runs `seconds` of `signal` through a processor with `patch`; returns the left output.
    /// `before` runs between blocks (automation); the transport plays from beat 0 at 120 BPM.
    static func run(_ patch: DownshiftPatch, seconds: Double, processor: DownshiftProcessor? = nil, tempo: Double = 120,
                    before: ((DownshiftProcessor, Int) -> Void)? = nil,
                    clockChange: ((HostClockBox, DownshiftProcessor, Int) -> Void)? = nil,
                    signal: (Int) -> Float) -> [Float] {
        let p = processor ?? DownshiftProcessor()
        let was = ModuleClock.host
        let clock = HostClockBox()
        clock.tempo = tempo; clock.playing = true; clock.beat = 0; clock.beatsPerBar = 4; clock.sampleRate = rate
        ModuleClock.host = clock
        defer { ModuleClock.host = was }
        p.mailbox.publish(patch)
        p.prepare(sampleRate: rate, maximumFrames: block)
        let total = Int(seconds * rate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var out: [Float] = []
        out.reserveCapacity(total + block)
        var n = 0
        while n < total {
            for i in 0..<block { let x = signal(n + i); l[i] = x; r[i] = x }
            before?(p, n)
            clockChange?(clock, p, n)
            p.process(StereoBlock(left: l, right: r, frames: block))
            out.append(contentsOf: UnsafeBufferPointer(start: l, count: block))
            n += block
            clock.beat += Double(block) / (rate * 60 / clock.tempo)
        }
        return out
    }

    static func sine(_ hz: Double, _ a: Float = 0.5) -> (Int) -> Float {
        { n in a * Float(sin(2 * Double.pi * hz * Double(n) / rate)) }
    }

    /// Goertzel level (amplitude) of `hz` in `x`.
    static func level(_ x: ArraySlice<Float>, _ hz: Double) -> Double {
        let w = 2 * Double.pi * hz / rate, c = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for v in x { let s = Double(v) + c * s1 - s2; s2 = s1; s1 = s }
        let power = s1 * s1 + s2 * s2 - c * s1 * s2
        return 2 * sqrt(max(power, 0)) / Double(x.count)
    }

    static func rms(_ x: ArraySlice<Float>) -> Double {
        sqrt(x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(x.count, 1)))
    }

    static func run(_ check: (Bool, String) -> Void) {
        // Each GEAR drops a 440 Hz sine by its ratio (1-bar loop, the slowed part of each bar).
        for (gear, expected) in [(0, 440.0 * 2 / 3), (1, 220.0), (2, 110.0)] {
            var p = DownshiftPatch(); p.gear = gear; p.loop = 5
            let out = run(p, seconds: 2.0, signal: sine(440))
            let bar = out[24_000..<70_000]   // inside the first bar (2 s at 120 BPM), after the fade-in
            let shifted = level(bar, expected), original = level(bar, 440)
            check(shifted > 0.3 && original < 0.05,
                  "R DOWNSHIFT: GEAR \(DownshiftMath.gears[gear].name) must play 440 Hz at \(Int(expected)) Hz (\(shifted) vs \(original))")
        }

        // POWER off: a straight wire, sample for sample.
        do {
            var p = DownshiftPatch(); p.power = false
            let out = run(p, seconds: 0.3, signal: sine(440))
            var same = true
            for (n, y) in out.enumerated() where abs(y - sine(440)(n)) > 1e-7 { same = false; break }
            check(same, "R DOWNSHIFT: POWER off must leave the audio untouched")
        }

        // MIX 0: the original sound (through the flat band split) at the same level and pitch.
        do {
            var p = DownshiftPatch(); p.mix = 0
            let out = run(p, seconds: 0.6, signal: sine(440))
            let tail = out[12_000...]
            check(abs(level(tail, 440) - 0.5) < 0.02 && level(tail, 220) < 0.01, "R DOWNSHIFT: MIX 0 must be the original sound")
        }

        // BAND from 1 kHz up: a 100 Hz sine is outside it and passes as it was.
        do {
            var p = DownshiftPatch(); p.bandLow = 1000
            let out = run(p, seconds: 1.0, signal: sine(100))
            let tail = out[24_000...]
            check(abs(level(tail, 100) - 0.5) < 0.03 && level(tail, 50) < 0.02,
                  "R DOWNSHIFT: audio below the BAND must pass unslowed (\(level(tail, 100)), \(level(tail, 50)))")
            // BAND SOLO: only the band plays, so the 100 Hz sine all but disappears.
            p.bandSolo = true
            let solo = run(p, seconds: 1.0, signal: sine(100))
            check(rms(solo[24_000...]) < 0.02, "R DOWNSHIFT: BAND SOLO must play only the band (\(rms(solo[24_000...])))")
        }

        // The band split adds back flat: three bands at the default MIX 0 keep the level.
        do {
            var p = DownshiftPatch(); p.bandLow = 300; p.bandHigh = 3000; p.mix = 0
            for hz in [100.0, 1000, 8000] {
                let out = run(p, seconds: 0.5, signal: sine(hz))
                check(abs(level(out[12_000...], hz) - 0.5) < 0.02, "R DOWNSHIFT: the BAND split must add back flat at \(Int(hz)) Hz")
            }
        }

        // FADE IN 1 BAR (2 s at 120 BPM): half way through, the effect is half in.
        do {
            var p = DownshiftPatch(); p.power = false; p.fadeIn = 5
            let proc = DownshiftProcessor()
            var amountAtOne = -1.0
            _ = run(p, seconds: 1.0, processor: proc, before: { pr, n in
                if n == 0 { var on = p; on.power = true; pr.mailbox.publish(on) }
            }, signal: sine(440))
            amountAtOne = proc.amount
            check(abs(amountAtOne - 0.5) < 0.02, "R DOWNSHIFT: FADE IN 1 BAR must be half in after half a bar (\(amountAtOne))")
            // FADE OUT 16 BARS = 32 s at 120 BPM: after a second it has barely moved.
            var q = DownshiftPatch(); q.fadeOut = 9
            let proc2 = DownshiftProcessor()
            _ = run(q, seconds: 1.0, processor: proc2, before: { pr, n in
                if n == 0 { var off = q; off.power = false; pr.mailbox.publish(off) }
            }, signal: sine(440))
            check(abs(proc2.amount - (1 - 1.0 / 32)) < 0.01, "R DOWNSHIFT: FADE OUT 16 BARS must take 32 s at 120 BPM (\(proc2.amount))")
        }

        // Loop changes don't click: SUSTAIN with 10 ms on 1/16 loops (8 per second).
        for mode in [DownshiftSmoothMode.sustain, .swell, .fx] {
            var p = DownshiftPatch(); p.loop = 0; p.smoothMode = mode; p.smoothMs = 10
            let out = run(p, seconds: 1.0, signal: sine(220, 0.5))
            var worst: Float = 0
            for i in 1..<out.count { worst = max(worst, abs(out[i] - out[i - 1])) }
            check(worst < 0.06, "R DOWNSHIFT: \(mode.label) loop changes must not click (largest step \(worst))")
        }

        // Automation rides over the face: POWER automated off fades the effect out (FAST).
        do {
            let p = DownshiftPatch()
            let proc = DownshiftProcessor()
            let out = run(p, seconds: 0.4, processor: proc, before: { pr, n in
                if n == 0 { pr.mailbox.setAutomated([DownshiftParam.power]); pr.setParameter(DownshiftParam.power, value: 0) }
            }, signal: sine(440))
            check(proc.amount == 0 && abs(level(out[9_600...], 440) - 0.5) < 0.01,
                  "R DOWNSHIFT: automated POWER off must hand back the dry sound")
        }

        // No length limit: an 8-bar loop at 60 BPM (32 s, past the old 30 s cap) at 4× with an FX tail plays whole,
        // with the history sized at load for that tempo...
        do {
            var p = DownshiftPatch(); p.loop = 8; p.gear = 2; p.smoothMode = .fx; p.smoothMs = 500
            let proc = DownshiftProcessor()
            let out = run(p, seconds: 36, processor: proc, tempo: 60, signal: sine(440))
            check(proc.earlyRestarts == 0 && level(out[100_000..<700_000], 110) > 0.3,
                  "R DOWNSHIFT: 8 BARS at 60 BPM must play whole (\(proc.earlyRestarts) early restarts)")
        }
        // ...and grown when the tempo drops from 140 to 50 BPM while it plays (main thread hands
        // over a bigger history; the audio keeps playing through the swap).
        do {
            var p = DownshiftPatch(); p.loop = 8; p.gear = 2
            let proc = DownshiftProcessor()
            let out = run(p, seconds: 42, processor: proc, tempo: 140, clockChange: { clock, pr, n in
                if n == 48_000 * 2 { clock.tempo = 50; pr.ensureHistory(tempo: 50, beatsPerBar: 4) }
                if n % 24_000 == 0 { pr.ensureHistory(tempo: clock.tempo, beatsPerBar: 4) }
            }, signal: sine(440))
            var worst: Float = 0
            for i in 1..<out.count { worst = max(worst, abs(out[i] - out[i - 1])) }
            check(proc.earlyRestarts == 0 && worst < 0.06 && level(out[1_400_000...], 110) > 0.3,
                  "R DOWNSHIFT: a tempo drop must grow the history with no early restarts or clicks (\(proc.earlyRestarts), \(worst))")
        }

        // Parameters: every ID maps to its own slot; specs agree with the patch defaults.
        let d = DownshiftPatch()
        let idsOK = DownshiftParam.all.enumerated().allSatisfy { DownshiftParam.index(of: $0.element) == $0.offset }
        let defaultsOK = (0..<DownshiftParam.count).allSatisfy { DownshiftParam.specs[$0].defaultValue == DownshiftParam.value($0, in: d) }
        check(idsOK && defaultsOK && DownshiftParam.index(of: "prismeq.output") == nil,
              "R DOWNSHIFT: automation IDs and defaults must match the patch")

        // State: round trip, an old / empty state opens with defaults, bad values are fixed.
        var s = DownshiftPatch(); s.gear = 2; s.loop = 8; s.smoothMode = .fx; s.bandLow = 250; s.bandSolo = true; s.fadeOut = 9; s.mix = 40
        let back = DownshiftPatch.decoded(s.encoded())
        let empty = DownshiftPatch.decoded("{}".data(using: .utf8))
        var bad = DownshiftPatch(); bad.gear = 9; bad.mix = 300; bad.bandLow = 5000; bad.bandHigh = 1000; bad.sanitize()
        check(back == s && empty == DownshiftPatch() && bad.gear == 2 && bad.mix == 100 && bad.bandHigh > bad.bandLow,
              "R DOWNSHIFT: the state must survive a save and be sanitised on open")
    }
}
