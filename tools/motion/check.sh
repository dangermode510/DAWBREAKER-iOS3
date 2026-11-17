#!/bin/sh
# Open / close motion (UI/Motion.swift), on Linux (no Xcode):
#   1. every Swift file the motion pass touches parses (swiftc -parse);
#   2. the timing table (MotionSpec), lifted out of UI/Motion.swift, passes R MOTION
#      (lengths, no overshoot, Reduce Motion = one short fade, small things faster);
#   3. the wiring: side panels, docks, floating windows, modal cards, menus, Library pages,
#      Settings panes and every folder use the shared moves; none of the old one-off open /
#      close animations are left; plug-in faces and the 500-series never use them; nothing in
#      UI/Motion.swift runs per frame.
# Usage: tools/motion/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

files="UI/Motion.swift UI/RootView.swift UI/Palette.swift UI/SettingsWindow.swift UI/SettingsAppPanes.swift UI/DAWMenu.swift
       UI/FloatingRackWindow.swift UI/BeatSequencerWindow.swift UI/FloatingPluginWindows.swift UI/EffectBrowserView.swift
       UI/LibraryPages.swift UI/LibraryLook.swift UI/LibraryAccordion.swift UI/LibrarySearchView.swift UI/SampleFoldersView.swift UI/AUv3FolderView.swift
       UI/TrackInspectorPanel.swift UI/TracksAreaView.swift UI/TracksHeaderRow.swift UI/TracksMenus.swift UI/ConsoleStrip.swift
       UI/AltMixer.swift UI/MixerView.swift UI/QuickTrackView.swift Editors/VelocityLane.swift Editors/TuneNoteEditorView.swift
       Editors/BeatSequencerView.swift Tests/SelfTest.swift"

# 1. Syntax
for f in $files; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 2. The timing table
{
  echo "import Foundation"
  awk '/^enum MotionSpec /,/^}/' "$app/UI/Motion.swift"
  awk '/^enum MotionSelfTest /,/^}/' "$app/UI/Motion.swift"
} > "$work/motion.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = MotionSelfTest.failures()
for k in MotionSpec.Kind.allCases {
    let c = MotionSpec.curve(k, reduced: false)
    print(String(format: "  %-8@ %.2f s  half time %.0f %%", k.rawValue as NSString, c.duration, MotionSpec.progress(c, at: 0.5) * 100))
}
print("R MOTION: \(f.isEmpty ? "pass" : "FAIL")")
for x in f { print("  FAIL " + x) }
if !f.isEmpty { exit(1) }
SWIFT
"$swiftc" "$work/motion.swift" "$work/main.swift" -o "$work/motion" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/motion"; then ok; else bad "R MOTION"; fi

# 3. Wiring
cd "$app"
has() { # file pattern minimum-count message
  n=$(grep -c -- "$2" "$1" || true)
  [ "$n" -ge "$3" ] && ok || bad "$4 ($1: $n of $3)"
}
has UI/RootView.swift ".transition(.panel(from: .leading))" 4 "Library, Inspector (both themes) and Fader slide in from the left"
has UI/RootView.swift ".transition(.dockWindow)" 5 "Editor, Efx Rack, Quick Track, Mixer and Play Surfaces slide up with their bars"
has UI/RootView.swift ".transition(.modalCard)" 4 "Settings, Export Mix, Immersive and the render card slide up over a fading scrim"
has UI/RootView.swift ".motion(.dock" 4 "docks use the dock motion"
has UI/RootView.swift ".motion(.panel" 5 "side panels use the panel motion"
has UI/Palette.swift ".modalCardLift()" 1 "modal cards follow the card phase"
has UI/Palette.swift ".modalScrimFade()" 1 "modal scrims fade with the card"
has UI/SettingsWindow.swift ".modalCardLift()" 1 "the Settings window slides up"
has UI/SettingsWindow.swift ".transition(.paneSwap)" 2 "Settings panes slide in"
has UI/FloatingRackWindow.swift ".transition(.popUpWindow(edge: .trailing))" 1 "the Efx Rack window rises, hides to the right"
has UI/BeatSequencerWindow.swift ".transition(.popUpWindow(edge: .leading))" 1 "the Step Sequencer window rises, hides to the left"
has UI/FloatingPluginWindows.swift ".transition(.popUpWindow(edge:" 1 "plug-in windows rise, hide to their side"
has UI/Motion.swift "insertion: .floatingWindow" 1 "pop-up windows rise as floating windows"
has UI/DAWMenu.swift ".transition(.menuDrop(below: placeBelow))" 2 "menus drop from their anchor"
has UI/DAWMenu.swift ".transition(.submenu(fromLeft:" 1 "submenus slide out of their parent"
has UI/DAWMenu.swift "presenter.wentDeeper ? .pageForward : .pageBack" 1 "one-panel menu pages slide"
has UI/DAWMenu.swift ".transition(pageTransition)" 1 "the menu page slides"
has UI/EffectBrowserView.swift ".transition(.pageForward)" 2 "Library pages slide in (both layouts)"
has UI/EffectBrowserView.swift ".transition(.pageBack)" 2 "the Library list slides back (both layouts)"
has UI/EffectBrowserView.swift "LibraryAccordion(key: LibraryFolderKey.browserSection(" 2 "INTERNAL / EXTERNAL drop down in place"
has UI/LibraryPages.swift ".transition(.folderDrop)" 4 "Plug-in Presets and Loops / Samples folders drop open in place"
has UI/SampleFoldersView.swift ".transition(.folderDrop)" 1 "Sample Folders drop open in place"
has UI/AUv3FolderView.swift "LibraryAccordion(key:" 1 "AUv3 company folders drop down in place"
has UI/LibraryLook.swift "FolderChevron(open:" 1 "folder headers turn their chevron"
has UI/TrackInspectorPanel.swift "DropDown(open:" 2 "Inspector sections drop down (both themes)"
has UI/TracksAreaView.swift ".transition(.folderDrop)" 4 "stack subtracks drop down (headers, lanes, automation)"
has UI/TracksHeaderRow.swift "Motion.run(.folder) { session.toggleStackCollapsed" 1 "the stack chevron animates"
has UI/TracksMenus.swift "Motion.run(.folder) { session.toggleStackCollapsed" 1 "Expand / Collapse Stack animates"
has UI/ConsoleStrip.swift "DropDown(open: !collapsed)" 1 "the Classic channel section drops down"
has UI/AltMixer.swift "DropDown(open: consoleOpen" 1 "the Console E section drops down"
has UI/SettingsAppPanes.swift "DropDown(open:" 2 "What's New and the shortcut list drop down"
has Editors/VelocityLane.swift "Motion.run(.folder)" 1 "the velocity lane folds"
has Editors/TuneNoteEditorView.swift "DropDown(open: correctOpen || quantizeOpen)" 1 "CORRECT / QUANTIZE drop down"
has UI/QuickTrackView.swift "Motion.run(.folder)" 9 "Quick Track's slot add / remove / paste / replace use the folder move"
has UI/QuickTrackView.swift "Motion.run(.menu)" 3 "Quick Track's tabs and Edit use the menu move"
qt=$(grep -c "withAnimation(.spring())\|withAnimation(.easeInOut" UI/QuickTrackView.swift || true)
[ "$qt" -eq 0 ] && ok || bad "Quick Track one-off springs left ($qt)"

# None of the old one-off open / close animations are left in the shell (Quick Track's card
# moves and the Projects swipe-to-delete snap are gestures, not open / close).
old=$(grep -rn "withAnimation(.easeOut(duration: 0.1[58]))\|withAnimation(.easeInOut(duration: 0.2))\|withAnimation { open\|withAnimation { self.open" --include=*.swift UI Editors \
      | grep -v "QuickTrackView.swift\|ProjectsView.swift" | wc -l)
[ "$old" -eq 0 ] && ok || bad "one-off open / close animations left ($old)"

# Plug-in faces and the 500-series never use the shell's moves.
faces=$(grep -ln "[^A-Za-z]Motion\.\|\.folderDrop\|DropDown(\|\.floatingWindow\|\.modalCard" UI/ApprovedFaces*.swift UI/ModuleFace500.swift UI/GearFaces.swift \
        UI/InstrumentFace*.swift UI/PrismEQFace.swift UI/DownshiftFace.swift UI/KitFace.swift UI/QuickSamplerFace.swift 2>/dev/null | wc -l)
[ "$faces" -eq 0 ] && ok || bad "plug-in faces must not use the shell motion ($faces files)"
stock=$(grep -rln "[^A-Za-z]Motion\.\|\.folderDrop\|DropDown(" Stock 2>/dev/null | wc -l)
[ "$stock" -eq 0 ] && ok || bad "Stock/ untouched"

# Nothing runs per frame.
perframe=$(grep -c "TimelineView\|repeatForever\|CADisplayLink\|Timer\." UI/Motion.swift || true)
[ "$perframe" -eq 0 ] && ok || bad "UI/Motion.swift must not run anything per frame"

echo "motion: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
