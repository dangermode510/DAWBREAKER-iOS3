// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Flashback Capture (Shift-R, Logic's Capture Recording)
//
// The engine keeps what was just played while no take records it (Engine/Flashback.swift).
// Shift-R, or the Capture key beside Record (also on the Record button's menu), turns the last performance into
// regions without playing it again:
//   • MIDI → a new MIDI region on the track that heard it (the armed / selected one first),
//     whole bars around the notes, notes where they were played.
//   • Audio input → a new clip and audio region on every record-enabled audio track. Like
//     Logic: only input heard while playing, at least 4 s, up to the last minute.
// Played while the transport ran: placed where it was heard (MIDI cycle passes merged). MIDI
// played while stopped: the last phrase, placed at the playhead. One undo step each. A second Shift-R with
// nothing played since says so instead of capturing the same notes twice.

extension Session {
    /// The Capture key appears: check the histories 4 times a second (cheap: a counter per
    /// MIDI track, the audio stretch list) so it turns red as soon as something can be captured.
    func startFlashbackWatch() {
        guard flashbackTimer == nil else { return }
        flashbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.refreshFlashback() }
        refreshFlashback()
    }

    /// True when Shift-R would capture something: a MIDI track played a note not captured yet, or
    /// a record-enabled audio track heard at least 4 s of playback not captured yet.
    var flashbackReady: Bool {
        if takeInProgress { return false }
        for (id, ring) in engine.flashbackMIDI where ring.hasNew && project.track(id)?.kind == .midi { return true }
        guard engine.inputEnabled, project.tracks.contains(where: { $0.kind == .audio && $0.recordArmed }) else { return false }
        let ring = engine.flashbackAudio
        let layout = ring.layout()
        let rate = engine.publishedTransport.sampleRate > 0 ? engine.publishedTransport.sampleRate : 48000
        return !FlashbackCapture.audioCandidates(segments: layout.segments, written: layout.written, oldest: layout.oldest,
                                                 captured: ring.capturedThrough, sampleRate: rate, limit: 1).isEmpty
    }

    func refreshFlashback() { flashbackLive.set(flashbackReady) }

    func captureRecording() {
        learnTouched(.command(.capture))
        guard !takeInProgress else { flash("CAPTURE WORKS WHEN NOT RECORDING — STOP THE TAKE FIRST"); return }
        let t = engine.publishedTransport
        let tempo = project.tempo
        let rate = t.sampleRate > 0 ? t.sampleRate : 48000
        let playhead = max(0, t.positionBeats)
        let cycleEnd = project.transport.loopEnabled ? project.transport.loopEndBeats : nil

        // MIDI: the target track first (armed MIDI track, else the selected one), else whichever
        // track's history has the most recent new performance.
        let armed = project.tracks.first { $0.recordArmed && $0.kind == .midi }?.id
        let target = armed ?? selectedChannelID
        var best: (UUID, FlashbackMIDIRing, FlashbackCapture.MIDITake)?
        for (id, ring) in engine.flashbackMIDI {
            guard project.track(id)?.kind == .midi,
                  let take = FlashbackCapture.midi(ring.snapshot(), after: ring.capturedThrough, sampleRate: rate, tempo: tempo,
                                                   playhead: playhead, cycleEnd: cycleEnd,
                                                   minimumLength: MidiNote.minimumLengthBeats) else { continue }
            if id == target { best = (id, ring, take); break }
            if best == nil || take.lastClock > best!.2.lastClock { best = (id, ring, take) }
        }
        let midiCaptured = best.map { captureMIDI(trackID: $0.0, ring: $0.1, take: $0.2) } ?? false

        let audioStarted = captureAudio(sampleRate: rate)
        if !midiCaptured && !audioStarted {
            flash("NOTHING TO CAPTURE — PLAY SOMETHING FIRST")
        }
        refreshFlashback()
    }

    /// The notes become a new region (whole bars) on `trackID`. One undo step.
    private func captureMIDI(trackID: UUID, ring: FlashbackMIDIRing, take: FlashbackCapture.MIDITake) -> Bool {
        guard let track = project.track(trackID) else { return false }
        let bar = beatsPerBar
        let start = max(0, floor(take.start / bar) * bar)
        let end = max(start + bar, (take.end / bar).rounded(.up) * bar)
        var region = Region(kind: .midi, name: "\(track.name) CAPTURE", startBeats: start, lengthBeats: end - start)
        region.notes = take.notes.map {
            MidiNote(pitch: $0.pitch, startBeats: $0.start - start, lengthBeats: $0.length, velocity: $0.velocity)
        }
        ring.capturedThrough = take.throughSeq
        edit("Capture Recording") { $0.update(trackID) { $0.regions.append(region) } }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
        flash("CAPTURED \(take.notes.count) NOTE\(take.notes.count == 1 ? "" : "S") → \(track.name) BAR \(Int(start / bar) + 1)")
        return true
    }

    /// The input's last performance (heard while playing, 4 s to 1 minute) becomes a clip on
    /// the record-enabled audio tracks, placed where it was heard. The file is written off the
    /// main thread and the region added when it is done. False when there is nothing to capture.
    private func captureAudio(sampleRate: Double) -> Bool {
        guard engine.inputEnabled else { return false }
        let targets = project.tracks.filter { $0.kind == .audio && $0.recordArmed }.map(\.id)
        guard !targets.isEmpty else { return false }
        let ring = engine.flashbackAudio
        let layout = ring.layout()
        let candidates = FlashbackCapture.audioCandidates(segments: layout.segments, written: layout.written, oldest: layout.oldest,
                                                          captured: ring.capturedThrough, sampleRate: sampleRate)
        for c in candidates {
            let copied = ring.copy(from: c.from, to: c.to)
            guard copied.left.count >= Int(FlashbackCapture.audioMinimumSeconds * sampleRate),
                  FlashbackCapture.hasSignal(left: copied.left, right: copied.right) else { continue }
            ring.capturedThrough = c.to
            let songFrame = c.segment.songFrame + (copied.start - c.segment.start)
            let startBeat = max(0, Double(songFrame) / sampleRate * project.tempo / 60)
            writeCapturedAudio(left: copied.left, right: copied.right, sampleRate: sampleRate, startBeat: startBeat, tracks: targets)
            return true
        }
        return false
    }

    private func writeCapturedAudio(left: [Float], right: [Float], sampleRate: Double, startBeat: Double, tracks: [UUID]) {
        let id = UUID()
        let app = AppSettings.shared
        let depth = app.recordingBitDepth.available(for: app.recordingFileType) ? app.recordingBitDepth : .b24
        let url = store.audioFolder.appendingPathComponent("\(id.uuidString).\(app.recordingFileType.fileExtension)")
        flash("CAPTURING AUDIO…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let writer = RecordingWriter(url: url, sampleRate: sampleRate, startFrame: 0,
                                               bitDepth: depth.rawValue, isFloat: depth.isFloat) else {
                DispatchQueue.main.async { self?.flash("CAPTURE FAILED — COULD NOT WRITE THE AUDIO FILE") }
                return
            }
            left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in
                var at = 0
                while at < l.count {
                    let n = min(8192, l.count - at)
                    writer.append(l.baseAddress! + at, r.baseAddress! + at, count: n)
                    at += n
                }
            } }
            writer.finish()
            let frames = writer.framesWritten
            DispatchQueue.main.async {
                guard let self else { return }
                let clip = AudioClip(id: id, name: "CAPTURE \(self.project.audioClips.count + 1)", fileName: url.lastPathComponent,
                                     sampleRate: sampleRate, frames: frames, channels: 2)
                let length = max(Region.minimumLengthBeats, clip.lengthBeats(tempo: self.project.tempo))
                let live = tracks.filter { self.project.track($0)?.kind == .audio }
                guard !live.isEmpty else { try? FileManager.default.removeItem(at: url); return }
                self.edit("Capture Recording") { p in
                    p.audioClips.append(clip)
                    for t in live {
                        p.update(t) { $0.regions.append(Region(kind: .audio, name: clip.name, startBeats: startBeat, lengthBeats: length, audioClipID: clip.id)) }
                    }
                }
                self.growSong(to: startBeat + length)
                self.flash("\(clip.name) CAPTURED → BAR \(Int(startBeat / self.beatsPerBar) + 1)")
            }
        }
    }
}
