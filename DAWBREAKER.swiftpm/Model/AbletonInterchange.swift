// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Live Set XML is gzip compressed. Read the arrangement only, not the Session View slots
/// or automation events in plugin/device state. The file never grants access to its absolute
/// macOS/Windows paths; media paths are labels until resolved within a chosen project folder.
enum AbletonInterchange {
    typealias Node = InterchangeXML.Node
    static func parse(_ data: Data, name: String, cancelled: @escaping () -> Bool = { false }) throws -> InterchangeProject {
        let xml = try InterchangeArchive.gzip(data, cancelled: cancelled)
        let root = try InterchangeXML.parse(xml, cancelled: cancelled)
        guard root.tag == "Ableton", let live = root.child("LiveSet"), let tracks = live.child("Tracks") else {
            throw InterchangeFailure.invalid("Not a recognized Ableton Live Set.")
        }
        var song = InterchangeProject(format: "Ableton Live", name: name)
        let main = live.child("MainTrack") ?? live.child("MasterTrack")
        let mixer = main?.child("DeviceChain")?.child("Mixer")
        song.bpm = mixer?.child("Tempo")?.val("Manual", 120) ?? 120
        let tempoID = mixer?.child("Tempo")?.child("AutomationTarget")?["Id"]
        let meterID = mixer?.child("TimeSignature")?.child("AutomationTarget")?["Id"]
        var signature = mixer?.child("TimeSignature")?["Value"] ?? mixer?.child("TimeSignature")?.value("Manual")
        for envelope in main?.child("AutomationEnvelopes")?.walk("AutomationEnvelope") ?? [] {
            let targetID = envelope.child("EnvelopeTarget")?.value("PointeeId")
            if let tempoID, targetID == tempoID {
                let events = envelope.walk("FloatEvent")
                if let opening = events.last(where: { $0.number("Time") <= 0 }) { song.bpm = opening.number("Value", song.bpm) }
                song.warn("tempo changes approximated by opening tempo", count: events.filter { $0.number("Time") > 0 }.count)
            } else if let meterID, targetID == meterID {
                let events = envelope.walk("EnumEvent")
                if let opening = events.last(where: { $0.number("Time") <= 0 }) { signature = opening["Value"] }
                song.warn("later meter changes not restored", count: events.filter { $0.number("Time") > 0 }.count)
            } else { song.warn("master automation not restored") }
        }
        if let signature, let code = Int(signature), (0..<5 * 99).contains(code) {
            // Live stores (numerator - 1) + 99 * log2(denominator), so 201 = 4/4.
            song.meter = code % 99 + 1
            song.denominator = 1 << (code / 99)
        }
        var clipTotal = 0, noteTotal = 0
        for track in tracks.children {
            if cancelled() { throw InterchangeFailure.cancelled }
            let kind: InterchangeProject.Kind
            switch track.tag {
            case "MidiTrack": kind = .midi
            case "AudioTrack": kind = .audio
            case "GroupTrack", "ReturnTrack": kind = .bus
            default: song.warn("unsupported track type"); continue
            }
            let id = track["Id"] ?? "track-\(song.lanes.count)"
            let name = track.child("Name")?.value("EffectiveName") ?? track.child("Name")?.value("UserName")
            var lane = InterchangeProject.Lane(id: id, name: InterchangeProject.label(name, fallback: "Track \(song.lanes.count + 1)"), kind: kind)
            let group = track.value("TrackGroupId")
            if let group, group != "-1" { lane.target = group }
            let deviceChain = track.child("DeviceChain")
            let mix = deviceChain?.child("Mixer")
            lane.volumeDB = InterchangeProject.db(mix?.child("Volume")?.val("Manual", 1) ?? 1)
            lane.pan = mix?.child("Pan")?.val("Manual") ?? 0
            lane.mute = mix?.child("Speaker")?.value("Manual") == "false"
            lane.solo = track.value("Solo") == "true" || mix?.value("SoloSink") == "true"
            if let routing = deviceChain?.child("AudioOutputRouting")?.value("Target"),
               !routing.contains("Master") && !routing.contains("Main") && !routing.contains("Group") {
                song.warn("non-group output routing not restored")
            }
            song.warn("send routing not restored", count: mix?.child("Sends")?.children.count ?? 0)
            song.warn("foreign devices not restored", count: deviceChain?.child("DeviceChain")?.child("Devices")?.children.count ?? 0)
            if let color = Int(track.value("Color") ?? track.value("ColorIndex") ?? ""), color >= 0 {
                // The legacy palette index has no stable color across Live versions.
                lane.color = "index:\(color)"
            }
            let seq = deviceChain?.child("MainSequencer")
            let automation = seq?.walk("ArrangerAutomation") ?? []
            for arrangement in automation {
                let tag = kind == .midi ? "MidiClip" : "AudioClip"
                for node in arrangement.child("Events")?.all(tag) ?? [] {
                    if let clip = parseClip(node, kind: kind, bpm: song.bpm, song: &song) {
                        clipTotal += 1; noteTotal += clip.notes.count
                        guard clipTotal <= 30_000, noteTotal <= 250_000 else {
                            throw InterchangeFailure.limit("Ableton Set exceeds clip or note limits.")
                        }
                        lane.clips.append(clip)
                    }
                }
            }
            // Mixer manual settings and their associated parameter IDs are explicit. Other
            // envelopes can refer to unavailable third party devices; never invent bindings.
            let targets: [(InterchangeProject.Automation.Target, String?)] = [
                (.volume, mix?.child("Volume")?.child("AutomationTarget")?["Id"]),
                (.pan, mix?.child("Pan")?.child("AutomationTarget")?["Id"])
            ]
            for envelope in track.child("AutomationEnvelopes")?.walk("AutomationEnvelope") ?? [] {
                let targetID = envelope.child("EnvelopeTarget")?.value("PointeeId")
                guard let targetID, let target = targets.first(where: { $0.1 == targetID })?.0 else {
                    song.warn("unsupported automation lane"); continue
                }
                let nodes = envelope.child("Automation")?.child("Events")?.all("FloatEvent") ?? []
                var values: [(Double, Double)] = []
                for event in nodes {
                    let t = event.number("Time"), v = event.number("Value")
                    guard t.isFinite, v.isFinite else { continue }
                    // Live's initial-state sentinel precedes the beginning of the arrangement.
                    values.append((max(0, t), target == .volume ? InterchangeProject.db(v) : v))
                    if event["CurveControl1X"] != nil || event["CurveControl2X"] != nil { song.warn("automation curve approximated") }
                }
                if !values.isEmpty { lane.automation.append(.init(target: target, points: values.sorted { $0.0 < $1.0 })) }
            }
            guard song.lanes.count < 256 else { throw InterchangeFailure.limit("Too many Ableton tracks.") }
            song.lanes.append(lane)
        }
        if let main {
            var lane = InterchangeProject.Lane(id: "__master__", name: "Master", kind: .master)
            lane.volumeDB = InterchangeProject.db(mixer?.child("Volume")?.val("Manual", 1) ?? 1)
            lane.pan = mixer?.child("Pan")?.val("Manual") ?? 0
            song.lanes.append(lane)
            song.warn("master effects not restored", count: main.child("DeviceChain")?.child("DeviceChain")?.child("Devices")?.children.count ?? 0)

        }
        if song.lanes.contains(where: { $0.kind == .midi && !$0.clips.isEmpty }) { song.warn("original instruments unavailable; editable MIDI retained") }
        song.warn("Session View clips are not imported")
        try song.validate()
        return song
    }

    private static func parseClip(_ node: Node, kind: InterchangeProject.Kind, bpm: Double,
                                  song: inout InterchangeProject) -> InterchangeProject.Clip? {
        let start = node.val("CurrentStart", node.number("Time")), end = node.val("CurrentEnd", .nan)
        guard start.isFinite, start >= 0, end.isFinite, end > start else { song.warn("invalid clip timing"); return nil }
        let loop = node.child("Loop")
        let loopStart = loop?.val("LoopStart") ?? 0, loopEnd = loop?.val("LoopEnd") ?? 0
        let relative = loop?.val("StartRelative") ?? 0
        let looping = loop?.value("LoopOn") == "true"
        let contentStart = looping ? loopStart + relative : (loop?.val("OutMarker", .nan).isFinite == true ? loop?.val("LoopStart") ?? 0 : loopStart)
        var clip = InterchangeProject.Clip(name: InterchangeProject.label(node.value("Name"), fallback: "Clip"), beat: start,
                                           duration: end - start, offset: max(0, contentStart))
        if looping, loopEnd > loopStart {
            clip.loopStart = max(0, loopStart); clip.loopLength = loopEnd - loopStart
        }
        clip.muted = node.value("Disabled") == "true"
        if kind == .midi {
            for key in node.child("Notes")?.walk("KeyTrack") ?? [] {
                guard let pitch = Int(key.value("MidiKey") ?? ""), (0...127).contains(pitch) else { continue }
                for event in key.child("Notes")?.all("MidiNoteEvent") ?? [] {
                    let time = event.number("Time"), length = event.number("Duration"), velocity = event.number("Velocity", 100)
                    guard time.isFinite, length.isFinite, length > 0, velocity.isFinite else { song.warn("invalid MIDI note"); continue }
                    if time < 0 { song.warn("negative MIDI content time skipped"); continue }
                    let chance = event["Probability"].flatMap(Double.init).flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
                    clip.notes.append(.init(pitch: pitch, beat: time, duration: length,
                                            velocity: Int(min(127, max(1, velocity.rounded()))),
                                            muted: event["IsEnabled"] == "false", chance: chance))
                }
            }
            if node.child("Envelopes")?.children.isEmpty == false { song.warn("clip envelopes not restored") }
            return clip
        }
        guard let ref = node.child("SampleRef") else { song.warn("missing audio clip reference"); return nil }
        let file = ref.child("FileRef")
        let oldRelative = file?.child("Data")?.all("RelativePathElement").compactMap { $0["Dir"] }.joined(separator: "/")
        let relativePath = file?.value("RelativePath") ?? oldRelative
        let absolutePath = file?.value("Path")
        clip.media = (relativePath?.isEmpty == false ? relativePath : absolutePath) ?? "Offline.wav"
        clip.fileSeconds = ref.value("DefaultDuration").flatMap(Double.init).flatMap { duration in
            ref.value("DefaultSampleRate").flatMap(Double.init).flatMap { $0 > 0 ? duration / $0 : nil }
        }
        clip.fileRate = ref.value("DefaultSampleRate").flatMap(Double.init)
        clip.gainDB = InterchangeProject.db(node.val("SampleVolume", 1))
        let warped = node.value("IsWarped") == "true"
        if warped {
            let marks = node.child("WarpMarkers")?.all("WarpMarker") ?? []
            let pairs = marks.map { ($0.number("SecTime"), $0.number("BeatTime")) }
            if pairs.count >= 2, pairs.count <= 4096, let first = pairs.first, let last = pairs.last,
               abs(first.0) < 1e-9, last.0 > 0, last.1 > first.1,
               pairs.allSatisfy({ $0.0.isFinite && $0.1.isFinite }),
               zip(pairs, pairs.dropFirst()).allSatisfy({ $0.0.0 < $0.1.0 && $0.0.1 < $0.1.1 }),
               clip.offset >= first.1, (clip.loopStart ?? clip.offset) >= first.1 {
                let penultimate = pairs[pairs.count - 2]
                let tempo = (last.1 - penultimate.1) * 60 / (last.0 - penultimate.0)
                if (1...999).contains(tempo) {
                    clip.sourceTempo = tempo
                    clip.offset -= first.1
                    if let start = clip.loopStart { clip.loopStart = start - first.1 }
                    clip.warp = pairs.dropFirst().map { ($0.0, $0.1 - first.1) }
                }
                else { song.warn("unsupported audio stretch ratio") }
            } else { song.warn("unsupported warp map; audio unwarped") }
            if clip.sourceTempo == nil { clip.offset *= 60 / bpm }
            if node.value("IsSongTempoLeader") == "true" { song.warn("audio tempo leadership not restored") }
        }
        // Live stores the unwarped audio loop positions in seconds.
        if !warped, let length = clip.loopLength {
            clip.loopLength = length * bpm / 60
            clip.loopStart = (clip.loopStart ?? 0) * bpm / 60
        }
        if let fades = node.child("Fades") {
            clip.fadeIn = max(0, fades.val("FadeInLength"))
            clip.fadeOut = max(0, fades.val("FadeOutLength"))
        }
        return clip
    }
}
