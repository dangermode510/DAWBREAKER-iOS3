// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: live notes, recording (Logic-style takes) and the MIDI input target

extension Session {
    // MARK: Live notes

    /// MIDI from keyboards goes to the armed track if there is one, else the selected track.
    func pushMIDITarget() {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        let target = armed ?? selectedChannelID
        engine.post(.midiTarget(target))
        // Articulation remote keys follow the track the MIDI goes to (Per Track settings).
        engine.midiInput.setArticulationRemote(AppSettings.shared.remote(for: target.flatMap { project.track($0) }))
    }

    /// A note from the typing keyboard or the Play Surface: into the MIDI input ring, so it
    /// reaches the target track exactly like a MIDI keyboard (Scale Lock, recording, MIDI FX).
    func liveNoteOn(_ pitch: Int, velocity: Int = 100) {
        engine.midiInput.push(status: 0x90, data1: UInt8(max(0, min(127, pitch))), data2: UInt8(max(1, min(127, velocity))))
    }

    func liveNoteOff(_ pitch: Int) {
        engine.midiInput.push(status: 0x80, data1: UInt8(max(0, min(127, pitch))), data2: 0)
    }

    func liveAllNotesOff() { engine.midiInput.push(status: 0xB0, data1: 123, data2: 0) }

    func prunePlayers() {
        engine.prunePlayers(keeping: Set(project.tracks.filter { $0.kind == .midi }.map(\.id)))
    }

    /// True while letter keys are piano keys: the Play Surface is open, or the editor's typing
    /// keyboard is on for a MIDI track. All plain-letter shortcuts stand aside then.
    /// Musical typing owns the letter keys while the Play Surface is open or TYPING is on
    /// (piano roll header, top bar or ⌘T). Notes go to the selected track; turning TYPING off gives every
    /// letter shortcut back straight away.
    var typingOwnsKeys: Bool { playSurfaceOpen || editorTypingOn }

    func rebuildLives() {
        for c in project.allChannels {
            live(c.id).update(from: c)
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
            for m in c.midiRack.loaded {
                guard let d = m.midiDescriptor else { continue }
                for p in d.parameters { live(instance: m.instanceID, parameter: p.id).value = m.parameters.value(for: p) }
            }
        }
    }

    // MARK: Record (Logic-style: the Record button starts a take)

    /// Any track armed (MIDI via R, or an audio track).
    var isArmed: Bool { recordArmed || project.tracks.contains { $0.recordArmed } }

    /// R: arm / disarm recording on the selected MIDI track. Notes are captured while the
    /// transport plays; audio-track recording arrives in Milestone 4.
    func toggleRecord() {
        guard let id = selectedChannelID, let t = project.track(id) else { flash("SELECT A TRACK TO RECORD"); return }
        guard t.kind == .midi || t.kind == .audio else { flash("SELECT A MIDI OR AUDIO TRACK"); return }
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
            openRecordNotes.removeAll()
            startRecordLoop()
        } else {
            drainRecording()
            closeOpenRecordNotes(atBeat: nil)
            stopRecordLoopIfIdle()
        }
        flash(recordArmed ? "\(t.name): ARMED — PRESS RECORD" : "\(t.name): RECORD OFF")
    }

    /// Arming only prepares a track (input live, monitoring through its rack); the Record
    /// button starts the take.
    private func setArm(_ trackID: UUID, _ on: Bool) {
        edit(on ? "Arm" : "Disarm") { $0.update(trackID) { $0.recordArmed = on } }
    }

    private func startRecordLoop() {
        guard recordTimer == nil else { return }
        recordTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.drainRecording()
            self?.drainAudioRecording()
        }
    }

    private func stopRecordLoopIfIdle() {
        let anyArmed = project.tracks.contains { $0.recordArmed && $0.kind == .audio }
        guard !recordArmed && !anyArmed else { return }
        drainAudioRecording()
        finishAudioTake()
        recordTimer?.invalidate(); recordTimer = nil
        engine.setRecording(false)
    }

    /// Record button / R key. Starts a take on the selected track: from the start of the cycle
    /// when Cycle is on, else from the start of the selected clip on that track, else from the
    /// playhead; the count-in's clicks first when COUNT IN is lit (nothing is kept from the
    /// count-in). Pressing it again (or Stop / Space) ends the take.
    func recordButton() {
        if takeInProgress { stop(); return }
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
        }
        beginTake(on: id)
    }

    private func beginTake(on id: UUID) {
        let start: Double
        if project.transport.loopEnabled {
            start = project.transport.loopStartBeats
        } else if let rid = selectedRegionID, let r = project.track(id)?.regions.first(where: { $0.id == rid }) {
            start = r.startBeats
        } else {
            start = max(0, engine.publishedTransport.positionBeats)
        }
        takeStartBeat = start
        lastRecordedBeat = -Double.infinity
        passNoteIDs.removeAll()
        startRecordLoop()
        // Count-in (Settings › Project › Recording): a full, evenly timed count (1 bar in 4/4 =
        // 1-2-3-4) that ends exactly on the take's first frame, wherever the playhead sits (may
        // run before bar 1). One engine message sets the take start, the count, record and play
        // in the same block, so nothing can land between them and clip the first click.
        let countBeats = Int(countIn.lengthBeats(beatsPerBar: project.timeSignature.beatsPerBar))
        engine.ensureRunning()
        engine.post(.startTake(beats: start, countInBeats: countBeats))
        takeInProgress = true
        play()
        flash(countInOn ? "COUNT IN \(countIn.label.uppercased())… RECORDING FROM BAR \(Int(start / beatsPerBar) + 1)" : "RECORDING FROM BAR \(Int(start / beatsPerBar) + 1)")
    }

    /// Stop ends the take: MIDI notes still held are closed, the audio take is written as a clip.
    func finishTake() {
        takeInProgress = false
        drainRecording()
        closeOpenRecordNotes(atBeat: nil)
        recordArmed = false
        engine.setRecording(false)
        // The audio take closes on the record loop's next tick (it sees recording stop).
        drainAudioRecording()
        stopRecordLoopIfIdle()
    }

    // MARK: Recorded notes and audio takes

    /// Main thread, 30 Hz: input recorded by the engine goes to a WAV in Documents/Audio.
    /// The take becomes a clip and a region on every armed audio track when it ends.
    private func drainAudioRecording() {
        let t = engine.publishedTransport
        if t.recordingAudio && audioWriter == nil {
            let id = UUID()
            // Settings › App › Recording › File Type and Bit Depth.
            let app = AppSettings.shared
            let depth = app.recordingBitDepth.available(for: app.recordingFileType) ? app.recordingBitDepth : .b24
            let url = store.audioFolder.appendingPathComponent("\(id.uuidString).\(app.recordingFileType.fileExtension)")
            audioWriter = RecordingWriter(url: url, sampleRate: t.sampleRate, startFrame: t.recordStartFrames,
                                          bitDepth: depth.rawValue, isFloat: depth.isFloat)
            engine.recordRing.clear()
        }
        if let w = audioWriter {
            engine.recordRing.drain(chunk: 8192) { l, r, n in w.append(l, r, count: n) }
            if !t.recordingAudio { finishAudioTake() }
        }
    }

    private func finishAudioTake() {
        guard let w = audioWriter else { return }
        audioWriter = nil
        w.finish()
        guard w.framesWritten > Int64(w.sampleRate * 0.05) else { try? FileManager.default.removeItem(at: w.url); return }
        let clipID = UUID(uuidString: w.url.deletingPathExtension().lastPathComponent) ?? UUID()
        let takeNumber = project.audioClips.count + 1
        let clip = AudioClip(id: clipID, name: "TAKE \(takeNumber)", fileName: w.url.lastPathComponent,
                             sampleRate: w.sampleRate, frames: w.framesWritten, channels: 2)
        let startBeat = Double(w.startFrame) / w.sampleRate * project.tempo / 60
        let length = clip.lengthBeats(tempo: project.tempo)
        edit("Record \(clip.name)") { p in
            p.audioClips.append(clip)
            for i in p.tracks.indices where p.tracks[i].kind == .audio && p.tracks[i].recordArmed {
                p.tracks[i].regions.append(Region(kind: .audio, name: clip.name, startBeats: startBeat, lengthBeats: max(Region.minimumLengthBeats, length), audioClipID: clip.id))
            }
        }
        growSong(to: startBeat + length)
        flash("\(clip.name) RECORDED")
    }

    /// Main thread, 30 Hz while armed: the player's recorded events become notes in a region on
    /// the armed track (made at the bar the first note lands in, grown as notes run past it).
    private func drainRecording() {
        guard let id = selectedChannelID, let ring = engine.recordRing(for: id) else { return }
        var changed = false
        ring.drain { item in
            let pitch = Int(item.data1)
            switch item.status & 0xF0 {
            case 0x90 where item.data2 > 0:
                openRecordNotes[pitch] = (item.beat, Int(item.data2))
            case 0x80, 0x90:
                guard let open = openRecordNotes.removeValue(forKey: pitch) else { return }
                writeRecordedNote(trackID: id, pitch: pitch, start: open.0, end: max(item.beat, open.0 + MidiNote.minimumLengthBeats), velocity: open.1)
                changed = true
            default: break
            }
        }
        if changed { structureVersion += 1; engine.apply(project); store.scheduleAutosave(project) }
    }

    private func closeOpenRecordNotes(atBeat: Double?) {
        guard let id = selectedChannelID, !openRecordNotes.isEmpty else { return }
        for (pitch, open) in openRecordNotes {
            writeRecordedNote(trackID: id, pitch: pitch, start: open.0, end: open.0 + 1, velocity: open.1)
        }
        openRecordNotes.removeAll()
        structureVersion += 1; engine.apply(project); store.scheduleAutosave(project)
    }

    private func writeRecordedNote(trackID: UUID, pitch: Int, start: Double, end: Double, velocity: Int) {
        // Settings › App › Recording › Overlapping MIDI Recordings (Cycle on / Cycle off).
        let cycling = project.transport.loopEnabled
        let mode = cycling ? AppSettings.shared.overlapCycleOn : AppSettings.shared.overlapCycleOff
        // A cycle pass starts again when a note lands well before the last one (the playhead wrapped).
        if cycling && start < lastRecordedBeat - 0.25 {
            passNoteIDs.removeAll()
            if mode == .newRegion { recordRegionID = nil }
            lastRecordedBeat = start
        } else {
            lastRecordedBeat = max(lastRecordedBeat, start)
        }
        // The region: the one being recorded into, else (Merge / Replace) the region under the
        // note, else a new one. New Region always starts its own.
        var regionID = recordRegionID
        if regionID == nil, mode != .newRegion, let t = project.track(trackID) {
            regionID = t.regions.first { $0.kind == .midi && start >= $0.startBeats && start < $0.endBeats }?.id
        }
        if regionID == nil {
            let passStart = cycling ? project.transport.loopStartBeats : takeStartBeat
            let barStart = mode == .newRegion ? floor(min(start, max(passStart, 0)) / beatsPerBar) * beatsPerBar
                                              : floor(start / beatsPerBar) * beatsPerBar
            let r = Region(kind: .midi, name: project.track(trackID)?.name ?? "MIDI", startBeats: barStart, lengthBeats: beatsPerBar)
            project.update(trackID) { $0.regions.append(r) }
            regionID = r.id
            history.push(project, label: "Record")
        }
        guard let rid = regionID else { return }
        recordRegionID = rid
        // Read everything from `self` BEFORE the in-place update: touching `project` (beatsPerBar
        // reads it) inside its own mutation is a Swift exclusivity violation and aborts the app.
        let beatsPerBar = self.beatsPerBar
        let replaceFrom = project.transport.loopEnabled ? project.transport.loopStartBeats : takeStartBeat
        let keep = passNoteIDs
        let note = MidiNote(pitch: pitch, startBeats: 0, lengthBeats: end - start, velocity: velocity)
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
}
