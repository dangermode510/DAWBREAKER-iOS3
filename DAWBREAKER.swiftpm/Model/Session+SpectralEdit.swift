// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Spectral Edit… (an audio clip's menu; rules in Model/SpectralEdit.swift)
//
// The editor shows the part of the file the clip plays. Each Apply processes both channels of
// the whole file on a background queue, writes a new file, and points this clip (only this one:
// other clips of the same file keep the old sound) at it in one "Spectral Edit" undo step. The
// old file stays in the song, so Undo plays it again.

/// The clip the Spectral Edit window is open on.
struct SpectralEditRequest: Equatable {
    var regionID: UUID
    var trackID: UUID
}

extension Session {
    /// Audio clip menu › Spectral Edit….
    func openSpectralEditor(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID), r.kind == .audio, let clip = audioClip(for: r) else { return }
        guard !r.isTakeFolder else { flash("FLATTEN THE TAKE FOLDER BEFORE SPECTRAL EDITING"); return }
        guard engine.clips.buffer(for: clip.id) != nil else { flash("SPECTRAL EDIT: AUDIO NOT LOADED YET"); return }
        spectralEditRequest = SpectralEditRequest(regionID: regionID, trackID: trackID)
    }

    /// The file seconds the clip plays (its content: one pass of a looped clip).
    func spectralSpan(of r: Region, fileSeconds: Double) -> ClosedRange<Double> {
        let map = r.flexMap(projectTempo: project.tempo)
        let content = r.looped && r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats
        let a = max(0, min(fileSeconds, map.seconds(atBeat: r.offsetBeats)))
        let b = max(a, min(fileSeconds, map.seconds(atBeat: r.offsetBeats + content)))
        return a...b
    }

    /// Apply: `box` (file seconds and Hz) gets `action`. `done` (main thread) says whether it landed.
    func applySpectralEdit(regionID: UUID, trackID: UUID, box: SpectralSelection, action: SpectralAction, done: @escaping (Bool) -> Void = { _ in }) {
        guard let r = project.track(trackID)?.region(regionID), let clip = audioClip(for: r),
              let b = engine.clips.buffer(for: clip.id), b.frames > 0 else { flash("SPECTRAL EDIT: PICK AN AUDIO CLIP"); done(false); return }
        guard !box.isEmpty else { flash("DRAW A BOX ON THE PICTURE FIRST"); done(false); return }
        guard !analyzingClipIDs.contains(clip.id) else { flash("STILL WORKING ON \(clip.name.uppercased())"); done(false); return }
        let rate = engine.sampleRate, folder = store.audioFolder
        let left = Array(UnsafeBufferPointer(start: b.left, count: b.frames))
        let right = Array(UnsafeBufferPointer(start: b.right, count: b.frames))
        analyzingClipIDs.insert(clip.id)
        clipJobs[clip.id] = ClipJob(title: "SPECTRAL", fraction: nil)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let l = SpectralEdit.process(left, sampleRate: rate, box: box, action: action)
            let rr = SpectralEdit.process(right, sampleRate: rate, box: box, action: action)
            let id = UUID()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(id.uuidString).wav")
            let ok = StereoWav.write(l, rr, sampleRate: rate, to: url)
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clip.id)
                self.clipJobs[clip.id] = nil
                // The clip may have gone, or moved to another file, while this ran.
                guard ok, self.project.track(trackID)?.region(regionID)?.audioClipID == clip.id else {
                    try? FileManager.default.removeItem(at: url)
                    self.flash(ok ? "SPECTRAL EDIT: THE CLIP CHANGED MEANWHILE · NOTHING CHANGED" : "SPECTRAL EDIT FAILED")
                    done(false); return
                }
                var c = AudioClip(id: id, name: clip.name.hasSuffix(" SPECTRAL") ? clip.name : "\(clip.name) SPECTRAL", fileName: url.lastPathComponent,
                                  sampleRate: rate, frames: Int64(min(l.count, rr.count)), channels: 2)
                // Same length and timing: slice markers, tempo and key carry over.
                c.transients = clip.transients
                c.transientSensitivity = clip.transientSensitivity
                c.detectedTempo = clip.detectedTempo
                c.detectedKey = clip.detectedKey
                c.masterPitchBakedSemitones = clip.masterPitchBakedSemitones
                c.masterPitchDrum = clip.masterPitchDrum
                c.stemOrigin = clip.effectiveStemOrigin
                self.edit("Spectral Edit") { p in
                    p.audioClips.append(c)
                    p.update(trackID) { $0.update(region: regionID) { $0.audioClipID = id } }
                }
                self.flash("\(action.label) · \(SpectralAxis.label(box.lowHz))–\(SpectralAxis.label(box.highHz)) · \(String(format: "%.2f", box.endSeconds - box.startSeconds)) S")
                done(true)
            }
        }
    }
}
