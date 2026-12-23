// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The live sound a native face draws
//
// The slot's input and output (KitFaceTap's rings, read on the main thread) folded into columns:
// each column is a slice of time with the peaks and loudness of both sides. A face draws the last
// few seconds from them (waveforms, gain reduction) without keeping every sample.

final class FaceHistory {
    struct Column {
        var inLow: Float = 0, inHigh: Float = 0, outLow: Float = 0, outHigh: Float = 0
        var inSquare: Float = 0, outSquare: Float = 0
    }

    let seconds: Double
    let count: Int
    private(set) var columns: [Column]
    /// The newest column's index; columns run oldest → newest from `head + 1`.
    private(set) var head = 0
    private var rate = 48_000.0
    private var perColumn = 1
    private var filled = 0
    private var building = Column()
    private var inSum: Float = 0, outSum: Float = 0
    /// Bumped whenever a column completes.
    private(set) var version = 0

    init(seconds: Double = 4, columns: Int = 320) {
        self.seconds = seconds
        self.count = columns
        self.columns = Array(repeating: Column(), count: columns)
        setRate(48_000)
    }

    func setRate(_ r: Double) {
        guard r > 0, r != rate || perColumn == 1 else { return }
        rate = r
        perColumn = max(1, Int(r * seconds / Double(count)))
    }

    /// Interleaved L R pairs of the input and the output, the same span of time (either may be
    /// empty: a missing side reads silent).
    func push(input: UnsafePointer<Float>?, inputPairs: Int, output: UnsafePointer<Float>?, outputPairs: Int) {
        let n = max(inputPairs, outputPairs)
        guard n > 0 else { return }
        for i in 0..<n {
            var a: Float = 0, b: Float = 0
            if let input, i < inputPairs { a = 0.5 * (input[2 * i] + input[2 * i + 1]) }
            if let output, i < outputPairs { b = 0.5 * (output[2 * i] + output[2 * i + 1]) }
            if filled == 0 {
                building = Column(inLow: a, inHigh: a, outLow: b, outHigh: b)
                inSum = 0; outSum = 0
            }
            building.inLow = min(building.inLow, a); building.inHigh = max(building.inHigh, a)
            building.outLow = min(building.outLow, b); building.outHigh = max(building.outHigh, b)
            inSum += a * a; outSum += b * b
            filled += 1
            if filled >= perColumn {
                building.inSquare = inSum / Float(filled)
                building.outSquare = outSum / Float(filled)
                head = (head + 1) % count
                columns[head] = building
                filled = 0
                version &+= 1
            }
        }
    }

    /// Column `i` counted from the oldest (0) to the newest (count − 1).
    @inline(__always) func at(_ i: Int) -> Column { columns[(head + 1 + i) % count] }

    /// Level in dB of a mean square (−120 for silence).
    @inline(__always) static func db(_ square: Float) -> Double {
        square <= 1e-12 ? -120 : 10 * log10(Double(square))
    }

    /// The gain change, out against in, of each column in dB (≤ 0 reduction), smoothed over a
    /// few columns so single-cycle wiggle doesn't read as gain; `offset` takes away the plug-in's
    /// own fixed gains (input, output, make-up) so only the dynamic part is left.
    func gainChange(offset: Double = 0, smoothing: Int = 3) -> [Double] {
        var out = [Double](repeating: 0, count: count)
        var inAcc: Float = 0, outAcc: Float = 0
        var q: [(Float, Float)] = []
        q.reserveCapacity(smoothing)
        for i in 0..<count {
            let c = at(i)
            q.append((c.inSquare, c.outSquare)); inAcc += c.inSquare; outAcc += c.outSquare
            if q.count > smoothing { let f = q.removeFirst(); inAcc -= f.0; outAcc -= f.1 }
            if inAcc <= 1e-9 { out[i] = 0; continue }
            let g = Self.db(outAcc) - Self.db(inAcc) - offset
            out[i] = min(0, max(-60, g))
        }
        return out
    }

    /// Whether anything above −80 dB arrived in the shown time.
    var hasSound: Bool { columns.contains { $0.inSquare > 1e-8 || $0.outSquare > 1e-8 } }
}
