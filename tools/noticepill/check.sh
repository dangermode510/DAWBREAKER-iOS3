#!/bin/sh
# Notice pill (UI/NoticePill.swift), on Linux (no Xcode):
#   1. the files it touches parse (swiftc -parse);
#   2. the pure table (NoticePillSpec), lifted out of UI/NoticePill.swift, passes R NOTICE;
#   3. the wiring: RootView shows notices only through NoticePillLayer at the top, the old
#      bottom toast is gone, flash() uses the shared hold time and the latest-line serial, and
#      the pill never takes a touch.
# Usage: tools/noticepill/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

for f in UI/NoticePill.swift UI/RootView.swift Model/Session.swift Model/Session+Controls.swift Tests/SelfTest.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

{
  echo "import Foundation"
  awk '/^enum NoticePillSpec /,/^}/' "$app/UI/NoticePill.swift"
  awk '/^enum NoticePillSelfTest /,/^}/' "$app/UI/NoticePill.swift"
} > "$work/notice.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = NoticePillSelfTest.failures()
let s = NoticePillSpec.self
print(String(format: "  hold %.1f s, arrival settles in %.2f s, leaves in %.2f s, top %.0f / %.0f pt (export chip up)",
             s.hold, s.settleTime(response: s.springResponse, damping: s.springDamping), s.leaveDuration,
             s.top(exportChipShowing: false), s.top(exportChipShowing: true)))
print("R NOTICE: \(f.isEmpty ? "pass" : "FAIL")")
for x in f { print("  FAIL " + x) }
if !f.isEmpty { exit(1) }
SWIFT
"$swiftc" "$work/notice.swift" "$work/main.swift" -o "$work/notice" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/notice"; then ok; else bad "R NOTICE"; fi

root="$app/UI/RootView.swift"
grep -q 'NoticePillLayer(message:' "$root" && ok || bad "RootView shows notices through NoticePillLayer"
grep -B2 'NoticePillLayer(message:' "$root" | grep -q 'overlay(alignment: .top)' && ok || bad "the pill layer is a top overlay"
grep -q 'session.transientMessage' "$root" && [ "$(grep -c 'session.transientMessage' "$root")" = 1 ] && ok || bad "transientMessage is drawn in one place only"
grep -q 'RoundedRectangle(cornerRadius: 3).fill(Hardware.accent)' "$root" && bad "the old bottom toast is gone" || ok
grep -q 'allowsHitTesting(false)' "$app/UI/NoticePill.swift" && ok || bad "the pill never takes a touch"
grep -q 'isReduceMotionEnabled' "$app/UI/NoticePill.swift" && ok || bad "the pill honours Reduce Motion"
ctl="$app/Model/Session+Controls.swift"
awk '/func flash\(_ message: String\)/,/^    }/' "$ctl" > "$work/flash.txt"
grep -q 'NoticePillSpec.hold' "$work/flash.txt" && ok || bad "flash() holds for NoticePillSpec.hold"
grep -q 'transientSerial' "$work/flash.txt" && ok || bad "flash() lets only the latest line's timer clear the pill"
grep -q 'NoticePillSelfTest.failures()' "$app/Tests/SelfTest.swift" && ok || bad "R NOTICE runs in the launch self-test"
grep -Eq 'Timer|CADisplayLink|TimelineView|repeatForever' "$app/UI/NoticePill.swift" && bad "nothing in the pill runs per frame" || ok

echo "noticepill: $pass passed, $fail failed"
[ "$fail" = 0 ]
