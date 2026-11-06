#!/bin/sh
# The drum step sequencer's lane / step rules on Linux (no Xcode): compiles Model/SequencerSteps.swift +
# Tests/SequencerStepsSelfTest.swift with stand-ins for Region and MidiNote (the same fields).
# Usage: tools/sequencer/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var chance: Double? = nil
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
struct Region: Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats: Double = 0
    var looped = false
    var loopLengthBeats: Double = 0
    var notes: [MidiNote] = []
    var endBeats: Double { startBeats + lengthBeats }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SequencerStepsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("sequencer steps: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$app/Model/SequencerSteps.swift" "$app/Tests/SequencerStepsSelfTest.swift" "$work/main.swift" -o "$work/seq"
"$work/seq"
