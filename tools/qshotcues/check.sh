#!/bin/sh
# Q-Sampler's Hot Cues on Linux (no Xcode): compiles the real voice engine
# (Engine/QuickSamplerDSP.swift) and runs R QS HOT CUES (Tests/QSHotCuesSelfTest.swift): 16 empty
# pads saved with the patch, a dropped cue is a slice marker too, pads on Cue Key and up, a set
# pad plays from its cue at the root's pitch to the end marker without looping, the next pad cuts
# the last, an empty pad's key plays as any key, LIVE and Stop, the playhead cues drop on. Then
# checks the face, typing keys and session wiring.
# Usage: tools/qshotcues/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = QSHotCuesSelfTest.failures()
for m in f { print("  FAIL R QS HOT CUES: " + m) }
print(f.isEmpty ? "R QS HOT CUES: pass" : "R QS HOT CUES: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 -module-name HotCueCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/paramdisplay.swift" \
    "$app/Engine/QuickSamplerDSP.swift" "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$app/Tests/QSHotCuesSelfTest.swift" > "$work/build.log" 2>&1 \
    || { grep -E "error" "$work/build.log" | head -20; exit 1; }
status=0
"$work/check" || status=1
cd "$app"
rule() { grep -qF "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Stock/QuickSamplerStock.swift "cueFrames: cues)" "the runtime carries each pad's cue to the voice"
rule Stock/QuickSamplerStock.swift "key.3 != runtimeKey.3" "a cue change republishes the runtime"
rule Stock/QuickSamplerStock.swift "hotCues = QSHotCues.none" "a new sound empties the pads"
rule Engine/QuickSamplerDSP.swift "d(.hotCuesOn, &hotCuesOn); d(.hotCues, &hotCues); d(.cueStartKey, &cueStartKey)" "Hot Cues open with the song"
rule UI/QuickSamplerFace.swift "QSHotCuePanel(sampler: sampler)" "the face shows the Hot Cues panel"
rule UI/QuickSamplerFace.swift "held = session.hotCuePress(sampler, pad: pad)" "a face pad plays on the press"
rule UI/QuickSamplerFace.swift "sampler.toggleLive()" "the face has LIVE"
rule UI/QuickSamplerFace.swift "case .cue(let i):" "a cue's flag drags on the waveform"
rule UI/KeyHost.swift "session.hotCuePress(sampler, pad: local)" "Z X C V / A S D F / Q W E R / 1 2 3 4 play the pads"
rule Model/Session+PadKeys.swift "sampler.patch.hotCuesOn ||" "HOT CUES gives the sampler the pad keys"
rule Model/Session+PadKeys.swift "liveNoteOn(note, velocity: noteVelocity)" "pads record on the sampler's own track"
exit $status
