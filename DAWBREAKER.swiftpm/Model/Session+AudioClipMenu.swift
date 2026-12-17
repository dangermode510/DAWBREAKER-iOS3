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
//   Reverse Audio        a reversed copy of the file; the region plays it over the same span, and
//                        again points back at the original (a toggle, no new file)
//   Reverse MIDI         the notes mirrored inside the clip, lengths kept (Model/ClipReverse.swift)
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
        menuTargets(.audio, regionID: regionID, trackID: trackID)
    }

    /// The same for MIDI clips (Reverse MIDI).
    func midiMenuTargets(regionID: UUID, trackID: UUID) -> [(track: UUID, region: Region)] {
        menuTargets(.midi, regionID: regionID, trackID: trackID)
    }

    private func menuTargets(_ kind: RegionKind, regionID: UUID, trackID: UUID) -> [(track: UUID, region: Region)] {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(regionID) {
            return project.tracks.flatMap { t in
                t.regions.filter { $0.kind == kind && selectedRegionIDs.contains($0.id) }.map { (track: t.id, region: $0) }
            }
        }
        guard let r = project.track(trackID)?.region(regionID), r.kind == kind else { return [] }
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

    /// A clip gain drag (the Clip Gain tool on a clip, or its slider) is about to start on `regionID`: the
    /// clips it acts on (every selected audio clip when it is among them) and each one's gain now.
    func clipGainOrigins(regionID: UUID, trackID: UUID) -> [UUID: (track: UUID, decibels: Double)] {
        var out: [UUID: (track: UUID, decibels: Double)] = [:]
        for t in audioMenuTargets(regionID: regionID, trackID: trackID) { out[t.region.id] = (t.track, t.region.gainDecibels) }
        return out
    }

    /// The same in the audio editor: every region selected there when `regionID` is among them,
    /// else that region alone.
    func audioEditorGainOrigins(regionID: UUID, trackID: UUID) -> [UUID: (track: UUID, decibels: Double)] {
        guard let r = project.track(trackID)?.region(regionID), r.kind == .audio else { return [:] }
        let picked = audioEditor.selection.contains(regionID) ? audioTargets(trackID) : [r]
        var out: [UUID: (track: UUID, decibels: Double)] = [:]
        for x in picked where x.kind == .audio { out[x.id] = (trackID, x.gainDecibels) }
        return out
    }

    /// One step of a clip gain drag: each clip's gain `delta` dB from where it began. The live
    /// steps redraw the clips (waveform and slider); the last (`commit`) is one undo step and
    /// reaches the engine. The readout shows `anchor`'s gain.
    func setClipGain(_ origins: [UUID: (track: UUID, decibels: Double)], delta: Double, anchor: UUID, commit: Bool) {
        guard !origins.isEmpty else { return }
        let gains = ClipGain.moved(origins.mapValues(\.decibels), by: delta)
        let tracks = Set(origins.values.map(\.track))
        let change: (inout Project) -> Void = { p in
            for id in tracks { p.update(id) { t in for i in t.regions.indices { if let g = gains[t.regions[i].id] { t.regions[i].gainDecibels = g } } } }
        }
        if commit { edit("Clip Gain", change) } else { liveEdit(change) }
        if let g = gains[anchor] { showReadout(origins[anchor]?.track, origins.count > 1 ? "Clip Gain (\(origins.count) Clips)" : "Clip Gain", ClipGain.text(g)) }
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

    // MARK: Reverse and Transpose

    /// Reverse Audio: each target region plays its clip backwards over the same span. A clip
    /// reversed before already has its partner in the project (the original, or the reversed copy
    /// made last time), so the region just points at it: Reverse Audio toggles with no new file.
    /// Clips without one are written reversed on a background queue first. Only the target regions
    /// change (other clips of the same file, on this track or any other, keep playing forwards),
    /// all in one undo step.
    func reverseClip(regionID: UUID, trackID: UUID) {
        let targets = audioMenuTargets(regionID: regionID, trackID: trackID)
        var partner: [UUID: UUID] = [:]          // clip → its reversed partner
        var toRender: [(clip: AudioClip, buffer: ClipBuffer)] = []
        for t in targets {
            guard let clip = audioClip(for: t.region), partner[clip.id] == nil, !toRender.contains(where: { $0.clip.id == clip.id }) else { continue }
            if let p = reversePartner(of: clip) { partner[clip.id] = p.id; continue }
            guard let b = engine.clips.buffer(for: clip.id), b.frames > 0 else { flash("REVERSE: AUDIO NOT LOADED YET"); return }
            guard !analyzingClipIDs.contains(clip.id) else { flash("STILL WORKING ON \(clip.name.uppercased())"); return }
            toRender.append((clip, b))
        }
        guard !partner.isEmpty || !toRender.isEmpty else { return }
        guard !toRender.isEmpty else { applyReverse(targets, partner: partner, made: []); return }

        let rate = engine.sampleRate, folder = store.audioFolder
        for job in toRender {
            analyzingClipIDs.insert(job.clip.id)
            clipJobs[job.clip.id] = ClipJob(title: "REVERSE", fraction: nil)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var made: [AudioClip] = [], written: [URL] = []
            var failed = false
            for job in toRender {
                let b = job.buffer
                var l = Array(UnsafeBufferPointer(start: b.left, count: b.frames))
                var r = Array(UnsafeBufferPointer(start: b.right, count: b.frames))
                AudioClipEdits.reverse(&l); AudioClipEdits.reverse(&r)
                let id = UUID()
                let url = folder.appendingPathComponent("\(id.uuidString).wav")
                guard StereoWav.write(l, r, sampleRate: rate, to: url) else { failed = true; break }
                written.append(url)
                var c = AudioClip(id: id, name: AudioClipEdits.reversedName(job.clip.name), fileName: url.lastPathComponent,
                                  sampleRate: rate, frames: Int64(min(l.count, r.count)), channels: 2)
                // Slice markers mirror with the audio; tempo and key are the same played backwards.
                c.transients = AudioClipEdits.reversedMarks(job.clip.transients, seconds: c.seconds)
                c.transientSensitivity = job.clip.transientSensitivity
                c.detectedTempo = job.clip.detectedTempo
                c.detectedKey = job.clip.detectedKey
                c.reversedFrom = job.clip.id
                made.append(c)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for job in toRender { self.analyzingClipIDs.remove(job.clip.id); self.clipJobs[job.clip.id] = nil }
                guard !failed else {
                    for url in written { try? FileManager.default.removeItem(at: url) }
                    self.flash("REVERSE FAILED"); return
                }
                var all = partner
                for c in made { if let from = c.reversedFrom { all[from] = c.id } }
                self.applyReverse(targets, partner: all, made: made)
            }
        }
    }

    /// The clip a reversed clip came from, or the reversed copy already made of this one.
    func reversePartner(of clip: AudioClip) -> AudioClip? {
        if let from = clip.reversedFrom { return project.audioClips.first { $0.id == from } }
        return project.audioClips.first { $0.reversedFrom == clip.id }
    }

    /// Points each target region (looked up again: a render may have taken a moment) at its
    /// clip's reversed partner, covering the same audio mirrored, as one undo step.
    private func applyReverse(_ targets: [(track: UUID, region: Region)], partner: [UUID: UUID], made: [AudioClip]) {
        var changes: [UUID: Region] = [:]
        let clips = project.audioClips + made
        for t in targets {
            guard let r = project.track(t.track)?.region(t.region.id), let old = r.audioClipID, let new = partner[old],
                  let to = clips.first(where: { $0.id == new }) else { continue }
            let content = audioContentBeats(r) ?? audioClip(for: r)?.lengthBeats(tempo: project.tempo) ?? r.lengthBeats
            var x = r
            x.offsetBeats = AudioClipEdits.reversedOffset(r, contentBeats: content)
            x.audioClipID = new
            if let from = clips.first(where: { $0.id == old }), r.name == from.name { x.name = to.name }   // a name of the user's own stays
            x.warpMarkers = []                                   // they pinned moments of the other file
            (x.fadeInBeats, x.fadeOutBeats) = (r.fadeOutBeats, r.fadeInBeats)
            changes[r.id] = x
        }
        guard !changes.isEmpty else { return }
        let tracks = Set(targets.map(\.track))
        edit(changes.count == 1 ? "Reverse Audio" : "Reverse \(changes.count) Clips") { p in
            p.audioClips += made
            for id in tracks { p.update(id) { t in for i in t.regions.indices { if let x = changes[t.regions[i].id] { t.regions[i] = x } } } }
        }
        flash(changes.count == 1 ? "REVERSE AUDIO · \(changes.values.first!.name.uppercased())" : "\(changes.count) CLIPS REVERSED")
    }

    /// Reverse MIDI: the notes (and pedal, wheels, bend) of each target MIDI clip play back to
    /// front inside the clip; each note keeps its length, pitch and velocity and still strikes
    /// from its start (Model/ClipReverse.swift). Twice puts them back. One undo step.
    func reverseMIDIClip(regionID: UUID, trackID: UUID) {
        var changes: [UUID: Region] = [:], tracks: Set<UUID> = []
        for t in midiMenuTargets(regionID: regionID, trackID: trackID) {
            changes[t.region.id] = ClipReverse.reversedMIDI(t.region)
            tracks.insert(t.track)
        }
        guard !changes.isEmpty else { return }
        edit(changes.count == 1 ? "Reverse MIDI" : "Reverse \(changes.count) MIDI Clips") { p in
            for id in tracks { p.update(id) { t in for i in t.regions.indices { if let x = changes[t.regions[i].id] { t.regions[i] = x } } } }
        }
        flash(changes.count == 1 ? "MIDI REVERSED" : "\(changes.count) MIDI CLIPS REVERSED")
    }

    /// Absolute, non-destructive transpose for audio regions. The value is always measured from
    /// the source pitch: +7 followed by +12 is +12, never +19. Zero is a true reset. The source
    /// AudioClip and every timing/flex field stay untouched; Session.edit supplies undo/redo.
    func setAudioRegionTranspose(regionID: UUID, trackID: UUID, semitones: Int) {
        let value = min(24, max(-24, semitones))
        let targets = audioMenuTargets(regionID: regionID, trackID: trackID)
        guard !targets.isEmpty else { return }
        let tracks = Set(targets.map(\.track))
        let ids = Set(targets.map(\.region.id))
        guard targets.contains(where: { $0.region.audioTransposeSemitones != value }) else { return }
        edit(value == 0 ? "Reset Audio Transpose" : "Audio Transpose") { p in
            for id in tracks {
                p.update(id) { t in
                    for i in t.regions.indices where ids.contains(t.regions[i].id) {
                        t.regions[i].audioTransposeSemitones = value
                    }
                }
            }
        }
        flash(value == 0 ? "TRANSPOSE 0 st" : "TRANSPOSE \(value > 0 ? "+" : "")\(value) st")
    }

    /// Compatibility entry point for older menus. Its argument is now an absolute value rather
    /// than a cumulative render request.
    func transposeClip(regionID: UUID, trackID: UUID, semitones: Int) {
        setAudioRegionTranspose(regionID: regionID, trackID: trackID, semitones: semitones)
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
