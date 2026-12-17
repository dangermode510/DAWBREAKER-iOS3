// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Follow Tempo: an audio region's beats ↔ its file's seconds
//
// A region with Follow Tempo on measures its audio in beats of the clip's own tempo
// (`Region.sourceTempo`): 4 s of a 120 BPM loop is 8 beats, whatever the project tempo. The
// engine renders the clip stretched by project tempo / source tempo (pitch kept, the region's
// Stretch Mode) so those 8 beats always fill 8 beats of the grid: change the BPM and the
// downbeats stay on the bar lines.
//
// Warp markers (Quantize Slices to Grid) pin a moment of the file to a beat; between markers
// the audio is stretched straight, after the last one it runs at the source tempo again. The
// file's start is always beat 0.
//
// Pure (Foundation only): tools/flex/check.sh runs it on Linux with the stretch engine.

/// A moment in the file pinned to a content beat (beats from the file's start).
struct WarpMarker: Codable, Equatable, Hashable {
    var sourceSeconds: Double
    var beat: Double
}

struct FlexTimeMap: Equatable {
    /// The audio's own tempo: beats per minute of file time outside the markers.
    let sourceTempo: Double
    /// Rising in both seconds and beats, all after (0 s, beat 0).
    let markers: [WarpMarker]

    init(sourceTempo: Double, markers: [WarpMarker] = []) {
        self.sourceTempo = max(sourceTempo, 1)
        self.markers = FlexTimeMap.valid(markers)
    }

    /// Keeps only markers that rise in both time and beats (a map that never runs backwards).
    static func valid(_ given: [WarpMarker]) -> [WarpMarker] {
        var out: [WarpMarker] = []
        var last = WarpMarker(sourceSeconds: 0, beat: 0)
        for m in given.sorted(by: { $0.sourceSeconds < $1.sourceSeconds }) {
            guard m.sourceSeconds > last.sourceSeconds + 1e-6, m.beat > last.beat + 1e-6 else { continue }
            out.append(m); last = m
        }
        return out
    }

    private var points: [WarpMarker] { [WarpMarker(sourceSeconds: 0, beat: 0)] + markers }

    /// File seconds at content beat `b`.
    func seconds(atBeat b: Double) -> Double {
        let p = points
        guard b > 0 else { return b * 60 / sourceTempo }
        for i in 1..<max(p.count, 1) where b <= p[i].beat {
            let a = p[i - 1], c = p[i]
            return a.sourceSeconds + (b - a.beat) / (c.beat - a.beat) * (c.sourceSeconds - a.sourceSeconds)
        }
        let last = p[p.count - 1]
        return last.sourceSeconds + (b - last.beat) * 60 / sourceTempo
    }

    /// Content beat at file second `s`.
    func beat(atSeconds s: Double) -> Double {
        let p = points
        guard s > 0 else { return s * sourceTempo / 60 }
        for i in 1..<max(p.count, 1) where s <= p[i].sourceSeconds {
            let a = p[i - 1], c = p[i]
            return a.beat + (s - a.sourceSeconds) / (c.sourceSeconds - a.sourceSeconds) * (c.beat - a.beat)
        }
        let last = p[p.count - 1]
        return last.beat + (s - last.sourceSeconds) * sourceTempo / 60
    }

    /// The stretch the engine renders: output frames at the project tempo ↔ source frames,
    /// both at `sampleRate` (the clip's buffer is at the engine's rate).
    func timeline(sourceFrames: Int, sampleRate: Double, projectTempo: Double) -> StretchTimeline {
        let fpb = sampleRate * 60 / max(projectTempo, 1)
        let anchors = markers.map { StretchAnchor(source: $0.sourceSeconds * sampleRate, target: $0.beat * fpb) }
        return StretchTimeline(anchors: anchors, sourceLength: sourceFrames, tailSlope: max(projectTempo, 1) / sourceTempo)
    }

    /// Quantize Slices to Grid: each transient (file seconds) pinned to the nearest `grid` beat
    /// (`strength` 0 … 1 of the way). `gridOffset` is a content beat that lies on the song's grid
    /// (the region's start in the file need not). Two hits on one line: the nearer one wins.
    static func quantized(transients: [Double], sourceTempo: Double, grid: Double, gridOffset: Double = 0,
                          strength: Double = 1, swing: Double = 0.5) -> [WarpMarker] {
        let base = FlexTimeMap(sourceTempo: sourceTempo)
        let g = max(grid, 1.0 / 64)
        var phase = gridOffset.truncatingRemainder(dividingBy: g)
        if phase < 0 { phase += g }
        var byLine: [Int: (marker: WarpMarker, distance: Double)] = [:]
        for s in transients where s > 0 {
            let b = base.beat(atSeconds: s)
            let line = Int(((b - phase) / g).rounded())
            // Delay alternating subdivisions to the requested swing ratio.
            let swingOffset = (line % 2 == 0) ? 0 : g * 2 * (min(0.75, max(0.5, swing)) - 0.5)
            let onGrid = phase + Double(line) * g + swingOffset
            guard onGrid > 1e-9 else { continue }
            let target = b + (onGrid - b) * min(max(strength, 0), 1)
            let d = abs(onGrid - b)
            if let have = byLine[line], have.distance <= d { continue }
            byLine[line] = (WarpMarker(sourceSeconds: s, beat: target), d)
        }
        return valid(byLine.values.map(\.marker))
    }
}
