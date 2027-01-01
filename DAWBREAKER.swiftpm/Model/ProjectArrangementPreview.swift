// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A small, read-only description of just the picked tape's persisted arrangement.
/// Constructed once when the deck reads the tape. It retains no audio, notes, plug-in
/// state, Session, thumbnails or engine objects and never opens a media file.
struct ProjectArrangementPreview: Equatable {
    struct Clip: Equatable {
        let start: Double
        let end: Double
        let kind: RegionKind
        let color: TrackColor
        let muted: Bool
    }
    struct Row: Equatable {
        let color: TrackColor
        let muted: Bool
        let clips: [Clip]
    }

    static let maximumRows = 128
    static let maximumClipsPerRow = 512
    static let maximumClips = 8192
    let projectID: UUID
    let rows: [Row]
    let trackCount: Int
    let regionCount: Int
    let shownRegionCount: Int
    let beatsPerBar: Int
    let bars: Int
    var endBeats: Double { Double(bars) * Double(beatsPerBar) }
    var isLimited: Bool { trackCount > rows.count || regionCount > shownRegionCount }

    init(_ project: Project) {
        projectID = project.id
        trackCount = project.tracks.count
        let barBeats = max(1, min(16, project.timeSignature.beatsPerBar))
        beatsPerBar = barBeats
        var rows: [Row] = []
        var all = 0, shown = 0
        var latest = 0.0
        rows.reserveCapacity(min(trackCount, Self.maximumRows))
        for (index, track) in project.tracks.enumerated() {
            var clips: [Clip] = []
            let rowVisible = index < Self.maximumRows
            for region in track.regions {
                // The actual arrangement occupies nonnegative beats. Trim any part
                // outside it; zero-width and corrupt ranges are not printable clips.
                let start = max(0, region.startBeats)
                let end = min(ProjectIntegrity.sourceLimit, region.endBeats)
                guard region.startBeats.isFinite, region.endBeats.isFinite, end > start else { continue }
                latest = max(latest, end)
                all += 1
                guard rowVisible, clips.count < Self.maximumClipsPerRow,
                      shown < Self.maximumClips else { continue }
                clips.append(Clip(start: start, end: end, kind: region.kind,
                                  color: region.color ?? track.color, muted: region.muted))
                shown += 1
            }
            if rowVisible { rows.append(Row(color: track.color, muted: track.mute, clips: clips)) }
        }
        self.rows = rows
        regionCount = all
        shownRegionCount = shown
        // Fit the content, not the default 128-bar blank tail of every new song.
        // A minimum four-bar ruler leaves context for empty and very short projects.
        bars = max(4, Int(ceil(latest / Double(barBeats))))
    }

    func fraction(at beat: Double) -> Double {
        guard beat.isFinite else { return 0 }
        return max(0, min(1, beat / endBeats))
    }

    /// Bar lines are always real multiples of the project's meter. Thin the
    /// ruler geometrically (not by creating artificial equal subdivisions).
    func gridBars(maximum: Int) -> [Int] {
        let limit = max(1, min(maximum, 32))
        var step = 1
        while 1 + (bars - 1) / step > limit { step *= 2 }
        return Array(stride(from: 0, to: bars, by: step))
    }
}

/// The preview receives the actual scroll viewport height, so on an iPad it
/// uses the previously blank space; on a short phone pane it remains scrollable.
struct ProjectArrangementPreviewLayout {
    static func height(in viewport: CGFloat, compact: Bool) -> CGFloat {
        max(160, viewport - (compact ? 190 : 240))
    }
    static func headerWidth(for width: CGFloat) -> CGFloat {
        min(24, max(12, width * 0.035))
    }
    static func rowHeight(bodyHeight: CGFloat, rows: Int) -> CGFloat {
        max(0, min(38, bodyHeight / CGFloat(max(1, rows))))
    }
}
