// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Learn MIDI (⌘L): controller assignments
//
// ⌘L turns Learn on. Touch any control on screen (a fader, pan, send, a plug-in knob, a
// strip's mute / solo / arm, a transport key), then move a knob, fader or button on a MIDI
// controller (or press a pad / key): that control now drives it. Learn stays on so several
// can be assigned in a row; ⌘L again (or the switch in Settings › MIDI) turns it off.
//
// An assigned control's messages never reach an instrument: the router in `MIDIInput` takes
// them off the MIDI thread and the session applies them on the main thread (one undo step per
// move). Assignments to tracks and plug-ins are saved with the project; transport assignments
// are kept for the whole app (`MIDILearnStore`).
//
// This file is the pure part (no UIKit, no engine): what a message is, how a value maps onto
// the target's travel, toggles, relative encoders and the learn rule. Checked on Linux by
// tools/midilearn/check.sh and on the iPad by Tests/MIDILearnSelfTest.swift (R MIDI LEARN).

/// Which hardware control: a continuous controller number, pitch bend, or a key / pad.
enum MIDIControl: Codable, Hashable {
    case cc(Int)
    case pitchBend
    case note(Int)

    var label: String {
        switch self {
        case .cc(let n): return "CC \(n)"
        case .pitchBend: return "PITCH BEND"
        case .note(let n): return "NOTE \(NoteName.of(n))"
        }
    }
}

/// A control on one MIDI channel (0–15).
struct MIDIControlKey: Codable, Hashable {
    var channel: Int
    var control: MIDIControl

    var label: String { "CH \(channel + 1) · \(control.label)" }
}

/// The transport and edit commands a button or pad can run.
enum LearnCommand: String, Codable, CaseIterable {
    case playStop, record, capture, goToStart, cycle, punch, metronome, countIn, forwardBar, rewindBar, undo, redo
    case playbackMode, backToArrangement

    var label: String {
        switch self {
        case .playStop: return "PLAY / STOP"
        case .record: return "RECORD"
        case .capture: return "CAPTURE RECORDING"
        case .goToStart: return "GO TO BEGINNING"
        case .cycle: return "CYCLE"
        case .punch: return "LABEL PUNCH"
        case .metronome: return "METRONOME"
        case .countIn: return "COUNT IN"
        case .forwardBar: return "FORWARD 1 BAR"
        case .rewindBar: return "REWIND 1 BAR"
        case .undo: return "UNDO"
        case .redo: return "REDO"
        case .playbackMode: return "PATTERN / SONG MODE"
        case .backToArrangement: return "BACK TO ARRANGEMENT"
        }
    }
}

/// What an assignment drives.
enum LearnTarget: Codable, Hashable {
    /// Anything an automation lane can drive on a channel (volume, pan, sends, plug-in and
    /// console parameters, Dry/Wet, the 3D panner).
    case channel(UUID, AutomationTarget)
    case mute(UUID)
    case solo(UUID)
    case arm(UUID)
    /// A Q-Sampler instrument instance and its zero-based Hot Cue pad.
    case hotCue(UUID, Int)
    case command(LearnCommand)

    var isCommand: Bool { if case .command = self { return true }; return false }
    var channelID: UUID? {
        switch self {
        case .channel(let id, _), .mute(let id), .solo(let id), .arm(let id): return id
        case .hotCue, .command: return nil
        }
    }
}

/// A Hot Cue learn session stays open so the musician can pair several pads in any order.
/// Only the currently selected onscreen pad may capture a controller press.
struct HotCueMIDILearn {
    let instance: UUID
    var targetPad: Int?

    init(instance: UUID, targetPad: Int? = nil) {
        self.instance = instance
        self.targetPad = targetPad
    }

    func capture(_ event: MIDIControlEvent) -> MIDIControlKey? {
        guard targetPad != nil else { return nil }
        switch event.key.control {
        case .note: return event.isNoteOn ? event.key : nil
        case .cc: return event.value >= 0.5 ? event.key : nil
        case .pitchBend: return nil
        }
    }
}

/// How the incoming value moves the target.
enum LearnValueMode: String, Codable, CaseIterable {
    /// The control's position is the target's position (knobs, faders).
    case absolute = "Absolute"
    /// Endless encoders: 1–63 turn up, 65–127 turn down (two's complement).
    case relative = "Relative"
    /// Buttons and pads: each press flips the target (or steps to its next choice).
    case toggle = "Toggle"
}

struct MIDIAssignment: Codable, Hashable, Identifiable {
    var id = UUID()
    var key: MIDIControlKey
    var target: LearnTarget
    var mode: LearnValueMode = .absolute
    /// The part of the target's travel the control covers (0…1 each). Minimum above maximum
    /// turns the control around.
    var minimum: Double = 0
    var maximum: Double = 1
}

/// One controller message as Learn reads it.
struct MIDIControlEvent: Equatable {
    var key: MIDIControlKey
    /// 0…1 (CC / 127, pitch bend / 16383, a key's velocity / 127; 0 for a key let go).
    var value: Double
    /// The raw data value (CC 0–127; pitch bend 0–16383; velocity).
    var raw: Int
    /// A key or pad going down (note on with velocity).
    var isNoteOn: Bool
    /// A key or pad let go.
    var isNoteOff: Bool
}

enum MIDILearnRules {
    /// The control behind a channel message, or nil for messages Learn ignores (program
    /// change, pressure).
    static func event(status: UInt8, data1: UInt8, data2: UInt8) -> MIDIControlEvent? {
        let channel = Int(status & 0x0F)
        switch status & 0xF0 {
        case 0xB0:
            return MIDIControlEvent(key: MIDIControlKey(channel: channel, control: .cc(Int(data1))),
                                    value: Double(data2) / 127, raw: Int(data2), isNoteOn: false, isNoteOff: false)
        case 0xE0:
            let raw = Int(data1) | (Int(data2) << 7)
            return MIDIControlEvent(key: MIDIControlKey(channel: channel, control: .pitchBend),
                                    value: Double(raw) / 16383, raw: raw, isNoteOn: false, isNoteOff: false)
        case 0x90 where data2 > 0:
            return MIDIControlEvent(key: MIDIControlKey(channel: channel, control: .note(Int(data1))),
                                    value: Double(data2) / 127, raw: Int(data2), isNoteOn: true, isNoteOff: false)
        case 0x80, 0x90:
            return MIDIControlEvent(key: MIDIControlKey(channel: channel, control: .note(Int(data1))),
                                    value: 0, raw: 0, isNoteOn: false, isNoteOff: true)
        default:
            return nil
        }
    }

    /// Relative encoder ticks (two's complement): 1…63 up, 65…127 down, 0 and 64 none.
    static func relativeSteps(raw: Int) -> Int {
        let r = raw & 0x7F
        if r == 0 || r == 64 { return 0 }
        return r < 64 ? r : r - 128
    }

    /// Absolute: the control's 0…1 laid onto the assignment's part of the target's travel.
    static func travel(absolute v: Double, minimum: Double, maximum: Double) -> Double {
        let u = min(max(v, 0), 1)
        return min(max(minimum + u * (maximum - minimum), 0), 1)
    }

    /// Relative: one tick moves 1/127 of the assignment's span, kept inside it.
    static func travel(relative steps: Int, current: Double, minimum: Double, maximum: Double) -> Double {
        let lo = min(minimum, maximum), hi = max(minimum, maximum)
        let span = max(hi - lo, 1.0 / 127)
        let direction: Double = maximum >= minimum ? 1 : -1
        return min(max(current + Double(steps) / 127 * span * direction, lo), hi)
    }

    /// A button press: a key / pad down, or a CC / bend crossing the middle on the way up.
    static func isPress(_ e: MIDIControlEvent, previous: Double?) -> Bool {
        if case .note = e.key.control { return e.isNoteOn }
        return e.value >= 0.5 && (previous ?? 0) < 0.5
    }

    /// The next value of a switch on a press: two choices flip, more step round.
    static func toggled(current: Double, minimum: Double, maximum: Double, isTwoState: Bool) -> Double {
        if isTwoState { return current >= (minimum + maximum) / 2 ? minimum : maximum }
        let next = current.rounded() + 1
        return next > maximum + 0.001 ? minimum : next
    }

    /// The mode a new assignment starts in: buttons and pads toggle, encoders that sent a
    /// relative-looking value stay absolute until changed (most knobs are absolute).
    static func defaultMode(for key: MIDIControlKey, targetIsSwitch: Bool) -> LearnValueMode {
        if case .note = key.control { return .toggle }
        return targetIsSwitch ? .toggle : .absolute
    }

    /// Learning: the new assignment replaces any assignment of the same hardware control and
    /// any earlier one for the same target (one control drives one thing, one thing has one
    /// control).
    static func learn(_ list: [MIDIAssignment], key: MIDIControlKey, target: LearnTarget, mode: LearnValueMode) -> [MIDIAssignment] {
        var out = list.filter { $0.key != key && $0.target != target }
        out.append(MIDIAssignment(key: key, target: target, mode: mode))
        return out
    }

    /// The messages the main thread received in one turn, thinned: an absolute control that
    /// moved several times keeps only its last value; presses, releases and relative ticks
    /// are all kept (relative ticks add up), in order.
    static func coalesce(_ events: [MIDIControlEvent], modes: [MIDIControlKey: LearnValueMode]) -> [MIDIControlEvent] {
        var out: [MIDIControlEvent] = []
        for e in events {
            let mode = modes[e.key] ?? .absolute
            var isNote = false
            if case .note = e.key.control { isNote = true }
            if mode == .absolute && !isNote, let last = out.last, last.key == e.key {
                out[out.count - 1] = e
                continue
            }
            out.append(e)
        }
        return out
    }
}

/// Learn from a third-party plug-in's own screen: which reports from its parameter tree mean a
/// hand grabbed that control (so Learn MIDI and modulation picks follow it), and which are the
/// plug-in or the song moving it.
enum PluginGrab {
    enum Report: Equatable {
        /// The plug-in marked the start of a hand gesture on one control.
        case touch
        /// Controls whose value changed in one main-thread turn (nil: too many to list).
        case moved(count: Int?)
    }

    /// - A gesture mark is always a grab.
    /// - Plug-ins that mark gestures are believed: their plain value changes are never grabs.
    /// - Otherwise one control changing on its own, with the plug-in's window up and no lane
    ///   playing that control back, is a grab. Several at once is a preset load.
    static func isGrab(_ report: Report, marksGestures: Bool, windowShowing: Bool, lanePlaying: Bool) -> Bool {
        switch report {
        case .touch: return true
        case .moved(let count):
            return count == 1 && !marksGestures && windowShowing && !lanePlaying
        }
    }
}

/// Transport assignments, kept for the whole app (every project).
enum MIDILearnStore {
    static let key = "DAWBREAKER.App.MIDICommandAssignments"

    static func load(_ defaults: UserDefaults = .standard) -> [MIDIAssignment] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([MIDIAssignment].self, from: data) else { return [] }
        return list.filter { $0.target.isCommand }
    }

    static func save(_ list: [MIDIAssignment], _ defaults: UserDefaults = .standard) {
        let commands = list.filter { $0.target.isCommand }
        if let data = try? JSONEncoder().encode(commands) { defaults.set(data, forKey: key) }
    }
}
