// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Flashback Capture (Shift-R, Logic's Capture Recording)
//
// The engine keeps what was just played while no take records it (Engine/Flashback.swift).
// Shift-R, or the Capture key beside Record (also on the Record button's menu), turns the last
// performance into regions without playing it again:
//   • MIDI → the track that heard it (the armed / selected one first). Played while the
//     transport ran: notes where they were heard, whole bars around them. With Cycle on, each
//     cycle pass that received MIDI is its own take, all packed into one MIDI take folder (the
//     newest plays), or separate regions when Overlapping MIDI Recordings › Cycle On is New Region.
//     Played while stopped: placed at the playhead (see the stopped rules in Engine/Flashback.swift).
//   • Audio input → a clip and region on the focused audio track (the selected one, else the
//     armed ones, else the last audio track that had the focus). Only input heard while playing,
//     at least 4 s of playback, up to the last minute, only where there was signal. Each play is
//     its own region; with Cycle on, each pass is a take in an audio take folder.
// One undo step each. A second Shift-R with nothing played since says so instead of capturing
// the same performance twice.

extension Session {
    /// The Capture key appears: check the histories 4 times a second (cheap: a counter per
    /// MIDI track, the audio stretch list) so it turns red as soon as something can be captured.
    func startFlashbackWatch() {
        guard flashbackTimer == nil else { return }
        flashbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.refreshFlashback() }
        refreshFlashback()
    }

    /// True when Shift-R would capture something: a MIDI track played a note not captured yet, or
    /// the input heard at least 4 s of playback with signal in it that is not captured yet.
    var flashbackReady: Bool {
        if takeInProgress { return false }
        for (id, ring) in engine.flashbackMIDI where ring.hasNew && project.track(id)?.kind == .midi { return true }
        guard engine.inputEnabled, !flashbackAudioTargets.isEmpty else { return false }
        let ring = engine.flashbackAudio
        guard ring.hasSignal(after: ring.capturedThrough) else { return false }
        let layout = ring.layout()
        let rate = engine.publishedTransport.sampleRate > 0 ? engine.publishedTransport.sampleRate : 48000
        return !FlashbackCapture.audioPasses(segments: layout.segments, written: layout.written, oldest: layout.oldest,
                                             captured: ring.capturedThrough, sampleRate: rate,
                                             lapFrames: flashbackLapFrames(sampleRate: rate)).isEmpty
    }

    func refreshFlashback() {
        noteFlashbackFocus()
        flashbackLive.set(flashbackReady)
    }

    /// Remembers the last audio track that had the focus.
    private func noteFlashbackFocus() {
        if let id = selectedChannelID, project.track(id)?.kind == .audio { flashbackAudioTrackID = id }
    }

    /// The audio tracks captured audio goes to: the focused audio track, else every armed audio
    /// track, else the last audio track that had the focus.
    var flashbackAudioTargets: [UUID] {
        if let id = selectedChannelID, project.track(id)?.kind == .audio { return [id] }
        let armed = project.tracks.filter { $0.kind == .audio && $0.recordArmed }.map(\.id)
        if !armed.isEmpty { return armed }
        if let id = flashbackAudioTrackID, project.track(id)?.kind == .audio { return [id] }
        return []
    }

    /// The cycle range while Cycle is on.
    private var flashbackCycle: FlashbackCapture.CycleSpan? {
        let tr = project.transport
        return tr.loopEnabled && tr.loopEndBeats > tr.loopStartBeats ? .init(start: tr.loopStartBeats, end: tr.loopEndBeats) : nil
    }

    /// One cycle pass in frames (nil with Cycle off).
    private func flashbackLapFrames(sampleRate: Double) -> Int64? {
        flashbackCycle.map { Int64(($0.length * 60 / max(project.tempo, 1) * sampleRate).rounded()) }
    }

    func captureRecording() {
        learnTouched(.command(.capture))
        guard !takeInProgress else { flash("CAPTURE WORKS WHEN NOT RECORDING — STOP THE TAKE FIRST"); return }
        noteFlashbackFocus()
        let t = engine.publishedTransport
        let tempo = project.tempo
        let rate = t.sampleRate > 0 ? t.sampleRate : 48000
        let playhead = max(0, t.positionBeats)
        let cycle = flashbackCycle
        let bar = beatsPerBar
        let timing = AppSettings.shared.flashbackStopModeTiming

        // MIDI: the target track first (armed MIDI track, else the selected one), else whichever
        // track's history has the most recent new performance.
        let armed = project.tracks.first { $0.recordArmed && $0.kind == .midi }?.id
        let target = armed ?? selectedChannelID
        var best: (UUID, FlashbackMIDIRing, FlashbackCapture.MIDICapture)?
        for (id, ring) in engine.flashbackMIDI {
            guard project.track(id)?.kind == .midi,
                  let got = FlashbackCapture.midi(ring.snapshot(), after: ring.capturedThrough, sampleRate: rate, tempo: tempo,
                                                  beatsPerBar: bar, playhead: playhead, cycle: cycle, stopModeTiming: timing,
                                                  minimumLength: MidiNote.minimumLengthBeats) else { continue }
            if id == target { best = (id, ring, got); break }
            if best == nil || got.lastClock > best!.2.lastClock { best = (id, ring, got) }
        }
        let midiCaptured = best.map { captureMIDI(trackID: $0.0, ring: $0.1, capture: $0.2, cycle: cycle) } ?? false

        let audioStarted = captureAudio(sampleRate: rate)
        if !midiCaptured && !audioStarted {
            flash("NOTHING TO CAPTURE — PLAY SOMETHING FIRST")
        }
        refreshFlashback()
    }

    /// Captured controller moves as a region's controls, timed from `contentStart`.
    private func capturedControls(_ cs: [FlashbackCapture.Control], from contentStart: Double) -> [MidiControl] {
        cs.compactMap { MidiControl.from(status: $0.status, data1: $0.data1, data2: $0.data2, beat: max(0, $0.beat - contentStart)) }
            .sorted { $0.beat < $1.beat }
    }

    private func capturedNotes(_ take: FlashbackCapture.MIDITake, from contentStart: Double) -> [MidiNote] {
        take.notes.map { MidiNote(pitch: $0.pitch, startBeats: $0.start - contentStart, lengthBeats: $0.length, velocity: $0.velocity) }
    }

    /// The notes become a new region (whole bars) on `trackID`, or with several cycle passes a
    /// MIDI take folder (one take per pass). One undo step.
    private func captureMIDI(trackID: UUID, ring: FlashbackMIDIRing, capture: FlashbackCapture.MIDICapture,
                             cycle: FlashbackCapture.CycleSpan?) -> Bool {
        guard let track = project.track(trackID), !capture.takes.isEmpty else { return false }
        let bar = beatsPerBar
        var regions: [Region] = []
        if capture.takes.count >= 2 {
            // Cycle passes: one take each. The folder spans the cycle and every note in it.
            let lo = min(capture.start, cycle?.start ?? capture.start), hi = max(capture.end, cycle?.end ?? capture.end)
            let start = max(0, floor(lo / bar) * bar)
            let end = max(start + bar, (hi / bar).rounded(.up) * bar)
            if AppSettings.shared.overlapCycleOn == .newRegion {
                // New Region: each pass its own region, stacked over the cycle.
                for (i, take) in capture.takes.enumerated() {
                    var r = Region(kind: .midi, name: "\(track.name) CAPTURE TAKE \(i + 1)", startBeats: start, lengthBeats: end - start)
                    r.notes = capturedNotes(take, from: start)
                    r.controls = capturedControls(take.controls, from: start)
                    regions.append(r)
                }
            } else {
                let takes = capture.takes.enumerated().map { i, take in
                    MidiRegionTake(name: "Take \(i + 1)", notes: capturedNotes(take, from: start),
                                   controls: capturedControls(take.controls, from: start))
                }
                regions.append(Region.midiTakeFolder(name: "\(track.name) CAPTURE", startBeats: start, lengthBeats: end - start, takes: takes))
            }
        } else {
            let take = capture.takes[0]
            if let visible = capture.visibleFrom {
                // Stopped, with a long pause: the notes before it sit before the region's visible
                // start (drag the left edge to show them).
                let regionStart = max(0, floor(visible / bar) * bar)
                let contentStart = min(regionStart, floor(take.start / bar) * bar)
                let end = max(regionStart + bar, (take.end / bar).rounded(.up) * bar)
                var r = Region(kind: .midi, name: "\(track.name) CAPTURE", startBeats: regionStart, lengthBeats: end - regionStart)
                r.offsetBeats = regionStart - contentStart
                r.notes = capturedNotes(take, from: contentStart)
                r.controls = capturedControls(take.controls, from: contentStart)
                regions.append(r)
            } else {
                let start = max(0, floor(take.start / bar) * bar)
                let end = max(start + bar, (take.end / bar).rounded(.up) * bar)
                var r = Region(kind: .midi, name: "\(track.name) CAPTURE", startBeats: start, lengthBeats: end - start)
                r.notes = capturedNotes(take, from: start)
                r.controls = capturedControls(take.controls, from: start)
                regions.append(r)
            }
        }
        ring.capturedThrough = capture.throughSeq
        let made = regions
        edit("Capture Recording") { $0.update(trackID) { $0.regions.append(contentsOf: made) } }
        selectedRegionID = made.last?.id
        growSong(to: made.map(\.endBeats).max() ?? 0)
        let notes = capture.noteCount
        let at = "\(track.name) BAR \(Int((made.first?.startBeats ?? 0) / bar) + 1)"
        if capture.takes.count >= 2 {
            let shape = made.count == 1 ? "TAKE FOLDER" : "\(made.count) REGIONS"
            flash("CAPTURED \(capture.takes.count) CYCLE TAKES (\(notes) NOTE\(notes == 1 ? "" : "S")) → \(at) — \(shape)")
        } else {
            flash("CAPTURED \(notes) NOTE\(notes == 1 ? "" : "S") → \(at)" + (capture.visibleFrom != nil ? " — EARLIER NOTES BEFORE THE LEFT EDGE" : ""))
        }
        return true
    }

    /// One captured stretch of audio, ready to write: where it was heard (song beats).
    struct CapturedAudioPiece {
        var left: [Float]
        var right: [Float]
        var startBeat: Double
    }

    /// The input's last performances (heard while playing, at least 4 s of playback, up to a
    /// minute, only where there was signal) become clips on the focused audio track, placed where
    /// they were heard: one region per play, a take folder when a play ran several cycle passes.
    /// The files are written off the main thread and the regions added when they are done. False
    /// when there is nothing to capture.
    private func captureAudio(sampleRate: Double) -> Bool {
        guard engine.inputEnabled else { return false }
        let targets = flashbackAudioTargets
        guard !targets.isEmpty else { return false }
        let ring = engine.flashbackAudio
        let layout = ring.layout()
        let passes = FlashbackCapture.audioPasses(segments: layout.segments, written: layout.written, oldest: layout.oldest,
                                                  captured: ring.capturedThrough, sampleRate: sampleRate,
                                                  lapFrames: flashbackLapFrames(sampleRate: sampleRate))
        guard !passes.isEmpty else { return false }
        let beatsPerFrame = project.tempo / 60 / sampleRate
        let lead = Int(FlashbackCapture.audioLeadSeconds * sampleRate), tail = Int(FlashbackCapture.audioTailSeconds * sampleRate)
        var plays: [[CapturedAudioPiece]] = []
        for pass in passes {
            var pieces: [CapturedAudioPiece] = []
            for lap in pass.laps {
                let copied = ring.copy(from: lap.from, to: lap.to)
                guard let span = FlashbackCapture.signalSpan(left: copied.left, right: copied.right, lead: lead, tail: tail) else { continue }
                let songFrame = lap.songFrame + (copied.start - lap.from)
                if pass.laps.count == 1 {
                    // One play, no cycle passes: the region lands where the signal was heard.
                    pieces.append(CapturedAudioPiece(left: Array(copied.left[span]), right: Array(copied.right[span]),
                                                     startBeat: max(0, Double(songFrame + Int64(span.lowerBound)) * beatsPerFrame)))
                } else {
                    // A cycle pass: the whole pass, so every take in the folder lines up with the cycle.
                    pieces.append(CapturedAudioPiece(left: copied.left, right: copied.right, startBeat: max(0, Double(songFrame) * beatsPerFrame)))
                }
            }
            if !pieces.isEmpty { plays.append(pieces) }
        }
        // Everything looked at is taken (silence is never stored, like Logic).
        ring.capturedThrough = max(ring.capturedThrough, passes.map(\.to).max() ?? 0)
        guard !plays.isEmpty else { return false }
        writeCapturedAudio(plays, sampleRate: sampleRate, tracks: targets)
        return true
    }

    private func writeCapturedAudio(_ plays: [[CapturedAudioPiece]], sampleRate: Double, tracks: [UUID]) {
        let app = AppSettings.shared
        let depth = app.recordingBitDepth.available(for: app.recordingFileType) ? app.recordingBitDepth : .b24
        let ext = app.recordingFileType.fileExtension
        let folder = store.audioFolder
        flash("CAPTURING AUDIO…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Each piece → (clip id, file, frames, where it lands).
            var written: [[(id: UUID, url: URL, frames: Int64, startBeat: Double)]] = []
            for play in plays {
                var files: [(id: UUID, url: URL, frames: Int64, startBeat: Double)] = []
                for piece in play {
                    let id = UUID()
                    let url = folder.appendingPathComponent("\(id.uuidString).\(ext)")
                    guard let writer = RecordingWriter(url: url, sampleRate: sampleRate, startFrame: 0,
                                                       bitDepth: depth.rawValue, isFloat: depth.isFloat) else { continue }
                    piece.left.withUnsafeBufferPointer { l in piece.right.withUnsafeBufferPointer { r in
                        var at = 0
                        while at < l.count {
                            let n = min(8192, l.count - at)
                            writer.append(l.baseAddress! + at, r.baseAddress! + at, count: n)
                            at += n
                        }
                    } }
                    writer.finish()
                    files.append((id, url, writer.framesWritten, piece.startBeat))
                }
                if !files.isEmpty { written.append(files) }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                guard !written.isEmpty else { self.flash("CAPTURE FAILED — COULD NOT WRITE THE AUDIO FILE"); return }
                self.addCapturedAudio(written, sampleRate: sampleRate, tracks: tracks)
            }
        }
    }

    /// Main thread: the written files become clips, and each play a region (or a take folder of
    /// its cycle passes, the newest playing) on every target track. One undo step.
    private func addCapturedAudio(_ plays: [[(id: UUID, url: URL, frames: Int64, startBeat: Double)]], sampleRate: Double, tracks: [UUID]) {
        let live = tracks.filter { project.track($0)?.kind == .audio }
        guard !live.isEmpty else {
            for p in plays { for f in p { try? FileManager.default.removeItem(at: f.url) } }
            return
        }
        let tempo = project.tempo
        var clips: [AudioClip] = []
        var regions: [Region] = []
        var folders = 0, takes = 0
        for play in plays {
            var parts: [Region] = []
            for f in play {
                let clip = AudioClip(id: f.id, name: "CAPTURE \(project.audioClips.count + clips.count + 1)", fileName: f.url.lastPathComponent,
                                     sampleRate: sampleRate, frames: f.frames, channels: 2)
                clips.append(clip)
                let length = max(Region.minimumLengthBeats, clip.lengthBeats(tempo: tempo))
                parts.append(Region(kind: .audio, name: clip.name, startBeats: f.startBeat, lengthBeats: length, audioClipID: clip.id))
            }
            if parts.count >= 2 {
                var folder = Region.takeFolder(packing: parts)
                folder.name = "CAPTURE TAKES"
                regions.append(folder)
                folders += 1
                takes += parts.count
            } else {
                regions.append(contentsOf: parts)
            }
        }
        let made = regions, newClips = clips
        var firstIDs: [UUID] = []
        edit("Capture Recording") { p in
            p.audioClips.append(contentsOf: newClips)
            for (n, t) in live.enumerated() {
                let copies = made.map { r -> Region in var c = r; if n > 0 { c.id = UUID() }; return c }
                if n == 0 { firstIDs = copies.map(\.id) }
                p.update(t) { $0.regions.append(contentsOf: copies) }
            }
        }
        selectedRegionID = firstIDs.last
        growSong(to: made.map(\.endBeats).max() ?? 0)
        let bar = Int((made.first?.startBeats ?? 0) / beatsPerBar) + 1
        if folders > 0 {
            flash("AUDIO CAPTURED → BAR \(bar) — TAKE FOLDER: \(takes) CYCLE TAKES" + (made.count > 1 ? ", \(made.count) REGIONS" : ""))
        } else {
            flash(made.count == 1 ? "\(newClips[0].name) CAPTURED → BAR \(bar)" : "\(made.count) AUDIO REGIONS CAPTURED (ONE PER PLAY)")
        }
    }
}
