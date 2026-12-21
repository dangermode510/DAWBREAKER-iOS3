#!/bin/sh
# Undo history (the Undo key's right-click list) on Linux (no Xcode):
#  1. the Swift files this touches parse;
#  2. UndoHistory (Model/ProjectStore.swift), lifted with a stand-in Project that has only a
#     name and stand-ins for ObservableObject / @Published, runs Tests/UndoHistorySelfTest.swift
#     (R UNDO HISTORY: no step limit, names newest first, several steps back as one move, redo
#     one at a time), then taking 5,000 steps back at once is timed;
#  3. the list's height rule (five rows showing) and the wiring are checked in the sources.
# The menu itself (SwiftUI) and the song coming back with real plug-ins are checked on the iPad.
# Usage: tools/undohistory/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
fail=0

for f in Model/ProjectStore.swift Model/Session.swift UI/UndoHistoryMenu.swift UI/AltShell.swift \
         Tests/UndoHistorySelfTest.swift Tests/SelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

{
  echo "import Foundation"
  echo "protocol ObservableObject: AnyObject {}"
  echo "@propertyWrapper struct Published<Value> { var wrappedValue: Value; init(wrappedValue: Value) { self.wrappedValue = wrappedValue } }"
  echo "struct Project { var name = \"Untitled\" }"
  echo "typealias CGFloat = Double"
  awk '/^final class UndoHistory: ObservableObject \{/,/^}/' "$app/Model/ProjectStore.swift"
  awk '/^enum UndoHistorySelfTest/,/^}/' "$app/Tests/UndoHistorySelfTest.swift"
  echo "enum UndoListRule {"
  awk '/    static let visibleRows/,/^    }/' "$app/UI/UndoHistoryMenu.swift"
  echo "}"
} > "$work/undo.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
UndoHistorySelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
let heights = [(0, 0.0), (1, 44.0), (4, 176.0), (5, 220.0), (6, 220.0), (100_000, 220.0)]
for (n, want) in heights {
  if UndoListRule.listHeight(count: n) == want { passed += 1 } else { failed.append("R UNDO HISTORY: \(n) steps must show \(want) pt of rows, got \(UndoListRule.listHeight(count: n))") }
}
print("undo history: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
// Time: 50,000 edits kept, then one pick 5,000 rows down (one move, one commit on the iPad).
let h = UndoHistory()
var t0 = Date()
for i in 0..<50_000 { h.push(Project(name: "S\(i)"), label: "Edit \(i)") }
let pushMs = Date().timeIntervalSince(t0) * 1_000 / 50_000
t0 = Date()
let back = h.undo(steps: 5_000, current: Project(name: "now"))
let pickMs = Date().timeIntervalSince(t0) * 1_000
print(String(format: "undo history: %.4f ms per edit kept, %.2f ms to take 5,000 steps back at once (landed on %@)", pushMs, pickMs, back?.project.name ?? "nil"))
if back?.project.name != "S45000" { print("  FAIL 5,000 steps back landed on the wrong song"); exit(1) }
if pickMs > 16 { print("  FAIL taking 5,000 steps back must fit in one frame"); exit(1) }
SWIFT
"$swiftc" -O "$work/undo.swift" "$work/main.swift" -o "$work/undo"
"$work/undo"

rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/AltShell.swift '.dawContextMenu { UndoHistoryList(history: history) }' "the Undo key must open the history on right-click / two-finger tap / Control-click"
rule UI/UndoHistoryMenu.swift 'LazyVStack' "the history rows must be built lazily (thousands of steps)"
rule UI/UndoHistoryMenu.swift 'session.undo(steps: steps)' "picking a row must take its steps back as one move"
rule Model/Session.swift 'func undo() { undo(steps: 1) }' "plain Undo must be the same path as the list"
rule Tests/SelfTest.swift 'UndoHistorySelfTest.run(check)' "R UNDO HISTORY must run at launch on the iPad"
if grep -q 'removeFirst()' "$app/Model/ProjectStore.swift" && awk '/^final class UndoHistory/,/^}/' "$app/Model/ProjectStore.swift" | grep -q 'removeFirst()'; then
  echo "  FAIL the undo history must not drop old steps"; fail=1
fi
if grep -q '\.contextMenu' "$app/UI/UndoHistoryMenu.swift"; then echo "  FAIL use .dawContextMenu, never the one-finger-hold system menu"; fail=1; fi
if [ $fail -ne 0 ]; then exit 1; fi
echo "undo history checks: OK"
