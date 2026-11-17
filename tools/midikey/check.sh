#!/bin/sh
# Key and scale of MIDI clips, on Linux (no Xcode):
#   1. the files it adds or touches parse (swiftc -parse);
#   2. the rules (Model/MidiKeyDetect.swift, with Engine/ScaleDetect.swift) run every line of
#      Tests/MidiKeySelfTest.swift;
#   3. CPU: a 10,000-note clip read once, and 1,000 clips on screen redrawn from the cache;
#   4. source rules: every clip's tag goes through one call (analysisLabel), MIDI clips read their
#      key there, Step Sequencer lanes show none, the tag never touches the song's key, and audio
#      Key Detect and Chord Assist score keys with the same profiles.
# Usage: tools/midikey/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

# 1. Syntax
for f in Model/MidiKeyDetect.swift Engine/ScaleDetect.swift Engine/AudioAnalysis.swift Model/ChordAssistTheory.swift \
         Model/ClipAnalysis.swift Model/Session.swift UI/TracksRegionView.swift UI/LibraryPages.swift \
         Tests/MidiKeySelfTest.swift Tests/AnalysisSelfTest.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 2 + 3. The rules, run, and their cost
{
  echo "import Foundation"
  awk '/^struct MusicalKey: /,/^}/' "$app/Model/Project.swift"
  awk '/^struct MidiNote/,/^}/' "$app/Model/Regions.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed = 0
func check(_ ok: Bool, _ message: String) { if ok { passed += 1 } else { failed += 1; print("FAIL: \(message)") } }
MidiKeySelfTest.run(check)
print("midikey: \(passed) passed, \(failed) failed")

// CPU. A long imported clip: 10,000 notes over 2,500 beats, read once when it lands or changes.
var big: [MidiNote] = []
var seed: UInt32 = 7
for i in 0..<10_000 {
    seed = seed &* 1664525 &+ 1013904223
    let degree = [0, 2, 3, 5, 7, 8, 10][Int(seed >> 24) % 7]
    big.append(MidiNote(pitch: 57 + degree + 12 * Int((seed >> 16) % 2), startBeats: Double(i) * 0.25, lengthBeats: 0.25, velocity: 40 + Int(seed % 80)))
}
var t0 = Date()
var sink = 0
for _ in 0..<20 { sink += MidiKeyDetect.key(big)?.root ?? 0 }
let msBig = Date().timeIntervalSince(t0) * 1000 / 20
// 1,000 clips on screen, every one asked for its tag on each redraw (unchanged notes: cache).
let cache = MidiKeyCache()
let clips = (0..<1000).map { _ in (UUID(), Array(big.prefix(64))) }
for c in clips { sink += cache.key(regionID: c.0, notes: c.1, offsetBeats: 0, windowBeats: 16)?.root ?? 0 }
t0 = Date()
let redraws = 60
for _ in 0..<redraws { for c in clips { sink += cache.key(regionID: c.0, notes: c.1, offsetBeats: 0, windowBeats: 16)?.root ?? 0 } }
let msRedraw = Date().timeIntervalSince(t0) * 1000 / Double(redraws)
// At 60 redraws a second (scrolling), the share of one core.
let pctRedraw = msRedraw * 60 / 10
print(String(format: "midikey CPU: 10,000-note clip %.2f ms per read (once per edit); 1,000 clips from the cache %.3f ms per redraw (%.2f %% of one core at 60 redraws/s) [%d]", msBig, msRedraw, pctRedraw, sink % 7))
if failed > 0 || msBig > 50 || pctRedraw > 2 { exit(1) }
SWIFT
if "$swiftc" -O "$app/Model/Scales.swift" "$app/Engine/ScaleDetect.swift" "$app/Model/MidiKeyDetect.swift" "$app/Tests/MidiKeySelfTest.swift" \
     "$work/model.swift" "$work/main.swift" -o "$work/midikey" > "$work/build.log" 2>&1; then
  if "$work/midikey"; then ok; else bad "self-test lines or CPU limits failed"; fi
else
  bad "self-test does not build"; head -30 "$work/build.log"
fi

# 4. Source rules
has() { grep -q -- "$2" "$app/$1"; }
if has UI/TracksRegionView.swift 'session.analysisLabel(for: region, trackID: track.id)'; then ok; else bad "every clip's tag goes through analysisLabel with its track"; fi
if has Model/ClipAnalysis.swift 'return midiKey(for: region)?.label'; then ok; else bad "MIDI clips show their key in analysisLabel"; fi
if has Model/ClipAnalysis.swift 'project.isPadTrack(trackID) { return nil }'; then ok; else bad "Step Sequencer lanes and BreaKing tracks show no key"; fi
if has Model/ClipAnalysis.swift 'midiKeys.key(regionID: region.id'; then ok; else bad "MIDI keys come from the cache"; fi
if grep -q 'p.key\|project.key\s*=' "$app/Model/MidiKeyDetect.swift"; then bad "a MIDI clip's key must never change the song's key"; else ok; fi
if has UI/LibraryPages.swift 'MidiKeyDetect.key(parts:'; then ok; else bad "Library › MIDI Files rows show the file's key"; fi
if has Engine/AudioAnalysis.swift 'KeyProfile.ranked(c)' && has Model/ChordAssistTheory.swift 'KeyProfile.correlation(' \
   && ! grep -q '6.35, 2.23' "$app/Engine/AudioAnalysis.swift" "$app/Model/ChordAssistTheory.swift"; then ok; else bad "one set of key profiles (Engine/ScaleDetect.swift › KeyProfile)"; fi
if has Tests/AnalysisSelfTest.swift 'midiKeyRegressions(check, session: s)'; then ok; else bad "the device self-test covers MIDI clip keys"; fi

echo "midikey: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
