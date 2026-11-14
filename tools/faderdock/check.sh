#!/bin/sh
# The Fader window's second strip and the send knobs' dB readout, on Linux (no Xcode).
# • FaderDockStrips (Model/FaderDockStrips.swift): while Quick Track shows one of the focused
#   channel's sends, the aux that send feeds sits beside the track as a second strip and the
#   window is two strips wide; otherwise one strip.
# • SendLevel (Catalog/ParameterMap.swift): every send control reads its gain in dB.
# • Source rules: the Fader window draws the aux strip, the left side makes room for it, and the
#   Quick Track, Mixer and Console send controls all use SendLevel.text (no percentages).
# Usage: tools/faderdock/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

{
  echo "import Foundation"
  echo "typealias ParameterID = String"
  awk '/^enum Gain/,/^}/; /^enum SendLevel/,/^}/' "$app/Catalog/ParameterMap.swift"
  awk '/^enum FaderDockStrips/,/^}/' "$app/Model/FaderDockStrips.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL " + m) } }
let kick = UUID(), auxA = UUID(), auxB = UUID(), other = UUID()
let sends = [auxA, auxB]
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: auxA, quickTrackShowing: true) == auxA, "tapping send A shows aux A")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: auxB, quickTrackShowing: true) == auxB, "tapping send B shows aux B")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: nil, quickTrackShowing: true) == nil, "back in Quick Track: one strip")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: auxA, quickTrackShowing: false) == nil, "Quick Track closed: one strip")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: other, quickTrackShowing: true) == nil, "an aux this track does not send to never shows")
expect(FaderDockStrips.auxID(focused: nil, sendAuxes: sends, shownAux: auxA, quickTrackShowing: true) == nil, "nothing focused: nothing beside it")
expect(FaderDockStrips.auxID(focused: auxA, sendAuxes: [auxA], shownAux: auxA, quickTrackShowing: true) == nil, "an aux never pairs with itself")
expect(FaderDockStrips.width(showsAux: false) == FaderDockStrips.stripWidth, "one strip wide")
expect(FaderDockStrips.width(showsAux: true) == FaderDockStrips.stripWidth * 2, "two strips wide with the aux")
expect(SendLevel.text(0) == "-∞ dB", "zero reads -∞ dB (got \(SendLevel.text(0)))")
expect(SendLevel.text(1) == "0.0 dB", "unity reads 0.0 dB (got \(SendLevel.text(1)))")
expect(SendLevel.text(0.99999) == "0.0 dB", "just under unity never reads -0.0 (got \(SendLevel.text(0.99999)))")
expect(SendLevel.text(0.5) == "-6.0 dB", "half reads -6.0 dB (got \(SendLevel.text(0.5)))")
expect(SendLevel.text(0.1) == "-20.0 dB", "a tenth reads -20.0 dB (got \(SendLevel.text(0.1)))")
expect(SendLevel.text(0.00005) == "-∞ dB", "below -80 dB reads -∞ (got \(SendLevel.text(0.00005)))")
expect(!SendLevel.text(0.3).contains("%"), "no percentages")
print(bad == 0 ? "fader dock rules OK" : "fader dock rules: \(bad) failed")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/main.swift"
"$swiftc" -O "$work/main.swift" -o "$work/faderdock" 2> "$work/err" || { cat "$work/err"; exit 1; }
"$work/faderdock" || fail=1

need() { grep -q -- "$2" "$app/$1" || { echo "  FAIL $1: $3"; fail=1; }; }
need UI/FaderDock.swift "session.faderDockAuxID" "the Fader window must draw the shown send's aux"
need UI/FaderDock.swift "DockBody(channelID: aux" "the aux gets a full strip (same DockBody as the track)"
need Model/Session+Layout.swift "FaderDockStrips.width(showsAux: faderDockAuxID != nil)" "the left side must make room for the second strip"
need UI/RootView.swift "motion(.panel, value: session.faderDockAuxID)" "the window widens with the panel motion"
need Catalog/Modules/ParameterDisplay.swift "l\[SendLevel.parameterID\]" "the send knob's readout comes from SendLevel"
need UI/SendsView.swift "id: SendLevel.parameterID" "sendSpec uses the send parameter ID"
need UI/QuickTrackView.swift "Text(SendLevel.text(v))" "Quick Track's send readout is dB"
need UI/ConsoleStrip.swift "format: SendLevel.text" "Console send knobs read dB"
need UI/AltMixer.swift "valueText: SendLevel.text" "Mixer send sliders read dB"
if grep -n 'send.level.*unit: .percent' "$app/UI/SendsView.swift"; then echo "  FAIL the send spec must not read in percent"; fail=1; fi

[ $fail -eq 0 ] && echo "faderdock: OK" || { echo "faderdock: FAILED"; exit 1; }
