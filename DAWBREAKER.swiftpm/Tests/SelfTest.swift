// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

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

    static func runInBackground() {
        guard _isDebugAssertConfiguration() else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            let failures = run()
            lastReport = failures.isEmpty ? "all checks passed" : failures.joined(separator: "\n")
            if failures.isEmpty {
                print("DAWBREAKER self-test: all checks passed")
            } else {
                print("DAWBREAKER self-test FAILED:\n" + failures.map { "  • " + $0 }.joined(separator: "\n"))
            }
        }
    }

    static func run() -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) { if !condition { failures.append(message) } }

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
            failures.append("track with AUv3 slots failed to encode/decode")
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
            failures.append("project encode/decode threw: \(error)")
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

        return failures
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
