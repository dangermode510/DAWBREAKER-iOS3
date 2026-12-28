// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Q-Sampler and Library drops on the track headers
//
// A 220 Hz sine through the real voice engine in 128-frame blocks at 48 kHz: the root key
// (C3) plays it at its own pitch, an octave up doubles it, note-off releases a Classic voice,
// One Shot plays through, loops keep sounding, slices map one key each from the start key,
// and the patch survives a save. Then a real Session: a sound dropped on a header asks the
// choice, Sample to Keyboard makes a Q-Sampler track mapped from C3, an
// instrument dropped on a header makes a new track, and file names give a loop's tempo.

extension SelfTest {
    private static func qsBuffer(_ n: Int, _ f: (Int) -> Float) -> ClipBuffer {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n { l[i] = f(i); r[i] = f(i) }
        return ClipBuffer(frames: n, left: l, right: r)
    }

    /// Plays `notes` (frame, MIDI note; a negative note is that note's note-off) and returns the left channel.
    private static func qsRender(_ p: QSPatch, buffer: ClipBuffer, slices: [Int] = [], notes: [(Int, Int)], frames: Int) -> [Float] {
        let rate = 48_000.0, block = 128
        let e = QuickSamplerEngine()
        e.prepare(sampleRate: rate, maximumFrames: block, clock: HostClockBox())
        let params = QSParams(p, frames: buffer.frames)
        let slicePads = p.sliceStarts.map { p.slicePad(at: $0) }
        let pads = QSHotCues.plays(p, frames: buffer.frames)
        let keys = QSRegionStretch.requests(patch: p, params: params, slices: slices, slicePads: slicePads,
                                            pads: pads, frames: buffer.frames)
        var prepared: [QSRegionStretchKey: ClipBuffer] = [:]
        for key in keys { prepared[key] = QSRegionStretch.render(key, source: buffer, sampleRate: rate) }
        e.publish(params, runtime: QSRuntime(buffer: buffer, sliceFrames: slices,
                                            slicePads: slicePads, pads: pads, prepared: prepared))
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var out: [Float] = []
        out.reserveCapacity(frames + block)
        var events = [AUv3Unit.MIDIEventBytes](repeating: AUv3Unit.MIDIEventBytes(), count: 16)
        var t = 0
        while t < frames {
            var count = 0
            for (at, note) in notes where at >= t && at < t + block && count < events.count {
                events[count] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(at - t), length: 3,
                                                        b0: note >= 0 ? 0x90 : 0x80, b1: UInt8(abs(note) & 0x7F), b2: 100)
                count += 1
            }
            events.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: block), midi: $0.baseAddress!, midiCount: count) }
            for i in 0..<block { out.append(l[i]) }
            t += block
        }
        return out
    }

    private static func qsHz(_ x: ArraySlice<Float>) -> Double {
        var crossings = 0
        var prev = x.first ?? 0
        for v in x { if prev <= 0 && v > 0 { crossings += 1 }; prev = v }
        return Double(crossings) / (Double(x.count) / 48_000)
    }

    private static func qsRMS(_ x: ArraySlice<Float>) -> Double {
        (x.reduce(0) { $0 + Double($1 * $1) } / Double(max(x.count, 1))).squareRoot()
    }

    @MainActor static func quickSamplerRegressions(_ check: (Bool, String) -> Void) {
        let sine = qsBuffer(48_000) { Float(0.5 * sin(2 * Double.pi * 220 * Double($0) / 48_000)) }
        // Playheads: one per sounding voice, newest first, following each voice's speed.
        do {
            let e = QuickSamplerEngine()
            e.prepare(sampleRate: 48_000, maximumFrames: 128, clock: HostClockBox())
            var hp = QSPatch(); hp.mode = .oneShot
            e.publish(QSParams(hp, frames: sine.frames), runtime: QSRuntime(buffer: sine, sliceFrames: []))
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { l.deallocate(); r.deallocate() }
            func run(_ blocks: Int, _ notes: [UInt8] = []) {
                for k in 0..<blocks {
                    var ev = notes.map { AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: $0, b2: 100) }
                    if k > 0 { ev = [] }
                    ev.append(AUv3Unit.MIDIEventBytes())
                    ev.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: 128), midi: $0.baseAddress!, midiCount: ev.count - 1) }
                }
            }
            check(e.heads.read().isEmpty, "R QS PLAYHEAD: no playhead before a note")
            run(10, [UInt8(NoteName.sampleRoot)])                                       // root key: 1280 frames in
            let one = e.heads.read()
            check(one.count == 1 && abs(one[0].fraction - 1280.0 / 48_000) < 0.001,
                  "R QS PLAYHEAD: the root key's playhead must sit where the voice is in the sample")
            check(abs((one.first?.perSecond ?? 0) - 1) < 0.001, "R QS PLAYHEAD: at the root key the playhead must cross a one-second sample in one second")
            run(1, [UInt8(NoteName.sampleRoot + 12)])                                        // an octave up starts a second voice
            let two = e.heads.read()
            check(two.count == 2 && abs(two[0].perSecond - 2) < 0.01 && two[0].fraction < two[1].fraction,
                  "R QS PLAYHEAD: each voice must have its own playhead, newest first, an octave up running twice as fast")
            check(abs(two[1].at(1, limit: 0.01) - (two[1].fraction + 0.01)) < 1e-6 && two[1].at(100, limit: 100) <= two[1].hi,
                  "R QS PLAYHEAD: a line runs on at its voice's speed for at most the limit and never past the sample's end")
            run(400)                                            // past the end of the sample
            check(e.heads.read().isEmpty, "R QS PLAYHEAD: a playhead must stop when its voice reaches the sample's end")
            let lines = QSPlayheadLines.lines(two, age: 0, limit: 0, lo: 0, hi: 1, width: 1000)
            check(lines.count == 2 && abs(lines[0].x - two[0].fraction * 1000) < 1e-6 && lines[0].alpha > lines[1].alpha,
                  "R QS PLAYHEAD: every sounding voice draws its own line where it is, the newest brightest")
            check(QSPlayheadLines.lines(two, age: 0, limit: 0, lo: 0.5, hi: 1, width: 1000).isEmpty,
                  "R QS PLAYHEAD: lines outside the zoomed part are not drawn")
            check(QSPlayheadLines.live(count: 1, stamp: 0, now: 0.1) && !QSPlayheadLines.live(count: 1, stamp: 0, now: 1)
                  && !QSPlayheadLines.live(count: 0, stamp: 0, now: 0),
                  "R QS PLAYHEAD: the lines go when the voices stop or the track stops rendering")
        }
        // Waveform zoom window: anchored zoom, closest zoom, panning stays inside the sample.
        do {
            var w = QSWaveWindow()
            w.zoom(by: 4, around: 0.25, frames: 48_000)
            check(abs(w.span - 0.25) < 1e-9 && abs((w.lo + 0.25 * w.span) - 0.25) < 1e-9,
                  "R QS ZOOM: a pinch must keep the point under the fingers where it was")
            w.zoom(by: 1e9, around: 0.5, frames: 48_000)
            check(abs(w.span * 48_000 - QSWaveWindow.fewestFrames) < 1e-6, "R QS ZOOM: the closest zoom shows single samples")
            let segs = w.segments(width: 400, frames: 48_000)
            check(segs.count == 1 && WaveLayout.mode(framesPerPoint: segs[0].framesPerPoint, scale: 2) == .dots,
                  "R QS ZOOM: zoomed all the way in, the waveform draws a dot on every sample")
            w.pan(byViewFraction: 1e9)
            check(abs(w.hi - 1) < 1e-9 && w.lo >= 0, "R QS ZOOM: moving through the sample stops at its end")
            w.zoom(by: 1e-9, around: 0.5, frames: 48_000)
            check(w == QSWaveWindow() && !w.isZoomed, "R QS ZOOM: zooming all the way out shows the whole sample")
            check(abs(Double(w.x(0.5, width: 200)) - 100) < 1e-9 && abs(w.fraction(50, width: 200) - 0.25) < 1e-9,
                  "R QS ZOOM: markers and touches map through the shown window")
            check(QSWaveWindow.clampedGain(0.2) == 1 && QSWaveWindow.clampedGain(40) == 16,
                  "R QS ZOOM: an up / down pinch zooms the waveform's height between 1× and 16×")
        }
        var p = QSPatch()
        let root = NoteName.sampleRoot
        check(p.rootKey == 48 && NoteName.of(p.rootKey) == "C3", "R Q-SAMPLER: a new sample must be mapped from C3")

        var o = qsRender(p, buffer: sine, notes: [(0, root)], frames: 24_000)
        check(abs(qsHz(o[4800..<19_200]) - 220) < 8, "R Q-SAMPLER: C3 must play the sample at its own pitch")
        check(qsRMS(o[4800..<19_200]) > 0.2, "R Q-SAMPLER: the root key must sound at full level")
        o = qsRender(p, buffer: sine, notes: [(0, root + 12)], frames: 12_000)
        check(abs(qsHz(o[2400..<11_000]) - 440) < 12, "R Q-SAMPLER: C4 must play the sample an octave up")
        o = qsRender(p, buffer: sine, notes: [(0, root), (6000, -root)], frames: 24_000)
        check(qsRMS(o[18_000..<24_000]) < 0.001, "R Q-SAMPLER: Classic must stop after note-off and the release")

        // Per-cue pitch is independent of duration by default; Tape retains the original
        // linked behavior. Speed is independent of pitch in the Arrangement stretch modes.
        var timed = QSPatch()
        timed.hotCuesOn = true; timed.hotCues[0] = 0
        timed.cuePads[0].pitch = 12
        o = qsRender(timed, buffer: sine, notes: [(0, timed.cueStartKey)], frames: 60_000)
        check(abs(qsHz(o[12_000..<36_000]) - 440) < 40 && qsRMS(o[30_000..<36_000]) > 0.05,
              "R QS STRETCH: Hot Cue octave-up keeps the original duration")
        check(qsRMS(o[52_000..<58_000]) < 0.001,
              "R QS STRETCH: pitch-locked Hot Cue stops at its original end")
        timed.cuePads[0].time.speed = 0.5
        o = qsRender(timed, buffer: sine, notes: [(0, timed.cueStartKey)], frames: 72_000)
        check(qsRMS(o[54_000..<66_000]) > 0.05,
              "R QS STRETCH: half-speed Hot Cue remains audible beyond its original duration")
        timed.cuePads[0].time.mode = .tape; timed.cuePads[0].time.speed = 1
        o = qsRender(timed, buffer: sine, notes: [(0, timed.cueStartKey)], frames: 36_000)
        check(qsRMS(o[28_000..<34_000]) < 0.001,
              "R QS STRETCH: Tape mode retains pitch-linked speed")

        var edited = QSPatch()
        edited.mode = .recorder; edited.start = 0.3; edited.end = 0.6; edited.fadeIn = 0.2; edited.fadeOut = 0.1
        edited.reverse = true; edited.followTempo = true; edited.loop = .forward; edited.loopStart = 0.4; edited.loopCrossfade = 0.2
        edited.rootKey = 60; edited.slices = [0, 0.5]
        edited.takeSample(fileName: "hit.wav", name: "Hit")
        check(edited.mode == .oneShot && edited.start == 0 && edited.end == 1 && edited.fadeIn == 0 && edited.fadeOut == 0
              && !edited.reverse && !edited.followTempo && edited.loop == .off && edited.loopStart == 0 && edited.loopEnd == 1
              && edited.loopCrossfade == 0 && edited.rootKey == root && edited.slices.isEmpty,
              "R QS ONE SHOT: a sound loaded into a Q-Sampler must land as an un-edited One Shot on C3")
        var sliced = QSPatch(); sliced.mode = .slice
        sliced.takeSample(fileName: "loop.wav", name: "Loop")
        check(sliced.mode == .slice, "R QS ONE SHOT: a sound loaded in Slice mode stays in Slice mode")
        var switched = QSPatch(); switched.voices = 12
        switched.choose(.oneShot)
        check(edited.voices == 1 && switched.voices == 1 && QuickSamplerHost.patch(fileName: "kick.caf", sampleName: "KICK").voices == 1,
              "R QS MONO: One Shot (a loaded sound, a sequencer lane, a switch to One Shot) plays MONO")

        p.mode = .oneShot
        o = qsRender(p, buffer: sine, notes: [(0, root), (500, -root)], frames: 24_000)
        check(qsRMS(o[10_000..<20_000]) > 0.2, "R Q-SAMPLER: One Shot must play through a short note")

        p = QSPatch(); p.loop = .forward; p.loopStart = 0.2; p.loopEnd = 0.4
        o = qsRender(p, buffer: sine, notes: [(0, root)], frames: 120_000)
        check(qsRMS(o[100_000..<110_000]) > 0.2, "R Q-SAMPLER: a forward loop must keep sounding past the sample's end")
        p.loop = .alternate; p.reverse = true
        o = qsRender(p, buffer: sine, notes: [(0, root)], frames: 120_000)
        check(qsRMS(o[100_000..<110_000]) > 0.2, "R Q-SAMPLER: a reversed alternate loop must keep sounding")

        p = QSPatch(); p.filterOn = true; p.filterType = .lp24; p.cutoff = 100
        o = qsRender(p, buffer: sine, notes: [(0, root)], frames: 24_000)
        check(qsRMS(o[4800..<19_200]) < 0.03, "R Q-SAMPLER: a 100 Hz LP 24 must take a 220 Hz tone well down")

        // Slices: four hits a quarter-second apart → four slices, one key each from C1.
        let hits = qsBuffer(48_000) { i in i % 12_000 < 2000 ? Float(sin(Double(i) * 0.3)) : 0 }
        var manual = QSPatch()
        manual.mode = .slice; manual.sliceMode = .manual; manual.slices = [0.25, 0.75]
        manual.mapToKeys = true; manual.equalPowerCrossfade = true; manual.displayUnits = .beats
        check(manual.sliceStartKey == 24 && manual.sliceStarts == [0, 0.25, 0.75],
              "R Q-SAMPLER: manual slicing begins at C1 and preserves user cuts")
        check(QSPatch.decoded(manual.encodedSorted()) == manual,
              "R Q-SAMPLER: manual cuts, key mapping, crossfade and display settings round-trip")
        var sliceTime = QSPatch(); sliceTime.mode = .slice; sliceTime.slices = [0.5]
        var firstSlice = QSSlicePadSettings(start: 0); firstSlice.pitch = 12
        sliceTime.slicePads = [firstSlice]
        o = qsRender(sliceTime, buffer: sine, slices: [0, 24_000], notes: [(0, sliceTime.sliceStartKey)], frames: 30_000)
        check(abs(qsHz(o[8_000..<18_000]) - 440) < 40 && qsRMS(o[12_000..<18_000]) > 0.05,
              "R QS STRETCH: a slice pitches up without shortening its region")
        var secondSlice = QSSlicePadSettings(start: 0.5); secondSlice.time.speed = 0.5
        sliceTime.slicePads.append(secondSlice)
        sliceTime.slices[0] = 0.6
        sliceTime.moveSliceStart(from: 0.5, to: 0.6)
        sliceTime.sanitize()
        check(sliceTime.slicePad(at: 0.6).time.speed == 0.5 && sliceTime.slicePad(at: 0).pitch == 12,
              "R QS STRETCH: moving a slice marker keeps that slice's independent timing")
        let sliceSaved = sliceTime.encodedSorted().flatMap { QSPatch.decoded($0) }
        check(sliceSaved?.slicePad(at: 0.6).time.speed == 0.5,
              "R QS STRETCH: per-slice timing survives a project round-trip")
        var sp = QSPatch(); sp.mode = .slice; sp.sliceMode = .transient
        let slices = QSSlicer.slices(sp, buffer: hits, sampleRate: 48_000)
        check(slices.count == 4, "R Q-SAMPLER: transient slicing must find the four hits (found \(slices.count))")
        let frames = slices.map { Int($0 * 48_000) }
        o = qsRender(sp, buffer: hits, slices: frames, notes: [(0, sp.sliceStartKey + 1)], frames: 4000)
        check(qsRMS(o[0..<2000]) > 0.3, "R Q-SAMPLER: C#1 must play slice 2")
        o = qsRender(sp, buffer: hits, slices: frames, notes: [(0, sp.sliceStartKey + 10)], frames: 4000)
        check(qsRMS(o[0..<2000]) == 0, "R Q-SAMPLER: a key past the last slice must stay silent")
        sp.sliceMode = .equal; sp.sliceCount = 8
        check(QSSlicer.slices(sp, buffer: hits, sampleRate: 48_000).count == 8, "R Q-SAMPLER: Equal must cut the set number of slices")

        // Voices: a limit of 2 never sounds a third note at full level on top.
        p = QSPatch(); p.voices = 2
        o = qsRender(p, buffer: sine, notes: [(0, root), (128, root + 4), (256, root + 7)], frames: 4800)
        check(!o.contains { !$0.isFinite } && qsRMS(o[2000..<4800]) < 1.2, "R Q-SAMPLER: the voice limit must steal cleanly")

        // Save / restore, and older saves with missing fields.
        var full = QSPatch(); full.mode = .slice; full.slices = [0, 0.5]; full.mods[2].target = .cutoff; full.lfo2.sync = true
        full.followTempo = true; full.originalTempo = 93; full.speed = 3
        full.hotCuesOn = true; full.hotCues[0] = 0.25; full.cuePads[0].time.speed = 0.75
        if let d = QuickSamplerStock.encode(full), let back = try? JSONDecoder().decode(QSPatch.self, from: d) {
            check(back == full, "R Q-SAMPLER: the patch must round-trip through the project")
            let reopened = QuickSamplerInstance()
            reopened.restore(d)
            check(reopened.patch == full && reopened.stateData().flatMap { try? JSONDecoder().decode(QSPatch.self, from: $0) } == full,
                  "R QS RECALL: Follow Tempo, speed and cue stretch settings survive instance restoration")
            var equivalentState = d
            equivalentState.append(contentsOf: " ".utf8)
            reopened.projectStateChanged(equivalentState)
            check(reopened.patch == full,
                  "R QS RECALL: equivalent JSON settings are unchanged across a graph rebuild")
            let diagnostic = reopened.recallDiagnostic(saved: full)
            check(diagnostic["savedSettingsMatchLive"] as? Bool == true && diagnostic["sourceFrames"] as? Int == 0,
                  "R QS RECALL: diagnostics distinguish matching settings from a source that has not loaded")
            reopened.restore(Data("{".utf8))
            check(reopened.patch == QSPatch() && reopened.status != nil && reopened.sample == nil,
                  "R QS RECALL: corrupt saved settings cannot leave another project's sound active silently")
        } else { check(false, "R Q-SAMPLER: the patch must encode") }
        let partial = try? JSONDecoder().decode(QSPatch.self, from: Data("{\"rootKey\":30}".utf8))
        check(partial?.rootKey == 30 && partial?.mods.count == QSPatch.modSlots, "R Q-SAMPLER: a save missing fields must open with defaults")

        // Names → tempo.
        check(QuickSamplerHost.tempo(fromName: "88 EBK x NorCal Drums") == 88, "R Q-SAMPLER: a leading number is the loop's tempo")
        check(QuickSamplerHost.tempo(fromName: "Knock Bliss Drum Loop (125BPM)") == 125, "R Q-SAMPLER: '125BPM' is the loop's tempo")
        check(QuickSamplerHost.tempo(fromName: "Fat Kick") == nil, "R Q-SAMPLER: a hit has no tempo")

        // A real Session: header drops.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-QS-\(UUID().uuidString)", isDirectory: true)
        let savedFolder = QuickSamplerHost.audioFolder
        QuickSamplerHost.audioFolder = folder.appendingPathComponent("Audio", isDirectory: true)
        defer {
            QuickSamplerHost.audioFolder = savedFolder
            try? FileManager.default.removeItem(at: folder)
        }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let wav = folder.appendingPathComponent("Fat Kick.wav")
        let tone = (0..<4800).map { Float(0.5 * sin(2 * Double.pi * 55 * Double($0) / 48_000)) }
        try? QuickSamplerInstance.writeWAV(left: tone, right: tone, rate: 48_000, to: wav)
        // A partial render left by an interrupted launch cannot be reused as a playable sound.
        if let cache = QSStretchCache.destination(source: wav, rate: 0.5) {
            let otherRate = QSStretchCache.destination(source: wav, rate: 0.75)
            check(otherRate != cache, "R QS RECALL: tempo ratio changes the stretch cache identity")
            try? Data([0, 1, 2, 3]).write(to: cache)
            check(!QSStretchCache.valid(cache, source: wav, rate: 0.5), "R QS RECALL: an incomplete stretch is rejected")
            let repaired = QSStretchCache.loadOrRender(source: wav, rate: 0.5, engineRate: 48_000)
            check(repaired?.frames == 9600 && QSStretchCache.valid(cache, source: wav, rate: 0.5),
                  "R QS RECALL: an interrupted cache is replaced with a complete pitch-preserving render")
            if let repaired, repaired.frames >= 8400 {
                let samples = (0..<repaired.frames).map { repaired.left[$0] }
                check(samples.allSatisfy { $0.isFinite } && qsRMS(samples[1200..<8400]) > 0.03,
                      "R QS RECALL: a repaired stretch contains finite audible samples")
            } else { check(false, "R QS RECALL: repaired sound must be long enough to measure") }
            let reopened = QSStretchCache.loadOrRender(source: wav, rate: 0.5, engineRate: 48_000)
            check(reopened?.frames == repaired?.frames, "R QS RECALL: reopening uses the same complete sound")
            let attributes = try? FileManager.default.attributesOfItem(atPath: wav.path)
            let originalModified = attributes?[.modificationDate] as? Date
            let changed = Date(timeIntervalSince1970: (originalModified?.timeIntervalSince1970 ?? 0) + 60)
            try? FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: wav.path)
            check(QSStretchCache.destination(source: wav, rate: 0.5) != cache,
                  "R QS RECALL: changing the source invalidates its old stretch cache")
            try? FileManager.default.removeItem(at: cache)
        } else { check(false, "R QS RECALL: source revision must produce a stretch cache identity") }
        let payload = DragPayload(kind: .sample, fileURL: wav)
        let plain = Track(name: "PLAIN", kind: .audio)
        s.edit("QS drop target") { $0.tracks.append(plain) }
        let count0 = s.project.tracks.count
        s.headerDrop(payload, onTrack: plain.id, at: CGPoint(x: 40, y: 300))
        check(s.sampleDropChoice?.name == "Fat Kick" && s.project.tracks.count == count0,
              "R DROP: a sound on the track headers must ask Create new track with… (Q-Sampler / Sequencer Stack / Cancel) and add nothing yet")
        s.sampleDropChoice = nil
        let before = s.project.tracks.count
        let id = s.sampleToKeyboard(payload)
        let t = id.flatMap { s.project.track($0) }
        check(s.project.tracks.count == before + 1 && t?.kind == .midi && t?.instrument?.source.internalTypeID == QuickSamplerStock.typeID,
              "R DROP: Sample to Keyboard must make a new track with Q-Sampler as its instrument")
        let saved = t?.instrument?.auState.flatMap { try? JSONDecoder().decode(QSPatch.self, from: $0) }
        check(saved?.rootKey == NoteName.sampleRoot && saved?.sampleName == "Fat Kick" && saved.flatMap { $0.sampleFile }.map {
            FileManager.default.fileExists(atPath: QuickSamplerHost.audioFolder.appendingPathComponent($0).path) } == true,
              "R DROP: the new Q-Sampler must hold a copy of the sound, mapped from C3")
        check(saved?.mode == .oneShot && saved?.start == 0 && saved?.end == 1 && saved?.loop == .off && saved?.reverse == false,
              "R QS ONE SHOT: a new Q-Sampler must play its sound as an un-edited One Shot")
        // Undo and automation on the new Q-Sampler.
        if let id, let inst = s.project.track(id)?.instrument {
            s.select(id)
            let qs = s.engine.stockInstance(for: inst.instanceID) as? QuickSamplerInstance
            check(qs != nil, "R Q-SAMPLER: the track's instrument must be a Q-Sampler")
            if let qs {
                qs.update("Hot Cues", { $0.hotCuesOn ? "ON" : "OFF" }) { $0.hotCuesOn = true }
                s.toggleHotCueMIDILearn(qs)
                let emptyBefore = s.project.midiAssignments.count
                if let ignored = MIDILearnRules.event(status: 0x99, data1: 36, data2: 100) {
                    s.midiControlEvents([ignored])
                }
                check(s.project.midiAssignments.count == emptyBefore,
                      "R Q-SAMPLER: MIDI learn requires an onscreen target first")
                for n in 36..<48 {
                    s.selectHotCueMIDITarget(qs, pad: n - 36)
                    if let event = MIDILearnRules.event(status: 0x99, data1: UInt8(n), data2: 100) {
                        s.midiControlEvents([event])
                    }
                }
                check(s.hotCueMIDILearn?.targetPad == nil && s.project.midiAssignments.count == 12,
                      "R Q-SAMPLER: chosen pads map individually and learn stays open")
                s.undo()
                check(s.project.midiAssignments.count == 11, "R Q-SAMPLER: undo removes only the last Hot Cue mapping")
                s.redo()
                check(s.project.midiAssignments.count == 12, "R Q-SAMPLER: redo restores the last Hot Cue mapping")
                s.toggleHotCueMIDILearn(qs, pad: 5)
                if let replacement = MIDILearnRules.event(status: 0x99, data1: 50, data2: 100) {
                    s.midiControlEvents([replacement])
                    check(s.project.midiAssignments.count == 12 &&
                          s.project.midiAssignments.contains(where: { $0.key == replacement.key && $0.target == .hotCue(inst.instanceID, 5) }),
                          "R Q-SAMPLER: relearning one pad preserves the other eleven")
                    s.undo()
                    check(s.project.midiAssignments.contains(where: { $0.key.control == .note(41) && $0.target == .hotCue(inst.instanceID, 5) }),
                          "R Q-SAMPLER: undo restores the previous MIDI control for one pad")
                    s.redo()
                }
                s.toggleHotCueMIDILearn(qs)
                if let on = MIDILearnRules.event(status: 0x99, data1: 36, data2: 100),
                   let off = MIDILearnRules.event(status: 0x89, data1: 36, data2: 0) {
                    s.midiControlEvents([on, off])
                    check(qs.selectedPad == 0 && s.heldHotCueMIDIControls.isEmpty,
                          "R Q-SAMPLER: mapped note selects its Hot Cue and note-off releases it")
                }
            }
            // Real prepared-link adoption, using synthetic local PCM only.
            if let qs {
                let previousHost = QuickSamplerHost.engine
                QuickSamplerHost.engine = s.engine
                defer { QuickSamplerHost.engine = previousHost }
                let file = "QuickSampler-Link-\(UUID().uuidString).wav"
                let path = QuickSamplerHost.fileURL(file)
                let sourceRate = 44_100.0
                let left = (0..<44_100).map { Float(0.4 * sin(2 * Double.pi * 220 * Double($0) / sourceRate)) }
                let right = (0..<44_100).map { Float(0.2 * sin(2 * Double.pi * 440 * Double($0) / sourceRate)) }
                try? QuickSamplerInstance.writeWAV(left: left, right: right, rate: sourceRate, to: path)
                let base = qs.patch, revision = qs.linkImportRevision, rate = qs.currentSampleRate
                check(QuickSamplerInstance.prepareLinkedSample(fileName: "Missing.wav", name: "Missing", base: base, rate: rate) == nil && qs.patch == base,
                      "R QS LINK: a missing original never changes the playing patch")
                check(QuickSamplerInstance.prepareLinkedSample(fileName: file, name: "Cancelled", base: base, rate: rate, cancelled: { true }) == nil,
                      "R QS LINK: cancelled preparation cannot allocate or commit a sample")
                if let prepared = QuickSamplerInstance.prepareLinkedSample(fileName: file, name: "Native Stereo", base: base, rate: rate) {
                    check(!qs.commitLinkedSample(prepared, base: base, revision: revision, projectID: UUID(), rate: rate) && qs.patch == base,
                          "R QS LINK: a result from another project cannot replace this sampler")
                    check(!qs.commitLinkedSample(prepared, base: base, revision: revision - 1, projectID: s.project.id, rate: rate) && qs.patch == base,
                          "R QS LINK: a stale source revision cannot replace this sampler")
                    check(qs.commitLinkedSample(prepared, base: base, revision: revision, projectID: s.project.id, rate: rate),
                          "R QS LINK: a complete prepared link commits through the actual sampler instance")
                    let saved = QuickSamplerStock.patch(from: s.project.track(id)?.instrument?.auState)
                    check(saved.sampleFile == file && saved.mode == .slice && !saved.slices.isEmpty,
                          "R QS LINK: source and slice keys reach the persisted project state")
                    check(qs.sample === prepared.buffer && prepared.buffer.wave.stereo && abs(Double(prepared.buffer.frames) - rate) < 128,
                          "R QS LINK: the native-rate source becomes a complete stereo waveform of the same duration")
                    if abs(rate - 48_000) < 1, let actual = qs.sample {
                        let sample = qsRender(qs.patch, buffer: actual, slices: qs.patch.slices.map { Int($0 * Double(actual.frames)) },
                                              notes: [(0, qs.patch.sliceStartKey)], frames: 4096)
                        check(qsRMS(sample[256..<2048]) > 0.02, "R QS LINK: imported sample is audible on its first slice")
                    }
                    s.undo()
                    check(qs.patch.sampleFile == base.sampleFile, "R QS LINK: one Undo restores the previous source")
                    s.redo()
                    check(qs.patch.sampleFile == file && QuickSamplerStock.patch(from: s.project.track(id)?.instrument?.auState).sampleFile == file,
                          "R QS LINK: Redo recalls the same saved local source")
                    s.undo()
                } else { check(false, "R QS LINK: valid synthetic stereo media could not be prepared") }
            }
            qs?.update("Cutoff", { QSAuto.cutoff.spec.formatted($0.cutoff) }) { $0.filterOn = true; $0.cutoff = 500 }
            check(QuickSamplerStock.patch(from: s.project.track(id)?.instrument?.auState).cutoff == 500,
                  "R Q-SAMPLER: a face edit must reach the project (saved, undoable)")
            s.undo()
            check(qs?.patch.cutoff == 20_000 && qs?.patch.filterOn == false, "R Q-SAMPLER: Undo must put the face back")
            s.redo()
            check(qs?.patch.cutoff == 500, "R Q-SAMPLER: Redo must bring the edit back")
            qs?.beginGesture()
            qs?.update("Volume", { QSAuto.volume.spec.formatted($0.volume) }) { $0.volume = -3 }
            qs?.update("Volume", { QSAuto.volume.spec.formatted($0.volume) }) { $0.volume = -6 }
            qs?.endGesture()
            s.undo()
            check(qs?.patch.volume == 0, "R Q-SAMPLER: one knob turn must be one undo step")
            let targets = s.project.track(id)?.automationTargets ?? []
            check(targets.contains(.parameter(instance: inst.instanceID, id: ParameterID("qs.cutoff"))),
                  "R Q-SAMPLER: Cutoff must be offered as an automation lane")
            if let t = s.project.track(id) {
                let target = AutomationTarget.parameter(instance: inst.instanceID, id: ParameterID("qs.cutoff"))
                check(target.range(in: t) == 20...20_000 && target.label(in: t).contains("CUTOFF"),
                      "R Q-SAMPLER: the Cutoff lane must have Cutoff's range and name")
            }
        }
        // The automated value replaces the knob's on the audio thread; removing the lane gives it back.
        do {
            let e = QuickSamplerEngine()
            e.prepare(sampleRate: 48_000, maximumFrames: 128, clock: HostClockBox())
            e.publish(QSParams(QSPatch(), frames: sine.frames), runtime: QSRuntime(buffer: sine, sliceFrames: []))
            e.setAutomated(["qs.volume"])
            e.setAutomatedValue("qs.volume", -60)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { l.deallocate(); r.deallocate() }
            var ev = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(NoteName.sampleRoot), b2: 100)]
            var quiet = 0.0, loud = 0.0
            for k in 0..<40 {
                ev.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: 128), midi: $0.baseAddress!, midiCount: k == 0 ? 1 : 0) }
                for i in 0..<128 { quiet += Double(l[i] * l[i]) }
            }
            e.setAutomated([])
            for _ in 0..<40 {
                ev.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: 128), midi: $0.baseAddress!, midiCount: 0) }
                for i in 0..<128 { loud += Double(l[i] * l[i]) }
            }
            ev.removeAll()
            check(quiet < loud / 1000, "R Q-SAMPLER: a Volume lane at -60 dB must turn the sampler down, and removing the lane must undo it")
        }
        // A sound on a Q-Sampler track's header: still the menu (nothing swapped yet), with
        // Replace Sound, which swaps the sample (on C3) and keeps the track's clips and settings.
        if let id {
            let snare = folder.appendingPathComponent("Tight Snare.wav")
            try? QuickSamplerInstance.writeWAV(left: tone, right: tone, rate: 48_000, to: snare)
            let other = DragPayload(kind: .sample, fileURL: snare)
            s.edit("Clip on QS") { p in p.update(id) { $0.regions.append(Region(kind: .midi, name: "QS", startBeats: 0, lengthBeats: 4)) } }
            let stateBefore = s.project.track(id)?.instrument?.auState
            s.headerDrop(other, onTrack: id, at: .zero)
            check(s.sampleDropChoice != nil && s.project.track(id)?.instrument?.auState == stateBefore && s.quickSamplerTrack(id)?.id == id,
                  "R DROP: a sound on a Q-Sampler track's header must still ask Create new track with… (with Replace Sound)")
            s.sampleDropChoice = nil
            check(s.quickSamplerTrack(plain.id) == nil && !s.replaceQuickSamplerSound(other, trackID: plain.id),
                  "R DROP: a sound must never replace anything on an audio track")
            check(s.replaceQuickSamplerSound(other, trackID: id), "R DROP: Replace Sound must load the sound into the track's Q-Sampler")
            let swapped = QuickSamplerStock.patch(from: s.project.track(id)?.instrument?.auState)
            check(swapped.sampleName == "Tight Snare" && swapped.rootKey == NoteName.sampleRoot && swapped.cutoff == 500
                  && s.project.track(id)?.regions.count == 1 && s.project.track(id)?.instrument?.source.internalTypeID == QuickSamplerStock.typeID,
                  "R DROP: Replace Sound must swap only the sample (on C3), keeping the track's clips and Q-Sampler settings")
            s.undo()
            check(QuickSamplerStock.patch(from: s.project.track(id)?.instrument?.auState).sampleName == "Fat Kick", "R DROP: Replace Sound must be one undo step")
        }
        let synth = PluginSource.auv3(AUv3Component(type: 0x61756D75, subType: 0x54657374, manufacturer: 0x54657374, name: "Drop Synth", manufacturerName: "Tester"))
        let synthDrop = DragPayload(kind: .plugin, source: synth, pluginKind: .instrument)
        let count = s.project.tracks.count
        s.headerDrop(synthDrop, onTrack: plain.id, at: .zero)
        check(s.project.tracks.count == count + 1 && s.project.tracks.last?.instrument?.source == synth,
              "R DROP: an instrument on an audio track's header must make a new track with that instrument")
        // An instrument on a MIDI track's header replaces its instrument (Q-Sampler included),
        // keeping its clips; and back again.
        if let id {
            let count2 = s.project.tracks.count
            s.headerDrop(synthDrop, onTrack: id, at: .zero)
            check(s.project.tracks.count == count2 && s.project.track(id)?.instrument?.source == synth && s.project.track(id)?.regions.count == 1,
                  "R DROP: an instrument on a MIDI track's header must replace its instrument and keep its clips")
            check(s.quickSamplerTrack(id) == nil, "R DROP: a track that left Q-Sampler takes no Replace Sound")
            s.headerDrop(DragPayload(kind: .plugin, source: .internalModule(typeID: QuickSamplerStock.typeID), pluginKind: .instrument), onTrack: id, at: .zero)
            check(s.project.track(id)?.instrument?.source.internalTypeID == QuickSamplerStock.typeID && s.project.track(id)?.regions.count == 1,
                  "R DROP: a stock instrument dropped back on the header must replace the AUv3, clips kept")
        }
        s.drop(payload, onTrack: nil, atBeat: 8)
        let audio = s.project.tracks.last
        check(audio?.kind == .audio && audio?.regions.first?.startBeats == 8, "R DROP: a sound dropped with no track (an editor with none) must make a new audio track with the clip at the drop beat")
    }
}
