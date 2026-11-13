import Foundation

var passed = 0, failed = 0
TransportButtonsSelfTest.run { ok, what in
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
}

// CPU: what the MIDI thread adds per message (parse + map lookup), well under a microsecond.
let router = TransportButtonRouter()
router.configure(map: .standard, learning: nil)
var parser = MIDIByteParser()
var bytes: [UInt8] = []
for i in 0..<1000 { bytes += [0x90, UInt8(i % 128), 100, 0xB0, 1, UInt8(i % 128)] }
let start = Date()
var taken = 0
for _ in 0..<200 {
    for m in parser.consume(bytes, system: { _ in }, sysex: { router.take(sysex: $0) }) where router.take(status: m.status, data1: m.data1, data2: m.data2) { taken += 1 }
}
let perMessage = Date().timeIntervalSince(start) / Double(200 * 2000) * 1e9
print(String(format: "transport buttons: %.0f ns per MIDI message (parse + transport check)", perMessage))
if taken != 0 { failed += 1; print("FAIL: keys and the mod wheel were taken as transport") }
if perMessage > 2000 { failed += 1; print("FAIL: too slow per message") }

print("transportbuttons: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
