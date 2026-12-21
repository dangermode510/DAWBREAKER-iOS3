#!/bin/sh
# Quick Track's swipe-down (Model/SwipeDismiss.swift, UI/QuickTrackView.swift) on Linux (no Xcode):
#  1. compiles Model/SwipeDismiss.swift and runs R SWIPE: the window follows the finger 1:1 down
#     and a fifth up; letting go past 40 % of its height or on a flick hides it, a flick back keeps
#     it; the finger's speed from its last moves only, at rest if it stopped before lifting;
#  2. every touched Swift file parses;
#  3. the sources: the whole window rides the finger (not only its header), one move redraws only
#     the offset, both release springs start at the finger's speed, a drag the system takes away
#     still goes home, Reduce Motion settles without a spring.
# Usage: tools/swipedismiss/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = SwipeDismissSelfTest.failures()
print("R SWIPE: \(f.isEmpty ? "ok" : "\(f.count) failed")")
for x in f { print("  FAIL " + x) }
if !f.isEmpty { exit(1) }
SWIFT
"$swiftc" -O -module-name SwipeDismiss "$app/Model/SwipeDismiss.swift" "$work/main.swift" -o "$work/swipedismiss"
"$work/swipedismiss"

fail=0
for f in Model/SwipeDismiss.swift UI/QuickTrackView.swift Tests/SelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
q=UI/QuickTrackView.swift
rule $q '.modifier(QuickTrackSwipeOffset(swipe: swipe))' "the whole Quick Track window rides the finger, not only its header"
rule $q '@State private var swipe = QuickTrackSwipe()' "the swipe is held unobserved, so a move never redraws the cards"
rule $q 'content.offset(y: swipe.offset)' "one move redraws only the offset"
rule $q 'offset = CGFloat(SwipeDismiss.offset(g.translation.height))' "the track phase is the finger, no animation"
rule $q 'SwipeDismiss.dismisses(offset: from, velocity: v, travel: Double(travel))' "letting go hides on distance or flick"
rule $q 'initialVelocity: SwipeDismiss.springVelocity(max(v, 0), distance: distance)' "the slide-out starts at the finger's speed"
rule $q 'goHome(velocity: SwipeDismiss.springVelocity(v, distance: -from))' "the snap-back starts at the finger's speed"
rule $q 't.disablesAnimations = true' "the swipe's spring, not the dock's shared move, carries this close"
rule $q '.onChange(of: swiping) { if !$0 { swipe.settle() } }' "a drag the system takes away still goes home"
rule $q 'coordinateSpace: .global' "the drag is read in a space that does not move with the window"
rule $q 'if Motion.reduced { Motion.run(.dock, close); return }' "Reduce Motion closes with the dock's short fade"
if grep -qF '* 0.35)' "$app/$q"; then echo "  FAIL $q: the header must not trail the finger"; fail=1; fi
rule Tests/SelfTest.swift 'SwipeDismissSelfTest.failures()' "the launch self-test runs R SWIPE"
[ "$fail" = 0 ] && echo "swipe dismiss sources: ok"
exit $fail
