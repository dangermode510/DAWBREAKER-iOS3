#!/bin/sh
# The Library's layout on Linux (no Xcode): INTERNAL and EXTERNAL at the top, each holding
# Instruments, MIDI FX and Audio FX in that order, then the other pages; every page is listed
# exactly once and nothing is reachable from two places.
#  1. compiles BrowserPanel.Page (UI/EffectBrowserView.swift) and LibraryPluginType
#     (UI/LibraryInternalFolders.swift) with stand-ins and checks the order, titles, icons and
#     that no page or row title repeats;
#  2. the sources: the root lists INTERNAL, EXTERNAL, then the pages and nothing else; EXTERNAL
#     leaves Danger Audio's AUv3s to INTERNAL; INTERNAL's pages leave other developers' AUv3s to
#     EXTERNAL; MS26's presets live only in Plug-in Presets (a folder per bank); the Audio
#     Patches page already holds your audio patches, so there is no second page for them.
# Usage: tools/librarylayout/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{
  echo "import Foundation"
  awk '/^enum LibraryPluginType/,/^}/' "$app/UI/LibraryInternalFolders.swift"
  echo "enum BrowserPanel {"
  awk '/^    enum Page: String, Identifiable, CaseIterable/,/^    }$/' "$app/UI/EffectBrowserView.swift"
  echo "}"
} > "$work/page.swift"
cp "$here/stubs.swift" "$here/main.swift" "$work/"
(cd "$work" && "$swiftc" -O stubs.swift page.swift main.swift -o layout && ./layout)

fail=0
rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
never() {  # file, fixed text, what it means
  if grep -nF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
for f in UI/EffectBrowserView.swift UI/LibraryInternalFolders.swift UI/AUv3FolderView.swift UI/LibraryPages.swift UI/NewTrackPanel.swift Model/MS26PatchList.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done
# The Alternate root: INTERNAL, EXTERNAL, then the pages, in that order and nothing else.
root=$(awk '/private var altRoot: some View/,/private func sectionKey/' "$app/UI/EffectBrowserView.swift")
i=$(printf '%s\n' "$root" | grep -n 'browserSection("INTERNAL")' | cut -d: -f1)
e=$(printf '%s\n' "$root" | grep -n 'browserSection("EXTERNAL")' | cut -d: -f1)
p=$(printf '%s\n' "$root" | grep -n 'ForEach(Page.soundPages)' | cut -d: -f1)
if [ -n "$i" ] && [ -n "$e" ] && [ -n "$p" ] && [ "$i" -lt "$e" ] && [ "$e" -lt "$p" ]; then :; else echo "  FAIL the Library must open on INTERNAL, then EXTERNAL, then the pages"; fail=1; fi
n=$(printf '%s\n' "$root" | grep -c 'inlineRow(' || true)
[ "$n" -eq 2 ] || { echo "  FAIL the root lists rows only from Page.externalPages and Page.soundPages (found $n inlineRow calls)"; fail=1; }
rule UI/EffectBrowserView.swift 'LibraryInternalFolders(registry: registry, onSelect:' "INTERNAL holds Danger Audio's plug-ins"
rule UI/EffectBrowserView.swift 'ForEach(Page.externalPages) { p in inlineRow(p, depth: 1, proxy: proxy) }' "EXTERNAL holds the three AUv3 pages"
# The Library's navigation remains one tree (search is a separate result mode).
never UI/EffectBrowserView.swift 'private func altPage(' "no pushed Library page"
never UI/EffectBrowserView.swift 'Motion.run(.page)' "Library must not slide to replacement pages"
rule UI/EffectBrowserView.swift 'LibraryAccordion(key: sectionKey(p)' "external and sound sections are accordions"
rule UI/EffectBrowserView.swift '.environment(\.libraryInline, true)' "root uses a single scroll surface"
rule UI/EffectBrowserView.swift '.environment(\.libraryFlat, true)' "flat styling stays scoped to the Browser"
rule UI/EffectBrowserView.swift 'LibraryFolderMemory.shared.set(key, open: true)' "existing deep links expand their parents"
rule UI/EffectBrowserView.swift 'SampleFoldersView(startAt: folderStart, outerProxy: proxy, revealSerial: reveal.serial)' "folder deep links use the root scroll proxy"
# Each AUv3 in one place.
rule UI/AUv3FolderView.swift '!PluginRegistry.isDangerAudio($0.component)' "EXTERNAL must leave Danger Audio's AUv3s to INTERNAL"
rule UI/EffectBrowserView.swift 'page = Page.internalPages.first { $0.kind == kind }' "INTERNAL's existing inline categories remain the sole internal plug-in route"
rule UI/LibraryInternalFolders.swift 'StockCatalog.otherApps(kind, registry: registry)' "Danger Audio's other AUv3 apps sit inside INTERNAL"
# MS26's presets: one place, a folder per bank, New Track still on hold.
[ ! -f "$app/UI/MS26PatchesView.swift" ] || { echo "  FAIL the second MS26 preset page is back"; fail=1; }
rule UI/LibraryPages.swift 'MS26PatchList.byBank(' "Plug-in Presets › MS26 has a folder per bank"
rule UI/LibrarySearchView.swift 'session.libraryNewMS26Track(with: preset)' "hold an MS26 preset › New Track with This Preset"
# The Create New Track browser pages are Library pages, nothing removed.
never UI/NewTrackPanel.swift '.yourAudioPatches' "Your Audio Patches is inside Audio Patches"
never UI/NewTrackPanel.swift '.instrumentPatches' "MS26 presets live in Plug-in Presets"
rule UI/NewTrackPanel.swift 'pages.contains($0) ? $0 : nil' "a kept page the Library no longer has falls back to one it has"
if [ "$fail" -ne 0 ]; then exit 1; fi
echo "library layout: sources OK"
