// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Recorded controller data in MIDI regions
//
// A take records what a keyboard sends besides notes: the sustain pedal (CC 64), the mod wheel
// (CC 1), expression (CC 11), any other controller, pitch bend and channel pressure. Each is a
// `MidiControl` in its region at a content beat (like notes), so moving, trimming, looping,
// splitting, copying and joining a region carry it along. Playback (`MidiPlan.build`) plays them
// in the same window rule as notes, and where a region's window ends with the pedal still down
// or the bend off centre it puts them back (pedal up, bend centred) so nothing hangs past the
// clip. On a locate / cycle wrap the player sends each controller's value at the new position
// (chase), like Logic. The region menu's Delete Controller Data clears them.
//
// Pure (no UIKit): checked by Tests/MIDIKeyboardSelfTest.swift and tools/midikeys/check.sh.

struct MidiControl: Codable, Equatable, Hashable {
    /// Content beats from the region's content start (like `MidiNote.startBeats`).
    var beat: Double
    /// 0–127 = that controller number; `pitchBend` or `pressure`.
    var controller: Int
    /// 0–127 (controllers, pressure), 0–16383 (pitch bend, 8192 = centre).
    var value: Int

    static let pitchBend = 128
    static let pressure = 129
    static let sustain = 64
    static let bendCentre = 8192

    /// The value a controller rests at (what a window end puts back): pedal up, bend centred.
    /// nil = left where it is (mod wheel, volume, …), like Logic.
    static func resetValue(_ controller: Int) -> Int? {
        switch controller {
        case sustain: return 0
        case pitchBend: return bendCentre
        case pressure: return 0
        default: return nil
        }
    }

    /// A channel message (status, data1, data2) as a control; nil for notes, key pressure, program
    /// changes, All Notes Off / All Sound Off and anything else not kept.
    static func from(status: UInt8, data1: UInt8, data2: UInt8, beat: Double) -> MidiControl? {
        switch status & 0xF0 {
        case 0xB0:
            guard data1 < 120 else { return nil }          // channel mode messages are not recorded
            return MidiControl(beat: beat, controller: Int(data1), value: Int(data2 & 0x7F))
        case 0xE0:
            return MidiControl(beat: beat, controller: pitchBend, value: Int(data1 & 0x7F) | (Int(data2 & 0x7F) << 7))
        case 0xD0:
            return MidiControl(beat: beat, controller: pressure, value: Int(data1 & 0x7F))
        default:
            return nil
        }
    }

    /// The channel message (on channel 1) that plays it.
    var bytes: (UInt8, UInt8, UInt8) {
        switch controller {
        case MidiControl.pitchBend:
            let v = max(0, min(16383, value))
            return (0xE0, UInt8(v & 0x7F), UInt8(v >> 7))
        case MidiControl.pressure:
            return (0xD0, UInt8(max(0, min(127, value))), 0)
        default:
            return (0xB0, UInt8(max(0, min(119, controller))), UInt8(max(0, min(127, value))))
        }
    }

    /// Short name for menus and readouts.
    static func name(_ controller: Int) -> String {
        switch controller {
        case pitchBend: return "Pitch Bend"
        case pressure: return "Pressure"
        case 1: return "Mod Wheel"
        case 7: return "Volume"
        case 10: return "Pan"
        case 11: return "Expression"
        case sustain: return "Sustain"
        default: return "CC \(controller)"
        }
    }
}

enum MidiControls {
    /// The controls one window of a region plays: content beats [offset, offset + windowEnd) placed
    /// at `base` + (beat − offset), then each controller left away from rest put back at the
    /// window end. `add(songBeat, control)` gets them in time order.
    static func window(_ controls: [MidiControl], offset: Double, windowEnd: Double, base: Double,
                       add: (Double, MidiControl) -> Void) {
        var last: [Int: Int] = [:]
        for c in controls {
            let s = c.beat - offset
            guard s >= 0, s < windowEnd else { continue }
            add(base + s, c)
            last[c.controller] = c.value
        }
        for (controller, value) in last.sorted(by: { $0.key < $1.key }) {
            guard let rest = MidiControl.resetValue(controller), value != rest else { continue }
            add(base + windowEnd, MidiControl(beat: windowEnd, controller: controller, value: rest))
        }
    }

    /// Replace recording: the controls of `controller` an earlier pass left in content beats
    /// [from, to] go (what this pass recorded over). Controls of other controllers stay.
    static func replacing(_ controls: [MidiControl], controller: Int, from: Double, to: Double) -> [MidiControl] {
        controls.filter { !($0.controller == controller && $0.beat >= from && $0.beat <= to) }
    }

    /// The region menu's Controller Data list: each controller used and how many moves it has.
    struct Summary: Equatable { var controller: Int; var count: Int }
    static func summary(_ controls: [MidiControl]) -> [Summary] {
        var counts: [Int: Int] = [:]
        for c in controls { counts[c.controller, default: 0] += 1 }
        return counts.keys.sorted().map { Summary(controller: $0, count: counts[$0] ?? 0) }
    }

    /// Inserted at its place in time order (after any at the same beat).
    static func inserted(_ c: MidiControl, into controls: [MidiControl]) -> [MidiControl] {
        var out = controls
        var i = out.count
        while i > 0 && out[i - 1].beat > c.beat { i -= 1 }
        out.insert(c, at: i)
        return out
    }
}

extension Region {
    /// The controls exactly as playback plays them (loops unrolled, trimmed, put back at window
    /// ends), at song beats — the same rule as `MidiPlan.build`. Join keeps them with it.
    func playedControls() -> [MidiControl] {
        guard kind == .midi, !controls.isEmpty else { return [] }
        var out: [MidiControl] = []
        let period = looped ? max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Region.minimumLengthBeats) : .infinity
        var repeatStart = 0.0
        while repeatStart < lengthBeats {
            let windowEnd = min(period, lengthBeats - repeatStart)
            MidiControls.window(controls, offset: offsetBeats, windowEnd: windowEnd, base: startBeats + repeatStart) { beat, c in
                var m = c; m.beat = beat; out.append(m)
            }
            if period == .infinity { break }
            repeatStart += period
        }
        return out
    }
}
