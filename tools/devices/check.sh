#!/bin/sh
# USB-C device hot-plug rules on Linux (no Xcode): compiles Engine/DeviceRoute.swift with
# Tests/DeviceRouteSelfTest.swift and times one decision pass (it runs on the main thread, never
# the audio thread, but is kept tiny anyway).
# Usage: tools/devices/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
DeviceRouteSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("devices: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
// One pass's decisions, a million times.
var sum = 0
let t0 = Date()
for i in 0..<1_000_000 {
    let ch = DeviceRoute.outputChannels(hardware: 2 + (i & 15), clickPair: i & 3, immersiveWanted: 2)
    let s = DeviceRoute.sinkStep(inputEnabled: true, hasSink: i & 1 == 0, sinkChannels: 2, sinkRate: 48000,
                                 inputChannels: i & 3, inputRate: (i & 4) == 0 ? 48000 : 44100)
    sum &+= ch &+ (s == .keep ? 1 : 0) &+ (DeviceRoute.usableRate(Double(i)) == nil ? 0 : 1)
}
let us = Date().timeIntervalSince(t0)
print(String(format: "devices: one hot-plug decision pass %.3f µs (main thread, not audio) [%d]", us, sum & 1))
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Engine/DeviceRoute.swift" "$app/Tests/DeviceRouteSelfTest.swift" "$work/main.swift" -o "$work/devices"
"$work/devices"
