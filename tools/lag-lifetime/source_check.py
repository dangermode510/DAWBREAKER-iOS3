from pathlib import Path
import sys
app=Path(sys.argv[1])
eng=(app/'Engine/AudioEngine.swift').read_text()
clock=(app/'UI/DisplayClock.swift').read_text()
folders=(app/'UI/SampleFoldersView.swift').read_text()
model=(app/'Model/LibraryFolderMemory.swift').read_text()
save=(app/'Model/Session+Files.swift').read_text()
assert 'guard stagingGeneration == snap.generation else { telemetryLock.unlock(); return }' in eng
for d in ('publishedChannels', 'publishedModules', 'dspTicksSinceRefresh', 'dspPeakSinceRefresh'):
    assert f'TelemetryIdentity.retain(&{d}, ids:' in eng
assert eng.index('stagingFresh = false\n        telemetryLock.unlock()') < eng.index('prefetcher.follow(position: publishedTransport.positionFrames)')
assert 'for (id, t) in engine.publishedModules' not in clock
assert 'visibleModules.forEachLive' in clock
assert 'meterGeneration != engine.telemetryIdentity.generation' in clock
view=folders[folders.index('struct SampleFoldersView: View'):folders.index('// MARK: - Preview player')]
assert '@EnvironmentObject var session' not in view
for forbidden in ('contentsOfDirectory', 'withAccess(', 'bookmarkedFolders()', 'url.resourceValues', 'SampleFolders.listing('):
    assert forbidden not in view, f'provider IO remains on UI tree: {forbidden}'
assert 'let request = SampleFolderListings.Request' in view
assert '.onChange(of: request) { listings.submit($0) }' in view
assert 'scrollReady(readyTarget, proxy: proxy)' in view and 'rows.contains { $0.node.id == target }' in view
assert 'Folder unavailable · Retry' in view and 'Loading folder…' in view
assert 'let entries = try LibraryFolderEntries.read(folder.url, audioExtensions: audioExtensions)' in folders
assert 'Self.worker.async' in folders and 'Self.rootsQueue.async' in folders
assert 'guard self.rootsGeneration == generation, self.visible' in folders
assert 'guard visible, !rootsInFlight' in folders
assert 'listings.disappear(generation: relist)' in view and 'scrollRequest = UUID() // a queued deep-link scroll must not outlive the page' in view
assert 'SampleFolders.withAccess(bookmark: folder.scope)' not in view
reader=model[model.index('struct LibraryFolderEntries'):model.index('struct LibraryListingPlan')]
assert reader.count('contentsOfDirectory(') == 1
assert 'guard generation == read.generation' in model
assert 'LagFinder.time(.pluginState) { engine.collectPluginStates(into: &p) }' in save
assert 'frameWatch.tally.add(area, gap: now - lastTick, frameSeconds: pace' in clock
assert 'pendingRenderDrops += 1' in clock
print("R LAG WIRING: current IDs, no hidden module work, scoped asynchronous lists, exact save timing and honest frame tally")
