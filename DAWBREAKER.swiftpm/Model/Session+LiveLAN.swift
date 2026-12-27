// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// This first milestone shares ordinary MIDI notes/clips and one actual stock TRIM control.
// Round-tripping a Region must be lossless: an unsupported edit ends the proof, keeping the
// local tape, rather than destroying or silently approximating advanced data on the other iPad.
extension LiveLANNote {
    init(_ n: MidiNote) {
        self.init(id: n.id, pitch: n.pitch, beat: n.startBeats, length: n.lengthBeats,
                  velocity: n.velocity, muted: n.muted, channel: n.channel)
    }
    var model: MidiNote {
        MidiNote(id: id, pitch: pitch, startBeats: beat, lengthBeats: length, velocity: velocity,
                 muted: muted, channel: channel)
    }
}
extension LiveLANClip {
    init?(_ r: Region) {
        guard r.kind == .midi else { return nil }
        self.init(id: r.id, name: r.name, start: r.startBeats, length: r.lengthBeats,
                  offset: r.offsetBeats, looped: r.looped, loopLength: r.loopLengthBeats,
                  muted: r.muted, notes: r.notes.map(LiveLANNote.init))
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
}

extension Session {
    func showLiveLAN() {
        if liveLAN == nil { liveLAN = LiveLANController(session: self) }
        liveLANWindowOpen = true
    }

    /// A fresh tape on each device, never a remote overwrite of an existing song. IDs of the
    /// collaboration targets are shared; the project file's own id and name remain local.
    func makeLiveLANProof(_ manifest: LiveLANManifest, _ state: LiveLANState) -> Project? {
        guard manifest.valid, state.valid,
              !waitsForExport("LIVE"), !takeInProgress else { return nil }
        let name = ProjectRename.firstFree("DAWBREAKER LIVE", takenStems: store.projectStems())
        var p = Project.new(name: name)
        p.tempo = LiveLANRules.tempo
        var track = Track(name: "LIVE MIDI", kind: .midi)
        track.id = manifest.track
        // A nil MS26 state inherits the device's last-used mono/poly preference. Use the same
        // original INIT patch and fixed voice mode on both peers, without mutating preferences.
        let values = AudioEngineHost.initValues()
        let stockState = AudioEngineHost.PluginState(values: values, initialValues: values, cables: [],
            sequencer: .initPattern, presetID: nil, presetName: "INIT", polyphonic: true,
            hostSync: true, sequencerRunning: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(stockState) else { return nil }
        track.instrument = InstrumentSlot(instanceID: manifest.instrument, source: Session.defaultInstrument,
                                          auState: data)
        guard (try? track.rack.load(typeID: TrimProcessor.descriptor.typeID, into: 0)) != nil else { return nil }
        track.rack.slots[0]?.instanceID = manifest.trim
        track.rack.slots[0]?.bypassed = false
        track.rack.slots[0]?.parameters[TrimProcessor.P.output] = state.gain
        track.rack.chainBypassed = false
        track.regions = state.clips.map(\.model)
        p.tracks = [track]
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
    private var link: LiveLANLink?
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
    var playingIntent: Bool? {
        guard hasProof, !applying, role == .host || ready else { return nil }
        let waiting = transportWork != nil || pending.values.contains { if case .transport = $0 { return true }; return false }
        return waiting ? transportIntent : nil
    }

    private func attachLink() -> LiveLANLink {
        let link = LiveLANLink()
        self.link = link
        link.onRooms = { [weak self] in self?.rooms = $0 }
        link.onConnection = { [weak self] in self?.connectionChanged($0) }
        link.onMessage = { [weak self] in self?.receive($0) }
        link.onError = { [weak self] reason in
            self?.connecting = false
            self?.status = reason
        }
        return link
    }

    func host() {
        guard role == nil, let session, !session.takeInProgress, !session.waitsForExport("LIVE") else {
            status = "Stop recording or rendering before starting LIVE."; return
        }
        let manifest = LiveLANManifest()
        let authority = LiveLANAuthority(manifest: manifest)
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
        guard link?.invite(room: room, code: code) == true else {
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
        session.saveBeforeLeaving()
        guard session.lastSaveError == nil else {
            status = "The current tape could not be saved. Resolve that before joining LIVE."; return false
        }
        proofProjectID = project.id
        session.startSong(project)
        session.loadDeferredPlugins(manifest.track)
        clips = state.clips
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
        link?.close(); link = nil
        if wasProof {
            session?.stop()
            if save { session?.save() }
        }
        role = nil; manifest = nil; authority = nil; proofProjectID = nil; baseline = nil
        scopeWork?.cancel(); scopeWork = nil
        expectedRoom = nil; roomID = nil; code = ""; rooms = []
        connected = false; ready = false; peerReady = false; connecting = false
        state = LiveLANState(); clips = []; gain = -12; pending.removeAll()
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
        guard project.id == proofProjectID, project.tracks.count == 1,
              let t = project.track(manifest.track), t.kind == .midi,
              t.instrument?.instanceID == manifest.instrument,
              let slotIndex = t.rack.slot(withInstance: manifest.trim)?.index else { return nil }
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
        p.update(manifest.track) {
            $0.regions = []
            $0.rack.slots[slotIndex]?.parameters[TrimProcessor.P.output] = -12
        }
        return p
    }

    private func projection(_ p: Project, manifest: LiveLANManifest) -> (clips: [LiveLANClip], gain: Double)? {
        guard let baseline, fingerprint(p, manifest: manifest) == baseline,
              let track = p.track(manifest.track), let slot = track.rack.slot(withInstance: manifest.trim)?.slot,
              let value = slot.parameters[TrimProcessor.P.output], LiveLANRules.gain(value) else { return nil }
        let clips = track.regions.compactMap(LiveLANClip.init)
            .sorted { a, b in a.start == b.start ? a.id.uuidString < b.id.uuidString : a.start < b.start }
        guard clips.count == track.regions.count, LiveLANRules.validClips(clips) else { return nil }
        return (clips, value)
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
            }
        }
        scopeWork = work
        DispatchQueue.main.async(execute: work)
    }

    func nativeStockTouched() {
        guard !applying, hasProof, let manifest, let session, let baseline else { return }
        let initial = baseline.track(manifest.track)?.instrument?.auState
        let current = session.engine.stockInstance(for: manifest.instrument)?.stateData()
        if current != initial {
            leave(reason: "Instrument changes are not shared in this proof. Your tape is now local.")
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
        guard !changes.isEmpty || newGain else { return }
        guard role == .host || ready else {
            leave(reason: "Kept your disconnected edit locally. Join again for a fresh host copy.")
            return
        }
        clips = next.clips
        if !changes.isEmpty { submit(.clips(changes)) }
        if newGain, hasProof { gain = next.gain; queueGain(next.gain, immediately: true) }
    }

    func parameterChanged(instance: UUID, id: ParameterID, value: Double) {
        guard !applying, hasProof, let manifest else { return }
        guard instance == manifest.trim, id == TrimProcessor.P.output, LiveLANRules.gain(value) else {
            leave(reason: "Only TRIM Output is shared in this proof. Your tape is now local.")
            return
        }
        guard role == .host || ready else {
            leave(reason: "Kept your disconnected knob edit locally."); return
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
        if connected && !bothReady {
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
        guard ready, connected, pending.count < 256 else {
            leave(reason: "LIVE connection overloaded. Your local tape was kept."); return
        }
        pending[sequence] = operation
        if link?.send(.request(request)) != true {
            leave(reason: "Could not send LIVE edit. Your local tape was kept.")
        }
    }

    private func accept(_ request: LiveLANRequest, from author: LiveLANAuthor) {
        guard var authority else { return }
        let result = authority.accept(request, from: author, now: now)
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
        if link?.send(.snapshot(manifest: manifest, state: state, guestWatermark: authority?.guestWatermark ?? 0,
                                reason: reason)) != true {
            leave(reason: "Could not send LIVE snapshot; local tape was kept.")
        }
    }

    private func connectionChanged(_ on: Bool) {
        connecting = false
        connected = on
        peerReady = false
        if on {
            if role == .host {
                ready = true
                status = "Peer connected. Synchronizing the two transport clocks…"
                sendSnapshot(reason: nil)
            } else {
                status = "Receiving the host's proof…"
            }
            return
        }
        let hadUnsent = queuedGain != nil || !pending.isEmpty || clips != state.clips || gain != state.gain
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
            status = "Disconnected. The second iPad can select this room and join again."
        } else {
            ready = false
            // Unacknowledged guest edits are kept as a separate tape if they exist. A reconnect
            // will create a new local copy instead of silently discarding those local changes.
            if hadUnsent {
                proofProjectID = nil
                session?.save()
            }
            pending.removeAll()
            status = "Disconnected. Rejoin the same room to receive the host's current state."
        }
    }

    private func receive(_ message: LiveLANWire) {
        guard connected, let role else { return }
        switch message {
        case .request(let request):
            if role == .host { accept(request, from: .guest) }
        case .resync(let room):
            if role == .host, room == manifest?.room { sendSnapshot(reason: nil) }
        case .ready(let room):
            guard role == .host, room == manifest?.room else { return }
            peerReady = true
            status = "Connected · 2 iPads · shared MIDI, TRIM Output and transport."
        case .snapshot(let manifest, let state, let watermark, let reason):
            guard role == .guest, manifest.room == expectedRoom, manifest.valid, state.valid,
                  watermark <= sequence, self.manifest == nil || self.manifest == manifest else { return }
            let first = !hasProof
            if first, !startProof(manifest, state) { leave(reason: status); return }
            self.manifest = manifest
            self.roomID = manifest.room
            reconcile(state, guestWatermark: watermark, reason: reason)
            guard hasProof, self.role == .guest else { return }
            if clock.offset == nil {
                status = "Synchronizing the iPads' transport clocks…"
                pingRemaining = 4
                sendPing()
            } else {
                announceGuestReady(reason: reason)
                if !hasPendingTransport { applyTransport(state.transport) }
            }
        case .event(let event):
            guard role == .guest, let manifest else { return }
            switch state.receive(event, in: manifest.room) {
            case .duplicate: return
            case .needsSnapshot:
                ready = false
                if link?.send(.resync(manifest.room)) != true { leave(reason: "LIVE resync failed. Local copy kept.") }
            case .applied:
                if event.author == .guest { pending[event.sequence] = nil }
                apply(event, localAuthor: .guest)
            }
        case .ping(let sent):
            guard role == .host, sent.isFinite, sent >= 0 else { return }
            let received = now
            _ = link?.send(.pong(sent: sent, hostReceived: received, hostSent: now))
        case .pong(let sent, let received, let sentHost):
            guard role == .guest, pingSent == sent else { return }
            clock.observe(sent: sent, hostReceived: received, hostSent: sentHost, received: now)
            pingSent = nil
            pingRemaining -= 1
            if pingRemaining > 0 { sendPing() }
            else if clock.offset != nil {
                announceGuestReady(reason: nil)
                let current = pendingTransport ?? state.transport
                pendingTransport = nil
                if !hasPendingTransport { applyTransport(current) }
            } else {
                leave(reason: "Clock synchronization failed. Retry the room on the same Wi-Fi.")
            }
        }
    }

    private var hasPendingTransport: Bool {
        pending.values.contains { if case .transport = $0 { return true }; return false }
    }

    private func announceGuestReady(reason: String?) {
        guard let room = manifest?.room, link?.send(.ready(room)) == true else {
            leave(reason: "Could not confirm transport sync. Local tape kept."); return
        }
        ready = true
        peerReady = true
        if reason == nil { status = "Connected · 2 iPads · shared MIDI, TRIM Output and transport." }
    }

    private func sendPing() {
        guard connected else { return }
        let time = now
        pingSent = time
        guard link?.send(.ping(time)) == true else { leave(reason: "LIVE clock exchange interrupted."); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.pingSent == time, self.connected else { return }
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
        state = snapshot
        applyClips(actual, patchUndo: false)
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
            p.update(manifest.track) { LiveLANClip.overlay(changes, on: &$0.regions) }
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
            p.update(manifest.track) { track in
                LiveLANClip.overlay(changes, on: &track.regions)
            }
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
            engineProject.update(manifest.track) { $0.regions = clips.map(\.model) }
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
            let beat = transport.position(atHostTime: hostTime)
            if transport.playing && beat < LiveLANRules.maxBeats {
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
