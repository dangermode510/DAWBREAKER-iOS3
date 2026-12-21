// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Clock sync rules (pure; Engine/MIDIClock.swift and the engine's transport use them)
//
// ClockTickLog    incoming 24-per-beat ticks: the tempo is the least-squares slope over the last
//                 96 ticks (four beats), so one late USB packet moves it by a hair, not by the
//                 jitter itself; the beat at any moment is read off the same fitted line.
// ClockLock       keeps the playhead on the incoming clock: a big gap (a start, a Song Position,
//                 a stall) jumps; a small one (≥ 1 ms) is closed a few samples per block, never
//                 more than the MIDI players treat as a continuous run, so held notes ring on.
// ClockGrid       where clock ticks and sync pulses fall inside a block (sending side).
// PulseWriter     the audio sync pulse train (its settings: SyncPulse, Model/Settings.swift).

/// Incoming MIDI clock ticks. Fixed storage, filled on the MIDI thread.
struct ClockTickLog {
    static let window = 96

    private var times = [Double](repeating: 0, count: ClockTickLog.window)
    private var head = 0
    private(set) var stored = 0
    /// Ticks received since the last reset (Start, Continue, Song Position).
    private(set) var ticks: Int64 = 0
    /// Seconds per tick of the last fit (kept across resets: the next run starts at it).
    private(set) var secondsPerTick: Double = 0
    private(set) var lastSeconds: Double = 0
    /// The fitted line: tick `fitTick` falls at `fitSeconds`.
    private(set) var fitTick: Double = 0
    private(set) var fitSeconds: Double = 0

    /// A new run: tick 0 is the next one.
    mutating func reset() {
        head = 0; stored = 0; ticks = 0; lastSeconds = 0; fitTick = 0; fitSeconds = 0
    }

    /// One tick at `seconds` (host time). A tick from before the previous one is taken as
    /// arriving with it (out-of-order packets never bend the line backwards).
    mutating func add(seconds: Double) {
        let t = stored > 0 ? max(seconds, lastSeconds) : seconds
        // A gap of more than two beats at the current rate: the source stopped and came back
        // without a Start; the old ticks no longer belong to the same line.
        if stored > 0, secondsPerTick > 0, t - lastSeconds > secondsPerTick * 48 {
            let index = ticks
            reset(); ticks = index
        }
        times[(head + stored) % ClockTickLog.window] = t
        if stored < ClockTickLog.window { stored += 1 } else { head = (head + 1) % ClockTickLog.window }
        ticks += 1
        lastSeconds = t
        fit()
    }

    /// Least squares over the stored ticks (x = tick number, y = seconds).
    private mutating func fit() {
        let n = stored
        let firstTick = Double(ticks - Int64(n))
        guard n >= 3 else {
            fitTick = Double(ticks - 1); fitSeconds = lastSeconds
            if n == 2 {
                let a = times[head], b = times[(head + 1) % ClockTickLog.window]
                if b > a { secondsPerTick = b - a }
            }
            return
        }
        var sx = 0.0, sy = 0.0
        let base = times[head]
        for i in 0..<n { sx += Double(i); sy += times[(head + i) % ClockTickLog.window] - base }
        let mx = sx / Double(n), my = sy / Double(n)
        var sxx = 0.0, sxy = 0.0
        for i in 0..<n {
            let dx = Double(i) - mx
            sxx += dx * dx
            sxy += dx * (times[(head + i) % ClockTickLog.window] - base - my)
        }
        let slope = sxy / sxx
        if slope.isFinite && slope > 0 { secondsPerTick = slope }
        fitTick = firstTick + mx
        fitSeconds = base + my
    }

    /// BPM of the fit (0 before two ticks).
    var tempo: Double { secondsPerTick > 0 ? 60 / (secondsPerTick * 24) : 0 }
}

/// What the audio thread needs of the incoming clock (copied under a try-lock).
struct ClockFollowState {
    /// Between Start / Continue and Stop.
    var running = false
    /// Counts Start and Continue: the audio thread starts the song once per new run.
    var run: UInt32 = 0
    /// Counts Song Position messages while stopped: the audio thread moves the playhead there.
    var located: UInt32 = 0
    var locateBeat: Double = 0
    /// The beat tick 0 of this run stands for.
    var originBeat: Double = 0
    var ticks: Int64 = 0
    var lastSeconds: Double = 0
    var secondsPerTick: Double = 0
    var fitTick: Double = 0
    var fitSeconds: Double = 0

    /// The incoming clock's beat at `seconds` (host time), or nil before the first tick and once
    /// ticks stop arriving (a quarter second or eight ticks, whichever is longer).
    func beat(at seconds: Double) -> Double? {
        guard running, ticks > 0, secondsPerTick > 0 else { return nil }
        guard seconds - lastSeconds < max(0.25, secondsPerTick * 8) else { return nil }
        let tick = fitTick + (seconds - fitSeconds) / secondsPerTick
        return originBeat + max(0, tick) / 24
    }
}

enum ClockLock {
    /// Farther off than this, the playhead jumps (a start, a Song Position, a stall).
    static let jumpSeconds = 0.05
    /// A gap starts being closed once it reaches this…
    static let startSeconds = 0.001
    /// …and is closed until it is under this.
    static let settleSeconds = 0.0002
    /// The most one block moves the playhead to close a gap: 1/64 of the block, at most 32
    /// samples. Must stay under `MidiTrackPlayer.jumpToleranceFrames`, so the move is not a seek.
    static let maxNudgeFrames: Int64 = 32
    @inline(__always) static func nudgeLimit(blockFrames: Int) -> Int64 {
        max(1, min(maxNudgeFrames, Int64(blockFrames / 64)))
    }

    enum Step: Equatable { case hold, nudge(Int64), jump }

    /// `errorFrames` = where the clock says the playhead should be minus where it is.
    static func step(errorFrames: Double, sampleRate: Double, blockFrames: Int, correcting: inout Bool) -> Step {
        let e = abs(errorFrames)
        if e >= jumpSeconds * sampleRate { correcting = false; return .jump }
        if !correcting && e < startSeconds * sampleRate { return .hold }
        if e < settleSeconds * sampleRate { correcting = false; return .hold }
        correcting = true
        let limit = Double(nudgeLimit(blockFrames: blockFrames))
        let move = Int64((min(e, limit)).rounded(.down))
        guard move > 0 else { correcting = false; return .hold }
        return .nudge(errorFrames > 0 ? move : -move)
    }

    /// With the cycle on, a gap is measured the short way round the cycle (the clock keeps
    /// counting up while the playhead wraps).
    static func wrapped(errorFrames: Double, cycleFrames: Double) -> Double {
        guard cycleFrames > 0 else { return errorFrames }
        return errorFrames - (errorFrames / cycleFrames).rounded() * cycleFrames
    }

    /// The incoming beat folded into the cycle (the clock counts on past the cycle end).
    static func folded(beat: Double, loopStart: Double, loopEnd: Double, cycling: Bool) -> Double {
        guard cycling, loopEnd > loopStart, beat >= loopEnd else { return beat }
        let span = loopEnd - loopStart
        return loopStart + (beat - loopStart).truncatingRemainder(dividingBy: span)
    }
}

enum ClockGrid {
    /// Calls `body` with the frame offset inside the block (0..<frames) of every grid point
    /// `origin + k × spacing` (k ≥ 0) that falls in [position, position + frames).
    @inline(__always) static func forEach(origin: Double, spacing: Double, position: Double, frames: Int, _ body: (Double) -> Void) {
        guard spacing > 0, frames > 0 else { return }
        let end = position + Double(frames)
        var k = ((position - origin) / spacing).rounded(.up)
        if k < 0 { k = 0 }
        while true {
            let f = origin + k * spacing
            if f >= end { break }
            if f >= position { body(f - position) }
            k += 1
        }
    }
}

extension ClockGrid {
    /// A free-running grid (MIDI clock while stopped): `phase` = frames since the last point,
    /// carried from block to block.
    @inline(__always) static func freeRun(phase: inout Double, spacing: Double, frames: Int, _ body: (Double) -> Void) {
        guard spacing > 0, frames > 0 else { return }
        // The next point is `spacing − phase` frames in (or at 0 when the phase is 0).
        let first = phase > 0 ? spacing - phase : 0
        forEach(origin: first, spacing: spacing, position: 0, frames: frames, body)
        phase = (phase + Double(frames)).truncatingRemainder(dividingBy: spacing)
    }
}

/// Audio thread: the pulse train. A pulse is full scale for its length; one that runs past the
/// block's end carries on in the next block.
struct PulseWriter {
    private var remaining = 0

    mutating func reset() { remaining = 0 }

    /// Writes `frames` of the pulse train into `out` (overwrites). `position` = the song frame
    /// heard at the block's first sample; pulses fall on `origin + k × spacing` frames.
    @inline(__always) mutating func write(_ out: UnsafeMutablePointer<Float>, frames: Int, playing: Bool, origin: Double,
                                          spacing: Double, position: Double, pulseFrames: Int) {
        var i = 0
        if playing {
            ClockGrid.forEach(origin: origin, spacing: spacing, position: position, frames: frames) { at in
                let start = Int(at.rounded(.up))
                guard start < frames else { return }
                // Before the pulse: what is left of the last one, then silence.
                while i < start { out[i] = remaining > 0 ? 1 : 0; if remaining > 0 { remaining -= 1 }; i += 1 }
                remaining = max(1, pulseFrames)
            }
        } else {
            remaining = 0
        }
        while i < frames { out[i] = remaining > 0 ? 1 : 0; if remaining > 0 { remaining -= 1 }; i += 1 }
    }
}
