// Linux-only stand-ins for the Session/Apple boundaries. tools/livelan/check.sh concatenates
// the actual coordinator plus actual UndoHistory and this harness into one temporary source,
// exposing private methods only in that executable. No/test-only hooks ship in the iOS app.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
struct ParameterID: Hashable { var raw: String }
enum TrimProcessor {
    enum P { static let output = ParameterID(raw: "trim.output") }
    struct Descriptor { var typeID = "danger.trim" }
    static let descriptor = Descriptor()
}
struct RackSlot: Equatable {
    var instanceID = UUID()
    var bypassed = false
    var parameters: [ParameterID: Double] = [:]
}
struct Rack: Equatable {
    var slots: [RackSlot?] = [nil]
    var chainBypassed = true
    mutating func load(typeID: String, into index: Int) throws -> RackSlot {
        let slot = RackSlot(parameters: [TrimProcessor.P.output: 0])
        slots[index] = slot
        return slot
    }
    func slot(withInstance id: UUID) -> (index: Int, slot: RackSlot)? {
        for (i, slot) in slots.enumerated() { if let slot, slot.instanceID == id { return (i, slot) } }
        return nil
    }
}
struct MS26SequencerSnapshot: Codable {
    static let initPattern = MS26SequencerSnapshot()
}
enum AudioEngineHost {
    static func initValues() -> [Float] { [0, 1] }
    struct PluginState: Codable {
        var values: [Float]
        var initialValues: [Float]
        var cables: [Int]
        var sequencer: MS26SequencerSnapshot
        var presetID: UUID?
        var presetName: String
        var polyphonic: Bool
        var hostSync: Bool
        var sequencerRunning: Bool
    }
}
struct InstrumentSlot: Equatable {
    var instanceID: UUID
    var source: String
    var auState: Data? = nil
}
enum TrackKind: Equatable { case audio, midi, bus, master }
enum TrackOutput: Equatable { case automatic, stereo, none }
enum PanMode: Equatable { case balance, stereoPan }
struct Track: Equatable {
    var id = UUID()
    var name: String
    var kind: TrackKind
    var instrument: InstrumentSlot?
    var rack = Rack()
    var regions: [Region] = []
    var icon: String?
    var color = TrackColor.amber
    var laneHeight = 60.0
    var stackCollapsed = false
    var testSignal = false
    var solo = false
    var stackKind: Int? = nil
    var stackParentID: UUID? = nil
    var sequencer: Int? = nil
    var seqLane: Int? = nil
    var frozenClipID: UUID? = nil
    var internalMidiIn: UUID? = nil
    var trackOff = false
    var soloSafe = false
    var output: TrackOutput = .automatic
    var sendLevels: [Double] = [0, 0, 0]
    var inputTrimDecibels: Double = 0
    var faderDecibels: Double = 0
    var pan: Double = 0
    var mute = false
    var panMode: PanMode = .balance
    var stereoWidth: Double = 1
}
struct TrackWindows: Equatable {}
struct QuickControlPicks: Equatable {}
enum LaneHeights { static let standard = 60.0 }
struct TimeSignature: Equatable { var beatsPerBar = 4; var beatUnit = 4 }
struct Project: Equatable {
    var id = UUID()
    var name = "Original original tape"
    var tempo = 120.0
    var timeSignature = TimeSignature()
    var tracks: [Track] = []
    var buses = [Track(name: "Bus", kind: .bus)]
    var master = Track(name: "Master", kind: .master)
    var view: Int?
    var windows = TrackWindows()
    var quickControls = QuickControlPicks()
    var ghostHiddenTrackIDs: Set<UUID> = []
    var patternFocusID: UUID?
    var laneHeight = LaneHeights.standard
    var colorStep = 0
    var monitorLevel = 0.9
    var tuning = 440.0
    static func new(name: String) -> Project { Project(name: name) }
    var allChannels: [Track] { tracks + buses + [master] }
    func track(_ id: UUID) -> Track? { allChannels.first { $0.id == id } }
    mutating func update(_ id: UUID, _ modify: (inout Track) -> Void) {
        if let i = tracks.firstIndex(where: { $0.id == id }) { modify(&tracks[i]); return }
        if let i = buses.firstIndex(where: { $0.id == id }) { modify(&buses[i]); return }
        if master.id == id { modify(&master) }
    }
}
enum ProjectRename {
    static func firstFree(_ name: String, takenStems: [String]) -> String { name + " " + String(takenStems.count + 1) }
}
struct Store { func projectStems() -> [String] { [] } }
struct Gesture { func touched() {} }
struct Stock { func stateData() -> Data? { nil } }
struct Engine { func stockInstance(for id: UUID) -> Stock? { Stock() } }
final class Session {
    static let defaultInstrument = "ms26"
    var project = Project()
    var rendered = Project()
    var liveLAN: LiveLANController?
    var liveLANWindowOpen = false
    var selectedRegionID: UUID?
    var selectedChannelID: UUID?
    let store = Store()
    let history = UndoHistory()
    let engine = Engine()
    let gesture = Gesture()
    var takeInProgress = false
    var lastSaveError: String?
    var gestureBefore: Project?
    var liveEditBase: Project?
    var playheadBeats = 0.0
    var saved: [Project] = []
    var saveSucceeds = true
    func waitsForExport(_ what: String) -> Bool { false }
    func startSong(_ p: Project) {
        liveLAN?.beforeStartingAnotherProject()
        history.clear()
        commit(p)
    }
    func commit(_ p: Project) {
        project = p
        rendered = p
        liveLAN?.projectCommitted()
    }
    func edit(_ label: String, _ f: (inout Project) -> Void) {
        let before = liveEditBase ?? gestureBefore ?? project
        liveEditBase = nil; gestureBefore = nil
        var p = project
        f(&p)
        guard p != before else { return }
        history.push(before, label: label)
        commit(p)
    }
    @discardableResult func save() -> Bool {
        guard saveSucceeds else { lastSaveError = "Fixture storage unavailable"; return false }
        saved.append(project); lastSaveError = nil; return true
    }
    func saveBeforeLeaving() -> Bool { save() }
    func stop() {}
    func play(fromBeat: Double?) {}
    func locate(beats: Double) { playheadBeats = beats }
    func loadDeferredPlugins(_ id: UUID) {}
    func flash(_ message: String) {}
    func select(_ id: UUID?) {}
    func openPluginWindow(_ id: UUID) {}
    func setParameter(instance id: UUID, _ parameter: ParameterID, value: Double) {
        if let track = project.tracks.first(where: { $0.rack.slot(withInstance: id) != nil }) {
            func patch(_ p: inout Project) {
                p.update(track.id) { t in
                    if let i = t.rack.slot(withInstance: id)?.index { t.rack.slots[i]?.parameters[parameter] = value }
                }
            }
            patch(&project); patch(&rendered)
            liveLAN?.parameterChanged(instance: id, id: parameter, value: value)
        }
    }
    func cancelLiveFixture() {
        if let base = liveEditBase { project = base; liveEditBase = nil }
    }
}
final class LiveLANLink: LiveLink {
    struct Room: Identifiable { var id: UUID }
    var onRooms: ([Room]) -> Void = { _ in }
    var onConnection: (Bool) -> Void = { _ in }
    var onMessage: (LiveLANWire) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    var sent: [LiveLANWire] = []
    func host(room: UUID, code: String) {}
    func browse() {}
    func close() {}
    func invite(room: UUID, code: String) -> Bool { true }
    func send(_ message: LiveLANWire) -> Bool { sent.append(message); return true }
}

final class LiveInternetLink: LiveLink {
    static var configuredEndpoint: URL? = URL(string: "wss://example.test")
    static func makeHost(endpoint: URL, room: UUID, access: String) -> (LiveInternetLink, String)? {
        let next = LiveInternetLink(); next.invitationRoom = room; return (next,"fixture")
    }
    static func makeGuest(endpoint: URL, invite: String) throws -> LiveInternetLink { LiveInternetLink() }
    var invitationRoom = UUID()
    var comparisonFingerprint = "fixture"
    var onConnection: (Bool) -> Void = { _ in }
    var onMessage: (LiveLANWire) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    var onApproval: (String?, Data?) -> Void = { _,_ in }
    var onStatus: (String) -> Void = { _ in }
    var onEnded: (String) -> Void = { _ in }
    var sent: [LiveLANWire] = []
    func connect() {}
    func approve(_ digest: Data) {}
    func reject(_ digest: Data) {}
    func send(_ wire: LiveLANWire) -> Bool { sent.append(wire); return true }
    func close() {}
}
extension LiveLANController {
    static func runControllerChecks(_ check: (Bool, String) -> Void) {
        func fixtureClip(_ start: Double, pitch: Int) -> LiveLANClip {
            let note = LiveLANNote(id: UUID(), pitch: pitch, beat: 0, length: 1, velocity: 84, muted: nil, channel: nil)
            return LiveLANClip(id: UUID(), name: "Note", start: start, length: 4, offset: 0,
                               looped: false, loopLength: 0, muted: false, notes: [note])
        }
        let x = fixtureClip(0, pitch: 60), y = fixtureClip(4, pitch: 62)
        // Host a real selected-source MIDI copy through the same public controller action.
        let sourceSession = Session()
        var sourceTrack = Track(name: "Source MIDI", kind: .midi)
        sourceTrack.regions = [x.model, y.model]
        sourceSession.project.tempo = 93
        sourceSession.project.tracks = [sourceTrack]
        sourceSession.selectedChannelID = sourceTrack.id
        let source = sourceSession.project
        let seededHost = LiveLANController(session: sourceSession)
        sourceSession.liveLAN = seededHost
        seededHost.host(copySelectedMIDI: true)
        check(seededHost.role == .host && sourceSession.project.id != source.id && sourceSession.saved.contains(source),
              "Host selected MIDI copy saves original and creates new project")
        check(sourceSession.project.tempo == 93 && sourceSession.project.tracks.first?.regions == [x.model, y.model],
              "Host copy retains original tempo and exact editable MIDI identifiers")
        if let room = seededHost.roomID, let link = seededHost.link as? LiveLANLink {
            link.onConnection(true)
            let seededSession = Session(), seededGuest = LiveLANController(session: seededSession)
            seededSession.liveLAN = seededGuest
            seededGuest.role = .guest; seededGuest.expectedRoom = room
            let guestLink = LiveLANLink()
            seededGuest.bindLink(guestLink); guestLink.onConnection(true)
            if let packet = link.sent.first(where: { if case .seededSnapshot = $0 { return true }; return false }) {
                guestLink.onMessage(packet)
                check(seededSession.project.tempo == 93 && seededSession.project.tracks.first?.regions == [x.model, y.model],
                      "Guest receives seeded snapshot as exact editable 93 BPM local tape")
                check(seededGuest.manifest == seededHost.manifest && seededGuest.state == seededHost.state,
                      "Host and guest share consistent canonical identifiers and initial revision")
            } else { check(false, "Host must transmit explicit seeded wire snapshot") }
            seededGuest.leave()
        } else { check(false, "Selected MIDI host creates room and link") }
        seededHost.leave()
        let unsupportedSession = Session()
        sourceTrack.regions[0].notes[0].chance = 0.25
        unsupportedSession.project.tracks = [sourceTrack]
        unsupportedSession.selectedChannelID = sourceTrack.id
        let unsupportedSource = unsupportedSession.project
        let unsupportedHost = LiveLANController(session: unsupportedSession)
        unsupportedSession.liveLAN = unsupportedHost
        unsupportedHost.host(copySelectedMIDI: true)
        check(unsupportedHost.role == nil && unsupportedSession.project == unsupportedSource && unsupportedSession.saved.isEmpty,
              "Unsupported region refuses the entire source without switching or saving")
        let meterSession = Session()
        meterSession.project.tracks = source.tracks
        meterSession.project.timeSignature.beatsPerBar = 3
        meterSession.selectedChannelID = sourceTrack.id
        let meterHost = LiveLANController(session: meterSession)
        meterHost.host(copySelectedMIDI: true)
        check(meterHost.role == nil && meterSession.saved.isEmpty, "Non-4/4 source is refused before project mutation")
        // Exercise the public multi-track action rather than bypassing the coordinator.
        // Source and proof remain different tapes, but their bounded shared IDs stay intact.
        let multiSession = Session()
        var first = Track(name: "Keys", kind: .midi)
        var second = Track(name: "Bass", kind: .midi)
        first.regions = [x.model]; second.regions = [y.model]
        first.faderDecibels = -8; first.pan = -0.25
        second.inputTrimDecibels = 4; second.panMode = .stereoPan; second.stereoWidth = 0.5
        second.mute = true
        multiSession.project.tempo = 88
        multiSession.project.tracks = [first, second]
        let beforeMulti = multiSession.project
        let multiHost = LiveLANController(session: multiSession)
        multiSession.liveLAN = multiHost
        multiHost.host(copyMIDIProject: true)
        check(multiHost.role == .host && multiSession.project.id != beforeMulti.id && multiSession.saved.contains(beforeMulti),
              "Multi-track host saves the original before establishing a new proof")
        check(multiSession.project.tracks.map(\.id) == [first.id, second.id] && multiSession.project.tempo == 88,
              "Both track identifiers, order, and project tempo retained")
        check(multiSession.project.tracks.map(\.regions) == [first.regions, second.regions],
              "Distinct track clips and editable native IDs retained")
        check(multiSession.project.track(first.id).map(LiveLANMix.init) == LiveLANMix(first)
              && multiSession.project.track(second.id).map(LiveLANMix.init) == LiveLANMix(second),
              "Initial direct mixer state round-trips both lanes")
        if let room = multiHost.roomID, let link = multiHost.link as? LiveLANLink {
            link.onConnection(true)
            let multiGuestSession = Session()
            let multiGuest = LiveLANController(session: multiGuestSession)
            multiGuestSession.liveLAN = multiGuest
            multiGuest.role = .guest; multiGuest.expectedRoom = room
            let multiGuestLink = LiveLANLink()
            multiGuest.bindLink(multiGuestLink); multiGuestLink.onConnection(true)
            if let packet = link.sent.first(where: { if case .multiSnapshot = $0 { return true }; return false }) {
                multiGuestLink.onMessage(packet)
                check(multiGuest.state == multiHost.state && multiGuest.manifest == multiHost.manifest,
                      "Nearby multi-snapshot installs exact authority state")
                check(multiGuestSession.project.tracks.map(\.id) == [first.id, second.id]
                      && multiGuestSession.project.tracks.map(\.regions) == [first.regions, second.regions],
                      "Guest receives both editable lanes on its own tape")
                // Seed the deterministic clock/ready boundary after testing the real snapshot.
                multiGuest.ready = true; multiGuest.connected = true; multiHost.ready = true
                multiGuestSession.edit("Bass fader") { p in p.update(second.id) { $0.faderDecibels = -14 } }
                let guestMixRequest = multiGuestLink.sent.compactMap { wire -> LiveLANRequest? in
                    if case .request(let request) = wire, case .mix = request.operation { return request }
                    return nil
                }.last
                if let guestMixRequest {
                    multiHost.accept(guestMixRequest, from: .guest)
                    if let event = link.sent.last(where: { if case .event = $0 { return true }; return false }) {
                        multiGuest.receive(event)
                    } else { check(false, "Host must broadcast accepted mix event") }
                    check(multiSession.project.track(second.id)?.faderDecibels == -14
                          && multiGuestSession.project.track(second.id)?.faderDecibels == -14
                          && multiGuest.state == multiHost.state && multiGuest.pending.isEmpty,
                          "Actual guest mix commit converges with host")
                } else { check(false, "Guest mixer edit must produce a scoped wire delta") }
                // Local undoable clip move on the first track, then independent peer merge.
                multiSession.edit("Move keys across lanes") { p in
                    p.update(first.id) { $0.regions.removeAll { $0.id == x.id } }
                    p.update(second.id) { $0.regions.append(x.model) }
                }
                if let event = link.sent.last(where: { if case .event = $0 { return true }; return false }) {
                    multiGuest.receive(event)
                }
                check(multiSession.project.track(first.id)?.regions.isEmpty == true
                      && multiGuestSession.project.track(first.id)?.regions.isEmpty == true
                      && multiGuestSession.project.track(second.id)?.regions.contains(where: { $0.id == x.id }) == true,
                      "Cross-track move preserves the original clip ID exactly once")
                let beforeUndo = multiGuestSession.history.undo(current: multiGuestSession.project)
                check(beforeUndo?.track(second.id)?.faderDecibels == second.faderDecibels
                      && beforeUndo?.track(second.id)?.regions.contains(where: { $0.id == x.id }) == true,
                      "Undo guest mix does not reverse host cross-track move")
            } else { check(false, "Nearby multi copy must use explicit multi snapshot case") }
            multiGuest.leave()
        } else { check(false, "Multi-track host establishes Nearby room and link") }
        multiHost.leave()
        // Refuse topology/routing losses and a failed save without opening a new local tape.
        for kind in 0..<5 {
            let blocked = Session()
            var a = first
            var b = second
            switch kind {
            case 0: b.kind = .audio
            case 1: b.sendLevels[0] = 0.1
            case 2: b.stackParentID = a.id
            case 3: a.regions[0].notes[0].chance = 0.25
            default: blocked.saveSucceeds = false
            }
            blocked.project.tracks = [a, b]
            let original = blocked.project
            let candidate = LiveLANController(session: blocked)
            blocked.liveLAN = candidate
            candidate.host(copyMIDIProject: true)
            check(candidate.role == nil && blocked.project == original && blocked.saved.isEmpty,
                  "Unsupported or unsaved multi tape refuses without data loss: case \(kind)")
        }
        let internetSession = Session()
        internetSession.project = beforeMulti
        let internetMulti = LiveLANController(session: internetSession)
        internetSession.liveLAN = internetMulti
        internetMulti.hostInternet(access: "fixture", copyMIDIProject: true)
        if let link = internetMulti.link as? LiveInternetLink {
            link.onConnection(true)
            check(link.sent.contains { if case .internetMultiSnapshot = $0 { return true }; return false },
                  "Internet host selects explicit multi-snapshot through the existing secure link")
        } else { check(false, "Internet multi host establishes link") }
        internetMulti.leave()
        var editedX = x; editedX.notes[0].pitch = 64
        let manifest = LiveLANManifest()
        var authority = LiveLANAuthority(manifest: manifest)
        _ = authority.accept(.init(room: manifest.room, sequence: 1, operation: .clips([
            .init(id: x.id, before: nil, after: x), .init(id: y.id, before: nil, after: y)
        ])), from: .host, now: 100)
        let blockedSession = Session()
        let blockedOriginal = blockedSession.project
        let blockedController = LiveLANController(session: blockedSession)
        blockedSession.liveLAN = blockedController
        blockedSession.saveSucceeds = false
        check(!blockedController.startProof(manifest, authority.state), "Failed local save blocks LIVE proof creation")
        check(blockedSession.project == blockedOriginal && blockedSession.saved.isEmpty && blockedSession.lastSaveError != nil,
              "Failed save retains original tape and its error without claiming success")
        let session = Session()
        let original = session.project
        let controller = LiveLANController(session: session)
        session.liveLAN = controller
        check(controller.startProof(manifest, authority.state), "Actual controller starts independent proof")
        check(session.project.id != original.id && session.saved.contains(original), "Original saved; proof ID is new")
        controller.manifest = manifest
        controller.authority = authority
        controller.state = authority.state
        controller.sequence = 1
        controller.role = .host; controller.ready = true
        // Drag Y only on screen, then receive a remote accepted edit of X.
        session.liveEditBase = session.project
        session.project.update(manifest.track) { t in t.regions[t.regions.firstIndex { $0.id == y.id }!].startBeats = 12 }
        controller.accept(.init(room: manifest.room, sequence: 1, operation: .clips([
            .init(id: x.id, before: x, after: editedX)
        ])), from: .guest)
        check(session.project.track(manifest.track)?.regionFixture(y.id)?.startBeats == 12, "Controller remote X does not overwrite provisional Y")
        check(session.rendered.track(manifest.track)?.regionFixture(y.id)?.startBeats == 4, "Controller remote commit renders only canonical Y")
        check(session.rendered.track(manifest.track)?.regionFixture(x.id)?.notes.first?.pitch == 64, "Controller commits remote audible X")
        session.cancelLiveFixture()
        check(session.project == session.rendered, "Controller remote commit + local drag cancellation leaves model/render identical")
        // A peer commits the same result already visible under a local finger. The visual
        // project equals the remote overlay; the engine still needs the canonical change.
        var movedX = editedX; movedX.start = 8
        session.liveEditBase = session.project
        session.project.update(manifest.track) { t in t.regions[t.regions.firstIndex { $0.id == x.id }!].startBeats = 8 }
        controller.accept(.init(room: manifest.room, sequence: 2, operation: .clips([
            .init(id: x.id, before: editedX, after: movedX)
        ])), from: .guest)
        check(session.rendered.track(manifest.track)?.regionFixture(x.id)?.startBeats == 8, "Same-result remote commit reaches canonical render despite visual equality")
        session.cancelLiveFixture()
        check(session.project == session.rendered, "Same-result cancel keeps graph and visual synchronized")
        var movedAgain = movedX; movedAgain.start = 16
        session.liveEditBase = session.project
        session.project.update(manifest.track) { t in t.regions[t.regions.firstIndex { $0.id == x.id }!].startBeats = 16 }
        controller.accept(.init(room: manifest.room, sequence: 3, operation: .clips([
            .init(id: x.id, before: movedX, after: movedAgain)
        ])), from: .guest)
        session.edit("Same-result final drag") { _ in }
        check(session.project == session.rendered && session.rendered.track(manifest.track)?.regionFixture(x.id)?.startBeats == 16,
              "Same-result no-op drag end cannot strand the engine at its earlier position")
        // Perform the Y drag again, then commit. Its correct before value must reach authority.
        session.liveEditBase = session.project
        session.project.update(manifest.track) { t in t.regions[t.regions.firstIndex { $0.id == y.id }!].startBeats = 12 }
        session.edit("Move region") { _ in }
        check(controller.authority?.state.clips.first(where: { $0.id == y.id })?.start == 12, "Controller committed Y with original host precondition")
        // Host refuses stale X, while later independently valid Y is already pending on guest.
        let guestSession = Session(), guest = LiveLANController(session: guestSession)
        guestSession.liveLAN = guest
        // A separate clean authority for this deterministic connection owns the actual
        // processed watermark: no test-only reset or invented sequence number.
        var conflictHost = LiveLANAuthority(manifest: manifest)
        _ = conflictHost.accept(.init(room: manifest.room, sequence: 1, operation: .clips([
            .init(id: x.id, before: nil, after: x), .init(id: y.id, before: nil, after: y)
        ])), from: .host, now: 100)
        let initialState = conflictHost.state
        check(guest.startProof(manifest, initialState), "Controller creates guest proof")
        check(guestSession.project.track(manifest.track)?.instrument?.auState == session.project.track(manifest.track)?.instrument?.auState,
              "Proof devices receive the exact same INIT patch state")
        if let data = guestSession.project.track(manifest.track)?.instrument?.auState,
           let patch = try? JSONDecoder().decode(AudioEngineHost.PluginState.self, from: data) {
            check(patch.polyphonic && patch.hostSync && !patch.sequencerRunning && patch.cables.isEmpty, "Proof INIT voice mode and host-sync are fixed")
        } else { check(false, "Proof cannot encode deterministic MS26 state") }
        guest.manifest = manifest; guest.state = initialState; guest.role = .guest
        guest.ready = true; guest.connected = true; guest.link = LiveLANLink()
        let z = fixtureClip(8, pitch: 65)
        var staleX = x; staleX.notes[0].pitch = 66
        guestSession.edit("Change X") { p in
            p.update(manifest.track) { t in t.regions[t.regions.firstIndex { $0.id == x.id }!] = staleX.model }
        }
        guestSession.edit("Add Z") { p in p.update(manifest.track) { $0.regions.append(z.model) } }
        check(guest.pending.count == 2, "Actual guest controller has two optimistic outstanding edits")
        _ = conflictHost.accept(.init(room: manifest.room, sequence: 2, operation: .clips([
            .init(id: x.id, before: x, after: editedX)
        ])), from: .host, now: 200)
        let refusal = conflictHost.accept(.init(room: manifest.room, sequence: 1, operation: .clips([
            .init(id: x.id, before: x, after: staleX)
        ])), from: .guest, now: 200)
        check(refusal == .rejected && conflictHost.guestWatermark == 1, "Host consumed stale X request")
        guest.reconcile(conflictHost.state, guestWatermark: conflictHost.guestWatermark, reason: "X conflicted")
        check(guest.pending.count == 1 && guest.pending[2] != nil, "Controller snapshot preserves independent pending Z")
        check(guestSession.project.track(manifest.track)?.regionFixture(z.id) != nil, "Controller does not roll back optimistic Z")
        let confirmation = conflictHost.accept(.init(room: manifest.room, sequence: 2, operation: .clips([
            .init(id: z.id, before: nil, after: z)
        ])), from: .guest, now: 201)
        if case .accepted(let event) = confirmation { guest.receive(.event(event)) }
        else { check(false, "Independent guest operation must be accepted") }
        check(guest.pending.isEmpty && guest.state == conflictHost.state, "Guest and host converge after retained operation acknowledgement")
        let undoZ = guestSession.history.undo(current: guestSession.project)
        check(undoZ?.track(manifest.track)?.regionFixture(z.id) == nil, "Acknowledged Z still has local undo")
        check(undoZ?.track(manifest.track)?.regionFixture(x.id)?.notes.first?.pitch == 64, "Undo Z keeps canonical peer X")
        // Internet controller gates host mutations until exact authenticated ready revision.
        let inetSession = Session(), inet = LiveLANController(session: inetSession)
        inetSession.liveLAN = inet; inet.hostInternet(access: "fixture")
        if let link = inet.link as? LiveInternetLink, let room = inet.roomID {
            inet.gain = 3; inet.queuedGain = 3
            link.onConnection(true)
            check(inet.state.gain==3 && inet.queuedGain==nil && !(link.sent.contains{if case .event = $0{return true};return false}),
                  "Queued offline host knob is folded into first snapshot without pre-ready event")
            let initialRevision = inet.state.revision
            check(inet.connected && !inet.peerReady && !inet.state.transport.playing,"Internet reconnect publishes stopped snapshot before readiness")
            link.onMessage(.request(.init(room:room,sequence:1,operation:.gain(7))))
            check(inet.state.revision == initialRevision && inet.state.gain != 7,"Internet pre-ready mutation rejected")
            link.onMessage(.syncReady(room:room,revision:initialRevision+1,watermark:0,syncID:inet.syncID!,maxRTT:0.1,jitter:0.05,qualityValid:true))
            check(!inet.peerReady,"Internet mismatched ready revision rejected")
            let token = inet.syncID!
            link.onMessage(.syncReady(room:room,revision:initialRevision,watermark:0,syncID:UUID(),maxRTT:0.1,jitter:0.05,qualityValid:true))
            check(!inet.peerReady,"Old Internet sync generation rejected")
            link.onMessage(.syncReady(room:room,revision:initialRevision,watermark:1,syncID:token,maxRTT:0.1,jitter:0.05,qualityValid:true))
            check(!inet.peerReady,"Wrong guest watermark rejected")
            link.onMessage(.syncReady(room:room,revision:initialRevision,watermark:0,syncID:token,maxRTT:0.1,jitter:0.05,qualityValid:true))
            check(inet.peerReady && !inet.timingDegraded,"Internet exact ready revision and timing accepted")
            link.onMessage(.request(.init(room:room,sequence:1,operation:.gain(7))))
            check(inet.state.gain == 7,"Internet authorized mutation reaches authority")
            inet.leave()
            link.onConnection(true)
            link.onMessage(.request(.init(room:room,sequence:2,operation:.gain(9))))
            check(inet.role == nil && !inet.connected,"Retired link callbacks cannot mutate fresh Session")
        } else { check(false,"Internet controller fixture establishes link") }
        let syncSession = Session(), syncGuest = LiveLANController(session: syncSession)
        syncSession.liveLAN = syncGuest
        syncGuest.internet = true; syncGuest.role = .guest; syncGuest.expectedRoom = manifest.room
        let guestLink = LiveInternetLink()
        syncGuest.bindLink(guestLink); guestLink.onConnection(true)
        let challenge = UUID()
        guestLink.onMessage(.internetSnapshot(manifest:manifest,state:initialState,guestWatermark:0,syncID:challenge,reason:nil))
        check(syncGuest.syncID == challenge && !syncGuest.ready && syncGuest.pingRemaining == 4,
              "Guest installs exact authenticated snapshot and starts four fresh pings")
        check(!guestLink.sent.contains { if case .syncReady = $0 { return true }; return false },
              "Guest cannot signal readiness from unmeasured snapshot")
        let staleMeasurement = LiveLANClock()
        syncGuest.measuredClock = staleMeasurement; syncGuest.measurementSyncID = UUID()
        syncGuest.announceGuestReady(reason:nil)
        check(!guestLink.sent.contains { if case .syncReady = $0 { return true }; return false },
              "Cached or wrong-generation clock cannot renew Internet readiness")
        syncGuest.leave()
        // Sound-affecting Project fields outside the proof cannot remain silently connected.
        guestSession.edit("Test tone") { p in p.update(manifest.track) { $0.testSignal = true } }
        check(guest.role == nil && guestSession.project.track(manifest.track)?.testSignal == true, "Unsupported signal ends proof and keeps local edit")
        session.edit("Master solo") { $0.master.solo = true }
        check(controller.role == nil && session.project.master.solo, "Canonical fingerprint catches master changes")
    }
}
extension Track {
    func regionFixture(_ id: UUID) -> Region? { regions.first { $0.id == id } }
}
