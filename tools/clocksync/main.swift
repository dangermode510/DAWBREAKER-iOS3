import Foundation

var passed = 0, failed = 0
ClockSyncSelfTest.run { ok, what in
    if ok { passed += 1; print("ok: \(what)") } else { failed += 1; print("FAIL: \(what)") }
}

// CPU: what the MIDI thread adds per tick (the 96-tick fit) and the audio thread per block.
var log = ClockTickLog()
let start = Date()
for k in 0..<100_000 { log.add(seconds: Double(k) * 0.02) }
let perTick = Date().timeIntervalSince(start) / 100_000 * 1e9
var correcting = false, moved: Int64 = 0
let lockStart = Date()
for k in 0..<1_000_000 {
    if case .nudge(let n) = ClockLock.step(errorFrames: Double(k % 97), sampleRate: 48000, blockFrames: 256, correcting: &correcting) { moved += n }
}
let perBlock = Date().timeIntervalSince(lockStart) / 1_000_000 * 1e9
print(String(format: "clock sync: %.0f ns per incoming tick (MIDI thread), %.1f ns per block lock step (audio thread)", perTick, perBlock))
if perTick > 20_000 { failed += 1; print("FAIL: tick fit too slow") }

print("clocksync: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
