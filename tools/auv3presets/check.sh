#!/bin/sh
# AUv3 presets in the Library, the pure rules, on Linux (no Xcode): compiles
# Model/AUv3PresetList.swift and Tests/AUv3PresetListSelfTest.swift, runs them, then times the
# work the main thread does for a big plug-in collection (CPU).
# Usage: tools/auv3presets/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
AUv3PresetListSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("auv3presets: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
// CPU: 300 installed AUv3s with 128 factory + 64 saved presets each (57,600 presets). Tidying
// what each plug-in reports, planning the scan, sorting the folders and a cache save + load.
// Main-thread / background work when the Library opens; never on the audio thread.
var cache: [String: AUv3PresetSheet] = [:]
var installed: [AUv3PresetList.Installed] = []
let t0 = Date()
for i in 0..<300 {
    let factory = (0..<128).map { (Int($0), "Preset \(i).\($0)") }
    let user = (1...64).map { (-Int($0), "Mine \(i).\($0)") }
    let c = AUv3PresetList.clean(factory: factory, user: user)
    var s = AUv3PresetListSelfTest.sheet(String(format: "%04d", i), maker: "Maker \(i % 17)", name: "Plug \(i)", factory: c.factory, user: c.user)
    s.version = 1
    cache[s.key] = s
    installed.append(.init(key: s.key, version: 1))
}
let tClean = Date().timeIntervalSince(t0) * 1000
let t1 = Date()
let plan = AUv3PresetList.toRead(installed: installed, cache: cache, everything: false)
let folders = AUv3PresetList.withPresets(Array(cache.values))
let tPlan = Date().timeIntervalSince(t1) * 1000
let t2 = Date()
let data = AUv3PresetList.encode(cache)!
let back = AUv3PresetList.decode(data)
let tDisk = Date().timeIntervalSince(t2) * 1000
print(String(format: "auv3presets CPU: tidy 300 plug-ins %.1f ms (%.3f ms each, once per plug-in ever); plan + sort %.2f ms (%d to read, %d folders); cache %d KB save+load %.1f ms (background queue)",
             tClean, tClean / 300, tPlan, plan.count, folders.count, data.count / 1024, tDisk))
if !failed.isEmpty || back.count != 300 || tPlan > 16.7 || tClean / 300 > 2 { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/AUv3PresetList.swift" "$app/Tests/AUv3PresetListSelfTest.swift" "$work/main.swift" -o "$work/auv3presets"
"$work/auv3presets"
