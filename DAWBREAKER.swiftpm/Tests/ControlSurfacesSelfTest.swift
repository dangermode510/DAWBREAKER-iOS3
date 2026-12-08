// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: control surfaces (R CONTROL SURFACES)
//
// The pure protocols (Model/ControlSurfaces.swift, Model/SurfaceCodecs.swift, Model/SurfaceEncoder.swift)
// and the MIDI-thread router (Engine/ControlSurfaceIO.swift), byte by byte. Runs on the iPad
// (SelfTest) and on Linux (tools/controlsurfaces/check.sh). The session half (a whole song) is
// iPad-only, below.

enum ControlSurfacesSelfTest {
    static func config(_ id: String) -> SurfaceConfig {
        var c = SurfaceConfig(modelID: id); c.input = "PORT"; return c
    }

    static func decode(_ id: String, _ bytes: [UInt8], learned: [LearnedBinding] = []) -> (inputs: [SurfaceInput], passed: [MIDIMessage]) {
        var c = config(id); c.bindings = learned
        var d = SurfaceDecoder(c)
        var parser = MIDIByteParser()
        var inputs: [SurfaceInput] = []
        var passed: [MIDIMessage] = []
        var sysex: [[UInt8]] = []
        let messages = parser.consume(bytes, system: { _ in }, sysex: { sysex.append($0) })
        for s in sysex { d.decode(sysex: s, into: &inputs) }
        for m in messages where !d.decode(m, into: &inputs) { passed.append(m) }
        return (inputs, passed)
    }

    static func state(strips: Int, _ edit: (inout SurfaceState) -> Void = { _ in }) -> SurfaceState {
        var s = SurfaceState()
        s.strips = (0..<strips).map { i in
            var st = SurfaceStrip(); st.exists = true; st.name = "Track \(i + 1)"; st.value = "C"; st.fader = 0.75; st.ring = 0.5
            return st
        }
        edit(&s)
        return s
    }

    static func run(_ check: (Bool, String) -> Void) {
        // The catalogue: every model has a unique id and its protocol's strips.
        let ids = SurfaceCatalog.models.map(\.id)
        check(Set(ids).count == ids.count && SurfaceCatalog.models.count >= 19, "R CONTROL SURFACES: every model listed once")

        // Mixer protocol: buttons are notes, faders pitch bend, knobs sign-bit CCs, jog CC 60.
        let mx = decode("mixer8", [0x90, 0x10, 0x7F, 0x90, 0x10, 0x00, 0x90, 0x5E, 0x7F, 0xE2, 0x7F, 0x7F, 0xB0, 0x13, 0x43,
                                    0xB0, 0x3C, 0x01, 0x90, 0x69, 0x7F, 0xE8, 0x00, 0x00, 0x90, 0x02, 0x7F])
        check(mx.inputs == [.strip(.mute, strip: 0, down: true), .strip(.mute, strip: 0, down: false), .button(.play, down: true),
                            .fader(strip: 2, value: 1), .knob(strip: 3, delta: -3), .jog(1), .touch(strip: 1, down: true),
                            .fader(strip: SurfaceInput.master, value: 0), .strip(.arm, strip: 2, down: true)] && mx.passed.isEmpty,
              "R CONTROL SURFACES: mixer protocol mute, play, faders, knob, jog, touch and arm read right; nothing plays")
        check(decode("mixer8x", [0x90, 0x5E, 0x7F]).inputs.isEmpty, "R CONTROL SURFACES: an extender has no transport")
        // The handshake: the unit's challenge is answered with its serial and the four answer bytes.
        let challenge: [UInt8] = [0xF0, 0, 0, 0x66, 0x14, 0x01, 1, 2, 3, 4, 5, 6, 7, 0x10, 0x20, 0x30, 0x01, 0xF7]
        if case .reply(let r)? = decode("mixer8", challenge).inputs.first {
            check(r.count == 18 && Array(r[0..<13]) == [0xF0, 0, 0, 0x66, 0x14, 0x02, 1, 2, 3, 4, 5, 6, 7]
                  && Array(r[13..<17]) == SurfaceDecoder.challengeAnswer([0x10, 0x20, 0x30, 0x01]) && r.last == 0xF7
                  && r[13..<17].allSatisfy { $0 < 0x80 },
                  "R CONTROL SURFACES: the mixer handshake is answered with the serial and four 7-bit bytes")
        } else {
            check(false, "R CONTROL SURFACES: the mixer handshake is answered")
        }

        // Console protocol: zone then port; faders high then low; knobs offset from 0x40; ping reply.
        let cs = decode("console8", [0xB0, 0x0F, 0x04, 0xB0, 0x2F, 0x43, 0xB0, 0x0F, 0x0E, 0xB0, 0x2F, 0x44, 0xB0, 0x0F, 0x02, 0xB0, 0x2F, 0x40,
                                      0xB0, 0x01, 0x7F, 0xB0, 0x21, 0x7F, 0xB0, 0x42, 0x02, 0xB0, 0x0D, 0x43, 0x90, 0x00, 0x7F,
                                      0xB0, 0x0F, 0x18, 0xB0, 0x2F, 0x45])
        check(cs.inputs == [.strip(.solo, strip: 4, down: true), .button(.play, down: true), .touch(strip: 2, down: true),
                            .fader(strip: 1, value: 1), .knob(strip: 2, delta: -2), .jog(3), .online, .button(.autoTouch, down: true)],
              "R CONTROL SURFACES: console protocol solo, play, touch, fader, knob, jog, ping and automation read right")

        // 24-fader native mode: buttons on channel 2 by region / index / number; 10-bit faders.
        let w = decode("wide24", [0xB1, 0x2B, 0x7F, 0xB1, 0x78, 0x7F, 0xB0, 0x09, 0x7F, 0xB0, 0x29, 0x70, 0xB0, 0x45, 0x42])
        check(w.inputs == [.strip(.mute, strip: 10, down: true), .button(.play, down: true), .fader(strip: 9, value: 1),
                           .knob(strip: 5, delta: -2)], "R CONTROL SURFACES: 24-fader native strip 11 mute, play, fader 10, knob 6")

        // 32-channel desk.
        let d = decode("desk32", [0xBF, 0x1F, 0x7F, 0xBD, 0x45, 0x7F, 0xBE, 0x4C, 0x7F, 0xBF, 0x60, 0x7F, 0xBD, 0x21, 0x7F])
        check(d.inputs == [.fader(strip: 31, value: 1), .strip(.solo, strip: 5, down: true), .button(.play, down: true), .jog(-1),
                           .strip(.arm, strip: 1, down: true)], "R CONTROL SURFACES: 32-channel desk fader 32, solo 6, play, jog, arm 2")

        // Grids: three layouts land on the same pads and buttons.
        check(decode("grid-x", [0x90, 11, 0x64]).inputs == [.pad(row: 0, column: 0, velocity: 100)]
              && decode("grid-x", [0x90, 0x58, 0x40]).inputs == [.pad(row: 7, column: 7, velocity: 64)]
              && decode("grid-x", [0xB0, 0x59, 0x7F]).inputs == [.button(.play, down: true)]
              && decode("grid-x", [0xB0, 0x5F, 0x7F]).inputs == [.button(.gridMix, down: true)]
              && decode("grid-2", [0xB0, 0x68, 0x7F]).inputs == [.button(.up, down: true)]
              && decode("grid-2", [0x90, 0x13, 0x7F]).inputs == [.button(.returnToStart, down: true)]
              && decode("grid-1", [0x90, 0x70, 0x7F]).inputs == [.pad(row: 0, column: 0, velocity: 127)]
              && decode("grid-1", [0x90, 0x08, 0x7F]).inputs == [.button(.play, down: true)],
              "R CONTROL SURFACES: grid pads and round buttons read right on all three layouts")

        // Pad keyboard: native SysEx is the surface's; its keys still play.
        let pk = decode("padkeys", [0xF0, 0x42, 0x40, 0x6E, 0x00, 0x44, 0x02, 0x7F, 0xF7, 0x90, 60, 100,
                                    0xF0, 0x42, 0x40, 0x6E, 0x00, 0x45, 0x43, 0x50, 0xF7, 0xF0, 0x42, 0x40, 0x6E, 0x00, 0x43, 0x08, 0x7E, 0xF7])
        check(pk.inputs == [.fader(strip: 2, value: 1), .strip(.select, strip: 3, down: true), .jog(-2)]
              && pk.passed == [MIDIMessage(status: 0x90, data1: 60, data2: 100)],
              "R CONTROL SURFACES: pad keyboard slider, pad and dial are the surface's; its keys still play")

        // Learned surface: learned controls are taken, everything else plays.
        let learned = [LearnedBinding(key: SurfaceKey(kind: 0xB0, channel: 0, number: 7), control: .fader(0)),
                       LearnedBinding(key: SurfaceKey(kind: 0xB0, channel: 0, number: 16), control: .knob(0), relative: true),
                       LearnedBinding(key: SurfaceKey(kind: 0x90, channel: 9, number: 36), control: .button(.play))]
        let l = decode("learned", [0xB0, 7, 127, 0xB0, 16, 0x7F, 0x99, 36, 100, 0x89, 36, 0, 0x90, 60, 100], learned: learned)
        check(l.inputs == [.fader(strip: 0, value: 1), .knob(strip: 0, delta: -1), .button(.play, down: true), .button(.play, down: false)]
              && l.passed == [MIDIMessage(status: 0x90, data1: 60, data2: 100)],
              "R CONTROL SURFACES: a learned surface takes its learned controls only")
        check(SurfaceDecoder.relative(0x01) == 1 && SurfaceDecoder.relative(0x7F) == -1 && SurfaceDecoder.relative(0x41) == -1
              && SurfaceDecoder.relative(0x43) == -3, "R CONTROL SURFACES: both kinds of relative knob read right")

        // Encoders: a quiet song sends nothing; one change sends one message.
        let mixerC = config("mixer8")
        let s0 = state(strips: 8)
        let first = SurfaceEncoder.frame(mixerC, old: nil, new: s0, touched: [], tick: 1)
        check(first.contains { $0.count == 64 && $0[5] == 0x12 && $0[6] == 0 } && first.contains { $0 == [0xE0, 0x7F, 0x5F] },
              "R CONTROL SURFACES: the first frame writes the display and puts the faders where the song has them")
        check(SurfaceEncoder.frame(mixerC, old: s0, new: s0, touched: [], tick: 2).isEmpty, "R CONTROL SURFACES: nothing changed, nothing sent")
        var s1 = s0; s1.strips[3].mute = true
        check(SurfaceEncoder.frame(mixerC, old: s0, new: s1, touched: [], tick: 2) == [[0x90, 0x13, 0x7F]], "R CONTROL SURFACES: a mute lights only its key")
        var s2 = s0; s2.strips[1].fader = 0.5
        check(SurfaceEncoder.frame(mixerC, old: s0, new: s2, touched: [1], tick: 2).isEmpty
              && SurfaceEncoder.frame(mixerC, old: s0, new: s2, touched: [], tick: 2).count == 1,
              "R CONTROL SURFACES: a fader under the hand is never moved")
        var s3 = s0; s3.timecode = "  2.1.1.000"
        let tc = SurfaceEncoder.frame(mixerC, old: s0, new: s3, touched: [], tick: 2)
        check(tc.contains([0xB0, 0x45, 0x72]) && tc.allSatisfy { $0[0] == 0xB0 && (0x40...0x49).contains($0[1]) },
              "R CONTROL SURFACES: the timecode display shows bar 2 with its dot")
        check(SurfaceEncoder.mixerRing(s0.strips[0]) == 0x16, "R CONTROL SURFACES: pan centre lights the ring's middle")

        let consoleC = config("console8")
        let cf = SurfaceEncoder.frame(consoleC, old: s0, new: s1, touched: [], tick: 20)
        check(cf == [[0x90, 0x00, 0x00], [0xB0, 0x0C, 0x03], [0xB0, 0x2C, 0x42]], "R CONTROL SURFACES: console ping each second; a mute is zone then port")
        check(SurfaceEncoder.consoleDigits("  2.1.1.000") == [0, 0, 0, 0x11, 0x11, 0x12, 0, 0],
              "R CONTROL SURFACES: console timecode digits right to left with dots")
        check(SurfaceEncoder.consoleMeter(1) == 12 && SurfaceEncoder.consoleMeter(0) == 0 && SurfaceEncoder.consoleMeter(50.0 / 60) == 7,
              "R CONTROL SURFACES: console meter steps follow its dB scale")

        let gridC = config("grid-x")
        var g0 = state(strips: 8); g0.strips[0].mute = true
        let gf = SurfaceEncoder.frame(gridC, old: nil, new: g0, touched: [], tick: 1)
        check(gf.contains([0x90, 51, SurfaceEncoder.Pad.orange.rawValue]) && gf.contains([0xB0, 95, SurfaceEncoder.Pad.white.rawValue]),
              "R CONTROL SURFACES: grid mixer page lights mute 1 orange and its page button")
        check(SurfaceEncoder.greeting(gridC) == [[0xF0, 0x00, 0x20, 0x29, 0x02, 0x0C, 0x0E, 0x01, 0xF7]], "R CONTROL SURFACES: the grid switches to its programmer layout")
        check(SurfaceEncoder.keyNote(row: 0, column: 0, root: 2, scale: [0, 2, 3, 5, 7, 8, 10], octave: 1) == 50
              && SurfaceEncoder.keyNote(row: 0, column: 7, root: 2, scale: [0, 2, 3, 5, 7, 8, 10], octave: 1) == 62
              && SurfaceEncoder.keyNote(row: 1, column: 0, root: 2, scale: [0, 2, 3, 5, 7, 8, 10], octave: 1) == 55,
              "R CONTROL SURFACES: grid keys play the song's scale, rows a fourth apart")

        var light = config("recordlight"); light.lightKind = 0xB0; light.lightNumber = 20
        var r1 = SurfaceState(); r1.recording = true
        check(SurfaceEncoder.frame(light, old: SurfaceState(), new: r1, touched: [], tick: 1) == [[0xB0, 20, 0x7F]]
              && SurfaceEncoder.frame(light, old: r1, new: SurfaceState(), touched: [], tick: 1) == [[0xB0, 20, 0x00]],
              "R CONTROL SURFACES: the recording light turns on and off with recording")

        var lc = config("learned"); lc.bindings = learned
        var l1 = state(strips: 16); l1.lights = [.play]
        check(SurfaceEncoder.frame(lc, old: state(strips: 16), new: l1, touched: [], tick: 1) == [[0x99, 36, 127]],
              "R CONTROL SURFACES: a learned button's light is sent on its own message")

        check(SurfaceMath.timecode(beats: 4.5, beatsPerBar: 4) == "  2.1.3.000" && SurfaceMath.short("Lead Vocal", 6).count == 6
              && SurfaceMath.fit("ü", 2) == "? ", "R CONTROL SURFACES: timecode text, names squeezed, plain ASCII only")

        // The router: a surface's port is taken; others pass; learning takes the next press.
        let router = ControlSurfaceRouter()
        var mixer = config("mixer8"); mixer.input = "Mixer"
        var learnC = config("learned"); learnC.input = "Box"
        router.configure([mixer, learnC], learning: nil)
        let keys = [MIDIMessage(status: 0x90, data1: 60, data2: 100)]
        check(router.take(port: "Keyboard", messages: keys, sysex: []) == keys && router.take(port: "Mixer", messages: keys, sysex: []).isEmpty
              && router.take(port: "Box", messages: keys, sysex: []) == keys && !router.owns("Keyboard") && router.owns("Mixer"),
              "R CONTROL SURFACES: the surface's port is taken, other ports and unlearned controls play")
        router.configure([mixer, learnC], learning: learnC.id)
        check(router.take(port: "Box", messages: keys, sysex: []).isEmpty && router.take(port: "Box", messages: keys, sysex: []) == keys,
              "R CONTROL SURFACES: learning takes the next press only")
    }
}

@MainActor extension SelfTest {
    static func controlSurfaceRegressions(_ check: (Bool, String) -> Void) {
        ControlSurfacesSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SURFACES-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let saved = s.surfaceHub.configs
        defer { s.surfaceHub.configs = saved; SurfaceStore.save(saved) }
        s.surfaceHub.configs = []
        s.addSurface("mixer8")
        guard let c = s.surfaceHub.configs.first, let first = s.surfaceChannels.first else {
            check(false, "R CONTROL SURFACES: a surface is added and the song has a track"); return
        }
        s.surfaceDelivered(.inputs(c.id, [.fader(strip: 0, value: LongFader.position(forDecibels: -6))]))
        check(abs((s.project.track(first.id)?.faderDecibels ?? 0) + 6) < 0.01, "R CONTROL SURFACES: fader 1 sets track 1 to −6 dB")
        s.surfaceDelivered(.inputs(c.id, [.strip(.mute, strip: 0, down: true)]))
        check(s.project.track(first.id)?.mute == true, "R CONTROL SURFACES: mute 1 mutes track 1")
        s.surfaceDelivered(.inputs(c.id, [.knob(strip: 0, delta: 10)]))
        check(abs((s.project.track(first.id)?.pan ?? 0) - 0.2) < 0.02, "R CONTROL SURFACES: knob 1 turns track 1's pan right")
        s.surfaceDelivered(.inputs(c.id, [.button(.cycle, down: true)]))
        check(s.project.transport.loopEnabled, "R CONTROL SURFACES: Cycle turns cycle on")
        let st = s.surfaceState(c)
        check(st.strips.first?.name == first.name && st.strips.first?.mute == true && st.lights.contains(.cycle),
              "R CONTROL SURFACES: the surface shows track 1's name, mute and Cycle")
        s.removeSurface(c.id)
        check(s.surfaceHub.configs.isEmpty, "R CONTROL SURFACES: Remove takes it away")
    }
}
