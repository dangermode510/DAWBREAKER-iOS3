#!/bin/sh
# Nothing moves on screen for nothing (review fixes, 2026-11-17):
#   1. no SwiftUI repeatForever loop anywhere (a breathing lamp is a Core Animation loop,
#      BreathingHalo in UI/InstrumentFaceKit.swift);
#   2. no face screen runs its timeline gated by Reduce Motion alone: it moves with the sound
#      (SignalMotionGate / MotionGate) — only the ROTARY SPEAKER horn's motor turns regardless
#      of sound, and it too stops drawing while its motor stands still;
#   3. LOCKSMITH's note sphere turns only while previewing or rippling and honours Reduce Motion;
#   4. the FM, AM and LFO screens use SignalMotionGate.
# Usage: tools/idlemotion/check.sh
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../DAWBREAKER.swiftpm" || exit 1
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

n=$(grep -rn "repeatForever" --include=*.swift . | grep -v "^[^:]*:[0-9]*:\s*//" | wc -l)
[ "$n" -eq 0 ] && ok || bad "SwiftUI repeatForever loops left ($n)"

n=$(grep -rln "paused: clock.reduceMotion)" --include=*.swift . | grep -v "UI/FaceExtras2.swift" | wc -l)
[ "$n" -eq 0 ] && ok || bad "face timelines gated by Reduce Motion alone ($n files)"
n=$(grep -c "paused: clock.reduceMotion)" UI/FaceExtras2.swift)
[ "$n" -eq 0 ] && ok || bad "no FaceExtras2 timeline runs on Reduce Motion alone ($n)"
awk '/^struct RotaryHorn500/,/^}/' UI/FaceExtras2.swift | grep -q "paused: clock.reduceMotion || hz <= 0)" && ok || bad "the rotary horn runs regardless of sound but pauses while its motor stands still"

grep -q "private var turning: Bool { !reduceMotion && (rippling || !lit.isEmpty) }" UI/ChordGeneratorWindow.swift && ok || bad "LOCKSMITH sphere turns only while previewing or rippling"
grep -q "paused: !on || scenePhase != .active" UI/ChordGeneratorWindow.swift && ok || bad "LOCKSMITH sphere's timeline pauses at rest"
grep -q "BreathingHalo(color:" UI/InstrumentFaceKit.swift && ok || bad "KitFaceLamp breathes on a Core Animation layer"

for s in "UI/FaceExtras2.swift:FMScope500" "UI/FaceNewParts.swift:ModScope500" "UI/GearFaces.swift:LFOTraceView"; do
  f=${s%%:*}; t=${s#*:}
  awk "/^struct $t/,/^}/" "$f" | grep -q "SignalMotionGate(meter: meter)" && ok || bad "$t moves with the sound (SignalMotionGate)"
done

echo "idlemotion: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
