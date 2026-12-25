#!/bin/sh
# The Fader window's second strip and the send knobs' dB readout, on Linux (no Xcode).
# • FaderDockStrips (Model/FaderDockStrips.swift): the track's strip alone until a send's aux is
#   tapped in Quick Track; then the source's send fader sits beside it and the window widens by one strip.
# • SendLevel (Catalog/ParameterMap.swift): every send control reads its gain in dB.
# • DockScope.tapClip (UI/FaderDockScope.swift): a tap on the clip above the fader opens the
#   selected clip, else the clip under the playhead, else the nearest one, in its editor (the
#   piano roll for MIDI), the same Session.openClipInEditor a Mixer clip tile uses.
# • Source rules: the Fader window draws the source send strip, the left side makes room for it, and the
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
  awk '/^enum FaderDockHeightFit/,/^}/; /^enum FaderStereoPanArc/,/^}/; /^struct FaderStereoPanDrag/,/^}/' "$app/UI/FaderDock.swift"
  awk '/^enum QuickTrackHeaderFit/,/^}/' "$app/UI/QuickTrackView.swift"
  awk '/^enum MixerSectionFit/,/^}/' "$app/UI/AltMixer.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL " + m) } }
let kick = UUID(), auxA = UUID(), auxB = UUID(), auxC = UUID(), other = UUID()
let sends = [auxA, auxB]
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: auxA, quickTrackShowing: true) == auxA, "tapping send A shows aux A only")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: auxB, quickTrackShowing: true) == auxB, "tapping send B swaps in aux B only")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: [auxB, auxC, auxA], shownAux: auxC, quickTrackShowing: true) == auxC, "three sends: still one aux strip, the tapped one")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: nil, quickTrackShowing: true) == nil, "no send tapped: the track alone")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: auxA, quickTrackShowing: false) == nil, "Quick Track closed: the track alone")
expect(FaderDockStrips.auxID(focused: kick, sendAuxes: sends, shownAux: other, quickTrackShowing: true) == nil, "an aux this track does not send to never shows")
expect(FaderDockStrips.auxID(focused: nil, sendAuxes: sends, shownAux: auxA, quickTrackShowing: true) == nil, "nothing focused: nothing beside it")
expect(FaderDockStrips.auxID(focused: auxA, sendAuxes: [auxA], shownAux: auxA, quickTrackShowing: true) == nil, "an aux never pairs with itself")
expect(FaderDockStrips.width(withAux: false) == FaderDockStrips.stripWidth, "one strip wide")
expect(FaderDockStrips.width(withAux: true) == FaderDockStrips.stripWidth * 2, "two strips wide with the aux")
expect(SendLevel.text(0) == "-∞ dB", "zero reads -∞ dB (got \(SendLevel.text(0)))")
expect(SendLevel.text(1) == "0.0 dB", "unity reads 0.0 dB (got \(SendLevel.text(1)))")
expect(SendLevel.text(0.99999) == "0.0 dB", "just under unity never reads -0.0 (got \(SendLevel.text(0.99999)))")
expect(SendLevel.text(0.5) == "-6.0 dB", "half reads -6.0 dB (got \(SendLevel.text(0.5)))")
expect(SendLevel.text(0.1) == "-20.0 dB", "a tenth reads -20.0 dB (got \(SendLevel.text(0.1)))")
expect(SendLevel.text(0.00005) == "-∞ dB", "below -80 dB reads -∞ (got \(SendLevel.text(0.00005)))")
expect(!SendLevel.text(0.3).contains("%"), "no percentages")
expect(FaderDockStrips.sendIndex(aux: auxB, buses: [auxA, auxB, auxC], slots: [1]) == 1, "resolve the selected destination")
expect(FaderDockStrips.sendIndex(aux: auxB, buses: [auxB, auxC], slots: [0]) == 0, "bus deletion/reindex follows destination UUID")
expect(FaderDockStrips.sendIndex(aux: auxB, buses: [auxA, auxB], slots: [0]) == nil, "removed/reassigned send refuses edits")
for gain in [0.001, 0.01, 0.1, 0.25, 0.5, 0.7, 1.0] {
    expect(abs(FaderDockStrips.sendGain(FaderDockStrips.sendDecibels(gain)) - gain) < 1e-9, "send gain/dB round trip")
}
expect(FaderDockStrips.sendGain(-120) == 0 && FaderDockStrips.sendDecibels(0) == -120, "bottom is silence")
expect(FaderDockStrips.sendGain(6) == 1 && FaderDockStrips.sendGain(0) == 1, "top is unity, never aux boost")
expect(FaderDockStrips.sendGain(.nan) == 0 && FaderDockStrips.sendDecibels(.nan) == -120, "nonfinite values remain safe")


// Adversarial geometry: reserve useful continuous travel before the shared scrollable header.
for h in stride(from: CGFloat(216), through: FaderDockHeightFit.fullMinimum - 1, by: 1) {
    let header = FaderDockHeightFit.headerHeight(h)
    let fader = FaderDockHeightFit.compactFaderHeight(h)
    expect(header >= FaderDockHeightFit.minimumHeaderHeight && fader >= 126,
           "R COMPACT FADER: 100pt travel and scrollable controls at \(h)pt")
    expect(abs(header + fader + FaderDockHeightFit.compactOverhead - h) < 1e-6,
           "R COMPACT FADER: no overlapping rows at \(h)pt")
}
for h in stride(from: CGFloat(0), through: 215, by: 1) {
    expect(FaderDockHeightFit.headerHeight(h) >= 0 && FaderDockHeightFit.compactFaderHeight(h) >= 0,
           "R COMPACT FADER: undersized hosts never create negative frames")
}
let q = QuickTrackHeaderFit.self
let inlineKeys = 4 * q.touch + 2 * q.compactGap + 2 * q.compactInset
let pickerKeys = 2 * q.touch + 2 * q.compactGap + 2 * q.compactInset
expect(q.inlineTabsMinimum >= inlineKeys + 48, "R COMPACT TRACK: all three tabs and More leave room for track title")
expect(q.compactTitleMinimum >= pickerKeys + 48, "R COMPACT TRACK: selected tab menu and More leave room for title")
expect(q.wideMinimum > q.inlineTabsMinimum, "R COMPACT TRACK: wide layout uses a distinct width threshold")
let minimumMixer = MixerSectionFit.inlineMinimum(stripWidth: 114.8, masterWidth: 404, vcaWidth: 0)
expect(minimumMixer > 500 && minimumMixer < 568, "R COMPACT MIXER: a narrow dock uses pages; a whole 568pt mixer can fit one strip plus master")
expect(MixerSectionFit.inlineMinimum(stripWidth: 114.8, masterWidth: 404, vcaWidth: 408) > 880,
       "R COMPACT MIXER: many VCAs cannot starve the track strips")

// The same two endpoints that the native stereo panner feeds into its constant-power law.
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
func expectBounds(_ pan: Double, _ width: Double, _ lo: Double, _ hi: Double, _ message: String) {
    let r = FaderStereoPanArc.bounds(pan: pan, width: width)
    expect(near(r.lowerBound, lo) && near(r.upperBound, hi), message)
}
expectBounds(0, 1, 0, 1, "full stereo spans the whole green arc")
expectBounds(0, 0.5, 0.25, 0.75, "half spread pinches both sides")
expectBounds(0, 0, 0.5, 0.5, "zero width is a point at the centre")
expectBounds(0.5, 0, 0.75, 0.75, "zero width remains at the pan position")
expectBounds(0.5, 0.75, 0.375, 1, "one endpoint clips at the DSP's right boundary")
expectBounds(-0.5, 0.75, 0, 0.625, "the other endpoint clips at the left boundary")
expectBounds(.nan, .nan, 0, 1, "invalid saved values cannot form an invalid range")

var spread = FaderStereoPanDrag(pan: 0.4, width: 1)
expect(spread.move(x: 2, y: 3) == nil && spread.axis == nil, "touch jitter never moves the control")
if case .width(let w)? = spread.move(x: 8, y: 86) { expect(near(w, 0.5), "drag down pinches") }
else { expect(false, "drag down changes only width") }
expect(spread.axis != nil, "spread has locked its axis")
if case .width(let w)? = spread.move(x: 42, y: 6) { expect(near(w, 1), "drag up spreads without moving pan") }
else { expect(false, "drag up changes only width") }
expect(spread.move(x: 90, y: 6) == nil, "horizontal jitter cannot change the width or pan after axis lock")
expect(spread.move(x: 90, y: -160) == nil, "width stays at maximum")
if case .width(let w)? = spread.move(x: 90, y: -144) { expect(near(w, 0.9), "immediate reverse from width limit") }
else { expect(false, "reversing from width limit changes width") }

var position = FaderStereoPanDrag(pan: 0, width: 0.5)
if case .pan(let p)? = position.move(x: 46, y: 5) { expect(near(p, 0.5), "drag right moves centre") }
else { expect(false, "drag right changes only pan") }
if case .pan(let p)? = position.move(x: 6, y: 40) { expect(near(p, 0), "drag left moves centre without altering width") }
else { expect(false, "drag left changes only pan") }
expect(position.move(x: 6, y: 90) == nil, "vertical jitter cannot alter pan when position locked")
var fine = FaderStereoPanDrag(pan: 0, width: 0.5)
if case .width(let w)? = fine.move(x: 0, y: -86, fine: true) { expect(near(w, 0.6), "Shift offers fine width control") }
else { expect(false, "fine width change") }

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
need UI/DockClearance.swift "onChange(of: session.sidePanelsRight(total: size.width))" "floating windows must move past the Fader window when it opens or widens"
need UI/DockClearance.swift "onChange(of: session.bottomDocksTop(column: size.height))" "floating windows must move above Quick Track when it opens"
need UI/DockClearance.swift 'playSurfaceFrame = \$0' "the Play Surface window must make room for Quick Track"
need UI/PlaySurfaceView.swift "session.playSurfaceFrame ??" "the Play Surface window's frame lives in the session, where the docks can move it"
need Model/PluginWindowLayout.swift "centredOn: cells\[i\], in: bounds, room: area" "plate windows must open in the room the docks leave"
need Model/Session+Layout.swift "w.fader + 2 \* Self.sideGutter" "windows clear the Fader window's right edge"
need UI/FaderDock.swift "session.faderDockAuxID" "the Fader window must draw the tapped send's aux"
need UI/FaderDock.swift 'session.setFaderDockSend(source: channelID, aux: aux' "the send fader edits the selected source send only"
need UI/FaderDock.swift 'meter: nil, maximumDecibels: 0, resetDecibels: -120' "send fader has no misleading return meter and unity ceiling"
need Model/FaderDockStrips.swift 'setSend(source, index: i, level: FaderDockStrips.sendGain(decibels))' "the actual session edit is the existing send control"
if grep -q 'DockBody(channelID: aux' "$app/UI/FaderDock.swift"; then echo "  FAIL the send fader must not control return volume"; fail=1; fi
need UI/FaderDock.swift 'else if live.panMode == .stereoPan' "Stereo Pan uses its single combined control"
need UI/FaderDock.swift 'session.setPan(channelID, \$0)' "the stereo panner position calls the same live project pan edit"
need UI/FaderDock.swift 'session.setStereoWidth(channelID, \$0)' "the stereo panner width calls the real DSP spread edit"
need UI/FaderDock.swift 'stereoRange: FaderStereoPanArc.bounds(pan: pan, width: width)' "the green ring follows both actual stereo endpoints"
need UI/FaderDock.swift 'session.endGesture(label: "Stereo Pan")' "one stereo pan drag is one undo gesture"
need UI/VirtualKnob.swift 'pointWhenEmpty: stereoRange != nil' "mono width still shows one green point"
if grep -q 'Text("SPREAD")' "$app/UI/FaderDock.swift"; then echo "  FAIL stereo pan must not have a separate spread knob"; fail=1; fi
need Model/Session+Layout.swift "FaderDockStrips.width(withAux: faderDockAuxID != nil)" "the left side must make room for the aux strip"
need UI/RootView.swift "motion(.panel, value: session.faderDockAuxID != nil)" "the window widens with the panel motion"
need Catalog/Modules/ParameterDisplay.swift "l\[SendLevel.parameterID\]" "the send knob's readout comes from SendLevel"
need UI/SendsView.swift "id: SendLevel.parameterID" "sendSpec uses the send parameter ID"
need UI/QuickTrackView.swift "Text(SendLevel.text(v))" "Quick Track's send readout is dB"
need UI/QuickTrackView.swift 'geo.size.width >= QuickTrackHeaderFit.wideMinimum' "Quick Track measures the actual available workspace"
need UI/QuickTrackView.swift 'width >= fit.inlineTabsMinimum' "narrow widths retain a destination picker"
need UI/FaderDock.swift 'FaderDockHeightFit.headerHeight(geo.size.height)' "compact header cannot starve continuous fader travel"
need UI/FaderDock.swift 'FaderHeaderPreview(channelID: channelID' "the clip preview stays available in the header"
need UI/AltMixer.swift 'MixerSectionFit.inlineMinimum' "mixer pages depend on actual usable panel width"
need UI/AltMixer.swift 'activePage == .master' "master page remains available in a narrow mixer"
need UI/MixerVCAStrips.swift 'availableWidth' "VCA strip scroll uses actual compact width"
need UI/AltMixer.swift 'FaderStereoPan(' "mixer reuses the identical stereo-pan interaction"
need UI/AltMixer.swift 'session.setStereoWidth(id, \$0)' "mixer writes the actual stereo width"
need UI/AltMixer.swift 'modulation: FaceModulation(session: session, channel: id, target: .pan)' "mixer stereo pan keeps modulation"
need UI/AltMixer.swift "valueText: SendLevel.text" "Mixer send sliders read dB"
need UI/FaderDockScope.swift "session.openClipInEditor(trackID: t.id, regionID: r.id)" "a tap on the clip above the fader opens it in its editor"
need UI/MixerStripParts.swift "session.openClipInEditor(trackID: trackID, regionID: c.regionID)" "a Mixer clip tile opens its clip the same way"
if grep -n 'send.level.*unit: .percent' "$app/UI/SendsView.swift"; then echo "  FAIL the send spec must not read in percent"; fail=1; fi

[ $fail -eq 0 ] && echo "faderdock: OK" || { echo "faderdock: FAILED"; exit 1; }
