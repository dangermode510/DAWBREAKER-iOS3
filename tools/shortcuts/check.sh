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
    ("Musical Typing On / Off", KeyChord(key: "t", modifiers: KeyChord.command)),
    ("Split Notes at Playhead (piano roll)", KeyChord(key: "t", modifiers: KeyChord.command)),
    ("Quick Quantize (piano roll)", KeyChord(key: "q", modifiers: KeyChord.command)),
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
check(ShortcutCustomizing.problem(KeyChord(key: "q", modifiers: KeyChord.command), for: "Mixer", current: now) != nil, "the default Command-Q owner wins across contexts")
check(ShortcutCustomizing.problem(KeyChord(key: "", modifiers: KeyChord.shift), for: "Mixer", current: now) != nil, "a lone modifier is refused")
check(ShortcutCustomizing.problem(KeyChord(key: "j", modifiers: 0), for: "Play / Stop", current: now) == nil, "transport commands can be rebound")
check(ShortcutCustomizing.problem(KeyChord(key: "j", modifiers: KeyChord.option), for: "Mixer", current: now) == nil, "free keys are taken")
overrides = ShortcutCustomizing.setting(KeyChord(key: "x", modifiers: 0), for: "Mixer", default: KeyChord(key: "x", modifiers: 0), in: overrides)
check(overrides["Mixer"] == nil, "setting a shortcut back to its default drops the change")

let q = ShortcutCustomizing.quantizeChord
let other = KeyChord(key: "q", modifiers: KeyChord.control)
let quick = "Quick Quantize (piano roll)"
check(ShortcutCustomizing.problem(other, for: quick, current: now) == nil, "Quick Quantize accepts a new chord")
now[quick] = other
check(ShortcutCustomizing.problem(q, for: "Mixer", current: now) == nil, "Command-Q becomes available to other commands")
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
