// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Three genuinely new analysis / transformation engines for stock effects
// not already represented by the DAW's mature module DSP.

enum StudioAnalyzers {
    static let bpmParams: [KitParam] = [
        .knob("studiobpm.sensitivity", "SENSITIVITY", 5, 100, 52, .percent),
        .knob("studiobpm.lowbpm", "MIN BPM", 40, 120, 60),
        .knob("studiobpm.highbpm", "MAX BPM", 120, 260, 200)
    ]
    static let correlationParams: [KitParam] = [
        .knob("studiocorr.smooth", "AVERAGE", 50, 1500, 300, .milliseconds)
    ]
    static let bpmParamsIndex = KitIndex(bpmParams)
    static let correlationParamsIndex = KitIndex(correlationParams)
}

// Transparent stereo analyser estimating tempo from amplitude transients.
// 0 BPM / 0 confidence means the input does not contain reliable beats.
// Does not claim beat-grid or global tempo-synchronous detection.
final class StudioBPMDSP: KitEffectDSP {
    private var rate: Double = 48000
    private var frame: Int64 = 0
    private var fast: Float = 0, slow: Float = 0
    private var wasUp = false
    private var lastOnset: Int64 = 0
    private var interval: Double = 0
    private var detected: Float = 0, confidence: Float = 0
    private var transient: Float = 0, event: Float = 0
    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate); reset()
    }
    func reset() {
        frame = 0; fast = 0; slow = 0; wasUp = false
        lastOnset = 0; interval = 0; detected = 0; confidence = 0
        transient = 0; event = 0
    }
    func process(_ block: StereoBlock, _ v: KitValues) {
        let sensitivity = v.f(0) / 100
        let threshold = 1.25 + (1 - sensitivity) * 2.3
        let minTempo = v[1], maxTempo = v[2]
        let a = Float(1 - exp(-1 / (0.008 * rate)))
        let b = Float(1 - exp(-1 / (0.30 * rate)))
        let minFrames = Int64(rate * 60 / max(260, maxTempo * 2))
        var newest: Float = 0
        var triggered = false
        for i in 0..<block.frames {
            let e = (abs(block.left[i]) + abs(block.right[i])) * 0.5
            if !e.isFinite { continue }
            fast += a * (e - fast)
            slow += b * (e - slow)
            newest = max(newest, fast)
            let rising = fast > max(0.008, slow * threshold)
            if rising && !wasUp && (lastOnset == 0 || frame - lastOnset >= minFrames) {
                if lastOnset > 0 {
                    let dt = Double(frame - lastOnset) / rate
                    if dt > 0 {
                        var bpm = 60 / dt
                        while bpm < minTempo { bpm *= 2 }
                        while bpm > maxTempo { bpm /= 2 }
                        if bpm >= minTempo && bpm <= maxTempo {
                            let period = 60 / bpm
                            if interval == 0 {
                                interval = period
                                confidence = 0.2
                            } else {
                                let error = abs(period - interval) / max(period, interval)
                                if error < 0.14 {
                                    interval = 0.75 * interval + 0.25 * period
                                    confidence = min(1, confidence + 0.14)
                                } else {
                                    confidence *= 0.7
                                    if confidence < 0.25 { interval = period }
                                }
                            }
                            detected = Float(60 / interval)
                            triggered = true
                        }
                    }
                }
                lastOnset = frame
            }
            wasUp = rising
            frame += 1
        }
        if lastOnset > 0 && Double(frame - lastOnset) / rate > 3.5 {
            confidence *= 0.98; if confidence < 0.1 { detected = 0 }
        }
        transient = newest
        event = triggered ? 1 : 0
    }
    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = detected; out[1] = confidence
        out[2] = transient; out[3] = event
    }
}

// −1: anti-correlated / possible mono cancellation, +1: identical channels.
final class StudioCorrelationDSP: KitEffectDSP {
    private var rate: Double = 48000
    private var l2 = 0.0, r2 = 0.0, lr = 0.0
    private var value: Float = 0, power: Float = 0
    var latencySamples: Int { 0 }
    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate); reset()
    }
    func reset() { l2 = 0; r2 = 0; lr = 0; value = 0; power = 0 }
    func process(_ block: StereoBlock, _ v: KitValues) {
        let seconds = max(0.05, v[0] / 1000)
        let k = 1 - exp(-1 / (seconds * rate))
        for i in 0..<block.frames {
            let l = Double(block.left[i]), r = Double(block.right[i])
            if !l.isFinite || !r.isFinite { continue }
            l2 += k * (l * l - l2)
            r2 += k * (r * r - r2)
            lr += k * (l * r - lr)
        }
        let p = sqrt(max(0, l2 * r2))
        value = p > 1e-12 ? Float(max(-1, min(1, lr / p))) : 0
        power = Float(sqrt(max(0, (l2 + r2) * 0.5)))
    }
    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = value; out[1] = power
    }
}

// Ten true EQ bands: fixed octave frequencies, with independent peaking filters.
// This is an EQ, not a repackaged tilt control from the 500 Rack.
enum StudioGraphicEQ {
    static let centers: [Double] = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let params: [KitParam] = centers.enumerated().map { i, hz in
        .knob("studiographic.band" + String(i), String(Int(hz)) + " Hz", -15, 15, 0, .decibels)
    } + [.knob("studiographic.output", "OUTPUT", -18, 18, 0, .decibels)]
    static let ix = KitIndex(params)
    static let sections: [KitSection] = [
        KitSection("LOW", (0..<4).map { .knob("studiographic.band" + String($0)) }),
        KitSection("MID", (4..<7).map { .knob("studiographic.band" + String($0)) }),
        KitSection("HIGH", (7..<10).map { .knob("studiographic.band" + String($0)) }),
        KitSection("OUTPUT", [.knob("studiographic.output")])
    ]
}

final class StudioGraphicEQDSP: KitEffectDSP {
    private let filters = KitStore(repeating: DAWStereoBiquad(), count: 10)
    private let saved = KitStore(repeating: Double.nan, count: 10)
    private var rate: Double = 48000
    private var gain = GainRamp()
    private var peak: Float = 0
    var latencySamples: Int { 0 }
    deinit { filters.free(); saved.free() }
    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        for i in saved.indices { saved[i] = .nan }
        reset()
    }
    func reset() {
        for i in filters.indices { filters[i].reset() }
        gain.snap(); peak = 0
    }
    func process(_ block: StereoBlock, _ v: KitValues) {
        for i in filters.indices where saved[i] != v[i] {
            saved[i] = v[i]
            filters[i].set(.peak, frequency: StudioGraphicEQ.centers[i], q: 1.414,
                           gainDB: v[i], sampleRate: rate)
        }
        gain.set(KitMath.dbGain(v.f(10)))
        gain.begin(frames: block.frames)
        var top: Float = 0
        for n in 0..<block.frames {
            var l = block.left[n], r = block.right[n]
            for i in filters.indices {
                l = filters[i].l.process(l)
                r = filters[i].r.process(r)
            }
            let output = gain.next()
            block.left[n] = l * output; block.right[n] = r * output
            top = max(top, max(abs(l * output), abs(r * output)))
        }
        peak = top
    }
    func meter(_ out: UnsafeMutablePointer<Float>) { out[0] = peak }
}

// An original phase-warp waveshaper. Dry at 0% mix; at full mix uses a
// phase-domain sine warp, rather than a phaser/allpass modulation effect.
enum StudioPhaseDistortion {
    static let params: [KitParam] = [
        .knob("studiophase.drive", "DRIVE", 0, 36, 12, .decibels),
        .knob("studiophase.warp", "PHASE WARP", 0, 100, 40, .percent),
        .knob("studiophase.mix", "MIX", 0, 100, 65, .percent),
        .knob("studiophase.output", "OUTPUT", -24, 12, -6, .decibels)
    ]
}

final class StudioPhaseDistortionDSP: KitEffectDSP {
    private var mix = GainRamp(), output = GainRamp()
    private var peak: Float = 0
    var latencySamples: Int { 0 }
    func prepare(sampleRate: Double, maximumFrames: Int) { reset() }
    func reset() { mix.snap(); output.snap(); peak = 0 }
    @inline(__always) private func warp(_ x: Float, _ k: Float) -> Float {
        let theta = asinf(min(0.9999, max(-0.9999, x)))
        return sinf(theta + k * sinf(theta * 2))
    }
    func process(_ block: StereoBlock, _ v: KitValues) {
        let drive = KitMath.dbGain(v.f(0))
        let warpAmount = v.f(1) / 100 * 1.5
        mix.set(v.f(2) / 100); mix.begin(frames: block.frames)
        output.set(KitMath.dbGain(v.f(3))); output.begin(frames: block.frames)
        var p: Float = 0
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            let w = mix.next(), g = output.next()
            let a = warp(l * drive, warpAmount), b = warp(r * drive, warpAmount)
            block.left[i] = (l * (1 - w) + a * w) * g
            block.right[i] = (r * (1 - w) + b * w) * g
            p = max(p, max(abs(block.left[i]), abs(block.right[i])))
        }
        peak = p
    }
    func meter(_ out: UnsafeMutablePointer<Float>) { out[0] = peak }
}
