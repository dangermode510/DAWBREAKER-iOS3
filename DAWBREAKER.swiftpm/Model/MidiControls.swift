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
// (chase). The region menu's Delete Controller Data clears them.
//
// Pure (no UIKit): checked by Tests/MIDIKeyboardSelfTest.swift and tools/midikeys/check.sh.

struct MidiControl: Codable, Equatable, Hashable {
    /// Content beats from the region's content start (like `MidiNote.startBeats`).
    var beat: Double
    /// 0–127 = that controller number; `pitchBend` or `pressure`.
    var controller: Int
    /// 0–127 (controllers, pressure), 0–16383 (pitch bend, 8192 = centre).
    var value: Int
    /// Exact MIDI 2.0 message when captured from a native source. Legacy controller
    /// values remain the editor's display view; native-only messages use distinct
    /// controller numbers rather than masquerading as a MIDI 1.0 CC.
    var umpWord0: UInt32? = nil
    var umpWord1: UInt32? = nil

    var voice: UMPVoice? {
        guard let w0 = umpWord0, let w1 = umpWord1 else { return nil }
        return UMPVoice(word0: w0, word1: w1)
    }
    /// The project retains the old visible controller/value alongside exact native
    /// words. Only a valid complete pair matching that representation may extend
    /// the legacy ranges; never accept arbitrary large IDs/values from JSON.
    var validProjectValue: Bool {
        if umpWord0 == nil && umpWord1 == nil {
            return (0...129).contains(controller) && (0...(controller == Self.pitchBend ? 16383 : 127)).contains(value)
        }
        guard let u = voice, let expected = Self.from(voice: u, beat: beat) else { return false }
        return expected.controller == controller && expected.value == value
    }
    /// Group/channel/controller identity for replace, reset, and chase. Preserve
    /// the old group-0/channel-1 lane identity for MIDI 1 projects and assignments.
    var addressKey: Int {
        guard let u = voice else { return controller }
        if u.group == 0 && u.channel == 0 && controller <= Self.pressure { return controller }
        return Int(u.word0 & 0x0FFFFFFF) + 1_000_000
    }
    var canChase: Bool {
        guard let u = voice else { return true }
        // A relative move and per-note management are actions, not held values.
        return u.kind != 0x40 && u.kind != 0x50 && u.kind != 0xF0
    }

    static func from(voice u: UMPVoice, beat: Double) -> MidiControl? {
        guard !u.isNoteOn && !u.isNoteOff else { return nil }
        let b = u.projection
        // Channel mode messages retain their live behavior; they are not recorded as CC.
        if u.kind == 0xB0 && u.index >= 120 { return nil }
        var c = from(status: b.0, data1: b.1, data2: b.2, beat: beat)
            ?? MidiControl(beat: beat, controller: 130 + Int(u.kind >> 4) * 32768 + Int(u.index) * 256 + Int(u.auxiliary),
                           value: Int(u.controller32))
        c.umpWord0 = u.word0; c.umpWord1 = u.word1
        return c
    }

    /// End of a window: carry full group/channel identity into reset messages.
    func resetAtEnd(beat: Double) -> MidiControl? {
        if let u = voice {
            let rest: UInt32
            switch u.kind {
            case 0xB0 where u.index == 64: rest = 0
            case 0xE0, 0x60: rest = 0x80000000
            case 0xA0, 0xD0: rest = 0
            default: return nil
            }
            guard u.controller32 != rest else { return nil }
            return Self.from(voice: u.withControllerValue(rest), beat: beat)
        }
        guard let rest = Self.resetValue(controller), value != rest else { return nil }
        return MidiControl(beat: beat, controller: controller, value: rest)
    }

    static let pitchBend = 128
    static let pressure = 129
    static let sustain = 64
    static let bendCentre = 8192

    /// The value a controller rests at (what a window end puts back): pedal up, bend centred.
    /// nil = left where it is (mod wheel, volume, …).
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
        if let u = voice { return u.projection }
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
        default:
            guard controller >= 130 else { return "CC \(controller)" }
            let kind = (controller - 130) / 32768
            let index = ((controller - 130) % 32768) / 256
            switch kind {
            case 0: return "PER-NOTE REGISTERED \(index)"
            case 1: return "PER-NOTE ASSIGNABLE \(index)"
            case 2, 3, 4, 5: return "MIDI 2 CONTROLLER"
            case 6: return "PER-NOTE PITCH"
            case 10: return "KEY PRESSURE"
            case 12: return "PROGRAM CHANGE"
            case 15: return "NOTE MANAGEMENT"
            default: return "MIDI 2 EVENT"
            }
        }
    }
}

enum MidiControls {
    /// The controls one window of a region plays: content beats [offset, offset + windowEnd) placed
    /// at `base` + (beat − offset), then each controller left away from rest put back at the
    /// window end. `add(songBeat, control)` gets them in time order.
    static func window(_ controls: [MidiControl], offset: Double, windowEnd: Double, base: Double,
                       add: (Double, MidiControl) -> Void) {
        var last: [Int: MidiControl] = [:]
        for c in controls {
            let s = c.beat - offset
            guard s >= 0, s < windowEnd else { continue }
            add(base + s, c)
            last[c.addressKey] = c
        }
        for (_, control) in last.sorted(by: { $0.key < $1.key }) {
            if let reset = control.resetAtEnd(beat: windowEnd) { add(base + windowEnd, reset) }
        }
    }

    /// Replace recording: the controls of `controller` an earlier pass left in content beats
    /// [from, to] go (what this pass recorded over). Controls of other controllers stay.
    static func replacing(_ controls: [MidiControl], controller: Int, from: Double, to: Double) -> [MidiControl] {
        controls.filter { !($0.controller == controller && $0.beat >= from && $0.beat <= to) }
    }

    static func replacing(_ controls: [MidiControl], addressKey: Int, from: Double, to: Double) -> [MidiControl] {
        controls.filter { !(($0.addressKey == addressKey) && $0.beat >= from && $0.beat <= to) }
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
            MidiControls.window(controls, offset: offsetBeats, windowEnd: windowEnd, base: startBeats + repeatStart + params.delayBeats) { beat, c in
                var m = c; m.beat = beat; out.append(m)
            }
            if period == .infinity { break }
            repeatStart += period
        }
        return out
    }
}
