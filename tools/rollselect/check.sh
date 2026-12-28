#!/bin/sh
# Drag-select in the piano roll on Linux (no Xcode): SelectAudition (Editors/RollKeyboard.swift)
# plays each note the moment the box reaches it (R ROLL SELECT), never twice while it stays in
# the box, again after it leaves and comes back, one voice per pitch, a retriggered pitch stops
# first, and a late release never cuts a pitch played again since. Source rules: the grid selects
# and plays on every drag step and scroll step, stops on take-back / close. Then times a box
# sweeping a 2,000-note clip (CPU).
# Usage: tools/rollselect/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
{ echo "import Foundation"
  awk '/^final class NoteAudition/,/^}/; /^final class SelectAudition/,/^}/' "$app/Editors/RollKeyboard.swift"
  cat <<'SWIFT'
var bad = 0, passed = 0
func expect(_ ok: Bool, _ m: String) { if ok { passed += 1 } else { bad += 1; print("  FAIL R ROLL SELECT: " + m) } }
var log: [String] = []
let on: (Int, Int) -> Void = { log.append("on \($0) \($1)") }
let off: (Int) -> Void = { log.append("off \($0)") }
let c = UUID(), e = UUID(), g = UUID(), c2 = UUID()
let a = SelectAudition()
a.begin()
// The box reaches C: C plays at once.
var r = a.step([(c, 60, 90)], on: on, off: off)
expect(log == ["on 60 90"] && r.pitches == [60], "the first note the box reaches plays at once (\(log))")
// The box grows over E and G: only the new ones play, lowest first.
log = []; r = a.step([(c, 60, 90), (g, 67, 80), (e, 64, 100)], on: on, off: off)
expect(log == ["on 64 100", "on 67 80"], "only notes that just came in play, lowest first (\(log))")
// Same box again (finger still): nothing plays.
log = []; r = a.step([(c, 60, 90), (g, 67, 80), (e, 64, 100)], on: on, off: off)
expect(log.isEmpty && r.pitches.isEmpty, "a note that stays in the box never plays again (\(log))")
// The box shrinks off G, then grows back over it: G plays again (it is still ringing: stops first).
log = []; a.step([(c, 60, 90), (e, 64, 100)], on: on, off: off)
expect(log.isEmpty, "a note leaving the box makes no sound")
log = []; r = a.step([(c, 60, 90), (e, 64, 100), (g, 67, 80)], on: on, off: off)
expect(log == ["off 67", "on 67 80"], "a note back in the box retriggers (\(log))")
// Two notes on one pitch reached together: one voice, the louder velocity, clamped to MIDI.
let b = SelectAudition(); log = []
b.step([(c, 60, 50), (c2, 60, 300)], on: on, off: off)
expect(log == ["on 60 127"], "one voice per pitch at the louder velocity (\(log))")
// Late release: C reached at step 1, the same pitch (another note) reached at step 2. Step 1's
// release must not cut step 2's note; step 2's release stops it.
let d = SelectAudition(); log = []
let r1 = d.step([(c, 60, 90)], on: on, off: off)
let r2 = d.step([(c, 60, 90), (c2, 60, 70)], on: on, off: off)
log = []; d.release(r1.pitches, token: r1.token, off: off)
expect(log.isEmpty, "an older release never cuts a pitch played again since (\(log))")
d.release(r2.pitches, token: r2.token, off: off)
expect(log == ["off 60"] && d.ringing.isEmpty, "the latest release stops the pitch (\(log))")
// Take-back / window closing: everything ringing stops, and the box starts empty.
let t = SelectAudition()
t.step([(c, 60, 90), (e, 64, 90)], on: { _, _ in }, off: { _ in })
log = []; t.stop(off)
expect(log == ["off 60", "off 64"] && t.ringing.isEmpty && t.inside.isEmpty, "stop silences every ringing note (\(log))")
// A new box: notes from the last box play again when reached; still-ringing ones retrigger.
let n = SelectAudition()
n.step([(c, 60, 90)], on: { _, _ in }, off: { _ in })
n.begin(); log = []
n.step([(c, 60, 90)], on: on, off: off)
expect(log == ["off 60", "on 60 90"], "a new box plays its notes again (\(log))")
// Out-of-range pitches skipped; a huge sweep in one step plays at most NoteAudition.limit.
let big = SelectAudition(); var count = 0
big.step((0..<60).map { (UUID(), 30 + $0, 100) } + [(UUID(), 200, 100)], on: { _, _ in count += 1 }, off: { _ in })
expect(count == NoteAudition.limit, "a big sweep in one step sounds at most \(NoteAudition.limit) notes (got \(count))")
// CPU: a box sweeping across a 2,000-note clip, one step per frame, 600 steps.
let notes = (0..<2000).map { (id: UUID(), pitch: 36 + ($0 * 7) % 48, velocity: 100, start: Double($0) * 0.25) }
let s = SelectAudition()
let t0 = Date()
for k in 0..<600 {
    let edge = Double(k) * 500.0 / 600
    s.step(notes.filter { $0.start < edge && $0.start + 0.25 > max(0, edge - 64) }.map { ($0.id, $0.pitch, $0.velocity) },
           on: { _, _ in }, off: { _ in })
}
let per = Date().timeIntervalSince(t0) / 600
let pct = per * 60 * 100
print(String(format: "roll select: %d passed, %d failed; box over 2,000 notes: %.3f ms a step (%.2f %% of a core at 60 Hz)", passed, bad, per * 1000, pct))
if pct > 2 { print("  FAIL R ROLL SELECT CPU: over 2 % of a core"); bad += 1 }
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/main.swift"
"$swiftc" -O "$work/main.swift" -o "$work/rollselect" 2> "$work/err" || { cat "$work/err"; exit 1; }
"$work/rollselect" || fail=1

# Source rules: the grid selects and plays while the box moves, not only on lift.
grid="$app/Editors/RollNoteGrid.swift"
rule() { if grep -qF -- "$1" "$grid"; then :; else echo "  FAIL source: $2"; fail=1; fi; }
python3 - "$grid" <<'PYTHON' || fail=1
from pathlib import Path
import re,sys
s=Path(sys.argv[1]).read_text()
def need(p,msg):
    assert re.search(p,s,re.S),msg
need(r'case \.lasso:\s*followSelect\(g.location\)\s*lassoStep\(\)', 'every lasso step must select')
need(r'\.onChange\(of: scrollBeats\)\s*\{[^}]*marqueeStep\(\); lassoStep\(\); scrolledUnderMove\(\)', 'horizontal scroll must select')
need(r'\.onChange\(of: scrollRows\)\s*\{[^}]*lassoStep\(\); scrolledUnderMove\(\)', 'vertical scroll must select')
need(r'RollGeometry.noteTap\(tool: session.activeTool\(\.pianoRoll\)\) == \.select\(audition: true\)', 'only audition tool plays selection')
need(r'private func takeBack\(\)\s*\{.*?stopAudition\(\)\s*stopSelectAudition\(\)', 'take-back silences selection')
need(r'\.onDisappear\s*\{[^}]*stopAudition\(\); stopSelectAudition\(\)', 'closing the roll silences selection')
PYTHON
rule 'selectAudition.begin()' "a new box starts empty"
[ $fail -eq 0 ] && echo "roll select source rules OK"
exit $fail
