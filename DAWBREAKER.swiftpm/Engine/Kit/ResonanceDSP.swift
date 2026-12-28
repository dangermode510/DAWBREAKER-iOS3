// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - RESONANCE: tuned resonator bank (stock Audio FX)
//
// The input excites a bank of up to 16 tuned resonators (two-pole, each with unity gain at its
// own pitch), so whatever plays sings back in the chosen notes.
//   MODE       SCALE (the SCALE's notes up from ROOT in OCTAVE), CHORD (the CHORD's notes, stacked
//              up through the octaves), HARMONIC (ROOT's overtones: 1, 2, 3 … times its pitch) or
//              INHARMONIC (overtones stretched like a stiff string or a bar: k·√(1 + B·k²), B set
//              by STRETCH), VOICES resonators of it, from ROOT up.
//   DECAY      how long each resonator rings (60 dB, 0.05–20 s); DAMPING shortens the higher ones
//              (at 100 % a resonator 3 octaves above ROOT rings a ninth as long).
//   EXCITE     what drives the bank: AMOUNT (level in), TONE (dark ← flat → bright: a tilt on the
//              input), TRANSIENTS (0: the whole input; 100: only the starts of its hits).
//   WIDTH      the resonators spread across the stereo field (alternating sides, wider as they
//              rise); 0 = all in the centre.
// The wet is levelled so a broad sound keeps about its level at any DECAY and VOICES (the bank's
// summed power is normalised); MIX against the dry, OUTPUT. No latency. The bank runs eight
// resonators at a time (SIMD), two passes at most. Nothing allocates in `process`.

enum Resonance {
    static let typeID = "danger.resonance"
    static let modes = ["SCALE", "CHORD", "HARMONIC", "INHARMONIC"]
    static let roots = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    static let octaves = ["1", "2", "3", "4", "5"]
    static let scaleNames = MusicScale.all.map { $0.name.uppercased() }
    static let chords = ["MAJOR", "MINOR", "SUS2", "SUS4", "MAJ 7", "MIN 7", "DOM 7", "ADD 9", "POWER", "DIM"]
    static let chordTones: [[Int]] = [[0, 4, 7], [0, 3, 7], [0, 2, 7], [0, 5, 7], [0, 4, 7, 11], [0, 3, 7, 10], [0, 4, 7, 10],
                                      [0, 4, 7, 14], [0, 7], [0, 3, 6]]
    static let maxVoices = 16

    static let params: [KitParam] = [
        .steps("rs.mode", "MODE", modes, 0),
        .steps("rs.root", "ROOT", roots, 0),
        .steps("rs.octave", "OCTAVE", octaves, 2),
        .steps("rs.scale", "SCALE", scaleNames, 10),
        .toggle("rs.songkey", "FOLLOW PROJECT KEY", on: true),
        .steps("rs.chord", "CHORD", chords, 1),
        .knob("rs.voices", "VOICES", 1, 16, 8),
        .knob("rs.stretch", "STRETCH", 0, 100, 40, .percent),
        .knob("rs.decay", "DECAY", 0.05, 20, 2, log: true),
        .knob("rs.damp", "DAMPING", 0, 100, 30, .percent),
        .knob("rs.amount", "AMOUNT", -24, 12, 0, .decibels),
        .knob("rs.tone", "TONE", 0, 100, 50, .percent),
        .knob("rs.transient", "TRANSIENTS", 0, 100, 0, .percent),
        .knob("rs.width", "WIDTH", 0, 100, 60, .percent),
        .knob("rs.mix", "MIX", 0, 100, 50, .percent),
        .knob("rs.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let mode = ix["rs.mode"], root = ix["rs.root"], octave = ix["rs.octave"], scale = ix["rs.scale"], chord = ix["rs.chord"]
    static let voices = ix["rs.voices"], stretch = ix["rs.stretch"], decay = ix["rs.decay"], damp = ix["rs.damp"]
    static let amount = ix["rs.amount"], tone = ix["rs.tone"], transient = ix["rs.transient"], width = ix["rs.width"]
    static let mix = ix["rs.mix"], output = ix["rs.output"]

    /// What the face reads: each resonator's level now (0…), then each one's pitch (MIDI note, with
    /// cents as the fraction); a pitch of 0 = that resonator is not in use.
    enum Meter { static let levels = 0, pitches = 16 }

    /// The resonators' pitches (MIDI note numbers, fractional) for the settings, written into
    /// `out` (`voices` of them, at most `maxVoices`). Allocates nothing (the audio thread calls it).
    static func pitches(mode: Int, root: Int, octave: Int, scale: Int, chord: Int, voices: Int, stretch: Double,
                        into out: UnsafeMutablePointer<Double>) {
        let base = Double(12 * (octave + 2) + min(max(root, 0), 11))     // OCTAVE "1" = C1 (MIDI 24)
        let n = min(max(voices, 1), maxVoices)
        switch mode {
        case 1:
            let tones = chordTones[min(max(chord, 0), chordTones.count - 1)]
            for k in 0..<n { out[k] = base + Double(tones[k % tones.count] + 12 * (k / tones.count)) }
        case 2, 3:
            let b = mode == 3 ? 0.01 * pow(stretch / 100, 2) : 0           // up to B = 0.01
            for k in 0..<n {
                let h = Double(k + 1)
                out[k] = base + 12 * log2(h * (1 + b * h * h).squareRoot())
            }
        default:
            let degrees = MusicScale.all[min(max(scale, 0), MusicScale.all.count - 1)].degrees
            for k in 0..<n { out[k] = base + Double(degrees[k % degrees.count] + 12 * (k / degrees.count)) }
        }
    }
    /// The same, as a list (main thread: the face).
    static func pitches(_ v: (Int) -> Double) -> [Double] {
        let n = min(max(Int(v(voices).rounded()), 1), maxVoices)
        let buf = UnsafeMutablePointer<Double>.allocate(capacity: maxVoices)
        defer { buf.deallocate() }
        pitches(mode: Int(v(mode).rounded()), root: Int(v(root).rounded()), octave: Int(v(octave).rounded()), scale: Int(v(scale).rounded()),
                chord: Int(v(chord).rounded()), voices: n, stretch: v(stretch), into: buf)
        return Array(UnsafeBufferPointer(start: buf, count: n))
    }

    static func hz(_ pitch: Double) -> Double { 440 * pow(2, (pitch - 69) / 12) }
}

final class ResonanceDSP: KitEffectDSP {
    typealias Lanes = SIMD8<Float>
    var latencySamples: Int { 0 }

    private var sampleRate = 48_000.0
    // Two lanes of eight: coefficients, states, pan gains.
    private var b0 = (Lanes(), Lanes()), c1 = (Lanes(), Lanes()), c2 = (Lanes(), Lanes())
    private var y1 = (Lanes(), Lanes()), y2 = (Lanes(), Lanes())
    private var gl = (Lanes(), Lanes()), gr = (Lanes(), Lanes())
    private var level = (Lanes(), Lanes())
    private var lanesInUse = 1
    private var wetGain: Float = 1
    private let madeKey = UnsafeMutablePointer<Double>.allocate(capacity: 11)
    private let pitchesNow = UnsafeMutablePointer<Double>.allocate(capacity: 16)
    private let wanted = UnsafeMutablePointer<Double>.allocate(capacity: 16)
    private var toneState: Float = 0, fast: Float = 0, slow: Float = 0
    private var fastCoef: Float = 0, slowCoef: Float = 0, levelCoef: Float = 0
    private var mixRamp = GainRamp(), outRamp = GainRamp(), inRamp = GainRamp()

    init() {
        madeKey.initialize(repeating: .nan, count: 11)
        pitchesNow.initialize(repeating: 0, count: 16); wanted.initialize(repeating: 0, count: 16)
    }
    deinit { madeKey.deallocate(); pitchesNow.deallocate(); wanted.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        fastCoef = Float(1 - exp(-1 / (0.0005 * sampleRate)))
        slowCoef = Float(1 - exp(-1 / (0.03 * sampleRate)))
        levelCoef = Float(1 - exp(-1 / (0.05 * sampleRate)))
        for k in 0..<11 { madeKey[k] = .nan }
        reset()
    }

    func reset() {
        y1 = (Lanes(), Lanes()); y2 = (Lanes(), Lanes()); level = (Lanes(), Lanes())
        toneState = 0; fast = 0; slow = 0
        mixRamp = GainRamp(); outRamp = GainRamp(); inRamp = GainRamp()
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for k in 0..<8 { out[Resonance.Meter.levels + k] = level.0[k]; out[Resonance.Meter.levels + 8 + k] = level.1[k] }
        for k in 0..<16 { out[Resonance.Meter.pitches + k] = Float(pitchesNow[k]) }
    }

    /// The bank for the settings (only when a setting it hangs on moved; no allocation: `made`
    /// keeps its capacity and the pitch list is written into place).
    private func design(_ v: KitValues) {
        var same = true
        for k in 0..<11 {
            let now: Double
            switch k {
            case 0: now = v[Resonance.mode]
            case 1: now = v[Resonance.root]
            case 2: now = v[Resonance.octave]
            case 3: now = v[Resonance.scale]
            case 4: now = v[Resonance.chord]
            case 5: now = v[Resonance.voices]
            case 6: now = v[Resonance.stretch]
            case 7: now = v[Resonance.decay]
            case 8: now = v[Resonance.damp]
            case 9: now = v[Resonance.width]
            default: now = sampleRate
            }
            if madeKey[k] != now { madeKey[k] = now; same = false }
        }
        if same { return }
        let n = min(max(Int(v[Resonance.voices].rounded()), 1), Resonance.maxVoices)
        Resonance.pitches(mode: v.int(Resonance.mode), root: v.int(Resonance.root), octave: v.int(Resonance.octave),
                          scale: v.int(Resonance.scale), chord: v.int(Resonance.chord), voices: n, stretch: v[Resonance.stretch], into: wanted)
        let pitches = wanted
        let decay = max(v[Resonance.decay], 0.01), damp = v[Resonance.damp] / 100
        let rootHz = Resonance.hz(pitches[0])
        let width = Float(v[Resonance.width] / 100)
        var power = 0.0
        var nb0 = (Lanes(), Lanes()), nc1 = (Lanes(), Lanes()), nc2 = (Lanes(), Lanes()), ngl = (Lanes(), Lanes()), ngr = (Lanes(), Lanes())
        for k in 0..<Resonance.maxVoices {
            var b: Float = 0, a1: Float = 0, a2: Float = 0, left: Float = 0, right: Float = 0
            pitchesNow[k] = 0
            if k < n {
                let f = Resonance.hz(pitches[k])
                if f < 0.45 * sampleRate {
                    pitchesNow[k] = pitches[k]
                    // DAMPING: decay ÷ (1 + 8·damp·octaves above ROOT / 3).
                    let octavesUp = max(0, log2(f / rootHz))
                    let t60 = decay / (1 + 8 * damp * octavesUp / 3)
                    let r = pow(10, -3 / (t60 * sampleRate))
                    let w = 2 * Double.pi * f / sampleRate
                    // Unity gain at the resonator's own pitch.
                    let re = 1 - 2 * r * cos(w) * cos(w) + r * r * cos(2 * w)
                    let im = 2 * r * cos(w) * sin(w) - r * r * sin(2 * w)
                    let g = (re * re + im * im).squareRoot()
                    b = Float(g); a1 = Float(2 * r * cos(w)); a2 = Float(r * r)
                    // Noise through it keeps about g²/(…) of its power: the bandwidth's share.
                    power += (1 - r) * 2
                    // Stereo: alternating sides, wider as they rise.
                    let side: Float = k % 2 == 0 ? -1 : 1
                    let pan = side * width * (0.35 + 0.65 * Float(k) / Float(max(n - 1, 1)))
                    left = pan > 0 ? 1 - pan : 1; right = pan < 0 ? 1 + pan : 1
                }
            }
            // A disabled/out-of-band voice owns no residual sound. In particular the
            // second SIMD bank is skipped entirely at <= 8 voices; clear its inactive
            // states here so a later increase cannot resurrect an old ringing tail.
            if pitchesNow[k] == 0 {
                if k < 8 { y1.0[k] = 0; y2.0[k] = 0; level.0[k] = 0 }
                else { y1.1[k - 8] = 0; y2.1[k - 8] = 0; level.1[k - 8] = 0 }
            }
            if k < 8 { nb0.0[k] = b; nc1.0[k] = a1; nc2.0[k] = a2; ngl.0[k] = left; ngr.0[k] = right }
            else { nb0.1[k - 8] = b; nc1.1[k - 8] = a1; nc2.1[k - 8] = a2; ngl.1[k - 8] = left; ngr.1[k - 8] = right }
        }
        b0 = nb0; c1 = nc1; c2 = nc2; gl = ngl; gr = ngr
        lanesInUse = n > 8 ? 2 : 1
        // The bank's summed power for broad input is about Σ bandwidth share; level it back to one.
        wetGain = Float(1 / max(power, 1e-6).squareRoot()) * 2.25   // (measured: broad noise comes out at its own level)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0 else { return }
        design(v)
        let tone = Float(v[Resonance.tone] / 100)
        // TONE: a one-pole split; below ½ more of the low part, above ½ more of the high part.
        let toneCoef = Float(1 - exp(-2 * Double.pi * 800 / sampleRate))
        let lowGain = min(1, 2 * (1 - tone)) , highGain = min(1, 2 * tone)
        let transient = Float(v[Resonance.transient] / 100)
        inRamp.set(Float(pow(10, v[Resonance.amount] / 20)) * wetGain)
        mixRamp.set(MixLaw.wet(Float(v[Resonance.mix] / 100)))
        outRamp.set(Float(pow(10, v[Resonance.output] / 20)))
        inRamp.begin(frames: n); mixRamp.begin(frames: n); outRamp.begin(frames: n)
        let sb0 = b0, sc1 = c1, sc2 = c2
        var sy1 = y1, sy2 = y2
        let sgl = gl, sgr = gr
        var lev = level
        let two = lanesInUse == 2
        let lc = Lanes(repeating: levelCoef)
        for i in 0..<n {
            let inL = block.left[i], inR = block.right[i]
            var x = 0.5 * (inL + inR)
            // EXCITE TONE.
            toneState += (x - toneState) * toneCoef
            x = toneState * lowGain + (x - toneState) * highGain
            // TRANSIENTS: how far a fast level stands over a slow one opens the excitation.
            if transient > 0 {
                let a = abs(x)
                fast += (a - fast) * (a > fast ? fastCoef : slowCoef)
                slow += (a - slow) * slowCoef * 0.25
                let open = max(0, min(1, (fast - slow * 1.5) / (fast + 1e-9) * 2))
                x *= 1 - transient + transient * open
            }
            x *= inRamp.next()
            let xv = Lanes(repeating: x)
            // The bank: y = b·x + c1·y1 − c2·y2.
            let ya = sb0.0 * xv + sc1.0 * sy1.0 - sc2.0 * sy2.0
            sy2.0 = sy1.0; sy1.0 = ya
            var outL = (ya * sgl.0).sum(), outR = (ya * sgr.0).sum()
            lev.0 += (ya * ya - lev.0) * lc
            if two {
                let yb = sb0.1 * xv + sc1.1 * sy1.1 - sc2.1 * sy2.1
                sy2.1 = sy1.1; sy1.1 = yb
                outL += (yb * sgl.1).sum(); outR += (yb * sgr.1).sum()
                lev.1 += (yb * yb - lev.1) * lc
            }
            let wet = mixRamp.next(), o = outRamp.next()
            block.left[i] = (inL * (1 - wet) + outL * wet) * o
            block.right[i] = (inR * (1 - wet) + outR * wet) * o
        }
        // Denormals and runaway: a ring left under −300 dB is cleared.
        let tiny = Lanes(repeating: 1e-15), small = Lanes(repeating: -1e-15), zero = Lanes()
        sy1.0.replace(with: zero, where: (sy1.0 .< tiny) .& (sy1.0 .> small)); sy2.0.replace(with: zero, where: (sy2.0 .< tiny) .& (sy2.0 .> small))
        sy1.1.replace(with: zero, where: (sy1.1 .< tiny) .& (sy1.1 .> small)); sy2.1.replace(with: zero, where: (sy2.1 .< tiny) .& (sy2.1 .> small))
        y1 = sy1; y2 = sy2; level = lev
    }
}
