// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Source adapters do not know the engine, Session or local audio folder. Times are quarter
/// note beats, audio offsets are seconds until translated into a native Region. No external
/// plugin ID, file URL, bookmark or serialized executable state is carried into a new project.
struct InterchangeProject {
    enum Kind { case audio, midi, bus, master }
    struct Note {
        var pitch: Int
        var beat: Double
        var duration: Double
        var velocity: Int
        var channel: Int = 1
        var muted = false
        var chance: Double? = nil
    }
    struct Control { var beat: Double; var controller: Int; var value: Int }
    struct Automation {
        enum Target { case volume, pan }
        var target: Target
        var points: [(beat: Double, value: Double)]
    }
    struct Clip {
        var name: String
        var beat: Double
        var duration: Double
        var offset: Double = 0
        var loopStart: Double? = nil
        var loopLength: Double? = nil
        var notes: [Note] = []
        var controls: [Control] = []
        var media: String? = nil
        var fileSeconds: Double? = nil
        var fileRate: Double? = nil
        var fileChannels: Int? = nil
        /// Source-native frame trims resolved against the actual imported file header.
        var sourceFrameOffset: UInt64? = nil
        var sourceFrameLength: UInt64? = nil
        var sourceTempo: Double? = nil
        var warp: [(seconds: Double, beat: Double)] = []
        var muted = false
        var gainDB: Double = 0
        var fadeIn: Double = 0
        var fadeOut: Double = 0
    }
    struct Lane {
        var id: String
        var name: String
        var kind: Kind
        var color: String? = nil
        var volumeDB: Double = 0
        var pan: Double = 0
        var mute = false
        var solo = false
        var target: String? = nil
        var automation: [Automation] = []
        var clips: [Clip] = []
    }
    var format: String
    var name: String
    var bpm: Double = 120
    var meter = 4
    var denominator = 4
    var lanes: [Lane] = []
    // Optional validated embedded AAF PCM, keyed only by the adapter's generated WAV leaf.
    // The native staging step copies it into the same private package as external audio.
    var embeddedMedia: [String:Data] = [:]
    private(set) var warnings: [String: Int] = [:]
    mutating func warn(_ message: String, count: Int = 1) { if count > 0 { warnings[message, default: 0] += count } }
    var clipCount: Int { lanes.reduce(0) { $0 + $1.clips.count } }
    var noteCount: Int { lanes.reduce(0) { $0 + $1.clips.reduce(0) { $0 + $1.notes.count } } }
    var summary: String {
        var lines = ["\(format) · \(lanes.filter { $0.kind == .audio || $0.kind == .midi }.count) tracks · \(clipCount) clips · \(noteCount) notes"]
        lines += warnings.sorted { $0.key < $1.key }.map { "\($0.value) × \($0.key)" }
        return lines.joined(separator: "\n")
    }
    func validate() throws {
        guard bpm.isFinite, (20...400).contains(bpm), (1...16).contains(meter), [1,2,4,8,16,32,64].contains(denominator),
              !lanes.isEmpty, lanes.count <= 256, clipCount <= 30_000, noteCount <= 250_000,
              Set(lanes.map(\.id)).count == lanes.count, lanes.filter({ $0.kind == .master }).count <= 1 else {
            throw InterchangeFailure.limit("Project is empty or exceeds supported tempo, meter, track, clip or note limits.")
        }
        var embeddedBytes = 0
        for (name, data) in embeddedMedia {
            guard format == "AAF (audio edits)", name.hasPrefix("AAF-"), InputPath.mediaLeaf(name),
                  !data.isEmpty, data.count <= InterchangeArchive.xmlLimit-embeddedBytes else {
                throw InterchangeFailure.limit("Invalid or oversized AAF embedded media.")
            }
            embeddedBytes += data.count
        }
        let end = Double(meter * 9999)
        var automationCount = 0, warpCount = 0, controlCount = 0
        for lane in lanes {
            automationCount += lane.automation.reduce(0) { $0 + $1.points.count }
            guard automationCount <= 250_000, lane.automation.count <= 128,
                  lane.automation.allSatisfy({ $0.points.allSatisfy { $0.beat.isFinite && $0.beat >= 0 && $0.beat <= end && $0.value.isFinite } }) else { throw InterchangeFailure.limit("Invalid or excessive automation data.") }
            guard lane.name.utf8.count <= 1024, lane.volumeDB.isFinite, lane.pan.isFinite else {
                throw InterchangeFailure.invalid("Invalid track values.")
            }
            for clip in lane.clips {
                warpCount += clip.warp.count; controlCount += clip.controls.count
                guard warpCount <= 250_000, controlCount <= 250_000, clip.warp.count <= 4096,
                      clip.warp.allSatisfy({ $0.seconds.isFinite && $0.seconds >= 0 && $0.seconds <= end * 16 && $0.beat.isFinite && $0.beat >= 0 && $0.beat <= end }),
                      clip.fileSeconds.map({ $0.isFinite && $0 >= 0 && $0 <= end * 16 }) ?? true,
                      clip.fileRate.map({ $0.isFinite && (1...768_000).contains($0) }) ?? true,
                      clip.fileChannels.map({ (1...64).contains($0) }) ?? true,
                      (clip.sourceFrameOffset == nil) == (clip.sourceFrameLength == nil),
                      clip.sourceFrameOffset.map({ $0 <= 1_000_000_000_000 }) ?? true,
                      clip.sourceFrameLength.map({ $0 > 0 && $0 <= 1_000_000_000_000 }) ?? true,
                      clip.controls.allSatisfy({ $0.beat.isFinite && $0.beat >= 0 && $0.beat <= end && (0...129).contains($0.controller) && (0...($0.controller == 128 ? 16383 : 127)).contains($0.value) }) else { throw InterchangeFailure.limit("Invalid or excessive source metadata.") }
                guard clip.beat.isFinite, clip.duration.isFinite, clip.offset.isFinite, clip.beat >= 0,
                      clip.duration > 0, clip.beat + clip.duration <= end, clip.offset >= 0, clip.offset <= end,
                      clip.name.utf8.count <= 1024, clip.gainDB.isFinite,
                      clip.fadeIn.isFinite, clip.fadeIn >= 0, clip.fadeOut.isFinite, clip.fadeOut >= 0,
                      clip.loopLength.map({ $0.isFinite && $0 > 0 && $0 <= end }) ?? true,
                      clip.loopStart.map({ $0.isFinite && $0 >= 0 && $0 <= end }) ?? true,
                      clip.notes.allSatisfy({ (0...127).contains($0.pitch) && (1...127).contains($0.velocity)
                          && (1...16).contains($0.channel) && $0.beat.isFinite && $0.duration.isFinite
                          && $0.duration > 0 && $0.beat >= 0 && $0.beat + $0.duration <= end }) else {
                    throw InterchangeFailure.invalid("Invalid clip or note position, length or value.")
                }
            }
        }
    }
    static func label(_ value: String?, fallback: String) -> String {
        guard let value, !value.isEmpty else { return fallback }
        return String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(200))
    }
    static func db(_ linear: Double) -> Double { linear > 0 ? max(-120, min(6, 20 * log10(linear))) : -120 }
}

/// A small bounded DOM, deliberately ignoring external entities. Both source formats are UTF-8
/// XML. DTD declarations are refused before XMLParser receives data (internal expansion too).
final class InterchangeXML: NSObject, XMLParserDelegate {
    final class Node {
        let tag: String
        let attributes: [String: String]
        var children: [Node] = []
        init(_ tag: String, _ attributes: [String: String]) { self.tag = tag; self.attributes = attributes }
        subscript(_ key: String) -> String? { attributes[key] }
        func child(_ tag: String) -> Node? { children.first { $0.tag == tag } }
        func all(_ tag: String) -> [Node] { children.filter { $0.tag == tag } }
        func walk(_ tag: String) -> [Node] {
            var out: [Node] = []
            func visit(_ node: Node) {
                if node.tag == tag { out.append(node) }
                for child in node.children { visit(child) }
            }
            visit(self); return out
        }
        func number(_ key: String, _ fallback: Double = 0) -> Double {
            guard let value = attributes[key] else { return fallback }
            return Double(value) ?? .nan
        }
        func val(_ childName: String, _ fallback: Double = 0) -> Double { child(childName)?.number("Value", fallback) ?? fallback }
        func flag(_ key: String) -> Bool { attributes[key] == "true" || attributes[key] == "1" }
        func value(_ childName: String) -> String? { child(childName)?["Value"] }
    }
    private var stack: [Node] = []
    private var root: Node?
    private var count = 0
    private var refused = false
    private var cancelled: () -> Bool = { false }

    static func parse(_ data: Data, cancelled: @escaping () -> Bool = { false }) throws -> Node {
        guard data.count <= InterchangeArchive.xmlLimit, String(data: data, encoding: .utf8) != nil,
              data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil,
              !data.contains(0) else { throw InterchangeFailure.invalid("Unsupported XML encoding, DTD, or size.") }
        let reader = InterchangeXML()
        reader.cancelled = cancelled
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.refused, let root = reader.root, reader.stack.isEmpty else {
            if cancelled() { throw InterchangeFailure.cancelled }
            throw InterchangeFailure.invalid("Invalid or oversized project XML.")
        }
        return root
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        count += 1
        guard count <= 400_000, stack.count < 96, attributeDict.count <= 128,
              !attributeDict.values.contains(where: { $0.utf8.count > 16_384 }), !cancelled() else {
            refused = true; parser.abortParsing(); return
        }
        let node = Node(elementName, attributeDict)
        if let parent = stack.last { parent.children.append(node) } else { root = node }
        stack.append(node)
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }
}

/// DAWproject 1.0 XML timeline adapter. Source layout is permitted to use nested clips. A
/// general child timeline is flattened only within the parent playback window. Unsupported
/// cases are counted rather than silently presenting invented timings.
enum DAWProjectInterchange {
    typealias Node = InterchangeXML.Node
    static func parse(_ data: Data, name: String, cancelled: @escaping () -> Bool = { false }) throws -> InterchangeProject {
        let root = try InterchangeXML.parse(data, cancelled: cancelled)
        guard root.tag == "Project", root["version"]?.hasPrefix("1.") == true,
              let structure = root.child("Structure") else { throw InterchangeFailure.unsupported("Unsupported DAWproject format or version.") }
        var song = InterchangeProject(format: "DAWproject", name: name)
        let transport = root.child("Transport")
        song.bpm = transport?.child("Tempo")?.number("value", 120) ?? 120
        let meter = transport?.child("TimeSignature")
        song.meter = Int(meter?["numerator"] ?? "") ?? 4
        song.denominator = Int(meter?["denominator"] ?? "") ?? 4
        var laneIDs: [String: Int] = [:], channelIDs: [String: String] = [:]
        var targets: [String: (Int, InterchangeProject.Automation.Target)] = [:]
        func add(_ node: Node, parent: String?) {
            guard node.tag == "Track", let id = node["id"], laneIDs[id] == nil else { return }
            let channel = node.child("Channel"), type = node["contentType"] ?? ""
            let role = channel?["role"] ?? ""
            let kind: InterchangeProject.Kind = role == "master" ? .master : (role == "effect" || role == "group" ? .bus : (type.contains("notes") ? .midi : .audio))
            let index = song.lanes.count
            var lane = InterchangeProject.Lane(id: id, name: InterchangeProject.label(node["name"], fallback: "Track \(index + 1)"), kind: kind)
            lane.color = node["color"]
            lane.target = channel?["destination"] ?? parent
            lane.mute = channel?.child("Mute")?.flag("value") ?? false
            lane.solo = channel?.child("Solo")?.flag("value") ?? false
            if let volume = channel?.child("Volume") {
                lane.volumeDB = volume["unit"] == "decibel" ? volume.number("value") : InterchangeProject.db(volume.number("value", 1))
                if let parameter = volume["id"] { targets[parameter] = (index, .volume) }
            }
            if let pan = channel?.child("Pan") {
                lane.pan = pan.number("value", 0.5) * 2 - 1
                if let parameter = pan["id"] { targets[parameter] = (index, .pan) }
            }
            if let ch = channel?["id"] { channelIDs[ch] = id }
            song.warn("foreign devices not restored", count: channel?.child("Devices")?.children.count ?? 0)
            song.warn("send routing not restored", count: channel?.child("Sends")?.children.count ?? 0)
            laneIDs[id] = index; song.lanes.append(lane)
            for child in node.all("Track") { add(child, parent: kind == .bus ? id : parent) }
        }
        for node in structure.all("Track") { add(node, parent: nil) }
        for i in song.lanes.indices { if let to = song.lanes[i].target { song.lanes[i].target = channelIDs[to] ?? to } }
        if let arrangement = root.child("Arrangement") {
            var expansionBudget = 100_000, noteBudget = 250_000, clipTotal = 0
            for lanes in arrangement.walk("Lanes") {
                guard let id = lanes["track"], let index = laneIDs[id] else { continue }
                for clips in lanes.all("Clips") {
                    for node in clips.all("Clip") {
                        var result: [InterchangeProject.Clip] = []
                        flatten(node, timelineSeconds: clips["timeUnit"] == "seconds", bpm: song.bpm,
                                base: 0, lower: 0, upper: Double(song.meter * 9999), into: &result, song: &song, work: &expansionBudget, notesRemaining: &noteBudget)
                        clipTotal += result.count
                        guard clipTotal <= 30_000, expansionBudget > 0, noteBudget >= 0 else { throw InterchangeFailure.limit("Expanded DAWproject exceeds clip or note limit.") }
                        song.lanes[index].clips += result
                    }
                }
            }
            for points in arrangement.walk("Points") {
                guard let parameter = points.child("Target")?["parameter"], let (index, target) = targets[parameter] else {
                    if points.child("Target")?["parameter"] == transport?.child("Tempo")?["id"] && points.child("Target")?["parameter"] != nil {
                        song.warn("tempo automation approximated by opening tempo")
                    } else if points.child("Target")?["parameter"] == transport?.child("TimeSignature")?["id"] && points.child("Target")?["parameter"] != nil {
                        song.warn("later meter changes not restored")
                    } else { song.warn("unsupported automation lane") }
                    continue
                }
                let values = points.all("RealPoint").compactMap { point -> (Double, Double)? in
                    let time = point.number("time") * (points["timeUnit"] == "seconds" ? song.bpm / 60 : 1)
                    let value = point.number("value")
                    guard time.isFinite, time >= 0, value.isFinite else { return nil }
                    let normalized = target == .volume ? (points["unit"] == "decibel" ? value : InterchangeProject.db(value)) : value * 2 - 1
                    return (time, normalized)
                }
                if !values.isEmpty {
                    song.lanes[index].automation.append(.init(target: target, points: values.sorted { $0.0 < $1.0 }))
                    if points.all("RealPoint").contains(where: { $0["interpolation"] != nil && $0["interpolation"] != "linear" }) { song.warn("automation curves approximated") }
                }
            }
        }
        song.warn("launcher scenes not imported", count: root.all("Scenes").reduce(0) { $0 + $1.children.count })
        if song.lanes.contains(where: { $0.kind == .midi && !$0.clips.isEmpty }) { song.warn("original instruments unavailable; editable MIDI retained") }
        try song.validate()
        return song
    }

    private static func flatten(_ node: Node, timelineSeconds: Bool, bpm: Double, base: Double, lower: Double, upper: Double,
                                into result: inout [InterchangeProject.Clip], song: inout InterchangeProject, work: inout Int, notesRemaining: inout Int) {
        guard work > 0, notesRemaining >= 0 else { return }; work -= 1
        guard result.count < 30_000 else { song.warn("clip limit reached"); return }
        let factor = timelineSeconds ? bpm / 60 : 1
        let start = base + node.number("time") * factor
        let duration = node.number("duration") * factor
        let contentSeconds = node["contentTimeUnit"] == "seconds"
        let contentFactor = contentSeconds ? bpm / 60 : 1
        let playStart = node.number("playStart") * contentFactor
        let visibleStart = max(lower, start), visibleEnd = min(upper, start + duration)
        guard start.isFinite, duration.isFinite, duration > 0, visibleEnd > visibleStart, playStart.isFinite, playStart >= 0,
              abs(start) <= 2_560_000, duration <= 2_560_000, playStart <= 2_560_000 else {
            song.warn("invalid or cropped clip"); return
        }
        let loopStart = node["loopStart"].map { _ in node.number("loopStart") * contentFactor }
        let loopEnd = node["loopEnd"].map { _ in node.number("loopEnd") * contentFactor }
        let loopLength = loopStart.flatMap { a in loopEnd.flatMap { b in b > a ? b - a : nil } }
        if let nested = node.child("Clips") {
            // Children are anchored in the parent content timeline. Expand loop repetitions only
            // up to the project clip budget; each uses the same exact source window.
            let nestedSeconds = nested["timeUnit"] == "seconds" || (nested["timeUnit"] == nil && contentSeconds)
            let childClips = nested.all("Clip")
            guard childClips.count <= 30_000 else { song.warn("nested clip limit reached"); return }
            if let loopLength, let loopStart, duration > loopLength, loopLength > 1e-6, loopStart.isFinite, abs(loopStart) <= 2_560_000 {
                let first = Int(max(0, min(30_000, floor((playStart - loopStart) / loopLength))))
                let last = Int(max(0, min(30_000, ceil((playStart + duration - loopStart) / loopLength))))
                if first < last {
                    for repeatIndex in first..<min(last, first + 1024) where result.count < 30_000 && work > 0 {
                        let origin = start - playStart + Double(repeatIndex) * loopLength
                        let a = max(visibleStart, origin + loopStart)
                        let b = min(visibleEnd, origin + loopStart + loopLength)
                        for child in childClips where result.count < 30_000 && work > 0 {
                            flatten(child, timelineSeconds: nestedSeconds, bpm: bpm, base: origin, lower: a, upper: b, into: &result, song: &song, work: &work, notesRemaining: &notesRemaining)
                        }
                    }
                }
                song.warn("nested clip loop flattened")
                if last - first > 1024 { song.warn("nested clip repetition limit reached") }
            } else {
                for child in childClips { flatten(child, timelineSeconds: nestedSeconds, bpm: bpm, base: start - playStart,
                                                  lower: visibleStart, upper: visibleEnd, into: &result, song: &song, work: &work, notesRemaining: &notesRemaining) }
            }
            if node.number("fadeInTime") != 0 || node.number("fadeOutTime") != 0 { song.warn("outer nested fades not restored") }
            return
        }
        var clip = InterchangeProject.Clip(name: InterchangeProject.label(node["name"], fallback: "Clip"), beat: visibleStart,
                                           duration: visibleEnd - visibleStart, offset: playStart + visibleStart - start)
        clip.muted = node["enable"] == "false"
        clip.loopStart = loopStart; clip.loopLength = loopLength
        let fadeFactor = node["fadeTimeUnit"] == "seconds" ? bpm / 60 : 1
        clip.fadeIn = max(0, node.number("fadeInTime") * fadeFactor)
        clip.fadeOut = max(0, node.number("fadeOutTime") * fadeFactor)
        if let notes = node.child("Notes") {
            let noteFactor = notes["timeUnit"] == "seconds" || (notes["timeUnit"] == nil && contentSeconds) ? bpm / 60 : 1
            let sourceNotes = notes.all("Note")
            notesRemaining -= sourceNotes.count
            guard notesRemaining >= 0 else { return }
            for note in sourceNotes {
                let key = Int(note["key"] ?? ""), time = note.number("time") * noteFactor, length = note.number("duration") * noteFactor
                let velocity = note.number("vel", 0.8)
                guard let key, (0...127).contains(key), time.isFinite, time >= 0, length.isFinite, length > 0,
                      velocity.isFinite else { song.warn("invalid MIDI note"); continue }
                let channel = Int(note["channel"] ?? "") ?? 0
                guard (0...15).contains(channel) else { song.warn("invalid MIDI channel"); continue }
                clip.notes.append(.init(pitch: key, beat: time, duration: length,
                                        velocity: Int((min(1, max(1.0 / 127, velocity)) * 127).rounded()), channel: channel + 1))
            }
            result.append(clip)
            return
        }
        let warps = node.child("Warps")
        if let audio = node.child("Audio") ?? warps?.child("Audio"), let path = audio.child("File")?["path"] {
            clip.media = path
            clip.fileSeconds = audio["duration"].map { _ in audio.number("duration") }
            clip.fileRate = audio["sampleRate"].map { _ in audio.number("sampleRate") }
            clip.fileChannels = Int(audio["channels"] ?? "")
            if let warps {
                let timeFactor = warps["timeUnit"] == "seconds" ? bpm / 60 : 1
                let markers = warps.all("Warp").map { ($0.number("contentTime"), $0.number("time") * timeFactor) }
                if warps["contentTimeUnit"] == "seconds", markers.count >= 2,
                   let first = markers.first, first.0 == 0, first.1 == 0,
                   let last = markers.last, last.0 > 0, last.1 > 0,
                   markers.allSatisfy({ $0.0.isFinite && $0.1.isFinite }) {
                    let tempo = 60 * last.1 / last.0
                    if (1...999).contains(tempo) {
                        clip.sourceTempo = tempo
                        clip.warp = Array(markers.dropFirst())
                    } else { song.warn("unsupported audio stretch ratio") }
                } else { song.warn("unsupported warp map") }
            } else if contentSeconds { clip.offset = (playStart + visibleStart - start) * 60 / bpm }
            if clip.name == "Clip" { clip.name = InterchangeProject.label((path as NSString).lastPathComponent, fallback: "Audio") }
            // Non-warped audio offset is seconds; warped audio offset stays in content beats.
            if clip.sourceTempo == nil && !contentSeconds { clip.offset *= 60 / bpm }
            result.append(clip)
        } else { song.warn("unsupported clip content") }
    }
}
