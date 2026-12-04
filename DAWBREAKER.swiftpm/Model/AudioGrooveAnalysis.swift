// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Offline audio groove extraction. Scans a trimmed clip in overlapping chunks so the
/// transient detector's mono/spectral work buffers never scale with a long source file.
enum AudioGrooveAnalysis {
    static let maximumOnsets = 4096

    static func onsets(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int,
                       sampleRate: Double, map: FlexTimeMap, origin: Double, length: Double,
                       cached: [Double]?) -> [(beat: Double, peak: Double)] {
        guard frames > 64, sampleRate.isFinite, (8_000...384_000).contains(sampleRate),
              origin.isFinite, length.isFinite, length > 0 else { return [] }
        func frame(_ second: Double) -> Int {
            guard second.isFinite else { return 0 }
            return Int(max(0, min(Double(frames), second * sampleRate)))
        }
        let first = frame(map.seconds(atBeat: origin))
        let last = frame(map.seconds(atBeat: origin + length))
        guard last > first else { return [] }

        let seconds: [Double]
        if let cached {
            seconds = cached
        } else {
            let chunk = max(1024, Int(sampleRate * 8))
            let overlap = max(1, Int(sampleRate * 0.1))
            let advance = max(1, chunk - overlap)
            let gap = max(1, Int(sampleRate * TransientDetector.minimumGapSeconds))
            var found: [Double] = []
            var start = first, previous = -gap
            while start < last && found.count < maximumOnsets {
                let count = min(chunk, last - start)
                let hits = TransientDetector.detect(left: left.advanced(by: start),
                                                    right: right.advanced(by: start), frames: count,
                                                    sampleRate: sampleRate, sensitivity: TransientDetector.defaultSensitivity)
                for hit in hits {
                    let absolute = start + hit
                    if absolute - previous < gap { continue }
                    found.append(Double(absolute) / sampleRate)
                    previous = absolute
                    if found.count == maximumOnsets { break }
                }
                if start + count >= last { break }
                start += advance
            }
            seconds = found
        }

        var result: [(beat: Double, peak: Double)] = []
        result.reserveCapacity(min(maximumOnsets, seconds.count))
        for second in seconds where second.isFinite && second >= 0 {
            let beat = map.beat(atSeconds: second)
            guard beat >= origin, beat < origin + length else { continue }
            let at = frame(second)
            guard at < frames else { continue }
            let end = min(frames, at + max(1, Int(sampleRate * 0.02)))
            var peak = 0.0
            for i in at..<end { peak = max(peak, Double(max(abs(left[i]), abs(right[i])))) }
            result.append((beat, peak))
            if result.count == maximumOnsets { break }
        }
        return result
    }
}
