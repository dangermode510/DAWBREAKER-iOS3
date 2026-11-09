// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: PRISM EQ display range (±3 … ±36 dB grid)
//
// Every RANGE choice saves with the patch, unknown ranges load as ±12 dB, and a band set to
// ±36 dB is heard and drawn at ±36 dB in both ZERO LATENCY and LINEAR PHASE.

extension SelfTest {
    static func prismRangeRegressions(_ check: (Bool, String) -> Void) {
        check(PrismPatch.displayRanges == [3, 6, 12, 24, 30, 36], "R PRISM EQ RANGE: the grid offers ±3, 6, 12, 24, 30 and 36 dB")
        check(PrismBand.maxGain == 36, "R PRISM EQ RANGE: band gain must reach ±36 dB")
        for r in PrismPatch.displayRanges {
            var ranged = PrismPatch(); ranged.displayRange = r
            let back = (try? JSONEncoder().encode(ranged)).flatMap { try? JSONDecoder().decode(PrismPatch.self, from: $0) }
            check(back?.displayRange == r, "R PRISM EQ RANGE: the ±\(Int(r)) dB grid must survive a save")
        }
        let oddRange = #"{"displayRange":17}"#
        check((try? JSONDecoder().decode(PrismPatch.self, from: Data(oddRange.utf8)))?.displayRange == 12,
              "R PRISM EQ RANGE: an unknown grid range must load as ±12 dB")
        let olderPatch = #"{"displayRange":30}"#
        check((try? JSONDecoder().decode(PrismPatch.self, from: Data(olderPatch.utf8)))?.displayRange == 30,
              "R PRISM EQ RANGE: patches saved on the ±30 dB grid must keep it")

        var over = PrismBand(); over.gain = 50; over.sanitize()
        var under = PrismBand(); under.gain = -50; under.sanitize()
        check(over.gain == 36 && under.gain == -36, "R PRISM EQ RANGE: band gain must stop at ±36 dB")

        for linear in [false, true] {
            for g in [36.0, -36.0] {
                var big = PrismPatch(); big.linearPhase = linear
                big.bands[0].used = true; big.bands[0].shape = .bell; big.bands[0].frequency = 1000; big.bands[0].gain = g; big.bands[0].q = 1
                let measured = prismSineGain(big, hz: 1000, amplitude: g > 0 ? 0.005 : 0.5, seconds: linear ? 1.2 : 0.8).left
                let mode = linear ? "LINEAR" : "ZERO LATENCY"
                check(abs(measured - g) < 0.5, "R PRISM EQ RANGE: a \(Int(g)) dB bell (\(mode)) must measure \(Int(g)) dB (got \(measured) dB)")
                let drawn = PrismEQMath.magnitudeDB(big.bands[0], gainDB: g, at: 1000, sampleRate: 48_000)
                check(abs(drawn - g) < 0.1, "R PRISM EQ RANGE: the curve must draw the full \(Int(g)) dB (got \(drawn) dB)")
            }
        }
    }
}
