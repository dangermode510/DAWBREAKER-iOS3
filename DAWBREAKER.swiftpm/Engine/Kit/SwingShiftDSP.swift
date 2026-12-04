// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SWINGSHIFT: swings audio to the beat (stock Audio FX, PITCH → listed with time tools)
//
// Straight audio (a drum loop, a strummed guitar, a hi-hat line) gets swing, live: every pair of
// GRID steps (1/8 or 1/16) is played with its first step longer and its second shorter, the off-beat
// landing at SWING (50 % straight, 66.7 % a triplet shuffle, up to 80 %).
//
// The time map inside a pair of length 2T (output time u, input time f(u)):
//   first step  u <  2T·s : f(u) = u / (2s)                      (played slower)
//   second step u >= 2T·s : f(u) = T + (u − 2T·s) / (2(1 − s))   (played faster)
// f(u) is never ahead of u, so the plug-in only ever reads the past: no latency. The delay
// d(u) = u − f(u) is 0 on every pair's downbeat and largest (T·(2s − 1)) on the off-beat.
//
// MODE STRETCH keeps the pitch: two grains (GRAIN ms, Hann windows, half a grain apart) each read
// the delay line at the delay the map gave when the grain started, at normal speed. Each new grain
// is nudged (at most 5 ms, never ahead of the input) to where the sound just before it matches what
// the other grain is playing, so the two line up in phase instead of combing. MODE TAPE
// reads at d(u) directly, so the sound speeds up and slows down with the swing (pitch moves).
// Time: the song's beat while it plays, its own clock at the song tempo while stopped.
// Meters: 0 the delay now (ms), 1 the place in the pair (0…1).

enum SwingShift {
    static let grids = ["1/8", "1/16"]
    static let modes = ["STRETCH", "TAPE"]
    static let params: [KitParam] = [
        .steps("swing.grid", "GRID", grids, 1),
        .knob("swing.amount", "SWING", 50, 80, 62, .percent),
        .steps("swing.mode", "MODE", modes, 0),
        .knob("swing.grain", "GRAIN", 15, 120, 40, .milliseconds),
        .knob("swing.mix", "MIX", 0, 100, 100, .percent)
    ]
    static let ix = KitIndex(params)
    static let grid = ix["swing.grid"], amount = ix["swing.amount"], mode = ix["swing.mode"]
    static let grain = ix["swing.grain"], mix = ix["swing.mix"]
    enum Meter { static let delayMs = 0, place = 1 }

    /// The grid step in beats (quarter notes).
    @inline(__always) static func stepBeats(_ grid: Int) -> Double { grid == 0 ? 0.5 : 0.25 }

    /// Input time for output time `u` within a pair of two steps of `t` (any unit), swing `s` (0.5…0.8).
    @inline(__always) static func inputTime(_ u: Double, step t: Double, swing s: Double) -> Double {
        let s = min(max(s, 0.5), 0.95)
        let split = 2 * t * s
        if u < split { return u / (2 * s) }
        return t + (u - split) / (2 * (1 - s))
    }
    /// The longest a buffer must hold: 4 s (a 1/8 pair at 20 BPM, 80 % swing, is 1.8 s of delay).
    static let maxSeconds = 4.0
}

final class SwingShiftDSP: KitEffectDSP, KitClockedEffect {
    var transportClock: HostClockBox?
    private var rate = 48_000.0
    private var size = 1 << 18, mask = (1 << 18) - 1
    private var bufL: UnsafeMutablePointer<Float>?, bufR: UnsafeMutablePointer<Float>?
    private var w = 0
    private var beatPos = 0.0
    private var lastHostBeat = -1.0
    private var wasPlaying = false
    /// The two grains: their delay (samples) and their place in the window (0…1).
    private var grainDelay: (Double, Double) = (0, 0)
    private var grainPhase: (Double, Double) = (0, 0.5)
    /// The farthest a new grain is nudged to line up with the other (samples) and how much it compares.
    private var searchSamples = 240
    private let compareSamples = 256
    private var mixRamp = GainRamp()
    private var shownDelay: Float = 0, shownPlace: Float = 0
    var latencySamples: Int { 0 }

    deinit { bufL?.deallocate(); bufR?.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        transportClock = ModuleClock.host
        rate = sampleRate
        searchSamples = Int(0.005 * sampleRate)
        var s = 1
        while Double(s) < SwingShift.maxSeconds * sampleRate { s <<= 1 }
        if s != size || bufL == nil {
            bufL?.deallocate(); bufR?.deallocate()
            size = s; mask = s - 1
            bufL = .allocate(capacity: s); bufR = .allocate(capacity: s)
        }
        reset()
    }

    func reset() {
        bufL?.update(repeating: 0, count: size); bufR?.update(repeating: 0, count: size)
        w = 0; beatPos = 0; lastHostBeat = -1; wasPlaying = false
        grainDelay = (0, 0); grainPhase = (0, 0.5)
        mixRamp.snap()
    }

    @inline(__always) private func read(_ b: UnsafeMutablePointer<Float>, _ delay: Double) -> Float {
        let pos = Double(w) - max(delay, 0)
        let i0 = Int(floor(pos)), f = Float(pos - floor(pos))
        let a = b[i0 & mask], c = b[(i0 + 1) & mask]
        return a + (c - a) * f
    }

    /// The delay near `target` (never below 0, at most `searchSamples` away) whose last
    /// `compareSamples` best match those before the other grain's read point (`other`).
    private func aligned(_ target: Double, to other: Double, _ bl: UnsafeMutablePointer<Float>, _ br: UnsafeMutablePointer<Float>) -> Double {
        let ref = w - Int(other.rounded())
        let base = Int(target.rounded())
        let lo = max(-searchSamples, -base), hi = searchSamples
        if lo >= hi { return target }
        @inline(__always) func score(_ d: Int, stride: Int) -> Float {
            let at = w - (base + d)
            var dot: Float = 0, e: Float = 0
            var k = 1
            while k <= compareSamples {
                let x = bl[(at - k) & mask] + br[(at - k) & mask]
                let y = bl[(ref - k) & mask] + br[(ref - k) & mask]
                dot += x * y; e += x * x
                k += stride
            }
            return e > 1e-12 ? dot / sqrtf(e) : 0
        }
        // Coarse (every other offset, every fourth sample), then the neighbours of the best.
        var best = 0, bestScore = score(0, stride: 4)
        var d = 2
        while d <= max(hi, -lo) {
            if d <= hi { let s = score(d, stride: 4); if s > bestScore { best = d; bestScore = s } }
            if -d >= lo { let s = score(-d, stride: 4); if s > bestScore { best = -d; bestScore = s } }
            d += 2
        }
        var fine = best, fineScore = score(best, stride: 1)
        if best - 1 >= lo { let s = score(best - 1, stride: 1); if s > fineScore { fine = best - 1; fineScore = s } }
        if best + 1 <= hi { let s = score(best + 1, stride: 1); if s > fineScore { fine = best + 1 } }
        return target + Double(fine)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard let bl = bufL, let br = bufR else { return }
        let n = block.frames
        let host = transportClock
        let playing = host?.playing ?? false
        if playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying { beatPos = hb; lastHostBeat = hb }
        wasPlaying = playing
        let samplesPerBeat = rate * 60 / max(20, host?.tempo ?? 120)
        let stepBeats = SwingShift.stepBeats(v.int(SwingShift.grid))
        let pairBeats = 2 * stepBeats
        let t = stepBeats * samplesPerBeat
        let s = v[SwingShift.amount] / 100
        let tape = v.int(SwingShift.mode) == 1
        let grainSamples = max(v[SwingShift.grain] * 0.001 * rate, 64)
        let grainStep = 1 / grainSamples
        let maxDelay = Double(size - 4)
        mixRamp.set(MixLaw.wet(v.f(SwingShift.mix) / 100)); mixRamp.begin(frames: n)
        let beatStep = 1 / samplesPerBeat
        for i in 0..<n {
            bl[w] = block.left[i]; br[w] = block.right[i]
            let inPair = beatPos - floor(beatPos / pairBeats) * pairBeats
            let u = inPair * samplesPerBeat
            let delay = min(max(u - SwingShift.inputTime(u, step: t, swing: s), 0), maxDelay)
            var yl: Float, yr: Float
            if tape {
                yl = read(bl, delay); yr = read(br, delay)
            } else {
                // Two grains; each takes the map's delay when it starts and keeps it.
                grainPhase.0 += grainStep
                if grainPhase.0 >= 1 { grainPhase.0 -= 1; grainDelay.0 = min(aligned(delay, to: grainDelay.1, bl, br), maxDelay) }
                grainPhase.1 += grainStep
                if grainPhase.1 >= 1 { grainPhase.1 -= 1; grainDelay.1 = min(aligned(delay, to: grainDelay.0, bl, br), maxDelay) }
                let w0 = Float(0.5 - 0.5 * cos(2 * Double.pi * grainPhase.0))
                let w1 = Float(0.5 - 0.5 * cos(2 * Double.pi * grainPhase.1))
                yl = read(bl, grainDelay.0) * w0 + read(bl, grainDelay.1) * w1
                yr = read(br, grainDelay.0) * w0 + read(br, grainDelay.1) * w1
            }
            let mix = mixRamp.next()
            let dl = block.left[i], dr = block.right[i]
            block.left[i] = dl + mix * (yl - dl)
            block.right[i] = dr + mix * (yr - dr)
            w = (w + 1) & mask
            beatPos += beatStep
            shownDelay = Float(delay / rate * 1000)
            shownPlace = Float(inPair / pairBeats)
        }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[SwingShift.Meter.delayMs] = shownDelay
        out[SwingShift.Meter.place] = shownPlace
    }
}
