#!/bin/sh
# Get Started, the guided tour, on Linux (no Xcode):
#   1. every Swift file the tour touches parses (swiftc -parse);
#   2. Model/GetStarted.swift + Model/GetStartedText.swift with Tests/GetStartedSelfTest.swift
#      pass R GET STARTED (steps, moving through them, windows, the ring), and building the
#      whole tour is timed;
#   3. every stock plug-in in the catalogs (read from the sources) and every 500-series folder
#      has its words;
#   4. the wiring: every spot a step rings is marked in the UI (both themes), the card docks in
#      the workspace column, the ring takes no touches, Settings and the project menu start it,
#      it opens by itself after the Projects page, nothing in it animates from a timer.
# Usage: tools/getstarted/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

files="Model/GetStarted.swift Model/GetStartedText.swift Model/Session+GetStarted.swift Model/Session.swift Model/Settings.swift
       UI/GetStartedViews.swift UI/RootView.swift UI/ShellBars.swift UI/AltShell.swift UI/TracksAreaView.swift UI/SettingsAppPanes.swift
       Tests/GetStartedSelfTest.swift Tests/SelfTest.swift"

# 1. Syntax
for f in $files; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 3. (generated) the catalogs' stock plug-ins, straight from the sources
cd "$app"
ids() { sed 's/.*"\(danger\.[a-z0-9]*\)".*/"\1"/' | sort -u | tr '\n' ',' ; }
inst=$( { grep -o 'instrument("danger\.[a-z0-9]*"' Stock/Kit/KitInstruments.swift; grep -o 'static let typeID = "danger\.[a-z0-9]*"' Engine/Kit/PlatinumParams.swift; echo '"danger.ms26"'; echo '"danger.breakboss"'; echo '"danger.quicksampler"'; } | ids)
fx=$( {
  grep -o 'typeID: "danger\.[a-z0-9]*"' Stock/Kit/KitEffects.swift
  grep -o 'typeID: "danger\.[a-z0-9]*"' Stock/Kit/VintageEQStock.swift
  grep -o 'typeID: "danger\.[a-z0-9]*"' Stock/Kit/VintageCompressors.swift
  # The full-window stock suite declares its stable IDs via slug, separate
  # from the 500 RACK module IDs behind its reusable DSP.
  grep -oE 'slug: "[a-z0-9]+"' Stock/Kit/StudioFXSuite.swift | sed -E 's/slug: "([a-z0-9]+)"/"danger.studio\1"/'
  grep -oE 'built\("[a-z0-9]+"' Stock/Kit/StudioFXSuite.swift | sed -E 's/built\("([a-z0-9]+)"/"danger.studio\1"/'
  grep -o 'static let typeID = "danger\.[a-z0-9]*"' Stock/ConsoleE/ConsoleEChannelDSP.swift
  grep -o 'static let typeID = "danger\.[a-z0-9]*"' Stock/Series500Insert.swift
  grep -o 'static let effectTypeID = "danger\.[a-z0-9]*"' Model/SpacesRoom.swift   # SPACES (Stereo Out)
  echo '"danger.prismeq"'; echo '"danger.downshift"'
} | ids)
midi=$(grep -o 'typeID: "danger\.[a-z0-9]*"' Catalog/Modules/MidiModules.swift | ids)
cats=$(awk '/^enum EffectCategory/,/^}/' Catalog/EffectCatalog.swift | grep -o '= "[A-Z ]*"' | sed 's/= //' | tr '\n' ',')
grep -q 'static let stockTypeID = "danger.prismeq"' Engine/PrismEQDSP.swift && ok || bad "PRISM EQ's type ID moved: update this check"
grep -q 'static let stockTypeID = "danger.downshift"' Engine/DownshiftDSP.swift && ok || bad "DOWNSHIFT's type ID moved: update this check"
grep -q 'static let stockTypeID = "danger.quicksampler"' Engine/QuickSamplerDSP.swift && ok || bad "Q-Sampler's type ID moved: update this check"
grep -q 'typeID: "danger.ms26"' Stock/MS26Stock.swift && ok || bad "MS26's type ID moved: update this check"
grep -q 'static let typeID = "danger.breakboss"' Stock/BreaKingStock.swift && ok || bad "BreaKing's type ID moved: update this check"

cat > "$work/main.swift" <<SWIFT
import Foundation
var passed = 0, failed: [String] = []
GetStartedSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
let catalog: [String] = [$inst$fx$midi]
let missing = catalog.filter { (GetStartedText.pluginTips[\$0] ?? "").isEmpty }
if missing.isEmpty { passed += 1 } else { failed.append("R GET STARTED: stock plug-ins without words: " + missing.joined(separator: ", ")) }
let extra = GetStartedText.pluginTips.keys.filter { !catalog.contains(\$0) }
if extra.isEmpty { passed += 1 } else { failed.append("R GET STARTED: words for plug-ins that no longer exist: " + extra.sorted().joined(separator: ", ")) }
let folders: [String] = [$cats]
let noWords = folders.filter { (GetStartedText.rackFolderTips[\$0] ?? "").isEmpty }
if noWords.isEmpty { passed += 1 } else { failed.append("R GET STARTED: 500-series folders without words: " + noWords.joined(separator: ", ")) }
print("get started: \(passed) passed, \(failed.count) failed (\(catalog.count) stock plug-ins, \(folders.count) folders)")
for f in failed { print("  FAIL " + f) }

// CPU: the tour is built once, the first time it opens (about 60 plug-ins and 80 modules).
let plugs = (0..<60).map { TourPlugin(typeID: "p\(\$0)", name: "P\(\$0)", subtitle: "Sub", folder: "F") }
let rack = folders.map { k in TourRackFolder(key: k, title: k, modules: (0..<6).map { TourPlugin(typeID: k + "\(\$0)", name: "M", subtitle: "S", folder: k) }) }
let t0 = Date()
var n = 0
for _ in 0..<200 { n += GetStartedTour.steps(instruments: plugs, midiFX: plugs, audioFX: plugs, rack: rack).count }
let build = Date().timeIntervalSince(t0) / 200
let steps = GetStartedTour.steps(instruments: plugs, midiFX: plugs, audioFX: plugs, rack: rack)
let t1 = Date()
for i in 0..<20000 { n += GetStartedPosition.place(i % steps.count, in: steps).of }
let place = Date().timeIntervalSince(t1) / 20000
print(String(format: "get started CPU: whole tour built in %.3f ms (once), a step's place %.4f ms (per step, never per frame) (%d)", build * 1000, place * 1000, n))
if build > 0.016 || place > 0.001 { print("  FAIL building or moving through the tour is too slow"); exit(1) }
if !failed.isEmpty { exit(1) }
SWIFT
if "$swiftc" -O "$app/Model/GetStarted.swift" "$app/Model/GetStartedText.swift" "$app/Tests/GetStartedSelfTest.swift" "$work/main.swift" -o "$work/getstarted" > "$work/build.log" 2>&1; then ok; else bad "the tour's rules do not build"; cat "$work/build.log"; fi
if "$work/getstarted"; then ok; else bad "R GET STARTED"; fi

# 4. Wiring
has() { # file pattern minimum-count message
  c=$(grep -c -- "$2" "$1" || true)
  [ "$c" -ge "$3" ] && ok || bad "$4 ($1: $c of $3)"
}
for spot in $(grep -o 'spot: \.[a-zA-Z]*' Model/GetStartedText.swift Model/GetStarted.swift | sed 's/.*\.//' | sort -u); do
  c=$(grep -rho "tourSpot(\.$spot)\|spot: \.$spot)" UI | wc -l)
  [ "$c" -ge 1 ] && ok || bad "a step rings .$spot but no view is marked with it"
done
for spot in libraryKey inspectorKey faderKey playSurfaceKey editorsKey pluginsKey mixerKey; do
  has UI/AltShell.swift "spot: .$spot)" 1 "the bottom bar marks .$spot"
done
for spot in projects undo transport record capture cycle display metronome typing settings; do
  has UI/AltShell.swift ".tourSpot(.$spot)" 1 "the control bar marks .$spot"
done
has UI/RootView.swift ".tourSpot(.libraryPanel)" 1 "the Library is marked"
has UI/RootView.swift ".tourSpot(.inspectorPanel)" 1 "the Inspector is marked"
has UI/RootView.swift ".tourSpot(.pluginsWindow)" 2 "Quick Track and the docked rack are marked"
has UI/RootView.swift "GetStartedDock(guide: session.getStarted)" 1 "the card docks in the workspace column"
has UI/RootView.swift "GetStartedScope(guide: session.getStarted" 1 "the ring is drawn over the workspace"
has UI/RootView.swift "startGetStartedIfNew(projectsPageShowing: showOpen)" 1 "it opens by itself after the Projects page"
has UI/GetStartedViews.swift ".allowsHitTesting(false)" 1 "the ring takes no touches"
has UI/GetStartedViews.swift ".transition(.dockWindow)" 1 "the card slides up like a window"
has UI/SettingsAppPanes.swift "session.startGetStarted()" 1 "Settings › General › Get Started starts it"
has UI/SettingsAppPanes.swift "session.startGetStarted(resume: true)" 1 "Settings › General › Get Started resumes it"
has UI/ShellBars.swift 'Button("Get Started…")' 1 "the project menu starts it"
has Tests/SelfTest.swift "getStartedRegressions(check)" 1 "the self-test runs R GET STARTED"
perframe=$(grep -c "TimelineView\|repeatForever\|CADisplayLink\|Timer\.\|\.shadow(" UI/GetStartedViews.swift || true)
[ "$perframe" -eq 0 ] && ok || bad "UI/GetStartedViews.swift must not animate from a timer or use the shadow modifier"
faces=$(grep -ln "tourSpot" UI/ApprovedFaces*.swift UI/ModuleFace500.swift UI/GearFaces.swift UI/InstrumentFace*.swift UI/PluginWebFace.swift \
        UI/PluginFaceSources.swift UI/KitFace.swift UI/QuickSamplerFace.swift 2>/dev/null | wc -l)
[ "$faces" -eq 0 ] && ok || bad "plug-in faces are never marked or changed"
stock=$(grep -rln "tourSpot\|GetStarted" Stock 2>/dev/null | wc -l)
[ "$stock" -eq 0 ] && ok || bad "Stock/ untouched"

echo "getstarted: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
