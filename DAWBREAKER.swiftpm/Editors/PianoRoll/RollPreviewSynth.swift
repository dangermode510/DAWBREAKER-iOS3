// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - The standalone app's sound
//
// A small polyphonic synth so you can hear the roll and the keyboard without a DAW: two
// detuned saws through a low-pass with an envelope, plus the metronome click. The plug-in
// never uses it; there the host's instrument plays. Fixed voices, nothing allocated while playing.

final class PreviewSynth {
    private struct Voice {
        var active = false
        var pitch: UInt8 = 0
        var channel: UInt8 = 0
        var phaseA: Double = 0
        var phaseB: Double = 0
        var incA: Double = 0
        var incB: Double = 0
        var env: Float = 0
        var stage: UInt8 = 0      // 0 off, 1 attack, 2 sustain, 3 release
        var gain: Float = 0
        var filter: Float = 0
        var cutoff: Float = 0
        var age: Int = 0
    }

    private let voiceCount = 24
    private let voices: UnsafeMutablePointer<Voice>
    private var sampleRate: Double = 48_000
    private var attack: Float = 0.002
    private var release: Float = 0.9985
    private var clickFrames = 0
    private var clickPhase: Double = 0
    private var clickInc: Double = 0
    private var clickGain: Float = 0
    private let clickFrameList: UnsafeMutablePointer<Int32>
    private let clickAccentList: UnsafeMutablePointer<Bool>
    private var clickCount = 0
    private var age = 0
    var volume: Float = 0.5

    init() {
        voices = .allocate(capacity: voiceCount)
        voices.initialize(repeating: Voice(), count: voiceCount)
        clickFrameList = .allocate(capacity: 64)
        clickFrameList.initialize(repeating: 0, count: 64)
        clickAccentList = .allocate(capacity: 64)
        clickAccentList.initialize(repeating: false, count: 64)
    }

    deinit {
        voices.deallocate(); clickFrameList.deallocate(); clickAccentList.deallocate()
    }

    func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        attack = Float(1 / (0.004 * sampleRate))
        release = Float(exp(-1 / (0.25 * sampleRate)))
    }

    // MARK: Audio thread

    func noteOn(pitch: UInt8, velocity: UInt8, channel: UInt8) {
        age += 1
        // Same note again, a free voice, the oldest releasing voice, or the oldest voice.
        var slot = -1
        for i in 0..<voiceCount where voices[i].active && voices[i].pitch == pitch && voices[i].channel == channel { slot = i; break }
        if slot < 0 { for i in 0..<voiceCount where !voices[i].active { slot = i; break } }
        if slot < 0 {
            var oldest = Int.max
            for i in 0..<voiceCount where voices[i].stage == 3 && voices[i].age < oldest { oldest = voices[i].age; slot = i }
        }
        if slot < 0 {
            var oldest = Int.max
            for i in 0..<voiceCount where voices[i].age < oldest { oldest = voices[i].age; slot = i }
        }
        let hz = 440 * pow(2, (Double(pitch) - 69) / 12)
        var v = voices[slot]
        v.active = true
        v.pitch = pitch
        v.channel = channel
        v.incA = hz / sampleRate
        v.incB = hz * 1.004 / sampleRate
        if v.stage == 0 { v.phaseA = 0; v.phaseB = 0.37; v.env = 0; v.filter = 0 }
        v.stage = 1
        v.gain = 0.12 + 0.5 * Float(velocity) / 127
        v.cutoff = min(0.45, Float(hz / sampleRate) * (3 + 6 * Float(velocity) / 127))
        v.age = age
        voices[slot] = v
    }

    func noteOff(pitch: UInt8, channel: UInt8) {
        for i in 0..<voiceCount where voices[i].active && voices[i].pitch == pitch && voices[i].channel == channel && voices[i].stage != 3 {
            voices[i].stage = 3
        }
    }

    func allOff() {
        for i in 0..<voiceCount where voices[i].active { voices[i].stage = 3 }
    }

    /// Queues a metronome click at a frame of the block about to be rendered.
    func click(frame: Int, accent: Bool) {
        guard clickCount < 64 else { return }
        clickFrameList[clickCount] = Int32(frame)
        clickAccentList[clickCount] = accent
        clickCount += 1
    }

    /// Renders the block, taking the engine's MIDI at its frames.
    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, engine: RollEngine) {
        engine.sortMIDIOut()
        var frame = 0
        engine.forEachMIDIOut { f, status, d1, d2 in
            // Render up to this event, then apply it.
            let target = min(max(f, frame), frames)
            if target > frame { renderSpan(from: frame, to: target, left: left, right: right); frame = target }
            apply(status: status, d1: d1, d2: d2)
        }
        if frame < frames { renderSpan(from: frame, to: frames, left: left, right: right) }
        clickCount = 0
    }

    private func apply(status: UInt8, d1: UInt8, d2: UInt8) {
        let channel = status & 0x0F
        switch status & 0xF0 {
        case 0x90 where d2 > 0: noteOn(pitch: d1, velocity: d2, channel: channel)
        case 0x80, 0x90: noteOff(pitch: d1, channel: channel)
        case 0xB0 where d1 == 123 || d1 == 120: allOff()
        default: break
        }
    }

    private func renderSpan(from start: Int, to end: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        for f in start..<end { left[f] = 0; right[f] = 0 }
        for i in 0..<voiceCount where voices[i].active {
            var v = voices[i]
            for f in start..<end {
                // Two polyBLEP saws.
                var s = saw(v.phaseA, v.incA) + saw(v.phaseB, v.incB)
                v.phaseA += v.incA; if v.phaseA >= 1 { v.phaseA -= 1 }
                v.phaseB += v.incB; if v.phaseB >= 1 { v.phaseB -= 1 }
                switch v.stage {
                case 1: v.env += attack; if v.env >= 1 { v.env = 1; v.stage = 2 }
                case 3: v.env *= release
                default: break
                }
                let cut = v.cutoff * (0.35 + 0.65 * v.env)
                v.filter += cut * (s - v.filter)
                s = v.filter * v.env * v.gain * volume
                left[f] += s
                right[f] += s
            }
            if v.stage == 3 && v.env < 0.0005 { v.active = false; v.stage = 0; v.env = 0 }
            voices[i] = v
        }
        // Metronome.
        guard clickCount > 0 || clickFrames > 0 else { return }
        let length = Int(sampleRate * 0.03)
        for f in start..<end {
            for c in 0..<clickCount where Int(clickFrameList[c]) == f {
                clickFrames = length
                clickPhase = 0
                clickInc = (clickAccentList[c] ? 1760 : 1175) / sampleRate
                clickGain = clickAccentList[c] ? 0.5 : 0.32
            }
            if clickFrames > 0 {
                let env = Float(clickFrames) / Float(length)
                let s = Float(sin(clickPhase * 2 * .pi)) * env * clickGain * volume
                clickPhase += clickInc
                left[f] += s; right[f] += s
                clickFrames -= 1
            }
        }
    }

    @inline(__always)
    private func saw(_ phase: Double, _ inc: Double) -> Float {
        var value = 2 * phase - 1
        // polyBLEP around the wrap.
        if phase < inc {
            let t = phase / inc
            value -= t + t - t * t - 1
        } else if phase > 1 - inc {
            let t = (phase - 1) / inc
            value -= t * t + t + t + 1
        }
        return Float(value)
    }
}
