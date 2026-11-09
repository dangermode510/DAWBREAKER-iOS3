// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: take folder commands on one region (audio or MIDI)
//
// The Tracks area's region menu and the piano roll's menu work on the region they were opened
// on: choose a take, step to the next / previous one, delete the take that plays, or flatten
// the folder to the take that plays. Audio take folders also keep their audio editor commands
// (Model/AudioTakesChords.swift). One undo step each.

extension Session {
    /// Take `k` of the folder plays.
    func chooseTake(_ k: Int, regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID), r.isAnyTakeFolder, k >= 0, k < r.takeCount else { return }
        edit("Choose take") { $0.update(trackID) { $0.update(region: regionID) { $0.chooseTake(k) } } }
        flash("\(r.takeNames[k].uppercased()) OF \(r.takeCount)")
    }

    /// The next (+1) or previous (−1) take plays, wrapping round.
    func stepTake(regionID: UUID, trackID: UUID, by step: Int) {
        guard let r = project.track(trackID)?.region(regionID), r.isAnyTakeFolder else { flash("NOT A TAKE FOLDER"); return }
        let n = r.takeCount
        chooseTake(((r.activeTake + step) % n + n) % n, regionID: regionID, trackID: trackID)
    }

    /// The take that plays leaves the folder (the one before it plays next). One take left: a plain region.
    func deleteActiveTake(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID), r.isAnyTakeFolder else { flash("NOT A TAKE FOLDER"); return }
        edit("Delete take") { $0.update(trackID) { $0.update(region: regionID) { r in
            if r.isMIDITakeFolder { r.deleteActiveMIDITake(); return }
            let gone = r.activeTake
            r.activate(take: gone == 0 ? 1 : gone - 1)
            r.takes.remove(at: gone)
            if r.activeTake > gone { r.activeTake -= 1 }
            if r.takes.count < 2 { r.takes = []; r.activeTake = 0 }
        } } }
        flash("TAKE DELETED")
    }

    /// Keep only the take that plays, as a plain region.
    func flattenTakeFolder(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID), r.isAnyTakeFolder else { flash("NOT A TAKE FOLDER"); return }
        edit("Flatten take folder") { $0.update(trackID) { $0.update(region: regionID) { r in
            if r.isMIDITakeFolder { r.flattenMIDITakes(); return }
            if let n = r.takes[safe: r.activeTake]?.name { r.name = n }
            r.takes = []; r.activeTake = 0
        } } }
        flash("FLATTENED")
    }

    /// MIDI: every take but the one that plays becomes its own region on this track, stacked on
    /// the folder (the folder becomes a plain region with the take that plays).
    func unpackMIDITakes(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID), r.isMIDITakeFolder else { flash("NOT A MIDI TAKE FOLDER"); return }
        let others = r.unpackedMIDITakes()
        edit("Unpack take folder") { $0.update(trackID) { t in
            t.update(region: regionID) { $0.flattenMIDITakes() }
            t.regions.append(contentsOf: others)
        } }
        flash("UNPACKED \(others.count + 1) TAKES")
    }
}
