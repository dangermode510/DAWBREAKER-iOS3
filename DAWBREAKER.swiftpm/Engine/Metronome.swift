// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Metronome (Settings › Project › Metronome)
//
// Four note events: Bar (the downbeat), Group (the first beat of each beat group
// in the bar: 4/4 → beat 3, 6/8 → beat 4, 7/8 → beats 4 and 6 …), Beat, and Division (every
// 16th). Each has its own on/off, note (the click's pitch) and velocity (its level). One click
// sounds per position: the most important event that is switched on (a downbeat with Bar off
// clicks as a Beat). Tone colours the click from a round sine (0) to a bright woody tick (100);
// Volume sets its level; Output picks the hardware output pair it plays on.
//
// `MetronomeConfig` is plain numbers so it travels through the engine mailbox without
// allocating; the click voice renders on the audio thread with a fixed event list.

struct MetronomeConfig {
    var barOn = true, groupOn = true, beatOn = true, divisionOn = false
    var barHz = 784.0, groupHz = 622.3, beatHz = 523.3, divisionHz = 65.4
    var barLevel: Float = 1, groupLevel: Float = 0.94, beatLevel: Float = 0.88, divisionLevel: Float = 0.47
    /// 0 … 1.
    var tone: Float = 0.33
    /// Linear output level.
    var volume: Float = 0.66
    /// Bit i set: beat i of the bar (i > 0) starts a beat group.
    var groupMask: UInt32 = 0
    var divisionsPerBeat = 4
    /// 0 = Output 1-2, 1 = Output 3-4 …
    var outputPair = 0
    /// When the metronome key is on (the top bar's metronome menu): click while recording (after
    /// the count-in, unless only the count-in clicks) and while playing.
    var clickRecording = true
    var onlyCountIn = false
    var clickPlaying = true

    /// Whether the metronome key's clicks sound now (the count-in clicks on its own rules).
    @inline(__always) func clicks(recording: Bool) -> Bool {
        recording ? (clickRecording && !onlyCountIn) : clickPlaying
    }

    static func make(_ s: MetronomeSettings, beatsPerBar: Int) -> MetronomeConfig {
        func hz(_ note: Int) -> Double { 440 * pow(2, Double(min(max(note, 0), 127) - 69) / 12) }
        func level(_ v: Int) -> Float { Float(min(max(v, 0), 127)) / 127 }
        var c = MetronomeConfig()
        c.barOn = s.bar.on; c.groupOn = s.group.on; c.beatOn = s.beat.on; c.divisionOn = s.division.on
        c.barHz = hz(s.bar.note); c.groupHz = hz(s.group.note); c.beatHz = hz(s.beat.note); c.divisionHz = hz(s.division.note)
        c.barLevel = level(s.bar.velocity); c.groupLevel = level(s.group.velocity)
        c.beatLevel = level(s.beat.velocity); c.divisionLevel = level(s.division.velocity)
        c.tone = Float(min(max(s.tone, 0), 100)) / 100
        let v = Float(min(max(s.volume, 0), 100)) / 100
        c.volume = v * v
        c.groupMask = MetronomeConfig.groupMask(beatsPerBar: beatsPerBar)
        c.outputPair = max(0, s.outputPair)
        if s.simpleMode {
            // One sound per beat, the downbeat accented: no group or division clicks.
            c.groupOn = false; c.divisionOn = false; c.beatOn = true
        }
        c.clickRecording = s.clickWhileRecording
        c.onlyCountIn = s.onlyDuringCountIn
        c.clickPlaying = s.clickWhilePlaying
        return c
    }

    /// Where the beat groups start in a bar of `beatsPerBar` (beat indices from 0).
    static func groupStarts(beatsPerBar n: Int) -> [Int] {
        guard n > 3 else { return [] }
        if n == 4 { return [2] }
        var sizes: [Int] = Array(repeating: 3, count: n / 3)
        switch n % 3 {
        case 1: sizes.removeLast(); sizes.append(contentsOf: [2, 2])     // …3+1 → …2+2
        case 2: sizes.append(2)
        default: break
        }
        var starts: [Int] = []
        var at = 0
        for s in sizes.dropLast() { at += s; starts.append(at) }
        return starts
    }

    static func groupMask(beatsPerBar: Int) -> UInt32 {
        groupStarts(beatsPerBar: beatsPerBar).reduce(UInt32(0)) { $1 < 32 ? $0 | (UInt32(1) << UInt32($1)) : $0 }
    }

    enum Kind: Int { case bar, group, beat, division }

    /// Which event clicks at a grid position (`division` steps from the song start; a step
    /// that is a whole beat has `division % divisionsPerBeat == 0`), or nil for silence.
    func event(atStep step: Int64, beatsPerBar: Int) -> Kind? {
        let div = Int64(max(divisionsPerBeat, 1))
        let onBeat = ((step % div) + div) % div == 0
        if !onBeat { return divisionOn ? .division : nil }
        let bpb = Int64(max(beatsPerBar, 1))
        let beatIndex = Int(((step / div) % bpb + bpb) % bpb)
        let isGroup = beatIndex > 0 && beatIndex < 32 && groupMask & (UInt32(1) << UInt32(beatIndex)) != 0
        if beatIndex == 0 && barOn { return .bar }
        if isGroup && groupOn { return .group }
        if beatOn { return .beat }
        return divisionOn ? .division : nil
    }

    func sound(_ k: Kind) -> (hz: Double, level: Float) {
        switch k {
        case .bar: return (barHz, barLevel)
        case .group: return (groupHz, groupLevel)
        case .beat: return (beatHz, beatLevel)
        case .division: return (divisionHz, divisionLevel)
        }
    }
}

/// The click voice. Audio thread only after `prepare`.
final class MetronomeClick {
    private var sampleRate = 48000.0
    private var level: Float = 0
    private var phase: Double = 0
    private var increment: Double = 0
    private var amplitude: Float = 0
    private var decay: Float = 0.999
    private var noise: UInt32 = 22222
    // Pending clicks this block (frame, hz, level), fixed capacity.
    private var pendingFrame = [Int](repeating: -1, count: 64)
    private var pendingHz = [Double](repeating: 0, count: 64)
    private var pendingLevel = [Float](repeating: 0, count: 64)
    private var pendingCount = 0

    func prepare(sampleRate: Double) {
        self.sampleRate = max(sampleRate, 8000)
        decay = Float(exp(-1 / (0.028 * self.sampleRate)))
    }

    /// Audio thread. Queue a click at `frame` of the next `render`.
    @inline(__always) func schedule(frame: Int, hz: Double, level: Float) {
        guard pendingCount < pendingFrame.count else { return }
        pendingFrame[pendingCount] = frame
        pendingHz[pendingCount] = hz
        pendingLevel[pendingCount] = level
        pendingCount += 1
    }

    /// Audio thread. A new play/seek must not release an old run's queued click or tail.
    @inline(__always) func reset() {
        level = 0
        pendingCount = 0
        phase = 0
    }

    var isBusy: Bool { level > 0.0005 || pendingCount > 0 }

    /// Audio thread. Writes the click into `left` / `right` (overwrites them).
    @inline(__always) func render(frames: Int, tone: Float, volume: Float,
                                  left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        var next = 0
        let bright = min(max(tone, 0), 1)
        for i in 0..<frames {
            while next < pendingCount && pendingFrame[next] <= i {
                level = 1
                phase = 0
                increment = pendingHz[next] / sampleRate
                amplitude = pendingLevel[next]
                next += 1
            }
            guard level > 0.0005 else { left[i] = 0; right[i] = 0; continue }
            let p = phase * 2 * .pi
            let body = Float(sin(p))
            let partials = Float(sin(2 * p)) * 0.5 + Float(sin(3 * p)) * 0.3
            noise = noise &* 1664525 &+ 1013904223
            let n = Float(Int32(bitPattern: noise)) / Float(Int32.max)
            // Tone: more upper partials and a short noise "tick" as it goes up.
            let s = body * (1 - bright * 0.6) + partials * bright + n * bright * 0.35 * level * level
            let out = s * level * amplitude * volume * 0.5
            left[i] = out
            right[i] = out
            phase += increment
            if phase >= 1 { phase -= 1 }
            level *= decay - (bright * 0.0004)
        }
        pendingCount = 0
    }
}
