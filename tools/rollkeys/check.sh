#!/bin/sh
# Piano roll keys on Linux (no Xcode):
#   1. every key on the roll's keyboard is named and the name fits its key at every row height the
#      roll zooms to (RollKeyLabel, Editors/RollKeyboard.swift);
#   2. \ = Trim Note End to Remove Overlaps and Shift-I = invert the selected notes (Model/NoteOverlaps.swift),
#      with every R ROLL KEYS line of Tests/RollKeysSelfTest.swift;
#   3. the CPU test: one \ press over 4,000 selected notes, against a frame;
#   4. ⌘T split, ⌘J join, ⌃M mute, ⌘R repeat and ⌥⇧\ extend ends to next chord (Model/RollNoteKeys.swift), and
#      note trims: press dead zone, short notes never jump, ⌥⇧ align ends (Model/NoteTrim.swift), with
#      their CPU per press over 4,000 selected notes;
#   5. source rules: the keys are in the shortcut list, each edit is one undo step, ⌘Q is Quantize and
#      never quits (taken before any menu, Quit out of every menu), the keyboard draws a name on every key.
# Usage: tools/rollkeys/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo "import Foundation"
  awk '/^struct MidiNote/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^enum RollKeyLabel/,/^}/' "$app/Editors/RollKeyboard.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
RollKeysSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("roll keys: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: a key press is rare, so this is per press: a 4,000-note legato line, every note selected.
var notes: [MidiNote] = []
for i in 0..<4000 { notes.append(MidiNote(pitch: 48 + i % 24, startBeats: Double(i) * 0.5, lengthBeats: 0.75)) }
let all = Set(notes.map(\.id))
let t0 = Date()
var trimmed = 0
for _ in 0..<20 { trimmed += NoteOverlaps.trimmed(notes, targets: all).count; _ = NoteFlip.pitches(notes, selected: all, mask: 0) }
let ms = Date().timeIntervalSince(t0) / 20 * 1000
print(String(format: "roll keys CPU: one \\ press over 4,000 selected notes %.3f ms (%d trimmed)", ms, trimmed / 20))
if ms > 16 { print("  FAIL a press takes longer than a frame"); exit(1) }
// ⌘T ⌘J ⌃M ⌘R ⌥⇧\ over the same 4,000 selected notes, the worst press of the five.
var worst = 0.0
func time(_ name: String, _ body: () -> Void) {
    let t = Date(); for _ in 0..<20 { body() }
    let m = Date().timeIntervalSince(t) / 20 * 1000
    print(String(format: "roll keys CPU: %@ over 4,000 selected notes %.3f ms", name, m)); worst = max(worst, m)
}
time("⌘T split") { _ = RollNoteKeys.split(notes, targets: RollNoteKeys.splitTargets(notes, selected: all, atContentBeat: 1000.25), atContentBeat: 1000.25) }
time("⌘J join") { _ = RollNoteKeys.join(notes, selected: all) }
time("⌃M mute") { var m = notes; RollNoteKeys.setMuted(&m, selected: all, RollNoteKeys.muting(m, selected: all)) }
time("⌘R repeat") { _ = RollNoteKeys.repeated(notes, selected: all, span: RollNoteKeys.repeatSpan(notes, selected: all, step: 0.25)) }
time("⌥⇧\\ legato") { _ = RollNoteKeys.legato(notes, targets: all) }
if worst > 16 { print("  FAIL a press takes longer than a frame"); exit(1) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Engine/NoteName.swift" "$app/Model/Scales.swift" "$app/Model/NoteOverlaps.swift" "$app/Model/RollNoteKeys.swift" "$app/Model/NoteTrim.swift" "$app/Tests/RollKeysSelfTest.swift" \
  "$work/model.swift" "$work/main.swift" -o "$work/rollkeys" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/rollkeys"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/Shortcuts.swift '"Invert selected notes (piano roll)", "i", .shift' "Shift-I must be in the shortcut list"
rule UI/Shortcuts.swift '"Trim Note End to Remove Overlaps (piano roll)", "\\"' "\\ must be in the shortcut list"
rule UI/Shortcuts.swift 'session.trimNoteEndsToRemoveOverlaps(regionID: rid, trackID: tid)' "\\ must trim in the open piano roll"
rule UI/Shortcuts.swift 'session.invertSelectedNotes(regionID: rid, trackID: tid)' "Shift-I must invert the selected notes in the open piano roll"
rule Model/Session+Notes.swift 'edit("Invert Notes")' "an inversion must be one undo step"
rule Model/Session+Notes.swift 'edit("Trim Note Ends")' "a trim must be one undo step"
rule DAWBREAKERApp.swift 'CommandQGuard.install()' "the ⌘Q guard must be installed at app launch"
# ⌘ is tested with contains (never ==), so ⌘⇧Q, ⌘⌥Q and the rest are caught too; the Q is matched
# by its key code as well as its character, so another keyboard layout cannot slip past.
rule DAWBREAKERApp.swift 'key.modifierFlags.intersection([.command, .shift, .alternate, .control]) == .command &&' "the exact quit chord must be caught while other modifier combinations remain assignable"
rule DAWBREAKERApp.swift '(key.keyCode == .keyboardQ || key.charactersIgnoringModifiers.lowercased() == "q")' "⌘Q is caught by key position and by character"
rule DAWBREAKERApp.swift 'guard let key = p.key, isReserved(key) else { continue }' "every press in the event goes through the ⌘Q test"
rule DAWBREAKERApp.swift 'if CommandQGuard.take(event) { return }' "⌘Q must be taken in sendEvent, before any menu can quit"
rule DAWBREAKERApp.swift 'MainMenuQuit.remove()' "Quit must come out of the menu bar at launch"
rule DAWBREAKERApp.swift 'MainMenuQuit.strip(builder)' "Quit must come out of the menu bar before iPadOS 26 too"
rule DAWBREAKERApp.swift '@objc dynamic func dawbreakerSendEvent' "the sendEvent swap must call through the runtime (dynamic), never itself"
rule UI/KeyHost.swift 'CommandQGuard.install()' "the ⌘Q guard must be installed when the key host joins a window"
rule UI/KeyHost.swift 'MainMenuQuit.remove()' "Quit must come out again after SwiftUI builds its menu"
# ⌘Q and Control-Q do nothing: no shortcut, no window key command, ⌘Q swallowed.
never() { if grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
never UI/Shortcuts.swift '"q", .control' "Control-Q must do nothing"
never UI/Shortcuts.swift '"q", .command' "⌘Q must do nothing"
never UI/KeyHost.swift 'add("q"' "no Q key command on the window"
rule DAWBREAKERApp.swift 'return isCommandQ' "⌘Q must be swallowed, not passed on"
rule UI/Shortcuts.swift '"Split Notes at Playhead (piano roll)", "t", .command' "⌘T must be Split Notes at Playhead in the roll"
rule UI/Shortcuts.swift '"Join Selected Notes (piano roll)", "j", .command' "⌘J must be Join Selected Notes"
rule UI/Shortcuts.swift '"Mute / Unmute Selected Notes (piano roll)", "m", .control' "⌃M must mute / unmute the selected notes"
rule UI/Shortcuts.swift '"Repeat Notes (piano roll)", "r", .command' "⌘R must repeat the selected notes"
rule UI/Shortcuts.swift '"Extend Ends to Next Chord (piano roll)", "\\", [.option, .shift]' "⌥⇧\\ must extend note ends to the next chord"
rule UI/Shortcuts.swift 'ShortcutTable.resolve(pressed, rollFocused: session.keyFocus == .editor' "a key the roll shares (⌘T) must be the roll's while it has the key focus"
rule UI/KeyHost.swift 'for s in ShortcutTable.published where' "a shared key must be published to UIKit once"
rule Model/Session+Notes.swift 'edit("Split Notes")' "a split must be one undo step"
rule Model/Session+Notes.swift 'edit("Join Notes")' "a join must be one undo step"
rule Model/Session+Notes.swift 'edit(on ? "Mute Notes" : "Unmute Notes")' "a mute must be one undo step"
rule Model/Session+Notes.swift 'edit("Repeat Notes")' "a repeat must be one undo step"
rule Model/Session+Notes.swift 'edit("Extend Ends to Next Chord")' "extending ends to the next chord must be one undo step"
rule Editors/RollNoteGrid.swift 'NoteTrim.live(dragX: Double(g.translation.width), started: trimLive)' "a note trim must wait for the drag to pass the dead zone"
rule Editors/RollNoteGrid.swift 'trimAligned = session.shiftHeld && session.optionHeld' "⌥⇧-drag on a note end must align the selected ends"
rule Editors/RollNoteGrid.swift 'note: view.hit(at: p).map' "the cursor must ask the same hit test as the press"
if grep -q 'let action = RollPointerRule.action(tool: tool, note: hitAt.map' "$app/Editors/RollNoteGrid.swift"; then :; else echo "  FAIL the press must use the shared hit test"; fail=1; fi
if awk '/if session.quickQuantizeOpen \{/,/^        \}$/' "$app/UI/Shortcuts.swift" | grep -q 'joinSelectedNotes\|repeatSelectedNotes'; then echo "  FAIL with Quick Quantize open, note keys must not run (they ran twice)"; fail=1; fi
rule Engine/MidiTrackPlayer.swift 'for n in played where !n.isMuted' "a muted note must never play"
rule Editors/RollNoteGrid.swift 'n.isMuted ? fill.opacity' "the roll must draw a muted note dimmed"
rule UI/TracksRegionView.swift 'if n.isMuted { muted.rects.append(rect) }' "a clip in the Tracks area must draw its muted notes dimmed"
rule Editors/RollKeyboard.swift 'ctx.draw(Text(RollKeyLabel.text(pitch))' "every key must draw its name"
if grep -q 'pitch % 12 == 0 && rowHeight' "$app/Editors/RollKeyboard.swift"; then echo "  FAIL names must not be limited to C keys or a row height"; fail=1; fi
rule Model/GetStartedText.swift '⇧I' "the piano roll tip must name Shift-I"
[ $fail -eq 0 ] && echo "roll keys sources: ok"
exit $fail
