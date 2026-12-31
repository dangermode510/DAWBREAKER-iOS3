// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation

/// Runs on FileLoading.queue, with scope open for the entire read. All generated data is
/// staged in a fresh private package; no tape/Audio file in the store is touched before
/// the user accepts the compatibility report. ProjectStore.importProject commits that
/// package using its existing safe unique-name, media-remapping and atomic publish path.
enum ProjectInterchangeImport {
    static let foreignExtensions: Set<String> = ["dawproject", "als", "flp", "flm", "logicx", "ptx", "ptf", "pts", "aaf", "zip"]
    static let selectableExtensions = foreignExtensions.union(ImportLimits.midiExtensions)

    struct Prepared: Identifiable {
        let id = UUID()
        let directory: URL
        let summary: String
        func discard() { try? FileManager.default.removeItem(at: directory) }
    }

    private struct Source {
        let root: URL?
        let zip: InterchangeArchive.Zip?
        let filePaths: [String]
        func resolve(_ reference: String) -> String? {
            // Foreign absolute paths are never opened. A basename may locate a collected
            // file only inside the explicitly selected folder/archive and only if unique.
            let normalized = reference.replacingOccurrences(of: "\\", with: "/")
            guard !normalized.split(separator: "/").contains("..") else { return nil }
            if let root, InputPath.parts(normalized) != nil, filePaths.contains(normalized),
               InputPath.inside(root, normalized, nested: true, media: true) != nil { return normalized }
            if zip != nil, InputPath.parts(normalized) != nil, filePaths.contains(normalized),
               InputPath.mediaLeaf((normalized as NSString).lastPathComponent) { return normalized }
            let label = (normalized as NSString).lastPathComponent
            guard InputPath.mediaLeaf(label), !normalized.contains("%") else { return nil }
            let folded = label.precomposedStringWithCanonicalMapping.lowercased()
            let matches = filePaths.filter { ($0 as NSString).lastPathComponent.precomposedStringWithCanonicalMapping.lowercased() == folded }
            return matches.count == 1 ? matches[0] : nil
        }
        func bytes(_ path: String, limit: Int, ticket: LoadTicket) throws -> Data {
            if let zip { return try zip.member(path, limit: limit, cancelled: { ticket.isCancelled }) }
            guard let root, let url = InputPath.inside(root, path, nested: true),
                  FileLoading.makeLocal(url, ticket: ticket) == .local else { throw InterchangeFailure.invalid("A project source file is unavailable.") }
            return try InterchangeArchive.read(url, limit: limit)
        }
        func copy(_ path: String, to output: URL, ticket: LoadTicket) throws {
            if ticket.isCancelled { throw InterchangeFailure.cancelled }
            if let zip {
                guard FileManager.default.createFile(atPath: output.path, contents: nil) else { throw InterchangeFailure.invalid("Unable to stage media.") }
                let file = try FileHandle(forWritingTo: output)
                defer { try? file.close() }
                try zip.extract(path, limit: InterchangeArchive.mediaLimit, cancelled: { ticket.isCancelled }) {
                    try file.write(contentsOf: $0)
                }
            } else {
                guard let root, let url = InputPath.inside(root, path, nested: true, media: true),
                      FileLoading.makeLocal(url, ticket: ticket) == .local,
                      ImportLimits.refusal(url, kind: .audio, checkExtension: false) == nil else {
                    throw InterchangeFailure.invalid("Missing or unsupported media.")
                }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size <= InterchangeArchive.mediaLimit else { throw InterchangeFailure.limit("Audio file exceeds import limit.") }
                try FileManager.default.copyItem(at: url, to: output)
            }
        }
    }

    /// Only root-level exact native package selection uses the old native import workflow.
    static func isNative(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ImportLimits.extensions(.project).contains(ext) { return true }
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return items.contains { $0.pathExtension.lowercased() == "dawbreaker" && InputPath.inside(url, $0.lastPathComponent) != nil }
    }

    static func prepare(_ picked: URL, store: ProjectStore, ticket: LoadTicket) throws -> Prepared {
        let scope = picked.startAccessingSecurityScopedResource()
        defer { if scope { picked.stopAccessingSecurityScopedResource() } }
        guard FileLoading.makeLocal(picked, ticket: ticket) == .local, !ticket.isCancelled else {
            throw InterchangeFailure.invalid("Unable to download or open the selected project.")
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-Interchange-" + UUID().uuidString, isDirectory: true)
        let stagedAudio = directory.appendingPathComponent(ProjectPackage.audioFolderName, isDirectory: true)
        try fm.createDirectory(at: stagedAudio, withIntermediateDirectories: true)
        var succeeded = false
        defer { if !succeeded { try? fm.removeItem(at: directory) } }
        let name = ProjectRename.importName(picked.deletingPathExtension().lastPathComponent)
        let ext = picked.pathExtension.lowercased()
        let isFolder = (try? picked.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))?.isDirectory == true
        let source: Source
        var plan: InterchangeProject
        if ext == "dawproject" || ext == "zip" {
            let archive = try InterchangeArchive.Zip(InterchangeArchive.read(picked, limit: InterchangeArchive.archiveLimit))
            source = Source(root: nil, zip: archive, filePaths: archive.entries.keys.sorted())
            if let xml = archive.entries["project.xml"], xml.size <= InterchangeArchive.xmlLimit {
                plan = try DAWProjectInterchange.parse(archive.member("project.xml", cancelled: { ticket.isCancelled }), name: name,
                                                       cancelled: { ticket.isCancelled })
            } else if ext == "dawproject" {
                throw InterchangeFailure.invalid("DAWproject archive is missing project.xml.")
            } else {
                plan = try fromSource(source, name: name, ticket: ticket)
            }
        } else if isFolder {
            guard !foreignExtensions.contains(ext) || ext == "logicx" else { throw unsupported(ext) }
            let paths = try list(picked, ticket: ticket)
            source = Source(root: picked, zip: nil, filePaths: paths)
            plan = ext == "logicx" ? try logic(source, prefix: "", name: name, ticket: ticket) : try fromSource(source, name: name, ticket: ticket)
        } else {
            source = Source(root: nil, zip: nil, filePaths: [])
            switch ext {
            case "als":
                plan = try AbletonInterchange.parse(InterchangeArchive.read(picked, limit: InterchangeArchive.xmlLimit), name: name,
                                                    cancelled: { ticket.isCancelled })
                plan.warn("pick the complete project folder to include collected media")
            case "ptx", "ptf", "pts":
                plan = try ProToolsInterchange.parse(InterchangeArchive.read(picked, limit: InterchangeArchive.xmlLimit), name: name,
                                                     cancelled: { ticket.isCancelled })
                plan.warn("pick the complete Pro Tools session folder to include the Audio Files directory")
            case "aaf":
                plan = try AAFInterchange.parse(InterchangeArchive.read(picked, limit: InterchangeArchive.xmlLimit), name: name,
                                                cancelled: { ticket.isCancelled })
                if plan.lanes.contains(where: { $0.clips.contains(where: { $0.media.map { plan.embeddedMedia[$0] == nil } ?? false }) }) {
                    plan.warn("pick the complete AAF project folder to include external media")
                }
            case "flp":
                plan = try FLStudioInterchange.parse(InterchangeArchive.read(picked, limit: InterchangeArchive.xmlLimit), name: name,
                                                     cancelled: { ticket.isCancelled })
                plan.warn("pick a zipped loop package or collected project folder to include media")
            default:
                guard ImportLimits.midiExtensions.contains(ext) else { throw unsupported(ext) }
                plan = try midi(InterchangeArchive.read(picked, limit: Int(ImportLimits.maxBytes(.midi))), name: name)
            }
        }
        try plan.validate()
        let project = try native(plan: &plan, source: source, stagedAudio: stagedAudio, ticket: ticket)
        guard !ticket.isCancelled else { throw InterchangeFailure.cancelled }
        if let problem = ProjectIntegrity.problem(tempo: project.tempo, metre: project.timeSignature,
                                                  channels: project.allChannels, transport: project.transport, audioClips: project.audioClips) {
            throw InterchangeFailure.invalid(problem)
        }
        let file = directory.appendingPathComponent("Import.dawbreaker")
        try store.writeProject(project, to: file)
        guard (try store.load(file)).id == project.id else { throw InterchangeFailure.invalid("The staged project did not reopen.") }
        succeeded = true
        let regionCount = project.tracks.reduce(0) { $0 + $1.regions.count }
        let importedNotes = project.tracks.reduce(0) { $0 + $1.regions.reduce(0) { $0 + $1.notes.count } }
        let offline = project.audioClips.filter(\.isReferenced).count
        let converted = "Ready: \(project.tracks.count) tracks · \(regionCount) regions · \(importedNotes) editable notes · \(project.audioClips.count - offline) audio files · \(offline) offline files"
        return Prepared(directory: directory, summary: converted + "\nSource: " + plan.summary)
    }

    private static func unsupported(_ ext: String) -> InterchangeFailure {
        let format: String
        switch ext {
        case "logicx": return .unsupported("Select the Logic Pro .logicx package/folder, or a ZIP of it, including Resources and Alternatives. Older unrecognized formats need aligned stems and Standard MIDI.")
        case "ptx", "ptf", "pts": return .unsupported("This Pro Tools session layout is not recognized. Select a supported file or export aligned stems and MIDI.")
        case "flm": return .unsupported("FL Studio Mobile .flm sessions are not yet readable natively. Export a desktop FLP (partial import), or aligned stems and Standard MIDI into a separate folder.")
        case "aaf": return .unsupported("Select one little-endian AAF file (or its collected folder/ZIP) with supported PCM audio edits and zero-origin timeline slots. Unknown structures need aligned stems and MIDI.")
        default: format = ext.uppercased()
        }
        return .unsupported("\(format) native sessions are not yet readable. Export aligned audio tracks starting at bar 1 and a Standard MIDI File into a separate folder, then import that folder. This does not restore the original plugins or clip edits.")
    }

    private static func list(_ root: URL, ticket: LoadTicket) throws -> [String] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]
        guard (try root.resourceValues(forKeys: keys)).isSymbolicLink != true,
              let en = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else {
            throw InterchangeFailure.invalid("Unable to read collected project folder.")
        }
        var out: [String] = [], count = 0
        for case let url as URL in en {
            if ticket.isCancelled { throw InterchangeFailure.cancelled }
            count += 1
            guard count <= 4096 else { throw InterchangeFailure.limit("Collected project folder exceeds the file-count limit.") }
            let properties = try url.resourceValues(forKeys: keys)
            if properties.isSymbolicLink == true { en.skipDescendants(); continue }
            let relative = String(url.path.dropFirst(root.path.hasSuffix("/") ? root.path.count : root.path.count + 1))
            guard InputPath.parts(relative) != nil else { en.skipDescendants(); continue }
            if properties.isDirectory == true, foreignExtensions.contains(url.pathExtension.lowercased()) {
                // A Logic bundle is the session. Read its actual project members, not
                // every internal audio file as if it were an aligned stem.
                out.append(relative)
                if url.pathExtension.lowercased() != "logicx" { en.skipDescendants() }
                continue
            }
            if properties.isPackage == true { en.skipDescendants(); continue }
            if properties.isRegularFile == true, InputPath.inside(root, relative, nested: true) != nil { out.append(relative) }
            if en.level > 16 { en.skipDescendants() }
        }
        return out.sorted()
    }

    private static func fromSource(_ source: Source, name: String, ticket: LoadTicket) throws -> InterchangeProject {
        let marker = "Resources/ProjectInformation.plist"
        let allPaths = Set(source.filePaths)
        let rootBundles = Set(source.filePaths.compactMap { path -> String? in
            guard path.hasSuffix(marker) else { return nil }
            let prefix = String(path.dropLast(marker.count))
            guard source.filePaths.contains(where: { $0.hasPrefix(prefix + "Alternatives/") && $0.hasSuffix("/ProjectData") }) else { return nil }
            return prefix
        })
        // A Logic ZIP can contain either a .logicx parent or just the package contents
        // under an ordinary project directory. The metadata + ProjectData pair, not
        // the folder extension alone, identifies it.
        let logicPackages = Set(source.filePaths.compactMap { relative -> String? in
            let parts = relative.split(separator: "/")
            guard let index = parts.firstIndex(where: { (String($0) as NSString).pathExtension.lowercased() == "logicx" }) else { return nil }
            return parts[...index].joined(separator: "/")
        })
        let extraBundles = rootBundles.filter { prefix in
            !logicPackages.contains(where: { prefix == $0 + "/" })
        }
        if !extraBundles.isEmpty {
            guard extraBundles.count == 1, logicPackages.isEmpty, let prefix = extraBundles.first,
                  allPaths.filter({ path in !path.hasPrefix(prefix) && foreignExtensions.subtracting(["zip"]).contains((path as NSString).pathExtension.lowercased()) }).isEmpty else {
                throw InterchangeFailure.invalid("This folder contains more than one session. Select a single Logic project package.")
            }
            return try logic(source, prefix: prefix, name: name, ticket: ticket)
        }
        let flatProjects = source.filePaths.filter { relative in
            !logicPackages.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) &&
            foreignExtensions.subtracting(["zip"]).contains((relative as NSString).pathExtension.lowercased())
        }
        let projectPaths = Array(logicPackages).sorted() + flatProjects
        guard projectPaths.count <= 1 else { throw InterchangeFailure.invalid("This folder contains more than one session. Keep one project and its collected media in a separate folder.") }
        if let path = projectPaths.first {
            let ext = (path as NSString).pathExtension.lowercased()
            switch ext {
            case "als": return try AbletonInterchange.parse(source.bytes(path, limit: InterchangeArchive.xmlLimit, ticket: ticket),
                    name: name, cancelled: { ticket.isCancelled })
            case "flp": return try FLStudioInterchange.parse(source.bytes(path, limit: InterchangeArchive.xmlLimit, ticket: ticket),
                    name: name, cancelled: { ticket.isCancelled })
            case "ptx", "ptf", "pts": return try ProToolsInterchange.parse(source.bytes(path, limit: InterchangeArchive.xmlLimit, ticket: ticket),
                    name: name, cancelled: { ticket.isCancelled })
            case "logicx": return try logic(source, prefix: path + "/", name: name, ticket: ticket)
            case "aaf": return try AAFInterchange.parse(source.bytes(path, limit: InterchangeArchive.xmlLimit, ticket: ticket),
                                name: name, cancelled: { ticket.isCancelled })
            default: throw unsupported(ext)
            }
        }
        // Explicitly chosen export folder/ZIP, with no native session. Do not pretend its
        // rendered stems are the original project. All stems must be exported from bar 1.
        var song = InterchangeProject(format: "Aligned stems / MIDI", name: name)
        let midiFiles = source.filePaths.filter { ImportLimits.midiExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        for path in midiFiles {
            let part = try midi(source.bytes(path, limit: Int(ImportLimits.maxBytes(.midi)), ticket: ticket),
                                name: (path as NSString).deletingPathExtension)
            if song.lanes.isEmpty { song.bpm = part.bpm; song.meter = part.meter; song.denominator = part.denominator }
            else if abs(song.bpm - part.bpm) > 0.01 || song.meter != part.meter || song.denominator != part.denominator { song.warn("MIDI files with differing opening tempos/meters use first file") }
            for var lane in part.lanes {
                lane.id = UUID().uuidString; song.lanes.append(lane)
            }
            for (warning, count) in part.warnings { song.warn(warning, count: count) }
        }
        let audio = source.filePaths.filter { InputPath.mediaLeaf(($0 as NSString).lastPathComponent) }
        guard audio.count + song.lanes.count <= 256 else { throw InterchangeFailure.limit("Too many exported tracks.") }
        for path in audio {
            var lane = InterchangeProject.Lane(id: UUID().uuidString,
                    name: InterchangeProject.label(((path as NSString).lastPathComponent as NSString).deletingPathExtension, fallback: "Stem"), kind: .audio)
            var clip = InterchangeProject.Clip(name: lane.name, beat: 0, duration: 1)
            clip.media = path
            lane.clips = [clip]; song.lanes.append(lane)
        }
        if !audio.isEmpty {
            song.warn("stems assumed aligned to bar 1; confirm exports before importing")
            if midiFiles.isEmpty { song.warn("no MIDI tempo supplied; 120 BPM used, change later if needed") }
        }
        guard !song.lanes.isEmpty else { throw InterchangeFailure.invalid("No supported project, exported MIDI or audio stems in the selected folder.") }
        return song
    }

    private static func logic(_ source: Source, prefix: String, name: String, ticket: LoadTicket) throws -> InterchangeProject {
        let info = try LogicInterchange.plist(source.bytes(prefix + "Resources/ProjectInformation.plist", limit: 2*1_048_576, ticket: ticket))
        let base = prefix + "Alternatives/"
        let choice = try LogicInterchange.activeAlternative(source.filePaths, prefix: prefix, info: info)
        let selected = choice.selected
        let meta = try LogicInterchange.plist(source.bytes(base + selected + "/MetaData.plist", limit: 2*1_048_576, ticket: ticket))
        let data = try source.bytes(base + selected + "/ProjectData", limit: InterchangeArchive.xmlLimit, ticket: ticket)
        let variant = (info["VariantNames"] as? [String:String])?[String(Int(selected) ?? 0)]
        var song = try LogicInterchange.parse(data, metadata: meta, name: variant ?? name, cancelled: { ticket.isCancelled })
        if choice.fallback { song.warn("only complete Logic alternative selected (no valid active alternative metadata)") }
        song.warn("inactive Logic alternatives not imported", count: choice.count-1)
        return song
    }

    private static func midi(_ data: Data, name: String) throws -> InterchangeProject {
        let file = try MIDIFile.parse(data)
        guard file.format <= 1 else { throw InterchangeFailure.unsupported("Independent Type 2 MIDI sequences need separate export files.") }
        var song = InterchangeProject(format: "Standard MIDI", name: name)
        song.bpm = file.openingTempo ?? 120
        song.meter = file.openingMeter?.numerator ?? 4
        song.denominator = file.openingMeter?.denominator ?? 4
        song.warn("later tempo changes not restored", count: file.laterTempoChanges)
        song.warn("later meter changes not restored", count: file.meters.filter { $0.beat > 0 }.count)
        if file.smpte { song.warn("SMPTE timing converted at 120 BPM") }
        for part in file.parts {
            var lane = InterchangeProject.Lane(id: UUID().uuidString,
                name: InterchangeProject.label(part.name, fallback: "MIDI \(song.lanes.count + 1)"), kind: .midi)
            var clip = InterchangeProject.Clip(name: lane.name, beat: 0, duration: max(0.001, part.endBeats))
            clip.notes = part.notes.map { .init(pitch: $0.pitch, beat: $0.startBeats, duration: $0.lengthBeats, velocity: $0.velocity, channel: part.channel) }
            clip.controls = part.controls.map { .init(beat: $0.beat, controller: $0.controller, value: $0.value) }
            lane.clips = [clip]; song.lanes.append(lane)
        }
        song.warn("original instruments unavailable; editable MIDI retained")
        return song
    }

    private static func native(plan: inout InterchangeProject, source: Source, stagedAudio: URL, ticket: LoadTicket) throws -> Project {
        var project = Project.new(name: ProjectRename.importName(plan.name))
        project.tempo = plan.bpm
        project.timeSignature = TimeSignature(beatsPerBar: plan.meter, beatUnit: plan.denominator)
        project.buses = []
        var ids: [String: UUID] = [:]
        var tracks: [(id: String, target: String?, track: Track)] = []
        var media: [String: AudioClip] = [:]
        var failedPaths = Set<String>()
        var copiedBytes = 0
        var audioIDs = Set<UUID>()
        let fm = FileManager.default
        var end = 0.0
        for lane in plan.lanes {
            if ticket.isCancelled { throw InterchangeFailure.cancelled }
            let kind: TrackKind = lane.kind == .audio ? .audio : lane.kind == .midi ? .midi : lane.kind == .bus ? .bus : .master
            var track = Track(name: lane.name, kind: kind)
            track.color = color(lane.color, index: tracks.count)
            track.faderDecibels = min(6, max(-120, lane.volumeDB)); track.pan = min(1, max(-1, lane.pan))
            track.mute = lane.mute; track.solo = lane.solo
            for automation in lane.automation {
                let target: AutomationTarget = automation.target == .volume ? .volume : .pan
                var points: [Double: Double] = [:] // last point at duplicate time wins
                for point in automation.points { points[point.beat] = target == .volume ? min(6, max(-60, point.value)) : min(1, max(-1, point.value)) }
                track.automation.append(AutomationLane(target: target, points: points.sorted { $0.key < $1.key }.map { AutomationPoint(beat: $0.key, value: $0.value) }))
            }
            for clip in lane.clips {
                // An audio clip in a note track or vice versa is not an interchangeable lane.
                guard kind == .audio || kind == .midi else { plan.warn("non-track clips skipped"); continue }
                if let reference = clip.media {
                    guard kind == .audio else { plan.warn("audio in MIDI track requires manual placement"); continue }
                    let embedded = plan.embeddedMedia[reference]
                    let path = embedded != nil ? reference : source.resolve(reference)
                    let cacheKey = embedded != nil ? "embedded:" + reference : path ?? "missing:" + reference
                    if media[cacheKey] == nil, !failedPaths.contains(cacheKey) {
                        if let path {
                            let ext = (path as NSString).pathExtension.lowercased()
                            let leaf = UUID().uuidString + "." + ext
                            let target = stagedAudio.appendingPathComponent(leaf)
                            do {
                                if let embedded { try embedded.write(to: target, options: .atomic) }
                                else { try source.copy(path, to: target, ticket: ticket) }
                                let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                                guard size <= InterchangeArchive.archiveLimit - copiedBytes else { throw InterchangeFailure.limit("Project media exceeds import limit.") }
                                let audio = try AVAudioFile(forReading: target)
                                guard audio.length > 0, (1...2).contains(audio.fileFormat.channelCount),
                                      audio.fileFormat.sampleRate.isFinite, (1...768_000).contains(audio.fileFormat.sampleRate) else {
                                    throw InterchangeFailure.invalid("Unsupported audio channel count or format.")
                                }
                                copiedBytes += size
                                media[cacheKey] = AudioClip(name: (path as NSString).lastPathComponent, fileName: leaf,
                                                            sampleRate: audio.fileFormat.sampleRate, frames: audio.length,
                                                            channels: Int(audio.fileFormat.channelCount), stemOrigin: .imported)
                            } catch {
                                try? fm.removeItem(at: target)
                                if ticket.isCancelled { throw InterchangeFailure.cancelled }
                                if case InterchangeFailure.limit = error { throw error }
                                failedPaths.insert(cacheKey)
                            }
                        } else { failedPaths.insert(cacheKey) }
                    }
                    let audio: AudioClip
                    let trimEnd = clip.sourceFrameOffset.flatMap { offset in clip.sourceFrameLength.map { offset + $0 } }
                    if let available = media[cacheKey],
                       trimEnd.map({ $0 <= UInt64(max(0, available.frames)) }) ?? true,
                       plan.format != "AAF (audio edits)" ||
                           (clip.fileRate == available.sampleRate && clip.fileChannels == available.channels &&
                            clip.fileSeconds.map({ abs($0*available.sampleRate-Double(available.frames)) <= 1 }) == true) { audio = available }
                    else {
                        if trimEnd != nil && media[cacheKey] != nil { plan.warn("collected sound does not match source trim or PCM geometry; relink correct source") }
                        plan.warn("offline or unreadable audio clips; use Relink")
                        // Native offline source placeholder has no bookmark and cannot access
                        // unrelated local audio. Use original leaf as label, not authority.
                        let normal = reference.replacingOccurrences(of: "\\", with: "/")
                        let label = (normal as NSString).lastPathComponent
                        let leaf = InputPath.mediaLeaf(label) ? label : "Offline.wav"
                        let rate = clip.fileRate ?? 48_000
                        let seconds = clip.fileSeconds ?? ((clip.offset + clip.duration) * 60 / plan.bpm)
                        let frames = Int64(max(1, min(Double(Int64.max / 2), max((seconds * rate).rounded(), Double(trimEnd ?? 0)))))
                        if trimEnd != nil { plan.warn("offline source trim uses recorded source rate (or project-rate fallback) until relink") }
                        audio = AudioClip(name: leaf, fileName: leaf, sampleRate: rate, frames: frames, channels: min(2, clip.fileChannels ?? 2),
                                          source: ClipSource(path: leaf), stemOrigin: .imported)
                    }
                    if audioIDs.insert(audio.id).inserted { project.audioClips.append(audio) }
                    let fullStem = plan.format == "Aligned stems / MIDI"
                    // A source-less stem does not have a known length. Never manufacture one.
                    if fullStem && audio.isReferenced { plan.warn("unreadable stem skipped"); continue }
                    let nativeTrim = clip.sourceFrameLength.map { Double($0) / audio.sampleRate * plan.bpm / 60 }
                    let nativeOffset = clip.sourceFrameOffset.map { Double($0) / audio.sampleRate * plan.bpm / 60 }
                    let length = fullStem ? audio.lengthBeats(tempo: plan.bpm) :
                        (clip.loopLength == nil ? nativeTrim ?? clip.duration : clip.duration)
                    guard length.isFinite, length > 0, clip.beat + length <= Double(plan.meter * 9999) else { throw InterchangeFailure.limit("Audio exceeds arrangement time limit.") }
                    var region = Region(kind: .audio, name: clip.name, startBeats: clip.beat, lengthBeats: length,
                                        offsetBeats: nativeOffset ?? (clip.sourceTempo != nil ? clip.offset : clip.offset * plan.bpm / 60), audioClipID: audio.id)
                    if let tempo = clip.sourceTempo {
                        region.sourceTempo = tempo; region.followTempo = true
                        region.warpMarkers = FlexTimeMap.valid(clip.warp.map { WarpMarker(sourceSeconds: $0.seconds, beat: $0.beat) })
                        if region.warpMarkers.count != clip.warp.count { plan.warn("non-monotonic warp markers omitted") }
                    }
                    if let loop = clip.loopLength, loop > 0 {
                        region.looped = true; region.loopLengthBeats = nativeTrim ?? loop; region.audioLoopAnchorBeats = nativeOffset ?? clip.loopStart ?? region.offsetBeats
                    }
                    region.muted = clip.muted; region.gainDecibels = min(60, max(-120, clip.gainDB))
                    region.fadeInBeats = min(length, clip.fadeIn); region.fadeOutBeats = min(length, clip.fadeOut)
                    track.regions.append(region); end = max(end, region.endBeats)
                } else {
                    guard kind == .midi else { plan.warn("MIDI in audio track requires manual placement"); continue }
                    var region = Region(kind: .midi, name: clip.name, startBeats: clip.beat, lengthBeats: clip.duration, offsetBeats: clip.offset)
                    if let loop = clip.loopLength {
                        // The native player repeats from offsetBeats. A clip whose first
                        // playback offset differs from its loop origin needs a split.
                        let origin = clip.loopStart ?? 0
                        if abs(clip.offset - origin) < 1e-8 { region.looped = true; region.loopLengthBeats = loop }
                        else { plan.warn("nonzero MIDI loop origin requires manual review") }
                    }
                    region.notes = clip.notes.map {
                        var note = MidiNote(pitch: $0.pitch, startBeats: $0.beat, lengthBeats: $0.duration, velocity: $0.velocity)
                        note.channel = UInt8($0.channel); note.chance = $0.chance; note.muted = $0.muted
                        return note
                    }
                    region.controls = clip.controls.map { MidiControl(beat: $0.beat, controller: $0.controller, value: $0.value) }
                    region.muted = clip.muted
                    track.regions.append(region); end = max(end, region.endBeats)
                }
            }
            ids[lane.id] = track.id
            tracks.append((lane.id, lane.target, track))
        }
        let busIDs = Set(tracks.filter { $0.track.kind == .bus }.map { $0.track.id })
        // Resolve only explicitly parsed bus IDs. Cycles are rejected before they reach the engine.
        var edges: [UUID: UUID] = [:]
        for t in tracks {
            if let target = t.target, let dest = ids[target], busIDs.contains(dest) {
                edges[t.track.id] = dest
            }
        }
        for tuple in tracks {
            var track = tuple.track
            if let dest = edges[track.id] {
                var seen: Set<UUID> = [track.id], next: UUID? = dest, cycle = false
                while let id = next { if !seen.insert(id).inserted { cycle = true; break }; next = edges[id] }
                if cycle { plan.warn("cyclic output routing reset") } else { track.output = .bus(dest) }
            } else if let target = tuple.target, !tracks.contains(where: { $0.id == target && $0.track.kind == .master }) {
                plan.warn("unresolved output routing reset")
            }
            switch track.kind {
            case .master: project.master = track
            case .bus: project.buses.append(track)
            case .audio, .midi: project.tracks.append(track)
            }
        }
        guard !project.tracks.isEmpty, project.tracks.contains(where: { !$0.regions.isEmpty }) else {
            throw InterchangeFailure.invalid("No supported arrangement clips could be imported.")
        }
        project.lengthBars = SongEnd.grown(bars: 1, toCover: end, beatsPerBar: plan.meter)
        // Remove staged & offline media that did not become an actual region.
        let used = Set(project.tracks.flatMap { $0.regions.compactMap(\.audioClipID) })
        project.audioClips.removeAll { !used.contains($0.id) }
        return project
    }

    private static func color(_ raw: String?, index: Int) -> TrackColor {
        guard let raw, raw.hasPrefix("#"), raw.count == 7, let rgb = UInt32(raw.dropFirst(), radix: 16) else {
            return TrackColor.autoAssigned(step: index, of: 24)
        }
        let r = Double((rgb >> 16) & 255), g = Double((rgb >> 8) & 255), b = Double(rgb & 255)
        let maxValue = max(r, max(g, b)), delta = maxValue - min(r, min(g, b))
        guard delta > 8 else { return .grey }
        var h = maxValue == r ? (g - b) / delta : maxValue == g ? (b - r) / delta + 2 : (r - g) / delta + 4
        if h < 0 { h += 6 }
        return .spectrum(Int((h / 6 * Double(TrackColor.spectrumSteps)).rounded()) % TrackColor.spectrumSteps)
    }
}
