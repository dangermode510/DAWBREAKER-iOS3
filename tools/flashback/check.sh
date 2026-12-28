#!/bin/sh
# Flashback Capture's rules and rolling histories on Linux (no Xcode): compiles
# Engine/Flashback.swift + Tests/FlashbackSelfTest.swift with a stand-in RealtimeLock.
# Usage: tools/flashback/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/lock.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
FlashbackSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("flashback: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
// CPU: the audio thread's share. 60 s of quiet input (the signal scan's worst case: every
// sample looked at) pushed in 256-frame blocks, and a MIDI ring taking 1,000 events a second.
let ring = FlashbackAudioRing()
ring.prepare(frames: 64 * 48000)
let quiet = [Float](repeating: 0.001, count: 256)
var t0 = Date()
quiet.withUnsafeBufferPointer { q in
    for k in 0..<(60 * 48000 / 256) {
        ring.push(q.baseAddress!, q.baseAddress!, count: 256, songFrame: Int64(k * 256), playing: true, clock: Int64(k * 256), run: 1, lap: UInt32(k / 375))
    }
}
let audioShare = Date().timeIntervalSince(t0) / 60 * 100
let mring = FlashbackMIDIRing()
t0 = Date()
for k in 0..<60_000 { mring.push(beat: Double(k), clock: Int64(k), run: 1, lap: 0, playing: true, status: 0xB0, pitch: 1, velocity: UInt8(k & 127)) }
let midiShare = Date().timeIntervalSince(t0) / 60 * 100
print(String(format: "flashback CPU: audio history %.4f %% of one core, MIDI history (1,000 events/s) %.5f %% (limit 2 %%)", audioShare, midiShare))
if !failed.isEmpty || audioShare > 2 || midiShare > 2 { exit(1) }
SWIFT
"$swiftc" -O "$work/lock.swift" "$app/Engine/Flashback.swift" "$app/Model/MIDI2Voice.swift" "$app/Tests/FlashbackSelfTest.swift" "$work/main.swift" -o "$work/flashback"
"$work/flashback"

# The overdub entry asks the engine for one ring by UUID. The enumerated ring list is an array.
grep -Fq 'func flashbackRing(for trackID: UUID) -> FlashbackMIDIRing? { players[trackID]?.flashback }' "$app/Engine/AudioEngine.swift"
grep -q 'engine.flashbackRing(for: id)' "$app/Model/Session+Flashback.swift"
