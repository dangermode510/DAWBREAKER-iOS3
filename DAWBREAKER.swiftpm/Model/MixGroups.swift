// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Mixer groups, VCA faders and mix snapshots (Model/Session+MixGroups.swift drives them)
//
// A group joins channels (tracks and auxes, never the master; a channel is in one group at
// most). What it links is chosen per group:
//   VOLUME  moving one member's fader moves the others by the same number of dB (relative, so a
//           balance inside the group is kept; a fader at the bottom stays there).
//   PAN     the others' pan moves by the same amount.
//   MUTE, SOLO, ARM  pressing one presses them all to the same state.
//   SENDS   a send turned on one member turns the same send on the others by the same dB.
// Hold ⌥ while moving a control to move that channel alone.
//
// VCA: a group can also have its own fader. It scales every member's level after its fader
// (and its post-fader sends) without moving their faders, so the balance and every member's
// automation stay as they are. Its mute silences the group. It is 0 dB unless moved.
//
// Snapshots: the whole mix (every channel's fader, pan, width, trim, mute, solo, sends and
// plug-in bypasses, and every VCA) saved by name with the song, recalled in one undo step.

struct MixGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var color: TrackColor = .blue
    /// The channels in the group, in the order they joined (a removed channel simply drops out).
    var members: [UUID] = []
    var linksVolume = true
    var linksPan = false
    var linksMute = true
    var linksSolo = true
    var linksArm = false
    var linksSends = false
    /// The group's VCA fader is shown and scales its members.
    var vca = false
    var vcaDecibels: Double = 0
    var vcaMute = false
}

extension MixGroup {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MixGroup(name: "")
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Group"
        color = (try? c.decodeIfPresent(TrackColor.self, forKey: .color)) ?? d.color
        members = try c.decodeIfPresent([UUID].self, forKey: .members) ?? []
        linksVolume = try c.decodeIfPresent(Bool.self, forKey: .linksVolume) ?? d.linksVolume
        linksPan = try c.decodeIfPresent(Bool.self, forKey: .linksPan) ?? d.linksPan
        linksMute = try c.decodeIfPresent(Bool.self, forKey: .linksMute) ?? d.linksMute
        linksSolo = try c.decodeIfPresent(Bool.self, forKey: .linksSolo) ?? d.linksSolo
        linksArm = try c.decodeIfPresent(Bool.self, forKey: .linksArm) ?? d.linksArm
        linksSends = try c.decodeIfPresent(Bool.self, forKey: .linksSends) ?? d.linksSends
        vca = try c.decodeIfPresent(Bool.self, forKey: .vca) ?? false
        vcaDecibels = MixGroups.clampedVCA(try c.decodeIfPresent(Double.self, forKey: .vcaDecibels) ?? 0)
        vcaMute = try c.decodeIfPresent(Bool.self, forKey: .vcaMute) ?? false
    }

    /// What a group can link.
    enum Link: CaseIterable {
        case volume, pan, mute, solo, arm, sends
        var title: String {
            switch self {
            case .volume: return "Volume"
            case .pan: return "Pan"
            case .mute: return "Mute"
            case .solo: return "Solo"
            case .arm: return "Record Arm"
            case .sends: return "Sends"
            }
        }
    }

    func links(_ link: Link) -> Bool {
        switch link {
        case .volume: return linksVolume
        case .pan: return linksPan
        case .mute: return linksMute
        case .solo: return linksSolo
        case .arm: return linksArm
        case .sends: return linksSends
        }
    }

    mutating func setLinks(_ link: Link, _ on: Bool) {
        switch link {
        case .volume: linksVolume = on
        case .pan: linksPan = on
        case .mute: linksMute = on
        case .solo: linksSolo = on
        case .arm: linksArm = on
        case .sends: linksSends = on
        }
    }

    /// The gain the VCA puts on its members (1 when the group has no VCA).
    var vcaGain: Double {
        guard vca else { return 1 }
        if vcaMute || vcaDecibels <= MixGroups.vcaFloor { return 0 }
        return pow(10, vcaDecibels / 20)
    }
}

/// One channel's mix, as a snapshot keeps it.
struct ChannelMix: Codable, Equatable {
    var faderDecibels: Double
    var pan: Double
    var stereoWidth: Double
    var trimDecibels: Double
    var mute: Bool
    var solo: Bool
    var sends: [Double]
    /// Plug-in bypasses by slot index (only the slots that hold a plug-in).
    var bypassed: [Int: Bool]
}

/// A saved mix (Mixer › Snapshots).
struct MixSnapshot: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var channels: [UUID: ChannelMix] = [:]
    /// Each group's VCA level and mute.
    var vcas: [UUID: Double] = [:]
    var vcaMutes: [UUID: Bool] = [:]
}

enum MixGroups {
    /// The VCA fader's range (dB): its bottom is off; its top matches every channel fader's, so
    /// the mixer's VCA strip uses the same fader.
    static let vcaFloor = -90.0
    static let vcaCeiling = 6.0
    static func clampedVCA(_ db: Double) -> Double { min(vcaCeiling, max(vcaFloor, db.isFinite ? db : 0)) }

    /// A VCA level as gain: off at the bottom and when muted (its automation lane plays the same law).
    static func vcaGain(decibels: Double, muted: Bool) -> Double {
        if muted || decibels <= vcaFloor { return 0 }
        return pow(10, decibels / 20)
    }

    /// A fader's range (dB), as Session.setFader holds it.
    static let faderFloor = -120.0
    static let faderCeiling = 6.0

    /// A linked fader moving by `delta` dB from `old`: a fader at the bottom stays there, and the
    /// result stays inside the fader's range.
    static func moved(_ old: Double, by delta: Double) -> Double {
        if old <= faderFloor + 1e-9 { return faderFloor }
        return min(faderCeiling, max(faderFloor, old + delta))
    }

    /// A linked send (0 … 1, linear) moving by `delta` dB: an off send stays off.
    static func movedSend(_ old: Double, byDecibels delta: Double) -> Double {
        guard old > 0.0001 else { return old }
        return min(1, max(0, old * pow(10, delta / 20)))
    }

    /// A send's level in dB (−120 for off).
    static func sendDecibels(_ level: Double) -> Double { level <= 0.0001 ? -120 : 20 * log10(level) }

    /// A unique name for a new group or snapshot ("Group 1", "Group 2" …).
    static func freshName(_ base: String, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        var n = 1
        while used.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }
}

extension Project {
    /// The group holding `channelID` (nil = none).
    func mixGroup(of channelID: UUID) -> MixGroup? { mixGroups.first { $0.members.contains(channelID) } }

    /// The other channels that follow `channelID` for `link` (members still in the song).
    func linkedPeers(_ channelID: UUID, _ link: MixGroup.Link) -> [UUID] {
        guard let g = mixGroup(of: channelID), g.links(link) else { return [] }
        return g.members.filter { $0 != channelID && track($0) != nil }
    }

    /// The VCA gain on `channelID` (1 when its group has none).
    func vcaGain(_ channelID: UUID) -> Double { mixGroup(of: channelID)?.vcaGain ?? 1 }

    /// Puts `channels` into group `groupID` (nil = out of any group); each leaves its old group.
    /// The master never joins. A group left with no members goes.
    mutating func setMixGroup(_ channels: [UUID], _ groupID: UUID?) {
        let ids = channels.filter { $0 != master.id && track($0) != nil }
        for i in mixGroups.indices { mixGroups[i].members.removeAll { ids.contains($0) } }
        if let groupID, let i = mixGroups.firstIndex(where: { $0.id == groupID }) {
            for id in ids where !mixGroups[i].members.contains(id) { mixGroups[i].members.append(id) }
        }
        mixGroups.removeAll { $0.members.isEmpty }
    }

    /// Channels removed from the song leave their groups (and a group left empty goes).
    mutating func pruneMixGroups() {
        let live = Set((tracks + buses).map(\.id))
        for i in mixGroups.indices { mixGroups[i].members.removeAll { !live.contains($0) } }
        mixGroups.removeAll { $0.members.isEmpty }
    }

    /// The mix as it stands, under `name`.
    func mixSnapshot(named name: String) -> MixSnapshot {
        var s = MixSnapshot(name: name)
        for t in allChannels {
            var bypassed: [Int: Bool] = [:]
            for (i, slot) in t.rack.slots.enumerated() { if let slot { bypassed[i] = slot.bypassed } }
            s.channels[t.id] = ChannelMix(faderDecibels: t.faderDecibels, pan: t.pan, stereoWidth: t.stereoWidth,
                                          trimDecibels: t.inputTrimDecibels, mute: t.mute, solo: t.solo,
                                          sends: t.sendLevels, bypassed: bypassed)
        }
        for g in mixGroups { s.vcas[g.id] = g.vcaDecibels; s.vcaMutes[g.id] = g.vcaMute }
        return s
    }

    /// Puts a snapshot's mix back. Channels added since keep their mix; plug-ins swapped since
    /// keep their bypass only where the slot still holds a plug-in.
    mutating func recall(_ s: MixSnapshot) {
        for t in allChannels {
            guard let m = s.channels[t.id] else { continue }
            update(t.id) { c in
                c.faderDecibels = min(MixGroups.faderCeiling, max(MixGroups.faderFloor, m.faderDecibels))
                c.pan = min(1, max(-1, m.pan))
                c.stereoWidth = min(1, max(0, m.stereoWidth))
                c.inputTrimDecibels = min(24, max(-24, m.trimDecibels))
                c.mute = m.mute
                c.solo = m.solo
                // Sends to auxes added since the snapshot stay as they are.
                while c.sendLevels.count < m.sends.count { c.sendLevels.append(0) }
                for (i, v) in m.sends.enumerated() { c.sendLevels[i] = min(1, max(0, v)) }
                for (i, b) in m.bypassed where i < c.rack.slots.count && c.rack.slots[i] != nil { c.rack.slots[i]?.bypassed = b }
            }
        }
        for i in mixGroups.indices {
            if let v = s.vcas[mixGroups[i].id] { mixGroups[i].vcaDecibels = MixGroups.clampedVCA(v) }
            if let m = s.vcaMutes[mixGroups[i].id] { mixGroups[i].vcaMute = m }
        }
    }
}

// MARK: - Self-test (R MIX GROUPS)

enum MixGroupsSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        var p = Project()
        let a = Track(name: "A", kind: .audio), b = Track(name: "B", kind: .audio), c = Track(name: "C", kind: .audio)
        p.tracks = [a, b, c]
        p.buses = [Track(name: "SEND 1", kind: .bus)]

        // Joining: one group per channel, never the master; empty groups go.
        let g1 = MixGroup(name: "Drums"), g2 = MixGroup(name: "Vox")
        p.mixGroups = [g1, g2]
        p.setMixGroup([a.id, b.id, p.master.id], g1.id)
        if p.mixGroup(of: a.id)?.id != g1.id || p.mixGroup(of: b.id)?.id != g1.id { f.append("joining puts channels in the group") }
        if p.mixGroup(of: p.master.id) != nil { f.append("the master never joins a group") }
        if p.mixGroups.contains(where: { $0.id == g2.id }) { f.append("an empty group goes") }
        p.mixGroups.append(g2)
        p.setMixGroup([b.id], g2.id)
        if p.mixGroup(of: b.id)?.id != g2.id || p.mixGroups.first(where: { $0.id == g1.id })?.members != [a.id] { f.append("a channel is in one group at most") }
        p.setMixGroup([b.id], g1.id)

        // Links: peers only for what the group links.
        if p.linkedPeers(a.id, .volume) != [b.id] { f.append("VOLUME links the others") }
        if !p.linkedPeers(a.id, .pan).isEmpty { f.append("PAN is off by default") }
        if !p.linkedPeers(c.id, .volume).isEmpty { f.append("a channel in no group follows no one") }
        // A removed channel drops out.
        p.tracks.removeAll { $0.id == b.id }
        if !p.linkedPeers(a.id, .volume).isEmpty { f.append("a removed channel follows nothing") }
        p.pruneMixGroups()
        if p.mixGroup(of: a.id)?.members != [a.id] { f.append("pruning drops removed channels") }

        // Relative fader moves: the balance holds, the bottom stays, the range holds.
        if MixGroups.moved(-6, by: 3) != -3 || MixGroups.moved(-120, by: 10) != -120 || MixGroups.moved(4, by: 5) != 6 || MixGroups.moved(-118, by: -10) != -120 {
            f.append("linked faders move by the same dB inside the range")
        }
        if abs(MixGroups.movedSend(0.5, byDecibels: 6.0206) - 1) > 1e-4 || MixGroups.movedSend(0, byDecibels: 6) != 0 || MixGroups.movedSend(0.9, byDecibels: 6) != 1 {
            f.append("linked sends move by dB; an off send stays off")
        }

        // VCA: 1 without one, the level in dB, off at the bottom and when muted.
        var v = MixGroup(name: "V")
        if v.vcaGain != 1 { f.append("no VCA, no gain") }
        if MixGroups.vcaCeiling != MixGroups.faderCeiling { f.append("the VCA's top matches a channel fader's") }
        v.vca = true; v.vcaDecibels = -6
        if abs(v.vcaGain - 0.501187) > 1e-5 { f.append("the VCA's gain follows its dB (\(v.vcaGain))") }
        v.vcaMute = true
        if v.vcaGain != 0 { f.append("a muted VCA silences") }
        v.vcaMute = false; v.vcaDecibels = MixGroups.vcaFloor
        if v.vcaGain != 0 { f.append("the VCA's bottom is off") }
        if MixGroups.clampedVCA(40) != MixGroups.vcaCeiling || MixGroups.clampedVCA(.nan) != 0 { f.append("the VCA stays in its range") }
        var q = Project()
        let x = Track(name: "X", kind: .audio)
        q.tracks = [x]
        var vg = MixGroup(name: "VCA", members: [x.id]); vg.vca = true; vg.vcaDecibels = 6
        q.mixGroups = [vg]
        if abs(q.vcaGain(x.id) - pow(10, 0.3)) > 1e-9 || q.vcaGain(q.master.id) != 1 { f.append("a member takes its group's VCA gain") }

        // Snapshots: what was saved comes back; channels and auxes added since keep theirs.
        var s = Project()
        var t1 = Track(name: "T", kind: .audio)
        t1.faderDecibels = -4; t1.pan = 0.3; t1.sendLevels = [0.5]; t1.mute = true
        s.tracks = [t1]
        s.buses = [Track(name: "SEND 1", kind: .bus)]
        var sg = MixGroup(name: "G", members: [t1.id]); sg.vca = true; sg.vcaDecibels = -3
        s.mixGroups = [sg]
        let snap = s.mixSnapshot(named: "Verse")
        s.update(t1.id) { $0.faderDecibels = 2; $0.pan = -1; $0.sendLevels = [0.1, 0.7]; $0.mute = false }
        s.mixGroups[0].vcaDecibels = 5
        let late = Track(name: "Late", kind: .audio)
        s.tracks.append(late)
        s.update(late.id) { $0.faderDecibels = -9 }
        s.recall(snap)
        if let t = s.track(t1.id) {
            if t.faderDecibels != -4 || t.pan != 0.3 || !t.mute || t.sendLevels != [0.5, 0.7] { f.append("a snapshot puts the mix back (\(t.faderDecibels), \(t.pan), \(t.sendLevels))") }
        } else { f.append("the snapshot's track went missing") }
        if s.track(late.id)?.faderDecibels != -9 { f.append("a channel added since keeps its mix") }
        if s.mixGroups[0].vcaDecibels != -3 { f.append("a snapshot puts the VCA back") }

        // Saving: groups and snapshots save and load; a group from an older form opens with defaults.
        if let d = try? JSONEncoder().encode(sg), let back = try? JSONDecoder().decode(MixGroup.self, from: d) {
            if back != sg { f.append("a group must save and load") }
        } else { f.append("a group must encode") }
        if let d = try? JSONEncoder().encode(snap), let back = try? JSONDecoder().decode(MixSnapshot.self, from: d) {
            if back != snap { f.append("a snapshot must save and load") }
        } else { f.append("a snapshot must encode") }
        let bare = #"{"name":"Old","members":[]}"#
        if let g = try? JSONDecoder().decode(MixGroup.self, from: Data(bare.utf8)) {
            if !g.linksVolume || g.linksPan || g.vca || g.vcaDecibels != 0 { f.append("a bare group opens with the defaults") }
        } else { f.append("a bare group must open") }

        if MixGroups.freshName("Group", taken: ["Group 1", "group 2"]) != "Group 3" { f.append("new names never repeat") }
        return f
    }
}
