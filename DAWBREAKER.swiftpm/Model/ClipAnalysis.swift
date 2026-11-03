// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Region menu: tempo and key of an imported audio clip
//
//   Match Track Tempo  the audio follows the project: the clip is time-stretched (pitch kept)
//                      from its detected tempo to the project tempo, into a new file; the
//                      region plays the new clip. Undo goes back to the original clip.
//   Track Match        the project follows the audio: project tempo = the clip's tempo; the
//                      region is resized so it still holds all of its audio.
//   Key Detect         labels the clip with its key (shown on the region).
//   Detect and Match   Key Detect, then the project key becomes that key and Scale Lock turns
//                      on (live notes, the piano roll's drawn / moved notes, the Play Surface).
//
// Detection and stretching run on a background queue; each result lands as one undoable
// edit through `Session.edit`, after looking the region up again (it may have been deleted
// or moved meanwhile). Results are kept on the AudioClip, so a second ask is instant.

extension Session {

    enum ClipAction: String {
        case matchTrackTempo = "Match Track Tempo"
        case trackMatch = "Track Match"
        case keyDetect = "Key Detect"
        case detectAndMatch = "Detect and Match"
    }

    func audioClip(for region: Region) -> AudioClip? {
        guard region.kind == .audio, let id = region.audioClipID else { return nil }
        return project.audioClips.first { $0.id == id }
    }

    /// The tag a region shows after its clip was analysed: "F MIN · 124 BPM".
    func analysisLabel(for region: Region) -> String? {
        guard let clip = audioClip(for: region) else { return nil }
        var parts: [String] = []
        if let k = clip.detectedKey { parts.append(k.label) }
        if let t = clip.detectedTempo { parts.append(Session.tempoText(t)) }
        if analyzingClipIDs.contains(clip.id) { parts.append("ANALYSING…") }
        if let job = regionJobStatus[region.id] { parts.append(job) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func runClipAction(_ action: ClipAction, regionID: UUID, trackID: UUID) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else {
            flash("\(action.rawValue.uppercased()): PICK AN AUDIO REGION"); return
        }
        let wantsTempo = action == .matchTrackTempo || action == .trackMatch
        flash("\(action.rawValue.uppercased())…")
        detect(clip, tempo: wantsTempo, key: !wantsTempo) { [weak self] tempo, key in
            guard let self else { return }
            switch action {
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
    private func detect(_ clip: AudioClip, tempo: Bool, key: Bool, done: @escaping (Double?, MusicalKey?) -> Void) {
        let needTempo = tempo && clip.detectedTempo == nil
        let needKey = key && clip.detectedKey == nil
        guard needTempo || needKey else { done(clip.detectedTempo, clip.detectedKey); return }
        guard !analyzingClipIDs.contains(clip.id) else { flash("STILL ANALYSING \(clip.name.uppercased())"); return }
        analyzingClipIDs.insert(clip.id)

        // A clip that is a stretch of another is analysed as itself: its tempo is the one it was made at.
        let buffer = engine.clips.buffer(for: clip.id)
        let engineRate = engine.sampleRate
        let url = store.audioFolder.appendingPathComponent(clip.fileName)
        let seconds = clip.seconds
        let beatsPerBar = project.timeSignature.beatsPerBar
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var mono: [Float] = []
            var rate = 22050.0
            if let buffer {
                let m = AudioAnalysis.monoDecimated(left: buffer.left, right: buffer.right, frames: buffer.frames,
                                                    sampleRate: engineRate, maxSeconds: 240)
                mono = m.samples; rate = m.rate
            } else if let decoded = AudioClipStore.decode(url, to: 22050) {
                let m = AudioAnalysis.monoDecimated(left: decoded.left, right: decoded.right, frames: decoded.frames,
                                                    sampleRate: 22050, maxSeconds: 240)
                mono = m.samples; rate = m.rate
            }
            var foundTempo: Double? = nil
            if needTempo, !mono.isEmpty {
                let head = Array(mono.prefix(Int(90 * rate)))
                if let t = AudioAnalysis.tempo(head, sampleRate: rate), t.confidence > 0.05 {
                    foundTempo = AudioAnalysis.loopCorrected(t.bpm, seconds: seconds, beatsPerBar: beatsPerBar)
                }
            }
            var foundKey: MusicalKey? = nil
            if needKey, !mono.isEmpty, let k = AudioAnalysis.key(mono, sampleRate: rate), k.correlation > 0.3 {
                foundKey = MusicalKey(root: k.root, minor: k.minor, scaleID: k.scaleID)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clip.id)
                done(needTempo ? foundTempo : clip.detectedTempo, needKey ? foundKey : clip.detectedKey)
            }
        }
    }

    // MARK: The four actions (main thread, one undo step each)

    private func storeDetection(_ p: inout Project, clipID: UUID, tempo: Double? = nil, key: MusicalKey? = nil) {
        guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }) else { return }
        if let tempo { p.audioClips[i].detectedTempo = tempo }
        if let key { p.audioClips[i].detectedKey = key }
    }

    func applyKey(_ key: MusicalKey, clipID: UUID, matchProject: Bool) {
        edit(matchProject ? ClipAction.detectAndMatch.rawValue : ClipAction.keyDetect.rawValue) { p in
            storeDetection(&p, clipID: clipID, key: key)
            if matchProject {
                p.key.root = key.root
                p.key.minor = key.minor
                p.key.scaleID = key.scaleID
                p.key.scaleLock = true
            }
        }
        if matchProject { showReadout(nil, "Key · Scale Lock", key.label) } else { flash("KEY: \(key.label)") }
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

    private func matchTrackTempo(sourceTempo: Double, clipID: UUID, regionID: UUID, trackID: UUID) {
        guard let current = project.audioClips.first(where: { $0.id == clipID }) else { return }
        // Always stretch from the original file, not a stretch of a stretch.
        let original = current.stretchedFrom.flatMap { id in project.audioClips.first { $0.id == id } } ?? current
        let originalTempo = original.id == current.id ? sourceTempo : (original.detectedTempo ?? sourceTempo)
        let target = project.tempo
        let src = Self.stretchSource(tempo: originalTempo, project: target)
        if abs(src - target) < 0.05 && original.id == current.id {
            edit(ClipAction.matchTrackTempo.rawValue) { storeDetection(&$0, clipID: clipID, tempo: sourceTempo) }
            flash("ALREADY AT \(Self.tempoText(target))")
            return
        }
        let rate = target / src
        let newID = UUID()
        let fileName = "\(newID.uuidString).wav"
        let sourceURL = store.audioFolder.appendingPathComponent(original.fileName)
        let destURL = store.audioFolder.appendingPathComponent(fileName)
        analyzingClipIDs.insert(clipID)
        flash("STRETCHING \(Self.tempoText(src)) → \(Self.tempoText(target))…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try TimeStretch.render(sourceURL, to: destURL, rate: rate) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clipID)
                guard case .success(let info) = result, info.frames > 0 else {
                    try? FileManager.default.removeItem(at: destURL)
                    self.flash("TIME-STRETCH FAILED"); return
                }
                guard self.project.track(trackID)?.region(regionID) != nil else {
                    try? FileManager.default.removeItem(at: destURL); return       // region gone meanwhile
                }
                let stretched = AudioClip(id: newID, name: "\(original.name) @\(Self.tempoText(target))", fileName: fileName,
                                          sampleRate: info.sampleRate, frames: info.frames, channels: info.channels,
                                          detectedTempo: target, detectedKey: original.detectedKey ?? current.detectedKey,
                                          stretchedFrom: original.id)
                // The region keeps its place and covers the same music: scale it by new length / old length.
                let f = stretched.seconds / max(current.seconds, 1e-6)
                self.edit(ClipAction.matchTrackTempo.rawValue) { p in
                    if original.id == current.id { self.storeDetection(&p, clipID: original.id, tempo: sourceTempo) }
                    p.audioClips.append(stretched)
                    p.update(trackID) { track in
                        track.update(region: regionID) { r in
                            r.audioClipID = newID
                            r.lengthBeats = max(Region.minimumLengthBeats, r.lengthBeats * f)
                            r.offsetBeats *= f
                            r.fadeInBeats *= f
                            r.fadeOutBeats *= f
                        }
                    }
                }
                if let r = self.project.track(trackID)?.region(regionID) { self.growSong(to: r.endBeats) }
                self.flash("MATCHED TO \(Self.tempoText(target))")
            }
        }
    }
}
