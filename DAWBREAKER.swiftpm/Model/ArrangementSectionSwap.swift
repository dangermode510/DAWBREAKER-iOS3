// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Exchange two marker sections without moving the rest of the arrangement

extension ArrangementSectionSwap {
    /// Splitting clips at each boundary must leave a legal piece. Check before opening the
    /// project's single undo step, so an edit never partly moves a crowded track.
    func canIsolate(_ track: Track) -> Bool {
        for region in track.regions {
            guard region.startBeats.isFinite, region.endBeats.isFinite else { return false }
            let cuts = edges.filter { $0 > region.startBeats && $0 < region.endBeats }.sorted()
            let stops = [region.startBeats] + cuts + [region.endBeats]
            for i in 1..<stops.count where stops[i] - stops[i - 1] < Region.minimumPieceBeats - 1e-9 {
                return false
            }
        }
        return true
    }

    /// Main thread only. The clip's content offset, notes, takes, fades and source stay with
    /// each piece; only the song position changes. Automation travels with its section, with
    /// sampled edge values so lanes without an interior point keep their original level.
    func apply(to track: inout Track) {
        for edge in Set(edges).sorted() {
            while track.regions.contains(where: { $0.startBeats < edge && $0.endBeats > edge }) {
                let before = track.regions.count
                track.split(at: edge)
                if track.regions.count == before { break }
            }
        }
        for i in track.regions.indices {
            let r = track.regions[i]
            if (first.contains(r.startBeats) && r.endBeats <= first.upperBound + 1e-9) ||
                (second.contains(r.startBeats) && r.endBeats <= second.upperBound + 1e-9) {
                track.regions[i].startBeats = moved(r.startBeats)
            }
        }
        track.regions.sort(by: { (left: Region, right: Region) -> Bool in
            if left.startBeats != right.startBeats { return left.startBeats < right.startBeats }
            return left.id.uuidString < right.id.uuidString
        })
        for i in track.automation.indices {
            let old = track.automation[i]
            guard !old.points.isEmpty else { continue }
            var points = old.points.filter { !first.contains($0.beat) && !second.contains($0.beat) }
            for source in [first, second] {
                let targetStart = moved(source.lowerBound)
                let shift = targetStart - source.lowerBound
                for point in old.points where source.contains(point.beat) {
                    var copy = point
                    copy.beat += shift
                    points.append(copy)
                }
                if let value = old.value(atBeat: source.lowerBound),
                   !old.points.contains(where: { abs($0.beat - source.lowerBound) < 1e-9 }) {
                    points.append(AutomationPoint(beat: targetStart, value: value))
                }
                let tail = min(1e-5, (source.upperBound - source.lowerBound) / 4)
                let tailBeat = source.upperBound - tail
                if let value = old.value(atBeat: tailBeat),
                   !old.points.contains(where: { $0.beat > tailBeat - 1e-9 && $0.beat < source.upperBound }) {
                    points.append(AutomationPoint(beat: targetStart + source.upperBound - source.lowerBound - tail, value: value))
                }
            }
            points.sort { $0.beat == $1.beat ? $0.id.uuidString < $1.id.uuidString : $0.beat < $1.beat }
            track.automation[i].points = points
        }
    }
}

extension Session {
    /// A marker begins a section that ends at the next marker (or Song End). Swapping two
    /// same-length sections is an arrangement edit, never a ripple of intervening material.
    func swapArrangementSections(_ source: UUID, with destination: UUID) {
        guard let swap = ArrangementSectionSwap(source: source, destination: destination,
                                                markers: project.arrangementMarkers, songEnd: project.songEndBeats) else {
            flash("SECTIONS MUST HAVE THE SAME LENGTH"); return
        }
        let channels = project.tracks + project.buses + [project.master]
        guard channels.allSatisfy(swap.canIsolate) else { flash("A CLIP IS TOO CLOSE TO A SECTION EDGE TO SPLIT"); return }
        guard !project.tracks.contains(where: { $0.frozenClipID != nil && $0.regions.contains { swap.first.overlaps($0.startBeats..<$0.endBeats) || swap.second.overlaps($0.startBeats..<$0.endBeats) } }) else {
            flash("UNFREEZE TRACKS BEFORE SWAPPING THEIR SECTIONS"); return
        }
        edit("Swap Sections") { project in
            for i in project.tracks.indices { swap.apply(to: &project.tracks[i]) }
            for i in project.buses.indices { swap.apply(to: &project.buses[i]) }
            swap.apply(to: &project.master)
            for i in project.arrangementMarkers.indices {
                project.arrangementMarkers[i].beat = swap.moved(project.arrangementMarkers[i].beat)
            }
            project.arrangementMarkers.sort { $0.beat < $1.beat }
            for i in project.chordTrack.indices {
                project.chordTrack[i].beat = swap.moved(project.chordTrack[i].beat)
            }
            project.chordTrack.sort { $0.beat < $1.beat }
        }
        selectedRegionID = nil
        selectedRegionIDs = []
        tracksMarquee = nil
    }
}
