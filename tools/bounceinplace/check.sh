#!/bin/sh
# Bounce in Place on Linux (no Xcode): compiles Model/BounceInPlace.swift with
# Model/PluginWindowLayout.swift (window frames), runs Tests/BounceInPlaceSelfTest.swift, then
# checks the sources keep the wiring (the region menus open the window instead of bouncing, the
# window stacks and hides with Shift-V, ⌘W cancels, the choices are kept, the capture after the
# fader and pan exists in the graph, the result is one undo step).
# Usage: tools/bounceinplace/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
BounceInPlaceSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("bounce in place: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/BounceInPlace.swift" "$app/Model/PluginWindowLayout.swift" "$app/Tests/BounceInPlaceSelfTest.swift" "$work/main.swift" -o "$work/bip"
"$work/bip"

fail() { echo "FAIL $1"; exit 1; }
rule() { grep -qF "$2" "$app/$1" || fail "$3"; }
none() { ! grep -qF "$2" "$app/$1" || fail "$3"; }
rule UI/TracksMenus.swift 'session.openBounceInPlace(regionID: region.id, trackID: track.id)' "the region menu must open the window"
rule Editors/AudioEditorView.swift 'session.openBounceInPlace(regionID: r.id, trackID: trackID, regionIDs: targets.map(\.id))' "the audio Editor must open the window"
none Model/Session+Arrangement.swift 'func bounceInPlace(' "no path may bounce straight from the menu"
rule Model/WindowStack.swift 'case bounceInPlace' "the window must have its place in the window stack"
rule UI/FloatingWindowStack.swift 'BounceInPlaceLayer().zIndex(stack.z(.bounceInPlace))' "the window must draw in the window stack"
rule UI/BounceInPlaceWindow.swift '.floatingWindow(.window(.bounceInPlace))' "a press on the window must bring it to the front"
rule UI/BounceInPlaceWindow.swift '.windowBody(corner: corner)' "the window must take the theme's window body"
rule Model/Session+BounceInPlace.swift 'raiseFloatingWindow(.bounceInPlace)' "opening the window must bring it to the front"
rule Model/Session+PopUpWindows.swift 'bounceInPlaceOpen' "Shift-V must hide the window with the pop-ups"
rule Model/Session+WindowStack.swift 'if bounceInPlaceOpen { shown.insert(.bounceInPlace) }' "the window must count as shown"
rule UI/DockClearance.swift 'bounceInPlaceFrame = $0' "the window must make room for the docks"
rule UI/Shortcuts.swift 'case "Close Window": session.cancelBounceInPlace(); return' "⌘W must cancel"
rule Model/Session+BounceInPlace.swift 'UserDefaults.standard.set(d, forKey: Self.bounceInPlaceSettingsKey)' "the choices must be kept for the next bounce"
rule Model/Session+BounceInPlace.swift 'edit(settings.destination == .replaceTrack ?' "the bounce must land as one undo step"
rule Engine/AudioGraph.swift 'if let c = capture, c.postFader, c.channelID == t.node.id {' "the graph must copy a track after its fader and pan"
rule Engine/AudioEngine.swift 'postFader: postFader, left: data[0], right: data[1]' "the offline render must pass the post-fader tap on"
echo "bounce in place: sources keep the wiring"
