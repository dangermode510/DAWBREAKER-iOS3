// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: several tracks at once, and track stacks
//
// On a throw-away session: Shift-tap ranges and Shift-tap removal on track headers, the
// multi-track menu (colour, rename, duplicate, delete), Create Folder / Summing Stack, the
// engine's routing table and mute / solo through a stack, collapse, Flatten Stack, Delete
// Unused Tracks with stacks, and a Folder Stack refusing plug-ins.

@MainActor extension SelfTest {
    static func trackStackRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-TS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))

        var tracks: [Track] = []
        for i in 1...5 {
            var t = Track(name: "T\(i)", kind: i % 2 == 0 ? .audio : .midi)
            t.regions = i == 5 ? [] : [Region(kind: t.kind == .midi ? .midi : .audio, name: "R\(i)", startBeats: 0, lengthBeats: 4)]
            tracks.append(t)
        }
        s.edit("TS tracks") { $0.tracks.append(contentsOf: tracks) }
        let ids = tracks.map(\.id)

        // Shift-tap on the headers: a range, then one taken out.
        s.shiftHeld = false
        s.tapTrackHeader(ids[0])
        s.shiftHeld = true
        s.tapTrackHeader(ids[3])
        check(s.selectedTrackIDs == Set(ids[0...3]), "R TRACKS: Track 1 then Shift-tap Track 4 must select tracks 1 to 4")
        s.tapTrackHeader(ids[2])
        check(s.selectedTrackIDs == Set([ids[0], ids[1], ids[3]]), "R TRACKS: Shift-tap on a selected track must take just that one out")
        check(s.menuTracks(for: ids[1]) == [ids[0], ids[1], ids[3]], "R TRACKS: the track menu must act on every selected track, in order")
        check(s.menuTracks(for: ids[4]) == [ids[4]], "R TRACKS: the menu of an unselected track acts on that track only")
        s.shiftHeld = false
        s.tapTrackHeader(ids[4])
        check(s.selectedTrackIDs.isEmpty && s.selectedChannelID == ids[4], "R TRACKS: a plain tap must select one track")

        // Multi-track menu: colour and rename in one undo step each.
        s.setTracksColor([ids[0], ids[1]], .red)
        check(s.project.track(ids[0])?.color == .red && s.project.track(ids[1])?.color == .red, "R TRACKS: Color must change every selected track")
        s.renameTracks([ids[0], ids[1]], "drums")
        check(s.project.track(ids[0])?.name == "DRUMS 1" && s.project.track(ids[1])?.name == "DRUMS 2", "R TRACKS: renaming several tracks must number them")
        s.undo()
        check(s.project.track(ids[0])?.name == "T1", "R TRACKS: renaming several tracks must be one undo step")

        // Summing stack from tracks 2 and 3.
        s.createTrackStack(.summing, from: [ids[1], ids[2]])
        guard let sum = s.project.tracks.first(where: { $0.stackKind == .summing }) else { check(false, "R STACKS: Create Summing Stack must add a main track"); return }
        let order = s.project.tracks.map(\.id)
        check(order == [ids[0], sum.id, ids[1], ids[2], ids[3], ids[4]], "R STACKS: the main must sit where the first track was, its subtracks right below it")
        check(sum.kind == .bus && sum.canHostPlugins, "R STACKS: a Summing Stack's main is an aux that hosts plug-ins")
        check(s.project.track(ids[1])?.stackParentID == sum.id && s.project.track(ids[2])?.stackParentID == sum.id, "R STACKS: the subtracks must point at their main")
        let r = s.project.stackRouting()
        check(r.targets[2] == 1 && r.targets[3] == 1 && r.targets[0] == -1 && r.targets[1] == -1, "R STACKS: subtracks must play into the main, the main into the Stereo Out")
        check(r.mains[1] && !r.mains[2] && (r.order.firstIndex(of: 2) ?? 9) < (r.order.firstIndex(of: 1) ?? 0), "R STACKS: subtracks must render before their main")
        check(Set(r.order) == Set(0..<6), "R STACKS: every track must render exactly once")

        // Mute / solo through the stack.
        s.setMute(sum.id, true)
        check(s.project.track(ids[1]).map { s.project.stackMuteSolo($0).mute } == true, "R STACKS: muting the main must mute its subtracks")
        s.setMute(sum.id, false)
        s.setSolo(ids[2], true)
        check(s.project.soloedChannels() == [ids[2], sum.id], "R STACKS: soloing a subtrack must keep its main sounding, and only that")
        s.setSolo(ids[2], false)
        s.setSolo(sum.id, true)
        check(s.project.track(ids[1]).map { s.project.stackMuteSolo($0).solo } == true, "R STACKS: soloing the main must solo its subtracks")
        s.setSolo(sum.id, false)

        // Collapse hides the subtracks from the Tracks area (and the region row maths).
        s.toggleStackCollapsed(sum.id)
        check(s.project.arrangeTracks.map(\.id) == [ids[0], sum.id, ids[3], ids[4]], "R STACKS: a collapsed stack must hide its subtracks")
        s.toggleStackCollapsed(sum.id)
        check(s.project.arrangeTracks.count == 6, "R STACKS: expanding must show them again")

        // The mixer shows the stack as a folder (Model/MixerFolders.swift): the same open / closed
        // state as the Tracks area, and a hold-and-drag only counts the strips on show.
        s.toggleStackCollapsed(sum.id)
        check(s.project.mixerTracks.map(\.id) == [ids[0], sum.id, ids[3], ids[4]]
              && s.mixerReorderRows(stripLength: 100).map(\.id) == [ids[0], sum.id, ids[3], ids[4]],
              "R MIXER FOLDERS: a closed folder must hide its subtracks' strips in the mixer and its drags")
        check(s.history.undoLabel == "Collapse stack", "R MIXER FOLDERS: closing a folder is one undo step")
        let mixerBands = MixerFolders.bands(s.project.mixerFolderRows)
        check(mixerBands[sum.id] == [MixerFolderBand(main: sum.id, starts: true, ends: true)] && mixerBands[ids[0]] == [],
              "R MIXER FOLDERS: a closed folder's main carries its whole band")
        s.toggleStackCollapsed(sum.id)
        check(s.project.mixerTracks.count == 6 && MixerFolders.bands(s.project.mixerFolderRows)[ids[2]] == [MixerFolderBand(main: sum.id, starts: false, ends: true)],
              "R MIXER FOLDERS: opening the folder must bring its strips back, the band ending at the last one")

        // A new channel's built-in console starts powered off (the strip's power key turns it on);
        // the master, which has no power key, does not.
        check(ChannelConsole.isOff(s.project.track(ids[1])?.console ?? [:]) && ChannelConsole.isOff(sum.console)
              && !ChannelConsole.isOff(s.project.master.console),
              "R CONSOLE POWER: new tracks and stack mains must start with the console off, the master untouched")

        // A folder stack holding the summing stack (stacks can hold stacks).
        s.createTrackStack(.folder, from: [ids[0], sum.id])
        guard let sub = s.project.tracks.first(where: { $0.stackKind == .folder }) else { check(false, "R STACKS: Create Folder Stack must add a main track"); return }
        check(s.project.tracks.map(\.id) == [sub.id, ids[0], sum.id, ids[1], ids[2], ids[3], ids[4]], "R STACKS: a picked stack must come along whole")
        check(s.project.stackDepth(of: ids[1]) == 2, "R STACKS: a subtrack of a stack inside a stack has depth 2")
        let r2 = s.project.stackRouting()
        check((r2.order.firstIndex(of: 2) ?? 9) < (r2.order.firstIndex(of: 0) ?? 0), "R STACKS: an inner main must render before the outer one")
        check(!sub.canHostPlugins, "R STACKS: a Folder Stack's main hosts no plug-ins")
        _ = s.loadEffect(.internalModule(typeID: "danger.trim"), channelID: sub.id, into: nil)
        check(s.project.track(sub.id)?.rack.loaded.isEmpty == true, "R STACKS: a plug-in must not load on a Folder Stack's main")
        s.setSend(sub.id, index: 0, level: 0.8)
        check((s.project.track(sub.id)?.sendLevels.first ?? 0) == 0, "R STACKS: a Folder Stack's main has no sends")

        // Duplicate a stack: it comes with its subtracks, wired to the copy.
        s.duplicateTracks([sum.id], withContent: true)
        let copies = s.project.tracks.filter { $0.stackKind == .summing }
        check(copies.count == 2, "R STACKS: duplicating a stack's main must copy the stack")
        if let copy = copies.first(where: { $0.id != sum.id }) {
            check(s.project.stackDescendantIDs(of: copy.id).count == 2, "R STACKS: the copied stack must hold copies of the subtracks")
        }
        s.undo()

        // Delete Unused Tracks keeps stacks with music in them.
        s.deleteUnusedTracks()
        check(s.project.track(ids[4]) == nil && s.project.track(sum.id) != nil && s.project.track(sub.id) != nil,
              "R STACKS: Delete Unused Tracks must remove empty tracks and keep stacks with regions")
        s.undo()

        // Flatten: the subtracks go to the stack above, the main goes.
        s.flattenStack(sum.id)
        check(s.project.track(sum.id) == nil && s.project.track(ids[1])?.stackParentID == sub.id, "R STACKS: Flatten Stack must hand the subtracks to the stack above")
        s.undo()

        // Delete a main: the whole stack goes, one undo step.
        s.deleteTracks([sum.id])
        check(s.project.track(ids[1]) == nil && s.project.track(ids[2]) == nil, "R STACKS: deleting a main must delete its subtracks")
        s.undo()
        check(s.project.track(ids[1])?.stackParentID == sum.id, "R STACKS: undo must bring the stack back whole")

        // A broken stack heals: a subtrack whose main is gone leaves the stack.
        var p = s.project
        p.tracks.removeAll { $0.id == sum.id }
        p.normalizeStacks()
        check(p.tracks.allSatisfy { t in t.stackParentID == nil || p.tracks.contains(where: { m in m.id == t.stackParentID && m.isStackMain }) },
              "R STACKS: a subtrack must never point at a missing main")

        // The engine's table falls back to plain routing when it doesn't match the tracks.
        let e = ChannelEntry(node: ChannelNode(id: UUID(), kind: .audio, maximumFrames: 64), slots: [], midiStages: [], instrument: nil, stockInstrument: nil,
                             inputMonitor: false, automation: nil, player: nil, plan: nil, preview: nil, regions: [])
        let snap = GraphSnapshot(generation: 0, tracks: [e], buses: [], master: e, maximumFrames: 64, trackTargets: [5], renderOrder: [0], stackMains: [false])
        check(snap.trackTargets == [-1] && snap.renderOrder == [0], "R STACKS: a bad routing table must never reach the audio thread")
    }
}
