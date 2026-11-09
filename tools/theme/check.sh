#!/bin/sh
# Shell themes (Classic / Alternate) and the Library look, on Linux (no Xcode):
#   1. every Swift file this area touches parses (swiftc -parse);
#   2. the ShellTheme enum, lifted out of UI/ShellTheme.swift, runs its rules (IDs, order, a
#      saved Glass theme from older builds opens as Alternate);
#   3. the removed Glass theme stays removed: no system glass or material panes anywhere in the
#      shell, no Glass views; Library pages use the shared rounded folder header.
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
for f in UI/LibraryLook.swift UI/ShellTheme.swift UI/Neumorphism.swift UI/Palette.swift UI/EffectBrowserView.swift \
         UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift \
         UI/MS26PatchesView.swift UI/TrackInspectorPanel.swift UI/QuickTrackView.swift UI/RootView.swift UI/AltShell.swift Tests/SelfTest.swift; do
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
check(ShellTheme.allCases == [.classic, .alternate], "picker order Classic, Alternate")
check(ShellTheme.resolve("alternate") == .alternate && ShellTheme.resolve("classic") == .classic, "IDs round-trip")
check(ShellTheme.resolve("glass") == .alternate, "a saved Glass theme opens as Alternate")
check(ShellTheme.resolve(nil) == .classic && ShellTheme.resolve("liquid") == .classic, "unknown IDs are Classic")
ShellTheme.current = .alternate
check(ShellTheme.isAlternate, "Alternate uses the Alternate layout")
ShellTheme.current = .classic
check(!ShellTheme.isAlternate, "Classic is not Alternate")
print("theme rules: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" "$work/theme.swift" "$work/main.swift" -o "$work/theme" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/theme"; then ok; else bad "theme rules"; fi

# 3. Glass stays removed; Library look
cd "$app"
[ ! -f UI/Glass.swift ] && ok || bad "UI/Glass.swift must stay deleted"
n=$(grep -rln "\.glassEffect(\|\.ultraThinMaterial\|isGlass\|GlassPane\|GlassCap\|GlassSheet\|GlassWallpaper\|LibraryPaneBackground\|onWallpaper" --include=*.swift . | wc -l)
[ "$n" -eq 0 ] && ok || bad "Glass theme code is back ($n files)"
grep -q "case glass" UI/ShellTheme.swift && bad "ShellTheme has no glass case" || ok
for f in UI/EffectBrowserView.swift UI/AUv3FolderView.swift UI/LibrarySearchView.swift UI/LibraryPages.swift UI/SampleFoldersView.swift UI/TrackInspectorPanel.swift; do
  grep -q "LibraryFolderHeader(" "$f" && ok || bad "$f must use the rounded folder header"
done
grep -q "LibraryChip(" UI/MS26PatchesView.swift && grep -q "LibraryChip(" UI/EffectBrowserView.swift && ok || bad "chips use LibraryChip in Alternate"
# Every soft surface draws through the one shared shape (no copies of the shadow recipe).
drops=$(grep -c "^ *\.shadow(\.drop" UI/Neumorphism.swift || true)
[ "$drops" -eq 2 ] && ok || bad "one raised shadow recipe in UI/Neumorphism.swift (found $drops .drop shadows)"

echo "theme: $pass passed, $fail failed"
rm -rf "$work"
[ "$fail" -eq 0 ]
