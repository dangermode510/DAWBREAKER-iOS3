// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The faces' live spectrum analyser (main thread, never the audio thread)
//
// Reads the newest 2048 samples of a plug-in's scope ring 60 times a second and turns them into
// `bins` log-spaced bands (20 Hz – 20 kHz) with meter ballistics so the picture jumps with every
// hit and falls back quickly:
//   • attack: instant (a band rises to a new level in the same frame);
//   • release: `fall` dB per frame (about 90 dB a second at 60 Hz);
//   • peak hold: each band's highest level stays for `holdFrames`, then sinks slowly.
// Each band is the loudest FFT bin inside it (not the bin at its centre), so narrow peaks and
// transients show up instead of being averaged away; a +3 dB / octave tilt around 1 kHz makes a
// balanced mix look level. When the ring stops getting new sound the bands fall to the floor
// and `update` reports there is nothing left to draw, so an idle face does no work.

struct KitAnalyzer {
    static let floorDB: Float = -96
    static let fftSize = 2048

    let bins: Int
    private(set) var levels: [Float]
    private(set) var peaks: [Float]
    /// 0…1: how much sound is in the picture (drives the glow).
    private(set) var energy: Float = 0
    var fall: Float = 1.5
    var holdFrames = 36
    var peakFall: Float = 0.6

    private var holds: [Int]
    private let fft: KitFFT
    private let window: [Float]
    /// FFT bins each band covers, and the display tilt per band.
    private let ranges: [(Int, Int)]
    private let tilt: [Float]

    init(bins: Int = 160, sampleRate: Double = 48_000) {
        self.bins = bins
        levels = [Float](repeating: KitAnalyzer.floorDB, count: bins)
        peaks = levels
        holds = [Int](repeating: 0, count: bins)
        fft = KitFFT(size: KitAnalyzer.fftSize)
        let n = fft.n
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        var r: [(Int, Int)] = []
        var t: [Float] = []
        let top = n / 2 - 1
        for b in 0..<bins {
            let lo = KitAnalyzer.hz(Double(b) - 0.5, bins), hi = KitAnalyzer.hz(Double(b) + 0.5, bins)
            let k0 = min(top, max(1, Int((lo / sampleRate * Double(n)).rounded(.down))))
            let k1 = min(top, max(k0, Int((hi / sampleRate * Double(n)).rounded(.up))))
            r.append((k0, k1))
            t.append(Float(3 * log2(KitAnalyzer.hz(Double(b), bins) / 1000)))
        }
        ranges = r
        tilt = t
    }

    /// The band's centre (or edge, for a fractional index), 20 Hz – 20 kHz.
    static func hz(_ i: Double, _ count: Int) -> Double { 20 * pow(1000, i / Double(max(count - 1, 1))) }

    /// One frame: `samples` = the newest sound (nil when nothing new arrived). Returns true
    /// while there is something to draw (sound, or bands still falling).
    @discardableResult
    mutating func update(_ samples: [Float]?) -> Bool {
        var fresh: [Float]? = nil
        if let x = samples, !x.isEmpty {
            let n = fft.n
            var w = [Float](repeating: 0, count: n)
            let start = max(0, x.count - n)
            for i in 0..<min(n, x.count) { w[i] = x[start + i] * window[i] }
            let mags = fft.magnitudes(w)
            let scale = 4 / Float(n)
            var out = [Float](repeating: KitAnalyzer.floorDB, count: bins)
            for b in 0..<bins {
                let (k0, k1) = ranges[b]
                var m: Float = 0
                var k = k0
                while k <= k1 { m = max(m, mags[k]); k += 1 }
                out[b] = max(KitAnalyzer.floorDB, 20 * log10f(max(m * scale, 1e-7)) + tilt[b])
            }
            fresh = out
        }
        var moving = false
        var sum: Float = 0
        for b in 0..<bins {
            let target = fresh?[b] ?? KitAnalyzer.floorDB
            var l = levels[b]
            l = target > l ? target : max(target, l - fall)
            levels[b] = l
            if l >= peaks[b] {
                peaks[b] = l
                holds[b] = holdFrames
            } else if holds[b] > 0 {
                holds[b] -= 1
            } else {
                peaks[b] = max(l, peaks[b] - peakFall)
            }
            if l > KitAnalyzer.floorDB + 0.5 || peaks[b] > KitAnalyzer.floorDB + 0.5 { moving = true }
            sum += min(max((l + 66) / 66, 0), 1)
        }
        energy = sum / Float(bins)
        return moving || fresh != nil
    }

    /// Back to silence at once.
    mutating func reset() {
        for b in 0..<bins { levels[b] = KitAnalyzer.floorDB; peaks[b] = KitAnalyzer.floorDB; holds[b] = 0 }
        energy = 0
    }
}
