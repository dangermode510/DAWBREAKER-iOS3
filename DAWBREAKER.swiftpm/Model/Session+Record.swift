// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: live notes, recording (standard takes) and the MIDI input target

extension Session {
    // MARK: Live notes

    /// MIDI from keyboards goes to the armed track if there is one, else the selected track.
    func pushMIDITarget(reapply: Bool = true) {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        let target = (takeInProgress && recordArmed ? midiTakeTrackID : nil) ?? armed ?? selectedChannelID
        let wasMIDI = engine.liveMIDITarget.flatMap { project.track($0) }.map { $0.kind == .midi } ?? false
        let isMIDI = target.flatMap { project.track($0) }.map { $0.kind == .midi } ?? false
        if engine.liveMIDITarget != target { nitrousPerformance.releaseAll(session: self) }
        let changed = engine.setLiveMIDITarget(target)
        engine.post(.midiTarget(target))
        // Articulation remote keys follow the track the MIDI goes to (Per Track settings).
        engine.midiInput.setArticulationRemote(AppSettings.shared.remote(for: target.flatMap { project.track($0) }))
        refreshMIDIControlRouter()
        // The graph only depends on the keyboard's track with Low Latency Mode on; otherwise a
        // track switch rebuilds nothing, so the sound never jumps when another track is picked.
        if changed && reapply && engine.lowLatencyMode && (wasMIDI || isMIDI) {
            engine.apply(project)
            syncInputMonitoring()
        }
    }

    /// A note from the typing keyboard or the Play Surface: into the MIDI input ring, so it
    /// reaches the target track exactly like a MIDI keyboard (Scale Lock, recording, MIDI FX).
    func liveNoteOn(_ pitch: Int, velocity: Int = 100) {
        engine.midiInput.push(status: 0x90, data1: UInt8(max(0, min(127, pitch))), data2: UInt8(max(1, min(127, velocity))))
    }

    func liveNoteOff(_ pitch: Int) {
        engine.midiInput.push(status: 0x80, data1: UInt8(max(0, min(127, pitch))), data2: 0)
    }

    /// Chord strips are already voiced; preserve all their notes as a single input batch.
    @discardableResult
    func liveChordOn(_ pitches: [Int], velocity: Int) -> Bool {
        engine.midiInput.pushChord(pitches, velocity: velocity, on: true)
    }

    func liveChordOff(_ pitches: [Int]) {
        if !engine.midiInput.pushChord(pitches, velocity: 0, on: false) {
            // Under queue pressure, fall back to the ordinary release path.
            for pitch in pitches {
                engine.midiInput.push(status: 0x80, data1: UInt8(clamping: pitch), data2: 0,
                                      port: MIDIPortIDs.chordSurface)
            }
        }
    }

    /// Live controllers share the MIDI input path with hardware controllers and recorded notes.
    func setPlaySurfacePitch(_ value: Int) {
        let v = min(16383, max(0, value))
        guard playSurfaceExpression.pitch != v else { return }
        playSurfaceExpression.pitch = v
        engine.midiInput.push(status: 0xE0, data1: UInt8(v & 127), data2: UInt8((v >> 7) & 127))
    }

    func setPlaySurfaceModulation(_ value: Int) {
        let v = min(127, max(0, value))
        guard playSurfaceExpression.modulation != v else { return }
        playSurfaceExpression.modulation = v
        engine.midiInput.push(status: 0xB0, data1: 1, data2: UInt8(v))
    }

    func resetPlaySurfaceExpression() {
        setPlaySurfacePitch(8192)
        setPlaySurfaceModulation(0)
    }

    func prunePlayers() {
        engine.prunePlayers(keeping: Set(project.tracks.filter { $0.kind == .midi }.map(\.id)))
    }

    /// True while letter keys are piano keys: only while the Caps Lock light is on, never because
    /// a Play Surface is open. Notes go to the selected track; turning Caps Lock off gives every
    /// letter shortcut back straight away.
    var typingOwnsKeys: Bool { editorTypingOn }

    /// A TYPING key on screen was pressed: it only shows the state, Caps Lock is the switch.
    func typingKeyHint() {
        flash(editorTypingOn ? "TYPING KEYBOARD ON — CAPS LOCK TURNS IT OFF" : "PRESS CAPS LOCK FOR THE TYPING KEYBOARD")
    }

    func rebuildLives() {
        // Immersive: which channels are placed in the room (one routing pass for them all).
        let feeds = project.immersive.enabled ? project.immersiveMasterFeeds() : []
        let placed = Set((project.tracks + project.buses).enumerated().filter { $0.offset < feeds.count && feeds[$0.offset] }.map(\.element.id))
        let implicit = project.implicitlyMutedChannels()
        for c in project.allChannels {
            live(c.id).update(from: c)
            let silenced = implicit.contains(c.id)
            if live(c.id).implicitMute != silenced { live(c.id).implicitMute = silenced }
            let isPlaced = placed.contains(c.id)
            if live(c.id).immersivePlaced != isPlaced { live(c.id).immersivePlaced = isPlaced }
            for s in c.rack.loaded {
                guard let d = s.descriptor else { continue }
                for p in d.parameters {
                    live(instance: s.instanceID, parameter: p.id).value = s.parameters.value(for: p)
                }
                live(instance: s.instanceID, parameter: ParameterLive.dryWetID).value = s.dryWet
            }
            for spec in DeskModule.descriptor.parameters where parameterLives[ParameterKey(instance: c.id, parameter: spec.id)] != nil {
                live(instance: c.id, parameter: spec.id).value = c.console[spec.id] ?? spec.defaultValue
            }
            if let l = parameterLives[ParameterKey(instance: c.id, parameter: ChannelConsole.offID)] {
                let v = c.console[ChannelConsole.offID] ?? 0
                if l.value != v { l.value = v }
            }
            for m in c.midiRack.loaded {
                guard let d = m.midiDescriptor else { continue }
                for p in d.parameters { live(instance: m.instanceID, parameter: p.id).value = m.parameters.value(for: p) }
            }
        }
        // Stock and AUv3 controls showing on cards and generic windows follow an undo or a load.
        refreshControlLives(nil)
    }

    // MARK: Record (the Record button starts a take)

    /// Any track armed (MIDI via R, or an audio track).
    var isArmed: Bool { recordArmed || project.tracks.contains { $0.recordArmed } }

    /// R: arm / disarm recording on the selected MIDI track. Notes are captured while the
    /// transport plays; audio-track recording arrives in Milestone 4.
    func toggleRecord() {
        if waitsForExport("RECORDING") { return }
        liveLAN?.endForUnsupportedRuntime("Recording")
        guard let id = selectedChannelID, let t = project.track(id) else { flash("SELECT A TRACK TO RECORD"); return }
        guard t.kind == .midi || t.kind == .audio else { flash("SELECT A MIDI OR AUDIO TRACK"); return }
        // A frozen track plays its render: it can't take a recording until it is unfrozen.
        if t.frozenClipID != nil && !(t.kind == .audio ? t.recordArmed : recordArmed) {
            flash(FreezeLock.message(track: t.name, part: .arm)); return
        }
        // A track switched off (its power light) runs nothing, so it can't take a recording.
        if project.trackIsOff(id) && !(t.kind == .audio ? t.recordArmed : recordArmed) {
            flash("TURN \(t.name) ON TO RECORD"); return
        }
        if t.kind == .audio {
            // Audio: arm the track (asks for the microphone the first time), monitor through its rack.
            let arming = !t.recordArmed
            if arming && !engine.inputEnabled {
                engine.enableInput { [weak self] ok in
                    guard let self else { return }
                    if ok { self.setArm(id, true); self.startRecordLoop(); self.flash("\(t.name): RECORD ARMED — INPUT LIVE") }
                    else { self.flash("MICROPHONE ACCESS DENIED — ALLOW IT IN SETTINGS") }
                }
                return
            }
            setArm(id, arming)
            if arming { startRecordLoop() } else { stopRecordLoopIfIdle() }
            flash(arming ? "\(t.name): ARMED — INPUT LIVE, PRESS RECORD" : "\(t.name): RECORD OFF")
            return
        }
        recordArmed.toggle()
        if recordArmed {
            recordRegionID = nil
            takeRegionIDs.removeAll()
            takeUndoMarked = false
            openRecordNotes.removeAll()
            // Notes left in this track's ring from before (a track taking another track's MIDI
            // through Internal MIDI In hears it whenever a take runs) are not this take's.
            engine.recordRing(for: id)?.drain { _ in }
            startRecordLoop()
        } else {
            drainRecording()
            closeOpenRecordNotes(atBeat: nil)
            stopRecordLoopIfIdle()
            selectTakeRegions()
        }
        flash(recordArmed ? "\(t.name): ARMED — PRESS RECORD" : "\(t.name): RECORD OFF")
    }

    /// Arming only prepares a track (input live, monitoring through its rack); the Record
    /// button starts the take.
    private func setArm(_ trackID: UUID, _ on: Bool) {
        // A group linking ARM arms (or disarms) its other tracks too (⌥: alone).
        let ids = [trackID] + groupPeers(trackID, .arm).filter { peerID in
            project.tracks.contains { $0.id == peerID }
        }
        edit(on ? "Arm" : "Disarm") { p in for id in ids { p.update(id) { $0.recordArmed = on } } }
    }

    /// After a swipe across audio tracks' R keys: inputs go live for what it armed (asking for
    /// the microphone the first time; refused, the swipe's arms are taken back), or the record
    /// loop stops once nothing is left armed.
    func armSwipeEnded(turnOn: Bool, tracks: [UUID]) {
        guard turnOn else { stopRecordLoopIfIdle(); flash("RECORD OFF"); return }
        let armed = project.tracks.filter { tracks.contains($0.id) && $0.recordArmed }
        guard !armed.isEmpty else { return }
        let message = armed.count == 1 ? "\(armed[0].name): ARMED — INPUT LIVE, PRESS RECORD"
                                       : "\(armed.count) TRACKS ARMED — INPUT LIVE, PRESS RECORD"
        if engine.inputEnabled { startRecordLoop(); flash(message); return }
        engine.enableInput { [weak self] ok in
            guard let self else { return }
            if ok { self.startRecordLoop(); self.flash(message); return }
            let ids = armed.map(\.id)
            self.edit("Disarm") { p in for id in ids { p.update(id) { $0.recordArmed = false } } }
            self.flash("MICROPHONE ACCESS DENIED — ALLOW IT IN SETTINGS")
        }
    }

    private func startRecordLoop() {
        guard recordTimer == nil else { return }
        recordTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.drainRecording()
            self?.drainAudioRecording()
            self?.refreshLiveTake()
        }
    }

    func stopRecordLoopIfIdle() {
        let anyArmed = project.tracks.contains { $0.recordArmed && $0.kind == .audio }
        guard !recordArmed && !anyArmed else { return }
        drainAudioRecording()
        finishAudioTake()
        recordTimer?.invalidate(); recordTimer = nil
        engine.setRecording(false)
        refreshLiveTake()
    }

    /// Record loop tick: what the growing clip draws (Model/LiveTake.swift). MIDI: the track the
    /// take records onto, its first bar and the keys held down; audio: redraw if more came in.
    func refreshLiveTake() {
        let tr = project.transport
        let midiTrack = takeInProgress && recordArmed ? midiTakeTrackID : nil
        let start = midiTrack == nil ? 0 : LiveMidiTake.bandStart(punch: tr.punchEnabled, punchIn: tr.punchInBeats, cycling: tr.loopEnabled,
                                                                  cycleStart: tr.loopStartBeats, takeStart: takeStartBeat, beatsPerBar: beatsPerBar)
        liveTake.setMIDI(track: midiTrack, start: start, held: midiTrack == nil ? [] : openRecordNotes.values.map { LiveHeldNote(pitch: $0.pitch, startBeat: $0.beat, velocity: $0.velocity) }.sorted { $0.pitch < $1.pitch })
        liveTake.tick()
    }

    /// Record button / R key. Starts a take on the selected track: from the start of the cycle
    /// when Cycle is on, else from the start of the selected clip on that track, else from the
    /// playhead; the count-in's clicks first when COUNT IN is lit (nothing is kept from the
    /// count-in). Pressing it again (or Stop / Space) ends the take.
    func recordButton() {
        liveLAN?.endForUnsupportedRuntime("Recording")
        learnTouched(.command(.record))
        if takeInProgress { stop(); return }
        if let id = selectedChannelID, let mainID = project.sequencerMainID(for: id) {
            recordSequencerPatterns(mainID: mainID)
            return
        }
        guard let id = selectedChannelID, let t = project.track(id), t.kind == .midi || t.kind == .audio else {
            flash("SELECT A MIDI OR AUDIO TRACK TO RECORD"); return
        }
        if t.kind == .audio && !t.recordArmed {
            if !engine.inputEnabled {
                engine.enableInput { [weak self] ok in
                    guard let self else { return }
                    guard ok else { self.flash("MICROPHONE ACCESS DENIED — ALLOW IT IN SETTINGS"); return }
                    self.setArm(id, true)
                    self.beginTake(on: id)
                }
                return
            }
            setArm(id, true)
        }
        if t.kind == .midi {
            recordArmed = true
            recordRegionID = nil
            openRecordNotes.removeAll()
            // Notes left in this track's ring from before (a track taking another track's MIDI
            // through Internal MIDI In hears it whenever a take runs) are not this take's.
            engine.recordRing(for: id)?.drain { _ in }
        }
        beginTake(on: id)
    }

    private func beginTake(on id: UUID) {
        let start: Double
        let tr = project.transport
        if tr.punchEnabled {
            // Label Punch: play from the cycle start (Cycle on) or from the punch ruler's run-up
            // before punch in; only what lands between the punch locators is written
            // (Model/PunchRecording.swift).
            start = PunchRange.takeStart(cycleOn: tr.loopEnabled, cycleStart: tr.loopStartBeats, playhead: max(0, engine.publishedTransport.positionBeats),
                                         punchIn: tr.punchInBeats, beatsPerBar: beatsPerBar, runUpBars: tr.punchRunUpBars)
        } else if tr.loopEnabled {
            start = tr.loopStartBeats
        } else if let rid = selectedRegionID, let r = project.track(id)?.regions.first(where: { $0.id == rid }) {
            start = r.startBeats
        } else {
            start = max(0, engine.publishedTransport.positionBeats)
        }
        takeStartBeat = start
        midiTakeTrackID = project.track(id)?.kind == .midi ? id : nil
        lastRecordedBeat = -Double.infinity
        midiCycleRecordPass = MIDICycleRecordPass()
        passNoteIDs.removeAll()
        passControlLast.removeAll()
        punchTakeRegions.removeAll()
        takeRegionIDs.removeAll()
        takeUndoMarked = false
        takeCycles = tr.loopEnabled && tr.loopEndBeats > tr.loopStartBeats
        startRecordLoop()
        // Count-in (Settings › Project › Recording): a full, evenly timed count (1 bar in 4/4 =
        // 1-2-3-4) that ends exactly on the take's first frame, wherever the playhead sits (may
        // run before bar 1). One engine message sets the take start, the count, record and play
        // in the same block, so nothing can land between them and clip the first click.
        let countBeats = Int(countIn.lengthBeats(beatsPerBar: project.timeSignature.beatsPerBar))
        engine.ensureRunning()
        // A take may start before a monitoring or route notification refreshes the device's
        // reported buffer. Capture the current output-only MIDI offset for this take.
        let recordingSettings = AppSettings.shared
        engine.refreshRecordLatency(offsetMilliseconds: recordingSettings.recordingOffsetMilliseconds,
                                    compensate: recordingSettings.compensateRecordingLatency)
        engine.post(.startTake(beats: start, countInBeats: countBeats))
        takeInProgress = true
        pushMIDITarget()
        play()
        if tr.punchEnabled {
            if !PunchRange.reachable(cycleOn: tr.loopEnabled, cycleStart: tr.loopStartBeats, cycleEnd: tr.loopEndBeats,
                                     punchIn: tr.punchInBeats, punchOut: tr.punchOutBeats) {
                flash("PUNCH IS OUTSIDE THE CYCLE — NOTHING WILL RECORD")
            } else {
                flash((countInOn ? "COUNT IN \(countIn.label.uppercased())… " : "") + "RUN-UP FROM BAR \(Int(start / beatsPerBar) + 1), RECORDING \(punchLabel)" + (tr.loopEnabled ? " EACH LAP" : ""))
            }
            return
        }
        let laps = takeCycles && project.track(id)?.kind == .audio ? " — CYCLE \(Int(tr.loopStartBeats / beatsPerBar) + 1)–\(Int(tr.loopEndBeats / beatsPerBar) + 1), EACH LAP A TAKE" : ""
        flash((countInOn ? "COUNT IN \(countIn.label.uppercased())… RECORDING FROM BAR \(Int(start / beatsPerBar) + 1)" : "RECORDING FROM BAR \(Int(start / beatsPerBar) + 1)") + laps)
    }

    /// Stop ends the take: MIDI notes still held are closed, the audio take is written as a clip.
    func finishTake() {
        takeInProgress = false
        drainRecording()
        closeOpenRecordNotes(atBeat: nil)
        recordArmed = false
        midiTakeTrackID = nil
        pushMIDITarget()
        refreshLiveTake()
        engine.setRecording(false)
        // The audio take closes on the record loop's next tick (it sees recording stop).
        drainAudioRecording()
        stopRecordLoopIfIdle()
        // The clips the take wrote come up selected (an audio take still closing adds its own
        // when it does, below).
        selectTakeRegions()
    }

    // MARK: Recorded notes and audio takes

    /// Main thread, 30 Hz: input recorded by the engine goes to a WAV in Documents/Audio.
    /// The take becomes a clip and a region on every armed audio track when it ends.
    private func drainAudioRecording() {
        let t = engine.publishedTransport
        let ring = engine.recordRing
        // A pass ended and the next began between two ticks (Label Punch over a cycle): the old
        // take gets the ring's frames up to where the new pass starts, then closes.
        if let w = audioTake, w.pass != t.recordPass {
            let due = PunchPasses.framesToDrain(writerPass: w.pass, publishedPass: t.recordPass, passStartTotal: t.recordPassStartTotal,
                                                pushedTotal: t.recordPushedTotal, drained: ring.drainedTotal).frames
            ring.drain(chunk: 8192, limit: due) { l, r, n in w.append(l, r, count: n); liveTake.wave.append(l, r, count: n) }
            finishAudioTake()
        }
        if t.recordingAudio && audioTake == nil {
            // Settings › App › Recording › File Type and Bit Depth. One file per Input the armed
            // audio tracks record (Model/AudioTrackInput.swift): Input 1-2 stereo, 1 or 2 mono.
            let app = AppSettings.shared
            let depth = app.recordingBitDepth.available(for: app.recordingFileType) ? app.recordingBitDepth : .b24
            var inputs = Set(project.tracks.filter { $0.kind == .audio && $0.recordArmed }.map(\.audioInput))
            if inputs.isEmpty { inputs = [.stereo] }
            audioTake = TakeWriters(inputs: inputs) { side in
                let url = store.audioFolder.appendingPathComponent("\(UUID().uuidString).\(app.recordingFileType.fileExtension)")
                return RecordingWriter(url: url, sampleRate: t.sampleRate, startFrame: t.recordStartFrames, channels: side == .stereo ? 2 : 1,
                                       bitDepth: depth.rawValue, isFloat: depth.isFloat)
            }
            audioTake?.pass = t.recordPass
            // The clip grows on the armed tracks from here, drawn as the take comes in.
            if let take = audioTake {
                liveTake.beginAudio(startFrame: take.any.startFrame, sampleRate: take.any.sampleRate,
                                    tracks: Set(project.tracks.filter { $0.kind == .audio && $0.recordArmed }.map(\.id)))
            }
            // Anything older than this pass (a pass already closed) is not part of the new take.
            ring.discard(upTo: t.recordPassStartTotal)
        }
        if let w = audioTake {
            // Only up to what the published state covers: frames written after it may already
            // belong to the next pass.
            let due = PunchPasses.framesToDrain(writerPass: w.pass, publishedPass: t.recordPass, passStartTotal: t.recordPassStartTotal,
                                                pushedTotal: t.recordPushedTotal, drained: ring.drainedTotal).frames
            ring.drain(chunk: 8192, limit: due) { l, r, n in w.append(l, r, count: n); liveTake.wave.append(l, r, count: n) }
            if !t.recordingAudio { finishAudioTake() }
        }
    }

    private func finishAudioTake() {
        guard let take = audioTake else { return }
        audioTake = nil
        take.finish()
        // The finished clip takes the growing one's place (the edit below draws it).
        defer { liveTake.endAudio() }
        let w = take.any
        guard w.framesWritten > Int64(w.sampleRate * 0.05) else {
            for f in take.files.values { try? FileManager.default.removeItem(at: f.url) }
            return
        }
        // Every file of the take is a clip with the same name (TAKE n): Input 1-2, Input 1, Input 2.
        let takeNumber = project.audioClips.count + 1
        var clips: [InputChannels: AudioClip] = [:]
        for (side, f) in take.files {
            let clipID = UUID(uuidString: f.url.deletingPathExtension().lastPathComponent) ?? UUID()
            clips[side] = AudioClip(id: clipID, name: "TAKE \(takeNumber)", fileName: f.url.lastPathComponent,
                                    sampleRate: f.sampleRate, frames: f.framesWritten, channels: f.channels, stemOrigin: .recorded)
        }
        let used = Set(project.tracks.filter { $0.kind == .audio && $0.recordArmed }.map { take.file(for: $0.audioInput).url })
        for f in take.files.values where !used.contains(f.url) {
            try? FileManager.default.removeItem(at: f.url)
            clips = clips.filter { $0.value.fileName != f.url.lastPathComponent }
        }
        guard let clip = clips[.stereo] ?? clips.values.first else { return }
        let startBeat = Double(w.startFrame) / w.sampleRate * project.tempo / 60
        let length = clip.lengthBeats(tempo: project.tempo)
        // Cycle takes (with or without Label Punch): each pass after the first is packed with the
        // first pass's region into a take folder (newest take plays), like the cycle takes.
        // A plain take with Cycle off is one pass, so it never packs.
        let punching = project.transport.punchEnabled || takeCycles
        var folded = 0
        var made: [UUID: UUID] = [:]
        let earlier = punchTakeRegions
        edit("Record \(clip.name)") { p in
            p.audioClips.append(contentsOf: clips.values.sorted { $0.channels > $1.channels })
            for i in p.tracks.indices where p.tracks[i].kind == .audio && p.tracks[i].recordArmed {
                let file = take.file(for: p.tracks[i].audioInput).url.lastPathComponent
                let clipID = clips.values.first { $0.fileName == file }?.id ?? clip.id
                let region = Region(kind: .audio, name: clip.name, startBeats: startBeat, lengthBeats: max(Region.minimumLengthBeats, length), audioClipID: clipID)
                let trackID = p.tracks[i].id
                if punching, let prevID = earlier[trackID], let k = p.tracks[i].regions.firstIndex(where: { $0.id == prevID }) {
                    var folder = Region.takeFolder(packing: [p.tracks[i].regions[k], region])
                    folder.id = prevID
                    p.tracks[i].regions[k] = folder
                    folded = max(folded, folder.takes.count)
                    made[trackID] = prevID
                } else {
                    p.tracks[i].regions.append(region)
                    made[trackID] = region.id
                }
            }
        }
        if punching { punchTakeRegions.merge(made) { _, new in new } }
        for t in project.tracks { if let id = made[t.id] { TakeSelection.noting(id, in: &takeRegionIDs) } }   // track order
        if !takeInProgress { selectTakeRegions() }
        growSong(to: startBeat + length)
        flash(folded >= 2 ? "\(clip.name) RECORDED — TAKE FOLDER: \(folded) TAKES" : "\(clip.name) RECORDED")
    }

    /// Main thread, 30 Hz while armed: the player's recorded events become notes in a region on
    /// the armed track (made at the bar the first note lands in, grown as notes run past it).
    private func drainRecording() {
        guard let id = midiTakeTrackID ?? selectedChannelID, let ring = engine.recordRing(for: id) else { return }
        var changed = false
        let punch = project.transport.punchEnabled, punchOut = project.transport.punchOutBeats
        let grid = inputQuantizeGrid
        ring.drain { item in
            if let lap = item.cycleLap, let previous = midiCycleRecordPass.observe(lap) {
                // A boundary item normally reaches us in a quiet block before
                // any new-pass note. Every ordinary event also carries the lap
                // so a lost boundary item cannot make the previous chord short.
                // Model locators can be fractional frames. Don't accidentally
                // grow the clip to another bar from half-sample render rounding.
                let boundary = item.cycleBoundary ? min(item.beat, project.transport.loopEndBeats) : project.transport.loopEndBeats
                for open in openRecordNotes.values {
                    let start = InputQuantize.start(open.beat, grid: grid)
                    let bounds = open.completedBounds(quantizedStart: start, rawEnd: boundary,
                                                       cycleEnd: boundary, forcedBoundary: true)
                    writeRecordedNote(trackID: id, pitch: open.pitch, start: bounds.start, end: bounds.end,
                                      velocity: open.velocity, channel: open.channel, on: open.voice,
                                      off: open.voice?.noteOff(), cycleLap: previous)
                    changed = true
                }
                openRecordNotes.removeAll()
            }
            if item.cycleBoundary { return }
            let key = item.noteKey
            switch item.status & 0xF0 {
            case 0x90 where item.data2 > 0:
                openRecordNotes[key] = MIDIRecordOpen(pitch: Int(item.data1), beat: item.beat,
                                                      velocity: Int(item.data2), channel: item.status & 15, voice: item.voice)
            case 0x80, 0x90:
                guard let open = openRecordNotes.removeValue(forKey: key) else { return }
                let start = InputQuantize.start(open.beat, grid: grid)
                let cycleEnd = item.cycleLap != nil ? project.transport.loopEndBeats : nil
                let bounds = open.completedBounds(quantizedStart: start, rawEnd: item.beat, cycleEnd: cycleEnd)
                var end = bounds.end
                if punch { end = PunchRange.clippedEnd(start: bounds.start, end: end, punchOut: punchOut, minimumLength: MidiNote.minimumLengthBeats) }
                writeRecordedNote(trackID: id, pitch: open.pitch, start: bounds.start, end: end, velocity: open.velocity,
                                  channel: open.channel, on: open.voice, off: item.voice, cycleLap: item.cycleLap)
                changed = true
            default:
                let c = item.voice.flatMap { MidiControl.from(voice: $0, beat: item.beat) }
                    ?? MidiControl.from(status: item.status, data1: item.data1, data2: item.data2, beat: item.beat)
                guard let c else { return }
                writeRecordedControl(trackID: id, c, cycleLap: item.cycleLap)
                changed = true
            }
        }
        if changed { structureVersion += 1; engine.apply(project) }
    }

    /// Input Quantize's grid for this take: the main snap's length when the setting is on and the
    /// snap is a fixed value, else nil (notes keep their played timing).
    private var inputQuantizeGrid: Double? {
        AppSettings.shared.inputQuantize ? arrangeSnap.inputQuantizeBeats(beatsPerBar: beatsPerBar) : nil
    }

    private func closeOpenRecordNotes(atBeat: Double?) {
        guard let id = midiTakeTrackID ?? selectedChannelID, !openRecordNotes.isEmpty else { return }
        let tr = project.transport
        let grid = inputQuantizeGrid
        for open in openRecordNotes.values {
            let quantized = InputQuantize.start(open.beat, grid: grid)
            var start = quantized, end = quantized + 1
            if tr.loopEnabled, !tr.punchEnabled, let lap = midiCycleRecordPass.captureLap {
                // Stop can land before the next MIDI callback or record-loop
                // tick. Close against the heard playhead, never a wrapped
                // earlier beat or an invented extra bar.
                let heard = engine.publishedTransport.alignedForDisplay()
                let passedBoundary = heard.lap != lap
                let release = passedBoundary ? tr.loopEndBeats : max(open.beat, atBeat ?? heard.positionBeats)
                let bounds = open.completedBounds(quantizedStart: quantized, rawEnd: release,
                                                   cycleEnd: tr.loopEndBeats, forcedBoundary: passedBoundary)
                start = bounds.start; end = bounds.end
            }
            if tr.punchEnabled { end = PunchRange.clippedEnd(start: start, end: end, punchOut: tr.punchOutBeats, minimumLength: MidiNote.minimumLengthBeats) }
            writeRecordedNote(trackID: id, pitch: open.pitch, start: start, end: end, velocity: open.velocity,
                              channel: open.channel, on: open.voice, off: open.voice?.noteOff(), cycleLap: midiCycleRecordPass.captureLap)
        }
        openRecordNotes.removeAll()
        structureVersion += 1; engine.apply(project)
    }

    private func beginMIDIWritePassIfNeeded(trackID: UUID, start: Double, mode: MIDIOverlapMode,
                                            cycling: Bool, cycleLap: UInt32?) {
        if midiCycleRecordPass.beginsWritePass(lap: cycleLap, start: start, lastStart: lastRecordedBeat, cycling: cycling) {
            passNoteIDs.removeAll()
            passControlLast.removeAll()
            if mode == .newRegion { recordRegionID = nil }
            // Create Take Folders: the region being recorded into gets a new, empty take that
            // plays from now on (the earlier passes stay in the folder).
            if mode == .takeFolder, let rid = recordRegionID {
                project.update(trackID) { t in
                    t.update(region: rid) { r in
                        r.appendMIDITake(MidiRegionTake(name: "Take \(r.midiTakes.isEmpty ? 2 : r.midiTakes.count + 1)"))
                    }
                }
            }
            lastRecordedBeat = start
        } else {
            lastRecordedBeat = max(lastRecordedBeat, start)
        }
    }

    private func writeRecordedNote(trackID: UUID, pitch: Int, start: Double, end: Double, velocity: Int,
                                   channel: UInt8 = 0, on: UMPVoice? = nil, off: UMPVoice? = nil, cycleLap: UInt32? = nil) {
        let cycling = project.transport.loopEnabled
        let mode = cycling ? AppSettings.shared.overlapCycleOn : AppSettings.shared.overlapCycleOff
        beginMIDIWritePassIfNeeded(trackID: trackID, start: start, mode: mode, cycling: cycling, cycleLap: cycleLap)
        guard let rid = takeRegion(trackID: trackID, start: start, mode: mode, cycling: cycling) else { return }
        // Read everything from `self` BEFORE the in-place update: touching `project` (beatsPerBar
        // reads it) inside its own mutation is a Swift exclusivity violation and aborts the app.
        let beatsPerBar = self.beatsPerBar
        // Label Punch: Replace clears from punch in (what the punch records over), not the cycle start.
        let replaceFrom = project.transport.punchEnabled ? project.transport.punchInBeats
                        : (project.transport.loopEnabled ? project.transport.loopStartBeats : takeStartBeat)
        let keep = passNoteIDs
        var note = MidiNote(pitch: pitch, startBeats: 0, lengthBeats: end - start, velocity: velocity)
        if channel != 0 { note.channel = channel + 1 }
        note.setRecordedVoice(on: on, off: off)
        passNoteIDs.insert(note.id)
        project.update(trackID) { t in
            t.update(region: rid) { r in
                // Replace: notes from before this pass that start inside what it has recorded over go.
                if mode == .replace {
                    let lo = replaceFrom - r.startBeats + r.offsetBeats, hi = end - r.startBeats + r.offsetBeats
                    r.notes.removeAll { !keep.contains($0.id) && $0.startBeats >= lo && $0.startBeats < hi }
                }
                var note = note
                note.startBeats = start - r.startBeats + r.offsetBeats
                r.notes.append(note)
                // Grow to whole bars so the take keeps going past the region's end.
                let needed = end - r.startBeats
                if needed > r.lengthBeats { r.lengthBeats = (needed / beatsPerBar).rounded(.up) * beatsPerBar }
                if r.looped { r.loopLengthBeats = r.lengthBeats }
            }
        }
        if let r = project.track(trackID)?.region(rid) { growSong(to: r.endBeats) }
    }

    /// The region a take writes into: the one being recorded into, else (Merge / Replace) the
    /// region under `start`, else a new one. New Region always starts its own.
    private func takeRegion(trackID: UUID, start: Double, mode: MIDIOverlapMode, cycling: Bool) -> UUID? {
        var regionID = recordRegionID
        let ownRegion = mode == .newRegion || mode == .takeFolder
        if regionID == nil, !ownRegion, let t = project.track(trackID) {
            regionID = t.regions.first { $0.kind == .midi && start >= $0.startBeats && start < $0.endBeats }?.id
        }
        if regionID == nil {
            let passStart = project.transport.punchEnabled ? project.transport.punchInBeats
                          : (cycling ? project.transport.loopStartBeats : takeStartBeat)
            let barStart = ownRegion ? floor(min(start, max(passStart, 0)) / beatsPerBar) * beatsPerBar
                                              : floor(start / beatsPerBar) * beatsPerBar
            let r = Region(kind: .midi, name: project.track(trackID)?.name ?? "MIDI", startBeats: barStart, lengthBeats: beatsPerBar)
            // The undo step holds the song from BEFORE the new clip, so Undo leaves no empty clip.
            history.push(project, label: "Record")
            takeUndoMarked = true
            project.update(trackID) { $0.regions.append(r) }
            regionID = r.id
        } else if !takeUndoMarked {
            // Merge / Replace into a clip already there: the take's first write is its undo step.
            history.push(project, label: "Record")
            takeUndoMarked = true
        }
        if let rid = regionID { recordRegionID = rid; TakeSelection.noting(rid, in: &takeRegionIDs) }
        return regionID
    }

    /// One recorded controller move (`c.beat` in song beats) into the take's region. Replace: the
    /// same controller's moves an earlier pass left since this pass's last move (or the pass
    /// start) go, so a re-recorded pedal isn't doubled with the old one.
    private func writeRecordedControl(trackID: UUID, _ c: MidiControl, cycleLap: UInt32? = nil) {
        let cycling = project.transport.loopEnabled
        let mode = cycling ? AppSettings.shared.overlapCycleOn : AppSettings.shared.overlapCycleOff
        // An actual new audible lap starts the same pass for controls and notes.
        // Legacy sources without explicit lap metadata retain their old path.
        if cycleLap != nil {
            beginMIDIWritePassIfNeeded(trackID: trackID, start: c.beat, mode: mode, cycling: cycling, cycleLap: cycleLap)
        } else if let last = passControlLast[c.addressKey], c.beat < last - 0.25 { passControlLast.removeAll() }
        guard let rid = takeRegion(trackID: trackID, start: c.beat, mode: mode, cycling: cycling) else { return }
        let beatsPerBar = self.beatsPerBar
        let replaceFrom = project.transport.punchEnabled ? project.transport.punchInBeats
                        : (project.transport.loopEnabled ? project.transport.loopStartBeats : takeStartBeat)
        let prior = passControlLast[c.addressKey]
        passControlLast[c.addressKey] = c.beat
        project.update(trackID) { t in
            t.update(region: rid) { r in
                var m = c
                m.beat = max(0, c.beat - r.startBeats + r.offsetBeats)
                if mode == .replace {
                    let from = (prior ?? replaceFrom) - r.startBeats + r.offsetBeats
                    r.controls = MidiControls.replacing(r.controls, addressKey: c.addressKey, from: prior == nil ? from : from + 1e-9, to: m.beat)
                }
                r.controls = MidiControls.inserted(m, into: r.controls)
                // A move on (or past) the region's end grows it to whole bars so it is played.
                let needed = c.beat - r.startBeats
                if needed >= r.lengthBeats { r.lengthBeats = (floor(needed / beatsPerBar) + 1) * beatsPerBar }
                if r.looped { r.loopLengthBeats = r.lengthBeats }
            }
        }
        if let r = project.track(trackID)?.region(rid) { growSong(to: r.endBeats) }
    }
}
