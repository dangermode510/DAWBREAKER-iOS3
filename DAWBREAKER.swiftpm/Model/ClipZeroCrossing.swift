// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Snap Edits to Zero Crossings (Settings › App › Editing)
//
// With the setting on, an audio clip's cut (scissors, Split at Playhead / Locators / Selection, a
// Marquee cut) and a trimmed edge move from the grid line to the nearest point within 10 ms where
// the clip's sound crosses zero, so the new edge starts or stops without a click. The search reads
// the samples the clip plays (both channels summed). A clip that follows the tempo (stretched) is
// left on the grid, as is a cut with no crossing within reach. Pure rules here (tools/zerocross).

enum ClipZeroCrossing {
    /// How far either side of the grid line a crossing is looked for.
    static let reachSeconds = 0.010

    /// The nearest frame to `frame` (within `reach` frames) where the signal crosses or touches
    /// zero: the frame after the sign change. `frame` itself when there is none.
    static func nearest(to frame: Int, frames n: Int, reach: Int, _ sample: (Int) -> Float) -> Int {
        guard n > 2 else { return frame }
        for d in 0...max(0, reach) {
            for c in (d == 0 ? [frame] : [frame - d, frame + d]) where c > 0 && c < n {
                let a = sample(c - 1), z = sample(c)
                if z == 0 || (a < 0 && z > 0) || (a > 0 && z < 0) { return c }
            }
        }
        return frame
    }

    /// The file position (seconds) region `r` plays at song beat `beat`, nil for a clip that
    /// follows the tempo (stretched, so beats aren't the project's). A looped clip repeats.
    static func fileSeconds(at beat: Double, in r: Region, tempo: Double) -> Double? {
        guard r.kind == .audio, !r.followTempo, tempo > 0 else { return nil }
        var content = beat - r.startBeats
        if r.looped {
            let period = r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats
            if period > 0 { content = content - (content / period).rounded(.down) * period }
        }
        return (content + r.offsetBeats) * 60 / tempo
    }

    /// `beat` moved to the nearest zero crossing of what `r` plays there (within reach).
    static func beat(near beat: Double, in r: Region, tempo: Double, sampleRate: Double,
                     frames n: Int, _ sample: (Int) -> Float) -> Double {
        guard let s = fileSeconds(at: beat, in: r, tempo: tempo), sampleRate > 0 else { return beat }
        let f = Int((s * sampleRate).rounded())
        guard f > 0, f < n else { return beat }
        let z = nearest(to: f, frames: n, reach: Int(reachSeconds * sampleRate), sample)
        return beat + Double(z - f) / sampleRate * tempo / 60
    }
}

extension Session {
    /// A cut at `beat` on `trackID`'s audio clip there, moved to a zero crossing when Snap Edits
    /// to Zero Crossings is on (and the piece on either side stays long enough). Read before an
    /// `edit` closure: it reads the project.
    func zeroCrossingCut(_ beat: Double, trackID: UUID) -> Double {
        guard AppSettings.shared.snapToZeroCrossings,
              let r = project.track(trackID)?.regions.first(where: { $0.kind == .audio && $0.startBeats < beat && $0.endBeats > beat }) else { return beat }
        let z = zeroCrossingBeat(beat, in: r)
        let m = Region.minimumPieceBeats
        return z - r.startBeats >= m && r.endBeats - z >= m ? z : beat
    }

    /// An audio clip's edge dragged to `beat`, moved to a zero crossing when the setting is on.
    func zeroCrossingEdge(_ beat: Double, of r: Region) -> Double {
        guard AppSettings.shared.snapToZeroCrossings, r.kind == .audio else { return beat }
        return zeroCrossingBeat(beat, in: r)
    }

    private func zeroCrossingBeat(_ beat: Double, in r: Region) -> Double {
        guard let b = engine.playBuffer(for: r) else { return beat }
        return ClipZeroCrossing.beat(near: beat, in: r, tempo: project.tempo, sampleRate: engine.sampleRate, frames: b.frames) {
            b.left[$0] + b.right[$0]
        }
    }
}
