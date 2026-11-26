#!/bin/sh
# Mouse wheel sets note and Stamp length in the piano roll, on Linux (no Xcode), R ROLL WHEEL:
# the pure rules in Model/RollWheel.swift (which job a notch does from the keys held, one snap
# step a notch, a note never shorter than a step, the Stamp on the grid between one step and
# 16 bars, the flash's length label) and their cost, then source rules: the roll's scroll handler
# asks the wheel first, only a mouse wheel is taken (trackpad scrolls still scroll), a held press
# keeps it a scroll, a wheel turn is one undo step, the Stamp outline and the placed chord share
# the set length, ⌘↑ / ⌘↓ do the same from the keyboard, placed notes are left unselected and a
# plain wheel scroll never takes back the grid (no earlier selection brought back).
# Usage: tools/rollwheel/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append("R ROLL WHEEL: " + msg) } }
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

// Which job a notch does.
typealias J = RollWheel.Job
check(RollWheel.job(command: false, option: false, shift: false, stampPicked: false, notesSelected: true) == .noteLength, "selected notes + plain wheel = note length")
check(RollWheel.job(command: false, option: false, shift: false, stampPicked: true, notesSelected: false) == .scroll, "nothing selected, no ⌘ = scroll (even with the Stamp picked)")
check(RollWheel.job(command: true, option: false, shift: false, stampPicked: true, notesSelected: true) == .stampLength, "⌘ + Stamp picked = Stamp length (before the selected notes)")
check(RollWheel.job(command: true, option: false, shift: false, stampPicked: false, notesSelected: true) == .scroll, "⌘ without the Stamp keeps the ⌘ scroll (axes swapped)")
check(RollWheel.job(command: false, option: true, shift: false, stampPicked: true, notesSelected: true) == .scroll, "⌥ keeps the zoom")
check(RollWheel.job(command: true, option: false, shift: true, stampPicked: true, notesSelected: true) == .scroll, "⇧ keeps its scroll")
check(RollWheel.steps(dy: 7) == 1 && RollWheel.steps(dy: -0.5) == -1 && RollWheel.steps(dy: 0) == 0, "a notch up is +1, down −1, no travel nothing")

// Note length: one snap step a notch, the same amount on every note, never below a step.
check(near(RollWheel.noteLength(1, steps: 1, step: 0.25), 1.25), "a 1/16 snap notch adds a sixteenth")
check(near(RollWheel.noteLength(1, steps: -1, step: 0.25), 0.75), "a notch down takes a sixteenth")
check(near(RollWheel.noteLength(0.25, steps: -1, step: 0.25), 0.25), "a note never gets shorter than one step")
check(near(RollWheel.noteLength(0.125, steps: -1, step: 0.25), 0.125), "a note already shorter than a step stays as it is")
check(near(RollWheel.noteLength(0.125, steps: 1, step: 0.25), 0.375), "lengthening a short note adds a whole step")
check(near(RollWheel.noteLength(2, steps: 3, step: 1), 5), "three notches at a 1/4 snap add three beats")
check(near(RollWheel.noteLength(2, steps: 1, step: 0), 2), "no step: nothing changes")

// Stamp length: on the grid, one step a notch, between one step and 16 bars.
check(near(RollWheel.stampLength(4, steps: 1, step: 0.25, beatsPerBar: 4), 4.25), "Stamp: a notch adds a step")
check(near(RollWheel.stampLength(4, steps: -2, step: 1, beatsPerBar: 4), 2), "Stamp: two notches down at a 1/4 snap take two beats")
check(near(RollWheel.stampLength(0.25, steps: -1, step: 0.25, beatsPerBar: 4), 0.25), "Stamp: never shorter than a step")
check(near(RollWheel.stampLength(64, steps: 1, step: 1, beatsPerBar: 4), 64), "Stamp: never longer than 16 bars")
check(near(RollWheel.stampLength(1.3, steps: 0, step: 0.5, beatsPerBar: 4), 1.5), "Stamp: a length set at another snap lands on this snap's grid")
check(near(RollWheel.stampLength(48, steps: 1, step: 4, beatsPerBar: 3), 48), "Stamp: 16 bars of 3/4 at a 4-beat step stays on the grid (48)")

// The flash's label.
check(RollWheel.label(4, beatsPerBar: 4) == "1 BAR", "label: 1 BAR (\(RollWheel.label(4, beatsPerBar: 4)))")
check(RollWheel.label(9, beatsPerBar: 4) == "2 BARS 1 BEAT", "label: 2 BARS 1 BEAT (\(RollWheel.label(9, beatsPerBar: 4)))")
check(RollWheel.label(3, beatsPerBar: 4) == "3 BEATS", "label: 3 BEATS")
check(RollWheel.label(0.5, beatsPerBar: 4) == "1/8", "label: half a beat = 1/8 (\(RollWheel.label(0.5, beatsPerBar: 4)))")
check(RollWheel.label(1.25, beatsPerBar: 4) == "1 BEAT 1/16", "label: 1 BEAT 1/16 (\(RollWheel.label(1.25, beatsPerBar: 4)))")
check(RollWheel.label(1.0 / 3, beatsPerBar: 4) == "1/12", "label: a triplet eighth = 1/12 (\(RollWheel.label(1.0 / 3, beatsPerBar: 4)))")

// CPU: a notch on a 2,000-note chord selection (UI thread, once a notch).
let t0 = Date(); var acc = 0.0
for i in 0..<2_000_000 { acc += RollWheel.noteLength(Double(i % 64) * 0.125, steps: i % 2 == 0 ? 1 : -1, step: 0.25) }
let ns = Date().timeIntervalSince(t0) * 1e9 / 2_000_000
check(ns < 50, "a note's length step took \(ns) ns (budget 50 ns)")
print(String(format: "roll wheel: %d passed, %d failed (note step %.2f ns, %.0f)", passed, failed.count, ns, acc))
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/RollWheel.swift" "$work/main.swift" -o "$work/rollwheel"
"$work/rollwheel"

# Source rules.
bad=0
rule() { if ! eval "$1"; then echo "  FAIL R ROLL WHEEL SOURCE: $2"; bad=1; fi; }
take="$app/Editors/RollWheelTake.swift"; roll="$app/Editors/PianoRollView.swift"; grid="$app/Editors/RollNoteGrid.swift"
tools="$app/Model/Session+Tools.swift"; keys="$app/UI/Shortcuts.swift"
rule 'grep -q "return RollWheelTake.take(g, overGrid: overGrid, regionID: region.id, trackID: track.id, session: session)" "$roll"' "the roll's scroll handler must ask the wheel first"
rule 'grep -q "wheelStandsDragsAside: false" "$roll" && grep -q "if parent.wheelStandsDragsAside { parent.onTwoFingers" "$app/Editors/TwoFingerGestures.swift"' "the roll's wheel must not take back the Stamp outline"
rule 'grep -q "guard Trackpad.isWheel(g)" "$take"' "only a mouse wheel is taken; trackpad scrolls still scroll"
rule 'grep -q "guard overGrid, !PressDown.isDown else { return false }" "$take"' "a wheel over the keyboard or with a press held scrolls"
rule 'grep -q "commit: true, label: \"Note Length\") { _ in }" "$take" && grep -q "asyncAfter(deadline: .now() + idle" "$take"' "a wheel turn must be one undo step"
rule 'grep -q "RollWheelTake.finish(session)" "$grid"' "a press must end a wheel turn first (its own undo step)"
rule '[ $(grep -c "session.stampLength(snap: newNoteLength)" "$grid") -eq 2 ]' "the Stamp outline and the placed chord must use the same set length"
rule '! grep -q "StampChord.length(snap:" "$grid"' "the grid must not use the default Stamp length directly"
rule 'grep -q "stampLengthBeats ?? StampChord.length(snap: snap, beatsPerBar: beatsPerBar)" "$tools"' "no length set = the default Stamp length"
rule 'grep -q "RollWheel.noteLength(notes\[i\].lengthBeats, steps: steps, step: step)" "$tools" && grep -q "let step = rollCommandStep" "$tools"' "notes step by the roll's snap"
rule 'grep -q "\.upArrow, .command, label: \"Cmd-↑\"" "$keys" && grep -q "\.downArrow, .command, label: \"Cmd-↓\"" "$keys" && grep -q "if session.stampLengthKeysOn { session.stepStampLength(steps) }" "$keys"' "⌘↑ / ⌘↓ must set the Stamp (or note) length"
rule '[ $(grep -c "session.selectedNoteIDs = RollPlacement.selectionAfterPlacing" "$grid") -eq 3 ] && grep -q "static let selectionAfterPlacing: Set<UUID> = \[\]" "$app/Model/RollWheel.swift"' "notes the Stamp, Pencil or Paint place must be left unselected (the wheel then scrolls)"
rule '! grep -q "session.selectedNoteIDs = Set(notes.map" "$grid"' "a placed Stamp chord must not stay selected"
rule 'grep -q "let standsAside = !(wheel \&\& !parent.wheelStandsDragsAside \&\& !PressDown.isDown)" "$app/Editors/TwoFingerGestures.swift" && grep -q "if standsAside { parent.onTwoFingers?(true) }" "$app/Editors/TwoFingerGestures.swift"' "a plain wheel scroll in the roll must never take back the grid (no old selection back, no refused clicks)"
echo "roll wheel source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
