#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$swiftc" -O "$app/Model/LibrarySearchRank.swift" "$here/main.swift" -o "$work/check"
"$work/check"
for f in Model/LibrarySearch.swift Model/LibraryFavorites.swift Model/LibraryMIDIPreview.swift UI/DragPayload.swift UI/EffectBrowserView.swift UI/LibraryAccordion.swift UI/LibraryPages.swift UI/LibrarySearchView.swift Tests/LibrarySearchSelfTest.swift; do
    "$swiftc" -parse "$app/$f"
done
rule() { grep -qF "$2" "$app/$1" || { echo "FAIL: $1: $2"; exit 1; }; }
rule Model/LibrarySearch.swift 'let all = [plugins, saved, builtIn, auv3PresetItems, importedItems, folderItems]'
rule Model/LibrarySearch.swift 'LibrarySearchFiles.walk(top.url, cancelled: { ticket.isCancelled })'
rule Model/LibrarySearch.swift 'LibrarySearchFiles.walk(root, cancelled: { ticket.isCancelled })'
rule Model/LibrarySearch.swift 'LibrarySearchFiles.walk(midiRoot, cancelled: { ticket.isCancelled })'
rule Model/LibrarySearch.swift 'LibraryLinks.open(link)'
rule Model/LibrarySearch.swift 'LibraryIndex.match(all, terms: terms, context: context, favorites: favorites, ticket: ticket)'
rule Model/LibrarySearch.swift 'LibrarySearchRank.score(title: item.foldedTitle, keywords: keywords, terms: terms)'
rule Model/LibrarySearch.swift 'seen.insert(item.id).inserted'
rule Model/LibrarySearch.swift 'self.generation == mine, !ticket.isCancelled'
rule Model/LibrarySearch.swift 'self.importedTicket === ticket, !ticket.isCancelled'
rule Model/LibrarySearch.swift 'self.scanTicket === ticket, !ticket.isCancelled'
rule Model/LibrarySearch.swift 'self.savedGeneration == mine'
rule Model/LibrarySearch.swift 'context?.tags[item.id]'
rule Model/LibrarySearch.swift 'analysis.label'
rule Model/LibrarySearch.swift 'favorites.contains(item.id)'
rule Model/LibrarySearch.swift 'keywords: MIDIPatternLibrary.keywords(p)'
rule UI/LibrarySearchView.swift 'remember: fixed != nil'
rule UI/LibrarySearchView.swift 'case .importedFolder(let url, let kind): openImportedFolder?(url, kind)'
rule UI/LibrarySearchView.swift 'midiPreview.toggle(url, session: session, scope: scope)'
rule UI/LibrarySearchView.swift 'item.id == LibraryFavorites.midiFileID(url)'
rule UI/DragPayload.swift 'payload.withScope { dropMIDIFile(url'
rule Model/LibraryMIDIPreview.swift 'SampleFolders.withAccess(bookmark: scope)'
rule Model/LibraryMIDIPreview.swift 'FileLoading.makeLocal(url, ticket: ticket)'
rule UI/EffectBrowserView.swift 'LibrarySearchView(firstGroup: page?.searchGroup, openImportedFolder: revealImportedFolder)'
rule UI/LibraryPages.swift 'index.indexVersion'
echo "Global Library search wiring passed."
