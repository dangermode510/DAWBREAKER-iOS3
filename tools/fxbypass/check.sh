#!/bin/sh
# Global FX bypass on Linux (no Xcode): Model/GlobalFXBypass.swift's press rule (tap latches,
# hold is momentary), lifted from the source; and the engine reading the bypass where it works
# out each slot's bypass (Engine/AudioEngine.swift), so the key reaches every Audio FX slot.
# Usage: tools/fxbypass/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
awk '/^enum GlobalFXBypassRule/,/^}$/' "$app/Model/GlobalFXBypass.swift" > "$work/rule.swift"
grep -q "latchAfterRelease" "$work/rule.swift" || { echo "fxbypass: could not lift GlobalFXBypassRule"; exit 1; }
grep -qF 'let finalBypass = effectiveBypass || latencyBypass || globalFXBypass' "$app/Engine/AudioEngine.swift" ||
  { echo "FAIL the engine must add the global FX bypass to every Audio FX slot's bypass"; exit 1; }
grep -qF 'engine.globalFXBypass = false' "$app/Model/Session+Files.swift" ||
  { echo "FAIL a song must open with its effects in"; exit 1; }
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ m: String) { if ok { passed += 1 } else { failed.append(m) } }
typealias R = GlobalFXBypassRule
check(R.whilePressed(latched: false) && !R.whilePressed(latched: true), "a press flips the bypass at once, either way")
check(R.latchAfterRelease(latched: false, heldFor: 0.1), "a tap latches the bypass on")
check(!R.latchAfterRelease(latched: true, heldFor: 0.1), "a tap on a latched bypass turns it off")
check(!R.latchAfterRelease(latched: false, heldFor: 1.0), "letting go of a hold puts the effects back (momentary)")
check(R.latchAfterRelease(latched: true, heldFor: 1.0), "a hold on a latched bypass is a momentary listen with the effects in")
check(!R.latchAfterRelease(latched: false, heldFor: R.holdSeconds), "the hold time itself counts as a hold")
check(R.holdSeconds >= 0.25 && R.holdSeconds <= 0.5, "a hold is told from a tap within half a second")
print("fxbypass: \(passed) passed, \(failed.count) failed")
for f in failed { print("FAIL \(f)") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" "$work/rule.swift" "$work/main.swift" -o "$work/fx"
"$work/fx"
echo "fxbypass: pass"
