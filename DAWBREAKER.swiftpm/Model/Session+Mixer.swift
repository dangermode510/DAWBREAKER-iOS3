// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the mixer's strips as values (rules in Model/MixerModel.swift)

extension Session {
    /// Which strips a mixer shows.
    enum MixerStrips {
        /// Tracks (closed folders hide their subtracks), then the aux returns.
        case all
        /// The mixer's tabs.
        case tracks, returns
    }

    /// The strips of one mixer, built from the project on each redraw of the mixer itself.
    /// The project is read once for every strip (`MixerStripLookup`): looking each strip's aux
    /// index and stack contents up track by track made a 200-track redraw quadratic.
    func mixerLayout(_ which: MixerStrips) -> MixerLayout {
        let p = project
        let rows = which == .returns ? [] : p.mixerFolderRows
        let lookup = MixerStripLookup(p)
        let tracks = which == .returns ? [] : p.mixerTracks(rows)
        let buses = which == .tracks ? [] : p.buses
        let strips = tracks.map { mixerStrip($0, lookup) } + buses.map { mixerStrip($0, lookup) }
        return MixerModel.layout(strips: strips, folderRows: rows)
    }

    /// Shows or folds the Console E / channel section on these strips, each strip on its own.
    /// Saved with the song; a view setting, so not an undo step. Only the strips whose fold
    /// changed redraw (their MixerStripState changed).
    func setConsoleOpen(_ open: Bool, tracks ids: [UUID]) {
        var p = project
        var changed = false
        for id in ids where p.track(id).map({ $0.consoleOpen != open }) ?? false {
            p.update(id) { $0.consoleOpen = open }
            changed = true
        }
        if changed { project = p; structureVersion += 1 }
    }

    /// One channel's strip state (a track, a return or the master).
    func mixerStrip(_ t: Track) -> MixerStripState { mixerStrip(t, MixerStripLookup(project)) }

    private func mixerStrip(_ t: Track, _ lookup: MixerStripLookup) -> MixerStripState {
        let p = project
        let busIndex = t.kind == .bus ? lookup.busIndex[t.id] : nil
        let slot = { (id: UUID, name: String, bypassed: Bool) in PluginSlotItem(id: id, name: name, bypassed: bypassed) }
        return MixerStripState(
            id: t.id, kind: t.kind, name: t.name, color: t.color, icon: AltTrackIcon.name(t),
            stackKind: t.stackKind, stackCollapsed: t.stackCollapsed,
            stackTrackCount: t.isStackMain ? lookup.stackTrackCount[t.id, default: 0] : 0,
            busIndex: busIndex, returnPlugin: busIndex == nil ? nil : t.rack.loaded.first?.displayName,
            sends: t.sendSlots.filter { p.buses.indices.contains($0) }.prefix(MixerSend.rows).map { MixerSend(bus: $0, mode: t.sendMode($0), name: p.buses[$0].name) },
            automationMode: t.automationMode, mute: t.mute, solo: t.solo, armed: t.recordArmed,
            testSignalOn: t.testSignal != nil,
            monitorKey: monitorKeyState(t), monitorHold: monitorHold,
            rackCount: t.rack.loadedCount, midiCount: t.midiRack.loadedCount,
            midiFX: t.supportsInstrument ? t.midiRack.loaded.map {
                PluginSlotItem(id: $0.instanceID, name: $0.displayName, bypassed: $0.bypassed, recordsHere: $0.instanceID == t.midiRack.recordPoint)
            } : [],
            instrument: t.instrument.map { slot($0.instanceID, $0.displayName, $0.bypassed) },
            audioFX: t.rack.quickLoaded.map { slot($0.instanceID, $0.displayName, $0.bypassed) },
            selected: isTrackSelected(t.id), focused: isTrackFocused(t.id), rackOpen: openRackChannelID == t.id,
            clip: mixerClip(t),
            input: t.kind == .audio && t.stackKind == nil ? t.audioInput : nil,
            consoleOpen: t.consoleOpen, consoleOn: !ChannelConsole.isOff(t.console),
            trackOff: p.trackIsOff(t.id))
    }

    /// The clip tile: the selected region when it is on this track, else the track's last one.
    private func mixerClip(_ t: Track) -> MixerClipPreview? {
        guard t.kind == .audio || t.kind == .midi, t.stackKind == nil else { return nil }
        guard let r = selectedRegionID.flatMap(t.region) ?? t.regions.max(by: { $0.startBeats < $1.startBeats }) else { return nil }
        let midi = r.kind == .midi
        return MixerClipPreview(regionID: r.id, name: r.name, isMIDI: midi, startBeats: r.startBeats, lengthBeats: r.lengthBeats,
                                notes: midi ? r.notes.prefix(MixerClipPreview.noteLimit).map { MixerClipNote(start: $0.startBeats, length: $0.lengthBeats, pitch: $0.pitch) } : [],
                                audioClipID: midi ? nil : r.audioClipID, audioReady: !midi && engine.playBuffer(for: r) != nil)
    }
}

/// What every strip of one mixer redraw reads from the project, looked up once: each aux's
/// index and how many tracks each stack holds (`Project.stackDescendantIDs(of:).count`).
struct MixerStripLookup {
    var busIndex: [UUID: Int] = [:]
    var stackTrackCount: [UUID: Int] = [:]

    init(_ p: Project) {
        busIndex.reserveCapacity(p.buses.count)
        for (i, b) in p.buses.enumerated() where busIndex[b.id] == nil { busIndex[b.id] = i }
        // Each track counts once for every stack above it (Project.stackAncestorIDs: the parent
        // chain through the first track of each id, cut at a loop or a missing parent).
        var parent: [UUID: UUID?] = [:]
        parent.reserveCapacity(p.tracks.count)
        for t in p.tracks where parent[t.id] == nil { parent[t.id] = .some(t.stackParentID) }
        var seen: [UUID] = []
        for t in p.tracks {
            seen.removeAll(keepingCapacity: true)
            seen.append(t.id)
            var current = parent[t.id] ?? nil
            while let a = current, !seen.contains(a), let up = parent[a] {
                stackTrackCount[a, default: 0] += 1
                seen.append(a)
                current = up
            }
        }
    }
}
