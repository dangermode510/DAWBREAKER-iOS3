// R NATIVE (tools/native/check.sh): the test signals, block sizes and the check line shared by
// every part of the native check (main.swift, and amps.swift in its own build).
import Foundation

let rate: Float = 48_000
let frames = 48_000

/// The deterministic test signals: name, left, right.
func signals() -> [(String, [Float], [Float])] {
    var out: [(String, [Float], [Float])] = []
    var imp = [Float](repeating: 0, count: frames); imp[0] = 1; imp[24_000] = -0.5
    out.append(("impulse", imp, imp))
    out.append(("silence", [Float](repeating: 0, count: frames), [Float](repeating: 0, count: frames)))
    out.append(("sine", (0..<frames).map { 0.7 * sinf(2 * .pi * 997 * Float($0) / rate) },
                (0..<frames).map { 0.5 * sinf(2 * .pi * 1_499 * Float($0) / rate) }))
    // Log sweep 20 Hz to 20 kHz.
    var ph: Double = 0
    let sweep: [Float] = (0..<frames).map { i in
        let f = 20 * pow(1_000, Double(i) / Double(frames)); ph += 2 * .pi * f / 48_000
        return Float(0.8 * sin(ph))
    }
    out.append(("sweep", sweep, sweep.reversed()))
    var rng = AudioRandom(seed: 0x5EED)
    out.append(("noise", (0..<frames).map { _ in rng.bipolar() * 0.9 }, (0..<frames).map { _ in rng.bipolar() * 0.9 }))
    // Transients: decaying bursts every 100 ms.
    let hits: [Float] = (0..<frames).map { i in
        let t = i % 4_800; return t < 600 ? Float(exp(-Double(t) / 80)) * (t % 7 < 3 ? 1 : -1) : 0
    }
    out.append(("transients", hits, hits.map { -$0 * 0.5 }))
    return out
}

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL R NATIVE:", msg) } else { print("ok   R NATIVE:", msg) } }
/// Uneven block sizes so the 256-frame chunks split at every kind of boundary.
let blockSizes = [1, 32, 64, 37, 128, 256, 300, 512, 1_000, 1_024]
