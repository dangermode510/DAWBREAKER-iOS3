// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track stacks (Logic's Folder Stack and Summing Stack)
//
//   A stack is a main track followed by its subtracks. The main is a `.bus` channel that sits
//   in `Project.tracks` (so it has a header, a lane, a mixer strip and automation); each
//   subtrack points at it with `stackParentID`. Stacks can hold stacks.
//
//   Folder Stack   organises tracks. The main has a fader, pan, mute and solo for the whole
//                  group, and nothing else: no plug-ins, no sends, no record button. Selecting
//                  it shows "Select a track which can host plug-ins." in the Plug-ins area.
//   Summing Stack  the subtracks' outputs are summed into the main, an aux that hosts
//                  plug-ins (Quick Track Audio FX and the Efx Rack), sends and automation, then
//                  goes to the Stereo Out. Its R arms every subtrack.
//
//   Both: the chevron on the main's header collapses / expands the subtracks; muting the main
//   mutes every subtrack; soloing the main solos them; soloing a subtrack keeps its main
//   sounding. The engine reads `Project.signalRouting()` (Model/TrackRouting.swift), `stackMuteSolo(_:)` and `soloedChannels()`.
//   Flatten Stack takes the subtracks out again and removes the main.

enum TrackStackKind: String, Codable, CaseIterable {
    case folder, summing
    var title: String { self == .folder ? "Folder Stack" : "Summing Stack" }
    /// New mains are named like Logic's: SUB 1 (folder), SUM 1 (summing).
    var namePrefix: String { self == .folder ? "SUB" : "SUM" }
}

extension Track {
    var isStackMain: Bool { stackKind != nil }
    /// Everything but a Folder Stack's main can host plug-ins (instrument, MIDI FX, Audio FX)
    /// and sends.
    var canHostPlugins: Bool { stackKind != .folder }
}

extension Project {
    /// The stack mains above a track, nearest first.
    func stackAncestorIDs(of id: UUID) -> [UUID] {
        var out: [UUID] = []
        var seen: Set<UUID> = [id]
        var current = tracks.first { $0.id == id }?.stackParentID
        while let p = current, !seen.contains(p), let t = tracks.first(where: { $0.id == p }) {
            out.append(p)
            seen.insert(p)
            current = t.stackParentID
        }
        return out
    }

    func stackDepth(of id: UUID) -> Int { stackAncestorIDs(of: id).count }

    /// Every track inside a stack (subtracks and their subtracks), in track order.
    func stackDescendantIDs(of id: UUID) -> [UUID] {
        tracks.filter { stackAncestorIDs(of: $0.id).contains(id) }.map(\.id)
    }

    /// `ids` plus everything inside any stack among them, in track order.
    func withStackContents(_ ids: [UUID]) -> [UUID] {
        let picked = Set(ids)
        return tracks.filter { t in picked.contains(t.id) || stackAncestorIDs(of: t.id).contains { picked.contains($0) } }.map(\.id)
    }

    /// The tracks the Tracks area shows, in order: a collapsed stack hides its subtracks.
    var arrangeTracks: [Track] {
        let collapsed = Set(tracks.filter { $0.isStackMain && $0.stackCollapsed }.map(\.id))
        guard !collapsed.isEmpty else { return tracks }
        return tracks.filter { t in !stackAncestorIDs(of: t.id).contains { collapsed.contains($0) } }
    }

    /// Keeps stacks valid after any change to the track list: a subtrack whose main is gone
    /// (or is not a main) leaves the stack, loops are broken, only `.bus` channels are mains,
    /// and every main is followed by its subtracks.
    mutating func normalizeStacks() {
        for i in tracks.indices where tracks[i].stackKind != nil && tracks[i].kind != .bus { tracks[i].stackKind = nil }
        // Only a Summing Stack's main runs a step sequencer (Model/Session+BeatSequencer.swift).
        for i in tracks.indices where tracks[i].sequencer != nil && tracks[i].stackKind != .summing { tracks[i].sequencer = nil }
        let mains = Set(tracks.filter { $0.isStackMain }.map(\.id))
        for i in tracks.indices {
            if let p = tracks[i].stackParentID, !mains.contains(p) || p == tracks[i].id { tracks[i].stackParentID = nil }
        }
        for i in tracks.indices {
            var seen: Set<UUID> = [tracks[i].id]
            var current = tracks[i].stackParentID
            while let p = current {
                if seen.contains(p) { tracks[i].stackParentID = nil; break }
                seen.insert(p)
                current = tracks.first { $0.id == p }?.stackParentID
            }
        }
        var children: [UUID: [Track]] = [:]
        var roots: [Track] = []
        for t in tracks {
            if let p = t.stackParentID { children[p, default: []].append(t) } else { roots.append(t) }
        }
        var ordered: [Track] = []
        func walk(_ t: Track) {
            ordered.append(t)
            for c in children[t.id] ?? [] { walk(c) }
        }
        for r in roots { walk(r) }
        if ordered.count == tracks.count { tracks = ordered }
        normalizeOutputs()
    }

    /// The tracks' part of `signalRouting()` (Model/TrackRouting.swift): where each track's
    /// output goes (the index of a track in `tracks`, −1 the Stereo Out, −2 nowhere, or
    /// −3 − k for aux k), the order to render them in (everything before what it feeds), and
    /// which tracks are mains (no source of their own: their input is the sum of their subtracks).
    func stackRouting() -> (targets: [Int], order: [Int], mains: [Bool]) {
        let r = signalRouting()
        let n = tracks.count
        let targets = r.targets.prefix(n).map { $0 >= n ? -3 - ($0 - n) : $0 }
        return (Array(targets), r.order.filter { $0 < n }, Array(r.mains.prefix(n)))
    }

    /// A channel's own mute and solo with its stacks': a muted main mutes everything inside it
    /// and a soloed main solos everything inside it. What else a solo keeps sounding (the mains
    /// and auxes a soloed track plays into) is `soloedChannels()` (Model/TrackRouting.swift).
    func stackMuteSolo(_ t: Track) -> (mute: Bool, solo: Bool) {
        guard tracks.contains(where: { $0.id == t.id }) else { return (t.mute, t.solo) }
        let above = stackAncestorIDs(of: t.id).compactMap { id in tracks.first { $0.id == id } }
        return (t.mute || above.contains { $0.mute }, t.solo || above.contains { $0.solo })
    }
}

extension Session {

    // MARK: Create / flatten

    /// Create Folder Stack / Create Summing Stack from the given tracks (a picked main brings
    /// its whole stack). The new main goes where the first one was, and the stack sits inside
    /// the stack the tracks shared, if they all shared one. One undo step.
    func createTrackStack(_ kind: TrackStackKind, from ids: [UUID]) {
        let picked = Set(ids)
        let members = project.tracks.filter { picked.contains($0.id) }
        guard let first = members.first else { flash("SELECT THE TRACKS TO STACK"); return }
        // The top tracks of the selection: the ones not already inside another picked stack.
        let tops = members.filter { t in !project.stackAncestorIDs(of: t.id).contains { picked.contains($0) } }
        let parents = Set(tops.map { $0.stackParentID })
        let shared: UUID? = parents.count == 1 ? (parents.first ?? nil) : nil
        let count = project.tracks.filter { $0.stackKind == kind }.count + 1
        var main = Track(name: "\(kind.namePrefix) \(count)", kind: .bus)
        main.stackKind = kind
        main.stackParentID = shared
        main.color = kind == .folder ? .violet : first.color
        main.laneHeight = first.laneHeight
        main.icon = kind == .folder ? "folder" : "sum"
        let mainID = main.id
        let topIDs = Set(tops.map(\.id))
        let newMain = main
        edit("Create \(kind.title)") { p in
            guard let at = p.tracks.firstIndex(where: { $0.id == first.id }) else { return }
            for i in p.tracks.indices where topIDs.contains(p.tracks[i].id) { p.tracks[i].stackParentID = mainID }
            p.tracks.insert(newMain, at: at)
            p.normalizeStacks()
        }
        select(mainID)
        trackSelectionAnchor = mainID
        flash("\(kind.title.uppercased()) \(newMain.name) · \(tops.count) TRACK\(tops.count == 1 ? "" : "S")")
    }

    /// Flatten Stack: the subtracks leave the stack (they go to the stack the main was in) and
    /// the main is removed. One undo step.
    func flattenStack(_ mainID: UUID) {
        guard let main = project.track(mainID), main.isStackMain else { return }
        edit("Flatten stack") { p in
            for i in p.tracks.indices where p.tracks[i].stackParentID == mainID { p.tracks[i].stackParentID = main.stackParentID }
            p.tracks.removeAll { $0.id == mainID }
            p.normalizeStacks()
        }
        if selectedChannelID == mainID { select(project.tracks.first?.id) }
        forgetRacks([mainID])
        flash("\(main.name) FLATTENED")
    }

    /// The chevron on a main's header: show or hide its subtracks.
    func toggleStackCollapsed(_ mainID: UUID) {
        guard let main = project.track(mainID), main.isStackMain else { return }
        let hide = !main.stackCollapsed
        edit(hide ? "Collapse stack" : "Expand stack") { $0.update(mainID) { $0.stackCollapsed = hide } }
        // Subtracks that are now hidden can't stay picked.
        if hide {
            let inside = Set(project.stackDescendantIDs(of: mainID))
            if !selectedTrackIDs.isDisjoint(with: inside) {
                let rest = selectedTrackIDs.subtracting(inside)
                selectedTrackIDs = rest.count > 1 ? rest : []
            }
            if let sel = selectedChannelID, inside.contains(sel) { select(mainID) }
            selectedRegionIDs.subtract(project.tracks.filter { inside.contains($0.id) }.flatMap { $0.regions.map(\.id) })
            if let r = selectedRegionID, project.tracks.contains(where: { inside.contains($0.id) && $0.region(r) != nil }) { selectedRegionID = nil }
        }
    }

    /// R on a Summing Stack's main: arm every audio subtrack (or disarm them all when they are
    /// all armed already).
    func toggleStackArm(_ mainID: UUID) {
        let inside = Set(project.stackDescendantIDs(of: mainID))
        let armable = project.tracks.filter { inside.contains($0.id) && ($0.kind == .audio || $0.kind == .midi) }
        guard !armable.isEmpty else { flash("NO TRACKS TO ARM IN THIS STACK"); return }
        let on = !armable.allSatisfy(\.recordArmed)
        let ids = Set(armable.map(\.id))
        edit(on ? "Arm stack" : "Disarm stack") { p in
            for i in p.tracks.indices where ids.contains(p.tracks[i].id) { p.tracks[i].recordArmed = on }
        }
        showReadout(mainID, "Record", on ? "ARMED" : "OFF")
    }

    /// Every subtrack of a main is armed (lights its R).
    func stackArmed(_ mainID: UUID) -> Bool {
        let inside = Set(project.stackDescendantIDs(of: mainID))
        let armable = project.tracks.filter { inside.contains($0.id) && ($0.kind == .audio || $0.kind == .midi) }
        return !armable.isEmpty && armable.allSatisfy(\.recordArmed)
    }

    /// A Folder Stack's main can't take plug-ins or sends: say so instead.
    func refusePlugins(on channelID: UUID) -> Bool {
        guard project.track(channelID)?.canHostPlugins == false else { return false }
        flash("SELECT A TRACK WHICH CAN HOST PLUG-INS")
        return true
    }

    /// MIDI FX go on software instrument tracks only (an audio track holds Audio FX only).
    func refuseMidiFX(on channelID: UUID) -> Bool {
        if refusePlugins(on: channelID) { return true }
        guard project.track(channelID)?.supportsInstrument == false else { return false }
        flash("MIDI FX GO ON SOFTWARE INSTRUMENT TRACKS")
        return true
    }
}
