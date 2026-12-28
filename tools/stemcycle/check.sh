#!/bin/sh
# Stem Separation inside the cycle (Model/StemCycle.swift) on Linux, no Xcode: which part is
# split, the file excerpt it needs, the stem region that plays it, and the original muted only
# inside the cycle. Runs R STEM CYCLE (Tests/StemCycleSelfTest.swift), then checks that the
# Session places the stems in a Folder Stack.
# Usage: tools/stemcycle/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Region, MidiNote and ChordMark lifted from the app, with stand-ins for what these rules never read.
{
    echo "import Foundation"
    grep '^enum RegionKind' "$app/Model/Regions.swift"
    awk '/^struct Region: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct ChordMark: /,/^}/' "$app/Model/AudioTakesChords.swift"
    cat <<'STUB'
struct AudioTake: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
enum GrooveSwing { static func warp(_ b: Double, amount: Double, step: Double = 0.25) -> Double { b } }
enum ChordDetection { static func name(root: Int, quality: Int) -> String { "" } }
STUB
    awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
    awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
    cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'MAIN'
import Foundation
var passed = 0, failed: [String] = []
StemCycleSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("stem cycle: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
MAIN
"$swiftc" -O -swift-version 5 -module-name StemCycleCheck -o "$work/check" "$work/lifted.swift" "$work/main.swift" \
    "$app/Model/StemCycle.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/WavePeaks.swift" "$app/Model/AudioClipEdits.swift" "$app/Model/FlexTime.swift" "$app/Model/MidiControls.swift" \
    "$app/Model/Scales.swift" "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" "$app/Tests/StemCycleSelfTest.swift"
"$work/check"

# Source rules: the Session uses these rules and puts two stems or more in a Folder Stack.
bad=0
fail() { echo "  FAIL $1"; bad=1; }
s="$app/Model/Session+AutoAnalysis.swift"
grep -q "StemCycle.cut(region, cycleOn: transport.loopEnabled" "$s" || fail "Stem Separation no longer reads the cycle"
grep -q "StemCycle.excerpt(" "$s" || fail "Stem Separation no longer splits only the cycle's excerpt"
grep -q "StemCycle.mutedPieces(" "$s" || fail "the original is no longer muted only inside the cycle"
grep -q "main.stackKind = .folder" "$s" || fail "stems no longer land in a Folder Stack"
grep -q "center.stems(for: excerptURL, shownOn: url," "$s" || fail "a cycle split no longer shows its progress on the clip"
grep -q "center.shownStatus(url)" "$app/UI/AutoAnalysisViews.swift" || fail "the clip's progress bar no longer shows a cycle split"
[ $bad -eq 0 ] && echo "stem cycle sources: ok"
exit $bad
