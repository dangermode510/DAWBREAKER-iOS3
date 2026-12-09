// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Spatial faces' live sound (main thread)
//
// While an effect's face is open its processor copies what comes in and what its slot puts out
// into two lock-free rings (`KitFaceTap`, Engine/KitCore.swift). This feed reads what is new each
// frame and keeps what the displays draw: the last few seconds as peak, RMS, correlation and
// gain-reduction columns, the newest samples, both spectra, the spectrogram and the levels.
// Everything shown is measured; nothing moves without sound, and the displays rest after it stops.

final class SpatialFXFeed: ObservableObject {
    /// Columns of history, and the samples in each.
    static let columns = 1024
    static let hop = 256
    /// Newest samples kept for the scope and the in / out plot.
    static let window = 2048
    static let gramRows = 200
    static let gramBins = 72
    static let spectrumBins = 120

    let mailbox: KitMailbox
    let tint: SpatialFXTint
    let input: StereoFieldRing
    let output: StereoFieldRing
    private let latency: Int
    private let scratch: UnsafeMutablePointer<Float>
    private var inMark = -1
    private var outMark = -1

    // History (ring buffers; the totals say where the newest column is).
    private(set) var inColumns = 0
    private(set) var outColumns = 0
    private var inPeak = [Float](repeating: 0, count: SpatialFXFeed.columns)
    private var outPeak = [Float](repeating: 0, count: SpatialFXFeed.columns)
    private var outRMS = [Float](repeating: 0, count: SpatialFXFeed.columns)
    private var correlationColumns = [Float](repeating: 0, count: SpatialFXFeed.columns)
    private var reductionColumns = [Float](repeating: 0, count: SpatialFXFeed.columns)

    // Newest samples.
    private var inMono = [Float](repeating: 0, count: SpatialFXFeed.window)
    private var outMono = [Float](repeating: 0, count: SpatialFXFeed.window)
    private var inAt = 0
    private var outAt = 0

    // The column being filled.
    private var inFill = 0
    private var inMax: Float = 0
    private var outFill = 0
    private var outMax: Float = 0
    private var sumSquare: Float = 0
    private var sumLL: Float = 0
    private var sumRR: Float = 0
    private var sumLR: Float = 0

    /// Left, right, mid, side: the level now and its held peak (linear).
    private(set) var levels: [Float] = [0, 0, 0, 0]
    private(set) var holds: [Float] = [0, 0, 0, 0]
    private(set) var reductionNow: Float = 0
    private var inAnalyzer: KitAnalyzer
    private var outAnalyzer: KitAnalyzer
    private var gram = [UInt8](repeating: 0, count: SpatialFXFeed.gramRows * SpatialFXFeed.gramBins)
    private var gramAt = 0
    private var frame = 0
    private var lastStep: Double = 0
    private var lastSound: Double = -1000

    init(instance: KitInstance, tint: SpatialFXTint) {
        mailbox = instance.mailbox
        self.tint = tint
        let rings = instance.mailbox.faceTap.open()
        input = rings.input
        output = rings.output
        latency = min(max(instance.processor?.latencySamples ?? 0, 0), SpatialFXFeed.window / 2)
        scratch = UnsafeMutablePointer<Float>.allocate(capacity: 2 * StereoFieldRing.capacity)
        scratch.initialize(repeating: 0, count: 2 * StereoFieldRing.capacity)
        inAnalyzer = KitAnalyzer(bins: SpatialFXFeed.spectrumBins, sampleRate: instance.sampleRate)
        outAnalyzer = KitAnalyzer(bins: SpatialFXFeed.spectrumBins, sampleRate: instance.sampleRate)
    }

    deinit {
        mailbox.faceTap.close()
        scratch.deallocate()
    }

    /// RestingTimeline's `moving`: sound passed in the last few seconds.
    func moving() -> Bool {
        step()
        return CFAbsoluteTimeGetCurrent() - lastSound < 6
    }

    /// Reads what is new. Every display calls it; only the first call of a frame does the work.
    func step() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastStep > 0.008 else { return }
        lastStep = now
        frame += 1
        let gotIn = readInput(now)
        let gotOut = readOutput(now)
        inAnalyzer.update(gotIn > 0 ? ordered(inMono, inAt) : nil)
        outAnalyzer.update(gotOut > 0 ? ordered(outMono, outAt) : nil)
        if gotOut > 0 && frame % 2 == 0 { pushGram() }
    }

    private func readInput(_ now: Double) -> Int {
        let n = input.copyNew(since: &inMark, into: scratch, maxPairs: StereoFieldRing.capacity)
        for i in 0..<n {
            let l = scratch[2 * i], r = scratch[2 * i + 1]
            inMono[inAt] = (l + r) * 0.5
            inAt = (inAt + 1) & (SpatialFXFeed.window - 1)
            inMax = max(inMax, max(abs(l), abs(r)))
            inFill += 1
            if inFill >= SpatialFXFeed.hop {
                inPeak[inColumns % SpatialFXFeed.columns] = inMax
                if inMax > 3e-5 { lastSound = now }
                inColumns += 1
                inFill = 0
                inMax = 0
            }
        }
        return n
    }

    private func readOutput(_ now: Double) -> Int {
        let n = output.copyNew(since: &outMark, into: scratch, maxPairs: StereoFieldRing.capacity)
        reductionNow = max(0, -mailbox.gainReduction)
        var peaks: (Float, Float, Float, Float) = (0, 0, 0, 0)
        for i in 0..<n {
            let l = scratch[2 * i], r = scratch[2 * i + 1]
            let m = (l + r) * 0.5
            outMono[outAt] = m
            outAt = (outAt + 1) & (SpatialFXFeed.window - 1)
            peaks.0 = max(peaks.0, abs(l))
            peaks.1 = max(peaks.1, abs(r))
            peaks.2 = max(peaks.2, abs(m))
            peaks.3 = max(peaks.3, abs(l - r) * 0.5)
            outMax = max(outMax, max(abs(l), abs(r)))
            sumSquare += m * m
            sumLL += l * l
            sumRR += r * r
            sumLR += l * r
            outFill += 1
            if outFill >= SpatialFXFeed.hop { pushColumn(now) }
        }
        let new: [Float] = [peaks.0, peaks.1, peaks.2, peaks.3]
        for k in 0..<4 {
            levels[k] = max(new[k], levels[k] * 0.9)
            holds[k] = max(new[k], holds[k] * 0.994)
        }
        return n
    }

    private func pushColumn(_ now: Double) {
        let at = outColumns % SpatialFXFeed.columns
        outPeak[at] = outMax
        outRMS[at] = (sumSquare / Float(SpatialFXFeed.hop)).squareRoot()
        let power = (sumLL * sumRR).squareRoot()
        correlationColumns[at] = power > 1e-9 ? min(max(sumLR / power, -1), 1) : 0
        reductionColumns[at] = reductionNow
        if outMax > 3e-5 { lastSound = now }
        outColumns += 1
        outFill = 0
        outMax = 0
        sumSquare = 0
        sumLL = 0
        sumRR = 0
        sumLR = 0
    }

    /// The newest samples, oldest first.
    private func ordered(_ ring: [Float], _ at: Int) -> [Float] {
        Array(ring[at...]) + Array(ring[..<at])
    }

    private func pushGram() {
        let source = outAnalyzer.levels
        guard !source.isEmpty else { return }
        let base = gramAt * SpatialFXFeed.gramBins
        for b in 0..<SpatialFXFeed.gramBins {
            let k = b * (source.count - 1) / (SpatialFXFeed.gramBins - 1)
            let t = min(max((source[k] + 78) / 66, 0), 1)
            gram[base + b] = UInt8(t * 255)
        }
        gramAt = (gramAt + 1) % SpatialFXFeed.gramRows
    }

    // MARK: What the displays read (`back` = columns or samples before the newest)

    private func slot(_ total: Int, _ back: Int) -> Int? {
        let i = total - 1 - back
        guard i >= 0, back >= 0, back < SpatialFXFeed.columns else { return nil }
        return i % SpatialFXFeed.columns
    }

    func inputPeak(_ back: Int) -> Float { slot(inColumns, back).map { inPeak[$0] } ?? 0 }
    func outputPeak(_ back: Int) -> Float { slot(outColumns, back).map { outPeak[$0] } ?? 0 }
    func outputRMS(_ back: Int) -> Float { slot(outColumns, back).map { outRMS[$0] } ?? 0 }
    func correlation(_ back: Int) -> Float { slot(outColumns, back).map { correlationColumns[$0] } ?? 0 }
    func reduction(_ back: Int) -> Float { slot(outColumns, back).map { reductionColumns[$0] } ?? 0 }

    func inputSample(_ back: Int) -> Float { inMono[(inAt - 1 - back + 4 * SpatialFXFeed.window) & (SpatialFXFeed.window - 1)] }
    func outputSample(_ back: Int) -> Float { outMono[(outAt - 1 - back + 4 * SpatialFXFeed.window) & (SpatialFXFeed.window - 1)] }

    /// The input sample that became the output sample `back` before the newest (the plug-in's
    /// latency, and any samples one ring has that the other does not yet).
    func inputSample(matching back: Int) -> Float {
        let ahead = inMark - outMark
        let k = back + latency + (abs(ahead) < 512 ? ahead : 0)
        return k >= 0 && k < SpatialFXFeed.window ? inputSample(k) : 0
    }

    var inputSpectrum: [Float] { inAnalyzer.levels }
    var outputSpectrum: [Float] { outAnalyzer.levels }
    var outputPeaks: [Float] { outAnalyzer.peaks }

    /// The spectrogram, newest at the right, low notes at the foot.
    func gramImage() -> CGImage? {
        let w = SpatialFXFeed.gramRows, h = SpatialFXFeed.gramBins
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let tr = Float(tint.red), tg = Float(tint.green), tb = Float(tint.blue)
        for x in 0..<w {
            let row = ((gramAt + x) % w) * h
            for y in 0..<h {
                let t = Float(gram[row + (h - 1 - y)]) / 255
                let low = min(t * 1.7, 1)
                let white = max(0, (t - 0.6) / 0.4)
                let o = (y * w + x) * 4
                pixels[o] = UInt8(min(255, (tr * low * low + white * (1 - tr)) * 255))
                pixels[o + 1] = UInt8(min(255, (tg * low * low + white * (1 - tg)) * 255))
                pixels[o + 2] = UInt8(min(255, (tb * low * low + white * (1 - tb)) * 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
