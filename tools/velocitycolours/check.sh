#!/bin/sh
# R VELOCITY COLOURS on Linux (no Xcode): notes coloured by velocity. Compiles the scale
# (Model/VelocityColours.swift) with NoteVelocity (lifted from Model/NoteVelocity.swift), runs Tests/VelocityColoursSelfTest.swift,
# times colouring a dense clip (CPU, percent of one core), prints the scale, then checks the piano
# roll grid and velocity lane draw from it.
# Usage: tools/velocitycolours/check.sh [path/to/swiftc]   (or SWIFTC=...)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
VelocityColoursSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("velocity colours: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
for v in [1, 16, 32, 48, 64, 80, 96, 112, 127] {
    let c = VelocityColours.rgb(v)
    print(String(format: "  %3d  hue %3.0f  rgb %.2f %.2f %.2f", v, VelocityColours.hue(v), c.r, c.g, c.b))
}
// CPU: the views use a ready table (UI/VelocityPaint.swift); building it, then one look-up per
// note for 2,000 notes redrawn 60 times a second for a minute.
let t0 = DispatchTime.now().uptimeNanoseconds
var table: [(r: Double, g: Double, b: Double)] = []
for _ in 0..<60 { table = (0...127).map { VelocityColours.rgb($0) } }
var sum = 0.0
for f in 0..<(60 * 60) { for n in 0..<2000 { sum += table[(n * 7 + f) & 127].r } }
let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 60 * 100
print(String(format: "velocity colours CPU: 2,000 notes at 60 fps: %.4f %% of one core (%.0f)", pct, sum.truncatingRemainder(dividingBy: 10)))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
{ echo "import Foundation"; awk '/^enum NoteVelocity \{/,/^}/' "$app/Model/NoteVelocity.swift"; } > "$work/lifted.swift"
"$swiftc" -O "$work/lifted.swift" "$app/Model/VelocityColours.swift" "$app/Tests/VelocityColoursSelfTest.swift" \
  "$work/main.swift" -o "$work/vc"
"$work/vc"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Editors/RollNoteGrid.swift 'VelocityPaint.selected(n.velocity) : VelocityPaint.note(n.velocity)' "piano roll notes must take their velocity colour"
rule Editors/VelocityLane.swift 'VelocityPaint.note(n.velocity)' "velocity lane stems must take their note's velocity colour"
rule UI/VelocityPaint.swift 'VelocityColours.rgb(v)' "the ready colours must come from the one scale"
rule Tests/SelfTest.swift 'VelocityColoursSelfTest.run(check)' "the app's self-test must run R VELOCITY COLOURS"
if grep -n 'base.opacity(0.45 + 0.55' "$app/Editors/RollNoteGrid.swift" >/dev/null; then echo "  FAIL the piano roll still shades notes by track colour"; fail=1; fi
[ $fail -eq 0 ] && echo "velocity colour sources: ok"
exit $fail
