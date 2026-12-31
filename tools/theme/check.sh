#!/bin/sh
# Shell themes (Precision Dark / Spatial) and the Library look, on Linux (no Xcode):
#   1. every Swift file this area touches parses (swiftc -parse);
#   2. the ShellTheme enum, lifted out of UI/ShellTheme.swift, runs its rules (IDs, order, Precision
#      Dark the default, saved "classic", "alternate" (the old soft look), "glass" and
#      "glassmorphism" (both Glass themes, removed) IDs from older builds open as Spatial);
#   3. Spatial controls are painted; one shared smoked-glass compositor material covers overlapping windows;
#      none of either Glass theme's code. One frosted veil over the backdrop is the background the
#      Tracks area, toolbar, Library and Fader window share; side cards and track headers are
#      light glass panes on it; Library rows are see-through. Spatial controls have no shadows or
#      directional reflections; 500-series faces keep their hardware look; Library pages use the shared rounded
#      folder header;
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
for f in UI/LibraryLook.swift UI/TracksRuler.swift UI/PunchRuler.swift UI/AUv3FolderView.swift UI/ShellTheme.swift UI/CrayonShell.swift UI/Neumorphism.swift UI/SpatialShell.swift UI/Palette.swift UI/PrecisionShell.swift UI/VirtualKnob.swift UI/EffectBrowserView.swift \
         UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift \
         UI/LibraryInternalFolders.swift UI/TracksHeaderRow.swift UI/Hardware.swift UI/TrackInspectorPanel.swift UI/QuickTrackView.swift UI/RootView.swift UI/AltShell.swift UI/AltLCD.swift UI/AltLCDModel.swift UI/MixerView.swift Tests/SelfTest.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 2. The theme rules
{
  echo "import Foundation; final class CrayonThemeAccess { static let shared = CrayonThemeAccess(); var canUseCrayon = false }"
  awk '/^enum ShellTheme: /,/^}/' "$app/UI/ShellTheme.swift"
} > "$work/theme.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failed.append(m) } }
check(ShellTheme.allCases == [.precision, .spatial, .crayon], "picker order Precision Dark, Spatial, Crayon Session")
check(ShellTheme.resolve("spatial") == .spatial && ShellTheme.resolve("precision") == .precision, "IDs round-trip")
check(ShellTheme.spatial.name == "Spatial" && ShellTheme.precision.name == "Precision Dark", "the picker names Precision Dark, Spatial")
check(!ShellTheme.allCases.map(\.name).contains("Glass"), "no theme is called Glass any more")
check(ShellTheme.resolve("glassmorphism") == .spatial, "a saved Glass theme (removed 2026-12-08) opens as Spatial")
check(ShellTheme.resolve("classic") == .spatial, "a saved Classic theme (removed) opens as Spatial")
check(!ShellTheme.allCases.map(\.name).contains("Classic"), "no theme is called Classic any more")
check(ShellTheme.resolve("alternate") == .spatial, "a saved Alternate (the old soft look) opens as Spatial")
check(ShellTheme.resolve("glass") == .spatial, "a saved 2026-11 Glass theme opens as Spatial")
check(ShellTheme.resolve(nil) == .precision && ShellTheme.resolve("liquid") == .precision, "a new install (and an unknown ID) starts in Precision Dark, the default")
check(ShellTheme.standard == .precision, "Precision Dark is the default theme")
check(ShellTheme.resolve("crayon") == .crayon && ShellTheme.crayon.name == "Crayon Session", "stable Crayon ID")
for t in ShellTheme.allCases {
    for entitled in [false, true] {
        check(ShellTheme.allowed(t, canUseCrayon: entitled) == (t == .crayon && !entitled ? .precision : t), "verified entitlement gate")
    }
}
let d = UserDefaults(suiteName: "crayon-test-\(UUID())")!
d.set("crayon", forKey: ShellTheme.storageKey)
check(ShellTheme.loadSaved(d) == .precision, "preferences cannot grant entitlement")
check(d.string(forKey: ShellTheme.storageKey) == "crayon", "locked launch preserves requested theme")
CrayonThemeAccess.shared.canUseCrayon = true
check(ShellTheme.loadSaved(d) == .crayon, "verified access restores requested theme")
CrayonThemeAccess.shared.canUseCrayon = false
check(ShellTheme.loadSaved(d) == .precision, "revoked access falls back")
ShellTheme.current = .crayon
check(ShellTheme.isCrayon && !ShellTheme.isSpatial && !ShellTheme.isPrecision, "Crayon is distinct")
check(!ShellTheme.allCases.map(\.name).contains("Alternate"), "no theme is called Alternate any more")
ShellTheme.current = .spatial
check(ShellTheme.isSpatial, "Spatial draws the layout in glass")
check(!ShellTheme.isPrecision, "Spatial is not Precision Dark")
ShellTheme.current = .precision
check(ShellTheme.isPrecision && !ShellTheme.isSpatial, "Precision Dark draws the same layout, no glass")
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

# 3. Spatial: one scoped smoked-glass material, painted controls/docks; old themes stay removed
cd "$app"
[ ! -f UI/Glass.swift ] && ok || bad "UI/Glass.swift must stay deleted"
[ ! -f UI/GlassShell.swift ] && ok || bad "UI/GlassShell.swift (the Glass theme, removed 2026-12-08) must stay deleted"
n=$(grep -rln "\.glassEffect(\|\.ultraThinMaterial\|\.thinMaterial\|\.regularMaterial\|\.thickMaterial\|\.ultraThickMaterial\|UIBlurEffect\|UIVisualEffectView\|isGlass\|GlassPane\b\|GlassCap\|GlassSheet\|GlassWallpaper\|LibraryPaneBackground\|onWallpaper\|GlassLook\|GlassBlurPane\|glassmorph\b" --include=*.swift . | wc -l)
[ "$n" -eq 1 ] && grep -q 'if blursBackdrop { shape.fill(.thinMaterial) }' UI/SpatialShell.swift && ok || bad "native material only in the shared Spatial window background ($n files)"
[ "$(grep -c '\.thinMaterial' UI/SpatialShell.swift)" -eq 1 ] && ok || bad "one native material recipe"
grep -q "case glass\|case alternate" UI/ShellTheme.swift && bad "ShellTheme has no glass, glassmorphism or alternate case" || ok
# One shared background: the veil is painted once behind everything; the work areas and the
# header column draw (next to) nothing over it; side cards and headers are light glass on it.
grep -q "Rectangle().fill(SpatialLook.backdrop(p))" UI/SpatialShell.swift && grep -q "fill(p.canvas.opacity(SpatialLook.veilOpacity(p)))" UI/SpatialShell.swift && ok || bad "ShellBackdrop paints the backdrop and the one shared veil"
grep -q "canvas.opacity(SpatialLook.touchableClear) : ColorPalette.current.canvas" UI/Hardware.swift && ok || bad "the work areas draw nothing over the veil in Spatial (solid under Reduce Transparency)"
grep -q "static var headerColumn: Color { ColorPalette.current.spatial ? workspace : sidePanel }" UI/Hardware.swift && ok || bad "the track header column is the shared background in Spatial"
grep -q ".background(Hardware.headerColumn)" UI/TracksAreaView.swift && ok || bad "the Tracks area draws its header column with headerColumn"
grep -q "ColorPalette.current.panel.opacity(SpatialLook.touchableClear) : ColorPalette.current.panel" UI/Hardware.swift && ok || bad "side cards are the same thin frost as the toolbar and Tracks area"
grep -q "SpatialLook.headerTint(paletteWatch)" UI/TracksHeaderRow.swift && ok || bad "track headers are a flat see-through tint in Spatial"
grep -q "RoundedRectangle\|SpatialLook.rim\|SpatialLook.sheen\|SpatialLook.glow" UI/TracksHeaderRow.swift && bad "track headers are flat: no rounded plate, rim, sheen or glow" || ok
grep -q "FocusInk.wash(selected: selected, focused: focused" UI/TracksHeaderRow.swift && ok || bad "a selected track header is highlighted across the whole row (FocusInk.wash)"
grep -q "shape.fill(paletteWatch.panel.opacity(SpatialLook.plateOpacity(paletteWatch)))" UI/LibraryLook.swift && ok || bad "Library rows are glass plates on the see-through list"
grep -q "SpatialLook.plateOpacity(paletteWatch)" UI/LibrarySearchView.swift && ok || bad "the Library search field is glass in Spatial"
grep -q "static var rulerFill: Color { ColorPalette.current.spatial && !ColorPalette.current.solidGlass ? sidePanel : rail }" UI/Hardware.swift && ok || bad "the ruler is the thin frost in Spatial"
n=$(grep -c "Rectangle().fill(Hardware.rulerFill" UI/TracksRuler.swift UI/PunchRuler.swift UI/TracksAreaView.swift | awk -F: '{s+=$2} END {print s}')
[ "$n" -eq 4 ] && ok || bad "ruler, chord guide, punch ruler and header grip draw rulerFill ($n of 4)"
grep -q "if paletteWatch.spatial && !paletteWatch.solidGlass { GlassBand() } else { Hardware.arrangementChrome }" UI/TracksAreaView.swift && ok || bad "the toolbar is the thin frost in Spatial"
awk '/^struct BrushedMetal/,/^}/' UI/Hardware.swift | grep -q "GlassBand()" && ok || bad "the strips over the headers and the audio editor are the thin frost in Spatial"
grep -q "func libraryRow(height: CGFloat, fill: Color = Hardware.listRow)" UI/LibraryLook.swift && ok || bad "Library rows are see-through in Spatial (listRow)"
n=$(grep -n "libraryRow(height: [0-9]*, fill: .*Hardware.panel)" UI/*.swift | wc -l)
[ "$n" -eq 0 ] && ok || bad "no Library row paints the solid panel ($n)"
grep -q "\.blur(\|ultraThinMaterial" UI/LibraryLook.swift UI/TracksHeaderRow.swift && bad "the new glass is painted (no blur)" || ok
# Exactly one graphics-context blur for the shared passive dock backing. No View.blur
# or duplicated native material layers.
n=$(grep -c 'blurred.addFilter(.blur(radius:' UI/SpatialShell.swift || true)
[ "$n" -eq 1 ] && grep -q 'struct DockArrangementBackdrop: View' UI/SpatialShell.swift && ok || bad "one passive arrangement blur"
grep -q "\.shadow(color" UI/SpatialShell.swift && bad "Spatial's shadows are shape-style (no .shadow view modifier)" || ok
grep -q "TimelineView\|RestingTimeline\|DisplayClock" UI/SpatialShell.swift && bad "Spatial's glass and backdrop never redraw with the clock" || ok
grep -q "} else if paletteWatch.spatial && !onFace {" UI/Neumorphism.swift && ok || bad "every soft surface draws glass in Spatial, except on a 500-series face"
grep -q "SpatialBar(palette: paletteWatch, fill: fill)" UI/Neumorphism.swift && ok || bad "bars draw glass in Spatial"
grep -q ".background(ShellBackdrop().ignoresSafeArea())" UI/RootView.swift && ok || bad "the workspace sits on the Spatial backdrop"
n=$(grep -c "\.sidePanelCard(gutter:" UI/RootView.swift || true)
[ "$n" -eq 2 ] && ok || bad "the Library / Inspector slot and the Fader window are rounded cards ($n of 2)"
for f in UI/FloatingPluginWindows.swift UI/BeatSequencerWindow.swift Editors/NoteExpressionWindow.swift UI/FloatingRackWindow.swift; do
  grep -q "\.windowShade(corner:" "$f" && grep -q "\.windowBody(corner:" "$f" && ok || bad "$f draws its body and shade through windowBody / windowShade"
done
grep -q "var face: ColorPalette = make(" UI/Palette.swift && ok || bad "the 500-series faces read the plain palette (never glass)"
# Reduce Transparency / Increase Contrast: Spatial's glass goes solid, Increase Contrast adds a clear edge.
grep -q "p.solidGlass = UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled" UI/Palette.swift && ok || bad "Spatial reads Reduce Transparency / Increase Contrast"
grep -q "reduceTransparencyStatusDidChangeNotification, UIAccessibility.darkerSystemColorsStatusDidChangeNotification" UI/Palette.swift && ok || bad "Spatial redraws when Reduce Transparency / Increase Contrast change"
for role in paneOpacity wellOpacity windowOpacity contextMenuOpacity plateOpacity headerTint; do
  grep -A 4 "static func $role(" UI/SpatialShell.swift | grep -q 'p.solidGlass ? 1 :' && ok || bad "$role must keep solid fallback"
done
grep -q 'static func menuOpacity(_ p: ColorPalette) -> Double { windowOpacity(p) }' UI/SpatialShell.swift && ok || bad "window and popover share the pigment table"
grep -q "if p.strongEdges {" UI/SpatialShell.swift && ok || bad "Increase Contrast gives the glass a clear edge"
grep -q "spatial && !ColorPalette.current.solidGlass ? ColorPalette.current.canvas.opacity(SpatialLook.touchableClear)" UI/Hardware.swift && ok || bad "the workspace is solid under Reduce Transparency"
# Shell keys respond by brightness only (ShellKeyPress) in both themes.
grep -q "func shellKeyPress() -> some View { buttonStyle(ShellKeyPress()) }" UI/AltShell.swift && ok || bad "shellKeyPress: shell keys give flat visual feedback"
n=$(grep -rn "\.shellKeyPress()" --include=*.swift UI Editors | wc -l)
[ "$n" -ge 31 ] && ok || bad "shell keys use shellKeyPress ($n of 31)"
n=$(grep -rln "\.shellKeyPress()" --include=*.swift UI/ApprovedFaces*.swift UI/ModuleFace500.swift UI/GearFaces.swift UI/InstrumentFace*.swift UI/KitFace.swift Stock 2>/dev/null | wc -l)
[ "$n" -eq 0 ] && ok || bad "plug-in faces keep their own presses ($n files)"
for f in UI/EffectBrowserView.swift UI/LibraryInternalFolders.swift UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift UI/TrackInspectorPanel.swift UI/LibraryAccordion.swift; do
  grep -q "LibraryFolderHeader(\\|LibraryFolderLabel(" "$f" && ok || bad "$f must use the rounded folder header"
done
grep -q "LibraryChip(" UI/EffectBrowserView.swift && ok || bad "chips use LibraryChip in Alternate"
# Only the explicit legacy hardware surface retains the soft shadow recipe.
drops=$(grep -c "^ *\.shadow(\.drop" UI/Neumorphism.swift || true)
[ "$drops" -eq 2 ] && ok || bad "only the legacy hardware shadow recipe in UI/Neumorphism.swift (found $drops .drop shadows)"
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
grep -q "if paletteWatch.hud && !onFace {" UI/Neumorphism.swift && ok || bad "soft surfaces on a plug-in face must keep the soft look in Precision Dark"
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

# Explicit flat-control coverage and the numeric alpha/contrast calculation, independent of SwiftUI.
if python3 "$here/flat_check.py"; then ok; else bad "flat Spatial / flat modern controls"; fi

echo "theme: $pass passed, $fail failed"
rm -rf "$work"
[ "$fail" -eq 0 ]
