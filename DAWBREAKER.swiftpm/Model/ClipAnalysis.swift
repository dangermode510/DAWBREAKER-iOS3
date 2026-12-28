// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Region menu: tempo and key of an imported audio clip
//
//   Match Track Tempo  the audio follows the project: the clip is time-stretched (pitch kept)
//                      from its detected tempo to the project tempo, into a new file; the
//                      region plays the new clip. Undo goes back to the original clip.
//   Track Match        the project follows the audio: project tempo = the clip's tempo; the
//                      region is resized so it still holds all of its audio.
//   Tempo Detect       labels the clip with its tempo (shown on the region); nothing else moves.
//   Pitch Detection    labels the clip with the note it mostly sits on and its tuning in
//                      cents ("A2 +12¢"), for a monophonic part (voice, bass, a lead, an 808).
//                      Signal processing (YIN, Engine/AudioAnalysis.swift).
//   Key Detect         labels the clip with its key (shown on the region).
//   Detect and Match   Key Detect, then the project key becomes that key and Scale Lock turns
//                      on (live notes, the piano roll's drawn / moved notes, the Play Surface).
//
// Every new audio file is analysed by itself (tempo, key, scale: Model/Session+AutoAnalysis.swift).
// Settings › Project › Flex decides what else happens to audio as it is imported or dropped in:
//   Flex Off                      no time-stretching (Match Track Tempo is unavailable).
//   Flex On, Smart Tempo Off      audio stays as it is; Match Track Tempo on request.
//   Flex On, Smart Tempo On       new audio follows the project tempo (Follow Tempo); the project
//                                 tempo itself never changes unless asked (Track Match).
//   … + Align Bars                then its start is put on the nearest bar.
//   … + Align Bars and Beats      its start is first trimmed to the first downbeat (first strong
//                                 onset), so that downbeat lands on the bar.
//   Trim Start of New Regions     new regions start at their first downbeat (any Flex mode).
//
// Detection and stretching run on a background queue; each result lands as one undoable
// edit through `Session.edit`, after looking the region up again (it may have been deleted
// or moved meanwhile). Results are kept on the AudioClip, so a second ask is instant.

/// A region-menu analysis running on a clip, for the progress bar drawn on its regions.
struct ClipJob: Equatable {
    var title: String
    /// 0 … 1; nil while the step can't say how far it is.
    var fraction: Double?
}

/// What the progress bar on a region shows: the job's name, and how far (nil = still working).
struct RegionProgress: Equatable {
    var title: String
    var fraction: Double?
}

extension Session {

    /// The job running on a region, if any: its own (Stem Separation, MIDI Extraction) first,
    /// then its clip's (Tempo Detect, Pitch Detection, Key Detect, Match Track Tempo…).
    func regionProgress(for region: Region) -> RegionProgress? {
        if let status = regionJobStatus[region.id] {
            let title = status.components(separatedBy: " ").filter { !$0.hasSuffix("%") && Int($0) == nil }.joined(separator: " ")
            return RegionProgress(title: title, fraction: regionJobFraction[region.id])
        }
        guard region.kind == .audio, let id = region.audioClipID else { return nil }
        if let job = clipJobs[id] { return RegionProgress(title: job.title, fraction: job.fraction) }
        if analyzingClipIDs.contains(id) { return RegionProgress(title: "ANALYSING", fraction: nil) }
        if region.followTempo, let f = flexProgress[id] { return RegionProgress(title: "FOLLOW TEMPO", fraction: f) }
        if let f = noteTuneProgress[id] { return RegionProgress(title: "TUNE NOTES", fraction: f) }
        return nil
    }

    /// Moves a clip's progress bar (main thread). Ignored once the job has ended.
    func setClipJob(_ clipID: UUID, title: String? = nil, fraction: Double?) {
        guard let job = clipJobs[clipID] else { return }
        clipJobs[clipID] = ClipJob(title: title ?? job.title, fraction: fraction.map { min(max($0, 0), 1) })
    }

    enum ClipAction: String {
        case tempoDetect = "Tempo Detect"
        case pitchDetect = "Pitch Detection"
        case matchTrackTempo = "Match Track Tempo"
        case trackMatch = "Track Match"
        case keyDetect = "Key Detect"
        case detectAndMatch = "Detect and Match"
    }

    func audioClip(for region: Region) -> AudioClip? {
        guard region.kind == .audio, let id = region.audioClipID else { return nil }
        return project.audioClips.first { $0.id == id }
    }

    /// The tag a region shows: an audio clip's analysis ("F MIN · 124 BPM"), a MIDI clip's key
    /// and scale from its notes ("A DOR"). Step Sequencer lanes (`trackID` given) show none:
    /// their steps are drum hits.
    func analysisLabel(for region: Region, trackID: UUID? = nil) -> String? {
        if region.kind == .midi {
            if let trackID, project.isPadTrack(trackID) { return nil }
            return midiKey(for: region)?.label
        }
        guard let clip = audioClip(for: region) else { return nil }
        var parts: [String] = []
        if let k = clip.detectedKey { parts.append(k.label) }
        if let t = clip.detectedTempo { parts.append(Session.tempoText(t)) }
        if let p = clip.detectedPitch { parts.append(p.label) }
        // Follow Tempo: the audio's own tempo and how it is stretched ("FOLLOW 98 BPM SLICE").
        if region.followsTempo {
            let mode = region.stretchMode == .auto ? (autoStretchChoice(for: region) ?? .auto) : region.stretchMode
            parts.append("FOLLOW \(Session.tempoText(region.sourceTempo)) \(mode.short)" + (region.warpMarkers.isEmpty ? "" : " · \(region.warpMarkers.count) WARPS"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A MIDI clip's key and scale, found from the notes inside it (cached until they change).
    func midiKey(for region: Region) -> MusicalKey? {
        guard region.kind == .midi else { return nil }
        let window = region.looped ? max(region.loopLengthBeats > 0 ? region.loopLengthBeats : region.lengthBeats, Region.minimumLengthBeats)
                                   : region.lengthBeats
        return midiKeys.key(regionID: region.id, notes: region.notes, offsetBeats: region.offsetBeats, windowBeats: window)
    }

    func runClipAction(_ action: ClipAction, regionID: UUID, trackID: UUID) {
        if action == .matchTrackTempo && !project.settings.flexMode.flexOn {
            // Asking for a stretch turns Flex on (as Fit to Tempo / Follow Tempo do).
            updateSettings { $0.flexMode = .flexOnSmartTempoOff }
            flash("FLEX TURNED ON (SETTINGS › PROJECT › FLEX)")
        }
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else {
            flash("\(action.rawValue.uppercased()): PICK AN AUDIO REGION"); return
        }
        let wantsTempo = action == .matchTrackTempo || action == .trackMatch || action == .tempoDetect
        let wantsKey = action == .keyDetect || action == .detectAndMatch
        let wantsPitch = action == .pitchDetect
        flash("\(action.rawValue.uppercased())…")
        detect(clip, title: action.rawValue.uppercased(), tempo: wantsTempo, key: wantsKey, pitch: wantsPitch, askedAutoAnalysis: wantsKey) { [weak self] tempo, key, pitch in
            guard let self else { return }
            switch action {
            case .tempoDetect:
                guard let tempo else { self.flash("NO CLEAR TEMPO IN \(clip.name.uppercased())"); return }
                self.applyTempo(tempo, clipID: clip.id)
            case .pitchDetect:
                guard let pitch else { self.flash("NO CLEAR PITCH IN \(clip.name.uppercased()) (USE A SINGLE VOICE OR INSTRUMENT)"); return }
                self.applyPitch(pitch, clipID: clip.id)
            case .keyDetect, .detectAndMatch:
                guard let key else { self.flash("NO CLEAR KEY IN \(clip.name.uppercased())"); return }
                self.applyKey(key, clipID: clip.id, matchProject: action == .detectAndMatch)
            case .trackMatch:
                guard let tempo else { self.flash("NO CLEAR TEMPO IN \(clip.name.uppercased())"); return }
                self.trackMatch(tempo, clipID: clip.id, regionID: regionID, trackID: trackID)
            case .matchTrackTempo:
                guard let tempo else { self.flash("NO CLEAR TEMPO IN \(clip.name.uppercased())"); return }
                self.matchTrackTempo(sourceTempo: tempo, clipID: clip.id, regionID: regionID, trackID: trackID)
            }
        }
    }

    // MARK: Detection (background)

    /// Uses what the clip already knows; analyses the rest on a background queue. `done` runs
    /// on the main thread.
    func detect(_ clip: AudioClip, title: String = "ANALYSING", tempo: Bool, key: Bool, pitch: Bool = false,
                askedAutoAnalysis: Bool = false, done: @escaping (Double?, MusicalKey?, DetectedPitch?) -> Void) {
        let needTempo = tempo && clip.detectedTempo == nil
        let needKey = key && clip.detectedKey == nil
        let needPitch = pitch && clip.detectedPitch == nil
        guard needTempo || needKey || needPitch else { done(clip.detectedTempo, clip.detectedKey, clip.detectedPitch); return }
        // Tempo and key: the automatic analysis's result (cached, or finished first if it is
        // waiting); only what it couldn't find is looked for again here, with the menu's looser
        // thresholds (the user asked for it).
        if (needTempo || needKey) && !askedAutoAnalysis {
            AudioAnalysisCenter.shared.analyse(clipFileURL(clip), urgent: true) { [weak self] a in
                guard let self else { return }
                if let a { self.storeAnalysisQuietly(a, clipID: clip.id) }
                let filled = self.project.audioClips.first { $0.id == clip.id } ?? clip
                self.detect(filled, title: title, tempo: tempo, key: key, pitch: pitch, askedAutoAnalysis: true, done: done)
            }
            return
        }
        guard !analyzingClipIDs.contains(clip.id) else {
            flash("STILL ANALYSING \(clip.name.uppercased())")
            // A concurrent request must still complete its callback. Without this, callers
            // can remain in a waiting state indefinitely after the duplicate request.
            done(clip.detectedTempo, clip.detectedKey, clip.detectedPitch)
            return
        }
        analyzingClipIDs.insert(clip.id)
        clipJobs[clip.id] = ClipJob(title: title, fraction: 0)
        let clipID = clip.id
        // Progress from the background queue: posted only when the whole percent changes.
        var lastPercent = -1
        let report: (Double) -> Void = { [weak self] fraction in
            let percent = Int(fraction * 100)
            guard percent != lastPercent else { return }
            lastPercent = percent
            DispatchQueue.main.async { self?.setClipJob(clipID, fraction: fraction) }
        }
        // Each step's share of the bar: read the audio, then tempo, key and pitch as asked.
        let steps = [true, needTempo, needKey, needPitch].filter { $0 }.count
        var stepIndex = 0
        func stepped(_ inside: Double = 1) { report((Double(stepIndex) + inside) / Double(steps)) }

        // A clip that is a stretch of another is analysed as itself: its tempo is the one it was made at.
        let buffer = engine.clips.buffer(for: clip.id)
        let engineRate = engine.sampleRate
        let url = clipFileURL(clip)
        let seconds = clip.seconds
        let beatsPerBar = project.timeSignature.beatsPerBar
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (mono, rate) = Session.analysisMono(buffer: buffer, engineRate: engineRate, file: url, maxSeconds: 240)
            stepped(); stepIndex += 1
            var foundTempo: Double? = nil
            if needTempo, !mono.isEmpty {
                let head = Array(mono.prefix(Int(90 * rate)))
                if let t = AudioAnalysis.tempo(head, sampleRate: rate), t.confidence > 0.05 {
                    foundTempo = AudioAnalysis.loopCorrected(t.bpm, seconds: seconds, beatsPerBar: beatsPerBar)
                }
            }
            if needTempo { stepped(); stepIndex += 1 }
            var foundKey: MusicalKey? = nil
            if needKey, !mono.isEmpty, let k = AudioAnalysis.key(mono, sampleRate: rate), k.correlation > 0.3 {
                foundKey = MusicalKey(root: k.root, minor: k.minor, scaleID: k.scaleID)
            }
            if needKey { stepped(); stepIndex += 1 }
            var foundPitch: DetectedPitch? = nil
            if needPitch, !mono.isEmpty {
                let head = Array(mono.prefix(Int(120 * rate)))
                if let p = AudioAnalysis.dominantPitch(head, sampleRate: rate, progress: { stepped($0) }) {
                    foundPitch = DetectedPitch(midi: p.midi, cents: p.cents, hz: p.hz)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clip.id)
                self.clipJobs[clip.id] = nil
                done(needTempo ? foundTempo : clip.detectedTempo, needKey ? foundKey : clip.detectedKey,
                     needPitch ? foundPitch : clip.detectedPitch)
            }
        }
    }

    // MARK: The four actions (main thread, one undo step each)

    private func storeDetection(_ p: inout Project, clipID: UUID, tempo: Double? = nil, key: MusicalKey? = nil,
                                pitch: DetectedPitch? = nil) {
        guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }) else { return }
        if let tempo { p.audioClips[i].detectedTempo = tempo }
        if let key { p.audioClips[i].detectedKey = key }
        if let pitch { p.audioClips[i].detectedPitch = pitch }
    }

    /// Tempo Detect: the clip is labelled with its tempo; project and region stay as they are.
    func applyTempo(_ tempo: Double, clipID: UUID) {
        let t = (tempo * 10).rounded() / 10
        edit(ClipAction.tempoDetect.rawValue) { storeDetection(&$0, clipID: clipID, tempo: t) }
        flash("TEMPO: \(Self.tempoText(t))")
    }

    /// Pitch Detection: the clip is labelled with its main note and tuning.
    func applyPitch(_ pitch: DetectedPitch, clipID: UUID) {
        edit(ClipAction.pitchDetect.rawValue) { storeDetection(&$0, clipID: clipID, pitch: pitch) }
        flash("PITCH: \(pitch.label) · \(String(format: "%.1f", pitch.hz)) HZ")
    }

    func applyKey(_ key: MusicalKey, clipID: UUID, matchProject: Bool) {
        edit(matchProject ? ClipAction.detectAndMatch.rawValue : ClipAction.keyDetect.rawValue) { p in
            storeDetection(&p, clipID: clipID, key: key)
            if matchProject {
                let old = p.key
                defer { snapRegionsToKey(&p, from: old) }
                p.key.root = key.root
                p.key.minor = key.minor
                p.key.scaleID = key.scaleID
                p.key.scaleLock = true
            }
        }
        // Keep the final result visible after the background job clears its progress state.
        showReadout(nil, matchProject ? "Key · Scale Lock" : "Detected Key", key.label)
    }

    func trackMatch(_ tempo: Double, clipID: UUID, regionID: UUID, trackID: UUID) {
        let t = (min(max(tempo, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
        let old = project.tempo
        edit(ClipAction.trackMatch.rawValue) { p in
            storeDetection(&p, clipID: clipID, tempo: t)
            p.tempo = t
            // The region's audio lasts the same time at the new tempo: rescale it in beats so
            // none of it is cut off (or followed by silence).
            let f = t / max(old, 1)
            p.update(trackID) { track in
                track.update(region: regionID) { r in
                    // A region that follows the tempo is measured in its own beats: it stays as it is.
                    guard !r.followsTempo else { return }
                    if r.looped { r.loopLengthBeats = r.audioLoopPeriod * f }
                    r.audioLoopAnchorBeats = r.audioLoopAnchorBeats.map { $0 * f }
                    r.lengthBeats = max(Region.minimumLengthBeats, r.lengthBeats * f)
                    r.offsetBeats *= f
                    r.fadeInBeats *= f
                    r.fadeOutBeats *= f
                }
            }
        }
        showReadout(nil, "Tempo", Self.tempoText(t))
    }

    /// Picks the tempo reading closest to the project (a detector can land on half or double
    /// time), so a stretch never goes past ×√2 either way.
    static func stretchSource(tempo: Double, project: Double) -> Double {
        var src = tempo
        while project / src > 1.42 { src *= 2 }
        while project / src < 0.70 { src /= 2 }
        return src
    }

    private func matchTrackTempo(sourceTempo: Double, clipID: UUID, regionID: UUID, trackID: UUID, then: (() -> Void)? = nil) {
        guard let current = project.audioClips.first(where: { $0.id == clipID }) else { return }
        // Always stretch from the original file, not a stretch of a stretch.
        let original = current.stretchedFrom.flatMap { id in project.audioClips.first { $0.id == id } } ?? current
        let originalTempo = original.id == current.id ? sourceTempo : (original.detectedTempo ?? sourceTempo)
        let target = project.tempo
        let src = Self.stretchSource(tempo: originalTempo, project: target)
        if abs(src - target) < 0.05 && original.id == current.id {
            edit(ClipAction.matchTrackTempo.rawValue) { storeDetection(&$0, clipID: clipID, tempo: sourceTempo) }
            flash("ALREADY AT \(Self.tempoText(target))")
            then?()
            return
        }
        let rate = target / src
        let mode = project.track(trackID)?.region(regionID)?.stretchMode ?? .auto
        let transients = original.transients
        let newID = UUID()
        let fileName = "\(newID.uuidString).wav"
        let sourceURL = clipFileURL(original)
        let destURL = store.audioFolder.appendingPathComponent(fileName)
        analyzingClipIDs.insert(clipID)
        clipJobs[clipID] = ClipJob(title: "MATCH TRACK TEMPO", fraction: 0)
        flash("STRETCHING \(Self.tempoText(src)) → \(Self.tempoText(target))…")
        var lastPercent = -1
        let report: (Double) -> Void = { [weak self] fraction in
            let percent = Int(fraction * 100)
            guard percent != lastPercent else { return }
            lastPercent = percent
            DispatchQueue.main.async { self?.setClipJob(clipID, fraction: fraction) }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try TimeStretch.render(sourceURL, to: destURL, rate: rate, mode: mode, transients: transients, progress: report) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clipID)
                self.clipJobs[clipID] = nil
                guard case .success(let info) = result, info.frames > 0 else {
                    try? FileManager.default.removeItem(at: destURL)
                    self.flash("TIME-STRETCH FAILED"); return
                }
                guard self.project.track(trackID)?.region(regionID) != nil else {
                    try? FileManager.default.removeItem(at: destURL); return       // region gone meanwhile
                }
                var stretched = AudioClip(id: newID, name: "\(original.name) @\(Self.tempoText(target))", fileName: fileName,
                                          sampleRate: info.sampleRate, frames: info.frames, channels: info.channels,
                                          detectedTempo: target, detectedKey: original.detectedKey ?? current.detectedKey,
                                          detectedPitch: original.detectedPitch ?? current.detectedPitch,
                                          stretchedFrom: original.id)
                // The slice markers move with the audio.
                stretched.transients = original.transients.map { $0.map { $0 / rate } }
                stretched.transientSensitivity = original.transientSensitivity
                stretched.masterPitchBakedSemitones = original.masterPitchBakedSemitones
                stretched.masterPitchDrum = original.masterPitchDrum
                stretched.stemOrigin = original.effectiveStemOrigin
                // The region keeps its place and covers the same music: scale it by new length / old length.
                let f = stretched.seconds / max(current.seconds, 1e-6)
                self.edit(ClipAction.matchTrackTempo.rawValue) { p in
                    if original.id == current.id { self.storeDetection(&p, clipID: original.id, tempo: sourceTempo) }
                    p.audioClips.append(stretched)
                    p.update(trackID) { track in
                        track.update(region: regionID) { r in
                            r.audioClipID = newID
                            if r.followsTempo {
                                // Follow Tempo: its beats become beats of the new file's tempo.
                                r.rescaleContent(by: f * target / r.sourceTempo)
                                r.sourceTempo = target
                                r.warpMarkers = r.warpMarkers.map { WarpMarker(sourceSeconds: $0.sourceSeconds * f, beat: $0.beat) }
                            } else {
                                if r.looped { r.loopLengthBeats = r.audioLoopPeriod * f }
                                r.audioLoopAnchorBeats = r.audioLoopAnchorBeats.map { $0 * f }
                                r.lengthBeats = max(Region.minimumLengthBeats, r.lengthBeats * f)
                                r.offsetBeats *= f
                                r.fadeInBeats *= f
                                r.fadeOutBeats *= f
                            }
                        }
                    }
                }
                if let r = self.project.track(trackID)?.region(regionID) { self.growSong(to: r.endBeats) }
                self.flash("MATCHED TO \(Self.tempoText(target))")
                then?()
            }
        }
    }

    // MARK: Flex & Smart Tempo on new audio (Settings › Project › Flex)

    /// Main thread. Audio just placed (import, Library drop): trim to the first downbeat if the
    /// Flex settings say so, then analyse it (Model/Session+AutoAnalysis.swift: tempo, key and
    /// scale always, the song never changes; with Smart Tempo on the clip follows the song tempo
    /// and Align Bars then puts its start on the nearest bar).
    func processNewAudio(regionIDs: [UUID]) {
        let s = project.settings
        let trim = s.trimStartOfNewRegions || s.flexMode.alignsBeats
        for rid in regionIDs {
            guard let track = project.tracks.first(where: { $0.region(rid) != nil }), let region = track.region(rid),
                  let clip = audioClip(for: region) else { continue }
            let trackID = track.id
            let analyse: () -> Void = { [weak self] in
                self?.autoAnalyse(regionID: rid, trackID: trackID, alignBars: s.flexMode.alignsBars)
            }
            if trim { trimToFirstDownbeat(clip: clip, regionID: rid, trackID: trackID, then: analyse) } else { analyse() }
        }
    }

    /// Align Bars: the region's start moves to the nearest bar line.
    func alignToBar(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID) else { return }
        let bar = Double(max(project.timeSignature.beatsPerBar, 1))
        let start = max(0, (r.startBeats / bar).rounded() * bar)
        guard abs(start - r.startBeats) > 1e-6 else { return }
        edit("Align to Bar") { $0.update(trackID) { $0.update(region: regionID) { $0.startBeats = start } } }
    }

    /// A clip's first `maxSeconds` as decimated mono for analysis (any thread): from its loaded
    /// buffer, else decoded from the file at 22.05 kHz; empty when neither is there.
    static func analysisMono(buffer: ClipBuffer?, engineRate: Double, file url: URL, maxSeconds: Double) -> (samples: [Float], rate: Double) {
        if let buffer {
            return AudioAnalysis.monoDecimated(left: buffer.left, right: buffer.right, frames: buffer.frames,
                                               sampleRate: engineRate, maxSeconds: maxSeconds)
        }
        if let decoded = AudioClipStore.decode(url, to: 22050) {
            return AudioAnalysis.monoDecimated(left: decoded.left, right: decoded.right, frames: decoded.frames,
                                               sampleRate: 22050, maxSeconds: maxSeconds)
        }
        return ([], 22050)
    }

    /// Trim Start of New Regions: the region starts at the clip's first strong onset (its first
    /// downbeat); the audio before it is trimmed off (still in the file, so it can be dragged back).
    private func trimToFirstDownbeat(clip: AudioClip, regionID: UUID, trackID: UUID, then: @escaping () -> Void) {
        let buffer = engine.clips.buffer(for: clip.id)
        let engineRate = engine.sampleRate
        let url = clipFileURL(clip)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (mono, rate) = Session.analysisMono(buffer: buffer, engineRate: engineRate, file: url, maxSeconds: 30)
            let seconds = Session.firstDownbeatSeconds(mono, sampleRate: rate)
            DispatchQueue.main.async {
                guard let self else { return }
                if let seconds, seconds > 0.005, let r = self.project.track(trackID)?.region(regionID) {
                    let beats = seconds * self.project.tempo / 60
                    if beats < r.lengthBeats - Region.minimumLengthBeats {
                        self.edit("Trim Start") { p in
                            p.update(trackID) { t in
                                t.update(region: regionID) { r in
                                    r.advanceContentOffset(by: beats)
                                    r.lengthBeats -= beats
                                    r.fadeInBeats = 0
                                }
                            }
                        }
                    }
                }
                then()
            }
        }
    }

    /// Seconds to the first strong onset: the onset envelope's first frame at 30 % of its
    /// loudest finds the spot, then the samples under that frame give the exact start (the first
    /// one at 30 % of the loudest there). Nil for silence.
    static func firstDownbeatSeconds(_ mono: [Float], sampleRate: Double) -> Double? {
        guard !mono.isEmpty else { return nil }
        let o = AudioAnalysis.onsetEnvelope(mono, sampleRate: sampleRate)
        guard let peak = o.envelope.max(), peak > 0,
              let i = o.envelope.firstIndex(where: { $0 >= peak * 0.3 }) else { return nil }
        let start = min(mono.count - 1, i * AudioAnalysis.onsetHop)
        let end = min(mono.count, start + AudioAnalysis.onsetFFT + AudioAnalysis.onsetHop * 2)
        var loudest: Float = 0
        for k in start..<end { loudest = max(loudest, abs(mono[k])) }
        guard loudest > 0, let j = (start..<end).first(where: { abs(mono[$0]) >= loudest * 0.3 }) else {
            return Double(start) / sampleRate
        }
        return Double(j) / sampleRate
    }
}
