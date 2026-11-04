// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Quick Sampler and Library drops on the track headers
//
// A 220 Hz sine through the real voice engine in 128-frame blocks at 48 kHz: the root key
// (C1) plays it at its own pitch, an octave up doubles it, note-off releases a Classic voice,
// One Shot plays through, loops keep sounding, slices map one key each from the start key,
// and the patch survives a save. Then a real Session: a sound dropped on a header asks the
// three-way choice, Sample to Keyboard makes a Quick Sampler track mapped from C1, an
// instrument dropped on a header makes a new track, and file names pick BreakBoss pads.

extension SelfTest {
    private static func qsBuffer(_ n: Int, _ f: (Int) -> Float) -> ClipBuffer {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n { l[i] = f(i); r[i] = f(i) }
        return ClipBuffer(frames: n, left: l, right: r, peaks: [])
    }

    /// Plays `notes` (frame, MIDI note; a negative note is that note's note-off) and returns the left channel.
    private static func qsRender(_ p: QSPatch, buffer: ClipBuffer, slices: [Int] = [], notes: [(Int, Int)], frames: Int) -> [Float] {
        let rate = 48_000.0, block = 128
        let e = QuickSamplerEngine()
        e.prepare(sampleRate: rate, maximumFrames: block, clock: HostClockBox())
        e.publish(QSParams(p, frames: buffer.frames), runtime: QSRuntime(buffer: buffer, sliceFrames: slices))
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
        var p = QSPatch()
        check(p.rootKey == 24 && QSPatch.noteName(p.rootKey) == "C1", "R QUICK SAMPLER: a new sample must be mapped from C1")

        var o = qsRender(p, buffer: sine, notes: [(0, 24)], frames: 24_000)
        check(abs(qsHz(o[4800..<19_200]) - 220) < 8, "R QUICK SAMPLER: C1 must play the sample at its own pitch")
        check(qsRMS(o[4800..<19_200]) > 0.2, "R QUICK SAMPLER: the root key must sound at full level")
        o = qsRender(p, buffer: sine, notes: [(0, 36)], frames: 12_000)
        check(abs(qsHz(o[2400..<11_000]) - 440) < 12, "R QUICK SAMPLER: C2 must play the sample an octave up")
        o = qsRender(p, buffer: sine, notes: [(0, 24), (6000, -24)], frames: 24_000)
        check(qsRMS(o[18_000..<24_000]) < 0.001, "R QUICK SAMPLER: Classic must stop after note-off and the release")

        p.mode = .oneShot
        o = qsRender(p, buffer: sine, notes: [(0, 24), (500, -24)], frames: 24_000)
        check(qsRMS(o[10_000..<20_000]) > 0.2, "R QUICK SAMPLER: One Shot must play through a short note")

        p = QSPatch(); p.loop = .forward; p.loopStart = 0.2; p.loopEnd = 0.4
        o = qsRender(p, buffer: sine, notes: [(0, 24)], frames: 120_000)
        check(qsRMS(o[100_000..<110_000]) > 0.2, "R QUICK SAMPLER: a forward loop must keep sounding past the sample's end")
        p.loop = .alternate; p.reverse = true
        o = qsRender(p, buffer: sine, notes: [(0, 24)], frames: 120_000)
        check(qsRMS(o[100_000..<110_000]) > 0.2, "R QUICK SAMPLER: a reversed alternate loop must keep sounding")

        p = QSPatch(); p.filterOn = true; p.filterType = .lp24; p.cutoff = 100
        o = qsRender(p, buffer: sine, notes: [(0, 24)], frames: 24_000)
        check(qsRMS(o[4800..<19_200]) < 0.03, "R QUICK SAMPLER: a 100 Hz LP 24 must take a 220 Hz tone well down")

        // Slices: four hits a quarter-second apart → four slices, one key each from C1.
        let hits = qsBuffer(48_000) { i in i % 12_000 < 2000 ? Float(sin(Double(i) * 0.3)) : 0 }
        var sp = QSPatch(); sp.mode = .slice; sp.sliceMode = .transient
        let slices = QSSlicer.slices(sp, buffer: hits, sampleRate: 48_000)
        check(slices.count == 4, "R QUICK SAMPLER: transient slicing must find the four hits (found \(slices.count))")
        let frames = slices.map { Int($0 * 48_000) }
        o = qsRender(sp, buffer: hits, slices: frames, notes: [(0, 25)], frames: 4000)
        check(qsRMS(o[0..<2000]) > 0.3, "R QUICK SAMPLER: C#1 must play slice 2")
        o = qsRender(sp, buffer: hits, slices: frames, notes: [(0, 24 + 10)], frames: 4000)
        check(qsRMS(o[0..<2000]) == 0, "R QUICK SAMPLER: a key past the last slice must stay silent")
        sp.sliceMode = .equal; sp.sliceCount = 8
        check(QSSlicer.slices(sp, buffer: hits, sampleRate: 48_000).count == 8, "R QUICK SAMPLER: Equal must cut the set number of slices")

        // Voices: a limit of 2 never sounds a third note at full level on top.
        p = QSPatch(); p.voices = 2
        o = qsRender(p, buffer: sine, notes: [(0, 24), (128, 28), (256, 31)], frames: 4800)
        check(!o.contains { !$0.isFinite } && qsRMS(o[2000..<4800]) < 1.2, "R QUICK SAMPLER: the voice limit must steal cleanly")

        // Save / restore, and older saves with missing fields.
        var full = QSPatch(); full.mode = .slice; full.slices = [0, 0.5]; full.mods[2].target = .cutoff; full.lfo2.sync = true
        if let d = QuickSamplerStock.encode(full), let back = try? JSONDecoder().decode(QSPatch.self, from: d) {
            check(back == full, "R QUICK SAMPLER: the patch must round-trip through the project")
        } else { check(false, "R QUICK SAMPLER: the patch must encode") }
        let partial = try? JSONDecoder().decode(QSPatch.self, from: Data("{\"rootKey\":30}".utf8))
        check(partial?.rootKey == 30 && partial?.mods.count == QSPatch.modSlots, "R QUICK SAMPLER: a save missing fields must open with defaults")

        // Names → tempo and BreakBoss pads.
        check(QuickSamplerHost.tempo(fromName: "88 EBK x NorCal Drums") == 88, "R QUICK SAMPLER: a leading number is the loop's tempo")
        check(QuickSamplerHost.tempo(fromName: "Knock Bliss Drum Loop (125BPM)") == 125, "R QUICK SAMPLER: '125BPM' is the loop's tempo")
        check(QuickSamplerHost.tempo(fromName: "Fat Kick") == nil, "R QUICK SAMPLER: a hit has no tempo")
        check(Session.padFromName("Fat Kick (1)") == Pad.kick.rawValue, "R DROP: a kick goes on the KICK pad")
        check(Session.padFromName("Dirty 808 C") == Pad.bass808.rawValue, "R DROP: an 808 goes on the 808 pad")
        check(Session.padFromName("Open Hat 3") == Pad.openHat.rawValue && Session.padFromName("Trap Hat") == Pad.hat.rawValue,
              "R DROP: open and closed hats go on their own pads")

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
        let payload = DragPayload(kind: .sample, fileURL: wav)
        s.headerDrop(payload, onTrack: nil, at: CGPoint(x: 40, y: 300))
        check(s.sampleDropChoice?.name == "Fat Kick", "R DROP: a sound on the track headers must ask Sample to Keyboard / Add to BreakBoss / Cancel")
        s.sampleDropChoice = nil
        let before = s.project.tracks.count
        let id = s.sampleToKeyboard(payload)
        let t = id.flatMap { s.project.track($0) }
        check(s.project.tracks.count == before + 1 && t?.kind == .midi && t?.instrument?.source.internalTypeID == QuickSamplerStock.typeID,
              "R DROP: Sample to Keyboard must make a new track with Quick Sampler as its instrument")
        let saved = t?.instrument?.auState.flatMap { try? JSONDecoder().decode(QSPatch.self, from: $0) }
        check(saved?.rootKey == 24 && saved?.sampleName == "Fat Kick" && saved.flatMap { $0.sampleFile }.map {
            FileManager.default.fileExists(atPath: QuickSamplerHost.audioFolder.appendingPathComponent($0).path) } == true,
              "R DROP: the new Quick Sampler must hold a copy of the sound, mapped from C1")
        // Undo and automation on the new Quick Sampler.
        if let id, let inst = s.project.track(id)?.instrument {
            s.select(id)
            let qs = s.engine.stockInstance(for: inst.instanceID) as? QuickSamplerInstance
            check(qs != nil, "R QUICK SAMPLER: the track's instrument must be a Quick Sampler")
            qs?.update("Cutoff", { QSFormat.hz($0.cutoff) }) { $0.filterOn = true; $0.cutoff = 500 }
            check(QuickSamplerStock.patch(from: s.project.track(id)?.instrument?.auState).cutoff == 500,
                  "R QUICK SAMPLER: a face edit must reach the project (saved, undoable)")
            s.undo()
            check(qs?.patch.cutoff == 20_000 && qs?.patch.filterOn == false, "R QUICK SAMPLER: Undo must put the face back")
            s.redo()
            check(qs?.patch.cutoff == 500, "R QUICK SAMPLER: Redo must bring the edit back")
            qs?.beginGesture()
            qs?.update("Volume", { QSFormat.db($0.volume) }) { $0.volume = -3 }
            qs?.update("Volume", { QSFormat.db($0.volume) }) { $0.volume = -6 }
            qs?.endGesture()
            s.undo()
            check(qs?.patch.volume == 0, "R QUICK SAMPLER: one knob turn must be one undo step")
            let targets = s.project.track(id)?.automationTargets ?? []
            check(targets.contains(.parameter(instance: inst.instanceID, id: ParameterID("qs.cutoff"))),
                  "R QUICK SAMPLER: Cutoff must be offered as an automation lane")
            if let t = s.project.track(id) {
                let target = AutomationTarget.parameter(instance: inst.instanceID, id: ParameterID("qs.cutoff"))
                check(target.range(in: t) == 20...20_000 && target.label(in: t).contains("CUTOFF"),
                      "R QUICK SAMPLER: the Cutoff lane must have Cutoff's range and name")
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
            var ev = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 24, b2: 100)]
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
            check(quiet < loud / 1000, "R QUICK SAMPLER: a Volume lane at -60 dB must turn the sampler down, and removing the lane must undo it")
        }
        let synth = PluginSource.auv3(AUv3Component(type: 0x61756D75, subType: 0x54657374, manufacturer: 0x54657374, name: "Drop Synth", manufacturerName: "Tester"))
        let count = s.project.tracks.count
        s.headerDrop(DragPayload(kind: .plugin, source: synth, pluginKind: .instrument), onTrack: s.project.tracks.first?.id, at: .zero)
        check(s.project.tracks.count == count + 1 && s.project.tracks.last?.instrument?.source == synth,
              "R DROP: an AUv3 instrument on the track headers must make a new track with that instrument")
        s.drop(payload, onTrack: nil, atBeat: 8)
        let audio = s.project.tracks.last
        check(audio?.kind == .audio && audio?.regions.first?.startBeats == 8, "R DROP: a sound on the arrangement's empty space must make a new audio track with the clip at the drop beat")
    }
}
