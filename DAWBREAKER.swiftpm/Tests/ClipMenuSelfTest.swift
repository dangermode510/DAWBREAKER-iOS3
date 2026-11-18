// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the audio clip menu's rules (R CLIP MENU)
//
// Model/AudioClipEdits.swift: Trim to Cycle, Reverse, Transpose, Gain, Fades, and the clip as it
// plays for Export Clip / Add to Library. Pure Foundation, so tools/clipmenu/check.sh runs these
// lines on Linux too.

enum ClipMenuSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let near = { (a: Double, b: Double) in abs(a - b) < 1e-9 }

        // Trim to Cycle.
        var r = Region(kind: .audio, name: "Loop", startBeats: 2, lengthBeats: 12, audioClipID: UUID())
        r.offsetBeats = 1; r.fadeInBeats = 1; r.fadeOutBeats = 2
        let t = AudioClipEdits.trimmed(r, toStart: 4, end: 8)
        check(t.map { near($0.startBeats, 4) && near($0.lengthBeats, 4) && near($0.offsetBeats, 3) } == true,
              "R CLIP MENU: Trim to Cycle keeps 4…8 with the audio in place (offset moves with the start)")
        check(t.map { $0.fadeInBeats + $0.fadeOutBeats <= $0.lengthBeats + 1e-9 } == true, "R CLIP MENU: trimmed fades fit the new length")
        check(AudioClipEdits.trimmed(r, toStart: 20, end: 24) == nil, "R CLIP MENU: a clip outside the cycle is left alone")
        let inside = AudioClipEdits.trimmed(r, toStart: 0, end: 32)
        check(inside.map { near($0.startBeats, 2) && near($0.lengthBeats, 12) && near($0.offsetBeats, 1) } == true,
              "R CLIP MENU: a clip inside the cycle stays as it is")

        // Reverse.
        var s: [Float] = [1, 2, 3, 4]
        AudioClipEdits.reverse(&s)
        check(s == [4, 3, 2, 1], "R CLIP MENU: Reverse plays the samples back to front")
        var span = Region(kind: .audio, name: "A", startBeats: 0, lengthBeats: 4, audioClipID: UUID())
        span.offsetBeats = 2
        check(near(AudioClipEdits.reversedOffset(span, contentBeats: 10), 4), "R CLIP MENU: a reversed region covers the same audio (beats 2…6 of 10 → 4…8)")
        check(near(AudioClipEdits.reversedOffset(span, contentBeats: 5), 0), "R CLIP MENU: a reversed region never starts before the file")
        check(AudioClipEdits.reversedMarks([0.5, 1.5], seconds: 2) == [0.5, 1.5] && AudioClipEdits.reversedMarks([0.2], seconds: 2) == [1.8],
              "R CLIP MENU: slice markers mirror with the audio")

        check(AudioClipEdits.reversedName("Vox") == "Vox REV" && AudioClipEdits.reversedName("Vox REV") == "Vox",
              "R CLIP MENU: Reverse Audio names the copy REV, and a REV clip reversed again loses the mark")

        // Reverse MIDI: notes mirrored inside the heard window, lengths, pitches and velocities kept.
        var m = Region(kind: .midi, name: "Keys", startBeats: 8, lengthBeats: 4)
        m.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 0.25, velocity: 30),
                   MidiNote(pitch: 64, startBeats: 1, lengthBeats: 2, velocity: 90),
                   MidiNote(pitch: 67, startBeats: 3.5, lengthBeats: 0.5, velocity: 127)]
        let rev = ClipReverse.reversedMIDI(m)
        let at = { (p: Int) in rev.notes.first { $0.pitch == p } }
        check(at(60).map { near($0.startBeats, 3.75) && near($0.lengthBeats, 0.25) && $0.velocity == 30 } == true
              && at(64).map { near($0.startBeats, 1) && near($0.lengthBeats, 2) } == true
              && at(67).map { near($0.startBeats, 0) && near($0.lengthBeats, 0.5) && $0.velocity == 127 } == true,
              "R CLIP MENU: Reverse MIDI mirrors note starts in the clip, each note keeps its length, pitch and velocity")
        check(Set(rev.notes.map(\.id)) == Set(m.notes.map(\.id)) && rev.startBeats == m.startBeats && rev.lengthBeats == m.lengthBeats,
              "R CLIP MENU: Reverse MIDI keeps the same notes and the clip where it is")
        let twice = ClipReverse.reversedMIDI(rev)
        check(twice.notes.sorted { $0.pitch < $1.pitch }.elementsEqual(m.notes.sorted { $0.pitch < $1.pitch }) { a, b in
                  a.id == b.id && near(a.startBeats, b.startBeats) && near(a.lengthBeats, b.lengthBeats) },
              "R CLIP MENU: Reverse MIDI twice puts every note back")
        // A trimmed, looped clip: only the heard repeat (offset 1, 2 beats long) turns round.
        var loop = m
        loop.offsetBeats = 1; loop.looped = true; loop.loopLengthBeats = 2
        loop.notes = [MidiNote(pitch: 50, startBeats: 0.5, lengthBeats: 0.25), MidiNote(pitch: 52, startBeats: 1, lengthBeats: 0.5),
                      MidiNote(pitch: 53, startBeats: 5, lengthBeats: 0.5)]
        let lr = ClipReverse.reversedMIDI(loop)
        check(lr.notes.first { $0.pitch == 52 }.map { near($0.startBeats, 2.5) } == true
              && lr.notes.first { $0.pitch == 50 }.map { near($0.startBeats, 0.5) } == true
              && lr.notes.first { $0.pitch == 53 }.map { near($0.startBeats, 5) } == true,
              "R CLIP MENU: Reverse MIDI turns round only the heard repeat of a trimmed loop")
        // Controllers hold their values mirrored: pedal down 0.5…2 becomes down 2…3.5 of 0…4.
        var ped = Region(kind: .midi, name: "P", startBeats: 0, lengthBeats: 4)
        ped.controls = [MidiControl(beat: 0.5, controller: MidiControl.sustain, value: 127), MidiControl(beat: 2, controller: MidiControl.sustain, value: 0)]
        let pr = ClipReverse.reversedMIDI(ped)
        let held = { (c: [MidiControl], beat: Double) in c.last { $0.controller == MidiControl.sustain && $0.beat <= beat + 1e-9 }?.value ?? 0 }
        check([0.25, 1, 1.9, 2.5, 3, 3.6].allSatisfy { held(pr.controls, $0) == held(ped.controls, 4 - $0) },
              "R CLIP MENU: Reverse MIDI mirrors the pedal as held values (down 0.5…2 → down 2…3.5)")
        let pr2 = ClipReverse.reversedMIDI(pr)
        check(stride(from: 0.05, to: 4, by: 0.1).allSatisfy { held(pr2.controls, $0) == held(ped.controls, $0) },
              "R CLIP MENU: Reverse MIDI twice plays the pedal as before")
        check(ClipReverse.reversedMIDI(span) == span, "R CLIP MENU: Reverse MIDI leaves an audio clip alone")

        // Transpose.
        check(AudioClipEdits.transposedName("Keys", by: 2) == "Keys +2" && AudioClipEdits.transposedName("Keys +2", by: 3) == "Keys +5"
              && AudioClipEdits.transposedName("Keys +2", by: -2) == "Keys", "R CLIP MENU: transposed names keep one tag")
        check(AudioClipEdits.transposed(MusicalKey(root: 11, minor: true), by: 1).root == 0
              && AudioClipEdits.transposed(MusicalKey(root: 0, minor: false), by: -1).root == 11
              && AudioClipEdits.transposed(MusicalKey(root: 9, minor: true), by: 12).minor, "R CLIP MENU: the detected key moves with Transpose, mode kept")
        let rate = 44100.0, n = 22050
        let tone = (0..<n).map { Float(0.5 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
        let up = tone.withUnsafeBufferPointer { p in
            AudioClipEdits.pitchShifted(left: p.baseAddress!, right: p.baseAddress!, frames: n, sampleRate: rate, semitones: 12)
        }
        check(abs(up.left.count - n) <= 2, "R CLIP MENU: Transpose keeps the length (\(up.left.count) of \(n))")
        let f = zeroCrossingHz(Array(up.left[n / 4 ..< 3 * n / 4]), rate: rate)
        check(abs(f - 440) < 15, "R CLIP MENU: +12 moves a 220 Hz tone to 440 Hz (got \(Int(f)) Hz)")

        // Gain and fades.
        check(near(AudioClipEdits.gain(0, adding: 6), 6) && near(AudioClipEdits.gain(22, adding: 6), 24) && near(AudioClipEdits.gain(-46, adding: -6), -48),
              "R CLIP MENU: Gain steps add and stay inside −48…+24 dB")
        check(near(AudioClipEdits.clampedFade(8, length: 4, otherFade: 1), 3) && near(AudioClipEdits.clampedFade(-1, length: 4, otherFade: 0), 0),
              "R CLIP MENU: fades never pass the clip or the other fade")
        check(AudioClipEdits.fadeBeats(AudioClipEdits.fadeChoices.last!, beatsPerBar: 3) == 3, "R CLIP MENU: Fade › 1 Bar follows the time signature")

        // The clip as it plays (Export Clip / Add to Library).
        let src: [Float] = [1, 1, 1, 1, 1, 1, 1, 1]
        let plain = src.withUnsafeBufferPointer { p in
            AudioClipEdits.rendered(left: p.baseAddress!, right: p.baseAddress!, frames: 8, offset: 2, count: 4, loopFrames: nil, gainDecibels: 0, fadeIn: 0, fadeOut: 0)
        }
        check(plain.left == [1, 1, 1, 1], "R CLIP MENU: Export writes the region's span")
        let looped = src.withUnsafeBufferPointer { p in
            AudioClipEdits.rendered(left: p.baseAddress!, right: p.baseAddress!, frames: 8, offset: 0, count: 10, loopFrames: 3, gainDecibels: -6.0206, fadeIn: 0, fadeOut: 0)
        }
        check(looped.left.count == 10 && abs(looped.left[9] - 0.5) < 1e-3, "R CLIP MENU: a looped region exports every repeat, at its gain")
        let faded = src.withUnsafeBufferPointer { p in
            AudioClipEdits.rendered(left: p.baseAddress!, right: p.baseAddress!, frames: 8, offset: 0, count: 8, loopFrames: nil, gainDecibels: 0, fadeIn: 4, fadeOut: 4)
        }
        check(faded.left[0] == 0 && abs(faded.left[2] - 0.7071) < 1e-3 && abs(faded.left[7] - 0.3827) < 1e-3,
              "R CLIP MENU: Export carries the clip's fades, equal-power like playback")
        let past = src.withUnsafeBufferPointer { p in
            AudioClipEdits.rendered(left: p.baseAddress!, right: p.baseAddress!, frames: 8, offset: 6, count: 4, loopFrames: nil, gainDecibels: 0, fadeIn: 0, fadeOut: 0)
        }
        check(past.left == [1, 1, 0, 0], "R CLIP MENU: past the end of the file is silence")
        check(AudioClipEdits.fileName(for: "Drums: A/B", tempo: 96) == "Drums  A B 96 BPM.wav" && AudioClipEdits.fileName(for: "Loop 90bpm", tempo: 90) == "Loop 90bpm.wav",
              "R CLIP MENU: export names are safe for Files and carry the tempo once")
        check(AudioClipEdits.isLoop(followsTempo: true, tempo: nil, lengthBeats: 4, beatsPerBar: 4)
              && !AudioClipEdits.isLoop(followsTempo: false, tempo: nil, lengthBeats: 16, beatsPerBar: 4)
              && !AudioClipEdits.isLoop(followsTempo: false, tempo: 120, lengthBeats: 1, beatsPerBar: 4),
              "R CLIP MENU: Add to Library files loops under Loops, one-shots under Samples")
    }

    /// Frequency from rising zero crossings.
    static func zeroCrossingHz(_ x: [Float], rate: Double) -> Double {
        var crossings: [Int] = []
        for i in 1..<x.count where x[i - 1] < 0 && x[i] >= 0 { crossings.append(i) }
        guard crossings.count > 2, let a = crossings.first, let b = crossings.last else { return 0 }
        return Double(crossings.count - 1) * rate / Double(b - a)
    }
}
