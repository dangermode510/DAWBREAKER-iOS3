// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: clock sync with hardware (R CLOCK SYNC)
//
// The pure rules (Model/ClockSync.swift): the incoming clock's tempo and beat, the playhead lock
// against a clock that runs fast or slow with jittery packets, the start, the cycle, MIDI clock
// while stopped and the audio sync pulse. Runs on the iPad (SelfTest) and on Linux
// (tools/clocksync/check.sh). The iPad half also checks the engine keeps the beat on a tempo change.

enum ClockSyncSelfTest {
    /// Deterministic jitter in −1…1 (no allocation, same run every time).
    struct Jitter {
        var state: UInt64 = 0x9E3779B97F4A7C15
        mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 2001) / 1000 - 1
        }
    }

    /// A song following a clock for `seconds`: the clock runs at `clockTempo` with `jitter`
    /// seconds of random lateness per tick, the song at `songTempo` (what the project tempo
    /// settled at). Returns the largest gap after the first second (seconds), the largest single
    /// move, how many blocks moved and how many jumped.
    struct Run { var worst = 0.0; var biggestMove: Int64 = 0; var moves = 0; var jumps = 0; var unlockedDrift = 0.0 }

    static func follow(clockTempo: Double, songTempo: Double, jitter: Double, seconds: Double,
                       sampleRate: Double = 48000, block: Int = 256, lead: Double = 0.010) -> Run {
        var run = Run()
        var log = ClockTickLog()
        var noise = Jitter()
        let secondsPerTick = 60 / (clockTempo * 24)
        let framesPerBeat = sampleRate * 60 / songTempo
        let t0 = 100.0                       // the first tick (host seconds)
        var nextTick = 0
        var position: Int64 = 0
        var started = false
        var correcting = false
        var now = t0
        let blocks = Int(seconds * sampleRate) / block
        var unlocked: Int64 = 0
        for _ in 0..<blocks {
            // Ticks that have arrived by now (each a little late, never out of order).
            while t0 + Double(nextTick) * secondsPerTick <= now {
                let ideal = t0 + Double(nextTick) * secondsPerTick
                log.add(seconds: ideal + abs(noise.next()) * jitter)
                nextTick += 1
            }
            var state = ClockFollowState()
            state.running = true
            state.ticks = log.ticks; state.lastSeconds = log.lastSeconds; state.secondsPerTick = log.secondsPerTick
            state.fitTick = log.fitTick; state.fitSeconds = log.fitSeconds
            let heard = now + lead
            if let beat = state.beat(at: heard) {
                let target = beat * framesPerBeat
                if !started {
                    started = true
                    position = Int64(target.rounded())
                    unlocked = position
                } else {
                    switch ClockLock.step(errorFrames: target - Double(position), sampleRate: sampleRate, blockFrames: block, correcting: &correcting) {
                    case .hold: break
                    case .nudge(let k):
                        run.moves += 1
                        run.biggestMove = max(run.biggestMove, abs(k))
                        position += k
                    case .jump:
                        run.jumps += 1
                        position = Int64(target.rounded())
                    }
                }
                // Measured against the clock's average arrival: packets are only ever late, so
                // half the jitter is a steady delay on every tick (no lock can see it; the
                // Offset setting is for steady delays). The rest must stay inside the lock.
                let truth = (heard - t0 - jitter / 2) / secondsPerTick / 24 * framesPerBeat
                if heard - t0 > 1 {
                    run.worst = max(run.worst, abs(truth - Double(position)) / sampleRate)
                    run.unlockedDrift = max(run.unlockedDrift, abs(truth - Double(unlocked)) / sampleRate)
                }
            }
            if started { position += Int64(block); unlocked += Int64(block) }
            now += Double(block) / sampleRate
        }
        return run
    }

    static func run(_ check: (Bool, String) -> Void) {
        // Tempo: the fit over four beats reads through USB-sized jitter.
        var log = ClockTickLog()
        var noise = Jitter()
        for k in 0..<200 { log.add(seconds: 10 + Double(k) * 60 / (120.03 * 24) + abs(noise.next()) * 0.001) }
        check(abs(log.tempo - 120.03) < 0.03, "R CLOCK SYNC: 120.03 BPM with up to 1 ms of jitter per tick reads \(String(format: "%.3f", log.tempo))")

        // The beat on the fitted line; none once ticks stop coming.
        var st = ClockFollowState()
        st.running = true; st.originBeat = 16; st.ticks = 25; st.secondsPerTick = 0.02; st.fitTick = 24; st.fitSeconds = 5; st.lastSeconds = 5
        check(abs((st.beat(at: 5.01) ?? 0) - (16 + 24.5 / 24)) < 1e-9, "R CLOCK SYNC: the beat between ticks follows the fitted line from the Song Position")
        check(st.beat(at: 5.3) == nil, "R CLOCK SYNC: no beat once the clock has been silent for a quarter second (the lock lets go)")
        st.running = false
        check(st.beat(at: 5.01) == nil, "R CLOCK SYNC: no beat after Stop")

        // The lock against a clock that runs off the song tempo by up to the tempo step, with
        // jittery ticks, over five minutes: under 1.5 ms all the way, no jumps, small moves.
        for (clock, song) in [(120.04, 120.0), (119.96, 120.0), (174.0, 173.95), (90.0, 90.0)] {
            let r = follow(clockTempo: clock, songTempo: song, jitter: 0.001, seconds: 300)
            check(r.worst < 0.0015 && r.jumps == 0 && r.biggestMove <= ClockLock.maxNudgeFrames,
                  "R CLOCK SYNC: song at \(song) on a \(clock) BPM clock stays within \(String(format: "%.2f", r.worst * 1000)) ms over 5 min (\(r.jumps) jumps, moves of up to \(r.biggestMove) samples; without the lock it drifts \(String(format: "%.0f", r.unlockedDrift * 1000)) ms)")
        }
        let drift = follow(clockTempo: 120.1, songTempo: 120.0, jitter: 0, seconds: 180)
        check(drift.unlockedDrift > 0.1 && drift.worst < 0.0015,
              "R CLOCK SYNC: a 0.1 BPM gap drifts \(String(format: "%.0f", drift.unlockedDrift * 1000)) ms in 3 min unlocked; locked it stays within \(String(format: "%.2f", drift.worst * 1000)) ms")
        let big = follow(clockTempo: 120, songTempo: 120, jitter: 0.001, seconds: 30, block: 4096)
        check(big.worst < 0.0015 && big.jumps == 0, "R CLOCK SYNC: 4096-sample blocks lock as well (\(String(format: "%.2f", big.worst * 1000)) ms)")

        // Lock steps: jump when far off, nothing inside 1 ms, close in steps no bigger than the cap.
        var correcting = false
        check(ClockLock.step(errorFrames: 0.06 * 48000, sampleRate: 48000, blockFrames: 256, correcting: &correcting) == .jump,
              "R CLOCK SYNC: 60 ms off jumps")
        check(ClockLock.step(errorFrames: 40, sampleRate: 48000, blockFrames: 256, correcting: &correcting) == .hold,
              "R CLOCK SYNC: under 1 ms off is left alone")
        check(ClockLock.step(errorFrames: -100, sampleRate: 48000, blockFrames: 256, correcting: &correcting) == .nudge(-4)
              && ClockLock.step(errorFrames: 2000, sampleRate: 48000, blockFrames: 4096, correcting: &correcting) == .nudge(32),
              "R CLOCK SYNC: a gap closes 1/64 of a block at a time, at most 32 samples")
        check(ClockLock.step(errorFrames: 20, sampleRate: 48000, blockFrames: 256, correcting: &correcting) == .nudge(4)
              && ClockLock.step(errorFrames: 5, sampleRate: 48000, blockFrames: 256, correcting: &correcting) == .hold && !correcting,
              "R CLOCK SYNC: once closing, it goes on to under 0.2 ms, then rests")

        // Cycle: the clock counts on; the playhead folds into the cycle and gaps go the short way.
        check(ClockLock.folded(beat: 17, loopStart: 8, loopEnd: 16, cycling: true) == 9
              && ClockLock.folded(beat: 12, loopStart: 8, loopEnd: 16, cycling: true) == 12
              && ClockLock.folded(beat: 17, loopStart: 8, loopEnd: 16, cycling: false) == 17,
              "R CLOCK SYNC: with the cycle on, the clock's beat folds into the cycle")
        check(abs(ClockLock.wrapped(errorFrames: 95_990, cycleFrames: 96_000) - -10) < 1e-9 && ClockLock.wrapped(errorFrames: 12, cycleFrames: 96_000) == 12,
              "R CLOCK SYNC: a gap across the cycle wrap is measured the short way")

        // A clock that stops and comes back without a Start starts a new line, same tick count.
        var gap = ClockTickLog()
        for k in 0..<50 { gap.add(seconds: Double(k) * 0.02) }
        gap.add(seconds: 10)
        check(gap.ticks == 51 && gap.stored == 1 && abs(gap.secondsPerTick - 0.02) < 1e-9,
              "R CLOCK SYNC: a clock back after a long gap keeps its tick count and tempo, and fits a new line")

        // Sending: 24 ticks per beat land on exact frames; while stopped they run free at the tempo.
        var ticks: [Double] = []
        ClockGrid.forEach(origin: 0, spacing: 1000, position: 23_500, frames: 2000) { ticks.append($0) }
        check(ticks == [500, 1500], "R CLOCK SYNC: clock ticks fall on their exact frame in the block")
        var phase = 0.0, idle: [Double] = []
        for b in 0..<8 { ClockGrid.freeRun(phase: &phase, spacing: 1000, frames: 256) { idle.append(Double(b * 256) + $0) } }
        check(idle == [0, 1000, 2000], "R CLOCK SYNC: clock while stopped ticks every 1000 frames across blocks (got \(idle))")

        // Sync pulse: 2 per beat at 120 BPM / 48 kHz = every 12000 frames, 5 ms = 240 samples wide.
        var writer = PulseWriter()
        let out = UnsafeMutablePointer<Float>.allocate(capacity: 256)
        defer { out.deallocate() }
        var rises: [Int] = [], high = 0
        var last: Float = 0
        for b in 0..<200 {
            writer.write(out, frames: 256, playing: true, origin: 0, spacing: 12000, position: Double(b * 256), pulseFrames: 240)
            for i in 0..<256 {
                if out[i] > 0.5 { high += 1; if last < 0.5 { rises.append(b * 256 + i) } }
                last = out[i]
            }
        }
        check(rises == [0, 12000, 24000, 36000, 48000] && high == 240 * 5,
              "R CLOCK SYNC: sync pulses start on their beat division and last 5 ms across blocks (rises \(rises), \(high) high samples)")
        writer.write(out, frames: 256, playing: false, origin: 0, spacing: 12000, position: 0, pulseFrames: 240)
        check((0..<256).allSatisfy { out[$0] == 0 }, "R CLOCK SYNC: no pulses while stopped")
        writer.write(out, frames: 256, playing: true, origin: 24000, spacing: 12000, position: 0, pulseFrames: 240)
        check((0..<256).allSatisfy { out[$0] == 0 }, "R CLOCK SYNC: no pulses before the Clock Start")

        // Settings: old songs open with everything off; out-of-range values come back in range.
        let json = #"{"output": 3, "perBeat": 24, "milliseconds": 900}"#.data(using: .utf8)!
        let pulse = try? JSONDecoder().decode(SyncPulse.self, from: json)
        check(pulse?.output == 3 && pulse?.perBeat == .twentyFour && pulse?.milliseconds == 30 && SyncPulse().output == 0,
              "R CLOCK SYNC: Sync Pulse is off by default and its length stays in 1–30 ms")
    }
}

@MainActor extension SelfTest {
    static func clockSyncRegressions(_ check: (Bool, String) -> Void) {
        ClockSyncSelfTest.run(check)
        check(ClockLock.maxNudgeFrames < MidiTrackPlayer.jumpToleranceFrames,
              "R CLOCK SYNC: the lock's biggest move is never a seek for the MIDI players (held notes ring on)")
        check(abs(MIDIClockFollower.tempo(secondsPerTick: 60.0 / (120 * 24)) - 120) < 1e-9,
              "R CLOCK SYNC: the follower reads 24 ticks per beat at 120 BPM as 120 BPM")

        // A tempo change keeps the playhead on its beat (a tempo slider moved while playing, or
        // the tempo following an external clock).
        let engine = AudioEngine()
        var p = Project.new(name: "Clock")
        p.tempo = 120
        engine.apply(p)
        engine.post(.locate(beats: 16))
        let scratch = SampleBuffer(capacity: 64)
        engine.renderOffline(frames: 64, outL: scratch.pointer, outR: scratch.pointer)
        engine.post(.transportSettings(tempo: 90, beatsPerBar: 4, transport: p.transport))
        engine.renderOffline(frames: 64, outL: scratch.pointer, outR: scratch.pointer)
        let beat = Double(engine.offlinePositionFrames) / engine.sampleRate * 90 / 60
        check(abs(beat - 16) < 0.001, "R CLOCK SYNC: changing the tempo 120 → 90 keeps the playhead on beat 16 (at \(beat))")
    }
}
