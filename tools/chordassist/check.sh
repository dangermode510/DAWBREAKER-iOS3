#!/bin/sh
# Chord Assist (the piano roll's Next Chord bubble) on Linux (no Xcode):
#   1. the pure theory (Model/ChordAssistTheory.swift, Model/ChordAssistSuggest.swift) with every
#      R CHORD line of Tests/ChordAssistSelfTest.swift: reading chords, the key, the four
#      suggestions, voicing, the slot, the gate and the bubble's placement;
#   2. the CPU test: a full analysis of a long region (512 chords + melody) as often as the
#      debounced live update can ask for it, as a percent of one core, against the 2 % limit;
#   3. source rules: nothing on the audio thread, the bubble watches its own box, every press
#      checks PressDown, auditions always stop, inserts are one undo step.
# Usage: tools/chordassist/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{ echo "import Foundation"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct MidiNote/,/^}/' "$app/Model/Regions.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ChordAssistSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("chord assist: \(passed) passed, \(failed.count) failed")
for f in failed.prefix(40) { print("  FAIL " + f) }

// Show the three reference progressions' answers.
let refs: [(String, [[Int]], MusicalKey)] = [
    ("Cmaj7 Am7 Fmaj7 ?", [[60, 64, 67, 71], [57, 60, 64, 67], [53, 57, 60, 64]], ChordAssistSelfTest.key()),
    ("Fm9 Dbmaj7 Bbm7 ?", [[53, 56, 60, 63, 67], [61, 65, 68, 72], [58, 61, 65, 68]], ChordAssistSelfTest.key()),
    ("Dm7 G7 Cmaj7 ?", [[62, 65, 69, 72], [55, 59, 62, 65], [60, 64, 67, 71]], ChordAssistSelfTest.key()),
]
for (label, chords, k) in refs {
    for advanced in [false, true] {
        var o = ChordAssistOptions(); o.advanced = advanced
        let s = ChordAssistSelfTest.suggest(ChordAssistSelfTest.progression(chords), key: k, options: o)
        let list = s.suggestions.map { "\($0.name) (\($0.role.rawValue), \($0.place.roman))" }.joined(separator: ", ")
        print("  \(label) [\(advanced ? "Advanced" : "Simple")] in \(s.key.name): \(list)")
    }
}

// CPU: 512 four-note chords (one every 2 beats) with a melody note between each: 2,560 notes.
var big: [MidiNote] = []
let shapes: [[Int]] = [[60, 64, 67, 71], [57, 60, 64, 67], [53, 57, 60, 64], [55, 59, 62, 65]]
for i in 0..<512 {
    big += ChordAssistSelfTest.notes(shapes[i % 4], at: Double(i) * 2, length: 2)
    big += ChordAssistSelfTest.notes([72 + i % 5], at: Double(i) * 2 + 1, length: 0.5)
}
var cache: [Int: RecognizedChord] = [:]
let cached: ([MidiNote]) -> RecognizedChord? = { c in
    let f = ChordGrouping.fingerprint(c)
    if let r = cache[f] { return r }
    let r = ChordGrouping.recognize(c); if let r { cache[f] = r }
    return r
}
let runs = 40
var t0 = Date()
var sink = 0
for _ in 0..<runs { sink &+= NextChord.suggest(notes: big, projectKey: MusicalKey(), options: ChordAssistOptions(), insertAt: nil, snap: 0.25, beatsPerBar: 4, contentStart: 0, recognize: cached).suggestions.count }
let msBig = Date().timeIntervalSince(t0) * 1000 / Double(runs)
// A typical progression region (16 chords).
let small = Array(big.prefix(80))
t0 = Date()
for _ in 0..<400 { sink &+= NextChord.suggest(notes: small, projectKey: MusicalKey(), options: ChordAssistOptions(), insertAt: nil, snap: 0.25, beatsPerBar: 4, contentStart: 0, recognize: cached).suggestions.count }
let msSmall = Date().timeIntervalSince(t0) * 1000 / 400
// The live update never runs during a drag, and at most once per debounce after edits (the
// debounce grows with the region: ChordAssistLive.debounce), never per frame or audio block.
func debounceMS(_ n: Int) -> Double { (0.15 + Double(n) / 4000) * 1000 }
let pctBig = msBig / debounceMS(big.count) * 100, pctSmall = msSmall / debounceMS(small.count) * 100
print(String(format: "chord assist CPU: 2,560-note region %.2f ms per analysis (%.2f %% of one core at the fastest re-analysis rate), 80-note region %.3f ms (%.3f %%) [%d]", msBig, pctBig, msSmall, pctSmall, sink % 7))
if !failed.isEmpty || pctSmall > 2 || pctBig > 2 { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/Scales.swift" "$app/Engine/ScaleDetect.swift" "$app/Model/ChordAssistTheory.swift" "$app/Model/ChordAssistSuggest.swift" "$app/Tests/ChordAssistSelfTest.swift" \
  "$work/model.swift" "$work/main.swift" -o "$work/chordassist" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/chordassist"

# Source rules.
bad=0
rule() { if ! eval "$1"; then echo "  FAIL $2"; bad=1; fi; }
eng="$app/Engine"
rule '! grep -rq "ChordAssist\|NextChord\|ChordGrouping" "$eng"' "nothing of Chord Assist runs in the engine (audio thread)"
sess="$app/Model/Session+ChordAssist.swift"; ui="$app/Editors/ChordAssistBubble.swift"
rule 'grep -q "let chordAssist = ChordAssistLive()" "$app/Model/Session.swift"' "the session keeps Chord Assist in its own box (no session-wide redraw)"
rule 'grep -q "@ObservedObject var live: ChordAssistLive" "$ui"' "the bubble watches only its own box"
rule 'grep -q "DispatchQueue(label: \"DAWBREAKER.ChordAssist\"" "$sess"' "analysis runs on its own background queue"
rule 'grep -q "debounce" "$sess"' "live updates are debounced"
rule 'grep -q "PressDown.grabMayStart(started: false)" "$ui"' "a chord press checks PressDown (a trackpad scroll never auditions)"
rule 'grep -q "chordAssistAuditionStop" "$ui" && grep -q "onDisappear" "$ui"' "an audition always stops (release, cancel, bubble gone)"
rule 'grep -q "edit(\"Add Chord\")" "$sess"' "inserting a chord is one undo step"
rule '! grep -Eq "LongPressGesture[[:space:]]*\(|\.(contextMenu|dawContextMenu)[[:space:]]*(\(|\{)" "$ui"' "the bubble opens no menu on a hold (menus stay on two-finger tap / right-click)"
rule 'grep -q "ChordAssistLayer(" "$app/Editors/RollNoteGrid.swift"' "the piano roll grid hosts the bubble"
echo "chord assist source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
