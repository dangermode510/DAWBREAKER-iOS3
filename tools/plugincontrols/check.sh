#!/bin/sh
# Plug-in controls on Linux (no Xcode): AUv3 parameters as specs, Quick Track card picks, the
# generic window's groups and search. Compiles Model/PluginControls.swift with the parameter map
# and runs Tests/PluginControlsSelfTest.swift, times a card's pick over a big AUv3 (CPU per
# redraw), then checks the sources keep the rules (every card and Learn go through one setter,
# AUv3s with no view get the generic controls, MIDI FX menus have Show Details / Show Presets).
# Usage: tools/plugincontrols/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
sh "$(dirname "$0")/../paramdisplay/lift.sh" "$app" clock > "$work/paramdisplay.swift"   # what ParameterDisplay reads from the modules
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
PluginControlsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("plugincontrols: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: an AUv3 with 2,000 parameters in 40 groups. Reading it once (per load) and a card's pick
// (per redraw) must stay well inside a frame.
let params = (0..<2000).map { i in AUv3Parameter(address: UInt64(i), name: "Param \(i)", unitName: i % 3 == 0 ? "dB" : "", minimum: 0, maximum: 1,
                                                 value: 0.5, group: ["Group \(i % 40)"]) }
let t0 = Date()
var specs: [ParameterSpec] = []
for _ in 0..<20 { specs = PluginControls.controls(params).map { $0.spec() } }
let read = Date().timeIntervalSince(t0) / 20
let t1 = Date()
var n = 0
for _ in 0..<2000 { n += PluginControls.card(specs, overview: [AUv3Parameter.id(1999)], picked: nil).count }
let card = Date().timeIntervalSince(t1) / 2000
let t2 = Date()
for _ in 0..<20 { n += PluginControls.sections(params, untitled: "X").count }
let groups = Date().timeIntervalSince(t2) / 20
print(String(format: "plugincontrols CPU: read 2,000 parameters %.2f ms (once per load), card pick %.3f ms a redraw, groups %.2f ms (%d)",
             read * 1000, card * 1000, groups * 1000, n))
if card > 0.002 { print("  FAIL a card's pick costs more than 2 ms a redraw"); failed.append("cpu") }
if read > 0.016 || groups > 0.016 { print("  FAIL reading or grouping takes longer than a frame"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Model/PluginControls.swift" \
  "$app/Tests/PluginControlsSelfTest.swift" "$work/main.swift" -o "$work/plugincontrols"
"$work/plugincontrols"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/QuickTrackView.swift 'specs: session.quickControlSpecs(inst.instanceID)' "the instrument card must show its controls"
rule UI/QuickTrackView.swift 'specs: session.quickControlSpecs(s.instanceID)' "Audio FX cards must show their controls"
rule UI/QuickTrackView.swift 'specs: session.quickControlSpecs(m.instanceID)' "MIDI FX cards must show their controls"
rule UI/PluginControlViews.swift 'session.setPluginControl(instance, spec.id' "card and generic controls must move the plug-in through one setter"
rule Model/Session+MIDILearn.swift 'setPluginControl(instance, id, value)' "Learn must move plug-ins through the same setter"
rule UI/PluginWindowView.swift 'GenericPluginControlsView(instanceID' "an AUv3 with no view must get the generic controls"
rule UI/PluginWindowView.swift 'session.auv3HasNoView' "an AUv3 that says it has no view must be noticed"
rule UI/MixerPluginSlots.swift '"Show Details"' "MIDI FX slot menus must have Show Details"
rule UI/MixerPluginSlots.swift 'ShowPresetsMenu(instanceID' "slot menus must have Show Presets"
rule UI/QuickTrackView.swift 'ShowPresetsMenu(instanceID' "card menus must have Show Presets"
rule Stock/StockHostControl.swift 'extension MS26Instance: StockHostControl' "MS26 must be reachable by the host's controls"
if ! grep -A2 'private func changeQuickControls' "$app/Model/Session+PluginControls.swift" | grep -q 'structureVersion += 1'; then
  echo "  FAIL a Quick Controls pick must redraw the card at once (project is not published)"; fail=1; fi
if grep -q 'coming with Milestone 3' "$app/UI/PluginWindowView.swift"; then echo "  FAIL the generic controls placeholder is still there"; fail=1; fi
[ $fail -eq 0 ] && echo "plugincontrols sources: ok"
exit $fail
