// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// Retains incomplete messages across packets; realtime bytes never consume data.
// Each MIDI endpoint owns an independent instance.
struct MSMIDIByteParser {
    private var runningStatus: UInt8 = 0
    private var pending: [UInt8] = []
    private var systemRemaining = 0
    private var inSysEx = false

    mutating func consume(_ bytes: [UInt8]) -> [LearnedMIDIMessage] {
        var result: [LearnedMIDIMessage] = []
        for byte in bytes {
            if byte >= 0xF8 { continue }
            if inSysEx {
                if byte == 0xF7 { inSysEx = false }
                continue
            }
            if byte >= 0x80 {
                pending.removeAll(keepingCapacity: true)
                if byte < 0xF0 {
                    runningStatus = byte
                    systemRemaining = 0
                } else {
                    runningStatus = 0
                    inSysEx = byte == 0xF0
                    systemRemaining = byte == 0xF2 ? 2 : ((byte == 0xF1 || byte == 0xF3) ? 1 : 0)
                }
                continue
            }
            if systemRemaining > 0 { systemRemaining -= 1; continue }
            guard runningStatus >= 0x80 && runningStatus < 0xF0 else { continue }
            pending.append(byte)
            let command = runningStatus & 0xF0
            let length = command == 0xC0 || command == 0xD0 ? 1 : 2
            if pending.count == length {
                result.append(LearnedMIDIMessage(status: runningStatus, data1: pending[0], data2: length == 2 ? pending[1] : 0))
                pending.removeAll(keepingCapacity: true)
            }
        }
        return result
    }
}

