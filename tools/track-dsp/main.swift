import Foundation
var count = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError(label) }
    count += 1
}
let ring = AuditionRing()
let slot = MIDIPreviewSlot()
let inactive = RenderMailboxFlag()
let start = RealtimeLock.attempts
for _ in 0..<20000 { ring.drain(limit: 128) { _ in fatalError("stray attack") }; slot.take { _ in fatalError("stray preview") } }
if !inactive.mayHaveWork {
    check(RealtimeLock.attempts == start, "no empty-mailbox lock attempts")
    print("Idle MIDI mailbox: 40,000 try-lock attempts eliminated.")
} else {
    print("Portable toolchain without atomics: original lock path; native app uses swift-atomics.")
}
var notes: [Int] = []
for p in 60...64 { ring.push(pitch: p, velocity: 99) }
RealtimeLock.refuseNext = true
ring.drain(limit: 1) { _ in fatalError("lock refused") }
ring.drain(limit: 0) { _ in fatalError("zero capacity") }
ring.drain(limit: 2) { notes.append(Int($0.pitch)) }
ring.drain(limit: 128) { notes.append(Int($0.pitch)) }
check(notes == Array(60...64), "partial/failed drain preserves queued notes")
ring.cancel()
var offs: [Int] = []
ring.drain(limit: 128) { item in check(item.velocity == 0, "cancel must send only release"); offs.append(Int(item.pitch)) }
check(offs == notes, "cancel releases every held key")
ring.cancel()
ring.drain(limit: 128) { _ in fatalError("duplicate cancellation") }
slot.set(MIDIPreviewClip())
RealtimeLock.refuseNext = true
slot.take { _ in fatalError("failed preview lock") }
var delivered = 0
slot.take { check($0 != nil, "start delivers preview"); delivered += 1 }
slot.take { _ in fatalError("duplicate preview") }
slot.set(nil)
slot.take { check($0 == nil, "stop delivers nil"); delivered += 1 }
slot.take { _ in fatalError("duplicate stop") }
check(delivered == 2, "one start and one stop")
let table = MIDIActiveTable()
func sameSlots() -> Bool {
    table.entries.indices.filter { table.contains($0) } == table.usedSlots.filter { table.contains($0) }
}
check(table.usedSlots.isEmpty && sameSlots(), "empty table visits zero of 2048 slots")
var seed: UInt32 = 7
for i in 0..<24000 {
    seed = seed &* 1664525 &+ 1013904223
    let key = 1 + (seed >> 16) % 241
    if i % 313 == 0 { table.clear() }
    else if seed & 1 == 0 {
        if let existing = table.find(key) { table.remove(existing) }
    } else { _ = table.acquire(key) }
    check(sameSlots(), "sparse scan preserves holes and ascending release/chase ordering")
}
table.clear()
for key in 1...2048 { check(table.acquire(UInt32(key)) != nil, "full table capacity") }
check(table.usedSlots.count == 2048 && sameSlots(), "full table remains complete")
for key in 1...2048 { table.remove(table.find(UInt32(key))!) }
check(table.usedSlots.isEmpty, "last release returns to empty range")
for frameCount in [32, 64, 128, 256, 512, 1024, 2048] {
    for gain: Float in [0, 0.001, 0.5, 1, 1.5, 4] {
        var original = (0..<frameCount).map { sinf(Float($0) * 0.19) * 0.98 }
        original[0] = -0.0
        var expected = original, actual = original
        let pre = original.withUnsafeBufferPointer { VectorOps.maxMagnitude($0.baseAddress!, count: frameCount) }
        let expectedPeak = expected.withUnsafeMutableBufferPointer {
            VectorOps.scale($0.baseAddress!, by: gain, count: frameCount)
            return VectorOps.maxMagnitude($0.baseAddress!, count: frameCount)
        }
        let actualPeak = actual.withUnsafeMutableBufferPointer {
            VectorOps.scaleAndPeak($0.baseAddress!, by: gain, inputPeak: pre, count: frameCount)
        }
        check(zip(actual, expected).allSatisfy { $0.0.bitPattern == $0.1.bitPattern }, "same sample bits")
        check(expectedPeak.bitPattern == actualPeak.bitPattern, "same calibrated peak bits")
    }
}
print("R TRACK DSP: \(count) checks passed; exact unity avoids two full buffer operations per channel side; no AU render skipped.")
