// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - VCA automation (the rules; Engine/AudioEngine.swift plays them)
//
// A mixer group's VCA level can be automated like a fader. Its lane (`AutomationTarget.vca`)
// sits on the group's first channel, in that channel's lane list, and follows that channel's
// automation mode (Read, Touch, Latch, Write, Trim). It plays for every member of the group:
// each member's VCA gain follows the lane, after its own fader, so members' own volume lanes
// keep playing as they are. Moving the VCA fader (mixer strip or GROUPS panel) writes the lane
// in the first channel's recording modes. The lane holds dB; its bottom is off, as the fader's.
//
// The lane keeps up with the group: when the first channel leaves, the next one takes the lane;
// a deleted group's lane goes; a lane anywhere else (a duplicated track's copy) goes.

extension Project {
    /// The channel holding `groupID`'s VCA lane (its first member still in the song).
    func vcaLaneHolder(_ groupID: UUID) -> UUID? {
        mixGroups.first { $0.id == groupID }?.members.first { track($0) != nil }
    }

    /// The VCA lane that plays on `channelID`: its group's lane from the holder, when the group
    /// has its VCA on, the lane is enabled with points, and the holder's automation is on.
    func vcaLane(for channelID: UUID) -> (holder: UUID, group: MixGroup, lane: AutomationLane)? {
        guard let g = mixGroup(of: channelID), g.vca, let holder = vcaLaneHolder(g.id),
              let h = track(holder), h.automationMode != .off,
              let lane = h.automation.first(where: { $0.target == .vca(group: g.id) }), lane.enabled, !lane.points.isEmpty
        else { return nil }
        return (holder, g, lane)
    }

    /// Every VCA lane by group (the holder's own first, else the first found).
    func vcaLanesByGroup() -> [UUID: AutomationLane] {
        var out: [UUID: AutomationLane] = [:]
        for c in allChannels {
            for lane in c.automation {
                guard case .vca(let g) = lane.target else { continue }
                if out[g] == nil || vcaLaneHolder(g) == c.id { out[g] = lane }
            }
        }
        return out
    }

    /// A change to groups or channels (join, leave, delete) with the VCA lanes kept on their
    /// groups: a lane whose holder left or was deleted lands on the group's new first channel.
    mutating func keepingVCALanes(_ change: (inout Project) -> Void) {
        let lanes = vcaLanesByGroup()
        change(&self)
        tidyVCALanes(carrying: lanes)
    }

    /// Puts every VCA lane on its group's holder: a holder without its lane takes `carrying`'s;
    /// a lane anywhere else, or whose group is gone, goes.
    mutating func tidyVCALanes(carrying: [UUID: AutomationLane]? = nil) {
        let lanes = carrying ?? vcaLanesByGroup()
        var holders: [UUID: UUID] = [:]
        for g in mixGroups { if let h = vcaLaneHolder(g.id) { holders[g.id] = h } }
        func stray(_ lane: AutomationLane, on channel: UUID) -> Bool {
            if case .vca(let g) = lane.target { return holders[g] != channel }
            return false
        }
        for c in allChannels where c.automation.contains(where: { stray($0, on: c.id) }) {
            update(c.id) { $0.automation.removeAll { stray($0, on: c.id) } }
        }
        for (g, holder) in holders {
            guard let lane = lanes[g], track(holder)?.automation.contains(where: { $0.target == lane.target }) == false else { continue }
            update(holder) { $0.automation.append(lane) }
        }
    }
}

// MARK: - Self-test (R VCA AUTOMATION)

enum VCAAutomationSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        var p = Project()
        var a = Track(name: "A", kind: .audio), b = Track(name: "B", kind: .audio)
        a.automationMode = .read; b.automationMode = .read
        p.tracks = [a, b]
        var g = MixGroup(name: "Drums", members: [a.id, b.id])
        g.vca = true
        p.mixGroups = [g]
        let target = AutomationTarget.vca(group: g.id)
        if p.vcaLaneHolder(g.id) != a.id { f.append("the first member holds the lane") }

        // Plays on every member, from the holder, in the holder's mode.
        let lane = AutomationLane(target: target, points: [AutomationPoint(beat: 0, value: -6), AutomationPoint(beat: 4, value: 0)])
        p.update(a.id) { $0.automation = [lane] }
        if p.vcaLane(for: a.id)?.lane != lane || p.vcaLane(for: b.id)?.lane != lane { f.append("every member plays the group's lane") }
        p.update(a.id) { $0.automationMode = .off }
        if p.vcaLane(for: b.id) != nil { f.append("the holder's mode OFF stops the lane") }
        p.update(a.id) { $0.automationMode = .touch }
        if p.vcaLane(for: b.id) == nil { f.append("a recording mode still plays the lane") }
        p.mixGroups[0].vca = false
        if p.vcaLane(for: b.id) != nil { f.append("a group with its VCA off plays no lane") }
        p.mixGroups[0].vca = true
        p.update(a.id) { $0.automation[0].enabled = false }
        if p.vcaLane(for: b.id) != nil { f.append("a switched-off lane plays nothing") }
        p.update(a.id) { $0.automation[0].enabled = true }

        // The first member leaves: the lane moves to the next.
        p.keepingVCALanes { $0.setMixGroup([a.id], nil) }
        if p.track(a.id)?.automation.isEmpty == false { f.append("a channel that left the group keeps no VCA lane") }
        if p.track(b.id)?.automation.first?.target != target { f.append("the next member takes the lane") }
        if p.vcaLane(for: b.id)?.lane.points.count != 2 { f.append("the moved lane keeps its points") }
        if p.vcaLane(for: a.id) != nil { f.append("a channel out of the group plays no VCA lane") }

        // The holder is deleted: the lane lands on the next member.
        var d = p
        let c = Track(name: "C", kind: .audio)
        d.tracks.append(c)
        d.keepingVCALanes { $0.setMixGroup([c.id], g.id) }
        d.keepingVCALanes { q in q.tracks.removeAll { $0.id == b.id }; q.pruneMixGroups() }
        if d.track(c.id)?.automation.first?.target != target { f.append("deleting the holder hands the lane to the next member") }

        // A copy elsewhere goes; the holder's own lane stays.
        p.update(a.id) { $0.automation = [lane] }
        p.tidyVCALanes()
        if p.track(a.id)?.automation.isEmpty == false || p.track(b.id)?.automation.count != 1 { f.append("a stray VCA lane goes, the holder keeps its own") }

        // Other lanes are never touched; a deleted group's lane goes.
        let volume = AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: -3)])
        p.update(b.id) { $0.automation.append(volume) }
        p.mixGroups.removeAll()
        p.tidyVCALanes()
        if p.track(b.id)?.automation != [volume] { f.append("a deleted group's lane goes and other lanes stay") }

        // The lane's values play by the fader's law.
        if MixGroups.vcaGain(decibels: MixGroups.vcaFloor, muted: false) != 0 || MixGroups.vcaGain(decibels: 0, muted: true) != 0
            || abs(MixGroups.vcaGain(decibels: -6, muted: false) - 0.501187) > 1e-5 { f.append("the lane's dB become gain like the fader's") }

        // Saving: the target round-trips.
        if let data = try? JSONEncoder().encode(target), let back = try? JSONDecoder().decode(AutomationTarget.self, from: data) {
            if back != target { f.append("a VCA lane's target must save and load") }
        } else { f.append("a VCA lane's target must encode") }
        return f
    }
}
