// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - Self-test (debug builds)
//
// Swift Playgrounds cannot run a test target, so the core rules are checked at launch in
// debug builds and any failure is printed to the console (and shown in Settings as the
// last self-test result). Release builds skip it. The same checks are what the brief's
// "required verification" list asks for at the model/engine level:
//   fresh tracks are 0/8; eight load, a ninth is refused; reorder keeps instance IDs;
//   duplicates are independent; save/restore round-trips; undo restores; the parameter map
//   round-trips; the engine renders a known tone at the right level through a rack.

enum SelfTest {
    static var lastReport: String = "not run"

    struct Report {
        var passed = 0
        var failures: [String] = []
        var total: Int { passed + failures.count }
        var summary: String { failures.isEmpty ? "ALL \(total) CHECKS PASSED" : "\(failures.count) OF \(total) CHECKS FAILED" }
    }

    /// What the self-test cannot check, because it needs a screen, ears or hands. These are
    /// listed in Settings next to the result so they are tested by a person on the iPad.
    static let manualChecks: [String] = [
        "Playhead and track meters move after 5 s stopped, then Space",
        "Docks: Tracks · Editor · Plug-ins · Mixer · buttons · Play Surfaces; all open together, each resizes, the arrangement stays visible",
        "Launch opens on the Projects page (tapes); Start fresh after a recovery prompt goes there too",
        "E, P, B, X open and close at Logic's sizes and slide in from the bottom; Play Surfaces stays under the buttons",
        "Piano roll: drag a note (or a selection) by its body to move it on the snap; drag empty grid to select; tap adds a note under the finger",
        "Left side: Library and Inspector swap in one spot; Fader/VU opens beside it; dragging wider stops before the arrangement is covered",
        "A plug-in window opens in the Plug-ins dock; ⤢ goes full screen, ⤡ comes back (AUv3 view moves both ways); ‹ PLUG-INS closes",
        "Console E panel: knobs, keys, lamps, meters and fader sit on the art",
        "MIDI take with count-in: first note on bar 1 kept, held notes not cut, no double notes",
        "Adding an AUv3 instrument or effect: no crash, it loads and makes sound",
        "Red Clip panel: knobs, keys, readouts, meters and the screen sit on the art and move with the sound",
        "Hold the bar above a rack face: faces wiggle; drag one by its bar to a new place; DONE ends it"
    ]

    /// Debug builds run it once at launch (console output); every build can run it from
    /// Settings › SELF-TEST. Main thread: the session checks build a real Session.
    static func runInBackground() {
        guard _isDebugAssertConfiguration() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let report = MainActor.assumeIsolated { runReport() }
            if report.failures.isEmpty {
                print("DAWBREAKER self-test: \(report.summary)")
            } else {
                print("DAWBREAKER self-test FAILED:\n" + report.failures.map { "  • " + $0 }.joined(separator: "\n"))
            }
        }
    }

    @MainActor static func run() -> [String] { runReport().failures }

    /// Main thread: the Session and the built-in plug-ins' face models live there.
    @MainActor static func runReport() -> Report {
        var report = Report()
        func check(_ condition: Bool, _ message: String) { if condition { report.passed += 1 } else { report.failures.append(message) } }
        defer { lastReport = report.failures.isEmpty ? report.summary : report.failures.joined(separator: "\n") }

        // Rack rules
        var rack = Rack()
        check(rack.slots.count == 8 && rack.loadedCount == 0, "fresh rack must be 0/8")
        check(rack.isValid, "fresh rack must be valid")
        let trim = TrimProcessor.descriptor.typeID
        for _ in 0..<8 { _ = try? rack.add(typeID: trim) }
        check(rack.loadedCount == 8 && rack.isFull, "eight effects must load")
        var ninthRefused = false
        do { try rack.add(typeID: trim) } catch Rack.RackError.full { ninthRefused = true } catch {}
        check(ninthRefused, "a ninth effect must be refused")
        check(rack.isValid, "eight distinct instance IDs required")
        let idsBefore = rack.loaded.map(\.instanceID)
        try? rack.move(from: 0, to: 7)
        let idsAfter = rack.loaded.map(\.instanceID)
        check(idsAfter.first == idsBefore[1] && idsAfter.last == idsBefore[0], "reorder must move the instance, not copy it")
        check(Set(idsAfter) == Set(idsBefore), "reorder must keep every instance ID")
        try? rack.remove(at: 3)
        check(rack.loadedCount == 7 && rack.slots[3] == nil, "remove must empty exactly that slot")
        var dupeRack = Rack()
        _ = try? dupeRack.add(typeID: trim)
        _ = try? dupeRack.add(typeID: trim)
        dupeRack.slots[0]?.parameters[TrimProcessor.P.input] = -6
        check(dupeRack.slots[1]?.parameters[TrimProcessor.P.input] == 0, "duplicate instances must not share parameters")
        var unknownRefused = false
        do { try dupeRack.load(typeID: "danger.does-not-exist", into: 2) } catch Rack.RackError.unknownEffect { unknownRefused = true } catch {}
        check(unknownRefused, "an unknown effect must not load as a pass-through")

        // Green slots are separate from blue ones and never count toward AUDIO FX n/8.
        var track = Track(name: "T", kind: .midi)
        let fakeMidi = PluginSource.auv3(AUv3Component(type: 0x61756D69, subType: 0x54657374, manufacturer: 0x44616E67, name: "Test MIDI", manufacturerName: "Danger Audio"))
        _ = try? track.midiRack.add(fakeMidi)
        check(track.midiRack.loadedCount == 1 && track.rack.loadedCount == 0, "MIDI FX must not occupy audio slots")
        var midiRefused = false
        do { try track.rack.add(fakeMidi) } catch Rack.RackError.unknownEffect { midiRefused = true } catch {}
        check(midiRefused, "a MIDI processor must be refused by the audio rack")
        let fakeInst = PluginSource.auv3(AUv3Component(type: 0x61756D75, subType: 0x53796E74, manufacturer: 0x44616E67, name: "Test Synth", manufacturerName: "Danger Audio"))
        track.instrument = InstrumentSlot(source: fakeInst)
        check(track.instrument?.displayName == "Test Synth", "instrument slot must hold the plug-in")
        check(Track(name: "B", kind: .bus).supportsInstrument == false, "buses must not take instruments")
        check(AUv3Component.fourCC(0x61756D75) == "aumu", "four-char codes must print")
        if let data = try? JSONEncoder().encode(track), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back == track, "a track with AUv3 slots must round-trip")
        } else {
            report.failures.append("track with AUv3 slots failed to encode/decode")
        }

        // Chain recall makes new instances
        let chain = ChainPreset(name: "T", rack: dupeRack)
        let recalled = chain.makeRack()
        check(recalled.loadedCount == 2, "chain recall must restore the modules")
        check(Set(recalled.loaded.map(\.instanceID)).isDisjoint(with: Set(dupeRack.loaded.map(\.instanceID))), "chain recall must mint new instance IDs")
        check(recalled.slots[0]?.parameters[TrimProcessor.P.input] == -6, "chain recall must keep parameter values")

        // Project save / restore round-trip
        var project = Project.new(name: "SelfTest")
        project.tracks[0].rack = dupeRack
        project.tracks[0].faderDecibels = -3.5
        project.tracks[1].testSignal = TestSignal(frequencyHz: 440, levelDecibels: -12)
        do {
            let data = try JSONEncoder().encode(project)
            let back = try ProjectStore.migrate(try JSONDecoder().decode(Project.self, from: data))
            check(back == project, "project must survive a JSON round-trip unchanged")
            if let json = String(data: data, encoding: .utf8) {
                check(json.contains("\"trim.input\""), "parameter values must save as named JSON keys")
            }
        } catch {
            report.failures.append("project encode/decode threw: \(error)")
        }

        // Parameter map
        let spec = ParameterSpec(id: "t.hz", label: "HZ", minimum: 20, maximum: 20000, defaultValue: 1000, unit: .hertz, taper: .logarithmic)
        check(abs(spec.denormalized(spec.normalized(632)) - 632) < 0.01, "log taper must round-trip")
        check(abs(spec.denormalized(0.5) - 632.46) < 0.5, "log taper midpoint must be the geometric middle")
        check(spec.clamped(.nan) == 1000, "NaN must clamp to the default")
        let toggle = ParameterSpec.toggle("t.on", label: "ON")
        check(toggle.clamped(0.7) == 1 && toggle.formatted(1) == "ON", "toggle must round and format")
        check(abs(LongFader.decibels(forPosition: LongFader.position(forDecibels: -7.3)) - -7.3) < 0.01, "fader curve must round-trip")
        check(LongFader.decibels(forPosition: 0) == -120, "fader bottom is -inf")

        // Engine: render a known tone through TRIM at -6 dB and measure the peak.
        let engine = AudioEngine()   // no audio session needed for an offline render
        var p = Project.new(name: "Render")
        p.tracks = [Track(name: "T", kind: .audio)]
        p.tracks[0].testSignal = TestSignal(frequencyHz: 1000, levelDecibels: 0)
        _ = try? p.tracks[0].rack.add(typeID: trim)
        p.tracks[0].rack.slots[0]?.parameters[TrimProcessor.P.output] = -6
        p.monitorLevel = 1
        engine.apply(p)
        let peak = engine.offlinePeak(frames: 48000)
        let expected = Gain.linear(fromDecibels: -6.0)
        check(abs(Double(peak) - expected) < 0.02, String(format: "TRIM at -6 dB must give a %.3f peak (got %.3f)", expected, peak))

        // Bypass must pass the dry signal at unity.
        p.tracks[0].rack.slots[0]?.bypassed = true
        engine.apply(p)
        let bypassPeak = engine.offlinePeak(frames: 48000)
        check(abs(Double(bypassPeak) - 1.0) < 0.02, String(format: "bypassed TRIM must pass unity (got %.3f)", bypassPeak))

        // Dry/Wet 50 % of a correlated -6 dB wet must be the linear average: (1 + 0.501)/2.
        p.tracks[0].rack.slots[0]?.bypassed = false
        p.tracks[0].rack.slots[0]?.dryWet = 0.5
        engine.apply(p)
        let halfPeak = engine.offlinePeak(frames: 48000)
        check(abs(Double(halfPeak) - (1 + expected) / 2) < 0.02, String(format: "50 %% dry/wet must be the linear mix (got %.3f)", halfPeak))

        // Mute must silence after the fade.
        p.tracks[0].mute = true
        engine.apply(p)
        let mutedPeak = engine.offlinePeak(frames: 48000, measureFrom: 24000)
        check(mutedPeak < 0.001, String(format: "muted track must be silent (got %.4f)", mutedPeak))

        regressions(check)
        return report
    }
}

// MARK: - Regression checks (one per bug fixed; they stay forever)

@MainActor extension SelfTest {
    static func regressions(_ check: (Bool, String) -> Void) {
        midiPlayerRegressions(check)
        consoleEPanelRegressions(check)
        consoleEMeteringRegressions(check)
        redClipPanelRegressions(check)
        sessionRegressions(check)
    }

    /// MIDI player: a rebuilt plan mid-play must not replay notes behind the playhead
    /// (recorded notes re-fired and cut the held note); notes a hair before the record start
    /// are kept on the start beat; count-in noodling is not recorded.
    static func midiPlayerRegressions(_ check: (Bool, String) -> Void) {
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
        defer { out.deallocate(); inbox.deallocate() }
        func noteOns(_ n: Int) -> Int { (0..<n).filter { out[$0].b0 & 0xF0 == 0x90 && out[$0].b2 > 0 }.count }
        var host = HostTiming(tempo: 120, beat: 0, playing: true, recording: false, sampleRate: 48000, valid: true, recordFromBeat: 0)
        let frames = 480    // 0.02 beat at 120 BPM / 48 kHz

        let planA = MidiPlan(events: [.init(beat: 0, pitch: 60, velocity: 100), .init(beat: 0.5, pitch: 60, velocity: 0),
                                      .init(beat: 2, pitch: 62, velocity: 100), .init(beat: 2.5, pitch: 62, velocity: 0)])
        let player = MidiTrackPlayer()
        let first = player.process(frames: frames, host: host, plan: planA, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
        check(noteOns(first) == 1, "R MIDI: the note on beat 1 must play once")
        // A note is recorded behind the playhead (beat 0.01) and the plan is rebuilt.
        let planB = MidiPlan(events: planA.events + [.init(beat: 0.01, pitch: 64, velocity: 100), .init(beat: 0.3, pitch: 64, velocity: 0)])
        host.beat = 0.02; host.frame = 480
        let second = player.process(frames: frames, host: host, plan: planB, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
        check(noteOns(second) == 0, "R MIDI: a rebuilt plan must not replay notes behind the playhead (got \(noteOns(second)) note-ons)")
        check((0..<second).allSatisfy { out[$0].b0 & 0xF0 != 0x80 }, "R MIDI: a rebuilt plan must not cut sounding notes")

        // A long recorded note must sound to its end. The engine works the block's beat out from
        // its frame; that rounds differently from adding the block length, and the player took
        // every mismatch (about 1 block in 3) for a jump and turned the note off.
        let held = MidiPlan(events: [.init(beat: 0, pitch: 60, velocity: 100), .init(beat: 8, pitch: 60, velocity: 0)])
        let longPlayer = MidiTrackPlayer()
        var offsBeforeEnd = 0, ons = 0
        var frameAt: Int64 = 0
        let sr = 48000.0, bpm = 97.0, block = 256
        while Double(frameAt) / sr * bpm / 60 < 7.9 {
            let h = HostTiming(tempo: bpm, beat: Double(frameAt) / sr * bpm / 60, playing: true, recording: false,
                               sampleRate: sr, valid: true, recordFromBeat: 0, frame: frameAt)
            let n = longPlayer.process(frames: block, host: h, plan: held, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
            for i in 0..<n {
                if out[i].b0 & 0xF0 == 0x90 && out[i].b2 > 0 { ons += 1 }
                if out[i].b0 & 0xF0 == 0x80 || (out[i].b0 & 0xF0 == 0x90 && out[i].b2 == 0) { offsBeforeEnd += 1 }
            }
            frameAt += Int64(block)
        }
        check(ons == 1 && offsBeforeEnd == 0, "R MIDI: a recorded note must play once and hold to its end (\(ons) note-ons, \(offsBeforeEnd) early note-offs)")

        // Piano roll: a touch anywhere inside a note's row finds that note's pitch (it used to
        // land one row low, so notes could not be grabbed to move them).
        var rowsOK = true
        for scroll in [72.0, 60.37, 36.5] {
            for p in [24, 48, 59, 60] {
                let top = RollGeometry.rowTop(p, scrollRows: scroll, rowHeight: 14)
                for d in [0.5, 1, 7, 13.5] where RollGeometry.pitch(forY: top + d, scrollRows: scroll, rowHeight: 14) != p { rowsOK = false }
            }
        }
        check(rowsOK, "R PIANO ROLL: a touch inside a note's row must find that row's pitch (grab / move / draw)")

        // Record: a note 0.1 beat before the record start is kept on the start beat.
        let rec = MidiTrackPlayer()
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100)
        host = HostTiming(tempo: 120, beat: 3.9, playing: true, recording: true, sampleRate: 48000, valid: true, recordFromBeat: 4)
        _ = rec.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
        var beats: [Double] = []
        rec.recordRing.drain { beats.append($0.beat) }
        check(beats == [4], "R RECORD: a note just before the downbeat must be kept on the first beat (got \(beats))")
        // …but playing two beats early in the count-in is not recorded.
        let early = MidiTrackPlayer()
        host.beat = 2
        _ = early.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
        var earlyBeats: [Double] = []
        early.recordRing.drain { earlyBeats.append($0.beat) }
        check(earlyBeats.isEmpty, "R RECORD: count-in playing must not be recorded")
    }

    /// Console E panel: every knob's printed scale maps values to angles and back.
    static func consoleEPanelRegressions(_ check: (Bool, String) -> Void) {
        for k in CEPanelLayout.knobs {
            let spec = k.parameter.spec
            let samples: [Float] = [spec.defaultValue, spec.minValue, spec.maxValue, (spec.minValue + spec.maxValue) / 2]
            for v in samples where !(k.outDetent && v < k.scale[1].0) {
                let back = CEPanelScale.value(for: CEPanelScale.angle(for: v, k), k)
                let ok = abs(back - v) <= max(abs(v) * 0.01, 0.01)
                check(ok, "R CONSOLE E: \(spec.name) \(v) must survive knob angle round-trip (got \(back))")
            }
            let a = CEPanelScale.angle(for: spec.defaultValue, k)
            check(a >= -136 && a <= 136, "R CONSOLE E: \(spec.name) default must sit on the printed sweep")
        }
        if let hpf = CEPanelLayout.knobs.first(where: { $0.parameter == .hpf }) {
            check(CEPanelScale.angle(for: 0, hpf) == -125, "R CONSOLE E: HPF OUT must sit at the OUT mark")
            check(CEPanelScale.value(for: -130, hpf) == 0, "R CONSOLE E: turning HPF fully left must give OUT")
        }
        check(CEPanelLayout.faderY(for: 0) == 1723, "R CONSOLE E: fader 0 dB must sit on the printed 0 mark")
        check(abs(CEPanelLayout.faderDB(for: CEPanelLayout.faderY(for: -7.3)) - -7.3) < 0.05, "R CONSOLE E: fader must round-trip")
        check(CEPanelLayout.buttons.count == 20 && CEPanelLayout.knobs.count == 21, "R CONSOLE E: every printed knob (21) and key (20) must be wired")
    }

    /// Console E in a chain: IN reads what the plug-ins before it send, OUT what it passes on.
    static func consoleEMeteringRegressions(_ check: (Bool, String) -> Void) {
        let engine = AudioEngine()
        var p = Project.new(name: "ConsoleE")
        p.tracks = [Track(name: "T", kind: .audio)]
        p.tracks[0].testSignal = TestSignal(frequencyHz: 1000, levelDecibels: 0)
        _ = try? p.tracks[0].rack.add(typeID: TrimProcessor.descriptor.typeID)
        p.tracks[0].rack.slots[0]?.parameters[TrimProcessor.P.output] = -6
        _ = try? p.tracks[0].rack.add(typeID: ConsoleEStock.descriptor.typeID)
        p.monitorLevel = 1
        engine.apply(p)
        _ = engine.offlinePeak(frames: 24000)
        guard let id = p.tracks[0].rack.slots[1]?.instanceID,
              let ce = engine.stockInstance(for: id) as? ConsoleEInstance,
              let m = ce.processor.meters.read() else {
            check(false, "R CONSOLE E: the built-in Console E must load in a rack and meter"); return
        }
        check(abs(m.inputL - -6.02) < 0.5, "R CONSOLE E: IN must read the signal after the plug-ins before it (−6 dB, got \(m.inputL))")
        check(abs(m.outputL - m.inputL) < 1, "R CONSOLE E: OUT at default settings must match IN (got \(m.outputL) vs \(m.inputL))")
    }

    /// Red Clip panel: knob scales, CEILING's full −36 … 0 range, every key wired, the linked
    /// Wet / Dry pair, and Red Clip holding its ceiling in a rack.
    static func redClipPanelRegressions(_ check: (Bool, String) -> Void) {
        for k in RCPanelLayout.knobs {
            for v in [k.lo, k.hi, (k.lo + k.hi) / 2] {
                let back = RCPanelLayout.value(RCPanelLayout.angle(v, k), k)
                check(abs(back - v) < 0.01, "R RED CLIP: \(k.name) \(v) must survive knob angle round-trip (got \(back))")
            }
        }
        if let ceiling = RCPanelLayout.knobs.first(where: { $0.name == "Ceiling" }) {
            check(RCPanelLayout.angle(-36, ceiling) == -135 && RCPanelLayout.angle(0, ceiling) == 135,
                  "R RED CLIP: CEILING must sweep the full −36 … 0 dB")
        }
        check(RCPanelLayout.knobs.count == 8 && RCPanelLayout.buttons.count == 17, "R RED CLIP: every printed knob (8) and key (17) must be wired")
        check(abs(RCPanelLayout.ladderY(for: -12) - 295) < 0.01 && abs(RCPanelLayout.ladderDB(at: 353) - -24) < 0.01,
              "R RED CLIP: meter LEDs must follow the printed scale")

        let face = FaceModel(isPlugin: true)
        let store = face.params
        for b in RCPanelLayout.buttons where !b.toggle {
            store[b.param] = b.value
            check(abs(store[b.param] - b.value) < 0.5, "R RED CLIP: \(b.label) must select its setting")
        }
        store[.mixUnlink] = 0
        store.mixerBinding(wet: true).wrappedValue = 70
        check(abs(store.mixerBinding(wet: false).wrappedValue - 30) < 0.01, "R RED CLIP: linked WET 70 % must show DRY 30 %")

        // In a rack, a 0 dBFS tone comes out at or under the −0.3 dBFS ceiling.
        let engine = AudioEngine()
        var p = Project.new(name: "RedClip")
        p.tracks = [Track(name: "T", kind: .audio)]
        p.tracks[0].testSignal = TestSignal(frequencyHz: 1000, levelDecibels: 0)
        _ = try? p.tracks[0].rack.add(typeID: RedClipStock.descriptor.typeID)
        p.monitorLevel = 1
        engine.apply(p)
        let peak = engine.offlinePeak(frames: 48000, measureFrom: 24000)
        check(peak > 0.5 && peak <= 0.975, String(format: "R RED CLIP: a 0 dBFS tone must come out under the −0.3 dBFS ceiling (got %.3f)", peak))
    }

    /// Session: drags reach the engine; an AUv3 added does not re-enter the engine forever;
    /// a plug-in window opens in the Plug-ins dock.
    static func sessionRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SelfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AudioEngine()
        let s = Session(engine: engine, store: ProjectStore(root: folder))

        // Clip moved by a drag plays where it was dropped.
        var t = Track(name: "M", kind: .midi)
        var r = Region(kind: .midi, name: "R", startBeats: 0, lengthBeats: 4)
        r.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100)]
        t.regions = [r]
        s.edit("Self-test track") { $0.tracks.append(t) }
        s.moveRegion(r.id, trackID: t.id, toBeat: 8, commit: false)     // finger moving
        s.moveRegion(r.id, trackID: t.id, toBeat: 8, commit: true)      // finger lifted
        let plan = engine.uiSnapshot?.tracks.first { $0.node.id == t.id }?.plan
        check(plan?.events.first?.beat == 8, "R CLIPS: a dragged clip must play where it was dropped (plays at \(plan?.events.first?.beat ?? -1))")
        s.undo()
        check(s.project.track(t.id)?.region(r.id)?.startBeats == 0, "R CLIPS: undo must put a dragged clip back")

        // Cycle range drawn by a drag reaches the engine.
        let gen = engine.uiSnapshot?.generation ?? 0
        s.setLoopRange(start: 8, end: 16, commit: false)
        s.setLoopRange(start: 8, end: 16, commit: true)
        check((engine.uiSnapshot?.generation ?? 0) > gen && s.project.transport.loopStartBeats == 8,
              "R CYCLE: a dragged cycle range must reach the engine")

        // Adding an AUv3 must not loop (the unit is registered once and reused).
        var audio = Track(name: "A", kind: .audio)
        let fx = PluginSource.auv3(AUv3Component(type: 0x61756678, subType: 0x54535431, manufacturer: 0x54535431, name: "Self-test FX", manufacturerName: "Nobody"))
        let slot = try? audio.rack.add(fx)
        s.edit("Self-test AUv3") { $0.tracks.append(audio) }
        let u1 = slot.flatMap { engine.unit(for: $0.instanceID) }
        engine.apply(s.project)
        let u2 = slot.flatMap { engine.unit(for: $0.instanceID) }
        check(u1 != nil && u1 === u2, "R AUV3: adding an AUv3 must register one unit and keep it")

        // Reordering the rack (hold-and-drag or ◀ ▶) moves the module itself, settings and all.
        var chain = Track(name: "C", kind: .audio)
        _ = try? chain.rack.add(typeID: TrimProcessor.descriptor.typeID)
        _ = try? chain.rack.add(typeID: TrimProcessor.descriptor.typeID)
        chain.rack.slots[0]?.parameters[TrimProcessor.P.output] = -9
        let firstID = chain.rack.slots[0]?.instanceID
        s.edit("Self-test chain") { $0.tracks.append(chain) }
        s.moveEffect(channelID: chain.id, from: 0, to: 1)
        let moved = s.project.track(chain.id)?.rack.slots[1]
        check(moved?.instanceID == firstID && moved?.parameters[TrimProcessor.P.output] == -9,
              "R RACK: reordering must move the module with its settings")

        // Left side: Library and Inspector share one spot (opening one replaces the other); the
        // Fader / VU strip opens beside it; together they never pass 45 % of the width.
        s.browserOpen = true; s.faderDockOpen = true
        s.inspectorOpen = true
        check(s.inspectorOpen && !s.browserOpen && s.faderDockOpen, "R LAYOUT: opening the Inspector must replace the Library (Fader stays)")
        s.browserOpen = true
        check(s.browserOpen && !s.inspectorOpen, "R LAYOUT: opening the Library must replace the Inspector")
        s.browserWidth = 2000
        for width in [1024.0, 1180, 1366] as [CGFloat] {
            let w = s.leftWidths(total: width)
            let used = w.browser + w.inspector + w.fader + 12
            check(used <= width * CGFloat(Session.leftSideMaxFraction) + 0.5,
                  "R LAYOUT: the left side must stay within 45 % of a \(Int(width)) pt screen (uses \(Int(used)))")
        }
        check(Session.clampSide(2000, minimum: 220, others: 64, total: 1366) <= 1366 * Session.leftSideMaxFraction - 64,
              "R LAYOUT: dragging the Library wider must stop at the 45 % limit")
        s.browserOpen = false; s.inspectorOpen = false; s.faderDockOpen = false

        // Lower docks: the border between two docks trades height; nothing goes under its minimum.
        s.editorOpen = true; s.pluginAreaOpen = true; s.mixerPaneOpen = true
        s.editorHeight = 300; s.pluginHeight = 260; s.mixerHeight = 400
        s.dragDockBorder(above: .plugins, dy: 50)        // border down: Editor grows, Plug-ins shrinks
        check(s.editorHeight == 350 && s.pluginHeight == 210, "R LAYOUT: a dock border must trade height between its two neighbours")
        s.dragDockBorder(above: .mixer, dy: -1000)       // border far up: Plug-ins stops at its minimum
        check(s.pluginHeight == Session.dockMinimum && s.mixerHeight == 400 + (210 - Session.dockMinimum),
              "R LAYOUT: a dock border must stop at the neighbour's minimum and conserve the total")
        s.editorOpen = false; s.pluginAreaOpen = false; s.mixerPaneOpen = false

        // Logic's sizes (13-inch iPad, centre column ≈ 830 pt).
        s.editorHeight = 564; s.pluginHeight = 216; s.mixerHeight = 564; s.playHeight = 364
        s.mixerPaneOpen = true
        check(s.dockLayout(column: 830)[.mixer] == 564, "R LOGIC: the Mixer alone must open at 564 pt")
        check(s.playSurfaceHeight(screen: 1024) <= 318, "R LOGIC: Play Surfaces must drop to ~316 pt while the Mixer is open")
        s.editorOpen = true
        let em = s.dockLayout(column: 830)
        let emRoom = 830 - Session.tracksMinimum - 2 * Session.dockBarHeight
        check(abs((em[.editor] ?? 0) - (em[.mixer] ?? 0)) < 0.5 && abs((em[.editor] ?? 0) + (em[.mixer] ?? 0) - emRoom) < 0.5,
              "R LOGIC: Editor + Mixer must share the room equally once the Tracks area is down to one row")
        s.editorOpen = false; s.pluginAreaOpen = true
        let bm = s.dockLayout(column: 830)
        check(bm[.plugins] == 216 && (bm[.mixer] ?? 0) < 564, "R LOGIC: the B strip must stay slim (216 pt) and the Mixer give way")
        s.pluginAreaOpen = false; s.mixerPaneOpen = false
        check(s.playSurfaceHeight(screen: 1024) == 364, "R LOGIC: Play Surfaces alone must open at 364 pt")

        // Plug-in windows open in the Plug-ins dock.
        s.pluginAreaOpen = false
        let win = UUID()
        s.openPluginWindow(win)
        check(s.pluginAreaOpen && s.openPluginWindows.last == win, "R DOCKS: a plug-in window must open in the Plug-ins dock")
        s.togglePluginWindowFullScreen()
        check(s.pluginWindowFullScreen, "R DOCKS: ⤢ must take the plug-in window full screen")
        s.togglePluginWindowFullScreen()
        check(!s.pluginWindowFullScreen, "R DOCKS: ⤡ must bring the plug-in window back to the dock")
        s.togglePluginWindowFullScreen()
        s.closePluginWindow(win)
        check(s.openPluginWindows.isEmpty && !s.pluginWindowFullScreen, "R DOCKS: ‹ PLUG-INS must close the plug-in window, full screen too")
    }
}

extension AudioEngine {
    /// Offline helper for the self-test: render `frames` through the current pending
    /// snapshot without an audio device and return the peak after `measureFrom`.
    func offlinePeak(frames: Int, measureFrom: Int = 4096) -> Float {
        let l = SampleBuffer(capacity: frames)
        let r = SampleBuffer(capacity: frames)
        renderOffline(frames: frames, outL: l.pointer, outR: r.pointer)
        var peak: Float = 0
        for i in min(measureFrom, frames - 1)..<frames {
            peak = max(peak, abs(l.pointer[i]), abs(r.pointer[i]))
        }
        return peak
    }
}
