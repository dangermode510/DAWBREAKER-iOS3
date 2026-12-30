// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PITCHLINE: live pitch correction (stock Audio FX)
//
// The voice is tracked and pulled to the nearest note of the key by PITCHLINE's own engine
// (Engine/Kit/PitchLineEngine.swift; TUNE in the 500-series rack runs a separate one) in one
// of three MODEs, all on one pitch-synchronous shifter: LIVE (about 0.5 ms at every rate from
// 44.1 to 192 kHz and any buffer size: sing and perform through it), LOW LATENCY (an 8 ms
// look-ahead) and HIGH QUALITY (a 25 ms look-ahead: every correction lands on the sound it was
// heard in; for the mix).
// VOICE (the range looked in: SOPRANO, ALTO / TENOR, LOW MALE, INSTRUMENT; LEARN listens to
// a few seconds of singing and picks it), HUMANIZE (held notes
// stay on pitch, their wobble breathes), FLEX TUNE (the note lands, only moves near it are tuned), KEEP
// VIBRATO (correct the slow pitch centre, let the wobble ride), DETUNE (the note grid's
// reference, ±50 cents), TRANSPOSE (whole semitones after the correction) and per-note bypass
// (a voice nearest a bypassed note is left as sung).
// Note-by-note editing of recordings is the NOTES page (Editors/TuneNoteEditorView.swift),
// opened from the plug-in window's bar.
//
// The face's screen reads `PitchLineDSP.history`: one record per decision (sung pitch, the pitch
// that comes out, the note it is pulled to), about 190 a second at every rate.

enum PitchLine {
    /// VOICE: the range the voice is looked for in. A narrower range means fewer octave
    /// mistakes and a quicker ear (a new note heard in about 12 ms):
    ///   SOPRANO       high female voices and falsetto (160 Hz – 1.2 kHz)
    ///   ALTO / TENOR  mid-range voices: most male tenors and lower female voices (90 – 800 Hz)
    ///   LOW MALE      baritone and bass (50 – 400 Hz)
    ///   INSTRUMENT    the widest, 40 Hz – 1.2 kHz (a new note heard in about 28 ms)
    static let voices = ["SOPRANO", "ALTO / TENOR", "LOW MALE", "INSTRUMENT"]
    static let voiceHz: [(low: Float, high: Float)] = [(160, 1200), (90, 800), (50, 400), (40, 1200)]
    /// LEARN: seconds of singing heard before the range is picked.
    static let learnSeconds = 3.0

    /// The range LEARN picks from what it heard (MIDI notes: the middle, and the 10th and 90th
    /// percentiles): INSTRUMENT when it reaches below C2 or above C6, SOPRANO from a middle at
    /// F#4 up, LOW MALE under F3, ALTO / TENOR between.
    static func learnedVoice(median: Int, low: Int, high: Int) -> Int {
        if low < 36 || high > 84 { return 3 }
        if median >= 66 { return 0 }
        if median < 53 { return 2 }
        return 1
    }

    /// Songs saved with the six-range VOICE (SOPRANO, ALTO, TENOR, BARITONE, BASS, INSTRUMENT).
    static func migrate(_ v: inout [String: Double]) {
        guard v["pitchline.range"] == nil, let old = v["pitchline.voice"] else { return }
        v["pitchline.range"] = [0, 1, 1, 2, 2, 3][min(max(Int(old.rounded()), 0), 5)]
    }
    /// MODE: how long the sound waits for the tracker before it is shifted. Every MODE shifts with
    /// the same pitch-synchronous engine; the wait decides how exactly each correction lands on
    /// the sound it was heard in:
    ///   LIVE          no wait (about 0.5 ms in all): sing and perform through it. A correction
    ///                 lands as long after the sound as the tracker takes to hear it (6–16 ms).
    ///   LOW LATENCY   8 ms: on time for high and middle voices (SOPRANO, ALTO / TENOR), half
    ///                 the lag for low ones; for tracking and overdubs.
    ///   HIGH QUALITY  25 ms: on time for every voice range, with longer splices; for mixing and
    ///                 bouncing (delay compensation hides the wait).
    static let modes = ["LIVE", "LOW LATENCY", "HIGH QUALITY"]
    /// The wait each MODE adds before the shifter, in seconds (a switch, not a table: read on the
    /// audio thread).
    static func lookAheadSeconds(_ mode: Int) -> Double {
        switch mode {
        case 1: return 0.0075
        case 2: return 0.025
        default: return 0
        }
    }
    /// STYLE: MODERN (clean and transparent: the formants stay the singer's, FORMANT SHIFT, FLEX
    /// TUNE and every MODE) or CLASSIC (the hard-tuned sound: formants ride with the pitch, a
    /// little brighter, note changes twice as fast, always LIVE; no FLEX TUNE, no FORMANT).
    static let styles = ["MODERN", "CLASSIC"]
    static let params: [KitParam] = {
        var p: [KitParam] = [
            .steps("pitchline.mode", "MODE", modes, 0, auto: false),
            .steps("pitchline.style", "STYLE", styles, 0, auto: false),
            .toggle("pitchline.formanton", "FORMANT", on: true),
            .knob("pitchline.formant", "FORMANT SHIFT", -12, 12, 0),
            .steps("pitchline.root", "KEY", NoteName.letters, 0),
            .steps("pitchline.scale", "SCALE", MusicScale.all.map(\.name), 0),
            .toggle("pitchline.songkey", "FOLLOW PROJECT KEY", on: true),
            .steps("pitchline.range", "VOICE", voices, 3, auto: false),
            .toggle("pitchline.learn", "LEARN", auto: false),
            // SPEED: how fast a note lands (it always lands). Cubic: 25 % of the knob = 6 ms,
            // 50 % = 50 ms, 75 % = 170 ms, 100 % = 400 ms.
            .time("pitchline.speed", "SPEED", 400, 5),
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
    static let voice = ix["pitchline.range"], learn = ix["pitchline.learn"], humanize = ix["pitchline.humanize"], flex = ix["pitchline.flex"]
    static let speed = ix["pitchline.speed"], amount = ix["pitchline.amount"], vibrato = ix["pitchline.vibrato"]
    static let detune = ix["pitchline.detune"], transpose = ix["pitchline.transpose"], mix = ix["pitchline.mix"]
    static let bypass0 = ix["pitchline.bypass0"], mode = ix["pitchline.mode"], style = ix["pitchline.style"]
    static let formantOn = ix["pitchline.formanton"], formant = ix["pitchline.formant"]

    /// The path that plays: CLASSIC is always LIVE.
    static func path(mode: Int, classic: Bool) -> Int { classic ? 0 : min(max(mode, 0), modes.count - 1) }

    /// The delay a MODE adds at a sample rate, in samples (what delay compensation is told): the
    /// look-ahead plus the shifter's resting delay.
    static func latency(mode: Int, sampleRate: Double) -> Int {
        lookAhead(mode: mode, sampleRate: sampleRate) + PitchLineShifter.baseDelay(sampleRate) - 1
    }

    static func lookAhead(mode: Int, sampleRate: Double) -> Int {
        Int((sampleRate * lookAheadSeconds(mode)).rounded())
    }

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
        /// LEARN: how much singing it has heard (0…1), and the range it picked (−1 = not yet).
        static let learnHeard = 4
        static let learned = 5
        /// Measured after the insert’s own rack Dry/Wet and bypass, not the target.
        static let outputPitch = 6
        static let outputLevel = 7
        static let appliedCents = 8
    }

    /// The scale mask in force: the song's key with SONG KEY on (when the song has one), else
    /// KEY + SCALE.
    static func mask(_ v: KitValues, songMask: UInt16) -> UInt16 {
        if v.on(songKey) && songMask != 0 { return songMask }
        return MusicScale.all[min(max(v.int(scale), 0), MusicScale.all.count - 1)].mask(root: min(max(v.int(root), 0), 11))
    }
}

/// The decisions as the face's screen draws them: one record per decision (about 5.3 ms). Written by the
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

/// A kit effect whose delay depends on its parameters (PITCHLINE's MODE and STYLE). The engine
/// writes the saved values before it reads `latencySamples` on every graph apply, so delay
/// compensation and the path that plays always agree (main thread, whole-word writes).
protocol KitLatencyModes: AnyObject {
    /// The parameters that set the delay, in the plug-in's saved state.
    var latencyParameters: [String] { get }
    /// Their saved values, in that order.
    func setLatencyValues(_ values: [Double])
}

final class PitchLineDSP: KitEffectDSP, SongKeyFollower, KitLatencyModes {
    private var corrector = PitchLineCorrector()
    private var shifter = PitchLineShifter()
    /// The decisions, each played on the sound it was heard in.
    private var schedule = PitchLineSchedule()
    /// LOW LATENCY's and HIGH QUALITY's look-ahead: the audio waits here while the tracker hears it.
    private let aheadL = DelayLine(), aheadR = DelayLine()
    /// MODERN with FORMANT on: the formants come off before the shifter and go back after it.
    private let formants = FormantLPC()
    /// CLASSIC's brightness: a gentle high shelf on the corrected sound (+2 dB above ~3 kHz).
    private var shelfL: Float = 0, shelfR: Float = 0, shelfCoef: Float = 0
    /// MIX: the input, delayed by exactly the path's latency.
    private let dryL = DelayLine(), dryR = DelayLine()
    let history = PitchHistoryRing()
    /// Set by the engine from the project's key (SONG KEY on); whole-word write.
    var songMask: UInt16 = 0
    /// An immutable graph slot's effective MODE and STYLE. Monitoring never edits the preset.
    /// CLASSIC stays CLASSIC; only the look-ahead is shortened by Low Latency Mode.
    struct Configuration: Equatable {
        var mode: Int = 0
        var classic = false
        init(mode: Int = 0, classic: Bool = false, liveMonitoring: Bool = false) {
            self.mode = liveMonitoring ? 0 : min(max(mode, 0), PitchLine.modes.count - 1)
            self.classic = classic
        }
    }
    /// The slot installs its own configuration on the render thread. Standalone processors
    /// (offline tests) configure it before rendering. Graph building never writes it concurrently.
    private(set) var configuration = Configuration()
    var latencyMode: Int { configuration.mode }
    var classic: Bool { configuration.classic }
    let latencyParameters = ["pitchline.mode", "pitchline.style"]
    func setLatencyValues(_ values: [Double]) {
        configuration = Configuration(mode: values.first.map { Int($0.rounded()) } ?? latencyMode,
                                      classic: values.count > 1 ? values[1] >= 0.5 : classic)
    }
    @inline(__always) func useConfiguration(_ value: Configuration) { configuration = value }
    func latencySamples(for configuration: Configuration) -> Int {
        PitchLine.latency(mode: PitchLine.path(mode: configuration.mode, classic: configuration.classic),
                          sampleRate: sampleRate)
    }
    /// The path the last block played (a change starts the new one clean).
    private var playing = -1
    private var wasFormantEnabled = false
    private var sampleRate: Double = 48_000
    private var lastSpeed = -1.0
    private var lastVoice = -1
    /// LEARN: notes heard (one count per decision, by MIDI note), how many, and the pick.
    private var learnCounts = [Int](repeating: 0, count: 128)
    private var learnHeard = 0
    private var learning = false
    private var learned = -1
    private var voiceInput = PitchVoiceInput(), colourInput = PitchVoiceInput()
    private var blockPeak: Float = 0
    private var outputTracker = PitchLineTracker()
    private var outputVoice = PitchVoiceInput()

    /// A PITCHLINE set to a MODE and STYLE (the self-test and CPU table; the engine writes the
    /// saved ones).
    static func inMode(_ mode: Int, classic: Bool = false) -> PitchLineDSP {
        let d = PitchLineDSP()
        d.setLatencyValues([Double(mode), classic ? 1 : 0])
        return d
    }

    private var path: Int { PitchLine.path(mode: latencyMode, classic: classic) }
    var latencySamples: Int { PitchLine.latency(mode: path, sampleRate: sampleRate) }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        corrector.prepare(sampleRate: sampleRate)
        outputTracker.fastAcquire = true
        outputTracker.minimumMeanSquare = 1e-7
        outputTracker.analysisStride = 4
        outputTracker.prepare(sampleRate: sampleRate)
        outputVoice.prepare(sampleRate: sampleRate)
        voiceInput.prepare(sampleRate: sampleRate); colourInput.prepare(sampleRate: sampleRate)
        shifter.prepare(sampleRate: sampleRate)
        shifter.bandLimited = true
        schedule.prepare(hopSize: corrector.hopSize)
        let longest = PitchLine.lookAheadSeconds(2) + 0.005
        aheadL.prepare(maxSeconds: longest, sampleRate: sampleRate)
        aheadR.prepare(maxSeconds: longest, sampleRate: sampleRate)
        formants.prepare(sampleRate: sampleRate)
        shelfCoef = Float(1 - exp(-2 * Double.pi * 3000 / sampleRate))
        dryL.prepare(maxSeconds: 0.1, sampleRate: sampleRate); dryR.prepare(maxSeconds: 0.1, sampleRate: sampleRate)
        lastSpeed = -1; lastVoice = -1; playing = -1
    }

    func reset() {
        corrector.reset(); voiceInput.reset(); clearPaths()
        outputTracker.reset(); outputVoice.reset()
    }

    private func clearPaths() {
        shifter.reset(); schedule.reset(ratio: 1); aheadL.reset(); aheadR.reset()
        formants.reset(); colourInput.reset(); wasFormantEnabled = false; shelfL = 0; shelfR = 0; dryL.reset(); dryR.reset()
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let classic = self.classic
        corrector.mask = PitchLine.mask(v, songMask: songMask)
        var bypass: UInt16 = 0
        for n in 0..<12 where v.on(PitchLine.bypass0 + n) { bypass |= 1 << UInt16(n) }
        corrector.bypass = bypass
        // AMOUNT, KEEP VIBRATO and HUMANIZE on the shared early-in curve (MixLaw, like every MIX):
        // 1 % already moves the sound, 25 % does about 40 %, 50 % about two thirds, 100 % all.
        corrector.amount = MixLaw.wet(v.f(PitchLine.amount) / 100)
        corrector.keepVibrato = MixLaw.wet(v.f(PitchLine.vibrato) / 100)
        corrector.humanize = MixLaw.wet(v.f(PitchLine.humanize) / 100)
        corrector.flex = classic ? 0 : v.f(PitchLine.flex) / 100
        let voice = min(max(v.int(PitchLine.voice), 0), PitchLine.voices.count - 1)
        let learnOn = v.on(PitchLine.learn)
        if learnOn != learning {
            // LEARN on: listen over the widest range; off: back to the chosen range.
            learning = learnOn
            learnHeard = 0; learned = -1
            for i in learnCounts.indices { learnCounts[i] = 0 }
            if learnOn { corrector.setRange(low: 40, high: 1200) }
            lastVoice = -1
        }
        if voice != lastVoice && !learning {
            lastVoice = voice
            corrector.setRange(low: PitchLine.voiceHz[voice].low, high: PitchLine.voiceHz[voice].high)
        }
        corrector.detune = v.f(PitchLine.detune) / 100
        corrector.transpose = Float(v.int(PitchLine.transpose))
        // CLASSIC: note changes twice as fast.
        let speed = v[PitchLine.speed] * (classic ? 0.5 : 1)
        if speed != lastSpeed { lastSpeed = speed; corrector.setSpeed(milliseconds: speed) }
        // MIX is how much of PITCHLINE's move is heard, always as ONE voice: it scales the pitch
        // move (correction, DETUNE, TRANSPOSE), the formant shift and CLASSIC's colour on the
        // shared early-in curve. Blending the input under a pitch-moved copy would sound two
        // voices a few cents apart (a chorus), so the input is only heard as it is at 0.
        let mixKnob = v.f(PitchLine.mix) / 100
        let mix = MixLaw.wet(mixKnob)
        let wet = min(1, mixKnob * 100)
        let path = self.path
        let formant = !classic && v.on(PitchLine.formantOn)
        if path != playing {
            // A new path starts clean (the old one's delay lines hold another delay).
            clearPaths()
            shifter.setFades(smooth: path == 2)
            wasFormantEnabled = formant // clearPaths already reset the envelope
            playing = path
        }
        let latency = PitchLine.latency(mode: path, sampleRate: sampleRate)
        let dryDelay = latency + 1                // readInt(d) after push is d − 1 back
        let lookAhead = PitchLine.lookAhead(mode: path, sampleRate: sampleRate)
        corrector.aheadSamples = lookAhead
        if formant {
            // The filter state is not clocked with FORMANT off. Re-enable from
            // a fresh envelope rather than replaying the old vowel and gain history.
            if !wasFormantEnabled { formants.reset(); colourInput.reset() }
            formants.factor = powf(2, v.f(PitchLine.formant) * mix / 12)
            // The actual read-head age is supplied for every coloured sample below.
        }
        wasFormantEnabled = formant
        // TRANSPOSE moves even before the first decision.
        schedule.hold(ratio: powf(2, corrector.shift * mix / 12))
        var top: Float = 0
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            let a = max(abs(l), abs(r))
            if a > top { top = a }
            if corrector.push(voiceInput.sample(l, r)) {
                let moved = corrector.shift * mix
                schedule.add(ratio: powf(2, moved / 12), period: corrector.period,
                             heardAgo: corrector.heardSamplesAgo, ahead: lookAhead)
                let sung = corrector.sung
                if learning && learned < 0 && sung > 0 { listen(sung) }
                history.write(.init(sung: sung, out: sung > 0 ? sung + moved : 0, target: Float(corrector.target)))
            }
            schedule.advance()
            shifter.ratio = schedule.ratio
            // The sound going into the shifter (after the look-ahead).
            var inL = l, inR = r
            if lookAhead > 0 {
                aheadL.push(l); aheadR.push(r)
                inL = aheadL.readInt(lookAhead + 1); inR = aheadR.readInt(lookAhead + 1)
            }
            if formant {
                formants.fundamentalPeriod = schedule.period
                formants.analyse(colourInput.sample(inL, inR), left: inL, right: inR)
                (inL, inR) = formants.whiten(inL, inR)
            }
            var (wl, wr) = shifter.process(inL, inR, period: schedule.period)
            if formant {
                formants.colourDelay = shifter.readAge
                formants.alternateDelay = shifter.alternateAge
                formants.alternateWeight = shifter.alternateWeight
                (wl, wr) = formants.color(wl, wr)
            }
            if classic {
                shelfL += (wl - shelfL) * shelfCoef; shelfR += (wr - shelfR) * shelfCoef
                wl += (wl - shelfL) * 0.26 * mix; wr += (wr - shelfR) * 0.26 * mix
            }
            dryL.push(l); dryR.push(r)
            let dl = dryL.readInt(dryDelay), dr = dryR.readInt(dryDelay)
            // Full wet must never pass through a dry summing expression. Only the
            // intentional near-zero MIX transition may blend to the latency-aligned input.
            if wet >= 1 {
                block.left[i] = wl; block.right[i] = wr
            } else if wet <= 0 {
                block.left[i] = dl; block.right[i] = dr
            } else {
                block.left[i] = dl + (wl - dl) * wet
                block.right[i] = dr + (wr - dr) * wet
            }
        }
        blockPeak = top
    }

    /// LEARN: one decision's pitch; after `learnSeconds` of singing, the range it fits.
    private func listen(_ sung: Float) {
        learnCounts[min(max(Int(sung.rounded()), 0), 127)] += 1
        learnHeard += 1
        let needed = Int(PitchLine.learnSeconds * sampleRate / Double(corrector.hopSize))
        guard learnHeard >= needed else { return }
        var seen = 0, low = -1, median = -1, high = -1
        for n in 0..<128 {
            seen += learnCounts[n]
            if low < 0 && seen * 10 >= learnHeard { low = n }
            if median < 0 && seen * 2 >= learnHeard { median = n }
            if high < 0 && seen * 10 >= learnHeard * 9 { high = n }
        }
        learned = PitchLine.learnedVoice(median: median, low: low, high: high)
        // Apply immediately on the audio side even if the editor is closed. The native face
        // commits the selected range and turns Learn off in one undoable model edit.
        corrector.setRange(low: PitchLine.voiceHz[learned].low, high: PitchLine.voiceHz[learned].high)
    }

    /// The bridge calls this AFTER the rack wet/dry mix. It is a separate detector
    /// which cannot feed the correction or misrepresent the commanded target as sound.
    func observeOutput(_ block: StereoBlock, meters: UnsafeMutablePointer<Float>) {
        var peak: Float = 0
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            peak = max(peak, max(abs(l), abs(r)))
            outputTracker.push(outputVoice.sample(l, r))
        }
        let hz = outputTracker.hz
        meters[PitchLine.Meter.outputPitch] = hz > 0 && peak > 0.0001 ? 69 + 12 * log2f(hz / 440) : 0
        meters[PitchLine.Meter.outputLevel] = peak
        meters[PitchLine.Meter.appliedCents] = 1200 * log2f(max(0.001, schedule.ratio))
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[PitchLine.Meter.sung] = corrector.sung
        out[PitchLine.Meter.target] = Float(corrector.target)
        out[PitchLine.Meter.mask] = Float(corrector.mask)
        out[PitchLine.Meter.level] = blockPeak
        let needed = PitchLine.learnSeconds * sampleRate / Double(corrector.hopSize)
        out[PitchLine.Meter.learnHeard] = learning ? Float(min(1, Double(learnHeard) / needed)) : 0
        out[PitchLine.Meter.learned] = Float(learned)
    }
}
