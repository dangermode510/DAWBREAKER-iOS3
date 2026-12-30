// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track stack patches ("save a track stack as a patch")
//
// Track stack patches (2026-11-05). A Folder Stack or a
// Summing Stack saves as ONE patch (`<name>.dbstack` in the Patches folder) and loads back from
// the Library as a whole new stack:
//
//   main + subtracks  every track in the stack (stacks inside it too), in order, with its kind,
//                     name, colour, icon, lane height and collapsed state
//   instruments       each subtrack's instrument with its state (stock state / AUv3 fullState)
//   MIDI FX           the green slots, with their settings
//   Audio FX          both zones: Quick Track Audio FX and the Efx Rack (500-series), bypass,
//                     dry / wet, A/B banks, module presets, plug-in state
//   console           DESK settings, input trim, fader, pan, pan mode / spread, mute, so the
//                     stack's balance comes back as it was saved
//   sends             levels, pre / post and the Send slots; every aux the stack sends to is
//                     saved with it (name, colour, its own plug-ins and console)
//   routing           outputs inside the stack (a subtrack playing into a Summing main of the
//                     same stack) and outputs to a saved aux keep pointing at the new copies
//
// Not in a patch (they belong to the song): regions, automation, freeze renders,
// record arm, solo, the test signal. An output to a channel outside the stack goes back to its
// default (the stack main / Stereo Out).
//
// Loading: the stack lands below the selected track (beside it, inside the same stack), every
// track and plug-in gets fresh IDs, and the auxes are matched: an aux in the song with the same
// name and the same plug-ins is reused, otherwise the saved aux is added (up to eight auxes;
// a send past that is dropped and the flash says so). One undo step.

/// An aux the stack sends to, kept with the patch.
struct StackPatchAux: Codable, Equatable {
    /// The aux's position (Bus n − 1) in the song it was saved from: what the saved sends point at.
    var index: Int
    var channel: Track
}

struct TrackStackPatch: Codable, Equatable {
    var formatVersion: Int = 1
    var name: String
    var kind: TrackStackKind
    /// The main first, then everything inside it, in track order. `stackParentID`s point inside
    /// this list; the main's is nil.
    var tracks: [Track]
    var auxes: [StackPatchAux] = []

    var main: Track? { tracks.first }
    var subtrackCount: Int { max(0, tracks.count - 1) }

    /// "Summing Stack · 4 subtracks · 3 instruments · 2 auxes"
    var summary: String {
        var parts = [kind.title, "\(subtrackCount) subtrack\(subtrackCount == 1 ? "" : "s")"]
        let instruments = tracks.filter { $0.instrument != nil }.count
        let fx = tracks.reduce(0) { $0 + $1.rack.loaded.count + $1.midiRack.loadedCount }
        if instruments > 0 { parts.append("\(instruments) instrument\(instruments == 1 ? "" : "s")") }
        if fx > 0 { parts.append("\(fx) FX") }
        if !auxes.isEmpty { parts.append("\(auxes.count) aux\(auxes.count == 1 ? "" : "es")") }
        return parts.joined(separator: " · ")
    }

    /// What the song keeps: a track in a patch carries no regions, automation, freeze, arm, solo
    /// or test signal.
    static func patchable(_ source: Track) -> Track {
        var t = source
        t.regions = []
        t.automation = []
        t.frozenClipID = nil
        t.recordArmed = false
        t.solo = false
        t.testSignal = nil
        return t
    }

    /// The patch of the stack whose main is `mainID` in `project`, or nil when it isn't a main.
    /// Pass a project with live plug-in states (`Session.projectWithLiveStates()`).
    init?(name: String, mainID: UUID, in project: Project) {
        guard let main = project.tracks.first(where: { $0.id == mainID }), let kind = main.stackKind else { return nil }
        self.name = name
        self.kind = kind
        let ids = [mainID] + project.stackDescendantIDs(of: mainID)
        var saved = ids.compactMap { id in project.tracks.first { $0.id == id } }.map(TrackStackPatch.patchable)
        saved[0].stackParentID = nil
        let inside = Set(ids)
        // Auxes the stack uses: sends with a level or a Send slot, and outputs to an aux.
        var used: Set<Int> = []
        for t in saved {
            for (i, level) in t.sendLevels.enumerated() where level > 0 { used.insert(i) }
            for i in t.sendSlots { used.insert(i) }
            if case .bus(let id) = t.output, let i = project.buses.firstIndex(where: { $0.id == id }) { used.insert(i) }
        }
        auxes = used.sorted().filter { project.buses.indices.contains($0) }.map { i in
            var aux = TrackStackPatch.patchable(project.buses[i])
            // An aux's own sends and output belong to the song it came from.
            aux.sendLevels = aux.sendLevels.map { _ in 0 }
            aux.sendModes = []
            aux.sendSlots = []
            aux.output = .automatic
            return StackPatchAux(index: i, channel: aux)
        }
        let auxIDs = Set(auxes.map(\.channel.id))
        // Outputs and sidechains that leave the stack (and aren't a saved aux) go back to default.
        for k in saved.indices {
            if case .bus(let id) = saved[k].output, !inside.contains(id), !auxIDs.contains(id) { saved[k].output = .automatic }
            if let sc = saved[k].instrument?.sidechainSource, !inside.contains(sc) { saved[k].instrument?.sidechainSource = nil }
            for s in saved[k].rack.slots.indices {
                if let sc = saved[k].rack.slots[s]?.sidechainSource, !inside.contains(sc) { saved[k].rack.slots[s]?.sidechainSource = nil }
            }
        }
        tracks = saved
    }

    // MARK: Loading

    /// The tracks and auxes to put in `project`: fresh IDs everywhere, sends remapped onto the
    /// song's auxes. `parentID` is the stack the new main goes in (nil = top level).
    /// `newAuxes` go at the end of `project.buses`; `droppedSends` counts sends with no room.
    func instantiate(in project: Project, parentID: UUID?) -> (tracks: [Track], newAuxes: [Track], droppedSends: Int) {
        // 1. Auxes: reuse a matching one, else add the saved one (no limit).
        var busMap: [Int: Int] = [:]          // saved index → index in the song
        var busIDMap: [UUID: UUID] = [:]      // saved aux id → aux id in the song
        var newAuxes: [Track] = []
        var busCount = project.buses.count
        for aux in auxes {
            if let i = project.buses.firstIndex(where: { TrackStackPatch.sameAux($0, aux.channel) }) {
                busMap[aux.index] = i
                busIDMap[aux.channel.id] = project.buses[i].id
            } else {
                var c = TrackStackPatch.freshInstances(aux.channel)
                c.id = UUID()
                busMap[aux.index] = busCount
                busIDMap[aux.channel.id] = c.id
                newAuxes.append(c)
                busCount += 1
            }
        }
        // 2. Tracks: new IDs, parents inside the stack, plug-ins with their own instances.
        var idMap: [UUID: UUID] = [:]
        for t in tracks { idMap[t.id] = UUID() }
        var dropped = 0
        let out: [Track] = tracks.enumerated().map { k, source in
            var t = TrackStackPatch.freshInstances(source)
            t.id = idMap[source.id] ?? UUID()
            t.stackParentID = k == 0 ? parentID : source.stackParentID.flatMap { idMap[$0] }
            if k == 0 { t.stackKind = kind }
            switch source.output {
            case .bus(let id):
                if let n = idMap[id] { t.output = .bus(n) }
                else if let n = busIDMap[id] { t.output = .bus(n) }
                else { t.output = .automatic }
            default: break
            }
            if let sc = t.instrument?.sidechainSource { t.instrument?.sidechainSource = idMap[sc] }
            for s in t.rack.slots.indices {
                if let sc = t.rack.slots[s]?.sidechainSource { t.rack.slots[s]?.sidechainSource = idMap[sc] }
            }
            // Sends: saved bus index → the song's bus index.
            var levels = [Double](repeating: 0, count: max(busCount, 3))
            var modes = [SendMode](repeating: .postPan, count: busCount)
            for (i, level) in source.sendLevels.enumerated() where level > 0 {
                if let j = busMap[i] { levels[j] = level } else { dropped += 1 }
            }
            for (i, m) in source.sendModes.enumerated() where m != .postPan {
                if let j = busMap[i], j < modes.count { modes[j] = m }
            }
            var slots: [Int] = []
            for i in source.sendSlots {
                if let j = busMap[i] { if !slots.contains(j) { slots.append(j) } }
                else if !(source.sendLevels.indices.contains(i) && source.sendLevels[i] > 0) { dropped += 1 }
            }
            t.sendLevels = levels
            t.sendModes = modes
            t.sendSlots = slots
            return t
        }
        return (out, newAuxes, dropped)
    }

    /// Two auxes are "the same" when the name and the plug-ins (in their slots) match.
    static func sameAux(_ a: Track, _ b: Track) -> Bool {
        a.name.caseInsensitiveCompare(b.name) == .orderedSame
            && a.rack.slots.map { $0?.source } == b.rack.slots.map { $0?.source }
    }

    /// The track with a new instance ID for its instrument and every plug-in, so a loaded stack
    /// never shares state with the stack it was saved from (or a second copy of itself).
    static func freshInstances(_ source: Track) -> Track {
        var t = source
        if t.instrument != nil { t.instrument?.instanceID = UUID() }
        for k in t.rack.slots.indices where t.rack.slots[k] != nil { t.rack.slots[k]?.instanceID = UUID() }
        t.midiRack.renewInstances()
        return t
    }
}

extension Session {

    // MARK: Save

    /// Save Patch on a stack's main: the whole stack as one patch.
    func saveStackPatch(_ mainID: UUID, name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let patch = TrackStackPatch(name: n, mainID: mainID, in: projectWithLiveStates()) else { return }
        do {
            try store.saveStackPatch(patch)
            patchListVersion += 1
            flash("SAVED TRACK STACK PATCH \(n.uppercased()) · \(patch.tracks.count) TRACKS")
        } catch {
            flash("PATCH NOT SAVED: \(error.localizedDescription.uppercased())")
        }
    }

    /// Save Patch from a mixer strip or a single track: a stack main saves its whole stack,
    /// any other channel its channel strip.
    func savePatch(_ channelID: UUID, name: String) {
        if project.track(channelID)?.isStackMain == true, project.tracks.contains(where: { $0.id == channelID }) {
            saveStackPatch(channelID, name: name)
        } else {
            saveChannelPatch(channelID, name: name)
        }
    }

    var savedStackPatches: [TrackStackPatch] { _ = patchListVersion; return store.listStackPatches() }

    func deleteStackPatch(_ patch: TrackStackPatch) {
        store.deleteStackPatch(named: patch.name)
        patchListVersion += 1
        flash("DELETED TRACK STACK PATCH \(patch.name.uppercased())")
    }

    // MARK: Load

    /// Library › Your Track Stack Patches › tap (or a mixer strip's Load Patch › Track Stacks):
    /// the stack goes in below `track` (default: the selected track), in the same stack as it,
    /// or at the bottom, with its auxes. One undo step. Returns the new main.
    @discardableResult
    func loadStackPatch(_ patch: TrackStackPatch, below track: UUID? = nil) -> UUID? {
        guard !patch.tracks.isEmpty else { return nil }
        let picked = track ?? selectedTrackList.last
        let anchor = picked.flatMap { id in project.tracks.contains { $0.id == id } ? id : nil }
        let parent = anchor.flatMap { project.track($0)?.stackParentID }
        let made = patch.instantiate(in: project, parentID: parent)
        let block = made.tracks
        let auxes = made.newAuxes
        let below = anchor.map { project.withStackContents([$0]) }?.last
        edit("Load track stack \(patch.name)") { p in
            p.buses.append(contentsOf: auxes)
            let at = below.flatMap { id in p.tracks.firstIndex { $0.id == id } }.map { $0 + 1 } ?? p.tracks.count
            p.tracks.insert(contentsOf: block, at: min(at, p.tracks.count))
            p.normalizeStacks()
        }
        guard let mainID = block.first?.id else { return nil }
        selectedTrackIDs = []
        select(mainID)
        trackSelectionAnchor = mainID
        var note = "LOADED \(patch.name.uppercased()) · \(block.count) TRACKS"
        if !auxes.isEmpty { note += " · \(auxes.count) AUX\(auxes.count == 1 ? "" : "ES") ADDED" }
        if made.droppedSends > 0 { note += " · \(made.droppedSends) SEND\(made.droppedSends == 1 ? "" : "S") DROPPED (EIGHT AUXES MAX)" }
        flash(note)
        return mainID
    }
}
