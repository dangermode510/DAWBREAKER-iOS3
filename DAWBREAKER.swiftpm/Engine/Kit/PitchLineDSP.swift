// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PITCHLINE: live pitch correction (stock Audio FX)
//
// The voice is tracked and pulled to the nearest note of the key (Engine/PitchCorrection.swift,
// the same decisions TUNE makes) through the low-latency period shifter: about 0.5 ms behind at
// any buffer size, so a singer can record through it. On top of TUNE: VOICE (the range looked
// in: soprano … bass, instrument), HUMANIZE (held notes corrected more gently), FLEX TUNE (only a
// voice already near the note is corrected), KEEP VIBRATO (correct the slow pitch centre, let
// the wobble ride), DETUNE (the note grid's reference, ±50 cents), TRANSPOSE (whole semitones
// after the correction) and per-note bypass (a voice nearest a bypassed note is left as sung).
// Note-by-note editing of recordings is the NOTES page (Editors/TuneNoteEditorView.swift),
// opened from the plug-in window's bar.
//
// The face's screen reads `PitchLineDSP.history`: one record per 256-sample decision (sung pitch,
// the pitch that comes out, the note it is pulled to), about 190 a second at 48 kHz.

enum PitchLine {
    /// VOICE: the range the voice is looked for in. A narrower range means fewer octave
    /// mistakes (and less work); INSTRUMENT is the widest, 40 Hz to 1.2 kHz.
    static let voices = ["SOPRANO", "ALTO", "TENOR", "BARITONE", "BASS", "INSTRUMENT"]
    static let voiceHz: [(low: Float, high: Float)] = [(220, 1200), (150, 900), (110, 700), (80, 500), (60, 400), (40, 1200)]
    static let params: [KitParam] = {
        var p: [KitParam] = [
            .steps("pitchline.root", "KEY", NoteName.letters, 0),
            .steps("pitchline.scale", "SCALE", MusicScale.all.map(\.name), 0),
            .toggle("pitchline.songkey", "SONG KEY", on: true),
            .steps("pitchline.voice", "VOICE", voices, 5, auto: false),
            .knob("pitchline.speed", "SPEED", 0, 400, 20, .milliseconds),
            .knob("pitchline.amount", "AMOUNT", 0, 100, 100, .percent),
            .knob("pitchline.humanize", "HUMANIZE", 0, 100, 0, .percent),
            .knob("pitchline.flex", "FLEX TUNE", 0, 100, 0, .percent),
            .knob("pitchline.vibrato", "KEEP VIBRATO", 0, 100, 0, .percent),
            .knob("pitchline.detune", "DETUNE", -50, 50, 0),
            .count("pitchline.transpose", "TRANSPOSE", -12, 12, 0),
            .knob("pitchline.mix", "MIX", 0, 100, 100, .percent)
        ]
        // Per-note bypass: not automatable (a choice made once per song, like the key).
        for n in 0..<12 { p.append(.toggle("pitchline.bypass\(n)", "BYPASS \(NoteName.letters[n])", auto: false)) }
        return p
    }()
    static let ix = KitIndex(params)
    static let root = ix["pitchline.root"], scale = ix["pitchline.scale"], songKey = ix["pitchline.songkey"]
    static let voice = ix["pitchline.voice"], humanize = ix["pitchline.humanize"], flex = ix["pitchline.flex"]
    static let speed = ix["pitchline.speed"], amount = ix["pitchline.amount"], vibrato = ix["pitchline.vibrato"]
    static let detune = ix["pitchline.detune"], transpose = ix["pitchline.transpose"], mix = ix["pitchline.mix"]
    static let bypass0 = ix["pitchline.bypass0"]

    /// Meters for the face (KitMailbox.meters).
    enum Meter {
        /// The sung pitch as a MIDI number with cents (0 = none).
        static let sung = 0
        /// The note it is pulled to (−1 = none).
        static let target = 1
        /// The pitch classes it corrects to (the scale mask in force: the song's key or its own).
        static let mask = 2
        /// The level in (peak of the block, 0…1).
        static let level = 3
    }

    /// The scale mask in force: the song's key with SONG KEY on (when the song has one), else
    /// KEY + SCALE.
    static func mask(_ v: KitValues, songMask: UInt16) -> UInt16 {
        if v.on(songKey) && songMask != 0 { return songMask }
        return MusicScale.all[min(max(v.int(scale), 0), MusicScale.all.count - 1)].mask(root: min(max(v.int(root), 0), 11))
    }
}

/// The decisions as the face's screen draws them: one record per 256-sample hop. Written by the
/// audio thread, read by the face (whole words, no lock: a torn record only draws one point off).
final class PitchHistoryRing {
    static let size = 1024
    struct Record { var sung: Float; var out: Float; var target: Float }
    private let buf: UnsafeMutablePointer<Record>
    private var w = 0
    /// Records written since the ring was made.
    private(set) var written = 0

    init() {
        buf = .allocate(capacity: PitchHistoryRing.size)
        buf.initialize(repeating: Record(sung: 0, out: 0, target: -1), count: PitchHistoryRing.size)
    }
    deinit { buf.deallocate() }

    @inline(__always) func write(_ r: Record) {
        buf[w] = r
        w += 1
        if w >= PitchHistoryRing.size { w = 0 }
        written &+= 1
    }

    /// Main thread: the newest `count` records, oldest first.
    func read(_ count: Int) -> [Record] {
        let n = min(count, PitchHistoryRing.size)
        let end = w
        return (0..<n).map { i in
            var j = end - n + i
            if j < 0 { j += PitchHistoryRing.size }
            return buf[j]
        }
    }
}

final class PitchLineDSP: KitEffectDSP, SongKeyFollower {
    private var corrector = PitchCorrector()
    private var shifter = PeriodShifter()
    private let dryL = DelayLine(), dryR = DelayLine()
    let history = PitchHistoryRing()
    /// Set by the engine from the project's key (SONG KEY on); whole-word write.
    var songMask: UInt16 = 0
    private var lastSpeed = -1.0
    private var lastVoice = -1
    private var blockPeak: Float = 0

    /// The period shifter's resting delay (about 0.5 ms), the same at every buffer size.
    var latencySamples: Int { shifter.baseDelay - 1 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        corrector.prepare(sampleRate: sampleRate)
        shifter.prepare(sampleRate: sampleRate)
        dryL.prepare(maxSeconds: 0.01, sampleRate: sampleRate); dryR.prepare(maxSeconds: 0.01, sampleRate: sampleRate)
        lastSpeed = -1; lastVoice = -1
    }

    func reset() { corrector.reset(); shifter.reset(); dryL.reset(); dryR.reset() }

    func process(_ block: StereoBlock, _ v: KitValues) {
        corrector.mask = PitchLine.mask(v, songMask: songMask)
        var bypass: UInt16 = 0
        for n in 0..<12 where v.on(PitchLine.bypass0 + n) { bypass |= 1 << UInt16(n) }
        corrector.bypass = bypass
        corrector.amount = v.f(PitchLine.amount) / 100
        corrector.keepVibrato = v.f(PitchLine.vibrato) / 100
        corrector.humanize = v.f(PitchLine.humanize) / 100
        corrector.flex = v.f(PitchLine.flex) / 100
        let voice = min(max(v.int(PitchLine.voice), 0), PitchLine.voices.count - 1)
        if voice != lastVoice {
            lastVoice = voice
            corrector.setRange(low: PitchLine.voiceHz[voice].low, high: PitchLine.voiceHz[voice].high)
        }
        corrector.detune = v.f(PitchLine.detune) / 100
        corrector.transpose = Float(v.int(PitchLine.transpose))
        if v[PitchLine.speed] != lastSpeed { lastSpeed = v[PitchLine.speed]; corrector.setSpeed(milliseconds: lastSpeed) }
        let mix = v.f(PitchLine.mix) / 100
        let dryDelay = shifter.baseDelay          // read(d) after push is d − 1 back: the shifter's delay
        shifter.set(semitones: corrector.shift)   // TRANSPOSE moves even before the first decision
        var top: Float = 0
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            let a = max(abs(l), abs(r))
            if a > top { top = a }
            if corrector.push((l + r) * 0.5) {
                shifter.set(semitones: corrector.shift)
                let sung = corrector.sung
                history.write(.init(sung: sung, out: sung > 0 ? sung + corrector.shift : 0, target: Float(corrector.target)))
            }
            let (wl, wr) = shifter.process(l, r, period: corrector.period)
            dryL.push(l); dryR.push(r)
            let dl = dryL.readInt(dryDelay), dr = dryR.readInt(dryDelay)
            block.left[i] = dl + (wl - dl) * mix
            block.right[i] = dr + (wr - dr) * mix
        }
        blockPeak = top
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[PitchLine.Meter.sung] = corrector.sung
        out[PitchLine.Meter.target] = Float(corrector.target)
        out[PitchLine.Meter.mask] = Float(corrector.mask)
        out[PitchLine.Meter.level] = blockPeak
    }
}
