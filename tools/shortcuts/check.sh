#!/bin/sh
# Custom keyboard shortcuts and the command palette on Linux (no Xcode): compiles the real
# Model/ShortcutBindings.swift and runs R SHORTCUTS: labels read like the built-in ones; a
# shortcut can't take another's keys (piano roll ones may share with app-wide ones), a lone
# modifier, or ⌘Q; the fixed four keep theirs; setting a shortcut back to its default drops the
# change; the palette's search finds by word starts, title starts first. Then checks the wiring:
# the table applies this iPad's changes, Settings offers Change / Reset, the key host captures
# the keys and publishes the commands again, ⌘K opens the palette and its entries run through
# the same path as the keys.
# Usage: tools/shortcuts/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + "R SHORTCUTS: " + what); if !ok { failures += 1 } }

let cmdS = KeyChord(key: "S", modifiers: KeyChord.command | KeyChord.shift)
check(cmdS.label == "Shift-Cmd-S" && cmdS.key == "s", "labels read like the list's (\(cmdS.label))")
check(KeyChord(key: "x", modifiers: KeyChord.control).label == "Ctrl-X" && KeyChord(key: "up", modifiers: 0).label == "↑"
      && KeyChord(key: "s", modifiers: 15).label == "Ctrl-Opt-Shift-Cmd-S", "Ctrl, Opt, Shift, Cmd in that order; arrows as arrows")

let defaults: [(name: String, chord: KeyChord)] = [
    ("Play / Stop", KeyChord(key: "space", modifiers: 0)),
    ("Mixer", KeyChord(key: "x", modifiers: 0)),
    ("An app-wide ⌘T row", KeyChord(key: "t", modifiers: KeyChord.command)),
    ("Split Notes at Playhead (piano roll)", KeyChord(key: "t", modifiers: KeyChord.command)),
    ("Save Project", cmdS),
]
var overrides: [String: KeyChord] = ["Mixer": KeyChord(key: "m", modifiers: KeyChord.option), "Play / Stop": KeyChord(key: "p", modifiers: 0)]
var now = ShortcutCustomizing.effective(defaults: defaults, overrides: overrides)
check(now["Mixer"] == KeyChord(key: "m", modifiers: KeyChord.option), "a change replaces the default")
check(now["Play / Stop"] == KeyChord(key: "p", modifiers: 0), "Play follows its saved binding")

check(ShortcutCustomizing.problem(cmdS, for: "Mixer", current: now) == "Shift-Cmd-S is already Save Project", "another shortcut's keys are refused, naming it")
check(ShortcutCustomizing.problem(KeyChord(key: "t", modifiers: KeyChord.command), for: "Mixer", current: now) != nil, "an app-wide shortcut can't take another app-wide one's keys")
check(ShortcutCustomizing.problem(KeyChord(key: "x", modifiers: KeyChord.command), for: "Split Notes at Playhead (piano roll)", current: now) == nil,
      "a piano roll shortcut may share keys with an app-wide one")
check(ShortcutCustomizing.problem(KeyChord(key: "", modifiers: KeyChord.shift), for: "Mixer", current: now) != nil, "a lone modifier is refused")
check(ShortcutCustomizing.problem(KeyChord(key: "j", modifiers: 0), for: "Play / Stop", current: now) == nil, "transport commands can be rebound")
check(ShortcutCustomizing.problem(KeyChord(key: "j", modifiers: KeyChord.option), for: "Mixer", current: now) == nil, "free keys are taken")
overrides = ShortcutCustomizing.setting(KeyChord(key: "x", modifiers: 0), for: "Mixer", default: KeyChord(key: "x", modifiers: 0), in: overrides)
check(overrides["Mixer"] == nil, "setting a shortcut back to its default drops the change")

check(ShortcutCustomizing.problem(KeyChord(key: "q", modifiers: KeyChord.control), for: "Mixer", current: now) == nil, "Control-Q is free: no shortcut claims it")
let titles = ["Mixer", "Export Mix…", "Save Version…", "Metronome On / Off", "Mute (selected track)"]
let extras = ["X", "", "", "K", "M"]
check(CommandSearch.rank("mixe", titles: titles, extras: extras) == [0], "\"mixe\" finds Mixer only (word starts)")
check(CommandSearch.rank("ort", titles: titles, extras: extras).isEmpty, "the middle of a word doesn't match")
check(CommandSearch.rank("mix", titles: titles, extras: extras) == [0, 1], "title starts first, then the rest in order")
check(CommandSearch.rank("save ver", titles: titles, extras: extras) == [2], "every typed word must match")
check(CommandSearch.rank("", titles: titles, extras: extras) == [0, 1, 2, 3, 4], "nothing typed lists everything")
check(CommandSearch.rank("k", titles: titles, extras: extras) == [3], "a key's label finds its command")
print(failures == 0 ? "shortcuts: all checks passed" : "shortcuts: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 -module-name ShortcutsCheck -o "$work/check" "$work/main.swift" "$app/Model/ShortcutBindings.swift" 2>&1 \
  | grep -v warning: | grep -B1 -A3 error: && exit 1
"$work/check"

fail=0
rule() { if grep -qF -- "$2" "$app/$1"; then echo "ok   $3"; else echo "FAIL $3 ($1)"; fail=1; fi; }
rule UI/Shortcuts.swift 'ShortcutCustomizing.effective(' "the table applies this iPad's changes"
rule UI/Shortcuts.swift 'Shortcut(.navigation, "Command Palette", "k", .command, label: "Cmd-K")' "⌘K is the command palette"
rule UI/Shortcuts.swift 'case "Command Palette": session.commandPaletteOpen = true' "⌘K opens it"
rule UI/Shortcuts.swift 'CommandPaletteRunner.shared.run = { name in' "palette entries run through the keys' own path"
rule UI/Shortcuts.swift 'session.captureShortcut(s.name)' "Settings offers Change on every row"
rule UI/KeyHost.swift 'session.finishShortcutCapture(' "the key host captures the new keys"
rule UI/KeyHost.swift 'ShortcutTable.changedNotification' "the key commands are published again after a change"
rule UI/RootView.swift 'CommandPaletteView(' "the palette shows over the app"
rule Model/Settings.swift '@Published var shortcutOverrides: [String: KeyChord]' "changes are kept on this iPad"
[ $fail = 0 ] && echo "shortcuts: wiring passed" || exit 1

# Caps Lock: compile the exact state reconciler used by the app's event hook.
{
    echo 'import Foundation'
    awk '/^struct CapsTypingSync /,/^}/' "$app/UI/KeyHost.swift"
    cat <<'SWIFT'
var checks = 0
func expect(_ condition: Bool, _ label: String) {
    checks += 1
    if !condition { fatalError("R CAPS LOCK: " + label) }
}
var sync = CapsTypingSync()
var on = false
func ui(_ flag: Bool, began: Bool = false, ended: Bool = false,
        ordinary: Bool = false, at: Double) {
    on = sync.ui(current: on, flagsOn: flag, capsBegan: began, capsEnded: ended, ordinaryKey: ordinary, now: at)
}
func gc(_ pressed: Bool, at: Double) {
    on = sync.gc(current: on, pressed: pressed, now: at)
}
// iPadOS can deliver the lock's change as a modifier-only began/ended pair.
ui(true, began: true, at: 1); expect(on, "UIKit modifier-only activation")
ui(false, ended: true, at: 2); expect(!on, "UIKit modifier-only deactivation without other key")
// Both orderings of the same physical event must change state only once.
ui(true, began: true, at: 3); gc(true, at: 3.01); expect(on, "UIKit-first paired down")
gc(true, at: 3.02); expect(on, "duplicate down doesn't toggle")
gc(false, at: 3.03); ui(true, ended: true, at: 3.03); expect(on, "physical release leaves latch on")
gc(true, at: 4); expect(!on, "GC-first deactivation immediately")
ui(true, began: true, at: 4.01); expect(!on, "stale Caps-only began flag cannot undo prediction")
ui(false, ended: true, at: 4.04); gc(false, at: 4.05); expect(!on, "correct event state confirms down")
gc(true, at: 5); expect(on, "GC-only on")
gc(false, at: 5.03); expect(on, "GC-only physical up does not turn off")
gc(true, at: 5.06); expect(!on, "rapid second GC down toggles off")
gc(false, at: 5.09); expect(!on, "second release doesn't toggle")
// Reported lock state is authoritative on ordinary keyboard events (including a lock set out of app).
ui(true, ordinary: true, at: 6); expect(on, "initial or missed lock state reconciled")
ui(false, at: 6.01); expect(on, "non-key / held or cancelled press cannot change state")
ui(false, ordinary: true, at: 6.3); expect(!on, "ordinary event reconciles lost notification")
// Fresh lock changes are not eaten by an expired pairing marker.
ui(true, began: true, at: 7); expect(on, "UIKit only on")
gc(true, at: 8); expect(!on, "old UIKit edge never consumes a new physical press")
gc(false, at: 8.04)
ui(false, ended: true, at: 8.25); expect(!on, "observed release confirms state")
sync = CapsTypingSync()
gc(true, at: 10); expect(on, "reconnect clears physical repeat state")
gc(false, at: 10.03)
ui(false, ordinary: true, at: 11); expect(!on, "focus return resynchronizes real lock")
print("R CAPS LOCK: \(checks) checks passed")
SWIFT
} > "$work/caps.swift"
"$swiftc" "$work/caps.swift" -o "$work/caps"
"$work/caps"
"$swiftc" -parse "$app/UI/KeyHost.swift" "$app/DAWBREAKERApp.swift"
grep -qF 'WindowSpace.host?.observeCapsEvent(event)' "$app/DAWBREAKERApp.swift"
grep -qF 'flagsOn: event.modifierFlags.contains(.alphaShift)' "$app/UI/KeyHost.swift"
grep -qF 'self.dispatchGameKey(at: now) { self.capsGameController(pressed, at: now) }' "$app/UI/KeyHost.swift"
grep -qF 'if !typingActive && !nitrousTypingActive { releaseAll() }' "$app/UI/KeyHost.swift"
echo "R CAPS LOCK: app event, GameController, and immediate note-off wiring pass"
