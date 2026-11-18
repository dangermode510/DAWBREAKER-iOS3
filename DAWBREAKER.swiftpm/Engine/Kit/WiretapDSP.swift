// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - WIRETAP: vocoder (stock Audio FX, FILTER)
//
// The track's own sound (a voice) is the MODULATOR: its tone shape, band by band, is pressed onto
// a CARRIER, so the carrier speaks. The carrier is one of:
//   SYNTH      a built-in oscillator that follows the voice's pitch (TRANSPOSE in semitones,
//              SAW or SQUARE), switching to noise where the voice has no pitch (s, t, f sounds);
//   SIDECHAIN  another track, aux or the device input picked in the face's SIDECHAIN menu (a synth
//              pad, strings, a drum loop): the classic way, chords and all;
//   NOISE      white noise (a whisper).
//
// How it runs (audio thread):
//   1. Analysis: BANDS band-pass filters (5 to 20, log-spaced from LOW to HIGH; each as wide as the
//      spacing, × Q) on the voice (L + R), each followed by an envelope (ATTACK, RELEASE).
//   2. Synthesis: the same number of band-pass filters on the carrier, their centres moved by
//      FORMANT (±12 semitones: deeper or smaller voice), each times its band's envelope, summed.
//      With a stereo carrier each side has its own filters; SPREAD pans the bands alternately left
//      and right (0 % centre, 100 % hard).
//   3. UNVOICED: the voice above 5 kHz (a high pass), added so consonants stay clear.
//   4. MIX (MixLaw: voice → vocoded) and OUTPUT. No latency.
// Filter coefficients are set again only when a band setting moves. The sidechain arrives through
// `SidechainReceiver` (Engine/Sidechain.swift) before each block; with none the SIDECHAIN carrier is
// silent (the face says so).
// Meters: 0 … 19 each band's envelope (0…1, scaled for the face), 20 the pitch heard (Hz, 0 none),
// 21 1 while a sidechain key arrives.

enum Wiretap {
    static let carriers = ["SYNTH", "SIDECHAIN", "NOISE"]
    static let waves = ["SAW", "SQUARE"]
    static let maxBands = 20
    static let params: [KitParam] = [
        .steps("wiretap.carrier", "CARRIER", carriers, 0),
        .steps("wiretap.wave", "WAVE", waves, 0),
        .knob("wiretap.transpose", "TRANSPOSE", -24, 24, 0, .steps),
        .count("wiretap.bands", "BANDS", 5, maxBands, 20),
        .knob("wiretap.low", "LOW", 60, 1000, 120, .hertz, log: true),
        .knob("wiretap.high", "HIGH", 2000, 16000, 8000, .hertz, log: true),
        .knob("wiretap.q", "Q", 0.5, 4, 1.4),
        .knob("wiretap.formant", "FORMANT", -12, 12, 0, .steps),
        .time("wiretap.attack", "ATTACK", 100, 4),
        .time("wiretap.release", "RELEASE", 500, 60),
        .knob("wiretap.unvoiced", "UNVOICED", -60, 6, -12, .decibels),
        .knob("wiretap.spread", "SPREAD", 0, 100, 30, .percent),
        .knob("wiretap.mix", "MIX", 0, 100, 100, .percent),
        .knob("wiretap.output", "OUTPUT", -24, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let carrier = ix["wiretap.carrier"], wave = ix["wiretap.wave"], transpose = ix["wiretap.transpose"]
    static let bands = ix["wiretap.bands"], low = ix["wiretap.low"], high = ix["wiretap.high"], q = ix["wiretap.q"]
    static let formant = ix["wiretap.formant"], attack = ix["wiretap.attack"], release = ix["wiretap.release"]
    static let unvoiced = ix["wiretap.unvoiced"], spread = ix["wiretap.spread"], mix = ix["wiretap.mix"], output = ix["wiretap.output"]
    enum Meter { static let firstBand = 0, pitch = 20, keyLive = 21 }

    /// Band b's centre of `count` from `low` to `high` (log-spaced).
    static func centre(_ b: Int, count: Int, low: Double, high: Double) -> Double {
        let lo = min(low, high), hi = max(low, high)
        return count <= 1 ? sqrt(lo * hi) : lo * pow(hi / lo, Double(b) / Double(count - 1))
    }
    /// The band-pass resonance for a band as wide as the spacing × Q (0…1 for `KitSVF`).
    static func resonance(count: Int, low: Double, high: Double, q: Double) -> Float {
        let octaves = log2(max(high, low) / max(min(high, low), 1)) / Double(max(count - 1, 1))
        let bandQ = max(0.5, (1 / max(octaves, 0.05)) * 1.4 * q / 1.4)
        let k = 1 / bandQ
        return Float(min(max((2 - k) / 1.98, 0), 0.995))
    }
}

final class WiretapDSP: KitEffectDSP, KitSidechainDSP {
    private var rate = 48_000.0
    private let analysis = KitStore(repeating: KitSVF(), count: Wiretap.maxBands)
    private let synthL = KitStore(repeating: KitSVF(), count: Wiretap.maxBands)
    private let synthR = KitStore(repeating: KitSVF(), count: Wiretap.maxBands)
    private let env = KitStore(repeating: Float(0), count: Wiretap.maxBands)
    private let panL = KitStore(repeating: Float(1), count: Wiretap.maxBands), panR = KitStore(repeating: Float(1), count: Wiretap.maxBands)
    /// Each band-pass's peak gain is 1 / k: this brings it back to 1 (×k).
    private var norm: Float = 1
    private let watch = KitWatch([Wiretap.bands, Wiretap.low, Wiretap.high, Wiretap.q, Wiretap.formant, Wiretap.spread])
    private var count = 20
    private var tracker = PitchTracker()
    private var heardHz: Float = 0
    private var phase: Double = 0
    private var noise: UInt32 = 0x1234_5678
    private var unvoicedHP = KitSVF()
    private var mixRamp = GainRamp(), outRamp = GainRamp(), uvRamp = GainRamp()
    private var keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?
    private var keyFrames = 0
    private var keyLive: Float = 0
    var latencySamples: Int { 0 }

    deinit { analysis.free(); synthL.free(); synthR.free(); env.free(); panL.free(); panR.free(); watch.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        tracker.prepare(sampleRate: sampleRate)
        tracker.setRange(low: 60, high: 1000)
        unvoicedHP.set(cutoff: 5000, resonance: 0, sampleRate: Float(sampleRate))
        watch.forget()
        reset()
    }

    func reset() {
        for b in 0..<Wiretap.maxBands { analysis[b].reset(); synthL[b].reset(); synthR[b].reset(); env[b] = 0 }
        tracker.reset(); heardHz = 0; phase = 0
        unvoicedHP.reset()
        mixRamp.snap(); outRamp.snap(); uvRamp.snap()
    }

    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyL = left; keyR = right; keyFrames = left == nil ? 0 : frames
    }

    private func design(_ v: KitValues) {
        count = min(max(v.int(Wiretap.bands), 5), Wiretap.maxBands)
        let lo = v[Wiretap.low], hi = v[Wiretap.high]
        let res = Wiretap.resonance(count: count, low: lo, high: hi, q: v[Wiretap.q])
        norm = 2 - 1.98 * res
        let shift = pow(2, v[Wiretap.formant] / 12)
        let spread = v.f(Wiretap.spread) / 100
        let nyquist = rate * 0.45
        for b in 0..<count {
            let c = Wiretap.centre(b, count: count, low: lo, high: hi)
            analysis[b].set(cutoff: Float(min(c, nyquist)), resonance: res, sampleRate: Float(rate))
            synthL[b].set(cutoff: Float(min(c * shift, nyquist)), resonance: res, sampleRate: Float(rate))
            synthR[b].set(cutoff: Float(min(c * shift, nyquist)), resonance: res, sampleRate: Float(rate))
            let side: Float = b % 2 == 0 ? -spread : spread
            let (l, r) = KitMath.pan(side)
            panL[b] = l * 1.414_213_6; panR[b] = r * 1.414_213_6
        }
    }

    @inline(__always) private func white() -> Float {
        noise = noise &* 1_664_525 &+ 1_013_904_223
        return Float(Int32(bitPattern: noise)) / Float(Int32.max)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        if watch.changed(v) { design(v) }
        let carrierKind = min(max(v.int(Wiretap.carrier), 0), 2)
        let square = v.int(Wiretap.wave) == 1
        let ratio = pow(2, v[Wiretap.transpose].rounded() / 12)
        let att = 1 - expf(-1 / max(Float(v[Wiretap.attack] * 0.001 * rate), 1))
        let rel = 1 - expf(-1 / max(Float(v[Wiretap.release] * 0.001 * rate), 1))
        mixRamp.set(MixLaw.wet(v.f(Wiretap.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(Wiretap.output))); outRamp.begin(frames: n)
        uvRamp.set(v[Wiretap.unvoiced] <= -59.9 ? 0 : KitMath.dbGain(v.f(Wiretap.unvoiced))); uvRamp.begin(frames: n)
        let haveKey = carrierKind == 1 && keyL != nil && keyFrames > 0
        keyLive = haveKey ? 1 : 0
        let k = norm
        // The carrier's level makes up for the band filters: a full-band carrier spread over the
        // bands comes out about as loud as the voice going in.
        let makeUp: Float = 2.2 * sqrtf(Float(count) / 20)
        for i in 0..<n {
            let dl = block.left[i], dr = block.right[i]
            let voice = 0.5 * (dl + dr)
            if carrierKind == 0 { tracker.push(voice) }
            // The carrier for this sample.
            var cl: Float = 0, cr: Float = 0
            switch carrierKind {
            case 0:
                let voiced = tracker.confidence > 0.5 && tracker.hz > 0
                if voiced {
                    heardHz = tracker.hz
                    phase += Double(tracker.hz) * ratio / rate
                    if phase >= 1 { phase -= floor(phase) }
                    let p = Float(phase)
                    cl = square ? (p < 0.5 ? 0.8 : -0.8) : (2 * p - 1)
                } else {
                    heardHz = 0
                    cl = white() * 0.6
                }
                cr = cl
            case 1:
                if haveKey, let kl = keyL, let kr = keyR, i < keyFrames { cl = kl[i]; cr = kr[i] }
            default:
                cl = white() * 0.7; cr = cl
            }
            var outL: Float = 0, outR: Float = 0
            for b in 0..<count {
                let a = analysis[b].processFast(voice, .bandpass) * k
                let e = abs(a)
                let now = env[b]
                env[b] = now + (e > now ? att : rel) * (e - now)
                let g = env[b] * makeUp
                outL += synthL[b].processFast(cl, .bandpass) * k * g * panL[b]
                outR += synthR[b].processFast(cr, .bandpass) * k * g * panR[b]
            }
            let uv = unvoicedHP.processFast(voice, .highpass) * uvRamp.next()
            outL += uv; outR += uv
            let mix = mixRamp.next(), out = outRamp.next()
            block.left[i] = (dl + mix * (outL - dl)) * out
            block.right[i] = (dr + mix * (outR - dr)) * out
        }
        for b in 0..<count { analysis[b].settle(); synthL[b].settle(); synthR[b].settle() }
        unvoicedHP.settle()
        keyL = nil; keyR = nil; keyFrames = 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for b in 0..<Wiretap.maxBands { out[Wiretap.Meter.firstBand + b] = b < count ? min(env[b] * 4, 1) : 0 }
        out[Wiretap.Meter.pitch] = heardHz
        out[Wiretap.Meter.keyLive] = keyLive
    }
}
