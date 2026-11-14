// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the piano roll on several picked clips (Model/RollJoin.swift)
//
// Every roll edit reads its region through `rollRegion` and writes it through `updateRollRegion`,
// so the joined stand-in (`RollJoin.id`) works with every tool, key and menu: the edit runs on
// the joined notes and `RollJoin.split` puts them back in their clips, in the same undo step.

extension Session {
    /// The picked MIDI clips on `trackID` the piano roll edits together (two or more, song
    /// order), read from `p` (default: the project); nil when fewer are picked there.
    func rollJoinMembers(_ trackID: UUID, in p: Project? = nil) -> [Region]? {
        guard selectedRegionIDs.count > 1, let t = (p ?? project).track(trackID) else { return nil }
        var picked = selectedRegionIDs
        if let focus = selectedRegionID { picked.insert(focus) }
        return RollJoin.members(of: t, picked: picked)
    }

    /// The region a roll edit works on: the joined clips for `RollJoin.id`, else that region.
    func rollRegion(_ regionID: UUID, trackID: UUID) -> Region? {
        if regionID == RollJoin.id { return rollJoinMembers(trackID).map { rollJoinCache.joined($0).region } }
        return project.track(trackID)?.region(regionID)
    }

    /// A roll edit on `p`: `change` runs on the region (for the joined clips, on the joined
    /// notes, which then go back into their clips). Only notes change through the join.
    func updateRollRegion(_ p: inout Project, regionID: UUID, trackID: UUID, _ change: (inout Region) -> Void) {
        guard regionID == RollJoin.id else { p.update(trackID) { $0.update(region: regionID, change) }; return }
        guard var members = rollJoinMembers(trackID, in: p) else { return }
        let joined = rollJoinCache.joined(members)
        var region = joined.region
        change(&region)
        RollJoin.split(region.notes, into: &members, joined: joined)
        p.update(trackID) { t in for m in members { t.update(region: m.id) { $0.notes = m.notes } } }
    }

    /// The clip the roll's clip-level commands (Region Parameters) act on: the focused clip of a
    /// joined roll (they reach every picked clip from there), else `region` itself.
    func rollClipForCommands(_ region: Region, trackID: UUID) -> Region? {
        guard region.id == RollJoin.id else { return region }
        let members = rollJoinMembers(trackID) ?? []
        return members.first { $0.id == selectedRegionID } ?? members.first
    }
}
