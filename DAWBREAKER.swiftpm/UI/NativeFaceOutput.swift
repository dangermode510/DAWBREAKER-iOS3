// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The suite faces' OUTPUT column, measured on the main thread
//
// The host copies the slot's output pairs from its face tap every frame (the audio thread only
// writes the ring); this folds them into what the column and the stereo readings show:
// integrated and momentary loudness and the highest true peak since Reset (the plug-ins' own
// loudness meter), each side's peak with a fall, the correlation, the balance and whether the
// two sides differ at all. Storage is made once; a frame allocates nothing but the history's
// one value every tenth of a second.

final class FaceOutputMeter {
    private let loudness = StereoLoudness()
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private let capacity: Int
    private var since = 0.0
    private var quiet = 0.0
    private var correlation: Float = 0
    private var balance: Float = 0
    private var difference: Float = 0

    /// Peaks fall this many dB a second.
    static let fall: Float = 24
    /// Readings smooth over about a fifth of a second.
    static let smoothing: Float = 0.2

    init(sampleRate: Double, capacity: Int) {
        self.capacity = capacity
        left = .allocate(capacity: capacity)
        right = .allocate(capacity: capacity)
        loudness.prepare(sampleRate: sampleRate > 0 ? sampleRate : 48_000)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    /// Starts the integrated loudness and the true peak again (the column's Reset).
    func reset(_ o: inout FaceOutput) {
        loudness.reset()
        o.lufs = LufsMeter.silent
        o.truePeak = LufsMeter.silent
        o.history.removeAll(keepingCapacity: true)
    }

    /// One frame: `n` interleaved pairs that arrived over `seconds`. True when the column changed.
    func take(_ pairs: UnsafePointer<Float>, count n: Int, seconds: Double, into o: inout FaceOutput) -> Bool {
        let before = o
        let frames = min(n, capacity)
        var peakL: Float = 0, peakR: Float = 0, ll: Float = 0, rr: Float = 0, lr: Float = 0, dd: Float = 0
        for i in 0..<frames {
            let l = pairs[2 * i], r = pairs[2 * i + 1]
            left[i] = l; right[i] = r
            peakL = max(peakL, abs(l)); peakR = max(peakR, abs(r))
            ll += l * l; rr += r * r; lr += l * r
            dd += (l - r) * (l - r)
        }
        if frames > 0 { loudness.measure(left, right, frames: frames) }
        let fall = Self.fall * Float(seconds)
        func db(_ x: Float) -> Float { x > 1e-6 ? 20 * log10f(x) : -120 }
        o.left = max(db(peakL), o.left - fall, -120)
        o.right = max(db(peakR), o.right - fall, -120)
        o.lufs = loudness.integrated
        o.momentary = loudness.momentary
        o.truePeak = db(max(loudness.peakL, loudness.peakR))
        // Correlation, balance and the stereo flag while there is sound; nothing in silence.
        let energy = ll + rr
        if frames > 0 && energy > 1e-9 {
            quiet = 0
            let c = lr / max((ll * rr).squareRoot(), 1e-12)
            let b = StereoFieldScopeMath.balance(leftEnergy: ll, rightEnergy: rr) ?? 0
            let d = dd / energy
            let fresh = o.correlation == nil
            correlation = fresh ? c : correlation + (c - correlation) * Self.smoothing
            balance = fresh ? b : balance + (b - balance) * Self.smoothing
            difference = fresh ? d : difference + (d - difference) * Self.smoothing
            o.correlation = min(1, max(-1, correlation))
            o.balance = min(1, max(-1, balance))
            o.stereo = difference > 1e-5
        } else {
            quiet += seconds
            if quiet > 0.4 { o.correlation = nil; o.balance = nil }
        }
        // The loudness history: one momentary value every tenth of a second.
        since += seconds
        while since >= FaceOutput.historyStep {
            since -= FaceOutput.historyStep
            o.history.append(loudness.momentary)
            if o.history.count > FaceOutput.historyLength { o.history.removeFirst(o.history.count - FaceOutput.historyLength) }
        }
        return o != before
    }
}
