// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// The deliberately small wire vocabulary for the first LIVE proof. No audio files, file paths,
// complete Project values, arbitrary plug-in state, or transport/render objects cross the network.
struct LiveLANNote: Codable, Equatable {
    var id: UUID
    var pitch: Int
    var beat: Double
    var length: Double
    var velocity: Int
    var muted: Bool?
    var channel: UInt8?
    var midi2OnWord0: UInt32? = nil
    var midi2OnWord1: UInt32? = nil
    var midi2OffWord0: UInt32? = nil
    var midi2OffWord1: UInt32? = nil
    private var validNative: Bool {
        if midi2OnWord0 == nil && midi2OnWord1 == nil {
            return midi2OffWord0 == nil && midi2OffWord1 == nil
        }
        guard let a = midi2OnWord0, let b = midi2OnWord1, let on = UMPVoice(word0: a, word1: b), on.isNoteOn else { return false }
        if midi2OffWord0 == nil && midi2OffWord1 == nil { return true }
        guard let c = midi2OffWord0, let d = midi2OffWord1, let off = UMPVoice(word0: c, word1: d), off.isNoteOff else { return false }
        return off.group == on.group && off.channel == on.channel && off.index == on.index
    }
    var valid: Bool {
        pitch >= 0 && pitch <= 127 && (1...127).contains(velocity)
            && LiveLANRules.beat(beat) && length.isFinite && length > 0
            && beat + length <= LiveLANRules.maxBeats
            && (channel.map { (1...16).contains($0) } ?? true) && validNative
    }
}

struct LiveLANClip: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var start: Double
    var length: Double
    var offset: Double
    var looped: Bool
    var loopLength: Double
    var muted: Bool
    var notes: [LiveLANNote]
    // nil keeps the original single-track wire format; multi-tape clips name their lane.
    var trackID: UUID? = nil
    var valid: Bool {
        name.count <= 100 && !name.contains("\n") && !name.contains("\r")
            && LiveLANRules.beat(start) && length.isFinite && length > 0
            && start + length <= LiveLANRules.maxBeats && LiveLANRules.beat(offset)
            && LiveLANRules.beat(loopLength) && notes.count <= LiveLANRules.maxNotes
            && Set(notes.map(\.id)).count == notes.count && notes.allSatisfy(\.valid)
    }
}

struct LiveLANClipChange: Codable, Equatable {
    var id: UUID
    var before: LiveLANClip?
    var after: LiveLANClip?
    var valid: Bool {
        before != after && (before.map { $0.id == id && $0.valid } ?? true)
            && (after.map { $0.id == id && $0.valid } ?? true)
    }
}

struct LiveLANTransport: Codable, Equatable {
    var playing: Bool
    var beat: Double
    /// The host's monotonic uptime, never the device's wall clock.
    var hostTime: Double
    var valid: Bool { LiveLANRules.beat(beat) && hostTime.isFinite && hostTime >= 0 }
    func position(atHostTime time: Double, tempo: Double = LiveLANRules.tempo) -> Double {
        min(LiveLANRules.maxBeats, beat + (playing ? max(0, time - hostTime) * tempo / 60 : 0))
    }
}

/// Fixed topology for a multi-track proof. Source instruments are intentionally replaced
/// with the same stock INIT synth, not arbitrary peer-provided state or audio assets.
struct LiveLANTrack: Codable, Equatable {
    var id: UUID
    var instrument: UUID
    var trim: UUID
    var name: String
    var inputTrim: Double
    var fader: Double
    var pan: Double
    var muted: Bool
    var solo: Bool
    var stereoPan: Bool
    var stereoWidth: Double
    var valid: Bool {
        !name.isEmpty && name.count <= 100 && !name.contains("\n") && !name.contains("\r")
            && initialMix.valid
    }
}

/// Editable direct-stereo mixer controls; no routing edges, DSP state or automation.
struct LiveLANMix: Codable, Equatable {
    var inputTrim: Double
    var fader: Double
    var pan: Double
    var muted: Bool
    var solo: Bool
    var stereoPan: Bool
    var stereoWidth: Double
    var valid: Bool {
        LiveLANRules.gain(inputTrim) && fader.isFinite && (-120...6).contains(fader)
            && pan.isFinite && (-1...1).contains(pan) && stereoWidth.isFinite && (0...1).contains(stereoWidth)
    }
}
extension LiveLANTrack {
    var initialMix: LiveLANMix { .init(inputTrim: inputTrim, fader: fader, pan: pan, muted: muted, solo: solo,
                                     stereoPan: stereoPan, stereoWidth: stereoWidth) }
}

struct LiveLANMixChange: Codable, Equatable {
    var trackID: UUID
    var before: LiveLANMix
    var after: LiveLANMix
    var valid: Bool { before != after && before.valid && after.valid }
}

struct LiveLANManifest: Codable, Equatable {
    var room = UUID()
    var track = UUID()
    var instrument = UUID()
    var trim = UUID()
    // nil identifies the original empty-tape protocol; a copied tape uses an explicit tempo.
    var seedTempo: Double? = nil
    // A separate wire case is mandatory when this is present; old peers must not drop lanes.
    var tracks: [LiveLANTrack]? = nil
    var tempo: Double { seedTempo ?? LiveLANRules.tempo }
    var trackIDs: [UUID] { tracks?.map(\.id) ?? [track] }
    var valid: Bool {
        guard Set([room, track, instrument, trim]).count == 4,
              tempo.isFinite, (20...400).contains(tempo) else { return false }
        guard let tracks else { return true }
        guard seedTempo != nil, (2...LiveLANRules.maxTracks).contains(tracks.count),
              let first = tracks.first, first.id == track, first.instrument == instrument, first.trim == trim,
              tracks.allSatisfy(\.valid) else { return false }
        return Set([room] + tracks.flatMap { [$0.id, $0.instrument, $0.trim] }).count == 1 + tracks.count * 3
    }
    func supports(_ clips: [LiveLANClip]) -> Bool {
        guard LiveLANRules.validClips(clips) else { return false }
        if let tracks {
            let ids = Set(tracks.map(\.id))
            return clips.allSatisfy { $0.trackID.map { ids.contains($0) } == true }
        }
        return clips.allSatisfy { $0.trackID == nil }
    }
    func trackID(for clip: LiveLANClip) -> UUID { clip.trackID ?? track }
    func supports(_ state: LiveLANState) -> Bool {
        guard state.valid, supports(state.clips) else { return false }
        if let tracks {
            let ids = Set(tracks.map(\.id))
            guard let mixes = state.mixes, Set(mixes.keys) == ids, let writers = state.mixWriters else { return false }
            return Set(writers.keys).isSubset(of: ids)
        }
        return state.mixes == nil && state.mixWriters == nil
    }
}

enum LiveLANAuthor: String, Codable, Hashable { case host, guest }

struct LiveLANState: Codable, Equatable {
    var revision: UInt64 = 0
    var gain: Double = -12
    var clips: [LiveLANClip] = []
    var transport = LiveLANTransport(playing: false, beat: 0, hostTime: 0)
    // A bounded last-writer table preserves own versus peer edit ownership through a snapshot,
    // including recently deleted clips. Live clip writers are never pruned.
    var clipWriters: [UUID: LiveLANWriter] = [:]
    var gainWriter: LiveLANWriter?
    var mixes: [UUID: LiveLANMix]? = nil
    var mixWriters: [UUID: LiveLANWriter]? = nil
    var valid: Bool {
        LiveLANRules.gain(gain) && LiveLANRules.validClips(clips) && transport.valid
            && clipWriters.count <= LiveLANRules.maxWriters
            && clipWriters.values.allSatisfy({ $0.valid(at: revision) })
            && (gainWriter.map { $0.valid(at: revision) } ?? true)
            && (mixes.map { !$0.isEmpty && $0.count <= LiveLANRules.maxTracks && $0.values.allSatisfy(\.valid) } ?? true)
            && (mixWriters.map { $0.count <= LiveLANRules.maxTracks && $0.values.allSatisfy { $0.valid(at: revision) } } ?? true)
    }
}

struct LiveLANWriter: Codable, Equatable {
    var author: LiveLANAuthor
    var revision: UInt64
    var sequence: UInt64
    func valid(at current: UInt64) -> Bool { revision > 0 && revision <= current && sequence > 0 }
}

enum LiveLANOperation: Codable, Equatable {
    case gain(Double)
    case clips([LiveLANClipChange])
    case mix([LiveLANMixChange])
    case transport(playing: Bool, beat: Double)
}

struct LiveLANRequest: Codable, Equatable {
    var room: UUID
    var sequence: UInt64
    var operation: LiveLANOperation
}

enum LiveLANPatch: Codable, Equatable {
    case gain(Double)
    case clips([LiveLANClipChange])
    case mix([LiveLANMixChange])
    case transport(LiveLANTransport)
}

struct LiveLANEvent: Codable, Equatable {
    var room: UUID
    var revision: UInt64
    var author: LiveLANAuthor
    var sequence: UInt64
    var patch: LiveLANPatch
}

enum LiveLANWire: Codable, Equatable {
    case snapshot(manifest: LiveLANManifest, state: LiveLANState, guestWatermark: UInt64, reason: String?)
    // Separate cases force older peers to reject rather than silently hear 120 BPM.
    case seededSnapshot(manifest: LiveLANManifest, state: LiveLANState, guestWatermark: UInt64, reason: String?)
    case internetSeededSnapshot(manifest: LiveLANManifest, state: LiveLANState, guestWatermark: UInt64, syncID: UUID, reason: String?)
    case multiSnapshot(manifest: LiveLANManifest, state: LiveLANState, guestWatermark: UInt64, reason: String?)
    case internetMultiSnapshot(manifest: LiveLANManifest, state: LiveLANState, guestWatermark: UInt64, syncID: UUID, reason: String?)
    case ready(UUID)
    case internetSnapshot(manifest: LiveLANManifest, state: LiveLANState, guestWatermark: UInt64, syncID: UUID, reason: String?)
    case syncReady(room: UUID, revision: UInt64, watermark: UInt64, syncID: UUID, maxRTT: Double, jitter: Double, qualityValid: Bool)
    case syncAck(room: UUID, revision: UInt64, watermark: UInt64, syncID: UUID)
    case syncRefresh(room: UUID)
    case request(LiveLANRequest)
    case event(LiveLANEvent)
    case resync(UUID)
    case ping(Double)
    case pong(sent: Double, hostReceived: Double, hostSent: Double)
}

enum LiveLANRules {
    static let tempo = 120.0
    static let maxBeats = 512.0
    static let maxTracks = 8
    static let maxClips = 128
    static let maxNotes = 4096
    static let maxWriters = 512
    static let maxMessageBytes = 1_000_000
    static let startLead = 0.18
    static func beat(_ v: Double) -> Bool { v.isFinite && v >= 0 && v <= maxBeats }
    static func gain(_ v: Double) -> Bool { v.isFinite && (-24...24).contains(v) }
    static func validClips(_ clips: [LiveLANClip]) -> Bool {
        clips.count <= maxClips && Set(clips.map(\.id)).count == clips.count
            && clips.allSatisfy(\.valid) && clips.reduce(0) { $0 + $1.notes.count } <= maxNotes
    }

    // The precondition is an entire clip (not the entire project), so a concurrent edit to
    // another clip is independent. A conflicting edit is refused as a unit, never half applied.
    static func applying(_ changes: [LiveLANClipChange], to clips: [LiveLANClip]) -> [LiveLANClip]? {
        guard !changes.isEmpty, changes.count <= maxClips * 2,
              Set(changes.map(\.id)).count == changes.count, changes.allSatisfy(\.valid),
              validClips(clips) else { return nil }
        let old = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        guard changes.allSatisfy({ old[$0.id] == $0.before }) else { return nil }
        var result = old
        for change in changes { result[change.id] = change.after }
        let sorted = result.values.sorted { a, b in a.start == b.start ? a.id.uuidString < b.id.uuidString : a.start < b.start }
        return validClips(sorted) ? sorted : nil
    }

    /// Update only the IDs accepted by the host in the local committed projection. Do not
    /// replace it with the live Session.project: that can contain an unrelated, in-progress
    /// piano-roll or region drag that has not committed and must still produce its own delta.
    static func overlayAccepted(_ changes: [LiveLANClipChange], on clips: inout [LiveLANClip]) {
        var values = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for change in changes { values[change.id] = change.after }
        clips = values.values.sorted { a, b in a.start == b.start ? a.id.uuidString < b.id.uuidString : a.start < b.start }
    }

    static func applyingMix(_ changes: [LiveLANMixChange], to mixes: [UUID: LiveLANMix]?) -> [UUID: LiveLANMix]? {
        guard var mixes, !changes.isEmpty, changes.count <= maxTracks,
              Set(changes.map(\.trackID)).count == changes.count,
              changes.allSatisfy({ $0.valid && mixes[$0.trackID] == $0.before }) else { return nil }
        for change in changes { mixes[change.trackID] = change.after }
        return mixes
    }

    static func diffMix(_ old: [UUID: LiveLANMix], _ new: [UUID: LiveLANMix]) -> [LiveLANMixChange] {
        old.keys.sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            guard let before = old[id], let after = new[id], before != after else { return nil }
            return LiveLANMixChange(trackID: id, before: before, after: after)
        }
    }

    /// Replay only guest requests the host has not processed at snapshot time. Independent
    /// later edits remain optimistic and undoable; a stale dependent patch is not predicted.
    static func replay(_ outstanding: [LiveLANOperation], over snapshot: LiveLANState) -> (clips: [LiveLANClip], gain: Double, mixes: [UUID: LiveLANMix]?) {
        var clips = snapshot.clips
        var gain = snapshot.gain
        var mixes = snapshot.mixes
        for operation in outstanding {
            switch operation {
            case .gain(let value): if Self.gain(value) { gain = value }
            case .clips(let changes): if let next = applying(changes, to: clips) { clips = next }
            case .mix(let changes): if let next = applyingMix(changes, to: mixes) { mixes = next }
            case .transport: break
            }
        }
        return (clips, gain, mixes)
    }

    /// Domain-separated mutual pairing transcript. A code itself never goes in pre-encryption
    /// invitation metadata; proof is exchanged only after the encrypted nearby link connects.
    static func pairingTranscript(room: UUID, hostNonce: UUID, guestNonce: UUID, author: LiveLANAuthor) -> Data {
        Data(("DAWBREAKER-LIVE-1|" + room.uuidString + "|" + hostNonce.uuidString + "|" +
              guestNonce.uuidString + "|" + author.rawValue).utf8)
    }

    static func diff(_ old: [LiveLANClip], _ new: [LiveLANClip]) -> [LiveLANClipChange] {
        guard validClips(old), validClips(new) else { return [] }
        let before = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let after = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        return Set(before.keys).union(after.keys).sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            guard before[id] != after[id] else { return nil }
            return LiveLANClipChange(id: id, before: before[id], after: after[id])
        }
    }
}

// Host is the only sequencer of accepted operations. A reconnect receives its current snapshot,
// not an unbounded operation log. The two sender watermarks make duplicate requests idempotent.
struct LiveLANAuthority {
    var manifest: LiveLANManifest
    private(set) var state = LiveLANState()
    private var watermarks: [LiveLANAuthor: UInt64] = [:]

    init(manifest: LiveLANManifest) { self.manifest = manifest }
    init?(manifest: LiveLANManifest, seed: [LiveLANClip]) {
        guard manifest.valid, manifest.seedTempo != nil, !seed.isEmpty,
              manifest.supports(seed) else { return nil }
        self.manifest = manifest
        self.state.clips = seed.sorted { a, b in a.start == b.start ? a.id.uuidString < b.id.uuidString : a.start < b.start }
        if let tracks = manifest.tracks {
            self.state.mixes = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0.initialMix) })
            self.state.mixWriters = [:]
        }
        // Stay within the real encoded wire budget before opening a new local project.
        let packet: LiveLANWire = manifest.tracks == nil
            ? .internetSeededSnapshot(manifest: manifest, state: state, guestWatermark: 0, syncID: UUID(), reason: nil)
            : .internetMultiSnapshot(manifest: manifest, state: state, guestWatermark: 0, syncID: UUID(), reason: nil)
        guard let bytes = LiveLANCodec.encode(packet), bytes.count <= LiveLANRules.maxMessageBytes - 4096 else { return nil }
    }
    var guestWatermark: UInt64 { watermarks[.guest] ?? 0 }

    enum Outcome: Equatable {
        case accepted(LiveLANEvent)
        case duplicate
        case rejected
    }

    mutating func accept(_ request: LiveLANRequest, from author: LiveLANAuthor, now: Double, startLead: Double = LiveLANRules.startLead) -> Outcome {
        guard manifest.valid, request.room == manifest.room, request.sequence > 0, now.isFinite, now >= 0 else { return .rejected }
        guard request.sequence > (watermarks[author] ?? 0) else { return .duplicate }
        // A rejected, well-addressed sequence is consumed as well. Retrying it cannot change the
        // meaning of a prior conflict after the other editor has made further changes.
        watermarks[author] = request.sequence
        let patch: LiveLANPatch
        switch request.operation {
        case .gain(let value):
            guard LiveLANRules.gain(value) else { return .rejected }
            patch = .gain(value)
        case .clips(let changes):
            guard let next = LiveLANRules.applying(changes, to: state.clips), manifest.supports(next) else { return .rejected }
            patch = .clips(changes)
        case .mix(let changes):
            guard manifest.tracks != nil, LiveLANRules.applyingMix(changes, to: state.mixes) != nil else { return .rejected }
            patch = .mix(changes)
        case .transport(let playing, let beat):
            guard LiveLANRules.beat(beat) else { return .rejected }
            patch = .transport(.init(playing: playing, beat: beat, hostTime: now + min(2.5, max(LiveLANRules.startLead, startLead.isFinite ? startLead : LiveLANRules.startLead))))
        }
        guard state.revision < UInt64.max else { return .rejected }
        let event = LiveLANEvent(room: manifest.room, revision: state.revision + 1, author: author,
                                 sequence: request.sequence, patch: patch)
        var next = state
        guard case .applied = next.receive(event, in: manifest.room) else { return .rejected }
        // A bounded note count is not a byte budget: reject edits that would make a later
        // reconnect impossible, before publishing the canonical revision.
        let packet: LiveLANWire
        if manifest.tracks != nil {
            packet = .internetMultiSnapshot(manifest: manifest, state: next, guestWatermark: guestWatermark, syncID: UUID(), reason: nil)
        } else if manifest.seedTempo != nil {
            packet = .internetSeededSnapshot(manifest: manifest, state: next, guestWatermark: guestWatermark, syncID: UUID(), reason: nil)
        } else {
            packet = .internetSnapshot(manifest: manifest, state: next, guestWatermark: guestWatermark, syncID: UUID(), reason: nil)
        }
        if case .clips = patch {
            guard manifest.supports(next), let bytes = LiveLANCodec.encode(packet), bytes.count <= LiveLANRules.maxMessageBytes - 4096,
                  LiveLANCodec.encode(.event(event)) != nil else { return .rejected }
        }
        if case .mix = patch, !manifest.supports(next) { return .rejected }
        state = next
        return .accepted(event)
    }
}

extension LiveLANState {
    enum Receipt: Equatable { case applied, duplicate, needsSnapshot }
    mutating func receive(_ event: LiveLANEvent, in room: UUID) -> Receipt {
        guard event.room == room else { return .needsSnapshot }
        guard event.revision > revision else { return .duplicate }
        guard revision < UInt64.max, event.revision == revision + 1, event.sequence > 0 else { return .needsSnapshot }
        let writer = LiveLANWriter(author: event.author, revision: event.revision, sequence: event.sequence)
        switch event.patch {
        case .gain(let v):
            guard LiveLANRules.gain(v) else { return .needsSnapshot }
            gain = v
            gainWriter = writer
        case .clips(let changes):
            guard let clips = LiveLANRules.applying(changes, to: clips) else { return .needsSnapshot }
            self.clips = clips
            for change in changes { clipWriters[change.id] = writer }
            if clipWriters.count > LiveLANRules.maxWriters {
                let liveIDs = Set(clips.map(\.id))
                let removable = clipWriters.filter { !liveIDs.contains($0.key) }
                    .sorted { a, b in a.value.revision == b.value.revision
                        ? a.key.uuidString < b.key.uuidString : a.value.revision < b.value.revision }
                for entry in removable.prefix(clipWriters.count - LiveLANRules.maxWriters) {
                    clipWriters[entry.key] = nil
                }
            }
        case .mix(let changes):
            guard let next = LiveLANRules.applyingMix(changes, to: mixes), var writers = mixWriters else { return .needsSnapshot }
            mixes = next
            for change in changes { writers[change.trackID] = writer }
            mixWriters = writers
        case .transport(let t):
            guard t.valid else { return .needsSnapshot }
            transport = t
        }
        revision = event.revision
        return .applied
    }
}

// Clock synchronization uses the midpoint of a round trip after removing time spent on host.
// Lowest observed RTT wins (least queueing bias); no assumption of synchronized wall clocks.
struct LiveLANClock {
    private(set) var offset: Double?
    private(set) var bestRTT = Double.infinity
    private(set) var maxRTT = 0.0
    private(set) var invalidSamples = 0
    private(set) var validSamples = 0
    var jitter: Double { bestRTT.isFinite ? max(0, maxRTT - bestRTT) : .infinity }
    init() {}
    mutating func observe(sent: Double, hostReceived: Double, hostSent: Double, received: Double) {
        guard [sent, hostReceived, hostSent, received].allSatisfy({ $0.isFinite && $0 >= 0 }),
              received >= sent, hostSent >= hostReceived else { invalidSamples += 1; return }
        let rtt = received - sent - (hostSent - hostReceived)
        guard rtt.isFinite, rtt >= 0 else { invalidSamples += 1; return }
        maxRTT = max(maxRTT, min(60, rtt))
        guard rtt <= 2 else { invalidSamples += 1; return }
        validSamples += 1
        guard rtt < bestRTT else { return }
        bestRTT = rtt
        offset = ((hostReceived - sent) + (hostSent - received)) * 0.5
    }
    var internetQualityValid: Bool { validSamples > 0 && invalidSamples == 0 && offset != nil }
    func localTime(forHostTime time: Double) -> Double? { offset.map { time - $0 } }
}

enum LiveLANCodec {
    static func encode(_ message: LiveLANWire) -> Data? {
        guard let data = try? JSONEncoder().encode(message), data.count <= LiveLANRules.maxMessageBytes else { return nil }
        return data
    }
    static func decode(_ data: Data) -> LiveLANWire? {
        guard data.count <= LiveLANRules.maxMessageBytes else { return nil }
        return try? JSONDecoder().decode(LiveLANWire.self, from: data)
    }
}

/// Socket-independent Session boundary; both transports hand off the same scoped wire.
protocol LiveLink: AnyObject {
    var onConnection: (Bool) -> Void { get set }
    var onMessage: (LiveLANWire) -> Void { get set }
    var onError: (String) -> Void { get set }
    func send(_ message: LiveLANWire) -> Bool
    func close()
}

enum LiveInternetTiming {
    static func acceptable(maxRTT: Double, jitter: Double) -> Bool {
        maxRTT.isFinite && jitter.isFinite && maxRTT >= 0 && maxRTT <= 1 && jitter >= 0 && jitter <= 0.25 && jitter <= maxRTT
    }
    static func lead(maxRTT: Double, jitter: Double) -> Double {
        guard maxRTT.isFinite, jitter.isFinite else { return 2.5 }
        return min(2.5, max(0.75, 0.35 + max(0,maxRTT) + 2 * max(0,jitter)))
    }
}
