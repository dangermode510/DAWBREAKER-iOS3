#!/bin/sh
# Clip gain on Linux (no Xcode), R CLIP GAIN: the pure rules in Model/ClipGain.swift (the drag
# law, the 0 dB detent, the range, the Clip Gain tool's slider: when it shows, its size, its
# thumb law), their cost, and source rules: the engine plays every clip at its gain before the
# plug-ins (so playback, bounces and exports agree), the Tracks waveform is drawn at it, the
# slider lives behind the clip and slides out only with the tool, no clip carries a badge.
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
  awk '/^enum ToolWindow /,/^}/' "$app/Model/Regions.swift"
  awk '/^enum AudioEditorTool/,/^}/' "$app/Model/AudioEditing.swift"
  echo "struct Region { var startBeats: Double }"
} > "$work/types.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

// The drag law (heavy, for fine-tuning): up raises, down lowers, 20 pt a dB, Shift 80 pt a dB.
check(abs(ClipGain.delta(dy: -20) - 1) < 1e-9 && abs(ClipGain.delta(dy: 20) + 1) < 1e-9, "R CLIP GAIN: 20 pt up must add 1 dB, down take 1 dB")
check(abs(ClipGain.delta(dy: -80, fine: true) - 1) < 1e-9, "R CLIP GAIN: Shift must move a quarter as far (80 pt a dB)")
check(ClipGain.clamp(3 + ClipGain.delta(dy: -2)) == 3.1, "R CLIP GAIN: 2 pt moves a tenth of a dB")
// The wheel: as heavy as the drag (20 pt of travel a dB, Shift 80 pt), up raises, no travel no change.
check(abs(ClipGain.wheelDelta(dy: 20) - 1) < 1e-9 && abs(ClipGain.wheelDelta(dy: -20) + 1) < 1e-9 && ClipGain.wheelDelta(dy: 0) == 0
      && abs(ClipGain.wheelDelta(dy: 80, fine: true) - 1) < 1e-9, "R CLIP GAIN: the wheel moves 1 dB per 20 pt (Shift 80 pt), up raises")
check(abs(ClipGain.wheelDelta(dy: 20) - ClipGain.delta(dy: -20)) < 1e-9 && abs(ClipGain.wheelDelta(dy: 20, fine: true) - ClipGain.delta(dy: -20, fine: true)) < 1e-9,
      "R CLIP GAIN: the wheel and the drag have the same weight")
// Landing: tenths, the range, the detent at 0 dB.
check(ClipGain.clamp(1.234) == 1.2 && ClipGain.clamp(-7.06) == -7.1, "R CLIP GAIN: gains land on tenths of a dB")
check(ClipGain.clamp(99) == 24 && ClipGain.clamp(-99) == -48, "R CLIP GAIN: gain stays in +24 … −48 dB")
check(ClipGain.clamp(0.2) == 0 && ClipGain.clamp(-0.2) == 0 && ClipGain.clamp(0.3) == 0.3, "R CLIP GAIN: a drag ending near 0 dB lands on it")
let m = ClipGain.moved([UUID(): -3, UUID(): 22], by: 4)
check(Set(m.values) == [1, 24], "R CLIP GAIN: every clip moves by the same amount and holds its own limit")
// Text and level.
check(ClipGain.text(0) == "0 dB" && ClipGain.text(0.6) == "+0.6 dB" && ClipGain.text(-12) == "-12.0 dB" && ClipGain.text(0.04) == "0 dB",
      "R CLIP GAIN: readout text is 0 dB at unity, signed tenths otherwise")
check(abs(ClipGain.linear(6) - 1.995) < 0.01 && ClipGain.linear(0) == 1, "R CLIP GAIN: the waveform scales like the engine")
// The slider shows only with the Clip Gain tool, on a selected audio clip.
for t in EditTool.allCases { for a in [false, true] { for sel in [false, true] {
    check(ClipGainSlider.shown(tool: t, isAudio: a, selected: sel) == (t == .gain && a && sel),
          "R CLIP GAIN: slider shown wrongly for \(t) audio \(a) selected \(sel)")
} } }
// Arrangement faders must be absent (and non-interactive) without Command,
// including an ordinary lower-left hover on a selected audio clip. The same
// selection and focus gates apply to both Gain and the Marquee hover shortcut.
for t in EditTool.allCases { for cmd in [false, true] { for audio in [false, true] {
    for selected in [false, true] { for focused in [false, true] { for range in [false, true] {
        for revealed in [false, true] { for dragging in [false, true] {
            let expected = audio && (dragging || (cmd && selected && focused && !range &&
                (t == .gain || (t == .marquee && revealed))))
            check(ClipGainSlider.tracksShown(tool: t, cmdHeld: cmd, isAudio: audio, selected: selected,
                                            focused: focused, hasRange: range, marqueeRevealed: revealed,
                                            dragging: dragging) == expected,
                  "R CLIP GAIN: arrangement Command gate \(t) \(cmd) \(audio) \(selected) \(focused) \(range) \(revealed) \(dragging)")
        } }
    } } }
} } }
// Release order: the existing gain drag retains the view; as soon as it is
// finished, the same selection/hover no longer places a hit target over trim.
check(ClipGainSlider.tracksShown(tool: .gain, cmdHeld: true, isAudio: true, selected: true,
                                focused: true, hasRange: false, marqueeRevealed: false),
      "R CLIP GAIN: Command secondary Gain presents the fader")
check(ClipGainSlider.tracksShown(tool: .pointer, cmdHeld: false, isAudio: true, selected: true,
                                focused: true, hasRange: false, marqueeRevealed: false, dragging: true),
      "R CLIP GAIN: releasing Command first cannot destroy a captured drag")
check(!ClipGainSlider.tracksShown(tool: .pointer, cmdHeld: false, isAudio: true, selected: true,
                                 focused: true, hasRange: false, marqueeRevealed: true),
      "R CLIP GAIN: releasing the slider leaves no stale overlay or trim obstruction")
// The actual arrangement action resolver must remain in charge once the hidden
// slider vacates its hit area, including the first few pixels of a selected clip.
let pointer = ClipPointerContext(isAudio: true)
for x in [0.0, 1.0, 3.0, 5.0] {
    check(!ClipGainSlider.tracksShown(tool: pointer.tool, cmdHeld: pointer.cmdHeld, isAudio: true,
                                     selected: true, focused: true, hasRange: false, marqueeRevealed: true)
          && ClipPointerRule.action(x: x, y: 30, width: 100, height: 60, pointer, pointer: true) == .trimLeft,
          "R CLIP GAIN: ordinary pointer can trim the left edge at \(x)")
}
let marquee = ClipPointerContext(tool: .marquee, isAudio: true, cmdHeld: true)
check(ClipPointerRule.action(x: 1, y: 30, width: 100, height: 60, marquee, pointer: true) == .marquee,
      "R CLIP GAIN: Command Marquee still covers the entire region")
let gainTool = ClipPointerContext(tool: .gain, isAudio: true, cmdHeld: true)
check(ClipPointerRule.action(x: 45, y: 30, width: 100, height: 60, gainTool, pointer: true) == .gain,
      "R CLIP GAIN: Command Gain still adjusts the clip directly")
// A selected clip at the song start or cut by the viewport still has a reachable fader.
check(ClipGainSlider.left(clipStart: 0, clipEnd: 100, viewport: 300) == 0, "first beat")
check(ClipGainSlider.left(clipStart: -700, clipEnd: 6, viewport: 300) == 0, "partially visible clip")
check(ClipGainSlider.left(clipStart: 115, clipEnd: 150, viewport: 300) == 77, "room before clip")
check(ClipGainSlider.left(clipStart: 301, clipEnd: 340, viewport: 300) == nil, "off right")
check(ClipGainSlider.left(clipStart: -50, clipEnd: 0, viewport: 300) == nil, "off left")
check(ClipGainSlider.left(clipStart: -5, clipEnd: 35, viewport: 30) == nil, "viewport too narrow")
// Its size, its readout, its thumb.
check(ClipGainSlider.height(clipHeight: 20) == ClipGainSlider.minimumHeight && ClipGainSlider.height(clipHeight: 140) == 140,
      "R CLIP GAIN: the slider is as tall as the clip, never under its minimum")
check(ClipGainSlider.travel == ClipGainSlider.width + ClipGainSlider.gap, "R CLIP GAIN: it slides out its own width plus the gap, fully clear of the clip")
check(ClipGain.shortText(-47.9).count <= 5 && ClipGain.shortText(0) == "0" && ClipGain.shortText(0.6) == "+0.6", "R CLIP GAIN: the readout fits the slider")
check(ClipGainSlider.position(-48) == 0 && ClipGainSlider.position(24) == 1 && abs(ClipGainSlider.position(0) - 2.0 / 3) < 1e-9
      && ClipGainSlider.position(99) == 1, "R CLIP GAIN: the thumb runs −48 dB at the bottom to +24 dB at the top")
for h in stride(from: 20.0, through: 400, by: 1) {
    let len = ClipGainSlider.trackLength(height: ClipGainSlider.height(clipHeight: h))
    // The slider drags as heavily as the clip, whatever its height: 20 pt a dB.
    if abs(ClipGainSlider.delta(dy: -20, length: len) - 1) > 1e-9 || len < 30 { failed.append("R CLIP GAIN: slider law at height \(h)"); break }
}
check(abs(ClipGainSlider.delta(dy: -80, length: 40, fine: true) - 1) < 1e-9, "R CLIP GAIN: Shift moves the slider a quarter as far")
// CPU: the slider's position and law run per drag step (UI thread).
let t0 = Date(); var acc = 0.0
for i in 0..<1_000_000 { acc += ClipGainSlider.position(ClipGain.clamp(ClipGainSlider.delta(dy: Double(i % 200) - 100, length: 120))) }
let ns = Date().timeIntervalSince(t0) * 1e3
check(ns < 200, "R CLIP GAIN: a slider step took \(ns) ns (budget 200 ns)")
print(String(format: "clip gain: %d passed, %d failed (slider step %.1f ns, %.0f)", passed, failed.count, ns, acc))
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/ClipGain.swift" "$app/Model/CursorRules.swift" "$app/Model/GestureShieldRule.swift" \
  "$work/types.swift" "$work/main.swift" -o "$work/clipgain"
"$work/clipgain"

# Source rules.
bad=0
rule() { if ! eval "$1"; then echo "  FAIL R CLIP GAIN SOURCE: $2"; bad=1; fi; }
region="$app/UI/TracksRegionView.swift"; slider="$app/UI/ClipGainSliderView.swift"
rule 'grep -q "gain: Gain.linear(fromDecibels: Float(region.gainDecibels))" "$app/Engine/AudioEngine.swift"' "the engine must play each clip at its gain"
rule 'grep -q "let g = region.gain" "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"' "the clip's samples must be read at its gain (before the plug-ins and fader)"
rule 'grep -q "gainDecibels: gain, fadeIn: fadeIn, fadeOut: fadeOut" "$app/Model/Session+AudioClipMenu.swift"' "Export Clip must render the clip's gain"
rule 'grep -q "static let gainRange: ClosedRange<Double> = -48...24" "$app/Model/AudioClipEdits.swift" && grep -q "static let range: ClosedRange<Double> = -48...24" "$app/Model/ClipGain.swift"' "the clip menu and the slider must share one range"
rule '! grep -hi "badge" "$region" "$app/Model/ClipGain.swift" "$app/Model/CursorRules.swift" | grep -qv OfflineClipBadge' "no clip may carry a gain badge"
rule 'grep -q "ClipGainSlider.left(clipStart:" "$region" && grep -q "gainSliderLayer(height: h)" "$region"' "the fader must be inside the visible workspace"
rule 'grep -q "ClipGainSlider.tracksShown(tool: session.activeTool(.tracks), cmdHeld: session.cmdHeld" "$region" && grep -q "if showsGainSlider" "$region"' "the arrangement slider only mounts for a Command secondary or an already-captured gain drag"
rule 'grep -q "if inGainZone && session.cmdHeld && session.activeTool(.tracks) == .marquee" "$region" && grep -q "gainRevealed = held && gainHoverZone" "$region"' "ordinary hover cannot latch the slider; Command down works without moving the pointer"
rule 'grep -q "allowsHitTesting(allowsGainSliderStart || sliderDragActive)" "$region" && grep -A1 -F "allowsHitTesting(allowsGainSliderStart || sliderDragActive)" "$region" | grep -q "transition(.identity)"' "no transparent/fading hit target may block a normal left trim"
rule 'grep -q "window != .tracks || session.cmdHeld" "$slider" && grep -q "guard canBeginAdjustment else" "$slider"' "new adjustment events require Command in Tracks"
rule 'grep -q "onDragActive(true)" "$slider" && grep -q "step(g, commit: true)" "$slider" && grep -q "onDragActive(false)" "$slider" && grep -q "session.cancelLiveEdit()" "$slider"' "captured slider commits once or cancels, even if Command goes up first"
rule 'grep -q "toggleClipGainTool(in: .tracks)" "$app/UI/TracksAreaView.swift" && grep -q "toggleClipGainTool(in: .audioEditor)" "$app/Editors/AudioEditorView.swift"' "touch must activate gain directly in either editor"
rule 'grep -q "session.setClipGain(o, delta: d, anchor: region.id, commit: commit)" "$slider" && grep -q "gate.admit(g.startLocation)" "$slider"' "the slider sets the gain, only from a real press"
rule 'grep -q "case .gain:" "$region" && grep -q "session.setClipGain(gainOrigins" "$region"' "the Clip Gain tool's drag on a clip must set its gain"
rule 'grep -q "let gain = ClipGain.linear(region.gainDecibels)" "$region"' "the Tracks waveform must be drawn at the clip's gain"
rule 'grep -q "session.project.track(track.id)?.region(initialRegion.id) ?? initialRegion" "$region"' "a drag tick must draw the clip's current gain and trim geometry"
rule 'grep -q "gainStartedWithCmd = session.cmdHeld" "$region" && grep -q "gainSliderVisible(dragging: sliderDragActive || gainStartedWithCmd)" "$region" && [ $(grep -c "gainStartedWithCmd = false" "$region") -ge 3 ]' "Command-started gain drags keep the fader through commit or cancellation; touch gain does not open it by default"
rule 'grep -q "level: Float(gain)" "$app/Editors/AudioEditorView.swift"' "the audio editor's clip marks must follow the gain"
rule '[ $(grep -c "EditTool.gain.symbol" "$app/UI/TracksAreaView.swift") -eq 1 ]' "the Tracks toolbar must carry the Clip Gain key"
rule '! grep -q "EditTool.paint" "$app/UI/TracksAreaView.swift"' "Clip Gain must replace the Tracks area's Paint key"
rule '! grep -q "paintRegions\|regionPainter" "$app/UI/TracksLane.swift"' "the Tracks lanes must not paint regions any more"
rule 'grep -q "case .tracks: return \[.pencil, .gain, .scissors, .fade, .eraser\]" "$app/Model/Regions.swift"' "the Tracks pie must offer Clip Gain in Paint's place"
rule 'grep -q "row(\"Clip Gain\")" "$app/UI/TrackInspectorPanel.swift"' "the Inspector must show Clip Gain"
rule 'grep -q "case gain = \"Clip Gain\"" "$app/Model/AudioEditing.swift"' "the audio editor's tool row must carry the Clip Gain key"
rule 'grep -q "case .audioEditor: return \[.scissors, .fade, .gain, .loop, .stretch, .copy, .eraser\]" "$app/Model/Regions.swift"' "the audio editor's pie must offer Clip Gain"
rule 'grep -q "mode = .gain; originals = \[r\]" "$app/Editors/AudioEditorView.swift" && grep -q "session.setClipGain(gainOrigins" "$app/Editors/AudioEditorView.swift"' "the audio editor's Clip Gain drag on a region must set its gain"
rule 'grep -q "wheel: { ClipGainWheel.take(\$0, window: .tracks, session: session) }" "$app/UI/TracksAreaView.swift" && grep -q "if parent.wheel?(g) == true" "$app/UI/TracksGestures.swift"' "a mouse wheel over a Tracks clip must set its gain with the Clip Gain tool"
rule 'grep -q "onWheel: { ClipGainWheel.take(\$0, window: .audioEditor, session: session) }" "$app/Editors/AudioEditorView.swift" && grep -q "if parent.onWheel?(g) == true" "$app/Editors/TwoFingerGestures.swift"' "a mouse wheel over an audio editor region must set its gain with the Clip Gain tool"
rule 'grep -q "ClipGainSliderView(track: track, region: r, clipHeight: min(height - AudioEditorView.nameBand, 180), window: .audioEditor)" "$app/Editors/AudioEditorView.swift" && grep -q "let focused = session.focusedToolWindow == .audioEditor" "$app/Editors/AudioEditorView.swift" && grep -q "session.focusedToolWindow == .tracks" "$region"' "the volume slider must show in the focused window: the audio editor or the Tracks area"
rule 'grep -q "window == .audioEditor ? session.audioEditorGainOrigins" "$slider"' "the audio editor's slider must move the audio editor's selected regions"
rule 'grep -q "guard Trackpad.isWheel(g)" "$app/UI/ClipGainSliderView.swift"' "only a mouse wheel sets gain; trackpad scrolls still scroll"
rule '! grep -rq "ClipGain" "$app/Engine"' "nothing on the audio side may read the UI's clip gain rules"
echo "clip gain source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
