import Foundation

var passed = 0, failed = 0
ControlSurfacesSelfTest.run { ok, what in
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
}

// CPU: the MIDI thread's share per message (parse + decode), and one 20 Hz frame for a 24-strip
// surface with every meter moving (the main thread's share).
var c = SurfaceConfig(modelID: "mixer8"); c.input = "PORT"
var decoder = SurfaceDecoder(c)
var parser = MIDIByteParser()
var bytes: [UInt8] = []
for i in 0..<1000 { bytes += [0xE0 | UInt8(i % 8), UInt8(i % 128), 64, 0xB0, 0x10 | UInt8(i % 8), 0x01] }
var start = Date()
var inputs: [SurfaceInput] = []
for _ in 0..<200 {
    inputs.removeAll(keepingCapacity: true)
    for m in parser.consume(bytes) { _ = decoder.decode(m, into: &inputs) }
}
let perMessage = Date().timeIntervalSince(start) / Double(200 * 2000) * 1e9
print(String(format: "control surfaces: %.0f ns per MIDI message (parse + decode)", perMessage))
if perMessage > 2000 { failed += 1; print("FAIL: too slow per message") }

let wide = SurfaceConfig(modelID: "wide24")
var a = ControlSurfacesSelfTest.state(strips: 24), b = a
start = Date()
var sent = 0
for k in 0..<2000 {
    for i in 0..<24 { b.strips[i].meter = Double((k + i) % 13) / 12 }
    b.timecode = SurfaceMath.timecode(beats: Double(k) / 8, beatsPerBar: 4)
    sent += SurfaceEncoder.frame(wide, old: a, new: b, touched: [], tick: k).count
    a = b
}
let perFrame = Date().timeIntervalSince(start) / 2000
// 20 frames a second: the share of one core.
print(String(format: "control surfaces: %.1f µs per frame, %.3f %% of one core at 20 frames a second", perFrame * 1e6, perFrame * 20 * 100))
if perFrame * 20 > 0.02 { failed += 1; print("FAIL: frames cost over 2 % of one core") }

print("controlsurfaces: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
