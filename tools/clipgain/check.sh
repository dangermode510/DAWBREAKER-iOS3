#!/bin/sh
# Clip gain on Linux (no Xcode), R CLIP GAIN: the pure rules in Model/ClipGain.swift (the drag
# law, the 0 dB detent, the range, the badge's place clear of the trim edge and the fade handle),
# their cost, and source rules: the engine plays every clip at its gain before the plug-ins (so
# playback, bounces and exports agree), the Tracks waveform is drawn at it, the clip drag and the
# toolbar / pie carry the badge and the Clip Gain tool.
# Usage: tools/clipgain/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

{ echo "import Foundation"
  awk '/^enum EditTool/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum TrackTool/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum RegionEdge/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum AudioEditorTool/,/^}/' "$app/Model/AudioEditing.swift"
  echo "struct Region { var startBeats: Double }"
} > "$work/types.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

// The drag law: up raises, down lowers, 0.15 dB a point, Shift a quarter of that.
check(ClipGain.delta(dy: -20) == 3 && ClipGain.delta(dy: 20) == -3, "R CLIP GAIN: 20 pt up must add 3 dB, down take 3 dB")
check(abs(ClipGain.delta(dy: -20, fine: true) - 0.75) < 1e-9, "R CLIP GAIN: Shift must move a quarter as far")
// Landing: tenths, the range, the detent at 0 dB.
check(ClipGain.clamp(1.234) == 1.2 && ClipGain.clamp(-7.06) == -7.1, "R CLIP GAIN: gains land on tenths of a dB")
check(ClipGain.clamp(99) == 24 && ClipGain.clamp(-99) == -48, "R CLIP GAIN: gain stays in +24 … −48 dB")
check(ClipGain.clamp(0.2) == 0 && ClipGain.clamp(-0.2) == 0 && ClipGain.clamp(0.3) == 0.3, "R CLIP GAIN: a drag ending near 0 dB lands on it")
let m = ClipGain.moved([UUID(): -3, UUID(): 22], by: 4)
check(Set(m.values) == [1, 24], "R CLIP GAIN: every clip moves by the same amount and holds its own limit")
// Text and level.
check(ClipGain.text(0) == "0 dB" && ClipGain.text(0.6) == "+0.6 dB" && ClipGain.text(-12) == "-12.0 dB" && ClipGain.text(0.04) == "0 dB",
      "R CLIP GAIN: badge text is 0 dB at unity, signed tenths otherwise")
check(abs(ClipGain.linear(6) - 1.995) < 0.01 && ClipGain.linear(0) == 1, "R CLIP GAIN: the waveform scales like the engine")
// Every gain the badge can show fits its fixed slot (the badge never changes width).
check(ClipGain.text(-48).count <= 8 && ClipGain.text(-47.9).count <= 8, "R CLIP GAIN: the widest text fits the badge")
// The badge: bottom-left, clear of the start grabber, of the fade-in handle and of the end.
for w in stride(from: 6.0, through: 2000, by: 3) {
    for fi in [0.0, 10, 40, 200] { for fo in [0.0, 30] { for h in [20.0, 30, 64, 200] {
        guard let f = ClipGainBadge.frame(width: w, height: h, fadeInWidth: fi, fadeOutWidth: fo) else { continue }
        let z = RegionEdge.zone(width: w)
        if f.x < z || f.x + f.width > w - z || f.y + f.height > h || f.y < 0 || (fi > 0 && f.x < fi + ClipPointerRule.handleReach) {
            failed.append("R CLIP GAIN: badge at width \(w) height \(h) fade \(fi) overlaps an edge or the fade handle"); break
        }
    } } }
}
check(ClipGainBadge.frame(width: 240, height: 29, fadeInWidth: 0, fadeOutWidth: 0) == nil, "R CLIP GAIN: no badge on a short clip")
check(ClipGainBadge.frame(width: 70, height: 80, fadeInWidth: 0, fadeOutWidth: 0) == nil, "R CLIP GAIN: no badge on a narrow clip")
if let f = ClipGainBadge.frame(width: 240, height: 80, fadeInWidth: 0, fadeOutWidth: 0) {
    check(f.x == RegionEdge.zone(width: 240) + 2 && f.y + f.height == 78, "R CLIP GAIN: the badge sits at the bottom-left, by the start grabber")
} else { check(false, "R CLIP GAIN: a normal clip must show the badge") }
// CPU: the badge test runs on every pointer move over a clip (UI thread).
let t0 = Date(); var hits = 0
for i in 0..<1_000_000 where ClipGainBadge.contains(x: Double(i % 240), y: 72, width: 240, height: 80, fadeInWidth: 30, fadeOutWidth: 0, held: false) { hits += 1 }
let ns = Date().timeIntervalSince(t0) * 1e3
check(ns < 200, "R CLIP GAIN: the badge test took \(ns) ns a call (budget 200 ns)")
print(String(format: "clip gain: %d passed, %d failed (badge test %.1f ns a call, %d hits)", passed, failed.count, ns, hits))
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/ClipGain.swift" "$app/Model/CursorRules.swift" "$app/Model/GestureShieldRule.swift" \
  "$work/types.swift" "$work/main.swift" -o "$work/clipgain"
"$work/clipgain"

# Source rules.
bad=0
rule() { if ! eval "$1"; then echo "  FAIL R CLIP GAIN SOURCE: $2"; bad=1; fi; }
region="$app/UI/TracksRegionView.swift"
rule 'grep -q "gain: Gain.linear(fromDecibels: Float(region.gainDecibels))" "$app/Engine/AudioEngine.swift"' "the engine must play each clip at its gain"
rule 'grep -q "let g = region.gain" "$app/Engine/AudioGraph.swift"' "the clip's samples must be read at its gain (before the plug-ins and fader)"
rule 'grep -q "gainDecibels: gain, fadeIn: fadeIn, fadeOut: fadeOut" "$app/Model/Session+AudioClipMenu.swift"' "Export Clip must render the clip's gain"
rule 'grep -q "static let gainRange: ClosedRange<Double> = -48...24" "$app/Model/AudioClipEdits.swift" && grep -q "static let range: ClosedRange<Double> = -48...24" "$app/Model/ClipGain.swift"' "the clip menu and the badge must share one range"
rule 'grep -q "gainBadge(height: h)" "$region"' "every audio clip must draw its badge"
rule 'grep -q "case .gain:" "$region" && grep -q "session.setClipGain(gainOrigins" "$region"' "the clip drag must set the gain from the badge or tool"
rule 'grep -q "let gain = ClipGain.linear(region.gainDecibels)" "$region"' "the Tracks waveform must be drawn at the clip's gain"
rule 'grep -q "level: Float(gain)" "$app/Editors/AudioEditorView.swift"' "the audio editor's clip marks must follow the gain"
rule '[ $(grep -c "EditTool.gain.symbol" "$app/UI/TracksAreaView.swift") -eq 2 ]' "both toolbars must carry the Clip Gain key"
rule '! grep -q "EditTool.paint" "$app/UI/TracksAreaView.swift"' "Clip Gain must replace the Tracks area's Paint key"
rule '! grep -q "paintRegions\|regionPainter" "$app/UI/TracksLane.swift"' "the Tracks lanes must not paint regions any more"
rule 'grep -q "case .tracks: return \[.pencil, .gain, .scissors, .fade\]" "$app/Model/Regions.swift"' "the Tracks pie must offer Clip Gain in Paint's place"
rule 'grep -q "row(\"Clip Gain\")" "$app/UI/TrackInspectorPanel.swift"' "the Inspector must show Clip Gain"
rule '! grep -rq "ClipGain" "$app/Engine"' "nothing on the audio side may read the UI's clip gain rules"
echo "clip gain source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
