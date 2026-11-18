// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: every send blends (Model/Session+Sends.swift, Model/Session+Controls.swift)
//
// R SENDS BLEND, through the same calls the send knobs, Quick Track's Create New Bus and the
// send menus make, and the engine's own render: a 1 kHz tone track that plays nowhere itself
// sends to four auxes (made one by one with Create New Bus), so what the speakers play is the
// sends alone. Every step is measured: each send turned up adds its share and never takes
// another away (a send turned on from -∞, which rebuilds the engine's graph, included); a send
// turned down takes away only its own share; Pre Fader, Post Fader and Post Pan sends add up
// together; and an aux that also sends into another aux still plays its own return.

@MainActor extension SelfTest {
    static func sendBlendRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SB-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var tone = Track(name: "SB TONE", kind: .audio)
        tone.testSignal = TestSignal(frequencyHz: 1000, levelDecibels: -12)
        let id = tone.id
        s.edit("SB setup") { p in
            p.tracks.append(tone)
            p.buses = []
            p.monitorLevel = 1
        }
        s.removeOutputAssignment(id)
        func peak() -> Double { Double(s.engine.offlinePeak(frames: 24_000, measureFrom: 12_000)) }
        func knob(_ bus: Int, _ level: Double) {
            // A send knob turned by hand: one gesture, several moves, landing on `level`.
            s.beginGesture()
            s.setSend(id, index: bus, level: level * 0.5)
            s.setSend(id, index: bus, level: level)
            s.endGesture(label: "Send")
        }
        func close(_ got: Double, _ want: Double) -> Bool { abs(got - want) <= max(0.02 * want, 1e-4) }

        // Four sends, each to a new aux (Quick Track › Sends › Create New Bus), then all at -∞.
        for _ in 0..<4 { s.sendToNewBus(id, slot: nil) }
        guard s.project.buses.count == 4, s.project.track(id)?.sendSlots == [0, 1, 2, 3] else {
            check(false, "R SENDS BLEND: Create New Bus must make four sends into four auxes"); return
        }
        for k in 0..<4 { knob(k, 0) }
        check(peak() < 1e-4, "R SENDS BLEND: with every send at -∞ and the track playing nowhere, nothing plays")

        // Send 1 alone sets the scale: what one unit of send level gives at the speakers.
        knob(0, 0.5)
        let unit = peak() / 0.5
        check(unit > 0.1, String(format: "R SENDS BLEND: send 1 alone must reach the speakers through aux 1 (%.4f)", unit * 0.5))
        guard unit > 0.1 else { return }

        // Turning sends 2, 3, 4 up from -∞, one by one: each adds its share; send 1 stays.
        var levels = [0.5, 0.0, 0.0, 0.0]
        for (k, level) in [(1, 0.8), (2, 0.3), (3, 0.6)] {
            knob(k, level)
            levels[k] = level
            let want = unit * levels.reduce(0, +)
            let got = peak()
            check(close(got, want), String(format: "R SENDS BLEND: turning send %d up must add aux %d to the others, never replace them (%.4f, want %.4f)",
                                            k + 1, k + 1, got, want))
        }
        // Moving send 2 up and down while the rest play: only its own share changes.
        for level in [1.0, 0.1, 0.65] {
            knob(1, level)
            levels[1] = level
            let want = unit * levels.reduce(0, +)
            let got = peak()
            check(close(got, want), String(format: "R SENDS BLEND: moving send 2 to %.2f must leave sends 1, 3 and 4 playing (%.4f, want %.4f)", level, got, want))
        }
        // Send 1 down to -∞: the other three keep playing.
        knob(0, 0)
        levels[0] = 0
        check(close(peak(), unit * levels.reduce(0, +)), "R SENDS BLEND: send 1 at -∞ must take away only aux 1")
        knob(0, 0.5)
        levels[0] = 0.5

        // Mixed modes: Pre Fader and Post Fader sends add up with Post Pan ones (the fader at
        // 0 dB and the pan centred, every mode gives the same level).
        s.setSendMode(id, index: 1, .preFader)
        s.setSendMode(id, index: 2, .postFader)
        let mixed = peak()
        check(close(mixed, unit * levels.reduce(0, +)),
              String(format: "R SENDS BLEND: Pre Fader, Post Fader and Post Pan sends must all add up (%.4f, want %.4f)", mixed, unit * levels.reduce(0, +)))
        // The fader down 6 dB: the Pre Fader send keeps its level, the others follow the fader.
        s.setFader(id, decibels: -6)
        let g: Double = Gain.linear(fromDecibels: -6)
        let wantFaded = unit * (levels[1] + g * (levels[0] + levels[2] + levels[3]))
        check(close(peak(), wantFaded), "R SENDS BLEND: with the fader down, Pre Fader sends keep their level and the rest follow, all summed")
        s.setFader(id, decibels: 0)

        // Aux into aux: aux 1 also sends into aux 4. Aux 4 then plays the track's send plus aux 1's.
        let auxOne = s.project.buses[0].id
        s.setSend(auxOne, index: 3, level: 0.5)
        let chained = unit * (levels.reduce(0, +) + levels[0] * 0.5)
        check(close(peak(), chained), "R SENDS BLEND: an aux sending into another aux must add to it; its own return keeps playing")
    }
}
