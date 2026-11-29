#!/bin/sh
# Key focus and the arrow keys on Linux (no Xcode): compiles Model/KeyFocus.swift (Tab order, the
# window a touch lands in, track / region / note / strip steps, highest / lowest notes, Nudge
# Value) and Tests/KeyFocusSelfTest.swift, times the arrow rules, then checks the sources keep
# the rules (arrows go through the key focus, the border and touch probe are wired in both themes).
# Usage: tools/keyfocus/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
KeyFocusSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("key focus: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }

// CPU: one arrow press in a region of 5,000 notes (step to the next note) and ⌥↑ over all of
// them; key presses are rare, so this is per press, not per frame.
let notes = (0..<5000).map { i in (id: UUID(), start: Double(i / 4) * 0.25, pitch: 40 + i % 40) }
let items = notes.map { (id: $0.id, start: $0.start) }
let t0 = Date()
var hits = 0
for i in 0..<200 { if ArrowStep.onTimeline(items, picked: [notes[i * 7].id], at: 0, forward: true) != nil { hits += 1 } }
let step = Date().timeIntervalSince(t0) / 200
let t1 = Date()
for _ in 0..<50 { hits += ArrowStep.extremes(notes, highest: true).count }
let ext = Date().timeIntervalSince(t1) / 50
print(String(format: "key focus CPU: → in 5,000 notes %.3f ms a press, Option-↑ %.3f ms a press (%d)", step * 1000, ext * 1000, hits))
if step > 0.016 || ext > 0.016 { print("  FAIL an arrow press takes longer than a frame"); exit(1) }
SWIFT
"$swiftc" -O "$app/Model/KeyFocus.swift" "$app/Tests/KeyFocusSelfTest.swift" "$work/main.swift" -o "$work/keyfocus"
"$work/keyfocus"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/Shortcuts.swift 'session.arrowKey(key' "every arrow shortcut must go through the key focus"
rule UI/Shortcuts.swift 'session.cycleKeyFocus()' "Tab must move the key focus"
rule UI/Shortcuts.swift 'session.selectAllInKeyFocus(atBeat:' "Command-A must use the focused window"
rule Model/Session+KeyFocus.swift 'selectAllRegions(insideCycle: false)' "Arrangement Command-A must include regions outside the cycle"
rule Model/Session+KeyFocus.swift 'selectAllNotes(regionID: rid, trackID: tid)' "Piano roll Command-A must select notes"
rule UI/RootView.swift '.keyFocusArea(.tracks)' "the Tracks area must be a key focus window"
rule UI/RootView.swift '.keyFocusArea(.editor)' "the editor must be a key focus window"
rule UI/RootView.swift '.keyFocusArea(.mixer)' "the mixer (both themes) must be a key focus window"
rule UI/KeyHost.swift 'addGestureRecognizer(focusProbe)' "a touch must move the key focus"
rule UI/KeyFocusViews.swift 'state = .failed' "the touch probe must never take a touch"
rule UI/KeyFocusViews.swift 'allowsHitTesting(false)' "the focus border must take no touches"
rule Model/Session+KeyFocus.swift 'Up / down never move a fader' "↑ / ↓ in the mixer must never move a fader"
rule Editors/PianoRollView.swift 'Set Nudge Value' "the note menu must have Set Nudge Value"
rule UI/Shortcuts.swift 'case "Delete selection": session.deleteSelection(' "Delete must go only through the key focus (no editor case ahead of it)"
rule Model/Session+Notes.swift 'switch DeleteScope.of(keyFocus' "Delete must act on the focused window's selection only"
if awk '/func deleteSelection/,/^    }$/' "$app/Model/Session+Notes.swift" | awk '/case .notes:/{f=1} /case .audioEditor:/{f=0} f && /Region|deleteInTracksArea|deleteSelectedTracks/{bad=1} END{exit !bad}'; then
  echo "  FAIL Delete in the piano roll must never remove a clip or a track"; fail=1
fi
[ $fail -eq 0 ] && echo "key focus sources: ok"
exit $fail
