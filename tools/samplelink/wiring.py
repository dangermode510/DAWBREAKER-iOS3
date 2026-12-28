from pathlib import Path
root = Path(__file__).resolve().parents[2] / 'DAWBREAKER.swiftpm'
src = (root / 'Engine/SampleLinkImport.swift').read_text()
page = (root / 'Engine/SampleVideoSource.swift').read_text()
assert 'URLSession' not in page and 'YouTubeKit' not in page
assert 'YouTubeKit' not in (root / 'Package.swift').read_text() and 'YouTubeKit' not in (root.parent / 'xcode/project.yml').read_text()
assert src.index('!SampleLink.playbackProvider(url)') < src.index('session.download')
assert 'timeoutIntervalForRequest = 20' in src and 'timeoutIntervalForResource = 180' in src
assert 'http.statusCode != 206' in src and '!SampleLink.playbackProvider(to)' in src
assert 'handle.read(upToCount: 32)' in src and 'SampleLink.allowsHeaderDetection' in src
assert 'AVSampleRateKey: geometry.sampleRate' in src and 'AVNumberOfChannelsKey: geometry.channels' in src
assert 'AVLinearPCMBitDepthKey: 32' in src and 'AVLinearPCMIsFloatKey: true' in src and 'AVSampleRateKey: 48_000' not in src
assert 'maxFrames(byteLimit: ImportLimits.maxBytes(.audio))' in src and 'defer { try? fm.removeItem(at: pending) }' in src
assert 'file.length > 0' in src and 'reader.status == .completed' in src and 'Task.checkCancellation()' in src
qs = (root / 'Stock/QuickSamplerStock.swift').read_text()
prep = qs.split('static func prepareLinkedSample', 1)[1].split('func commitLinkedSample', 1)[0]
assert 'SampleLinkImport.canPrepare' in prep and 'AudioClipStore.decode(url, to: rate, toFile: true, strict: true, cancelled: cancelled)' in prep
assert 'QSSlicer.slices' in prep and 'PreparedLink(patch: p, buffer: buffer)' in prep
commit = qs.split('func commitLinkedSample',1)[1].split('func loadLinkedSample',1)[0]
guard = ['host.lastAppliedProject?.id == projectID', 'host.stockInstanceID(of: self) != nil', 'loadGeneration == revision', 'sampleRate == rate', 'patch == base']
assert all(x in commit.split('let old = patch',1)[0] for x in guard)
assert commit.index('patch = prepared.patch') < commit.index('loadSample(prepared: prepared.buffer)') < commit.index('reportEdit(from: old')
async_load = qs.split('func loadLinkedSample',1)[1].split('func resetSynthesis',1)[0]
assert async_load.index('Self.analysisQueue.async') < async_load.index('Self.prepareLinkedSample') < async_load.index('return commitLinkedSample')
assert 'Task.checkCancellation()' in async_load and 'withTaskCancellationHandler' in async_load and 'ticket.cancel()' in async_load
decode = (root / 'Engine/AudioClips.swift').read_text().split('static func decode(',1)[1].split('static func describe(',1)[0]
assert 'if cancelled() { return nil }' in decode and 'readFailed' in decode and 'if strict { return nil }' in decode and 'file.framePosition >= file.length' in decode
assert 'SampleLinkImport.isLinkFile(file)' in qs and 'SampleLinkImport.canPrepare(audio, rate: rate)' in qs
ui = (root / 'UI/QuickSamplerFace.swift').read_text()
assert ui.count('try await sampler.loadLinkedSample') == 2 and ui.count('created = nil') >= 2
assert '.task(id: request?.id)' in ui and '.onDisappear { request = nil }' in ui
assert ui.count('if let created { try? FileManager.default.removeItem(at: created.url) }') == 2
assert 'TextField("Paste a link"' in ui
native = (root / 'Tests/QuickSamplerSelfTest.swift').read_text()
assert 'QuickSamplerInstance.prepareLinkedSample' in native and 'qs.commitLinkedSample' in native
print('Q-Sampler link wiring: 19 production safeguards passed')
