var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
let a = PluginSource.internalModule(typeID: "danger.a"), b = PluginSource.internalModule(typeID: "danger.b")

// Audio FX: same slot, bypass kept, neighbours untouched, an empty slot refused.
var rack = Rack()
_ = try? rack.load(a, into: 8); _ = try? rack.load(a, into: 9); _ = try? rack.load(a, into: 10)
rack.slots[9]?.bypassed = true
let left = rack.slots[8]?.instanceID, right = rack.slots[10]?.instanceID, old = rack.slots[9]?.instanceID
let swapped = try? rack.replace(at: 9, with: b)
check(rack.slots[9]?.source == b && rack.slots[9]?.instanceID == swapped?.instanceID, "R QUICK TRACK REPLACE: the new Audio FX takes the old one's slot")
check(swapped?.instanceID != old, "R QUICK TRACK REPLACE: the new Audio FX is a new instance")
check(rack.slots[9]?.bypassed == true, "R QUICK TRACK REPLACE: a bypassed Audio FX stays bypassed after Replace…")
check(rack.slots[8]?.instanceID == left && rack.slots[10]?.instanceID == right, "R QUICK TRACK REPLACE: the plug-ins either side stay where they were")
rack.slots[9]?.bypassed = false
_ = try? rack.replace(at: 9, with: a)
check(rack.slots[9]?.bypassed == false, "R QUICK TRACK REPLACE: a running Audio FX stays running after Replace…")
check((try? rack.replace(at: 11, with: b)) == nil && rack.slots[11] == nil, "R QUICK TRACK REPLACE: an empty slot is never filled by Replace…")
check((try? rack.replace(at: 99, with: b)) == nil, "R QUICK TRACK REPLACE: a slot past the end is refused")
let before500 = rack.slots[9]?.instanceID
check((try? rack.replace(at: 9, with: .internalModule(typeID: "500.trim"))) == nil && rack.slots[9]?.instanceID == before500,
      "R QUICK TRACK REPLACE: a plug-in that cannot sit in the slot leaves the old one in place")

// MIDI FX: same slot, bypass and record point kept.
var midi = MidiRack()
_ = try? midi.load(a, into: 0); _ = try? midi.load(a, into: 1)
midi.slots[1]?.bypassed = true
midi.recordAfter = midi.slots[1]?.instanceID
let m = try? midi.replace(at: 1, with: b)
check(midi.slots[1]?.source == b && midi.slots[1]?.bypassed == true, "R QUICK TRACK REPLACE: a bypassed MIDI FX stays bypassed in the same slot")
check(midi.recordAfter == m?.instanceID, "R QUICK TRACK REPLACE: Record MIDI to Track Here stays on the swapped MIDI FX")
check((try? midi.replace(at: 2, with: b)) == nil && midi.slots[2] == nil, "R QUICK TRACK REPLACE: an empty MIDI FX slot is never filled by Replace…")

// Instrument: power key and level kept, a new instance.
var inst = InstrumentSlot(source: a); inst.bypassed = true; inst.volumeDecibels = -6
let newInst = inst.replaced(with: b)
check(newInst.source == b && newInst.bypassed && newInst.volumeDecibels == -6 && newInst.instanceID != inst.instanceID,
      "R QUICK TRACK REPLACE: a new instrument keeps the power key and output level")

print("quick replace: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }

// CPU: a swap is a menu pick on the main thread, never in the audio path; time it anyway.
let start = Date()
for i in 0..<200_000 { _ = try? rack.replace(at: 8 + (i & 1), with: i & 2 == 0 ? a : b) }
let us = Date().timeIntervalSince(start) / 200_000 * 1e6
print(String(format: "quick replace: %.3f µs a swap (main thread only, nothing on the audio thread)", us))
if us > 50 { print("  FAIL a swap must stay well under 50 µs"); exit(1) }
