#!/bin/sh
# Audio tracks like Logic's on Linux (no Xcode): compiles Model/AudioTrackInput.swift (the Input's
# sides, what a device offers, Autoselect's pick when devices come and go, default-patch
# references) with Tests/AudioTrackSelfTest.swift, then times the Input's side pick on the audio
# thread (once per monitoring track per block) and an Autoselect pass (main thread, per route change).
# Usage: tools/audiotrack/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
AudioTrackSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("audiotrack: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// Audio thread: 200 monitoring tracks pick their Input's sides and copy a 128-frame block, for
// 10 s of blocks at 48 kHz: percent of one core.
let frames = 128, blocks = 48_000 * 10 / 128
let inL = UnsafeMutablePointer<Float>.allocate(capacity: frames), inR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
let outL = UnsafeMutablePointer<Float>.allocate(capacity: frames), outR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
for i in 0..<frames { inL[i] = Float(i) / 128; inR[i] = -Float(i) / 128 }
var sink: Float = 0
let t0 = DispatchTime.now().uptimeNanoseconds
for b in 0..<blocks {
    for t in 0..<200 {
        let (l, r) = InputChannels.sides((b + t) % 3, left: inL, right: inR)
        outL.update(from: l, count: frames); outR.update(from: r, count: frames)
        sink += outL[t % frames] - outR[(t + 1) % frames]
    }
}
let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
print(String(format: "audiotrack CPU: 200 monitoring tracks picking their Input, 128-frame blocks at 48 kHz: %.3f %% of one core (sink %.1f)", pct, sink))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }

// Main thread: an Autoselect pass with 6 inputs, a million times.
let ports = (0..<6).map { InputPortInfo(uid: "p\($0)", name: "P\($0)", kind: $0 == 0 ? .builtIn : $0 == 5 ? .bluetooth : .wired) }
var picks = 0
let t1 = Date()
for i in 0..<1_000_000 { if InputAutoPick.choose(ports, arrived: i & 7 == 0 ? ["p3"] : [], current: "p\(i % 6)") == "p3" { picks += 1 } }
print(String(format: "audiotrack: one Autoselect pass %.3f µs (main thread, on a route change) [%d]", Date().timeIntervalSince(t1), picks & 1))
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/AudioTrackInput.swift" "$app/Tests/AudioTrackSelfTest.swift" "$work/main.swift" -o "$work/audiotrack"
"$work/audiotrack"
