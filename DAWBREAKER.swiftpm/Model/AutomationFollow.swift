// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Move Track Automation with Regions (Settings › App › Automation)
//
// When regions move (drag, nudge, the Move menu, a group move), the track automation under
// them can go with them:
//   Never   the automation stays where it is.
//   Always  the points inside each moved region's old span move by the same amount; points
//           already in the new span are replaced. A move to another track takes the track's own
//           lanes (volume, pan, sends) along; plug-in lanes stay (the plug-in is on the old track).
//   Ask     the move happens at once and a question asks whether the automation goes too
//           ("Move automation" is then its own undo step).
// The work is a pure function of the project before and after the move, so the self-test can
// check it without a screen.

/// The question for Ask: the project right after the move and the same with automation moved.
struct AutomationMoveOffer: Equatable {
    let after: Project
    let moved: Project
}

extension Session {
    /// Labels of the edits that move regions in time.
    static func isRegionMove(_ label: String) -> Bool {
        label.hasPrefix("Nudge") || (label.hasPrefix("Move") && label.lowercased().contains("region"))
    }

    /// `after` with the automation under every moved region moved too, or nil when no region
    /// changed place (or nothing was under them).
    static func automationFollowingRegions(from before: Project, to after: Project) -> Project? {
        struct Move { let fromTrack: UUID; let toTrack: UUID; let start: Double; let end: Double; let delta: Double }
        var oldPlace: [UUID: (track: UUID, region: Region)] = [:]
        for t in before.tracks { for r in t.regions { oldPlace[r.id] = (t.id, r) } }
        var moves: [Move] = []
        for t in after.tracks {
            for r in t.regions {
                guard let old = oldPlace[r.id] else { continue }
                let o = old.region
                let moved = abs(o.startBeats - r.startBeats) > 1e-9 || old.track != t.id
                // Same length and contents offset: a move, not a trim.
                guard moved, abs(o.lengthBeats - r.lengthBeats) < 1e-9, abs(o.offsetBeats - r.offsetBeats) < 1e-9 else { continue }
                moves.append(Move(fromTrack: old.track, toTrack: t.id, start: o.startBeats, end: o.endBeats, delta: r.startBeats - o.startBeats))
            }
        }
        guard !moves.isEmpty else { return nil }

        // What travels: (destination track, lane target, source lane ID, shifted points).
        struct Carry { let toTrack: UUID; let target: AutomationTarget; let laneID: UUID; let sameTrack: Bool; let points: [AutomationPoint] }
        var carries: [Carry] = []
        var takenIDs = Set<UUID>()
        for m in moves {
            guard let src = before.track(m.fromTrack) else { continue }
            for lane in src.automation {
                let crossTrack = m.fromTrack != m.toTrack
                if crossTrack, case .parameter = lane.target { continue }
                if crossTrack, case .dryWet = lane.target { continue }
                if crossTrack, lane.target.isVCA { continue }     // a group's VCA lane stays on its first channel
                let inside = lane.points.filter { $0.beat >= m.start && $0.beat < m.end && !takenIDs.contains($0.id) }
                guard !inside.isEmpty else { continue }
                takenIDs.formUnion(inside.map(\.id))
                let shifted = inside.map { p -> AutomationPoint in var q = p; q.beat = max(0, p.beat + m.delta); return q }
                carries.append(Carry(toTrack: m.toTrack, target: lane.target, laneID: lane.id, sameTrack: !crossTrack, points: shifted))
            }
        }
        guard !carries.isEmpty else { return nil }

        var out = after
        // 1. The moving points leave their old place.
        for i in out.tracks.indices {
            for l in out.tracks[i].automation.indices {
                out.tracks[i].automation[l].points.removeAll { takenIDs.contains($0.id) }
            }
        }
        // 2. Points already in each destination span are replaced.
        for m in moves {
            guard let ti = out.tracks.firstIndex(where: { $0.id == m.toTrack }) else { continue }
            let lo = m.start + m.delta, hi = m.end + m.delta
            let targets = Set(carries.filter { $0.toTrack == m.toTrack }.map(\.target))
            for l in out.tracks[ti].automation.indices where targets.contains(out.tracks[ti].automation[l].target) {
                out.tracks[ti].automation[l].points.removeAll { $0.beat >= lo && $0.beat < hi }
            }
        }
        // 3. The moved points land (in the same lane, or the destination track's lane for that target).
        for c in carries {
            guard let ti = out.tracks.firstIndex(where: { $0.id == c.toTrack }) else { continue }
            if let l = out.tracks[ti].automation.firstIndex(where: { c.sameTrack ? $0.id == c.laneID : $0.target == c.target }) {
                out.tracks[ti].automation[l].points.append(contentsOf: c.points)
                out.tracks[ti].automation[l].points.sort { $0.beat < $1.beat }
            } else {
                out.tracks[ti].automation.append(AutomationLane(target: c.target, points: c.points.sorted { $0.beat < $1.beat }))
            }
        }
        return out == after ? nil : out
    }

    /// Ask → "Move Automation": applied as its own undo step, if nothing else changed since.
    func acceptAutomationMove() {
        guard let offer = automationMoveOffer else { return }
        automationMoveOffer = nil
        guard project == offer.after else { flash("THE PROJECT CHANGED — AUTOMATION LEFT IN PLACE"); return }
        edit("Move automation") { $0 = offer.moved }
    }

    /// Ask → "Keep in Place".
    func declineAutomationMove() { automationMoveOffer = nil }
}
