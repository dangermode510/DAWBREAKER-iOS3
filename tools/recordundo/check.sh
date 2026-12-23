#!/bin/sh
# A MIDI take's undo step holds the song from before the take (Model/Session+Record.swift,
# takeRegion): the step is pushed BEFORE the take's new clip is added, so Undo after a take
# leaves no empty one-bar clip behind. A take that records into a clip already there
# (Merge / Replace) gets one undo step too, and every take start resets the mark.
# Usage: tools/recordundo/check.sh
here=$(cd "$(dirname "$0")" && pwd)
rec="$here/../../DAWBREAKER.swiftpm/Model/Session+Record.swift"
ses="$here/../../DAWBREAKER.swiftpm/Model/Session.swift"
fail=0; passed=0
ok() { passed=$((passed + 1)); }
no() { echo "  FAIL R RECORD UNDO: $1"; fail=1; }
body=$(awk '/private func takeRegion\(/,/^    }$/' "$rec")
push=$(printf '%s\n' "$body" | grep -n 'history.push(project, label: "Record")' | head -1 | cut -d: -f1)
append=$(printf '%s\n' "$body" | grep -n 'regions.append(r)' | head -1 | cut -d: -f1)
if [ -n "$push" ] && [ -n "$append" ] && [ "$push" -lt "$append" ]; then ok; else no "the undo step is pushed before the new clip is added"; fi
[ "$(printf '%s\n' "$body" | grep -c 'history.push(project, label: "Record")')" -eq 2 ] && ok || no "new clip and existing clip each push one step"
[ "$(printf '%s\n' "$body" | grep -c 'else if !takeUndoMarked')" -eq 1 ] && ok || no "a take into an existing clip pushes once"
[ "$(grep -c 'takeUndoMarked = false' "$rec")" -ge 2 ] && ok || no "Record key and R arm both reset the mark"
grep -q 'var takeUndoMarked = false' "$ses" && ok || no "Session keeps the mark"
echo "R RECORD UNDO: $passed passed, $([ $fail -eq 0 ] && echo 0 || echo some) failed"
exit $fail
