// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: a keyboard's transport buttons (R TRANSPORT BUTTONS)
//
// The pure map (Model/TransportButtons.swift), the byte parser's SysEx (Engine/MIDIByteParser.swift)
// and the MIDI-thread router (Engine/TransportButtonRouter.swift). Runs on the iPad (SelfTest) and
// on Linux (tools/transportbuttons/check.sh).

enum TransportButtonsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let map = TransportButtonMap.standard

        // MIDI Machine Control: any device number, the five buttons.
        func mmc(_ device: UInt8, _ command: UInt8) -> [UInt8] { [0xF0, 0x7F, device, 0x06, command, 0xF7] }
        let mmcButtons: [(UInt8, TransportButton)] = [(0x05, .rewind), (0x04, .forward), (0x01, .stop), (0x02, .play), (0x06, .record)]
        check(mmcButtons.allSatisfy { c, b in
            [UInt8(0x7F), UInt8(0x00), UInt8(0x10)].allSatisfy { d in
                TransportButtonRules.heard(sysex: mmc(d, c)).flatMap { map.button(for: $0.trigger) } == b
            }
        }, "R TRANSPORT BUTTONS: MMC rewind / forward / stop / play / record press their keys, from any device number")
        check(TransportButtonRules.heard(sysex: [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7]) == nil
              && TransportButtonRules.heard(sysex: [0xF0, 0x7F, 0x7F, 0x07, 0x01, 0xF7]) == nil
              && TransportButtonRules.heard(sysex: [0xF0, 0x7F, 0x7F, 0x06]) == nil,
              "R TRANSPORT BUTTONS: an identity request, an MMC response and a cut-off message are not transport")

        // Transport CC map: 115–119 on any channel; 64 and up presses, the release is swallowed.
        let ccButtons: [(UInt8, TransportButton)] = [(115, .rewind), (116, .forward), (117, .stop), (118, .play), (119, .record)]
        check(ccButtons.allSatisfy { n, b in
            (0..<16).allSatisfy { ch in
                let h = TransportButtonRules.heard(status: 0xB0 | UInt8(ch), data1: n, data2: 127)
                return h?.isPress == true && h.flatMap { map.button(for: $0.trigger) } == b
            }
        }, "R TRANSPORT BUTTONS: CC 115–119 press rewind / forward / stop / play / record on every channel")
        let release = TransportButtonRules.heard(status: 0xB0, data1: 118, data2: 0)
        check(release?.isPress == false && release.flatMap { map.button(for: $0.trigger) } == .play,
              "R TRANSPORT BUTTONS: a button's release (value 0) is the same control but not a press")
        check(TransportButtonRules.heard(status: 0xB0, data1: 1, data2: 127).flatMap { map.button(for: $0.trigger) } == nil
              && TransportButtonRules.heard(status: 0x90, data1: 60, data2: 100).flatMap { map.button(for: $0.trigger) } == nil
              && TransportButtonRules.heard(status: 0xE0, data1: 0, data2: 64) == nil,
              "R TRANSPORT BUTTONS: the mod wheel, keys and pitch bend are not transport")
        check(map.triggers(for: .capture).isEmpty, "R TRANSPORT BUTTONS: nothing presses Capture until a button is learned")
        var off = map; off.enabled = false
        check(off.button(for: .cc(118)) == nil && off.button(for: .machine(2)) == nil, "R TRANSPORT BUTTONS: switched off, nothing presses a key")

        // Learning: a button moves to its new key; Clear and Reset.
        var m = map
        m.learn(.note(channel: 9, number: 36), for: .capture)
        m.learn(.cc(118), for: .capture)
        check(m.button(for: .note(channel: 9, number: 36)) == .capture && m.button(for: .cc(118)) == .capture
              && !m.triggers(for: .play).contains(.cc(118)), "R TRANSPORT BUTTONS: a learned button presses only its new key")
        m.learn(.realtime(0xFC), for: .capture)
        check(m.button(for: .realtime(0xFC)) == .capture && TransportButtonRules.heard(realtime: 0xFC)?.trigger == .realtime(0xFC)
              && TransportButtonRules.heard(realtime: 0xF8) == nil, "R TRANSPORT BUTTONS: a MIDI Stop byte can be learned; the clock never")
        m.clear(.capture)
        check(m.triggers(for: .capture).isEmpty, "R TRANSPORT BUTTONS: Clear empties a key")
        m.reset()
        check(m == TransportButtonMap.standard, "R TRANSPORT BUTTONS: Reset puts the standard map back")
        var learned = map
        learned.learn(.program(channel: 0, number: 4), for: .capture)
        let data = try? JSONEncoder().encode(learned)
        check(data.flatMap { try? JSONDecoder().decode(TransportButtonMap.self, from: $0) } == learned, "R TRANSPORT BUTTONS: the map saves and loads")

        // The byte parser hands complete short SysEx over and keeps the notes around it whole.
        do {
            var parser = MIDIByteParser()
            var sysex: [[UInt8]] = []
            let notes = parser.consume([0x90, 60, 100] + mmc(0x7F, 0x02) + [0x80, 60, 0], system: { _ in }, sysex: { sysex.append($0) })
            check(notes == [MIDIMessage(status: 0x90, data1: 60, data2: 100), MIDIMessage(status: 0x80, data1: 60, data2: 0)]
                  && sysex == [mmc(0x7F, 0x02)], "R TRANSPORT BUTTONS: MMC Play arrives whole between two notes")
            var direct = MIDIByteParser()
            var directNotes: [MIDIMessage] = []
            var directSysEx: [[UInt8]] = []
            let packet: [UInt8] = [0x90, 60, 100] + mmc(0x7F, 0x02) + [0x80, 60, 0]
            packet.withUnsafeBufferPointer { bytes in
                direct.consume(bytes, message: { directNotes.append($0) }, system: { _ in },
                               sysex: { directSysEx.append($0) })
            }
            check(directNotes == notes && directSysEx == sysex,
                  "R TRANSPORT BUTTONS: borrowed CoreMIDI packet bytes parse like owned bytes")
            var split = MIDIByteParser()
            var got: [[UInt8]] = []
            _ = split.consume([0xF0, 0x7F, 0x7F], system: { _ in }, sysex: { got.append($0) })
            _ = split.consume([0x06, 0x05, 0xF7], system: { _ in }, sysex: { got.append($0) })
            check(got == [mmc(0x7F, 0x05)], "R TRANSPORT BUTTONS: MMC split across two packets still arrives")
            var long = MIDIByteParser()
            var dumps = 0
            let after = long.consume([0xF0] + [UInt8](repeating: 0x11, count: 300) + [0xF7, 0x90, 64, 90], system: { _ in }, sysex: { _ in dumps += 1 })
            check(dumps == 0 && after == [MIDIMessage(status: 0x90, data1: 64, data2: 90)], "R TRANSPORT BUTTONS: a long SysEx dump is skipped; the note after it plays")
        }

        // The router: transport messages never reach an instrument; other messages pass.
        let router = TransportButtonRouter()
        router.configure(map: map, learning: nil)
        check(router.take(status: 0xB0, data1: 117, data2: 127) && router.take(status: 0xB0, data1: 117, data2: 0)
              && !router.take(status: 0x90, data1: 60, data2: 100) && !router.take(status: 0xB0, data1: 64, data2: 127),
              "R TRANSPORT BUTTONS: Stop's press and release are taken; keys and the pedal still play")
        router.configure(map: map, learning: .capture)
        check(router.take(status: 0x90, data1: 60, data2: 100) && !router.take(status: 0x90, data1: 61, data2: 100),
              "R TRANSPORT BUTTONS: learning takes the next press only")
    }
}

@MainActor extension SelfTest {
    static func transportButtonRegressions(_ check: (Bool, String) -> Void) {
        TransportButtonsSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-TRANSPORTBUTTONS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let saved = s.transportButtons
        defer {
            s.transportButtons = saved
            TransportButtonStore.save(saved)
        }

        // Learn a pad onto Capture from Settings, as the router hands it over.
        s.learnTransportButton(.capture)
        check(s.transportLearning == .capture, "R TRANSPORT BUTTONS: LEARN waits on Capture")
        s.transportButtonDelivered(.learned(.note(channel: 9, number: 40), .capture))
        check(s.transportLearning == nil && s.transportButtons.button(for: .note(channel: 9, number: 40)) == .capture,
              "R TRANSPORT BUTTONS: the pressed pad now runs Capture")
        check(TransportButtonStore.load().button(for: .note(channel: 9, number: 40)) == .capture, "R TRANSPORT BUTTONS: learned buttons are kept for every project")

        // A Capture press with nothing played leaves the song alone (no take, no new region).
        let regions = s.project.tracks.reduce(0) { $0 + $1.regions.count }
        s.transportButtonDelivered(.press(.capture))
        check(!s.takeInProgress && s.project.tracks.reduce(0) { $0 + $1.regions.count } == regions,
              "R TRANSPORT BUTTONS: Capture with nothing played adds nothing")
        s.resetTransportButtons()
        check(s.transportButtons == TransportButtonMap.standard, "R TRANSPORT BUTTONS: RESET from Settings")
    }
}
