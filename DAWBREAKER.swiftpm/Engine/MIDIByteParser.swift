// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MIDI bytes → messages
//
// One parser per MIDI source (Engine/MIDIInput.swift): running status, realtime bytes that
// never break a channel message around them, Song Position, and short SysEx (MIDI Machine
// Control for the transport buttons). Pure, so tools/transportbuttons/check.sh runs it on Linux.

struct MIDIMessage: Hashable {
    let status: UInt8
    let data1: UInt8
    let data2: UInt8
}

/// Retains incomplete messages across packets; realtime bytes never consume data.
/// Each MIDI endpoint owns an independent instance. (From MS26.)
struct MIDIByteParser {
    private var runningStatus: UInt8 = 0
    private var pending: [UInt8] = []
    private var systemRemaining = 0
    private var inSysEx = false
    /// The SysEx message being read, kept only while it is short enough to be a transport
    /// command or a control surface's message (longer ones, such as patch dumps, are skipped).
    private var sysexBytes: [UInt8] = []
    static let sysexKeep = 64

    private var systemStatus: UInt8 = 0
    private var systemData: [UInt8] = []

    mutating func consume(_ bytes: [UInt8]) -> [MIDIMessage] { consume(bytes, system: { _ in }, sysex: { _ in }) }

    mutating func consume(_ bytes: [UInt8], system: (MIDIMessage) -> Void) -> [MIDIMessage] {
        consume(bytes, system: system, sysex: { _ in })
    }

    /// Same, and every realtime byte (clock, start, continue, stop) and Song Position Pointer
    /// goes to `system` as it completes (they never break a channel message around them); a
    /// complete short SysEx (F0 … F7, up to `sysexKeep` bytes) goes to `sysex`.
    mutating func consume(_ bytes: [UInt8], system: (MIDIMessage) -> Void, sysex: ([UInt8]) -> Void) -> [MIDIMessage] {
        var result: [MIDIMessage] = []
        consume(bytes, message: { result.append($0) }, system: system, sysex: sysex)
        return result
    }

    /// CoreMIDI packets can be read in place. Report completed channel messages into the
    /// caller's batch rather than allocating a second array for each packet.
    mutating func consume<Bytes: Sequence>(_ bytes: Bytes, message: (MIDIMessage) -> Void,
                                           system: (MIDIMessage) -> Void, sysex: ([UInt8]) -> Void)
        where Bytes.Element == UInt8 {
        for byte in bytes {
            if byte >= 0xF8 { system(MIDIMessage(status: byte, data1: 0, data2: 0)); continue }
            if inSysEx {
                if byte == 0xF7 {
                    inSysEx = false
                    if !sysexBytes.isEmpty && sysexBytes.count < Self.sysexKeep {
                        sysexBytes.append(byte)
                        sysex(sysexBytes)
                    }
                    sysexBytes.removeAll(keepingCapacity: true)
                    continue
                }
                if byte < 0x80 {
                    if !sysexBytes.isEmpty && sysexBytes.count < Self.sysexKeep { sysexBytes.append(byte) } else { sysexBytes.removeAll(keepingCapacity: true) }
                    continue
                }
                // Any other status byte ends an unterminated SysEx; read it as usual below.
                inSysEx = false
                sysexBytes.removeAll(keepingCapacity: true)
            }
            if byte >= 0x80 {
                pending.removeAll(keepingCapacity: true)
                if byte < 0xF0 {
                    runningStatus = byte
                    systemRemaining = 0
                } else {
                    runningStatus = 0
                    inSysEx = byte == 0xF0
                    if inSysEx { sysexBytes.removeAll(keepingCapacity: true); sysexBytes.append(byte) }
                    systemRemaining = byte == 0xF2 ? 2 : ((byte == 0xF1 || byte == 0xF3) ? 1 : 0)
                    systemStatus = byte
                    systemData.removeAll(keepingCapacity: true)
                }
                continue
            }
            if systemRemaining > 0 {
                systemRemaining -= 1
                systemData.append(byte)
                if systemRemaining == 0 && systemStatus == 0xF2 && systemData.count == 2 {
                    system(MIDIMessage(status: 0xF2, data1: systemData[0], data2: systemData[1]))
                }
                continue
            }
            guard runningStatus >= 0x80 && runningStatus < 0xF0 else { continue }
            pending.append(byte)
            let command = runningStatus & 0xF0
            let length = command == 0xC0 || command == 0xD0 ? 1 : 2
            if pending.count == length {
                message(MIDIMessage(status: runningStatus, data1: pending[0], data2: length == 2 ? pending[1] : 0))
                pending.removeAll(keepingCapacity: true)
            }
        }
    }
}
