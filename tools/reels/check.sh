#!/bin/sh
# The Alternate Projects deck's reel motion on Linux (no Xcode): lifts TapeReelMath and
# ReelMotion out of UI/AltTapeDeck.swift (the rest needs SwiftUI) and runs
# Tests/TapeReelSelfTest.swift against them.
# Usage: tools/reels/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
{ echo "import Foundation"
  awk '/^enum TapeReelMath/,/^}/' "$app/UI/AltTapeDeck.swift"
  awk '/^final class ReelMotion/,/^}/' "$app/UI/AltTapeDeck.swift"; } > "$work/reels.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failed = 0, passed = 0
TapeReelSelfTest.run { ok, name in
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}
print("reels: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
SWIFT
"$swiftc" "$work/reels.swift" "$app/Tests/TapeReelSelfTest.swift" "$work/main.swift" -o "$work/reels"
"$work/reels"
