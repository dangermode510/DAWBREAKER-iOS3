// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - The mixer's state as the native core sees it
//
// ChannelNode (Engine/AudioGraph.swift) hands its glides and meter sums to the channel strip
// kernels in Native/MixerStrip.cpp once per block: copied into these C structs, stepped in C++,
// copied back. A handful of values per block, never per sample.

extension SmoothedValue {
    var glide: DAWGlide {
        get { let s = state; return DAWGlide(current: s.current, target: s.target, coefficient: s.coefficient, settled: s.settled) }
        set { state = (newValue.current, newValue.target, newValue.coefficient, newValue.settled) }
    }
}

extension ChannelTelemetry {
    /// The sums the fader stage adds to (pre and post peaks, sums of squares, sample count).
    var stripMeter: DAWStripMeter {
        get {
            DAWStripMeter(prePeakLeft: prePeakLeft, prePeakRight: prePeakRight, peakLeft: peakLeft, peakRight: peakRight,
                          sumSquares: sumSquares, sumSquaresLeft: sumSquaresLeft, sumSquaresRight: sumSquaresRight,
                          sampleCount: sampleCount)
        }
        set {
            prePeakLeft = newValue.prePeakLeft; prePeakRight = newValue.prePeakRight
            peakLeft = newValue.peakLeft; peakRight = newValue.peakRight
            sumSquares = newValue.sumSquares; sumSquaresLeft = newValue.sumSquaresLeft; sumSquaresRight = newValue.sumSquaresRight
            sampleCount = newValue.sampleCount
        }
    }
}
