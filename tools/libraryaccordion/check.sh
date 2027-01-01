#!/bin/sh
# Library folders that open in place (accordion) on Linux (no Xcode):
#  1. compiles Model/LibraryFolderMemory.swift with Tests/LibraryAccordionSelfTest.swift and runs
#     R LIBRARY ACCORDION: remembered open / closed folders (several open at once, bounded,
#     forgotten with their insides), the open tree flattened one step in per level, a searched
#     folder's parents, lists read once per change, the store across launches;
#  2. every touched Swift file parses;
#  3. the sources: every Library folder opens in place (no folder page left in Sample Folders,
#     Loops / Samples or Plug-in Presets), every page remembers its folders, rows keep their
#     drag and menus, and the trees stay one lazy list.
# Usage: tools/libraryaccordion/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
"$swiftc" -O -module-name LibraryAccordion "$app/Model/LibraryFolderMemory.swift" "$app/Tests/LibraryAccordionSelfTest.swift" "$here/main.swift" -o "$work/accordion"
"$work/accordion"

fail=0
for f in Model/LibraryFolderMemory.swift UI/LibraryAccordion.swift UI/LibraryPages.swift UI/LibrarySearchView.swift UI/SampleFoldersView.swift \
         UI/AUv3FolderView.swift UI/EffectBrowserView.swift UI/LibraryInternalFolders.swift UI/LibraryLook.swift UI/AutoAnalysisViews.swift UI/MIDIPatternFolders.swift Tests/LibraryAccordionSelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
never() {  # file, fixed text, what it means
  if grep -nF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
# One accordion, its state remembered, a tap redraws only that folder.
rule UI/LibraryAccordion.swift '_open = State(initialValue: LibraryFolderMemory.shared.isOpen(key, default: defaultOpen))' "a folder starts as it was left"
rule UI/LibraryAccordion.swift 'Motion.run(.folder) { open = next }' "a folder opens and closes with the folder move"
rule UI/LibraryAccordion.swift 'LibraryFolderMemory.shared.set(key, open: next)' "a tap is remembered"
rule UI/LibraryAccordion.swift 'DropDown(open: shown, alignment: .leading) { content() }' "the contents drop down from under the header"
rule UI/LibraryLook.swift 'FolderChevron(open: open, color: paletteWatch.textPrimary)' "the rounded header turns its chevron"
# Every page's folders open in place.
rule UI/EffectBrowserView.swift 'LibraryAccordion(key: key, forcedOpen: !needle.isEmpty)' "plug-in category and company folders open in place (open while searching)"
rule UI/EffectBrowserView.swift 'LibraryFolderKey.pluginCompany(kindKey, company.name)' "AUv3 company folders in the plug-in lists open in place"
rule UI/EffectBrowserView.swift 'LibraryAccordion(key: LibraryFolderKey.browserSection("INTERNAL"), defaultOpen: true)' "INTERNAL opens in place and is remembered"
rule UI/EffectBrowserView.swift 'LibraryAccordion(key: LibraryFolderKey.browserSection("EXTERNAL"))' "EXTERNAL opens in place and is remembered"
rule UI/LibraryInternalFolders.swift 'LibraryAccordion(key: key(folder.key), defaultOpen: true)' "the instrument categories open in place"
rule UI/LibraryInternalFolders.swift 'LibraryAccordion(key: key(LibraryPluginType.title(kind)), defaultOpen: kind == .instrument,' "INTERNAL's Instruments / MIDI FX / Audio FX open in place"
rule UI/LibraryPages.swift 'LibraryFolderKey.presetFolder(f.id + "/" + bank.name)' "Plug-in Presets › MS26 bank folders open in place and are remembered"
rule UI/AUv3FolderView.swift 'LibraryAccordion(key: LibraryFolderKey.auv3Company(' "AUv3 company folders open in place, several at once"
never UI/AUv3FolderView.swift 'openCompany' "AUv3 folders must not close each other"
rule UI/LibraryPages.swift 'LibraryAccordion(key: LibraryFolderKey.audioPatches(folder))' "factory audio patch folders open in place"
rule UI/LibraryPages.swift 'LibraryResultRow(item: item, preview: preview, shareURL: $shareURL, openFolder: { _ in }, depth: 1)' "plug-in preset folders open in place with each preset's own row"
rule UI/LibraryPages.swift 'LibraryFolderKey.yourPresets(plugin)' "Your Presets opens per plug-in in place"
never UI/LibraryPages.swift 'backBar(' "Plug-in Presets folders must not open as pages"
never UI/LibraryPages.swift 'path.append(url)' "Loops / Samples folders must not open as pages"
rule UI/LibraryPages.swift 'Motion.run(.folder) { opened.toggle(k) }' "Loops / Samples folders open in place"
rule UI/SampleFoldersView.swift 'Motion.run(.folder) { opened.toggle(k) }' "Sample Folders open in place"
never UI/SampleFoldersView.swift '.pageSwap(' "Sample Folders must not swap pages"
rule UI/SampleFoldersView.swift 'LibraryFolderTree.ancestors(of: f.id, root: top.id)' "a folder picked in the search opens its parents"
# Trees: one lazy list, read once per change, rows keep their drag and menus.
for f in UI/LibraryPages.swift UI/SampleFoldersView.swift; do
  rule $f 'LibraryFolderTree.rows(' "the open tree is one flat list"
  rule $f '.transition(.folderDrop)' "rows drop down from under their folder"
  rule $f "DragPayload(kind: .folder" "folders still drag onto the tracks"
  rule $f "DragPayload(kind: .sample" "sounds still drag onto the tracks"
done
rule UI/LibraryPages.swift 'let _ = listings.sync(' "local folders are listed once per change, not every redraw"
rule UI/SampleFoldersView.swift '.onChange(of: request) { listings.submit($0) }' "external listings are scheduled after body"
rule UI/SampleFoldersView.swift 'ForEach(rows, id: \.node.id)' "Sample Folders rows are lazy"
rule UI/SampleFoldersView.swift 'FavoriteMenuButton(id: "folder." + f.id)' "folders keep Add to Favorites"
rule UI/SampleFoldersView.swift 'let id = "sound." + node.folder.id + "/" + url.lastPathComponent' "sounds keep their Library id (Favorites, Tags)"
rule UI/SampleFoldersView.swift 'FavoriteMenuButton(id: id)' "sounds keep Add to Favorites (same id)"
rule UI/SampleFoldersView.swift 'Button("Remove from DAWBREAKER", role: .destructive)' "added folders keep Remove from DAWBREAKER"
rule UI/LibraryPages.swift 'Label("Delete Folder", systemImage: "trash")' "imported folders keep Delete Folder"
rule UI/LibraryPages.swift 'ForEach(rows, id: \.node)' "Loops / Samples rows are lazy"
# All formerly static subsections and search/favorite groups also expand inline.
rule UI/LibraryPages.swift 'LibraryFolderKey.browserSection("Audio Patches/Your Audio Patches")' "your audio patches expand"
rule UI/LibraryPages.swift 'LibraryFolderKey.browserSection("Audio Patches/Factory")' "factory patch categories expand"
rule UI/LibraryPages.swift 'LibraryFolderKey.presetFolder("group/builtin")' "built-in preset group expands"
rule UI/LibraryPages.swift 'LibraryFolderKey.presetFolder("group/auv3/" + company)' "AUv3 preset companies expand"
rule UI/LibraryPages.swift 'LibraryFolderKey.browserSection("MIDI Files/Factory Patterns")' "factory MIDI groups expand"
rule UI/LibraryPages.swift 'LibraryFolderKey.browserSection("MIDI Files/Your MIDI Files")' "user MIDI group expands"
rule UI/LibrarySearchView.swift 'LibraryAccordion(key: LibraryFolderKey.browserSection((fixed == nil ? "Search/" : "Favorites/")' "search/favorites groups expand"
rule UI/LibraryAccordion.swift 'if inline { content() }' "embedded sections do not own nested scrolling surfaces"
rule UI/LibraryLook.swift '.lineLimit(flat ? nil : 1).fixedSize(horizontal: false, vertical: flat)' "flat folder labels grow to show full names"
rule UI/LibraryInternalFolders.swift '.fixedSize(horizontal: false, vertical: true)' "native plug-in labels wrap"
rule UI/SampleFoldersView.swift 'if let previous = Self.activePreview, previous !== self { previous.unload() }' "one sample preview across simultaneously expanded sections"
# Menus only on a two-finger tap / right-click; never a one-finger hold.
for f in UI/LibraryAccordion.swift UI/LibraryPages.swift UI/SampleFoldersView.swift UI/AUv3FolderView.swift UI/EffectBrowserView.swift UI/LibrarySearchView.swift; do
  never $f '.contextMenu {' "use .dawContextMenu, never .contextMenu"
done
[ "$fail" = 0 ] && echo "library accordion sources: ok"
exit $fail
