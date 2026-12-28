import Foundation

var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { print("FAIL", message); exit(1) }
}
let words = [1,1,1,2,2,4,1,1,2,2,2,3,3,4,4,4]
for type in 0..<16 {
    expect(MIDIUMPFraming.wordCount(UInt32(type) << 28) == words[type], "UMP type \(type) size")
}
for channel in UInt8(0)..<16 {
    expect(MIDIUMPFraming.legacyWord(0x90 | channel, 60, 127, group: channel)
        == 0x20903C7F | (UInt32(channel) << 24) | (UInt32(channel) << 16), "legacy note/group")
}
expect(MIDIUMPFraming.legacyWord(0xF8,0,0) == 0x10F80000, "clock")
expect(MIDIUMPFraming.legacyWord(0xF2,0x12,0x34) == 0x10F21234, "song position")
for status in [UInt8(0xFA), 0xFB, 0xFC] {
    expect(MIDIUMPFraming.legacyWord(status,0,0) == 0x10000000 | (UInt32(status) << 16), "transport")
}

func pack(_ status: UInt32, _ data: [UInt8]) -> (UInt32, UInt32) {
    let b = data + Array(repeating: UInt8(0), count: 6-data.count)
    return (0x30000000 | (status << 20) | (UInt32(data.count) << 16) | (UInt32(b[0]) << 8) | UInt32(b[1]),
            (UInt32(b[2]) << 24) | (UInt32(b[3]) << 16) | (UInt32(b[4]) << 8) | UInt32(b[5]))
}
var a = MIDIUMPShortSysEx(), b = MIDIUMPShortSysEx()
let complete = pack(0,[0x7F,0x7F,0x06,0x02])
expect(a.receive(complete.0,complete.1) == [0xF0,0x7F,0x7F,0x06,0x02,0xF7], "MMC play")
let start = pack(1,[1,2,3,4,5,6]), end = pack(3,[7,8]), middle = pack(2,[9,10,11,12,13,14])
expect(a.receive(start.0,start.1) == nil,"start")
expect(b.receive(end.0,end.1) == nil,"different group cannot join")
expect(a.receive(middle.0,middle.1) == nil,"continue")
expect(a.receive(end.0,end.1) == [0xF0,1,2,3,4,5,6,9,10,11,12,13,14,7,8,0xF7],"segmented SysEx")
expect(a.receive(end.0,end.1) == nil,"no stale end")
expect(a.receive(start.0,start.1) == nil,"long begin")
for _ in 0..<12 { expect(a.receive(middle.0,middle.1) == nil,"overflow discards") }
expect(a.receive(end.0,end.1) == nil,"long SysEx does not manufacture truncated command")
let invalid = pack(0,[0x80])
expect(a.receive(invalid.0,invalid.1) == nil,"invalid Sysex7 data rejected")
expect(a.receive(0x30070000,0) == nil,"invalid size")
expect(a.receive(complete.0,complete.1) != nil,"recovery")
print("MIDI UMP framing: \(checks) checks passed")
