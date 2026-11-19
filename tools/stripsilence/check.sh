#!/bin/sh
# Ctrl-X Strip Silence and ⌘J Join across tracks on Linux (no Xcode): compiles
# Model/StripSilence.swift and Model/JoinAcrossTracks.swift with Model/PluginWindowLayout.swift
# (window frames), runs Tests/StripSilenceSelfTest.swift, then checks the sources keep the wiring
# (Ctrl-X opens the window, Ctrl-X again keeps, ⌘W closes, the window stacks and hides with
# Shift-V, the clips show the preview, ⌘J joins regions outside the piano roll and notes inside
# it, audio across tracks asks Mono / Stereo Mixdown).
# Usage: tools/stripsilence/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum RegionKind: String, Codable { case midi, audio }
struct Region: Equatable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats: Double = 0
    var looped = false
    var audioClipID: UUID? = UUID()
    var gainDecibels: Double = 0
    var fadeInBeats: Double = 0
    var fadeOutBeats: Double = 0
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumPieceBeats = 1.0 / 128
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
StripSilenceSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("strip silence + join: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$app/Model/StripSilence.swift" "$app/Model/JoinAcrossTracks.swift" \
    "$app/Model/PluginWindowLayout.swift" "$app/Tests/StripSilenceSelfTest.swift" "$work/main.swift" -o "$work/ss"
"$work/ss"

fail() { echo "FAIL $1"; exit 1; }
rule() { grep -qF "$2" "$app/$1" || fail "$3"; }
rule UI/Shortcuts.swift '"Strip Silence (selected audio clips)", "x", .control, label: "Ctrl-X"' "Ctrl-X must be Strip Silence"
rule UI/Shortcuts.swift 'case "Strip Silence (selected audio clips)": session.openStripSilence()' "Ctrl-X must open the window"
rule UI/Shortcuts.swift 'case "Strip Silence (selected audio clips)": session.acceptStripSilence(); return' "Ctrl-X again must keep the cuts"
rule UI/Shortcuts.swift 'case "Close Window": session.cancelStripSilence(); return' "⌘W must close and leave the clips"
rule UI/Shortcuts.swift '"Join Selected Regions (across tracks: mono or stereo mixdown)", "j", .command' "⌘J must join regions"
rule UI/Shortcuts.swift '"Join Selected Notes (piano roll)", "j", .command' "⌘J must still join notes in the piano roll"
rule UI/Shortcuts.swift 'session.joinSelectedRegions()' "⌘J outside the roll must join the selected regions"
rule UI/RootView.swift 'session.answerJoinMixdown(mono: true)' "audio across tracks must offer Mono Mixdown"
rule UI/RootView.swift 'session.answerJoinMixdown(mono: false)' "audio across tracks must offer Stereo Mixdown"
rule Model/WindowStack.swift 'locksmith, stripSilence, plugins' "Strip Silence must have its place in the window stack"
rule UI/FloatingWindowStack.swift 'StripSilenceLayer().zIndex(stack.z(.stripSilence))' "the window must draw in the window stack"
rule UI/StripSilenceWindow.swift '.floatingWindow(.window(.stripSilence))' "a press on the window must bring it to the front"
rule Model/Session+StripSilence.swift 'raiseFloatingWindow(.stripSilence)' "opening the window must bring it to the front"
rule Model/Session+PopUpWindows.swift 'stripSilenceOpen' "Shift-V must hide Strip Silence with the pop-ups"
rule Model/Session+WindowStack.swift 'if stripSilenceOpen { shown.insert(.stripSilence) }' "the window must count as shown"
rule UI/DockClearance.swift 'stripSilenceFrame = $0' "the window must make room for Quick Track"
rule UI/TracksRegionView.swift 'session.stripSilencePreview[region.id]' "the clips must show what Strip Silence cuts"
rule UI/AudioClipMenu.swift 'session.openStripSilence(regionID: regionID, trackID: trackID)' "the audio clip menu must offer Strip Silence"
rule Model/Session+StripSilence.swift 'edit("Strip Silence")' "Accept must be one undo step"
echo "strip silence + join: sources keep the wiring"
