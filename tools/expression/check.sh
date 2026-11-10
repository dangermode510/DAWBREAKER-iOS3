#!/bin/sh
# The piano roll's ⌘S expression rules on Linux (no Xcode): compiles Model/NoteExpression.swift +
# Model/PluginWindowLayout.swift (window frames) + Tests/NoteExpressionSelfTest.swift with a stand-in for MidiNote (the same fields).
# Usage: tools/expression/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
NoteExpressionSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("note expression: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$app/Model/NoteExpression.swift" "$app/Model/PluginWindowLayout.swift" "$app/Tests/NoteExpressionSelfTest.swift" "$work/main.swift" -o "$work/expr"
"$work/expr"
