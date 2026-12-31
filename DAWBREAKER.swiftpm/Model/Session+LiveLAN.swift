// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// This first milestone shares ordinary MIDI notes/clips and one actual stock TRIM control.
// Round-tripping a Region must be lossless: an unsupported edit ends the proof, keeping the
// local tape, rather than destroying or silently approximating advanced data on the other iPad.
extension LiveLANNote {
    init(_ n: MidiNote) {
        self.init(id: n.id, pitch: n.pitch, beat: n.startBeats, length: n.lengthBeats,
                  velocity: n.velocity, muted: n.muted, channel: n.channel,
                  midi2OnWord0: n.midi2OnWord0, midi2OnWord1: n.midi2OnWord1,
                  midi2OffWord0: n.midi2OffWord0, midi2OffWord1: n.midi2OffWord1)
    }
    var model: MidiNote {
        MidiNote(id: id, pitch: pitch, startBeats: beat, lengthBeats: length, velocity: velocity,
                 midi2OnWord0: midi2OnWord0, midi2OnWord1: midi2OnWord1,
                 midi2OffWord0: midi2OffWord0, midi2OffWord1: midi2OffWord1,
                 muted: muted, channel: channel)
    }
}
extension LiveLANClip {
    init?(_ r: Region) { self.init(r, trackID: nil) }
    init?(_ r: Region, trackID: UUID?) {
        guard r.kind == .midi else { return nil }
        self.init(id: r.id, name: r.name, start: r.startBeats, length: r.lengthBeats,
                  offset: r.offsetBeats, looped: r.looped, loopLength: r.loopLengthBeats,
                  muted: r.muted, notes: r.notes.map(LiveLANNote.init), trackID: trackID)
        guard valid, model == r else { return nil }
    }
    var model: Region {
        Region(id: id, kind: .midi, name: name, startBeats: start, lengthBeats: length,
               offsetBeats: offset, looped: looped, loopLengthBeats: loopLength,
               notes: notes.map(\.model), muted: muted)
    }

    // Applied both to the live project's regions and every local undo/redo snapshot.
    // The host has already checked the old revision and clip preconditions.
    static func overlay(_ changes: [LiveLANClipChange], on regions: inout [Region]) {
        for change in changes {
            if let i = regions.firstIndex(where: { $0.id == change.id }) {
                if let after = change.after { regions[i] = after.model }
                else { regions.remove(at: i) }
            } else if let after = change.after {
                regions.append(after.model)
            }
        }
        regions.sort { a, b in
            a.startBeats == b.startBeats ? a.id.uuidString < b.id.uuidString : a.startBeats < b.startBeats
        }
    }

    // Every lane removes a changed ID unless it is the accepted destination. This also
    // patches old undo snapshots where a peer-moved ID was once on a different track.
    static func overlay(_ changes: [LiveLANClipChange], in project: inout Project, manifest: LiveLANManifest) {
        for id in manifest.trackIDs {
            let lane = changes.map { change in
                LiveLANClipChange(id: change.id, before: change.before,
                    after: change.after.flatMap { manifest.trackID(for: $0) == id ? $0 : nil })
            }
            project.update(id) { LiveLANClip.overlay(lane, on: &$0.regions) }
        }
    }
}

extension LiveLANMix {
    init(_ track: Track) {
        self.init(inputTrim: track.inputTrimDecibels, fader: track.faderDecibels, pan: track.pan,
            muted: track.mute, solo: track.solo, stereoPan: track.panMode == .stereoPan,
            stereoWidth: track.stereoWidth)
    }

    func apply(to track: inout Track) {
        track.inputTrimDecibels = inputTrim; track.faderDecibels = fader
        track.pan = pan; track.mute = muted; track.solo = solo
        track.panMode = stereoPan ? .stereoPan : .balance
        track.stereoWidth = stereoWidth
    }
}

extension Session {
    func showLiveLAN() {
        if liveLAN == nil { liveLAN = LiveLANController(session: self) }
        liveLANWindowOpen = true
    }

    /// A fresh tape on each device, never a remote overwrite of an existing song. IDs of the
    /// collaboration targets are shared; the project file's own id and name remain local.
    func makeLiveLANProof(_ manifest: LiveLANManifest, _ state: LiveLANState) -> Project? {
        guard manifest.valid, manifest.supports(state),
              !waitsForExport("LIVE"), !takeInProgress else { return nil }
        let name = ProjectRename.firstFree("DAWBREAKER LIVE", takenStems: store.projectStems())
        var p = Project.new(name: name)
        p.tempo = manifest.tempo
        // A nil MS26 state inherits the device's last-used mono/poly preference. Use the same
        // original INIT patch and fixed voice mode on both peers, without mutating preferences.
        let values = AudioEngineHost.initValues()
        let stockState = AudioEngineHost.PluginState(values: values, initialValues: values, cables: [],
            sequencer: .initPattern, presetID: nil, presetName: "INIT", polyphonic: true,
            hostSync: true, sequencerRunning: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(stockState) else { return nil }
        let descriptions = manifest.tracks ?? [LiveLANTrack(id: manifest.track, instrument: manifest.instrument,
            trim: manifest.trim, name: "LIVE MIDI", inputTrim: 0, fader: 0, pan: 0,
            muted: false, solo: false, stereoPan: false, stereoWidth: 1)]
        for d in descriptions {
            var track = Track(name: d.name, kind: .midi)
            track.id = d.id
            (state.mixes?[d.id] ?? d.initialMix).apply(to: &track)
            track.instrument = InstrumentSlot(instanceID: d.instrument, source: Session.defaultInstrument, auState: data)
            guard (try? track.rack.load(typeID: TrimProcessor.descriptor.typeID, into: 0)) != nil else { return nil }
            track.rack.slots[0]?.instanceID = d.trim
            track.rack.slots[0]?.bypassed = false
            track.rack.slots[0]?.parameters[TrimProcessor.P.output] = d.id == manifest.track ? state.gain : -12
            track.rack.chainBypassed = false
            track.regions = state.clips.filter { manifest.trackID(for: $0) == d.id }.map(\.model)
            p.tracks.append(track)
        }
        return p
    }
}

/// Holds the collaboration lifetime on the ordinary Session/UI queue. The engine keeps rendering
/// locally; accepted notes run through Session.commit -> AudioEngine.apply and accepted gain via
/// the same setParameter -> engine mailbox as the real 500-series control. No second audio path.
final class LiveLANController: ObservableObject {
    @Published private(set) var role: LiveLANAuthor? = nil
    @Published private(set) var status = "Start or join a private two-iPad proof."
    @Published private(set) var rooms: [LiveLANLink.Room] = []
    @Published private(set) var code = ""
    @Published private(set) var connected = false
    @Published private(set) var ready = false
    @Published private(set) var peerReady = false
    @Published private(set) var connecting = false
    @Published private(set) var roomID: UUID? = nil

    private weak var session: Session?
    @Published private(set) var internet = false
    @Published private(set) var invitation = ""
    @Published private(set) var comparisonFingerprint = ""
    @Published private(set) var approvalFingerprint: String? = nil
    @Published private(set) var approvalDigest: Data?
    @Published private(set) var timingDegraded = false
    private var refreshClock: LiveLANClock?
    private var internetLead = 0.75
    private var syncRevision: UInt64?
    private var syncWatermark: UInt64?
    private var syncID: UUID?
    private var measuredClock: LiveLANClock?
    private var measurementSyncID: UUID?
    private var waitingForFreshMeasurement = false
    private var acceptedGuestWatermark: UInt64 = 0
    private var lastSync = 0.0
    private var refreshWork: DispatchWorkItem?
    private var link: LiveLink?
    private var linkGeneration = UUID()
    var internetAvailable: Bool { LiveInternetLink.configuredEndpoint != nil }
    private var manifest: LiveLANManifest?
    private var authority: LiveLANAuthority?
    private var state = LiveLANState()
    private var proofProjectID: UUID?
    private var baseline: Project?
    private var scopeWork: DispatchWorkItem?
    private var expectedRoom: UUID?
    private var sequence: UInt64 = 0
    private var pending: [UInt64: LiveLANOperation] = [:]
    private var clips: [LiveLANClip] = []
    private var mixes: [UUID: LiveLANMix] = [:]
    private var gain = -12.0
    private var queuedGain: Double?
    private var gainWork: DispatchWorkItem?
    private var lastGainSent = -Double.infinity
    private var transportWork: DispatchWorkItem?
    private var transportGeneration = UUID()
    private var transportIntent: Bool?
    private var clock = LiveLANClock()
    private var pingSent: Double?
    private var pingRemaining = 0
    private var pendingTransport: LiveLANTransport?
    private var applying = false

    init(session: Session) { self.session = session }

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var hasProof: Bool { proofProjectID != nil && session?.project.id == proofProjectID }
    var bothReady: Bool { connected && (role == .host ? peerReady : ready) }
    var sharedTrackCount: Int { manifest?.trackIDs.count ?? 1 }
    private var sharedSummary: String {
        sharedTrackCount > 1 ? "\(sharedTrackCount) MIDI tracks, mixer and transport" : "shared MIDI, TRIM Output and transport"
    }
    var playingIntent: Bool? {
        guard hasProof, !applying, role == .host || ready else { return nil }
        let waiting = transportWork != nil || pending.values.contains { if case .transport = $0 { return true }; return false }
        return waiting ? transportIntent : nil
    }

    private func bindLink(_ next: LiveLink) {
        linkGeneration = UUID()
        let epoch = linkGeneration
        link = next
        next.onConnection = { [weak self, weak next] value in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.connectionChanged(value)
        }
        next.onMessage = { [weak self, weak next] message in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.receive(message)
        }
        next.onError = { [weak self, weak next] reason in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.connecting = false
            self.status = reason
        }
    }

    private func attachLink() -> LiveLANLink {
        let next = LiveLANLink()
        bindLink(next)
        let epoch = linkGeneration
        next.onRooms = { [weak self, weak next] rooms in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.rooms = rooms
        }
        return next
    }

    private func bindInternet(_ next: LiveInternetLink) {
        bindLink(next)
        let epoch = linkGeneration
        next.onApproval = { [weak self, weak next] fingerprint, digest in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.approvalFingerprint = fingerprint; self.approvalDigest = digest
        }
        next.onStatus = { [weak self, weak next] status in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.status = status
        }
        next.onEnded = { [weak self, weak next] reason in
            guard let self, let next, self.link === next, self.linkGeneration == epoch else { return }
            self.leave(reason: reason)
        }
    }

    private func hostSeed(copySelectedMIDI: Bool, copyMIDIProject: Bool) -> LiveLANAuthority? {
        var manifest = LiveLANManifest()
        if copyMIDIProject {
            guard let session else { return nil }
            let p = session.project
            guard p.timeSignature == TimeSignature() else {
                status = "LIVE MIDI copies currently support 4/4 projects only."; return nil
            }
            guard (2...LiveLANRules.maxTracks).contains(p.tracks.count) else {
                status = "Choose a project with 2–8 ordinary MIDI tracks."; return nil
            }
            // Do not silently drop routed audio, sequencer lanes or a frozen instrument.
            guard p.tracks.allSatisfy({ t in
                t.kind == .midi && t.stackKind == nil && t.stackParentID == nil
                    && t.sequencer == nil && t.seqLane == nil && t.frozenClipID == nil
                    && t.internalMidiIn == nil && !t.trackOff && !t.soloSafe
                    && (t.output == .automatic || t.output == .stereo)
                    && t.sendLevels.allSatisfy { $0 == 0 }
            }) else {
                status = "This proof requires ordinary MIDI tracks routed directly to Stereo Out, with no sends, stacks, frozen or sequencer lanes. Original tape unchanged."
                return nil
            }
            let tracks = p.tracks.map { t in
                LiveLANTrack(id: t.id, instrument: UUID(), trim: UUID(), name: t.name,
                    inputTrim: t.inputTrimDecibels, fader: t.faderDecibels, pan: t.pan,
                    muted: t.mute, solo: t.solo, stereoPan: t.panMode == .stereoPan, stereoWidth: t.stereoWidth)
            }
            var clips = [LiveLANClip]()
            for t in p.tracks {
                let lane = t.regions.compactMap { LiveLANClip($0, trackID: t.id) }
                guard lane.count == t.regions.count else {
                    status = "This project contains unsupported region data. Original tape unchanged."; return nil
                }
                clips.append(contentsOf: lane)
            }
            guard let first = tracks.first else { return nil }
            manifest.track = first.id; manifest.instrument = first.instrument; manifest.trim = first.trim
            manifest.tracks = tracks; manifest.seedTempo = p.tempo
            guard let authority = LiveLANAuthority(manifest: manifest, seed: clips) else {
                status = "This MIDI project has no clips or exceeds LIVE's shared note, clip or data limits. Original tape unchanged."
                return nil
            }
            return authority
        }
        if !copySelectedMIDI { return LiveLANAuthority(manifest: manifest) }
        guard let session, let id = session.selectedChannelID,
              let track = session.project.tracks.first(where: { $0.id == id }),
              track.kind == .midi, !track.regions.isEmpty else {
            status = "Select a MIDI track containing clips before hosting a copy."; return nil
        }
        guard session.project.timeSignature == TimeSignature() else {
            status = "LIVE MIDI copies currently support 4/4 projects only."; return nil
        }
        // Conversion is all or nothing. Advanced region fields are not silently discarded.
        let clips = track.regions.compactMap { LiveLANClip($0) }
        manifest.seedTempo = session.project.tempo
        guard clips.count == track.regions.count,
              let authority = LiveLANAuthority(manifest: manifest, seed: clips) else {
            status = "This MIDI selection exceeds LIVE limits or contains unsupported region data. Your original tape is unchanged."
            return nil
        }
        return authority
    }

    func hostInternet(access: String, copySelectedMIDI: Bool = false, copyMIDIProject: Bool = false) {
        guard role == nil, let endpoint = LiveInternetLink.configuredEndpoint,
              let session, !session.takeInProgress, !session.waitsForExport("LIVE") else {
            status = "Internet relay is unavailable or recording/rendering is active."; return
        }
        guard let authority = hostSeed(copySelectedMIDI: copySelectedMIDI, copyMIDIProject: copyMIDIProject) else { return }
        let manifest = authority.manifest
        guard let (next, invite) = LiveInternetLink.makeHost(endpoint: endpoint, room: manifest.room, access: access) else {
            status = "Enter the operator's private host access credential."; return
        }
        guard startProof(manifest, authority.state) else { next.close(); return }
        internet = true; role = .host; roomID = manifest.room; invitation = invite
        self.authority = authority; self.manifest = manifest; state = authority.state
        ready = true; connecting = true
        bindInternet(next); next.connect()
    }

    func joinInternet(invite: String) {
        guard role == nil, let endpoint = LiveInternetLink.configuredEndpoint,
              let session, !session.takeInProgress, !session.waitsForExport("LIVE") else {
            status = "Internet relay is unavailable or recording/rendering is active."; return
        }
        guard let next = try? LiveInternetLink.makeGuest(endpoint: endpoint, invite: invite) else {
            status = "Invalid or expired private invitation. Ask the host for a fresh one."; return
        }
        internet = true; role = .guest; expectedRoom = next.invitationRoom; roomID = next.invitationRoom
        comparisonFingerprint = next.comparisonFingerprint; connecting = true
        bindInternet(next); next.connect()
    }

    func approveInternet(fingerprint: String, digest: Data, compared: Bool) {
        guard compared, approvalFingerprint == fingerprint, approvalDigest == digest else { return }
        (link as? LiveInternetLink)?.approve(digest)
        invitation = ""
    }
    func rejectInternet(fingerprint: String, digest: Data) {
        guard approvalFingerprint == fingerprint, approvalDigest == digest else { return }
        (link as? LiveInternetLink)?.reject(digest)
    }
    func reconnectInternet() {
        guard internet, !connected, let next = link as? LiveInternetLink else { return }
        connecting = true
        next.connect()
    }

    func host(copySelectedMIDI: Bool = false, copyMIDIProject: Bool = false) {
        guard role == nil, let session, !session.takeInProgress, !session.waitsForExport("LIVE") else {
            status = "Stop recording or rendering before starting LIVE."; return
        }
        guard let authority = hostSeed(copySelectedMIDI: copySelectedMIDI, copyMIDIProject: copyMIDIProject) else { return }
        let manifest = authority.manifest
        guard startProof(manifest, authority.state) else { return }
        self.authority = authority
        self.manifest = manifest
        state = authority.state
        role = .host
        roomID = manifest.room
        code = String(format: "%06d", Int.random(in: 0...999999))
        ready = true
        status = "Waiting for the second iPad. Share only this room and code."
        attachLink().host(room: manifest.room, code: code)
    }

    func browse() {
        guard role == nil else { return }
        role = .guest
        status = "Find the host's room, then enter its six-digit code."
        attachLink().browse()
    }

    func join(room: UUID, code: String) {
        guard role == .guest, !connected, !connecting,
              let session, !session.takeInProgress, !session.waitsForExport("LIVE") else { return }
        guard expectedRoom == nil || expectedRoom == room else {
            status = "Leave the previous room before joining a different room."; return
        }
        guard (link as? LiveLANLink)?.invite(room: room, code: code) == true else {
            status = "Select an available room and enter its six-digit code."; return
        }
        expectedRoom = room
        connecting = true
        status = "Connecting to the selected iPad…"
    }

    /// Called only upon explicit Host or after Join's encrypted connection delivered the chosen
    /// host's validated snapshot. Save/leave the previous project before showing the proof.
    private func startProof(_ manifest: LiveLANManifest, _ state: LiveLANState) -> Bool {
        guard let session, let project = session.makeLiveLANProof(manifest, state) else {
            status = "Cannot start LIVE while recording or rendering."; return false
        }
        applying = true
        defer { applying = false }
        session.stop()
        guard session.saveBeforeLeaving() else {
            status = "The current tape could not be saved. Resolve that before joining LIVE."; return false
        }
        proofProjectID = project.id
        session.startSong(project)
        for id in manifest.trackIDs { session.loadDeferredPlugins(id) }
        clips = state.clips
        mixes = state.mixes ?? [:]
        gain = state.gain
        session.save()
        guard session.lastSaveError == nil else {
            proofProjectID = nil
            status = "The proof tape could not be saved. Resolve the save error before starting LIVE."
            return false
        }
        baseline = fingerprint(session.project, manifest: manifest)
        guard baseline != nil else {
            proofProjectID = nil
            status = "Could not establish the private proof project's audio baseline."; return false
        }
        session.flash("LIVE · PRIVATE PROOF")
        return true
    }

    func leave(reason: String = "Left LIVE. Your local proof tape is kept.", save: Bool = true) {
        let wasProof = hasProof
        applying = true
        gainWork?.cancel(); gainWork = nil; queuedGain = nil
        transportWork?.cancel(); transportWork = nil; transportGeneration = UUID()
        linkGeneration = UUID()
        let retiring = link; link = nil; retiring?.close()
        refreshWork?.cancel(); refreshWork = nil; syncRevision = nil; syncWatermark = nil; syncID = nil; measuredClock = nil; measurementSyncID = nil; waitingForFreshMeasurement = false; acceptedGuestWatermark = 0
        internet = false; invitation = ""; comparisonFingerprint = ""; approvalFingerprint = nil; approvalDigest = nil
        timingDegraded = false; internetLead = 0.75; lastSync = 0; refreshClock = nil
        if wasProof {
            session?.stop()
            if save { session?.save() }
        }
        role = nil; manifest = nil; authority = nil; proofProjectID = nil; baseline = nil
        scopeWork?.cancel(); scopeWork = nil
        expectedRoom = nil; roomID = nil; code = ""; rooms = []
        connected = false; ready = false; peerReady = false; connecting = false
        state = LiveLANState(); clips = []; mixes = [:]; gain = -12; pending.removeAll()
        sequence = 0; lastGainSent = -Double.infinity
        transportIntent = nil; pendingTransport = nil; clock = LiveLANClock()
        pingSent = nil; pingRemaining = 0
        applying = false
        status = reason
        if wasProof { session?.flash("LIVE · LOCAL COPY KEPT") }
    }

    func beforeStartingAnotherProject() {
        if role != nil && !applying { leave(save: false) }
    }

    func addTestClip() {
        guard hasProof, role == .host || ready, let session, let manifest else { return }
        let start = min(508, (max(0, session.playheadBeats) / 4).rounded(.down) * 4)
        var r = Region(kind: .midi, name: "LIVE test note", startBeats: start, lengthBeats: 4)
        r.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 84)]
        guard clips.count < LiveLANRules.maxClips else { status = "This proof has reached its clip limit."; return }
        session.edit("Add LIVE test note") { p in p.update(manifest.track) { $0.regions.append(r) } }
        session.select(manifest.track)
        session.selectedRegionID = r.id
    }

    func openTrim() {
        guard hasProof, let id = manifest?.trim else { return }
        session?.liveLANWindowOpen = false
        session?.openPluginWindow(id)
    }

    // MARK: Existing Session entry points

    /// Canonical audio/settings fingerprint of the new proof tape. Normalize ONLY shared
    /// targets and explicitly local UI metadata/monitor level. Everything else, including
    /// instrument state, console/master/bus, test signal, automation, timing, tuning, routing
    /// and future stored project properties, must match the baseline.
    private func fingerprint(_ project: Project, manifest: LiveLANManifest) -> Project? {
        guard project.id == proofProjectID, project.tracks.map(\.id) == manifest.trackIDs,
              let t = project.track(manifest.track), t.kind == .midi,
              t.instrument?.instanceID == manifest.instrument,
              let slotIndex = t.rack.slot(withInstance: manifest.trim)?.index else { return nil }
        if let descriptions = manifest.tracks {
            guard descriptions.allSatisfy({ d in
                project.track(d.id)?.instrument?.instanceID == d.instrument
                    && project.track(d.id)?.rack.slot(withInstance: d.trim) != nil
            }) else { return nil }
        }
        var p = project
        p.name = ""
        p.view = nil
        p.windows = TrackWindows()
        p.quickControls = QuickControlPicks()
        p.ghostHiddenTrackIDs = []
        p.patternFocusID = nil
        p.laneHeight = LaneHeights.standard
        p.colorStep = 0
        p.monitorLevel = 0    // individual listening/headphone level, not the render
        for id in p.allChannels.map(\.id) {
            p.update(id) { channel in
                channel.name = ""
                channel.icon = nil
                channel.color = .amber
                channel.laneHeight = LaneHeights.standard
                channel.stackCollapsed = false
            }
        }
        for id in manifest.trackIDs { p.update(id) { $0.regions = [] } }
        if let descriptions = manifest.tracks {
            for d in descriptions { p.update(d.id) { d.initialMix.apply(to: &$0) } }
        }
        p.update(manifest.track) { $0.rack.slots[slotIndex]?.parameters[TrimProcessor.P.output] = -12 }
        return p
    }

    private func projection(_ p: Project, manifest: LiveLANManifest) -> (clips: [LiveLANClip], gain: Double, mixes: [UUID: LiveLANMix])? {
        guard let baseline, fingerprint(p, manifest: manifest) == baseline,
              let track = p.track(manifest.track), let slot = track.rack.slot(withInstance: manifest.trim)?.slot,
              let value = slot.parameters[TrimProcessor.P.output], LiveLANRules.gain(value) else { return nil }
        var clips = [LiveLANClip]()
        for t in p.tracks {
            let lane = t.regions.compactMap { LiveLANClip($0, trackID: manifest.tracks == nil ? nil : t.id) }
            guard lane.count == t.regions.count else { return nil }
            clips.append(contentsOf: lane)
        }
        clips.sort { a, b in a.start == b.start ? a.id.uuidString < b.id.uuidString : a.start < b.start }
        guard manifest.supports(clips) else { return nil }
        let mixes: [UUID: LiveLANMix] = manifest.tracks == nil ? [:]
            : Dictionary(uniqueKeysWithValues: p.tracks.map { ($0.id, LiveLANMix($0)) })
        guard mixes.values.allSatisfy(\.valid) else { return nil }
        return (clips, value, mixes)
    }

    /// Some controls set Project fields directly (not via commit). Validate after the current
    /// UI mutation only while LIVE is engaged; no timer or fingerprint runs in ordinary sessions.
    /// Drag-only changes to supported clips/knob normalize away without touching the engine.
    func projectChanged() {
        guard !applying, hasProof, baseline != nil, scopeWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.scopeWork = nil
            guard !self.applying, self.hasProof, let manifest = self.manifest, let session = self.session else { return }
            if self.fingerprint(session.project, manifest: manifest) != self.baseline {
                self.leave(reason: "This setting is outside the LAN proof. Your tape is now local.")
            } else if manifest.tracks != nil, session.gestureBefore == nil, session.liveEditBase == nil {
                // Non-gesture controls also need to reach the peer. Do not serialize provisional
                // clip drags or scan the whole arrangement on every fader frame.
                let next = Dictionary(uniqueKeysWithValues: session.project.tracks.map { ($0.id, LiveLANMix($0)) })
                self.submitMix(next)
            }
        }
        scopeWork = work
        DispatchQueue.main.async(execute: work)
    }

    func nativeStockTouched() {
        guard !applying, hasProof, let manifest, let session, let baseline else { return }
        for id in manifest.trackIDs {
            guard let initialTrack = baseline.track(id), let instance = initialTrack.instrument?.instanceID else { continue }
            let current = session.engine.stockInstance(for: instance)?.stateData()
            if current != initialTrack.instrument?.auState {
                leave(reason: "Instrument changes are not shared in this proof. Your tape is now local.")
                return
            }
        }
    }

    func endForUnsupportedRuntime(_ name: String) {
        guard !applying, hasProof else { return }
        leave(reason: name + " is outside the LAN proof. Your tape is now local.")
    }

    /// Called after the regular commit has applied, including undo/redo and piano-roll note
    /// commits. The comparison baseline is the last proof projection, not a mid-drag snapshot.
    func projectCommitted() {
        guard !applying, hasProof, let session, let manifest else { return }
        guard let next = projection(session.project, manifest: manifest) else {
            leave(reason: "This edit is outside the LAN proof. Your tape is now local.")
            return
        }
        let changes = LiveLANRules.diff(clips, next.clips)
        let newGain = next.gain != gain
        let newMix = next.mixes != mixes
        guard !changes.isEmpty || newGain || newMix else { return }
        guard (role == .host || ready), !internet || !connected || bothReady else {
            leave(reason: "Kept your disconnected or unsynchronized edit locally. Join again for a fresh host copy.")
            return
        }
        clips = next.clips
        if !changes.isEmpty { submit(.clips(changes)) }
        if newGain, hasProof { gain = next.gain; queueGain(next.gain, immediately: true) }
        if newMix, hasProof { submitMix(next.mixes) }
    }

    private func submitMix(_ next: [UUID: LiveLANMix]) {
        guard next != mixes else { return }
        guard Set(next.keys) == Set(mixes.keys), next.values.allSatisfy(\.valid),
              (role == .host || ready), !internet || !connected || bothReady else {
            leave(reason: "Kept unsupported or unsynchronized mixer edits locally."); return
        }
        let changes = LiveLANRules.diffMix(mixes, next)
        mixes = next
        if !changes.isEmpty { submit(.mix(changes)) }
    }

    func parameterChanged(instance: UUID, id: ParameterID, value: Double) {
        guard !applying, hasProof, let manifest else { return }
        guard instance == manifest.trim, id == TrimProcessor.P.output, LiveLANRules.gain(value) else {
            leave(reason: "Only TRIM Output is shared in this proof. Your tape is now local.")
            return
        }
        guard (role == .host || ready), !internet || !connected || bothReady else {
            leave(reason: "Kept your disconnected or unsynchronized knob edit locally."); return
        }
        guard gain != value else { return }
        gain = value
        queueGain(value, immediately: false)
    }

    func otherSoundControlChanged(instance: UUID, parameter: ParameterID? = nil) {
        guard !applying, hasProof, let manifest else { return }
        if instance == manifest.trim, parameter == TrimProcessor.P.output { return }
        leave(reason: "Only TRIM Output is shared in this proof. Your tape is now local.")
    }

    private func queueGain(_ value: Double, immediately: Bool) {
        queuedGain = value
        if immediately || now - lastGainSent >= 1.0 / 30 {
            flushGain()
        } else if gainWork == nil {
            let work = DispatchWorkItem { [weak self] in self?.flushGain() }
            gainWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 1.0 / 30 - (now - lastGainSent)), execute: work)
        }
    }

    private func flushGain() {
        gainWork?.cancel(); gainWork = nil
        guard let value = queuedGain, hasProof, !applying else { return }
        queuedGain = nil
        lastGainSent = now
        submit(.gain(value))
    }

    func gestureEnded() {
        guard !applying, hasProof else { return }
        flushGain()
        projectCommitted()
    }

    /// Routing a Play/Stop/Seek consumes the ordinary command only in a ready proof. The
    /// accepted transport event invokes the same Session methods under the no-echo guard.
    func routeTransport(playing: Bool, beat: Double) -> Bool {
        guard !applying, hasProof else { return false }
        if connected && (!bothReady || (internet && playing && (timingDegraded || now - lastSync > 30))) {
            session?.flash("LIVE · WAIT FOR BOTH IPADS TO SYNC")
            return true
        }
        guard role == .host || ready else { return false }
        guard let session, !session.takeInProgress, let manifest,
              projection(session.project, manifest: manifest) != nil else {
            leave(reason: "LIVE proof ended before an unsupported transport operation."); return false
        }
        let safe = min(LiveLANRules.maxBeats, max(0, beat.isFinite ? beat : 0))
        transportIntent = playing
        submit(.transport(playing: playing, beat: safe))
        return true
    }

    // MARK: Ordered, idempotent delivery

    private func submit(_ operation: LiveLANOperation) {
        guard let manifest, let role, sequence < UInt64.max else { return }
        sequence += 1
        let request = LiveLANRequest(room: manifest.room, sequence: sequence, operation: operation)
        if role == .host { accept(request, from: .host); return }
        guard ready, connected, (!internet || peerReady), pending.count < 256 else {
            leave(reason: "LIVE connection overloaded. Your local tape was kept."); return
        }
        pending[sequence] = operation
        if link?.send(.request(request)) != true {
            leave(reason: "Could not send LIVE edit. Your local tape was kept.")
        }
    }

    private func accept(_ request: LiveLANRequest, from author: LiveLANAuthor) {
        guard var authority else { return }
        let result = authority.accept(request, from: author, now: now, startLead: internet ? internetLead : LiveLANRules.startLead)
        self.authority = authority
        state = authority.state
        switch result {
        case .accepted(let event):
            apply(event, localAuthor: .host)
            if connected, link?.send(.event(event)) != true {
                leave(reason: "LIVE connection lost; the host tape was kept.")
            }
        case .duplicate:
            if author == .guest { sendSnapshot(reason: nil) }
        case .rejected:
            if author == .guest { sendSnapshot(reason: "Concurrent or unsupported edit. Synced the host's current clips.") }
            else { reconcile(authority.state, guestWatermark: nil, reason: "That edit conflicted with the shared clip.") }
        }
    }

    private func sendSnapshot(reason: String?) {
        guard let manifest, connected else { return }
        let watermark = authority?.guestWatermark ?? 0
        let packet: LiveLANWire
        if internet {
            let id = UUID(); syncID = id; syncRevision = state.revision; syncWatermark = watermark
            packet = manifest.tracks != nil
                ? .internetMultiSnapshot(manifest: manifest, state: state, guestWatermark: watermark, syncID: id, reason: reason)
                : manifest.seedTempo == nil
                ? .internetSnapshot(manifest: manifest, state: state, guestWatermark: watermark, syncID: id, reason: reason)
                : .internetSeededSnapshot(manifest: manifest, state: state, guestWatermark: watermark, syncID: id, reason: reason)
        } else {
            packet = manifest.tracks != nil
                ? .multiSnapshot(manifest: manifest, state: state, guestWatermark: watermark, reason: reason)
                : manifest.seedTempo == nil
                ? .snapshot(manifest: manifest, state: state, guestWatermark: watermark, reason: reason)
                : .seededSnapshot(manifest: manifest, state: state, guestWatermark: watermark, reason: reason)
        }
        if link?.send(packet) != true { leave(reason: "Could not send LIVE snapshot; local tape was kept.") }
    }

    private func connectionChanged(_ on: Bool) {
        connecting = false
        // The host may have a coalesced local knob edit pending from offline. Fold it into
        // the authority before making the connection visible and constructing the fresh
        // stopped snapshot; never emit an event into a guest which is not controller-ready.
        if on, internet, role == .host, !connected {
            gainWork?.cancel(); gainWork = nil
            let value = queuedGain ?? gain
            queuedGain = nil
            if value != state.gain, var authority, let manifest, sequence < UInt64.max {
                sequence += 1
                let request = LiveLANRequest(room: manifest.room, sequence: sequence, operation: .gain(value))
                _ = authority.accept(request, from: .host, now: now, startLead: internetLead)
                self.authority = authority; state = authority.state
            }
        }
        connected = on
        peerReady = false
        syncRevision = nil; syncWatermark = nil; syncID = nil; measuredClock = nil; measurementSyncID = nil; waitingForFreshMeasurement = false
        refreshWork?.cancel(); refreshWork = nil
        if internet {
            ready = false; timingDegraded = true; internetLead = 0.75
            clock = LiveLANClock(); pingSent = nil; pingRemaining = 0; lastSync = 0; refreshClock = nil
        }
        if on {
            if role == .host {
                ready = true
                if internet, let session, var authority, let manifest, sequence < UInt64.max {
                    transportWork?.cancel(); transportWork = nil; transportGeneration = UUID()
                    let beat = min(LiveLANRules.maxBeats, max(0, session.playheadBeats))
                    applying = true; session.stop(); applying = false
                    sequence += 1
                    let request = LiveLANRequest(room: manifest.room, sequence: sequence,
                        operation: .transport(playing: false, beat: beat))
                    _ = authority.accept(request, from: .host, now: now, startLead: internetLead)
                    self.authority = authority; state = authority.state
                    invitation = ""
                }
                status = "Peer connected. Synchronizing the two transport clocks…"
                sendSnapshot(reason: nil)
            } else {
                status = "Receiving the host's proof…"
            }
            return
        }
        let hadUnsent = queuedGain != nil || !pending.isEmpty || clips != state.clips || gain != state.gain
            || mixes != (state.mixes ?? [:])
        gainWork?.cancel(); gainWork = nil; queuedGain = nil
        transportWork?.cancel(); transportWork = nil; transportGeneration = UUID()
        // Do not let a queued PLAY start after the connection has gone.
        let beat = session?.playheadBeats ?? 0
        applying = true
        if hasProof { session?.stop() }
        applying = false
        transportIntent = nil; pendingTransport = nil
        pingSent = nil; pingRemaining = 0; clock = LiveLANClock()
        if role == .host {
            // The host's stopped state and final local knob become the reconnect snapshot.
            if gain != state.gain { submit(.gain(gain)) }
            submit(.transport(playing: false, beat: min(LiveLANRules.maxBeats, max(0, beat))))
            status = internet ? "Internet peer disconnected. Reconnect the same verified guest." : "Disconnected. The second iPad can select this room and join again."
        } else {
            ready = false
            // Unacknowledged guest edits are kept as a separate tape if they exist. A reconnect
            // will create a new local copy instead of silently discarding those local changes.
            if hadUnsent {
                proofProjectID = nil
                session?.save()
            }
            pending.removeAll()
            status = internet ? "Disconnected. Reconnect to receive the host's current proof." : "Disconnected. Rejoin the same room to receive the host's current state."
        }
    }

    private func receive(_ message: LiveLANWire) {
        guard connected, let role else { return }
        switch message {
        case .request(let request):
            if role == .host, !internet || peerReady {
                if internet && (timingDegraded || now - lastSync > 30), case .transport(playing: true, _) = request.operation {
                    if var authority {
                        let denied = LiveLANRequest(room: request.room, sequence: request.sequence,
                            operation: .transport(playing: false, beat: -1))
                        _ = authority.accept(denied, from: .guest, now: now, startLead: internetLead)
                        self.authority = authority
                    }
                    sendSnapshot(reason: "Clock needs a fresh sync before shared playback.")
                } else { accept(request, from: .guest) }
            }
        case .resync(let room):
            if role == .host, room == manifest?.room, !internet || peerReady { sendSnapshot(reason: nil) }
        case .ready(let room):
            guard !internet, role == .host, room == manifest?.room else { return }
            peerReady = true
            status = "Connected · 2 iPads · \(sharedSummary)."
        case .syncRefresh(let room):
            guard internet, role == .host, room == manifest?.room, peerReady, syncID == nil else { return }
            sendSnapshot(reason: nil)
        case .syncReady(let room, let revision, let watermark, let id, let maxRTT, let jitter, let qualityValid):
            guard internet, role == .host, room == manifest?.room, syncID == id,
                  syncRevision == revision, syncWatermark == watermark else { return }
            guard revision == state.revision, watermark == (authority?.guestWatermark ?? 0),
                  maxRTT.isFinite, jitter.isFinite, maxRTT >= 0, maxRTT <= 60, jitter >= 0, jitter <= maxRTT else {
                sendSnapshot(reason: "Refreshing current proof."); return
            }
            internetLead = LiveInternetTiming.lead(maxRTT: maxRTT, jitter: jitter)
            timingDegraded = !qualityValid || !LiveInternetTiming.acceptable(maxRTT: maxRTT, jitter: jitter)
            lastSync = now
            syncID = nil; syncRevision = nil; syncWatermark = nil
            guard link?.send(.syncAck(room: room, revision: revision, watermark: watermark, syncID: id)) == true else {
                leave(reason: "Internet readiness acknowledgement failed."); return
            }
            peerReady = true
            status = timingDegraded ? "Connected · timing degraded; shared Play paused." : "Connected · Internet · \(sharedSummary)."
        case .syncAck(let room, let revision, let watermark, let id):
            guard internet, role == .guest, room == manifest?.room, revision == state.revision,
                  watermark == acceptedGuestWatermark, syncID == id, syncRevision == revision, syncWatermark == watermark else { return }
            let firstReady = !ready
            ready = true; peerReady = true; lastSync = now
            syncID = nil; syncRevision = nil; syncWatermark = nil
            if firstReady && !hasPendingTransport {
                let transport = pendingTransport ?? state.transport; pendingTransport = nil; applyTransport(transport)
            }
            status = timingDegraded ? "Connected · timing degraded; shared Play paused." : "Connected · Internet · \(sharedSummary)."
            scheduleRefresh()
        case .internetSnapshot(let manifest, let state, let watermark, let id, let reason):
            guard manifest.seedTempo == nil, manifest.tracks == nil else { return }
            receiveInternetSnapshot(manifest, state, watermark, id, reason)
        case .internetSeededSnapshot(let manifest, let state, let watermark, let id, let reason):
            guard manifest.seedTempo != nil, manifest.tracks == nil else { return }
            receiveInternetSnapshot(manifest, state, watermark, id, reason)
        case .snapshot(let manifest, let state, let watermark, let reason):
            guard !internet, manifest.seedTempo == nil, manifest.tracks == nil else { return }
            receiveSnapshot(manifest: manifest, state: state, watermark: watermark, reason: reason)
        case .seededSnapshot(let manifest, let state, let watermark, let reason):
            guard !internet, manifest.seedTempo != nil, manifest.tracks == nil else { return }
            receiveSnapshot(manifest: manifest, state: state, watermark: watermark, reason: reason)
        case .multiSnapshot(let manifest, let state, let watermark, let reason):
            guard !internet, manifest.tracks != nil else { return }
            receiveSnapshot(manifest: manifest, state: state, watermark: watermark, reason: reason)
        case .internetMultiSnapshot(let manifest, let state, let watermark, let id, let reason):
            guard manifest.tracks != nil else { return }
            receiveInternetSnapshot(manifest, state, watermark, id, reason)
        case .event(let event):
            guard role == .guest, let manifest, !internet || ready else { return }
            var next = state
            let receipt = next.receive(event, in: manifest.room)
            switch receipt {
            case .duplicate: return
            case .needsSnapshot:
                ready = false
                if link?.send(.resync(manifest.room)) != true { leave(reason: "LIVE resync failed. Local copy kept.") }
            case .applied:
                let scoped: Bool
                switch event.patch {
                case .clips, .mix: scoped = manifest.supports(next)
                case .gain, .transport: scoped = true
                }
                guard scoped else {
                    ready = false
                    if link?.send(.resync(manifest.room)) != true { leave(reason: "LIVE resync failed. Local copy kept.") }
                    return
                }
                state = next
                if event.author == .guest { pending[event.sequence] = nil; if internet { acceptedGuestWatermark = max(acceptedGuestWatermark,event.sequence) } }
                apply(event, localAuthor: .guest)
            }
        case .ping(let sent):
            guard role == .host, sent.isFinite, sent >= 0 else { return }
            let received = now
            _ = link?.send(.pong(sent: sent, hostReceived: received, hostSent: now))
        case .pong(let sent, let received, let sentHost):
            guard role == .guest, pingSent == sent else { return }
            let refreshing = refreshClock != nil
            if refreshing { refreshClock?.observe(sent: sent, hostReceived: received, hostSent: sentHost, received: now) }
            else { clock.observe(sent: sent, hostReceived: received, hostSent: sentHost, received: now) }
            pingSent = nil
            pingRemaining -= 1
            if pingRemaining > 0 { sendPing() }
            else if refreshing {
                guard let measured = refreshClock else { return }
                refreshClock = nil; measuredClock = measured; measurementSyncID = syncID
                timingDegraded = !measured.internetQualityValid || !LiveInternetTiming.acceptable(maxRTT: measured.maxRTT,jitter: measured.jitter)
                if measured.offset != nil && transportWork == nil && !hasPendingTransport { clock = measured }
                announceGuestReady(reason: nil)
            } else if clock.offset != nil {
                if internet { measuredClock = clock; measurementSyncID = syncID }
                announceGuestReady(reason: nil)
                let current = pendingTransport ?? state.transport
                pendingTransport = nil
                if !hasPendingTransport && (!internet || ready) { applyTransport(current) }
            } else {
                leave(reason: "Clock synchronization failed. Retry the room on the same Wi-Fi.")
            }
        }
    }

    private func receiveInternetSnapshot(_ manifest: LiveLANManifest, _ state: LiveLANState,
                                         _ watermark: UInt64, _ id: UUID, _ reason: String?) {
        guard internet, role == .guest, manifest.room == expectedRoom, manifest.valid, manifest.supports(state),
              self.manifest == nil || self.manifest == manifest, watermark <= sequence,
              state.revision >= self.state.revision, watermark >= acceptedGuestWatermark else { return }
        syncID = id; syncRevision = state.revision; syncWatermark = watermark
        // Each snapshot challenge starts a new actual four-sample clock measurement.
        measuredClock = nil; measurementSyncID = nil; pingSent = nil; pingRemaining = 0
        receiveSnapshot(manifest: manifest, state: state, watermark: watermark, reason: reason)
    }

    private func receiveSnapshot(manifest: LiveLANManifest, state: LiveLANState, watermark: UInt64, reason: String?) {
        guard role == .guest, manifest.room == expectedRoom, manifest.valid, manifest.supports(state),
              watermark <= sequence, self.manifest == nil || self.manifest == manifest,
              !internet || (state.revision >= self.state.revision && watermark >= acceptedGuestWatermark) else { return }
        let first = !hasProof
        // Pure periodic quality probe: do not reconcile/cancel a scheduled PLAY merely
        // because the host echoed the identical authoritative state and watermark.
        if internet, ready, state == self.state, watermark == acceptedGuestWatermark, reason == nil {
            waitingForFreshMeasurement = false; refreshClock = LiveLANClock()
            pingRemaining = 4; sendPing(); return
        }
        if first, !startProof(manifest, state) { leave(reason: status); return }
        self.manifest = manifest; roomID = manifest.room
        if internet { acceptedGuestWatermark = watermark }
        reconcile(state, guestWatermark: watermark, reason: reason)
        guard hasProof, role == .guest else { return }
        if internet {
            waitingForFreshMeasurement = false
            if !hasPendingTransport && ready { applyTransport(state.transport) }
            if clock.offset != nil { refreshClock = LiveLANClock() }
            else { clock = LiveLANClock(); refreshClock = nil }
            pingRemaining = 4; sendPing()
        } else if clock.offset == nil {
            status = "Synchronizing the iPads' transport clocks…"
            pingRemaining = 4; sendPing()
        } else if pingSent == nil {
            announceGuestReady(reason: reason)
            if !hasPendingTransport && (!internet || ready) { applyTransport(state.transport) }
        }
    }

    private var hasPendingTransport: Bool {
        pending.values.contains { if case .transport = $0 { return true }; return false }
    }

    private func announceGuestReady(reason: String?) {
        if internet {
            guard let room = manifest?.room, let id = syncID, let revision = syncRevision,
                  let watermark = syncWatermark, let measured = measuredClock, measurementSyncID == id,
                  measured.validSamples + measured.invalidSamples == 4 else { return }
            timingDegraded = !measured.internetQualityValid || !LiveInternetTiming.acceptable(maxRTT: measured.maxRTT,jitter: measured.jitter)
            let jitter = measured.jitter.isFinite ? min(measured.maxRTT,measured.jitter) : measured.maxRTT
            guard link?.send(.syncReady(room: room, revision: revision, watermark: watermark, syncID: id,
                maxRTT: measured.maxRTT, jitter: jitter, qualityValid: measured.internetQualityValid)) == true else {
                leave(reason: "Could not acknowledge Internet clock sync."); return
            }
            return
        }
        guard let room = manifest?.room, link?.send(.ready(room)) == true else {
            leave(reason: "Could not confirm transport sync. Local tape kept."); return
        }
        ready = true
        peerReady = true
        if reason == nil { status = "Connected · 2 iPads · \(sharedSummary)." }
    }

    private func scheduleRefresh() {
        refreshWork?.cancel()
        let epoch = linkGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.linkGeneration == epoch, self.internet, self.connected, self.role == .guest else { return }
            if self.transportWork != nil || self.hasPendingTransport {
                self.scheduleRefresh(); return
            }
            guard let room = self.manifest?.room else { return }
            self.waitingForFreshMeasurement = true
            if self.link?.send(.syncRefresh(room: room)) != true { self.leave(reason: "Internet refresh failed.") }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func sendPing() {
        guard connected else { return }
        let time = now
        pingSent = time
        guard link?.send(.ping(time)) == true else { leave(reason: "LIVE clock exchange interrupted."); return }
        let epoch = linkGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.linkGeneration == epoch, self.pingSent == time, self.connected else { return }
            self.pingSent = nil
            self.leave(reason: "The host did not answer the clock exchange. Rejoin to retry.")
        }
    }

    private func apply(_ event: LiveLANEvent, localAuthor: LiveLANAuthor) {
        let remote = event.author != localAuthor
        switch event.patch {
        case .gain(let value):
            // Own optimistic edits already reached the local engine. Later slider sends must
            // not be pulled backwards by an earlier echo. A peer's change patches old undo
            // snapshots so Undo on this iPad does not take back the other user's work.
            let hasNewerLocal = queuedGain != nil || pending.values.contains { if case .gain = $0 { return true }; return false }
            if remote || !hasNewerLocal {
                applyGain(value, patchUndo: remote)
            }
        case .clips(let changes):
            // An ack for an earlier edit must not reset an in-progress local note/clip drag.
            if !remote, session?.gestureBefore != nil || session?.liveEditBase != nil { return }
            let newerIDs = Set(pending.values.flatMap { operation -> [UUID] in
                if case .clips(let deltas) = operation { return deltas.map(\.id) }
                return []
            })
            let relevant = remote ? changes : changes.filter { !newerIDs.contains($0.id) }
            applyClips(relevant, patchUndo: remote)
        case .mix(let changes):
            if !remote, session?.gestureBefore != nil || session?.liveEditBase != nil { return }
            let newer = Set(pending.values.flatMap { operation -> [UUID] in
                if case .mix(let deltas) = operation { return deltas.map(\.trackID) }
                return []
            })
            applyMix(remote ? changes : changes.filter { !newer.contains($0.trackID) }, patchUndo: remote)
        case .transport(let transport):
            transportIntent = transport.playing
            applyTransport(transport)
        }
    }

    private func reconcile(_ snapshot: LiveLANState, guestWatermark: UInt64?, reason: String?) {
        // A conflict for earlier X must not clear later in-flight Y. The snapshot says which
        // guest sequence numbers the host has processed. Replay later outstanding operations
        // onto its canonical state, retaining only independent valid optimistic deltas.
        guard let session, let manifest, hasProof, session.project.track(manifest.track) != nil else {
            if hasProof { leave(reason: "Could not reconcile this proof; local tape kept.") }
            return
        }
        if let guestWatermark { pending = pending.filter { $0.key > guestWatermark } }
        let outstanding = pending.sorted { $0.key < $1.key }.map(\.value)
        let predicted = LiveLANRules.replay(outstanding, over: snapshot)
        let actual = LiveLANRules.diff(clips, predicted.clips)
        let canonical = LiveLANRules.diff(state.clips, snapshot.clips)
        let oldGain = state.gain
        let desiredGain = queuedGain ?? predicted.gain
        let canonicalMix = LiveLANRules.diffMix(state.mixes ?? [:], snapshot.mixes ?? [:])
        let actualMix = LiveLANRules.diffMix(mixes, predicted.mixes ?? [:])

        // Repair history only for corrected local values or canonically peer-owned changes.
        // A snapshot containing an acknowledged own edit does not turn it into a remote edit,
        // and a still-pending independent Y keeps its local undo baseline.
        var historyIDs = Set(actual.map(\.id))
        for change in canonical where snapshot.clipWriters[change.id]?.author != role { historyIDs.insert(change.id) }
        let canonicalMap = Dictionary(uniqueKeysWithValues: snapshot.clips.map { ($0.id, $0) })
        let historyChanges = historyIDs.map { id in
            LiveLANClipChange(id: id, before: clips.first { $0.id == id }, after: canonicalMap[id])
        }
        if !historyChanges.isEmpty { patchClipHistory(historyChanges) }
        if gain != desiredGain || (oldGain != snapshot.gain && snapshot.gainWriter?.author != role) {
            patchGainHistory(snapshot.gain)
        }
        // As with clips, don't let local undo reverse the peer's changes or a rejected
        // conflicting write. Keep independent still-pending mixer moves undoable.
        var historyMixIDs = Set(actualMix.map(\.trackID))
        for change in canonicalMix where snapshot.mixWriters?[change.trackID]?.author != role {
            historyMixIDs.insert(change.trackID)
        }
        let historyMix = historyMixIDs.compactMap { id -> LiveLANMixChange? in
            guard let before = mixes[id], let after = snapshot.mixes?[id] else { return nil }
            return .init(trackID: id, before: before, after: after)
        }
        if !historyMix.isEmpty { patchMixHistory(historyMix) }
        state = snapshot
        applyClips(actual, patchUndo: false)
        applyMix(actualMix, patchUndo: false)
        mixes = predicted.mixes ?? [:]
        clips = predicted.clips
        if gain != desiredGain { applyGain(desiredGain, patchUndo: false) }
        transportWork?.cancel(); transportWork = nil; transportGeneration = UUID(); pendingTransport = nil
        if let last = outstanding.reversed().first(where: { if case .transport = $0 { return true }; return false }),
           case .transport(let playing, _) = last { transportIntent = playing }
        else { transportIntent = snapshot.transport.playing }
        if let reason { status = reason; session.flash("LIVE · RESYNCED HOST STATE") }
    }

    /// Patch only changed targets into every prior local snapshot and in-progress gesture.
    /// An Undo that predates the peer's new clip cannot delete it. A peer modifying the same
    /// clip deliberately supersedes this iPad's earlier whole-clip edit. No shared global undo.
    private func patchLocalHistory(_ change: (inout Project) -> Void) {
        guard let session else { return }
        session.history.patchAll(change)
        if var before = session.gestureBefore { change(&before); session.gestureBefore = before }
        if var before = session.liveEditBase { change(&before); session.liveEditBase = before }
    }

    private func patchClipHistory(_ changes: [LiveLANClipChange]) {
        guard let manifest, let id = proofProjectID else { return }
        patchLocalHistory { p in
            guard p.id == id else { return }
            LiveLANClip.overlay(changes, in: &p, manifest: manifest)
        }
    }

    private func patchMixHistory(_ changes: [LiveLANMixChange]) {
        guard let id = proofProjectID else { return }
        patchLocalHistory { p in
            guard p.id == id else { return }
            for change in changes { p.update(change.trackID) { change.after.apply(to: &$0) } }
        }
    }

    private func applyMix(_ changes: [LiveLANMixChange], patchUndo: Bool) {
        guard !changes.isEmpty, hasProof, let session, let manifest, let projectID = proofProjectID else { return }
        applying = true
        defer { applying = false }
        if patchUndo { patchMixHistory(changes) }
        let previous = mixes
        for change in changes { mixes[change.trackID] = change.after }
        var visualProject = session.project
        guard visualProject.id == projectID else { return }
        for change in changes { visualProject.update(change.trackID) { change.after.apply(to: &$0) } }
        let hasDrag = session.liveEditBase != nil || session.gestureBefore != nil
        if hasDrag && (previous != mixes || visualProject != session.project) {
            var engineProject = visualProject
            for id in manifest.trackIDs {
                let lane = clips.filter { manifest.trackID(for: $0) == id }.map(\.model)
                engineProject.update(id) { $0.regions = lane }
            }
            session.commit(engineProject)
            if visualProject != session.project { session.project = visualProject; session.gesture.touched() }
        } else if visualProject != session.project {
            session.commit(visualProject)
        }
    }

    private func patchGainHistory(_ value: Double) {
        guard let manifest, let id = proofProjectID else { return }
        patchLocalHistory { p in
            guard p.id == id else { return }
            p.update(manifest.track) { t in
                if let index = t.rack.slot(withInstance: manifest.trim)?.index {
                    t.rack.slots[index]?.parameters[TrimProcessor.P.output] = value
                }
            }
        }
    }

    private func applyClips(_ changes: [LiveLANClipChange], patchUndo: Bool) {
        guard !changes.isEmpty, hasProof, let session, let manifest, let projectID = proofProjectID else { return }
        func patch(_ p: inout Project) {
            guard p.id == projectID else { return }
            LiveLANClip.overlay(changes, in: &p, manifest: manifest)
        }
        applying = true
        defer { applying = false }
        if patchUndo { patchClipHistory(changes) }
        // The local project may hold a provisional drag on a different clip. Advance only the
        // accepted IDs in the committed collaboration projection, then overlay those same IDs
        // into the current visual project. A remote engine commit must play the committed
        // projection, not an unrelated screen-only drag. Keep that drag visible until it ends.
        let previous = clips
        LiveLANRules.overlayAccepted(changes, on: &clips)
        var visualProject = session.project
        patch(&visualProject)
        let hasDrag = session.liveEditBase != nil || session.gestureBefore != nil
        // A peer may commit exactly the value already visible under this iPad's finger.
        // The visual comparison alone is then equal, but the render still owns the prior
        // committed value. Apply the canonical change even in that same-result case.
        if hasDrag && (previous != clips || visualProject != session.project) {
            var engineProject = visualProject
            for id in manifest.trackIDs {
                let lane = clips.filter { manifest.trackID(for: $0) == id }.map(\.model)
                engineProject.update(id) { $0.regions = lane }
            }
            session.commit(engineProject)
            if visualProject != session.project { session.project = visualProject; session.gesture.touched() }
        } else if visualProject != session.project {
            session.commit(visualProject)
        }
    }

    private func applyGain(_ value: Double, patchUndo: Bool) {
        guard hasProof, let session, let manifest else { return }
        applying = true
        defer { applying = false }
        if patchUndo { patchGainHistory(value) }
        if gain != value {
            session.setParameter(instance: manifest.trim, TrimProcessor.P.output, value: value)
        }
        gain = value
    }

    private func applyTransport(_ transport: LiveLANTransport) {
        guard hasProof else { return }
        let localTime: Double
        if role == .host { localTime = transport.hostTime }
        else if let time = clock.localTime(forHostTime: transport.hostTime) { localTime = time }
        else { pendingTransport = transport; return }
        transportWork?.cancel()
        let generation = UUID()
        transportGeneration = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.transportGeneration == generation, self.hasProof, let session = self.session else { return }
            self.transportWork = nil
            self.applying = true
            defer { self.applying = false }
            let hostTime = self.role == .host ? self.now : self.now + (self.clock.offset ?? 0)
            let beat = transport.position(atHostTime: hostTime, tempo: self.manifest?.tempo ?? LiveLANRules.tempo)
            if transport.playing && beat < LiveLANRules.maxBeats && (!self.internet || !self.connected || self.bothReady) {
                session.play(fromBeat: beat)
            } else {
                session.stop()
                session.locate(beats: beat)
                self.transportIntent = false
            }
        }
        transportWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, localTime - now), execute: work)
    }
}
