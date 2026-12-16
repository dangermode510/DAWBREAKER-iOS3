// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Everything a song comes back with
//
// A song reopens (or is recovered) exactly as it was left: every channel, plug-in and
// automation value is in `Project`; the plug-ins' own state (AUv3 `fullState`, stock faces)
// is written in by `AudioEngine.collectPluginStates` before every save and autosave; and the
// way the song was being looked at is `ProjectViewState`. Session+Files.swift saves when the
// app goes to the background and autosaves shortly after any change (`AutosaveRule`).
// Checks: R PROJECT RECALL (Tests/ProjectRecallSelfTest.swift), tools/projectrecall/check.sh.

/// Where the song was left (kept with the song): Tracks area zoom and scroll, the
/// playhead, the focused track, the automation lanes shown, the click, snaps, the piano roll's
/// zoom and which panes were open. View state: never an undo step; captured into every save and
/// autosave, put back when the song opens or is recovered.
struct ProjectViewState: Codable, Equatable {
    var tracksPointsPerBeat: Double = ZoomGrid.initialPointsPerBeat
    var tracksScrollBeats: Double = 0
    var tracksScrollY: Double = 0
    var playheadBeats: Double = 0
    var focusedTrackID: UUID? = nil
    var automationView = false
    /// The lane each track shows (missing = VOLUME).
    var automationLanes: [UUID: AutomationTarget] = [:]
    var metronomeOn = false
    var arrangeSnap: SnapValue = SnapValue.smartDefault
    var dragEditMode: DragEditMode = .grid
    var editorSnap: SnapValue = SnapValue.smartDefault
    var editorPointsPerBeat: Double = 48
    var editorRowHeight: Double = 16
    var followArrange = true
    var followRoll = true
    /// The audio editor's Follow Playhead key (`AudioEditorModel.follow`).
    var followAudio = true
    var ghostNotesOn = true
    var showMasterTrack = false
    /// New-note velocity (`Session.noteVelocity`). Saved under its own key since the hard default;
    /// an older song's `noteVelocity` is read through `NoteVelocity.restored(legacy:)`.
    var newNoteVelocity = NoteVelocity.newNotes
    var editorOpen = false
    var mixerOpen = false
    var pluginAreaOpen = false
    var inspectorOpen = false
    var browserOpen = false
    var editorHeight: Double = 564
    var mixerHeight: Double = 564
    var pluginHeight: Double = 216

    init() {}

    /// A view saved by a newer build with fields this one lacks, or an older one missing some,
    /// still opens: every field falls back to its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProjectViewState()
        func read<V: Decodable>(_ key: CodingKeys, _ fallback: V) -> V { ((try? c.decodeIfPresent(V.self, forKey: key)) ?? nil) ?? fallback }
        tracksPointsPerBeat = read(.tracksPointsPerBeat, d.tracksPointsPerBeat)
        tracksScrollBeats = max(0, read(.tracksScrollBeats, d.tracksScrollBeats))
        tracksScrollY = max(0, read(.tracksScrollY, d.tracksScrollY))
        playheadBeats = max(0, read(.playheadBeats, d.playheadBeats))
        focusedTrackID = read(.focusedTrackID, d.focusedTrackID)
        automationView = read(.automationView, d.automationView)
        automationLanes = read(.automationLanes, d.automationLanes)
        metronomeOn = read(.metronomeOn, d.metronomeOn)
        arrangeSnap = read(.arrangeSnap, d.arrangeSnap)
        dragEditMode = read(.dragEditMode, d.dragEditMode)
        editorSnap = read(.editorSnap, d.editorSnap)
        editorPointsPerBeat = read(.editorPointsPerBeat, d.editorPointsPerBeat)
        editorRowHeight = read(.editorRowHeight, d.editorRowHeight)
        followArrange = read(.followArrange, d.followArrange)
        followRoll = read(.followRoll, d.followRoll)
        followAudio = read(.followAudio, d.followAudio)
        ghostNotesOn = read(.ghostNotesOn, d.ghostNotesOn)
        showMasterTrack = read(.showMasterTrack, d.showMasterTrack)
        let legacy = try? decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(Int.self, forKey: .noteVelocity)
        newNoteVelocity = NoteVelocity.clamped(read(.newNoteVelocity, legacy.map(NoteVelocity.restored) ?? d.newNoteVelocity))
        editorOpen = read(.editorOpen, d.editorOpen)
        mixerOpen = read(.mixerOpen, d.mixerOpen)
        pluginAreaOpen = read(.pluginAreaOpen, d.pluginAreaOpen)
        inspectorOpen = read(.inspectorOpen, d.inspectorOpen)
        browserOpen = read(.browserOpen, d.browserOpen)
        editorHeight = read(.editorHeight, d.editorHeight)
        mixerHeight = read(.mixerHeight, d.mixerHeight)
        pluginHeight = read(.pluginHeight, d.pluginHeight)
    }

    /// Keys older saves used that this build reads but no longer writes.
    private enum LegacyKeys: String, CodingKey { case noteVelocity }

    /// Only the tracks still in `project` keep a lane pick or the focus (a song edited elsewhere).
    func pruned(to project: Project) -> ProjectViewState {
        var v = self
        v.automationLanes = automationLanes.filter { project.track($0.key) != nil }
        if let f = focusedTrackID, project.track(f) == nil { v.focusedTrackID = nil }
        return v
    }
}

// MARK: - Plug-ins out of the graph

/// The engine's memory of plug-ins it unloaded while their slot stayed in the song (Track Off,
/// a freeze that unloads them): the state each was set to when it went. Without it an AUv3
/// tweaked on its own face, then switched off, came back (and was saved) as it was at the last
/// save. A hold is only used while the slot's saved copy is still the one it was taken against:
/// a preset loaded, an undo or a paste onto the slot since then wins.
struct PluginHold {
    private struct Entry { var state: Data; var slotState: Data? }
    private var entries: [UUID: Entry] = [:]

    /// The plug-in `id` is leaving the graph, set to `state`; its slot's saved copy is `slotState`.
    mutating func keep(_ id: UUID, state: Data?, slotState: Data?) {
        guard let state else { return }
        entries[id] = Entry(state: state, slotState: slotState)
    }

    /// The held state, if the slot still has the copy it was held against (save, copy).
    func peek(_ id: UUID, slotState: Data?) -> Data? {
        guard let e = entries[id], e.slotState == slotState else { return nil }
        return e.state
    }

    /// The state to load `id` with: the held one (used up) or the slot's own copy.
    mutating func take(_ id: UUID, slotState: Data?) -> Data? {
        let state = peek(id, slotState: slotState) ?? slotState
        entries[id] = nil
        return state
    }

    var count: Int { entries.count }
}

extension Project {
    /// The plug-in instance `id` wherever it sits: where it comes from and its saved state (nil
    /// when it is gone).
    func pluginSlot(_ id: UUID) -> (source: PluginSource, auState: Data?)? {
        for c in allChannels {
            if let i = c.instrument, i.instanceID == id { return (i.source, i.auState) }
            if let s = c.rack.slot(withInstance: id) { return (s.slot.source, s.slot.auState) }
            if let s = c.midiRack.slot(withInstance: id) { return (s.slot.source, s.slot.auState) }
        }
        return nil
    }

    /// The saved state of the plug-in instance `id` (nil when it has none or is gone).
    func pluginSlotState(_ id: UUID) -> Data? { pluginSlot(id)?.auState }
}

// MARK: - When to autosave

/// Autosave timing, pure so the Linux check can run it. A change arms one write `delay` seconds
/// later (more changes meanwhile ride along, so a fader drag costs one write, not sixty a
/// second); a drag still running when it comes due waits for the next one; nothing is written
/// when neither the song nor a plug-in changed since the last write.
struct AutosaveRule {
    static let delay: Double = 1.5
    /// How often an open AUv3 window's state is autosaved (its own view reports nothing).
    static let externalWindowSeconds: Double = 10
    private(set) var armed = false
    /// A plug-in moved on its own face (AUv3 or stock): the song value didn't change, its state did.
    private(set) var pluginsTouched = false

    /// Returns true when a write must be scheduled now (none was armed).
    mutating func changed(plugin: Bool = false) -> Bool {
        if plugin { pluginsTouched = true }
        if armed { return false }
        armed = true
        return true
    }

    enum Due: Equatable { case write, wait, nothing }
    /// The armed write came due. While the song plays, plug-in moves alone wait for the stop
    /// (automation moves AUv3 knobs all through playback; reading every plug-in's state each
    /// time would cost the screen); a change to the song itself (a take) is written at once.
    mutating func due(dragging: Bool, songChanged: Bool, playing: Bool = false) -> Due {
        armed = false
        if dragging || (playing && !songChanged && pluginsTouched) { armed = true; return .wait }
        guard songChanged || pluginsTouched else { return .nothing }
        pluginsTouched = false
        return .write
    }

    /// A save or an autosave just wrote everything.
    mutating func wrote() { pluginsTouched = false }
}
