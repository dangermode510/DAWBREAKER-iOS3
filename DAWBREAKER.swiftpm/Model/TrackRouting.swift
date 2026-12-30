// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track routing (channel strip Options menu)
//
// The sliders button at the top of the Fader window opens the selected track's routing
// (UI/TrackRoutingMenu.swift). Everything it sets lives on the track and goes through the
// session's edit funnel, so it is undoable and saved with the song:
//
//   Output      where the channel plays to:
//                 .automatic  the Stereo Output, or a subtrack's Summing Stack main (default)
//                 .stereo     the Stereo Output, chosen by hand (a summing subtrack leaves the sum)
//                 .bus(id)    a bus: an aux return (`Project.buses`) or a Summing Stack main
//                 .none       Remove Output Assignment: the channel plays nowhere (its sends
//                             still feed their auxes)
//   Bus n       Bus 1 … are the aux returns in order (the same numbers the Sends menu shows),
//               then the Summing Stack mains in track order. A free bus number makes a new aux.
//   Pan Options Balance (the original pan law) or Stereo Pan (position + spread of a stereo
//               signal; the Fader window shows a SPREAD knob).
//   Sub Master  the Folder Stack whose main (Sub 1, Sub 2 …) the track plays through.
//
// The engine reads `Project.signalRouting()`: one table over tracks and auxes together, with a
// render order where everything plays before what it feeds. Assignments that would make a
// loop (an aux feeding a sum that sends back into the aux) fall back to the default route.

enum TrackOutput: Codable, Equatable, Hashable {
    case automatic
    case stereo
    case bus(UUID)
    case none
}

enum PanMode: String, Codable, CaseIterable {
    case stereoPan, balance
    var title: String { self == .stereoPan ? "Stereo Pan" : "Balance" }
}

/// Where a channel's output really goes, after the rules above.
enum OutputDestination: Equatable {
    case stereo
    case channel(UUID)
    case none
}

/// One row of the Bus list.
struct RoutingBus: Equatable, Identifiable {
    let number: Int
    /// The aux or Summing Stack main the bus feeds.
    let channelID: UUID
    let name: String
    let isAux: Bool
    var id: UUID { channelID }
}

/// One row of the Sub Master Fader list.
struct SubMasterFader: Equatable, Identifiable {
    let number: Int
    let channelID: UUID
    let name: String
    var id: UUID { channelID }
}

extension Project {

    // MARK: The bus list

    /// Bus 1 … : aux returns first (their send numbers), then Summing Stack mains in track order.
    var routingBuses: [RoutingBus] {
        var out: [RoutingBus] = []
        for (i, b) in buses.enumerated() { out.append(RoutingBus(number: i + 1, channelID: b.id, name: b.name, isAux: true)) }
        for t in tracks where t.stackKind == .summing {
            out.append(RoutingBus(number: out.count + 1, channelID: t.id, name: t.name, isAux: false))
        }
        return out
    }

    /// The buses a channel may play into: never itself, never something that already plays
    /// (directly or further down) into it, and never one of its own stack's subtracks.
    func availableBuses(for id: UUID) -> [RoutingBus] {
        guard id != master.id else { return [] }
        return routingBuses.filter { $0.channelID != id && !reaches(from: $0.channelID, to: id) && !stackDescendantIDs(of: id).contains($0.channelID) }
    }

    /// Folder Stack mains, numbered Sub 1 … in track order.
    var subMasterFaders: [SubMasterFader] {
        tracks.filter { $0.stackKind == .folder }.enumerated().map { SubMasterFader(number: $0.offset + 1, channelID: $0.element.id, name: $0.element.name) }
    }

    /// The sub master faders a track may join (not itself, not a folder inside it).
    func availableSubMasters(for id: UUID) -> [SubMasterFader] {
        guard tracks.contains(where: { $0.id == id }) else { return [] }
        let inside = Set(stackDescendantIDs(of: id))
        return subMasterFaders.filter { $0.channelID != id && !inside.contains($0.channelID) }
    }

    /// The track's sub master fader: its stack main when that is a Folder Stack.
    func subMaster(of id: UUID) -> UUID? {
        guard let p = tracks.first(where: { $0.id == id })?.stackParentID,
              tracks.first(where: { $0.id == p })?.stackKind == .folder else { return nil }
        return p
    }

    // MARK: Resolving a channel's output

    /// A valid bus target: an aux return or a Summing Stack main.
    func isBusTarget(_ id: UUID) -> Bool {
        buses.contains { $0.id == id } || tracks.contains { $0.id == id && $0.stackKind == .summing }
    }

    /// Where the channel plays when nothing has been picked (or the pick is gone): its stack
    /// main, else the Stereo Output. `skipSums` = Stereo Output picked by hand: summing mains
    /// above are passed over, but a Folder Stack (the sub master fader) still carries it.
    private func defaultDestination(of t: Track, skipSums: Bool) -> OutputDestination {
        guard tracks.contains(where: { $0.id == t.id }) else { return .stereo }
        for p in stackAncestorIDs(of: t.id) {
            guard let main = tracks.first(where: { $0.id == p }) else { break }
            if !skipSums || main.stackKind == .folder { return .channel(p) }
        }
        return .stereo
    }

    /// The channel's output as the user set it, without loop checks.
    func requestedDestination(of id: UUID) -> OutputDestination {
        guard id != master.id, let t = track(id) else { return .stereo }
        switch t.output {
        case .none: return .none
        case .stereo: return defaultDestination(of: t, skipSums: true)
        case .automatic: return defaultDestination(of: t, skipSums: false)
        case .bus(let b):
            if b != id, isBusTarget(b) { return .channel(b) }
            return defaultDestination(of: t, skipSums: false)
        }
    }

    /// The output the engine uses (loops broken). See `signalRouting`.
    func outputDestination(of id: UUID) -> OutputDestination {
        let r = resolvedRouting()
        return r.destinations[id] ?? .stereo
    }

    /// True when signal from `from` arrives at `to` (through outputs and sends).
    func reaches(from: UUID, to: UUID) -> Bool {
        let edges = resolvedRouting().edges
        var seen: Set<UUID> = []
        var stack = [from]
        while let n = stack.popLast() {
            if n == to { return true }
            guard seen.insert(n).inserted else { continue }
            stack.append(contentsOf: edges[n] ?? [])
        }
        return false
    }

    /// Outputs and sends with loops removed: each channel in strip order adds its edges, and
    /// an edge that would close a loop is replaced by the default route (or dropped, for a send).
    func resolvedRouting() -> (destinations: [UUID: OutputDestination], edges: [UUID: [UUID]], droppedSends: Set<String>) {
        var edges: [UUID: [UUID]] = [:]
        var dest: [UUID: OutputDestination] = [:]
        var dropped: Set<String> = []
        func path(_ a: UUID, _ b: UUID) -> Bool {
            var seen: Set<UUID> = []
            var stack = [a]
            while let n = stack.popLast() {
                if n == b { return true }
                guard seen.insert(n).inserted else { continue }
                stack.append(contentsOf: edges[n] ?? [])
            }
            return false
        }
        let channels = tracks + buses
        // Sends first (a track or an aux → aux k; they always win), then every channel's output
        // in strip order. An aux never sends to itself.
        for t in channels {
            for k in buses.indices where (t.sendLevels.indices.contains(k) && t.sendLevels[k] > 0) || t.sendSlots.contains(k) {
                let b = buses[k].id
                if path(b, t.id) { dropped.insert("\(t.id.uuidString)#\(k)"); continue }
                edges[t.id, default: []].append(b)
            }
        }
        for c in channels {
            var d = requestedDestination(of: c.id)
            if case .channel(let x) = d, path(x, c.id) {
                d = defaultDestination(of: c, skipSums: false)
                if case .channel(let y) = d, path(y, c.id) { d = .stereo }
            }
            dest[c.id] = d
            if case .channel(let x) = d { edges[c.id, default: []].append(x) }
        }
        return (dest, edges, dropped)
    }

    /// True when a send from `channelID` to aux `bus` would play back into the channel (the aux is
    /// the channel itself, or already reaches it through outputs and sends).
    func sendLoops(from channelID: UUID, toBus bus: Int) -> Bool {
        guard buses.indices.contains(bus) else { return false }
        let b = buses[bus].id
        return b == channelID || reaches(from: b, to: channelID)
    }

    /// The solo: the channels that keep sounding while something is soloed. Every soloed
    /// channel (a soloed stack main solos what is inside it, `stackMuteSolo`), everything it plays
    /// into through its output and sends (its stack mains, the auxes it feeds, on to the master),
    /// and everything routed into it through an output (soloing an aux or a Summing Stack brings
    /// the channels playing into it). Solo Safe channels, and what they play into, keep sounding
    /// too. Empty when nothing is soloed.
    func soloedChannels() -> Set<UUID> {
        let channels = tracks + buses
        let picked = channels.filter { stackMuteSolo($0).solo }.map(\.id)
        guard !picked.isEmpty else { return [] }
        let r = resolvedRouting()
        var feeders: [UUID: [UUID]] = [:]
        for (id, d) in r.destinations { if case .channel(let x) = d { feeders[x, default: []].append(id) } }
        var on = Set(picked)
        func spread(_ next: [UUID: [UUID]], from start: [UUID]) {
            var stack = start
            while let c = stack.popLast() { for x in next[c] ?? [] where on.insert(x).inserted { stack.append(x) } }
        }
        spread(r.edges, from: picked)
        spread(feeders, from: picked)
        // Solo Safe: the channel sounds, and so does where it plays (its aux, its stack main), so
        // it is heard. What feeds it is not pulled in: that is still silenced by the solo.
        let safe = channels.filter { $0.soloSafe && !on.contains($0.id) }.map(\.id)
        on.formUnion(safe)
        spread(r.edges, from: safe)
        return on
    }

    /// Exclusive Solo (⌥ press on S): `id` becomes the only soloed channel. Pressed on the only
    /// soloed channel, it clears that solo instead. Returns whether `id` ends up soloed.
    @discardableResult
    mutating func exclusiveSolo(_ id: UUID) -> Bool {
        let alone = allChannels.contains { $0.id == id && $0.solo } && !allChannels.contains { $0.solo && $0.id != id }
        for c in allChannels where c.solo != (!alone && c.id == id) {
            update(c.id) { $0.solo = !alone && $0.id == id }
        }
        return !alone
    }

    /// Channels silenced only because something else is soloed: not muted themselves, not on a
    /// soloed path, not Solo Safe. Their mute keys flash (implicit mute). Empty when nothing is
    /// soloed. The master is never in it.
    func implicitlyMutedChannels() -> Set<UUID> {
        let on = soloedChannels()
        guard !on.isEmpty else { return [] }
        return Set((tracks + buses).filter { !on.contains($0.id) && !stackMuteSolo($0).mute }.map(\.id))
    }

    /// For the engine, over tracks then auxes (index i < tracks.count is a track, else aux
    /// i − tracks.count): where each output goes (a channel index, −1 the Stereo Output,
    /// −2 nowhere), the render order (everything before what it feeds), and which tracks are
    /// stack mains (no source of their own).
    func signalRouting() -> (targets: [Int], order: [Int], mains: [Bool]) {
        let channels = tracks + buses
        var index: [UUID: Int] = [:]
        for (i, c) in channels.enumerated() { index[c.id] = i }
        let r = resolvedRouting()
        let targets = channels.map { c -> Int in
            switch r.destinations[c.id] ?? .stereo {
            case .stereo: return -1
            case .none: return -2
            case .channel(let d): return index[d] ?? -1
            }
        }
        let mains = channels.enumerated().map { $0.offset < tracks.count && $0.element.isStackMain }
        // Depth-first: a channel is placed after everything that feeds it.
        var feeders: [Int: [Int]] = [:]
        for (i, c) in channels.enumerated() {
            for d in r.edges[c.id] ?? [] { if let j = index[d] { feeders[j, default: []].append(i) } }
        }
        var order: [Int] = []
        var state = [UInt8](repeating: 0, count: channels.count)   // 0 new, 1 visiting, 2 done
        func visit(_ i: Int) {
            guard state[i] == 0 else { return }
            state[i] = 1
            for f in feeders[i] ?? [] { visit(f) }
            state[i] = 2
            order.append(i)
        }
        for i in channels.indices { visit(i) }
        return (targets, order, mains)
    }

    /// Picks that point at something gone (a removed aux, a flattened sum) go back to the
    /// default route; a track that left its summing stack keeps a plain Stereo Output.
    mutating func normalizeOutputs() {
        // The valid targets are worked out first: reading `self` inside `fix` while
        // `tracks[i]` / `buses[i]` is being changed is an overlapping access (a compile error).
        // Fixing an output never changes which channels are targets (IDs and stack kinds only).
        let targets = Set(buses.map(\.id) + tracks.filter { $0.stackKind == .summing }.map(\.id))
        func fix(_ t: inout Track) {
            if case .bus(let b) = t.output, b == t.id || !targets.contains(b) { t.output = .automatic }
        }
        for i in tracks.indices { fix(&tracks[i]) }
        for i in buses.indices { fix(&buses[i]) }
        master.output = .automatic
        // Sidechain keys from a channel that is gone (or the slot's own channel) are dropped.
        let keySources = Set((tracks + buses).filter { $0.canHostPlugins }.map(\.id))
        func fixKeys(_ t: inout Track) {
            if let src = t.instrument?.sidechainSource, src == t.id || !keySources.contains(src) { t.instrument?.sidechainSource = nil }
            for s in t.rack.slots.indices {
                if let src = t.rack.slots[s]?.sidechainSource, src == t.id || !keySources.contains(src) { t.rack.slots[s]?.sidechainSource = nil }
            }
        }
        for i in tracks.indices { fixKeys(&tracks[i]) }
        for i in buses.indices { fixKeys(&buses[i]) }
        fixKeys(&master)
    }
}

extension Session {

    /// Output › Stereo Output.
    func setOutputStereo(_ channelID: UUID) {
        guard project.track(channelID) != nil else { return }
        edit("Output to Stereo Output") { $0.update(channelID) { $0.output = .stereo } }
        showReadout(channelID, "Output", "STEREO OUTPUT")
    }

    /// Bus › Bus n: the channel plays into that aux or Summing Stack main.
    func setOutputBus(_ channelID: UUID, to busChannelID: UUID) {
        guard let bus = project.routingBuses.first(where: { $0.channelID == busChannelID }) else { return }
        guard project.availableBuses(for: channelID).contains(where: { $0.channelID == busChannelID }) else {
            flash("BUS \(bus.number) WOULD FEED ITSELF"); return
        }
        edit("Output to Bus \(bus.number)") { $0.update(channelID) { $0.output = .bus(busChannelID) } }
        showReadout(channelID, "Output", "BUS \(bus.number) · \(bus.name)")
    }

    /// Bus › a free bus number: a new aux return on that bus, and the channel plays into it.
    func setOutputNewAux(_ channelID: UUID) {
        guard project.track(channelID) != nil, channelID != project.master.id else { return }
        let index = project.buses.count
        var aux = Track(name: "AUX \(index + 1)", kind: .bus)
        aux.color = TrackColor.allCases[(index + 4) % TrackColor.allCases.count]
        let auxID = aux.id
        edit("Output to new aux") { p in
            p.buses.append(aux)
            p.update(channelID) { $0.output = .bus(auxID) }
        }
        showReadout(channelID, "Output", "BUS \(index + 1) · \(aux.name)")
    }

    /// Remove Output Assignment: the channel plays nowhere.
    func removeOutputAssignment(_ channelID: UUID) {
        guard project.track(channelID) != nil, channelID != project.master.id else { return }
        edit("Remove output assignment") { $0.update(channelID) { $0.output = .none } }
        showReadout(channelID, "Output", "NO OUTPUT")
    }

    /// Pan Options › Stereo Pan / Balance.
    func setPanMode(_ channelID: UUID, _ mode: PanMode) {
        edit("Pan: \(mode.title)") { $0.update(channelID) { $0.panMode = mode } }
        showReadout(channelID, "Pan Options", mode.title.uppercased())
    }

    /// Stereo Pan's spread: 0 = both sides at the pan position (mono), 1 = full width.
    /// Live like the pan knob: wrap a drag in beginGesture / endGesture for one undo step.
    func setStereoWidth(_ channelID: UUID, _ width: Double) {
        let w = min(max(width, 0), 1)
        project.update(channelID) { $0.stereoWidth = w }
        live(channelID).stereoWidth = w
        showReadout(channelID, "Spread", "\(Int((w * 100).rounded()))%")
        if let node = engine.uiSnapshot?.channel(channelID), let t = project.track(channelID) {
            engine.post(.channelPanMode(node, stereo: t.panMode == .stereoPan, width: w))
        }
    }

    /// Sub Master Fader › No Sub Master Fader (nil) or Sub n: which Folder Stack the track
    /// plays through. Joining moves the track under that folder's main in the track list.
    func setSubMaster(_ trackID: UUID, to folderID: UUID?) {
        guard project.tracks.contains(where: { $0.id == trackID }) else { return }
        if let folderID {
            guard let sub = project.availableSubMasters(for: trackID).first(where: { $0.channelID == folderID }) else { return }
            edit("Sub Master Fader \(sub.number)") { p in
                p.update(trackID) { $0.stackParentID = folderID }
                p.normalizeStacks()
            }
            showReadout(trackID, "Sub Master", "SUB \(sub.number) · \(sub.name)")
        } else {
            guard let current = project.subMaster(of: trackID) else { return }
            let above = project.track(current)?.stackParentID
            edit("No Sub Master Fader") { p in
                p.update(trackID) { $0.stackParentID = above }
                // Out of the folder, it lands right after the folder's last subtrack.
                if let from = p.tracks.firstIndex(where: { $0.id == trackID }) {
                    let moved = p.tracks.remove(at: from)
                    let inside = Set(p.stackDescendantIDs(of: current))
                    let last = p.tracks.lastIndex(where: { inside.contains($0.id) || $0.id == current }) ?? (p.tracks.count - 1)
                    p.tracks.insert(moved, at: min(last + 1, p.tracks.count))
                }
                p.normalizeStacks()
            }
            showReadout(trackID, "Sub Master", "NONE")
        }
    }
}
