// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Session: Bounce in Place (Model/BounceInPlace.swift, UI/BounceInPlaceWindow.swift)
//
// A region's menu › Bounce in Place… opens the Bounce In Place window on that region, or on every
// selected region when it is one of them. Nothing renders until Bounce. Then each source track's
// regions render (one file per track or one per region) at the tap the switches pick, with a
// short pre-roll and up to ten seconds of tail, into 32-bit float; each file is then trimmed
// (pre-roll off, tail cut where it falls silent or left out), normalized as chosen and written
// as the clip's 24-bit WAV. Every new track, region and source change lands as one undo step.
// Cancel on the progress card stops the renders and leaves the song as it was.

extension Session {
    private static let bounceInPlaceSettingsKey = "DAWBREAKER.BounceInPlaceSettings.v1"

    static func savedBounceInPlaceSettings() -> BounceInPlaceSettings {
        guard let d = UserDefaults.standard.data(forKey: bounceInPlaceSettingsKey),
              let s = try? JSONDecoder().decode(BounceInPlaceSettings.self, from: d) else { return .defaults }
        return s
    }

    /// Every change in the window is kept on this iPad for the next bounce.
    func setBounceInPlace(_ settings: BounceInPlaceSettings) {
        guard settings != bounceInPlaceSettings else { return }
        bounceInPlaceSettings = settings
        if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: Self.bounceInPlaceSettingsKey) }
    }

    /// The regions a bounce from `regionID`'s menu works on, grouped by track in track order:
    /// every selected region when `regionID` is one of them, else that region alone.
    func bounceInPlaceCandidates(regionID: UUID, trackID: UUID) -> [(trackID: UUID, regionIDs: [UUID])] {
        let picked = selectedRegionIDs.contains(regionID) && selectedRegionIDs.count > 1 ? selectedRegionIDs : [regionID]
        var out: [(trackID: UUID, regionIDs: [UUID])] = []
        for t in project.tracks where t.kind != .bus {
            let ids = t.sortedRegions.filter { picked.contains($0.id) }.map(\.id)
            if !ids.isEmpty { out.append((trackID: t.id, regionIDs: ids)) }
        }
        if out.isEmpty, project.track(trackID)?.region(regionID) != nil { out = [(trackID: trackID, regionIDs: [regionID])] }
        return out
    }

    /// A region's menu › Bounce in Place…: opens the window (prefilled name: the region's + "_bip").
    /// `regionIDs`: the audio Editor's picked regions on `trackID`, used as they are.
    func openBounceInPlace(regionID: UUID, trackID: UUID, regionIDs: [UUID]? = nil) {
        var targets = bounceInPlaceCandidates(regionID: regionID, trackID: trackID)
        if let regionIDs, let t = project.track(trackID) {
            let ids = t.sortedRegions.filter { regionIDs.contains($0.id) }.map(\.id)
            if !ids.isEmpty { targets = [(trackID: trackID, regionIDs: ids)] }
        }
        let frozen = targets.filter { project.track($0.trackID)?.frozenClipID != nil }
        targets.removeAll { project.track($0.trackID)?.frozenClipID != nil }
        guard !targets.isEmpty else {
            if let f = frozen.first, let t = project.track(f.trackID) { flash("UNFREEZE \(t.name) FIRST") }
            return
        }
        let name = project.track(trackID)?.region(regionID)?.name ?? project.track(targets[0].trackID)?.region(targets[0].regionIDs[0])?.name ?? ""
        bounceInPlaceTargets = targets
        bounceInPlaceName = BounceInPlace.defaultName(regionName: name)
        popUpsHidden = false
        bounceInPlaceOpen = true
        raiseFloatingWindow(.bounceInPlace)
        if !frozen.isEmpty { flash("\(frozen.count) FROZEN TRACK\(frozen.count == 1 ? "" : "S") LEFT OUT · UNFREEZE TO BOUNCE") }
    }

    /// Cancel, ✕ or ⌘W: closes and changes nothing.
    func cancelBounceInPlace() {
        bounceInPlaceOpen = false
        bounceInPlaceTargets = []
    }

    /// What the window says under Destination: how many regions, and what Replace Track takes away.
    func bounceInPlaceSummary(_ settings: BounceInPlaceSettings) -> String {
        let regions = bounceInPlaceTargets.reduce(0) { $0 + $1.regionIDs.count }
        let tracks = bounceInPlaceTargets.count
        var line = "\(regions) region\(regions == 1 ? "" : "s")"
        if tracks > 1 { line += " on \(tracks) tracks" }
        if settings.destination == .replaceTrack {
            let others = bounceInPlaceTargets.reduce(0) { n, g in
                n + (project.track(g.trackID)?.regions.filter { !g.regionIDs.contains($0.id) }.count ?? 0)
            }
            line += others > 0 ? " · the source track and its other \(others) region\(others == 1 ? "" : "s") are replaced (Undo brings them back)"
                               : " · the source track is replaced (Undo brings it back)"
        } else {
            line += tracks == 1 ? " · source track turns OFF (including plug-ins)" : " · all \(tracks) source tracks turn OFF (including plug-ins)"
        }
        return line
    }

    /// The window's Bounce key: renders every file, then puts the result in the song as one undo step.
    func confirmBounceInPlace() {
        let settings = bounceInPlaceSettings
        let typed = bounceInPlaceName
        // The song may have changed while the window was open: only regions still there.
        let groups: [(trackID: UUID, regions: [Region])] = bounceInPlaceTargets.compactMap { g in
            guard let t = project.track(g.trackID), t.kind != .bus, t.frozenClipID == nil else { return nil }
            let rs = g.regionIDs.compactMap { t.region($0) }
            return rs.isEmpty ? nil : (trackID: g.trackID, regions: rs)
        }
        guard let firstRegion = groups.first?.regions.first else { flash("THOSE REGIONS ARE GONE"); cancelBounceInPlace(); return }
        if settings.destination == .replaceTrack, groups.contains(where: { project.track($0.trackID)?.isStackMain == true }) {
            flash("REPLACE TRACK DOESN'T TAKE A STACK · PICK NEW TRACK")
            return
        }
        let name = BounceInPlace.cleanName(typed, regionName: firstRegion.name)
        var jobs: [BounceJob] = []
        for g in groups {
            jobs += BounceInPlace.jobs(trackID: g.trackID, regions: g.regions.map { (id: $0.id, start: $0.startBeats, end: $0.endBeats) },
                                       mode: settings.fileMode, name: name)
        }
        guard !jobs.isEmpty else { flash("NOTHING TO BOUNCE"); return }
        let title = jobs.count == 1 ? "BOUNCING \(name.uppercased())" : "BOUNCING \(jobs.count) FILES"
        guard beginRender(title, cancellable: true) else { return }
        bounceInPlaceOpen = false
        bounceInPlaceTargets = []
        let live = storeLivePluginStates()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        renderBounceJobs(jobs, index: 0, done: [], settings: settings, trackName: name, live: live)
    }

    /// One finished file: the clip and the region it becomes.
    private struct BouncedFile {
        var job: BounceJob
        var clip: AudioClip
        var region: Region
    }

    /// Renders `jobs[index...]` one after another (the engine takes one render at a time).
    private func renderBounceJobs(_ jobs: [BounceJob], index: Int, done: [BouncedFile], settings: BounceInPlaceSettings,
                                  trackName: String, live: Project) {
        if renderJob?.cancelling == true { abandonBounces(done, "BOUNCE CANCELLED · NOTHING CHANGED"); return }
        guard index < jobs.count else {
            endRender()
            placeBounces(done, settings: settings, trackName: trackName)
            return
        }
        let job = jobs[index]
        let rate = engine.sampleRate
        let tempo = max(project.tempo, 1)
        let base = Int64(job.lengthBeats * 60 / tempo * rate)
        guard base > 0 else {
            renderBounceJobs(jobs, index: index + 1, done: done, settings: settings, trackName: trackName, live: live); return
        }
        // A short pre-roll so bypass and plug-in state settle before the region's first sample.
        let prerollBeats = min(job.startBeats, 0.05 * tempo / 60)
        let preroll = Int64(prerollBeats * 60 / tempo * rate)
        let tail = settings.tailInFile ? Int64(BounceInPlace.maximumTailSeconds * rate) : 0
        let tap = BounceInPlace.tap(settings)

        var solo = live
        solo.transport.loopEnabled = false
        let ids = Set(job.regionIDs)
        solo.update(job.trackID) { t in
            for i in t.regions.indices { t.regions[i].muted = !ids.contains(t.regions[i].id) }
            t.trackOff = false
        }
        if case .afterFaderPan(let effects) = tap {
            // The fader and pan as they play, but heard alone: no mute, no solo anywhere.
            for i in solo.tracks.indices { solo.tracks[i].solo = false }
            for i in solo.buses.indices { solo.buses[i].solo = false }
            solo.update(job.trackID) { t in
                t.mute = false
                if !effects { for i in t.rack.slots.indices { t.rack.slots[i]?.bypassed = true } }
            }
        }

        let clipID = UUID()
        // The float render is scratch: it never sits in the song's folder.
        let raw = FileManager.default.temporaryDirectory.appendingPathComponent("bounce-\(clipID.uuidString).wav")
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        let count = Double(jobs.count)
        let postFader: Bool = { if case .afterFaderPan = tap { return true } else { return false } }()
        engine.renderTrack(job.trackID, preRack: tap == .source, postFader: postFader, floatFile: true,
                           fromBeat: job.startBeats - prerollBeats, frames: preroll + base + tail, to: raw, using: solo, restore: live,
                           progress: { [weak self] p in self?.renderProgress((Double(index) + p * 0.9) / count) }) { [self] ok in
            guard ok, renderJob?.cancelling != true else {
                try? FileManager.default.removeItem(at: raw)
                abandonBounces(done, renderJob?.cancelling == true ? "BOUNCE CANCELLED · NOTHING CHANGED" : "BOUNCE FAILED · NOTHING CHANGED")
                return
            }
            // Trim, normalize and write off the main thread; the progress card stays up.
            DispatchQueue.global(qos: .userInitiated).async {
                let kept = BounceInPlaceFile.finish(raw: raw, to: url, skip: preroll, base: base,
                                                    tail: settings.tailInFile, normalize: settings.normalize, sampleRate: rate)
                try? FileManager.default.removeItem(at: raw)
                DispatchQueue.main.async { [self] in
                    guard let kept else {
                        try? FileManager.default.removeItem(at: url)
                        abandonBounces(done, "BOUNCE FAILED · NOTHING CHANGED")
                        return
                    }
                    var clip = AudioClip(id: clipID, name: job.name, fileName: url.lastPathComponent, sampleRate: rate, frames: kept, channels: 2, stemOrigin: .bounced)
                    if let source = solo.track(job.trackID) {
                        solo.stampMasterPitch(&clip, sources: [(source, solo.playedRegions(source).filter { !$0.muted })])
                    }
                    let length = BounceInPlace.regionLengthBeats(job: job, keptFrames: kept, sampleRate: rate, tempo: tempo,
                                                                 keepTail: settings.regionKeepsTail)
                    let region = Region(kind: .audio, name: job.name, startBeats: job.startBeats, lengthBeats: length, audioClipID: clipID)
                    renderProgress(Double(index + 1) / count)
                    renderBounceJobs(jobs, index: index + 1, done: done + [BouncedFile(job: job, clip: clip, region: region)],
                                     settings: settings, trackName: trackName, live: live)
                }
            }
        }
    }

    /// A cancelled or failed bounce: the files already written go, the song is untouched.
    private func abandonBounces(_ done: [BouncedFile], _ message: String) {
        endRender()
        for f in done { try? FileManager.default.removeItem(at: store.audioFolder.appendingPathComponent(f.clip.fileName)) }
        flash(message)
    }

    /// Every file into the song as one undo step: a new audio track per source track (under it,
    /// or in its place for Replace Track). New Track switches each original source fully
    /// OFF (including its plug-ins), then applies the chosen mute/leave/delete region action.
    private func placeBounces(_ files: [BouncedFile], settings: BounceInPlaceSettings, trackName: String) {
        guard !files.isEmpty else { flash("NOTHING TO BOUNCE"); return }
        var order: [UUID] = []
        for f in files where !order.contains(f.job.trackID) { order.append(f.job.trackID) }
        var made: [UUID] = []
        var replaced = Set<UUID>()
        edit(settings.destination == .replaceTrack ? "Bounce in Place (Replace Track)" : "Bounce in Place") { p in
            for trackID in order {
                guard let source = p.track(trackID) else { continue }
                let mine = files.filter { $0.job.trackID == trackID }
                p.audioClips += mine.map(\.clip)
                let track = Session.bouncedTrack(from: source, name: order.count > 1 ? "\(trackName) \(source.name)" : trackName,
                                                 regions: mine.map(\.region), settings: settings)
                made.append(track.id)
                let at = p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)
                switch settings.destination {
                case .newTrack:
                    let bounced = Set(mine.flatMap(\.job.regionIDs))
                    p.update(trackID) { t in
                        Session.powerDownBouncedSource(&t, bounced: bounced, action: settings.source)
                    }
                    p.tracks.insert(track, at: min(at + 1, p.tracks.count))
                case .replaceTrack:
                    p.tracks.remove(at: at)
                    p.tracks.insert(track, at: min(at, p.tracks.count))
                    replaced.insert(trackID)
                }
            }
            p.normalizeStacks()
        }
        // Only committed audio files, never scratch renders or abandoned bounces. This is
        // cache preparation, not Smart Tempo: neither the print nor the arrangement moves.
        for file in files where project.audioClips.contains(where: { $0.id == file.clip.id }) {
            AudioAnalysisCenter.shared.precacheBackgroundStems(clipFileURL(file.clip), eligible: file.clip.allowsBackgroundStems)
        }
        if !replaced.isEmpty { forgetRacks(replaced) }
        // Do not leave global MIDI record armed on a newly disabled source.
        if recordArmed, let selected = selectedChannelID, order.contains(selected) { recordArmed = false }
        // Focus the playable render, not the source track that is now powered off.
        // This also prevents a globally armed MIDI input from following the old source.
        if let first = made.first { select(first) }
        selectedRegionIDs = []
        selectedRegionID = files.first?.region.id
        let n = files.count
        flash(n == 1 ? "BOUNCED TO \(trackName.uppercased())" : "BOUNCED \(n) FILES TO \(made.count) TRACK\(made.count == 1 ? "" : "S")")
    }

    /// After a successful New Track bounce, disable the source at the TRACK level.
    /// Keeping its plug-in parameters, MIDI regions and automation intact permits
    /// Undo or using the track header's power light to restore the original sound.
    /// The source-region choice only changes what is kept *inside* that off track.
    /// If the source was soloed, the bounced track inherits solo while this original
    /// releases it, so the new audio isn't accidentally silenced by solo routing.
    static func powerDownBouncedSource(_ t: inout Track, bounced: Set<UUID>, action: BounceSourceAction) {
        t.trackOff = true
        t.recordArmed = false
        t.solo = false
        switch action {
        case .mute:
            for i in t.regions.indices where bounced.contains(t.regions[i].id) { t.regions[i].muted = true }
        case .leave:
            break
        case .delete:
            t.regions.removeAll { bounced.contains($0.id) }
        }
    }

    /// The new audio track for one source track's files: its colour, stack, output and sends;
    /// the plug-ins only when they were left out of the sound; the fader, pan and their
    /// automation only when they were left out (so it plays back the same).
    static func bouncedTrack(from source: Track, name: String, regions: [Region], settings: BounceInPlaceSettings) -> Track {
        var t = Track(name: name, kind: .audio)
        t.color = source.color
        t.playback.noTranspose = source.playback.noTranspose
        // Never put a bounced track *inside* the source if it is a stack main:
        // powering off the source stack would silence the bounced track as well.
        t.stackParentID = source.stackParentID
        t.solo = source.solo
        t.laneHeight = source.laneHeight
        t.output = source.output
        t.sendLevels = source.sendLevels
        t.sendModes = source.sendModes
        t.sendSlots = source.sendSlots
        t.panMode = source.panMode
        t.stereoWidth = source.stereoWidth
        t.automationMode = source.automationMode
        var lanes = source.automation.filter { if case .send = $0.target { return true } else { return false } }
        if !settings.includeVolumePan {
            t.faderDecibels = source.faderDecibels
            t.pan = source.pan
            lanes += source.automation.filter { $0.target == .volume || $0.target == .pan }
        }
        if !settings.includeEffects && settings.destination == .replaceTrack {
            // The plug-ins move over with their automation; a new track beside the source starts clean.
            t.rack = source.rack
            t.console = source.console
            lanes += source.automation.filter {
                switch $0.target {
                case .parameter, .dryWet: return true
                default: return false
                }
            }
        }
        t.automation = lanes
        t.regions = regions
        return t
    }
}

/// The second half of a bounce: the 32-bit float render becomes the clip's 24-bit WAV.
enum BounceInPlaceFile {
    private static let chunk: AVAudioFrameCount = 65_536

    /// Reads `raw` (pre-roll `skip`, then the region's `base` frames, then the tail), keeps the
    /// region and as much tail as still sounds (or none), applies Normalize and writes `url`.
    /// Streams in chunks: two passes, never the whole file in memory. Returns the frames written.
    static func finish(raw: URL, to url: URL, skip: Int64, base: Int64, tail: Bool,
                       normalize: BounceNormalize, sampleRate: Double) -> Int64? {
        guard let input = try? AVAudioFile(forReading: raw),
              let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: chunk),
              input.processingFormat.channelCount >= 1 else { return nil }
        let rendered = max(0, input.length - skip)
        guard rendered > 0 else { return nil }

        // Pass 1: the loudest sample and the last audible frame (after the pre-roll).
        var peak: Float = 0
        var lastAudible: Int64? = nil
        input.framePosition = skip
        var at: Int64 = 0
        while at < rendered {
            buffer.frameLength = 0
            guard (try? input.read(into: buffer, frameCount: AVAudioFrameCount(min(Int64(chunk), rendered - at)))) != nil,
                  buffer.frameLength > 0, let d = buffer.floatChannelData else { break }
            let n = Int(buffer.frameLength)
            let l = d[0], r = input.processingFormat.channelCount > 1 ? d[1] : d[0]
            if let last = BounceInPlace.lastAudibleFrame(l, r, count: n) { lastAudible = at + Int64(last) }
            // Normalize only looks at what is kept; the tail beyond the cut is silent anyway.
            for i in 0..<n {
                let m = max(abs(l[i]), abs(r[i]))
                if m > peak && m.isFinite { peak = m }
            }
            at += Int64(n)
        }
        let kept = BounceInPlace.keptFrames(base: base, rendered: at, lastAudible: lastAudible, tail: tail, sampleRate: sampleRate)
        let gain = BounceInPlace.normalizeGain(peak: peak, mode: normalize)

        // Pass 2: the kept frames, scaled, into the 24-bit stereo clip.
        guard let out = try? AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false]),
              let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: chunk) else { return nil }
        input.framePosition = skip
        var written: Int64 = 0
        while written < kept {
            buffer.frameLength = 0
            guard (try? input.read(into: buffer, frameCount: AVAudioFrameCount(min(Int64(chunk), kept - written)))) != nil,
                  buffer.frameLength > 0, let d = buffer.floatChannelData, let o = outBuffer.floatChannelData else { break }
            let n = Int(buffer.frameLength)
            let l = d[0], r = input.processingFormat.channelCount > 1 ? d[1] : d[0]
            for i in 0..<n {
                o[0][i] = l[i].isFinite ? l[i] * gain : 0
                o[1][i] = r[i].isFinite ? r[i] * gain : 0
            }
            outBuffer.frameLength = AVAudioFrameCount(n)
            do { try out.write(from: outBuffer) } catch { return nil }
            written += Int64(n)
        }
        return written > 0 ? written : nil
    }
}
