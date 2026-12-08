// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: mixer groups, VCA faders and snapshots (Model/MixGroups.swift has the rules)
//
// Group editing hooks into the plain setters (Model/Session+Controls.swift: fader, pan, sends;
// Model/Session+Tracks.swift: mute, solo; Model/Session+Record.swift: arm) through
// `groupPeers`. Every change here is one undo step; a VCA drag is one step between
// beginGesture and endGesture, like a fader.

extension Session {
    /// The channels that follow `channelID` for `link`, unless ⌥ is held (move it alone).
    func groupPeers(_ channelID: UUID, _ link: MixGroup.Link) -> [UUID] {
        optionHeld ? [] : project.linkedPeers(channelID, link)
    }

    /// The channels a group action takes from a strip's menu: the selected tracks when the strip's
    /// channel is one of them, else the strip's channel alone.
    func groupTargets(_ channelID: UUID) -> [UUID] {
        selectedTrackIDs.contains(channelID) ? project.tracks.map(\.id).filter { selectedTrackIDs.contains($0) } : [channelID]
    }

    /// New Group: a group holding `channels`, named "Group n", in the first channel's colour.
    @discardableResult func newMixGroup(_ channels: [UUID]) -> UUID? {
        let ids = channels.filter { $0 != project.master.id && project.track($0) != nil }
        guard !ids.isEmpty else { return nil }
        var g = MixGroup(name: MixGroups.freshName("Group", taken: project.mixGroups.map(\.name)))
        g.color = project.track(ids[0])?.color ?? .blue
        edit("New Group") { p in
            p.keepingVCALanes { q in
                q.mixGroups.append(g)
                q.setMixGroup(ids, g.id)
            }
        }
        showReadout(ids[0], "Group", g.name.uppercased())
        return g.id
    }

    /// Puts channels into a group, or out of any (nil).
    func setMixGroup(_ channels: [UUID], _ groupID: UUID?) {
        let name = groupID.flatMap { id in project.mixGroups.first { $0.id == id }?.name }
        edit(name.map { "Add to \($0)" } ?? "Remove from Group") { p in p.keepingVCALanes { $0.setMixGroup(channels, groupID) } }
    }

    func renameMixGroup(_ groupID: UUID, _ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        editGroup(groupID, "Rename Group") { $0.name = String(clean.prefix(32)) }
    }

    func setMixGroupColor(_ groupID: UUID, _ color: TrackColor) {
        editGroup(groupID, "Group Color") { $0.color = color }
    }

    func setMixGroupLink(_ groupID: UUID, _ link: MixGroup.Link, _ on: Bool) {
        editGroup(groupID, (on ? "Link " : "Unlink ") + link.title) { $0.setLinks(link, on) }
    }

    /// The group's VCA fader shown (and scaling its members) or not. Turned off, the members play
    /// at their own faders again; its level is kept for when it comes back.
    func setMixGroupVCA(_ groupID: UUID, _ on: Bool) {
        editGroup(groupID, on ? "Show VCA" : "Hide VCA") { $0.vca = on }
    }

    /// The VCA fader moved (inside a gesture: one undo step when it ends).
    func setVCALevel(_ groupID: UUID, decibels: Double) {
        guard let i = project.mixGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let v = MixGroups.clampedVCA(decibels)
        project.mixGroups[i].vcaDecibels = v
        applyVCAGains(groupID)
        // Its lane sits on the group's first channel and records in that channel's mode.
        if let holder = project.vcaLaneHolder(groupID) {
            if midiLearnOn { learnTouched(.channel(holder, .vca(group: groupID))) }
            latch(holder, .vca(group: groupID), v)
        }
        gesture.touched()
        flash("\(project.mixGroups[i].name.uppercased()) VCA  " + (v <= MixGroups.vcaFloor ? "-∞" : PanReadout.decibels(v)))
    }

    func setVCAMute(_ groupID: UUID, _ on: Bool) {
        editGroup(groupID, on ? "Mute VCA" : "Unmute VCA") { $0.vcaMute = on }
    }

    func deleteMixGroup(_ groupID: UUID) {
        edit("Delete Group") { p in
            p.mixGroups.removeAll { $0.id == groupID }
            p.tidyVCALanes()          // its VCA lane goes with it (Model/VCAAutomation.swift)
        }
    }

    private func editGroup(_ groupID: UUID, _ label: String, _ change: @escaping (inout MixGroup) -> Void) {
        guard project.mixGroups.contains(where: { $0.id == groupID }) else { return }
        edit(label) { p in
            if let i = p.mixGroups.firstIndex(where: { $0.id == groupID }) { change(&p.mixGroups[i]) }
        }
    }

    /// While a VCA fader moves (no edit yet), its members' gains go straight to the engine; an
    /// edit's own apply (AudioEngine.apply, `Applied.vcaGain`) covers every other change.
    private func applyVCAGains(_ groupID: UUID) {
        for id in project.mixGroups.first(where: { $0.id == groupID })?.members ?? [] {
            guard let node = engine.uiSnapshot?.channel(id) else { continue }
            engine.post(.channelVCA(node, gain: project.vcaGain(id)))
        }
    }

    // MARK: Snapshots

    /// Save Snapshot: the mix as it stands, as "Snapshot n" (or `name`).
    func saveMixSnapshot(named name: String? = nil) {
        let typed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = typed.isEmpty ? MixGroups.freshName("Snapshot", taken: project.mixSnapshots.map(\.name)) : typed
        let s = project.mixSnapshot(named: String(title.prefix(40)))
        edit("Save Snapshot") { $0.mixSnapshots.append(s) }
        flash("SAVED \(s.name.uppercased())")
    }

    /// Update: the snapshot takes the mix as it stands now (keeps its name).
    func updateMixSnapshot(_ id: UUID) {
        guard let i = project.mixSnapshots.firstIndex(where: { $0.id == id }) else { return }
        var s = project.mixSnapshot(named: project.mixSnapshots[i].name)
        s.id = id
        edit("Update Snapshot") { $0.mixSnapshots[i] = s }
        flash("UPDATED \(s.name.uppercased())")
    }

    /// Recall: the snapshot's mix comes back, one undo step.
    func recallMixSnapshot(_ id: UUID) {
        guard let s = project.mixSnapshots.first(where: { $0.id == id }) else { return }
        edit("Recall \(s.name)") { $0.recall(s) }
        flash("RECALLED \(s.name.uppercased())")
    }

    func renameMixSnapshot(_ id: UUID, _ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = project.mixSnapshots.firstIndex(where: { $0.id == id }) else { return }
        edit("Rename Snapshot") { $0.mixSnapshots[i].name = String(clean.prefix(40)) }
    }

    func deleteMixSnapshot(_ id: UUID) {
        edit("Delete Snapshot") { $0.mixSnapshots.removeAll { $0.id == id } }
    }
}
