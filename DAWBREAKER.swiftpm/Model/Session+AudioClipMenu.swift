// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the audio clip menu
//
// Every audio clip gets the same menu (UI/TracksMenus.swift › AudioClipMenuItems), in the Tracks
// area and the audio editor, however it got into the song: recorded, imported from Files or
// dragged in from the Library. They are all the same kind of clip (a Region of kind .audio playing
// an AudioClip, from the project's Audio folder or referenced where it lives: Model/SampleReference.swift),
// so nothing here asks where it came from; renders always land in the Audio folder.
//
//   Trim to Cycle        the clip keeps only what lies between the cycle locators
//   Reverse              a reversed copy of the file; the region plays it over the same span
//   Transpose ›          a pitch-moved copy (length kept); detected key / note move with it
//   Gain ›               ± steps and Reset on the clip's gain (non-destructive)
//   Fade In › / Out ›    fade lengths (non-destructive)
//   Export Clip…         the clip as it plays (span, loops, gain, fades) to a WAV, then the share sheet
//   Add to Library       the same WAV into Library › Loops or Samples, and the Library opens on it
//
// With several clips selected (the clicked one among them) the edits act on every selected
// audio clip, as one undo step. Renders run on a background queue with the clip's progress bar;
// the result lands through `edit` after looking the region up again. The originals stay in the
// project, so undo plays them again. Pure rules: Model/AudioClipEdits.swift.

extension Session {

    /// The clips a menu item acts on: every selected audio clip when the clicked one is among
    /// several selected, else just the clicked one.
    func audioMenuTargets(regionID: UUID, trackID: UUID) -> [(track: UUID, region: Region)] {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(regionID) {
            return project.tracks.flatMap { t in
                t.regions.filter { $0.kind == .audio && selectedRegionIDs.contains($0.id) }.map { (track: t.id, region: $0) }
            }
        }
        guard let r = project.track(trackID)?.region(regionID), r.kind == .audio else { return [] }
        return [(trackID, r)]
    }

    /// "Reverse (3 Clips)" when the item will act on several.
    func audioMenuTitle(_ title: String, regionID: UUID, trackID: UUID) -> String {
        let n = audioMenuTargets(regionID: regionID, trackID: trackID).count
        return n > 1 ? "\(title) (\(n) Clips)" : title
    }

    // MARK: Trim to Cycle

    func trimToCycle(regionID: UUID, trackID: UUID) {
        let start = project.transport.loopStartBeats, end = project.transport.loopEndBeats
        guard end > start else { flash("SET THE CYCLE FIRST"); return }
        let targets = audioMenuTargets(regionID: regionID, trackID: trackID)
        var trimmed: [UUID: Region] = [:]
        for t in targets { if let x = AudioClipEdits.trimmed(t.region, toStart: start, end: end) { trimmed[t.region.id] = x } }
        guard !trimmed.isEmpty else { flash("CLIP IS OUTSIDE THE CYCLE"); return }
        let tracks = Set(targets.map(\.track))
        edit(trimmed.count == 1 ? "Trim to Cycle" : "Trim \(trimmed.count) Clips to Cycle") { p in
            for id in tracks { p.update(id) { t in for i in t.regions.indices { if let x = trimmed[t.regions[i].id] { t.regions[i] = x } } } }
        }
        flash(trimmed.count == 1 ? "TRIMMED TO CYCLE" : "\(trimmed.count) CLIPS TRIMMED TO CYCLE")
    }

    // MARK: Gain and fades

    /// Gain › +6 dB … −6 dB (`step`), or Reset (nil): on the clip's gain, never the file.
    func changeClipGain(regionID: UUID, trackID: UUID, by step: Double?) {
        let targets = audioMenuTargets(regionID: regionID, trackID: trackID)
        guard !targets.isEmpty else { return }
        var gains: [UUID: Double] = [:]
        for t in targets { gains[t.region.id] = step.map { AudioClipEdits.gain(t.region.gainDecibels, adding: $0) } ?? 0 }
        let tracks = Set(targets.map(\.track))
        edit(step == nil ? "Reset Clip Gain" : "Clip Gain") { p in
            for id in tracks { p.update(id) { t in for i in t.regions.indices { if let g = gains[t.regions[i].id] { t.regions[i].gainDecibels = g } } } }
        }
        if gains.count == 1, let g = gains.values.first { flash(String(format: "CLIP GAIN %+.1f dB", g)) }
        else { flash("GAIN ON \(gains.count) CLIPS") }
    }

    /// Fade In › / Fade Out ›: a length in beats (0 = none), fitted to each clip.
    func setClipFade(regionID: UUID, trackID: UUID, fadeIn: Double? = nil, fadeOut: Double? = nil) {
        let targets = audioMenuTargets(regionID: regionID, trackID: trackID)
        guard !targets.isEmpty else { return }
        let tracks = Set(targets.map(\.track)), ids = Set(targets.map(\.region.id))
        edit(fadeIn != nil ? "Fade In" : "Fade Out") { p in
            for id in tracks { p.update(id) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) {
                // A side with a crossfade: the length becomes the crossfade's, on both clips.
                if let pair = Crossfade.active(t.regions[i], atStart: fadeIn != nil, in: t.regions) {
                    let done = Crossfade.applied(left: pair.left, right: pair.right, length: max(0, fadeIn ?? fadeOut ?? 0),
                                                 leftContentBeats: self.audioContentBeats(pair.left))
                    t.update(region: pair.left.id) { $0 = done.left }
                    t.update(region: pair.right.id) { $0 = done.right }
                    continue
                }
                var r = t.regions[i]
                if let f = fadeIn { r.fadeInBeats = AudioClipEdits.clampedFade(f, length: r.lengthBeats, otherFade: r.fadeOutBeats) }
                if let f = fadeOut { r.fadeOutBeats = AudioClipEdits.clampedFade(f, length: r.lengthBeats, otherFade: r.fadeInBeats) }
                t.regions[i] = r
            } } }
        }
        let beats = fadeIn ?? fadeOut ?? 0
        flash(beats <= 0 ? "FADE \(fadeIn != nil ? "IN" : "OUT") OFF" : String(format: "FADE \(fadeIn != nil ? "IN" : "OUT") %.2f BEATS", beats))
    }

    // MARK: Reverse and Transpose (new files)

    func reverseClip(regionID: UUID, trackID: UUID) {
        for t in audioMenuTargets(regionID: regionID, trackID: trackID) {
            renderNewClip(for: t.region, trackID: t.track, title: "REVERSE", name: { "\($0.name) REV" }) { b, _, _ in
                var l = Array(UnsafeBufferPointer(start: b.left, count: b.frames))
                var r = Array(UnsafeBufferPointer(start: b.right, count: b.frames))
                AudioClipEdits.reverse(&l); AudioClipEdits.reverse(&r)
                return (l, r)
            } adopt: { [weak self] clip, made, region in
                // Same span, mirrored; slice markers mirrored; warp markers belonged to the old file.
                made.transients = AudioClipEdits.reversedMarks(clip.transients, seconds: made.seconds)
                made.transientSensitivity = clip.transientSensitivity
                made.detectedTempo = clip.detectedTempo
                made.detectedKey = clip.detectedKey
                let content = self?.audioContentBeats(region) ?? clip.lengthBeats(tempo: self?.project.tempo ?? 120)
                return { r in
                    r.offsetBeats = AudioClipEdits.reversedOffset(region, contentBeats: content)
                    r.warpMarkers = []
                    (r.fadeInBeats, r.fadeOutBeats) = (r.fadeOutBeats, r.fadeInBeats)
                }
            }
        }
    }

    func transposeClip(regionID: UUID, trackID: UUID, semitones: Int) {
        guard semitones != 0 else { return }
        for t in audioMenuTargets(regionID: regionID, trackID: trackID) {
            renderNewClip(for: t.region, trackID: t.track, title: "TRANSPOSE \(semitones > 0 ? "+" : "")\(semitones)",
                          name: { AudioClipEdits.transposedName($0.name, by: semitones) }) { b, rate, progress in
                AudioClipEdits.pitchShifted(left: b.left, right: b.right, frames: b.frames, sampleRate: rate,
                                            semitones: semitones, progress: progress)
            } adopt: { clip, made, _ in
                made.detectedTempo = clip.detectedTempo
                made.detectedKey = clip.detectedKey.map { AudioClipEdits.transposed($0, by: semitones) }
                made.detectedPitch = clip.detectedPitch.map { DetectedPitch(midi: $0.midi + semitones, cents: $0.cents, hz: $0.hz * pow(2, Double(semitones) / 12)) }
                made.transients = clip.transients
                made.transientSensitivity = clip.transientSensitivity
                return { _ in }
            }
        }
    }

    /// Renders a new file from the region's clip on a background queue (`work` gets the clip's
    /// samples at the engine rate), adds it to the project and points the region at it, one undo
    /// step. `adopt` fills in what the new clip keeps and returns the change to the region.
    private func renderNewClip(for region: Region, trackID: UUID, title: String, name: @escaping (AudioClip) -> String,
                               work: @escaping (ClipBuffer, Double, @escaping (Double) -> Void) -> (left: [Float], right: [Float]),
                               adopt: @escaping (AudioClip, inout AudioClip, Region) -> (inout Region) -> Void) {
        guard let clip = audioClip(for: region), let buffer = engine.clips.buffer(for: clip.id), buffer.frames > 0 else {
            flash("\(title): AUDIO NOT LOADED YET"); return
        }
        guard !analyzingClipIDs.contains(clip.id) else { flash("STILL WORKING ON \(clip.name.uppercased())"); return }
        analyzingClipIDs.insert(clip.id)
        clipJobs[clip.id] = ClipJob(title: title, fraction: 0)
        let rate = engine.sampleRate
        let newID = UUID()
        let url = store.audioFolder.appendingPathComponent("\(newID.uuidString).wav")
        let clipID = clip.id, regionID = region.id
        var lastPercent = -1
        let report: (Double) -> Void = { [weak self] f in
            let percent = Int(f * 100)
            guard percent != lastPercent else { return }
            lastPercent = percent
            DispatchQueue.main.async { self?.setClipJob(clipID, fraction: f) }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = work(buffer, rate, report)
            let ok = StereoWav.write(out.left, out.right, sampleRate: rate, to: url)
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clipID)
                self.clipJobs[clipID] = nil
                guard ok, let current = self.project.track(trackID)?.region(regionID) else {
                    try? FileManager.default.removeItem(at: url)
                    if !ok { self.flash("\(title) FAILED") }
                    return
                }
                var made = AudioClip(id: newID, name: name(clip), fileName: url.lastPathComponent, sampleRate: rate,
                                     frames: Int64(min(out.left.count, out.right.count)), channels: 2)
                let change = adopt(clip, &made, current)
                self.edit(title.capitalized) { p in
                    p.audioClips.append(made)
                    p.update(trackID) { $0.update(region: regionID) { r in r.audioClipID = newID; r.name = made.name; change(&r) } }
                }
                self.flash("\(title) · \(made.name.uppercased())")
            }
        }
    }

    // MARK: Export Clip and Add to Library

    /// Export Clip…: the clip as it plays to a WAV, then the share sheet (Save to Files, AirDrop…).
    func exportClip(regionID: UUID, trackID: UUID) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export Clips", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        writeClipAsPlayed(regionID: regionID, trackID: trackID, into: { folder.appendingPathComponent($0) }) { [weak self] url, _ in
            self?.exportURL = url      // the share sheet (UI/RootView.swift)
        }
    }

    /// Add to Library: the clip as it plays into Library › Loops (a loop a bar or longer with a
    /// tempo) or Library › Samples, named with its tempo; the Library opens on that page.
    func addClipToLibrary(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID) else { return }
        let tempo = r.followsTempo ? project.tempo : audioClip(for: r)?.detectedTempo
        let kind: ImportedSounds = AudioClipEdits.isLoop(followsTempo: r.followsTempo, tempo: tempo, lengthBeats: r.lengthBeats,
                                                         beatsPerBar: beatsPerBar) ? .loops : .samples
        let folder = kind.folder
        writeClipAsPlayed(regionID: regionID, trackID: trackID, into: { ImportedSounds.free(folder.appendingPathComponent($0)) }) { [weak self] url, _ in
            guard let self else { return }
            NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
            AudioAnalysisCenter.shared.analyse(url)      // tempo, key, scale for its Library row
            self.browserOpen = true
            self.browserRequestedPage = kind.rawValue
            self.flash("ADDED TO LIBRARY › \(kind.rawValue.uppercased()): \(url.deletingPathExtension().lastPathComponent.uppercased())")
        }
    }

    /// The region as it plays (before the track's plug-ins) written on a background queue to
    /// the URL `into` gives for its file name; `done` on the main thread.
    private func writeClipAsPlayed(regionID: UUID, trackID: UUID, into: @escaping (String) -> URL, done: @escaping (URL, Int) -> Void) {
        guard let r = project.track(trackID)?.region(regionID), r.kind == .audio,
              let b = engine.playBuffer(for: r), b.frames > 0 else { flash("AUDIO NOT LOADED YET"); return }
        let rate = engine.sampleRate
        let fpb = rate * 60 / max(project.tempo, 1)
        let offset = Int(r.offsetBeats * fpb), count = Int(r.lengthBeats * fpb)
        let loop: Int? = r.looped ? Int((r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats) * fpb) : nil
        let fadeIn = Int(r.fadeInBeats * fpb), fadeOut = Int(r.fadeOutBeats * fpb), gain = r.gainDecibels
        let tempo = r.followsTempo ? project.tempo : audioClip(for: r)?.detectedTempo
        let url = into(AudioClipEdits.fileName(for: r.name, tempo: tempo))
        flash("WRITING \(r.name.uppercased())…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = AudioClipEdits.rendered(left: b.left, right: b.right, frames: b.frames, offset: offset, count: count,
                                              loopFrames: loop, gainDecibels: gain, fadeIn: fadeIn, fadeOut: fadeOut)
            let ok = StereoWav.write(out.left, out.right, sampleRate: rate, to: url)
            DispatchQueue.main.async {
                guard let self else { return }
                guard ok else { self.flash("COULDN'T WRITE \(r.name.uppercased())"); return }
                done(url, out.left.count)
            }
        }
    }
}
