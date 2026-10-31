// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Preview synth + metronome click
//
// A MIDI track with no instrument is still audible: this small polyphonic synth (labelled
// PREVIEW SYNTH on the strip) sounds its regions and live keys. The metronome uses the same
// voice code for its click. Fixed voice pool, no allocation on the audio thread.

final class PreviewSynth {
    private struct Voice {
        var pitch: Int = -1
        var phase: Double = 0
        var increment: Double = 0
        var level: Float = 0           // envelope value
        var gate = false
        var velocity: Float = 0
        var age: UInt32 = 0
    }
    private var voices = [Voice](repeating: Voice(), count: 16)
    private var sampleRate = 48000.0
    private var attack: Float = 0.002, release: Float = 0.08
    private var clock: UInt32 = 0
    private var pending = [Int32](repeating: -1, count: 16)   // preallocated: voice start frames this block

    func prepare(sampleRate: Double) {
        self.sampleRate = max(sampleRate, 8000)
        attack = Float(1.0 / (0.004 * self.sampleRate))
        release = Float(1.0 / (0.12 * self.sampleRate))
    }

    @inline(__always) private func noteOn(_ pitch: Int, velocity: UInt8, at frame: Int) {
        // Steal: a free voice, else the oldest.
        var slot = -1
        var oldest: UInt32 = .max
        for i in voices.indices {
            if voices[i].pitch == pitch && voices[i].gate { slot = i; break }
            if voices[i].level <= 0 && !voices[i].gate { if slot < 0 || voices[slot].level > 0 { slot = i } }
        }
        if slot < 0 {
            for i in voices.indices where voices[i].age < oldest { oldest = voices[i].age; slot = i }
        }
        clock &+= 1
        voices[slot].pitch = pitch
        voices[slot].increment = 440.0 * pow(2.0, Double(pitch - 69) / 12.0) / sampleRate
        voices[slot].gate = true
        voices[slot].velocity = Float(velocity) / 127
        voices[slot].age = clock
        pending[slot] = Int32(frame)       // starts at this frame
    }

    @inline(__always) private func noteOff(_ pitch: Int) {
        for i in voices.indices where voices[i].pitch == pitch && voices[i].gate { voices[i].gate = false }
    }

    @inline(__always) func allNotesOff() { for i in voices.indices { voices[i].gate = false } }

    /// Audio thread. Adds the voices to `left`/`right` (which it first clears).
    @inline(__always)
    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int) {
        for i in 0..<frames { left[i] = 0; right[i] = 0 }
        for i in 0..<16 { pending[i] = -1 }
        // Events sorted by frame already (the player emits in order). Walk frames in runs.
        var ev = 0
        var frame = 0
        while frame < frames {
            // Apply events at this frame.
            while ev < midiCount && Int(midi[ev].sampleOffset) <= frame {
                let e = midi[ev]
                switch e.b0 & 0xF0 {
                case 0x90 where e.b2 > 0: noteOn(Int(e.b1), velocity: e.b2, at: frame)
                case 0x80, 0x90: noteOff(Int(e.b1))
                case 0xB0 where e.b1 == 123 || e.b1 == 120: allNotesOff()
                default: break
                }
                ev += 1
            }
            let runEnd = ev < midiCount ? min(frames, max(frame + 1, Int(midi[ev].sampleOffset))) : frames
            for v in voices.indices {
                if pending[v] >= 0 && Int(pending[v]) <= frame { voices[v].phase = 0; voices[v].level = 0; pending[v] = -1 }
                guard voices[v].gate || voices[v].level > 0.0005 else { continue }
                var ph = voices[v].phase
                let inc = voices[v].increment
                var lvl = voices[v].level
                let vel = voices[v].velocity
                let gate = voices[v].gate
                for i in frame..<runEnd {
                    // Two-partial tone with a little saw body, soft and clean.
                    let s = Float(sin(ph * 2 * .pi)) * 0.6 + Float(sin(ph * 4 * .pi)) * 0.25 + Float(2 * (ph - floor(ph + 0.5))) * 0.15
                    lvl = gate ? min(1, lvl + attack) : max(0, lvl - release)
                    let a = s * lvl * vel * 0.22
                    left[i] += a
                    right[i] += a
                    ph += inc
                    if ph >= 1 { ph -= 1 }
                }
                voices[v].phase = ph
                voices[v].level = lvl
                if !gate && lvl <= 0.0005 { voices[v].pitch = -1 }
            }
            frame = runEnd
        }
    }

    // MARK: Metronome

    private var clickLevel: Float = 0
    private var clickPhase: Double = 0
    private var clickInc: Double = 0
    private var clickAt = -1

    /// Audio thread. Schedule a click (accent = bar start) at `frame` of the next render.
    @inline(__always) func click(frame: Int, accent: Bool) {
        clickAt = frame
        clickInc = (accent ? 1760.0 : 1320.0) / sampleRate
    }

    /// Audio thread. Adds the click (if any) to `left`/`right`. Returns true while it still rings.
    @inline(__always) func renderClick(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) -> Bool {
        let decay = Float(1.0 / (0.03 * sampleRate))
        for i in 0..<frames {
            if i == clickAt { clickLevel = 1; clickPhase = 0; clickAt = -1 }
            guard clickLevel > 0.0005 else { left[i] = 0; right[i] = 0; continue }
            let s = Float(sin(clickPhase * 2 * .pi)) * clickLevel * 0.5
            left[i] = s; right[i] = s
            clickPhase += clickInc
            if clickPhase >= 1 { clickPhase -= 1 }
            clickLevel -= decay
        }
        return clickLevel > 0.0005 || clickAt >= 0
    }
}
