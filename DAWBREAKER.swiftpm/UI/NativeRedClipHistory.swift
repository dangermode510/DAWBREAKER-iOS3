// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The native Red Clip face reads the DSP's already published 100 Hz columns. The newest
/// completed column is published last with release/acquire ordering; the four-second window
/// is comfortably smaller than the ring, so the audio writer never waits on the UI.
final class RedClipNativeHistory {
    private var total = -1
    private var rate: Float = 0
    private var columns: [RedClipFaceColumn] = []

    func read(_ shared: SharedState) -> [RedClipFaceColumn] {
        let written = max(0, shared.waveTotal.acquire())
        let hz = shared.waveRate.value
        guard written != total || hz != rate else { return columns }
        let count = max(1, min(SharedState.waveColumns - 1,
                               hz.isFinite ? Int(max(0, min(Float(SharedState.waveColumns), hz * 4))) : 400))
        let available = min(count, written)
        var result = [RedClipFaceColumn](repeating: .init(input: 0, clipped: 0), count: count)
        if available > 0 {
            for i in 0..<available {
                let slot = (written - available + i) % SharedState.waveColumns
                result[count - available + i] = RedClipFaceColumn(input: shared.waveIn[slot], clipped: shared.waveClipped[slot])
            }
        }
        // A gap of hundreds of columns during a read would overrun the snapshot. Retain the
        // last good one and try again the next display frame rather than locking the audio.
        guard shared.waveTotal.acquire() - written < SharedState.waveColumns - count else { return columns }
        total = written; rate = hz; columns = result
        return columns
    }
}
