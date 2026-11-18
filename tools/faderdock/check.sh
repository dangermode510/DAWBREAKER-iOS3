#!/bin/sh
# The Fader window's second strip and the send knobs' dB readout, on Linux (no Xcode).
# • FaderDockStrips (Model/FaderDockStrips.swift): while Quick Track shows one of the focused
#   channel's sends, every aux the channel's sends feed sits beside the track, in send order, and
#   the window widens by those strips (up to four, the rest scroll); otherwise one strip.
# • SendLevel (Catalog/ParameterMap.swift): every send control reads its gain in dB.
# • DockScope.tapClip (UI/FaderDockScope.swift): a tap on the clip above the fader opens the
#   selected clip, else the clip under the playhead, else the nearest one, in its editor (the
#   piano roll for MIDI), the same Session.openClipInEditor a Mixer clip tile uses.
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
let kick = UUID(), auxA = UUID(), auxB = UUID(), auxC = UUID(), other = UUID()
let sends = [auxA, auxB]
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: sends, shownAux: auxA, quickTrackShowing: true) == [auxA, auxB], "tapping send A shows aux A and aux B, in send order")
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: sends, shownAux: auxB, quickTrackShowing: true) == [auxA, auxB], "tapping send B keeps aux A beside aux B")
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: [auxB, auxC, auxA], shownAux: auxC, quickTrackShowing: true) == [auxB, auxC, auxA], "three sends: three aux strips in send order")
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: sends, shownAux: nil, quickTrackShowing: true).isEmpty, "back in Quick Track: one strip")
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: sends, shownAux: auxA, quickTrackShowing: false).isEmpty, "Quick Track closed: one strip")
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: sends, shownAux: other, quickTrackShowing: true).isEmpty, "an aux this track does not send to never shows")
expect(FaderDockStrips.auxIDs(focused: nil, sendAuxes: sends, shownAux: auxA, quickTrackShowing: true).isEmpty, "nothing focused: nothing beside it")
expect(FaderDockStrips.auxIDs(focused: auxA, sendAuxes: [auxA], shownAux: auxA, quickTrackShowing: true).isEmpty, "an aux never pairs with itself")
expect(FaderDockStrips.auxIDs(focused: kick, sendAuxes: [auxA, auxA, auxB], shownAux: auxA, quickTrackShowing: true) == [auxA, auxB], "an aux is never drawn twice")
expect(FaderDockStrips.width(auxes: 0) == FaderDockStrips.stripWidth, "one strip wide")
expect(FaderDockStrips.width(auxes: 2) == FaderDockStrips.stripWidth * 3, "three strips wide with two auxes")
expect(FaderDockStrips.width(auxes: 12) == FaderDockStrips.stripWidth * CGFloat(1 + FaderDockStrips.maxAuxStrips), "past four auxes the window stops widening (the rest scroll)")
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

{
  echo "import Foundation"
  cat <<'SWIFT'
struct Region { var id = UUID(); var startBeats: Double; var lengthBeats: Double; var offsetBeats = 0.0; var looped = false
    var endBeats: Double { startBeats + lengthBeats } }
struct Track { var id = UUID(); var regions: [Region] = []; func region(_ id: UUID) -> Region? { regions.first { $0.id == id } } }
struct Project { var tracks: [Track] = [] }
SWIFT
  awk '/^enum DockScope/,/^}/' "$app/UI/FaderDockScope.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL R FADER CLIP TAP: " + m) } }
let a = Region(startBeats: 0, lengthBeats: 8), b = Region(startBeats: 16, lengthBeats: 8), c = Region(startBeats: 40, lengthBeats: 4)
let all = [a, b, c]
expect(DockScope.tapClip(all, beat: 2, selectedRegionID: c.id)?.id == c.id, "the selected clip opens, wherever the playhead is")
expect(DockScope.tapClip(all, beat: 18, selectedRegionID: nil)?.id == b.id, "no clip selected: the clip under the playhead opens")
expect(DockScope.tapClip(all, beat: 10, selectedRegionID: nil)?.id == a.id, "between clips: the nearest one opens (2 beats past A)")
expect(DockScope.tapClip(all, beat: 14, selectedRegionID: nil)?.id == b.id, "between clips: the nearest one opens (2 beats before B)")
expect(DockScope.tapClip(all, beat: 90, selectedRegionID: nil)?.id == c.id, "past the last clip: the last one opens")
expect(DockScope.tapClip(all, beat: 2, selectedRegionID: UUID())?.id == a.id, "a selected clip on another track never blocks the tap")
expect(DockScope.tapClip([], beat: 2, selectedRegionID: nil) == nil, "no clips: nothing opens")
print(bad == 0 ? "fader clip tap rules OK" : "fader clip tap rules: \(bad) failed")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/tap.swift"
"$swiftc" -O "$work/tap.swift" -o "$work/tap" 2> "$work/err" || { cat "$work/err"; exit 1; }
"$work/tap" || fail=1

need() { grep -q -- "$2" "$app/$1" || { echo "  FAIL $1: $3"; fail=1; }; }
need UI/DockClearance.swift "onChange(of: session.faderDockOpen)" "floating windows must move past the Fader window when it opens"
need UI/DockClearance.swift "faderDockRight(total: size.width)" "windows clear the Fader window's right edge"
need UI/FaderDock.swift "session.faderDockAuxIDs" "the Fader window must draw every aux the track's sends feed"
need UI/FaderDock.swift "DockBody(channelID: aux" "each aux gets a full strip (same DockBody as the track)"
need Model/Session+Layout.swift "FaderDockStrips.width(auxes: faderDockAuxIDs.count)" "the left side must make room for the aux strips"
need UI/RootView.swift "motion(.panel, value: session.faderDockAuxIDs)" "the window widens with the panel motion"
need Catalog/Modules/ParameterDisplay.swift "l\[SendLevel.parameterID\]" "the send knob's readout comes from SendLevel"
need UI/SendsView.swift "id: SendLevel.parameterID" "sendSpec uses the send parameter ID"
need UI/QuickTrackView.swift "Text(SendLevel.text(v))" "Quick Track's send readout is dB"
need UI/ConsoleStrip.swift "format: SendLevel.text" "Console send knobs read dB"
need UI/AltMixer.swift "valueText: SendLevel.text" "Mixer send sliders read dB"
need UI/FaderDockScope.swift "session.openClipInEditor(trackID: t.id, regionID: r.id)" "a tap on the clip above the fader opens it in its editor"
need UI/MixerStripParts.swift "session.openClipInEditor(trackID: trackID, regionID: c.regionID)" "a Mixer clip tile opens its clip the same way"
if grep -n 'send.level.*unit: .percent' "$app/UI/SendsView.swift"; then echo "  FAIL the send spec must not read in percent"; fail=1; fi

[ $fail -eq 0 ] && echo "faderdock: OK" || { echo "faderdock: FAILED"; exit 1; }
