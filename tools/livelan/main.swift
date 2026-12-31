import Foundation

var passed = 0, failed: [String] = []
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() { passed += 1 } else { failed.append(message) }
}

let manifest = LiveLANManifest()
var host = LiveLANAuthority(manifest: manifest)
var guest = LiveLANState()
let note = LiveLANNote(id: UUID(), pitch: 60, beat: 0, length: 1, velocity: 84, muted: nil, channel: nil)
let clip = LiveLANClip(id: UUID(), name: "Test note", start: 0, length: 4, offset: 0,
                       looped: false, loopLength: 0, muted: false, notes: [note])
let other = LiveLANClip(id: UUID(), name: "Other note", start: 4, length: 4, offset: 0,
                        looped: false, loopLength: 0, muted: false, notes: [note])
check(manifest.valid && clip.valid && guest.valid, "Valid initial proof")
var seedManifest = LiveLANManifest()
seedManifest.seedTempo = 93
if let seeded = LiveLANAuthority(manifest: seedManifest, seed: [other, clip]) {
    check(seeded.state.valid && seeded.state.revision == 0 && seeded.state.clips == [clip, other], "Seed authority preserves sorted clips and initial revision")
    let seededWire = LiveLANWire.internetSeededSnapshot(manifest: seedManifest, state: seeded.state, guestWatermark: 0, syncID: UUID(), reason: nil)
    check(LiveLANCodec.encode(seededWire).flatMap(LiveLANCodec.decode) == seededWire, "Seeded Internet wire round-trips")
} else { check(false, "Valid source seed establishes authority") }
check(LiveLANAuthority(manifest: seedManifest, seed: [clip, clip]) == nil, "Duplicate seeds cannot open a room")
check(LiveLANAuthority(manifest: seedManifest, seed: []) == nil, "Empty selected MIDI seed rejected")
check(LiveLANAuthority(manifest: manifest, seed: [clip]) == nil, "Legacy manifest refuses seeded authority")
seedManifest.seedTempo = 0
check(!seedManifest.valid && LiveLANAuthority(manifest: seedManifest, seed: [clip]) == nil, "Invalid source tempo refused")
let seedTransport = LiveLANTransport(playing: true, beat: 0, hostTime: 100)
check(abs(seedTransport.position(atHostTime: 102, tempo: 93) - 3.1) < 1e-9, "Shared playback advances at copied project tempo")
let nativeOn = UMPVoice(word0: 0x41933c01, word1: 0x8123abcd)!
let nativeOff = nativeOn.noteOff(velocity: 0x3456)
var nativeModel = note.model
nativeModel.midi2OnWord0 = nativeOn.word0; nativeModel.midi2OnWord1 = nativeOn.word1
nativeModel.midi2OffWord0 = nativeOff.word0; nativeModel.midi2OffWord1 = nativeOff.word1
let nativeWire = LiveLANNote(nativeModel)
check(nativeWire.valid && nativeWire.model == nativeModel, "Native velocity, group and attributes roundtrip losslessly")
var nativeClip = clip.model; nativeClip.notes = [nativeModel]
check(LiveLANClip(nativeClip)?.model == nativeClip, "New native note does not end LIVE proof")
let roundTrip = try? JSONDecoder().decode(LiveLANNote.self, from: JSONEncoder().encode(nativeWire))
check(roundTrip == nativeWire, "Native note wire encoding retains full UMP")
var invalid = nativeWire; invalid.midi2OnWord0 = 0x4193bc01
check(!invalid.valid, "Malformed native wire note rejected")
invalid = nativeWire; invalid.midi2OffWord0 = nativeOff.withGroup(2).word0
check(!invalid.valid, "Native mismatched group release rejected")

func request(_ sequence: UInt64, _ operation: LiveLANOperation) -> LiveLANRequest {
    .init(room: manifest.room, sequence: sequence, operation: operation)
}
func deliver(_ outcome: LiveLANAuthority.Outcome, _ label: String) {
    guard case .accepted(let event) = outcome else { check(false, label + " rejected"); return }
    check(guest.receive(event, in: manifest.room) == .applied, label + " applies")
    check(guest == host.state, label + " converges")
    check(guest.receive(event, in: manifest.room) == .duplicate, label + " duplicate event is idempotent")
    check(guest == host.state, label + " duplicate cannot change state")
    let wire = LiveLANWire.event(event)
    if let bytes = LiveLANCodec.encode(wire) { check(LiveLANCodec.decode(bytes) == wire, label + " wire roundtrip") }
    else { check(false, label + " cannot encode") }
}
deliver(host.accept(request(1, .clips([.init(id: clip.id, before: nil, after: clip)])), from: .host, now: 100), "Host adds plain MIDI clip")
deliver(host.accept(request(1, .clips([.init(id: other.id, before: nil, after: other)])), from: .guest, now: 100), "Guest edits separate clip")
var edited = clip
edited.notes[0].pitch = 62
deliver(host.accept(request(2, .clips([.init(id: clip.id, before: clip, after: edited)])), from: .host, now: 101), "Host changes a note")
var conflicting = clip
conflicting.notes[0].velocity = 99
check(host.accept(request(2, .clips([.init(id: clip.id, before: clip, after: conflicting)])), from: .guest, now: 101) == .rejected,
      "Stale concurrent same-clip edit is rejected")
check(host.state == guest, "Rejected request cannot alter canonical state")
check(host.accept(request(2, .gain(2)), from: .guest, now: 101) == .duplicate, "Rejected sequence cannot be reused with new payload")
deliver(host.accept(request(3, .gain(-8)), from: .guest, now: 102), "Guest TRIM move")
deliver(host.accept(request(3, .gain(-4)), from: .host, now: 102), "Host TRIM move")
check(host.accept(request(3, .gain(24)), from: .host, now: 102) == .duplicate, "Duplicate request cannot change gain")
check(host.state.gain == -4, "Latest accepted knob wins")
deliver(host.accept(request(4, .transport(playing: true, beat: 0)), from: .guest, now: 110), "Guest plays")
check(abs(host.state.transport.hostTime - 110.18) < 1e-9, "Shared host start is scheduled")
check(abs(host.state.transport.position(atHostTime: 111.18) - 2) < 1e-9, "120 BPM advances two beats in one second")
deliver(host.accept(request(5, .transport(playing: false, beat: 2)), from: .guest, now: 111), "Guest stops")
check(host.state.transport.position(atHostTime: 150) == 2, "Stopped transport cannot advance")
let beforeGap = guest
let gap = LiveLANEvent(room: manifest.room, revision: guest.revision + 2, author: .host, sequence: 10, patch: .gain(10))
check(guest.receive(gap, in: manifest.room) == .needsSnapshot && guest == beforeGap, "Gap requires snapshot without mutation")
let wrongRoom = LiveLANEvent(room: UUID(), revision: guest.revision + 1, author: .host, sequence: 10, patch: .gain(10))
check(guest.receive(wrongRoom, in: manifest.room) == .needsSnapshot, "Wrong room rejected")
check(host.accept(request(4, .gain(.infinity)), from: .host, now: 112) == .rejected, "Nonfinite knob rejected")
check(host.accept(request(5, .transport(playing: true, beat: -1)), from: .host, now: 112) == .rejected, "Invalid beat rejected")
var bad = clip
bad.notes[0].pitch = 128
check(!bad.valid, "Bad MIDI pitch rejected")
check(LiveLANRules.applying([.init(id: clip.id, before: edited, after: bad)], to: host.state.clips) == nil, "Malformed clip is refused")
let bulk = [LiveLANClipChange(id: other.id, before: other, after: nil), .init(id: clip.id, before: clip, after: nil)]
check(LiveLANRules.applying(bulk, to: host.state.clips) == nil, "A batch with one stale member cannot partially delete another clip")
check(LiveLANRules.validClips([clip, clip]) == false, "Duplicate clip IDs rejected")
var duplicateNote = clip; duplicateNote.notes.append(note)
check(!duplicateNote.valid, "Duplicate note IDs within a clip rejected")
check(LiveLANCodec.decode(Data(repeating: 0, count: LiveLANRules.maxMessageBytes + 1)) == nil, "Oversized frame rejected before decoding")
check(LiveLANCodec.decode(Data("invalid JSON".utf8)) == nil, "Malformed frame ignored")
let snapshot = LiveLANWire.snapshot(manifest: manifest, state: host.state, guestWatermark: host.guestWatermark, reason: nil)
if let data = LiveLANCodec.encode(snapshot) {
    check(LiveLANCodec.decode(data) == snapshot, "Reconnect snapshot roundtrips without project or audio files")
} else { check(false, "Snapshot not encodable") }
// A fresh guest replica uses the latest host revision after reconnect, including prior edits.
let rejoined = host.state
check(rejoined.clips.count == 2 && rejoined.gain == -4 && rejoined.transport.playing == false, "Reconnect owns latest canonical state")

// Real stored Region and MidiNote fields from Regions.swift, and the actual bridge from
// Session+LiveLAN. This exercises the memberwise initializers, lossless validation and undo patch.
let moved = edited.model
check(LiveLANClip(moved) == edited, "Real MIDI-model bridge round-trips a note edit")
check(moved.notes.first?.pitch == 62 && moved.notes.first?.velocity == 84, "Real note carries audible pitch/velocity")
var unsupported = moved
unsupported.notes[0].chance = 0.25
check(LiveLANClip(unsupported) == nil, "Unsupported note feature is never silently stripped")
unsupported = moved
unsupported.gainDecibels = 5
check(LiveLANClip(unsupported) == nil, "Unsupported region feature is never silently stripped")
// Patch prior local history snapshots by exact target. A peer can add, edit or delete a clip
// without local undo accidentally reversing that work.
var prior = [Region]()
var current = [clip.model]
let peerAdd = LiveLANClipChange(id: other.id, before: nil, after: other)
LiveLANClip.overlay([peerAdd], on: &prior)
LiveLANClip.overlay([peerAdd], on: &current)
check(prior.map(\.id) == [other.id], "Undo before own clip preserves peer's new clip")
check(Set(current.map(\.id)) == Set([clip.id, other.id]), "Live model has both clips")
let peerEdit = LiveLANClipChange(id: clip.id, before: clip, after: edited)
LiveLANClip.overlay([peerEdit], on: &prior)
LiveLANClip.overlay([peerEdit], on: &current)
check(prior.first(where: { $0.id == clip.id })?.notes.first?.pitch == 62, "Undo cannot erase peer edit to formerly local clip")
check(current == prior, "Peer owns same-clip conflict, undo cannot roll it back")
LiveLANClip.overlay([.init(id: other.id, before: other, after: nil)], on: &prior)
check(prior.count == 1 && prior[0].id == clip.id, "Remote delete stays deleted even in prior undo state")

// Interleave a remote edit of X with a still-uncommitted local drag of Y. The same accepted
// overlay used in LiveLANController advances only X in the committed baseline. Y remains
// screen-only and the final request retains its original host precondition.
var committed = [clip, other]
var visible = [clip.model, other.model]
visible[1].startBeats = 12
LiveLANRules.overlayAccepted([peerEdit], on: &committed)
LiveLANClip.overlay([peerEdit], on: &visible)
let rendered = committed.map(\.model)
let final = visible.compactMap(LiveLANClip.init)
let localDrag = LiveLANRules.diff(committed, final)
check(rendered.first(where: { $0.id == other.id })?.startBeats == 4, "Remote commit cannot render a different provisional clip drag")
check(visible.first(where: { $0.id == other.id })?.startBeats == 12, "Remote edit leaves unrelated visual drag visible")
check(localDrag.count == 1 && localDrag[0].id == other.id && localDrag[0].before == other
      && localDrag[0].after?.start == 12, "Final local drag still emits Y delta with original host precondition")
check(LiveLANRules.applying(localDrag, to: [edited, other]) == final, "Remote X then local Y commits both changes without stale conflict")
check(host.state.clipWriters[clip.id]?.author == .host && host.state.clipWriters[other.id]?.author == .guest,
      "Canonical clip writer ownership is retained")
let hostNonce = UUID(), guestNonce = UUID()
check(LiveLANRules.pairingTranscript(room: manifest.room, hostNonce: hostNonce, guestNonce: guestNonce, author: .host)
      != LiveLANRules.pairingTranscript(room: manifest.room, hostNonce: hostNonce, guestNonce: guestNonce, author: .guest),
      "Pairing roles are domain-separated")
check(LiveLANRules.pairingTranscript(room: manifest.room, hostNonce: hostNonce, guestNonce: guestNonce, author: .guest)
      != LiveLANRules.pairingTranscript(room: manifest.room, hostNonce: UUID(), guestNonce: guestNonce, author: .guest),
      "Pairing proof binds fresh challenge")
// The multi-track protocol is tested independently of Session and of transport/security adapters.
func multiTrack(_ name: String) -> LiveLANTrack {
    .init(id: UUID(), instrument: UUID(), trim: UUID(), name: name, inputTrim: 0,
          fader: -9, pan: 0, muted: false, solo: false, stereoPan: false, stereoWidth: 1)
}
let trackA = multiTrack("Keys"), trackB = multiTrack("Bass")
var multi = LiveLANManifest()
multi.track = trackA.id; multi.instrument = trackA.instrument; multi.trim = trackA.trim
multi.tracks = [trackA, trackB]; multi.seedTempo = 84
var firstClip = clip; firstClip.trackID = trackA.id
var secondClip = other; secondClip.trackID = trackB.id
check(multi.valid && multi.supports([firstClip, secondClip]), "Two tracks preserve explicit lane IDs")
check(!multi.supports([clip, secondClip]), "Multi snapshots refuse implicit legacy lane IDs")
var wrongLane = firstClip; wrongLane.trackID = UUID()
check(!multi.supports([wrongLane]), "Unknown lane cannot form a valid snapshot")
var invalidTopology = multi; invalidTopology.tracks = [trackA, trackA]
check(!invalidTopology.valid, "Duplicate track/instrument/trim identities rejected")
invalidTopology = multi; invalidTopology.tracks?.reverse()
check(!invalidTopology.valid, "First-track proof identity cannot be reassigned")
invalidTopology = multi; invalidTopology.seedTempo = nil
check(!invalidTopology.valid, "Legacy tempo-less topology not multi")
invalidTopology = multi; invalidTopology.tracks = [trackA]
check(!invalidTopology.valid, "Multi topology requires two tracks")
invalidTopology = multi; invalidTopology.tracks = [trackA] + (0..<8).map { multiTrack("Track \($0)") }
check(!invalidTopology.valid, "Multi topology enforces eight-track bound")
var badMix = trackB.initialMix; badMix.stereoWidth = 1.1
check(!badMix.valid, "Out-of-range stereo width refused")
badMix = trackB.initialMix; badMix.pan = .nan
check(!badMix.valid, "Nonfinite pan refused")
if var authority = LiveLANAuthority(manifest: multi, seed: [firstClip, secondClip]) {
    var peer = authority.state
    let initial = authority.state
    check(multi.supports(initial) && initial.mixes?.count == 2, "Seed creates complete per-track mixer state")
    let snapshot = LiveLANWire.multiSnapshot(manifest: multi, state: initial, guestWatermark: 0, reason: nil)
    let inet = LiveLANWire.internetMultiSnapshot(manifest: multi, state: initial, guestWatermark: 0, syncID: UUID(), reason: nil)
    check(LiveLANCodec.encode(snapshot).flatMap(LiveLANCodec.decode) == snapshot, "Nearby multi snapshot roundtrip")
    check(LiveLANCodec.encode(inet).flatMap(LiveLANCodec.decode) == inet, "Internet multi snapshot roundtrip")
    var incomplete = initial; incomplete.mixes?[trackB.id] = nil
    check(!multi.supports(incomplete), "Missing lane mixer state fails exact manifest projection")
    incomplete = initial; incomplete.mixWriters = nil
    check(!multi.supports(incomplete), "Missing mixer writer table refused")
    var target = firstClip; target.trackID = trackB.id
    let move = LiveLANOperation.clips([.init(id: target.id, before: firstClip, after: target)])
    if case .accepted(let event) = authority.accept(.init(room: multi.room, sequence: 1, operation: move), from: .host, now: 120) {
        check(peer.receive(event, in: multi.room) == .applied && peer == authority.state,
              "Cross-track move atomically changes lane and preserves full clip")
        check(peer.clips.filter { $0.id == target.id }.count == 1 && peer.clips.first { $0.id == target.id } == target,
              "No duplicate or lost clip after cross-lane move")
        check(peer.receive(event, in: multi.room) == .duplicate, "Repeated multi-lane event is idempotent")
    } else { check(false, "Valid cross-track move accepted") }
    let saved = authority.state
    let outOfScope = LiveLANOperation.clips([.init(id: target.id, before: target, after: wrongLane)])
    check(authority.accept(.init(room: multi.room, sequence: 1, operation: outOfScope), from: .guest, now: 121) == .rejected
          && authority.state == saved, "Foreign lane edit refused without state mutation")
    var adjusted = trackB.initialMix; adjusted.fader = -12; adjusted.pan = 0.4
    let delta = LiveLANMixChange(trackID: trackB.id, before: trackB.initialMix, after: adjusted)
    if case .accepted(let event) = authority.accept(.init(room: multi.room, sequence: 2, operation: .mix([delta])), from: .guest, now: 122) {
        check(peer.receive(event, in: multi.room) == .applied && peer == authority.state,
              "Mixer delta reaches replica and converges")
        check(peer.mixes?[trackB.id] == adjusted && peer.mixWriters?[trackB.id]?.author == .guest,
              "Exact per-track mix and latest writer retained")
    } else { check(false, "Valid mix delta accepted") }
    let mixSaved = authority.state
    var ownAdjusted = trackA.initialMix; ownAdjusted.muted = true
    let ownDelta = LiveLANMixChange(trackID: trackA.id, before: trackA.initialMix, after: ownAdjusted)
    check(authority.accept(.init(room: multi.room, sequence: 2, operation: .mix([delta, ownDelta])), from: .host, now: 123) == .rejected
          && authority.state == mixSaved, "Mixed batch with stale member cannot partially mutate independent lane")
    let foreignDelta = LiveLANMixChange(trackID: UUID(), before: trackA.initialMix, after: ownAdjusted)
    check(authority.accept(.init(room: multi.room, sequence: 3, operation: .mix([foreignDelta])), from: .host, now: 124) == .rejected
          && authority.state == mixSaved, "Mixer cannot address a foreign track")
    let replayed = LiveLANRules.replay([.mix([delta]), .mix([ownDelta])], over: mixSaved)
    check(replayed.mixes?[trackA.id] == ownAdjusted && replayed.mixes?[trackB.id] == adjusted
          && replayed.clips == mixSaved.clips && replayed.gain == mixSaved.gain,
          "Independent pending mixer move survives reconnect; stale dependent delta discarded")
    check(authority.guestWatermark == 2, "Guest watermark reflects the most recent accepted sequence")
} else { check(false, "Valid multi seed establishes bounded authority") }
check(LiveLANAuthority(manifest: multi, seed: [firstClip, wrongLane]) == nil, "Multi seed rejects foreign regions")
check(LiveLANAuthority(manifest: multi, seed: []) == nil, "Empty multi source is rejected")

LiveLANController.runControllerChecks { ok, msg in check(ok, msg) }

// Clock offset measured in each device's uptime, not wall time. First sample asymmetric,
// second sample lower RTT; host's 1000.18 becomes local 900.18.
var clock = LiveLANClock()
clock.observe(sent: 900, hostReceived: 1000.04, hostSent: 1000.05, received: 900.09)
check(clock.offset != nil, "First clock sample establishes offset")
clock.observe(sent: 901, hostReceived: 1001.005, hostSent: 1001.006, received: 901.011)
check(abs((clock.offset ?? 0) - 100) < 1e-8 && abs(clock.bestRTT - 0.01) < 1e-8, "Minimum RTT sample sets correct offset")
check(abs((clock.localTime(forHostTime: 1000.18) ?? 0) - 900.18) < 1e-8, "Host scheduled start translates to guest uptime")
let oldRTT = clock.bestRTT
clock.observe(sent: 902, hostReceived: 1002, hostSent: 1005, received: 902.001)
check(clock.bestRTT == oldRTT, "Impossible clock sample ignored")
print("LIVE LAN: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
