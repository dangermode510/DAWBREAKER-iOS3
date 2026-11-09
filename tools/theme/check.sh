#!/bin/sh
# Shell themes (Classic / Alternate / Glass) and the Library look, on Linux (no Xcode):
#   1. every Swift file this area touches parses (swiftc -parse);
#   2. the ShellTheme enum, lifted out of UI/ShellTheme.swift, runs its rules (IDs, order,
#      Glass = the Alternate layout);
#   3. the cost rules hold: system glass (glassEffect / material panes) only in UI/Glass.swift
#      behind the iOS 26 / compiler guards, glass panes used only by the chrome (bars, the
#      Library / Inspector slot, Quick Track), never in the Tracks area, editors, Mixer or a
#      plug-in face; every soft surface keeps its plug-in face guard; Library pages use the
#      shared rounded folder header.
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
for f in UI/Glass.swift UI/LibraryLook.swift UI/ShellTheme.swift UI/Neumorphism.swift UI/EffectBrowserView.swift \
         UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift \
         UI/MS26PatchesView.swift UI/TrackInspectorPanel.swift UI/QuickTrackView.swift UI/RootView.swift Tests/SelfTest.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; cat "$work/parse.log" | head -20; fi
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
check(ShellTheme.allCases == [.classic, .alternate, .glass], "picker order Classic, Alternate, Glass")
check(ShellTheme.resolve("glass") == .glass && ShellTheme.resolve("alternate") == .alternate && ShellTheme.resolve("classic") == .classic, "IDs round-trip")
check(ShellTheme.resolve(nil) == .classic && ShellTheme.resolve("liquid") == .classic, "unknown IDs are Classic")
check(ShellTheme.glass.name == "Glass" && !ShellTheme.glass.summary.isEmpty, "Glass has a name and summary")
ShellTheme.current = .glass
check(ShellTheme.isGlass && ShellTheme.isAlternate, "Glass uses the Alternate layout")
ShellTheme.current = .alternate
check(!ShellTheme.isGlass && ShellTheme.isAlternate, "Alternate is not Glass")
ShellTheme.current = .classic
check(!ShellTheme.isGlass && !ShellTheme.isAlternate, "Classic is neither")
print("theme rules: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" "$work/theme.swift" "$work/main.swift" -o "$work/theme" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/theme"; then ok; else bad "theme rules"; fi

# 3. Cost and look rules
cd "$app"
n=$(grep -rln "\.glassEffect(\|\.ultraThinMaterial" --include=*.swift . | grep -v "^./UI/Glass.swift$" | wc -l)
[ "$n" -eq 0 ] && ok || bad "system glass outside UI/Glass.swift ($n files)"
grep -q "#if compiler(>=6.2)" UI/Glass.swift && grep -q "#available(iOS 26.0, \*)" UI/Glass.swift && ok || bad "glassEffect must sit behind the compiler and iOS 26 guards"
users=$(grep -rln "GlassPane(" --include=*.swift . | grep -v "^./UI/Glass.swift$" | sort | tr '\n' ' ')
[ "$users" = "./UI/LibraryLook.swift ./UI/Neumorphism.swift " ] && ok || bad "glass panes only via NeuBar and the Library slot (found: $users)"
heavy=$(grep -ln "GlassPane\|GlassWallpaper\|LibraryPaneBackground" UI/Tracks*.swift UI/AltMixer.swift UI/MixerView.swift Editors/*.swift UI/ModuleFace500.swift UI/ApprovedFaces*.swift 2>/dev/null | wc -l)
[ "$heavy" -eq 0 ] && ok || bad "no glass panes in the Tracks area, editors, Mixer or faces"
# Windows float over the live Tracks area: no bar in a window, rack unit, editor or the Tracks
# area may blur what is behind it (it would be blurred again every frame). Only the top and
# bottom bars, which sit on the still wallpaper, ask NeuBar for system glass.
wall=$(grep -rln "NeuBar(.*onWallpaper: true" --include=*.swift . | sort | tr '\n' ' ')
[ "$wall" = "./UI/AltShell.swift " ] && ok || bad "only the Alternate top / bottom bars may sit on the wallpaper (found: $wall)"
wallN=$(grep -c "NeuBar(.*onWallpaper: true" UI/AltShell.swift || true)
[ "$wallN" -eq 2 ] && ok || bad "exactly the top bar and the bottom bar draw system glass ($wallN)"
awk '/^struct NeuBar/,/^}/' UI/Neumorphism.swift | grep -q "GlassSheet(" && ok || bad "NeuBar off the wallpaper must be a painted GlassSheet"
awk '/^struct NeuBar/,/^}/' UI/Neumorphism.swift | grep -q "var onWallpaper = false" && ok || bad "NeuBar defaults to the painted sheet"
sheetBlur=$(awk '/^struct GlassSheet/,/^}/' UI/Glass.swift | grep -c "Material\|glassEffect\|blur\|shadow" || true)
[ "$sheetBlur" -eq 0 ] && ok || bad "a glass sheet draws no blur, material or shadow"
for f in UI/FloatingPluginWindows.swift UI/FloatingRackWindow.swift UI/FloatingSequencerWindow.swift UI/RackDrawerView.swift UI/ExportMixWindow.swift UI/SettingsWindow.swift UI/ImmersiveWindow.swift; do
  [ -f "$f" ] || continue
  grep -q "onWallpaper\|GlassPane\|LibraryPaneBackground" "$f" && bad "$f is a window: no system glass in it" || ok
done
guards=$(grep -c "ShellTheme.isGlass && !onFace" UI/Neumorphism.swift || true)
[ "$guards" -eq 4 ] && ok || bad "NeuSurface, NeuCircle, NeuCapsule and NeuBar keep the plug-in face guard ($guards)"
grep -q "\.shadow(" UI/Glass.swift && bad "glass caps must not use shadows" || ok
for f in UI/EffectBrowserView.swift UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift UI/TrackInspectorPanel.swift; do
  grep -q "LibraryFolderHeader(" "$f" && ok || bad "$f must use the rounded folder header"
done
grep -q "LibraryChip(" UI/MS26PatchesView.swift && grep -q "LibraryChip(" UI/EffectBrowserView.swift && ok || bad "chips use LibraryChip in Alternate"

# CPU: what a key costs per draw. Neumorphic raised key: one fill + 2 shadow passes + rim;
# glass cap: up to 2 fills + rim, no blur or shadow passes. Glass panes (system blur): count them.
neuShadows=$(awk '/struct NeuSurface/,/^}/' UI/Neumorphism.swift | grep -c "\.shadow(\.drop\|\.shadow(\.inner")
capShadows=$(awk '/struct GlassCap/,/^}/' UI/Glass.swift | grep -c "shadow\|blur" || true)
echo "cost: soft key shadow passes = $neuShadows (raised+inset branches), glass cap shadow/blur passes = $capShadows"
[ "$capShadows" -eq 0 ] && ok || bad "glass caps draw no shadow or blur"
panes=$(grep -rn "GlassPane(\|LibraryPaneBackground()" --include=*.swift UI | grep -v "UI/Glass.swift\|UI/LibraryLook.swift:.*struct" | wc -l)
echo "cost: places that draw a system glass pane = $panes (Library / Inspector slot, Quick Track) + 2 bars on the wallpaper (top, bottom); window bars are painted sheets"

echo "theme: $pass passed, $fail failed"
rm -rf "$work"
[ "$fail" -eq 0 ]
