#!/bin/sh
# Shell themes (Classic / Alternate / Precision Dark) and the Library look, on Linux (no Xcode):
#   1. every Swift file this area touches parses (swiftc -parse);
#   2. the ShellTheme enum, lifted out of UI/ShellTheme.swift, runs its rules (IDs, order, a
#      saved Glass theme from older builds opens as Alternate);
#   3. the removed Glass theme stays removed: no system glass or material panes anywhere in the
#      shell, no Glass views; Library pages use the shared rounded folder header;
#   4. Precision Dark stays the Alternate layout drawn another way: faces keep the soft look,
#      no view-modifier shadows, the telemetry rests, the master tap only copies while listened to,
#      and the value being changed has its own fixed HUD slot in the top bar (no overlay).
# Usage: tools/theme/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

# 1. Syntax
for f in UI/LibraryLook.swift UI/ShellTheme.swift UI/Neumorphism.swift UI/Palette.swift UI/PrecisionShell.swift UI/VirtualKnob.swift UI/EffectBrowserView.swift \
         UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift \
         UI/MS26PatchesView.swift UI/TrackInspectorPanel.swift UI/QuickTrackView.swift UI/RootView.swift UI/AltShell.swift UI/AltLCD.swift UI/AltLCDModel.swift UI/MixerView.swift Tests/SelfTest.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 2. The theme rules
{
  echo "import Foundation"
  awk '/^enum ShellTheme: /,/^}/' "$app/UI/ShellTheme.swift"
} > "$work/theme.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failed.append(m) } }
check(ShellTheme.allCases == [.classic, .alternate, .precision], "picker order Classic, Alternate, Precision Dark")
check(ShellTheme.resolve("alternate") == .alternate && ShellTheme.resolve("classic") == .classic && ShellTheme.resolve("precision") == .precision, "IDs round-trip")
check(ShellTheme.precision.name == "Precision Dark", "Precision Dark is named in the picker")
check(ShellTheme.resolve("glass") == .alternate, "a saved Glass theme opens as Alternate")
check(ShellTheme.resolve(nil) == .alternate && ShellTheme.resolve("liquid") == .alternate, "a new install (and an unknown ID) starts in Alternate, the default")
check(ShellTheme.standard == .alternate, "Alternate is the default theme")
ShellTheme.current = .alternate
check(ShellTheme.isAlternate, "Alternate uses the Alternate layout")
check(!ShellTheme.isPrecision, "Alternate is not Precision Dark")
ShellTheme.current = .precision
check(ShellTheme.isAlternate && ShellTheme.isPrecision, "Precision Dark draws the Alternate layout")
ShellTheme.current = .classic
check(!ShellTheme.isAlternate && !ShellTheme.isPrecision, "Classic is not Alternate")
print("theme rules: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" "$work/theme.swift" "$work/main.swift" -o "$work/theme" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/theme"; then ok; else bad "theme rules"; fi

# 2b. The Alternate control bar's fit and LCD (UI/AltLCDModel.swift): never wider than the window,
#     Play / position / Settings always there, everything else that leaves is in the ••• menu.
mkdir -p "$work/barsrc"
echo 'import Foundation; let f = AltBarFitSelfTest.failures(); for m in f { print("  FAIL " + m) }; print("bar + LCD rules: \(f.isEmpty ? "all passed" : "\(f.count) failed")"); if !f.isEmpty { exit(1) }' > "$work/barsrc/main.swift"
"$swiftc" "$app/UI/AltLCDModel.swift" "$work/barsrc/main.swift" -o "$work/bar" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/bar"; then ok; else bad "control bar fit / LCD rules"; fi

# 3. Glass stays removed; Library look
cd "$app"
[ ! -f UI/Glass.swift ] && ok || bad "UI/Glass.swift must stay deleted"
n=$(grep -rln "\.glassEffect(\|\.ultraThinMaterial\|isGlass\|GlassPane\|GlassCap\|GlassSheet\|GlassWallpaper\|LibraryPaneBackground\|onWallpaper" --include=*.swift . | wc -l)
[ "$n" -eq 0 ] && ok || bad "Glass theme code is back ($n files)"
grep -q "case glass" UI/ShellTheme.swift && bad "ShellTheme has no glass case" || ok
for f in UI/EffectBrowserView.swift UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift UI/TrackInspectorPanel.swift UI/LibraryAccordion.swift; do
  grep -q "LibraryFolderHeader(\\|LibraryFolderLabel(" "$f" && ok || bad "$f must use the rounded folder header"
done
grep -q "LibraryChip(" UI/MS26PatchesView.swift && grep -q "LibraryChip(" UI/EffectBrowserView.swift && ok || bad "chips use LibraryChip in Alternate"
# Every soft surface draws through the one shared shape (no copies of the shadow recipe).
drops=$(grep -c "^ *\.shadow(\.drop" UI/Neumorphism.swift || true)
[ "$drops" -eq 2 ] && ok || bad "one raised shadow recipe in UI/Neumorphism.swift (found $drops .drop shadows)"
# The Track Inspector fits its panel at every width: no fixed-width body or fixed-height channel
# strip (a 320 pt body centred the whole Inspector and cut it off on both sides), rows and the
# MONITOR row fall back to a stacked layout when narrow.
awk '/private struct InspectorBody: View/,/private func pushTone/' UI/MixerView.swift > "$work/inspbody.swift"
grep -q "\.frame(width:" "$work/inspbody.swift" && bad "the Inspector's channel strip body must not have a fixed width" || ok
grep -q "frame(maxWidth: .infinity, alignment: .leading)" "$work/inspbody.swift" && ok || bad "the Inspector's channel strip body takes the panel width"
grep -q "ViewThatFits(in: .horizontal)" "$work/inspbody.swift" && ok || bad "the MONITOR row stacks when the Inspector is narrow"
grep -q "TrackInspectorView(channelID: id).frame(" UI/TrackInspectorPanel.swift && bad "the Inspector's channel strip has no fixed frame" || ok
grep -q "frame(width: 150)" UI/TrackInspectorPanel.swift && bad "the Inspector's Name field must not be fixed at 150 pt" || ok
awk '/private func row<Content: View>/,/^    }$/' UI/TrackInspectorPanel.swift | grep -q "ViewThatFits(in: .horizontal)" && ok || bad "Inspector rows stack their control under the label when narrow"

# 4. Precision Dark
grep -q "if paletteWatch.hud && !onFace { vector } else { soft }" UI/Neumorphism.swift && ok || bad "soft surfaces on a plug-in face must keep the soft look in Precision Dark"
grep -q "if paletteWatch.hud && !onFace { vector } else { flat }" UI/VirtualKnob.swift && ok || bad "knobs on a plug-in face must keep their look in Precision Dark"
grep -q "\.shadow(" UI/PrecisionShell.swift && bad "UI/PrecisionShell.swift must not use shadows (glows are two strokes)" || ok
grep -q "RestingTimeline(minimumInterval: 1.0 / 30.0" UI/PrecisionShell.swift && ok || bad "the telemetry draws at most 30 a second and rests"
grep -q "guard listening else { return }" Engine/Telemetry.swift && ok || bad "the master tap copies only while the telemetry is shown"
n=$(grep -c "MasterScope.shared.write" Engine/AudioGraph.swift || true)
[ "$n" -eq 2 ] && ok || bad "the master tap is written once per block on both master paths (found $n)"
# The value being changed has a fixed slot in the top bar: no overlay anywhere.
grep -q "if plan.has(.hudSlot) { PrecisionHUDSlot(readout: session.readout) }" UI/AltShell.swift && ok || bad "the HUD value readout is a slot in the top bar"
grep -rq "PrecisionHUDSlot\|PrecisionHUDTip" UI/RootView.swift && bad "no HUD readout floats over the workspace" || ok
grep -q "\.overlay" UI/PrecisionShell.swift && bad "UI/PrecisionShell.swift draws nothing over anything (no .overlay)" || ok
grep -q "LCDReadoutSwap(readout: session.readout, keepsPosition: plan.has(.hudSlot))" UI/AltShell.swift && ok || bad "with the HUD slot the position stays in its display"
# The Alternate control bar never scrolls and Settings is never in the plan (always on the bar).
awk '/^struct AltTopBar/,/^struct AltLCDTempo/' UI/AltShell.swift > "$work/topbar.swift"
grep -q "ScrollView" "$work/topbar.swift" && bad "the Alternate control bar must never scroll" || ok
grep -q "ViewThatFits" "$work/topbar.swift" && bad "the Alternate control bar fits by AltBarFit, not by measuring copies" || ok
grep -q 'name: "Settings") { showSettings = true }' "$work/topbar.swift" && ok || bad "Settings is a key at the bar's right edge"
grep -q "case settings" UI/AltLCDModel.swift && bad "Settings is never moved off the bar" || ok
# The LCD: glare takes no touches; glass, grid and digits are drawn with Canvas/shapes (no view shadows).
grep -q "\.shadow(" UI/AltLCD.swift && bad "UI/AltLCD.swift draws its glow as strokes, not shadows" || ok
awk '/^struct AltLCDGlare/,/^}/' UI/AltLCD.swift | grep -q "allowsHitTesting(false)" && ok || bad "the LCD's sheen takes no touches"
grep -q "BPM BPM\|) BPM\")" UI/AltShell.swift && bad "the tempo reads BPM once" || ok

echo "theme: $pass passed, $fail failed"
rm -rf "$work"
[ "$fail" -eq 0 ]
