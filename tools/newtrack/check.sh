#!/bin/sh
# Create New Track on Linux (no Xcode), Model/NewTrackPlan.swift:
#   rules  Tests/NewTrackSelfTest.swift's pure checks (R NEW TRACK): Number of Tracks takes any
#          count from 1 up with no upper limit, Mono / Stereo inputs and Ascending, names numbered on;
#   source + and Alternate's + Add Track open Create New Track; the MIDI, Audio and Sequencer cards
#          and their ••• options pages are there; creating is one edit (one undo step); a new MIDI
#          track never has an empty instrument slot; the self-test runs on device;
#   carousel  the instrument carousel's rules (Model/NewTrackCarousel.swift): Danger Audio first,
#          several-app developers fold into one card and split into one card per app, one open
#          at a time, the A to Z row, lettered tiles for plug-ins without an icon; the source
#          shows real AUv3 icons, picks by icon, and draws every surface through one theme switch;
#          the search field finds apps by name or developer, inside folders too, best match first;
#   CPU    planning 10,000 tracks' names and inputs (once per Create, never per frame) must take
#          under one 60 Hz frame; a Number of Tracks keystroke under 2 % of a core even every frame.
# Usage: tools/newtrack/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
fail=0
need() { grep -q -- "$2" "$app/$1" || { echo "  FAIL $3"; fail=1; }; }

# Source rules.
n=$(grep -c "NewTrackButton {" "$app/UI/TracksAreaView.swift" || true)
[ "$n" -ge 2 ] || { echo "  FAIL + and Alternate's + Add Track must both open Create New Track (found $n)"; fail=1; }
grep -q "addTrackMenu" "$app/UI/TracksAreaView.swift" && { echo "  FAIL the old + menu is back beside Create New Track"; fail=1; }
need UI/TracksAreaView.swift ".tourSpot(.addTrack)" "the Get Started tour must still point at +"
need UI/NewTrackPanel.swift "card(.midi" "the MIDI card is missing"
need UI/NewTrackPanel.swift "card(.audio" "the Audio card is missing"
need UI/NewTrackPanel.swift "card(.sequencer" "the Sequencer card is missing"
need UI/NewTrackPanel.swift "Number of Tracks" "Number of Tracks is missing"
need UI/NewTrackPanel.swift "keyboardType(.numberPad)" "Number of Tracks must type with the number pad"
need UI/NewTrackPanel.swift "case .midi: midiOptions" "the MIDI options page is missing"
need UI/NewTrackPanel.swift "case .audio: audioOptions" "the Audio options page is missing"
need UI/NewTrackPanel.swift "case .sequencer: sequencerOptions" "the Sequencer options page is missing"
need UI/NewTrackPanel.swift "StockCatalog.folders(.instrument" "Patch / Instrument must list Danger Audio's folders first"
need UI/NewTrackPanel.swift "ForEach(developerFolders)" "Patch / Instrument must list AUv3 instruments by developer"
need UI/NewTrackPanel.swift "Stereo Out (master track)" "Stereo Out must stay reachable from +"
need UI/NewTrackPanel.swift "Patches, Loops, Samples" "Patches, Loops, Samples… must open the Library"
need Model/Session+NewTracks.swift 'edit("Add \\(type.counted(n).lowercased())")' "every new track must land in ONE edit (one undo step)"
need Model/Session+NewTracks.swift "if t.instrument == nil { t.instrument = InstrumentSlot(source: Session.defaultInstrument) }" "a new MIDI track must never have an empty instrument slot"
need Model/Session+NewTracks.swift "focusTrack(first)" "the first new track must be focused"
need Tests/SelfTest.swift "newTrackRegressions(check)" "R NEW TRACK must run in the on-device self-test"
need UI/NewTrackPanel.swift "NewTrackInstrumentCarousel(registry: session.plugins" "the instrument carousel must be on Create New Track"
need UI/NewTrackPanel.swift "StockCatalog.entries(.instrument, registry: session.plugins)" "the carousel must list Danger Audio's instruments"
need UI/NewTrackPanel.swift "createMIDIKey" "the carousel's Create key is missing"
need UI/NewTrackCarouselView.swift "registry.icons\[id\]" "the carousel must show each AUv3's own app icon"
need UI/NewTrackCarouselView.swift "LetterTile(name: name" "a plug-in without an icon must get a lettered tile"
need UI/NewTrackCarouselView.swift "SplitFan(x: -CGFloat(a) \* step" "a folder must split into its apps from where it stood"
need UI/NewTrackCarouselView.swift "Motion.run(.folder)" "splitting and folding must use the app's folder motion"
need UI/NewTrackCarouselView.swift "ShownScrollBar(box: bar, axis: .horizontal)" "the carousel needs the always-shown scroll bar"
need UI/NewTrackCarouselView.swift "NewTrackCarousel.search(query" "the carousel's search field must narrow the row"
need UI/NewTrackCarouselView.swift "searchField(first: found?.first)" "the search field must sit on the A to Z row"
need UI/NewTrackCarouselView.swift "pick(developers\[d\].apps\[a\].source)" "Return in the search field must pick the first result"
need Engine/PluginRegistry.swift "c.icon" "the registry must read each AUv3's icon"
need UI/QuickTrackView.swift "PluginCarouselPicker(registry: session.plugins, kind: kind" "MIDI FX, instruments and Audio FX all open the carousel menu"
need UI/QuickTrackView.swift "NewTrackInstrumentCarousel(registry: registry, developers: developers, selected: nil, kind: kind)" "the plug-in menus use the shared developer carousel"
need UI/QuickTrackView.swift "case .audioEffect: return registry.audioEffects" "the effect menu lists installed Audio Units by developer"
need UI/QuickTrackView.swift "case .instrument: return registry.instruments" "the instrument menu lists installed instruments by developer"
need UI/QuickTrackView.swift "case .midiEffect: return registry.midiEffects" "the MIDI FX menu lists installed MIDI effects by developer"
need UI/QuickTrackView.swift "MidiEffectCatalog.all.map { (app: CarouselApp(midi:" "the MIDI FX menu lists Danger Audio's MIDI FX"
need UI/QuickTrackView.swift "Rack.zone(for:" "the effect picker preserves slot compatibility"
need UI/QuickTrackView.swift ".menuGlass()" "the plug-in menus are frosted glass"
need UI/NewTrackPanel.swift ".background(MenuGlass())" "Create New Track uses the same painted frosted glass"
need UI/TrackRoutingMenu.swift ".menuGlass()" "the Output menu is frosted glass"
need UI/QuickTrackView.swift "paletteScene(background: false)" "the plug-in menus must not paint a solid canvas behind their glass"
need UI/FaderDock.swift "paletteScene(background: false)" "the Output menu must not paint a solid canvas behind its glass"
awk '/^struct QuickPluginMenu/,/^\/\/ MARK: A plug-in card/' "$app/UI/QuickTrackView.swift" | grep -q "List {\|NavigationStack" \
  && { echo "  FAIL the old list menu is back for a plug-in kind"; fail=1; }
python3 - "$app" <<'PYTEST' || fail=1
import pathlib, re, sys
app = pathlib.Path(sys.argv[1])
catalog = (app / "Catalog/EffectCatalog.swift").read_text().split("enum EffectCategory:", 1)[1].split("\n}", 1)[0]
midi = (app / "Catalog/EffectCatalog.swift").read_text().split("enum MidiEffectCategory:", 1)[1].split("\n}", 1)[0]
ui = (app / "UI/NewTrackCarouselView.swift").read_text()
fx_ui = ui.split("static func effectColor", 1)[1].split("static func effectIcon", 1)[0].split("static func midiColor", 1)[0]
midi_ui = ui.split("static func midiColor", 1)[1].split("static func midiIcon", 1)[0]
midi_colors = dict(re.findall(r"case \.(\w+): rgb = (0x[0-9A-F]{6})", midi_ui))
assert set(midi_colors) == set(re.findall(r"case (\w+) =", midi)), "every MIDI FX category needs a tile colour"
assert len(set(midi_colors.values())) == len(midi_colors), "MIDI FX tile colours must differ"
assert "Self.midiIcon(d.category), accent: Self.midiColor(d.category)" in ui
print(f"carousel: {len(midi_colors)} MIDI FX types with distinct tile colours")
colors = dict(re.findall(r"case \.(\w+): rgb = (0x[0-9A-F]{6})", fx_ui))
assert set(colors) == set(re.findall(r"case (\w+) =", catalog))
assert len(set(colors.values())) == len(colors)
assert "Self.effectIcon(category), accent: Self.effectColor(category)" in ui
print(f"carousel: {len(colors)} effect types with distinct tile colours")
PYTEST
grep -q "NeuSurface(" "$app/UI/NewTrackCarouselView.swift" && { echo "  FAIL carousel uses old raised neumorphic surfaces"; fail=1; }
# Every surface goes through NewTrackCarouselStyle (the one theme switch): no theme case names
# and no Neu kit calls outside it.
awk '/^enum NewTrackCarouselStyle/{s=1} !s' "$app/UI/NewTrackCarouselView.swift" | grep -n "NeuSurface\|neuRaised\|neuInset\|neuKey\|ShellTheme\." \
  && { echo "  FAIL the carousel draws a themed surface outside NewTrackCarouselStyle"; fail=1; }
grep -n "case \.classic\|case \.spatial\|case \.alternate\|case \.precision\|== \.alternate" "$app/UI/NewTrackCarouselView.swift" \
  && { echo "  FAIL the carousel's style must follow the theme flags, not theme names"; fail=1; }
grep -q "\.prefix(10\|min(.*count.*99\|upTo: 99\|maxTracks" "$app/Model/NewTrackPlan.swift" "$app/Model/Session+NewTracks.swift" "$app/UI/NewTrackPanel.swift" && { echo "  FAIL Number of Tracks must have no upper limit"; fail=1; }

{
  echo "import Foundation"
  awk '/^enum InputChannels/,/^}/' "$app/Model/AudioTrackInput.swift"
  sed '1,2d' "$app/Model/NewTrackPlan.swift"
  sed '1,2d' "$app/Model/LibrarySearchRank.swift"
  sed '1,2d' "$app/Model/NewTrackCarousel.swift"
  awk '/^enum NewTrackSelfTest/,/^}/' "$app/Tests/NewTrackSelfTest.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
NewTrackSelfTest.run { ok, m in if ok { passed += 1 } else { failed.append(m) } }

// CPU: planning 10,000 tracks (names + inputs) runs once per Create: it must fit in one 60 Hz
// frame. A keystroke in the field, as percent of one core if typed every frame.
func ms(_ runs: Int, _ body: () -> Int) -> Double {
    var sink = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<runs { sink &+= body() }
    if sink == -1 { print("?") }
    return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 / Double(runs)
}
func pct(_ runs: Int, _ body: () -> Int) -> Double {
    var sink = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<runs { sink &+= body() }
    let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / Double(runs)
    if sink == -1 { print("?") }
    return secs * 60 * 100
}
let plan = ms(20) {
    NewTrackNames.numbered("AUDIO", from: 1, count: 10_000).count
    + NewTrackInputs.plan(count: 10_000, format: .mono, first: .left, ascending: true, deviceChannels: 2).count
}
var text = "1"
let field = pct(20000) { text = NewTrackCount.step(text, by: 1); return NewTrackCount.value(NewTrackCount.sanitize(text + "x")) }
// The carousel's row for 400 developers with 2,000 instruments, one open: rebuilt when a folder
// opens or the panel redraws, never per frame; it must fit in a tenth of a 60 Hz frame.
let appCounts = (0..<400).map { $0 % 3 == 0 ? 11 : 2 }
let names = (0..<400).map { "Developer \($0)" }
let row = ms(200) { NewTrackCarousel.cards(appCounts: appCounts, open: 37).count + NewTrackCarousel.jumps(names).count }
// A search keystroke over 2,000 instruments: the row is filtered on every keystroke, never per
// frame; it must fit in a tenth of a 60 Hz frame.
let appNames = (0..<400).map { d in (0..<(appCounts[d])).map { "Instrument \(d)-\($0) Synth" } }
let cache = NewTrackCarousel.SearchCache()
let find = ms(200) { (NewTrackCarousel.search("synth", in: cache.names(developers: names, apps: appNames))?.count ?? 0) }
print(String(format: "newtrack CPU: a search keystroke over 2,000 instruments %.3f ms (budget 1.67 ms)", find))
if find < 1.67 { passed += 1 } else { failed.append("Create New Track: a search keystroke must fit in a tenth of a frame") }
print(String(format: "newtrack CPU: carousel row for 2,000 instruments %.3f ms (budget 1.67 ms)", row))
if row < 1.67 { passed += 1 } else { failed.append("Create New Track: the carousel's row must build in a tenth of a frame") }
print(String(format: "newtrack CPU: planning 10,000 tracks %.2f ms once (a 60 Hz frame is 16.7 ms), a keystroke %.5f %% of a core even every frame", plan, field))
if !(plan < 16.7 && field < 2) { failed.append("Create New Track: planning 10,000 tracks must fit in a frame and a keystroke stay under 2 % of a core") } else { passed += 1 }
print("newtrack: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/newtrack" 2>&1 | grep -v warning || true
"$work/newtrack" || fail=1
exit $fail
