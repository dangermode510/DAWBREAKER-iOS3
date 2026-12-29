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
             s.top(transportHeight: 56, exportChipShowing: false), s.top(transportHeight: 56, exportChipShowing: true)))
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
grep -q 'accessibilityReduceMotion' "$app/UI/NoticePill.swift" && ok || bad "the pill honours Reduce Motion"
ctl="$app/Model/Session+Controls.swift"
awk '/func flash\(_ message: String\)/,/^    }/' "$ctl" > "$work/flash.txt"
grep -q 'NoticePillSpec.hold' "$work/flash.txt" && ok || bad "flash() holds for NoticePillSpec.hold"
grep -q 'transientSerial' "$work/flash.txt" && ok || bad "flash() lets only the latest line's timer clear the pill"
grep -q 'transportHeight: AltBarFit.barHeight' "$root" && ok || bad "notice uses the real transport height"
grep -q 'homeBottomInset: Double(homeInset)' "$root" && ok || bad "notice respects the ignored bottom safe area"
grep -q 'NoticePillSpec.visibleMessage' "$root" && ok || bad "one banner retains MIDI Learn priority"
grep -Fq '.background(Capsule().fill(paletteWatch.popover))' "$app/UI/NoticePill.swift" && ok || bad "the original opaque capsule fill is restored"
grep -q 'UIAccessibility.post(notification: .announcement, argument: m)' "$app/UI/NoticePill.swift" && ok || bad "VoiceOver hears the unmodified full message"
grep -Fq '.lineLimit(1).minimumScaleFactor(NoticePillSpec.minimumScale).truncationMode(.middle)' "$app/UI/NoticePill.swift" && ok || bad "original one-line text presentation"
grep -Fq 'Circle().fill(paletteWatch.accent)' "$app/UI/NoticePill.swift" && ok || bad "original accent lamp"
grep -Fq '.font(Hardware.label(11)).kerning(1.1)' "$app/UI/NoticePill.swift" && ok || bad "original label typography"
grep -Eq 'Image\(systemName:|Text\(title\)|ViewThatFits' "$app/UI/NoticePill.swift" && bad "no branded app icon, header or stacked card" || ok
grep -Fq '.overlay(Capsule().strokeBorder' "$app/UI/NoticePill.swift" && ok || bad "original capsule rim"
grep -q '\.clipped()' "$app/UI/NoticePill.swift" && ok || bad "notice cannot slide over reserved transport/export area"
# Compile the actual Session.flash body with a deterministic queue. The same message and
# a replacement reset the hold; the old callback cannot dismiss the newer one.
{
  cat <<'SWIFT'
import Foundation
struct TestDeadline {
    let seconds: Double
    static func now() -> Self { Self(seconds: 0) }
    static func + (lhs: Self, rhs: Double) -> Self { Self(seconds: lhs.seconds + rhs) }
}
final class DispatchQueue {
    static let main = DispatchQueue()
    var work: [(TestDeadline, () -> Void)] = []
    func asyncAfter(deadline: TestDeadline, execute: @escaping () -> Void) { work.append((deadline, execute)) }
}
final class Session {
    var transientMessage: String?
    var transientSerial = 0
SWIFT
  cat "$work/flash.txt"
  echo "}"
} > "$work/lifecycle.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let s = Session()
s.flash("FIRST")
s.flash("SECOND")
let q = DispatchQueue.main
guard s.transientMessage == "SECOND", q.work.count == 2,
      q.work.allSatisfy({ $0.0.seconds == NoticePillSpec.hold }) else { fatalError("hold or replacement changed") }
q.work[0].1()
guard s.transientMessage == "SECOND" else { fatalError("stale timeout dismissed a newer notification") }
s.flash("SECOND")
q.work[1].1()
guard s.transientMessage == "SECOND" else { fatalError("identical notification did not renew hold") }
q.work[2].1()
guard s.transientMessage == nil else { fatalError("latest notification did not dismiss") }
print("R NOTICE LIFECYCLE: real flash replacement, repeat, stale and latest dismissal passed")
SWIFT
"$swiftc" "$work/notice.swift" "$work/lifecycle.swift" "$work/main.swift" -o "$work/lifecycle" 2> "$work/lifecycle.log" || { cat "$work/lifecycle.log"; exit 1; }
if "$work/lifecycle"; then ok; else bad "actual flash lifecycle"; fi
grep -q 'NoticePillSelfTest.failures()' "$app/Tests/SelfTest.swift" && ok || bad "R NOTICE runs in the launch self-test"
grep -Eq 'Timer|CADisplayLink|TimelineView|repeatForever' "$app/UI/NoticePill.swift" && bad "nothing in the pill runs per frame" || ok

echo "noticepill: $pass passed, $fail failed"
[ "$fail" = 0 ]
