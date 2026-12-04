#!/bin/sh
# The piano roll's ⌘Q Quick Quantize on Linux (no Xcode): compiles Model/QuickQuantize.swift with
# Model/RegionQuantize.swift (the maths) and Model/PluginWindowLayout.swift (window frames), runs
# Tests/QuickQuantizeSelfTest.swift, then checks the sources keep the wiring (⌘Q opens the window,
# ⌘Q again accepts, ⌘W puts the notes back, the window stacks, hides with Shift-V and clears Quick Track).
# Usage: tools/quickquantize/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
enum RegionKind { case midi, audio }
struct Region {
    var kind: RegionKind = .midi
    var notes: [MidiNote] = []
    var startBeats = 0.0
    var offsetBeats = 0.0
    var params = RegionParameters()
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
QuickQuantizeSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("quick quantize: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$app/Model/RegionQuantize.swift" "$app/Model/QuickQuantize.swift" \
    "$app/Model/PluginWindowLayout.swift" "$app/Tests/QuickQuantizeSelfTest.swift" "$work/main.swift" -o "$work/qq"
"$work/qq"

fail() { echo "FAIL $1"; exit 1; }
rule() { grep -qF "$2" "$app/$1" || fail "$3"; }
rule UI/Shortcuts.swift '"Quick Quantize (piano roll)", "q", .command' "⌘Q must be Quick Quantize"
rule UI/Shortcuts.swift 'session.openQuickQuantize(regionID: rid, trackID: tid)' "⌘Q must quantize and open the window in the open piano roll"
rule UI/Shortcuts.swift 'else { session.acceptQuickQuantize() }' "⌘Q again must keep the quantized notes"
rule UI/Shortcuts.swift 'if s.name == WindowSpace.quantizeShortcut {' "⌘Q must route before focus and preview gates"
rule UI/KeyHost.swift 'now - lastQuantizeTime >= 0.15' "⌘Q must have its own duplicate-delivery gate"
rule UI/KeyHost.swift 'windowShortcut(ShortcutCustomizing.quantizeChord)' "raw hardware press must route to Quick Quantize"
rule DAWBREAKERApp.swift 'command.title = binding.name' "main menu must reserve ⌘Q for Quick Quantize"
rule DAWBREAKERApp.swift 'builder.remove(menu: .quit)' "main menu must remove Quit"
rule UI/Shortcuts.swift 'case "Close Window": session.cancelQuickQuantize(); return' "⌘W must put the notes back"
rule Model/WindowStack.swift 'case sequencer, rack, expression, quantize, stripSilence, plugins' "Quick Quantize must have its place in the window stack"
rule UI/FloatingWindowStack.swift 'QuickQuantizeLayer().zIndex(stack.z(.quantize))' "the window must draw in the window stack"
rule Editors/QuickQuantizeWindow.swift '.floatingWindow(.window(.quantize))' "a press on the window must bring it to the front"
rule Model/Session+QuickQuantize.swift 'raiseFloatingWindow(.quantize)' "opening the window must bring it to the front"
rule Model/Session+PopUpWindows.swift 'quickQuantizeOpen' "Shift-V must hide Quick Quantize with the pop-ups"
rule Model/Session+WindowStack.swift 'if quickQuantizeOpen { shown.insert(.quantize) }' "the window must count as shown"
rule UI/DockClearance.swift 'quickQuantizeFrame = $0' "the window must make room for Quick Track"
rule Editors/PianoRollView.swift 'session.cancelQuickQuantize()' "closing the roll must put the notes back"
rule Editors/PianoRollView.swift 'ShortcutTable.currentChords[WindowSpace.quantizeShortcut]?.label' "the roll menu must offer Quick Quantize"
echo "quick quantize: sources keep the wiring"
