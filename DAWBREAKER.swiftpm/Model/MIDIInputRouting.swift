// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - External MIDI keyboards: which input a track takes (Track Inspector › General)
//
// Every class-compliant source CoreMIDI sees (USB, Bluetooth LE MIDI, network sessions, other
// apps' virtual ports) is connected and merged (Engine/MIDIInput.swift). Each source gets a
// small port number for this run of the app (`MIDIPortIDs`); every event carries it to the
// audio thread. A MIDI track's MIDI Input picks All or one device by name, and its MIDI In
// Channel picks All or 1–16; the track's player drops everything else (`MIDIInputFilter`).
// The iPad's own keys (typing keyboard, Play Surface: port 0) always reach the track the
// keyboards play, whatever it is set to, so an on-screen key is never silent.
//
// Pure rules (no CoreMIDI): checked by Tests/MIDIKeyboardSelfTest.swift (R MIDI KEYBOARDS) and
// tools/midikeys/check.sh on Linux.

/// Which live MIDI a track's player takes. Whole bytes, read on the audio thread.
struct MIDIInputFilter: Equatable {
    /// 0 = every input; 1… = one device (`MIDIPortIDs`).
    var port: UInt8 = 0
    /// 0 = every channel; 1–16.
    var channel: UInt8 = 0

    static let all = MIDIInputFilter()

    /// An event from `p` with status byte `status` reaches the track.
    @inline(__always) func accepts(port p: UInt8, status: UInt8) -> Bool {
        if p == MIDIPortIDs.onScreen || p == MIDIPortIDs.chordSurface { return true }
        if port != 0 && p != port { return false }
        if channel != 0 && status < 0xF0 && (status & 0x0F) + 1 != channel { return false }
        return true
    }
}

/// Port numbers by device name, handed out on first sight and kept for the app's run (a device
/// unplugged and plugged back in keeps its number, so a track set to it still hears it).
struct MIDIPortIDs {
    /// The iPad's own keys and the engine's own messages (All Notes Off on unplug).
    static let onScreen: UInt8 = 0
    /// Reserved internal source: complete, already-voiced chords, not raw piano keys.
    static let chordSurface: UInt8 = 254
    private(set) var byName: [String: UInt8] = [:]
    private var next: UInt8 = 1

    /// The device's number, made now if it has none. After 253 names the last hardware number is shared.
    mutating func id(for name: String) -> UInt8 {
        if let id = byName[name] { return id }
        let id = next
        if next < Self.chordSurface - 1 { next += 1 }
        byName[name] = id
        return id
    }
}

enum MIDIInputRouting {
    /// The Inspector's MIDI Input menu: All first, then every device connected now, then the
    /// track's own device when it isn't connected (kept, marked, so plugging it in brings it back).
    struct DeviceChoice: Equatable, Identifiable {
        var name: String
        var connected: Bool
        var id: String { name }
        var label: String { connected ? name : "\(name) (not connected)" }
    }

    static func deviceChoices(connected: [String], current: String?) -> [DeviceChoice] {
        var out: [DeviceChoice] = []
        var seen = Set<String>()
        for n in connected where !seen.contains(n) { seen.insert(n); out.append(DeviceChoice(name: n, connected: true)) }
        if let c = current, !seen.contains(c) { out.append(DeviceChoice(name: c, connected: false)) }
        return out
    }

    static func deviceLabel(_ device: String?) -> String { device ?? "All" }
    static func channelLabel(_ channel: Int?) -> String { channel.map { "\($0)" } ?? "All" }

    /// A track's filter from its settings. `portID` gives a device name its number.
    static func filter(device: String?, channel: Int?, portID: (String) -> UInt8) -> MIDIInputFilter {
        MIDIInputFilter(port: device.map(portID) ?? 0,
                        channel: UInt8(channel.map { max(1, min(16, $0)) } ?? 0))
    }

    /// A message that only lets go: a note off (or a note on at velocity 0), or a controller
    /// that ends notes (All Sound Off, Reset All Controllers, All Notes Off and the mode messages
    /// 120 – 127). The only input that passes while the Projects page shows.
    static func isRelease(status: UInt8, data1: UInt8, data2: UInt8) -> Bool {
        switch status & 0xF0 {
        case 0x80: return true
        case 0x90: return data2 == 0
        case 0xB0: return data1 >= 120
        default: return false
        }
    }

    /// What a keyboard that disappears (unplugged, Bluetooth dropped) leaves behind is cleared:
    /// pedal up, bend centred, every note off — on all 16 channels, from the on-screen port so
    /// every track's filter passes them.
    static func releaseMessages() -> [(UInt8, UInt8, UInt8)] {
        var out: [(UInt8, UInt8, UInt8)] = []
        for ch in UInt8(0)..<16 {
            out.append((0xB0 | ch, 64, 0))
            out.append((0xE0 | ch, 0, 64))
            out.append((0xB0 | ch, 123, 0))
        }
        return out
    }
}
