// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Flashback Capture (Shift-R, capture the last performance)
//
// The engine keeps what was just played while no take records it (Engine/Flashback.swift).
// Shift-R, or the Capture key beside Record (also on the Record button's menu), turns the last
// performance into regions without playing it again:
// Only the selected tracks are captured (one, or several picked together); a track that is not
// selected is never written to, armed or not.
//   • MIDI → each selected MIDI track, its own new notes. Played while the
//     transport ran: notes where they were heard, whole bars around them. With Cycle on, each
//     cycle pass that received MIDI is its own take, all packed into one MIDI take folder (the
//     newest plays), or separate regions when Overlapping MIDI Recordings › Cycle On is New Region.
//     Played while stopped: placed at the playhead (see the stopped rules in Engine/Flashback.swift).
//   • Audio input → a clip and region on each selected audio track. Only input heard while playing,
//     at least 4 s of playback, up to the last minute, only where there was signal. Each play is
//     its own region; with Cycle on, each pass is a take in an audio take folder.
// One undo step for the MIDI, one for the audio. A second Shift-R with nothing played since says so instead of capturing
// the same performance twice.

extension Session {
    /// The Capture key appears: check the histories 4 times a second (cheap: a counter per
    /// MIDI track, the audio stretch list) so it turns red as soon as something can be captured.
    func startFlashbackWatch() {
        guard flashbackTimer == nil else { return }
        flashbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.refreshFlashback() }
        refreshFlashback()
    }

    /// True when Shift-R would capture something: a selected MIDI track played a note not captured
    /// yet, or an audio track is selected and the input heard at least 4 s of playback with signal
    /// in it that is not captured yet.
    var flashbackReady: Bool {
        if takeInProgress { return false }
        let targets = flashbackTargets
        if targets.midi.contains(where: { engine.flashbackRing(for: $0)?.hasNew == true }) { return true }
        guard engine.inputEnabled, !targets.audio.isEmpty else { return false }
        let ring = engine.flashbackAudio
        guard ring.hasSignal(after: ring.capturedThrough) else { return false }
        let layout = ring.layout()
        let rate = engine.publishedTransport.sampleRate > 0 ? engine.publishedTransport.sampleRate : 48000
        return !FlashbackCapture.audioPasses(segments: layout.segments, written: layout.written, oldest: layout.oldest,
                                             captured: ring.capturedThrough, sampleRate: rate,
                                             lapFrames: flashbackLapFrames(sampleRate: rate)).isEmpty
    }

    func refreshFlashback() {
        flashbackLive.set(flashbackReady)
    }

    /// The tracks a capture writes to: the selected ones only (FlashbackCapture.targets).
    var flashbackTargets: FlashbackCapture.Targets<UUID> {
        FlashbackCapture.targets(selected: selectedTrackList) { (id: UUID) -> FlashbackCapture.TrackRole in
            guard let kind = project.track(id)?.kind else { return .other }
            return kind == .midi ? .midi : kind == .audio ? .audio : .other
        }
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

    var overdubDestination: Region? {
        guard let track = selectedChannelID, let region = selectedRegionID,
              let r = project.track(track)?.region(region), r.kind == .midi else { return nil }
        return r
    }

    func captureOverdub() {
        guard !takeInProgress, let id = selectedChannelID, var destination = overdubDestination,
              !frozenRefuses(channel: id, .regions) else { return }
        let t = engine.publishedTransport
        guard let ring = engine.flashbackRing(for: id),
              let capture = FlashbackCapture.midi(ring.snapshot(), after: ring.capturedThrough,
                                                  sampleRate: t.sampleRate > 0 ? t.sampleRate : 48_000,
                                                  tempo: project.tempo, beatsPerBar: beatsPerBar,
                                                  playhead: playheadBeats, cycle: flashbackCycle,
                                                  stopModeTiming: AppSettings.shared.flashbackStopModeTiming,
                                                  minimumLength: MidiNote.minimumLengthBeats) else {
            flash("NO NEW MIDI ON THIS TRACK"); return
        }
        let notes = capture.takes.flatMap { capturedNotes($0, from: 0) }
        let moves = capture.takes.flatMap { capturedControls($0.controls, from: 0) }
        guard destination.overdub(notes: notes, controls: moves) else {
            flash("CAPTURE EXTENDS OUTSIDE THE SELECTED CLIP"); return
        }
        edit("Capture MIDI Overdub") { p in p.update(id) { t in t.update(region: destination.id) { $0 = destination } } }
        ring.capturedThrough = capture.throughSeq
        flash("OVERDUBBED \(notes.count) NOTES")
    }

    func captureRecording() {
        learnTouched(.command(.capture))
        guard !takeInProgress else { flash("CAPTURE WORKS WHEN NOT RECORDING — STOP THE TAKE FIRST"); return }
        let targets = flashbackTargets
        guard !targets.isEmpty else { flash("SELECT THE TRACK TO CAPTURE FIRST"); return }
        let t = engine.publishedTransport
        let tempo = project.tempo
        let rate = t.sampleRate > 0 ? t.sampleRate : 48000
        let playhead = max(0, t.positionBeats)
        let cycle = flashbackCycle
        let timing = AppSettings.shared.flashbackStopModeTiming

        // MIDI: each selected MIDI track, its own new notes. Other tracks' notes stay in their history.
        var found: [(id: UUID, ring: FlashbackMIDIRing, capture: FlashbackCapture.MIDICapture)] = []
        for id in targets.midi {
            guard let ring = engine.flashbackRing(for: id),
                  let got = FlashbackCapture.midi(ring.snapshot(), after: ring.capturedThrough, sampleRate: rate, tempo: tempo,
                                                  beatsPerBar: beatsPerBar, playhead: playhead, cycle: cycle, stopModeTiming: timing,
                                                  minimumLength: MidiNote.minimumLengthBeats) else { continue }
            found.append((id, ring, got))
        }
        var midiCaptured = false
        if !found.isEmpty {
            // Smart Tempo › Adapt: the project tempo becomes the tempo the capture was played at
            // (played while stopped, or the first capture in an empty project), read from the
            // focused track's capture (else the first), and every capture keeps its moments in seconds.
            var newTempo: Double?
            let lead = found.first { $0.id == selectedChannelID } ?? found[0]
            if project.settings.projectTempoMode == .adapt,
               !lead.capture.playing || !project.tracks.contains(where: { !$0.regions.isEmpty }),
               let played = flashbackTempo(lead.capture, tempo: tempo, playhead: playhead), abs(played - tempo) >= 0.5 {
                newTempo = played
                for i in found.indices {
                    found[i].capture = FlashbackCapture.retimed(found[i].capture, factor: played / tempo,
                                                                anchor: found[i].capture.playing ? 0 : playhead)
                }
            }
            var captures: [CapturedMIDI] = []
            for f in found {
                // Record Automation with MIDI Regions: the volume, pan and plug-in moves made with the
                // captured MIDI (the newest cycle pass's, the take that plays) become the track's automation.
                var moves: [AutomationTarget: [(beat: Double, value: Double)]] = [:]
                if AppSettings.shared.recordAutomationWithMIDIRegions && f.capture.playing {
                    let lap = f.capture.takes.count >= 2 ? f.capture.takes.last?.lap : nil
                    let factor = (newTempo ?? tempo) / tempo
                    moves = FlashbackCapture.automationPoints(flashbackMoves.moves(track: f.id, run: f.capture.run, lap: lap))
                        .mapValues { pts in pts.map { (beat: $0.beat * factor, value: $0.value) } }
                }
                flashbackMoves.markCaptured(track: f.id)
                if let c = capturedMIDI(trackID: f.id, capture: f.capture, cycle: cycle, automation: moves) {
                    f.ring.capturedThrough = f.capture.throughSeq
                    captures.append(c)
                }
            }
            midiCaptured = addCapturedMIDI(captures, newTempo: newTempo)
        }

        let audioStarted = captureAudio(tracks: targets.audio, sampleRate: rate,
                                        adaptTempo: !midiCaptured && project.settings.projectTempoMode == .adapt
                                            && !project.tracks.contains(where: { !$0.regions.isEmpty }))
        if !midiCaptured && !audioStarted {
            flash(targets.midi.count + targets.audio.count > 1 ? "NOTHING TO CAPTURE ON THE SELECTED TRACKS — PLAY SOMETHING FIRST"
                                                                : "NOTHING TO CAPTURE ON THE SELECTED TRACK — PLAY SOMETHING FIRST")
        }
        refreshFlashback()
    }

    /// The tempo a capture was played at, from its note starts (the take that plays). nil = can't tell.
    private func flashbackTempo(_ c: FlashbackCapture.MIDICapture, tempo: Double, playhead: Double) -> Double? {
        guard let take = c.takes.last else { return nil }
        let anchor = c.playing ? 0 : playhead
        let onsets = take.notes.map { (seconds: ($0.start - anchor) * 60 / tempo, weight: Double($0.velocity) / 127) }
        return FlashbackCapture.midiTempo(onsets: onsets, around: tempo)
    }

    /// Captured controller moves as a region's controls, timed from `contentStart`.
    private func capturedControls(_ cs: [FlashbackCapture.Control], from contentStart: Double) -> [MidiControl] {
        cs.compactMap { c in
            let beat = max(0, c.beat - contentStart)
            if let voice = c.voice { return MidiControl.from(voice: voice, beat: beat) }
            return MidiControl.from(status: c.status, data1: c.data1, data2: c.data2, beat: beat)
        }
            .sorted { $0.beat < $1.beat }
    }

    private func capturedNotes(_ take: FlashbackCapture.MIDITake, from contentStart: Double) -> [MidiNote] {
        take.notes.map { n in
            var note = MidiNote(pitch: n.pitch, startBeats: n.start - contentStart, lengthBeats: n.length, velocity: n.velocity)
            if n.channel != 0 { note.channel = n.channel + 1 }
            note.setRecordedVoice(on: n.on, off: n.off)
            return note
        }
    }

    /// One track's captured MIDI, ready to add: its regions and the automation moves made with it.
    struct CapturedMIDI {
        var trackID: UUID
        var regions: [Region]
        var noteCount: Int
        var cycleTakes: Int
        var hiddenEarlier: Bool
        var automation: [AutomationTarget: [(beat: Double, value: Double)]]
    }

    /// The notes become a new region (whole bars) for `trackID`, or with several cycle passes a
    /// MIDI take folder (one take per pass). nil when there is nothing to add.
    private func capturedMIDI(trackID: UUID, capture: FlashbackCapture.MIDICapture, cycle: FlashbackCapture.CycleSpan?,
                              automation: [AutomationTarget: [(beat: Double, value: Double)]]) -> CapturedMIDI? {
        guard let track = project.track(trackID), !capture.takes.isEmpty else { return nil }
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
        return CapturedMIDI(trackID: trackID, regions: regions, noteCount: capture.noteCount, cycleTakes: capture.takes.count,
                            hiddenEarlier: capture.visibleFrom != nil, automation: automation)
    }

    /// Every selected track's captured MIDI (and the Adapt tempo) lands in one undo step.
    private func addCapturedMIDI(_ captures: [CapturedMIDI], newTempo: Double?) -> Bool {
        guard !captures.isEmpty else { return false }
        let bar = beatsPerBar
        let tempoValue = newTempo.map { (min(max($0, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10 }
        edit("Capture Recording") { p in
            if let t = tempoValue { p.tempo = t }
            for c in captures {
                p.update(c.trackID) { t in
                    t.regions.append(contentsOf: c.regions)
                    // Mixer and plug-in moves made with the notes: written as automation (READ so they play).
                    for (target, points) in c.automation where !points.isEmpty {
                        if let i = t.automation.firstIndex(where: { $0.target == target }) {
                            for pt in points { t.automation[i].write(beat: max(0, pt.beat), value: pt.value) }
                        } else {
                            var lane = AutomationLane(target: target)
                            for pt in points { lane.write(beat: max(0, pt.beat), value: pt.value) }
                            t.automation.append(lane)
                        }
                    }
                    if !c.automation.isEmpty && t.automationMode == .off { t.automationMode = .read }
                }
            }
        }
        // The focused track's newest region stays picked (else the last track's).
        let lead = captures.first { $0.trackID == selectedChannelID } ?? captures[captures.count - 1]
        selectedRegionID = lead.regions.last?.id
        growSong(to: captures.flatMap(\.regions).map(\.endBeats).max() ?? 0)
        var extras = ""
        if let t = tempoValue { extras += " — TEMPO " + Self.tempoText(t) }
        let pointCount: Int = captures.reduce(0) { sum, c in sum + c.automation.values.reduce(0) { $0 + $1.count } }
        if pointCount > 0 { extras += " + \(pointCount) AUTOMATION POINTS" }
        guard captures.count == 1, let c = captures.first, let name = project.track(c.trackID)?.name else {
            let notes = captures.reduce(0) { $0 + $1.noteCount }
            flash("CAPTURED \(notes) NOTE\(notes == 1 ? "" : "S") ON \(captures.count) TRACKS" + extras)
            return true
        }
        let notes = c.noteCount
        let at = "\(name) BAR \(Int((c.regions.first?.startBeats ?? 0) / bar) + 1)"
        if c.cycleTakes >= 2 {
            let shape = c.regions.count == 1 ? "TAKE FOLDER" : "\(c.regions.count) REGIONS"
            flash("CAPTURED \(c.cycleTakes) CYCLE TAKES (\(notes) NOTE\(notes == 1 ? "" : "S")) → \(at) — \(shape)" + extras)
        } else {
            flash("CAPTURED \(notes) NOTE\(notes == 1 ? "" : "S") → \(at)" + (c.hiddenEarlier ? " — EARLIER NOTES BEFORE THE LEFT EDGE" : "") + extras)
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
    /// minute, only where there was signal) become clips on the selected audio tracks, placed where
    /// they were heard: one region per play, a take folder when a play ran several cycle passes.
    /// The files are written off the main thread and the regions added when they are done. False
    /// when there is nothing to capture.
    private func captureAudio(tracks targets: [UUID], sampleRate: Double, adaptTempo: Bool = false) -> Bool {
        guard engine.inputEnabled, !targets.isEmpty else { return false }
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
        // Everything looked at is taken (silence is never stored).
        ring.capturedThrough = max(ring.capturedThrough, passes.map(\.to).max() ?? 0)
        guard !plays.isEmpty else { return false }
        writeCapturedAudio(plays, sampleRate: sampleRate, tracks: targets, adaptTempo: adaptTempo)
        return true
    }

    private func writeCapturedAudio(_ plays: [[CapturedAudioPiece]], sampleRate: Double, tracks: [UUID], adaptTempo: Bool) {
        let app = AppSettings.shared
        let depth = app.recordingBitDepth.available(for: app.recordingFileType) ? app.recordingBitDepth : .b24
        let ext = app.recordingFileType.fileExtension
        let folder = store.audioFolder
        let oldTempo = project.tempo, beatsPerBar = project.timeSignature.beatsPerBar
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
            // Smart Tempo › Adapt (the first capture in an empty project): the tempo of the longest piece.
            var found: Double?
            if adaptTempo, let longest = plays.flatMap({ $0 }).max(by: { $0.left.count < $1.left.count }) {
                let mono = zip(longest.left, longest.right).map { 0.5 * ($0 + $1) }
                if let t = AudioAnalysis.tempo(mono, sampleRate: sampleRate), t.confidence > 0.05 {
                    found = AudioAnalysis.loopCorrected(t.bpm, seconds: Double(mono.count) / sampleRate, beatsPerBar: beatsPerBar)
                }
            }
            let newTempo = found.flatMap { abs($0 - oldTempo) >= 0.5 ? $0 : nil }
            DispatchQueue.main.async {
                guard let self else { return }
                guard !written.isEmpty else { self.flash("CAPTURE FAILED — COULD NOT WRITE THE AUDIO FILE"); return }
                self.addCapturedAudio(written, sampleRate: sampleRate, tracks: tracks, oldTempo: oldTempo, newTempo: newTempo)
            }
        }
    }

    /// Main thread: the written files become clips, and each play a region (or a take folder of
    /// its cycle passes, the newest playing) on every target track. One undo step.
    private func addCapturedAudio(_ plays: [[(id: UUID, url: URL, frames: Int64, startBeat: Double)]], sampleRate: Double, tracks: [UUID],
                                  oldTempo: Double, newTempo: Double?) {
        let live = tracks.filter { project.track($0)?.kind == .audio }
        guard !live.isEmpty else {
            for p in plays { for f in p { try? FileManager.default.removeItem(at: f.url) } }
            return
        }
        // Adapt: every piece keeps its moment in seconds at the new tempo.
        let tempoValue = newTempo.map { (min(max($0, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10 }
        let tempo = tempoValue ?? project.tempo
        let factor = tempo / max(oldTempo, 1)
        var clips: [AudioClip] = []
        var regions: [Region] = []
        var folders = 0, takes = 0
        for play in plays {
            var parts: [Region] = []
            for f in play {
                let clip = AudioClip(id: f.id, name: "CAPTURE \(project.audioClips.count + clips.count + 1)", fileName: f.url.lastPathComponent,
                                     sampleRate: sampleRate, frames: f.frames, channels: 2, stemOrigin: .recorded)
                clips.append(clip)
                let length = max(Region.minimumLengthBeats, clip.lengthBeats(tempo: tempo))
                parts.append(Region(kind: .audio, name: clip.name, startBeats: f.startBeat * factor, lengthBeats: length, audioClipID: clip.id))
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
            if let t = tempoValue { p.tempo = t }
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
        if let t = tempoValue { showReadout(nil, "Tempo", Self.tempoText(t)) }
        if folders > 0 {
            flash("AUDIO CAPTURED → BAR \(bar) — TAKE FOLDER: \(takes) CYCLE TAKES" + (made.count > 1 ? ", \(made.count) REGIONS" : ""))
        } else {
            flash(made.count == 1 ? "\(newClips[0].name) CAPTURED → BAR \(bar)" : "\(made.count) AUDIO REGIONS CAPTURED (ONE PER PLAY)")
        }
    }
}
